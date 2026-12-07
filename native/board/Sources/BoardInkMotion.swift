// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import QuartzCore

/// Only the visible portion of a candidate mark is animated. The board model
/// continues to arbitrate clicks, undo, and replay on the original timeline.
final class BoardInkMotion {
    struct Mark: Hashable {
        let glyph: AnnotationOverlay.InkGlyph
        let group: Int

        init?(_ stroke: InkStroke) {
            guard let glyph = AnnotationOverlay.InkGlyph(stroke) else { return nil }
            self.glyph = glyph
            group = stroke.group
        }
    }

    struct Timing {
        let initial: CGFloat
        let target: CGFloat
        let duration: TimeInterval

        init(adding: Bool, from presented: CGFloat?, rapid: Bool) {
            initial = presented ?? (adding ? 0.14 : 1)
            target = adding ? 1 : 0
            let full = adding ? (rapid ? 0.080 : 0.145) : 0.104
            duration = max(0.032, full * Double(abs(target - initial)))
        }
    }

    private struct Snapshot {
        let ink: InkToolState
        let styledInk: InkToolState
        let board: NativeBoardSnapshot
        let group: Int
        let geometry: BoardGeometry
        let visual: NativeBoardAppearance
        let colorMode: BoardColorMode
        let candidateFontFactor: CGFloat

        func matches(_ other: Self) -> Bool {
            board == other.board && group == other.group && geometry == other.geometry
                && visual == other.visual && colorMode == other.colorMode && candidateFontFactor == other.candidateFontFactor
        }
    }

    private struct Layers {
        let id = UUID()
        let container: CALayer
        let mask: CAShapeLayer
        let timing: Timing
        let began: TimeInterval

        var visible: CGFloat {
            mask.presentation()?.strokeEnd ?? timing.initial
        }
    }

    private var previous: Snapshot?
    private var active = [Mark: Layers]()
    private var retired = [CALayer]()
    private var lastEdit: TimeInterval?

    func reset() {
        previous = nil
        lastEdit = nil
        retired.append(contentsOf: active.values.map(\.container))
        active.removeAll()
    }

    /// Retiring layers stay up until the backing view has drawn the corresponding committed pixels.
    func finishDrawing() {
        for layer in retired { layer.removeFromSuperlayer() }
        retired.removeAll(keepingCapacity: true)
    }

    func update(_ frame: BoardFrame, ink: InkToolState, geometry: BoardGeometry, canvas: NSView,
                overlay: NSView?, enabled: Bool) -> Set<Mark> {
        guard enabled, frame.activeTool == .ink, frame.reviewBoard == nil, frame.heldReturnPreview == nil,
              frame.erasedInk == nil,
              let overlay, let host = overlay.layer, let window = canvas.window else {
            reset()
            return []
        }
        let next = Snapshot(ink: ink, styledInk: frame.page.ink, board: frame.page.board, group: frame.palette, geometry: geometry,
                            visual: frame.visual, colorMode: frame.colorMode,
                            candidateFontFactor: frame.general.showColorKu ? 0.25 : frame.visual.factors["candidateFontFactor"]!)
        guard let old = previous, old.matches(next) else {
            reset()
            previous = next
            return []
        }
        previous = next
        func visible(_ mark: Mark) -> Bool {
            let glyph = mark.glyph
            let atom = glyph.cell * 10 + glyph.digit
            return !frame.hidesInkCandidate(atom) && next.board.values[glyph.cell] == 0 &&
                next.board.candidates[glyph.cell] & NativeBoardSnapshot.bit(UInt8(glyph.digit)) != 0
        }
        for mark in active.keys.filter({ !visible($0) }) { retire(mark) }
        if old.ink.strokes != next.ink.strokes {
            let before = Self.marks(in: old.ink, group: next.group)
            let after = Self.marks(in: next.ink, group: next.group)
            let edits = before.symmetricDifference(after)
            if !edits.isEmpty, let first = edits.first,
               edits.allSatisfy({ $0.glyph.cell == first.glyph.cell && $0.glyph.digit == first.glyph.digit }) {
                let now = ProcessInfo.processInfo.systemUptime
                let rapid = lastEdit.map { now - $0 < 0.23 } ?? false
                lastEdit = now
                for mark in edits where visible(mark) {
                    let adding = after.contains(mark)
                    let source = adding ? next : old
                    let prior = active[mark]?.visible
                    retire(mark)
                    let timing = Timing(adding: adding, from: prior, rapid: rapid || edits.count > 1)
                    if abs(timing.target - timing.initial) > 0.005,
                       let layers = makeLayers(for: mark, snapshot: source, timing: timing, at: now,
                                              canvas: canvas, overlay: overlay, scale: window.backingScaleFactor) {
                        active[mark] = layers
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        CATransaction.setCompletionBlock { [weak self, weak canvas] in
                            DispatchQueue.main.async {
                                guard let self, self.active[mark]?.id == layers.id else { return }
                                self.retire(mark)
                                canvas?.setNeedsDisplay(geometry.rect(mark.glyph.cell))
                            }
                        }
                        host.addSublayer(layers.container)
                        let animation = CABasicAnimation(keyPath: "strokeEnd")
                        animation.fromValue = timing.initial
                        animation.toValue = timing.target
                        animation.duration = timing.duration
                        animation.timingFunction = CAMediaTimingFunction(controlPoints: 1.0 / 3, 2.0 / 3, 2.0 / 3, 1)
                        layers.mask.add(animation, forKey: "candidate-ink")
                        CATransaction.commit()
                    }
                }
            } else {
                for mark in Array(active.keys) where edits.isEmpty || edits.contains(mark) { retire(mark) }
            }
        }
        if active.count > 4 {
            for (mark, _) in active.sorted(by: { $0.value.began < $1.value.began }).prefix(active.count - 4) {
                retire(mark)
            }
        }
        return Set(active.compactMap { $0.value.timing.target == 1 ? $0.key : nil })
    }

