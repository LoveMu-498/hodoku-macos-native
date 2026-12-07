// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

enum HeldHypothesisStep {
    case batch(HypothesisBatch, String)
    case relation(ChainToolRelation, ChainToolNode, ChainToolNode, Bool)
    case target(InkLinkRecord)
}

/// The marks or edge the owner will receive. Intermediate steps stay in the borrow.
struct HeldReturnPreview: Equatable {
    enum Targets: Equatable {
        case marks(Set<HypothesisFact>)
        case condition(starters: Set<HypothesisFact>, marks: Set<HypothesisFact>)
        case edge(InkLinkBasis)
    }

    let title: String
    let detail: String
    let targets: Targets

    var atoms: Set<Int> {
        switch targets {
        case .marks(let facts): return Set(facts.map(\.atom))
        case .condition(let starts, let facts): return Set(starts.union(facts).map(\.atom))
        case .edge(let basis): return Set(basis.left + basis.right)
        }
    }

    static func markList(_ facts: Set<HypothesisFact>) -> String {
        [true, false].compactMap { truth in
            let atoms = facts.filter { $0.truth == truth }.map(\.atom).sorted()
            return atoms.isEmpty ? nil : (truth ? "○ " : "× ") + InkStartMerge.label(atoms)
        }.joined(separator: "　")
    }
}

/// Gesture edits and confirmed deductions share one undo history for the lifetime of a borrow.
struct HeldHypothesisDraft {
    private struct Drawing: Equatable {
        var page: BoardPage
        var boxes = BoxToolState()
        var target: HeldTailProof?
        var verifiedTarget: InkLinkRecord?
        var confirmedRelations: Set<ChainToolRelation> = []
        var chains: ChainToolState
    }
    private struct Click {
        let press: BoardPress
        let tool: BoardTool
        let deleteGroup: Int?
        let board: NativeBoardSnapshot
        let drawing: Drawing
        let session: ChainToolSession
        let undo: [Drawing]
        let redo: [Drawing]
    }

    let origin: BoardTool
    let usesInkBranch: Bool
    let group: Int
    private(set) var boxColor: Int
    private(set) var chainColor: Int
    let original: BoardPage
    private var drawing: Drawing
    private var past: [Drawing] = []
    private var future: [Drawing] = []
    private var pointer: Click?
    private var firstClick: Click?
    private var paired = false
    private(set) var drag: BoardDrag?
    private(set) var chainSession = ChainToolSession()
    var boxes: BoxToolState { drawing.boxes }
    var chains: ChainToolState { drawing.chains }
    var erasing: Bool { pointer?.press.erases == true }
    var hasPress: Bool { pointer != nil }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    var page: BoardPage { drawing.page }
    var tailProof: HeldTailProof? { drawing.target }
    var verifiedTarget: InkLinkRecord? { drawing.verifiedTarget }

    init(page: BoardPage, origin: BoardTool, group: Int, boxColor: Int? = nil, chainColor: Int? = nil, usingInkBranch: Bool = false) {
        original = page
        self.origin = origin
        usesInkBranch = origin == .ink || usingInkBranch
        self.group = usesInkBranch ? group : page.chains.activePremise?.group ?? group
        self.boxColor = boxColor ?? self.group
        self.chainColor = chainColor ?? group
        let scratch = usesInkBranch ? page : page.chains.activePremise?.page(on: page.board) ?? BoardPage(board: page.board)
        drawing = Drawing(page: scratch, chains: origin == .chain ? page.chains : .init())
    }

    func color(for tool: BoardTool) -> Int {
        switch tool {
        case .boxes: return boxColor
        case .chain: return chainColor
        default: return group
        }
    }

    mutating func chooseColor(_ color: Int, for tool: BoardTool) {
        cancelGesture()
        if tool == .boxes { boxColor = color }
        if tool == .chain { chainColor = color }
    }

    mutating func selectTarget(_ proof: HeldTailProof) {
        guard proof != drawing.target else { return }
        cancelGesture()
        let before = drawing
        drawing = Drawing(page: proof.page, target: proof, chains: .init())
        record(before)
    }

    mutating func confirmTarget(_ record: InkLinkRecord) {
        let before = drawing
        drawing.verifiedTarget = record
        self.record(before)
    }

