// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Combine
import QuartzCore
import SwiftUI

// Core Animation composites small layers over the board and footer without repainting either view.
final class BoardCandidateEffects: ObservableObject {
    weak var overlay: NSView?
    weak var destination: NSView?
    let arrivals = PassthroughSubject<BoardComboFeedback?, Never>()
    private var particles: [CALayer] = []
    private static let capacity = 110
    private var combo = BoardCombo()
    private var arrivalWork: DispatchWorkItem?
    private var heldBoard: NativeBoardSnapshot?
    private var arrivalUptime: TimeInterval?
    private var feedbackAtArrival: BoardComboFeedback?
    private var showingFeedback = false

    func progressDelay(for board: NativeBoardSnapshot) -> TimeInterval {
        guard heldBoard == board, let arrivalUptime else { return 0 }
        return max(0, arrivalUptime - ProcessInfo.processInfo.systemUptime)
    }

    func clear() {
        let needsRelease = heldBoard != nil || showingFeedback
        arrivalWork?.cancel()
        arrivalWork = nil
        heldBoard = nil
        arrivalUptime = nil
        feedbackAtArrival = nil
        showingFeedback = false
        combo.reset()
        for particle in particles { particle.removeFromSuperlayer() }
        particles.removeAll()
        if needsRelease {
            DispatchQueue.main.async { [weak self] in self?.arrivals.send(nil) }
        }
    }

    func play(_ edit: BoardDigitMotion, source: BoardFeedbackSource, frame: BoardFrame, geometry: BoardGeometry,
              from canvas: NSView, solution: [UInt8]?, puzzleLevel: Int, moving: Bool,
              accent: @escaping (BoardComboFeedback) -> Void) {
        guard source != .reset else { clear(); return }
        if case .history(let redo) = source {
            clear()
            if !redo { return }
        }
        let previousStreak = combo.count
        let result = combo.record(from: edit.before, to: edit.after, source: source, solution: solution,
                                  puzzleLevel: puzzleLevel, now: edit.start)
        if previousStreak > 0, combo.count == 0 { clear() }
        let strength = result?.strength ?? .quiet
        let flight = moving ? animate(edit, frame: frame, geometry: geometry, from: canvas, strength: strength,
                                      difficult: puzzleLevel >= 4) : nil
        if let result, flight != nil || result.showsBadge || strength != .quiet || arrivalWork != nil { feedbackAtArrival = result }
        if flight != nil && heldBoard == nil {
            arrivalWork?.cancel()
            arrivalWork = nil
        }
        if flight != nil || heldBoard != nil { heldBoard = edit.after }
        guard flight != nil || result?.showsBadge == true || strength != .quiet, arrivalWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let feedback = self.feedbackAtArrival
            self.feedbackAtArrival = nil
            self.arrivalWork = nil
            self.heldBoard = nil
            self.arrivalUptime = nil
            if let feedback {
                if (feedback.showsBadge || feedback.strength != .quiet), moving,
                   let layer = self.overlay?.layer, let target = self.destinationPoint {
                    self.landing(at: target, in: layer, dark: frame.colorMode == .dark, feedback: feedback)
                }
                if feedback.strength != .quiet { accent(feedback) }
            }
            self.showingFeedback = feedback?.showsBadge == true
            self.arrivals.send(feedback)
        }
        let delay = flight ?? 0.085
        arrivalWork = work
        arrivalUptime = ProcessInfo.processInfo.systemUptime + delay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private var destinationPoint: CGPoint? {
        guard let overlay, let destination, let window = overlay.window, destination.window === window,
              destination.bounds.width > 0 else { return nil }
        let center = CGPoint(x: destination.bounds.midX, y: destination.bounds.midY)
        return overlay.convertToLayer(overlay.convert(center, from: destination))
    }

