// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreText
import Foundation

struct BoxAdditionFeedback {
  let cells: Set<Int>
  let group: Int
  let start: TimeInterval

  func opacity(at time: TimeInterval) -> CGFloat {
    let remaining = max(0, 1 - max(0, time - start) / 0.14)
    return 0.12 * CGFloat(remaining * remaining)
  }
}

struct BoxALS {
  let group: Int
  let cells: Set<Int>
  let marks: Set<Int>
  let digits: [Int: [Int]]

  init?(group: Int, cells members: Set<Int>, marks: Set<Int> = [], board: NativeBoardSnapshot) {
    let cells = members.filter { board.values[$0] == 0 }
    guard let first = cells.first,
          cells.allSatisfy({ board.candidates[$0] != 0 }),
          cells.allSatisfy({ $0 / 9 == first / 9 }) || cells.allSatisfy({ $0 % 9 == first % 9 })
            || cells.allSatisfy({ $0 / 27 == first / 27 && ($0 % 9) / 3 == (first % 9) / 3 })
    else { return nil }
    var digits: [Int: [Int]] = [:]
    for cell in cells.sorted() {
      for digit in 1...9 where board.candidates[cell] & NativeBoardSnapshot.bit(UInt8(digit)) != 0 {
        digits[digit, default: []].append(cell * 10 + digit)
      }
    }
    guard digits.count == cells.count + 1 else { return nil }
    self.group = group
    self.cells = cells
    self.marks = marks.intersection(digits.keys)
    self.digits = digits
  }

  func sees(_ cell: Int, digit: Int) -> Bool {
    guard let source = digits[digit] else { return false }
    return source.allSatisfy { atom in
      let other = atom / 10
      return cell != other && (cell / 9 == other / 9 || cell % 9 == other % 9
        || cell / 27 == other / 27 && (cell % 9) / 3 == (other % 9) / 3)
    }
  }

  func restricts(_ digit: Int, with other: BoxALS) -> Bool {
    other.digits[digit]?.allSatisfy { sees($0 / 10, digit: digit) } == true
  }

  static func confirmedMarks(in groups: [Self]) -> [Int: Set<Int>] {
    let marked = groups.filter { !$0.marks.isEmpty }
    var confirmed: [Int: Set<Int>] = [:]
    for (index, lhs) in marked.enumerated() {
      for rhs in marked.dropFirst(index + 1) {
        for digit in lhs.marks.intersection(rhs.marks) where lhs.restricts(digit, with: rhs) {
          confirmed[lhs.group, default: []].insert(digit)
          confirmed[rhs.group, default: []].insert(digit)
        }
      }
    }
    return confirmed
  }
}

struct BoxALSPreview {
  struct Ring: Equatable {
    var linkedGroups: Set<Int> = []
    var partialGroups: Set<Int> = []
  }
  private(set) var rings: [Int: Ring] = [:]

  init?(boxes: BoxToolState, groups: [BoxALS], activeGroup: Int, board: NativeBoardSnapshot) {
    let sources = groups.filter { !$0.marks.isEmpty }
    guard !sources.isEmpty else { return nil }
    for source in sources {
      let targets = source.group == activeGroup ? boxes.groups.indices.filter { $0 != activeGroup } : [activeGroup]
      for digit in source.marks {
        let bit = NativeBoardSnapshot.bit(UInt8(digit))
        for target in targets {
          if let group = groups.first(where: { $0.group == target }), source.restricts(digit, with: group) {
            for atom in (source.digits[digit] ?? []) + (group.digits[digit] ?? []) {
              rings[atom, default: Ring()].linkedGroups.formUnion([source.group, target])
            }
          } else {
            for cell in boxes.groups[target] where board.values[cell] == 0 && board.candidates[cell] & bit != 0
              && source.sees(cell, digit: digit) {
              rings[cell * 10 + digit, default: Ring()].partialGroups.insert(target)
            }
          }
        }
      }
    }
  }
}

