// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

enum HypothesisSource: Codable, Equatable {
    case boxes(Set<Int>)
    case boxSelection(BoxToolState)
    case chain(ChainToolPath)

    var valid: Bool {
        switch self {
        case .boxes(let cells): return !cells.isEmpty && cells.allSatisfy((0..<81).contains)
        case .boxSelection(let boxes):
            return (try? boxes.validate()) != nil &&
                (!boxes.footprint.isEmpty || boxes.candidateMarks.contains { !$0.isEmpty })
        case .chain(let path): return path.valid
        }
    }
}

struct ChainPremise: Codable, Equatable {
    let group: Int
    let starters: [InkStroke]
    let batches: [HypothesisBatch]

    func newBatches(since previous: Self?) -> [HypothesisBatch] {
        let recorded = Set((previous?.batches ?? []).map(\.id))
        return batches.filter { !recorded.contains($0.id) }
    }

    init?(page: BoardPage, group: Int) {
        guard page.hypothesisBoard(group: group) != nil else { return nil }
        self.group = group
        starters = page.ink.strokes.filter { $0.group == group && $0.start }
        batches = page.activeHypothesisBatches(group: group)
    }

    func page(on board: NativeBoardSnapshot) -> BoardPage {
        var page = BoardPage(board: board)
        page.ink.strokes = starters
        page.hypothesisBatches = batches.isEmpty ? nil : batches
        page.refreshHypothesisInk()
        return page
    }

    func isSatisfied(in page: BoardPage, group: Int) -> Bool {
        guard let branch = HypothesisBranch(ink: page.ink, group: group, board: page.board) else { return false }
        return branch.starts == Set(starters.compactMap(HypothesisFact.init))
    }

    var label: String {
        HypothesisFact.assumptionLabel(Set(starters.compactMap(HypothesisFact.init)))
    }

    func validate() throws {
        let facts = Set(starters.compactMap(HypothesisFact.init))
        guard (0..<6).contains(group), !facts.isEmpty, facts.count == starters.count,
              Set(facts.map(\.truth)).count == 1, starters.allSatisfy({ $0.group == group && $0.start && !$0.witness }),
              batches.allSatisfy({ $0.group == group && $0.starts == facts }) else { throw BoardFileError.invalid }
        try InkToolState(strokes: starters).validate()
        for batch in batches { try batch.validate() }
    }
}

struct HypothesisFact: Hashable, Codable {
    let atom: Int
    let truth: Bool

    init(atom: Int, truth: Bool) {
        self.atom = atom
        self.truth = truth
    }

    init?(_ stroke: InkStroke) {
        guard let cell = stroke.cell, let digit = stroke.digit, stroke.kind == .circle || stroke.kind == .cross else { return nil }
        self.init(atom: cell * 10 + digit, truth: stroke.kind == .circle)
    }

    var valid: Bool { (0..<81).contains(atom / 10) && (1...9).contains(atom % 10) }

    static func assumptionLabel(_ facts: Set<Self>) -> String {
        let atoms = InkStartMerge.label(facts.map(\.atom).sorted())
        if facts.first?.truth == true { return atoms + (facts.count == 1 ? " 为真" : " 至少一个为真") }
        return atoms + (facts.count == 1 ? " 为假" : " 全部为假")
    }
}

struct HypothesisBatch: Codable, Equatable {
    struct Support: Codable, Equatable {
        let premises: Set<HypothesisFact>
        let conclusions: Set<HypothesisFact>
    }

    var id = UUID()
    var sequence: Int = 0
    let group: Int
    let source: HypothesisSource
    let board: NativeBoardSnapshot
    let starts: Set<HypothesisFact>
    let supports: [Support]
    var inputBoard: NativeBoardSnapshot?
    var techniqueName: String?
    var width: CGFloat = 0.006
    var light: Bool?

    var facts: Set<HypothesisFact> { Set(supports.flatMap(\.conclusions)) }

    func applies(to board: NativeBoardSnapshot, starts: Set<HypothesisFact>) -> Bool {
        self.starts == starts && !InkLinkRecord.reopenedFacts(from: self.board, to: board) &&
                    !board.values.indices.contains { cell in
                        board.values[cell] != 0 && self.board.values[cell] == 0 &&
                            self.board.candidates[cell] & NativeBoardSnapshot.bit(board.values[cell]) == 0
                    }
    }

    func validate() throws {
        try board.validate()
        try inputBoard?.validate()
        guard sequence >= 0, sequence < Int.max, (0..<6).contains(group), source.valid, !starts.isEmpty, Set(starts.map(\.truth)).count == 1,
              starts.allSatisfy(\.valid), !supports.isEmpty, width.isFinite, (0...0.2).contains(width),
              supports.allSatisfy({ !$0.conclusions.isEmpty && $0.conclusions.allSatisfy(\.valid) && $0.premises.allSatisfy(\.valid) })
        else { throw BoardFileError.invalid }
    }
}

