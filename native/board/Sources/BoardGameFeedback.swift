// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

enum BoardFeedbackSource: Equatable {
    case play
    case technique(BoardFeedbackTechnique?)
    case reset
    case history(redo: Bool)
}

struct BoardFeedbackTechnique: Equatable {
    let technique: NativeHintTechnique
    let level: Int

    init?(step: NativeHintStep, config: NativeSolverConfig) {
        let key = step.technique.key
        guard !["GIVE_UP", "INCOMPLETE", "BRUTE_FORCE"].contains(key) else { return nil }
        let family = step.logical?.trainingKey ?? key
        let rules = config.rules
        guard let rule = rules.first(where: { $0.kind == family })
            ?? rules.first(where: { $0.kind == key })
            ?? rules.first(where: { NativeFineHints.types($0.kind).contains(key) }),
              (1...5).contains(rule.level) else { return nil }
        technique = step.technique
        level = rule.level
    }
}

/// A completed deletion on the same proof state, including deletions made one at a time.
struct BoardTechniqueDeletion {
    let technique: BoardFeedbackTechnique
    private let source: NativeBoardSnapshot
    private let result: [UInt16]

    init?(step: NativeHintStep, source: NativeBoardSnapshot, after: NativeBoardSnapshot, config: NativeSolverConfig) {
        guard source.values == after.values, source.candidates != after.candidates,
              let technique = BoardFeedbackTechnique(step: step, config: config) else { return nil }
        self.technique = technique
        self.source = source
        result = after.candidates
    }

    func matches(from before: NativeBoardSnapshot, to after: NativeBoardSnapshot) -> Bool {
        guard before.fixed == source.fixed, after.fixed == source.fixed,
              before.values == source.values, after.values == source.values,
              before.candidates != after.candidates, after.candidates == result else { return false }
        return result.indices.allSatisfy { cell in
            // The intermediate board may differ from the proof source only by
            // already-applied deletions from this same step.
            (before.candidates[cell] & ~source.candidates[cell]) == 0
                && (result[cell] & ~before.candidates[cell]) == 0
        }
    }
}

struct BoardComboFeedback: Equatable {
    enum Strength: Int { case quiet, accent, strong }

    let count: Int
    let technique: BoardFeedbackTechnique?
    var techniqueLevel: Int { technique?.level ?? 0 }
    let puzzleLevel: Int
    let completed: Bool

    var strength: Strength {
        if completed || techniqueLevel >= 4 || count >= (puzzleLevel >= 4 ? 3 : 5) { return .strong }
        if count >= 2 || techniqueLevel >= 2 { return .accent }
        return .quiet
    }
    var showsBadge: Bool { count >= 2 || technique != nil }
}

struct BoardCombo {
    private(set) var count = 0
    private var lastStep: TimeInterval?
    private var previousLevel = 0

    static func interval(for level: Int) -> TimeInterval {
        switch level {
        case 2: return 12
        case 3: return 18
        case 4: return 26
        case 5: return 38
        default: return 8
        }
    }

    mutating func record(from before: NativeBoardSnapshot, to after: NativeBoardSnapshot,
                         source: BoardFeedbackSource, solution: [UInt8]?, puzzleLevel: Int,
                         now: TimeInterval) -> BoardComboFeedback? {
        if case .history = source { reset(); return nil }
        guard source != .reset, before.fixed == after.fixed else { reset(); return nil }
        let changed = before.values.indices.filter { before.values[$0] != after.values[$0] }

        if changed.contains(where: { after.values[$0] == 0 }) || solution.map({ answer in
            changed.contains { after.values[$0] != answer[$0] } || after.values.indices.contains { cell in
                let bit = NativeBoardSnapshot.bit(answer[cell])
                return after.values[cell] == 0 && (before.candidates[cell] & ~after.candidates[cell] & bit) != 0
            }
        }) == true {
            reset()
            return nil
        }

        let technique: BoardFeedbackTechnique?
        switch source {
        case .technique(let rated):
            guard before.values != after.values || before.candidates != after.candidates else { return nil }
            technique = rated
        case .play:
            guard changed.count == 1, solution != nil || after.completeAndCorrect else { return nil }
            technique = nil
        case .reset, .history: return nil
        }

        let level = technique?.level ?? 0
        let interval = Self.interval(for: max(previousLevel, level))
        if let lastStep, now - lastStep > interval { count = 0 }
        count += 1
        lastStep = now
        previousLevel = level
        return BoardComboFeedback(count: count, technique: technique, puzzleLevel: puzzleLevel,
                                  completed: !after.values.contains(0) && (solution.map { after.values == $0 } ?? after.completeAndCorrect))
    }

    mutating func reset() {
        count = 0
        lastStep = nil
        previousLevel = 0
    }
}
