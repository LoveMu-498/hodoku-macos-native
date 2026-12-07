// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import QuartzCore

/// Core Animation owns the transient tip and shaft. The board continues to own the committed edge.
final class BoardLinkLayers {
    struct Style {
        let color: CGColor
        let width: CGFloat
        let dash: [CGFloat]
        let outline: (color: CGColor, width: CGFloat)?
        var fadingRings: [CGRect] = []
        var arrowSize: CGFloat? = nil
    }

    private let root: CALayer
    private let shaft: CAShapeLayer
    private let initial: CGFloat

    var visibleFraction: CGFloat { shaft.presentation()?.strokeEnd ?? initial }

    init?(route: ChainToolRoute, style: Style, unit: CGFloat, clip: BoardPainter.ChainStrokeClip,
          timing: BoardChainMotion.Timing, canvas: NSView, overlay: NSView, finished: @escaping () -> Void) {
        guard let window = canvas.window, overlay.window === window, let host = overlay.layer,
              unit > 0 else { return nil }

        func convert(_ point: CGPoint) -> CGPoint {
            overlay.convertToLayer(overlay.convert(point, from: canvas))
        }
        let origin = convert(.zero), x = convert(CGPoint(x: 1, y: 0)), y = convert(CGPoint(x: 0, y: 1))
        var transform = CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y,
                                          c: y.x - origin.x, d: y.y - origin.y,
                                          tx: origin.x, ty: origin.y)
        func mapped(_ path: CGPath) -> CGPath { path.copy(using: &transform) ?? path }
        let shaftPath = mapped(route.path)
        let margin = unit * 0.28 + 2
        let area = shaftPath.boundingBoxOfPath.insetBy(dx: -margin, dy: -margin)
        func place(_ layer: CALayer) {
            layer.bounds = area
            layer.position = CGPoint(x: area.midX, y: area.midY)
            layer.contentsScale = window.backingScaleFactor
        }
        func mask(_ path: CGPath) -> CAShapeLayer {
            let layer = CAShapeLayer()
            place(layer)
            layer.path = path
            layer.fillRule = .evenOdd
            layer.fillColor = CGColor(gray: 0, alpha: 1)
            return layer
        }
        func shape() -> CAShapeLayer {
            let layer = CAShapeLayer()
            place(layer)
            layer.lineCap = .round
            layer.lineJoin = .round
            return layer
        }

        root = CALayer()
        shaft = shape()
        initial = timing.initial
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { DispatchQueue.main.async(execute: finished) }
        place(root)
        // Clip only the arrow. The retreating review rings have their own fade
        // and must remain intact even where a digit's bounding box meets them.
        var strokeHost = root
        func clipStrokes(to path: CGPath) {
            let layer = CALayer()
            place(layer)
            layer.mask = mask(mapped(path))
            strokeHost.addSublayer(layer)
            strokeHost = layer
        }
        clipStrokes(to: clip.digits)
        if let nodes = clip.nodes { clipStrokes(to: nodes) }
        if let holes = route.underpassMask(in: canvas.bounds) { clipStrokes(to: holes) }
        let strokes = strokeHost
        host.addSublayer(root)

        // This curve is the same quadratic ease-out used by BoardChainMotion.
        let ease = CAMediaTimingFunction(controlPoints: 1.0 / 3, 2.0 / 3, 2.0 / 3, 1)
        func animateShaft(_ layer: CAShapeLayer, color: CGColor, width: CGFloat) {
            layer.path = shaftPath
            layer.fillColor = nil
            layer.strokeColor = color
            layer.lineWidth = width
            layer.lineDashPattern = style.dash.isEmpty ? nil : style.dash.map { NSNumber(value: Double($0)) }
            layer.strokeEnd = timing.target
            let animation = CABasicAnimation(keyPath: "strokeEnd")
            animation.fromValue = timing.initial
            animation.toValue = timing.target
            animation.duration = timing.duration
            animation.timingFunction = ease
            strokes.addSublayer(layer)
            layer.add(animation, forKey: "link-shaft")
        }

        let fractions = (0...24).map { timing.initial + (timing.target - timing.initial) * CGFloat($0) / 24 }
        let heads = route.parameters(at: fractions).map { parameter in
            let prefix = route.prefix(parameter)
            let arrow = style.arrowSize.map { prefix.arrow(size: min($0, prefix.length * 0.62)) }
            return mapped(arrow ?? prefix.authoredArrow(unit: unit))
        }
        func animateHead(_ layer: CAShapeLayer) {
            layer.path = heads.last
            let animation = CAKeyframeAnimation(keyPath: "path")
            animation.values = heads
            animation.calculationMode = .linear
            animation.duration = timing.duration
            animation.timingFunction = ease
            strokes.addSublayer(layer)
            layer.add(animation, forKey: "link-tip")
        }

        if let halo = style.outline {
            animateShaft(shape(), color: halo.color, width: style.width + halo.width)
            let layer = shape()
            layer.fillColor = nil
            layer.strokeColor = halo.color
            layer.lineWidth = halo.width
            animateHead(layer)
        }
        animateShaft(shaft, color: style.color, width: style.width)
        let head = shape()
        head.fillColor = style.color
        animateHead(head)

        if !style.fadingRings.isEmpty {
            let rings = CGMutablePath()
            for rect in style.fadingRings { rings.addEllipse(in: rect) }
            let layer = shape()
            layer.path = mapped(rings)
            layer.fillColor = nil
            layer.strokeColor = style.color
            layer.lineWidth = max(1, unit * 0.026)
            layer.opacity = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = timing.initial
            fade.toValue = 0
            fade.duration = timing.duration
            fade.timingFunction = ease
            root.addSublayer(layer)
            layer.add(fade, forKey: "link-rings")
        }
        CATransaction.commit()
    }

    func remove() { root.removeFromSuperlayer() }
}
