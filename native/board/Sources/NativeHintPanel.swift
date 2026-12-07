import AppKit
import QuartzCore
import SwiftUI

struct NativeBoardReadingArea<Canvas: View>: View {
    @ObservedObject var model: NativeBoardModel
    @ObservedObject var hintWindow: NativeHintWindowController
    let restoreBoardFocus: () -> Void
    let boardFallback: (NSEvent, Bool) -> Bool
    var loadingPuzzle = false
    @ViewBuilder let canvas: () -> Canvas
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var measurements = NativeHintTextMeasurements()
    @State private var previous: Target?
    @State private var travel: NativeHintBoardTravel?
    @State private var pathHeight: CGFloat?

    private struct Target: Equatable {
        let showing: Bool
        let tab: NativeTechniqueTab?
        let shift: CGFloat
        let cellWidth: CGFloat
        let windowOffset: CGFloat
        let reduceMotion: Bool
    }

    private struct Sizing: Equatable {
        let size: CGSize
        let readingID: UUID?
        let separatedBoxes: Bool
        let tab: NativeTechniqueTab?
        let listHeight: CGFloat?

        var open: Bool { readingID != nil || tab != nil }

        func layout(at size: CGSize, reading: NativeHintReading?, measurements: NativeHintTextMeasurements) -> NativeHintLayout {
            NativeHintLayout(size: size, open: open, separatedBoxes: separatedBoxes) { width, height in
                if let reading {
                    return measurements.completedHeight(for: reading, panelWidth: width) <= NativeHintTextMeasurements.capacity(for: height)
                }
                return listHeight.map { $0 <= height } ?? false
            }
        }
    }

