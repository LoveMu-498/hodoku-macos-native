import AppKit
import SwiftUI

struct CandidateBoardView: View {
    @ObservedObject var model: NativeBoardModel
    var boardChanged: ((NativeBoardSnapshot) -> Void)?
    var cancelSolutionCount: (() -> Void)?
    var showOperationToast: Bool
    var loadingPuzzle: Bool
    let saveExport: ((NativeBoardExport) -> Void)?
    let hintWindow: NativeHintWindowController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var boardFocus = HintDrawerFocus()
    @StateObject private var candidateEffects = BoardCandidateEffects()

    init(model: NativeBoardModel, boardChanged: ((NativeBoardSnapshot) -> Void)? = nil,
         cancelSolutionCount: (() -> Void)? = nil, showOperationToast: Bool = true,
         loadingPuzzle: Bool = false, saveExport: ((NativeBoardExport) -> Void)? = nil,
         hintWindow: NativeHintWindowController? = nil) {
        self.model = model
        self.boardChanged = boardChanged
        self.cancelSolutionCount = cancelSolutionCount
        self.showOperationToast = showOperationToast
        self.loadingPuzzle = loadingPuzzle
        self.saveExport = saveExport
        self.hintWindow = hintWindow ?? NativeHintWindowController()
    }

    var body: some View {
        Group {
            if model.reviewing {
                NativeReplayPanel(model: model).id(model.reviewIdentity)
            } else if model.canEdit || loadingPuzzle {
                boardBody
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    Text("无法打开原生进度").font(.headline)
                    if let problem = model.problem { Text(problem).multilineTextAlignment(.center) }
                    Button("重试", action: model.retry)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(Group {
            if showOperationToast, (model.reviewing || !model.canEdit), let message = model.operationMessage {
                NativeOperationToast(message: message, tone: model.operationMessageTone, identifier: model.operationMessageID)
                    .padding(12).allowsHitTesting(false)
            }
        }, alignment: .topTrailing)
        .onAppear { model.didEdit = boardChanged }
        .onChange(of: loadingPuzzle) { busy in
            if !busy, model.canEdit { boardFocus.restore() }
        }
    }

    private var boardBody: some View {
        let status = NativeBoardStatus(model: model)
        return VStack(spacing: 0) {
            NativeBoardInfoBar(model: model, status: status, restoreBoardFocus: boardFocus.restore)
                .opacity(model.writable ? 1 : 0)
                .overlay(GeometryReader { geometry in
                    if geometry.size.width >= 720 && !model.heldReturnPending {
                        operationMessage
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                            .padding(.trailing, 12)
                    }
                }.allowsHitTesting(cancelSolutionCount != nil))
            if let record = model.mergedInkLinkPreview {
                MergedInkLinkPreviewBar(basis: record.basis)
                Divider()
            }
            NativeBoardReadingArea(model: model, hintWindow: hintWindow,
                                   restoreBoardFocus: boardFocus.restore, boardFallback: boardFocus.handleSidebarFallback,
                                   loadingPuzzle: loadingPuzzle) {
                BoardSurface(model: model, focus: boardFocus, inputSuspended: loadingPuzzle, effects: candidateEffects)
                    .opacity(model.writable ? 1 : 0)
                    .overlay(Group {
                        if loadingPuzzle {
                            BlankBoardSurface(style: model.frame)
                                .transition(.opacity)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    })
                    .animation(reduceMotion ? nil : .timingCurve(0.2, 0, 0, 1, duration: 0.15), value: loadingPuzzle)
            }
            .overlay(GeometryReader { geometry in
                if geometry.size.width < 720 && !model.heldReturnPending {
                    operationMessage
                        .padding(.horizontal, 12).padding(.bottom, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }.allowsHitTesting(cancelSolutionCount != nil))
            .overlay(Group {
                let proposals = model.interactionChainSession.inkReview
                let inspection = model.inspectedInkLink
                if model.frozen == nil, !proposals.isEmpty || inspection != nil {
                    InkLinkReviewCard(model: model, records: proposals.isEmpty ? [inspection].compactMap { $0 } : proposals,
                                      confirming: !proposals.isEmpty, restoreBoardFocus: boardFocus.restore)
                        .padding(10)
                        .disabled(model.heldReturnPending)
                }
            }, alignment: .topTrailing)
            Divider()
            NativeBoardStatusBar(model: model, status: status, saveExport: saveExport, effects: candidateEffects,
                restoreHint: model.isHintDrawerAvailable && model.hintDrawerCollapsed
                    ? { model.setHintDrawerCollapsed(false) } : nil, restoreBoardFocus: boardFocus.restore)
                .background(Group {
                    if model.heldReturnPending { ReturnFooterBounds(focus: boardFocus) }
                })
                .opacity(model.writable ? 1 : 0)
            if let error = model.problem {
                HStack {
                    Text(error)
                    Spacer()
                    Button("重试", action: model.retry)
                }.padding(8)
            }
        }
        .overlay(BoardCandidateEffectAnchor(effects: candidateEffects).allowsHitTesting(false).accessibilityHidden(true))
        .onDisappear(perform: candidateEffects.clear)
    }

    @ViewBuilder private var operationMessage: some View {
        if showOperationToast, let search = model.hintSearchMessage {
            NativeOperationToast(message: search, tone: .neutral, identifier: "native-hint-searching", showsProgress: true)
                .allowsHitTesting(false)
        } else if showOperationToast, let cancel = cancelSolutionCount {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.65).frame(width: 14, height: 14)
                Text("正在检查解数…").font(.callout)
                Button("取消", action: cancel).buttonStyle(WorkbenchControlStyle())
            }.padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Color(NSColor.windowBackgroundColor)))
                .overlay(Capsule().strokeBorder(Color(NSColor.separatorColor)))
        } else if showOperationToast, let message = model.operationMessage,
                  model.operationMessageTone != .neutral || model.inkStartMergeOffers.isEmpty,
                  model.frozen == nil || model.operationMessageTone != .neutral {
            NativeOperationToast(message: message, tone: model.operationMessageTone, identifier: model.operationMessageID)
        }
    }

}

struct NativeOperationToast: View {
    @Environment(\.colorScheme) private var colorScheme
    let message: String
    let tone: NativeOperationMessageTone
    let identifier: String
    var cancel: (() -> Void)? = nil
    var showsProgress = false

    private var foreground: Color {
        switch tone {
        case .neutral: return .primary
        case .warning:
            return colorScheme == .dark ? Color(red: 1, green: 0.84, blue: 0.43)
                : Color(red: 0.47, green: 0.32, blue: 0)
        case .failure:
            return colorScheme == .dark ? Color(red: 1, green: 0.59, blue: 0.61)
                : Color(red: 0.65, green: 0.12, blue: 0.18)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if showsProgress {
                ProgressView().controlSize(.small)
                    .scaleEffect(0.8).frame(width: 14, height: 14)
                    .accessibilityHidden(true)
            }
            Text(message).font(.callout).foregroundColor(foreground).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let cancel {
                Button("取消", action: cancel).buttonStyle(WorkbenchControlStyle())
            }
        }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(Capsule().fill(Color(NSColor.windowBackgroundColor)))
            .overlay(Capsule().strokeBorder(Color(NSColor.separatorColor)))
            .shadow(color: .black.opacity(0.12), radius: 5, x: 0, y: 2)
            .accessibilityIdentifier(identifier)
    }
}

private final class HintDrawerFocus: ObservableObject {
    weak var canvas: BoardCanvas?
    weak var returnFooter: NSView?

    func handleSidebarFallback(_ event: NSEvent, unselected: Bool) -> Bool {
        canvas?.handleTechniqueFallback(event, unselected: unselected) == true
    }

    func restore() {
        guard let canvas = canvas, let window = canvas.window, window.attachedSheet == nil,
              !canvas.isHiddenOrHasHiddenAncestor else { return }
        window.makeFirstResponder(canvas)
    }
}

/// Tracks the laid-out footer in window coordinates, including during a resize.
private struct ReturnFooterBounds: NSViewRepresentable {
    let focus: HintDrawerFocus
    final class BoundsView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> BoundsView {
        let view = BoundsView()
        view.setAccessibilityElement(false)
        focus.returnFooter = view
        return view
    }
    func updateNSView(_ view: BoundsView, context: Context) {}
}

private struct BlankBoardSurface: NSViewRepresentable {
    let style: BoardFrame

