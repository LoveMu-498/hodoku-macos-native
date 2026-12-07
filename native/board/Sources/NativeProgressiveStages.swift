// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

extension NativeLogicalStep {
    func hiddenSubsetStages(on board: NativeBoardSnapshot) -> [NativeHintStage]? {
        guard ["HIDDEN_PAIR", "HIDDEN_TRIPLE", "HIDDEN_QUADRUPLE"].contains(kind),
              !indices.isEmpty, indices.count == values.count else { return nil }
        let group = Set(indices)
        let units = (0..<27).map(NativeHintReference.house)
        guard let unit = units.first(where: { unit in
            group.isSubset(of: unit.cells) && values.allSatisfy { digit in
                !unit.cells.contains { board.values[$0] == digit }
                    && unit.cells.allSatisfy { board.candidates[$0] & NativeBoardSnapshot.bit(digit) == 0 || group.contains($0) }
            }
        }) else { return nil }
        var stages = [NativeHintStage]()
        let digits = values.map(String.init).joined(separator: "、")
        for digit in values {
            let bit = NativeBoardSnapshot.bit(digit)
            let locations = indices.filter { board.candidates[$0] & bit != 0 }.map { NativeHintReference.cell($0, digits: bit) }
            guard !locations.isEmpty else { return nil }
            stages.append(.init(title: stages.isEmpty ? "观察起点" : "下一个数字",
                                text: "\(unit.label)的 \(digit) 只出现在 \(locations.map(\.label).joined(separator: "、"))。",
                                references: [unit] + locations))
        }
        let subset = indices.map { NativeHintReference.cell($0) }
        stages.append(.init(title: "完整格组",
                            text: "\(digits) 的落点合在一起只有 \(subset.map(\.label).joined(separator: "、"))。这些数字必须占满这 \(indices.count) 格。",
                            references: subset))
        return stages
    }

    func fishStages(on board: NativeBoardSnapshot) -> [NativeHintStage]? {
        guard NativeFineHints.fish(kind), let digit = values.first, !bases.isEmpty, !covers.isEmpty else { return nil }
        let bit = NativeBoardSnapshot.bit(digit)
        let refs = (0..<27).map(NativeHintReference.house)
        var stages = [NativeHintStage]()
        for house in bases {
            let unit = refs[house]
            let locations = unit.cells.filter { board.candidates[$0] & bit != 0 }.map { NativeHintReference.cell($0, digits: bit) }
            let places = locations.map(\.label).joined(separator: "、")
            stages.append(.init(title: "基础单元", text: "观察\(unit.label)中数字 \(digit) 的候选位置 \(places)。",
                                references: [unit] + locations))
        }
        let covering = covers.map { refs[$0] }
        let units = covering.map(\.label).joined(separator: "、")
        let hasFin = !fins.isEmpty || !endoFins.isEmpty
        let explanation = hasFin ? "先核对\(units)如何覆盖基础位置，再检查鳍。" : "\(units)覆盖基础位置。每个覆盖单元都要为基础位置保留一个 \(digit)。"
        stages.append(.init(title: "覆盖单元", text: explanation, references: covering))
        for (title, items) in [("鳍候选", fins), ("内鳍候选", endoFins)] where !items.isEmpty {
            let locations = items.map { NativeHintReference.cell($0.cell, digits: NativeBoardSnapshot.bit($0.digit)) }
            stages.append(.init(title: title,
                                text: "检查 \(locations.map(\.label).joined(separator: "、")) 的 \(digit)。可删的位置必须同时满足覆盖单元和这些鳍的限制。",
                                references: locations))
        }
        return stages
    }

