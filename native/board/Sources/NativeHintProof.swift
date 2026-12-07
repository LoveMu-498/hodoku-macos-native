// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

struct NativeProofNode: Equatable {
    let atoms: [Int]
    let anchor: Int
    let role: BoardAnswerDiagram.Role

    init(_ atoms: [Int], anchor: Int? = nil, role: BoardAnswerDiagram.Role = .premise) {
        self.atoms = atoms.sorted()
        self.anchor = anchor ?? atoms[0]
        self.role = role
    }

    var label: String {
        let parts = atoms.map { NativeHintReference.cell($0 / 10).label }
        if atoms.contains(where: { $0 % 10 != anchor % 10 }) {
            return "〔" + zip(parts, atoms).map { "\($0.0)(\($0.1 % 10))" }.joined(separator: "、") + "〕"
        }
        let cells = parts.count == 1 ? parts[0] : "〔" + parts.joined(separator: "、") + "〕"
        return cells + "(\(anchor % 10))"
    }

    var reference: NativeHintReference {
        let cells = Set(atoms.map { $0 / 10 }).sorted()
        if role != .premise || atoms.contains(where: { $0 % 10 != anchor % 10 }) {
            let candidates = Dictionary(uniqueKeysWithValues: atoms.map { ($0, role) })
            return .init(label: label, cells: cells, diagram: BoardAnswerDiagram(illustrating: candidates))
        }
        return .init(label: label, cells: cells, digits: NativeBoardSnapshot.bit(UInt8(anchor % 10)))
    }
}

struct NativeProofRelation: Equatable {
    let from: NativeProofNode
    let to: NativeProofNode
    let strong: Bool
    var premiseTruth: Bool? = nil
    var resultTruth: Bool? = nil

    var symbol: String { premiseTruth == nil ? (strong ? "＝" : "－") : " → " }
    var leftText: String { from.label + (premiseTruth.map { $0 ? " 成立" : " 不成立" } ?? "") }
    var rightText: String { to.label + (resultTruth.map { $0 ? " 成立" : " 不成立" } ?? "") }
    var text: String { leftText + symbol + rightText }
    var drawing: BoardAnswerDiagram.Link {
        .init(from: from.anchor, to: to.anchor, strong: strong,
              isALSRestriction: from.role == .restrictedCommon && to.role == .restrictedCommon)
    }

    var notations: [(left: String, sign: String, right: String)] {
        var result = [(leftText, symbol, rightText)]
        if premiseTruth == nil, from.atoms.count == 1, to.atoms.count == 1, from.anchor % 10 == to.anchor % 10 {
            let sign = strong ? "=" : "-"
            result.append((NativeHintReference.cell(from.anchor / 10).label + " ", sign + "\(from.anchor % 10)" + sign,
                           " " + NativeHintReference.cell(to.anchor / 10).label))
        }
        return result
    }

    func reference(label: String, context: [Self]) -> NativeHintReference {
        let background = context.filter { $0 != self && ($0.from == from || $0.to == from || $0.from == to || $0.to == to) }
        var candidates = [Int: BoardAnswerDiagram.Role]()
        for atom in background.flatMap({ $0.from.atoms + $0.to.atoms }) { candidates[atom] = .context }
        for atom in from.atoms { candidates[atom] = from.role }
        for atom in to.atoms { candidates[atom] = to.role }
        let diagram = BoardAnswerDiagram(illustrating: candidates, links: [drawing], contextLinks: background.map(\.drawing))
        return .init(label: label, cells: Set((from.atoms + to.atoms).map { $0 / 10 }).sorted(), diagram: diagram, relation: self)
    }
}

extension NativeLogicalStep {
    struct LinearProof {
        let nodes: [NativeProofNode]
        let edges: [NativeProofRelation]
        let closed: Bool
    }

    private func proofNode(_ entry: Int32, on board: NativeBoardSnapshot? = nil) -> NativeProofNode? {
        guard entry != .min else { return nil }
        let raw = abs(Int(entry)), digit = raw & 15, cell = raw >> 5 & 127
        guard (1...9).contains(digit), cell < 81 else { return nil }
        let kind = raw >> 26 & 3
        var cells = [cell]
        if kind == 1 {
            cells.append(contentsOf: [raw >> 12 & 127, raw >> 19 & 127].filter { $0 != 127 })
        } else if kind == 2 {
            let index = raw >> 12 & 0x3fff
            guard alsCells.indices.contains(index) else { return nil }
            cells = alsCells[index]
            if let board {
                let bit = NativeBoardSnapshot.bit(UInt8(digit))
                cells = cells.filter { board.candidates[$0] & bit != 0 }
            }
        } else if kind != 0 {
            return nil
        }
        guard !cells.isEmpty, cells.allSatisfy({ (0..<81).contains($0) }), Set(cells).count == cells.count else { return nil }
        return NativeProofNode(cells.map { $0 * 10 + digit }, anchor: cells.contains(cell) ? cell * 10 + digit : nil)
    }