    private func animate(_ edit: BoardDigitMotion, frame: BoardFrame, geometry: BoardGeometry, from canvas: NSView,
                         strength: BoardComboFeedback.Strength, difficult: Bool) -> TimeInterval? {
        guard let overlay, let layer = overlay.layer, overlay.window === canvas.window, geometry.unit > 0 else { return nil }
        let removed = edit.disappearingCandidates(in: frame)
        guard !removed.isEmpty else { return nil }
        let destinationPoint = destinationPoint
        let visual = frame.visual.rendered(frame.colorMode)
        particles.removeAll { $0.superlayer == nil }
        let starts = removed.prefix(14)
        var flights = 0
        var firstArrival: TimeInterval?
        let limit = strength == .strong ? 5 : strength == .accent ? 4 : 3
        let tint = flightColor(dark: frame.colorMode == .dark, strength: strength)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for candidate in starts {
            let rect = geometry.rect(candidate.cell, digit: candidate.digit)
            let center = overlay.convertToLayer(overlay.convert(CGPoint(x: rect.midX, y: rect.midY), from: canvas))
            let color = frame.general.showColorKu
                ? visual.color("colorKuColors", index: candidate.digit - 1)
                : visual.color("candidateColor")
            let size = max(1.3, min(3.0, rect.width * 0.15))
            let phase = Double(candidate.cell * 13 + candidate.digit * 7)
            for index in 0..<5 {
                let angle = phase + Double(index) * (2 * .pi / 5)
                let dx = CGFloat(cos(angle)), dy = CGFloat(sin(angle))
                let scatter = size * (3.1 + CGFloat(index % 3) * 0.9)
                let start = CGPoint(x: center.x + dx * size, y: center.y + dy * size)
                let spread = CGPoint(x: center.x + dx * scatter, y: center.y + dy * scatter)
                let shard = size * (index.isMultiple(of: 2) ? 1 : 0.68)
                add(to: layer, color: color, size: shard, motion: .init(start: start, spread: spread, destination: nil),
                    delay: Double(index) * 0.008)
            }
            if candidate.advancesBoard, flights < limit, let destinationPoint {
                let lift = CGPoint(x: center.x - size * (4 + CGFloat(flights % 2)),
                                   y: center.y + size * CGFloat(flights.isMultiple(of: 2) ? 4 : -2))
                let motion = BoardParticleMotion(start: center, spread: lift, destination: destinationPoint)
                let delay = Double(flights) * 0.032
                let headSize = (6.5 + CGFloat(strength.rawValue)) + (difficult ? 0.8 : 0)
                add(to: layer, color: tint, size: headSize, motion: motion, delay: delay, streak: true)
                add(to: layer, color: tint.copy(alpha: 0.56) ?? tint, size: headSize * 0.64,
                    motion: motion, delay: delay + 0.029, streak: true)
                add(to: layer, color: tint.copy(alpha: 0.3) ?? tint, size: headSize * 0.39,
                    motion: motion, delay: delay + 0.057, streak: true)
                if firstArrival == nil { firstArrival = motion.timeNearDestination }
                flights += 1
            }
        }
        CATransaction.commit()
        return firstArrival
    }

    private func flightColor(dark: Bool, strength: BoardComboFeedback.Strength) -> CGColor {
        if strength == .strong { return NativeBoardAppearance.cgColor(dark ? 0xffffcf82 : 0xffb55412) }
        if strength == .accent { return NativeBoardAppearance.cgColor(dark ? 0xff78e1df : 0xff077d83) }
        return NativeBoardAppearance.cgColor(dark ? 0xff93c7ff : 0xff246dc1)
    }

    private func landing(at point: CGPoint, in layer: CALayer, dark: Bool, feedback: BoardComboFeedback) {
        let strength = feedback.strength
        let tint = flightColor(dark: dark, strength: strength)
        let count = strength == .strong ? max(10, 7 + feedback.techniqueLevel) : strength == .accent ? 7 : 4
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in 0..<count {
            let angle = (.pi * Double(index + 1)) / Double(count + 1)
            let distance = CGFloat(strength == .strong ? 30 + feedback.techniqueLevel : strength == .accent ? 22 : 14)
            let end = CGPoint(x: point.x + cos(angle) * distance, y: point.y + sin(angle) * distance * 0.65)
            add(to: layer, color: tint, size: index.isMultiple(of: 2) ? 3.8 : 2.5,
                motion: .init(start: point, spread: end, destination: nil), delay: 0)
        }
        CATransaction.commit()
    }