    func sueDeCoqStages() -> [NativeHintStage]? {
        guard kind == "SUE_DE_COQ" else { return nil }
        let intersection = Set(indices)
        guard let first = intersection.min() else { return [] }
        let lineTitle = intersection.allSatisfy { $0 / 9 == first / 9 } ? "行侧格" : "列侧格"
        // The Sue de Coq proof stores the intersection, block, and line groups in that order.
        let line = Set(alsCells.count == 3 ? alsCells[2] : fins.map(\.cell)).subtracting(intersection)
        let block = Set(alsCells.count == 3 ? alsCells[1] : endoFins.map(\.cell)).subtracting(intersection)
        return [("交集格", intersection), (lineTitle, line), ("宫侧格", block)].compactMap { title, cells in
            guard !cells.isEmpty else { return nil }
            let references = cells.sorted().map { NativeHintReference.cell($0) }
            return NativeHintStage(title: title, text: references.map(\.label).joined(separator: "、"), references: references)
        }
    }

    struct ALSRestriction {
        let from, to: Int
        let digits: [Int]
    }

    func alsNode(_ group: Int, digit: Int, on board: NativeBoardSnapshot) -> NativeProofNode? {
        let bit = NativeBoardSnapshot.bit(UInt8(digit))
        let atoms = alsCells[group].filter { board.candidates[$0] & bit != 0 }.map { $0 * 10 + digit }
        return atoms.isEmpty ? nil : NativeProofNode(atoms, role: .restrictedCommon)
    }

    func alsRestrictions(on board: NativeBoardSnapshot) -> [ALSRestriction] {
        guard NativeFineHints.als.contains(kind), !alsCells.isEmpty else { return [] }
        if !restricted.isEmpty, kind != "DEATH_BLOSSOM",
           kind != "ALS_XY_CHAIN" || restricted.enumerated().allSatisfy({ offset, link in
               link.count == 5 && link[0] == offset && link[1] == offset + 1
           }) {
            return restricted.compactMap { link in
                guard link.count == 5, alsCells.indices.contains(link[0]), alsCells.indices.contains(link[1])
                else { return nil }
                let digits = [(1, link[2]), (2, link[3])].compactMap { flag, digit in
                    link[4] & flag != 0 && (1...9).contains(digit) ? digit : nil
                }
                return .init(from: link[0], to: link[1], digits: digits)
            }
        }
        let pairs: [(Int, Int)]
        switch kind {
        case "ALS_XZ" where alsCells.count == 2: pairs = [(0, 1)]
        case "ALS_XY_WING" where alsCells.count == 3: pairs = [(0, 2), (1, 2)]
        case "ALS_XY_CHAIN":
            // The serialized restrictions use engine-wide ALS indices. The recorded
            // weak links identify the active digits in the ordered groups of this step.
            pairs = Array(zip(alsCells.indices, alsCells.indices.dropFirst()))
        default: return []
        }
        let marked = Set(endoFins.map { $0.cell * 10 + Int($0.digit) })
        let units = (0..<27).map { Set(NativeHintReference.house($0).cells) }
        let digits = Set(endoFins.map { Int($0.digit) }).sorted()
        return pairs.flatMap { from, to in
            digits.compactMap { digit in
                guard let a = alsNode(from, digit: digit, on: board), let b = alsNode(to, digit: digit, on: board),
                      (a.atoms + b.atoms).allSatisfy(marked.contains),
                      a.atoms.allSatisfy({ x in b.atoms.allSatisfy { y in
                          x != y && units.contains { $0.contains(x / 10) && $0.contains(y / 10) }
                      } }) else { return nil }
                if kind == "ALS_XY_CHAIN", !chains.contains(where: { chain in
                    guard chain.count == 2, chain.allSatisfy({ $0 > 0 }) else { return false }
                    let x = Int(chain[0] >> 5 & 127) * 10 + Int(chain[0] & 15)
                    let y = Int(chain[1] >> 5 & 127) * 10 + Int(chain[1] & 15)
                    return (a.atoms.contains(x) && b.atoms.contains(y)) || (a.atoms.contains(y) && b.atoms.contains(x))
                }) { return nil }
                return .init(from: from, to: to, digits: [digit])
            }
        }
    }

