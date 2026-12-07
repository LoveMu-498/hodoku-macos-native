// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

struct InkHistoryPatch: Equatable, Codable {
    struct Stroke: Equatable, Codable {
        let index: Int
        var value: InkStroke
    }
    struct Proof: Equatable, Codable {
        let group: Int
        let before: [InkStroke]?
        let after: [InkStroke]?
    }
    struct BranchChange: Equatable, Codable {
        let group: Int
        let before: Int?
        let after: Int?
    }
    var branchChanges: [BranchChange]?
    var removed: [Stroke]
    var added: [Stroke]
    let consumed: Set<Int>
    let unconsumed: Set<Int>
    let proofs: [Proof]

    init(_ before: InkToolState, _ after: InkToolState) {
        let a = before.strokes.filter { $0.hypothesisDerived != true }
        let b = after.strokes.filter { $0.hypothesisDerived != true }
        var removed: [Stroke] = [], added: [Stroke] = []
        for change in b.difference(from: a) {
            switch change {
            case .remove(let index, let value, _): removed.append(Stroke(index: index, value: value))
            case .insert(let index, let value, _): added.append(Stroke(index: index, value: value))
            }
        }
        let old = before.priorHypothesisSequences ?? [:]
        let new = after.priorHypothesisSequences ?? [:]
        let changes = Set(old.keys).union(new.keys).sorted().compactMap { group in
            old[group] == new[group] ? nil : BranchChange(group: group, before: old[group], after: new[group])
        }
        branchChanges = changes.isEmpty ? nil : changes
        self.removed = removed
        self.added = added
        consumed = after.consumedGroups.subtracting(before.consumedGroups)
        unconsumed = before.consumedGroups.subtracting(after.consumedGroups)
        proofs = Set(before.proofs.keys).union(after.proofs.keys).sorted().compactMap { group in
            before.proofs[group] == after.proofs[group] ? nil : Proof(group: group, before: before.proofs[group], after: after.proofs[group])
        }
    }

    func apply(to ink: inout InkToolState, forward: Bool) {
        var cutoffs = ink.priorHypothesisSequences ?? [:]
        for change in branchChanges ?? [] where cutoffs[change.group] == (forward ? change.before : change.after) {
            cutoffs[change.group] = forward ? change.after : change.before
        }
        ink.priorHypothesisSequences = cutoffs.isEmpty ? nil : cutoffs
        let remove = forward ? removed : added, insert = forward ? added : removed
        ink.strokes.removeAll { $0.hypothesisDerived == true }
        for stroke in remove.sorted(by: { $0.index > $1.index }) {
            func matches(_ value: InkStroke) -> Bool {
                var expected = stroke.value
                if expected.cell != nil { expected.width = value.width }
                return expected == value
            }
            if ink.strokes.indices.contains(stroke.index), matches(ink.strokes[stroke.index]) {
                ink.strokes.remove(at: stroke.index)
            } else if let i = ink.strokes.lastIndex(where: matches) { ink.strokes.remove(at: i) }
        }
        for stroke in insert.sorted(by: { $0.index < $1.index }) {
            ink.strokes.insert(stroke.value, at: min(stroke.index, ink.strokes.count))
        }
        ink.consumedGroups.formUnion(forward ? consumed : unconsumed)
        for group in forward ? unconsumed : consumed where !ink.strokes.contains(where: { $0.group == group && $0.cell != nil }) {
            ink.consumedGroups.remove(group)
        }
        for proof in proofs where ink.proofs[proof.group] == (forward ? proof.before : proof.after) {
            ink.proofs[proof.group] = forward ? proof.after : proof.before
        }
    }

    func validate() throws {
        guard (branchChanges ?? []).allSatisfy({ change in
            (0..<6).contains(change.group) && [change.before, change.after].compactMap { $0 }.allSatisfy((1..<Int.max).contains)
        }) else { throw BoardFileError.invalid }
        guard consumed.union(unconsumed).isSubset(of: Set(0..<6)), proofs.allSatisfy({ (0..<6).contains($0.group) }),
              (removed + added).allSatisfy({ $0.index >= 0 }) else { throw BoardFileError.invalid }
        try InkToolState(strokes: (removed + added).map(\.value) + proofs.flatMap { ($0.before ?? []) + ($0.after ?? []) }).validate()
    }
}

enum HypothesisEdit: Equatable, Codable {
    case ink(InkHistoryPatch)
    case batch(HypothesisBatch)
    case batches([HypothesisBatch])

    mutating func resizeCandidateMarks(to width: CGFloat) {
        switch self {
        case .batch(var batch):
            batch.width = width
            self = .batch(batch)
        case .batches(var batches):
            for index in batches.indices { batches[index].width = width }
            self = .batches(batches)
        case .ink(var patch):
            for i in patch.removed.indices where patch.removed[i].value.cell != nil { patch.removed[i].value.width = width }
            for i in patch.added.indices where patch.added[i].value.cell != nil { patch.added[i].value.width = width }
            self = .ink(patch)
        }
    }