private struct HypothesisBranch {
    let starts: Set<HypothesisFact>
    let marks: Set<HypothesisFact>

    init?(ink: InkToolState, group: Int, board: NativeBoardSnapshot) {
        guard (0..<6).contains(group) else { return nil }
        let selected = ink.strokes.filter { $0.group == group }
        let initial = selected.filter(\.start)
        starts = Set(initial.compactMap(HypothesisFact.init))
        guard !starts.isEmpty, Set(starts.map(\.truth)).count == 1,
              initial.allSatisfy({ HypothesisFact($0) != nil }),
              starts.allSatisfy({ InkLinkBasis.present($0.atom, on: board) }) else { return nil }
        marks = Set(selected.filter { !$0.start && !$0.witness }.compactMap(HypothesisFact.init)
            .filter { InkLinkBasis.present($0.atom, on: board) })
    }

    func project(_ facts: Set<HypothesisFact>, on board: NativeBoardSnapshot) -> NativeBoardSnapshot? {
        let truths = Set(facts.filter(\.truth).map(\.atom))
        var falses = Set(facts.filter { !$0.truth }.map(\.atom))
        if starts.first?.truth == false { falses.formUnion(starts.map(\.atom)) }
        guard truths.isDisjoint(with: falses) else { return nil }
        var result = board
        result.userCandidates = Array(repeating: 0, count: board.userCandidates.count)
        for a in falses { result.candidates[a / 10] &= ~NativeBoardSnapshot.bit(UInt8(a % 10)) }
        for a in truths.sorted() {
            let cell = a / 10, digit = UInt8(a % 10)
            guard InkLinkBasis.present(a, on: result), result.legalMask(at: cell) & NativeBoardSnapshot.bit(digit) != 0 else { return nil }
            result.setValue(digit, at: cell)
        }
        if starts.first?.truth == true && !starts.contains(where: { result.values[$0.atom / 10] == UInt8($0.atom % 10) }) {
            let alternatives = starts.map(\.atom).filter { InkLinkBasis.present($0, on: result) }
            guard let first = alternatives.first else { return nil }
            if alternatives.count == 1 {
                let digit = UInt8(first % 10)
                guard result.legalMask(at: first / 10) & NativeBoardSnapshot.bit(digit) != 0 else { return nil }
                result.setValue(digit, at: first / 10)
            } else {
                for cell in 0..<81 where result.values[cell] == 0 {
                    for digit in 1...9 where result.candidates[cell] & NativeBoardSnapshot.bit(UInt8(digit)) != 0 {
                        if alternatives.allSatisfy({
                            ($0 / 10 == cell && $0 % 10 != digit) ||
                                ($0 % 10 == digit && NativeBoardSnapshot.peers[cell].contains($0 / 10))
                        }) { result.candidates[cell] &= ~NativeBoardSnapshot.bit(UInt8(digit)) }
                    }
                }
            }
        }
        for cell in 0..<81 where board.candidates[cell] != 0 && result.values[cell] == 0 && result.candidates[cell] == 0 { return nil }
        for index in 0..<27 {
            let house = NativeHintReference.house(index).cells
            var available: UInt16 = 0, previous: UInt16 = 0, filled: UInt16 = 0
            for c in house {
                if result.values[c] != 0 {
                    let bit = NativeBoardSnapshot.bit(result.values[c])
                    guard filled & bit == 0 else { return nil }
                    filled |= bit
                }
                available |= result.values[c] == 0 ? result.candidates[c] : NativeBoardSnapshot.bit(result.values[c])
                previous |= board.values[c] == 0 ? board.candidates[c] : NativeBoardSnapshot.bit(board.values[c])
            }
            if previous & ~available != 0 { return nil }
        }
        return result
    }
}

extension InkToolState {
    /// Start edits open a fresh branch. History restores the previous cutoff, so undoing a clear can still restore its deductions.
    mutating func renewChangedStarts(from previous: InkToolState, through sequence: Int) {
        guard sequence > 0 else { return }
        let old = Dictionary(grouping: previous.strokes.filter(\.start), by: \.group)
        let new = Dictionary(grouping: strokes.filter(\.start), by: \.group)
        var cutoffs = previous.priorHypothesisSequences ?? [:]
        for group in Set(old.keys).union(new.keys) {
            let starts = Set((new[group] ?? []).compactMap(HypothesisFact.init))
            if starts.isEmpty { cutoffs.removeValue(forKey: group) }
            else if starts != Set((old[group] ?? []).compactMap(HypothesisFact.init)) {
                cutoffs[group] = sequence
            }
        }
        priorHypothesisSequences = cutoffs.isEmpty ? nil : cutoffs
    }
}

