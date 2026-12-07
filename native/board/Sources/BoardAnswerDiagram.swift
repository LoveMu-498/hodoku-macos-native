// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

/// The complete step on its original grid. A candidate is identified by cell * 10 + digit.
struct BoardAnswerDiagram: Equatable {
    enum Role: Equatable {
        case premise, context, fin, endoFin, restrictedCommon, deletion, cannibalistic, als(Int), coloring(Int)
    }
    struct Link: Equatable {
        let from, to: Int
        let strong: Bool
        var isALSRestriction = false
    }
    struct ALSGroup: Equatable {
        let index: Int
        let cells: [Int]
    }

    private(set) var candidates = [Int: Role]()
    private(set) var links = [Link]()
    private(set) var contextLinks = [Link]()
    private(set) var alsGroups = [ALSGroup]()
    private(set) var rccCandidates = Set<Int>()
    var isBoxProof = false
    let isAuthored: Bool
    let usesPencilNotes: Bool

    var alsSummary: String? {
        guard !alsGroups.isEmpty else { return nil }
        let digits = Set(rccCandidates.map { $0 % 10 }).sorted()
        let suffix = digits.isEmpty ? "" : "　RCC " + digits.map(String.init).joined(separator: "、")
        return "ALS \(alsGroups.count) 组" + suffix
    }

    func marksRCC(_ atom: Int, role: Role) -> Bool {
        role == .restrictedCommon || (rccCandidates.contains(atom) && role != .deletion && role != .cannibalistic)
    }

    /// Draws a read-only example without creating a step or claiming a deduction.
    init(illustrating candidates: [Int: Role], links: [Link] = [], contextLinks: [Link] = [], alsGroups: [ALSGroup] = []) {
        self.candidates = candidates
        self.links = links
        self.contextLinks = contextLinks
        self.alsGroups = alsGroups
        isAuthored = false
        usesPencilNotes = false
    }

    init(combining illustrations: [Self]) {
        self.init(illustrating: [:])
        for diagram in illustrations {
            candidates.merge(diagram.candidates) { $1 == .context ? $0 : $1 }
            alsGroups.append(contentsOf: diagram.alsGroups.filter { !alsGroups.contains($0) })
            rccCandidates.formUnion(diagram.rccCandidates)
            for link in diagram.links where !links.contains(link) { links.append(link) }
            for link in diagram.contextLinks where !contextLinks.contains(link) { contextLinks.append(link) }
        }
    }

