import CoreGraphics
import CoreText
import Foundation
import ImageIO

enum BoardPainter {
    struct ChainStrokeClip {
        let digits: CGPath
        let nodes: CGPath?

        func apply(in context: CGContext) {
            context.addPath(digits)
            context.clip(using: .evenOdd)
            if let nodes {
                context.addPath(nodes)
                context.clip(using: .evenOdd)
            }
        }
    }

    struct ChainLayout {
        let rings: [Int: CGRect]
        let routes: [[ChainToolRoute?]]

        init(_ frame: BoardFrame, geometry: BoardGeometry) {
            let chains = frame.page.chains
            rings = chains.candidateRings(geometry, board: frame.page.board)
            routes = chains.routes(geometry, board: frame.page.board, rings: rings, later: frame.later)
        }

        func route(matching relation: NativeProofRelation, in paths: [ChainToolPath]) -> ChainToolRoute? {
            guard relation.premiseTruth == nil else { return nil }
            for i in paths.indices.reversed() {
                let path = paths[i]
                for j in path.edges.indices.reversed() where path.edges[j].strong == relation.strong {
                    let (a, b) = path.endpoints(j)
                    let matches = (a.atoms == relation.from.atoms && b.atoms == relation.to.atoms) ||
                        (b.atoms == relation.from.atoms && a.atoms == relation.to.atoms)
                    if matches, let route = routes[i][j] { return route }
                }
            }
            return nil
        }
    }

    /// The canvas can reuse link geometry across filter, cursor and animation frames.
    final class ChainLayoutCache {
        private struct Key: Equatable {
            let geometry: BoardGeometry
            let board: NativeBoardSnapshot
            let paths: [ChainToolPath]
            let later: Set<AnnotationObject>
        }
        private var last: (key: Key, layout: ChainLayout)?

        func layout(for frame: BoardFrame, geometry: BoardGeometry) -> ChainLayout {
            let key = Key(geometry: geometry, board: frame.page.board, paths: frame.page.chains.paths, later: frame.later)
            if let last, last.key == key { return last.layout }
            let layout = ChainLayout(frame, geometry: geometry)
            last = (key, layout)
            return layout
        }

        func clear() { last = nil }
    }