    mutating func toggleStarter(_ stroke: InkStroke) -> Bool {
        guard !usesInkBranch, origin == .chain, drawing.target == nil else { return false }
        let before = drawing
        var ink = drawing.page.ink
        ink.strokes.removeAll { $0.hypothesisDerived == true }
        guard InkReasoning.toggleMark(stroke, in: &ink, board: drawing.page.board, enteringStart: true) else { return false }
        drawing.page.ink = ink
        drawing.page.hypothesisBatches = nil
        drawing.confirmedRelations.removeAll()
        record(before)
        return true
    }

    mutating func accept(_ batch: HypothesisBatch, from tool: BoardTool) {
        cancelGesture()
        let before = drawing
        drawing.page.hypothesisBatches = (page.hypothesisBatches ?? []) + [batch]
        drawing.page.refreshHypothesisInk()
        if let target = drawing.target, batch.facts.contains(.init(atom: target.target, truth: true)) {
            drawing.verifiedTarget = target.verifiedRecord(on: drawing.page)
        }
        if tool == .boxes {
            if case .boxSelection(let used) = batch.source {
                for group in used.groups.indices where !used.groups[group].isEmpty || !used.candidateMarks[group].isEmpty {
                    drawing.boxes.clear(group: group)
                }
            } else { drawing.boxes.clear(group: boxColor) }
        } else if tool == .chain { drawing.chains = .init() }
        record(before)
    }

    func contains(_ relation: ChainToolRelation) -> Bool { drawing.confirmedRelations.contains(relation) }

    mutating func confirm(_ relation: ChainToolRelation) {
        let before = drawing
        drawing.confirmedRelations.insert(relation)
        record(before)
    }

    mutating func press(_ point: CGPoint, button: BoardButton, modifiers: BoardModifiers, at time: Int,
                        geometry: BoardGeometry, tool: BoardTool, board: NativeBoardSnapshot, interval: Int = 500, deleteGroup: Int? = nil) {
        guard tool == .boxes || tool == .chain, pointer == nil else { return }
        let press = BoardPress(at: time, point: point, button: button, modifiers: modifiers.subtracting(.option),
                               cell: geometry.cell(at: point), digit: geometry.visibleDigit(at: point, board: board))
        paired = false
        if let first = firstClick, first.tool == tool, first.board == board,
           first.press.modifiers == press.modifiers, first.press.button == button,
           geometry.bounds.contains(first.press.point), geometry.bounds.contains(point),
           (0...max(0, interval)).contains(time - first.press.at) {
            if tool == .chain && chainSession.endpoint == nil {
                paired = press.modifiers.isEmpty || (first.press.sameTarget(as: press) && press.digit != nil)
            } else if tool == .boxes && press.modifiers.isEmpty {
                paired = (press.digit != nil && first.press.sameTarget(as: press)) || button == .right
            }
        }
        if !paired { firstClick = nil }
        pointer = Click(press: press, tool: tool, deleteGroup: deleteGroup, board: board, drawing: drawing, session: chainSession, undo: past, redo: future)
    }

    mutating func move(_ point: CGPoint) {
        guard let start = pointer?.press.point,
              drag != nil || hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
        drag = BoardDrag(points: [start, point], rectangle: true, radius: 0)
    }