    private func add(to layer: CALayer, color: CGColor, size: CGFloat, motion: BoardParticleMotion, delay: TimeInterval, streak: Bool = false) {
        if particles.count >= Self.capacity { particles.removeFirst().removeFromSuperlayer() }
        let dot = CALayer()
        dot.bounds = CGRect(x: 0, y: 0, width: size, height: size * (streak ? 0.54 : 1))
        dot.cornerRadius = dot.bounds.height * 0.5
        dot.backgroundColor = color
        dot.opacity = 0
        if motion.destination != nil {
            dot.shadowColor = color
            dot.shadowRadius = 3.8
            dot.shadowOffset = .zero
            dot.shadowOpacity = 0.62
            dot.shadowPath = CGPath(ellipseIn: dot.bounds, transform: nil)
        }
        layer.addSublayer(dot)

        let positions = CAKeyframeAnimation(keyPath: "position")
        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        let frames = (0...24).map { motion.sample(at: CGFloat($0) / 24) }
        positions.values = frames.map { NSValue(point: $0.point) }
        opacity.values = frames.map(\.opacity)
        scale.values = frames.map(\.scale)
        let animation = CAAnimationGroup()
        var keyframes = [positions, opacity, scale]
        if streak {
            let rotation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            rotation.values = frames.indices.map { i in
                let a = frames[max(0, i - 1)].point, b = frames[min(frames.count - 1, i + 1)].point
                return atan2(b.y - a.y, b.x - a.x)
            }
            keyframes.append(rotation)
        }
        for item in keyframes { item.duration = motion.duration }
        animation.animations = keyframes
        animation.duration = motion.duration
        animation.beginTime = dot.convertTime(CACurrentMediaTime(), from: nil) + delay
        dot.add(animation, forKey: "candidate-dissolve")
        particles.append(dot)
        DispatchQueue.main.asyncAfter(deadline: .now() + motion.duration + delay) { [weak dot] in
            dot?.removeFromSuperlayer()
        }
    }
}

struct BoardParticleMotion {
    let start: CGPoint
    let spread: CGPoint
    let destination: CGPoint?
    var duration: TimeInterval { destination == nil ? 0.28 : 0.56 }

    var timeNearDestination: TimeInterval {
        guard let destination else { return 0 }
        for step in 16...24 {
            let fraction = CGFloat(step) / 24
            let point = sample(at: fraction).point
            if hypot(point.x - destination.x, point.y - destination.y) <= 35 {
                return duration * Double(fraction)
            }
        }
        return duration
    }

    // Sample a short local burst, then bend the few travel particles toward the readout.
    func sample(at t: CGFloat) -> (point: CGPoint, opacity: CGFloat, scale: CGFloat) {
        func mix(_ a: CGPoint, _ b: CGPoint, _ u: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
        }
        let fadeIn = min(1, t * 12)
        guard let destination else {
            let drift = 1 - (1 - t) * (1 - t)
            return (mix(start, spread, drift), 0.9 * fadeIn * (1 - t), 1 - t * 0.68)
        }
        if t < 0.19 { return (mix(start, spread, t / 0.19), 0.94 * fadeIn, 1) }
        let u = (t - 0.19) / 0.81
        let bend = CGPoint(x: spread.x + (destination.x - spread.x) * 0.63,
                           y: spread.y + (destination.y - spread.y) * 0.22)
        let point = mix(mix(spread, bend, u), mix(bend, destination, u), u)
        return (point, 0.98 * min(1, (1 - u) * 10), 1 - 0.29 * u)
    }
}

struct BoardCandidateEffectAnchor: NSViewRepresentable {
    let effects: BoardCandidateEffects
    var isDestination = false

    func makeNSView(context: Context) -> NSView {
        let view = PassThroughView()
        if isDestination {
            effects.destination = view
        } else {
            view.wantsLayer = true
            view.layer?.masksToBounds = true
            effects.overlay = view
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class PassThroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