    final class Surface: NSView {
        var placeholder: BoardFrame?
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext, let placeholder else { return }
            BoardPainter.draw(placeholder, drag: nil, in: context, bounds: bounds, showsCoordinates: true)
        }
    }

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.placeholder = BoardFrame(page: BoardPage(board: .blank), visual: style.visual,
                                     colorMode: style.colorMode, general: style.general, showCandidates: false)
        view.needsDisplay = true
    }
}

private struct BoardSurface: NSViewRepresentable {
    @ObservedObject var model: NativeBoardModel
    let focus: HintDrawerFocus
    let inputSuspended: Bool
    let effects: BoardCandidateEffects
    func makeNSView(context: Context) -> BoardCanvas {
        let canvas = BoardCanvas(model: model, effects: effects)
        canvas.returnFooterBounds = { [weak focus] in focus?.returnFooter }
        focus.canvas = canvas
        canvas.inputSuspended = inputSuspended
        return canvas
    }
    func updateNSView(_ nsView: BoardCanvas, context: Context) {
        nsView.inputSuspended = inputSuspended
        nsView.refresh()
    }
}

final class BoardCanvas: NSView {
    fileprivate var returnFooterBounds: (() -> NSView?)?
    private let model: NativeBoardModel
    private let effects: BoardCandidateEffects
    private var attemptID: String?
    private let cursorRenderer = BoardCursorRenderer()
    private let chainLayoutCache = BoardPainter.ChainLayoutCache()
    private let inkMotion = BoardInkMotion()
    private var boardCursor: (appearance: BoardCursorPresentation, cursor: NSCursor)?
    private var boxAddition: BoxAdditionFeedback?
    private var digitMotion: BoardDigitMotion?
    private enum MovingLink {
        case adding(BoardChainMotion.Change)
        case removing(BoardChainMotion.Edge, invalid: Bool)
        case reviewing(InkLinkBasis, retreating: Bool)
    }
    private struct LinkMotion {
        let id = UUID()
        let link: MovingLink
        let route: ChainToolRoute
        let timing: BoardChainMotion.Timing
        let geometry: BoardGeometry
        let area: CGRect
    }
    private var linkMotion: LinkMotion?
    private var animatedLink: (id: UUID, layers: BoardLinkLayers)?
    private var lastLinkFrame: BoardFrame?
    private var lastLinkReview: InkLinkRecord?
    private var lastChainAddition: TimeInterval?
    private var hintSweep: (relation: NativeProofRelation, geometry: BoardGeometry, id: UUID, layers: BoardLinkLayers?)?
    private var boardMotionTimer: Timer?
    private var inkPreviewTimer: Timer?
    private var boxKeyTimer: Timer?
    private var sampledBoxKeyDown = false
    private var boxKeyCode: CGKeyCode?
    private var inkPreviewAmount: CGFloat = 0
    private var inkPreviewTarget: CGFloat = 0
    private var lastInkProjection: InkPreviewProjection?
    private var cursorTracking: NSTrackingArea?
    private var savedMouseCoalescing: Bool?
    private var sidebarKeyMonitor: Any?
    private var heldHintKey: UInt16?
    private var sharedReviewKey: UInt16?
    private var sharedHouseKey: UInt16?
    private enum SidebarKey {
        case tool(BoardTool), palette(Int)
    }
    private var sidebarKeys = [UInt16: SidebarKey]()
    private var holdingHouseKey = false
    private var keyboardHouse: BoardHouse?
    private var heldCoordinate: BoardHouse?
    private var hoveredCoordinate: BoardHouse?
    private var houseWheelRemainder: CGFloat = 0
    private var discardHouseMomentum = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    private var geometry: BoardGeometry {
        BoardGeometry(bounds: bounds, separatedBoxes: model.generalOptions.drawMode == 0, showsCoordinates: true)
    }
    var inputSuspended = false
    private var canPreviewHouse: Bool {
        !inputSuspended && !model.heldReturnPending && model.canEdit && model.frozen == nil && window?.attachedSheet == nil
    }
    private var displayFrame: BoardFrame {
        var frame = model.interactionFrame
        if frame.activeTool == .ink && model.frozen == nil && !model.inHeldHypothesis {
            frame.inkPreviewAmount = inkPreviewAmount
            if let projection = frame.inkProjection {
                lastInkProjection = projection
            } else if inkPreviewAmount > 0 {
                frame.fadingInkProjection = lastInkProjection
            }
        }
        let offers = model.inkStartMergeOffers
        if !inputSuspended, !model.inHeldHypothesis, offers.count == 1 { frame.inkStartMergePreview = offers[0].result }
        if canPreviewHouse {
            frame.housePreview = heldCoordinate ?? keyboardHouse
            if let filters = model.candidateFilterPreview {
                frame.digitFilter = filters.digits
                frame.countFilters = filters.counts
                frame.inverseFilter = filters.inverse
                frame.filterPriority = filters.preferred
                frame.filterPreviewing = model.candidateFilterPreviewLabeled
            }
        }
        return frame
    }

    init(model: NativeBoardModel, effects: BoardCandidateEffects) {
        self.model = model
        self.effects = effects
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("数独棋盘")
        setAccessibilityIdentifier("native-board")
        model.didCommitBoardDigits = { [weak self] before, removals, source in
            self?.showDigitMotion(before: before, explicitRemovals: removals, source: source)
        }
        refresh()
    }
    required init?(coder: NSCoder) { nil }

    func refresh() {
        syncBoxKeyTimer()
        let currentAttempt = model.recorder?.document.id
        if !canGiveFeedback || attemptID != currentAttempt {
            effects.clear()
        }
        if attemptID != currentAttempt {
            lastInkProjection = nil
            chainLayoutCache.clear()
            clearLinkMotion()
            inkMotion.reset()
        }
        attemptID = currentAttempt
        if !canPreviewHouse { clearHousePreview() }
        updateInkPreviewFade()
        let frame = displayFrame
        let review = model.mergedInkLinkPreview
        syncLinkMotion(frame, review: review)
        if !model.trackingInkPointer || model.drag == nil {
            var value = frame.accessibilityValue + (model.frozen == nil ? "" : "，冻结画面")
            if let review {
                value += "，待保存强关系，" + review.basis.endpoints
            }
            setAccessibilityValue(value)
        }
        needsDisplay = true
        syncInkSampling()
        updateBoardCursor()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let frame = displayFrame
        let overlay = effects.overlay.flatMap { $0.window === window && $0.layer != nil ? $0 : nil }
        let hoveredHint = model.hoveredHintRelation.flatMap { relation in
            frame.preview.contains { $0.relation == relation } ? relation : nil
        }
        let captureHint = prepareHintSweep(hoveredHint, overlay: overlay)
        let movingInk = inkMotion.update(frame, ink: model.progress.current.ink, geometry: geometry, canvas: self,
                                         overlay: overlay, enabled: canAnimateBoard && !model.inHeldHypothesis)
        let motion = linkMotion.flatMap { link -> LinkMotion? in
            guard canAnimateBoard, overlay != nil, link.geometry == geometry,
                  frame.answerDiagram == nil, frame.hintIllustration == nil else { return nil }
            if case .adding(let change) = link.link {
                let paths = frame.page.chains.paths
                let position = change.position
                guard paths.indices.contains(position.path), paths[position.path].edges.indices.contains(position.edge),
                      BoardChainMotion.Edge(paths[position.path], at: position.edge) == change.edge else { return nil }
            }
            return link
        }
        if motion == nil { linkMotion = nil }
        var hiddenEdge: BoardChainMotion.Position?
        var hideReviewLink = false
        if let motion {
            switch motion.link {
            case .adding(let change):
                hiddenEdge = change.position
            case .removing:
                break
            case .reviewing(_, let retreating):
                hideReviewLink = !retreating
            }
        }
        var clip: BoardPainter.ChainStrokeClip?
        let preparing = motion.map { animatedLink?.id != $0.id } ?? false
        let captureClip: ((BoardPainter.ChainStrokeClip) -> Void)? = preparing ? { clip = $0 } : nil
        BoardPainter.draw(frame, drag: model.interactionDrag, in: ctx, bounds: bounds,
                          showsCoordinates: true, hoveredCoordinate: hoveredCoordinate,
                          boxAddition: visibleBoxAddition, digitMotion: visibleDigitMotion,
                          inkLinkReview: lastLinkReview?.basis, hideInkReviewLink: hideReviewLink,
                          hiddenChainEdge: hiddenEdge, chainLayoutCache: chainLayoutCache, captureChainClip: captureClip,
                          hoveredHint: hoveredHint, captureHintStroke: captureHint, movingInk: movingInk)
        inkMotion.finishDrawing()

        // Put the committed pixels in the backing store before removing the animated copy.
        if animatedLink?.id != motion?.id {
            animatedLink?.layers.remove()
            animatedLink = nil
        }
        if let motion, let overlay, let clip {
            startLinkLayers(motion, frame: frame, clip: clip, overlay: overlay)
        }
    }