    mutating func release(_ point: CGPoint, button: BoardButton, geometry: BoardGeometry, board: NativeBoardSnapshot,
                          ink: InkToolState = .init(), records: [InkLinkRecord] = []) {
        guard let click = pointer, click.press.button == button else { return }
        guard click.board == board else { cancelGesture(); return }
        move(point)
        let acrossBox = firstClick.map { !$0.press.sameTarget(as: click.press) || click.press.digit == nil } ?? false
        let crossClick = click.tool == .boxes && acrossBox && drag == nil
        let first = paired && !crossClick ? firstClick : nil
        if let first {
            drawing = first.drawing
            chainSession = first.session
            past = first.undo
            future = first.redo
        }
        let before = drawing
        let p = click.press
        if click.tool == .boxes {
            if first != nil, let drag, p.button == .right {
                drawing.boxes.eraseCandidateMarks(in: drag.bounds, group: click.deleteGroup ?? boxColor, board: board, geometry: geometry)
            } else if first != nil, drag == nil, let c = p.cell, let d = p.digit {
                let selected = p.erases ? click.deleteGroup : nil
                let markingGroup = selected.map { drawing.boxes.groups[$0].contains(c) ? $0 : nil }
                    ?? drawing.boxes.alsMarkGroup(at: c, activeGroup: boxColor)
                if let palette = markingGroup ?? (drawing.boxes.footprint.contains(c) ? nil : boxColor) {
                    let placed = board.values[c]
                    drawing.boxes.editCandidate(cell: c, digit: placed == 0 ? d : Int(placed), group: palette,
                                                erase: p.erases, board: board)
                }
            } else {
                drawing.boxes.edit(start: p.point, end: drag == nil ? p.point : point, dragged: drag != nil,
                                   erase: p.erases, group: boxColor, deleteGroup: click.deleteGroup, geometry: geometry)
                drawing.boxes.pruneALS(on: board)
            }
        } else if let drag {
            drawing.chains.edit(rect: drag.bounds, erase: p.erases, deleteGroup: click.deleteGroup, geometry: geometry, board: board)
        } else {
            let precise = first.map { start in
                guard let c = p.cell, let d = p.digit, c == start.press.cell, d == start.press.digit else { return false }
                return start.drawing.chains.hasConnected(c * 10 + d)
            } ?? false
            chainClick(p, twice: first != nil, precise: precise, board: board, ink: ink, records: records)
        }
        record(before)
        firstClick = first == nil && drag == nil ? click : nil
        pointer = nil
        drag = nil
        paired = false
    }

    private mutating func chainClick(_ p: BoardPress, twice: Bool, precise: Bool, board: NativeBoardSnapshot,
                                     ink: InkToolState, records: [InkLinkRecord]) {
        // An available grouped/ALS target or ink source gets the normal preview chooser. Off-preview
        // relations remain drawable so the whole authored chain can be checked at confirmation.
        if !twice, p.button == .left, p.digit != nil, p.modifiers.isEmpty, chainSession.endpoint == nil {
            var preview = chainSession
            var proposed = drawing.chains
            preview.click(p, twice: false, preciseEligible: false, palette: chainColor, deleteGroup: pointer?.deleteGroup,
                          preview: true, board: board, state: &proposed, boxes: drawing.boxes,
                          ink: ink, recorded: records, reviewInk: true)
            if preview.previewRejection == nil {
                chainSession = preview
                drawing.chains = proposed
                return
            }
        }
        chainSession.click(p, twice: twice, preciseEligible: precise, palette: chainColor, deleteGroup: pointer?.deleteGroup,
                           preview: false, board: board, state: &drawing.chains, boxes: drawing.boxes)
    }

    mutating func cancelGesture() {
        pointer = nil
        firstClick = nil
        paired = false
        drag = nil
        chainSession.reset()
    }

    @discardableResult mutating func undo(redo: Bool) -> Bool {
        cancelGesture()
        if redo {
            guard let next = future.popLast() else { return false }
            past.append(drawing)
            drawing = next
        } else {
            guard let previous = past.popLast() else { return false }
            future.append(drawing)
            drawing = previous
        }
        return true
    }

    mutating func chainAction(_ action: String) {
        cancelGesture()
        let before = drawing
        switch action {
        case "next": drawing.chains.toggleNext()
        case "back": drawing.chains.backtrack(deleteGroup: nil)
        case "flip": drawing.chains.flipLatest()
        case "finish": drawing.chains.finish()
        default: return
        }
        record(before)
    }

    mutating func chooseChainNode(_ node: ChainToolNode, board: NativeBoardSnapshot,
                                  ink: InkToolState = .init(), records: [InkLinkRecord] = []) {
        let before = drawing
        firstClick = nil
        chainSession.choose(node, board: board, state: &drawing.chains, preview: true, boxes: drawing.boxes,
                            ink: ink, recorded: records, reviewInk: true)
        record(before)
    }

