// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import HodokuEngine

enum ChainToolStatus: String {
  case incomplete = "INCOMPLETE"
  case invalid = "INVALID"
  case noConclusion = "NO_CONCLUSION"
  case proven = "PROVEN"
  case assumed = "ASSUMED"
}

struct ChainToolAnalysis {
  var status: ChainToolStatus
  var step: NativeHintStep?
  var stages: [NativeHintStage] = []
  var invalidRelations: Set<ChainToolRelation> = []
  var message: String {
    switch status {
    case .incomplete: return "先连起两个候选节点"
    case .invalid: return "检查链的端点和强弱关系"
    case .noConclusion: return "这条链没有得出填数或删候选的结论"
    case .proven: return "链的结论已证实。"
    case .assumed: return "结论依赖尚未证实的关系。"
    }
  }
}

private final class ChainToolProofs {
  var paths: [(Int, [Int])] = []
}

private enum ChainToolALSEvidence {
  case strong(BoxALS)
  case restricted(BoxALS, BoxALS, Int)

  var title: String {
    switch self {
    case .strong: return "ALS 强关系"
    case .restricted: return "RCC 弱关系"
    }
  }

  var introduction: String {
    func name(_ als: BoxALS) -> String {
      let cells = als.cells.sorted().map { NativeHintReference.cell($0).label }.joined(separator: "、")
      return "\(UnicodeScalar(65 + als.group)!) 组（\(cells)）"
    }
    switch self {
    case .strong(let als):
      return "\(name(als))是 ALS。以下两个数字至少有一个在该组成立。\n"
    case .restricted(let a, let b, let digit):
      return "\(name(a))与 \(name(b))的 \(digit) 落点跨组两两互见，构成 RCC。\n"
    }
  }

  var isRestricted: Bool {
    if case .restricted = self { return true }
    return false
  }
}

extension ChainToolPath {
  func conditionalAnalysis(on board: NativeBoardSnapshot, boxes: BoxToolState = .init()) throws -> ChainToolAnalysis {
    guard let premise else { return try analyze(board: board, boxes: boxes) }
    let page = premise.page(on: board)
    guard let projected = page.hypothesisBoard(group: premise.group) else {
      return ChainToolAnalysis(status: .invalid)
    }
    var result = try analyze(board: projected, boxes: boxes)
    let steps = page.activeHypothesisBatches(group: premise.group).map(\.proofDescription)
    let references = premise.starters.compactMap(HypothesisFact.init).map {
      NativeHintReference.cell($0.atom / 10, digits: NativeBoardSnapshot.bit(UInt8($0.atom % 10)))
    }
    result.stages.insert(NativeHintStage(title: "本链条件", text: ([premise.label] + steps).joined(separator: "\n"),
                                        references: references), at: 0)
    return result
  }