    init(step: NativeHintStep, board: NativeBoardSnapshot) {
        isAuthored = step.technique == .userChain || step.technique == .userInk
        usesPencilNotes = step.inkConclusions != nil
        func mark(_ cell: Int, _ digit: Int, _ role: Role) {
            guard board.values.indices.contains(cell), (1...9).contains(digit), board.values[cell] == 0,
                  (board.candidates[cell] | (usesPencilNotes ? board.userCandidates[cell] : 0)) & NativeBoardSnapshot.bit(UInt8(digit)) != 0 else { return }
            candidates[cell * 10 + digit] = role
        }
        func markMask(_ cell: Int, _ digits: UInt16, _ role: Role) {
            for digit in 1...9 where digits & NativeBoardSnapshot.bit(UInt8(digit)) != 0 {
                mark(cell, digit, role)
            }
        }
        if let proof = step.logical {
            if proof.deletes.isEmpty {
                if proof.kind == "TEMPLATE_SET", let digit = proof.values.first, proof.values.count == 1 {
                    for cell in proof.indices { mark(cell, Int(digit), .premise) }
                } else {
                    for (cell, digit) in zip(proof.indices, proof.values) { mark(cell, Int(digit), .premise) }
                }
            } else {
                for cell in proof.indices { for digit in proof.values { mark(cell, Int(digit), .premise) } }
            }
            if !proof.kind.hasPrefix("KRAKEN") {
                alsGroups = proof.alsCells.enumerated().compactMap { index, cells in
                    cells.isEmpty ? nil : ALSGroup(index: index, cells: cells)
                }
                var coloredCells = Set<Int>()
                for group in alsGroups {
                    // A shared cell keeps the first group's candidates and shows both group outlines.
                    for cell in group.cells where coloredCells.insert(cell).inserted {
                        markMask(cell, board.candidates[cell], .als(group.index))
                    }
                }
                for relation in proof.alsRestrictions(on: board) {
                    for digit in relation.digits {
                        guard let a = proof.alsNode(relation.from, digit: digit, on: board),
                              let b = proof.alsNode(relation.to, digit: digit, on: board) else { continue }
                        rccCandidates.formUnion(a.atoms + b.atoms)
                    }
                }
                for chain in proof.chains {
                    // Negative entries encode branches. MIN terminates a branch without adding a node.
                    var previous: Int32?
                    var branchRoot: Int?
                    for entry in chain {
                        defer { previous = entry }
                        guard entry != .min else { continue }
                        let raw = abs(Int(entry)), digit = raw & 15, cell = raw >> 5 & 127
                        guard (1...9).contains(digit), cell < 81 else { continue }
                        let anchor = cell * 10 + digit, type = raw >> 26 & 3, strong = raw & 16 != 0
                        if type < 2, !rccCandidates.contains(anchor) {
                            mark(cell, digit, strong ? .premise : .fin)
                            if type == 1 {
                                mark(raw >> 12 & 127, digit, strong ? .premise : .fin)
                                mark(raw >> 19 & 127, digit, strong ? .premise : .fin)
                            }
                        }
                        guard let prev = previous else { continue }
                        let prevRaw = abs(Int(prev)), prevDigit = prevRaw & 15, prevCell = prevRaw >> 5 & 127
                        var from = (1...9).contains(prevDigit) && prevCell < 81 ? prevCell * 10 + prevDigit : nil
                        if prev > 0 && entry < 0 { branchRoot = from }
                        if prev == .min || (prev < 0 && entry > 0) { from = branchRoot }
                        if let from = from, from != anchor {
                            let rcc = proof.kind == "ALS_XY_CHAIN" && rccCandidates.contains(from) && rccCandidates.contains(anchor)
                            links.append(Link(from: from, to: anchor, strong: strong, isALSRestriction: rcc))
                        }
                    }
                }
                if let path = proof.linearProof, path.closed {
                    links = path.edges.map(\.drawing)
                }
            }
            for c in proof.fins where !rccCandidates.contains(c.cell * 10 + Int(c.digit)) {
                mark(c.cell, Int(c.digit), .fin)
            }
            for c in proof.endoFins where !rccCandidates.contains(c.cell * 10 + Int(c.digit)) {
                mark(c.cell, Int(c.digit), .endoFin)
            }
            for (cell, index) in proof.colors where (0..<12).contains(index) {
                for digit in proof.values { mark(cell, Int(digit), .coloring(index)) }
            }
            for c in proof.deletes { mark(c.cell, Int(c.digit), .deletion) }
            for c in proof.cannibalistic { mark(c.cell, Int(c.digit), .cannibalistic) }
        } else if let ink = step.inkConclusions {
            for atom in ink.truths { mark(atom / 10, atom % 10, .premise) }
            for atom in ink.falses { mark(atom / 10, atom % 10, .deletion) }
        } else if step.technique != .userChain && step.technique != .userInk {
            for cell in step.premises { markMask(cell, step.digits, .premise) }
        }
        if let cell = step.placementCell { mark(cell, Int(step.placementDigit), .premise) }
        if step.logical == nil {
            for (cell, mask) in step.deletions.enumerated() where mask != 0 { markMask(cell, mask, .deletion) }
        }
    }

    struct LinkStroke {
        let route: ChainToolRoute
        let color: CGColor
        let width: CGFloat
        let dash: [CGFloat]
        let arrowSize: CGFloat

        func draw(in context: CGContext, opacity: CGFloat = 1) {
            context.saveGState()
            context.setAlpha(opacity)
            context.setStrokeColor(color)
            context.setFillColor(color)
            context.setLineWidth(width)
            context.setLineDash(phase: 0, lengths: dash)
            context.addPath(route.path)
            context.strokePath()
            if arrowSize > 0 {
                context.addPath(route.arrow(size: arrowSize))
                context.fillPath()
            }
            context.restoreGState()
        }
    }