    private var hintShowing: Bool {
        !loadingPuzzle && !model.choosingTechnique && model.isHintDrawerAvailable && !model.hintDrawerCollapsed
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let reading = hintShowing ? model.visibleReading : nil
            let separatedBoxes = model.generalOptions.drawMode == 0
            let tab = model.choosingTechnique && !loadingPuzzle ? model.techniqueTab : nil
            let listHeight = tab == .path ? pathHeight : NativeTechniqueChooser.fittingHeight(for: model)
            let sizing = Sizing(size: size, readingID: reading?.id, separatedBoxes: separatedBoxes,
                                tab: tab, listHeight: listHeight)
            let layout = sizing.layout(at: size, reading: reading, measurements: measurements)
            let target = Target(showing: sizing.open, tab: tab, shift: layout.boardShift,
                cellWidth: layout.cellWidth, windowOffset: hintWindow.centerOffset, reduceMotion: reduceMotion)
            Group {
                if #available(macOS 12, *) {
                    TimelineView(.animation(paused: travel == nil)) { context in
                        scene(size: size, layout: layout, target: target, reading: reading, time: context.date)
                    }
                } else {
                    LegacyHintTimeline(active: travel != nil) { time in
                        scene(size: size, layout: layout, target: target, reading: reading, time: time)
                    }
                }
            }
            .onAppear { previous = target; updateWindow(sizing) }
            .onChange(of: target) { updateMotion($0, now: Date()) }
            .onChange(of: sizing) { updateWindow($0) }
        }
        .onPreferenceChange(NativeSolutionPathHeight.self) { pathHeight = $0 }
        .onDisappear { hintWindow.clear() }
    }

    private func scene(size: CGSize, layout: NativeHintLayout, target: Target,
                       reading: NativeHintReading?, time: Date) -> some View {
        let shift = presentedShift(target, time: time)
        let board = CGRect(origin: CGPoint(x: -shift, y: 0), size: size)
        let overlap = layout.centeredGrid.offsetBy(dx: -shift, dy: 0).intersection(layout.panel).width
        let picture = target.showing || shift != 0 ? model.frame : nil
        let background = picture.map(NativeHintBackdrop.boardBackground)
        return ZStack(alignment: .topLeading) {
            canvas().frame(width: board.width, height: board.height)
                .position(x: board.midX, y: board.midY)
            if target.showing, let picture {
                let visible = layout.exceedsOverlapLimit || overlap <= layout.overlapLimit
                let backdrop = overlap > 0
                    ? NativeHintBackdrop(picture: picture, size: size, card: layout.panel, shift: shift) : nil
                Group {
                    if reading != nil {
                        NativeHintPanel(model: model, width: layout.panel.width, height: layout.panel.height,
                            pointerActive: !model.hint.isKeyHeld, restoreBoardFocus: restoreBoardFocus)
                    } else {
                        NativeTechniqueChooser(model: model, width: layout.panel.width,
                                               restoreBoardFocus: restoreBoardFocus, boardFallback: boardFallback)
                    }
                }
                .readingSurface(backdrop: backdrop)
                .frame(width: layout.panel.width, height: layout.panel.height, alignment: .topLeading)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(reading == nil ? "native-technique-drawer" : "native-hint-drawer")
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
                .position(x: layout.panel.midX, y: layout.panel.midY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Color(background ?? NSColor.windowBackgroundColor))
        .clipped()
    }

    private func updateWindow(_ sizing: Sizing) {
        guard sizing.open else { hintWindow.clear(); return }
        let measurements = measurements
        hintWindow.update(area: sizing.size) { [weak model] size in
            guard let model, !model.reviewing, sizing.separatedBoxes == (model.generalOptions.drawMode == 0) else { return nil }
            if let tab = sizing.tab {
                guard model.choosingTechnique, model.techniqueTab == tab else { return nil }
                return sizing.layout(at: size, reading: nil, measurements: measurements)
            }
            guard !model.choosingTechnique, model.isHintDrawerAvailable, !model.hintDrawerCollapsed,
                  let reading = model.visibleReading, reading.id == sizing.readingID else { return nil }
            return sizing.layout(at: size, reading: reading, measurements: measurements)
        }
    }

    private func shouldStartTravel(from old: Target, to new: Target) -> Bool {
        old.showing != new.showing || old.tab != new.tab || (new.showing && old.windowOffset != new.windowOffset)
    }

    private func presentedShift(_ target: Target, time: Date) -> CGFloat {
        guard !target.reduceMotion else { return target.shift }
        if let previous, shouldStartTravel(from: previous, to: target) {
            let start = (travel?.shift(at: time) ?? previous.shift) + target.windowOffset - previous.windowOffset
            if abs(start - target.shift) >= max(24, target.cellWidth / 2) { return start }
        }
        return travel?.shift(at: time) ?? target.shift
    }

    private func updateMotion(_ target: Target, now: Date) {
        let old = previous
        previous = target
        guard let old, !target.reduceMotion else { travel = nil; return }
        let current = (travel?.shift(at: now) ?? old.shift) + target.windowOffset - old.windowOffset
        let next: NativeHintBoardTravel?
        if shouldStartTravel(from: old, to: target) {
            next = .forToggle(from: current, to: target.shift, cellWidth: target.cellWidth,
                              showing: target.showing, reduceMotion: target.reduceMotion, now: now)
        } else if let travel, travel.to != target.shift, travel.end > now {
            next = NativeHintBoardTravel(from: current, to: target.shift, start: now, duration: travel.end.timeIntervalSince(now))
        } else {
            return
        }
        travel = next
        if let next {
            DispatchQueue.main.asyncAfter(deadline: .now() + next.duration) {
                if travel == next { travel = nil }
            }
        }
    }
}

private struct LegacyHintTimeline<Content: View>: View {
    let active: Bool
    let content: (Date) -> Content
    @State private var time = Date()
    @State private var timer: Timer?

    var body: some View {
        content(time)
            .onAppear { run(active) }
            .onChange(of: active, perform: run)
            .onDisappear { run(false) }
    }

    private func run(_ active: Bool) {
        timer?.invalidate()
        timer = nil
        time = Date()
        guard active else { return }
        let next = Timer(timeInterval: 1 / 60, repeats: true) { _ in time = Date() }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }
}

final class NativeHintTextMeasurements: ObservableObject {
    static let panelPadding: CGFloat = 14
    static let textInset = NSSize(width: 2, height: 8)
    private var identity: (UUID, Int)?
    private var text: NSAttributedString?
    private var heights: [CGFloat: CGFloat] = [:]

    static func capacity(for panelHeight: CGFloat) -> CGFloat { max(38, panelHeight - 156) }

    func completedHeight(for reading: NativeHintReading, panelWidth: CGFloat) -> CGFloat {
        var complete = reading
        complete.index = complete.stages.count - 1
        return height(for: complete, panelWidth: panelWidth)
    }

    func height(for reading: NativeHintReading, panelWidth: CGFloat) -> CGFloat {
        if identity?.0 != reading.id || identity?.1 != reading.index {
            identity = (reading.id, reading.index)
            text = HintReadingText.textForMeasurement(reading)
            heights.removeAll(keepingCapacity: true)
        }
        if let height = heights[panelWidth] { return height }
        let height = Self.height(of: text ?? NSAttributedString(string: ""), width: panelWidth - 2 * Self.panelPadding)
        heights[panelWidth] = height
        return height
    }

    static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(containerSize: CGSize(width: max(1, width - 2 * textInset.width),
                                                             height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        let extraLine = layout.extraLineFragmentTextContainer === container ? layout.extraLineFragmentRect.maxY : 0
        let bottom = max(layout.usedRect(for: container).maxY, extraLine)
        return max(28, ceil(bottom) + 2 * Self.textInset.height)
    }
}

private extension View {
    func readingSurface(backdrop: NativeHintBackdrop?) -> some View {
        modifier(NativeReadingSurface(backdrop: backdrop))
    }
}

private struct NativeReadingSurface: ViewModifier {
    let backdrop: NativeHintBackdrop?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovered = false
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    func body(content: Content) -> some View {
        content.background(readingBackground)
            .contentShape(shape)
            .onHover { hovered = $0 }
            .overlay(shape.strokeBorder(Color(NSColor.separatorColor), lineWidth: 1).allowsHitTesting(false))
            .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 3)
            // Catch clicks on blank padding behind the controls and selectable text.
            .background(shape.fill(Color.clear).contentShape(shape).onTapGesture { })
    }

    @ViewBuilder private var readingBackground: some View {
        let color = Color(NSColor.windowBackgroundColor)
        if let backdrop, !reduceTransparency {
            let tint = backdrop.tint(darkAppearance: colorScheme == .dark, hovered: hovered)
            GeometryReader { geometry in
                NativeHintBackdropView(backdrop: backdrop)
                    .frame(width: geometry.size.width + 24, height: geometry.size.height + 24)
                    .blur(radius: hovered ? 3.2 : 1.35, opaque: true)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    .overlay(shape.fill(color.opacity(tint)))
                    .clipShape(shape)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else {
            shape.fill(color)
        }
    }

}

struct NativeHintPanel: View {
    @ObservedObject var model: NativeBoardModel
    let width: CGFloat
    let height: CGFloat
    let pointerActive: Bool
    let restoreBoardFocus: () -> Void
    @State private var disclosedReading: UUID?

    private var techniqueName: String? {
        guard let reading = model.visibleReading else { return nil }
        return model.knownTechnique?.name ?? (reading.isFinal || reading.id == disclosedReading ? reading.step.technique.name : nil)
    }

    var body: some View { contents }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if model.canReturnToTechniqueChooser {
                    Button {
                        model.returnToTechniqueChooser()
                    } label: {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(WorkbenchControlStyle())
                    .accessibilityLabel("返回技巧列表").help("返回技巧列表")
                    .accessibilityIdentifier("native-hint-return-to-techniques")
                } else {
                    Image(systemName: "lightbulb").font(.headline).foregroundColor(.accentColor)
                        .accessibilityHidden(true)
                }
                Text(techniqueName ?? model.visibleReading?.current.title ?? "提示")
                    .font(.headline).foregroundColor(Color(NSColor.labelColor))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("native-hint-heading")
                Spacer(minLength: 0)
                if let reading = model.visibleReading {
                    if techniqueName == nil {
                        Button { disclosedReading = reading.id } label: {
                            Image(systemName: "eye").frame(width: 22, height: 22)
                        }.buttonStyle(WorkbenchControlStyle())
                            .accessibilityLabel("显示技巧名").help("显示技巧名")
                            .accessibilityIdentifier("native-hint-reveal-name")
                    }
                    Text("\(reading.index + 1) / \(reading.stages.count)").font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                        .accessibilityLabel("第 \(reading.index + 1) 档，共 \(reading.stages.count) 档")
                    if !reading.current.references.isEmpty {
                        Button(action: model.toggleHintNavigatorHold) {
                            Image(systemName: "eye.circle").frame(width: 22, height: 22)
                        }
                        .buttonStyle(WorkbenchControlStyle(selected: model.hint.previewIndex != nil))
                        .accessibilityLabel("预览提示引用")
                        .accessibilityIdentifier("native-hint-reference-preview")
                        .help("滚动浏览本档引用。点按保持或取消保持。")
                        .onHover(perform: model.setHintNavigatorActive)
                        .background(InstanceWheelArea(move: model.browseHintReferences,
                             enabled: model.canBrowseHintReferences, unmodifiedOnly: true)
                            .id(reading.index).id(reading.id))
                        .disabled(model.interruptedReading != nil)
                    }
                }
                Button {
                    model.setHintDrawerCollapsed(true)
                    restoreBoardFocus()
                } label: {
                    Image(systemName: "minus").foregroundColor(Color(NSColor.labelColor))
                        .frame(width: 22, height: 22)
                }.buttonStyle(WorkbenchControlStyle())
                    .accessibilityLabel("收起提示").accessibilityIdentifier("native-hint-collapse")
                    .help("暂时收起。点顶部提示按钮返回这一档")
                Button {
                    model.closeHint()
                    restoreBoardFocus()
                } label: {
                    Image(systemName: "xmark").foregroundColor(Color(NSColor.labelColor))
                        .frame(width: 22, height: 22)
                }.buttonStyle(WorkbenchControlStyle())
                    .accessibilityLabel("关闭提示").accessibilityIdentifier("native-hint-close")
                    .help("关闭提示（Esc）")
            }

            if let reading = model.visibleReading {
                if let name = techniqueName {
                    let stage = reading.isFinal ? (reading.answerDiagram.alsSummary ?? "完整理由与结果")
                        : (reading.current.title == name ? nil : reading.current.title)
                    let detail = [stage, model.knownTechniqueInstance].compactMap { $0 }
                    if !detail.isEmpty {
                        Text(detail.joined(separator: "　")).font(.subheadline).lineLimit(1)
                    }
                }
                if let status = model.transcriptionStatus { Text(status).font(.callout) }
                NativeHintBody(model: model, reading: reading, pointerActive: pointerActive,
                    restoreBoardFocus: restoreBoardFocus)
                    .frame(minHeight: 0, maxHeight: .infinity)
                    .layoutPriority(-1)
                Divider()
                HStack(spacing: 8) {
                    Button("上一步") { model.moveHint(-1) }
                        .disabled(model.interruptedReading != nil || reading.index == 0)
                        .accessibilityIdentifier("native-hint-back")
                    Button { model.moveHint(1) } label: {
                        Text(LocalizedStringKey(model.interruptedReading == nil ? "下一步" : "复核提示"))
                    }
                    .disabled(model.hintRequestPending || (model.interruptedReading == nil && reading.isFinal))
                    .accessibilityIdentifier("native-hint-next")
                    Spacer(minLength: 0)
                    if !reading.isFinal && model.interruptedReading == nil && !model.transcribingChain {
                        Button("预览答案") {
                            model.moveHint(reading.stages.count - 1 - reading.index)
                            restoreBoardFocus()
                        }.disabled(model.hintRequestPending)
                            .accessibilityIdentifier("native-hint-answer")
                            .help("查看完整依据和待应用的结论")
                    } else {
                        Button(model.transcribingChain ? "确认转录" : "应用此步") {
                            model.applyHint(id: reading.id)
                            if !model.isHintDrawerAvailable { restoreBoardFocus() }
                        }.disabled(model.interruptedReading != nil || model.hasHeldPreview ||
                                   (!model.transcribingChain && !reading.step.hasBoardAuthority(on: model.progress.current.board)))
                            .accessibilityIdentifier("native-hint-apply")
                    }
                }
            }
        }
        .padding(.horizontal, NativeHintTextMeasurements.panelPadding)
        .padding(.vertical, 14)
        .frame(width: width, height: height, alignment: .topLeading)
    }

}

struct NativeHintBackdrop {
    let picture: BoardFrame
    let size: CGSize
    let card: CGRect
    let shift: CGFloat

    static func boardBackground(_ picture: BoardFrame) -> NSColor {
        NSColor(cgColor: picture.visual.rendered(picture.colorMode).color("defaultCellColor")) ?? .windowBackgroundColor
    }

    func tint(darkAppearance: Bool, hovered: Bool) -> Double {
        let background = Self.boardBackground(picture).usingColorSpace(.sRGB)
        let brightness = background.map { 0.2126 * $0.redComponent + 0.7152 * $0.greenComponent + 0.0722 * $0.blueComponent }
        guard let brightness, (brightness < 0.5) == darkAppearance else {
            return hovered ? 0.76 : darkAppearance ? 0.65 : 0.54
        }
        return hovered ? 0.62 : 0.20
    }
}

private struct NativeHintBackdropView: NSViewRepresentable {
    let backdrop: NativeHintBackdrop

    final class Surface: NSView {
        var backdrop: NativeHintBackdrop?
        override var isFlipped: Bool { true }
        override var isOpaque: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext, let backdrop else { return }
            context.setFillColor(backdrop.picture.visual.rendered(backdrop.picture.colorMode).color("defaultCellColor"))
            context.fill(bounds)
            context.translateBy(x: 12 - backdrop.shift - backdrop.card.minX, y: 12 - backdrop.card.minY)
            BoardPainter.draw(backdrop.picture, drag: nil, in: context,
                              bounds: CGRect(origin: .zero, size: backdrop.size), showsCoordinates: true)
        }
    }

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) {
        view.backdrop = backdrop
        view.needsDisplay = true
    }
}

