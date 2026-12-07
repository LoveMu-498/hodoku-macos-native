// SPDX-License-Identifier: GPL-3.0-or-later
// Native coordinate adaptation of ChainRouteGeometry.createLaneZero/boundedLaneOffset.
import CoreGraphics
import Foundation

struct ChainStrokeMetrics {
  let width: CGFloat
  let outline: CGFloat
  let dash: [CGFloat]

  init(strong: Bool, compact: Bool, length: CGFloat, unit: CGFloat) {
    width = max(1.15, unit * (strong ? 0.023 : 0.021))
    outline = max(1, unit * 0.016)
    dash = strong ? [] : [
      min(max(1.6, unit * (compact ? 0.046 : 0.060)), length * 0.16),
      min(max(2.1, unit * (compact ? 0.044 : 0.072)), length * 0.16)
    ]
  }
}

struct ChainToolRoute {
  let start, end: CGPoint
  let controls: (CGPoint, CGPoint)?
  var isCompact = false
  var underpasses: [CGRect] = []
  func underpassMask(in bounds: CGRect) -> CGPath? {
    guard !underpasses.isEmpty else { return nil }
    let mask = CGMutablePath()
    mask.addRect(bounds)
    for gap in underpasses { mask.addEllipse(in: gap) }
    return mask
  }
  var path: CGPath {
    let result = CGMutablePath()
    result.move(to: start)
    if let controls = controls {
      result.addCurve(to: end, control1: controls.0, control2: controls.1)
    } else {
      result.addLine(to: end)
    }
    return result
  }
  func point(_ t: CGFloat) -> CGPoint {
    let s = 1 - t
    guard let (a, b) = controls else {
      return CGPoint(x: s * start.x + t * end.x, y: s * start.y + t * end.y)
    }
    let u = s * s * s
    let v = 3 * s * s * t
    let w = 3 * s * t * t
    let z = t * t * t
    return CGPoint(
      x: u * start.x + v * a.x + w * b.x + z * end.x, y: u * start.y + v * a.y + w * b.y + z * end.y
    )
  }
  var length: CGFloat {
    if controls == nil { return hypot(end.x - start.x, end.y - start.y) }
    let points = samples(count: 12)
    return zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
  }

  func samples(count: Int) -> [CGPoint] {
    (0...count).map { point(CGFloat($0) / CGFloat(count)) }
  }

  /// Map equal path lengths to Bézier parameters for a tip following Core Animation's strokeEnd.
  func parameters(at fractions: [CGFloat]) -> [CGFloat] {
    guard controls != nil else { return fractions }
    let count = 48
    let points = samples(count: count)
    var distances: [CGFloat] = [0]
    for (a, b) in zip(points, points.dropFirst()) {
      distances.append(distances.last! + hypot(b.x - a.x, b.y - a.y))
    }
    let total = distances[count]
    guard total > 0 else { return fractions }
    return fractions.map { fraction in
      let distance = fraction * total
      guard let i = distances.firstIndex(where: { $0 >= distance }), i > 0 else { return 0 }
      let span = distances[i] - distances[i - 1]
      let step = span > 0 ? (distance - distances[i - 1]) / span : 0
      return (CGFloat(i - 1) + step) / CGFloat(count)
    }
  }

  private func tangent(_ t: CGFloat) -> CGPoint {
    guard let (a, b) = controls else { return CGPoint(x: end.x - start.x, y: end.y - start.y) }
    let u = 1 - t
    return CGPoint(x: 3 * (u * u * (a.x - start.x) + 2 * u * t * (b.x - a.x) + t * t * (end.x - b.x)),
                   y: 3 * (u * u * (a.y - start.y) + 2 * u * t * (b.y - a.y) + t * t * (end.y - b.y)))
  }