    @discardableResult mutating func confirmInkLink(_ record: InkLinkRecord, board: NativeBoardSnapshot) -> Bool {
        guard let target = chainSession.reviewedTarget,
              chainSession.isCurrentReview(record, board: board, chains: chains) else { return false }
        let before = drawing
        drawing.chains.append(target, group: chainColor, inkOrigin: .init(recordID: record.id, confirmedBoard: board))
        dismissInkLinkReview()
        self.record(before)
        return drawing != before
    }

    mutating func dismissInkLinkReview() {
        firstClick = nil
        chainSession.reset()
    }

    private mutating func record(_ before: Drawing) {
        guard before != drawing else { return }
        past.append(before)
        future.removeAll()
    }

    func source(for tool: BoardTool) -> HypothesisSource? {
        guard !hasPress else { return nil }
        switch tool {
        case .boxes:
            return boxes.footprint.isEmpty ? nil : .boxSelection(boxes)
        case .chain:
            guard chainSession.endpoint == nil, chainSession.choices.isEmpty, chainSession.inkReview.isEmpty else { return nil }
            return chains.assembled().map(HypothesisSource.chain)
        default: return nil
        }
    }

    func step(for source: HypothesisSource, on board: NativeBoardSnapshot, config: NativeSolverConfig,
              cancelled: () -> Bool) -> HeldHypothesisStep? {
        var scopes = [source]
        if case .boxSelection(var active) = source, !active.groups[boxColor].isEmpty,
           active.groups.filter({ !$0.isEmpty }).count > 1, !active.alsMarkMasks.contains(where: { $0 != 0 }) {
            for group in active.groups.indices where group != boxColor { active.clear(group: group) }
            scopes.insert(.boxSelection(active), at: 0)
        }
        for source in scopes {
            guard let selected = source.evaluation(on: board, group: group, config: config, ink: page.ink, cancelled: cancelled) else { continue }
            let evidence = selected.boxes.map(HypothesisSource.boxSelection) ?? source
            let deduction = page.prepareHypothesisDeduction(group: group, source: evidence) { trial, ink in
                guard let answer = evidence.evaluation(on: trial, group: group, config: config, ink: ink, cancelled: cancelled),
                      answer.name == selected.name else { return nil }
                return ChainConclusions(trueAtoms: answer.batch.truths.intersection(selected.batch.truths),
                                        falseAtoms: answer.batch.falses.intersection(selected.batch.falses))
            }
            if let deduction, !cancelled() { return .batch(deduction, selected.name) }
        }
        if case .chain(let path) = source, path.nodes.count == 2, path.edges.count == 1 {
            let (left, right) = path.endpoints(0)
            let strong = path.edges[0].strong
            let relation = ChainToolRelation(left, right, strong: strong)
            var tail = ChainToolState()
            tail.startSegment(at: left)
            tail.nextStrong = strong
            let targets = tail.previewRelations(board: board, boxes: boxes)
            if !contains(relation), targets.contains(where: { node, kind in
                node.atoms == right.atoms && (kind == 2 || kind == (strong ? 3 : 1))
            }) { return .relation(relation, left, right, strong) }
        }
        return nil
    }

    func batch(for tool: BoardTool, board: NativeBoardSnapshot, config: NativeSolverConfig = .standard,
               ink: InkToolState = .init(), cancelled: () -> Bool = { false }) -> ChainConclusions? {
        source(for: tool)?.batch(on: board, group: group, config: config, ink: ink, cancelled: cancelled)
    }
}

extension HypothesisSource {
    func batch(on board: NativeBoardSnapshot, group: Int, config: NativeSolverConfig = .standard,
               ink: InkToolState = .init(), cancelled: () -> Bool = { false }) -> ChainConclusions? {
        evaluation(on: board, group: group, config: config, ink: ink, cancelled: cancelled)?.batch
    }