  func analyze(board: NativeBoardSnapshot, boxes: BoxToolState = .init()) throws -> ChainToolAnalysis {
    let atoms = nodes.flatMap { $0.atoms.map(UInt16.init) }
    var offsets = [0]
    for node in nodes { offsets.append(offsets.last! + node.atoms.count) }
    let relations = edges.map { UInt8($0.strong ? 1 : 0) }
    let proofs = ChainToolProofs()
    let collected = Unmanaged.passUnretained(proofs).toOpaque()
    var out = HodokuChainResult()
    var batch = HodokuChainConclusions()
    var invalidEdges = Array(repeating: UInt8(0), count: edges.count)
    let status = hodoku_analyze_chain_v3(
      board.values, board.values.count, board.candidates, board.candidates.count,
      atoms, atoms.count, offsets, offsets.count, relations, relations.count, closed ? 1 : 0,
      { opaque, target, literals, count in
        guard let opaque = opaque, let literals = literals else { return }
        let state = Unmanaged<ChainToolProofs>.fromOpaque(opaque).takeUnretainedValue()
        state.paths.append((Int(target), Array(UnsafeBufferPointer(start: literals, count: count))))
      }, collected, &out, &batch, &invalidEdges)
    guard status == 0 else {
      throw status == 1 ? NativeHintError.contradiction : NativeHintError.engine
    }
    let names: [ChainToolStatus] = [.incomplete, .invalid, .noConclusion, .proven, .assumed]
    guard names.indices.contains(Int(out.status)) else { throw NativeHintError.engine }
    let kind = names[Int(out.status)]
    let tagged = nodes.contains { $0.als != nil }
    var result = ChainToolAnalysis(status: kind == .assumed && tagged ? .invalid : kind)
    for i in invalidEdges.indices where invalidEdges[i] == 1 {
      let (a, b) = endpoints(i)
      result.invalidRelations.insert(ChainToolRelation(a, b, strong: edges[i].strong))
    }
    guard result.status == .proven || result.status == .assumed else { return result }
    guard !proofs.paths.isEmpty else { throw NativeHintError.engine }
    let placements = out.placement_cell < 81
    let deletions = withUnsafeBytes(of: out.deletions) { Array($0.bindMemory(to: UInt16.self)) }
    var references: [NativeHintReference] = []
    for (target, _) in proofs.paths {
      references.append(
        .cell(
          target / 10, digits: NativeBoardSnapshot.bit(UInt8(target % 10)), removal: !placements))
    }
    let mask = references.reduce(UInt16(0)) { $0 | $1.digits }
    result.step = NativeHintStep(
      technique: .userChain, house: nil, digits: mask,
      premises: Set(nodes.flatMap { $0.atoms.map { $0 / 10 } }).sorted(),
      placementCell: placements ? Int(out.placement_cell) : nil,
      placementDigit: out.placement_digit, deletions: deletions)
    let batchConclusions = ChainConclusions(
      truths: withUnsafeBytes(of: batch.truths) { Array($0.bindMemory(to: UInt16.self)) },
      falses: withUnsafeBytes(of: batch.falses) { Array($0.bindMemory(to: UInt16.self)) })
    result.step?.authoredChain = .init(conclusions: batchConclusions, verifiedBoard: kind == .proven && premise == nil ? board : nil)
    let evidence = alsEvidence(board: board, boxes: boxes, invalid: result.invalidRelations)
    let proofHeading = kind == .assumed ? "结论依赖未证实的关系" : "链上推理"
    for (target, path) in proofs.paths {
      var previous: NativeProofRelation?
      for (a, b) in zip(path, path.dropFirst()) {
        let aNode = nodes.indices.contains(a / 2) ? nodes[a / 2] : ChainToolNode(atoms: [target], color: 0)
        let bNode = nodes.indices.contains(b / 2) ? nodes[b / 2] : ChainToolNode(atoms: [target], color: 0)
        let premise = a % 2 == 1, conclusion = b % 2 == 1
        let strong = !premise && conclusion
        let basis = a / 2 < nodes.count && b / 2 < nodes.count ? evidence[ChainToolRelation(aNode, bNode, strong: strong)] : nil
        let role: BoardAnswerDiagram.Role = basis?.isRestricted == true ? .restrictedCommon : .premise
        let relation = NativeProofRelation(from: NativeProofNode(aNode.atoms, role: role),
                                           to: NativeProofNode(bNode.atoms, role: role), strong: strong,
                                           premiseTruth: premise, resultTruth: conclusion)
        result.stages.append(.relations(basis?.title ?? proofHeading, [relation], context: previous.map { [$0] } ?? [],
                                        introduction: basis?.introduction ?? ""))
        previous = relation
      }
    }
    let entries = proofs.paths.map { target, _ in
      NativeHintReference.cell(target / 10).label + (placements ? " 填入 " : " 排除 ")
        + String(target % 10)
    }
    result.stages.append(
      NativeHintStage(
        title: kind == .assumed ? "条件结论" : "结论",
        text: (kind == .assumed ? "以下结论依赖未证实的链边，仅可预览或转录。\n" : "") + entries.joined(separator: "；") + "。",
        references: references))
    return result
  }

  private func alsEvidence(board: NativeBoardSnapshot, boxes: BoxToolState,
                           invalid: Set<ChainToolRelation>) -> [ChainToolRelation: ChainToolALSEvidence] {
    let live = boxes.als(in: board)
    let frozen = Set(nodes.compactMap(\.als)).sorted {
      $0.group != $1.group ? $0.group < $1.group : $0.cells.lexicographicallyPrecedes($1.cells)
    }.compactMap { $0.resolve(on: board) }
    guard !live.isEmpty || !frozen.isEmpty else { return [:] }
    var result: [ChainToolRelation: ChainToolALSEvidence] = [:]
    for (i, edge) in edges.enumerated() {
      let (a, b) = endpoints(i)
      let key = ChainToolRelation(a, b, strong: edge.strong)
      guard !invalid.contains(key), let x = a.atoms.first.map({ $0 % 10 }),
            let y = b.atoms.first.map({ $0 % 10 }) else { continue }
      if edge.strong && x != y {
        if let als = (frozen + live).first(where: { $0.digits[x] == a.atoms && $0.digits[y] == b.atoms }) {
          result[key] = .strong(als)
        }
      } else if !edge.strong && x == y {
        func matching(_ node: ChainToolNode) -> [BoxALS] {
          let source = node.als?.resolve(on: board).map { [$0] } ?? []
          return (source + live.filter { $0.marks.contains(x) }).filter { $0.digits[x] == node.atoms }
        }
        let right = matching(b)
        for first in matching(a) {
          if let second = right.first(where: { $0.cells != first.cells && first.restricts(x, with: $0) }) {
            result[key] = .restricted(first, second, x)
            break
          }
        }
      }
    }
    return result
  }
}