struct NativeHintBody: NSViewRepresentable {
    let model: NativeBoardModel
    let reading: NativeHintReading
    let pointerActive: Bool
    let restoreBoardFocus: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let view = HintReadingText(frame: scroll.contentView.bounds)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.linkTextAttributes = [:]
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = NativeHintTextMeasurements.textInset
        view.setAccessibilityIdentifier("native-hint-body")
        view.setAccessibilityLabel("提示正文")
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? HintReadingText else { return }
        view.pointerActive = pointerActive
        view.reduceCardMotion = reduceMotion
        view.restoreBoardFocus = restoreBoardFocus
        view.show(reading, model: model)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        guard let text = scroll.documentView as? HintReadingText, scroll.window?.firstResponder === text
        else { return }
        text.restoreBoardFocus?()
    }
}

final class HintReadingText: NSTextView, NSTextViewDelegate {
    private struct ReferenceLink {
        let range: NSRange
        let stage: Int
        let index: Int
    }

    var restoreBoardFocus: (() -> Void)?
    var pointerActive = true
    var reduceCardMotion = false {
        didSet { if reduceCardMotion { stopCardMotion() } }
    }
    private weak var model: NativeBoardModel?
    private var readingID: UUID?
    private var stage = -1
    private var links: [ReferenceLink] = []
    private var relationLinks: [ReferenceLink] = []
    private var earlierStages: [(NSRange, Int)] = []
    private let pathOwner = UUID()
    private var pathBoard: NativeBoardSnapshot?
    private var pathStage: NativeHintStage?
    private var definitionBlocks: [(range: NSRange, earlier: Bool)] = []
    private var stageCards: [NSRange] = []
    private var measuredCards: (width: CGFloat, frames: [NSRect])?
    private var cardMotion: CardMotion?
    private var cancelCardFrames: (() -> Void)?
    private static let historyInset: CGFloat = 9
    private var tracking: NSTrackingArea?
    private var middleDown = false
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var ownedKeys = Set<UInt16>()
    private var boxHeld = false