    func drawLinks(geometry: BoardGeometry, visual: NativeBoardAppearance, rccColor: CGColor,
                   markerRadius: CGFloat, in context: CGContext, showsCandidate: (Int) -> Bool,
                   focused: Link? = nil, existingRoute: ChainToolRoute? = nil,
                   drawFocused: ((LinkStroke) -> Void)? = nil) {
        let color = visual.color("arrowColor")
        let width = max(0.8, geometry.unit * 0.014)
        let obstacles = Set(candidates.keys).union(links.flatMap { [$0.from, $0.to] }).filter(showsCandidate).map {
            ChainToolNode.point($0, geometry)
        }
        for (link, opacity) in contextLinks.filter({ !links.contains($0) }).map({ ($0, CGFloat(0.32)) }) + links.map({ ($0, CGFloat(1)) })
        where showsCandidate(link.from) && showsCandidate(link.to) {
            let tint = link.isALSRestriction ? rccColor : color
            if link == focused, let existingRoute, let drawFocused {
                let length = existingRoute.length
                let metrics = ChainStrokeMetrics(strong: link.strong, compact: existingRoute.isCompact,
                                                 length: length, unit: geometry.unit)
                drawFocused(LinkStroke(route: existingRoute, color: tint, width: metrics.width,
                                       dash: metrics.dash, arrowSize: min(geometry.unit / 6,
                                        length * (existingRoute.isCompact ? 0.62 : 0.45))))
                continue
            }
            guard let stroke = Self.linkStroke(link, geometry: geometry, color: tint, width: width,
                                                markerRadius: markerRadius, obstacles: obstacles) else { continue }
            if link == focused, let drawFocused { drawFocused(stroke) }
            else { stroke.draw(in: context, opacity: opacity) }
        }
    }

    private static func linkStroke(_ link: Link, geometry: BoardGeometry, color: CGColor, width: CGFloat,
                                   markerRadius: CGFloat, obstacles: [CGPoint]) -> LinkStroke? {
        let a = ChainToolNode.point(link.from, geometry)
        let b = ChainToolNode.point(link.to, geometry)
        let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
        guard length > 0 else { return nil }
        let inset = markerRadius + width * 2
        let head = geometry.unit / 6
        let angle = atan2(dy, dx)
        if length <= inset * 2 + width * 2 {
            let bend = inset * 1.8
            let controls = (CGPoint(x: a.x - sin(angle) * bend, y: a.y + cos(angle) * bend),
                            CGPoint(x: b.x - sin(angle) * bend, y: b.y + cos(angle) * bend))
            guard let route = ChainToolRoute(start: a, end: b, controls: controls).trimmed(clearance: inset) else { return nil }
            return LinkStroke(route: route, color: color, width: width, dash: link.strong ? [] : [3 * width, 2 * width],
                              arrowSize: min(head, route.length * 0.35))
        }
        let obstructed = length < 4 * markerRadius || obstacles.contains { p in
            let x = p.x - a.x, y = p.y - a.y
            let along = (x * dx + y * dy) / length
            return along > inset && along < length - inset && abs(x * dy - y * dx) / length < markerRadius * 0.5
        }
        let turn: CGFloat = obstructed ? .pi / 4 : 0
        let start = CGPoint(x: a.x + inset * cos(angle - turn), y: a.y + inset * sin(angle - turn))
        let end = CGPoint(x: b.x - inset * cos(angle + turn), y: b.y - inset * sin(angle + turn))
        let control = min(length / 4, geometry.unit * 0.22)
        let controls = obstructed ? (
            CGPoint(x: start.x + control * cos(angle - turn), y: start.y + control * sin(angle - turn)),
            CGPoint(x: end.x - control * cos(angle + turn), y: end.y - control * sin(angle + turn))
        ) : nil
        let route = ChainToolRoute(start: start, end: end, controls: controls)
        let arrowSize = length > 2 * (head + markerRadius) ? head : 0
        return LinkStroke(route: route, color: color, width: width, dash: link.strong ? [] : [5 * width, 4 * width],
                          arrowSize: arrowSize)
    }
}
