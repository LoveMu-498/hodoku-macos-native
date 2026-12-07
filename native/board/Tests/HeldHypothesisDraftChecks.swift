// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

#if !COMBINED_BOARD_CHECKS
@main
#endif
enum HeldHypothesisDraftChecks {
    static let geometry = BoardGeometry(bounds: CGRect(x: 0, y: 0, width: 800, height: 800))
    static let noCatalogue = NativeSolverConfig(rules: [], thresholds: [])
    static let blank = NativeBoardSnapshot(values: Array(repeating: 0, count: 81), fixed: Array(repeating: false, count: 81),
                                           candidates: Array(repeating: 511, count: 81), userCandidates: Array(repeating: 0, count: 81))

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1) }
    }

    static func point(_ cell: Int, _ digit: Int = 0) -> CGPoint {
        let rect = geometry.rect(cell, digit: digit)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    static func click(_ draft: inout HeldHypothesisDraft, cell: Int, digit: Int, time: Int,
                      board: NativeBoardSnapshot, modifiers: BoardModifiers = [], ink: InkToolState = .init()) {
        let target = point(cell, digit)
        draft.press(target, button: .left, modifiers: modifiers.union(.option), at: time,
                    geometry: geometry, tool: .chain, board: board)
        draft.release(target, button: .left, geometry: geometry, board: board, ink: ink)
    }

    static func boxes() {
        var real = blank
        let pair = NativeBoardSnapshot.bit(3) | NativeBoardSnapshot.bit(9)
        real.candidates[37] = pair
        real.candidates[46] = pair | NativeBoardSnapshot.bit(5)
        var board = real
        board.candidates[46] = pair
        var page = BoardPage(board: real)
        page.boxes.groups[1] = [1, 2, 3]
        page.chains.append(.init(atoms: [2], color: 5), group: 5)
        var draft = HeldHypothesisDraft(page: page, origin: .chain, group: 1)
        let a = point(37), b = point(46)
        draft.press(a, button: .left, modifiers: .option, at: 1, geometry: geometry, tool: .boxes, board: board)
        draft.move(b)
        require(draft.drag != nil && draft.source(for: .boxes) == nil, "An unfinished rectangle became a proof")
        draft.cancelGesture()
        draft.release(b, button: .left, geometry: geometry, board: board)
        require(draft.boxes.footprint.isEmpty && !draft.canUndo, "Canceled drag survived button release")
        draft.press(a, button: .left, modifiers: .option, at: 99, geometry: geometry, tool: .boxes, board: board)
        draft.release(b, button: .left, geometry: geometry, board: board)
        require(draft.boxes.groups[1] == [37, 46] && draft.chains == page.chains, "Scratch rectangle absorbed source boxes/changed source cursor")
        let targets = Set([1,10,19,28,55,64,73,27,29,36,38,45,47].flatMap { c in [c * 10 + 3, c * 10 + 9] })
        require(draft.batch(for: .boxes, board: board, config: noCatalogue) == .init(trueAtoms: [], falseAtoms: targets),
                "Locked pair did not exclude both digits throughout column 2 and box 4")
        require(draft.batch(for: .boxes, board: real, config: noCatalogue) == nil, "Conditional pair applied to the real grid")
        require(draft.undo(redo: false) && draft.boxes.footprint.isEmpty && draft.undo(redo: true) && draft.boxes.groups[1] == [37,46],
                "Rectangle undo/redo failed")
        var borrowed = draft
        for (cell, startTime) in [(37, 900), (46, 1800)] {
            let target = point(cell, 3)
            for t in [startTime, startTime + 50] {
                borrowed.press(target, button: .left, modifiers: .option, at: t, geometry: geometry, tool: .boxes, board: real)
                borrowed.release(target, button: .left, geometry: geometry, board: real)
            }
        }
        require(borrowed.boxes.alsMarks[1] == [3] && borrowed.boxes.candidateMarks[1] == [373, 463] &&
                borrowed.source(for: .boxes) == .boxSelection(borrowed.boxes), "borrowed S mixed manual anchors with conditional source cells")
        require(borrowed.undo(redo: false) && borrowed.boxes.alsMarks[1] == [3] &&
                borrowed.boxes.candidateMarks[1] == [373] && page.boxes.candidateMarks[1].isEmpty,
                "borrowed S undo changed the owner or lost the remaining ALS anchor")
        let extra = point(0)
        draft.press(extra, button: .left, modifiers: [], at: 900, geometry: geometry, tool: .boxes, board: board)
        draft.release(extra, button: .left, geometry: geometry, board: board)
        require(draft.batch(for: .boxes, board: board, config: noCatalogue) == nil, "Unrelated selected cell silently ignored")
    }

    static func chains() {
        var real = blank
        for c in 0..<9 where ![0,3,8].contains(c) { real.candidates[c] &= ~NativeBoardSnapshot.bit(1) }
        for c in 27..<36 where ![27,30].contains(c) { real.candidates[c] &= ~NativeBoardSnapshot.bit(1) }
        var conditional = real
        conditional.candidates[8] &= ~NativeBoardSnapshot.bit(1)
        var page = BoardPage(board: real)
        page.chains.append(.init(atoms: [1], color: 4), group: 4)
        let original = page.chains
        var draft = HeldHypothesisDraft(page: page, origin: .chain, group: 1)
        click(&draft, cell: 3, digit: 1, time: 1, board: conditional)
        click(&draft, cell: 30, digit: 1, time: 1000, board: conditional)
        require(draft.chains.paths[0].edges.count == 2 && !original.paths[0].closed, "Two trial edges lost the active chain")
        require(draft.undo(redo: false) && draft.chains.paths[0].nodes.last?.atoms == [31], "Undo lost the expected chain tail")
        require(draft.undo(redo: true) && draft.chains.paths[0].nodes.last?.atoms == [301], "Redo did not restore the second edge")
        let rect = point(37)
        draft.press(rect, button: .left, modifiers: [], at: 1500, geometry: geometry, tool: .boxes, board: conditional)
        draft.release(rect, button: .left, geometry: geometry, board: conditional)
        require(draft.undo(redo: false) && draft.boxes.footprint.isEmpty && draft.chains.paths[0].nodes.last?.atoms == [301],
                "Undo of the latest box removed the preceding trial chain")
        require(draft.undo(redo: false) && draft.chains.paths[0].nodes.last?.atoms == [31] && draft.undo(redo: true),
                "Interleaved rectangle and chain edits lost their order")
        click(&draft, cell: 27, digit: 1, time: 2000, board: conditional)
        click(&draft, cell: 0, digit: 1, time: 3000, board: conditional)
        require(draft.chains.paths[0].closed && original == page.chains, "Closed trial rewrote the entry chain")
        let targets = Set([0,3].flatMap { col in [1,2,4,5,6,7,8].map { row in (row * 9 + col) * 10 + 1 } })
        require(draft.batch(for: .chain, board: conditional) == .init(trueAtoms: [], falseAtoms: targets),
                "Full conditional Nice Loop batch differed from its two weak columns")
        click(&draft, cell: 0, digit: 1, time: 5000, board: conditional)
        click(&draft, cell: 0, digit: 1, time: 5050, board: conditional)
        require(draft.chainSession.endpoint == 1 && draft.source(for: .chain) == nil,
                "Enter submitted a loop while editing an unfinished precise endpoint")
        draft.cancelGesture()
        require(draft.batch(for: .chain, board: real) == nil, "An unsupported three-position strong edge authorized this loop")
        func start(_ atom: Int, group: Int) -> InkStroke {
            InkStroke(kind: .circle, group: group, width: 0.005, cell: atom / 10, digit: atom % 10, start: true)
        }
        let ink = InkToolState(strokes: [start(1, group: 1), start(31, group: 1)])
        require(draft.batch(for: .chain, board: real, ink: ink) != nil, "Full selected-group OR did not support the strong edge")
        var other = ink
        other.strokes.append(start(81, group: 1))
        require(draft.batch(for: .chain, board: real, ink: other) == nil, "Two out of three OR alternatives authorized the strong edge")
        let foreign = InkToolState(strokes: [start(1, group: 2), start(31, group: 2)])
        require(draft.batch(for: .chain, board: real, ink: foreign) == nil, "Different branch's OR authorized the strong edge")
        var borrowing = HeldHypothesisDraft(page: page, origin: .chain, group: 1)
        click(&borrowing, cell: 3, digit: 1, time: 5, board: real, ink: foreign)
        guard let reviewed = borrowing.chainSession.inkReview.first else { require(false, "Saved ink relation did not open its source"); return }
        require(borrowing.confirmInkLink(reviewed, board: real) && borrowing.chains.paths[0].edges.count == 1,
                "Viewed relationship could not be attached to the sketch")
        for (i, cell) in [30, 27, 0].enumerated() { click(&borrowing, cell: cell, digit: 1, time: (i+1)*1000, board: real) }
        require(borrowing.chains.paths[0].closed && borrowing.batch(for: .chain, board: real, ink: foreign) == nil,
                "Reviewing another group's archive authorized this branch's deduction")
    }

    static func mixedLoop() {
        var board = blank
        for cell in 2..<9 { board.candidates[cell] &= ~NativeBoardSnapshot.bit(1) }
        for row in 2..<9 { board.candidates[row * 9] &= ~NativeBoardSnapshot.bit(1) }
        let path = ChainToolPath(nodes: [1, 11, 91].map { .init(atoms: [$0], color: 1) },
                                 edges: [true, false, true].map { .init(strong: $0, color: 1) }, closed: true)
        let source = HypothesisSource.chain(path)
        let outside = Set([1, 9, 10, 11, 19, 20].map { $0 * 10 + 1 })
        require(source.batch(on: board, group: 1) == .init(trueAtoms: [1], falseAtoms: outside.union(2...9)),
                "The forcing loop lost placements or exclusions outside its displayed first answer")
    }

    static func catalogueBoxScope() {
        var board = blank
        for c in [0, 3] { board.candidates[c] = NativeBoardSnapshot.bit(3) | NativeBoardSnapshot.bit(9) }
        var config = NativeSolverConfig.standard
        config.rules = config.rules.filter { $0.kind == "NAKED_PAIR" }
        let row = Set([1, 2, 4, 5, 6, 7, 8].flatMap { [$0 * 10 + 3, $0 * 10 + 9] })
        let exact = HypothesisSource.boxes([0, 3])
        require(exact.batch(on: board, group: 1, config: noCatalogue) == nil,
                "The isolated-row fixture unexpectedly matched a compact locked pair")
        require(exact.batch(on: board, group: 1, config: config) == .init(trueAtoms: [], falseAtoms: row),
                "Exact full-catalogue selected pair was not recognized")
        for selected: Set<Int> in [[0], [0, 3, 6]] {
            require(HypothesisSource.boxes(selected).batch(on: board, group: 1, config: config) == nil,
                    "Full-catalogue search accepted a partial or oversized selection")
        }
    }

#if COMBINED_BOARD_CHECKS
    static func markedALS() {
        guard let real = try? BoardChecks.alsScreenshotBoard() else { fatalError("Missing recorded ALS-XZ board") }
        var page = BoardPage(board: real)
        page.ink.strokes = [InkStroke(kind: .cross, group: 1, width: 0.006, cell: 4, digit: 6, start: true)]
        guard let board = page.hypothesisBoard(group: 1) else { fatalError("Invalid ALS branch condition") }
        var draft = HeldHypothesisDraft(page: page, origin: .ink, group: 1)
        var time = 0
        func clickBox(_ cell: Int, digit: Int = 0, twice: Bool = false) {
            time += 1000
            let p = point(cell, digit)
            for t in twice ? [time, time + 40] : [time] {
                draft.press(p, button: .left, modifiers: .option, at: t, geometry: geometry, tool: .boxes, board: board)
                draft.release(p, button: .left, geometry: geometry, board: board)
            }
        }
        for (color, cells) in [(0, [65,66]), (1, [13,22,31,58,67]), (2, [66])] {
            draft.chooseColor(color, for: .boxes)
            for cell in cells { clickBox(cell) }
        }
        for (color, cell, digit) in [(0,66,1),(0,66,4),(1,58,1),(1,67,4)] {
            draft.chooseColor(color, for: .boxes)
            clickBox(cell, digit: digit, twice: true)
        }
        let marks = draft.boxes
        guard let source = draft.source(for: .boxes),
              case .batch(let step, _) = draft.step(for: source, on: board, config: .standard, cancelled: { false }),
              case .boxSelection(let evidence) = step.source else { fatalError("Two marked borrowed groups did not match ALS-XZ") }
        let remaining = Set([49,246,499].map { HypothesisFact(atom: $0, truth: false) })
        require(step.facts == remaining && step.group == 1 && evidence.alsMarkMasks.prefix(2) == [9,9] &&
                evidence.groups[2].isEmpty && draft.boxes == marks,
                "The marked RCC selection changed branch or included an unrelated third box")
        draft.accept(step, from: .boxes)
        require(draft.boxes.groups[2] == [66] && draft.boxes.footprint == [66] && page.boxes.footprint.isEmpty &&
                draft.undo(redo: false) && draft.boxes == marks,
                "Confirming the marked ALS removed an unrelated group or altered ordinary S")
        print("PASS borrowed orange and violet ALS groups, two marked RCC digits, exact eliminations and unrelated group retention")
    }
#endif

    static func main() {
        boxes()
        chains()
        mixedLoop()
        catalogueBoxScope()
#if COMBINED_BOARD_CHECKS
        markedALS()
#endif
        print("PASS conditional rectangles, pair batch, scope, chain gestures, tail history, full loop, OR and ink review")
    }
}
