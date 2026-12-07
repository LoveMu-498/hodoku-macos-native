// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

enum NativeHintMatchInput: Equatable {
    enum Kind: String { case boxes, chain, digits }

    case boxes(groups: [Set<Int>], active: Int, digit: UInt8?)
    case chain(NativeFineChain)
    case digits(Set<UInt8>)

    var kind: Kind {
        switch self {
        case .boxes: return .boxes
        case .chain: return .chain
        case .digits: return .digits
        }
    }

    var description: String {
        switch self {
        case .boxes: return "选框"
        case .chain: return "自由链"
        case .digits(let digits): return "数字 " + digits.sorted().map(String.init).joined(separator: "、")
        }
    }

    var source: NativeHintRequests.Source {
        switch self {
        case .boxes: return .tabBoxes
        case .chain: return .tabChain
        case .digits: return .tabDigits
        }
    }

    private var boxSearches: [(scope: NativeFineHints.Scope, groups: [Int])] {
        guard case let .boxes(groups, active, _) = self else { return [] }
        let group = groups[active]
        let all = Set(groups.joined())
        var searches: [(NativeFineHints.Scope, [Int])] = []
        if !group.isEmpty { searches.append((.boxes(group, active: true, allowPartial: false), [active])) }
        if group != all {
            searches.append((.boxes(all, active: false, allowPartial: false, groups: groups),
                             groups.indices.filter { !groups[$0].isEmpty }))
        }
        return searches
    }

    func annotations(for step: NativeHintStep, in page: BoardPage) -> NativeHintAnnotations? {
        switch self {
        case .boxes:
            let first = boxSearches.first { search in
                if let proof = step.logical {
                    return NativeFineHints.match(proof, search.scope, page.board) > 0
                }
                // The compact single and locked-candidate steps retain their
                // exact premise cells but omit the full logical payload.
                guard NativeHintTechnique.prefix.contains(step.technique),
                      case .boxes(let cells, _, _, _) = search.scope else { return false }
                return cells == Set(step.premises)
            }
            guard let first else { return nil }
            return boxAnnotations(for: first.groups, in: page.boxes)
        case .chain: return .chain
        case .digits: return nil
        }
    }

    func chainAnchor(for step: NativeHintStep) -> Set<Int> {
        guard case .chain(let path) = self, let proof = step.logical else { return [] }
        return path.matchedEdges(in: proof, allowingSegment: true) ?? []
    }

    func boxAnnotations(for sources: [Int], in boxes: BoxToolState) -> NativeHintAnnotations {
        .boxes(boxes.groups.enumerated().map { sources.contains($0.offset) ? $0.element : [] })
    }

    func steps(on board: NativeBoardSnapshot, config: NativeSolverConfig, firstOnly: Bool,
               preparingSingles: Bool = false, allowingChainSegment: Bool = false,
               cancelled: () -> Bool) throws -> [NativeHintStep] {
        let parts: [(NativeFineHints.Scope, UInt8?)]
        switch self {
        case let .boxes(_, _, digit): parts = boxSearches.map { ($0.scope, digit) }
        case .chain(let path): parts = [(.chain(path, allowingSegment: allowingChainSegment), nil)]
        case .digits(let digits): parts = [(.digits(digits), nil)]
        }
        var result = [NativeHintStep]()
        for (scope, digit) in parts {
            if cancelled() { return [] }
            if firstOnly {
                if let step = try NativeFineHints.lookup(scope, board: board, config: config,
                                                        preferredDigit: digit, preparingSingles: preparingSingles,
                                                        cancelled: cancelled) { return [step] }
                // A miss in a bounded prefix says nothing about the rest of this
                // scope. A later scope must never take precedence over it.
                if preparingSingles { return [] }
            } else {
                for step in try NativeFineHints.matches(scope, board: board, config: config,
                                                       preferredDigit: digit, cancelled: cancelled) where !result.contains(step) {
                    result.append(step)
                }
            }
        }
        return cancelled() ? [] : result
    }
}
