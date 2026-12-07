// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

struct InkLinkBasis: Codable, Equatable {
    enum Rule: String, Codable { case circleStarts, falseStarts, trueStarts, coveringBranches }

    let left: [Int]
    let right: [Int]
    let rule: Rule
    let strokes: [InkStroke]

    var strong: Bool { rule == .circleStarts || rule == .falseStarts }
    var groups: Set<Int> { Set(strokes.map(\.group)) }
    var title: String { strong ? "涂鸦强关系" : "涂鸦弱关系" }
    var relation: ChainToolRelation {
        ChainToolRelation(.init(atoms: left, color: 0), .init(atoms: right, color: 0), strong: strong)
    }
    var endpoints: String { "\(InkStartMerge.label(left)) \(strong ? "＝" : "－") \(InkStartMerge.label(right))" }

    var branchAssumptions: String {
        groups.sorted().compactMap { group in
            let starts = strokes.filter { $0.group == group && $0.start && !$0.witness }.compactMap(HypothesisFact.init)
            guard let first = starts.first else { return nil }
            let atoms = Set(starts.map(\.atom)).sorted()
            let polarity = first.truth ? (atoms.count == 1 ? "为真" : "至少一个为真") : (atoms.count == 1 ? "为假" : "全部为假")
            return "\(UnicodeScalar(65 + group)!) 组（\(AnnotationPalette.names[group])）假设 \(InkStartMerge.label(atoms)) \(polarity)。"
        }.joined(separator: "\n")
    }

    var statement: String {
        let a = InkStartMerge.label(left), b = InkStartMerge.label(right)
        switch rule {
        case .circleStarts: return "\(a) 与 \(b) 两端至少一端成立。"
        case .falseStarts: return "\(a) 全部为假时，\(b) 为真。"
        case .trueStarts: return "\(a) 至少一个为真时，\(b) 为假。"
        case .coveringBranches: return "若 \(a) 与 \(b) 均成立，会排除另一个圈起点组的全部成员。"
        }
    }

    func target(from atoms: [Int]) -> [Int]? {
        if atoms == left { return right }
        if atoms == right { return left }
        return nil
    }

    func reviewRoute(in geometry: BoardGeometry) -> ChainToolRoute? {
        guard left.count == 1, right.count == 1 else { return nil }
        let start = ChainToolNode.point(left[0], geometry)
        let end = ChainToolNode.point(right[0], geometry)
        let dx = end.x - start.x, dy = end.y - start.y
        let distance = hypot(dx, dy)
        guard distance > 0 else { return nil }
        let lift = min(geometry.unit * 0.23, distance * 0.2)
        let offset = CGPoint(x: dy * lift / distance, y: -dx * lift / distance)
        return ChainToolRoute(start: start, end: end, controls: (
            CGPoint(x: start.x + dx / 3 + offset.x, y: start.y + dy / 3 + offset.y),
            CGPoint(x: start.x + dx * 2 / 3 + offset.x, y: start.y + dy * 2 / 3 + offset.y)
        )).trimmed(clearance: geometry.unit * 0.123)
    }

    func hasLiveEndpoints(on board: NativeBoardSnapshot) -> Bool {
        !left.isEmpty && !right.isEmpty && (left + right).allSatisfy { Self.present($0, on: board) }
    }

    static func present(_ atom: Int, on board: NativeBoardSnapshot) -> Bool {
        let cell = atom / 10, digit = atom % 10
        return (0..<81).contains(cell) && (1...9).contains(digit) && board.values[cell] == 0
            && board.candidates[cell] & NativeBoardSnapshot.bit(UInt8(digit)) != 0
    }

    private struct Branch {
        let kind: InkStroke.Kind
        let starts: Set<Int>
        let truths: Set<Int>
        let falses: Set<Int>
        let ink: [InkStroke]
    }

