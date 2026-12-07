// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

extension ChainToolState {
  var hasPreviewTail: Bool {
    guard let active else { return false }
    return !paths[active].closed && !paths[active].nodes.isEmpty
  }

  func previewTail(on board: NativeBoardSnapshot) -> ChainToolNode? {
    guard let active, !paths[active].closed, let tail = paths[active].nodes.last,
          tail.atoms.allSatisfy({ InkLinkBasis.present($0, on: board) }) else { return nil }
    return tail
  }

  /// 1 = weak, 2 = either strength or a selectable start, 3 = strong only.
  func previewRelations(
    board: NativeBoardSnapshot, boxes: BoxToolState = .init(), ink: InkToolState = .init(),
    recorded: [InkLinkRecord] = []
  ) -> [ChainToolNode: Int] {
    let sets = boxes.als(in: board)
    var markedALS: [[Int]: ChainToolALSOrigin] = [:]
    for als in sets {
      for digit in als.marks.sorted() {
        if let atoms = als.digits[digit], markedALS[atoms] == nil { markedALS[atoms] = ChainToolALSOrigin(als) }
      }
    }
    guard let index = active, let origin = previewTail(on: board) else {
      return Dictionary(uniqueKeysWithValues: markedALS.map { (ChainToolNode(atoms: $0.key, color: 0, als: $0.value), 2) })
    }
    let path = paths[index]
    let source = Set(origin.atoms)
    func present(_ atom: Int) -> Bool {
      board.values[atom / 10] == 0
        && board.candidates[atom / 10] & NativeBoardSnapshot.bit(UInt8(atom % 10)) != 0
    }
    var complete: [Set<Int>] = []
    var houses = Array(repeating: Set<Int>(), count: 243)
    var targets = Set<[Int]>()
    for cell in 0..<81 where board.values[cell] == 0 {
      let atoms = (1...9).map { cell * 10 + $0 }.filter(present)
      if !atoms.isEmpty { complete.append(Set(atoms)) }
      for a in atoms {
        targets.insert([a])
        for h in [cell / 9, 9 + cell % 9, 18 + cell / 27 * 3 + cell % 9 / 3] {
          houses[h * 9 + a % 10 - 1].insert(a)
        }
      }
    }
    complete.append(contentsOf: houses.filter { !$0.isEmpty })
    for p in paths { for n in p.nodes where n.atoms.count > 1 { targets.insert(n.atoms) } }
    targets.formUnion(markedALS.keys)
    var independentStrong = Set<[Int]>()
    var independentWeak = Set<[Int]>()
    var strongALSTargets: [[Int]: ChainToolALSOrigin] = [:]
    let frozen = origin.als?.resolve(on: board).map { [$0] } ?? []
    for als in frozen + sets where als.digits.values.contains(origin.atoms) {
      for atoms in als.digits.values where atoms != origin.atoms {
        independentStrong.insert(atoms)
        if strongALSTargets[atoms] == nil,
           origin.als != nil || markedALS[origin.atoms] != nil || markedALS[atoms] != nil {
          strongALSTargets[atoms] = ChainToolALSOrigin(als)
        }
      }
    }
    let inkLinks = InkLinkBasis.collect(in: ink, on: board, from: origin.atoms)
      + recorded.filter { !$0.needsReview(on: board) }.map(\.basis)
    for basis in inkLinks {
      guard let target = basis.target(from: origin.atoms) else { continue }
      if basis.strong { independentStrong.insert(target) }
      else { independentWeak.insert(target) }
    }
    targets.formUnion(independentStrong)
    targets.formUnion(independentWeak)
    let used = Set(path.nodes.flatMap(\.atoms))
    let remaining = complete.map { $0.subtracting(source) }
    var relations: [ChainToolNode: Int] = [:]
    for atoms in targets {
      let target = Set(atoms)
      let close = path.nodes.count >= 3 && path.nodes[0].atoms == atoms
      guard atoms.allSatisfy(present), close || used.isDisjoint(with: target) else { continue }
      let nativeWeak = source.allSatisfy { a in
        target.allSatisfy { b in
          let x = a / 10
          let y = b / 10
          return a != b
            && (x == y
              || a % 10 == b % 10
                && (x / 9 == y / 9 || x % 9 == y % 9 || x / 27 == y / 27 && x % 9 / 3 == y % 9 / 3))
        }
      }
      let weak = nativeWeak || independentWeak.contains(atoms)
      var strong = independentStrong.contains(atoms)
      if nativeWeak {
        if source.count == 1 && target.count == 1 {
          let x = origin.atoms[0] / 10
          let y = atoms[0] / 10
          let d = atoms[0] % 10
          if x == y {
            strong = strong || board.candidates[x].nonzeroBitCount == 2
          } else {
            let covered = target.union(source)
            for h in [x / 9, 9 + x % 9, 18 + x / 27 * 3 + x % 9 / 3]
            where houses[h * 9 + d - 1] == covered { strong = true }
          }
        } else {
          strong = strong || remaining.contains(where: { $0.isSubset(of: target) })
        }
      }
      if weak || strong {
        let als = (nextStrong ? strongALSTargets[atoms] : nil) ?? markedALS[atoms]
        relations[ChainToolNode(atoms: atoms, color: origin.color, als: als)] = strong ? (weak ? 2 : 3) : 1
      }
    }
    return relations
  }
  func selectablePreviewNodes(in relations: [ChainToolNode: Int], singlesOnly: Bool) -> [Int: [ChainToolNode]] {
    var byCandidate: [Int: [ChainToolNode]] = [:]
    let requested = nextStrong ? 3 : 1
    let ordered = relations.keys.sorted { $0.atoms.lexicographicallyPrecedes($1.atoms) }
    for node in ordered where relations[node] == 2 || relations[node] == requested {
      if singlesOnly && node.atoms.count > 1 { continue }
      for atom in node.atoms { byCandidate[atom, default: []].append(node) }
    }
    return byCandidate.mapValues { nodes in
      let groups = nodes.filter { $0.atoms.count > 1 }
      return groups.isEmpty ? nodes : groups
    }
  }