    fileprivate func evaluation(on board: NativeBoardSnapshot, group: Int, config: NativeSolverConfig,
                                ink: InkToolState, cancelled: () -> Bool) -> (batch: ChainConclusions, name: String, boxes: BoxToolState?)? {
        guard !cancelled() else { return nil }
        func boxStep(_ cells: Set<Int>, groups: [Set<Int>], active: Bool = false) -> NativeHintStep? {
            guard !cells.isEmpty, cells.allSatisfy({ board.values.indices.contains($0) && board.values[$0] == 0 }) else { return nil }
            if let step = try? NativeHintEngine.next(for: board, cells: cells.sorted()) { return step }
            return try? NativeFineHints.lookup(.boxes(cells, active: active, allowPartial: false, groups: groups),
                                              board: board, config: config, cancelled: cancelled)
        }
        switch self {
        case .boxSelection(let boxes):
            let step: NativeHintStep?
            if boxes.alsMarkMasks.contains(where: { $0 != 0 }) {
                step = try? NativeFineHints.markedALS(boxes.groups, marks: boxes.alsMarkMasks, board: board,
                                                     config: config, cancelled: cancelled)
            } else {
                let groups = boxes.groups.map { $0.filter { board.values[$0] == 0 } }.filter { !$0.isEmpty }
                step = boxStep(Set(groups.joined()), groups: groups, active: groups.count == 1)
            }
            guard let step else { return nil }
            return (Self.conclusions(of: step), step.technique.name, boxes.participating(in: step, on: board))
        case .boxes(let cells):
            guard let step = boxStep(cells, groups: []) else { return nil }
            return (Self.conclusions(of: step), step.technique.name, nil)
        case .chain(let path):
            guard path.valid else { return nil }
            var propositions = path
            for i in propositions.nodes.indices {
                let node = propositions.nodes[i]
                if let origin = node.als {
                    guard let digit = node.atoms.first.map({ $0 % 10 }),
                          origin.resolve(on: board)?.digits[digit] == node.atoms else { return nil }
                    propositions.nodes[i].als = nil
                }
            }
            guard let analysis = try? propositions.analyze(board: board),
                  let batch = analysis.step?.authoredConclusions else { return nil }
            if analysis.status == .proven { return (batch, "自画链", nil) }
            guard analysis.status == .assumed, !analysis.invalidRelations.isEmpty else { return nil }
            // A selected group's circle starts are one disjunction. They can justify a strong edge
            // spanning all alternatives. Recorded ink and individual alternatives are not axioms.
            let starts = ink.strokes.filter { $0.group == group && $0.start }
            let alternatives = starts.compactMap { stroke -> Int? in
                guard stroke.kind == .circle, let cell = stroke.cell, let digit = stroke.digit else { return nil }
                return cell * 10 + digit
            }
            guard alternatives.count == starts.count else { return nil }
            let live = Set(alternatives.filter {
                InkLinkBasis.present($0, on: board) || board.values.indices.contains($0 / 10) && Int(board.values[$0 / 10]) == $0 % 10
            })
            guard !live.isEmpty else { return nil }
            for (index, edge) in path.edges.enumerated() {
                let (left, right) = path.endpoints(index)
                if analysis.invalidRelations.contains(ChainToolRelation(left, right, strong: edge.strong)),
                   !edge.strong || !live.isSubset(of: Set(left.atoms + right.atoms)) { return nil }
            }
            return (batch, "自画链", nil)
        }
    }

    static func conclusions(of step: NativeHintStep) -> ChainConclusions {
        if let logical = step.logical {
            let falses = Set(logical.deletes.map { $0.cell * 10 + Int($0.digit) })
            let truths = falses.isEmpty ? Set(zip(logical.indices, logical.values).map { $0 * 10 + Int($1) }) : []
            return .init(trueAtoms: truths, falseAtoms: falses)
        }
        if let cell = step.placementCell { return .init(trueAtoms: [cell * 10 + Int(step.placementDigit)], falseAtoms: []) }
        return .init(truths: [], falses: step.deletions)
    }
}

extension BoxToolState {
    func participating(in step: NativeHintStep, on board: NativeBoardSnapshot) -> BoxToolState {
        guard alsMarkMasks.contains(where: { $0 != 0 }), let proof = step.logical, !proof.alsCells.isEmpty else { return self }
        let selected = als(in: board)
        var used = Set<Int>()
        for role in proof.alsCells.map(Set.init) {
            let matching = selected.filter { $0.cells == role }
            used.formUnion(matching.filter { matching.count == 1 || !$0.marks.isEmpty }.map(\.group))
        }
        var boxes = self
        for group in groups.indices where !used.contains(group) { boxes.clear(group: group) }
        return boxes
    }
}