    private func prepareHintSweep(_ relation: NativeProofRelation?, overlay: NSView?)
        -> ((BoardAnswerDiagram.LinkStroke, BoardPainter.ChainStrokeClip) -> Void)? {
        guard let relation, let overlay, canAnimateBoard, !model.inHeldHypothesis else {
            clearHintSweep()
            return nil
        }
        let grid = geometry
        if hintSweep?.relation == relation && hintSweep?.geometry == grid { return nil }
        clearHintSweep()
        let id = UUID()
        hintSweep = (relation, grid, id, nil)
        return { [weak self] stroke, clip in
            guard let self else { return }
            let style = BoardLinkLayers.Style(color: stroke.color,
                width: max(stroke.width + 1.6, grid.unit * 0.043), dash: stroke.dash,
                outline: nil, arrowSize: stroke.arrowSize)
            let timing = BoardChainMotion.Timing.reveal(at: ProcessInfo.processInfo.systemUptime, after: nil, review: true)
            let layers = BoardLinkLayers(route: stroke.route, style: style, unit: grid.unit, clip: clip,
                                         timing: timing, canvas: self, overlay: overlay) { [weak self] in
                guard let self, self.hintSweep?.id == id else { return }
                self.hintSweep?.layers?.remove()
                self.hintSweep?.layers = nil
            }
            self.hintSweep?.layers = layers
        }
    }

    private func clearHintSweep() {
        hintSweep?.layers?.remove()
        hintSweep = nil
    }

    private func startLinkLayers(_ motion: LinkMotion, frame: BoardFrame, clip: BoardPainter.ChainStrokeClip, overlay: NSView) {
        let visual = frame.visual.rendered(frame.colorMode)
        let grid = motion.geometry
        func style(_ edge: BoardChainMotion.Edge, invalid: Bool) -> BoardLinkLayers.Style {
            let metrics = ChainStrokeMetrics(strong: edge.strong, compact: motion.route.isCompact,
                                             length: motion.route.length, unit: grid.unit)
            let color = visual.chainStrokeColor(.init(strong: edge.strong, color: edge.color), invalid: invalid)
            return .init(color: color, width: metrics.width, dash: metrics.dash,
                         outline: (visual.color("defaultCellColor", alpha: 0.94), metrics.outline))
        }
        let appearance: BoardLinkLayers.Style
        switch motion.link {
        case .adding(let change):
            let path = frame.page.chains.paths[change.position.path]
            let (a, b) = path.endpoints(change.position.edge)
            appearance = style(change.edge, invalid: frame.invalidChainRelations.contains(.init(a, b, strong: change.edge.strong)))
        case .removing(let edge, let invalid):
            appearance = style(edge, invalid: invalid)
        case .reviewing(let basis, let retreating):
            let radius = grid.unit * 0.124
            let rings: [CGRect] = retreating ? (basis.left + basis.right).map { atom in
                let point = ChainToolNode.point(atom, grid)
                return CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
            } : []
            appearance = .init(color: visual.annotationColor(frame.palette, light: frame.colorMode == .dark, alpha: 0.92),
                               width: max(1, grid.unit * 0.017), dash: [], outline: nil, fadingRings: rings)
        }
        let layers = BoardLinkLayers(route: motion.route, style: appearance, unit: grid.unit, clip: clip,
                                    timing: motion.timing, canvas: self, overlay: overlay) { [weak self] in
            guard let self, self.linkMotion?.id == motion.id else { return }
            self.linkMotion = nil
            self.setNeedsDisplay(motion.area)
        }
        if let layers { animatedLink = (motion.id, layers) }
        else {
            linkMotion = nil
            setNeedsDisplay(motion.area)
        }
    }

    private func linkFraction(for motion: LinkMotion?) -> CGFloat? {
        guard let motion else { return nil }
        guard let animatedLink, animatedLink.id == motion.id else { return motion.timing.initial }
        return animatedLink.layers.visibleFraction
    }