    static func collect(in ink: InkToolState, on board: NativeBoardSnapshot, from node: [Int]? = nil) -> [Self] {
        let branches = Dictionary(grouping: ink.strokes, by: \.group).sorted { $0.key < $1.key }.compactMap { _, strokes -> Branch? in
            let marks = strokes.filter { !$0.witness && ($0.kind == .circle || $0.kind == .cross) }
            func atom(_ mark: InkStroke) -> Int? {
                guard let cell = mark.cell, let digit = mark.digit, (0..<81).contains(cell), (1...9).contains(digit),
                      present(cell * 10 + digit, on: board) else { return nil }
                return cell * 10 + digit
            }
            let startMarks = marks.filter(\.start)
            let starts = startMarks.compactMap(atom)
            guard let kind = startMarks.first?.kind, starts.count == startMarks.count,
                  startMarks.allSatisfy({ $0.kind == kind }) else { return nil }
            let conclusions = marks.filter { !$0.start }
            let truths = Set(conclusions.filter { $0.kind == .circle }.compactMap(atom))
            let falses = Set(conclusions.filter { $0.kind == .cross }.compactMap(atom))
            guard truths.isDisjoint(with: falses),
                  kind == .cross ? Set(starts).isDisjoint(with: truths) : !Set(starts).isSubset(of: falses) else { return nil }
            return Branch(kind: kind, starts: Set(starts), truths: truths, falses: falses, ink: strokes)
        }
        var results: [Self] = []
        func add(_ lhs: [Int], _ rhs: [Int], _ rule: Rule, _ strokes: [InkStroke]) {
            guard !lhs.isEmpty, !rhs.isEmpty, Set(lhs).isDisjoint(with: rhs), node == nil || lhs == node || rhs == node else { return }
            results.append(.init(left: lhs, right: rhs, rule: rule, strokes: strokes))
        }
        for branch in branches {
            let starts = branch.starts.sorted()
            if branch.kind == .cross {
                for truth in branch.truths.sorted() { add(starts, [truth], .falseStarts, branch.ink) }
            } else {
                if starts.count == 2 { add([starts[0]], [starts[1]], .circleStarts, branch.ink) }
                else if let node, Set(node).isStrictSubset(of: branch.starts) {
                    add(node, branch.starts.subtracting(node).sorted(), .circleStarts, branch.ink)
                }
                for negative in branch.falses.sorted() { add(starts, [negative], .trueStarts, branch.ink) }
            }
        }
        let circles = branches.filter { $0.kind == .circle }
        for (i, left) in circles.enumerated() where !left.falses.isEmpty {
            for (j, right) in circles.enumerated() where j > i && !right.falses.isEmpty {
                let covered = left.falses.union(right.falses)
                for (k, source) in circles.enumerated() where k != i && k != j && source.starts.isSubset(of: covered) {
                    add(left.starts.sorted(), right.starts.sorted(), .coveringBranches, source.ink + left.ink + right.ink)
                }
            }
        }
        return results
    }
}

struct InkLinkRecord: Codable, Equatable, Identifiable {
    var id = UUID()
    let basis: InkLinkBasis
    let board: NativeBoardSnapshot
    let reusable: Bool
    var archive: [InkStroke]? = nil
    var hypothesisProof: [HypothesisBatch]? = nil

    var proofDescription: String {
        ([basis.statement] + (hypothesisProof ?? []).map(\.proofDescription)).joined(separator: "\n")
    }

    func needsReview(on current: NativeBoardSnapshot) -> Bool {
        Self.reopenedFacts(from: board, to: current)
    }

    static func reopenedFacts(from board: NativeBoardSnapshot, to current: NativeBoardSnapshot) -> Bool {
        guard board.values.count == 81, board.candidates.count == 81 else { return true }
        return current.values.indices.contains { cell in
            (board.values[cell] != 0 && board.values[cell] != current.values[cell]) ||
                (current.values[cell] == 0 && current.candidates[cell] & ~board.candidates[cell] != 0)
        }
    }

    func sourceFrame(visual: NativeBoardAppearance, general: NativeGeneralOptions) -> BoardFrame {
        var page = BoardPage(board: board)
        page.ink.strokes = basis.strokes
        return BoardFrame(page: page, visual: visual, general: general, activeTool: .ink,
                          palette: basis.strokes.first?.group ?? 0, inkSources: archive ?? [])
    }

    func validate() throws {
        try board.validate()
        let ink = InkToolState(strokes: basis.strokes)
        try ink.validate()
        try InkToolState(strokes: archive ?? []).validate()
        guard InkLinkBasis.collect(in: ink, on: board, from: basis.left).contains(basis) else { throw BoardFileError.invalid }
        let starts = Set(basis.strokes.filter(\.start).compactMap(HypothesisFact.init))
        for batch in hypothesisProof ?? [] {
            try batch.validate()
            guard basis.groups == [batch.group], batch.starts == starts, batch.board == board else { throw BoardFileError.invalid }
        }
    }

    static func archivedStrokes(for basis: InkLinkBasis, in ink: InkToolState) -> [InkStroke]? {
        let marks = basis.groups.sorted().filter { group in
            basis.strokes.contains { $0.group == group && $0.ownsProof == true }
        }.flatMap { ink.proofs[$0] ?? [] }
        return marks.isEmpty ? nil : marks
    }
}

extension ChainToolPath {
    func confirmedInkSources(on board: NativeBoardSnapshot, records: [InkLinkRecord]) -> [InkLinkRecord]? {
        var seen = Set<UUID>()
        var sources: [InkLinkRecord] = []
        for index in edges.indices {
            let edge = edges[index]
            guard let origin = edge.inkOrigin else { continue }
            let (left, right) = endpoints(index)
            guard let record = records.first(where: { $0.id == origin.recordID }),
                  record.basis.relation == ChainToolRelation(left, right, strong: edge.strong),
                  (left.atoms + right.atoms).allSatisfy({ InkLinkBasis.present($0, on: board) }),
                  !InkLinkRecord.reopenedFacts(from: origin.confirmedBoard, to: board) else { return nil }
            if seen.insert(record.id).inserted { sources.append(record) }
        }
        return sources
    }
}