    var linearProof: LinearProof? {
        guard chains.count == 1, let chain = chains.first, chain.count >= 2,
              chain.allSatisfy({ $0 > 0 && ($0 >> 26 & 3) <= 1 }) else { return nil }
        var nodes = chain.compactMap { proofNode($0) }
        guard nodes.count == chain.count else { return nil }
        let repeats = nodes.first?.atoms == nodes.last?.atoms
        let closed = repeats || kind.hasSuffix("CONTINUOUS_NICE_LOOP")
        if repeats { nodes.removeLast() }
        guard nodes.count >= 2, Set(nodes.map(\.atoms)).count == nodes.count else { return nil }
        var links = chain.dropFirst().map { $0 & 16 != 0 }
        if closed && !repeats { links.append(chain[0] & 16 != 0) }
        let edges = links.enumerated().map { index, strong in
            NativeProofRelation(from: nodes[index], to: nodes[(index + 1) % nodes.count], strong: strong)
        }
        return LinearProof(nodes: nodes, edges: edges, closed: closed)
    }

    /// The start of each complete route in a verity is an alternative
    /// premise for the same placement, including a net's full subproofs.
    func positiveConvergenceStarts(on board: NativeBoardSnapshot) -> Set<Int> {
        guard kind == "FORCING_CHAIN_VERITY" || kind == "FORCING_NET_VERITY",
              deletes.isEmpty, indices.count == 1, values.count == 1, chains.count > 1 else { return [] }
        let target = indices[0] * 10 + Int(values[0])
        let starts = chains.compactMap { route -> NativeProofNode? in
            guard let first = route.first, first > 0, first & 16 != 0,
                  let last = route.last(where: { $0 > 0 }), last & 16 != 0,
                  proofNode(last, on: board)?.atoms == [target] else { return nil }
            return proofNode(first, on: board)
        }
        return Set(starts.count == chains.count ? starts.flatMap(\.atoms) : [])
    }

    /// The branch start is the most recent main-path node. A MIN entry returns to that node.
    private func proofRuns(_ chain: [Int32], on board: NativeBoardSnapshot) -> [(relations: [NativeProofRelation], isBranch: Bool)] {
        var runs = [(relations: [NativeProofRelation], isBranch: Bool)]()
        var path = [NativeProofRelation](), branch = [NativeProofRelation]()
        typealias Term = (node: NativeProofNode, truth: Bool)
        var mainTip: Term?, branchTip: Term?
        let forcing = kind.hasPrefix("FORCING_")
        func relation(_ previous: Term, _ next: Term) -> NativeProofRelation {
            .init(from: previous.node, to: next.node, strong: next.truth,
                  premiseTruth: forcing ? previous.truth : nil, resultTruth: forcing ? next.truth : nil)
        }
        for entry in chain {
            if entry == .min {
                if !branch.isEmpty { runs.append((branch, true)); branch.removeAll() }
                branchTip = nil
                continue
            }
            guard let node = proofNode(entry, on: board) else { return [] }
            let next = (node, abs(Int(entry)) & 16 != 0)
            if entry < 0 {
                if !path.isEmpty { runs.append((path, false)); path.removeAll() }
                if let previous = branchTip ?? mainTip {
                    branch.append(relation(previous, next))
                }
                branchTip = next
            } else {
                if !branch.isEmpty { runs.append((branch, true)); branch.removeAll() }
                branchTip = nil
                if let previous = mainTip {
                    path.append(relation(previous, next))
                }
                mainTip = next
            }
        }
        if !branch.isEmpty { runs.append((branch, true)) }
        if !path.isEmpty { runs.append((path, false)) }
        return runs
    }

    func chainStages(on board: NativeBoardSnapshot, anchor: Set<Int> = []) -> [NativeHintStage] {
        if !kind.hasPrefix("FORCING_"), let path = linearProof {
            var seen = anchor
            func adjacent(to index: Int) -> [Int] {
                let before = index > 0 ? index - 1 : (path.closed ? path.edges.count - 1 : -1)
                let after = index + 1 < path.edges.count ? index + 1 : (path.closed ? 0 : -1)
                return [before, after].filter(path.edges.indices.contains)
            }
            var order = anchor.isEmpty ? Array(path.edges.indices) : []
            if !anchor.isEmpty {
                for index in anchor.sorted() {
                    order += adjacent(to: index).filter { seen.insert($0).inserted }
                }
                var next = 0
                while next < order.count {
                    order += adjacent(to: order[next]).filter { seen.insert($0).inserted }
                    next += 1
                }
            }
            var context = path.edges.indices.filter(anchor.contains).map { path.edges[$0] }
            return order.map { index in
                let edge = path.edges[index]
                let stage = NativeHintStage.relations("推理链", [edge], context: context)
                context.append(edge)
                return stage
            }
        }
        let forcing = kind.hasPrefix("FORCING_")
        var result = [NativeHintStage]()
        for chain in chains {
            if forcing, let first = chain.first, let premise = proofNode(first, on: board) {
                let state = first & 16 != 0 ? "成立" : "不成立"
                result.append(.init(title: "推理假设", text: "假设 \(premise.label)\(state)。", references: [premise.reference]))
            }
            var branch = 0
            var disclosed = [NativeProofRelation]()
            for run in proofRuns(chain, on: board) {
                if run.isBranch { branch += 1 }
                let title = run.isBranch ? "分支 \(branch)" : "推理链"
                for edge in run.relations {
                    result.append(.relations(title, [edge], context: disclosed))
                    disclosed.append(edge)
                }
            }
        }
        return result
    }
}
