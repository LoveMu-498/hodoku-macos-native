import AppKit
import Foundation

#if !COMBINED_BOARD_CHECKS
    @main
#endif
enum ToolChecks {
    struct Failure: Error { let message: String }
    static func require(_ ok: Bool, _ message: String) throws {
        if !ok { throw Failure(message: message) }
    }
    static let geometry = BoardGeometry(bounds: CGRect(x: 0, y: 0, width: 470, height: 470))
    static func point(_ cell: Int, _ digit: Int = 0) -> CGPoint {
        let rect = geometry.rect(cell, digit: digit)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    static func main() throws {
        let fm = FileManager.default
        guard let base = ProcessInfo.processInfo.environment["HODOKU_NATIVE_DATA_DIR"] else {
            throw Failure(message: "Set HODOKU_NATIVE_DATA_DIR to an isolated test directory")
        }
        let root = URL(fileURLWithPath: base).appendingPathComponent("tool-tests-" + UUID().uuidString)
        print("Owned temporary fixtures: \(root.path), removed at exit")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try inkCuts()
        try resizeInkEraser(root.appendingPathComponent("resize-ink-eraser"))
        try boxConversions(root.appendingPathComponent("box-conversions"))
        try heldTransfers(root.appendingPathComponent("held-transfers"))
        #if COMBINED_BOARD_CHECKS
        try borrowed39(root.appendingPathComponent("borrowed-39"))
        #endif
        try adoptInkStartMerge(root.appendingPathComponent("ink-start-merge"))
        try recordInkLinks(root.appendingPathComponent("ink-link-records"))
        try ordinaryChainAuthority(root.appendingPathComponent("chain-authority"))
        try liveInkWidth(root.appendingPathComponent("live-ink"))
        try drawingOrder()
        try migration(root)
        try tools(root.appendingPathComponent("native"))
        try paletteShortcuts(root.appendingPathComponent("palette-shortcuts"))
        try alsGestures(root.appendingPathComponent("als-gestures"))
        try heldKeys(root.appendingPathComponent("held-keys"))
        try quietAnnotations(root.appendingPathComponent("quiet-annotations"))
        try purePlay(root.appendingPathComponent("pure-play"))
        print("PASS native annotation transactions, independently saved histories and migration")
    }

    static func paletteShortcuts(_ dir: URL) throws {
        let model = NativeBoardModel(directory: dir, automaticTimers: false)
        model.selectCells([2, 3])
        let initial = model.progress
        for group in 0..<5 {
            model.paletteShortcut(group, shift: false)
            model.paletteShortcut(group, shift: true)
        }
        try require(model.progress == initial, "play mode must not color cells or write undo history")

        model.chooseTool(.color)
        model.paletteShortcut(1, shift: true)
        try require(model.progress.current.marks.map(\.swatch) == [3, 3], "color mode marks the selection")
        model.history(redo: false)
        try require(model.progress.current == initial.current, "color undo restores the whole selection")
        model.history(redo: true)
        try require(model.progress.current.marks.map(\.swatch) == [3, 3], "color redo restores both marks")
        model.history(redo: false)

        model.chooseTool(.play)
        model.toolKey(.color, down: true, now: 1_000)
        model.paletteShortcut(3, shift: true)
        model.toolKey(.color, down: false, now: 1_100)
        try require(model.tool == .play && model.progress.current.marks.map(\.swatch) == [7, 7],
                    "a coloring chord borrows the color tool even if released quickly")
        model.toolKey(.color, down: true, now: 1_700)
        model.history(redo: false)
        model.toolKey(.color, down: false, now: 2_000)
        try require(model.tool == .play && model.progress.current == initial.current,
                    "undo while holding the color tool removes its marks and returns to play")
        print("PASS palette shortcut scope, temporary coloring, undo and redo")
    }

    static func purePlay(_ dir: URL) throws {
        let model = NativeBoardModel(directory: dir, automaticTimers: false, doubleClickMillis: 200)
        var received: [NativeOperationSound] = []
        model.didPlayOperationSound = { received.append($0) }
        model.mouseOptions.operationSoundsEnabled = true
        var options = NativeGeneralOptions()
        // Old native JSON omits the optional key.
        let prior = try JSONEncoder().encode(options)
        let old = try JSONDecoder().decode(NativeGeneralOptions.self, from: prior)
        try require(!old.purePlayMode, "existing settings preserve normal play by default")
        options.purePlayMode = true
        let saved = try JSONEncoder().encode(options)
        model.generalOptions = try JSONDecoder().decode(NativeGeneralOptions.self, from: saved)
        try require(model.generalOptions.purePlayMode, "pure play survives JSON roundtrip")
        for sound in [NativeOperationSound.edit, .clear, .combo, .comboStrong, .save] {
            model.playOperationSound(sound)
        }
        try require(received == [.save], "pure play mutes board cues while file feedback follows the sound setting")
        model.generalOptions.purePlayMode = false
        model.playOperationSound(.comboStrong)
        model.mouseOptions.operationSoundsEnabled = false
        model.playOperationSound(.combo)
        try require(received == [.save, .comboStrong], "combo cues obey the existing sound toggle")
        print("PASS pure-play settings compatibility, persistence and sound gate")
    }

    static func quietAnnotations(_ dir: URL) throws {
        let model = NativeBoardModel(directory: dir, automaticTimers: false, doubleClickMillis: 200)
        var sounds: [NativeOperationSound] = []
        model.didPlayOperationSound = { sounds.append($0) }
        model.mouseOptions.operationSoundsEnabled = true
        for tool in [BoardTool.color, .ink, .chain, .boxes] {
            model.chooseTool(tool)
            for (i, p) in [point(2, 1), point(3, 2)].enumerated() {
                let time = 1000 + i * 500
                let before = model.progress.current
                model.press(p, button: .left, modifiers: [], at: time, geometry: geometry)
                model.release(p, button: .left, at: time + 5, geometry: geometry)
                model.tick(time + 220)
                try require(model.progress.current != before, "valid \(tool) pointer edit")
            }
            try require(sounds.isEmpty, "\(tool) creation is silent")
            if tool == .boxes {
                for time in [2000, 2120] {
                    model.toolKey(.boxes, down: true, now: time)
                    model.toolKey(.boxes, down: false, now: time + 20)
                }
            } else {
                model.clearAnnotations(all: tool == .color)
            }
            model.clearAnnotations(all: false)
            try require(sounds == [.eraseInkBatch], "\(tool) bulk clearing plays once and empty clearing is silent")
            sounds.removeAll()
        }
    }

    static func drawingOrder() throws {
        var order = AnnotationTimeline()
        var page = BoardPage()
        let proof = UUID()
        let key = AnnotationObject.mark(1, 0)
        page.marks = [BoardMark(cell: 1, digit: 0, color: 0)]
        order.observe(page, proof: proof)
        try require(order.later.isEmpty, "existing marks predate a proof")
        page.marks[0].color = 2
        order.observe(page, proof: proof)
        try require(order.later == [key], "recolor above current proof")
        page.marks.removeAll()
        order.observe(page, proof: proof)
        try require(order.later.isEmpty, "erased source dropped from timeline")
        page.marks = [BoardMark(cell: 1, digit: 0, color: 0)]
        order.observe(page, proof: proof)
        try require(order.later == [key], "new mark can reuse the same position")
        order.observe(page, proof: UUID())
        try require(order.later.isEmpty, "new proof starts a fresh timeline")
    }

    static func heldKeys(_ dir: URL) throws {
        let m = NativeBoardModel(directory: dir, automaticTimers: false, doubleClickMillis: 200)
        let first = point(2, 1)
        let last = point(3, 2)
        m.chooseTool(.ink)
        for (i, p) in [first, last].enumerated() {
            m.chooseColor(i)
            m.press(p, button: .left, modifiers: [], at: i * 500, geometry: geometry)
            m.release(p, button: .left, at: i * 500 + 5, geometry: geometry)
            m.tick(i * 500 + 205)
        }
        m.holdPalette(0, down: true)
        var sounds: [NativeOperationSound] = []
        m.didPlayOperationSound = { sounds.append($0) }
        m.mouseOptions.operationSoundsEnabled = true
        let a = CGPoint(x: min(first.x, last.x) - 18, y: min(first.y, last.y) - 18)
        let b = CGPoint(x: max(first.x, last.x) + 18, y: max(first.y, last.y) + 18)
        m.press(a, button: .left, modifiers: .control, at: 1400, geometry: geometry)
        m.holdPalette(0, down: false)
        m.move(b, geometry: geometry)
        try require(
            m.progress.current.ink.strokes.count == 2 && m.frame.erasedInk?.strokes.count == 1,
            "live erase predicts locked group")
        try require(sounds.isEmpty, "eraser previews stay silent")
        m.release(b, button: .left, at: 1410, geometry: geometry)
        try require(m.progress.current.ink.strokes.map(\.group) == [1], "releasing A mid-drag preserves filter")
        try require(sounds == [.eraseInkBatch], "committed rectangle gives one batch cue")
        m.history(redo: false)
        m.press(first, button: .right, modifiers: [], at: 1500, geometry: geometry)
        m.release(first, button: .right, at: 1510, geometry: geometry)
        m.tick(1730)
        try require(m.progress.current.ink.strokes.map(\.group) == [1] && sounds == [.eraseInkBatch, .eraseInk],
                    "single erasure gives the short cue")
        m.press(a, button: .right, modifiers: [], at: 1750, geometry: geometry)
        m.release(a, button: .right, at: 1760, geometry: geometry)
        m.tick(1980)
        try require(sounds == [.eraseInkBatch, .eraseInk], "empty erasure stays silent")
        try require(NativeOperationSound.eraseInk.fileURL == NativeOperationSound.eraseInkBatch.fileURL &&
                    NativeOperationSound.eraseInkBatch.volume > NativeOperationSound.eraseInk.volume &&
                    NativeOperationSound.eraseInk.playbackRate == 1 && NativeOperationSound.eraseInkBatch.playbackRate == 0.8,
                    "batch erasure stretches the same sample at a stronger level")
        m.history(redo: false)
        m.setPreview("option", down: true)
        m.setPreview("middle", down: true)
        m.setPreview("option", down: false)
        try require(m.frame.previewTool == .ink, "paired preview sources")
        let original = m.progress
        m.press(first, button: .left, modifiers: [], at: 2100, geometry: geometry)
        m.release(first, button: .left, at: 2110, geometry: geometry)
        m.tick(2320)
        try require(m.progress.current.ink.strokes.count == 1 && m.frame.editableInkPreview,
                    "middle-button preview keeps the normal circle toggle")
        m.setPreview("middle", down: false)
        m.history(redo: false)
        try require(m.progress.current == original.current, "one undo restores the mark edited during preview")
        m.setPreview("option", down: true)
        m.press(last, button: .left, modifiers: [.option, .shift], at: 2400, geometry: geometry)
        m.release(last, button: .left, at: 2410, geometry: geometry)
        try require(m.progress.current.ink.strokes.contains { $0.group == 0 && $0.kind == .cross },
                    "Option preview keeps Shift-click as a cross")
        m.press(last, button: .right, modifiers: .option, at: 2650, geometry: geometry)
        m.release(last, button: .right, at: 2660, geometry: geometry)
        m.tick(2900)
        try require(m.frame.previewTool == .ink && !m.progress.current.ink.strokes.contains { $0.kind == .cross },
                    "Option preview stays active through a normal right erasure")
        m.setPreview("option", down: false)
        m.toolKey(.boxes, down: true, now: 3000)
        m.toolKey(.boxes, down: false, now: 3390)
        try require(m.tool == .ink, "long tool key returns to previous tool")
        m.toolKey(.boxes, down: true, now: 4000)
        m.toolKey(.boxes, down: false, now: 4010)
        m.toolKey(.boxes, down: true, now: 4500)
        m.toolKey(.boxes, down: false, now: 4510)
        try require(m.tool == .ink, "second settled short press returns to original tool")
        m.press(a, button: .left, modifiers: [], at: 4700, geometry: geometry)
        m.move(b, geometry: geometry)
        let samples = m.drag?.points
        m.setPreview("option", down: true)
        try require(samples != nil && m.drag?.points == samples && m.trackingInkPointer,
                    "holding Option mid-stroke preserves its sampled points")
        m.setPreview("option", down: false)
        m.release(b, button: .left, at: 4800, geometry: geometry)
        try require(m.progress.current.ink.strokes.last?.kind == .line, "the same stroke commits on release")
        m.focus(false, now: 5000)
        try require(m.frame.previewTool == nil, "focus clears transient tools")
    }
    static func inkCuts() throws {
        let grid = BoardGeometry(bounds: CGRect(x: -10, y: -10, width: 120, height: 120))
        let eraser = BoardDrag(points: [CGPoint(x: 40, y: 20), CGPoint(x: 60, y: 80)], rectangle: true, radius: 0)
        var ink = InkToolState()
        ink.strokes = [
            InkStroke(kind: .line, group: 0, width: 0, points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.9)])
        ]
        var rows: [String] = []
        for whole in [false, true] {
            let clipped = ink.erased(eraser, group: nil, whole: whole, geometry: grid)
            for (kind, side) in [("retained", clipped.kept), ("removed", clipped.removed)] {
                for stroke in side.strokes {
                    let a = stroke.points.first!.x
                    let b = stroke.points.last!.x
                    rows.append(
                        "\(whole) \(kind) "
                            + String(
                                format: "%.6f %.6f", locale: Locale(identifier: "en_US_POSIX"), Double(a), Double(b)))
                }
            }
        }
        let gold = try String(contentsOfFile: "native/board/verification/ink-java.tsv", encoding: .utf8)
        try require(rows.joined(separator: "\n") + "\n" == gold, "Java erasure cut endpoints and whole-stroke source")
        let untouched = ink.erased(eraser, group: 1, whole: true, geometry: grid)
        try require(untouched.kept == ink && untouched.removed.strokes.isEmpty, "erase filter at gesture start")
    }

    static func resizeInkEraser(_ dir: URL) throws {
        var saved = BoardProgress()
        let probes = [(120, 183), (175, 205), (225, 205), (270, 205), (385, 205), (385, 183)]
        saved.current.ink.strokes = probes.enumerated().map { group, center in
            let points = [-2, 2].map { geometry.normalized(CGPoint(x: center.0, y: center.1 + $0)) }
            return InkStroke(kind: .line, group: group, width: 0.002, points: points)
        }
        try NativeBoardStore(directory: dir).save(saved)
        let model = NativeBoardModel(directory: dir, automaticTimers: false)
        model.chooseTool(.ink)
        func pointer(_ x: Int) -> CGPoint { CGPoint(x: x, y: 180) }
        func removed() -> [Int] { model.frame.erasedInk?.strokes.map(\.group) ?? [] }

        model.press(pointer(90), button: .right, modifiers: [], at: 1000, geometry: geometry)
        model.move(pointer(145), geometry: geometry)
        try require(removed() == [0], "the initial sweep uses the small eraser")
        // The wheel can arrive at a new location before the next dragged event.
        _ = model.annotationWheel(12, now: 1010, command: false, pointer: pointer(225))
        try require(removed() == [0, 2], "growing immediately erases at the wheel location without widening earlier travel")
        model.move(pointer(310), geometry: geometry)
        try require(removed() == [0, 2, 3], "travel after the wheel uses the larger eraser")
        _ = model.annotationWheel(-12, now: 1020, command: false, pointer: pointer(310))
        try require(removed() == [0, 2, 3], "shrinking keeps the larger sweep in the preview")
        model.move(pointer(410), geometry: geometry)
        try require(removed() == [0, 2, 3, 5] && model.progress.current.ink == saved.current.ink,
                    "the smaller sweep resumes while the original ink remains uncommitted")

        let preview = model.frame.page.ink
        model.release(pointer(410), button: .right, at: 1030, geometry: geometry)
        try require(model.progress.current.ink == preview, "release commits exactly the accumulated preview")
        model.history(redo: false)
        try require(model.progress.current.ink == saved.current.ink, "a single undo restores the entire sweep")
        model.history(redo: true)
        try require(model.progress.current.ink == preview, "redo restores the same cuts")
    }

    static func heldTransfers(_ dir: URL) throws {
        let model = NativeBoardModel(directory: dir, automaticTimers: false)
        var game = BoardProgress()
        var board = NativeBoardSnapshot.blank
        board.candidates = Array(repeating: 511, count: 81)
        board.candidates[37] = 260
        board.candidates[46] = 276
        game.current.board = board
        let start = InkStroke(kind: .cross, group: 1, width: 0.006, cell: 46, digit: 5, start: true)
        let aStarts = [InkStroke(kind: .circle, group: 0, width: 0.006, cell: 37, digit: 3, start: true),
                       InkStroke(kind: .circle, group: 0, width: 0.006, cell: 70, digit: 9, start: true)]
        let aLine = InkStroke(kind: .line, group: 0, width: 0.002, points: [.zero, CGPoint(x: 1, y: 1)])
        var bLine = aLine
        bLine.group = 1
        game.current.ink.strokes = [start, bLine, aLine] + aStarts
        try model.installGame(game)
        model.chooseTool(.ink)
        model.chooseColor(1)
        func selectPair() {
            model.setPreview("middle", down: true)
            model.toolKey(.boxes, down: true, now: 1)
            model.press(point(37), button: .left, modifiers: [], at: 20, geometry: geometry)
            model.move(point(46), geometry: geometry)
            model.release(point(46), button: .left, at: 60, geometry: geometry)
        }
        func waitForPreview() throws {
            model.convertAnnotations()
            try require(!model.canConvertAnnotations && !model.heldEvaluationPending, "Convert must not preview a draft")
            model.enterBoardKey()
            let limit = Date(timeIntervalSinceNow: 5)
            while model.heldEvaluationPending && Date() < limit { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
            try require(model.interactionFrame.preview.count == 26 && model.progress.current == game.current,
                        "First Return must show the 26 results without writing any marks")
        }
        selectPair()
        let borrowed = model.interactionFrame
        try require(borrowed.page.ink.strokes == [start, bLine] && borrowed.inkSources.isEmpty &&
                    borrowed.page.board == game.current.hypothesisBoard(group: 1),
                    "Borrowed S must paint only B's own ink on B's conditional board")
        try waitForPreview()
        model.setPreview("middle", down: false)
        try require(model.progress.current == game.current, "Releasing preview adopted an unconfirmed batch")
        selectPair()
        try waitForPreview()
        model.enterBoardKey()
        try require(model.interactionTool == .boxes && model.heldCanDeliver && model.progress.current == game.current,
                    "Second Return must keep confirmed conclusions inside S")
        model.convertAnnotations()
        model.setPreview("middle", down: false)
        try require(model.progress.current.ink.strokes.filter { $0.hypothesisDerived == true }.count == 26 &&
                    model.progress.current.board == board, "One accepted batch should own all 26 marks")
        model.history(redo: false)
        try require(model.progress.current.ink == game.current.ink, "Origin P cannot undo accepted pair")
        selectPair()
        let branchImage = try BoardPainter.png(model.interactionFrame)
        model.toggleFreeze()
        let snapshot = model.recorder.document.frames.last
        try require(model.frozen?.page == borrowed.page && snapshot?.previewPNG == branchImage &&
                    snapshot?.page == game.current && snapshot?.branchPage == game.current,
                    "Freezing must capture the borrowed view and retain the real position for continuation")
        model.toggleFreeze()

        // Start with an unrelated persistent group. A false tail forces the other
        // candidate in its cell, but cannot prove an arbitrary candidate elsewhere.
        game.current.chains.startSegment(at: .init(atoms: [373], color: 0))
        try model.installGame(game)
        model.chooseTool(.ink)
        model.chooseColor(1)
        model.setPreview("middle", down: true)
        model.toolKey(.chain, down: true, now: 80)
        model.press(point(37, 3), button: .left, modifiers: [], at: 82, geometry: geometry)
        model.release(point(37, 3), button: .left, at: 83, geometry: geometry)
        let chainFrame = model.interactionFrame
        let allTargets = chainFrame.page.chains.previewRelations(board: chainFrame.page.board, boxes: game.current.boxes,
                                                                 ink: game.current.ink)
        try require(allTargets.keys.contains { $0.atoms == [709] } &&
                    !chainFrame.chainRelations.keys.contains { $0.atoms == [709] } &&
                    chainFrame.page.ink.strokes == [start, bLine],
                    "Borrowed L offered an edge supported only by A's live circle starts")
        model.setPreview("middle", down: false)
        model.chooseTool(.chain)
        model.setPreview("middle", down: true)
        model.toolKey(.ink, down: true, now: 100)
        try require(model.interactionFrame.page.ink.strokes.isEmpty, "A new L premise must start independently of ordinary P")
        func target(_ cell: Int, _ digit: Int) {
            model.press(point(cell, digit), button: .left, modifiers: [], at: 120, geometry: geometry)
            model.release(point(cell, digit), button: .left, at: 122, geometry: geometry)
        }
        target(1, 4)
        model.enterBoardKey()
        model.enterBoardKey()
        model.convertAnnotations()
        try require(model.progress.current == game.current, "Unproven endpoint became a real edge")
        target(37, 9)
        model.enterBoardKey()
        model.enterBoardKey()
        try require(model.progress.current == game.current, "An unaccepted target leaked into L")
        model.convertAnnotations()
        model.setPreview("middle", down: false)
        let result = model.progress.current
        try require(result.chains.paths.count == 1 && result.chains.paths[0].nodes.map(\.atoms) == [[373],[379]] &&
                    result.chains.paths[0].edges.first?.strong == true && result.board == board && result.ink == game.current.ink,
                    "Borrowed P must return just the supported strong edge to the original tail")
        model.history(redo: false)
        try require(model.progress.current == game.current, "Original L undo must remove the accepted edge")
        print("PASS held S preview, cancellation, 26 marks and origin undo; L borrowed-P target rejection and one-edge transfer")
    }

    #if COMBINED_BOARD_CHECKS
    static func borrowed39(_ dir: URL) throws {
        var game = BoardProgress(current: BoardPage(board: HypothesisLedgerChecks.recorded39Board))
        game.current.boxes.groups[1] = [37, 39, 46, 48]
        game.current.ink.strokes = [HypothesisLedgerChecks.mark(465, start: true)]
        let model = NativeBoardModel(directory: dir, automaticTimers: false)
        try model.installGame(game)
        model.chooseTool(.chain)
        model.setPreview("middle", down: true)
        model.chooseTool(.boxes)
        try require(!model.inHeldHypothesis, "L must have its own assumption before borrowing S")
        model.chooseTool(.ink)
        model.chooseTool(.boxes)
        try require(model.interactionTool == .ink, "Borrowed P must keep the player there until they mark a starting assumption")
        model.setPreview("middle", down: false)
        model.chooseTool(.ink)
        model.chooseColor(1)
        let cuts: Set<Int> = [363, 453, 553, 733]
        var clock = 100
        func tap(_ tool: BoardTool) {
            model.toolKey(tool, down: true, now: clock)
            model.toolKey(tool, down: false, now: clock + 15)
            clock += 500
        }
        func click(_ cell: Int, _ digit: Int) {
            model.press(point(cell, digit), button: .left, modifiers: [], at: clock, geometry: geometry)
            model.release(point(cell, digit), button: .left, at: clock + 10, geometry: geometry)
            clock += 500
        }
        func preparePair() throws {
            model.setPreview("option", down: true)
            tap(.boxes)
            try require(model.interactionTool == .boxes && model.heldSourceGroup == 1 &&
                        model.interactionFrame.page.boxes.footprint.isEmpty, "Short tap must latch S with a new B draft")
            model.history(redo: false)
            try require(model.progress.current == game.current, "Empty draft undo must stop before the P starter")
            model.chooseColor(0)
            click(40, 5)
            model.chooseColor(1)
            try require(model.heldSourceGroup == 1 && model.interactionFrame.page.boxes.groups[0] == [40],
                        "Switching drawing colors must keep B and previously drawn boxes")
            model.history(redo: false)
            model.press(point(37), button: .left, modifiers: [.option], at: clock, geometry: geometry)
            model.move(point(46), geometry: geometry)
            model.setPreview("middle", down: true)
            model.setPreview("option", down: false)
            model.release(point(46), button: .left, at: clock + 15, geometry: geometry)
            clock += 500
            try require(model.interactionFrame.page.boxes.groups[1] == [37,46] && model.interactionFrame.hypothesisPalaceGroup == 1,
                        "Handing the held preview over during the drag must preserve both endpoints")
        }
        func preview() throws {
            model.enterBoardKey()
            let end = Date(timeIntervalSinceNow: 6)
            while model.heldEvaluationPending && Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
            try require(model.reasoningAction == .confirmBorrowed, "A concrete preview must offer confirmation")
        }
        func derived(_ truth: Bool) -> Set<Int> {
            Set(model.progress.current.ink.strokes.filter { $0.group == 1 && $0.hypothesisDerived == true }
                .compactMap(HypothesisFact.init).filter { $0.truth == truth }.map(\.atom))
        }
        try preparePair()
        try preview()
        model.performReasoningAction(.confirmBorrowed)
        try require(model.progress.current == game.current && model.canConvertAnnotations, "Confirmed cuts still belong to the borrowed board")
        model.chooseTool(.chain)
        let projected = model.interactionFrame.page.board
        try require(cuts.allSatisfy { !InkLinkBasis.present($0, on: projected) }, "L must see all four cuts from S")
        model.setPreview("middle", down: false)
        try require(model.heldReturnPending && model.heldReturnSummary?.contains("4") == true, "Leaving L must ask in the footer")
        let markedCuts = Set(cuts.map { HypothesisFact(atom: $0, truth: false) })
        try require(model.heldReturnPreview?.targets == .marks(markedCuts) &&
                    model.interactionFrame.heldReturnPreview == model.heldReturnPreview &&
                    model.interactionFrame.page.board == game.current.board,
                    "The return review must show each accepted cross at its original candidate position")
        click(74, 3)
        model.resolveHeldReturn(convert: false)
        try require(!model.inHeldHypothesis && model.tool == .ink && model.progress.current == game.current,
                    "Discard must preserve the original P and ordinary four-cell S selection")

        for includeEight in [false, true] {
            try preparePair()
            try preview()
            model.enterBoardKey()
            click(36, 8)
            try preview()
            if includeEight { model.enterBoardKey() }
            if includeEight {
                model.requestHeldReturn()
                try require(model.heldReturnPreview?.targets == .marks(markedCuts.union([.init(atom: 368, truth: true)])),
                            "Footer and canvas must include the confirmed circle alongside the four crosses")
                model.resolveHeldReturn(convert: true)
            } else { model.convertAnnotations() }
            model.setPreview("middle", down: false)
            try require(!model.inHeldHypothesis && model.progress.current.board == game.current.board &&
                        model.progress.current.boxes == game.current.boxes && derived(false) == cuts &&
                        derived(true) == (includeEight ? [368] : []), "Only confirmed facts may enter the original group")
            let transferred = model.progress.current
            model.history(redo: false)
            try require(model.progress.current == game.current, "One P undo must remove the whole delivery")
            model.history(redo: true)
            try require(model.progress.current == transferred, "Redo must restore the exact delivered facts")
            model.history(redo: false)
        }
        print("PASS recorded 39 board: preview handover mid-drag, temporary palettes, shared L board, discard, four crosses with or without the confirmed 8, atomic undo and redo")
    }
    #endif

    static func boxConversions(_ dir: URL) throws {
        let model = NativeBoardModel(directory: dir, automaticTimers: false, doubleClickMillis: 200)
        func fixture(_ string: String, corners: Set<Int> = []) throws -> BoardPage {
            var progress = BoardProgress()
            let values = string.utf8.map { $0 - 48 }
            var board = NativeBoardSnapshot.blank
            board.values = values
            board.fixed = values.map { $0 != 0 }
            board.candidates = values.indices.map { values[$0] == 0 ? board.legalMask(at: $0) : 0 }
            progress.current.board = board
            progress.current.boxes.groups[0] = corners
            try model.installGame(progress)
            model.chooseTool(.ink)
            model.chooseColor(1)
            model.chooseTool(.boxes)
            return progress.current
        }
        var time = 1000
        func mark(_ cell: Int, _ digit: Int) {
            time += 500
            let p = point(cell, digit)
            for t in [time, time + 60] {
                model.press(p, button: .left, modifiers: [], at: t, geometry: geometry)
                model.release(p, button: .left, at: t + 1, geometry: geometry)
            }
        }
        func preview() throws {
            model.convertAnnotations()
            let deadline = Date(timeIntervalSinceNow: 3)
            while model.boxTransfer == nil && Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
            try require(model.boxTransfer != nil, "conversion preview reached from real S double clicks: " + (model.operationMessage ?? "no toast"))
        }
        let original = try fixture("195324687407865901680179000750936018906518370318247569269751843570080190801090700")
        for cell in [25, 26, 80] { mark(cell, 2) }
        try require(model.progress.current.boxes.candidateMarks[0] == [252, 262, 802], "exact repeated digit positions")
        try preview()
        model.clearOperationMessage(identifier: "native-board-operation-message")
        try require(model.boxTransfer?.selected.atoms == [252, 262, 802], "toast lifetime does not own preview")
        model.convertAnnotations()
        try require(model.tool == .ink && model.color == 1 && model.progress.current.board == original.board &&
                    model.progress.current.ink.strokes.filter(\.start).count == 3, "one BUG OR group without changing candidates")
        let reopened = NativeBoardModel(directory: dir, automaticTimers: false)
        try require(reopened.progress.current == model.progress.current, "exact S marks and adopted starts survive reload")
        model.history(redo: false)
        try require(model.progress.current.ink == original.ink, "one P undo removes the entire conversion")
        let rectangle = try fixture("120406789406780120709120406204567891567891234891234567345678912678912345912340678",
                                    corners: [10, 14, 19, 23])
        mark(10, 3)
        mark(14, 5)
        try preview()
        guard let options = model.boxTransfer?.choices, let outer = options.firstIndex(where: { $0.atoms == [173, 255] }) else {
            throw Failure(message: "base 3,5 should yield the complete external row pair")
        }
        try require(options.contains { $0.atoms == [149, 198] }, "inside extras are a separate choice")
        model.selectBoxTransfer(outer)
        model.chooseColor(2)
        model.convertAnnotations()
        try require(model.color == 2 && model.tool == .ink && model.progress.current.board == rectangle.board &&
                    model.progress.current.ink.strokes.allSatisfy { $0.group == 2 && $0.start }, "explicit result and target survive conversion")
        model.convertAnnotations()
        try require(model.tool == .ink, "the extracted pair must be previewed before conversion to a chain")
        model.convertAnnotations()
        let edge = model.progress.current.chains.paths.last?.edges.last
        try require(model.tool == .chain && edge?.strong == true && edge?.inkOrigin != nil &&
                    model.progress.current.board == rectangle.board, "one certified pair transfers to one supported chain edge")
        print("PASS S double-click candidate positions, BUG+3 verification, marked 3/5 rectangle inside/outside, P undo, reload and one certified P to L edge")
    }

    static func adoptInkStartMerge(_ dir: URL) throws {
        var fixture = BoardProgress()
        fixture.current.board = .blank
        fixture.current.board.candidates = Array(repeating: 511, count: 81)
        let inputs: [(cell: Int, digit: Int, group: Int, kind: InkStroke.Kind, start: Bool)] = [
            (46, 5, 0, .circle, true), (48, 4, 0, .circle, true), (39, 6, 0, .circle, true),
            (46, 5, 1, .cross, true), (39, 6, 1, .cross, false),
        ]
        fixture.current.ink.strokes = inputs.map {
            InkStroke(kind: $0.kind, group: $0.group, width: 0.005, cell: $0.cell, digit: $0.digit, start: $0.start)
        }
        try NativeBoardStore(directory: dir).save(fixture)
        let model = NativeBoardModel(directory: dir, automaticTimers: false)
        model.chooseTool(.ink)
        model.chooseColor(1)
        let deadline = Date(timeIntervalSinceNow: 2)
        while model.inkStartMergeOffers.isEmpty && Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        guard let offer = model.inkStartMergeOffers.first else { throw Failure(message: "missing cross-color merge") }
        try require(model.progress.current == fixture.current, "an automatic merge preview does not commit")
        try require(model.performAnnotationAction(), "the shared annotation action adopts the sole merge proposal")
        let applied = model.progress.current
        try require(applied.board == fixture.current.board && model.progress.inkHistory.undo == [fixture.current.ink],
                    "adoption is one ink history transaction with all four board arrays intact")
        let stages = Array(model.recorder.document.frames.suffix(2))
        try require(stages.map(\.kind) == ["doodle-or-input", "doodle-or-result"] &&
                    stages.allSatisfy { $0.page.board == applied.board && $0.previewPNG != nil && $0.text.contains("至少一个为真") },
                    "source and result are frozen together using the existing OR replay operation")
        let reopened = NativeBoardModel(directory: dir, automaticTimers: false)
        try require(reopened.progress.current == applied, "the derived result and old proof survive reopening")
        reopened.chooseTool(.ink)
        reopened.chooseColor(1)
        reopened.setPreview("option", down: true)
        try require(reopened.frame.inkSources.count == inputs.count, "holding Option reads all archived source marks")
        reopened.setPreview("option", down: false)
        reopened.history(redo: false)
        try require(reopened.progress.current == fixture.current, "one undo restores both original active branches")
        try require(!reopened.adoptInkStartMerge(offer), "an old selection cannot be used after changing the source")
    }

    static func recordInkLinks(_ dir: URL) throws {
        var fixture = BoardProgress()
        fixture.current.board = .blank
        fixture.current.board.candidates = Array(repeating: 511, count: 81)
        fixture.current.board.candidates[23] &= ~NativeBoardSnapshot.bit(8)
        let start = 465, kept = 368, excluded = 416, ordinary = 455, fill = 323, removal = 776
        for cell in 47...53 {
            fixture.current.board.candidates[cell] &= ~NativeBoardSnapshot.bit(5)
        }
        func mark(_ atom: Int, _ kind: InkStroke.Kind, start: Bool = false, outlined: Bool = false) -> InkStroke {
            InkStroke(kind: kind, group: 0, width: 0.005, cell: atom / 10, digit: atom % 10,
                      outlined: outlined, start: start)
        }
        fixture.current.ink.strokes = [mark(start, .cross, start: true), mark(kept, .circle),
                                      mark(excluded, .circle), mark(ordinary, .circle),
                                      mark(fill, .circle, outlined: true), mark(removal, .cross, outlined: true)]
        try NativeBoardStore(directory: dir).save(fixture)
        let model = NativeBoardModel(directory: dir, automaticTimers: false, doubleClickMillis: 200)
        try model.addGameSavePoint("Earlier")
        let earlier = model.progress.extra!.savePoints!.last!.progress
        model.chooseTool(.ink)
        model.inspectSource()
        try require(model.mergedInkLinkPreview == nil && model.reusableInkLinks.isEmpty,
                    "reasoning preview does not show or record relationships")
        model.inspectSource()
        try require(model.progress.current.board.values[fill / 10] == 3 &&
                    !InkLinkBasis.present(removal, on: model.progress.current.board) &&
                    model.mergedInkLinkPreview == nil && model.reusableInkLinks.isEmpty && !model.canConvertAnnotations,
                    "ordinary conclusions still apply without generating a relationship list")
        try model.restoreGameSavePoint(earlier)
        var current = model.progress
        let pair = [start, kept]
        current.current.ink = InkStartMerge.adopted(
            .init(source: 1, original: pair + [excluded], result: pair, branches: [0], usesNativeProof: false),
            in: current.current.ink, destination: 0, width: 0.005, light: nil)
        let mergedDir = dir.appendingPathComponent("merged")
        try NativeBoardStore(directory: mergedDir).save(current)
        let merged = NativeBoardModel(directory: mergedDir, automaticTimers: false)
        merged.chooseTool(.ink)
        try require(merged.mergedInkLinkPreview == nil && merged.reusableInkLinks.isEmpty,
                    "merged starts await explicit conversion")
        try require(merged.performAnnotationAction(), "conversion previews the merged pair")
        let preview = merged.mergedInkLinkPreview
        try require(preview?.basis.left == [kept] && preview?.basis.right == [start] &&
                    preview?.basis.strong == true && merged.reusableInkLinks.isEmpty,
                    "only the two live merged starts appear, with no pre-merge proposals")
        merged.escape()
        try require(merged.mergedInkLinkPreview == nil && merged.reusableInkLinks.isEmpty, "Escape discards the preview")
        try require(merged.performAnnotationAction(), "reopen the exact pair")
        merged.enterBoardKey()
        let record = merged.reusableInkLinks.first
        try require(merged.mergedInkLinkPreview == nil && merged.reusableInkLinks.count == 1 &&
                    record?.basis == preview?.basis && record?.board == fixture.current.board &&
                    merged.progress.current.board == fixture.current.board &&
                    merged.recorder.document.frames.suffix(2).allSatisfy { $0.previewPNG != nil },
                    "Return records only the selected strong relation and original evidence: \(merged.problem ?? "")")
        try require(!merged.canConvertAnnotations, "conversion cannot duplicate an existing record")
        try merged.restoreGameSavePoint(earlier)
        try require(merged.reusableInkLinks.first == record, "a save point in the same attempt preserves later records")

        func click(_ atom: Int, in model: NativeBoardModel, at time: Int) {
            let p = point(atom / 10, atom % 10)
            let flags: BoardModifiers = model.frame.previewTool == .chain ? .option : []
            model.press(p, button: .left, modifiers: flags, at: time, geometry: geometry)
            model.release(p, button: .left, at: time + 5, geometry: geometry)
            model.tick(time + 220)
        }
        let resumed = NativeBoardModel(directory: mergedDir, automaticTimers: false, doubleClickMillis: 200)
        try require(resumed.reusableInkLinks.first == record, "reopening this attempt preserves the evidence")
        resumed.chooseTool(.ink)
        resumed.clearAnnotations(all: false)
        resumed.chooseTool(.chain)
        // Either endpoint is a valid tail for the recorded relation.
        click(kept, in: resumed, at: 1500)
        resumed.setPreview("option", down: true)
        try require(resumed.frame.inkChainTargets.contains([start]), "the reverse endpoint has an ink-only preview cue")
        resumed.setPreview("option", down: false)
        click(start, in: resumed, at: 1800)
        let accepted = resumed.progress.current.chains.paths[0]
        try require(resumed.chainSession.inkReview.isEmpty && accepted.edges.first?.inkOrigin?.recordID == record?.id,
                    "valid recorded edge connects directly and retains the evidence ID")
        resumed.history(redo: false)
        try require(resumed.progress.current.chains.paths[0].edges.isEmpty && resumed.reusableInkLinks.first == record,
                    "undo removes the edge and keeps the explicit record")
        resumed.chooseTool(.play)
        resumed.resetOrdinaryCandidates()
        try require(resumed.reusableInkLinks.first?.needsReview(on: resumed.progress.current.board) == true,
                    "restored facts prompt a fresh check")
        resumed.chooseTool(.chain)
        resumed.setPreview("option", down: true)
        click(start, in: resumed, at: 2100)
        resumed.setPreview("option", down: false)
        try require(resumed.chainSession.inkReview.isEmpty && resumed.progress.current.chains.paths[0].edges.isEmpty,
                    "a widened candidate set is not offered as an eligible edge")

        var unavailable = resumed.progress
        unavailable.current.ink = current.current.ink
        for fillEndpoint in [false, true] {
            unavailable.current.board = fixture.current.board
            if fillEndpoint {
                unavailable.current.board.values[start / 10] = UInt8(start % 10)
                unavailable.current.board.candidates[start / 10] = 0
            } else {
                unavailable.current.board.candidates[start / 10] &= ~NativeBoardSnapshot.bit(UInt8(start % 10))
            }
            let unavailableDir = dir.appendingPathComponent(fillEndpoint ? "filled-endpoint" : "removed-endpoint")
            try NativeBoardStore(directory: unavailableDir).save(unavailable)
            let hidden = NativeBoardModel(directory: unavailableDir, automaticTimers: false)
            hidden.chooseTool(.ink)
            try require(!hidden.canConvertAnnotations && hidden.mergedInkLinkPreview == nil &&
                        hidden.reusableInkLinks.isEmpty && hidden.progress.extra?.inkLinkRecords?.first == record,
                        "filled or removed candidates hide the relation while preserving its evidence")
        }

        let previous = resumed.recorder.document
        try resumed.installGame(resumed.progress)
        try require(resumed.reusableInkLinks.isEmpty && resumed.recorder.document.id != previous.id,
                    "a different attempt with identical givens starts with no reusable links")
        print("PASS ink links: explicit recording, archived preview, save point, restart, stale evidence, reverse connection and undo")
    }

    static func ordinaryChainAuthority(_ dir: URL) throws {
        var full = NativeBoardSnapshot.blank
        full.candidates = Array(repeating: 511, count: 81)
        let nodes = [1, 11, 91].map { ChainToolNode(atoms: [$0], color: 0) }
        let loop = ChainToolPath(nodes: nodes, edges: [true, false, true].map {
            ChainToolEdge(strong: $0, color: 0)
        }, closed: true)
        let link = ChainToolPath(nodes: Array(nodes.prefix(2)), edges: [loop.edges[0]], closed: false)
        func reading(_ board: NativeBoardSnapshot, _ path: ChainToolPath, named name: String) throws
            -> (NativeBoardModel, NativeHintReading) {
            var game = BoardProgress()
            game.current.board = board
            let starts = [0, 1].map {
                InkStroke(kind: .circle, group: 1, width: 0.005, cell: $0, digit: 1, start: true)
            }
            let basis = InkLinkBasis(left: [1], right: [11], rule: .circleStarts, strokes: starts)
            let record = InkLinkRecord(basis: basis, board: board, reusable: true)
            var connected = path
            connected.edges[0].inkOrigin = .init(recordID: record.id, confirmedBoard: board)
            game.current.chains.paths = [connected]
            game.extra = NativeGameContext(inkLinkRecords: [record])
            let folder = dir.appendingPathComponent(name)
            try NativeBoardStore(directory: folder).save(game)
            let model = NativeBoardModel(directory: folder, automaticTimers: false)
            model.chooseTool(.chain)
            model.inspectSource()
            let deadline = Date().addingTimeInterval(8)
            while model.hintRequestPending && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            guard let result = model.reading, result.isFinal, model.chainInkSources == [record],
                  result.stages.contains(where: { $0.text.contains("B 组（紫色）假设 R1C1(1)、R1C2(1) 至少一个为真。") &&
                      $0.text.contains(basis.statement) }) else {
                throw Failure(message: "Missing authored reading or original ink evidence for " + name)
            }
            return (model, result)
        }
        let (conditional, assumed) = try reading(full, loop, named: "assumed")
        let before = conditional.progress
        let frames = conditional.recorder.document.frames.count
        try require(assumed.step.placementCell == 0 && assumed.step.placementDigit == 1 &&
                    assumed.step.authoredConclusions?.truths == [1] && assumed.step.applying(to: full) == nil,
                    "An assumed placement must stay readable and transcribable")
        try require(!conditional.applyHint(id: assumed.id) && conditional.operationMessageTone == .warning,
                    "Apply must reject an assumed loop even after the player accepted an ink source")
        try require(conditional.reasoningAction == .previewOnly, "Conditional conclusion must be preview-only on the toolbar")
        conditional.performReasoningAction(.apply(assumed.id))
        conditional.enterBoardKey()
        conditional.inspectSource()
        try require(conditional.progress == before && conditional.recorder.document.frames.count == frames &&
                    conditional.reading?.id == assumed.id, "Conditional Apply, Return and analysis must preserve the board and reading")
        try require(conditional.enterChainTranscription(prepare: true), "Conditional steps must still enter transcription")
        conditional.select(55)
        for group in [1, 2] {
            conditional.chooseColor(group)
            conditional.toggleStart()
            conditional.inkNumber(9, cross: group == 1)
            let untouched = conditional.progress
            try require(!conditional.applyHint(id: assumed.id) && conditional.progress == untouched &&
                        conditional.transcriptionProblem != nil, "Complementary unrelated starts cannot authorize transcription")
        }
        conditional.cancelChainTranscription()
        conditional.enterBoardKey()
        try require(conditional.progress.current.ink.strokes.count == 2 && conditional.progress.current.ink.strokes.allSatisfy(\.start) &&
                    conditional.progress.current.board == full && conditional.progress.boardUndo.isEmpty,
                    "Unverified transcriptions cannot supply any shared P conclusion")
        var conjugate = full
        for cell in 2..<9 { conjugate.candidates[cell] &= ~NativeBoardSnapshot.bit(1) }
        var threePlaces = conjugate
        threePlaces.candidates[2] |= NativeBoardSnapshot.bit(1)
        let (branch, conditionalLink) = try reading(threePlaces, link, named: "branch")
        try require(!conditionalLink.step.hasBoardAuthority(on: threePlaces) && branch.enterChainTranscription(prepare: true),
                    "Three row positions must keep the link conditional")
        branch.chooseColor(1)
        branch.select(2)
        branch.toggleStart()
        branch.inkNumber(1, cross: true)
        try require(branch.applyHint(id: conditionalLink.id), "The third position being false should prove the strong link")
        let derived = branch.progress.current.ink.strokes.filter { $0.hypothesisDerived == true }
        let expectedAtoms = Set([91, 101, 111, 181, 191, 201])
        try require(Set(derived.compactMap(HypothesisFact.init)) == Set(expectedAtoms.map { HypothesisFact(atom: $0, truth: false) }) &&
                    branch.progress.current.hypothesisBatches?.count == 1 && branch.progress.current.board == threePlaces,
                    "Branch-certified transcription must store all six removals with their source")
        branch.chooseTool(.chain)
        branch.history(redo: false)
        try require(!branch.progress.current.ink.strokes.contains { $0.hypothesisDerived == true } &&
                    branch.progress.current.ink.strokes.contains { $0.start }, "L undo must retract the certified batch only")
        let (real, proven) = try reading(conjugate, link, named: "proven")
        var expected = conjugate
        for cell in [9, 10, 11, 18, 19, 20] { expected.candidates[cell] &= ~NativeBoardSnapshot.bit(1) }
        try require(proven.step.applying(to: full) == nil, "A branch proof must not authorize another board")
        real.setPreview("middle", down: true)
        try require(!real.applyHint(id: proven.id), "Held preview must block the ordinary Apply button on a proven reading")
        real.enterBoardKey()
        real.setPreview("middle", down: false)
        try require(real.progress.current.board == conjugate && real.progress.boardUndo.isEmpty,
                    "Held Return must never apply an open real-board proof")
        try require(real.applyHint(id: proven.id) && real.progress.current.board == expected &&
                    real.progress.boardUndo.last == conjugate, "An independently verified conjugate link must remove all six candidates")
        var absent = conjugate
        absent.candidates[0] &= ~NativeBoardSnapshot.bit(1)
        let invalid = try link.analyze(board: absent)
        try require(invalid.status == .invalid && invalid.step == nil, "An absent endpoint must not yield an executable hint")
        print("PASS chain authority: blocked assumed placement and both unsupported complementary transcriptions, six branch removals recorded and undone, six real removals applied")
    }

    static func liveInkWidth(_ dir: URL) throws {
        let m = NativeBoardModel(directory: dir, automaticTimers: false, doubleClickMillis: 200)
        m.chooseTool(.ink)
        m.chooseWidth(0)
        var sounds: [NativeOperationSound] = []
        m.didPlayOperationSound = { sounds.append($0) }
        m.mouseOptions.operationSoundsEnabled = true
        let start = point(22, 1)
        let end = point(23, 9)
        for (index, modifiers) in [BoardModifiers(), .shift].enumerated() {
            m.press(start, button: .left, modifiers: modifiers, at: index * 500, geometry: geometry)
            for sample in 1...64 {
                let t = CGFloat(sample) / 65
                m.move(CGPoint(x: start.x + (end.x - start.x) * t,
                               y: start.y + (end.y - start.y) * t + 8 * sin(t * .pi)), geometry: geometry)
            }
            m.release(end, button: .left, at: index * 500 + 10, geometry: geometry)
        }
        let freehand = m.progress.current.ink.strokes
        try require(freehand.map(\.kind) == [.line, .ellipse] && sounds.isEmpty, "drawing free ink gives visual feedback alone")
        try require(freehand[0].points.count > 60 && freehand[0].points.last == geometry.normalized(end) &&
                    freehand[1].points.count == 2, "dense trace samples and release point are committed")
        let marks: [(CGPoint, BoardModifiers)] = [(point(2, 1), []), (point(2, 2), []), (point(2, 4), .shift)]
        for (i, (p, modifiers)) in marks.enumerated() {
            let at = 1000 + i * 500
            m.press(p, button: .left, modifiers: modifiers, at: at, geometry: geometry)
            m.release(p, button: .left, at: at + 5, geometry: geometry)
            m.tick(at + 210)
        }
        let authored = m.progress.current.ink.strokes
        try require(authored.map(\.kind) == [.line, .ellipse, .circle, .circle, .cross], "two circles and one cross authored")
        let historyCount = m.progress.inkHistory.undo.count
        m.chooseWidth(3)
        let thick = m.progress.current.ink.strokes
        try require(Array(thick.prefix(2)) == freehand && thick.count == authored.count,
                    "live resize preserves the drawn freehand ink and all mark positions")
        try require(thick.suffix(3).allSatisfy { $0.width > authored.last!.width }, "all existing circles and crosses resize")
        try require(m.frame.page.ink.strokes.filter { $0.cell != nil }.allSatisfy { $0.width == thick.last!.width },
                    "the live board and its reasoning overlays use the chosen width")
        try require(m.progress.inkHistory.undo.count == historyCount, "pen width does not add an undo step")
        m.history(redo: false)
        try require(m.progress.current.ink.strokes == Array(thick.dropLast()), "undo keeps the chosen width")
        m.history(redo: true)
        let saved = try NativeBoardStore(directory: dir).load()
        try require(saved.current.ink.strokes == thick, "redo and saved marks keep the chosen width")
    }

    static func migration(_ dir: URL) throws {
        let before = NativeBoardSnapshot.example
        let rawBoard = try JSONSerialization.jsonObject(with: JSONEncoder().encode(before))
        let oldMark = ["cell": 2, "digit": 1, "color": 0]
        let old: [String: Any] = [
            "version": 1, "current": ["board": rawBoard, "marks": [oldMark]],
            "boardUndo": [rawBoard], "boardRedo": [], "markUndo": [[]], "markRedo": [[oldMark]],
        ]
        let oldURL = dir.appendingPathComponent("board-v1.json")
        let data = try JSONSerialization.data(withJSONObject: old)
        try data.write(to: oldURL)
        let store = NativeBoardStore(directory: dir)
        let new = try store.load()
        try require(
            new.version == 3 && new.current.marks[0].color == 3 && new.markRedo[0] == new.current.marks,
            "old teal history")
        try require(
            new.boardUndo == [before] && !FileManager.default.fileExists(atPath: store.file.path), "read-only import")
        try store.save(new)
        let restored = try NativeBoardStore(directory: dir).load()
        try require(try Data(contentsOf: oldURL) == data && restored == new, "separate old and new progress")
    }

    static func tools(_ dir: URL) throws {
        let m = NativeBoardModel(directory: dir, automaticTimers: false, doubleClickMillis: 200)
        let original = m.progress.current.board
        var clock = 100
        func click(_ p: CGPoint, flags: BoardModifiers = [], button: BoardButton = .left, after: Int = 300) {
            clock += after
            m.press(p, button: button, modifiers: flags, at: clock, geometry: geometry)
            m.release(p, button: button, at: clock + 1, geometry: geometry)
        }
        func draw(_ a: CGPoint, _ b: CGPoint, flags: BoardModifiers = [], button: BoardButton = .left) {
            clock += 300
            m.press(a, button: button, modifiers: flags, at: clock, geometry: geometry)
            m.move(b, geometry: geometry)
            m.release(b, button: button, at: clock + 10, geometry: geometry)
        }
        let a = point(2, 1)
        let b = point(3, 2)
        m.chooseTool(.ink)
        click(a)
        click(a, after: 100)
        try require(m.progress.current.ink.strokes.map(\.kind) == [.cross], "double replaces first circle")
        click(a)
        try require(m.progress.current.ink.strokes.count == 2, "circle and cross may coexist")
        m.chooseColor(2)
        draw(point(9), point(29))
        let beforeUndo = m.progress.current.ink
        m.history(redo: false)
        try require(m.progress.current.ink.strokes.count == 2, "single drag undo")
        m.history(redo: true)
        try require(m.progress.current.ink == beforeUndo, "redo full stroke")
        m.chooseTool(.boxes)
        draw(point(3), point(13))
        let boxes = m.progress.current.boxes
        try require(boxes.footprint.contains(3) && boxes.footprint.contains(13), "S drag membership")
        m.chooseTool(.chain)
        click(a)
        click(b)
        let chain = m.progress.current.chains
        try require(chain.hasConnected(21), "L adds an edge")
        m.history(redo: false)
        try require(
            !m.progress.current.chains.hasConnected(21) && m.progress.current.boxes == boxes, "independent L undo")
        m.history(redo: true)
        m.chooseTool(.ink)
        try require(
            m.progress.current.ink == beforeUndo && m.progress.current.board == original,
            "tools preserve board and other layers")
        m.toggleFreeze()
        let frozen = try BoardPainter.png(m.frame, size: 360)
        click(a)
        try require(try BoardPainter.png(m.frame, size: 360) == frozen, "frozen annotation image immutable")
        m.toggleFreeze()
        try m.prepareToQuit()
        let restored = try NativeBoardStore(directory: dir).load()
        try require(restored == m.progress, "all annotation layers and histories round-trip")
    }

    static func alsGestures(_ dir: URL) throws {
        let model = NativeBoardModel(directory: dir, automaticTimers: false, doubleClickMillis: 200)
        var progress = BoardProgress()
        progress.current.board = .blank
        progress.current.board.candidates[13] = 260 // 3, 9
        progress.current.board.candidates[22] = 36 // 3, 6
        progress.current.board.candidates[58] = 5 // 1, 3
        progress.current.boxes.groups[0] = [13]
        progress.current.boxes.groups[1] = [13]
        progress.current.boxes.groups[2] = [58]
        try model.installGame(progress)
        model.chooseTool(.boxes)
        var time = 0
        func click(_ cell: Int, _ button: BoardButton = .left, after: Int = 300) {
            let p = point(cell, 3)
            time += after
            model.press(p, button: button, modifiers: [], at: time, geometry: geometry)
            model.release(p, button: button, at: time + 1, geometry: geometry)
        }
        func doubleClick(_ cell: Int, _ button: BoardButton = .left) {
            click(cell, button)
            click(cell, button, after: 100)
        }

        click(22)
        try require(model.progress.current.boxes.groups[0] == [13, 22], "candidate single click adds its whole cell immediately")
        click(22, .right)
        try require(model.progress.current.boxes.groups[0] == [13], "candidate single right click removes its whole cell immediately")
        click(22)
        doubleClick(13)
        let marked = model.progress.current.boxes
        try require(marked.groups[0] == [13, 22] && marked.alsMarks[0] == [3] && marked.alsMarks[1].isEmpty,
                    "candidate double click only marks the active box")
        try require(marked.als(in: progress.current.board).first?.digits[3] == [133, 223],
                    "the marked ALS digit includes both real candidate positions")
        doubleClick(22)
        try require(model.progress.current.boxes.candidateMarks[0] == [133, 223] &&
                    model.progress.current.boxes.alsMarks[0] == [3], "a second anchor turned off the ALS digit")
        doubleClick(13)
        try require(model.progress.current.boxes.candidateMarks[0] == [223] &&
                    model.progress.current.boxes.alsMarks[0] == [3], "removing the first anchor removed both group circles")
        doubleClick(22)
        try require(model.progress.current.boxes.candidateMarks[0].isEmpty &&
                    model.progress.current.boxes.alsMarks[0].isEmpty, "removing the last anchor retained the ALS digit")
        model.history(redo: false)
        try require(model.progress.current.boxes.candidateMarks[0] == [223] &&
                    model.progress.current.boxes.alsMarks[0] == [3], "undo failed to restore both visual roles")
        doubleClick(13)
        model.chooseColor(4)
        let resting = try BoardPainter.png(model.frame, size: 360)
        model.setPreview("middle", down: true)
        try require(try BoardPainter.png(model.frame, size: 360) == resting, "unrelated color does not preview another pair")
        model.setPreview("middle", down: false)
        model.chooseColor(0)
        let activeResting = try BoardPainter.png(model.frame, size: 360)
        model.setPreview("middle", down: true)
        try require(try BoardPainter.png(model.frame, size: 360) != activeResting, "middle-held ALS preview changes drawing")
        model.setPreview("middle", down: false)
        try require(try BoardPainter.png(model.frame, size: 360) == activeResting, "release restores ALS drawing")

        model.chooseColor(1)
        doubleClick(13)
        model.chooseColor(2)
        doubleClick(58)
        let all = model.progress.current.boxes
        let sets = all.als(in: progress.current.board)
        try require(sets.count == 3 && sets[0].restricts(3, with: sets[2]) && !sets[0].restricts(3, with: sets[1]),
                    "mutually visible digit positions create an RCC, but an overlapping position does not")

        model.chooseColor(4)
        doubleClick(58, .right)
        try require(model.progress.current.boxes.groups == all.groups && model.progress.current.boxes.alsMarks[2].isEmpty &&
                    model.frame.palette == 4, "a unique off-palette box accepts a right double click without changing palette")
        doubleClick(58)
        try require(model.progress.current.boxes == all && model.frame.palette == 4,
                    "a unique off-palette box accepts a left double click without adding the cell elsewhere")
        let history = model.progress.boxHistory
        doubleClick(13, .right)
        try require(model.progress.current.boxes == all && model.progress.boxHistory == history,
                    "double click that misses the active group rolls back the first erase in all groups")
        model.chooseColor(0)
        doubleClick(13, .right)
        try require(model.progress.current.boxes.groups == all.groups && model.progress.current.boxes.alsMarks[0] == [3] &&
                    model.progress.current.boxes.candidateMarks[0] == [223] &&
                    model.progress.current.boxes.alsMarks[1] == [3], "right double click keeps the other manual anchor")
        model.history(redo: false)
        try require(model.progress.current.boxes == all, "one undo restores the double-click mark")

        click(13, .right)
        time += 100
        let start = point(13, 3), end = CGPoint(x: start.x + 12, y: start.y + 12)
        model.press(start, button: .right, modifiers: [], at: time, geometry: geometry)
        model.move(end, geometry: geometry)
        model.release(end, button: .right, at: time + 10, geometry: geometry)
        try require(model.progress.current.boxes.groups == all.groups && model.progress.current.boxes.alsMarks[0].isEmpty &&
                    model.progress.current.boxes.alsMarks[1] == [3] && model.progress.current.boxes.candidateMarks[0].isEmpty &&
                    model.progress.current.boxes.candidateMarks[1] == [133], "a single hit clears every anchor only in the target group")
        model.history(redo: false)
        try require(model.progress.current.boxes == all, "one undo restores the batch erase")

        model.holdPalette(0, down: true)
        click(13, .right)
        model.holdPalette(0, down: false)
        try require(model.progress.current.boxes.groups == [[22], [13], [58], [], [], []],
                    "held palette scopes the right click at an overlapping cell")
        model.history(redo: false)

        model.holdPalette(0, down: true)
        time += 300
        let upper = point(13), lower = point(22)
        model.press(upper, button: .right, modifiers: [], at: time, geometry: geometry)
        model.move(lower, geometry: geometry)
        model.holdPalette(0, down: false)
        model.release(lower, button: .right, at: time + 10, geometry: geometry)
        try require(model.progress.current.boxes.groups == [[], [13], [58], [], [], []],
                    "right drag keeps the pressed palette after the palette key is released")
        model.history(redo: false)

        model.holdPalette(0, down: true)
        model.chooseColor(1)
        click(13, .right)
        time += 100
        model.press(start, button: .right, modifiers: [], at: time, geometry: geometry)
        model.move(end, geometry: geometry)
        model.holdPalette(0, down: false)
        model.release(end, button: .right, at: time + 10, geometry: geometry)
        try require(model.progress.current.boxes.groups == all.groups && model.progress.current.boxes.alsMarks[0].isEmpty &&
                    model.progress.current.boxes.alsMarks[1] == [3], "right double drag erases markers from the held group after key release")
        model.history(redo: false)
        try require(model.progress.current.boxes == all, "one undo restores held-group erasure")

        model.chooseTool(.play)
        model.select(13)
        model.toggleKeyboardCandidate(3)
        let changed = model.progress.current
        try require(changed.boxes.als(in: changed.board).first?.digits[3] == [223] && changed.boxes.alsMarks[0] == [3] &&
                    changed.boxes.candidateMarks[0] == [223] && changed.boxes.alsMarks[1].isEmpty &&
                    changed.boxes.candidateMarks[1].isEmpty,
                    "valid ALS marks follow remaining candidates and invalid marks clear")
        try model.prepareToQuit()
        let restored = try NativeBoardStore(directory: dir).load()
        try require(restored == model.progress, "ALS markers and their history survive reopening")
        let legacy = Data(#"{"groups":[[13],[],[],[],[],[]]}"#.utf8)
        try require(try JSONDecoder().decode(BoxToolState.self, from: legacy).alsMarks.allSatisfy(\.isEmpty),
                    "old box records load with empty ALS marks")

        let groupedOnly = Data(#"{"groups":[[13,22],[],[],[],[],[]],"alsMarks":[[3],[],[],[],[],[]]}"#.utf8)
        var older = try JSONDecoder().decode(BoxToolState.self, from: groupedOnly)
        older.pruneALS(on: changed.board)
        try require(older.alsMarks[0] == [3] && older.candidateMarks[0].isEmpty,
                    "a group-only save invented a clicked candidate")
        var soleAnchor = marked
        soleAnchor.pruneALS(on: changed.board)
        try require(soleAnchor.alsMarks[0] == [3] && soleAnchor.candidateMarks[0].isEmpty &&
                    soleAnchor.als(in: changed.board).first?.digits[3] == [223],
                    "deleting the only anchor on the board lost the surviving ALS digit or invented a new transfer input")
        try alsPreviewRings()
        print("PASS ALS whole-cell singles, unique and overlapping doubles, drag erase, scoped RCC previews, live candidates and persistence")
    }

    private static func alsPreviewRings() throws {
        var previewBoard = NativeBoardSnapshot.blank
        previewBoard.candidates = Array(repeating: 0, count: 81)
        let previewCandidates: [(Int, [UInt8])] = [(13, [3, 9]), (22, [3, 6]), (31, [3, 7, 9]), (32, [3, 7]), (48, [3, 4, 9]),
                                                   (51, [3, 9]), (58, [1, 3]), (59, [3, 5]), (66, [1, 4]), (67, [1, 4, 7])]
        for (cell, candidates) in previewCandidates {
            previewBoard.candidates[cell] = candidates.reduce(0) { $0 | NativeBoardSnapshot.bit($1) }
        }
        var previewBoxes = BoxToolState()
        previewBoxes.groups[0] = [13, 22]
        previewBoxes.groups[1] = [58, 66]
        previewBoxes.groups[2] = [48, 51]
        previewBoxes.editCandidate(cell: 58, digit: 3, group: 1, erase: false, board: previewBoard)
        previewBoxes.editCandidate(cell: 66, digit: 4, group: 1, erase: false, board: previewBoard)
        let ab = BoxALSPreview.Ring(linkedGroups: [0, 1]), bc = BoxALSPreview.Ring(linkedGroups: [1, 2])
        func rings(_ group: Int) -> [Int: BoxALSPreview.Ring] {
            BoxALSPreview(boxes: previewBoxes, groups: previewBoxes.als(in: previewBoard),
                          activeGroup: group, board: previewBoard)?.rings ?? [:]
        }
        try require(rings(1) == [133: ab, 223: ab, 583: ab, 664: bc, 484: bc], "each digit carries its own RCC group pair")
        try require(rings(0) == [133: ab, 223: ab, 583: ab] && rings(3).isEmpty,
                    "an unmarked participating color previews in reverse and an unrelated color stays quiet")

        previewBoxes.groups[1] = [58]
        previewBoxes.groups[2] = [59]
        previewBoxes.pruneALS(on: previewBoard)
        try require(rings(1) == [133: ab, 223: ab, 583: .init(linkedGroups: [0, 1, 2]), 593: bc],
                    "the shared anchor shows three groups and each counterpart shows its own pair")
        let page = BoardPage(board: previewBoard, boxes: previewBoxes)
        try require(BoxALS.confirmedMarks(in: previewBoxes.als(in: previewBoard)).isEmpty,
                    "an unmarked opposite ALS stays preview-only")
        for mode in [BoardColorMode.light, .dark] {
            try alsRenderedContrast(page, mode: mode)
        }

        previewBoxes.groups[1] = [31, 32]
        previewBoxes.groups[2] = []
        previewBoxes.pruneALS(on: previewBoard)
        previewBoxes.clearALS(group: 1)
        previewBoxes.editCandidate(cell: 13, digit: 3, group: 0, erase: false, board: previewBoard)
        previewBoxes.editCandidate(cell: 31, digit: 3, group: 1, erase: false, board: previewBoard)
        let partial = [313: BoxALSPreview.Ring(partialGroups: [1])]
        try require(rings(0) == partial && rings(1) == partial && rings(2).isEmpty,
                    "partial hits are single-group outlines limited to candidates seeing every marked occurrence")
        try require(BoxALS.confirmedMarks(in: previewBoxes.als(in: previewBoard)).isEmpty,
                    "both marks still need every cross-group pair to see each other")
    }

    private static func alsRenderedContrast(_ page: BoardPage, mode: BoardColorMode) throws {
        var frame = BoardFrame(page: page, selected: nil, reference: nil, colorMode: mode, activeTool: .boxes, palette: 1)
        let size = 1800
        let resting = try BoardPainter.png(frame, size: size)
        frame.previewTool = .boxes
        let source = try BoardPainter.png(frame, size: size)
        guard let preview = NSBitmapImageRep(data: source), let before = NSBitmapImageRep(data: resting) else {
            throw Failure(message: "Cannot read ALS rendering")
        }
        let geometry = BoardGeometry(bounds: CGRect(x: 0, y: 0, width: size, height: size), separatedBoxes: frame.general.drawMode == 0)
        let slot = geometry.rect(58, digit: 3)
        let visual = frame.visual.rendered(mode)
        // BoardPainter writes 8-bit sRGB. Read those samples directly so AppKit cannot
        // reinterpret them through the current display profile before measuring contrast.
        func pixel(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> [CGFloat] {
            var samples = Array(repeating: 0 as UInt, count: image.samplesPerPixel)
            image.getPixel(&samples, atX: x, y: y)
            return samples.prefix(3).map { CGFloat($0) / 255 }
        }
        func distance(_ a: [CGFloat], _ b: [CGFloat]) -> CGFloat {
            zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) }
        }
        func luminance(_ rgb: [CGFloat]) -> CGFloat {
            zip(rgb, [CGFloat(0.2126), 0.7152, 0.0722]).reduce(0) { result, item in
                let c = item.0
                return result + (c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)) * item.1
            }
        }
        let background = pixel(before, Int(slot.minX + slot.width * 0.1), Int(slot.minY + slot.height * 0.8))
        var contrasts: [CGFloat] = []
        for group in 0..<3 {
            let expected = Array(visual.alsRingColor(group, at: 58).components!.prefix(3))
            let sector = -CGFloat.pi / 2 + (CGFloat(group) + 0.5) * 2 * .pi / 3
            var contrast: CGFloat = 0
            for y in Int(slot.minY)...Int(slot.maxY) {
                for x in Int(slot.minX)...Int(slot.maxX) {
                    let dx = CGFloat(x) + 0.5 - slot.midX, dy = CGFloat(y) + 0.5 - slot.midY
                    let angle = atan2(dy, dx) - sector
                    guard abs(hypot(dx, dy) - slot.width * 0.465) < 1.6, cos(angle) > 0.55 else { continue }
                    let base = pixel(before, x, y), rgb = pixel(preview, x, y)
                    guard base == background, distance(expected, rgb) < 0.03 else { continue }
                    let a = luminance(rgb), b = luminance(base)
                    contrast = max(contrast, (max(a, b) + 0.05) / (min(a, b) + 0.05))
                }
            }
            try require(contrast >= 3, "rendered ALS sector needs 3:1 on the cell surface in \(mode): group \(group), \(contrast)")
            contrasts.append(contrast)
        }
        print("ALS \(mode) rendered sectors A/B/C contrast " + contrasts.map { String(format: "%.2f:1", $0) }.joined(separator: ", "))

        frame.previewTool = nil
        frame.palette = 3
        frame.page.boxes.editCandidate(cell: 13, digit: 3, group: 0, erase: false, board: page.board)
        try require(BoxALS.confirmedMarks(in: frame.page.boxes.als(in: page.board)) == [0: [3], 1: [3]],
                    "only both marked endpoints of an RCC are confirmed")
        guard let confirmed = NSBitmapImageRep(data: try BoardPainter.png(frame, size: size)) else {
            throw Failure(message: "Cannot read confirmed RCC rendering")
        }
        let gold = Array(BoardHintColors(visual: visual, mode: mode).rccStroke.components!.prefix(3))
        let alpha: CGFloat = mode == .dark ? 0.24 : 0.16
        for (cell, group) in [(13, 0), (22, 0), (58, 1)] {
            let slot = geometry.rect(cell, digit: 3)
            let swatch = Array(visual.annotationColor(group).components!.prefix(3))
            // Sample inside the thick manual ring. Its stroke and the bold glyph can
            // cover an individual pixel, while the surrounding plate must retain its tint.
            var tintSamples: [[CGFloat]] = []
            for y in Int(slot.minY)..<Int(slot.maxY) {
                for x in Int(slot.minX)..<Int(slot.maxX) {
                    let radius = hypot(CGFloat(x) + 0.5 - slot.midX, CGFloat(y) + 0.5 - slot.midY)
                    guard (0.27...0.33).contains(radius / slot.width) else { continue }
                    let base = pixel(before, x, y)
                    let expected = zip(base, swatch).map { (1 - alpha) * $0 + alpha * $1 }
                    let sample = pixel(confirmed, x, y)
                    if distance(expected, sample) < 0.04 && distance(base, sample) > 0.04 {
                        tintSamples.append(sample)
                    }
                }
            }
            try require(tintSamples.count > 20, "confirmed RCC carries its owning tint in \(mode) at \(cell)")
            let tint = tintSamples[0]
            let edge = Int(slot.midX - slot.width * 0.4)
            let stroke = (edge - 2...edge + 2).map { pixel(confirmed, $0, Int(slot.midY)) }
            try require(stroke.contains { distance(gold, $0) < 0.03 }, "confirmed RCC gold ring in \(mode) at \(cell)")
            let a = luminance(gold), b = luminance(tint)
            try require((max(a, b) + 0.05) / (min(a, b) + 0.05) >= 3, "RCC gold remains legible against the group tint")
        }
        let neighbor = geometry.rect(59, digit: 3).origin
        try require(pixel(confirmed, Int(neighbor.x + 10), Int(neighbor.y + 10)) ==
                    pixel(before, Int(neighbor.x + 10), Int(neighbor.y + 10)), "unmarked counterpart keeps its resting style")
        print("PASS ALS \(mode) confirmed gold rings and group tints")
    }
}