struct BoxToolState: Codable, Equatable {
  private enum CodingKeys: String, CodingKey { case groups, alsMarks, candidateMarks }
  var groups = Array(repeating: Set<Int>(), count: 6)
  private(set) var alsMarks = Array(repeating: Set<Int>(), count: 6)
  private(set) var candidateMarks = Array(repeating: Set<Int>(), count: 6)
  var alsMarkMasks: [UInt16] {
    alsMarks.map { $0.reduce(UInt16(0)) { $0 | NativeBoardSnapshot.bit(UInt8($1)) } }
  }
  var footprint: Set<Int> { groups.reduce(into: []) { $0.formUnion($1) } }

  init() {}

  init(from decoder: Decoder) throws {
    let data = try decoder.container(keyedBy: CodingKeys.self)
    groups = try data.decode([Set<Int>].self, forKey: .groups)
    alsMarks = try data.decodeIfPresent([[Int]].self, forKey: .alsMarks)?.map(Set.init) ?? alsMarks
    candidateMarks = try data.decodeIfPresent([[Int]].self, forKey: .candidateMarks)?.map(Set.init) ?? candidateMarks
    try validate()
  }

  func encode(to encoder: Encoder) throws {
    var data = encoder.container(keyedBy: CodingKeys.self)
    try data.encode(groups, forKey: .groups)
    if candidateMarks.contains(where: { !$0.isEmpty }) {
      try data.encode(candidateMarks.map { $0.sorted() }, forKey: .candidateMarks)
    }
    if alsMarks.contains(where: { !$0.isEmpty }) {
      try data.encode(alsMarks.map { $0.sorted() }, forKey: .alsMarks)
    }
  }

  func validate() throws {
    guard groups.count == 6, groups.allSatisfy({ $0.allSatisfy((0..<81).contains) }),
          candidateMarks.count == groups.count, candidateMarks.allSatisfy({ marks in marks.allSatisfy {
            (0..<81).contains($0 / 10) && (1...9).contains($0 % 10)
          } }),
          alsMarks.count == groups.count, alsMarks.allSatisfy({ $0.allSatisfy((1...9).contains) }) else {
      throw BoardFileError.invalid
    }
  }

  func als(in board: NativeBoardSnapshot) -> [BoxALS] {
    groups.enumerated().compactMap { group, members in
      BoxALS(group: group, cells: members, marks: alsMarks[group], board: board)
    }
  }

  mutating func editCandidate(cell: Int, digit: Int, group: Int, erase: Bool, board: NativeBoardSnapshot) {
    guard groups.indices.contains(group), (0..<81).contains(cell), (1...9).contains(digit),
          (board.values[cell] == 0 && board.candidates[cell] & NativeBoardSnapshot.bit(UInt8(digit)) != 0) ||
            (!board.fixed[cell] && Int(board.values[cell]) == digit) else { return }
    let atom = cell * 10 + digit
    if erase || candidateMarks[group].contains(atom) { candidateMarks[group].remove(atom) }
    else { candidateMarks[group].insert(atom) }

    guard let als = BoxALS(group: group, cells: groups[group], board: board),
          let occurrences = als.digits[digit], occurrences.contains(atom) else { return }
    if candidateMarks[group].isDisjoint(with: occurrences) { alsMarks[group].remove(digit) }
    else { alsMarks[group].insert(digit) }
  }

  mutating func pruneALS(on board: NativeBoardSnapshot) {
    for group in candidateMarks.indices where !candidateMarks[group].isEmpty {
      candidateMarks[group] = candidateMarks[group].filter { atom in
        let cell = atom / 10, digit = UInt8(atom % 10)
        return board.candidates[cell] & NativeBoardSnapshot.bit(digit) != 0 || (!board.fixed[cell] && board.values[cell] == digit)
      }
    }
    guard alsMarks.contains(where: { !$0.isEmpty }) else { return }
    let valid = als(in: board)
    for group in alsMarks.indices { alsMarks[group] = valid.first { $0.group == group }?.marks ?? [] }
  }

  func alsMarkGroup(at cell: Int, activeGroup: Int) -> Int? {
    if groups[activeGroup].contains(cell) { return activeGroup }
    let hits = groups.indices.filter { groups[$0].contains(cell) }
    return hits.count == 1 ? hits.first : nil
  }