    static func marks(in ink: InkToolState, group: Int) -> Set<Mark> {
        Set(ink.strokes.lazy.filter { $0.group == group }.compactMap(Mark.init))
    }

    private func retire(_ mark: Mark) {
        if let layers = active.removeValue(forKey: mark) { retired.append(layers.container) }
    }

    private func makeLayers(for mark: Mark, snapshot: Snapshot, timing: Timing, at now: TimeInterval,
                            canvas: NSView, overlay: NSView, scale: CGFloat) -> Layers? {
        let glyph = mark.glyph
        let marks = snapshot.styledInk.strokes.filter { AnnotationOverlay.InkGlyph($0) == glyph }
        let groups = Set(marks.map(\.group)).sorted()
        guard let stroke = marks.first(where: { $0.group == mark.group }),
              let part = groups.firstIndex(of: mark.group) else { return nil }
        let grid = snapshot.geometry
        func convert(_ point: CGPoint) -> CGPoint {
            overlay.convertToLayer(overlay.convert(point, from: canvas))
        }
        let origin = convert(.zero)
        let x = convert(CGPoint(x: 1, y: 0)), y = convert(CGPoint(x: 0, y: 1))
        var transform = CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y,
                                          c: y.x - origin.x, d: y.y - origin.y, tx: origin.x, ty: origin.y)
        func mapped(_ path: CGPath) -> CGPath { path.copy(using: &transform) ?? path }
        let rect = grid.candidateInkBounds(glyph.cell, digit: glyph.digit)
        let padding = max(2, grid.unit * 0.07)
        let area = rect.insetBy(dx: -padding, dy: -padding).applying(transform)
        func place(_ layer: CALayer) {
            layer.bounds = area
            layer.position = CGPoint(x: area.midX, y: area.midY)
            layer.contentsScale = scale
        }
        let container = CALayer()
        place(container)
        AnnotationOverlay.ink(.init(strokes: marks), ghosts: nil, in: nil, geometry: grid, group: snapshot.group,
                              board: snapshot.board, alpha: 1, visual: snapshot.visual.rendered(snapshot.colorMode),
                              candidateFontFactor: snapshot.candidateFontFactor, include: { _ in true },
                              visible: { $0.group == mark.group }) { path, color in
            let shape = CAShapeLayer()
            place(shape)
            shape.path = mapped(path)
            shape.fillColor = color
            container.addSublayer(shape)
        }

        // Use the same segment of the mark as the static compositor for overlaps.
        let full = marks.contains { $0.group == mark.group && ($0.start || $0.outlined) }
        let lo = full ? 0 : CGFloat(part) / CGFloat(groups.count)
        let hi = full ? 1 : CGFloat(part + 1) / CGFloat(groups.count)
        let centerline = CGMutablePath()
        if glyph.cross {
            for diagonal in stroke.paths(grid) {
                guard let first = diagonal.first, let last = diagonal.last else { continue }
                func point(_ t: CGFloat) -> CGPoint {
                    CGPoint(x: first.x + (last.x - first.x) * t, y: first.y + (last.y - first.y) * t)
                }
                centerline.move(to: point(lo))
                centerline.addLine(to: point(hi))
            }
        } else {
            centerline.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                              startAngle: lo * 2 * .pi, endAngle: hi * 2 * .pi, clockwise: false)
        }
        let mask = CAShapeLayer()
        place(mask)
        mask.path = mapped(centerline)
        mask.fillColor = nil
        mask.strokeColor = CGColor(gray: 1, alpha: 1)
        mask.lineCap = .round
        mask.lineJoin = .round
        mask.lineWidth = stroke.lineWidth(in: grid, candidateFontFactor: snapshot.candidateFontFactor) + grid.unit * 0.06
        mask.strokeEnd = timing.target
        container.mask = mask
        return Layers(container: container, mask: mask, timing: timing, began: now)
    }
}
