// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

struct BoardCursorPresentation: Hashable {
    enum Body: Hashable {
        case arrow, hand, candidate, crosshair, pencil, ellipse, trash, hidden
    }

    enum Badge: Hashable {
        case bucket, ink, chain(strong: Bool), box
    }

    let body: Body
    var badge: Badge? = nil
    var tint: UInt32? = nil
}

final class BoardCursorRenderer {
    private static let ink = NSColor(srgbRed: 0.06, green: 0.09, blue: 0.13, alpha: 1)
    private static let badgeScale: CGFloat = 0.84
    private let cache = NSCache<CacheKey, NSCursor>()

    private final class CacheKey: NSObject {
        let presentation: BoardCursorPresentation

        init(_ presentation: BoardCursorPresentation) { self.presentation = presentation }
        override var hash: Int { presentation.hashValue }
        override func isEqual(_ object: Any?) -> Bool {
            (object as? CacheKey)?.presentation == presentation
        }
    }

    init() { cache.countLimit = 160 }
    private lazy var hidden = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1), flipped: true) { _ in true },
                                       hotSpot: .zero)

    func cursor(_ presentation: BoardCursorPresentation) -> NSCursor {
        switch (presentation.body, presentation.badge) {
        case (.hidden, _): return hidden
        case (.arrow, nil): return .arrow
        case (.hand, _): return .pointingHand
        default: break
        }
        let key = CacheKey(presentation)
        if let cached = cache.object(forKey: key) { return cached }
        let body = presentation.body
        let systemArrow = NSCursor.arrow
        let bodySize: CGSize
        let hotspot: CGPoint
        switch body {
        case .candidate:
            bodySize = CGSize(width: 12, height: 12)
            hotspot = CGPoint(x: 6, y: 6)
        case .crosshair:
            bodySize = CGSize(width: 17, height: 17)
            hotspot = CGPoint(x: 8.5, y: 8.5)
        case .ellipse:
            bodySize = CGSize(width: 17, height: 12)
            hotspot = CGPoint(x: 8.5, y: 6)
        case .pencil:
            bodySize = CGSize(width: 17, height: 17)
            hotspot = CGPoint(x: 2.5, y: 13.5)
        case .trash:
            bodySize = CGSize(width: 16, height: 18)
            hotspot = CGPoint(x: 8, y: 9)
        default:
            bodySize = systemArrow.image.size
            hotspot = systemArrow.hotSpot
        }

        let rgb = presentation.tint ?? 0x303841
        let tint = NSColor(cgColor: NativeBoardAppearance.cgColor(rgb | 0xff000000)) ?? Self.ink
        let badgeSize = 8 * Self.badgeScale
        let corner: CGPoint
        switch body {
        case .arrow:
            // The system image has transparent padding around the visible arrow.
            corner = CGPoint(x: hotspot.x + 8, y: hotspot.y + 8)
        case .candidate:
            corner = CGPoint(x: 8.5, y: 8.5)
        case .pencil:
            corner = CGPoint(x: 9, y: 8.5)
        case .crosshair:
            corner = CGPoint(x: 10.5, y: 10.5)
        case .ellipse:
            corner = CGPoint(x: 12, y: 8.5)
        default:
            corner = CGPoint(x: bodySize.width - 3.5, y: bodySize.height - 6)
        }
        let size = presentation.badge == nil ? bodySize : CGSize(
            width: max(bodySize.width, ceil(corner.x + badgeSize + 2)),
            height: max(bodySize.height, ceil(corner.y + badgeSize + 2))
        )
        let image = NSImage(size: size, flipped: true) { _ in
            let bodyRect = CGRect(origin: .zero, size: bodySize)
            switch body {
            case .candidate:
                Self.outline(NSBezierPath(ovalIn: bodyRect.insetBy(dx: 1.5, dy: 1.5)), color: Self.ink, width: 1.25)
            case .crosshair:
                let path = NSBezierPath()
                path.move(to: CGPoint(x: 2, y: hotspot.y))
                path.line(to: CGPoint(x: bodyRect.maxX - 2, y: hotspot.y))
                path.move(to: CGPoint(x: hotspot.x, y: 2))
                path.line(to: CGPoint(x: hotspot.x, y: bodyRect.maxY - 2))
                Self.outline(path, color: Self.ink, width: 1.3)
            case .ellipse:
                Self.outline(NSBezierPath(ovalIn: bodyRect.insetBy(dx: 2, dy: 2)), color: tint, width: 1.5)
            case .pencil:
                Self.drawPencil(tip: hotspot)
            case .trash:
                if let symbol = NSImage(systemSymbolName: "trash", accessibilityDescription: nil) {
                    Self.drawSymbol(symbol, in: bodyRect)
                } else {
                    systemArrow.image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
                }
            default:
                systemArrow.image.draw(in: bodyRect, from: .zero, operation: .sourceOver, fraction: 1,
                                       respectFlipped: true, hints: nil)
            }
            if let badge = presentation.badge { Self.drawBadge(badge, at: corner, tint: tint) }
            return true
        }
        let cursor = NSCursor(image: image, hotSpot: hotspot)
        cache.setObject(cursor, forKey: key)
        return cursor
    }

    private static func outline(_ path: NSBezierPath, color: NSColor, width: CGFloat) {
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = width + 1.4
        NSColor.white.setStroke()
        path.stroke()
        path.lineWidth = width
        color.setStroke()
        path.stroke()
    }

    private static func drawPencil(tip: CGPoint) {
        let path = NSBezierPath()
        path.move(to: tip)
        path.line(to: CGPoint(x: 4, y: 9))
        path.line(to: CGPoint(x: 11, y: 2))
        path.line(to: CGPoint(x: 14, y: 5))
        path.line(to: CGPoint(x: 7, y: 12))
        path.close()
        NSColor.white.setFill()
        path.fill()
        outline(path, color: ink, width: 1.15)

        let seams = NSBezierPath()
        seams.move(to: CGPoint(x: 4, y: 9))
        seams.line(to: CGPoint(x: 7, y: 12))
        seams.move(to: CGPoint(x: 9.7, y: 3.3))
        seams.line(to: CGPoint(x: 12.7, y: 6.3))
        ink.setStroke()
        seams.lineWidth = 0.9
        seams.stroke()
    }

    private static func drawSymbol(_ symbol: NSImage, in bounds: CGRect) {
        let configured: NSImage
        if #available(macOS 12.0, *) {
            configured = symbol.withSymbolConfiguration(.init(paletteColors: [ink])) ?? symbol
        } else {
            configured = symbol
        }
        let available = bounds.insetBy(dx: 2, dy: 2)
        let scale = min(available.width / configured.size.width, available.height / configured.size.height)
        let size = CGSize(width: configured.size.width * scale, height: configured.size.height * scale)
        let frame = CGRect(x: available.midX - size.width / 2, y: available.midY - size.height / 2,
                           width: size.width, height: size.height)
        func draw(_ image: NSImage, in frame: CGRect) {
            image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if #available(macOS 12.0, *), let keyline = symbol.withSymbolConfiguration(.init(paletteColors: [.white])) {
            let offset: CGFloat = 0.65
            for (x, y) in [(-offset, 0), (offset, 0), (0, -offset), (0, offset)] {
                draw(keyline, in: frame.offsetBy(dx: x, dy: y))
            }
        } else {
            let shadow = NSShadow()
            shadow.shadowColor = .white
            shadow.shadowBlurRadius = 1.4
            shadow.set()
        }
        draw(configured, in: frame)
    }

    private static func drawBadge(_ badge: BoardCursorPresentation.Badge, at origin: CGPoint, tint: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: badgeScale, y: badgeScale)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        let path = NSBezierPath()
        switch badge {
        case .bucket:
            path.move(to: point(0.8, 3))
            path.line(to: point(4.5, 0.9))
            path.line(to: point(7.2, 4.8))
            path.line(to: point(3.6, 7))
            path.close()
            outline(path, color: ink, width: 0.75)
            tint.setFill()
            path.fill()
            let handle = NSBezierPath()
            handle.move(to: point(2, 2.4))
            handle.curve(to: point(5.4, 2.15), controlPoint1: point(1.15, -0.1), controlPoint2: point(3.8, -0.4))
            handle.lineWidth = 0.8
            ink.setStroke()
            handle.stroke()
            NSBezierPath(ovalIn: CGRect(origin: point(6.7, 5.6), size: CGSize(width: 1.7, height: 1.7))).fill()
        case .ink:
            path.move(to: point(0.7, 3.2))
            path.curve(to: point(4.8, 1), controlPoint1: point(0.9, 1.4), controlPoint2: point(3.9, 2.4))
            path.curve(to: point(7.5, 4.5), controlPoint1: point(6.9, -0.3), controlPoint2: point(5.6, 3.5))
            path.curve(to: point(3.7, 7), controlPoint1: point(9, 5.6), controlPoint2: point(6.1, 7.4))
            path.curve(to: point(0.7, 3.2), controlPoint1: point(1.2, 8.4), controlPoint2: point(-0.3, 5.7))
            path.close()
            outline(path, color: .white, width: 0.65)
            tint.setFill()
            path.fill()
        case .chain(let strong):
            if strong {
                path.move(to: point(0.9, 4))
                path.line(to: point(7.1, 4))
            } else {
                path.move(to: point(0.9, 4))
                path.line(to: point(2.4, 4))
                path.move(to: point(5.6, 4))
                path.line(to: point(7.1, 4))
            }
            outline(path, color: tint, width: strong ? 2.5 : 1.65)
        case .box:
            path.move(to: point(0.9, 3.5))
            path.line(to: point(0.9, 0.9))
            path.line(to: point(3.5, 0.9))
            path.move(to: point(4.5, 7.1))
            path.line(to: point(7.1, 7.1))
            path.line(to: point(7.1, 4.5))
            outline(path, color: tint, width: 1.35)
        }
    }
}