    private func syncLinkMotion(_ frame: BoardFrame, review: InkLinkRecord?) {
        let before = lastLinkFrame
        let oldReview = lastLinkReview
        if before?.page.chains.paths != frame.page.chains.paths { clearHintSweep() }
        lastLinkFrame = frame
        lastLinkReview = review
        guard canAnimateBoard, !model.inHeldHypothesis, frame.reviewBoard == nil, let before,
              before.page.board == frame.page.board, before.activeTool == frame.activeTool else {
            linkMotion = nil
            lastChainAddition = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let grid = geometry
        func start(_ link: MovingLink, timing: BoardChainMotion.Timing, route: ChainToolRoute) {
            let bounds = route.path.boundingBoxOfPath
            let padding = grid.unit * 0.22 + 2
            linkMotion = LinkMotion(link: link, route: route, timing: timing, geometry: grid,
                                    area: bounds.insetBy(dx: -padding, dy: -padding))
        }
        if oldReview?.id != review?.id {
            if let review, let route = review.basis.reviewRoute(in: grid) {
                start(.reviewing(review.basis, retreating: false), timing: .reveal(at: now, after: nil, review: true), route: route)
            } else if let oldReview, !model.reusableInkLinks.contains(where: { $0.id == oldReview.id }),
                      let route = oldReview.basis.reviewRoute(in: grid) {
                let timing = linkMotion?.timing ?? .reveal(at: now - 1, after: nil, review: true)
                start(.reviewing(oldReview.basis, retreating: true),
                      timing: timing.reversed(at: now, visible: linkFraction(for: linkMotion)), route: route)
            } else {
                linkMotion = nil
            }
            return
        }
        guard frame.activeTool == .chain, before.page.chains.paths != frame.page.chains.paths else { return }
        let delta = BoardChainMotion.difference(from: before.page.chains.paths, to: frame.page.chains.paths)
        let motion = linkMotion
        linkMotion = nil
        func route(for change: BoardChainMotion.Change, in frame: BoardFrame) -> ChainToolRoute? {
            chainLayoutCache.layout(for: frame, geometry: grid).routes[change.position.path][change.position.edge]
        }
        if delta.added.count == 1, delta.removed.isEmpty, let change = delta.added.first,
           let route = route(for: change, in: frame) {
            let timing = BoardChainMotion.Timing.reveal(at: now, after: lastChainAddition)
            lastChainAddition = now
            start(.adding(change), timing: timing, route: route)
        } else if delta.added.isEmpty {
            let interrupted = motion.flatMap { current -> BoardChainMotion.Change? in
                guard case .adding(let change) = current.link else { return nil }
                return delta.removed.last { $0.edge == change.edge }
            }
            guard let change = interrupted ?? (delta.removed.count == 1 ? delta.removed.first : nil),
                  let route = route(for: change, in: before) else { return }
            let timing = (interrupted == nil ? nil : motion?.timing) ?? .reveal(at: now - 1, after: nil)
            let path = before.page.chains.paths[change.position.path]
            let (a, b) = path.endpoints(change.position.edge)
            let relation = ChainToolRelation(a, b, strong: change.edge.strong)
            start(.removing(change.edge, invalid: before.invalidChainRelations.contains(relation)),
                  timing: timing.reversed(at: now, visible: interrupted == nil ? nil : linkFraction(for: motion)), route: route)
        }
    }

    private func clearLinkMotion() {
        clearHintSweep()
        linkMotion = nil
        animatedLink?.layers.remove()
        animatedLink = nil
        lastLinkFrame = nil
        lastLinkReview = nil
        lastChainAddition = nil
    }

    override func updateTrackingAreas() {
        if let tracking = cursorTracking { removeTrackingArea(tracking) }
        let tracking = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
        addTrackingArea(tracking)
        cursorTracking = tracking
        super.updateTrackingAreas()
    }

    override func cursorUpdate(with event: NSEvent) { updateBoardCursor(event) }
    override func mouseEntered(with event: NSEvent) { updateBoardCursor(event) }
    override func mouseMoved(with event: NSEvent) {
        let next = canPreviewHouse ? geometry.coordinate(at: point(event)) : nil
        if hoveredCoordinate != next {
            hoveredCoordinate = next
            needsDisplay = true
        }
        updateBoardCursor(event)
    }
    override func mouseExited(with event: NSEvent) {
        hoveredCoordinate = nil
        needsDisplay = true
        resetBoardCursor()
    }

    private func updateBoardCursor(_ event: NSEvent? = nil) {
        guard let host = window, host.isKeyWindow else { return }
        let location = event.flatMap { $0.type == .flagsChanged ? nil : point($0) }
            ?? convert(host.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.intersection(visibleRect).contains(location) else { resetBoardCursor(); return }
        let flags = boardModifiers(event?.modifierFlags ?? NSEvent.modifierFlags)
        let appearance = canPreviewHouse ? model.boardCursor(at: location, geometry: geometry, modifiers: flags)
            : BoardCursorPresentation(body: .arrow)
        let cursor: NSCursor
        if let boardCursor, boardCursor.appearance == appearance {
            cursor = boardCursor.cursor
        } else {
            cursor = cursorRenderer.cursor(appearance)
            boardCursor = (appearance, cursor)
        }
        if NSCursor.current !== cursor { cursor.set() }
    }

    private func resetBoardCursor() {
        if let boardCursor, NSCursor.current === boardCursor.cursor { NSCursor.arrow.set() }
        boardCursor = nil
    }

    private var canGiveFeedback: Bool {
        window?.isKeyWindow == true && model.canEdit && model.frozen == nil && !model.reviewing
            && !inputSuspended && !model.generalOptions.purePlayMode
    }

    private var canAnimateBoard: Bool {
        canGiveFeedback && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var visibleBoxAddition: (feedback: BoxAdditionFeedback, opacity: CGFloat)? {
        guard let feedback = boxAddition, canAnimateBoard,
              feedback.cells.isSubset(of: model.progress.current.boxes.groups[feedback.group])
        else { return nil }
        let opacity = feedback.opacity(at: ProcessInfo.processInfo.systemUptime)
        return opacity > 0 ? (feedback, opacity) : nil
    }

    private func showBoxAddition(_ cells: Set<Int>, group: Int) {
        guard !cells.isEmpty, canAnimateBoard else { return }
        boxAddition = BoxAdditionFeedback(cells: cells, group: group, start: ProcessInfo.processInfo.systemUptime)
        trackBoardMotion()
    }

    private var visibleDigitMotion: (edit: BoardDigitMotion, elapsed: TimeInterval)? {
        guard let edit = digitMotion, canAnimateBoard, edit.after == model.progress.current.board else { return nil }
        let elapsed = ProcessInfo.processInfo.systemUptime - edit.start
        return elapsed < BoardDigitMotion.duration ? (edit, elapsed) : nil
    }

    private func showDigitMotion(before: NativeBoardSnapshot, explicitRemovals: [UInt16], source: BoardFeedbackSource) {
        guard canGiveFeedback else { return }
        let edit = BoardDigitMotion(before: before, after: model.progress.current.board,
                                   explicitRemovals: explicitRemovals, start: ProcessInfo.processInfo.systemUptime)
        if canAnimateBoard {
            digitMotion = edit
            trackBoardMotion()
        }
        guard model.progress.extra?.editingClues != true else { effects.clear(); return }
        effects.play(edit, source: source, frame: displayFrame, geometry: geometry, from: self,
                     solution: model.verifiedPlaySolution, puzzleLevel: model.progress.extra?.difficulty ?? 0,
                     moving: canAnimateBoard) { [weak self] feedback in
            guard let self, self.canGiveFeedback else { return }
            let strong = feedback.strength == .strong
            self.model.playOperationSound(strong ? .comboStrong : .combo)
            if strong || feedback.count == 2 || feedback.techniqueLevel >= 3 {
                NSHapticFeedbackManager.defaultPerformer.perform(strong ? .levelChange : .alignment, performanceTime: .now)
            }
        }
    }

    private func trackBoardMotion() {
        needsDisplay = true
        startBoardMotionTimer()
    }

    private func startBoardMotionTimer() {
        guard boardMotionTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if self.visibleBoxAddition != nil || self.visibleDigitMotion != nil { self.needsDisplay = true }
            else { self.clearBoardMotion(keepingLink: true) }
        }
        boardMotionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func clearBoardMotion(keepingLink: Bool = false) {
        if !keepingLink { clearLinkMotion() }
        let repaint = boxAddition != nil || digitMotion != nil
        boxAddition = nil
        digitMotion = nil
        boardMotionTimer?.invalidate()
        boardMotionTimer = nil
        if repaint { needsDisplay = true }
    }

    private func updateInkPreviewFade() {
        let target: CGFloat = model.showingInkPreview && !inputSuspended ? 1 : 0
        guard window?.isKeyWindow == true, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            inkPreviewTimer?.invalidate()
            inkPreviewTimer = nil
            inkPreviewTarget = target
            inkPreviewAmount = target
            if target == 0 { lastInkProjection = nil }
            return
        }
        guard target != inkPreviewTarget else { return }
        inkPreviewTimer?.invalidate()
        inkPreviewTarget = target
        let initial = inkPreviewAmount
        let start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let progress = min(1, elapsed / 0.12)
            self.inkPreviewAmount = initial + (target - initial) * (1 - (1 - progress) * (1 - progress))
            self.needsDisplay = true
            if progress == 1 {
                timer.invalidate()
                self.inkPreviewTimer = nil
                if target == 0 { self.lastInkProjection = nil }
            }
        }
        inkPreviewTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        stopBoxKeyTimer()
        inkMotion.reset()
        inkMotion.finishDrawing()
        if let old = window {
            NotificationCenter.default.removeObserver(self, name: nil, object: old)
            if old !== newWindow, old.initialFirstResponder === self { old.initialFirstResponder = nil }
            model.cancelFilterPreview()
        }
        if let sidebarKeyMonitor { NSEvent.removeMonitor(sidebarKeyMonitor); self.sidebarKeyMonitor = nil }
        heldHintKey = nil
        clearBoardMotion()
        inkPreviewTimer?.invalidate()
        inkPreviewTimer = nil
        inkPreviewTarget = 0
        inkPreviewAmount = 0
        lastInkProjection = nil
        effects.clear()
        resetBoardCursor()
        restoreMouseCoalescing()
        super.viewWillMove(toWindow: newWindow)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window = window else { return }
        if !window.isVisible, window.initialFirstResponder == nil, !inputSuspended, model.canEdit {
            window.initialFirstResponder = self
        }
        sidebarKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .scrollWheel,
                                                                        .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, let host = self.window, event.window === host, host.isKeyWindow else { return event }
            let click = [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type)
            if self.model.heldReturnPending {
                if click || event.type == .scrollWheel {
                    guard host.attachedSheet == nil, NSApp.modalWindow == nil,
                          self.blocksReturnPointer(event.locationInWindow, in: host) else { return event }
                    if event.momentumPhase.isEmpty { self.model.indicateHeldReturn() }
                    return nil
                }
                if event.type == .flagsChanged {
                    self.model.setPreview("option", down: event.modifierFlags.contains(.option))
                    return event
                }
                if event.type == .keyDown {
                    if self.handleReturnQuestion(event) { return nil }
                    return event
                }
            }
            if click { return event }
            if event.type == .scrollWheel {
                let delta = -Double(event.scrollingDeltaY) / (event.hasPreciseScrollingDeltas ? 10 : 1)
                let now = self.time(event)
                guard self.model.hint.isKeyHeld, self.ownsReadingInput(in: host) else { return event }
                return self.model.wheel(delta, now: now) ? nil : event
            }
            return self.handleSidebarBoardKey(event) ? nil : event
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowLostFocus),
            name: NSWindow.didResignKeyNotification, object: window)
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowRegainedFocus),
            name: NSWindow.didBecomeKeyNotification, object: window)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            self.restoreDefaultFocus(in: window, allowReturnRequest: true)
        }
    }

    private func blocksReturnPointer(_ point: CGPoint, in host: NSWindow) -> Bool {
        func contains(_ view: NSView?) -> Bool {
            guard let view, view.window === host else { return false }
            return view.convert(view.bounds, to: nil).contains(point)
        }
        if let footer = returnFooterBounds?(), contains(footer) { return false }
        if host.contentLayoutRect.contains(point) {
            return returnFooterBounds?()?.window === host || contains(self)
        }
        guard let toolbar = host.toolbar, toolbar.isVisible,
              ![NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton, .toolbarButton]
                .contains(where: { contains(host.standardWindowButton($0)) }) else { return false }
        if toolbar.visibleItems?.contains(where: { contains($0.view) }) == true { return true }
        guard let titlebar = host.contentView?.superview else { return false }
        var hit = titlebar.hitTest(titlebar.convert(point, from: nil))
        while let view = hit, view !== titlebar {
            if view is NSControl || [.button, .radioButton, .popUpButton].contains(view.accessibilityRole()) { return true }
            hit = view.superview
        }
        return false
    }

    private func restoreDefaultFocus(in host: NSWindow, allowReturnRequest: Bool = false) {
        guard window === host, host.attachedSheet == nil, NSApp.modalWindow == nil,
              !inputSuspended, model.canEdit, !model.choosingTechnique, !model.heldReturnPending,
              !isHiddenOrHasHiddenAncestor else { return }
        let current = host.firstResponder
        // A hosting view can own focus even when it has no focused control.
        let hostingView = (current as? NSView).map { isDescendant(of: $0) } == true
        guard current == nil || current === self || current === host || hostingView
                || (allowReturnRequest && model.focusOnBoardReturn) else { return }
        if current !== self { host.makeFirstResponder(self) }
        if host.firstResponder === self { model.focusOnBoardReturn = false }
    }
    @objc private func windowLostFocus() {
        effects.clear()
        resetBoardCursor()
        clearBoardMotion()
        clearHousePreview()
        heldHintKey = nil
        sharedReviewKey = nil
        sharedHouseKey = nil
        sidebarKeys.removeAll()
        model.cancelChainTranscription()
        model.focus(false, now: NativeBoardModel.now)
        refresh()
        restoreMouseCoalescing()
    }
    @objc private func windowRegainedFocus() {
        if let window {
            restoreDefaultFocus(in: window)
            if window.firstResponder === self || ownsReadingInput(in: window) {
                model.focus(true, now: NativeBoardModel.now)
            }
        }
        updateBoardCursor()
    }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { model.focus(true, now: NativeBoardModel.now) }
        return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted {
            clearHousePreview()
            clearBoardMotion()
            model.focus(false, now: NativeBoardModel.now)
            refresh()
            restoreMouseCoalescing()
        }
        return accepted
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var pointerArea: CGRect?
    private func pointerGeometry() -> BoardGeometry {
        let area = convert(bounds, to: nil)
        if let previous = pointerArea, previous != area {
            // A press or a double-click candidate belongs to the old grid.
            model.finishPointer()
            needsDisplay = true
        }
        pointerArea = area
        return geometry
    }
    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    private func time(_ e: NSEvent) -> Int { Int(e.timestamp * 1000) }
    private func boardModifiers(_ flags: NSEvent.ModifierFlags) -> BoardModifiers {
        var result: BoardModifiers = []
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.command) { result.insert(.command) }
        return result
    }
    private func begin(_ e: NSEvent, _ button: BoardButton) {
        guard !inputSuspended else { return }
        if model.heldReturnPending { model.indicateHeldReturn(); return }
        clearBoardMotion(keepingLink: true)
        if let window, !window.makeFirstResponder(self) { return }
        model.retainBoardFocus()
        model.reconcileChainPreviewForPointer(optionDown: !holdingHouseKey && e.modifierFlags.contains(.option),
                                              middleDown: NSEvent.pressedMouseButtons & (1 << 2) != 0)
        if let code = boxKeyCode { sampleBoxKey(code) }
        let boardGeometry = pointerGeometry()
        if canPreviewHouse, let coordinate = boardGeometry.coordinate(at: point(e)) {
            if button == .left {
                heldCoordinate = coordinate
                refresh()
            }
            return
        }
        model.press(point(e), button: button, modifiers: boardModifiers(e.modifierFlags), at: time(e), geometry: boardGeometry, pressedButtons: NSEvent.pressedMouseButtons)
        syncInkSampling()
        updateBoardCursor(e)
    }
    override func mouseDown(with event: NSEvent) { begin(event, .left) }
    override func rightMouseDown(with event: NSEvent) { begin(event, .right) }
    private func updatePointerDrag(_ event: NSEvent) {
        guard !inputSuspended else { return }
        let geometry = pointerGeometry()
        model.move(point(event), geometry: geometry)
        if model.trackingInkPointer, model.drag != nil { needsDisplay = true }
        updateBoardCursor(event)
    }
    private func syncInkSampling() {
        if model.trackingInkPointer, window?.isKeyWindow == true {
            if savedMouseCoalescing == nil {
                savedMouseCoalescing = NSEvent.isMouseCoalescingEnabled
                NSEvent.isMouseCoalescingEnabled = false
            }
        } else {
            restoreMouseCoalescing()
        }
    }
    private func restoreMouseCoalescing() {
        guard let original = savedMouseCoalescing else { return }
        NSEvent.isMouseCoalescingEnabled = original
        savedMouseCoalescing = nil
    }
    override func mouseDragged(with event: NSEvent) {
        if heldCoordinate != nil {
            if let unit = geometry.coordinate(at: point(event)), unit != heldCoordinate {
                heldCoordinate = unit
                refresh()
            }
            return
        }
        updatePointerDrag(event)
    }
    override func rightMouseDragged(with event: NSEvent) { updatePointerDrag(event) }
    override func mouseUp(with event: NSEvent) {
        guard !inputSuspended else { return }
        if heldCoordinate != nil {
            heldCoordinate = nil
            refresh()
            return
        }
        let group = model.color
        let before = model.tool == .boxes ? model.progress.current.boxes.groups[group] : nil
        model.release(point(event), button: .left, at: time(event), geometry: pointerGeometry(), modifiers: boardModifiers(event.modifierFlags))
        if let before {
            showBoxAddition(model.progress.current.boxes.groups[group].subtracting(before), group: group)
        }
        syncInkSampling()
        updateBoardCursor(event)
    }
    override func rightMouseUp(with event: NSEvent) {
        guard !inputSuspended else { return }
        let currentGeometry = pointerGeometry()
        let menuAllowed = model.hasPlayPress(button: .right) && !model.mouseOptions.singleClickMode
        model.release(point(event), button: .right, at: time(event), geometry: currentGeometry, modifiers: boardModifiers(event.modifierFlags))
        syncInkSampling()
        updateBoardCursor(event)
        guard menuAllowed, let cell = geometry.cell(at: point(event)) else { return }
        let menu = NSMenu()
        let board = model.progress.current.board
        let cells = model.selectionCells
        func add(_ title: String, _ tag: Int) {
            let item = menu.addItem(withTitle: title, action: #selector(contextAction(_:)), keyEquivalent: "")
            item.tag = tag
            item.target = self
        }
        if cells.count == 1 && board.values[cell] != 0 {
            if !board.fixed[cell] { add("清除填数", 0) }
        } else if !cells.isEmpty {
            let masks = cells.map { model.mouseOptions.displayedMask(board, at: $0) }
            let common = masks.reduce(UInt16(511), &)
            let union = masks.reduce(UInt16(0), |)
            for number in 1...9 where common & NativeBoardSnapshot.bit(UInt8(number)) != 0 {
                add("填入 \(number)", number)
            }
            if union.nonzeroBitCount > 1 {
                for number in 1...9 where union & NativeBoardSnapshot.bit(UInt8(number)) != 0 {
                    add("移除候选 \(number)", -number)
                }
                if union.nonzeroBitCount > 2 { add("移除多个候选数…", 10) }
            }
            let colors = NSMenu()
            for (group, title) in AnnotationPalette.names.enumerated() {
                let item = colors.addItem(withTitle: title, action: #selector(contextAction(_:)), keyEquivalent: "")
                item.tag = 20 + group
                item.target = self
            }
            let colorsItem = menu.addItem(withTitle: "格子颜色", action: nil, keyEquivalent: "")
            colorsItem.submenu = colors
        }
        if !menu.items.isEmpty { menu.popUp(positioning: nil, at: point(event), in: self) }
    }

    @objc private func contextAction(_ item: NSMenuItem) {
        if item.tag >= 20 {
            model.togglePlayMenuColor(item.tag - 20)
        } else if item.tag == 10, let window = window {
            let alert = NSAlert()
            alert.messageText = "移除选中格的候选数"
            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
            input.placeholderString = "输入 1 至 9 的数字"
            alert.accessoryView = input
            alert.addButton(withTitle: "移除")
            alert.addButton(withTitle: "取消")
            alert.window.initialFirstResponder = input
            alert.beginSheetModal(for: window) { [weak self] reply in
                if reply == .alertFirstButtonReturn {
                    let digits = input.stringValue.compactMap(\.wholeNumberValue).filter { (1...9).contains($0) }
                    let mask = digits.reduce(UInt16(0)) { $0 | NativeBoardSnapshot.bit(UInt8($1)) }
                    self?.model.excludePlayCandidates(mask)
                }
            }
        } else {
            model.applyPlayMenuNumber(item.tag)
        }
    }

    @objc func copy(_ sender: Any?) {
        do { try model.copyPuzzle(.pencilMarks) } catch {
            model.showOperationFeedback(model.generalOptions.localized(error.localizedDescription), sound: .failure)
        }
    }
    @objc func paste(_ sender: Any?) {
        NSApp.sendAction(Selector(("pastePuzzle:")), to: NSApp.delegate, from: self)
    }

    @objc func undo(_ sender: Any?) { if !inputSuspended { model.history(redo: false) } }
    @objc func redo(_ sender: Any?) { if !inputSuspended { model.history(redo: true) } }

    private func isOptionPreviewChord(_ event: NSEvent) -> Bool {
        guard model.canEdit, model.frozen == nil, model.tool != .play, !holdingHouseKey,
              event.modifierFlags.intersection(Self.keyModifiers) == .option else { return false }
        if event.keyCode == 36 || event.keyCode == 76 { return true }
        guard let tool = Self.toolKeys[character(event)] else { return false }
        return tool == .boxes || tool == .chain || tool == .ink
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, window?.attachedSheet == nil, event.type == .keyDown,
           event.modifierFlags.contains(.command) || isOptionPreviewChord(event), boardKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !boardKey(event) { super.keyDown(with: event) }
    }

    private static let keyModifiers: NSEvent.ModifierFlags = [.command, .shift, .control, .option]
    private static let filterKeys: [UInt16: UInt8] = [122:1, 120:2, 99:3, 118:4, 96:5, 97:6, 98:7, 100:8, 101:9]
    private static let toolKeys: [String: BoardTool] = ["m": .play, "p": .ink, "t": .color, "l": .chain, "s": .boxes]
    private static let paletteKeys = ["a": 0, "b": 1, "c": 2, "d": 3]
    private static func houseKind(_ modifiers: NSEvent.ModifierFlags) -> BoardHouse.Kind? {
        switch modifiers {
        case []: return .row
        case .shift: return .column
        case .option: return .box
        default: return nil
        }
    }

    private func clearHousePreview() {
        holdingHouseKey = false
        keyboardHouse = nil
        heldCoordinate = nil
        hoveredCoordinate = nil
        houseWheelRemainder = 0
    }

    private func updateKeyboardHouse(_ modifiers: NSEvent.ModifierFlags) {
        let kind = Self.houseKind(modifiers)
        guard kind != keyboardHouse?.kind else { return }
        keyboardHouse = kind.map { BoardHouse($0, cell: model.selected ?? 40) }
        houseWheelRemainder = 0
        refresh()
    }
    private func character(_ e: NSEvent) -> String {
        if let digits = e.characters, UInt8(digits) != nil { return digits }
        return (e.characters(byApplyingModifiers: []) ?? e.charactersIgnoringModifiers ?? "").lowercased()
    }

    private func filterKey(_ event: NSEvent, modifiers: NSEvent.ModifierFlags, allowAliases: Bool) -> Bool {
        func begin(_ action: CandidateFilterAction) -> Bool {
            if !event.isARepeat { model.beginFilterKey(action, code: event.keyCode, at: time(event)) }
            return true
        }
        let code = event.keyCode
        if let digit = Self.filterKeys[code], modifiers.isDisjoint(with: [.option,.control]) {
            return begin(.digit(digit, additive: modifiers.contains(.command), invert: modifiers == .shift))
        }
        if code == 109, modifiers.isEmpty || modifiers == .shift {
            return begin(.count(modifiers == .shift ? 3 : 2))
        }
        guard allowAliases, let digit = UInt8(character(event)), digit <= 9 else { return false }
        if modifiers == .option || modifiers == [.option, .command] {
            if digit == 0, modifiers.contains(.command) { return true }
            return begin(digit == 0 ? .count(2) : .digit(digit, additive: modifiers.contains(.command)))
        }
        if digit == 0, modifiers == [.option, .shift] {
            return begin(.count(3))
        }
        return false
    }

    private func ownsReadingInput(in host: NSWindow) -> Bool {
        !inputSuspended && model.canEdit && !model.reviewing && !model.choosingTechnique &&
            model.reading != nil && model.isHintDrawerAvailable && !model.hintDrawerCollapsed &&
            host.attachedSheet == nil && NSApp.modalWindow == nil &&
            (host.firstResponder as? NSTextView)?.isEditable != true
    }

    func handleSidebarBoardKey(_ event: NSEvent) -> Bool {
        if event.type == .keyUp {
            if endHintKey(event) || model.endFilterKey(event.keyCode, at: time(event)) { return true }
        }
        if event.type == .flagsChanged, model.candidateFilterPreview != nil { refresh() }
        if event.type == .keyUp, let key = sidebarKeys.removeValue(forKey: event.keyCode) {
            switch key {
            case .tool(let tool): model.toolKey(tool, down: false, now: time(event), allowClearing: false)
            case .palette(let group): model.holdPalette(group, down: false)
            }
            return true
        }
        if event.type == .keyUp, sharedReviewKey == event.keyCode {
            sharedReviewKey = nil
            model.holdReview(false)
            return true
        }
        let modifiers = event.modifierFlags.intersection(Self.keyModifiers)
        if sharedHouseKey != nil {
            if event.type == .flagsChanged { updateKeyboardHouse(modifiers) }
            if event.type == .keyUp, sharedHouseKey == event.keyCode {
                sharedHouseKey = nil
                clearHousePreview()
                refresh()
                return true
            }
        }
        guard let host = window, event.window === host, host.firstResponder !== self, host.attachedSheet == nil,
              NSApp.modalWindow == nil, event.type == .keyDown, !inputSuspended, model.canEdit, model.frozen == nil,
              model.choosingTechnique || (model.isHintDrawerAvailable && !model.hintDrawerCollapsed) else { return false }
        let key = character(event)
        let editing = (host.firstResponder as? NSTextView)?.isEditable == true
        if key == "h", modifiers.isEmpty, ownsReadingInput(in: host) {
            beginHintKey(event)
            return true
        }
        if !editing, !model.choosingTechnique, handleAnalysisKey(event, modifiers: modifiers) { return true }
        if filterKey(event, modifiers: modifiers, allowAliases: !editing) { return true }
        if !editing, modifiers.isEmpty, key == "q" {
            if !event.isARepeat {
                sharedReviewKey = event.keyCode
                model.holdReview(true)
            }
            return true
        }
        if !editing, canPreviewHouse, key == "v", Self.houseKind(modifiers) != nil {
            if !event.isARepeat {
                sharedHouseKey = event.keyCode
                holdingHouseKey = true
                updateKeyboardHouse(modifiers)
            }
            return true
        }
        if !editing, modifiers.isEmpty, key == "." || key == "," {
            if model.tool == .ink, event.characters == ">" || event.characters == "<" { return false }
            model.cycleKeyboardFilter(key == "." ? 1 : -1)
            return true
        }
        // These menu accelerators target the controller even when a sidebar owns the keyboard.
        return (event.keyCode == 103 && modifiers.isEmpty) || (modifiers == .command && key == "y" && !editing)
            || (modifiers == .command && [36, 76].contains(event.keyCode) && !editing)
    }

    func handleTechniqueFallback(_ event: NSEvent, unselected: Bool) -> Bool {
        guard let host = window, event.window === host, host.attachedSheet == nil, NSApp.modalWindow == nil,
              !inputSuspended, model.canEdit, model.frozen == nil, model.choosingTechnique,
              event.type == .keyDown else { return false }
        let modifiers = event.modifierFlags.intersection(Self.keyModifiers)
        if handleAnalysisKey(event, modifiers: modifiers) {
            if !event.isARepeat { host.makeFirstResponder(self) }
            return true
        }
        guard modifiers.isEmpty else { return false }
        let key = character(event)
        let toolHeld = sidebarKeys.values.contains { key in
            if case .tool = key { return true }
            return false
        }
        if let group = Self.paletteKeys[key], model.tool == .color || model.tool == .boxes, unselected || toolHeld {
            if !event.isARepeat {
                sidebarKeys[event.keyCode] = .palette(group)
                model.holdPalette(group, down: true)
            }
            return true
        }
        guard unselected else { return false }
        if [36, 76].contains(event.keyCode) {
            if !event.isARepeat { model.enterBoardKey() }
            return true
        }
        if key == "h" {
            if !event.isARepeat {
                host.makeFirstResponder(self)
                beginHintKey(event)
            }
            return true
        }
        if let tool = Self.toolKeys[key], tool == .boxes || tool == .color {
            if !event.isARepeat {
                sidebarKeys[event.keyCode] = .tool(tool)
                model.toolKey(tool, down: true, now: time(event), allowClearing: false)
            }
            return true
        }
        return false
    }

    private func analyzeBoardHint(_ modifiers: NSEvent.ModifierFlags) {
        if model.choosingTechnique { model.closeTechniqueChooser() }
        model.analyzeHint(fresh: modifiers == .option, previous: modifiers == .shift)
    }

    private func handleAnalysisKey(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard event.keyCode == 50, modifiers.isEmpty || modifiers == .shift || modifiers == .option else { return false }
        if !event.isARepeat { analyzeBoardHint(modifiers) }
        return true
    }

    private func beginHintKey(_ event: NSEvent) {
        guard !event.isARepeat, heldHintKey == nil else { return }
        if model.choosingTechnique {
            model.closeTechniqueChooser()
            model.setHintDrawerCollapsed(false)
        }
        heldHintKey = event.keyCode
        model.hintKey(down: true, now: time(event))
    }

    private func endHintKey(_ event: NSEvent) -> Bool {
        guard heldHintKey == event.keyCode else { return false }
        heldHintKey = nil
        model.hintKey(down: false, now: time(event))
        return true
    }

    private func boardKey(_ event: NSEvent) -> Bool {
        guard !inputSuspended, !model.reviewing, window?.attachedSheet == nil else { return false }
        if model.heldReturnPending { return handleReturnQuestion(event) }
        model.retainBoardFocus()
        let m = event.modifierFlags.intersection(Self.keyModifiers)
        let key = character(event)
        let first = !event.isARepeat
        let code = event.keyCode
        // The Option-down notification may have gone to the previous first responder.
        if isOptionPreviewChord(event) { model.setPreview("option", down: true) }
        if model.hasHeldPreview {
            if (code == 36 || code == 76), let keyCode = boxKeyCode { sampleBoxKey(keyCode) }
            let heldModifiers = m.subtracting(.option)
            if heldModifiers.isEmpty, let borrowed = Self.toolKeys[key], [.ink, .chain, .boxes].contains(borrowed) {
                if first { model.toolKey(borrowed, down: true, now: time(event)) }
                return true
            }
            if heldModifiers == .shift && (code == 36 || code == 76) && model.inHeldHypothesis {
                if first { model.performAnnotationAction() }; return true
            }
            if heldModifiers.isEmpty && (code == 36 || code == 76) {
                if first { model.enterBoardKey() }
                return true
            }
            if model.inHeldHypothesis {
                if key == "z" && (heldModifiers == .command || heldModifiers == [.command, .shift]) {
                    if first { model.history(redo: heldModifiers.contains(.shift)) }
                    return true
                }
                if key == "y" && heldModifiers == .command {
                    if first { model.history(redo: true) }
                    return true
                }
                if heldModifiers.isEmpty, let group = Self.paletteKeys[key] {
                    if first { model.chooseColor(group) }
                    return true
                }
                if model.interactionTool == .ink, let digit = UInt8(key), (1...9).contains(digit),
                   heldModifiers.isEmpty || heldModifiers == .shift {
                    if first { model.inkNumber(digit, cross: heldModifiers == .shift) }
                    return true
                }
                if model.interactionTool == .chain && heldModifiers.isEmpty && (key == " " || code == 51) {
                    if first { model.chainAction(key == " " ? "next" : "back") }
                    return true
                }
                if heldModifiers.isEmpty && code == 48 {
                    if first { model.openTabHints() }
                    return true
                }
                if code != 53 && heldModifiers.isDisjoint(with: [.command, .control]) { return true }
            }
        }
        if code == 53 {
            if first {
                if model.cancelFilterPreview() {
                    refresh()
                } else if holdingHouseKey || heldCoordinate != nil {
                    clearHousePreview()
                    refresh()
                } else { model.escape() }
            }
            return true
        }
        if key == "v", canPreviewHouse, holdingHouseKey || Self.houseKind(m) != nil {
            if first {
                holdingHouseKey = true
                syncBoardModifiers(m)
            }
            return true
        }
        if key == "z" && (m == .command || m == [.command,.shift]) || key == "y" && m == .command {
            if first { model.history(redo: key == "y" || m.contains(.shift)) }
            return true
        }
        if [115,119,123,124,125,126].contains(code), m.isDisjoint(with: [.control,.option]) {
            model.navigate(code, command: m.contains(.command), shift: m.contains(.shift))
            return true
        }
        if code == 48 && m.isEmpty { if first { model.openTabHints() }; return true }
        if code == 103 && m.isEmpty { if first { model.fillSingles() }; return true }
        if code == 111 {
            if m == .shift { if first { model.openCurrentReasoning() }; return true }
            if m == [.command,.option] { if first { model.openTechniqueChooser() }; return true }
            if m == .option { if first { model.openHint() }; return true }
            if m == .command || m.isEmpty {
                if first { if m.isEmpty { model.openHint() }; model.moveHint(m.isEmpty ? 100 : 1) }
                return true
            }
        }
        if handleAnalysisKey(event, modifiers: m) { return true }
        if m == [.option,.shift], ["r","c","b"].contains(key) {
            return model.holdHouse(letter: key)
        }
        if filterKey(event, modifiers: m, allowAliases: true) { return true }
        if let digit = UInt8(key), digit <= 9 {
            if m == [.option,.shift], digit != 0 { return model.holdHouse(letter: nil, digit: digit) }
            if m == .command && digit > 0 { if first { model.toggleKeyboardCandidate(digit) }; return true }
            guard m.isEmpty || m == .shift else { return false }
            if model.tool == .ink { if first { model.inkNumber(digit, cross: m.contains(.shift)) } }
            else { model.enterKeyboardDigit(digit) }
            return true
        }
        guard m.isEmpty || m == .shift else { return false }
        switch code {
        case 36, 76:
            if !first { return true }
            if m == .shift, model.performAnnotationAction() { return true }
            if m == .shift, !model.choosingTechnique, model.enterChainTranscription(prepare: true) { return true }
            if m.isEmpty { model.enterBoardKey(); return true }
            return false
        case 51 where m.isEmpty, 117 where m.isEmpty:
            if model.tool == .chain { if first && code == 51 { model.chainAction("back") } } else { model.deleteWithKeyboard() }
            return true
        default: break
        }
        if key == "t", m == .shift {
            if first { model.chooseTool(model.tool == .play ? .color : .play) }
            return true
        }
        if m.isEmpty, let tool = Self.toolKeys[key] {
            if first { model.toolKey(tool, down: true, now: time(event)) }; return true
        }
        if m.isEmpty, let palette = Self.paletteKeys[key], model.tool != .play {
            if first { model.holdPalette(palette, down: true) }; return true
        }
        if let group = key == "e" ? 4 : Self.paletteKeys[key] {
            if first, model.tool != .play { model.paletteShortcut(group, shift: m == .shift) }
            return true
        }
        switch key {
        case "x" where m.isEmpty: if first { model.swapPalette() }
        case "h" where m.isEmpty: beginHintKey(event)
        case "q" where m.isEmpty: if first { model.holdReview(true) }
        case "g" where m.isEmpty: if first { model.startKey(down: true, now: time(event)) }
        case "w" where m.isEmpty && model.tool == .ink:
            if first, model.canEdit, model.frozen == nil { model.toggleEraser() }
        case "r": if first { model.clearAnnotations(all: m.isEmpty) }
        case ".", ",":
            if model.tool == .ink && (m == .shift || event.characters == ">" || event.characters == "<") { model.chooseWidth(model.inkWidth + (key == "." ? 1 : -1)) }
            else { model.cycleKeyboardFilter(key == "." ? 1 : -1) }
        case " " where m.isEmpty:
            if first {
                if model.tool == .chain { model.chainAction("next") }
                else if model.tool != .ink && model.hintDigits.nonzeroBitCount == 1 {
                    model.toggleKeyboardCandidate(UInt8(model.hintDigits.trailingZeroBitCount + 1))
                }
            }
        default: return false
        }
        return true
    }
    private func handleReturnQuestion(_ event: NSEvent) -> Bool {
        if event.keyCode == 48 { return false }
        if event.keyCode == 49, window?.firstResponder !== self { return false }
        if event.modifierFlags.contains(.command), ["q", "w", "h", "m"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") { return false }
        if !event.isARepeat {
            if event.keyCode == 53 { model.resolveHeldReturn(convert: false) }
            else if [36, 76].contains(event.keyCode), event.modifierFlags.intersection([.command,.control]).isEmpty {
                model.resolveHeldReturn(convert: true)
            }
            else { model.indicateHeldReturn() }
            if !model.heldReturnPending { window?.makeFirstResponder(self) }
        }
        return true
    }
    // Some Option chords don't reach the responder as keyDown/keyUp. Only while this
    // canvas owns an Option preview, reconcile the physical hold for the box tool.
    private var canSampleBoxKey: Bool {
        guard let window else { return false }
        let continuingHold = sampledBoxKeyDown && model.hasHeldPreview
        return (model.hasOptionPreview || continuingHold) && canPreviewHouse && NSApp.isActive
            && window.isKeyWindow && window.firstResponder === self && !isHiddenOrHasHiddenAncestor
    }

    private func stopBoxKeyTimer() {
        boxKeyTimer?.invalidate()
        boxKeyTimer = nil
        boxKeyCode = nil
        sampledBoxKeyDown = false
    }

    private func sampleBoxKey(_ code: CGKeyCode) {
        guard canSampleBoxKey else { stopBoxKeyTimer(); return }
        let down = CGEventSource.keyState(.combinedSessionState, key: code)
            || CGEventSource.keyState(.hidSystemState, key: code)
        guard down != sampledBoxKeyDown else { return }
        sampledBoxKeyDown = down
        model.toolKey(.boxes, down: down, now: NativeBoardModel.now)
    }

    private func syncBoxKeyTimer() {
        guard canSampleBoxKey else { stopBoxKeyTimer(); return }
        guard boxKeyTimer == nil else { return }
        // Resolve S on the current layout. The usual ANSI position is checked first.
        let printableCodes: [CGKeyCode] = [1] + (0..<50).filter { $0 != 1 }
        guard let code = printableCodes.first(where: { code in
            guard let key = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
                  let event = NSEvent(cgEvent: key) else { return false }
            return event.characters(byApplyingModifiers: [])?.lowercased() == "s"
        }) else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.sampleBoxKey(code)
        }
        boxKeyCode = code
        boxKeyTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func flagsChanged(with event: NSEvent) {
        guard !inputSuspended else { return }
        let mods = event.modifierFlags.intersection(Self.keyModifiers)
        syncBoardModifiers(mods)
        updateBoardCursor(event)
        super.flagsChanged(with: event)
    }

    private func syncBoardModifiers(_ mods: NSEvent.ModifierFlags) {
        model.revealCandidates(all: !holdingHouseKey && mods.isSuperset(of: [.shift,.option]),
                               active: !holdingHouseKey && mods.isSuperset(of: [.shift,.command]))
        if holdingHouseKey || mods != [.shift,.option] { _ = model.holdHouse(letter: nil) }
        model.setCommandDown(mods.contains(.command))
        model.setPreview("option", down: !holdingHouseKey && mods.contains(.option))
        syncBoxKeyTimer()
        if holdingHouseKey { updateKeyboardHouse(mods) }
    }
    override func otherMouseDown(with event: NSEvent) {
        guard !inputSuspended else { return }
        if event.buttonNumber == 2 {
            if let window, !window.makeFirstResponder(self) { return }
            model.retainBoardFocus()
            model.setPreview("middle", down: true)
        } else {
            super.otherMouseDown(with: event)
        }
    }
    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 {
            if !inputSuspended && !holdingHouseKey && event.modifierFlags.contains(.option) {
                model.setPreview("option", down: true)
            }
            model.setPreview("middle", down: false)
        } else { super.otherMouseUp(with: event) }
    }
    override func keyUp(with event: NSEvent) {
        guard !inputSuspended else { return }
        if endHintKey(event) || model.endFilterKey(event.keyCode, at: time(event)) { return }
        let released = character(event)
        if released == "v", holdingHouseKey {
            holdingHouseKey = false
            keyboardHouse = nil
            houseWheelRemainder = 0
            syncBoardModifiers(event.modifierFlags.intersection(Self.keyModifiers))
            refresh()
            return
        }
        model.releaseHouse(released, digit: UInt8(released))
        if released == "q" { model.holdReview(false); return }
        if !released.isEmpty {
            let key = released
            if let tool = Self.toolKeys[key] {
                model.toolKey(tool, down: false, now: time(event))
                return
            }
            if let group = Self.paletteKeys[key] {
                model.holdPalette(group, down: false)
                return
            }
            if key == "g" {
                model.startKey(down: false, now: time(event))
                return
            }
            if key == " " { return }
        }
        super.keyUp(with: event)
    }
    override func scrollWheel(with event: NSEvent) {
        guard !inputSuspended, !model.heldReturnPending else { return }
        if !event.momentumPhase.isEmpty,
           discardHouseMomentum || holdingHouseKey { return }
        if event.momentumPhase.isEmpty { discardHouseMomentum = holdingHouseKey || heldCoordinate != nil }
        if holdingHouseKey || heldCoordinate != nil {
            guard let house = keyboardHouse, canPreviewHouse, heldCoordinate == nil else { return }
            if !event.phase.intersection([.began, .ended, .cancelled]).isEmpty { houseWheelRemainder = 0 }
            let horizontal = event.scrollingDeltaX, vertical = event.scrollingDeltaY
            let delta = -(abs(horizontal) > abs(vertical) ? horizontal : vertical)
            guard delta.isFinite, delta != 0 else { return }
            let offset: Int
            if event.hasPreciseScrollingDeltas {
                if delta * houseWheelRemainder < 0 { houseWheelRemainder = 0 }
                let steps = houseWheelRemainder + delta / 10
                offset = Int(min(9, max(-9, steps)))
                houseWheelRemainder = steps.truncatingRemainder(dividingBy: 1)
            } else {
                offset = delta > 0 ? 1 : -1
            }
            if offset != 0 {
                keyboardHouse = house.stepped(by: offset)
                refresh()
            }
            return
        }
        let delta = -Double(event.scrollingDeltaY) / (event.hasPreciseScrollingDeltas ? 10 : 1)
        if model.trackingInkPointer, model.drag != nil { _ = pointerGeometry() }
        if model.annotationWheel(delta, now: time(event), command: event.modifierFlags.contains(.command),
                                 pointer: point(event)) {
            if model.trackingInkPointer, model.drag != nil { needsDisplay = true }
            updateBoardCursor(event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}