  func previewTargets(
    board: NativeBoardSnapshot, boxes: BoxToolState = .init(), ink: InkToolState = .init()
  ) -> [Int: Bool] {
    var result: [Int: Bool] = [:]
    for (node, r) in previewRelations(board: board, boxes: boxes, ink: ink) {
      let possible = r == 2 || r == (nextStrong ? 3 : 1)
      for a in node.atoms { result[a] = (result[a] ?? false) || possible }
    }
    return result
  }
}

struct ChainToolSession {
  enum PreviewRejection {
    case noTail, noRelation, wrongStrength(nextStrong: Bool), staleInk, stale

    var message: String {
      switch self {
      case .noTail: return "先选一个可续画的链尾。"
      case .noRelation: return "这个候选数与链尾没有可用的连接。"
      case .wrongStrength(true): return "这里只能接弱链。按空格切换。"
      case .wrongStrength(false): return "这里只能接强链。按空格切换。"
      case .staleInk: return "盘面已恢复填数或候选，请重新验证这条涂鸦关系。"
      case .stale: return "这组候选已无法连接。请重新选择。"
      }
    }
  }

  var endpoint: Int?
  private(set) var deleting = false
  private(set) var choices: [ChainToolNode] = []
  private var selectionGroup = 0
  private var selectionState: ChainToolState?
  private var selectionBoard: NativeBoardSnapshot?
  private var previewChoice = false
  private(set) var startingSegment = false
  private(set) var previewRejection: PreviewRejection?
  private(set) var inkReview: [InkLinkRecord] = []
  private(set) var reviewedTarget: ChainToolNode?
  private(set) var directInkRecord: InkLinkRecord?

