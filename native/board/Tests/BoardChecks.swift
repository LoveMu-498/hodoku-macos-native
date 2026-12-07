import AppKit
import ImageIO

private struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func check(_ okay: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !okay() { throw Failure(message: message) }
}

#if !COMBINED_BOARD_CHECKS
@main
#endif
enum BoardChecks {
    private static let geometry = BoardGeometry(bounds: CGRect(x: 0, y: 0, width: 920, height: 920))
    private static func point(_ cell: Int, _ digit: Int = 0) -> CGPoint {
        let rect = geometry.rect(cell, digit: digit)
        return CGPoint(x: rect.midX, y: rect.midY)
    }
    private static func model(_ directory: URL) -> NativeBoardModel {
        NativeBoardModel(directory: directory, automaticTimers: false, doubleClickMillis: 200)
    }
    private static func click(_ m: NativeBoardModel, _ p: CGPoint, _ at: Int, _ button: BoardButton = .left) {
        m.press(p, button: button, modifiers: [], at: at, geometry: geometry)
        m.release(p, button: button, at: at + 1, geometry: geometry)
    }
    private static func has(_ m: NativeBoardModel, _ cell: Int, _ digit: Int = 0) -> Bool {
        m.progress.current.marks.contains { $0.cell == cell && $0.digit == digit }
    }

    static func main() throws {
        guard let supplied = ProcessInfo.processInfo.environment["HODOKU_NATIVE_DATA_DIR"], !supplied.isEmpty else {
            throw Failure(message: "Run with HODOKU_NATIVE_DATA_DIR set to an isolated test directory.")
        }
        let base = URL(fileURLWithPath: supplied, isDirectory: true)
        let scratch = base.appendingPathComponent("board-checks-" + UUID().uuidString, isDirectory: true)
        print("temporary board fixtures: \(scratch.path); remove after test")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try gestures(scratch.appendingPathComponent("input"))
        try rapidChain(scratch.appendingPathComponent("rapid-chain"))
        try chainPreviewStart(scratch.appendingPathComponent("chain-preview-start"))
        try chainPaintingOrder()
        try editing(scratch.appendingPathComponent("edits"))
        try reading(scratch.appendingPathComponent("reading"))
        try asyncRequests(scratch.appendingPathComponent("async"))
        try filteredBoxHints(scratch.appendingPathComponent("filtered-boxes"))
        try confirmDisplayedAnswer(scratch.appendingPathComponent("displayed-answer"))
        try progressiveChainReading(scratch.appendingPathComponent("chain-reading"))
        try hoveredChainRoutes()
        try progressiveProofFamilies()
        try sueDeCoqCellHints(scratch.appendingPathComponent("sue-de-coq"))
        try alsAnswerPreview()
        try hypothesisPalacePainting()
        try markedALSReplay(scratch.appendingPathComponent("marked-als-replay"))
        try inkAnswer(scratch.appendingPathComponent("ink-answer"))
        try deletionReading(scratch.appendingPathComponent("deletion"))
        try saving(scratch.appendingPathComponent("saves"))
        try protectLegacy(scratch.appendingPathComponent("Application Support"))
        print("PASS native board: pointer arbitration, tool histories, four arrays, hint lifecycle, frozen PNG, isolated save, retry and concurrent edits")
    }

    static func rapidChain(_ directory: URL) throws {
        let m = model(directory)
        var board = NativeBoardSnapshot.blank
        board.candidates = Array(repeating: 511, count: 81)
        try m.installGame(BoardProgress(current: BoardPage(board: board)))
        m.chooseTool(.chain)
        for (offset, cell) in [1, 4, 7, 10].enumerated() {
            click(m, point(cell, 5), 1000 + offset * 30)
        }
        try check(m.progress.current.chains.paths.first?.nodes.map(\.atoms) == [[15], [45], [75], [105]] &&
                  m.progress.current.chains.paths.first?.edges.map(\.strong) == [true, false, true],
                  "distinct candidate clicks within the double-click window stay in order")
        m.chainAction("back")
        try check(m.progress.current.chains.paths.first?.nodes.last?.atoms == [75], "Backspace only removes the newest edge")
        m.escape()
        try check(m.progress.current.chains.paths.isEmpty && m.progress.current.board == board,
                  "Escape removes the active chain without changing the puzzle")
        print("PASS rapid distinct-candidate input, Backspace and Escape")
    }

    static func chainPreviewStart(_ directory: URL) throws {
        let m = model(directory)
        var board = NativeBoardSnapshot.blank
        board.candidates[32] = 68
        board.candidates[31] = 324
        board.candidates[0] = 511
        try m.installGame(BoardProgress(current: BoardPage(board: board)))
        m.chooseTool(.chain)
        m.setPreview("option", down: true)
        click(m, point(32, 3), 1000)
        try check(m.progress.current.chains.paths.first?.nodes.first?.atoms == [323] &&
                  m.frame.chainRelations.keys.contains(where: { $0.atoms == [327] }),
                  "Option preview with an empty chain accepts a regular candidate as a start and lists its connections")
        click(m, point(32, 7), 1050)
        try check(m.progress.current.chains.paths.first?.edges.first?.strong == true,
                  "a bivalue strong continuation works without leaving preview")
        m.setPreview("middle", down: true)
        m.reconcileChainPreviewForPointer(optionDown: false, middleDown: true)
        try check(m.hasHeldPreview && !m.hasOptionPreview, "releasing Option retains a genuinely held middle button")
        m.reconcileChainPreviewForPointer(optionDown: false, middleDown: false)
        try check(!m.hasHeldPreview, "a missed middle release cannot trap the next board click in preview")
        click(m, point(0, 1), 1350)
        try check(m.progress.current.chains.paths.first?.nodes.last?.atoms == [1],
                  "normal free-chain input resumes immediately after releasing preview")
        print("PASS empty held chain start, valid continuation and stale preview release")
    }