  mutating func eraseCandidateMarks(in bounds: CGRect, group: Int, board: NativeBoardSnapshot, geometry: BoardGeometry) {
    guard groups.indices.contains(group) else { return }
    func hit(_ atom: Int) -> Bool {
      let cell = atom / 10
      let slot = geometry.rect(cell, digit: board.values[cell] == 0 ? atom % 10 : 0)
      return (bounds.minX...bounds.maxX).contains(slot.midX) && (bounds.minY...bounds.maxY).contains(slot.midY)
    }
    let als = BoxALS(group: group, cells: groups[group], marks: alsMarks[group], board: board)
    let erasedDigits = als.map { group in
      group.marks.filter { group.digits[$0]?.contains(where: hit) == true }
    } ?? []
    alsMarks[group].subtract(erasedDigits)
    candidateMarks[group] = candidateMarks[group].filter { !erasedDigits.contains($0 % 10) && !hit($0) }
  }

  mutating func clearALS(group: Int) {
    alsMarks[group].removeAll()
  }

  func statistics(group: Int, board: NativeBoardSnapshot) -> (cells: Int, digits: Int) {
    guard groups.indices.contains(group) else { return (0, 0) }
    let empty = groups[group].filter { board.values[$0] == 0 }
    let mask = empty.reduce(UInt16(0)) { $0 | board.candidates[$1] }
    return (empty.count, mask.nonzeroBitCount)
  }

  static func selected(start: CGPoint, end: CGPoint, dragged: Bool, geometry g: BoardGeometry)
    -> Set<Int>
  {
    guard g.unit > 0 else { return [] }
    // Java assigns an exact interior grid line to the preceding cell.
    // The two internal palace lines and the leading border have no point target.
    func index(_ value: CGFloat, origin: CGFloat) -> Int? {
      if g.gap > 0 {
        return (0..<9).first { i in
          let left = origin + CGFloat(i) * g.unit + CGFloat(i / 3) * g.gap
          return value > left && value <= left + g.unit
        }
      }
      let q = (value - origin) / g.unit
      guard q > 0, q <= 9, q != 3, q != 6 else { return nil }
      return Int(ceil(q)) - 1
    }
    if !dragged && hypot(start.x - end.x, start.y - end.y) < 4 {
      guard let col = index(end.x, origin: g.grid.minX), let row = index(end.y, origin: g.grid.minY)
      else { return [] }
      return [row * 9 + col]
    }
    func covered(_ a: CGFloat, _ b: CGFloat, _ origin: CGFloat) -> [Int] {
      if a == b { return index(b, origin: origin).map { [$0] } ?? [] }
      let low = min(a, b)
      let high = max(a, b)
      let hits = (0..<9).filter { i in
        let left = origin + CGFloat(i) * g.unit + CGFloat(i / 3) * g.gap
        return high > left && low < left + g.unit
      }
      if hits.count <= 1 { return hits }
      return hits.filter { (low...high).contains(origin + (CGFloat($0) + 0.5) * g.unit + CGFloat($0 / 3) * g.gap) }
    }
    let rows = covered(start.y, end.y, g.grid.minY)
    let cols = covered(start.x, end.x, g.grid.minX)
    return Set(rows.flatMap { row in cols.map { row * 9 + $0 } })
  }

  mutating func edit(
    start: CGPoint, end: CGPoint, dragged: Bool, erase: Bool, group: Int, deleteGroup: Int?,
    geometry: BoardGeometry
  ) {
    guard groups.indices.contains(group) else { return }
    let affected = Self.selected(start: start, end: end, dragged: dragged, geometry: geometry)
    if erase {
      for i in groups.indices where deleteGroup == nil || i == deleteGroup {
        groups[i].subtract(affected)
        candidateMarks[i] = candidateMarks[i].filter { !affected.contains($0 / 10) }
      }
    } else {
      groups[group].formUnion(affected)
    }
  }

  static func componentStarts(_ cells: Set<Int>) -> Set<Int> {
    var remaining = cells
    var starts = Set<Int>()
    while let first = remaining.min() {
      starts.insert(first)
      var component = [first]
      remaining.remove(first)
      var offset = 0
      while offset < component.count {
        let cell = component[offset]
        var neighbors = [cell - 9, cell + 9]
        if cell % 9 > 0 { neighbors.append(cell - 1) }
        if cell % 9 < 8 { neighbors.append(cell + 1) }
        for other in neighbors where remaining.remove(other) != nil { component.append(other) }
        offset += 1
      }
    }
    return starts
  }

