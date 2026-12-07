// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One question about an existing chain tail. The scratch page starts with only
/// that tail assumed false; unrelated marks in the selected palette are not premises.
struct HeldTailProof: Equatable {
    let original: BoardPage
    let tail: [Int]
    let target: Int
    let group: Int
    let page: BoardPage
    init?(original: BoardPage, target: Int, group: Int) {
        let chains = original.chains
        guard chains.hasPreviewTail, let active = chains.active,
              let tail = chains.paths[active].nodes.last?.atoms, !tail.contains(target),
              InkLinkBasis.present(target, on: original.board),
              tail.allSatisfy({ InkLinkBasis.present($0, on: original.board) }) else { return nil }
        self.original = original
        self.tail = tail
        self.target = target
        self.group = group
        var scratch = BoardPage(board: original.board)
        scratch.ink.strokes = tail.map {
            InkStroke(kind: .cross, group: group, width: 0.006, cell: $0 / 10, digit: $0 % 10, start: true)
        }
        guard scratch.hypothesisBoard(group: group) != nil else { return nil }
        page = scratch
    }

    func verifiedRecord(on page: BoardPage) -> InkLinkRecord? {
        guard let board = page.hypothesisBoard(group: group) else { return nil }
        let cell = target / 10, digit = UInt8(target % 10), bit = NativeBoardSnapshot.bit(digit)
        let forced = board.values[cell] == digit || (InkLinkBasis.present(target, on: board) &&
            (board.candidates[cell] == bit || (0..<27).contains { h in
                let members = NativeHintReference.house(h).cells
                return members.contains(cell) && !members.contains { board.values[$0] == digit } &&
                    members.filter { board.values[$0] == 0 && board.candidates[$0] & bit != 0 } == [cell]
            }))
        guard forced else { return nil }
        var ink = page.ink
        if !ink.strokes.contains(where: { HypothesisFact($0) == .init(atom: target, truth: true) }) {
            ink.strokes.append(InkStroke(kind: .circle, group: group, width: 0.006, cell: cell, digit: Int(digit)))
        }
        guard let basis = InkLinkBasis.collect(in: ink, on: original.board, from: tail).first(where: {
            $0.rule == .falseStarts && $0.target(from: tail) == [target]
        }) else { return nil }
        var record = InkLinkRecord(basis: basis, board: original.board, reusable: false)
        record.hypothesisProof = page.hypothesisBatches
        return record
    }
}