    func alsStages(on board: NativeBoardSnapshot) -> [NativeHintStage]? {
        guard NativeFineHints.als.contains(kind), !alsCells.isEmpty else { return nil }
        var seen = Set<Int>(), stages = [NativeHintStage]()
        func group(_ index: Int) -> NativeHintStage {
            let digits = alsDigits[index].map(String.init).joined(separator: "、")
            let outline = BoardAnswerDiagram.ALSGroup(index: index, cells: alsCells[index])
            let refs = outline.cells.map { cell in
                let reference = NativeHintReference.cell(cell)
                let mask = board.candidates[cell]
                let members = (1...9).filter { mask & NativeBoardSnapshot.bit(UInt8($0)) != 0 }
                let marks = Dictionary(uniqueKeysWithValues: members.map { (cell * 10 + $0, BoardAnswerDiagram.Role.als(index)) })
                return NativeHintReference(label: reference.label, cells: reference.cells, digits: mask,
                    diagram: BoardAnswerDiagram(illustrating: marks, alsGroups: [outline]))
            }
            return .init(title: "几乎锁定集 \(index + 1)",
                         text: "\(refs.map(\.label).joined(separator: "、")) 的候选合起来是 \(digits)。",
                         references: refs)
        }
        func show(_ index: Int) {
            if seen.insert(index).inserted { stages.append(group(index)) }
        }
        show(0)
        var restrictions = alsRestrictions(on: board)
        while !restrictions.isEmpty {
            let index = restrictions.firstIndex { seen.contains($0.from) || seen.contains($0.to) } ?? 0
            let link = restrictions.remove(at: index)
            let reversed = seen.contains(link.to) && !seen.contains(link.from)
            let from = reversed ? link.to : link.from
            let to = reversed ? link.from : link.to
            show(from)
            for digit in link.digits {
                guard let a = alsNode(from, digit: digit, on: board),
                      let b = alsNode(to, digit: digit, on: board) else { continue }
                let edge = NativeProofRelation(from: a, to: b, strong: false)
                stages.append(.relations("受限公共候选", [edge],
                    introduction: "\(digit) 是集合 \(from + 1) 和集合 \(to + 1) 的 RCC，两组不能同时用它。\n"))
            }
            show(to)
        }
        for index in alsCells.indices { show(index) }
        return stages
    }

    func coloringStages(on board: NativeBoardSnapshot) -> [NativeHintStage]? {
        guard !colors.isEmpty, let digit = values.first, kind.contains("COLORS") else { return nil }
        let bit = NativeBoardSnapshot.bit(digit)
        var pending = [NativeProofRelation]()
        for house in (0..<27).map(NativeHintReference.house) {
            let cells = house.cells.filter { board.candidates[$0] & bit != 0 }
            guard cells.count == 2, let a = colors[cells[0]], let b = colors[cells[1]],
                  a / 2 == b / 2, a != b else { continue }
            let edge = NativeProofRelation(from: NativeProofNode([cells[0] * 10 + Int(digit)], role: .coloring(a)),
                                           to: NativeProofNode([cells[1] * 10 + Int(digit)], role: .coloring(b)), strong: true)
            if !pending.contains(edge) { pending.append(edge) }
        }
        guard !pending.isEmpty else { return nil }
        var seen = Set<Int>(), path = [NativeProofRelation](), stages = [NativeHintStage]()
        while !pending.isEmpty {
            let index = pending.firstIndex { seen.contains($0.from.anchor) || seen.contains($0.to.anchor) } ?? 0
            let edge = pending.remove(at: index)
            let a = colors[edge.from.anchor / 10]!, b = colors[edge.to.anchor / 10]!
            stages.append(.relations(path.isEmpty ? "共轭起点" : "扩展染色", [edge], context: path,
                                     introduction: "两个位置恰有一个为 \(digit)，分别标为第 \(a + 1) 色和第 \(b + 1) 色。\n"))
            path.append(edge)
            seen.formUnion([edge.from.anchor, edge.to.anchor])
        }
        return stages
    }
}
