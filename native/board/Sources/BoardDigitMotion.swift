import CoreGraphics
import Foundation

/// Presentation of one committed edit. The board already contains the final values and masks.
struct BoardDigitMotion {
    static let duration: TimeInterval = 0.12
    private static let removalDuration: TimeInterval = 0.09

    let before: NativeBoardSnapshot
    let after: NativeBoardSnapshot
    let start: TimeInterval
    private let changesValues: Bool
    private let explicitRemovals: [UInt16]

    init(before: NativeBoardSnapshot, after: NativeBoardSnapshot, explicitRemovals: [UInt16], start: TimeInterval) {
        self.before = before
        self.after = after
        self.explicitRemovals = explicitRemovals
        self.start = start
        changesValues = before.values != after.values
    }

    struct Disappearance: Equatable {
        let cell: Int
        let digit: Int
        let advancesBoard: Bool
    }

    func disappearingCandidates(in frame: BoardFrame) -> [Disappearance] {
        guard frame.reviewBoard == nil, frame.inkProjection == nil, before.fixed == after.fixed else { return [] }
        let filledCorrectly = after.values.indices.contains { cell in
            let digit = after.values[cell]
            return before.values[cell] == 0 && digit != 0
                && (frame.solution.map { $0[cell] == digit } ?? (after.legalMask(at: cell) & NativeBoardSnapshot.bit(digit) != 0))
        }
        let replacedValue = before.values.indices.contains { before.values[$0] != 0 && before.values[$0] != after.values[$0] }
        var origins: [Disappearance] = []
        for cell in before.values.indices {
            let removed = frame.displayedMask(at: cell, on: before) & ~frame.displayedMask(at: cell, on: after)
            for digit in 1...9 where removed & NativeBoardSnapshot.bit(UInt8(digit)) != 0 {
                if after.values[cell] == 0 && frame.showCandidates && frame.solution?[cell] == UInt8(digit) { continue }
                let bit = NativeBoardSnapshot.bit(UInt8(digit))
                let logicalRemoval = !changesValues && before.candidates[cell] & bit != 0 && after.candidates[cell] & bit == 0
                origins.append(.init(cell: cell, digit: digit,
                                     advancesBoard: !replacedValue && (filledCorrectly || logicalRemoval)))
            }
        }
        let selected = frame.selected ?? 40
        func distance(_ cell: Int) -> Int {
            abs(cell / 9 - selected / 9) + abs(cell % 9 - selected % 9)
        }
        return origins.sorted {
            let a = distance($0.cell), b = distance($1.cell)
            if a != b { return a < b }
            if $0.cell != $1.cell { return $0.cell < $1.cell }
            return $0.digit < $1.digit
        }
    }

    static func opacity(elapsed: TimeInterval) -> (added: CGFloat, removed: CGFloat) {
        let entering = CGFloat(min(1, max(0, elapsed / duration)))
        let exiting = CGFloat(1 - min(1, max(0, elapsed / removalDuration)))
        return (entering * entering, exiting * exiting)
    }

    func candidateChanges(at cell: Int, previous: UInt16, current: UInt16) -> (added: UInt16, removed: UInt16) {
        if changesValues, before.values[cell] == after.values[cell] {
            let explicit = explicitRemovals.indices.contains(cell) ? explicitRemovals[cell] : 0
            return (0, previous & ~current & explicit)
        }
        return (current & ~previous, previous & ~current)
    }
}
