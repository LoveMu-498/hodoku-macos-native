// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Reduces a declared disjunction using whole, recorded implications.
enum InkStartMerge {
    struct Input: Equatable {
        let board: NativeBoardSnapshot
        let ink: InkToolState
        let destination: Int
        var proof: NativeLogicalStep? = nil
    }

    struct Offer: Equatable, Identifiable {
        let source: Int
        let original: [Int]
        let result: [Int]
        let branches: [Int]
        let usesNativeProof: Bool
        var id: [Int] { result }
    }

    private struct Group {
        let kind: InkStroke.Kind
        let starts: Set<Int>
        let trueConclusions: Set<Int>
        let falseConclusions: Set<Int>
    }

    private struct Replacement: Hashable {
        let covered: Set<Int>
        let representatives: Set<Int>
    }

    private struct State: Hashable {
        let replacement: Replacement
        let branches: [Int]
        let usesNativeProof: Bool
    }

    static func offers(for input: Input, cancelled: () -> Bool = { false }) -> [Offer] {
        guard (0..<6).contains(input.destination) else { return [] }
        let active = Dictionary(grouping: input.ink.strokes, by: \.group)
        let groups = active.compactMapValues { group($0, on: input.board) }
        let native = input.proof.flatMap { NativeEvidence($0, on: input.board) }
        var offers: [Offer.ID: Offer] = [:]
        for sourceIndex in groups.keys.sorted() {
            if cancelled() { return [] }
            guard let source = groups[sourceIndex], source.kind == .circle, source.starts.count > 1 else { continue }
            let original = source.starts.sorted()
            let branches = groups.keys.sorted().compactMap { index -> (Int, [Replacement])? in
                guard index != sourceIndex, let record = groups[index] else { return nil }
                let choices = replacements(using: record, in: source.starts)
                return choices.isEmpty ? nil : (index, choices)
            }
            let empty = Replacement(covered: [], representatives: [])
            var starts = [State(replacement: empty, branches: [], usesNativeProof: false)]
            if let native {
                starts += native.replacements(in: source.starts).map {
                    State(replacement: $0, branches: [], usesNativeProof: true)
                }
            }

            var visited = Array(repeating: Set<State>(), count: branches.count + 1)
            func visit(_ index: Int, _ state: State) {
                guard !cancelled(), state.replacement.representatives.count < original.count,
                      visited[index].insert(state).inserted else { return }
                if index < branches.count {
                    let (group, choices) = branches[index]
                    visit(index + 1, state)
                    for choice in choices {
                        let combined = Replacement(covered: state.replacement.covered.union(choice.covered),
                            representatives: state.replacement.representatives.union(choice.representatives))
                        visit(index + 1, State(replacement: combined, branches: state.branches + [group],
                                               usesNativeProof: state.usesNativeProof))
                    }
                    return
                }
                // Java offers the conversion in a supporting branch's color.
                // A standalone native result can also refine the selected source.
                guard state.branches.contains(input.destination) ||
                    (state.usesNativeProof && state.branches.isEmpty && sourceIndex == input.destination) else { return }
                let result = source.starts.subtracting(state.replacement.covered)
                    .union(state.replacement.representatives).sorted()
                guard !result.isEmpty, result.count < original.count else { return }
                let offer = Offer(source: sourceIndex, original: original, result: result, branches: state.branches,
                                  usesNativeProof: state.usesNativeProof)
                if let previous = offers[offer.id], !prefer(offer, to: previous) { return }
                offers[offer.id] = offer
            }
            for state in starts { visit(0, state) }
        }
        return offers.values.sorted { a, b in
            if a.result.count != b.result.count { return a.result.count < b.result.count }
            return a.result.lexicographicallyPrecedes(b.result)
        }
    }

    static func adopted(_ offer: Offer, in ink: InkToolState, destination: Int, width: CGFloat, light: Bool?) -> InkToolState {
        let groups = Set(offer.branches + [offer.source, destination])
        var next = ink
        // Keep earlier sources if one of the active inputs was itself adopted.
        next.proofs[destination] = groups.sorted().flatMap { ink.proofs[$0] ?? [] }
            + ink.strokes.filter { groups.contains($0.group) }
        next.strokes.removeAll { $0.group == destination }
        next.strokes += offer.result.map {
            InkStroke(kind: .circle, group: destination, width: width, cell: $0 / 10, digit: $0 % 10,
                      start: true, ownsProof: true, light: light)
        }
        next.consumedGroups.insert(destination)
        InkReasoning.reconcile(&next)
        return next
    }

    static func label(_ atoms: [Int]) -> String {
        atoms.map { "\(NativeHintReference.cell($0 / 10).label)(\($0 % 10))" }.joined(separator: "、")
    }