  func trimmed(clearance: CGFloat) -> Self? {
    func distance(from center: CGPoint, to point: CGPoint) -> CGFloat {
      hypot(point.x - center.x, point.y - center.y)
    }
    let midpoint = point(0.5)
    guard distance(from: start, to: midpoint) > clearance, distance(from: end, to: midpoint) > clearance
    else { return nil }
    func exitParameter(atStart: Bool) -> CGFloat {
      var inside: CGFloat = 0
      var outside: CGFloat = 0.5
      let center = atStart ? start : end
      for _ in 0..<14 {
        let t = (inside + outside) / 2
        if distance(from: center, to: point(atStart ? t : 1 - t)) < clearance { inside = t }
        else { outside = t }
      }
      return atStart ? outside : 1 - outside
    }
    return segment(from: exitParameter(atStart: true), to: exitParameter(atStart: false))
  }

  func prefix(_ fraction: CGFloat) -> Self {
    guard fraction < 1 else { return self }
    var portion = segment(from: 0, to: max(0, fraction))
    portion.isCompact = isCompact
    portion.underpasses = underpasses
    return portion
  }

  private func segment(from first: CGFloat, to last: CGFloat) -> Self {
    let a = point(first), b = point(last)
    guard controls != nil else { return Self(start: a, end: b, controls: nil) }
    let da = tangent(first), db = tangent(last), scale = (last - first) / 3
    return Self(start: a, end: b, controls: (
      CGPoint(x: a.x + da.x * scale, y: a.y + da.y * scale),
      CGPoint(x: b.x - db.x * scale, y: b.y - db.y * scale)
    ))
  }
  func hits(_ r: CGRect, width: CGFloat) -> Bool {
    let outline = path.copy(
      strokingWithWidth: width, lineCap: .square, lineJoin: .round, miterLimit: 1)
    guard r.intersects(outline.boundingBoxOfPath) else { return false }
    let rect = r.insetBy(dx: -width / 2, dy: -width / 2)
    let count =
      controls == nil ? 1 : max(12, Int(ceil(hypot(end.x - start.x, end.y - start.y) / 3)))
    var a = start
    for i in 1...count {
      let b = point(CGFloat(i) / CGFloat(count))
      var low: CGFloat = 0
      var high: CGFloat = 1
      var valid = true
      for (p, q) in [
        (a.x - b.x, a.x - rect.minX), (b.x - a.x, rect.maxX - a.x), (a.y - b.y, a.y - rect.minY),
        (b.y - a.y, rect.maxY - a.y),
      ] {
        if p == 0 {
          if q < 0 {
            valid = false
            break
          }
        } else if p < 0 {
          low = max(low, q / p)
        } else {
          high = min(high, q / p)
        }
      }
      if valid && low <= high { return true }
      a = b
    }
    return false
  }
  func arrow(size: CGFloat) -> CGPath {
    let previous = controls?.1 ?? start
    let angle = atan2(end.y - previous.y, end.x - previous.x)
    let result = CGMutablePath()
    func wing(_ side: CGFloat) -> CGPoint {
      CGPoint(x: end.x - size * cos(angle + side * 0.45), y: end.y - size * sin(angle + side * 0.45))
    }
    result.move(to: wing(-1))
    result.addLine(to: end)
    result.addLine(to: wing(1))
    result.closeSubpath()
    return result
  }

  func authoredArrow(unit: CGFloat, length measuredLength: CGFloat? = nil) -> CGPath {
    arrow(size: min(unit / 6, (measuredLength ?? length) * (isCompact ? 0.62 : 0.45)))
  }
}