  func isCurrentReview(_ record: InkLinkRecord, board: NativeBoardSnapshot, chains: ChainToolState) -> Bool {
    inkReview.contains(record) && selectionBoard == board && selectionState == chains
  }

  private mutating func appendOrReviewInkLink(
    _ target: ChainToolNode, group: Int, state: inout ChainToolState, board: NativeBoardSnapshot, boxes: BoxToolState,
    ink: InkToolState, recorded: [InkLinkRecord], reviewUnconfirmed: Bool
  ) -> Bool {
    guard let active = state.active, let tail = state.paths[active].nodes.last else { return false }
    func matches(_ basis: InkLinkBasis) -> Bool {
      basis.strong == state.nextStrong && basis.target(from: tail.atoms) == target.atoms
    }
    let saved = recorded.filter { matches($0.basis) }
    let confirmed = saved.first { !$0.needsReview(on: board) }
    let fresh = reviewUnconfirmed ? InkLinkBasis.collect(in: ink, on: board, from: tail.atoms).filter(matches) : []
    guard (tail.atoms + target.atoms).allSatisfy({ InkLinkBasis.present($0, on: board) }),
          confirmed != nil || (reviewUnconfirmed && (!fresh.isEmpty || !saved.isEmpty)) else { return false }
    let ordinary = state.previewRelations(board: board, boxes: boxes)
    if ordinary.contains(where: { $0.key.atoms == target.atoms && ($0.value == 2 || $0.value == (state.nextStrong ? 3 : 1)) }) {
      return false
    }
    if let current = confirmed {
      state.append(target, group: group, inkOrigin: .init(recordID: current.id, confirmedBoard: board))
      directInkRecord = current
      return true
    }
    inkReview = fresh.filter { basis in !saved.contains { $0.basis == basis && $0.board == board } }
      .map { InkLinkRecord(basis: $0, board: board, reusable: false, archive: InkLinkRecord.archivedStrokes(for: $0, in: ink)) } + saved
    guard !inkReview.isEmpty else { return false }
    choices = []
    previewChoice = false
    reviewedTarget = target
    selectionBoard = board
    selectionState = state
    return true
  }

  mutating func reset() { self = Self() }
  mutating func cancelPreviewChoice() {
    if previewChoice { reset() }
  }

