// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

struct SettingsBoardExample {
    static let solution = "534678912672195348198342567859761423426853791713924856961537284287419635345286179".utf8.map { $0 - 48 }
    var frame: BoardFrame
    var first = 1
    var last = 12

    init(visual: NativeBoardAppearance, mode: BoardColorMode, general: NativeGeneralOptions) {
        frame = BoardFrame(page: BoardPage(), selected: nil, reference: nil, visual: visual, colorMode: mode, general: general)
        frame.general.showColorKu = false
        frame.general.showWrongValues = true
    }

    static func typography(visual: NativeBoardAppearance, mode: BoardColorMode, general: NativeGeneralOptions) -> Self {
        var example = Self(visual: visual, mode: mode, general: general)
        example.first = 1
        example.last = 4
        example.frame.page.board.setValue(4, at: 2)
        example.frame.answerDiagram = BoardAnswerDiagram(illustrating: [32: .premise])
        return example
    }

    static func color(_ key: String, index: Int, visual: NativeBoardAppearance,
                      mode: BoardColorMode, general: NativeGeneralOptions) -> Self {
        var example = Self(visual: visual, mode: mode, general: general)
        switch key {
        case "gridColor", "alternateCellColor":
            // R1C3 and R1C4 straddle the palace boundary.
            example.first = 2; example.last = 13
        case "innerGridColor":
            example.first = 0; example.last = 11
        case "defaultCellColor", "cellFixedValueColor", "candidateColor":
            example.first = 0; example.last = 11
        case "cellValueColor":
            example.frame.page.board.setValue(4, at: 2)
        case "wrongValueColor":
            example.first = 0; example.last = 11
            example.frame.page.board.setValue(5, at: 2)
        case "deviationColor":
            example.frame.page.board.setValue(1, at: 2)
            example.frame.solution = solution
        case "aktCellColor":
            example.frame.selected = 2
        case "possibleCellColor", "possibleFixedCellColor", "invalidCellColor":
            example.frame.digitFilter = NativeBoardSnapshot.bit(key == "possibleFixedCellColor" ? 3 : 4)
            example.frame.highlightingGivens = key == "possibleFixedCellColor"
            example.frame.inverseFilter = key == "invalidCellColor"
        case "arrowColor":
            example.frame.answerDiagram = BoardAnswerDiagram(illustrating: [24: .premise, 32: .fin],
                links: [.init(from: 24, to: 32, strong: true)])
        case "coloringColors":
            example.frame.page.marks = [
                BoardMark(cell: 1, digit: 0, color: index / 2, light: index % 2 == 1),
                BoardMark(cell: 2, digit: 4, color: index / 2, light: index % 2 == 1)
            ]
        case "colorKuColors":
            example.frame.general.showColorKu = true
            if index < 9 {
                example.frame.page.board.setValue(UInt8(index + 1), at: 2)
                example.frame.general.showWrongValues = false
            } else if index == 9 {
                example.frame.page.board.setValue(3, at: 2)
            } else {
                example.frame.page.board.setValue(1, at: 2)
                example.frame.solution = solution
            }
        default:
            let role: BoardAnswerDiagram.Role
            if key.hasPrefix("hintCandidateAls") { role = .als(index) }
            else if key.hasPrefix("hintCandidateCannibalistic") { role = .cannibalistic }
            else if key.hasPrefix("hintCandidateDelete") { role = .deletion }
            else if key.hasPrefix("hintCandidateEndoFin") { role = .endoFin }
            else if key.hasPrefix("hintCandidateFin") { role = .fin }
            else { role = .premise }
            example.frame.answerDiagram = BoardAnswerDiagram(illustrating: [24: role])
        }
        return example
    }
}

struct SettingsBoardPreview: NSViewRepresentable {
    let example: SettingsBoardExample

    func makeNSView(context: Context) -> Surface { Surface(example: example) }

    func updateNSView(_ view: Surface, context: Context) {
        view.example = example
        view.needsDisplay = true
    }

    final class Surface: NSView {
        var example: SettingsBoardExample
        override var isFlipped: Bool { true }

        init(example: SettingsBoardExample) {
            self.example = example
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: CGRect) {
            guard bounds.width > 0, bounds.height > 0, let context = NSGraphicsContext.current?.cgContext else { return }
            let board = CGRect(x: 0, y: 0, width: 470, height: 470)
            let geometry = BoardGeometry(bounds: board, separatedBoxes: example.frame.general.drawMode == 0)
            let crop = geometry.rect(example.first).union(geometry.rect(example.last)).insetBy(dx: -2.5, dy: -2.5)
            let scale = min(bounds.width / crop.width, bounds.height / crop.height)
            let viewport = CGRect(x: bounds.midX - crop.width * scale / 2, y: bounds.midY - crop.height * scale / 2,
                                  width: crop.width * scale, height: crop.height * scale)
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: viewport)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.saveGState()
            context.translateBy(x: viewport.minX - crop.minX * scale, y: viewport.minY - crop.minY * scale)
            context.scaleBy(x: scale, y: scale)
            BoardPainter.draw(example.frame, drag: nil, in: context, bounds: board)
            context.restoreGState()
            context.setBlendMode(.destinationIn)
            softenEdge(in: context, from: CGPoint(x: viewport.minX, y: viewport.midY),
                       to: CGPoint(x: viewport.maxX, y: viewport.midY), feather: 6, length: viewport.width)
            softenEdge(in: context, from: CGPoint(x: viewport.midX, y: viewport.minY),
                       to: CGPoint(x: viewport.midX, y: viewport.maxY), feather: 4, length: viewport.height)
            context.endTransparencyLayer()
        }
        private func softenEdge(in context: CGContext, from: CGPoint, to: CGPoint, feather: CGFloat, length: CGFloat) {
            let edge = min(0.25, feather / length)
            let clear = CGColor(gray: 1, alpha: 0)
            let opaque = CGColor(gray: 1, alpha: 1)
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(),
                colors: [clear, opaque, opaque, clear] as CFArray, locations: [0, edge, 1 - edge, 1]) else { return }
            context.drawLinearGradient(gradient, start: from, end: to,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

    }
}

struct SettingsTypographyHeader<Title: View>: View {
    let title: Title
    let width: CGFloat
    let visual: NativeBoardAppearance
    let general: NativeGeneralOptions
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let previewWidth = min(200, max(1, (width - 40) * 0.46))
        HStack(spacing: 10) {
            title.layoutPriority(1)
            Spacer(minLength: 0)
            SettingsBoardPreview(example: .typography(visual: visual,
                mode: scheme == .dark ? .dark : .light, general: general))
                .frame(width: previewWidth, height: previewWidth / 3.85)
                .accessibilityLabel("题面数字、填入数字、候选数、宫线及提示标记预览")
                .accessibilityIdentifier("settings-typography-preview")
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 2)
    }
}
