// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Combine

/// Scores the completed conclusions of the reference solution, in any playing order.
struct NativeBoardProgressScore {
    struct Basis: Equatable {
        let clues: [UInt8]
        let config: NativeSolverConfig

        init(board: NativeBoardSnapshot, config: NativeSolverConfig) {
            clues = zip(board.values, board.fixed).map { $1 ? $0 : 0 }
            self.config = config
        }
    }

    private struct Step {
        let placements: [NativeLogicalStep.Candidate]
        let removals: [NativeLogicalStep.Candidate]
        let points: Int
    }

    let basis: Basis
    private let solution: [UInt8]
    private let steps: [Step]
    let feedbackDeletions: [BoardTechniqueDeletion]

    static func prepare(_ basis: Basis, cancelled: () -> Bool) -> Self? {
        guard !cancelled(), let solution = NativePuzzleHSOL.validation(basis.clues, nil).1 else { return nil }
        var original = NativeBoardSnapshot.blank
        original.values = basis.clues
        original.fixed = basis.clues.map { $0 != 0 }
        for cell in original.values.indices where original.values[cell] == 0 {
            original.candidates[cell] = original.legalMask(at: cell)
        }
        let deadline = DispatchTime.now() + .seconds(3)
        guard let path = try? NativeLogicalEngine.rate(original, config: basis.config,
            cancelled: { cancelled() || .now() >= deadline }), path.solved, !cancelled() else { return nil }

        let order = basis.config.rules.enumerated().filter { $0.element.enabled }.sorted {
            if $0.element.index != $1.element.index { return $0.element.index < $1.element.index }
            return $0.offset < $1.offset
        }
        let points = Dictionary(order.map { ($0.element.kind, $0.element.score) },
                                uniquingKeysWith: { first, _ in first })
        var board = original
        var steps = [Step]()
        var feedbackDeletions = [BoardTechniqueDeletion]()
        for proof in path.steps {
            guard let next = proof.applying(to: board),
                  let score = points[proof.trainingKey] ?? points[proof.kind] else { return nil }
            let placements = next.values.indices.compactMap { cell -> NativeLogicalStep.Candidate? in
                guard board.values[cell] != next.values[cell] else { return nil }
                return .init(cell: cell, digit: next.values[cell])
            }
            steps.append(Step(placements: placements, removals: proof.deletes, points: score))
            if !proof.deletes.isEmpty,
               let deletion = BoardTechniqueDeletion(step: proof.hint(), source: board, after: next, config: basis.config) {
                feedbackDeletions.append(deletion)
            }
            board = next
        }
        // Only present an earned score when the proof accounts for the solver's full rating.
        guard board.values == solution, steps.reduce(0, { $0 + $1.points }) == path.score else { return nil }
        return Self(basis: basis, solution: solution, steps: steps, feedbackDeletions: feedbackDeletions)
    }

    func score(on board: NativeBoardSnapshot) -> Int {
        var mistakes = NativeBoardSnapshot.blank
        for cell in board.values.indices where board.values[cell] != solution[cell] {
            mistakes.values[cell] = board.values[cell]
        }
        let hasMistake = mistakes.values.contains { $0 != 0 }
        return steps.reduce(0) { total, step in
            guard step.placements.allSatisfy({ board.values[$0.cell] == $0.digit }) else { return total }
            let removed = step.removals.allSatisfy { entry in
                let value = board.values[entry.cell]
                if value != 0 { return value == solution[entry.cell] }
                let bit = NativeBoardSnapshot.bit(entry.digit)
                guard board.candidates[entry.cell] & bit == 0 else { return false }
                // An incorrect peer placement can automatically clear this candidate.
                return !hasMistake || mistakes.legalMask(at: entry.cell) & bit != 0
            }
            return removed ? total + step.points : total
        }
    }
}

final class BoardProgressScoreJob: ObservableObject {
    @Published private(set) var result: NativeBoardProgressScore?
    private var basis: NativeBoardProgressScore.Basis?
    private var work: BlockOperation?
    private var lastScore: (board: NativeBoardSnapshot, value: Int)?
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()

    func score(on board: NativeBoardSnapshot, matching basis: NativeBoardProgressScore.Basis?) -> Int? {
        guard let result, result.basis == basis else { return nil }
        if let lastScore, lastScore.board == board { return lastScore.value }
        let score = result.score(on: board)
        lastScore = (board, score)
        return score
    }

    func load(_ basis: NativeBoardProgressScore.Basis?) {
        guard self.basis != basis else { return }
        cancel()
        self.basis = basis
        result = nil
        guard let basis else { return }
        let task = BlockOperation()
        work = task
        task.addExecutionBlock { [weak self, weak task] in
            guard let task, !task.isCancelled else { return }
            let result = NativeBoardProgressScore.prepare(basis) { task.isCancelled }
            DispatchQueue.main.async { [weak self, weak task] in
                guard let self, let task, self.work === task else { return }
                self.result = result
                self.work = nil
            }
        }
        queue.addOperation(task)
    }

    func cancel() {
        work?.cancel()
        work = nil
        basis = nil
        lastScore = nil
    }

    deinit { work?.cancel() }
}