    private static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    static func draw(_ frame: BoardFrame, drag: BoardDrag?, in context: CGContext, bounds: CGRect,
                     showsCoordinates: Bool = false, hoveredCoordinate: BoardHouse? = nil,
                     boxAddition: (feedback: BoxAdditionFeedback, opacity: CGFloat)? = nil,
                     digitMotion: (edit: BoardDigitMotion, elapsed: TimeInterval)? = nil,
                     inkLinkReview: InkLinkBasis? = nil, hideInkReviewLink: Bool = false,
                     hiddenChainEdge: BoardChainMotion.Position? = nil,
                     chainLayoutCache: ChainLayoutCache? = nil,
                     captureChainClip: ((ChainStrokeClip) -> Void)? = nil,
                     hoveredHint: NativeProofRelation? = nil,
                     captureHintStroke: ((BoardAnswerDiagram.LinkStroke, ChainStrokeClip) -> Void)? = nil,
                     movingInk: Set<BoardInkMotion.Mark> = []) {
        let geometry = BoardGeometry(bounds: bounds, separatedBoxes: frame.general.drawMode == 0, showsCoordinates: showsCoordinates)
        guard geometry.unit > 0 else { return }
        let unit = geometry.unit
        let visual = frame.visual.rendered(frame.colorMode), board = frame.page.board
        let projection = frame.inkProjection ?? InkPreviewProjection()
        let faded = frame.inkProjection ?? frame.fadingInkProjection ?? projection
        let promoted = projection.fills
        let conflicts = projection.conflicts
        let ink = frame.page.ink
        func showsCandidate(_ atom: Int) -> Bool { !frame.hidesInkCandidate(atom) }
        func showsInkStroke(_ stroke: InkStroke) -> Bool {
            guard let cell = stroke.cell, let digit = stroke.digit else { return true }
            return showsCandidate(cell * 10 + digit)
        }
        func showsStationaryInk(_ stroke: InkStroke) -> Bool {
            showsInkStroke(stroke) && (movingInk.isEmpty || BoardInkMotion.Mark(stroke).map(movingInk.contains) != true)
        }
        func showsChainAnchor(_ annotation: AnnotationObject) -> Bool {
            switch annotation {
            case .chainNode(let atoms): return atoms.allSatisfy(showsCandidate)
            case .chainEdge(let a, let b): return a.allSatisfy(showsCandidate) && b.allSatisfy(showsCandidate)
            default: return true
            }
        }
        let candidateColor = visual.color("candidateColor")
        let wrongColor = visual.color("wrongValueColor")
        let deviationColor = visual.color("deviationColor")
        let givenColor = visual.color("cellFixedValueColor")
        let filledColor = visual.color("cellValueColor")
        let candidateFontFactor: CGFloat = frame.general.showColorKu ? 0.25 : visual.factors["candidateFontFactor"]!
        let hint = BoardHintColors(visual: visual, mode: frame.colorMode)
        let houseCells = frame.housePreview.map { house in (0..<81).filter(house.contains) } ?? []
        let houseColor = rgb(frame.colorMode == .dark ? 0x8BC7FF : 0x175CD3)
        let hasChains = !frame.page.chains.paths.isEmpty
        let protectsLinkDigits = hasChains || inkLinkReview != nil || captureChainClip != nil || hoveredHint != nil
        let chainPreviews = frame.activeTool == .chain
            ? AnnotationOverlay.chainPreviewCues(state: frame.page.chains, relations: frame.chainRelations,
                                                 onlySingles: frame.chainSinglePreview)
            : []
        let boxALS = frame.page.boxes.alsMarks.contains(where: { !$0.isEmpty }) ? frame.page.boxes.als(in: board) : []
        let alsPreview = frame.previewTool == .boxes
            ? BoxALSPreview(boxes: frame.page.boxes, groups: boxALS, activeGroup: frame.palette, board: board) : nil
        let confirmedMarks = frame.activeTool == .boxes && frame.answerDiagram == nil && frame.hintIllustration == nil
            ? BoxALS.confirmedMarks(in: boxALS) : [:]
        var manualALS: [Int: Set<Int>] = [:]
        if frame.activeTool == .boxes {
            for als in boxALS {
                let circled = als.marks.flatMap { als.digits[$0] ?? [] }
                manualALS[als.group] = frame.page.boxes.candidateMarks[als.group].intersection(circled)
            }
        }
        let deliveryAtoms = frame.heldReturnPreview?.atoms ?? []
        let emphasizedAtoms = frame.boxBaseAtoms.union(manualALS.values.flatMap { $0 }).union(deliveryAtoms)
        let baseColor = visual.rectangleBaseColor(frame.palette, mode: frame.colorMode)
        var confirmedOwners: [Int: Int] = [:]
        for als in boxALS {
            for digit in confirmedMarks[als.group] ?? [] {
                for atom in als.digits[digit] ?? [] where confirmedOwners[atom] == nil {
                    confirmedOwners[atom] = als.group
                }
            }
        }
        var digitProtection: [Int: CGRect] = [:]
        let coloredCandidates = Set(frame.page.marks.filter { mark in
            mark.digit != 0 && showsCandidate(mark.cell * 10 + mark.digit) && (board.candidates[mark.cell] | board.userCandidates[mark.cell])
                & NativeBoardSnapshot.bit(UInt8(mark.digit)) != 0
        }.map { $0.cell * 10 + $0.digit })
        let selection = frame.hideSelection ? [] : (frame.selectionCells.isEmpty ? frame.selected.map { [$0] } ?? [] : frame.selectionCells)
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(visual.color("defaultCellColor"))
        context.fill(bounds)
        context.setFillColor(visual.color("alternateCellColor"))
        for cell in 0..<81 where (cell / 27 + cell % 9 / 3) % 2 == 1 {
            context.fill(geometry.rect(cell))
        }
        if !deliveryAtoms.isEmpty {
            let tint = visual.hypothesisPreviewColor(frame.palette, over: visual.color("defaultCellColor"))
            context.setFillColor(tint.copy(alpha: 0.11) ?? tint)
            for cell in Set(deliveryAtoms.map { $0 / 10 }) { context.fill(geometry.rect(cell)) }
            context.setFillColor(tint.copy(alpha: 0.22) ?? tint)
            for atom in deliveryAtoms { context.fillEllipse(in: geometry.candidateInkBounds(atom / 10, digit: atom % 10)) }
        }
        func colorDot(_ cell: Int, _ digit: Int) -> CGRect {
            let slot = geometry.rect(cell, digit: digit)
            return slot.insetBy(dx: slot.width * 0.16, dy: slot.height * 0.16)
        }
        func drawMarks(digits: Bool, later: Bool) {
            for mark in frame.page.marks
            where (mark.digit != 0) == digits && frame.later.contains(.mark(mark.cell, mark.digit)) == later {
                if mark.digit == 0 {
                    context.setFillColor(visual.annotationColor(mark.color, light: mark.light == true, alpha: 0.42))
                    context.fill(geometry.rect(mark.cell))
                } else if coloredCandidates.contains(mark.cell * 10 + mark.digit) {
                    context.setFillColor(visual.annotationColor(mark.color, light: mark.light == true, alpha: 0.48))
                    context.fillEllipse(in: colorDot(mark.cell, mark.digit))
                }
            }
        }
        func drawBoxes(later: Bool) {
            var boxes = frame.page.boxes
            for i in boxes.groups.indices {
                boxes.groups[i] = boxes.groups[i].filter { frame.later.contains(.box(i, $0)) == later }
            }
            boxes.draw(in: context, geometry: geometry, activeGroup: frame.previewTool == .boxes && alsPreview == nil ? frame.palette : nil,
                       visual: visual, allGroups: frame.page.boxes.groups)
        }
        if !frame.general.onlySmallCursors && frame.colorMode != .dark {
            context.setFillColor(visual.color("aktCellColor", alpha: 0.35))
            for cell in selection { context.fill(geometry.rect(cell)) }
        }
        let filter = (0..<81).map { frame.filterHighlights(at: $0) }
        let filterColor = visual.color("possibleCellColor")
        let filterFilledColor = visual.color("possibleFixedCellColor")
        let invertedFilterColor = visual.color("invalidCellColor")
        for (cell, highlight) in filter.enumerated() {
            let fill: CGColor
            if highlight.inverseCell {
                fill = invertedFilterColor
            } else if highlight.digitCell {
                fill = board.values[cell] == 0 ? filterColor : filterFilledColor
            } else if let count = highlight.countCell {
                fill = CandidateFilterColors.fill(forCount: count, mode: frame.colorMode)
            } else {
                continue
            }
            context.setFillColor(fill)
            context.fill(geometry.rect(cell))
        }
        drawMarks(digits: false, later: false)
        for reference in frame.preview {
            for cell in reference.cells {
                if frame.inkProjection != nil && reference.digits != 0 && !(1...9).contains(where: {
                    reference.digits & NativeBoardSnapshot.bit(UInt8($0)) != 0 && showsCandidate(cell * 10 + $0)
                }) { continue }
                context.setFillColor(visual.color(reference.removal ? "hintCandidateDeleteBackColor" : "hintCandidateBackColor", alpha: 0.6))
                context.fill(geometry.rect(cell))
            }
        }
        if !houseCells.isEmpty {
            context.setFillColor(houseColor.copy(alpha: 0.15) ?? houseColor)
            for cell in houseCells { context.fill(geometry.rect(cell)) }
        }
        if let (feedback, opacity) = boxAddition {
            context.setFillColor(visual.annotationColor(feedback.group, alpha: opacity))
            for cell in feedback.cells { context.fill(geometry.rect(cell)) }
        }
        let thin = max(0.5, geometry.grid.width * 0.002)
        let thick = max(0.25, min(unit, thin * visual.factors["boxLineFactor"]!))
        context.setStrokeColor(visual.color("innerGridColor"))
        context.setLineWidth(thin)
        for band in 0..<9 {
            let origin = geometry.rect((band / 3) * 27 + (band % 3) * 3).origin
            for i in 1...2 {
                let offset = CGFloat(i) * unit
                context.move(to: CGPoint(x: origin.x + offset, y: origin.y))
                context.addLine(to: CGPoint(x: origin.x + offset, y: origin.y + 3 * unit))
                context.move(to: CGPoint(x: origin.x, y: origin.y + offset))
                context.addLine(to: CGPoint(x: origin.x + 3 * unit, y: origin.y + offset))
            }
        }
        context.strokePath()
        context.setStrokeColor(visual.color("gridColor"))
        context.setLineWidth(thick)
        for band in 0..<9 {
            let origin = geometry.rect((band / 3) * 27 + (band % 3) * 3).origin
            context.stroke(CGRect(origin: origin, size: CGSize(width: unit * 3, height: unit * 3)))
        }
        if let group = frame.hypothesisPalaceGroup {
            drawHypothesisPalaces(group: group, geometry: geometry, lineWidth: thick, visual: visual, in: context)
        }
        // Group bands are background fills, including groups marked while a proof is open.
        if hasChains {
            frame.page.chains.drawGroupBands(in: context, geometry: geometry, board: board, visual: visual,
                                            visible: showsChainAnchor)
        }
        if !chainPreviews.isEmpty { AnnotationOverlay.chainPreviewBands(chainPreviews, in: context, geometry: geometry) }
        drawBoxes(later: false)
        drawMarks(digits: true, later: false)
        let values = BoardDigitGlyphs.forFont(visual.fonts["defaultValueFont"]!.resolve(size: unit * min(8, visual.factors["valueFontFactor"]!)))
        let candidates = BoardDigitGlyphs.forFont(visual.fonts["defaultCandidateFont"]!.resolve(size: unit * min(8, visual.factors["candidateFontFactor"]!)))
        func emphasizedGlyphs(_ key: String, factor: String, fallback: BoardDigitGlyphs) -> BoardDigitGlyphs {
            guard !emphasizedAtoms.isEmpty else { return fallback }
            var font = visual.fonts[key]!
            font.style |= 1
            return BoardDigitGlyphs.forFont(font.resolve(size: unit * min(8, visual.factors[factor]!)))
        }
        let boldCandidates = emphasizedGlyphs("defaultCandidateFont", factor: "candidateFontFactor", fallback: candidates)
        let boldValues = emphasizedGlyphs("defaultValueFont", factor: "valueFontFactor", fallback: values)
        let crossed = Set(ink.strokes.compactMap { stroke -> Int? in
            guard stroke.kind == .cross, let cell = stroke.cell, let digit = stroke.digit,
                  showsInkStroke(stroke), board.values[cell] == 0,
                  board.candidates[cell] & NativeBoardSnapshot.bit(UInt8(digit)) != 0
            else { return nil }
            return cell * 10 + digit
        })
        func paint(_ digit: Int, at cell: Int, small: Bool, color: CGColor, errorIndex: Int? = nil,
                   fade: CGFloat = 1, live: Bool = true, emphasized: Bool = false) {
            let rect = geometry.rect(cell, digit: small ? digit : 0)
            let index = cell * 10 + (small ? digit : 0)
            let opacity: CGFloat = small && crossed.contains(index) ? 0.82 : 1
            let protectsDigit = live && protectsLinkDigits
            if fade < 1 {
                context.saveGState()
                context.setAlpha(fade)
            }
            defer { if fade < 1 { context.restoreGState() } }
            if frame.general.showColorKu {
                let dot = rect.insetBy(dx: rect.width * 0.13, dy: rect.height * 0.13)
                context.setFillColor(visual.color("colorKuColors", index: digit - 1, alpha: opacity))
                context.fillEllipse(in: dot)
                context.setStrokeColor(emphasized ? color : rgb(0, 0.35 * opacity))
                context.setLineWidth(max(0.5, dot.width * (emphasized ? 0.09 : 0.035)))
                context.strokeEllipse(in: dot)
                if protectsDigit { digitProtection[index] = dot }
                if let index = errorIndex {
                    let cross = dot.insetBy(dx: dot.width * 0.17, dy: dot.height * 0.17)
                    context.setStrokeColor(visual.color("colorKuColors", index: index, alpha: opacity))
                    context.setLineWidth(max(1, dot.width * 0.09))
                    context.move(to: cross.origin)
                    context.addLine(to: CGPoint(x: cross.maxX, y: cross.maxY))
                    context.move(to: CGPoint(x: cross.maxX, y: cross.minY))
                    context.addLine(to: CGPoint(x: cross.minX, y: cross.maxY))
                    context.strokePath()
                }
            } else {
                let inkColor = opacity == 1 ? color : (color.copy(alpha: color.alpha * opacity) ?? color)
                let glyphs = small ? (emphasized ? boldCandidates : candidates) : (emphasized ? boldValues : values)
                let glyph = glyphs.draw(digit, in: rect, candidate: small, color: inkColor, context: context)
                if protectsDigit { digitProtection[index] = glyph }
            }
        }
        func paintValue(_ source: NativeBoardSnapshot, at cell: Int, legal: UInt16,
                        fade: CGFloat, live: Bool = true) {
            let digit = source.values[cell]
            let duplicate = !source.fixed[cell] && legal & NativeBoardSnapshot.bit(digit) == 0
            let deviates = !source.fixed[cell] && frame.solution.map { $0[cell] != digit } == true
            let color = duplicate ? wrongColor : deviates ? deviationColor : source.fixed[cell] ? givenColor : filledColor
            let base = live && frame.boxBaseAtoms.contains(cell * 10 + Int(digit)) && !duplicate && !deviates
            paint(Int(digit), at: cell, small: false, color: base ? baseColor : color,
                  errorIndex: duplicate ? 9 : deviates ? 10 : nil, fade: fade, live: live, emphasized: base)
        }
        func candidateBackground(_ rect: CGRect, at cell: Int, digit: Int, color: CGColor) {
            context.setFillColor(color)
            context.beginPath()
            context.addEllipse(in: rect)
            if coloredCandidates.contains(cell * 10 + digit) {
                context.addEllipse(in: colorDot(cell, digit).intersection(rect))
            }
            context.drawPath(using: .eoFill)
        }
        func filterUnderline(_ slot: CGRect, small: Bool) {
            let width = slot.width * (small ? 0.40 : 0.28)
            let height = min(2, max(0.8, unit * 0.022))
            let y = slot.minY + slot.height * 0.88
            let mark = CGRect(x: slot.midX - width / 2, y: y - height / 2, width: width, height: height)
            context.setFillColor(CandidateFilterColors.accent(mode: frame.colorMode))
            context.addPath(CGPath(roundedRect: mark, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
            context.fillPath()
        }
        func alsMarkBounds(_ slot: CGRect, ring: Int = 0) -> CGRect {
            let offset = slot.width * (0.10 + 0.045 * CGFloat(ring))
            return slot.insetBy(dx: offset, dy: offset)
        }
        func fillConfirmedRCC(_ atom: Int, group: Int) {
            let slot = geometry.rect(atom / 10, digit: atom % 10)
            let alpha: CGFloat = frame.colorMode == .dark ? 0.24 : 0.16
            context.setFillColor(visual.annotationColor(group, alpha: alpha))
            context.fillEllipse(in: alsMarkBounds(slot))
        }
        func drawALSMarks(later: Bool) {
            var rings: [Int: Int] = [:]
            for als in boxALS {
                for digit in als.marks.sorted()
                where frame.later.contains(.alsMark(als.group, digit)) == later {
                    for atom in als.digits[digit] ?? [] where showsCandidate(atom) {
                        let cell = atom / 10
                        let visible = frame.displayedMask(at: cell, on: board) & NativeBoardSnapshot.bit(UInt8(digit)) != 0
                        guard visible || alsPreview?.rings[atom] != nil else { continue }
                        let slot = geometry.rect(cell, digit: digit)
                        let confirmed = confirmedMarks[als.group]?.contains(digit) == true
                        if confirmed && confirmedOwners[atom] != als.group { continue }
                        if confirmed && !visible { fillConfirmedRCC(atom, group: als.group) }
                        let ring = confirmed ? 0 : rings[atom, default: 0] + (confirmedOwners[atom] == nil ? 0 : 1)
                        if !confirmed { rings[atom, default: 0] += 1 }
                        context.saveGState()
                        context.setStrokeColor(confirmed ? hint.rccStroke : visual.alsRingColor(als.group, at: cell))
                        let manual = manualALS[als.group]?.contains(atom) == true
                        context.setLineWidth(max(0.9, unit * (manual ? 0.032 : 0.018)))
                        context.strokeEllipse(in: alsMarkBounds(slot, ring: ring))
                        context.restoreGState()
                    }
                }
            }
        }
        func drawALSPreview() {
            guard let preview = alsPreview else { return }
            context.saveGState()
            defer { context.restoreGState() }
            let width = max(0.9, unit * 0.016)
            context.setLineWidth(width)
            context.setLineCap(.butt)
            context.setLineDash(phase: 0, lengths: [width * 2.4, width * 1.6])
            for atom in preview.rings.keys.sorted() where showsCandidate(atom) {
                guard let ring = preview.rings[atom] else { continue }
                let cell = atom / 10, digit = atom % 10
                if frame.displayedMask(at: cell, on: board) & NativeBoardSnapshot.bit(UInt8(digit)) == 0 {
                    paint(digit, at: cell, small: true, color: candidateColor, emphasized: emphasizedAtoms.contains(atom))
                }
                let slot = geometry.rect(cell, digit: digit)
                let partial = ring.partialGroups.subtracting(ring.linkedGroups).sorted().map { [$0] }
                let outlines = ring.linkedGroups.isEmpty ? partial : [ring.linkedGroups.sorted()] + partial
                for (index, groups) in outlines.enumerated() {
                    let radius = slot.width * (0.465 - 0.035 * CGFloat(index))
                    let span = 2 * CGFloat.pi / CGFloat(groups.count)
                    for (segment, group) in groups.enumerated() {
                        let start = -CGFloat.pi / 2 + CGFloat(segment) * span
                        context.setStrokeColor(visual.alsRingColor(group, at: cell))
                        context.beginPath()
                        context.addArc(center: CGPoint(x: slot.midX, y: slot.midY), radius: radius,
                                       startAngle: start, endAngle: start + span, clockwise: false)
                        context.strokePath()
                    }
                }
            }
        }
        let motion = frame.reviewBoard == nil && frame.inkProjection == nil ? digitMotion : nil
        let fades = motion.map { BoardDigitMotion.opacity(elapsed: $0.elapsed) } ?? (added: 1, removed: 0)
        for cell in 0..<81 {
            let mask = frame.displayedMask(at: cell, on: board)
            let highlight = filter[cell]
            let expected = frame.solution?[cell]
            var added: UInt16 = 0
            var valueChanged = false
            if let edit = motion?.edit {
                let before = edit.before
                valueChanged = before.values[cell] != board.values[cell]
                let changes = edit.candidateChanges(at: cell, previous: frame.displayedMask(at: cell, on: before), current: mask)
                added = changes.added
                if fades.removed > 0, changes.removed != 0 || valueChanged && before.values[cell] != 0 {
                    let oldLegal = frame.general.showWrongValues ? before.legalMask(at: cell) : 511
                    if valueChanged && before.values[cell] != 0 {
                        paintValue(before, at: cell, legal: oldLegal, fade: fades.removed, live: false)
                    }
                    for digit in 1...9 where changes.removed & NativeBoardSnapshot.bit(UInt8(digit)) != 0 {
                        // A missing solution digit can still be visible as an error marker.
                        if board.values[cell] == 0 && frame.showCandidates && expected == UInt8(digit) { continue }
                        let wrong = oldLegal & NativeBoardSnapshot.bit(UInt8(digit)) == 0
                        paint(digit, at: cell, small: true, color: wrong ? wrongColor : candidateColor,
                              errorIndex: wrong ? 9 : nil, fade: fades.removed, live: false)
                    }
                }
            }
            if board.values[cell] != 0 {
                let legal = frame.general.showWrongValues && !board.fixed[cell] ? board.legalMask(at: cell) : 511
                paintValue(board, at: cell, legal: legal, fade: valueChanged ? fades.added : 1)
                if highlight.digitUnderline { filterUnderline(geometry.rect(cell), small: false) }
            } else if let digit = promoted[cell] {
                paint(digit, at: cell, small: false, color: visual.annotationColor(frame.palette))
            } else {
                var visible = mask & 511
                if frame.showCandidates, let expected, (1...9).contains(expected) {
                    visible |= NativeBoardSnapshot.bit(expected)
                }
                let legal = frame.general.showWrongValues && visible != 0 ? board.legalMask(at: cell) : 511
                while visible != 0 {
                    let digit = visible.trailingZeroBitCount + 1
                    let bit = UInt16(1) << (digit - 1)
                    visible &= ~bit
                    let atom = cell * 10 + digit
                    guard showsCandidate(atom) else { continue }
                    let isAlternative = projection.alternativeStarts.contains(atom)
                    if isAlternative {
                        let slot = geometry.rect(cell, digit: digit)
                        let alpha: CGFloat = frame.colorMode == .dark ? 0.27 : 0.18
                        let plate = slot.insetBy(dx: slot.width * 0.05, dy: slot.height * 0.05)
                        let corner = plate.width * 0.23
                        context.setFillColor(visual.annotationColor(frame.palette, alpha: alpha))
                        context.addPath(CGPath(roundedRect: plate, cornerWidth: corner, cornerHeight: corner, transform: nil))
                        context.fillPath()
                    }
                    let localizedDigit = highlight.digitMarks & bit != 0
                    if highlight.countMarks & bit != 0 || (localizedDigit && frame.onlySmallFilters) {
                        let rect = geometry.rect(cell, digit: digit).insetBy(dx: unit * 0.024, dy: unit * 0.024)
                        let color = highlight.count.flatMap { count in
                            localizedDigit ? nil : CandidateFilterColors.fill(forCount: count, mode: frame.colorMode)
                        } ?? filterColor
                        candidateBackground(rect, at: cell, digit: digit, color: color)
                    }
                    if let group = confirmedOwners[cell * 10 + digit] {
                        fillConfirmedRCC(cell * 10 + digit, group: group)
                    }
                    let wrong = conflicts.contains(atom) || legal & bit == 0
                    let missing = mask & bit == 0
                    let targetOpacity: CGFloat = faded.removed.contains(atom) ? 0.32 :
                        faded.peers.contains(atom) && !faded.protected.contains(atom) ? 0.45 : 1
                    let opacity = 1 - (1 - targetOpacity) * frame.inkPreviewAmount
                    let color = opacity == 1 ? (wrong ? wrongColor : missing ? deviationColor : isAlternative ? givenColor : candidateColor)
                        : visual.color(wrong ? "wrongValueColor" : missing ? "deviationColor" : "candidateColor", alpha: opacity)
                    let colorKuShade = frame.general.showColorKu ? opacity : 1
                    let base = frame.boxBaseAtoms.contains(atom) && !wrong && !missing
                    paint(digit, at: cell, small: true, color: base ? baseColor : color, errorIndex: wrong ? 9 : missing ? 10 : nil,
                          fade: (added & bit != 0 ? fades.added : 1) * colorKuShade, emphasized: emphasizedAtoms.contains(atom))
                    if localizedDigit && !frame.onlySmallFilters {
                        filterUnderline(geometry.rect(cell, digit: digit), small: true)
                    }
                }
            }
            if promoted[cell] == nil, highlight.countDots, let count = highlight.count {
                let occupied = (1...9).compactMap { digit -> CGRect? in
                    guard showsCandidate(cell * 10 + digit) else { return nil }
                    let marked = coloredCandidates.contains(cell * 10 + digit)
                    guard marked || mask & NativeBoardSnapshot.bit(UInt8(digit)) != 0 ||
                          (frame.showCandidates && expected == UInt8(digit)) else { return nil }
                    return marked || frame.general.showColorKu
                        ? geometry.rect(cell, digit: digit).insetBy(dx: unit * 0.037, dy: unit * 0.037)
                        : geometry.candidateInkBounds(cell, digit: digit)
                }
                context.setFillColor(CandidateFilterColors.dots(mode: frame.colorMode))
                for dot in countDotRects(count, in: geometry.rect(cell), occupied: occupied) {
                    context.fillEllipse(in: dot)
                }
            }
        }
        drawALSMarks(later: false)
        if let previous = frame.reviewBoard {
            let priorValue = rgb(0x606870, 0.5)
            let priorCandidate = rgb(0x606870, 0.55)
            let addedCandidate = rgb(0x3477B7)
            for cell in 0..<81 {
                if previous.values[cell] != 0 && previous.values[cell] != board.values[cell] {
                    values.draw(Int(previous.values[cell]), in: geometry.rect(cell), candidate: false, color: priorValue, context: context)
                }
                guard previous.values[cell] == 0 else { continue }
                let old = frame.showCandidates ? previous.candidates[cell] : previous.userCandidates[cell]
                let current = frame.showCandidates ? board.candidates[cell] : board.userCandidates[cell]
                var changes = (old ^ current) & 511
                while changes != 0 {
                    let digit = changes.trailingZeroBitCount + 1
                    let bit = UInt16(1) << (digit - 1)
                    changes &= ~bit
                    guard UInt8(digit) != board.values[cell], showsCandidate(cell * 10 + digit) else { continue }
                    if old & bit != 0 {
                        candidates.draw(digit, in: geometry.rect(cell, digit: digit), candidate: true, color: priorCandidate, context: context)
                    } else {
                        context.setStrokeColor(addedCandidate); context.setLineWidth(1)
                        context.strokeEllipse(in: geometry.rect(cell, digit: digit).insetBy(dx: 1, dy: 1))
                    }
                }
            }
        }
        let chainLayout: ChainLayout?
        if hasChains {
            chainLayout = chainLayoutCache?.layout(for: frame, geometry: geometry) ?? ChainLayout(frame, geometry: geometry)
        } else {
            chainLayoutCache?.clear()
            chainLayout = nil
        }
        // The exclusions apply only to arrow shafts, tips and halos. Separate clips
        // keep the overlap of a glyph box and a candidate circle excluded as well.
        let strokeClip: ChainStrokeClip? = protectsLinkDigits ? {
            let digits = CGMutablePath()
            digits.addRect(bounds)
            let inset = unit * 0.012
            for (id, rect) in digitProtection where id % 10 == 0 || digitProtection[id / 10 * 10] == nil {
                digits.addRect(rect.insetBy(dx: -inset, dy: -inset))
            }
            let rings = chainLayout?.rings ?? [:]
            let nodes: CGMutablePath? = rings.isEmpty ? nil : CGMutablePath()
            nodes?.addRect(bounds)
            let margin = unit * 0.008
            for (atom, ring) in rings where showsCandidate(atom) {
                nodes?.addEllipse(in: ring.insetBy(dx: -margin, dy: -margin))
            }
            return ChainStrokeClip(digits: digits, nodes: nodes)
        }() : nil
        if let strokeClip { captureChainClip?(strokeClip) }
        func drawChainStroke(_ draw: () -> Void) {
            context.saveGState()
            defer { context.restoreGState() }
            strokeClip?.apply(in: context)
            draw()
        }
        func overlay(later: Bool) {
            let visible: (AnnotationObject) -> Bool = { showsChainAnchor($0) && frame.later.contains($0) == later }
            if let chainLayout {
                drawChainStroke {
                    frame.page.chains.drawEdges(in: context, geometry: geometry, routed: chainLayout.routes,
                                                visual: visual, invalidRelations: frame.invalidChainRelations,
                                                hiddenEdge: hiddenChainEdge, visible: visible)
                }
            }
            ink.draw(
                in: context, geometry: geometry, ghosts: frame.erasedInk,
                group: frame.activeTool == .ink ? frame.palette : nil, board: board, visual: visual,
                candidateFontFactor: candidateFontFactor, include: { $0 != .cross },
                visible: { showsStationaryInk($0) && (frame.later.isEmpty || visible(.ink($0))) })
        }
        InkProofPreview.draw(frame.inkSources.filter(showsInkStroke), in: context, geometry: geometry, visual: visual,
                            candidateFontFactor: candidateFontFactor)
        overlay(later: false)
        for selected in selection {
            context.setStrokeColor(visual.color("aktCellColor"))
            context.setLineWidth(2)
            context.stroke(geometry.rect(selected).insetBy(dx: 2, dy: 2))
        }
        let diagrams = [frame.answerDiagram, frame.hintIllustration].compactMap { $0 }
        let alsGroups = diagrams.flatMap(\.alsGroups)
        if !alsGroups.isEmpty {
            drawALSGroups(alsGroups, geometry: geometry, colors: hint, in: context)
        }
        for (index, diagram) in diagrams.enumerated() {
            let markerScale = min(1, candidateFontFactor * 1.85 * visual.factors["hintBackFactor"]!)
            let radius = unit / 6 * (frame.general.showColorKu ? max(0.94, markerScale) : markerScale)
            for (atom, role) in diagram.candidates where showsCandidate(atom) {
                if let target = frame.answerDiagram?.candidates[atom],
                   (target == .deletion || target == .cannibalistic), role != target { continue }
                let cell = atom / 10, digit = atom % 10
                guard board.values[cell] == 0 else { continue }
                let mask = board.candidates[cell] | (diagram.usesPencilNotes ? board.userCandidates[cell] : 0)
                let present = mask & NativeBoardSnapshot.bit(UInt8(digit)) != 0
                let removed = !present && frame.showHistoricalRemovals && (role == .deletion || role == .cannibalistic)
                guard present || removed else { continue }
                let slot = geometry.rect(cell, digit: digit)
                let mark = CGRect(x: slot.midX - radius, y: slot.midY - radius, width: 2 * radius, height: 2 * radius)
                let colors = hint.pair(for: role)
                let fill = (diagram.isAuthored || diagram.isBoxProof) && role == .deletion ? rgb(0xeb0000) : colors.fill
                context.saveGState()
                if role == .context { context.setAlpha(0.4) }
                if removed {
                    context.setStrokeColor(fill)
                    context.setLineWidth(max(1.2, unit * 0.025))
                    context.strokeEllipse(in: mark)
                    context.setAlpha(0.45)
                } else {
                    context.setFillColor(fill)
                    if !alsGroups.isEmpty, role == .deletion || role == .cannibalistic {
                        context.addPath(CGPath(roundedRect: mark, cornerWidth: radius * 0.32,
                                               cornerHeight: radius * 0.32, transform: nil))
                        context.fillPath()
                    } else {
                        context.fillEllipse(in: mark)
                    }
                }
                if diagram.isAuthored {
                    candidates.draw(digit, in: slot, candidate: true, color: rgb(0xffffff), context: context)
                } else {
                    paint(digit, at: cell, small: true, color: colors.ink)
                }
                if diagram.marksRCC(atom, role: role) || frame.answerDiagram?.marksRCC(atom, role: role) == true {
                    context.setStrokeColor(hint.rccStroke)
                    context.setLineWidth(max(0.9, unit * 0.018))
                    context.strokeEllipse(in: mark.insetBy(dx: unit * 0.006, dy: unit * 0.006))
                }
                context.restoreGState()
            }
            if !diagram.links.isEmpty || !diagram.contextLinks.isEmpty {
                let focus = index == diagrams.count - 1 && frame.hintIllustration != nil ? hoveredHint : nil
                let existing = focus.flatMap { relation in
                    (relation.from.atoms + relation.to.atoms).allSatisfy(showsCandidate)
                        ? chainLayout?.route(matching: relation, in: frame.page.chains.paths) : nil
                }
                diagram.drawLinks(geometry: geometry, visual: visual, rccColor: hint.rccStroke,
                                  markerRadius: radius, in: context, showsCandidate: showsCandidate,
                                  focused: focus?.drawing, existingRoute: existing) { stroke in
                    drawChainStroke {
                        if let gaps = stroke.route.underpassMask(in: bounds) {
                            context.addPath(gaps)
                            context.clip(using: .evenOdd)
                        }
                        let highlight = BoardAnswerDiagram.LinkStroke(route: stroke.route, color: stroke.color,
                            width: max(stroke.width, unit * 0.026), dash: stroke.dash, arrowSize: stroke.arrowSize)
                        highlight.draw(in: context)
                    }
                    if let strokeClip { captureHintStroke?(stroke, strokeClip) }
                }
            }
        }
        if !frame.inkStartMergePreview.isEmpty {
            context.saveGState()
            context.setStrokeColor(visual.annotationColor(frame.palette))
            context.setLineWidth(max(1.3, geometry.unit * 0.02))
            context.setLineDash(phase: 0, lengths: [4, 2])
            for atom in frame.inkStartMergePreview where showsCandidate(atom) {
                let slot = geometry.rect(atom / 10, digit: atom % 10)
                context.strokeEllipse(in: slot.insetBy(dx: slot.width * 0.06, dy: slot.height * 0.06))
            }
            context.restoreGState()
        }
        for reference in frame.preview {
            if reference.diagram != nil { continue }
            let historical = frame.showHistoricalRemovals && reference.removal
            context.setStrokeColor(visual.color(reference.removal ? "hintCandidateDeleteColor" : "hintCandidateColor"))
            context.setLineWidth(2)
            context.setLineDash(phase: 0, lengths: [4, 2])
            for cell in reference.cells {
                if reference.digits == 0 {
                    context.stroke(geometry.rect(cell).insetBy(dx: 3, dy: 3))
                } else {
                    for digit in 1...9 where reference.digits & NativeBoardSnapshot.bit(UInt8(digit)) != 0 && showsCandidate(cell * 10 + digit) {
                        let slot = geometry.rect(cell, digit: digit)
                        let scale = min(1, visual.factors["candidateFontFactor"]! * 2.1 * visual.factors["hintBackFactor"]!)
                        let inset = slot.width * (1 - scale) / 2
                        let mark = slot.insetBy(dx: inset, dy: inset)
                        let role = frame.answerDiagram?.candidates[cell * 10 + digit] ?? (reference.removal ? .deletion : .premise)
                        let pair = hint.pair(for: role)
                        let present = board.candidates[cell] & NativeBoardSnapshot.bit(UInt8(digit)) != 0
                        let removed = historical && !present
                        // The applied frame keeps the deleted glyph as a ghost. Its hollow marker
                        // distinguishes the result from a live deletion proposal, including in ColorKu.
                        guard board.values[cell] == 0 && (present || removed) else { continue }
                        if frame.answerDiagram?.candidates[cell * 10 + digit] == nil && !removed {
                            candidateBackground(mark, at: cell, digit: digit, color: pair.fill)
                        }
                        if frame.answerDiagram?.candidates[cell * 10 + digit] == nil {
                            context.saveGState()
                            if removed { context.setAlpha(0.45) }
                            paint(digit, at: cell, small: true, color: pair.ink)
                            context.restoreGState()
                        }
                        context.setStrokeColor(pair.ink)
                        context.strokeEllipse(in: mark)
                        if reference.removal {
                            context.move(to: CGPoint(x: mark.minX, y: mark.maxY))
                            context.addLine(to: CGPoint(x: mark.maxX, y: mark.minY))
                            context.strokePath()
                        }
                    }
                }
            }
            context.setLineDash(phase: 0, lengths: [])
        }
        if !frame.later.isEmpty {
            drawMarks(digits: false, later: true)
            drawMarks(digits: true, later: true)
            drawBoxes(later: true)
            drawALSMarks(later: true)
            overlay(later: true)
        }
        drawALSPreview()
        if frame.activeTool == .boxes {
            context.saveGState()
            context.setLineWidth(max(1, geometry.unit * 0.022))
            for (group, atoms) in frame.page.boxes.candidateMarks.enumerated() {
                for atom in atoms where showsCandidate(atom) && manualALS[group]?.contains(atom) != true {
                    context.setStrokeColor(visual.alsRingColor(group, at: atom / 10))
                    let bounds = board.values[atom / 10] == 0 ? geometry.candidateInkBounds(atom / 10, digit: atom % 10)
                        : geometry.rect(atom / 10).insetBy(dx: geometry.unit * 0.12, dy: geometry.unit * 0.12)
                    context.strokeEllipse(in: bounds)
                }
            }
            if let preview = frame.boxStartPreview {
                let color = rgb(frame.colorMode == .dark ? 0x8AE5A4 : 0x25754A)
                context.setStrokeColor(color)
                context.setLineWidth(max(1.2, unit * 0.026))
                context.setLineCap(.round)
                context.setLineJoin(.round)
                for atom in preview.atoms where showsCandidate(atom) {
                    let cell = atom / 10, digit = atom % 10
                    let slot = geometry.rect(cell, digit: digit)
                    let r = slot.insetBy(dx: slot.width * 0.09, dy: slot.height * 0.09)
                    if frame.displayedMask(at: cell, on: board) & NativeBoardSnapshot.bit(UInt8(digit)) == 0 {
                        paint(digit, at: cell, small: true, color: candidateColor)
                    }
                    let arm = r.width * 0.22
                    for x in [r.minX, r.maxX] {
                        for y in [r.minY, r.maxY] {
                            context.move(to: CGPoint(x: x + (x == r.minX ? arm : -arm), y: y))
                            context.addLine(to: CGPoint(x: x, y: y))
                            context.addLine(to: CGPoint(x: x, y: y + (y == r.minY ? arm : -arm)))
                        }
                    }
                    if preview.kind == .cross {
                        context.move(to: r.origin)
                        context.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                        context.move(to: CGPoint(x: r.minX, y: r.maxY))
                        context.addLine(to: CGPoint(x: r.maxX, y: r.minY))
                    }
                    context.strokePath()
                }
            }
            context.restoreGState()
        }
        // Finish the candidate contours after all fills and digit repaints. The
        // active/preview contours sit outside these rings and use no stroke mask.
        if let chainLayout {
            frame.page.chains.drawCandidateRings(in: context, geometry: geometry, rings: chainLayout.rings,
                visual: visual, visible: { showsChainAnchor($0) && !frame.later.contains($0) })
            if !frame.later.isEmpty {
                frame.page.chains.drawCandidateRings(in: context, geometry: geometry, rings: chainLayout.rings,
                    visual: visual, visible: { showsChainAnchor($0) && frame.later.contains($0) })
            }
        }
        if frame.activeTool == .chain {
            AnnotationOverlay.chainCues(
                in: context, geometry: geometry, state: frame.page.chains, board: board,
                previews: chainPreviews, endpoint: frame.preciseEndpoint,
                rings: chainLayout?.rings ?? [:], visual: visual, inkTargets: frame.inkChainTargets)
        }
        // Candidate previews can repaint a digit. Finish with the X so both diagonals stay continuous.
        if !crossed.isEmpty || frame.erasedInk?.strokes.contains(where: { $0.kind == .cross }) == true {
            ink.draw(
                in: context, geometry: geometry, ghosts: frame.erasedInk,
                group: frame.activeTool == .ink ? frame.palette : nil, board: board, visual: visual,
                candidateFontFactor: candidateFontFactor, include: { $0 == .cross }, visible: showsStationaryInk)
        }
        drawInkStartMarkers(frame, geometry: geometry, visual: visual, in: context)
        if let delivery = frame.heldReturnPreview {
            drawHeldReturn(delivery.targets, geometry: geometry,
                           color: visual.hypothesisPreviewColor(frame.palette, over: visual.color("defaultCellColor")), in: context)
        }
        if let basis = inkLinkReview, basis.hasLiveEndpoints(on: board),
           let route = basis.reviewRoute(in: geometry) {
            let tint = visual.annotationColor(frame.palette, light: frame.colorMode == .dark, alpha: 0.92)
            if !hideInkReviewLink {
                drawChainStroke {
                    context.saveGState()
                    context.setStrokeColor(tint)
                    context.setLineWidth(max(1, unit * 0.017))
                    context.addPath(route.path)
                    context.strokePath()
                    context.setFillColor(tint)
                    context.addPath(route.authoredArrow(unit: unit))
                    context.fillPath()
                    context.restoreGState()
                }
            }
            context.saveGState()
            context.setStrokeColor(tint)
            context.setLineWidth(max(1, unit * 0.026))
            let radius = unit * 0.124
            for atom in basis.left + basis.right {
                let center = ChainToolNode.point(atom, geometry)
                context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                                 width: radius * 2, height: radius * 2))
            }
            context.restoreGState()
        }
        if let drag = drag, let last = drag.points.last, frame.activeTool != .ink || frame.erasing {
            if drag.rectangle {
                let changing = frame.activeTool == .chain && !frame.erasing
                let changeTint = frame.colorMode == .dark ? 0xC4A0F2 : 0x7542AC
                let tint = frame.erasing ? 0xB43643 : (changing ? changeTint : 0x175CD3)
                let outline = CGPath(roundedRect: drag.bounds, cornerWidth: 3, cornerHeight: 3, transform: nil)
                context.setFillColor(rgb(tint, 0.055))
                context.addPath(outline)
                context.fillPath()
                context.setStrokeColor(rgb(tint, 0.90))
                context.setLineCap(.round)
                context.setLineWidth(1.35)
                context.setLineDash(phase: 0, lengths: changing ? [7, 3, 1.2, 3] : [5, 3])
                context.addPath(outline)
                context.strokePath()
            } else {
                context.setLineWidth(1.5)
                context.setLineDash(phase: 0, lengths: [4, 3])
                context.setStrokeColor(rgb(0x175CD3))
                context.strokeEllipse(
                    in: CGRect(
                        x: last.x - drag.radius, y: last.y - drag.radius, width: 2 * drag.radius,
                        height: 2 * drag.radius))
            }
        }
        if let first = houseCells.first, let last = houseCells.last {
            let region = geometry.rect(first).union(geometry.rect(last)).insetBy(dx: 1, dy: 1)
            context.setLineDash(phase: 0, lengths: [])
            context.setStrokeColor(houseColor)
            context.setLineWidth(1.5)
            context.stroke(region)
        }
        if showsCoordinates {
            drawCoordinates(in: context, geometry: geometry, visual: visual, accent: houseColor,
                            active: frame.housePreview, hovered: hoveredCoordinate)
        }
    }

