// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The exact painted nodes and relations used for exact chain matching.
struct NativeFineChain: Equatable {
  let nodes: [[Int]]
  let links: [Bool]
  let closed: Bool
  var cells: Set<Int> { Set(nodes.flatMap { $0.map { $0 / 10 } }) }

  init?(authored: ChainToolState, board: NativeBoardSnapshot) {
    guard let path = authored.assembled() else { return nil }
    nodes = path.nodes.map(\.atoms)
    links = path.edges.map(\.strong)
    closed = path.closed
    guard nodes.allSatisfy({ atoms in
      atoms.count <= 3 && Set(atoms.map { $0 % 10 }).count == 1
        && atoms.allSatisfy { atom in
          board.values[atom / 10] == 0
            && board.candidates[atom / 10] & NativeBoardSnapshot.bit(UInt8(atom % 10)) != 0
        }
    }) else { return nil }
    let complete = Self.ordinaryGroups(board)
    for index in links.indices where links[index] {
      let covered = Set(nodes[index] + nodes[(index + 1) % nodes.count])
      guard complete.contains(where: { $0.isSubset(of: covered) }) else { return nil }
    }
  }

  private static func ordinaryGroups(_ board: NativeBoardSnapshot) -> [Set<Int>] {
    var cells: [Set<Int>] = []
    var houses = Array(repeating: Set<Int>(), count: 243)
    var placed = Set<Int>()
    for cell in 0..<81 {
      let units = [cell / 9, 9 + cell % 9, 18 + cell / 27 * 3 + cell % 9 / 3]
      let value = Int(board.values[cell])
      if value != 0 {
        for h in units { placed.insert(h * 9 + value - 1) }
      } else {
        var atoms = Set<Int>()
        for d in 1...9 where board.candidates[cell] & NativeBoardSnapshot.bit(UInt8(d)) != 0 {
          let atom = cell * 10 + d
          atoms.insert(atom)
          for h in units { houses[h * 9 + d - 1].insert(atom) }
        }
        if !atoms.isEmpty { cells.append(atoms) }
      }
    }
    for i in houses.indices where !placed.contains(i) && !houses[i].isEmpty { cells.append(houses[i]) }
    return cells
  }

  func matches(_ step: NativeLogicalStep, allowingSegment: Bool = false) -> Bool {
    matchedEdges(in: step, allowingSegment: allowingSegment) != nil
  }

  /// Indices of the entire authored input in the native proof's edge order.
  func matchedEdges(in step: NativeLogicalStep, allowingSegment: Bool) -> Set<Int>? {
    guard step.chains.count == 1, let path = step.linearProof else { return nil }
    let count = path.nodes.count
    guard nodes.count <= count, !links.isEmpty, links.count <= path.edges.count,
          !closed || path.closed && nodes.count == count,
          allowingSegment || (nodes.count == count && closed == path.closed) else { return nil }
    for start in path.nodes.indices where path.nodes[start].atoms == nodes[0] {
      for direction in [1, -1] {
        let route = nodes.indices.map { start + direction * $0 }
        guard path.closed || route.allSatisfy(path.nodes.indices.contains) else { continue }
        func wrap(_ offset: Int) -> Int { (offset + count) % count }
        guard route.enumerated().allSatisfy({ nodes[$0.offset] == path.nodes[wrap($0.element)].atoms }) else { continue }
        let matching = links.indices.map { wrap(route[$0] + (direction < 0 ? -1 : 0)) }
        guard matching.allSatisfy(path.edges.indices.contains),
              matching.enumerated().allSatisfy({ links[$0.offset] == path.edges[$0.element].strong }) else { continue }
        return Set(matching)
      }
    }
    return nil
  }
}