    static func explanation(_ offer: Offer, for input: Input) -> String {
        let source = AnnotationPalette.names[offer.source]
        let destination = AnnotationPalette.names[input.destination]
        var lines = ["\(source)组的 \(label(offer.original)) 至少一个为真。"]
        for index in offer.branches {
            guard let record = group(input.ink.strokes.filter { $0.group == index }, on: input.board) else { continue }
            let polarity = record.kind == .circle ? "至少一个为真" : "全部为假"
            var statements = ["\(AnnotationPalette.names[index])组假设 \(label(record.starts.sorted())) \(polarity)"]
            if !record.trueConclusions.isEmpty {
                statements.append("推出 \(label(record.trueConclusions.sorted())) 为真")
            }
            if !record.falseConclusions.isEmpty {
                statements.append("推出 \(label(record.falseConclusions.sorted())) 为假")
            }
            lines.append(statements.joined(separator: "，") + "。")
        }
        lines.append("\(destination)组的新起点 \(label(offer.result)) 至少一个为真。")
        return lines.joined(separator: "\n")
    }

    private static func group(_ marks: [InkStroke], on board: NativeBoardSnapshot) -> Group? {
        var kind: InkStroke.Kind?
        var starts = Set<Int>(), truths = Set<Int>(), falses = Set<Int>()
        for mark in marks where !mark.witness {
            guard let cell = mark.cell, let digit = mark.digit,
                  (0..<81).contains(cell), (1...9).contains(digit),
                  board.values[cell] == 0, board.candidates[cell] & NativeBoardSnapshot.bit(UInt8(digit)) != 0,
                  mark.kind == .circle || mark.kind == .cross else {
                if mark.start { return nil }
                continue
            }
            let atom = cell * 10 + digit
            if mark.start {
                guard kind == nil || kind == mark.kind else { return nil }
                kind = mark.kind
                starts.insert(atom)
            } else if mark.kind == .circle {
                truths.insert(atom)
            } else {
                falses.insert(atom)
            }
        }
        guard let kind, !starts.isEmpty, truths.isDisjoint(with: falses),
              kind == .cross ? starts.isDisjoint(with: truths) : !starts.isSubset(of: falses) else { return nil }
        return Group(kind: kind, starts: starts, trueConclusions: truths, falseConclusions: falses)
    }

    private static func replacements(using branch: Group, in source: Set<Int>) -> [Replacement] {
        if branch.kind == .cross {
            let covered = source.intersection(branch.falseConclusions)
            return covered.isEmpty ? [] : [Replacement(covered: covered, representatives: branch.starts)]
        }
        guard branch.starts.isSubset(of: source) else { return [] }
        return branch.trueConclusions.sorted().map { Replacement(covered: branch.starts, representatives: [$0]) }
    }

    private static func prefer(_ a: Offer, to b: Offer) -> Bool {
        if a.usesNativeProof != b.usesNativeProof { return !a.usesNativeProof }
        if a.branches.count != b.branches.count { return a.branches.count < b.branches.count }
        return a.branches.lexicographicallyPrecedes(b.branches)
    }

    /// A live native hint provides its certified final result on this exact
    /// board. Branch entries inside nets and Kraken proofs can have additional
    /// premises. Only a positive forcing verity supplies an
    /// extra representative outside the source.
    private struct NativeEvidence {
        let fills: Set<Int>
        let deletes: Set<Int>
        let convergingStarts: Set<Int>

        init?(_ proof: NativeLogicalStep, on board: NativeBoardSnapshot) {
            guard let result = proof.applying(to: board) else { return nil }
            fills = Set((0..<81).compactMap { cell in
                result.values[cell] != board.values[cell] ? cell * 10 + Int(result.values[cell]) : nil
            })
            deletes = Set((0..<81).flatMap { cell in
                let removed = board.candidates[cell] & ~result.candidates[cell]
                return (1...9).compactMap { digit -> Int? in
                    removed & NativeBoardSnapshot.bit(UInt8(digit)) != 0 && result.values[cell] != UInt8(digit)
                        ? cell * 10 + digit : nil
                }
            })
            convergingStarts = proof.positiveConvergenceStarts(on: board)
        }

        func replacements(in source: Set<Int>) -> [Replacement] {
            var options = [Replacement]()
            let excluded = source.intersection(deletes)
            if !excluded.isEmpty {
                options.append(Replacement(covered: excluded, representatives: []))
            }
            for atom in source.intersection(fills).sorted() {
                options.append(Replacement(covered: source, representatives: [atom]))
            }
            if fills.count == 1, let target = fills.first {
                let covered = source.intersection(convergingStarts)
                if !covered.isEmpty {
                    options.append(Replacement(covered: covered.union(excluded), representatives: [target]))
                }
            }
            return options
        }
    }
}