  mutating func choose(
    _ n: ChainToolNode, board: NativeBoardSnapshot, state: inout ChainToolState,
    preview: Bool = false, boxes: BoxToolState = .init(), ink: InkToolState = .init(),
    recorded: [InkLinkRecord] = [], reviewInk: Bool = false
  ) {
    var rejection: PreviewRejection?
    defer {
      let linked = directInkRecord
      if inkReview.isEmpty { reset() }
      directInkRecord = linked
      previewRejection = rejection
    }
    directInkRecord = nil
    guard choices.contains(n), selectionState == state, selectionBoard == board else {
      if previewChoice { rejection = .stale }
      return
    }
    if previewChoice {
      guard preview, let relation = state.previewRelations(board: board, boxes: boxes, ink: ink, recorded: recorded)[n],
        relation == 2 || relation == (state.nextStrong ? 3 : 1)
      else {
        rejection = .stale
        return
      }
    }
    if startingSegment {
      var node = n
      node.color = selectionGroup
      state.startSegment(at: node)
    } else if !reviewInk || !appendOrReviewInkLink(n, group: selectionGroup, state: &state, board: board,
                                                 boxes: boxes, ink: ink, recorded: recorded, reviewUnconfirmed: previewChoice) {
      state.append(n, group: selectionGroup)
    }
  }
  mutating func click(
    _ p: BoardPress, twice: Bool, preciseEligible: Bool, palette: Int, deleteGroup: Int?,
    preview: Bool, board: NativeBoardSnapshot, state: inout ChainToolState,
    boxes: BoxToolState = .init(), ink: InkToolState = .init(),
    recorded: [InkLinkRecord] = [], reviewInk: Bool = false
  ) {
    let atom = p.cell.flatMap { c in p.digit.map { c * 10 + $0 } }
    let erase = p.erases
    previewRejection = nil
    if preview && p.button != .left { return }
    let startsNewSegment = preview ? state.previewTail(on: board) == nil : p.startsChainSegment
    if let first = endpoint, !startsNewSegment {
      let wasDeleting = deleting
      reset()
      // A new button cancels the armed endpoint.
      if let second = atom, wasDeleting == erase {
        state.precise(first, second, erase: erase, group: deleteGroup)
      }
      return
    }
    reset()
    if twice && p.modifiers.isEmpty {
      if preciseEligible, let a = atom {
        endpoint = a
        deleting = erase
      } else if erase {
        state.backtrack(deleteGroup: deleteGroup)
      } else {
        state.flipLatest()
      }
      return
    }
    if twice && atom != nil && !(p.modifiers.contains(.shift) && !erase) {
      endpoint = atom
      deleting = erase
      return
    }
    if erase {
      state.backtrack(deleteGroup: deleteGroup)
      return
    }
    guard let a = atom else {
      guard p.cell == nil, !startsNewSegment else { return }
      if p.modifiers.contains(.shift) { state.finish() } else { state.toggleNext() }
      return
    }
    let single = ChainToolNode(atoms: [a], color: palette)
    if preview {
      let relations = state.previewRelations(board: board, boxes: boxes, ink: ink, recorded: recorded)
      let singlesOnly = p.modifiers.contains(.command)
      let eligible = state.selectablePreviewNodes(in: relations, singlesOnly: singlesOnly)[a] ?? []
      if startsNewSegment, eligible.isEmpty, InkLinkBasis.present(a, on: board) {
        state.startSegment(at: single)
        return
      }
      guard let target = eligible.first else {
        let wrongStrength = relations.keys.contains { $0.atoms.contains(a) && (!singlesOnly || $0.atoms.count == 1) }
        if startsNewSegment { previewRejection = .noTail }
        else if wrongStrength { previewRejection = .wrongStrength(nextStrong: state.nextStrong) }
        else if let tail = state.active.flatMap({ state.paths[$0].nodes.last }),
                recorded.contains(where: {
                  guard let target = $0.basis.target(from: tail.atoms) else { return false }
                  return target.contains(a) && (!singlesOnly || target.count == 1) && $0.needsReview(on: board)
                }) { previewRejection = .staleInk }
        else { previewRejection = .noRelation }
        return
      }
      if eligible.count > 1 { choices = eligible }
      else {
        var node = target
        node.color = palette
        if startsNewSegment { state.startSegment(at: node) }
        else if !reviewInk || !appendOrReviewInkLink(node, group: palette, state: &state, board: board, boxes: boxes,
                                                    ink: ink, recorded: recorded, reviewUnconfirmed: true) {
          state.append(node, group: palette)
        }
      }
    } else if p.modifiers.contains(.shift) {
      if twice {
        state.finish()
        state.append(single, group: palette)
      } else {
        state.append(single, group: palette, expand: true)
      }
    } else {
      let groups = state.groups(at: a)
      if groups.count > 1 {
        choices = [single] + groups
      } else if startsNewSegment {
        state.startSegment(at: groups.first ?? single)
      } else {
        let target = groups.first ?? single
        if !reviewInk || !appendOrReviewInkLink(target, group: palette, state: &state, board: board,
                                               boxes: boxes, ink: ink, recorded: recorded, reviewUnconfirmed: false) {
          state.append(target, group: palette)
        }
      }
    }
    if !choices.isEmpty {
      selectionState = state
      selectionBoard = board
      selectionGroup = palette
      previewChoice = preview
      startingSegment = startsNewSegment
    }
  }
}