    static func countDotRects(_ count: Int, in cell: CGRect, occupied: [CGRect]) -> [CGRect] {
        let unit = cell.width
        let diameter = min(4.2, unit * 0.063)
        let pitch = diameter * 1.7
        let first = CGFloat(count - 1) * pitch / 2
        let bottom = cell.maxY - min(unit * 0.16, max(4.5, unit * 0.078))
        // Prefer the footer. If the lower-center candidate is occupying it,
        // keep the pips together and use the nearest clear lane.
        for y in [bottom, cell.minY + unit * 2 / 3, cell.minY + unit / 3] {
            for offset in [0.0, -0.23, 0.23] {
                let x = cell.midX + offset * unit
                let dots = (0..<count).map { index in
                    CGRect(x: x - first + CGFloat(index) * pitch - diameter / 2,
                           y: y - diameter / 2, width: diameter, height: diameter)
                }
                if !dots.contains(where: { dot in occupied.contains { $0.intersects(dot) } }) {
                    return dots
                }
            }
        }
        return []
    }

    private static func drawHeldReturn(_ targets: HeldReturnPreview.Targets, geometry: BoardGeometry,
                                       color: CGColor, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let unit = geometry.unit
        context.setStrokeColor(color)
        context.setLineWidth(max(1.4, unit * 0.026))
        context.setLineCap(.round)
        func mark(_ atom: Int, circle: Bool) {
            let r = geometry.candidateInkBounds(atom / 10, digit: atom % 10)
            if circle { context.strokeEllipse(in: r) }
            else {
                let x = r.insetBy(dx: r.width * 0.09, dy: r.height * 0.09)
                context.strokeLineSegments(between: [x.origin, CGPoint(x: x.maxX, y: x.maxY),
                    CGPoint(x: x.minX, y: x.maxY), CGPoint(x: x.maxX, y: x.minY)])
            }
        }
        switch targets {
        case .marks(let facts):
            for fact in facts { mark(fact.atom, circle: fact.truth) }
        case .condition(let starts, let facts):
            for fact in facts.union(starts) { mark(fact.atom, circle: fact.truth) }
            context.setLineWidth(max(1, unit * 0.013))
            context.setLineDash(phase: 0, lengths: [unit * 0.036, unit * 0.029])
            for start in starts {
                context.stroke(geometry.rect(start.atom / 10, digit: start.atom % 10).insetBy(dx: 1, dy: 1))
            }
        case .edge(let basis):
            if let route = basis.reviewRoute(in: geometry) {
                if !basis.strong { context.setLineDash(phase: 0, lengths: [unit * 0.07, unit * 0.045]) }
                context.addPath(route.path)
                context.strokePath()
                context.setLineDash(phase: 0, lengths: [])
            }
            for atom in basis.left + basis.right { mark(atom, circle: true) }
        }
    }