    private struct CardImage {
        let image: NSImage
        let rect: NSRect

        func draw(offset: CGFloat, clippedTo clip: NSRect, opacity: CGFloat = 1) {
            let destination = rect.offsetBy(dx: 0, dy: offset)
            let visible = destination.intersection(clip)
            guard !visible.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: visible)
            image.draw(in: destination, from: .zero, operation: .sourceOver,
                       fraction: opacity, respectFlipped: true, hints: nil)
        }
    }

    private struct CardMotion {
        enum Direction {
            case drop(cut: CGFloat)
            case lift(CardImage)
        }

        let direction: Direction
        let fromStage: Int
        let start: TimeInterval
        let initial: CGFloat
        let distance: CGFloat
        let cards: CardImage

        var duration: TimeInterval {
            switch direction {
            case .drop: return 0.26
            case .lift: return 0.20
            }
        }

        func progress(at now: TimeInterval) -> CGFloat {
            CGFloat(min(1, max(0, (now - start) / duration)))
        }

        func position(at now: TimeInterval) -> CGFloat {
            let progress = progress(at: now)
            switch direction {
            case .drop:
                let remaining = 1 - progress * progress
                let travel = distance - initial
                // One curve preserves velocity through the small rebound.
                let rebound = min(0.9, 56 / max(1, travel))
                return distance + travel * remaining * remaining * (rebound - (1 + rebound) * remaining)
            case .lift:
                let remaining = 1 - progress
                return initial * remaining * remaining * (1 + 0.35 * remaining) / 1.35
            }
        }
    }

    @available(macOS 14.0, *)
    private final class CardDisplayTarget: NSObject {
        let tick: () -> Void
        init(tick: @escaping () -> Void) { self.tick = tick }
        @objc func displayTick(_ link: CADisplayLink) { tick() }
    }

    fileprivate static func attributedBody(_ stage: NativeHintStage, earlier: Bool = false,
                                           showDefinition: Bool = true, card: Bool = false) -> NSMutableAttributedString {
        let body = NSMutableAttributedString(string: stage.text, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: earlier ? NSColor.secondaryLabelColor : NSColor.labelColor
        ])
        if card {
            body.addAttribute(.paragraphStyle, value: cardParagraph(earlier: earlier),
                              range: NSRange(location: 0, length: body.length))
        }
        guard let definition = stage.definition else { return body }
        guard showDefinition else {
            body.deleteCharacters(in: definition.sectionRange)
            return body
        }
        let style = card ? cardParagraph(earlier: earlier, definition: true) : NSMutableParagraphStyle()
        if !card {
            style.firstLineHeadIndent = 25
            style.headIndent = 25
            style.tailIndent = -8
        }
        body.addAttribute(.paragraphStyle, value: style, range: definition.textRange)
        return body
    }

    private static func cardParagraph(earlier: Bool, definition: Bool = false) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        let inset: CGFloat = (earlier ? historyInset : 0) + 9
        style.headIndent = inset + (definition ? 21 : 0)
        style.firstLineHeadIndent = style.headIndent
        style.tailIndent = -(earlier ? historyInset : 0) - (definition ? 14 : 8)
        return style
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        stopCardMotion()
        guard let host = window else {
            if pathBoard != nil {
                DispatchQueue.main.async { [self] in if window == nil { clearHover() } }
            }
            return
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                    object: host, queue: .main) { [weak self] _ in
            self?.resetKeys()
            self?.clearHover()
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self = self, self.pathBoard == nil, let window = self.window,
                  event.window === window, window.isKeyWindow else { return event }
            let point = self.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let active = self.visibleRect.contains(point) && !self.isHiddenOrHasHiddenAncestor
                && window.firstResponder === self && window.attachedSheet == nil && self.model?.frozen == nil
            return self.handleAnnotationKey(event, point: point, active: active) ? nil : event
        }
    }

    private func resetKeys() {
        ownedKeys.removeAll()
        boxHeld = false
        middleDown = false
    }

    private func stopMonitoring() {
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor); keyMonitor = nil }
        if let observer = resignObserver { NotificationCenter.default.removeObserver(observer); resignObserver = nil }
        resetKeys()
    }

    deinit {
        cancelCardFrames?()
        stopMonitoring()
    }

    func handleAnnotationKey(_ event: NSEvent, point: NSPoint, active: Bool) -> Bool {
        let code = event.keyCode
        let letter = event.charactersIgnoringModifiers?.lowercased()
        if event.type == .keyUp {
            guard ownedKeys.remove(code) != nil else { return false }
            if letter == "s" { boxHeld = false }
            return true
        }
        guard event.type == .keyDown, event.modifierFlags.intersection([.command,.shift,.control]).isEmpty else { return false }
        if event.isARepeat { return ownedKeys.contains(code) }
        guard active, pointerActive, let id = readingID else { return false }
        if letter == "s" { boxHeld = true; ownedKeys.insert(code); return true }
        let hit = character(at: point).flatMap(referenceLink(at:))
        guard let letter = letter, let group = ["a","b","c","d"].firstIndex(of: letter),
              model?.annotateHint(id: id, stage: stage, reference: hit?.index, referenceStage: hit?.stage,
                whole: middleDown || event.modifierFlags.contains(.option), group: group, box: boxHeld) == true
            else { return false }
        ownedKeys.insert(code)
        return true
    }

    func show(_ reading: NativeHintReading, model: NativeBoardModel) {
        self.model = model
        delegate = self
        guard reading.id != readingID || stage != reading.index else { return }
        let previousStage = stage
        let now = CACurrentMediaTime()
        let canAnimate = reading.id == readingID && !reduceCardMotion && window?.isVisible == true
            && abs(reading.index - stage) == 1 && visibleRect.minY < 1
        let outgoing = canAnimate && reading.index < stage ? captureOutgoingCard(at: now) : nil
        var startingDrop: CGFloat = 0
        if let motion = activeCardMotion(at: now), reading.index > stage {
            switch motion.direction {
            case .lift where motion.fromStage == reading.index:
                startingDrop = motion.position(at: now)
            case .drop:
                startingDrop = min(0, motion.position(at: now) - motion.distance)
            default: break
            }
        }
        stopCardMotion()
        readingID = reading.id
        stage = reading.index
        let content = Self.content(reading)
        definitionBlocks = content.definitions
        links = content.links
        relationLinks = content.relationLinks
        earlierStages = content.earlierStages
        stageCards = content.cards
        measuredCards = nil
        textStorage?.setAttributedString(content.text)
        needsDisplay = true
        if let scroll = enclosingScrollView {
            // Scrolling to the first glyph skips the text inset and clips the
            // entering card once the document is taller than the viewport.
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        guard canAnimate else { return }
        if let (card, offset) = outgoing, let cards = snapshotCards(in: visibleRect) {
            startCardMotion(.init(direction: .lift(card), fromStage: previousStage,
                                  start: CACurrentMediaTime(), initial: offset, distance: 0, cards: cards))
        } else if stage > previousStage, let opening = cardOpening() {
            let initial = min(opening.distance, max(-0.55 * opening.distance, startingDrop))
            let viewport = visibleRect
            guard opening.distance <= viewport.height else { return }
            let raster = NSRect(x: viewport.minX, y: viewport.minY, width: viewport.width,
                                height: min(2 * viewport.height, viewport.height + opening.distance - initial))
            guard let cards = snapshotCards(in: raster) else { return }
            startCardMotion(.init(direction: .drop(cut: opening.cut), fromStage: previousStage,
                                  start: CACurrentMediaTime(), initial: initial,
                                  distance: opening.distance, cards: cards))
        }
    }

    func showPath(_ entry: NativeHintStage, board: NativeBoardSnapshot, model: NativeBoardModel) {
        self.model = model
        delegate = self
        guard pathBoard != board || pathStage?.text != entry.text || pathStage?.references != entry.references else { return }
        pathBoard = board
        pathStage = entry
        links = entry.textLinks.map { ReferenceLink(range: $0.0, stage: 0, index: $0.1) }
        relationLinks = entry.relationLinks.map { ReferenceLink(range: $0.0, stage: 0, index: $0.1) }
        textStorage?.setAttributedString(Self.pathText(entry))
    }

    private static func styleLink(_ text: NSMutableAttributedString, range: NSRange, target: String) {
        text.addAttributes([.foregroundColor: NSColor.linkColor,
                            .underlineStyle: NSUnderlineStyle.single.rawValue, .link: target], range: range)
    }

    static func pathText(_ entry: NativeHintStage) -> NSAttributedString {
        let body = attributedBody(entry)
        for (range, index) in entry.textLinks {
            styleLink(body, range: range, target: "hodoku-reference:0/\(index)")
        }
        return body
    }

    private static func content(_ reading: NativeHintReading) -> (
        text: NSAttributedString, definitions: [(range: NSRange, earlier: Bool)],
        links: [ReferenceLink], relationLinks: [ReferenceLink], earlierStages: [(NSRange, Int)], cards: [NSRange]
    ) {
        let attributed = attributedBody(reading.current, card: true)
        var cards = [NSRange(location: 0, length: attributed.length)]
        var definitions: [(range: NSRange, earlier: Bool)] = []
        var shownTerms = Set<String>()
        if let definition = reading.current.definition {
            shownTerms.insert(definition.term)
            definitions.append((definition.textRange, false))
        }
        var links = [ReferenceLink]()
        var relationLinks = [ReferenceLink]()
        func appendLinks(_ stage: NativeHintStage, index: Int, offset: Int, hiddenDefinition: NSRange? = nil) {
            func projected(_ hit: NSRange) -> NSRange? {
                var location = offset + hit.location
                if let hiddenDefinition {
                    if NSIntersectionRange(hit, hiddenDefinition).length != 0 { return nil }
                    if hit.location >= NSMaxRange(hiddenDefinition) { location -= hiddenDefinition.length }
                }
                return NSRange(location: location, length: hit.length)
            }
            for (hit, reference) in stage.textLinks {
                guard let range = projected(hit) else { continue }
                styleLink(attributed, range: range, target: "hodoku-reference:\(index)/\(reference)")
                if index != reading.index {
                    attributed.addAttribute(.foregroundColor, value: NSColor.linkColor.withAlphaComponent(0.74), range: range)
                }
                links.append(ReferenceLink(range: range, stage: index, index: reference))
            }
            for (hit, reference) in stage.relationLinks {
                guard let range = projected(hit) else { continue }
                relationLinks.append(ReferenceLink(range: range, stage: index, index: reference))
            }
        }
        appendLinks(reading.current, index: reading.index, offset: 0)
        var earlierStages: [(NSRange, Int)] = []
        let gap = NSAttributedString(string: "\n", attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize + 7)
        ])
        for index in reading.stages.indices.prefix(reading.index).reversed() {
            let previous = reading.stages[index]
            attributed.append(NSAttributedString(string: "\n"))
            attributed.append(gap)
            let title = "第 \(index + 1) 档　" + previous.title
            let heading = NSRange(location: attributed.length, length: (title as NSString).length)
            earlierStages.append((heading, index))
            attributed.append(NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
                .paragraphStyle: cardParagraph(earlier: true)
            ]))
            styleLink(attributed, range: heading, target: "hodoku-stage:\(index)")
            attributed.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: heading)
            attributed.append(NSAttributedString(string: "\n"))
            let showDefinition = previous.definition.map { shownTerms.insert($0.term).inserted } ?? true
            let offset = attributed.length
            if showDefinition, let range = previous.definition?.textRange {
                definitions.append((NSRange(location: offset + range.location, length: range.length), true))
            }
            attributed.append(attributedBody(previous, earlier: true, showDefinition: showDefinition, card: true))
            appendLinks(previous, index: index, offset: offset,
                        hiddenDefinition: showDefinition ? nil : previous.definition?.sectionRange)
            cards.append(NSRange(location: heading.location, length: attributed.length - heading.location))
        }
        return (attributed, definitions, links, relationLinks, earlierStages, cards)
    }

    static func textForMeasurement(_ reading: NativeHintReading) -> NSAttributedString {
        content(reading).text
    }

    private func startCardMotion(_ motion: CardMotion) {
        cardMotion = motion
        let tick = { [weak self] in
            guard let self, let motion = self.cardMotion else { return }
            if motion.progress(at: CACurrentMediaTime()) >= 1 { self.stopCardMotion() }
            else { self.setNeedsDisplay(self.visibleRect) }
        }
        if #available(macOS 14.0, *) {
            let target = CardDisplayTarget(tick: tick)
            let link = displayLink(target: target, selector: #selector(CardDisplayTarget.displayTick(_:)))
            link.add(to: .main, forMode: .common)
            cancelCardFrames = { link.invalidate() }
        } else {
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { _ in tick() }
            RunLoop.main.add(timer, forMode: .common)
            cancelCardFrames = { timer.invalidate() }
        }
        setNeedsDisplay(visibleRect)
    }

    private func stopCardMotion() {
        guard cardMotion != nil else { return }
        cancelCardFrames?()
        cancelCardFrames = nil
        cardMotion = nil
        setNeedsDisplay(visibleRect)
    }

    private func activeCardMotion(at now: TimeInterval) -> CardMotion? {
        guard let motion = cardMotion, motion.progress(at: now) < 1 else { return nil }
        return motion
    }

    private func cardOpening() -> (cut: CGFloat, distance: CGFloat)? {
        let frames = cardFrames()
        guard frames.count > 1 else { return nil }
        return ((frames[0].maxY + frames[1].minY) / 2, frames[1].minY - frames[0].minY)
    }

    private func snapshotCards(in area: NSRect) -> CardImage? {
        let rect = area.intersection(bounds)
        guard !rect.isEmpty, let pixels = bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        cacheDisplay(in: rect, to: pixels)
        let image = NSImage(size: rect.size)
        image.addRepresentation(pixels)
        return CardImage(image: image, rect: rect)
    }

    private func captureOutgoingCard(at now: TimeInterval) -> (CardImage, CGFloat)? {
        guard let opening = cardOpening() else { return nil }
        var top: CGFloat = 0
        var cut = opening.cut
        var distance = opening.distance
        if let motion = activeCardMotion(at: now) {
            switch motion.direction {
            case .drop:
                distance = max(0, min(distance, motion.position(at: now)))
                cut += distance - opening.distance
            case .lift:
                top = motion.position(at: now)
                cut += top
                distance += top
            }
        }
        guard cut - top > 1, distance > 1, distance <= visibleRect.height,
              let card = snapshotCards(in: NSRect(x: 0, y: top, width: bounds.width, height: cut - top)
                .intersection(visibleRect)) else { return nil }
        return (card, distance)
    }

    private func cardFrames() -> [NSRect] {
        guard !stageCards.isEmpty, let layout = layoutManager, let container = textContainer else { return [] }
        let width = container.containerSize.width
        if let measuredCards, measuredCards.width == width { return measuredCards.frames }
        layout.ensureLayout(for: container)
        let frames = stageCards.enumerated().compactMap { index, range -> NSRect? in
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return nil }
            let first = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let last = layout.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            let inset: CGFloat = index == 0 ? 1 : Self.historyInset + 1
            return NSRect(x: inset, y: textContainerOrigin.y + first.minY - 5,
                          width: max(1, bounds.width - 2 * inset), height: last.maxY - first.minY + 10)
        }
        measuredCards = (width, frames)
        return frames
    }

    override func draw(_ dirtyRect: NSRect) {
        let now = CACurrentMediaTime()
        guard let motion = activeCardMotion(at: now), visibleRect.minY < 1,
              abs(motion.cards.rect.width - bounds.width) < 1 else { super.draw(dirtyRect); return }
        let position = motion.position(at: now)
        let scale = window?.backingScaleFactor ?? 1
        func pixelAligned(_ offset: CGFloat) -> CGFloat { (offset * scale).rounded() / scale }
        switch motion.direction {
        case let .drop(cut):
            let offset = pixelAligned(position - motion.distance)
            let split = max(0, cut + offset)
            var top = dirtyRect
            top.size.height = max(0, min(cut, split, dirtyRect.maxY) - dirtyRect.minY)
            motion.cards.draw(offset: 0, clippedTo: top)
            let historyY = max(split, dirtyRect.minY)
            let history = NSRect(x: dirtyRect.minX, y: historyY, width: dirtyRect.width,
                                 height: max(0, dirtyRect.maxY - historyY))
            motion.cards.draw(offset: offset, clippedTo: history)
            if offset > 0 { drawCord(from: cut, to: cut + offset, in: dirtyRect) }
        case let .lift(card):
            let rise = pixelAligned(position)
            motion.cards.draw(offset: rise, clippedTo: dirtyRect)
            let offset = pixelAligned(position - motion.initial)
            let opacity = 1 - motion.progress(at: now)
            card.draw(offset: offset, clippedTo: dirtyRect, opacity: opacity)
            if let first = cardFrames().first {
                drawCord(from: card.rect.maxY + offset, to: first.minY + rise, in: dirtyRect, opacity: opacity)
            }
        }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawCards(in: rect)
        guard !definitionBlocks.isEmpty, let layout = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        let accent = NSColor.controlAccentColor
        let symbol = NSImage(systemSymbolName: "lightbulb", accessibilityDescription: nil)
        let size = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        let bulb: NSImage?
        if #available(macOS 12.0, *) {
            bulb = symbol?.withSymbolConfiguration(size.applying(.init(paletteColors: [accent])))
        } else {
            bulb = symbol?.withSymbolConfiguration(size)
        }
        for definition in definitionBlocks {
            let left = origin.x + container.lineFragmentPadding + (definition.earlier ? Self.historyInset : 0) + 3
            let width = bounds.width - left - 8 - (definition.earlier ? Self.historyInset : 0)
            guard width > 25 else { continue }
            let glyphs = layout.glyphRange(forCharacterRange: definition.range, actualCharacterRange: nil)
            guard glyphs.length > 0 else { continue }
            let first = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            let last = layout.lineFragmentRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
            let box = NSRect(x: left, y: origin.y + first.minY - 3,
                             width: width, height: last.maxY - first.minY + 6)
            guard box.intersects(rect) else { continue }
            accent.withAlphaComponent(definition.earlier ? 0.055 : 0.09).setFill()
            NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
            accent.withAlphaComponent(definition.earlier ? 0.38 : 0.68).setFill()
            let rule = NSRect(x: box.minX, y: box.minY + 3, width: 2, height: box.height - 6)
            NSBezierPath(roundedRect: rule, xRadius: 1, yRadius: 1).fill()
            if let bulb = bulb {
                let icon = NSRect(x: box.minX + 8, y: origin.y + first.midY - bulb.size.height / 2,
                                  width: bulb.size.width, height: bulb.size.height)
                bulb.draw(in: icon, from: .zero, operation: .sourceOver,
                          fraction: definition.earlier ? 0.6 : 1, respectFlipped: true, hints: nil)
            }
        }
    }

    private func drawCord(from start: CGFloat, to end: CGFloat, in rect: NSRect, opacity: CGFloat = 1) {
        guard end > start else { return }
        let scale = window?.backingScaleFactor ?? 1
        let pixelWidth = 1 / scale
        let x = (bounds.midX * scale).rounded(.down) / scale
        let cord = NSRect(x: x, y: start, width: pixelWidth, height: end - start)
        guard cord.intersects(rect) else { return }
        NSColor.secondaryLabelColor.withAlphaComponent(0.54 * opacity).setFill()
        NSBezierPath(rect: cord).fill()
    }

    private func drawCards(in rect: NSRect) {
        let frames = cardFrames()
        let accent = NSColor.controlAccentColor
        for (above, below) in zip(frames, frames.dropFirst()) {
            drawCord(from: above.maxY - 0.5, to: below.minY + 0.5, in: rect)
        }
        for (index, frame) in frames.enumerated() where frame.intersects(rect) {
            let active = index == 0
            let shape = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5),
                                     xRadius: active ? 9 : 7, yRadius: active ? 9 : 7)
            NSColor.controlBackgroundColor.withAlphaComponent(active ? 0.88 : 0.52).setFill()
            shape.fill()
            if active {
                accent.withAlphaComponent(0.06).setFill()
                shape.fill()
            }
            (active ? accent.withAlphaComponent(0.30) : NSColor.separatorColor).setStroke()
            shape.lineWidth = 1
            shape.stroke()
        }
    }

    override func updateTrackingAreas() {
        if let old = tracking { removeTrackingArea(old) }
        super.updateTrackingAreas()
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .inVisibleRect, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    // NSLayoutManager clamps positions outside a line to its last glyph. Only a
    // glyph's own drawn rectangle may activate the corresponding board reference.
    private func character(at point: NSPoint) -> Int? {
        guard activeCardMotion(at: CACurrentMediaTime()) == nil, let layout = layoutManager, let container = textContainer else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = layout.glyphIndex(for: local, in: container)
        guard index < layout.numberOfGlyphs,
              layout.boundingRect(forGlyphRange: NSRange(location: index, length: 1), in: container).contains(local)
        else { return nil }
        return layout.characterIndexForGlyph(at: index)
    }

    private func referenceLink(at character: Int) -> ReferenceLink? {
        links.first { NSLocationInRange(character, $0.range) }
    }

    func reference(at point: NSPoint) -> Int? {
        character(at: point).flatMap(referenceLink(at:))?.index
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard activeCardMotion(at: CACurrentMediaTime()) == nil else { return }
        if event.clickCount == 1, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
           let character = character(at: convert(event.locationInWindow, from: nil)),
           let earlier = earlierStages.first(where: { NSLocationInRange(character, $0.0) })?.1,
           let model = model, model.reading?.id == readingID {
            model.moveHint(earlier - stage)
            return
        }
        super.mouseDown(with: event)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let earlier = earlierStages.first(where: { NSLocationInRange(charIndex, $0.0) })?.1,
           let model, model.reading?.id == readingID {
            model.moveHint(earlier - stage)
        } else {
            previewLink(at: charIndex)
        }
        return true
    }

    private func clearHover() {
        if let pathBoard { model?.solutionPathHover(nil, owner: pathOwner, board: pathBoard) }
        else if model?.reading?.id == readingID { model?.hintHover(nil) }
    }

    private func previewLink(at position: Int?, whole: Bool = false) {
        let hit = position.flatMap { character in
            relationLinks.first { NSLocationInRange(character, $0.range) } ?? referenceLink(at: character)
        }
        if let pathBoard, let pathStage {
            let reference = hit.map { pathStage.references[$0.index] }
            model?.solutionPathHover(reference, owner: pathOwner, board: pathBoard)
        } else if let model, model.reading?.id == readingID {
            let earlier = position.flatMap { index in earlierStages.first { NSLocationInRange(index, $0.0) }?.1 }
            if let hit {
                model.hintHover(hit.index, stage: hit.stage == stage ? nil : hit.stage)
            } else {
                model.hintHover(nil, stage: earlier, whole: earlier != nil || whole)
            }
        }
    }

    private func hover(_ event: NSEvent) {
        guard pointerActive, model?.hint.isKeyHeld != true, window?.attachedSheet == nil,
              NSApp.modalWindow == nil else { return }
        let p = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(p) else { clearHover(); return }
        previewLink(at: character(at: p), whole: middleDown || event.modifierFlags.contains(.option))
    }

    override func mouseMoved(with event: NSEvent) { hover(event) }
    override func mouseEntered(with event: NSEvent) { hover(event) }
    override func mouseExited(with event: NSEvent) { middleDown = false; clearHover() }
    override func flagsChanged(with event: NSEvent) { hover(event); super.flagsChanged(with: event) }
    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 { middleDown = true; hover(event) } else { super.otherMouseDown(with: event) }
    }
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { middleDown = false; hover(event) } else { super.otherMouseUp(with: event) }
    }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, pathBoard == nil { model?.focus(true, now: NativeBoardModel.now) }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted, pathBoard == nil { resetKeys(); model?.focus(false, now: NativeBoardModel.now) }
        return accepted
    }
    override func keyDown(with event: NSEvent) {
        guard pathBoard == nil else { super.keyDown(with: event); return }
        if event.keyCode == 53 {
            if !event.isARepeat {
                model?.escape()
                if model?.isHintDrawerAvailable == false { restoreBoardFocus?() }
            }
            return
        }
        if event.keyCode == 111, event.modifierFlags.intersection([.command,.control,.option,.shift]) == .command {
            if !event.isARepeat { model?.moveHint(1) }
            return
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.keyCode == 48, modifiers.isEmpty {
            if !event.isARepeat { model?.openTabHints() }
            return
        }
        guard modifiers.isDisjoint(with: [.command, .control, .option]),
              let model = model else { super.keyDown(with: event); return }
        if event.keyCode == 36 || event.keyCode == 76 {
            if !event.isARepeat, modifiers.isEmpty, let readingID {
                model.enterHintReading(id: readingID)
            }
        } else { super.keyDown(with: event) }
    }
    override func scrollWheel(with event: NSEvent) {
        guard pathBoard == nil else { super.scrollWheel(with: event); return }
        let delta = -Double(event.scrollingDeltaY) / (event.hasPreciseScrollingDeltas ? 10 : 1)
        if model?.wheel(delta, now: Int(event.timestamp * 1000)) != true { super.scrollWheel(with: event) }
    }
}