    static func chainPaintingOrder() throws {
        let scale = 2, size = 630
        let width = size * scale
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let geometry = BoardGeometry(bounds: bounds, separatedBoxes: false)
        var board = NativeBoardSnapshot.blank
        board.candidates = Array(repeating: 0, count: 81)
        // Nearby endpoints from the report, including the 8 where a corner of the
        // glyph's rectangle reached outside the compact circle.
        let atoms = [399, 494, 498, 583, 595, 581, 483, 489]
        for atom in atoms { board.candidates[atom / 10] |= NativeBoardSnapshot.bit(UInt8(atom % 10)) }
        var page = BoardPage(board: board)
        page.chains.paths = [
            .init(nodes: atoms.prefix(5).map { .init(atoms: [$0], color: 0) },
                  edges: [false, true, false, true].map { .init(strong: $0, color: 0) }, closed: false),
            .init(nodes: [399, 581].map { .init(atoms: [$0], color: 0) },
                  edges: [.init(strong: true, color: 0)], closed: false)
        ]
        let rings = page.chains.candidateRings(geometry, board: board)
        func draw(_ paint: (CGContext) -> Void) throws -> [UInt8] {
            guard let context = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8,
                bytesPerRow: 4 * width, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let bytes = context.data else {
                throw Failure(message: "Could not allocate chain layer bitmap")
            }
            context.translateBy(x: 0, y: CGFloat(width))
            context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            paint(context)
            return Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: width * width * 4))
        }
        func ringPoints(_ atom: Int) -> [CGPoint] {
            let ring = rings[atom]!
            return (0..<72).map { sample in
                let angle = CGFloat(sample) * .pi / 36
                return CGPoint(x: ring.midX + cos(angle) * ring.width / 2, y: ring.midY + sin(angle) * ring.height / 2)
            }
        }
        func ringVisible(at p: CGPoint, in bitmap: [UInt8], color: [CGFloat]) -> Bool {
            let x = Int(p.x * CGFloat(scale)), y = Int(p.y * CGFloat(scale))
            return (-1...1).contains { dy in
                (-1...1).contains { dx in
                    let offset = ((y + dy) * width + x + dx) * 4
                    return (0..<3).reduce(0) { distance, channel in
                        distance + abs(CGFloat(bitmap[offset + channel]) / 255 - color[channel])
                    } < 0.24
                }
            }
        }
        for mode in [BoardColorMode.light, .dark] {
            var frame = BoardFrame(page: page, colorMode: mode)
            frame.general.drawMode = 1
            frame.activeTool = .chain
            frame.visual.factors["candidateFontFactor"] = 0.28
            let color = frame.visual.rendered(mode).annotationColor(0).components!
            var strokeClip: BoardPainter.ChainStrokeClip?
            let normal = try draw {
                BoardPainter.draw(frame, drag: nil, in: $0, bounds: bounds, captureChainClip: { strokeClip = $0 })
            }
            guard let strokeClip else { throw Failure(message: "Missing animation stroke clip") }
            let circle = ringPoints(498)
            let oldGaps = circle.filter { !strokeClip.digits.contains($0, using: .evenOdd) }
            try check(!oldGaps.isEmpty, "fixture must reach the rectangular digit exclusion")
            try check(oldGaps.allSatisfy { ringVisible(at: $0, in: normal, color: color) },
                      "digit exclusion cuts the compact chain ring in \(mode)")
            let hiddenEdge = try draw {
                BoardPainter.draw(frame, drag: nil, in: $0, bounds: bounds, hiddenChainEdge: .init(path: 0, edge: 2))
            }
            try check(circle.allSatisfy { ringVisible(at: $0, in: hiddenEdge, color: color) },
                      "the backing ring must be intact while its outgoing arrow is animated")
            let ring = rings[498]!
            let center = CGPoint(x: ring.midX, y: ring.midY)
            try check(strokeClip.nodes?.contains(center, using: .evenOdd) == false &&
                      !strokeClip.digits.contains(center, using: .evenOdd),
                      "the animation must exclude both the node and digit at their overlap")

            frame.hintIllustration = .init(illustrating: [498: .deletion])
            frame.later = [.chainNode([494])]
            let hint = try draw { BoardPainter.draw(frame, drag: nil, in: $0, bounds: bounds) }
            try check(circle.allSatisfy { ringVisible(at: $0, in: hint, color: color) },
                      "answer highlight must stay under the original chain ring")
        }
        let replay = try NativeReplayFrame.capture(.init(page: page), kind: "manual", label: "Chain")
        let redrawn = try draw { ReplayExchangePainter.draw(replay, in: bounds, context: $0) }
        let defaultColor = NativeBoardAppearance().annotationColor(0).components!
        try check(ringPoints(498).allSatisfy { ringVisible(at: $0, in: redrawn, color: defaultColor) },
                  "native replay redraw must keep a full compact ring")
        print("PASS compact chain rings over digit exclusions and answer fills, animation backing and replay redraw")
    }

    static func hypothesisPalacePainting() throws {
        let size = 470, scale = 2
        let width = size * scale
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        func bitmap(_ frame: BoardFrame) throws -> [UInt32] {
            guard let context = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8,
                bytesPerRow: 4 * width, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let bytes = context.data else {
                throw Failure(message: "Cannot allocate hypothesis palace bitmap")
            }
            context.translateBy(x: 0, y: CGFloat(width))
            context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            BoardPainter.draw(frame, drag: nil, in: context, bounds: bounds, showsCoordinates: true)
            return Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt32.self), count: width * width))
        }
        let board = try alsScreenshotBoard()
        for mode in [BoardColorMode.light, .dark] {
            for drawMode in 0...1 {
                var frame = BoardFrame(page: BoardPage(board: board), colorMode: mode)
                frame.general.drawMode = drawMode
                let geometry = BoardGeometry(bounds: bounds, separatedBoxes: drawMode == 0, showsCoordinates: true)
                let original = try bitmap(frame)
                frame.hypothesisPalaceGroup = 1
                let borrowed = try bitmap(frame)
                let centers = (1...2).map {
                    geometry.grid.minX + CGFloat($0) * (3 * geometry.unit + geometry.gap) - geometry.gap / 2
                }
                let allowance = geometry.gap / 2 + 3
                let affected = Set((0..<width).filter { pixel in
                    centers.contains { abs($0 - (CGFloat(pixel) + 0.5) / CGFloat(scale)) < allowance }
                })
                try check(original.indices.allSatisfy { i in
                    original[i] == borrowed[i] || affected.contains(i % width) || affected.contains(i / width)
                }, "Hypothesis styling must affect only the four inner palace lines in \(mode) mode \(drawMode)")
                let span = Int((geometry.grid.minY + 8) * CGFloat(scale))..<Int((geometry.grid.minY + 33) * CGFloat(scale))
                for center in centers {
                    let solid = Int((center - 1.6) * CGFloat(scale))
                    let dashed = Int((center + 1.4) * CGFloat(scale))
                    for index in [{ (x: Int, y: Int) in y * width + x }, { (x: Int, y: Int) in x * width + y }] {
                        let solidPixels = span.map { borrowed[index(solid, $0)] }
                        let dashPixels = span.map { borrowed[index(dashed, $0)] }
                        try check(Set(solidPixels).count == 1 && Set(dashPixels).count > 1 && solidPixels != dashPixels,
                                  "Each palace border has a solid and a dashed rule in \(mode) mode \(drawMode)")
                    }
                }
            }
        }
        print("PASS hypothesis palace styling: isolated inner solid/dashed rules in light and dark with both grid styles")
    }

    static func alsScreenshotBoard() throws -> NativeBoardSnapshot {
        let source = try String(contentsOfFile: "native/board/verification/als-xz-position.txt", encoding: .utf8)
        let tokens = source.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }
            .flatMap { $0.split(whereSeparator: \.isWhitespace) }
        let values: [UInt8] = tokens.map {
            $0.first == "+" || $0.first == "g" ? UInt8($0.dropFirst())! : 0
        }
        let masks = tokens.map { token in
            token.first == "+" || token.first == "g" ? UInt16(0)
                : token.reduce(UInt16(0)) { $0 | NativeBoardSnapshot.bit(UInt8(String($1))!) }
        }
        return NativeBoardSnapshot(values: values, fixed: tokens.map { $0.first == "g" },
                                   candidates: masks, userCandidates: Array(repeating: 0, count: 81))
    }

    private static func markedALSReplay(_ directory: URL) throws {
        let board = try alsScreenshotBoard()
        var boxes = BoxToolState()
        boxes.groups[0] = [65, 66]
        boxes.groups[1] = [13, 22, 31, 58, 67]
        boxes.groups[2] = [66]
        for (cell, digit, group) in [(66, 1, 0), (66, 4, 0), (58, 1, 1), (67, 4, 1)] {
            boxes.editCandidate(cell: cell, digit: digit, group: group, erase: false, board: board)
        }
        let named = try NativeFineHints.markedALS(
            boxes.groups, marks: [1, 0, 0, 0, 0, 0], board: board, config: .standard, cancelled: { false })
        try check(named?.logical?.alsRestrictions(on: board).contains { restriction in
            restriction.digits.contains(1) && [restriction.from, restriction.to].contains {
                named?.logical?.alsCells[$0] == [66]
            }
        } == true, "a named ALS proof can complete a verified restricted common from one marked side")

        var disconnected = boxes
        disconnected.groups[2] = [13, 22]
        disconnected.groups[3] = [58]
        disconnected.editCandidate(cell: 13, digit: 3, group: 2, erase: false, board: board)
        disconnected.editCandidate(cell: 58, digit: 3, group: 3, erase: false, board: board)
        try check(try NativeFineHints.markedALS(
            disconnected.groups, marks: disconnected.alsMarkMasks, board: board,
            config: .standard, cancelled: { false }) == nil, "independent marked RCC components cannot be matched separately")

        var xz = NativeSolverConfig.standard
        xz.rules = xz.rules.filter { $0.kind == "ALS_XZ" }
        var wrong = boxes
        wrong.editCandidate(cell: 22, digit: 6, group: 1, erase: false, board: board)
        try check(try NativeFineHints.markedALS(
            wrong.groups, marks: wrong.alsMarkMasks, board: board, config: xz, cancelled: { false }) == nil,
            "a connected ALS-XZ proof cannot count a deletion digit as marked RCC evidence")
        let model = model(directory)
        try model.installGame(BoardProgress(current: BoardPage(board: board, boxes: boxes)))
        model.chooseTool(.boxes)
        let original = model.progress
        let frames = model.recorder.document.frames
        let deletes = [46, 49, 246, 499]
        var expected = board
        for atom in deletes { expected.candidates[atom / 10] &= ~NativeBoardSnapshot.bit(UInt8(atom % 10)) }
        model.enterBoardKey()
        try awaitHint(model)
        guard let stale = model.reading?.id else { throw Failure(message: "marked ALS did not preview") }
        try check(model.reading?.isFinal == true && model.progress == original && model.recorder.document.frames == frames,
                  "first Enter previews the marked ALS without changing the board or replay")
        model.clearAnnotations(all: false)
        try check(!model.applyHint(id: stale) && model.progress.current.board == board,
                  "clearing the marked proof source retires its confirmation")
        model.history(redo: false)
        model.enterBoardKey()
        try awaitHint(model)
        model.enterBoardKey()
        let operation = Array(model.recorder.document.frames.dropFirst(frames.count))
        try check(model.progress.current.board == expected && model.progress.current.boxes.footprint == [66] &&
                    model.progress.current.boxes.groups[2] == [66] &&
                    model.progress.current.boxes.alsMarkMasks.allSatisfy { $0 == 0 },
                  "confirmation removes exact candidates and the participating annotations")
        try check(operation.map(\.kind) == ["authored-input", "authored-result", "authored-apply"] &&
                    Set(operation.map(\.operationID)).count == 1 && operation[0].page.boxes == boxes &&
                    operation[1].board == board && operation[1].text.contains("RCC") && operation[2].board == expected &&
                    operation[2].text == operation[1].text && operation.allSatisfy { $0.previewPNG != nil },
                  "replay records the original marks, exact proof, and applied deletions in one operation")
        let saved = try JSONEncoder().encode(model.recorder.document)
        let loaded = try JSONDecoder().decode(NativeReplayDocument.self, from: saved)
        try loaded.validateNativeRecording()
        try check(loaded == model.recorder.document, "native replay round-trips ALS evidence")
    }

    private static func alsAnswerPreview() throws {
        let board = try alsScreenshotBoard()
        let catalogue = try NativeLogicalEngine.rate(board, only: "ALS_XZ", catalogue: true, cancelled: { false })
        let cuts: Set<Int> = [46, 49, 246, 499]
        guard let proof = catalogue.steps.first(where: {
            $0.alsCells == [[66], [13, 22, 31, 58, 67]] &&
                Set($0.deletes.map { $0.cell * 10 + Int($0.digit) }) == cuts
        }) else { throw Failure(message: "No ALS-XZ matching the screenshot proof") }
        let reading = NativeHintReading(step: proof.hint(), source: board)
        let answer = reading.answerDiagram
        let rcc: Set<Int> = [581, 661, 664, 671, 674]
        try check(answer.alsGroups.map(\.cells) == proof.alsCells && answer.alsSummary == "ALS 2 组　RCC 1、4",
                  "Both ALS groups and both RCC digits must be visible")
        try check(answer.rccCandidates == rcc &&
                    rcc.allSatisfy { atom in
                        guard let role = answer.candidates[atom], case .als = role else { return false }
                        return answer.marksRCC(atom, role: role)
                    }, "RCCs must keep both their group and ring")
        try check(Set(answer.candidates.filter { $0.value == .deletion || $0.value == .cannibalistic }.keys) == cuts &&
                    cuts.allSatisfy { !answer.marksRCC($0, role: .deletion) },
                  "Only the four solver targets may use deletion styling")
        let restrictions = reading.stages.filter { $0.title == "受限公共候选" }
        try check(restrictions.count == 2 && restrictions.allSatisfy { stage in
            stage.references.contains { $0.diagram?.links.contains { $0.isALSRestriction } == true }
        }, "RCC hover must use the same proof and distinguish its weak links")

        func luminance(_ color: CGColor) -> CGFloat {
            let rgb = color.components!.prefix(3).map {
                $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
        }
        func contrast(_ foreground: CGColor, _ background: CGColor) -> CGFloat {
            let a = luminance(foreground), b = luminance(background)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        for mode in [BoardColorMode.light, .dark] {
            let visual = NativeBoardAppearance().rendered(mode)
            let palette = BoardHintColors(visual: visual, mode: mode)
            let groups = (0..<4).map { palette.pair(for: .als($0)) }
            let badge = palette.pair(for: .restrictedCommon)
            let digits = (groups + [badge, palette.pair(for: .deletion)]).map { contrast($0.ink, $0.fill) }.min()!
            let outlines = groups.flatMap { group in
                ["defaultCellColor", "alternateCellColor"].map { contrast(group.ink, visual.color($0)) }
            }.min()!
            let rings = (groups.map(\.fill) + [visual.color("defaultCellColor"), visual.color("alternateCellColor")])
                .map { contrast(palette.rccStroke, $0) }.min()!
            try check(digits >= 4.5 && outlines >= 3 && rings >= 3, "ALS contrast for \(mode): \(digits), \(outlines), \(rings)")
            print(String(format: "ALS %@: digit %.2f:1, board outline %.2f:1, RCC ring %.2f:1",
                         String(describing: mode), digits, outlines, rings))
        }
    }

    private static func hoveredChainRoutes() throws {
        var board = try alsScreenshotBoard()
        let adjusted: [(Int, [UInt8])] = [(41, [6, 8]), (49, [4, 8]), (67, [4, 7]), (73, [3, 5, 7]), (77, [6, 7])]
        for (cell, digits) in adjusted {
            board.candidates[cell] = digits.reduce(0) { $0 | NativeBoardSnapshot.bit($1) }
        }
        let proofs = try NativeLogicalEngine.rate(board, only: "CONTINUOUS_NICE_LOOP", catalogue: true, cancelled: { false }).steps
        guard let proof = proofs.first,
              let link = proof.stages(board).first?.references.compactMap(\.relation).first,
              link.text == "R1C5(1)＝R7C5(1)" else {
            throw Failure(message: "Continuous Nice Loop fixture did not expose the expected strong link")
        }
        let stage = proof.stages(board)[0]
        guard let hit = stage.relationLinks.first else { throw Failure(message: "Missing full link hit range") }
        try check((stage.text as NSString).substring(with: hit.0) == link.text &&
                  stage.references[hit.1].relation == link, "the whole expression must identify the decoded relation")
        let reference = stage.references[hit.1]
        var frame = BoardFrame(page: BoardPage(board: board), preview: [reference], hintIllustration: reference.diagram)
        guard let context = CGContext(data: nil, width: 920, height: 920, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure(message: "Missing chain render context")
        }
        func renderedStroke() throws -> BoardAnswerDiagram.LinkStroke {
            var result: BoardAnswerDiagram.LinkStroke?
            BoardPainter.draw(frame, drag: nil, in: context, bounds: geometry.bounds, hoveredHint: link,
                              captureHintStroke: { stroke, _ in result = stroke })
            guard let result else { throw Failure(message: "No drawable hovered relation") }
            return result
        }
        let preview = try renderedStroke()
        try check(preview.dash.isEmpty, "the temporary strong edge uses a solid stroke")
        let a = ChainToolNode(atoms: link.from.atoms, color: 0)
        let b = ChainToolNode(atoms: link.to.atoms, color: 0)
        frame.page.chains.paths = [.init(nodes: [b, a], edges: [.init(strong: true, color: 0)], closed: false)]
        let layout = BoardPainter.ChainLayout(frame, geometry: geometry)
        guard let originalRoute = layout.routes[0][0] else { throw Failure(message: "No authored route") }
        let reused = try renderedStroke()
        try check(reused.route.start == originalRoute.start && reused.route.end == originalRoute.end,
                  "the highlight follows the saved strong edge in its existing direction")
        frame.page.chains.paths[0].edges[0].strong = false
        let mismatched = try renderedStroke()
        try check(mismatched.route.start == preview.route.start && mismatched.route.end == preview.route.end &&
                  mismatched.dash.isEmpty, "a weak annotation must not stand in for the strong proof")
        print("PASS full proof expression, temporary route, and reverse authored chain matched by strength")
    }

    private static func progressiveChainReading(_ directory: URL) throws {
        let fixtures = try String(contentsOfFile: "native/board/Tests/HintPerformanceCases.tsv", encoding: .utf8)
        guard let line = fixtures.split(separator: "\n").first(where: { $0.hasPrefix("chain\t") }) else {
            throw Failure(message: "Missing frozen chain fixture")
        }
        let fields = line.split(separator: "\t")
        let values = fields[2].utf8.map { $0 - 48 }
        let bytes = Array(Data(base64Encoded: String(fields[3]))!)
        let masks = (0..<81).map { UInt16(bytes[$0 * 2]) << 8 | UInt16(bytes[$0 * 2 + 1]) }
        let board = NativeBoardSnapshot(values: values, fixed: values.map { $0 != 0 }, candidates: masks,
                                        userCandidates: Array(repeating: 0, count: 81))
        let tokens = fields[5].split(separator: "|")
        let nodes = tokens[2].split(separator: "/").map { ChainToolNode(atoms: [Int($0)!], color: 0) }
        let edges = tokens[3].map { ChainToolEdge(strong: $0 == "1", color: 0) }
        func authored(_ nodes: [ChainToolNode], _ edges: [ChainToolEdge]) -> ChainToolState {
            .init(paths: [.init(nodes: nodes, edges: edges, closed: false)], active: nil)
        }
        var config = NativeSolverConfig.standard
        config.rules = config.rules.filter { $0.kind == "X_CHAIN" }.map {
            var rule = $0
            rule.allEnabled = true
            return rule
        }
        guard let full = NativeFineChain(authored: authored(nodes, edges), board: board),
              let expected = try NativeFineHints.lookup(.chain(full), board: board, config: config, cancelled: { false }),
              let proof = expected.logical else { throw Failure(message: "Frozen full chain no longer matches") }
        let state = authored(Array(nodes[1...2]), [edges[1]])
        guard let short = NativeFineChain(authored: state, board: board),
              let reverse = NativeFineChain(authored: authored(Array(nodes[1...2].reversed()), [edges[1]]), board: board),
              let wrong = NativeFineChain(authored: authored(Array(nodes[1...3]), [edges[1], .init(strong: false, color: 0)]), board: board)
        else { throw Failure(message: "Could not derive one-edge inputs from the frozen chain") }
        try check(!short.matches(proof) && short.matches(proof, allowingSegment: true), "segment matching must be opt-in")
        try check(short.matchedEdges(in: proof, allowingSegment: true) == reverse.matchedEdges(in: proof, allowingSegment: true),
                  "reverse segment must identify the same proof edges")
        try check(!wrong.matches(proof, allowingSegment: true), "a wrong tail must fail the entire match")

        let m = model(directory)
        try m.installGame(BoardProgress(current: BoardPage(board: board, chains: state)))
        m.solverConfig = config
        m.chooseTool(.chain)
        func wait(_ pending: () -> Bool) {
            let deadline = Date().addingTimeInterval(8)
            while pending() && Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        }
        m.enterBoardKey()
        wait { m.hintRequestPending }
        try check(m.reading?.step.logical == nil, "fresh Return must not search longer native proofs")
        m.closeHint()
        m.analyzeHint()
        wait { m.hintRequestPending }
        guard let first = m.reading, let resolved = first.step.logical,
              let anchor = short.matchedEdges(in: resolved, allowingSegment: true),
              let edge = first.current.references.firstIndex(where: { $0.diagram?.links.count == 1 }),
              let diagram = first.current.references[edge].diagram
        else { throw Failure(message: "Analysis did not reveal a linked first-stage extension") }
        let known = resolved.linearProof!.edges.indices.filter(anchor.contains).map { resolved.linearProof!.edges[$0].drawing }
        try check(diagram.links.allSatisfy({ !known.contains($0) }) && !diagram.contextLinks.isEmpty,
                  "first stage must extend the matched edge")
        try check(m.frame.hintIllustration == nil && m.frame.answerDiagram == nil, "showing a stage must not change the board preview")
        let text = first.current.text as NSString
        try check(first.current.textLinks.contains { range, index in
            index == edge && ["＝", "－"].contains(text.substring(with: range))
        }, "the actual relation glyph must have a stable link to the decoded edge")
        m.hintHover(edge)
        try check(m.frame.hintIllustration?.links == diagram.links && m.frame.answerDiagram == nil,
                  "hover must show only the chosen relation and disclosed context")
        m.hintHover(nil)
        try check(m.frame.hintIllustration == nil, "leaving the link must clear the illustration")
        m.analyzeHint()
        try check(m.reading?.id == first.id && m.reading?.index == 1, "next stage must retain the selected proof")
        m.analyzeHint(previous: true)
        try check(m.reading?.id == first.id && m.reading?.index == 0 && m.frame.hintIllustration == nil, "back must remove later references")

        m.closeHint()
        m.openTabHints()
        wait { m.techniqueLookupPending }
        let instances = m.techniqueChoices(.logical("X_CHAIN"))
        guard instances.count > 1, let chosen = instances.last else { throw Failure(message: "Frozen short chain must produce multiple Tab instances") }
        try check(instances.first?.step == first.step, "analysis and Tab must share the first match order")
        m.adoptTechnique(chosen)
        guard let reading = m.reading else { throw Failure(message: "Could not open a later Tab instance") }
        m.enterBoardKey()
        try check(m.reading?.id == reading.id && m.reading?.isFinal == true && m.progress.current.board == board,
                  "Return must preview the chosen Tab instance without searching or applying")
        m.enterBoardKey()
        try check(m.progress.current.board == chosen.step.applying(to: board) && m.progress.current.chains.paths.isEmpty,
                  "second Return must apply the selected proof and consume only its source chain")
        print("PASS progressive native chain: exact and segment matching, wrong tail, proof order, hover, backward navigation, and two-step Return")
    }

    private static func progressiveProofFamilies() throws {
        let rows = try String(contentsOfFile: "native/app/Resources/puzzles.tsv", encoding: .utf8).split(separator: "\n")
        let kinds = ["HIDDEN_PAIR", "FINNED_X_WING", "ALS_XZ", "SIMPLE_COLORS_TRAP", "CONTINUOUS_NICE_LOOP"]
        for kind in kinds {
            guard let moment = rows.lazy.flatMap({ $0.split(separator: "\t").dropFirst(3) }).first(where: { $0.hasPrefix(kind + ":") }) else {
                throw Failure(message: "Missing recorded \(kind) position")
            }
            let columns = moment.split(separator: ":")
            let values = columns[1].utf8.map { $0 - 48 }
            let bytes = Array(Data(base64Encoded: String(columns[2]))!)
            let masks = (0..<81).map { UInt16(bytes[$0 * 2]) << 8 | UInt16(bytes[$0 * 2 + 1]) }
            let board = NativeBoardSnapshot(values: values, fixed: values.map { $0 != 0 }, candidates: masks,
                                            userCandidates: Array(repeating: 0, count: 81))
            let proofs = try NativeLogicalEngine.rate(board, only: kind, catalogue: true, cancelled: { false }).steps
            guard let proof = proofs.first(where: { $0.kind == kind }) else { throw Failure(message: "No \(kind) proof for recorded position") }
            let stages = proof.stages(board)
            try check(stages.count > 2 && stages.dropLast().flatMap(\.references).allSatisfy { !$0.removal },
                      "\(kind) must stage the evidence before exposing the result")
            let titles = stages.map(\.title)
            switch kind {
            case "HIDDEN_PAIR": try check(titles.first == "观察起点" && titles.contains("完整格组"), "hidden subset order")
            case "FINNED_X_WING": try check(titles.first == "基础单元" && titles.contains("鳍候选"), "finned fish order")
            case "ALS_XZ": try check(titles.first == "几乎锁定集 1" && titles.contains("受限公共候选"), "ALS order")
            case "SIMPLE_COLORS_TRAP": try check(titles.first == "共轭起点" && stages[0].references.contains { $0.diagram?.links.count == 1 }, "coloring edge")
            default:
                let seam = proofs.compactMap { candidate -> (NativeLogicalStep, NativeFineChain)? in
                    guard let path = candidate.linearProof, path.closed, path.nodes.count > 3,
                          let last = path.edges.last, let first = path.edges.first else { return nil }
                    let nodes = [first.to, first.from, last.from].map { ChainToolNode(atoms: $0.atoms, color: 0) }
                    let edges = [first, last].map { ChainToolEdge(strong: $0.strong, color: 0) }
                    let state = ChainToolState(paths: [.init(nodes: nodes, edges: edges, closed: false)], active: nil)
                    return NativeFineChain(authored: state, board: board).map { (candidate, $0) }
                }.first
                guard let (loop, authored) = seam, let count = loop.linearProof?.edges.count else { throw Failure(message: "No recorded loop seam can be assembled") }
                try check(authored.matchedEdges(in: loop, allowingSegment: true) == [0, count - 1], "reversed loop seam must match both edges")
            }
        }
        print("PASS staged hidden subset, finned fish, ALS, coloring and reverse closed-loop seam on recorded positions")
    }

    private static func sueDeCoqCellHints(_ directory: URL) throws {
        var board = try alsScreenshotBoard()
        for (cell, digit) in [(41, 3), (48, 9), (49, 9), (75, 5)] {
            board.candidates[cell] &= ~NativeBoardSnapshot.bit(UInt8(digit))
        }
        let kind = "SUE_DE_COQ"
        let proofs = try NativeLogicalEngine.rate(board, only: kind, catalogue: true, cancelled: { false }).steps
        guard let proof = proofs.first, proof.alsCells == [[58, 67], [66], [13, 22, 31]] else {
            throw Failure(message: "The screenshot must lead with the Sue de Coq in column 5")
        }
        let m = model(directory)
        try m.installGame(BoardProgress(current: BoardPage(board: board)))
        try check(m.reviewHint(proof.hint(), source: board), "open the actual Sue de Coq instance")
        guard let reading = m.reading else { throw Failure(message: "Missing Sue de Coq reading") }
        let clues = Array(reading.stages.dropLast())
        try check(clues.map(\.title) == ["交集格", "列侧格", "宫侧格"] &&
                  clues.map(\.text) == ["R7C5、R8C5", "R2C5、R3C5、R4C5", "R8C4"],
                  "disclose each cell once under the correct region")
        try check(clues.allSatisfy { stage in
            stage.references.allSatisfy { $0.digits == 0 && !$0.removal && $0.diagram == nil }
        }, "a cell hint must expose only cells on the board")
        m.moveHint(1)
        m.hintKey(down: true, now: 100)
        for (index, cell) in [13, 22, 31].enumerated() {
            if index > 0 { try check(m.wheel(1, now: 100 + index), "H owns the reference wheel") }
            try check(m.frame.preview == [.cell(cell)], "each reference advances to a different whole cell")
        }
        m.hintKey(down: false, now: 400)
        m.moveHint(2)
        try check(m.reading?.isFinal == true && m.frame.answerDiagram?.candidates[46] == .deletion &&
                  m.frame.answerDiagram?.candidates[49] == .deletion && m.progress.current.board == board,
                  "full preview still shows the exact two deletions without applying them")

        let transpose = (0..<81).map { ($0 % 9) * 9 + $0 / 9 }
        let rowBoard = NativeBoardSnapshot(values: transpose.map { board.values[$0] },
            fixed: transpose.map { board.fixed[$0] }, candidates: transpose.map { board.candidates[$0] },
            userCandidates: board.userCandidates)
        let rowProofs = try NativeLogicalEngine.rate(rowBoard, only: kind, catalogue: true, cancelled: { false }).steps
        guard let rowProof = rowProofs.first(where: { $0.alsCells == proof.alsCells.map { $0.map { transpose[$0] }.sorted() } }) else {
            throw Failure(message: "Missing the equivalent row-based Sue de Coq")
        }
        try check(rowProof.stages(rowBoard).dropLast().map(\.title) == ["交集格", "行侧格", "宫侧格"],
                  "the transposed proof names the row side")
        print("PASS Sue de Coq previews each cell once, with separate intersection, line side and block side before the answer")
    }

    private static func gestures(_ directory: URL) throws {
        let grid = geometry.grid
        try check(geometry.cell(at: grid.origin) == 0 && geometry.cell(at: CGPoint(x: grid.maxX, y: grid.midY)) == nil &&
                  geometry.cell(at: CGPoint(x: grid.minX, y: grid.maxY)) == nil &&
                  geometry.cell(at: CGPoint(x: grid.maxX.nextDown, y: grid.maxY.nextDown)) == 80, "half-open board bounds")
        let m = model(directory)
        let a = point(2, 1), b = point(40)
        m.chooseTool(.color)
        click(m, a, 100)
        try check(has(m, 2) && !has(m, 2, 1), "first release immediately shows cell color")
        try check(!FileManager.default.fileExists(atPath: NativeBoardStore(directory: directory).file.path),
                  "provisional mark should not be durable")
        m.press(a, button: .left, modifiers: [], at: 300, geometry: geometry)
        try check(has(m, 2), "second press preserves provisional mark")
        m.release(a, button: .left, at: 450, geometry: geometry)
        try check(!has(m, 2) && has(m, 2, 1) && m.progress.markUndo.count == 1, "double at 200ms replaces first edit")
        m.history(redo: false)
        try check(m.progress.current.marks.isEmpty, "undo double in one step")
        m.history(redo: true)
        click(m, a, 600)
        m.tick(801)
        click(m, b, 1000)
        m.tick(1201)
        m.press(b, button: .left, modifiers: .shift, at: 1230, geometry: geometry)
        m.release(b, button: .left, at: 1231, geometry: geometry)
        try check(has(m, 40) && has(m, 40, 5), "target contains both kinds of mark")
        let old = m.progress
        click(m, a, 1400, .right)
        let start = CGPoint(x: b.x - 25, y: b.y - 25)
        m.press(start, button: .right, modifiers: [], at: 1500, geometry: geometry)
        m.move(CGPoint(x: start.x + 3, y: start.y), geometry: geometry)
        try check(!has(m, 2) && has(m, 2, 1) && m.drag == nil, "right second press and 3pt hold first erase")
        m.move(CGPoint(x: start.x + 4, y: start.y), geometry: geometry)
        try check(m.progress == old && m.drag?.rectangle == true, "4pt right cross-target rollback restores histories")
        let end = CGPoint(x: b.x + 25, y: b.y + 25)
        m.release(end, button: .right, at: 1600, geometry: geometry)
        try check(has(m, 2) && has(m, 2, 1) && has(m, 40) && !has(m, 40, 5),
                  "second press rectangle removes candidate centers only")
        m.history(redo: false)
        try check(m.progress.current == old.current, "one undo restores exactly the two pre-gesture positions")
        m.history(redo: true)
        try check(has(m, 40) && !has(m, 40, 5), "redo final candidate rectangle")

        let beforeErase = m.progress.current
        let cellCenter = point(2)
        m.press(a, button: .right, modifiers: [], at: 1700, geometry: geometry)
        m.move(cellCenter, geometry: geometry)
        try check(m.drag?.rectangle == true, "single right drag uses a rectangle")
        m.release(cellCenter, button: .right, at: 1710, geometry: geometry)
        try check(!has(m, 2) && has(m, 2, 1), "rectangle over both centers erases only the cell color")
        m.history(redo: false)
        try check(m.progress.current == beforeErase, "one undo restores the cell color and preserves the board")

        click(m, a, 1780, .right)
        click(m, a, 1840, .right)
        try check(has(m, 2) && !has(m, 2, 1), "right double click erases only the candidate color")
        m.history(redo: false)
        try check(m.progress.current == beforeErase, "one undo restores the candidate color and preserves the board")

        click(m, a, 1900, .right)
        m.press(start, button: .right, modifiers: [], at: 1940, geometry: geometry)
        m.move(end, geometry: geometry)
        m.escape()
        m.release(end, button: .right, at: 1990, geometry: geometry)
        try check(has(m, 2) && m.drag == nil, "Escape cancels replacement drag and subsequent release")
        click(m, a, 2100, .right)
        m.focus(false, now: 2120)
        try check(!has(m, 2) && has(m, 2, 1) && model(directory).progress == m.progress,
                  "focus loss commits lone single")
        m.focus(true, now: 2200)
        click(m, a, 2300)
        m.press(a, button: .left, modifiers: [], at: 2340, geometry: geometry)
        m.focus(false, now: 2350)
        try check(!has(m, 2) && has(m, 2, 1) && model(directory).progress == m.progress,
                  "focus loss cancels same-target replacement; reopening restores the prior state")
        m.focus(true, now: 2400)
        click(m, a, 2500)
        click(m, point(2, 2), 2550)
        m.tick(2800)
        try check(!has(m, 2, 2) && has(m, 2), "nearby distinct visible digits remain single clicks")
        click(m, point(2, 1), 3000, .right)
        click(m, point(40, 5), 3040, .right)
        m.tick(3300)
        try check(!has(m, 2) && !has(m, 40), "right cross-target without drag keeps both singles")
        click(m, a, 3400)
        m.tick(3650)
        click(m, a, 3800, .right)
        m.press(start, button: .right, modifiers: [], at: 3840, geometry: geometry)
        m.focus(false, now: 3900)
        try check(!has(m, 2) && model(directory).progress == m.progress, "deactivation before cross-target drag commits the single")
    }

    private static func editing(_ directory: URL) throws {
        let m = model(directory)
        var edits = 0
        m.didEdit = { _ in edits += 1 }
        m.select(0)
        m.edit(9)
        try check(m.progress.current.board == .example && edits == 0, "givens locked")
        var board = NativeBoardSnapshot.example
        let bit = NativeBoardSnapshot.bit(1)
        board.candidates[3] &= ~bit
        board.userCandidates[2] = bit
        board.userCandidates[6] = bit
        board.setValue(1, at: 2)
        try check(board.values[2] == 1 && board.candidates[2] == 0 && board.userCandidates[6] == 0,
                  "placement updates four arrays")
        board.setValue(0, at: 2)
        try check(board.userCandidates[2] == 0 && board.userCandidates[6] == 0, "clearing does not fabricate user notes")
        try board.validate()
        m.select(40)
        m.edit(5)
        try check(!m.hint.available && edits == 1, "board mutation invalidates source")
        try check(model(directory).progress == m.progress, "new instance restores board and history")
        m.chooseTool(.color)
        m.history(redo: false)
        try check(m.progress.current.board.values[40] == 5, "color undo cannot undo board")
        m.chooseTool(.play)
        m.history(redo: false)
        try check(m.progress.current.board == .example && !m.hint.available && edits == 2, "undo restores four arrays")
        m.history(redo: true)
        m.edit(0)
        try check(m.progress.current.board == .example && edits == 4, "redo and delete")
    }

    private static func runMain(until satisfied: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(5)
        while !satisfied(), Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        try check(satisfied(), "timed out waiting for main-thread delivery")
    }

    private static func awaitHint(_ model: NativeBoardModel) throws {
        try runMain { !model.hintRequestPending }
    }

    private static func asyncRequests(_ directory: URL) throws {
        let queue = DispatchQueue(label: "HoDoKu test hints")
        let m = NativeBoardModel(directory: directory, automaticTimers: false, hintQueue: queue)
        func drainDelivery() throws {
            queue.sync {}
            var drained = false
            DispatchQueue.main.async { drained = true }
            try runMain { drained }
        }

        m.openTechniqueChooser()
        try check(m.choosingTechnique && m.techniqueLookupPending, "named lookup starts in background")
        try runMain { !m.techniqueLookupPending }
        guard let named = m.techniqueInstances[.hiddenSingle]?.last else { throw Failure(message:"named catalogue lacks hidden singles") }
        let untouched = m.progress
        m.previewTechnique(named)
        try check(!m.frame.preview.isEmpty && m.progress == untouched && m.reading == nil, "browsing only previews the selected instance")
        m.adoptTechnique(named)
        try check(m.reading?.step == named && m.knownTechnique == .hiddenSingle && m.reading?.index == 0 &&
                  m.progress == untouched && !m.choosingTechnique, "adopting retains the name and starts at stage one")
        m.openTechniqueChooser(); m.closeTechniqueChooser(); try drainDelivery()
        try check(m.reading?.step == named && !m.choosingTechnique, "dismissing catalogue preserves accepted reading")
        m.closeHint()
        m.openTechniqueChooser(); queue.sync {}; m.select(40); m.edit(5); m.history(redo:false)
        try drainDelivery()
        try check(m.choosingTechnique && m.staleReasoning && m.techniqueInstances.isEmpty && m.reading == nil,
                  "stale named scan is discarded while the sidebar stays open, even after undo")
        m.closeTechniqueChooser()

        m.toggleHintDigit(5, additive: false)
        m.openCurrentReasoning()
        try check(m.techniqueLookupPending && !m.choosingTechnique && !m.isHintDrawerAvailable &&
                  m.hintSearchMessage == m.generalOptions.localized("正在查找步骤…"),
                  "Tab uses the progress toast without presenting a panel")
        try drainDelivery()
        try check(!m.techniqueLookupPending && m.hintSearchMessage == nil && m.choosingTechnique &&
                  m.techniqueTab == .reasoning && !m.techniqueInstances.isEmpty,
                  "successful Tab publishes the scoped list after it is ready")
        m.closeTechniqueChooser()
        m.openCurrentReasoning()
        queue.sync {}
        m.escape()
        try drainDelivery()
        try check(!m.techniqueLookupPending && !m.choosingTechnique && m.hintSearchMessage == nil &&
                  m.hintDigits == NativeBoardSnapshot.bit(5), "Escape cancels only the pending search")
        m.openCurrentReasoning()
        queue.sync {}
        m.toggleHintDigit(5, additive: false); m.toggleHintDigit(5, additive: false)
        try drainDelivery()
        try check(!m.choosingTechnique && m.hintSearchMessage == nil, "changing a scope and returning to it cannot revive a lookup")

        let savedConfig = m.solverConfig
        m.solverConfig.rules.removeAll()
        m.openCurrentReasoning()
        try drainDelivery()
        try check(!m.choosingTechnique && m.hintSearchMessage == nil &&
                  m.operationMessage?.contains("未找到匹配的解题步骤") == true,
                  "an empty match gives guidance in the toast without opening the panel")
        m.solverConfig = savedConfig
        m.toggleHintDigit(5, additive: false)

        // The actual Rust invocation has finished, but its completion is still in the main queue.
        m.openHint()
        try check(m.hintSearchMessage == m.generalOptions.localized("正在查找步骤…") && !m.isHintDrawerAvailable,
                  "first request immediately reports progress outside the drawer")
        queue.sync {}
        try check(m.hintRequestPending && m.reading == nil, "request does not block AppKit")
        m.select(40); m.edit(5); m.history(redo: false)
        try drainDelivery()
        try check(m.progress.current.board == .example && m.reading == nil && m.hintSearchMessage == nil,
                  "edit and undo cannot revive a completed background proof")

        m.hintKey(down: true, now: 10); m.hintKey(down: false, now: 15)
        try awaitHint(m)
        try check(m.reading?.step.placementCell == 40 && m.frame.reference == 0 &&
                  m.isHintDrawerAvailable && m.hintSearchMessage == nil,
                  "first H tap during computation reaches the real stage")
        m.closeHint()
        m.openHint(); m.moveHint(100)
        try awaitHint(m)
        try check(m.reading?.isFinal == true, "full-hint shortcut survives async delivery")
        m.closeHint()
        m.openHint(); queue.sync {}; m.escape()
        try drainDelivery()
        try check(m.reading == nil && m.hintSearchMessage == nil, "Escape retires a queued reply")
        m.openHint(); queue.sync {}; m.toggleFreeze(); m.toggleFreeze()
        try drainDelivery()
        try check(m.reading == nil && m.hintSearchMessage == nil, "freeze and thaw cannot install an old hint")

        var valid = true
        m.openBoxHint(cells: [40], sourceIsCurrent: { valid })
        queue.sync {}; valid = false; m.invalidateHintSourceIfNeeded(); valid = true
        try drainDelivery()
        try check(m.reading == nil && m.hintSearchMessage == nil, "changed and restored selection retires the request")
        m.openBoxHint(cells: [40], sourceIsCurrent: { true })
        try awaitHint(m)
        try check(m.reading?.step.placementCell == 40, "selected Rust result reaches main thread")
        try check(m.reading?.isFinal == true, "full selection opens executable final stage")
        m.openBoxHint(cells: [0,1], sourceIsCurrent: { true })
        try awaitHint(m)
        try check(m.reading == nil && m.operationMessage?.contains("调整选框") == true && !m.isHintDrawerAvailable,
                  "no matching step explains how to adjust the box")
        m.quickHint()
        try check(!m.hintRequestPending && m.reading == nil && m.operationMessage?.contains("先筛选 1 或 2 个数字") == true,
                  "Tab without supported inputs explains the required filter without searching the whole board")
        m.toggleHintDigit(5, additive:false); m.quickHint(); try awaitHint(m)
        try check(m.reading?.step.digits == NativeBoardSnapshot.bit(5) && m.reading?.step.placementCell == 40,
                  "single-digit Tab selects an actual matching Java-priority proof")
        m.toggleHintDigit(3, additive:true)
        try check(m.reading?.step.digits == NativeBoardSnapshot.bit(5), "filter change preserves already accepted evidence")
        m.mouseOptions.operationSoundsEnabled = false
        let beforeUnmatchedHint = m.progress
        m.quickHint(); try awaitHint(m)
        try check(!m.isHintDrawerAvailable && m.operationMessage?.hasPrefix("未找到匹配的解题步骤。") == true &&
                  m.operationMessage?.contains("⌥F12 查找全盘") == true &&
                  m.progress == beforeUnmatchedHint,
                  "two-digit Tab without a match explains the full-board fallback even with sounds off")
        m.toggleHintDigit(5, additive:false)
        try check(m.hintDigits == 0, "reselecting an active exclusive filter clears all")
        m.openHint(); try awaitHint(m); m.moveHint(1)
        guard let first = m.reading else { throw Failure(message:"missing reading") }
        try check(m.annotateHint(id:first.id,stage:first.index,reference:0,whole:false,group:0,box:true),
                  "add the displayed R5C5 reference as a source box")
        m.chooseTool(.boxes)
        m.quickHint()
        try awaitHint(m)
        guard let quick = m.reading else { throw Failure(message:"selected Tab result missing") }
        try check(quick.index == 0 && quick.step.placementCell == 40, "Tab starts at the first stage of its source proof")
        m.moveHint(1); m.quickHint()
        try check(m.reading?.id == quick.id && m.reading?.index == 1 && !m.hintRequestPending,
                  "repeated Tab preserves the adopted result and stage")
        m.inspectSource(); try awaitHint(m)
        let countBefore = m.progress.boardUndo.count
        try check(m.reading?.isFinal == true && m.progress.current.board.values[40] == 0,
                  "first S Enter previews the full result and leaves the board unchanged")
        m.inspectSource()
        try check(m.progress.boardUndo.count == countBefore+1 && m.progress.current.board.values[40] == 5 &&
                  m.progress.current.boxes.footprint.isEmpty, "second Enter applies once and consumes the verified box")
        m.chooseTool(.boxes); m.history(redo:false)
        try check(m.progress.current.boxes.footprint == [40] && m.progress.current.board.values[40] == 5,
                  "box undo restores only the consumed source")

        m.chooseTool(.chain)
        click(m, point(2, 1), 100)
        m.tick(400)
        let withOnlyStart = m.progress
        try check(withOnlyStart.current.chains.active != nil, "chain is still being drawn")
        m.openCurrentReasoning()
        try check(!m.techniqueLookupPending && m.operationMessage == "先连起两个候选节点" &&
                  m.progress == withOnlyStart, "Tab explains when the chain only has a start")

        let solved = "534678912672195348198342567859761423426853791713924856961537284287419635345286179"
        var completed = NativeBoardSnapshot.example
        for (cell, digit) in solved.utf8.enumerated() where !completed.fixed[cell] {
            completed.setValue(digit - 48, at: cell)
        }
        let game = BoardProgress(current: BoardPage(board: completed))
        try m.installGame(game)
        m.openHint()
        try awaitHint(m)
        try check(m.operationMessage == "棋盘已填满。" && !m.isHintDrawerAvailable && m.progress.current.board == completed,
                  "ordinary hint on a completed grid explains the outcome in the toast")
    }

    private static func filteredBoxHints(_ directory: URL) throws {
        let grid = """
            7 2 18 158 58 3 6 4 9
            13468 138 1348 16789 2 1678 78 78 5
            168 5 9 4 68 1678 3 278 128
            12348 6 5 138 7 1248 2489 289 248
            12348 13789 13478 13568 4568 124568 245789 256789 2468
            248 78 478 568 9 24568 1 3 2468
            138 1378 2 5678 4568 9 458 568 3468
            5 378 378 678 1 4678 2489 2689 23468
            9 4 6 2 3 58 58 1 7
            """.split(whereSeparator: { $0.isWhitespace })
        let values = grid.map { $0.count == 1 ? UInt8($0)! : 0 }
        let entered: Set<Int> = [1, 19, 20, 76, 79]
        let fixed = values.indices.map { values[$0] != 0 && !entered.contains($0) }
        let candidates = grid.map { cell in
            cell.count == 1 ? 0 : cell.utf8.reduce(UInt16(0)) { $0 | NativeBoardSnapshot.bit($1 - 48) }
        }
        let board = NativeBoardSnapshot(values: values, fixed: fixed, candidates: candidates,
                                        userCandidates: Array(repeating: 0, count: 81))
        var boxes = BoxToolState()
        boxes.groups[0] = [42, 43] // R5C7 and R5C8
        let m = model(directory)
        try m.installGame(BoardProgress(current: BoardPage(board: board, boxes: boxes)))
        m.chooseTool(.boxes)

        m.quickHint()
        try awaitHint(m)
        try check(m.reading?.step.technique.key == "HIDDEN_PAIR", "unfiltered boxes use standard box priority")
        let pair = m.reading?.id
        m.toggleHintDigit(5, additive: false)
        try check(m.reading?.id == pair, "a filter change preserves the accepted proof until another explicit match")
        m.quickHint()
        try awaitHint(m)
        let five = NativeBoardSnapshot.bit(5)
        guard let pointing = m.reading?.step, pointing.technique.key == "LOCKED_CANDIDATES_1" else {
            throw Failure(message: "filtered boxes did not prefer the complete pointing proof")
        }
        try check(pointing.digits == five && [39, 40, 41].allSatisfy { pointing.deletions[$0] == five } &&
                  pointing.deletions.filter { $0 != 0 }.count == 3 && m.progress.current.board == board,
                  "pointing 5 previews exactly R5C4–R5C6 without editing the board")

        m.toggleHintDigit(8, additive: false)
        m.quickHint()
        try awaitHint(m)
        try check(m.reading?.step.technique.key == "HIDDEN_PAIR", "without a complete 8 match, fall back to box priority")
        m.toggleHintDigit(5, additive: false)
        m.quickHint()
        m.toggleHintDigit(7, additive: true)
        try check(!m.hintRequestPending && m.reading == nil, "changing the filter cancels an in-flight box lookup")
        m.quickHint()
        try awaitHint(m)
        try check(m.reading?.step.technique.key == "HIDDEN_PAIR", "multiple filtered digits preserve box priority")

        m.closeHint()
        m.toggleHintDigit(7, additive: true)
        m.analyzeHint()
        try awaitHint(m)
        m.moveHint(100)
        try check(m.reading?.isFinal == true && m.reading?.step == pointing && m.progress.current.board == board,
                  "the analysis key finds the same proof without applying it")
        var source: BoardFeedbackSource?
        m.didCommitBoardDigits = { _, _, feedback in source = feedback }
        m.enterBoardKey()
        try check(m.progress.current.board == pointing.applying(to: board), "Return applies the previewed proof")
        try check(source == .technique(.init(step: pointing, config: m.solverConfig)),
                  "S preview and Return reward the proven technique name")
    }

    private static func confirmDisplayedAnswer(_ directory: URL) throws {
        for tool in [BoardTool.boxes, .chain, .ink] {
            let m = model(directory.appendingPathComponent(String(describing: tool)))
            m.chooseTool(tool)
            m.toggleHintDigit(5, additive: false)
            m.quickHint()
            try awaitHint(m)
            guard let reading = m.reading, let expected = reading.step.applying(to: reading.source) else {
                throw Failure(message: "missing scoped digit proof in drawing mode")
            }
            let before = m.progress
            m.moveHint(100)
            try check(m.reading?.id == reading.id && m.reading?.isFinal == true && m.progress == before,
                      "reading the answer in a drawing tool is read-only")
            m.enterBoardKey()
            try check(m.progress.current.board == expected && m.progress.boardUndo.count == before.boardUndo.count + 1 &&
                      !m.hintRequestPending, "Enter confirms the visible scoped answer from any drawing tool")
        }
    }

    private static func inkAnswer(_ directory: URL) throws {
        let board = NativeBoardSnapshot(values: Array(repeating: 0, count: 81), fixed: Array(repeating: false, count: 81),
                                        candidates: Array(repeating: 511, count: 81), userCandidates: Array(repeating: 511, count: 81))
        var ink = InkToolState()
        ink.strokes = [InkStroke(kind: .circle, group: 0, width: 0.005, cell: 0, digit: 3, outlined: true),
                       InkStroke(kind: .circle, group: 0, width: 0.005, cell: 16, digit: 7, outlined: true),
                       InkStroke(kind: .cross, group: 0, width: 0.005, cell: 10, digit: 4, outlined: true),
                       InkStroke(kind: .circle, group: 1, width: 0.005, cell: 80, digit: 8)]
        let m = model(directory)
        try m.installGame(BoardProgress(current: BoardPage(board: board, ink: ink)))
        m.chooseTool(.ink)
        let before = m.progress
        let operations = m.recorder.document.frames.count
        m.analyzeHint()
        guard let first = m.reading else { throw Failure(message: "P analysis failed to preview the outlined answer") }
        try check(first.isFinal && first.step.inkConclusions?.truths == [3,167] && first.step.inkConclusions?.falses == [104] &&
                  m.progress == before && m.recorder.document.frames.count == operations,
                  "P preview preserves board, strokes, undo and replay and identifies only explicit targets")
        m.escape()
        try check(m.reading == nil && m.progress == before && !m.applyHint(id: first.id), "Escape discards only the P answer")
        m.analyzeHint(); let changedColor = m.reading!.id
        m.chooseColor(1); m.chooseColor(0)
        try check(m.reading == nil && !m.applyHint(id: changedColor) && m.progress == before, "changing ink group retires its pending confirmation")
        m.analyzeHint()
        let changedSource = m.reading!.id
        m.clearAnnotations(all: false)
        try check(m.reading == nil && !m.applyHint(id: changedSource) && m.progress.current.board == board, "source edit retires a P answer")
        m.history(redo: false)
        m.analyzeHint()
        let confirmed = m.reading!.id
        m.enterBoardKey()
        try check(m.progress.current.board.values[0] == 3 && m.progress.current.board.values[16] == 7 &&
                  (m.progress.current.board.candidates[10] | m.progress.current.board.userCandidates[10]) & 8 == 0 &&
                  m.progress.boardUndo == [board] && m.progress.current.ink.strokes == [ink.strokes.last!] &&
                  !m.applyHint(id: confirmed), "P confirms the displayed multi-placement and deletion batch once and preserves unrelated ink")
        try check(m.recorder.document.frames.suffix(2).map(\.kind) == ["doodle-conclusion-input", "doodle-conclusion-result"],
                  "P records the input and result together only on confirmation")
        m.chooseTool(.play); m.history(redo: false)
        try check(m.progress.current.board == board, "one puzzle undo restores both candidate layers and every placement")
    }

    private static func reading(_ directory: URL) throws {
        var held = BoardHintGesture(referenceCount: 2)
        held.press(10)
        held = held.rebound(to: 3, keepingKey: true)
        try check(held.visible && held.index == 0, "same-session stage change retains the physical H hold")
        held.release(40)
        held.tick(400)
        try check(!held.visible && held.deadline == nil, "continued H release cannot toggle a lock")
        let original = NativeBoardSnapshot.example
        let m = model(directory)
        m.openHint()
        try awaitHint(m)
        guard let reading = m.reading else { throw Failure(message: "Rust returned no step on the bundled position") }
        try check(reading.step.technique == .nakedSingle && reading.step.placementCell == 40 && reading.step.placementDigit == 5, "Rust selects R5C5 on Java baseline")
        try check(reading.stages.count == 3 && reading.current.references.map(\.label) == ["第2大行"] &&
                  !reading.current.text.contains("R5C5") && !m.applyHint(id: reading.id), "anonymous area, no early execution")
        m.moveHint(1)
        try check(m.reading?.current.references.map(\.label) == ["R5C5"] && !m.applyHint(id: reading.id), "target disclosure without the digit")
        m.hintKey(down: true, now: 100)
        try check(m.frame.reference == 0, "H press exposes first reference")
        m.hintKey(down: false, now: 350)
        try check(m.frame.reference == nil, "250ms hold is temporary")
        m.hintKey(down: true, now: 500)
        m.hintKey(down: false, now: 510)
        m.tick(810)
        m.hintKey(down: true, now: 810)
        m.hintKey(down: false, now: 815)
        try check(m.frame.reference == 0, "second press at +300ms stays on the only disclosed reference")
        m.focus(false, now: 820)
        try check(m.frame.reference == nil, "kept H pauses on deactivate")
        m.focus(true, now: 900)
        try check(m.frame.reference == 0, "kept H resumes")
        m.hintKey(down: true, now: 1100)
        try check(m.wheel(0.5, now: 1110) && m.wheel(0.5, now: 1120) && m.frame.reference == 0, "precise wheel accumulates")
        m.hintKey(down: false, now: 1130)
        try check(m.wheel(1, now: 1450) && m.frame.reference == 0 && !m.wheel(1, now: 1800), "wheel tail owns input until quiet")
        let capture = m.frame
        m.toggleFreeze()
        m.select(40)
        m.edit(5)
        try check(m.frozen == capture && m.frame == capture, "frozen read-only frame")
        let image = try BoardPainter.png(capture, size: 470)
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure(message: "invalid PNG") }
        try check(decoded.width == 470 && decoded.height == 470, "PNG image dimensions")
        m.toggleFreeze()
        m.moveHint(1)
        try check(m.reading?.isFinal == true && m.progress.current.board == original, "full proof reads without editing")
        try check(m.applyHint(id: reading.id) && m.progress.boardUndo == [original], "confirm applies exactly one board action")
        try check(m.reading == nil && !m.applyHint(id: reading.id) && m.progress.current.board.values[40] == 5, "old authority consumed")
        let committed = m.progress.current.board
        m.history(redo: false)
        try check(m.progress.current.board == original && !m.applyHint(id: reading.id), "undo restores four arrays and does not revive old identity")
        m.openHint()
        try awaitHint(m)
        guard let second = m.reading else { throw Failure(message: "missing fresh source after undo") }
        m.moveHint(2)
        try check(second.id != reading.id && !m.applyHint(id: reading.id), "stale callback cannot confirm a new reading")
        m.history(redo: true)
        try check(m.progress.current.board == committed && !m.applyHint(id: second.id), "redo invalidates current reading")
        m.openHint()
        try awaitHint(m)
        try check(m.reading?.step.placementCell != nil && m.reading?.step.placementCell != 40, "next real position produces its own Rust step")
        try check(model(directory).progress.current.board == committed, "applied position resumes from independent native storage")
        try check(try BoardPainter.png(capture, size: 470) == image &&
                  BoardPainter.png(m.frame, size: 470) != image, "captured PNG independent of later live edits")
    }

    private static func deletionReading(_ directory: URL) throws {
        var original = NativeBoardSnapshot(values: Array(repeating: 0, count: 81), fixed: Array(repeating: false, count: 81),
                                           candidates: Array(repeating: 511, count: 81), userCandidates: Array(repeating: 3, count: 81))
        original.candidates[0] = 3
        original.candidates[1] = 3
        var saved = BoardProgress()
        saved.current.board = original
        try NativeBoardStore(directory: directory).save(saved)
        let m = model(directory)
        m.openHint()
        try awaitHint(m)
        guard let r = m.reading else { throw Failure(message: "missing locked pair") }
        try check(r.step.technique == .lockedPair && r.step.premises == [0, 1], "Rust selected Java locked pair")
        m.moveHint(2)
        m.hintKey(down: true, now: 10)
        try check(m.frame.preview.first?.cells == [0], "preview matches first proof cell")
        try check(m.wheel(1, now: 20) && m.frame.preview.first?.cells == [1], "wheel selects next proof cell")
        try check(m.wheel(1, now: 25) && m.frame.preview.first?.cells == [0,1], "keyboard union follows consecutive text references")
        m.hintKey(down: false, now: 30)
        m.moveHint(1)
        let expectedTargets = [2,3,4,5,6,7,8,9,10,11,18,19,20]
        try check(r.step.deletions.indices.filter { r.step.deletions[$0] != 0 } == expectedTargets, "all row and box eliminations")
        try check(m.applyHint(id: r.id), "apply elimination")
        var expected = original
        for cell in expectedTargets { expected.candidates[cell] &= ~3 }
        try check(m.progress.current.board == expected && m.progress.boardUndo == [original], "one transaction deletes exactly ordinary candidates")
        let recorded = Array(m.recorder.document.frames.suffix(2))
        try check(recorded.count == 2 && recorded[0].previewPNG != nil && recorded[1].previewPNG != nil &&
                  recorded[0].board == original && recorded[1].board == expected && recorded[0].previewPNG != recorded[1].previewPNG,
                  "frozen elimination before/after retains effective ordinary and user candidates")
        m.history(redo: false)
        try check(m.progress.current.board == original, "undo preserves user candidates")
        var valid = true
        try check(m.reviewHint(r.step, source: original, sourceIsCurrent: { valid }), "tool-selected proof binds its source")
        m.moveHint(3)
        let toolID = m.reading!.id
        valid = false
        m.invalidateHintSourceIfNeeded()
        valid = true
        try check(m.reading == nil && !m.applyHint(id: toolID), "restoring tool source cannot revive a stale reading")

        let route = SolutionPathResult(steps: [.init(step: r.step, source: original)],
                                       finalBoard: expected, ending: .unavailable)
        m.rememberFeedbackPath(route, config: m.solverConfig)
        var recordedFeedback: [BoardFeedbackSource] = []
        m.didCommitBoardDigits = { _, _, feedback in recordedFeedback.append(feedback) }
        m.togglePlayCandidate(1, in: expectedTargets)
        try check(recordedFeedback == [.play], "a partially completed deletion does not claim a technique")
        m.togglePlayCandidate(2, in: expectedTargets)
        try check(recordedFeedback.last == .technique(.init(step: r.step, config: m.solverConfig)) &&
                  m.progress.current.board == expected, "last exact manual deletion matches the named path proof")
        m.history(redo: false)
        m.history(redo: true)
        try check(recordedFeedback.suffix(2) == [.history(redo: false), .history(redo: true)],
                  "undo and redo do not re-attribute an applied path proof")
        m.history(redo: false)
        m.history(redo: false)
        m.togglePlayCandidate(8, at: 55)
        m.togglePlayCandidate(1, in: expectedTargets)
        m.togglePlayCandidate(2, in: expectedTargets)
        try check(recordedFeedback.last == .play, "an unrelated candidate edit prevents attributing a coincident proof")
        print("PASS S-confirmed and path-matched technique attribution, including partial and unrelated deletions")

    }

    private static func saving(_ directory: URL) throws {
        let fm = FileManager.default
        let location = directory.appendingPathComponent("HoDoKu/isolated")
        let first = model(location), stale = model(location)
        first.select(40); first.edit(5)
        stale.select(2); stale.edit(1)
        try check(first.problem == nil && stale.problem != nil, "concurrent save detects changed bytes")
        try check(model(location).progress == first.progress, "winning save remains intact")
        let damaged = directory.appendingPathComponent("damaged")
        try fm.createDirectory(at: damaged, withIntermediateDirectories: true)
        let file = NativeBoardStore(directory: damaged).file
        let unknown = Data("{\"version\":99}".utf8)
        try unknown.write(to: file)
        let blocked = model(damaged)
        blocked.select(40); blocked.edit(5)
        try blocked.prepareToQuit()
        try check(!blocked.canEdit && (try Data(contentsOf: file)) == unknown, "future version preserved")
        try Data("{".utf8).write(to: file)
        blocked.retry()
        try check(!blocked.canEdit, "bad JSON remains read protected")
        try Data(contentsOf: NativeBoardStore(directory: location).file).write(to: file)
        blocked.retry()
        try check(blocked.canEdit && blocked.progress == first.progress, "retry reopens recovered document")
        let inaccessible = directory.appendingPathComponent("unavailable")
        let m = model(inaccessible)
        try Data().write(to: inaccessible)
        m.select(40); m.edit(5)
        try check(m.problem != nil, "write failure exposed")
        do {
            try m.prepareToQuit()
            throw Failure(message: "failed save allowed quit")
        } catch is Failure { throw Failure(message: "failed save allowed quit") } catch {}
        try fm.removeItem(at: inaccessible)
        try m.prepareToQuit()
        try check(m.problem == nil && model(inaccessible).progress == m.progress, "quit retry persists unsaved edit")
    }

    private static func protectLegacy(_ support: URL) throws {
        let fm = FileManager.default
        let legacy = support.appendingPathComponent("HoDoKu")
        let native = support.appendingPathComponent("HoDoKu Native Candidate")
        let alias = support.appendingPathComponent("legacy-alias")
        let files = ["last-session.xml": Data("<saved/>".utf8), "hodoku.hcfg": Data([1, 2, 3]),
                     "history.hdkreplay": Data([0, 127, 255])]
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        for (name, data) in files { try data.write(to: legacy.appendingPathComponent(name)) }
        try fm.createSymbolicLink(at: alias, withDestinationURL: legacy)
        let store = NativeBoardStore(directory: native, supportRoot: support)
        var progress = try store.load()
        progress.current.board.setValue(5, at: 40)
        try store.save(progress)
        try check(try fm.contentsOfDirectory(atPath: native.path) == ["board-v3.json"], "only candidate progress created")
        for location in [legacy, legacy.appendingPathComponent("child"), alias, alias.appendingPathComponent("new/deeper")] {
            let denied = NativeBoardStore(directory: location, supportRoot: support)
            do { _ = try denied.load(); throw Failure(message: "legacy read accepted") } catch BoardFileError.unsafeLocation {}
            do { try denied.save(progress); throw Failure(message: "legacy write accepted") } catch BoardFileError.unsafeLocation {}
        }
        let redirected = native.appendingPathComponent("redirected")
        try fm.createDirectory(at: redirected, withIntermediateDirectories: true)
        let indirect = NativeBoardStore(directory: redirected, supportRoot: support)
        try fm.createSymbolicLink(at: indirect.file, withDestinationURL: legacy.appendingPathComponent("last-session.xml"))
        do { _ = try indirect.load(); throw Failure(message: "symlink file read accepted") } catch BoardFileError.unsafeLocation {}
        do { try indirect.save(progress); throw Failure(message: "symlink file write accepted") } catch BoardFileError.unsafeLocation {}
        try check(Set(try fm.contentsOfDirectory(atPath: legacy.path)) == Set(files.keys), "legacy tree membership preserved")
        for (name, data) in files {
            try check(try Data(contentsOf: legacy.appendingPathComponent(name)) == data, "legacy fixture bytes preserved")
        }
    }
}
