// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

struct BoxStartExtraction: Equatable {
    let label: String
    let atoms: Set<Int>
    var kind: InkStroke.Kind = .circle

    /// Marking a base digit identifies its surviving positions at the four corners.
    /// The explicit marks remain the only input to verification and transfer.
    static func rectangleBaseAtoms(cells: Set<Int>, marks: Set<Int>, board: NativeBoardSnapshot) -> Set<Int> {
        guard cells.count == 4, !marks.isEmpty, marks.allSatisfy({ cells.contains($0 / 10) }),
              cells.allSatisfy({ !board.fixed[$0] }), alternatingSides(cells) != nil else { return [] }
        let digits = Set(marks.map { $0 % 10 })
        guard digits.count <= 2 else { return [] }
        var atoms = Set<Int>()
        for cell in cells {
            for digit in digits where Int(board.values[cell]) == digit ||
                board.candidates[cell] & NativeBoardSnapshot.bit(UInt8(digit)) != 0 {
                atoms.insert(cell * 10 + digit)
            }
        }
        return atoms
    }

    static func choices(cells: Set<Int>, marks: Set<Int>, board: NativeBoardSnapshot,
                        solution: [UInt8]?) -> [Self] {
        guard InkUniqueness.supportsPosition(board, uniqueSolution: solution) else { return [] }
        if marks.isEmpty {
            guard cells.count > 4, let first = cells.min(),
                  cells.allSatisfy({ board.values[$0] == 0 }), alternatingSides(cells) != nil else { return [] }
            let common = cells.reduce(UInt16(511)) { $0 & board.candidates[$1] }
            let digits = (1...9).filter { common & NativeBoardSnapshot.bit(UInt8($0)) != 0 }
            var offers = [Self]()
            for (index, a) in digits.enumerated() {
                for b in digits.dropFirst(index + 1) {
                    let base: Set<Int> = [first * 10 + a, first * 10 + b]
                    for candidate in choices(cells: cells, marks: base, board: board, solution: solution) {
                        let offer = Self(label: "唯一环（" + String(a) + "、" + String(b) + "）", atoms: candidate.atoms)
                        if let same = offers.firstIndex(where: { $0.atoms == offer.atoms }) {
                            offers[same] = Self(label: offers[same].label + "、" + offer.label, atoms: offer.atoms)
                        } else { offers.append(offer) }
                    }
                }
            }
            return offers
        }
        if cells.count < 4 || cells.contains(where: { board.fixed[$0] }) {
            return bug(marks, board, solution)
        }
        let digits = Set(marks.map { $0 % 10 })
        guard digits.count == 2, marks.allSatisfy({ cells.contains($0 / 10) }),
              let sides = alternatingSides(cells) else { return bug(marks, board, solution) }
        let pair = digits.sorted()
        let base = NativeBoardSnapshot.bit(UInt8(pair[0])) | NativeBoardSnapshot.bit(UInt8(pair[1]))
        let placed = cells.filter { board.values[$0] != 0 }
        let assignments = [false, true].filter { flip in
            placed.allSatisfy { Int(board.values[$0]) == pair[(sides.contains($0) != flip) ? 1 : 0] }
        }
        guard !assignments.isEmpty, placed.isEmpty || cells.count == 4 else { return bug(marks, board, solution) }
        let empty = cells.subtracting(placed)
        if cells.count == 4, placed.count == 3, let last = empty.first, let flip = assignments.first {
            let forbidden = pair[(sides.contains(last) != flip) ? 1 : 0]
            if board.candidates[last] & NativeBoardSnapshot.bit(UInt8(forbidden)) != 0 {
                return [.init(label: "可规避矩形", atoms: [last * 10 + forbidden], kind: .cross)]
            }
            return []
        }
        guard placed.isEmpty || placed.count == 2,
              empty.allSatisfy({ board.candidates[$0] & base != 0 }) else { return bug(marks, board, solution) }
        var results = [Self]()
        func add(_ label: String, _ atoms: Set<Int>) {
            guard !atoms.isEmpty else { return }
            if let i = results.firstIndex(where: { $0.atoms == atoms }) {
                results[i] = Self(label: results[i].label + "、" + label, atoms: atoms)
            } else { results.append(Self(label: label, atoms: atoms)) }
        }
        func atoms(in cells: Set<Int>, mask: UInt16) -> Set<Int> {
            var result = Set<Int>()
            for cell in cells where board.values[cell] == 0 {
                for d: UInt8 in 1...9 where board.candidates[cell] & mask & NativeBoardSnapshot.bit(d) != 0 {
                    result.insert(cell * 10 + Int(d))
                }
            }
            return result
        }
        add(cells.count == 4 ? "框内" : "环内", atoms(in: empty, mask: ~base))
        if cells.count == 4 && placed.isEmpty {
            for axis in 0...1 {
                let units = Set(cells.map { axis == 0 ? $0 / 9 : 9 + $0 % 9 })
                guard units.count == 2 else { continue }
                let outside = Set(units.flatMap { NativeHintReference.house($0).cells }).subtracting(cells)
                guard !outside.contains(where: { digits.contains(Int(board.values[$0])) }) else { continue }
                add(axis == 0 ? "框外（行）" : "框外（列）", atoms(in: outside, mask: base))
            }
        }
        return results.isEmpty ? bug(marks, board, solution) : results
    }

    private static func bug(_ marks: Set<Int>, _ board: NativeBoardSnapshot, _ solution: [UInt8]?) -> [Self] {
        InkUniqueness.verifiesBUG(marks, on: board, uniqueSolution: solution)
            ? [.init(label: "BUG+n", atoms: marks)] : []
    }

    /// In every touched house exactly two loop cells exchange their two digits.
    private static func alternatingSides(_ cells: Set<Int>) -> Set<Int>? {
        guard let first = cells.first else { return nil }
        var links = [Int: Set<Int>]()
        for h in 0..<27 {
            let pair = NativeHintReference.house(h).cells.filter(cells.contains)
            if pair.isEmpty { continue }
            guard pair.count == 2 else { return nil }
            links[pair[0], default: []].insert(pair[1])
            links[pair[1], default: []].insert(pair[0])
        }
        var side = [first: false], stack = [first]
        while let cell = stack.popLast() {
            let opposite = side[cell] == false
            for other in links[cell] ?? [] {
                if let known = side[other] {
                    if known != opposite { return nil }
                } else { side[other] = opposite; stack.append(other) }
            }
        }
        return side.count == cells.count ? Set(side.keys.filter { side[$0] == true }) : nil
    }
}
