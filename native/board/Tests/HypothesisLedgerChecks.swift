// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

#if !COMBINED_BOARD_CHECKS
@main
#endif
enum HypothesisLedgerChecks {
    static let board = NativeBoardSnapshot(values: Array(repeating: 0, count: 81), fixed: Array(repeating: false, count: 81),
        candidates: Array(repeating: 511, count: 81), userCandidates: Array(repeating: 0, count: 81))
    static let config = NativeSolverConfig(rules: [], thresholds: [])

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { fatalError(message) }
    }
    static func mark(_ atom: Int, truth: Bool = false, start: Bool = false, group: Int = 1) -> InkStroke {
        InkStroke(kind: truth ? .circle : .cross, group: group, width: 0.005,
                  cell: atom / 10, digit: atom % 10, start: start, ownsProof: false)
    }
    static func has(_ atom: Int, on page: BoardPage) -> Bool {
        page.ink.strokes.contains { $0.cell == atom / 10 && $0.digit == atom % 10 && $0.kind == .cross && $0.group == 1 }
    }
    static func record(_ source: HypothesisSource, in game: inout BoardProgress, origin: BoardTool) {
        guard var batch = game.current.prepareHypothesisDeduction(group: 1, source: source, evaluate: { board, ink in
            source.batch(on: board, group: 1, config: config, ink: ink)
        }) else { fatalError("Expected a conditional proof for the selected cells") }
        game.prepareIndependentInkHistory()
        batch.sequence = (game.hypothesisSequence ?? 0) + 1
        game.hypothesisSequence = batch.sequence
        game.recordHypothesis(.batch(batch), origin: origin)
    }
    static func jointSupport(in directory: URL?) throws {
        var real = board
        for cell in [0, 1, 12, 21] { real.candidates[cell] = NativeBoardSnapshot.bit(3) | NativeBoardSnapshot.bit(9) }
        var game = BoardProgress(current: BoardPage(board: real))
        let manual = mark(778, truth: true, group: 3)
        game.inkHistory.record(game.current.ink)
        game.current.ink.strokes.append(manual)
        game.chainHistory.record(game.current.chains)
        game.current.chains.append(.init(atoms: [13], color: 1), group: 1)
        let tail = game.current.chains
        game.prepareIndependentInkHistory()
        var next = game.current.ink
        next.strokes.append(mark(805, start: true))
        next.consumedGroups.insert(1)
        game.recordHypothesis(.ink(.init(game.current.ink, next)), origin: .chain)
        record(.boxes([0,1]), in: &game, origin: .chain)
        require(has(33, on: game.current) && has(63, on: game.current), "The first pair lost its row")
        record(.boxes([12,21]), in: &game, origin: .boxes)
        require(has(303, on: game.current) && has(33, on: game.current), "The second pair lost the common exclusion")
        require(game.current.board == real && game.current.chains == tail, "A branch changed the real grid or chain tail")

        let independent = mark(33)
        let beforeManual = game.current.ink
        var drawn = beforeManual
        require(InkReasoning.toggleMark(independent, in: &drawn, board: real, enteringStart: false),
                "A user could not add a manual mark at an automatically supported position")
        game.inkHistory.record(beforeManual, hypothesisEdit: .ink(.init(beforeManual, drawn)))
        game.current.ink = drawn
        game.current.refreshHypothesisInk()
        require(game.current.ink.strokes.contains(independent), "The manual source was lost under the automatic mark")
        require(game.restoreHypothesis(origin: .ink, forward: false) && has(33, on: game.current) &&
                !game.current.ink.strokes.contains(independent), "Undoing a manual mark removed an independently supported exclusion")

        let legacyUndo = game.restoreHypothesis(origin: .ink, forward: false)
        require(legacyUndo && !game.current.ink.strokes.contains(manual) && has(805, on: game.current) && has(33, on: game.current),
                "Restoring an old P snapshot erased L's starter or a confirmed exclusion")
        require(game.restoreHypothesis(origin: .chain, forward: false) && has(33, on: game.current) &&
                !has(63, on: game.current) && has(303, on: game.current), "Selective L undo erased S's independent proof")
        require(game.restoreHypothesis(origin: .chain, forward: false) && !has(805, on: game.current) &&
                !has(33, on: game.current), "Removing the complete starter left an automatic result")
        let bytes = try JSONEncoder().encode(game)
        var loaded = try JSONDecoder().decode(BoardProgress.self, from: bytes)
        try loaded.validate()
        require(loaded == game, "Undo and redo history did not round trip")
        require(loaded.restoreHypothesis(origin: .chain, forward: true) && has(303, on: loaded.current) &&
                has(33, on: loaded.current) && !has(63, on: loaded.current), "Restoring the starter failed to reactivate S")
        require(loaded.restoreHypothesis(origin: .chain, forward: true) && has(63, on: loaded.current), "L's pair redo failed")
        require(loaded.restoreHypothesis(origin: .ink, forward: true) && loaded.current.ink.strokes.contains(manual),
                "A later L undo/redo discarded a P operation")
        if let directory {
            let store = NativeBoardStore(directory: directory)
            let recording = NativeReplayRecorder(initial: loaded.current, nowNanos: 0, wallMillis: 1000).document
            try store.save(loaded, recording: recording)
            let restarted = try NativeBoardStore(directory: directory).load()
            require(restarted == loaded, "On-disk restore changed the page, support history or redo stack")
            var stale = loaded
            stale.current.ink.strokes.removeAll { $0.start }
            try store.save(stale)
            let cleaned = try NativeBoardStore(directory: directory).load()
            require(!has(33, on: cleaned.current) && !has(805, on: cleaned.current),
                    "Reload trusted a materialized mark without a surviving premise")
            let model = NativeBoardModel(directory: directory, automaticTimers: false)
            try model.restoreGameSavePoint(loaded)
            require(model.progress.current == loaded.current, "The native save point lost the restored deduction ledger")
            try model.presentReplay(recording, name: "分支测试")
            try model.branch(from: recording, at: 0)
            require(model.progress.current.hypothesisBatches == loaded.current.hypothesisBatches &&
                    has(33, on: model.progress.current) && model.progress.chainHistory.undo.isEmpty,
                    "Continuing a recorded frame lost its deductions or inherited another attempt's undo")
            var continuedInk = model.progress.current.ink
            let extra = mark(704, truth: true)
            require(InkReasoning.toggleMark(extra, in: &continuedInk, board: real, enteringStart: false) &&
                    continuedInk.strokes.contains(extra), "The first hand-drawn mark in the continued branch became another assumption")
            let resumed = try NativeBoardStore(directory: directory).load()
            require(resumed.current == model.progress.current, "The independently continued replay did not survive restart")
        }
        require(loaded.current.chains == tail, "Branch history changed the outer chain")
    }

    static func borrowedSelections(on page: BoardPage) {
        let geometry = BoardGeometry(bounds: CGRect(x: 0, y: 0, width: 800, height: 800))
        var draft = HeldHypothesisDraft(page: page, origin: .ink, group: 1)
        let config = NativeSolverConfig(rules: [], thresholds: [])
        func select(_ first: Int, _ last: Int, at time: Int) {
            let a = geometry.rect(first, digit: 0), b = geometry.rect(last, digit: 0)
            let start = CGPoint(x: a.midX, y: a.midY), end = CGPoint(x: b.midX, y: b.midY)
            let board = draft.page.hypothesisBoard(group: 1)!
            draft.press(start, button: .left, modifiers: .option, at: time, geometry: geometry, tool: .boxes, board: board)
            draft.release(end, button: .left, geometry: geometry, board: board)
        }
        func boxStep() -> HypothesisBatch? {
            guard let source = draft.source(for: .boxes), let board = draft.page.hypothesisBoard(group: 1),
                  case .batch(let batch, _) = draft.step(for: source, on: board, config: config, cancelled: { false })
            else { return nil }
            return batch
        }
        draft.chooseColor(3, for: .boxes)
        select(37, 46, at: 10)
        guard var pair = boxStep() else { require(false, "The recorded pair did not match its two selected cells"); return }
        let cuts = Set([363,453,553,733].map { HypothesisFact(atom: $0, truth: false) })
        require(pair.facts == cuts && pair.group == 1 && draft.boxes.groups[3] == [37,46] && draft.page == page,
                "The drawing palette changed the hypothesis branch, or preview wrote its result")
        pair.sequence = 1
        draft.accept(pair, from: .boxes)
        require(draft.boxes.footprint.isEmpty && draft.page.hypothesisBatches == [pair] &&
                draft.undo(redo: false) && draft.page == page && draft.boxes.groups[3] == [37,46] &&
                draft.undo(redo: true) && draft.page.hypothesisBatches == [pair],
                "A confirmation must undo as a single edit, including its selected cells and projected marks")
        let board = draft.page.hypothesisBoard(group: 1)!
        for (i, cell) in [72,75].enumerated() {
            let r = geometry.rect(cell, digit: 3), point = CGPoint(x: r.midX, y: r.midY)
            draft.press(point, button: .left, modifiers: [], at: 1000 + i * 1000, geometry: geometry, tool: .chain, board: board)
            draft.release(point, button: .left, geometry: geometry, board: board)
        }
        guard let line = draft.source(for: .chain),
              case .relation(let relation, _, _, true) = draft.step(for: line, on: board, config: config, cancelled: { false })
        else { require(false, "Row 9 did not offer the strong link after confirming the four removals"); return }
        draft.confirm(relation)
        require(draft.contains(relation) && draft.page.hypothesisBatches == [pair],
                "Confirming a trial strong link invented additional circle or cross results")
        select(36, 36, at: 4000)
        guard var single = boxStep() else { require(false, "R5C1 did not become a single after the pair"); return }
        require(single.facts == [.init(atom: 368, truth: true)] &&
                single.supports.contains { $0.premises == [.init(atom: 363, truth: false)] } &&
                draft.page.hypothesisBatches == [pair], "The single preview lost its premise or persisted before confirmation")
        single.sequence = 2
        draft.accept(single, from: .boxes)
        require(draft.page.hypothesisBoard(group: 1)?.values[36] == 8 && draft.chains.paths.first?.edges.count == 1 &&
                draft.undo(redo: false) && draft.page.hypothesisBatches == [pair] && draft.boxes.footprint == [36],
                "Confirm or undo of the second scratch step lost the existing chain or the first proof")
    }

    static let recorded39Board: NativeBoardSnapshot = {
        let values = "723000004165704208489002007641200085007050421002001076904800762206009853008020149".utf8.map { $0 - 48 }
        let candidates: [UInt16] = [
            0,0,0,273,417,144,48,257,0, 0,0,0,0,260,0,0,260,0, 0,0,0,21,36,0,48,5,0,
            0,0,0,0,324,68,260,0,0, 132,260,0,292,0,160,0,0,0, 148,276,0,268,136,0,260,0,0,
            0,21,0,0,5,20,0,0,0, 0,65,0,9,72,0,0,0,0, 20,84,0,52,0,96,0,0,0
        ]
        let fixed = "011000000010100001001001001110100000001010100000001011100100100100001010000000110".map { $0 == "1" }
        return NativeBoardSnapshot(values: values, fixed: fixed, candidates: candidates,
                                       userCandidates: Array(repeating: 0, count: 81))
    }()

    static func clearedBranch(in directory: URL) throws {
        let real = recorded39Board
        var game = BoardProgress(current: BoardPage(board: real))
        let orange = [396, 465, 484].map { mark($0, truth: true, start: true, group: 0) }
        game.current.ink.strokes = orange + [mark(465, start: true)]
        borrowedSelections(on: game.current)
        // The persisted supports are the regression input, including the two ways
        // to ground R9C1(3). Re-solving the five selections would test new history.
        func support(_ premises: [Int], _ conclusions: [Int]) -> HypothesisBatch.Support {
            func facts(_ signed: [Int]) -> Set<HypothesisFact> {
                Set(signed.map { HypothesisFact(atom: abs($0), truth: $0 > 0) })
            }
            return .init(premises: facts(premises), conclusions: facts(conclusions))
        }
        let selections: [(Set<Int>, [HypothesisBatch.Support])] = [
            ([37,46], [support([], [-363,-453,-553,-733])]),
            ([36], [support([-363], [368])]), ([45], [support([], [455])]),
            ([72], [support([-553,-733], [723]), support([455], [723])]),
            ([41], [support([723], [-396,-776]), support([368], [416])])
        ]
        game.prepareIndependentInkHistory()
        for (index, selection) in selections.enumerated() {
            let batch = HypothesisBatch(sequence: index + 1, group: 1, source: .boxes(selection.0), board: real,
                                        starts: [.init(atom: 465, truth: false)], supports: selection.1)
            game.hypothesisSequence = batch.sequence
            game.recordHypothesis(.batch(batch), origin: .ink)
        }
        func derived(_ page: BoardPage) -> Set<HypothesisFact> {
            Set(page.ink.strokes.filter { $0.group == 1 && $0.hypothesisDerived == true }.compactMap(HypothesisFact.init))
        }
        let expected = Set([368,416,455,723].map { HypothesisFact(atom: $0, truth: true) } +
                           [363,396,453,553,733,776].map { HypothesisFact(atom: $0, truth: false) })
        require(derived(game.current) == expected, "The five recorded box selections did not reproduce the four circles and six crosses")
        let model = NativeBoardModel(directory: directory, automaticTimers: false)
        try model.installGame(game)
        model.chooseTool(.ink)
        model.holdPalette(1, down: true)
        model.clearAnnotations(all: false)
        model.holdPalette(1, down: false)
        require(model.progress.current.ink.strokes == orange && model.progress.current.hypothesisBoard(group: 1) == nil,
                "Clearing B touched A or left a conditional board")
        model.history(redo: false)
        require(derived(model.progress.current) == expected, "Explicit undo did not restore the cleared branch")
        model.history(redo: true)
        model.select(46)
        model.inkNumber(5, cross: true)
        require(model.progress.current.ink.strokes.count == 4 && derived(model.progress.current).isEmpty &&
                model.progress.current.hypothesisBoard(group: 1) != nil, "Recreating R6C2 != 5 revived old purple conclusions")
        let fresh = model.progress.current
        guard let first = fresh.prepareHypothesisDeduction(group: 1, source: .boxes([37,46]), evaluate: { board, ink in
            HypothesisSource.boxes([37,46]).batch(on: board, group: 1, config: config, ink: ink)
        }) else { fatalError("Fresh branch cannot preview the same pair") }
        require(model.commitHypothesisDeduction(first, from: fresh, origin: .chain) &&
                derived(model.progress.current) == first.facts && first.facts.count == 4,
                "Reconfirming only the pair also brought back later deductions")
        try model.saveCurrent()
        let loaded = try NativeBoardStore(directory: directory).load()
        require(derived(loaded.current) == first.facts && loaded.current.board == real,
                "Reload revived an earlier branch or changed the real board")
        model.chooseTool(.chain)
        model.history(redo: false)
        require(model.progress.current == fresh, "Undo from the originating tool did not restore the fresh branch")
        // Legacy saves can retain the five batches after the starter was demoted to ordinary ink.
        var old = game
        old.current.ink.strokes = orange + [mark(465)]
        old.current.ink.consumedGroups.insert(1)
        try model.installGame(old)
        model.chooseTool(.ink)
        model.chooseColor(1)
        model.select(46)
        model.toggleStart()
        model.inkNumber(5, cross: true)
        require(derived(model.progress.current).isEmpty && model.progress.current.ink.strokes.count == 4 &&
                model.progress.current.hypothesisBoard(group: 1) != nil && model.progress.current.board == real,
                "Promoting a plain cross in an older save reactivated its dormant proofs")
        print("PASS R6C2(5) legacy branch: five box selections, four circles and six crosses, clear B, fresh starter, selective reconfirmation, undo/redo and reload")
    }

    static func transitiveGrounding() {
        var page = BoardPage(board: board)
        let starter = mark(805, start: true)
        let a = HypothesisFact(atom: 13, truth: false), b = HypothesisFact(atom: 23, truth: false)
        page.ink.strokes = [starter]
        func batch(_ needs: Set<HypothesisFact>, _ gives: HypothesisFact) -> HypothesisBatch {
            .init(group: 1, source: .boxes([0]), board: board, starts: [HypothesisFact(starter)!],
                  supports: [.init(premises: needs, conclusions: [gives])])
        }
        page.hypothesisBatches = [batch([a], b), batch([b], a)]
        page.refreshHypothesisInk()
        require(!has(13, on: page) && !has(23, on: page), "A cycle supplied its own foundation")
        page.hypothesisBatches?.append(batch([], a))
        page.refreshHypothesisInk()
        require(has(13, on: page) && has(23, on: page), "Later independent support did not ground an earlier step")
        page.hypothesisBatches?.removeLast()
        page.refreshHypothesisInk()
        require(!has(13, on: page) && !has(23, on: page), "Transitive conclusions survived removal of their last support")
        page.ink.strokes.append(mark(13))
        page.refreshHypothesisInk()
        require(has(23, on: page), "Manual support did not ground the next deduction")
        page.ink.strokes.removeAll { $0.start }
        page.refreshHypothesisInk()
        require(has(13, on: page) && !has(23, on: page), "Changing the assumption removed independent ink or retained its dependent")
    }

    static func ordinaryCandidateProjection() {
        var page = BoardPage(board: board)
        page.ink.strokes = [mark(1, truth: true, start: true), mark(11, truth: true, start: true)]
        page.board.userCandidates[2] = 1
        let projected = page.hypothesisBoard(group: 1)
        require(projected?.userCandidates[2] == 0 && page.board.userCandidates[2] == 1, "The projection retained notes or changed real notes")
        require(projected?.values == board.values && InkLinkBasis.present(1, on: projected!) &&
                !InkLinkBasis.present(21, on: projected!), "OR starters must retain alternatives and exclude common peers")
        page.board.candidates[0] &= ~NativeBoardSnapshot.bit(1)
        page.board.userCandidates[0] = NativeBoardSnapshot.bit(1)
        require(page.hypothesisBoard(group: 1) == nil, "A note-only member satisfied the complete starter")
        require(page.hypothesisBoard(group: 2) == nil, "A missing group borrowed another group's starter")
    }

    static func applyBoundary() {
        var ink = InkToolState(strokes: [mark(805, start: true)])
        var conclusion = mark(33)
        conclusion.hypothesisDerived = true
        ink.strokes.append(conclusion)
        require(!InkReasoning.toggleOutline(in: &ink, group: 1, cell: 3, digit: 3, board: board),
                "A conditional exclusion became selectable as a manual real-board write")
        ink.strokes[1].outlined = true
        require(InkReasoning.proposal(in: ink, group: 1, board: board, unique: false) == nil,
                "Stale outline metadata authorized a conditional exclusion")
        ink.strokes.append(mark(805, truth: true, start: true, group: 2))
        var opposite = mark(33, group: 2)
        opposite.hypothesisDerived = true
        ink.strokes.append(opposite)
        let shared = InkReasoning.proposal(in: ink, group: 1, board: board, unique: false)
        require(shared?.step?.inkConclusions?.falses == [33], "The complementary branches lost their common exclusion")
    }

    static func replayBranches(in directory: URL) throws {
        var real = board
        for cell in [0, 1, 12, 21] { real.candidates[cell] = 260 }
        var game = BoardProgress(current: BoardPage(board: real))
        game.current.ink.strokes = [mark(805, start: true), mark(805, truth: true, start: true, group: 2)]
        for (group, cells) in [(1, Set([0,1])), (2, Set([12,21]))] {
            let source = HypothesisSource.boxes(cells)
            let batch = game.current.prepareHypothesisDeduction(group: group, source: source) { board, ink in
                source.batch(on: board, group: group, ink: ink)
            }
            guard var batch else { fatalError("missing conditional pair") }
            batch.sequence = group
            game.recordHypothesis(.batch(batch), origin: .ink)
        }
        let model = NativeBoardModel(directory: directory, automaticTimers: false)
        try model.installGame(game)
        model.chooseTool(.ink)
        model.chooseColor(1)
        model.enterBoardKey()
        model.enterBoardKey()
        guard let frame = model.recorder.document.frames.last, frame.kind == "doodle-conclusion-result",
              let proof = frame.branchProofs?.first(where: { $0.conclusion == HypothesisFact(atom: 33, truth: false).replayLabel }) else {
            fatalError("Missing two-branch evidence on applied conclusion")
        }
        require(proof.routes.count == 2 && proof.routes[0].assumption.contains("为假") && proof.routes[1].assumption.contains("为真")
                && proof.routes[0].steps.contains { $0.contains("R1C1、R1C2") }
                && proof.routes[1].steps.contains { $0.contains("R2C4、R3C4") }, "Replay mixed up the two selected boxes")
        let exported = try ReplayExchange.encode(model.recorder.document)
        let imported = try ReplayExchange.decode(exported)
        require(imported.frames.last?.branchProofs == frame.branchProofs, "FRAME export lost branch proof selection")
        print("PASS common exclusion, two separate frozen branch routes, native result frame and FRAME export/import")
    }

    static func closedChainTransfer(in directory: URL) throws {
        var real = board
        for cell in 0..<9 where ![0,3,8].contains(cell) { real.candidates[cell] &= ~NativeBoardSnapshot.bit(1) }
        for cell in 27..<36 where ![27,30].contains(cell) { real.candidates[cell] &= ~NativeBoardSnapshot.bit(1) }
        var page = BoardPage(board: real)
        page.ink.strokes = [mark(81, start: true)]
        let path = ChainToolPath(nodes: [1,31,301,271].map { .init(atoms: [$0], color: 2) },
                                 edges: [true,false,true,false].map { .init(strong: $0, color: 2) }, closed: true)
        page.chains.paths = [path]
        let model = NativeBoardModel(directory: directory, automaticTimers: false)
        try model.installGame(BoardProgress(current: page))
        model.chooseTool(.ink)
        model.chooseColor(1)
        model.chooseTool(.chain)
        model.setPreview("option", down: true)
        require(model.inHeldHypothesis && model.interactionFrame.page.board == page.hypothesisBoard(group: 1),
                "Holding L over the finished loop did not enter its available P branch")
        model.enterBoardKey()
        let deadline = Date(timeIntervalSinceNow: 5)
        while model.heldEvaluationPending && Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        require(model.heldStepPreviewed && !model.heldCanDeliver && model.progress.current == page,
                "Previewing an assumed loop allowed its result onto the real board")
        model.enterBoardKey()
        require(model.heldCanDeliver && model.progress.current == page, "A conditional loop bypassed scratch confirmation")
        model.convertAnnotations()
        model.setPreview("option", down: false)
        require(model.progress.current.hypothesisBatches?.count == 1 && model.progress.current.board == real &&
                model.progress.current.chains == page.chains && model.progress.chainHistory.undo.count == 1 &&
                model.progress.inkHistory.undo.isEmpty, "The conditional ring must go to B as one L edit")
        model.history(redo: false)
        require(model.progress.current == page, "L undo lost the original circle condition or chain")
        print("PASS completed L loop, selected P hypothesis, two Returns, one conversion and L undo")
    }

    static func run(in directory: URL?) throws {
        ordinaryCandidateProjection()
        applyBoundary()
        transitiveGrounding()
        try jointSupport(in: directory)
        if let directory { try clearedBranch(in: directory.appendingPathComponent("cleared")) }
        if let directory {
            try replayBranches(in: directory.appendingPathComponent("branches"))
            try closedChainTransfer(in: directory.appendingPathComponent("closed-chain"))
        }
        print("PASS ordinary-only OR projection, real overlapping pairs, selective origin history, transitive grounding, manual write boundary, replay continuation and restart")
    }
#if !COMBINED_BOARD_CHECKS
    static func main() throws {
        try run(in: CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) })
    }
#endif
}