    private static func drawHypothesisPalaces(group: Int, geometry: BoardGeometry, lineWidth: CGFloat,
                                              visual: NativeBoardAppearance, in context: CGContext) {
        let grid = geometry.grid
        context.saveGState()
        context.clip(to: grid.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
        let cellColor = visual.color("defaultCellColor")
        let background = cellColor.copy(alpha: 1) ?? cellColor
        let scale = min(1, geometry.unit / 26)
        let backing = max(5 * scale, geometry.gap + lineWidth + 1)
        let borders = (1...2).map { CGFloat($0) * (3 * geometry.unit + geometry.gap) - geometry.gap / 2 }
        context.setFillColor(background)
        for offset in borders {
            context.fill(CGRect(x: grid.minX + offset - backing / 2, y: grid.minY, width: backing, height: grid.height))
            context.fill(CGRect(x: grid.minX, y: grid.minY + offset - backing / 2, width: grid.width, height: backing))
        }
        context.setStrokeColor(visual.hypothesisPreviewColor(group, over: background))
        for (offset, width, pattern): (CGFloat, CGFloat, [CGFloat]) in [(-1.6, 1.2, []), (1.4, 1.8, [5, 3])] {
            context.setLineWidth(width * scale)
            context.setLineDash(phase: 0, lengths: pattern.map { $0 * scale })
            var lines: [CGPoint] = []
            for border in borders {
                let x = grid.minX + border + offset * scale
                let y = grid.minY + border + offset * scale
                lines += [CGPoint(x: x, y: grid.minY), CGPoint(x: x, y: grid.maxY),
                          CGPoint(x: grid.minX, y: y), CGPoint(x: grid.maxX, y: y)]
            }
            context.strokeLineSegments(between: lines)
        }
        context.restoreGState()
    }

    private static func drawInkStartMarkers(_ frame: BoardFrame, geometry: BoardGeometry,
                                            visual: NativeBoardAppearance, in context: CGContext) {
        let starts = frame.inkStartMarkers
        guard !starts.isEmpty, let fills = frame.inkProjection?.fills else { return }
        let unit = geometry.unit
        let size = max(4, min(10, unit * 0.12))
        let font = CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
        let dark = frame.colorMode == .dark
        for (cell, markers) in starts {
            guard let fill = fills[cell] else { continue }
            let slot = geometry.rect(cell)
            let y = slot.maxY - unit * 0.10
            for (index, marker) in markers.enumerated() {
                let x = slot.minX + unit * (0.10 + CGFloat(index) * 0.10)
                let tint = visual.annotationColor(marker.group, light: dark, alpha: 0.72)
                context.saveGState()
                if marker.digit == fill {
                    let radius = min(2, unit * 0.025)
                    context.setStrokeColor(tint)
                    context.setLineWidth(min(0.75, radius * 0.42))
                    context.strokeEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
                } else {
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(marker.digit), attributes: [
                        .init(kCTFontAttributeName as String): font,
                        .init(kCTForegroundColorAttributeName as String): tint
                    ]))
                    let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                    context.translateBy(x: x - ink.midX, y: y + ink.midY)
                    context.scaleBy(x: 1, y: -1)
                    context.textMatrix = .identity
                    context.textPosition = .zero
                    CTLineDraw(line, context)
                }
                context.restoreGState()
            }
        }
    }

    private static func drawALSGroups(_ groups: [BoardAnswerDiagram.ALSGroup], geometry: BoardGeometry,
                                      colors: BoardHintColors, in context: CGContext) {
        let unit = geometry.unit
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, max(6, unit * 0.14), nil)
        var outlines = [Int: Int]()
        var drawn = Set<Int>()
        context.saveGState()
        defer { context.restoreGState() }
        for group in groups where drawn.insert(group.index).inserted {
            let pair = colors.pair(for: .als(group.index))
            context.setStrokeColor(pair.ink)
            context.setLineWidth(max(0.9, unit * 0.016))
            context.setLineJoin(.round)
            func inset(_ cell: Int) -> CGFloat { unit * (0.022 + 0.028 * CGFloat(min(4, outlines[cell, default: 0]))) }
            for cell in group.cells {
                let frame = geometry.rect(cell).insetBy(dx: inset(cell), dy: inset(cell))
                context.addPath(CGPath(roundedRect: frame, cornerWidth: unit * 0.037,
                                       cornerHeight: unit * 0.037, transform: nil))
            }
            context.strokePath()
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(group.index + 1), attributes: [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): pair.ink
            ]))
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            for start in BoxToolState.componentStarts(Set(group.cells)).sorted() {
                let cell = geometry.rect(start)
                let x = cell.minX + unit * (outlines[start, default: 0].isMultiple(of: 2) ? 0.33 : 0.67)
                let y = cell.minY + inset(start)
                let badge = CGRect(x: x - (ink.width + 6) / 2, y: y - (ink.height + 4) / 2,
                                   width: ink.width + 6, height: ink.height + 4)
                context.setFillColor(pair.fill)
                context.addPath(CGPath(roundedRect: badge, cornerWidth: 3, cornerHeight: 3, transform: nil))
                context.fillPath()
                context.saveGState()
                context.translateBy(x: x - ink.midX, y: y + ink.midY)
                context.scaleBy(x: 1, y: -1)
                context.textMatrix = .identity
                context.textPosition = .zero
                CTLineDraw(line, context)
                context.restoreGState()
            }
            for cell in group.cells { outlines[cell, default: 0] += 1 }
        }
    }

    private static func drawCoordinates(in context: CGContext, geometry: BoardGeometry, visual: NativeBoardAppearance,
                                        accent: CGColor, active: BoardHouse?, hovered: BoardHouse?) {
        let size = min(10, max(6, geometry.unit * 0.17))
        let font = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let muted = visual.color("candidateColor")
        let axes = (0..<9).flatMap { [BoardHouse(.row, index: $0), BoardHouse(.column, index: $0)] }
        for house in axes + (active.map { $0.kind == .box ? [$0] : [] } ?? []) {
            let rect = geometry.coordinateRect(house)
            let emphasized = house == active || house == hovered
            let text = NSAttributedString(string: house.label, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): emphasized ? accent : muted
            ])
            let line = CTLineCreateWithAttributedString(text)
            let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            if emphasized {
                let width = min(rect.width, ceil(ink.width) + 6)
                let height = min(rect.height, ceil(ink.height) + 5)
                let badge = CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
                context.setFillColor(accent.copy(alpha: house == active ? 0.20 : 0.10) ?? accent)
                context.addPath(CGPath(roundedRect: badge, cornerWidth: 3, cornerHeight: 3, transform: nil))
                context.fillPath()
            }
            context.saveGState()
            context.translateBy(x: rect.midX - ink.midX, y: rect.midY + ink.midY)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    static func png(_ frame: BoardFrame, size: Int = 900) throws -> Data {
        guard (32...4096).contains(size),
            let context = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        context.translateBy(x: 0, y: CGFloat(size))
        context.scaleBy(x: 1, y: -1)
        draw(frame, drag: nil, in: context, bounds: CGRect(x: 0, y: 0, width: size, height: size))
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