extension ChainToolNode {
  func groupBands(in geometry: BoardGeometry) -> CGPath {
    let path = CGMutablePath()
    guard atoms.count > 1 else { return path }
    let points = atoms.map { Self.point($0, geometry) }
    let radius = geometry.unit * 0.128
    var unconnected = Array(points.indices.dropFirst())
    var nearest = Array(repeating: 0, count: points.count)
    var distance = points.map { hypot($0.x - points[0].x, $0.y - points[0].y) }
    // Constant-width capsules meet at the member centers. A straight group forms one track.
    while let next = unconnected.min(by: { distance[$0] < distance[$1] }) {
      let from = points[nearest[next]], to = points[next]
      let transform = CGAffineTransform(translationX: from.x, y: from.y)
        .rotated(by: atan2(to.y - from.y, to.x - from.x))
      path.addRoundedRect(in: CGRect(x: -radius, y: -radius, width: distance[next] + 2 * radius,
                                      height: 2 * radius),
                          cornerWidth: radius, cornerHeight: radius, transform: transform)
      unconnected.removeAll { $0 == next }
      for index in unconnected {
        let length = hypot(points[index].x - to.x, points[index].y - to.y)
        if length < distance[index] {
          distance[index] = length
          nearest[index] = next
        }
      }
    }
    return path
  }

  func backed(by board: NativeBoardSnapshot?) -> Bool {
    guard let board = board else { return true }
    return atoms.allSatisfy {
      board.values[$0 / 10] == 0
        && (board.candidates[$0 / 10] | board.userCandidates[$0 / 10])
          & NativeBoardSnapshot.bit(UInt8($0 % 10)) != 0
    }
  }
}

private struct ChainRouteObstacle {
  let center: CGPoint
  let radius: CGFloat

  func intersects(_ a: CGPoint, _ b: CGPoint) -> Bool {
    let dx = b.x - a.x, dy = b.y - a.y
    let lengthSquared = dx * dx + dy * dy
    let x = center.x - a.x, y = center.y - a.y
    let t = lengthSquared == 0 ? 0 : min(1, max(0, (x * dx + y * dy) / lengthSquared))
    let nearestX = x - t * dx, nearestY = y - t * dy
    return nearestX * nearestX + nearestY * nearestY < radius * radius
  }
}

private struct ChainRouteSegment {
  let a, b: CGPoint
  let dx, dy, length: CGFloat
  let minX, minY, maxX, maxY: CGFloat

  init(a: CGPoint, b: CGPoint) {
    self.a = a
    self.b = b
    dx = b.x - a.x
    dy = b.y - a.y
    length = hypot(dx, dy)
    minX = min(a.x, b.x)
    minY = min(a.y, b.y)
    maxX = max(a.x, b.x)
    maxY = max(a.y, b.y)
  }

  func crossing(with other: Self) -> (CGPoint, CGFloat)? {
    guard minX <= other.maxX, other.minX <= maxX,
          minY <= other.maxY, other.minY <= maxY else { return nil }
    let determinant = dx * other.dy - dy * other.dx
    let sine = abs(determinant) / max(0.0001, length * other.length)
    guard sine > 0.30 else { return nil }
    let x = other.a.x - a.x, y = other.a.y - a.y
    let along = (x * other.dy - y * other.dx) / determinant
    let across = (x * dy - y * dx) / determinant
    guard (0...1).contains(along), (0...1).contains(across) else { return nil }
    return (CGPoint(x: a.x + dx * along, y: a.y + dy * along), sine)
  }
}

private struct ChainRoutedEdge {
  let path, edge: Int
  let attachment: AnnotationObject
  let segments: [ChainRouteSegment]
  let extent: CGRect
}

