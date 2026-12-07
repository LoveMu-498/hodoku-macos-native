// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Frozen at application time so later edits to a premise cannot rewrite a replay.
struct ReplayBranchProof: Codable, Equatable {
    let conclusion: String
    let routes: [Route]

    struct Route: Codable, Equatable {
        let assumption: String
        let steps: [String]
    }

    static func capture(_ shared: [HypothesisFact: Set<Int>], page: BoardPage) -> [Self] {
        shared.keys.sorted(by: { $0.atom < $1.atom }).compactMap { fact in
            let routes = (shared[fact] ?? []).sorted().compactMap { route(group: $0, fact: fact, page: page) }
            return routes.count < 2 ? nil : Self(conclusion: fact.replayLabel, routes: routes)
        }
    }

    private static func route(group: Int, fact: HypothesisFact, page: BoardPage) -> Route? {
        let marks = page.ink.strokes.filter { $0.group == group && !$0.witness }
        let starts = Set(marks.filter(\.start).compactMap(HypothesisFact.init))
        guard let root = starts.first, starts.count == 1 else { return nil }
        var paths = [HypothesisFact: [String]]()
        for stroke in marks where !stroke.start && stroke.hypothesisDerived != true {
            if let manual = HypothesisFact(stroke) { paths[manual] = ["涂鸦标记 " + manual.replayLabel] }
        }
        let batches = page.activeHypothesisBatches(group: group)
            .sorted { $0.sequence < $1.sequence }
        var previousCount = -1
        while paths[fact] == nil && previousCount != paths.count {
            previousCount = paths.count
            for batch in batches {
                for support in batch.supports where support.premises.allSatisfy({ paths[$0] != nil }) {
                    var preceding = [String]()
                    for premise in support.premises.sorted(by: { $0.atom < $1.atom }) {
                        for step in paths[premise] ?? [] where !preceding.contains(step) { preceding.append(step) }
                    }
                    for result in support.conclusions where paths[result] == nil {
                        paths[result] = preceding + [batch.sourceDescription + " → " + result.replayLabel]
                    }
                }
            }
        }
        return Route(assumption: "\(UnicodeScalar(65 + group)!) 组，\(root.replayLabel)",
                     steps: paths[fact] ?? ["分支结论 " + fact.replayLabel])
    }
}

extension HypothesisFact {
    var replayLabel: String { InkStartMerge.label([atom]) + (truth ? " 为真" : " 为假") }
}

extension HypothesisBatch {
    var sourceDescription: String {
        [source.replayLabel, techniqueName].compactMap { $0 }.joined(separator: "，")
    }

    func proofFrame(in page: BoardPage, visual: NativeBoardAppearance, general: NativeGeneralOptions) -> BoardFrame? {
        guard page.board == board else { return nil }
        var before = page
        if let index = before.hypothesisBatches?.firstIndex(where: { $0.id == id }) {
            before.hypothesisBatches?.removeSubrange(index...)
        }
        before.refreshHypothesisInk()
        guard let input = inputBoard ?? before.hypothesisBoard(group: group) else { return nil }
        var picture = BoardPage(board: input)
        let tool: BoardTool
        switch source {
        case .boxes(let cells):
            picture.boxes.groups[group] = cells
            tool = .boxes
        case .boxSelection(let boxes):
            picture.boxes = boxes
            tool = .boxes
        case .chain(let path):
            picture.chains.paths = [path]
            tool = .chain
        }
        for fact in facts.sorted(by: { $0.atom < $1.atom }) {
            picture.ink.strokes.append(InkStroke(kind: fact.truth ? .circle : .cross, group: group, width: width,
                cell: fact.atom / 10, digit: fact.atom % 10, light: light))
        }
        return BoardFrame(page: picture, visual: visual, general: general, activeTool: tool, palette: group)
    }

    var proofDescription: String {
        let results = facts.sorted { ($0.atom, $0.truth ? 1 : 0) < ($1.atom, $1.truth ? 1 : 0) }
        return "假设 " + HypothesisFact.assumptionLabel(starts) + "\n" +
            sourceDescription + " → " + results.map(\.replayLabel).joined(separator: "、")
    }
}

extension HypothesisSource {
    var replayLabel: String {
        switch self {
        case .boxes(let cells):
            return "框选 " + cells.sorted().map { "R\($0 / 9 + 1)C\($0 % 9 + 1)" }.joined(separator: "、")
        case .boxSelection(let boxes):
            return boxes.groups.indices.compactMap { group in
                let cells = boxes.groups[group].sorted().map { NativeHintReference.cell($0).label }
                let candidates = boxes.candidateMarks[group].sorted().map { InkStartMerge.label([$0]) }
                let marks = boxes.alsMarks[group].sorted().map(String.init)
                var details = cells + candidates
                if !marks.isEmpty { details.append("ALS 标记 " + marks.joined(separator: "、")) }
                return details.isEmpty ? nil : "\(UnicodeScalar(65 + group)!) 组框选 " + details.joined(separator: "、")
            }.joined(separator: "；")
        case .chain(let path):
            guard let first = path.nodes.first else { return "自由链" }
            return path.edges.indices.reduce("自由链 " + InkStartMerge.label(first.atoms)) { text, i in
                text + (path.edges[i].strong ? " ＝ " : " － ") + InkStartMerge.label(path.endpoints(i).1.atoms)
            }
        }
    }
}