    func validate() throws {
        switch self {
        case .ink(let patch): try patch.validate()
        case .batch(let batch): try batch.validate()
        case .batches(let batches):
            guard !batches.isEmpty, Set(batches.map(\.id)).count == batches.count,
                  batches.allSatisfy({ $0.group == batches[0].group && $0.starts == batches[0].starts && $0.board == batches[0].board }),
                  zip(batches, batches.dropFirst()).allSatisfy({ $0.sequence < $1.sequence }) else { throw BoardFileError.invalid }
            for batch in batches { try batch.validate() }
        }
    }
}

struct HypothesisHistory: Equatable, Codable {
    var undo: [Int: HypothesisEdit] = [:]
    var redo: [Int: HypothesisEdit] = [:]

    mutating func take(undoCount: Int, redoCount: Int, forward: Bool) -> HypothesisEdit? {
        if forward, let edit = redo.removeValue(forKey: redoCount - 1) {
            undo[undoCount] = edit
            return edit
        } else if !forward, let edit = undo.removeValue(forKey: undoCount - 1) {
            redo[redoCount] = edit
            return edit
        }
        return nil
    }

    mutating func resizeCandidateMarks(to width: CGFloat) {
        for i in undo.keys { undo[i]?.resizeCandidateMarks(to: width) }
        for i in redo.keys { redo[i]?.resizeCandidateMarks(to: width) }
    }

    func validate(undoCount: Int, redoCount: Int) throws {
        guard undo.keys.allSatisfy((0..<undoCount).contains), redo.keys.allSatisfy((0..<redoCount).contains) else { throw BoardFileError.invalid }
        for edit in Array(undo.values) + Array(redo.values) { try edit.validate() }
    }
}

extension AnnotationHistory {
    mutating func takeHypothesis(current: Value, forward: Bool) -> HypothesisEdit? {
        guard let edit = hypothesis?.take(undoCount: undo.count, redoCount: redo.count, forward: forward) else { return nil }
        if forward { redo.removeLast(); undo.append(current) }
        else { undo.removeLast(); redo.append(current) }
        return edit
    }
}

extension BoardProgress {
    var latestHypothesisSequence: Int {
        max(hypothesisSequence ?? 0, current.hypothesisBatches?.map(\.sequence).max() ?? 0,
            current.ink.priorHypothesisSequences?.values.max() ?? 0)
    }

    mutating func prepareIndependentInkHistory() {
        guard hypothesisSequence == nil else { return }
        hypothesisSequence = latestHypothesisSequence
        var history = inkHistory.hypothesis ?? HypothesisHistory()
        var after = current.ink
        for i in inkHistory.undo.indices.reversed() {
            history.undo[i] = .ink(.init(inkHistory.undo[i], after))
            after = inkHistory.undo[i]
        }
        var before = current.ink
        for i in inkHistory.redo.indices.reversed() {
            history.redo[i] = .ink(.init(before, inkHistory.redo[i]))
            before = inkHistory.redo[i]
        }
        inkHistory.hypothesis = history
    }

    mutating func recordHypothesis(_ edit: HypothesisEdit, origin: BoardTool) {
        switch origin {
        case .ink: inkHistory.record(current.ink, hypothesisEdit: edit)
        case .chain: chainHistory.record(current.chains, hypothesisEdit: edit)
        case .boxes: boxHistory.record(current.boxes, hypothesisEdit: edit)
        case .color:
            var history = colorHypothesisHistory ?? HypothesisHistory()
            history.redo.removeAll()
            history.undo[markUndo.count] = edit
            colorHypothesisHistory = history
            markUndo.append(current.marks)
            markRedo.removeAll()
        case .play: return
        }
        applyHypothesis(edit, forward: true)
    }

    mutating func restoreHypothesis(origin: BoardTool, forward: Bool) -> Bool {
        let edit: HypothesisEdit?
        switch origin {
        case .ink: edit = inkHistory.takeHypothesis(current: current.ink, forward: forward)
        case .chain: edit = chainHistory.takeHypothesis(current: current.chains, forward: forward)
        case .boxes: edit = boxHistory.takeHypothesis(current: current.boxes, forward: forward)
        case .color:
            edit = colorHypothesisHistory?.take(undoCount: markUndo.count, redoCount: markRedo.count, forward: forward)
            if edit != nil {
                if forward { markRedo.removeLast(); markUndo.append(current.marks) }
                else { markUndo.removeLast(); markRedo.append(current.marks) }
            }
        case .play: return false
        }
        guard let edit else { return false }
        applyHypothesis(edit, forward: forward)
        return true
    }

    mutating func applyHypothesis(_ edit: HypothesisEdit, forward: Bool) {
        switch edit {
        case .ink(let patch): patch.apply(to: &current.ink, forward: forward)
        case .batch(let batch): applyBatches([batch], forward: forward)
        case .batches(let batches): applyBatches(batches, forward: forward)
        }
        current.refreshHypothesisInk()
    }

    private mutating func applyBatches(_ edits: [HypothesisBatch], forward: Bool) {
        let ids = Set(edits.map(\.id))
        var batches = (current.hypothesisBatches ?? []).filter { !ids.contains($0.id) }
        if forward { batches.append(contentsOf: edits) }
        current.hypothesisBatches = batches.isEmpty ? nil : batches.sorted { $0.sequence < $1.sequence }
    }
}