extension ChainToolState {
  func candidateRings(_ g: BoardGeometry, board: NativeBoardSnapshot?) -> [Int: CGRect] {
    let atoms = Set(paths.lazy.flatMap(\.nodes).filter { $0.backed(by: board) }.flatMap(\.atoms))
    func slot(_ atom: Int) -> Int {
      let cell = atom / 10, digit = atom % 10 - 1
      return (cell / 9 * 3 + digit / 3) * 27 + cell % 9 * 3 + digit % 3
    }
    let slots = Dictionary(uniqueKeysWithValues: atoms.map { (slot($0), $0) })
    return Dictionary(uniqueKeysWithValues: atoms.map { atom in
      let center = ChainToolNode.point(atom, g)
      let index = slot(atom)
      var radius = g.candidateChainRing(atom).width / 2
      for y in max(0, index / 27 - 1)...min(26, index / 27 + 1) {
        for x in max(0, index % 27 - 1)...min(26, index % 27 + 1) {
          guard let other = slots[y * 27 + x], other != atom else { continue }
          let p = ChainToolNode.point(other, g)
          let distance = hypot(p.x - center.x, p.y - center.y)
          if distance < g.unit * 0.52 { radius = min(radius, max(g.unit * 0.109, distance * 0.265)) }
        }
      }
      return (atom, CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    })
  }

  func routes(_ g: BoardGeometry, board: NativeBoardSnapshot?, rings: [Int: CGRect]? = nil,
              later: Set<AnnotationObject> = []) -> [[ChainToolRoute?]] {
    var output: [[ChainToolRoute?]] = paths.map { Array(repeating: nil, count: $0.edges.count) }
    guard g.unit > 0, paths.contains(where: { !$0.edges.isEmpty }) else { return output }
    let unit = g.unit
    let rings = rings ?? candidateRings(g, board: board)
    let centers = rings.mapValues { CGPoint(x: $0.midX, y: $0.midY) }
    var obstacles = rings.keys.sorted().map { atom in
      ChainRouteObstacle(center: centers[atom]!, radius: rings[atom]!.width / 2 + unit * 0.042)
    }
    var ordinaryDigits = [CGRect]()
    if let board {
      for (cell, value) in board.values.enumerated() {
        if value != 0 {
          let rect = g.rect(cell)
          obstacles.append(.init(center: CGPoint(x: rect.midX, y: rect.midY), radius: unit * 0.31))
          continue
        }
        let mask = board.candidates[cell] | board.userCandidates[cell]
        for digit in 1...9 where mask & NativeBoardSnapshot.bit(UInt8(digit)) != 0 {
          let atom = cell * 10 + digit
          if rings[atom] == nil {
            let slot = g.rect(cell, digit: digit)
            ordinaryDigits.append(slot.insetBy(dx: unit * 0.086, dy: unit * 0.049))
          }
        }
      }
    }
    struct Edge {
      let path, edge: Int
      let from, to: Int
      let attachment: AnnotationObject
      var pair: [Int] { from < to ? [from, to] : [to, from] }
    }
    var edges = [Edge]()
    var counts: [[Int]: Int] = [:]
    var neighbors: [Int: Set<Int>] = [:]
    for (p, path) in paths.enumerated() {
      for e in path.edges.indices {
        let (a, b) = path.endpoints(e)
        guard a.atoms.allSatisfy({ rings[$0] != nil }), b.atoms.allSatisfy({ rings[$0] != nil }) else { continue }
        let (from, to) = path.nearestEndpointAtoms(e, in: g)
        guard from != to else { continue }
        let edge = Edge(path: p, edge: e, from: from, to: to, attachment: .chainEdge(a.atoms, b.atoms))
        edges.append(edge)
        counts[edge.pair, default: 0] += 1
        neighbors[from, default: []].insert(to)
        neighbors[to, default: []].insert(from)
      }
    }
    let offsets = neighbors.map { (atom, connected) in
      (atom, Self.portOffsets(at: centers[atom]!, neighbors: connected.sorted().map { ($0, centers[$0]!) }))
    }
    let offsetsByAtom = Dictionary(uniqueKeysWithValues: offsets)
    var ordinals = [[Int]: Int]()
    var placed = [ChainRoutedEdge]()
    for edge in edges {
      let pair = edge.pair
      let from = pair[0], to = pair[1]
      let forward = from == edge.from
      let span = CGFloat(counts[pair, default: 1] - 1) / 2
      let ordinal = ordinals[pair, default: 0]
      ordinals[pair] = ordinal + 1
      let distance = hypot(centers[to]!.x - centers[from]!.x, centers[to]!.y - centers[from]!.y)
      let lane = (CGFloat(ordinal) - span) * min(0.56, distance / unit * 0.90, 0.90 / max(1, span))
      let clearance = (rings[from]!.width / 2 + unit * 0.039, rings[to]!.width / 2 + unit * 0.039)
      let ports = (offsetsByAtom[from]?[to], offsetsByAtom[to]?[from])
      let target = rings[edge.to]!.insetBy(dx: -unit * 0.28, dy: -unit * 0.28)
      let nearbyDigits = ordinaryDigits.filter { target.intersects($0) }
      let route = Self.route(from: centers[from]!, to: centers[to]!, clearance: clearance, ports: ports,
                             lane: lane, forward: forward, geometry: g, obstacles: obstacles,
                             nearbyDigits: nearbyDigits, placed: placed)
      output[edge.path][edge.edge] = route
      placed.append(ChainRoutedEdge(path: edge.path, edge: edge.edge,
                                    attachment: edge.attachment, segments: Self.segments(of: route, unit: unit),
                                    extent: route.path.boundingBoxOfPath.insetBy(dx: -unit * 0.15, dy: -unit * 0.15)))
    }

    // Use the same route in both annotation layers. Only the lower stroke breaks at a crossing.
    for first in placed.indices {
      let a = placed[first]
      for b in placed.dropFirst(first + 1) where a.extent.intersects(b.extent) {
        let lower = later.contains(a.attachment) && !later.contains(b.attachment) ? b : a
        guard let firstRoute = output[a.path][a.edge], let secondRoute = output[b.path][b.edge] else { continue }
        let terminals = [firstRoute.start, firstRoute.end, secondRoute.start, secondRoute.end]
        for s in a.segments {
          for t in b.segments {
            guard let (point, sine) = s.crossing(with: t),
                  terminals.allSatisfy({ hypot(point.x - $0.x, point.y - $0.y) > unit * 0.16 }) else { continue }
            let radius = unit * min(0.102, 0.046 / sine)
            let hole = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            if output[lower.path][lower.edge]?.underpasses.contains(where: { $0.intersects(hole) }) == false {
              output[lower.path][lower.edge]?.underpasses.append(hole)
            }
          }
        }
      }
    }
    return output
  }

  private static func portOffsets(at center: CGPoint, neighbors: [(Int, CGPoint)]) -> [Int: CGFloat] {
    var angles: [(atom: Int, angle: CGFloat)] = neighbors.map { atom, point in
      let angle = atan2(point.y - center.y, point.x - center.x)
      return (atom, angle)
    }
    angles.sort { $0.angle == $1.angle ? $0.atom < $1.atom : $0.angle < $1.angle }
    guard angles.count > 1 else { return [:] }
    // Cut the circle at its biggest gap so a cluster across ±π is treated as one.
    var gap: CGFloat = 0
    var first = 0
    for i in angles.indices {
      let after = i + 1 < angles.count ? angles[i + 1].1 : angles[0].1 + 2 * .pi
      if after - angles[i].1 > gap { gap = after - angles[i].1; first = (i + 1) % angles.count }
    }
    angles = Array(angles[first...] + angles[..<first].map { ($0.0, $0.1 + 2 * .pi) })
    var result: [Int: CGFloat] = [:]
    var start = 0
    while start < angles.count {
      var end = start + 1
      while end < angles.count && angles[end].1 - angles[end - 1].1 < 0.39 { end += 1 }
      let count = end - start
      if count > 1 {
        let mean = angles[start..<end].map(\.1).reduce(0, +) / CGFloat(count)
        let step = min(0.64, 2.18 / CGFloat(count - 1))
        for i in start..<end {
          let desired = mean + (CGFloat(i - start) - CGFloat(count - 1) / 2) * step
          result[angles[i].0] = min(1.07, max(-1.07, desired - angles[i].1))
        }
      }
      start = end
    }
    return result
  }

  private static func segments(of route: ChainToolRoute, unit: CGFloat) -> [ChainRouteSegment] {
    let count = max(route.controls == nil ? 1 : 12, min(84, Int(ceil(route.length / (unit * 0.115)))))
    let points = route.samples(count: count)
    return zip(points, points.dropFirst()).map { ChainRouteSegment(a: $0, b: $1) }
  }

  private static func route(from start: CGPoint, to end: CGPoint, clearance: (CGFloat, CGFloat),
                            ports: (CGFloat?, CGFloat?), lane: CGFloat, forward: Bool, geometry: BoardGeometry,
                            obstacles: [ChainRouteObstacle], nearbyDigits: [CGRect],
                            placed: [ChainRoutedEdge]) -> ChainToolRoute {
    let unit = geometry.unit
    let dx = end.x - start.x, dy = end.y - start.y
    let distance = hypot(dx, dy)
    let vx = dx / distance, vy = dy / distance
    let angle = atan2(dy, dx)
    let compact = distance < unit * 0.52
    let side: CGFloat = lane < 0 ? -1 : 1
    let preferred = lane == 0 && distance < unit * 0.39 ? 0.18 : lane
    let bends: [CGFloat] = lane == 0
      ? [preferred, -preferred, 0.15, -0.15, 0.25, -0.25, 0.40, -0.40, 0.62, -0.62]
      : [preferred, preferred + side * 0.16, preferred + side * 0.29, preferred + side * 0.44]
    var shapes = bends.map { ($0, $0) }
    if lane == 0 && distance > unit * 1.6 {
      for bend: CGFloat in [0.25, -0.25, 0.40, -0.40, 0.62, -0.62] {
        shapes.append((0, bend))
        shapes.append((bend, 0))
      }
    }
    let interior = geometry.bounds.insetBy(dx: unit * 0.028, dy: unit * 0.028)
    let near = obstacles.filter { obstacle in
      let p = obstacle.center
      guard hypot(p.x - start.x, p.y - start.y) > 0.01, hypot(p.x - end.x, p.y - end.y) > 0.01 else { return false }
      let x = p.x - start.x, y = p.y - start.y
      let along = x * vx + y * vy
      return along > -unit * 0.29 && along < distance + unit * 0.29
        && abs(-x * vy + y * vx) < unit * 1.36
    }

    let passesFilledDigit = near.contains { $0.radius > unit * 0.28 && $0.intersects(start, end) }

    func candidate(firstBend: CGFloat, lastBend: CGFloat) -> ChainToolRoute {
      let scale = min(0.30, max(0.14, distance / unit * 0.40))
      let limit: CGFloat = compact ? 1.22 : 1.07
      let laneOffset = atan2(lane, scale)
      // Once a candidate's fan is allocated, obstacle avoidance cannot move its entry angle.
      let ahead = min(limit, max(-limit, ports.0.map { $0 + laneOffset } ?? atan2(firstBend, scale)))
      let behind = min(limit, max(-limit, ports.1.map { $0 - laneOffset } ?? -atan2(lastBend, scale)))
      let startAngle = angle + ahead, endAngle = angle + .pi + behind
      let ax = cos(startAngle), ay = sin(startAngle), bx = cos(endAngle), by = sin(endAngle)
      let a = CGPoint(x: start.x + clearance.0 * ax, y: start.y + clearance.0 * ay)
      let b = CGPoint(x: end.x + clearance.1 * bx, y: end.y + clearance.1 * by)
      if ahead == 0 && behind == 0 { return ChainToolRoute(start: a, end: b, controls: nil, isCompact: compact) }
      // Bound the bow of a long link. A filled cell needs more room than a candidate ring.
      let limitArm = unit * (passesFilledDigit ? 0.66 : 0.46)
      func arm(_ bend: CGFloat, angle: CGFloat) -> CGFloat {
        let length = min(distance * 0.44, unit * (0.30 + abs(bend) * 0.50), limitArm)
        let gap = max(0.001, (b.x - a.x) * vx + (b.y - a.y) * vy)
        return compact ? min(length, 0.37 * gap / max(0.08, cos(angle))) : length
      }
      let firstArm = arm(firstBend, angle: ahead)
      let lastArm = arm(lastBend, angle: behind)
      return ChainToolRoute(start: a, end: b, controls: (
        CGPoint(x: a.x + firstArm * ax, y: a.y + firstArm * ay),
        CGPoint(x: b.x + lastArm * bx, y: b.y + lastArm * by)), isCompact: compact)
    }

    func directed(_ route: ChainToolRoute) -> ChainToolRoute {
      guard !forward else { return route }
      return ChainToolRoute(start: route.end, end: route.start, controls: route.controls.map { ($0.1, $0.0) },
                            isCompact: route.isCompact)
    }

    var best = directed(candidate(firstBend: preferred, lastBend: preferred))
    var bestScore: CGFloat = .infinity
    for (order, shape) in shapes.enumerated() {
      let route = directed(candidate(firstBend: shape.0, lastBend: shape.1))
      let bounds = route.path.boundingBoxOfPath
      let extent = bounds.insetBy(dx: -unit * 0.16, dy: -unit * 0.16)
      let bendCost = abs(shape.0 - preferred) + abs(shape.1 - preferred)
      var score = CGFloat(order) * 0.035 + bendCost * 1.8
      if compact { score += max(0, 0.19 - route.length / unit) * 24 }
      if !interior.contains(bounds) { score += 34 }
      // All remaining terms are penalties. A candidate that already loses cannot win.
      if score >= bestScore { continue }
      let line = segments(of: route, unit: unit)
      for obstacle in near where bounds.insetBy(dx: -obstacle.radius, dy: -obstacle.radius).contains(obstacle.center) {
        if line.contains(where: { obstacle.intersects($0.a, $0.b) }) { score += 8 }
        if score >= bestScore { break }
      }
      if score >= bestScore { continue }

      if !nearbyDigits.isEmpty {
        // Ordinary digits only steer the arrowhead. The board clips the shaft behind glyphs.
        let head = route.authoredArrow(unit: unit).boundingBoxOfPath.insetBy(dx: -unit * 0.012, dy: -unit * 0.012)
        score += 5 * CGFloat(nearbyDigits.filter { head.intersects($0) }.count)
      }
      if score >= bestScore { continue }
      let previous = placed.filter { $0.extent.intersects(extent) }
      let probeRadius = unit * 0.128
      var crowded: CGFloat = 0
      for s in line {
        let length = s.length
        guard length > 0 else { continue }
        let middle = CGPoint(x: (s.a.x + s.b.x) / 2, y: (s.a.y + s.b.y) / 2)
        if hypot(middle.x - start.x, middle.y - start.y) < clearance.0 + unit * 0.095 ||
           hypot(middle.x - end.x, middle.y - end.y) < clearance.1 + unit * 0.095 { continue }
        let probe = ChainRouteObstacle(center: middle, radius: probeRadius)
        if previous.contains(where: { edge in
          edge.extent.contains(middle) && edge.segments.contains { t in
            t.minX < middle.x + probeRadius && t.maxX > middle.x - probeRadius
              && t.minY < middle.y + probeRadius && t.maxY > middle.y - probeRadius
              && abs(s.dx * t.dx + s.dy * t.dy) > 0.89 * length * t.length && probe.intersects(t.a, t.b)
          }
        }) { crowded += length }
      }
      score += 15 * crowded / max(unit * 0.17, route.length)
      if score < bestScore { best = route; bestScore = score }
      if score == 0 { break }
    }
    return best
  }
}