  func draw(in c: CGContext, geometry g: BoardGeometry, activeGroup: Int?, visual: NativeBoardAppearance = .init(),
            allGroups: [Set<Int>]? = nil) {
    c.saveGState()
    defer { c.restoreGState() }
    let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, max(5, g.unit * 0.125), nil)
    var labels: [(CGPath, CGPoint, CGColor, CGColor)] = []
    let completeGroups = allGroups ?? groups
    for (index, cells) in groups.enumerated() where !cells.isEmpty {
      let overlapping = completeGroups.prefix(index).filter { !$0.isDisjoint(with: completeGroups[index]) }.count
      let offset = g.unit * (0.011 + 0.011 * CGFloat(overlapping))
      let color = visual.annotationColor(index, alpha: activeGroup == nil || index == activeGroup ? 0.95 : 0.52)
      let starts = Self.componentStarts(cells)
      var character = UniChar(65 + index)
      var glyph = CGGlyph()
      let outline = CTFontGetGlyphsForCharacters(font, &character, &glyph, 1) ?
        CTFontCreatePathForGlyph(font, glyph, nil) : nil
      c.setStrokeColor(color)
      c.setLineWidth(max(0.75, g.unit * 0.02))
      c.setLineCap(.square)
      for cell in cells.sorted() {
        let bounds = g.rect(cell)
        let r = bounds.insetBy(dx: offset, dy: offset)
        if activeGroup == index {
          c.setFillColor(visual.annotationColor(index, alpha: 0.10))
          c.fill(r)
        }
        func edge(_ a: CGPoint, _ b: CGPoint) {
          c.move(to: a)
          c.addLine(to: b)
        }
        let tl = CGPoint(x: r.minX, y: r.minY)
        let tr = CGPoint(x: r.maxX, y: r.minY)
        let bl = CGPoint(x: r.minX, y: r.maxY)
        let br = CGPoint(x: r.maxX, y: r.maxY)
        if !cells.contains(cell - 9) {
          if starts.contains(cell), let outline = outline {
            // Put the tab in the gaps between candidate columns.
            let x = bounds.minX + g.unit * (0.28 + CGFloat(index % 3) * 0.05 + CGFloat(index / 3) * 0.33)
            let halfGap = outline.boundingBoxOfPath.width / 2 + max(1.6, g.unit * 0.027)
            edge(tl, CGPoint(x: max(tl.x, x - halfGap), y: tl.y))
            edge(CGPoint(x: min(tr.x, x + halfGap), y: tr.y), tr)
            let background = (cell / 27 + cell % 9 / 3) % 2 == 1 ? "alternateCellColor" : "defaultCellColor"
            labels.append((outline, CGPoint(x: x, y: tl.y), color, visual.color(background)))
          } else {
            edge(tl, tr)
          }
        }
        if !cells.contains(cell + 9) { edge(bl, br) }
        if cell % 9 == 0 || !cells.contains(cell - 1) { edge(tl, bl) }
        if cell % 9 == 8 || !cells.contains(cell + 1) { edge(tr, br) }
      }
      c.strokePath()
    }
    for (outline, center, color, background) in labels {
      let ink = outline.boundingBoxOfPath
      var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                        tx: center.x - ink.midX, ty: center.y + ink.midY)
      guard let glyph = outline.copy(using: &transform) else { continue }
      let backing = glyph.boundingBoxOfPath.insetBy(dx: 1.1, dy: 0.45)
      c.setFillColor(background)
      c.addPath(CGPath(roundedRect: backing, cornerWidth: 1, cornerHeight: 1, transform: nil))
      c.fillPath()
      c.setFillColor(color)
      c.addPath(glyph)
      c.fillPath()
    }
  }

}

extension BoxToolState {
  mutating func clear(group: Int?) {
    for i in groups.indices where group == nil || group == i {
      groups[i].removeAll()
      candidateMarks[i].removeAll()
      clearALS(group: i)
    }
  }
}