extension BoardPage {
    func activeHypothesisBatches(group: Int) -> [HypothesisBatch] {
        let roots = ink.strokes.filter { $0.group == group && $0.start }
        let starts = Set(roots.compactMap(HypothesisFact.init))
        let cutoff = ink.priorHypothesisSequences?[group] ?? -1
        return (hypothesisBatches ?? []).filter {
            $0.group == group && $0.sequence > cutoff && $0.applies(to: board, starts: starts)
        }
    }

    func hypothesisBoard(group: Int) -> NativeBoardSnapshot? {
        guard let branch = HypothesisBranch(ink: ink, group: group, board: board) else { return nil }
        return branch.project(branch.marks, on: board)
    }

    func prepareHypothesisDeduction(group: Int, source: HypothesisSource,
        evaluate: (NativeBoardSnapshot, InkToolState) -> ChainConclusions?) -> HypothesisBatch? {
        guard source.valid, let branch = HypothesisBranch(ink: ink, group: group, board: board),
              let input = branch.project(branch.marks, on: board), let baseline = branch.project([], on: board) else { return nil }
        let marks = branch.marks
        var evaluated = [Set<HypothesisFact>: Set<HypothesisFact>]()
        func conclusions(using facts: Set<HypothesisFact>) -> Set<HypothesisFact> {
            if let known = evaluated[facts] { return known }
            var result = Set<HypothesisFact>()
            if let snapshot = branch.project(facts, on: board) {
                let retained = ink.strokes.filter { stroke in
                    stroke.group == group && (stroke.start || HypothesisFact(stroke).map(facts.contains) == true)
                }
                if let batch = evaluate(snapshot, InkToolState(strokes: retained)) {
                    result.formUnion(batch.truths.map { HypothesisFact(atom: $0, truth: true) })
                    result.formUnion(batch.falses.map { HypothesisFact(atom: $0, truth: false) })
                    result = result.filter { fact in
                        !facts.contains(fact) && !branch.starts.contains(fact) && InkLinkBasis.present(fact.atom, on: baseline)
                    }
                }
            }
            evaluated[facts] = result
            return result
        }

        // A previously crossed candidate is absent from the normal solver input. Reopen
        // its support to ask whether this authored proof reaches the same conclusion.
        var samples: [Set<HypothesisFact>] = [[], marks]
        for batch in activeHypothesisBatches(group: group) {
            let outputs = Set(batch.supports.flatMap(\.conclusions))
            if !marks.isDisjoint(with: outputs) { samples.append(marks.subtracting(outputs)) }
        }
        let fromStarts = conclusions(using: [])
        for mark in marks.subtracting(fromStarts) { samples.append(marks.subtracting([mark])) }

        var proofs = [HypothesisFact: [Set<HypothesisFact>]]()
        for sample in samples {
            for fact in conclusions(using: sample) {
                if proofs[fact]?.contains(where: { $0.isSubset(of: sample) }) == true { continue }
                var required = sample
                for premise in sample.sorted(by: { ($0.atom, $0.truth ? 1 : 0) < ($1.atom, $1.truth ? 1 : 0) }) {
                    let trial = required.subtracting([premise])
                    if conclusions(using: trial).contains(fact) { required = trial }
                }
                proofs[fact, default: []].removeAll { required.isSubset(of: $0) }
                proofs[fact, default: []].append(required)
            }
        }
        var grouped = [Set<HypothesisFact>: Set<HypothesisFact>]()
        for (fact, alternatives) in proofs {
            for premises in alternatives { grouped[premises, default: []].insert(fact) }
        }
        let supports = grouped.map { HypothesisBatch.Support(premises: $0.key, conclusions: $0.value) }
        guard !supports.isEmpty else { return nil }
        return HypothesisBatch(group: group, source: source, board: board, starts: branch.starts, supports: supports, inputBoard: input)
    }

    mutating func refreshHypothesisInk() {
        guard hypothesisBatches?.isEmpty == false || ink.strokes.contains(where: { $0.hypothesisDerived == true }) else { return }
        ink.strokes.removeAll { $0.hypothesisDerived == true }
        let groups = Set((hypothesisBatches ?? []).map(\.group))
        for group in groups.sorted() {
            guard let branch = HypothesisBranch(ink: ink, group: group, board: board) else { continue }
            let batches = activeHypothesisBatches(group: group)
            var available = branch.marks
            var added: Bool
            repeat {
                added = false
                for batch in batches {
                    let outputs = Set(batch.supports.filter { $0.premises.isSubset(of: available) }.flatMap(\.conclusions))
                    for fact in outputs.subtracting(available).sorted(by: { $0.atom < $1.atom })
                    where InkLinkBasis.present(fact.atom, on: board) {
                        ink.strokes.append(InkStroke(kind: fact.truth ? .circle : .cross, group: group, width: batch.width,
                            cell: fact.atom / 10, digit: fact.atom % 10, ownsProof: false, light: batch.light, hypothesisDerived: true))
                        available.insert(fact)
                        added = true
                    }
                }
            } while added
        }
        InkReasoning.reconcile(&ink)
    }
}
