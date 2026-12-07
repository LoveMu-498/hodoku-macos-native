// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// View-local timing. Edits, undo and replay recording always see the final chain immediately.
struct BoardChainMotion {
    struct Edge: Hashable {
        let from, to: [Int]
        let strong: Bool
        let color: Int

        init(_ path: ChainToolPath, at index: Int) {
            let (source, target) = path.endpoints(index)
            from = source.atoms
            to = target.atoms
            strong = path.edges[index].strong
            color = path.edges[index].color
        }
    }

    struct Position: Equatable {
        let path, edge: Int
    }

    struct Change {
        let edge: Edge
        let position: Position
    }

    struct Delta {
        var added: [Change] = []
        var removed: [Change] = []
    }

    static func difference(from before: [ChainToolPath], to after: [ChainToolPath]) -> Delta {
        func changes(_ paths: [ChainToolPath]) -> [Change] {
            paths.enumerated().flatMap { pathIndex, path in
                path.edges.indices.map { index in
                    Change(edge: Edge(path, at: index), position: Position(path: pathIndex, edge: index))
                }
            }
        }
        func excess(_ source: [Change], over other: [Change]) -> [Change] {
            var counts = [Edge: Int]()
            for item in other { counts[item.edge, default: 0] += 1 }
            return source.filter { item in
                guard counts[item.edge, default: 0] > 0 else { return true }
                counts[item.edge, default: 0] -= 1
                return false
            }
        }
        let old = changes(before), new = changes(after)
        return Delta(added: excess(new, over: old), removed: excess(old, over: new))
    }

    struct Timing {
        let start: TimeInterval
        let duration: TimeInterval
        let initial: CGFloat
        let target: CGFloat

        static func reveal(at now: TimeInterval, after previous: TimeInterval?, review: Bool = false) -> Self {
            let rapid = previous.map { now - $0 < 0.28 } ?? false
            return Self(start: now, duration: review ? 0.31 : rapid ? 0.085 : 0.17, initial: 0, target: 1)
        }

        func reversed(at now: TimeInterval, visible shownFraction: CGFloat? = nil) -> Self {
            let visible = shownFraction ?? fraction(at: now)
            return Self(start: now, duration: 0.055 + 0.09 * visible, initial: visible, target: 0)
        }

        func fraction(at now: TimeInterval) -> CGFloat {
            let remaining = 1 - min(1, max(0, (now - start) / duration))
            return target + (initial - target) * remaining * remaining
        }

    }
}
