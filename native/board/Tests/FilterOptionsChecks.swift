// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import CryptoKit

enum FilterOptionsChecks {
    static func run() throws {
        func expect(_ condition: Bool, _ detail: String) throws {
            if !condition { throw WorkspaceProblem("Filter/edit settings: " + detail) }
        }
        let old = try JSONDecoder().decode(NativeMouseOptions.self, from: Data(#"{"showCandidates":false}"#.utf8))
        try expect(!old.showCandidates && old.showDeviations && !old.editModeAutoAdvance, "old settings")
        let base = Data("<java class='java.beans.XMLDecoder'><object class='sudoku.Options'/></java>".utf8)
        var prefs = try LegacySettingsFile(base).preferences
        prefs.mouse?.useOrInsteadOfAndForFilter = true
        prefs.mouse?.onlySmallFilters = true
        prefs.mouse?.highlightingGivens = true
        prefs.mouse?.editModeAutoAdvance = true
        let decoded = try LegacySettingsFile(prefs.exportJava()).preferences
        try expect(decoded.mouse == prefs.mouse, "Java configuration round trip")

        // The digest comes from the frozen Java implementation invoked by FilterOptionsOracle.
        var oracleFrame = BoardFrame(page: BoardPage(), selected: nil, reference: nil)
        for cell in 0..<81 {
            let marks = (1...9).filter { (cell + $0) % 3 == 0 }
                .reduce(UInt16(0)) { $0 | NativeBoardSnapshot.bit(UInt8($1)) }
            oracleFrame.page.board.userCandidates[cell] = oracleFrame.page.board.candidates[cell] & marks
        }
        var actual = Data(capacity: 165_564)
        for showCandidates in [true, false] {
            oracleFrame.showCandidates = showCandidates
            for any in [false, true] {
                oracleFrame.filterAnyDigit = any
                for mask: UInt16 in 1...511 {
                    oracleFrame.digitFilter = mask
                    for cell in 0..<81 { actual.append(oracleFrame.filterHighlights(at: cell).cell ? 1 : 0) }
                }
            }
        }
        let hash = SHA256.hash(data: actual).map { String(format: "%02x", $0) }.joined()
        try expect(hash == "ee9ae8cc476924cb83d38ac4c7368637e314cc30d7dbc7d4404908c69c7323a6", "frozen Java mask matrix")
        // R1C3 has normal candidates 1, 2, 4. Keep only 1 as a user pencil mark.
        var frame = BoardFrame(page: BoardPage(), selected: nil, reference: nil)
        frame.page.board.userCandidates[2] = 1
        frame.digitFilter = 5 // 1 and 3.
        try expect(!frame.filterHighlights(at: 2).cell, "default AND must find both")
        frame.filterAnyDigit = true
        try expect(frame.filterHighlights(at: 2).cell, "OR accepts 1")
        frame.filterAnyDigit = false
        frame.countFilters = [3]
        try expect(frame.filterHighlights(at: 2).countDots && !frame.filterHighlights(at: 2).cell, "secondary count remains visible when digits miss")
        frame.inverseFilter = true
        try expect(!frame.filterHighlights(at: 2).cell && frame.filterHighlights(at: 0).cell, "inverse of union")
        frame.inverseFilter = false
        frame.digitFilter = 3
        try expect(frame.filterHighlights(at: 2).digitCell && frame.filterHighlights(at: 2).countDots
                   && frame.filterHighlights(at: 2).digits == 0, "digit fill and dots at the same cell")
        frame.filterPriority = .counts
        try expect(frame.filterHighlights(at: 2).countCell == 3 && frame.filterHighlights(at: 2).digits == 3,
                   "count fill and only the two matching digits")
        frame.onlySmallFilters = true
        try expect(!frame.filterHighlights(at: 2).cell && frame.filterHighlights(at: 2).digits == 11, "small count marks")
        frame.showCandidates = false
        try expect(frame.filterHighlights(at: 2).digits == 0, "user candidates")
        frame.digitFilter = 16
        frame.filterPriority = .digits
        frame.highlightingGivens = true
        try expect(frame.filterHighlights(at: 0).cell, "selected given")

        var colors = BoardFrame(page: BoardPage(), selected: 2, reference: nil)
        colors.page.board = .blank
        colors.general.onlySmallCursors = true
        colors.showCandidates = false
        colors.page.boxes.groups[0] = [2, 5]
        colors.page.board.userCandidates[2] = 3
        colors.page.board.userCandidates[3] = 36
        colors.page.board.userCandidates[5] = 73
        colors.page.board.userCandidates[6] = 292 // 3, 6 and 9.
        colors.page.board.userCandidates[7] = 15
        let bounds = CGRect(x: 0, y: 0, width: 920, height: 920)
        let geometry = BoardGeometry(bounds: bounds, separatedBoxes: colors.general.drawMode == 0)
        func image(_ frame: BoardFrame) throws -> NSBitmapImageRep {
            guard let bitmap = NSBitmapImageRep(data: try BoardPainter.png(frame, size: 920)) else {
                throw WorkspaceProblem("Missing filter image")
            }
            return bitmap
        }
        func pixel(_ bitmap: NSBitmapImageRep, x: Int, y: Int) -> [Int] {
            var rgb = [Int](repeating: 0, count: 4)
            bitmap.getPixel(&rgb, atX: x, y: y)
            return rgb
        }
        func pixel(_ bitmap: NSBitmapImageRep, cell: Int, x: Int, y: Int) -> [Int] {
            let origin = geometry.rect(cell).origin
            return pixel(bitmap, x: Int(origin.x) + x, y: Int(origin.y) + y)
        }
        func matches(_ pixel: [Int], _ color: CGColor) -> Bool {
            // The painter writes sRGB bytes. Compare those directly, before AppKit's display conversion.
            guard let rgb = color.components, rgb.count == 4 else { return false }
            return (0..<3).allSatisfy { abs(CGFloat(pixel[$0]) - rgb[$0] * 255) < 2 }
        }
        for mode in [BoardColorMode.light, .dark] {
            colors.colorMode = mode
            colors.digitFilter = 1
            colors.countFilters = [2, 3]
            colors.filterPriority = .digits
            let dots = try image(colors)
            let visual = colors.visual.rendered(mode)
            let green = visual.color("possibleCellColor")
            try expect(matches(pixel(dots, cell: 2, x: 50, y: 50), green) &&
                       matches(pixel(dots, cell: 7, x: 50, y: 50), green),
                       "\(mode) digits fill both overlapping and digit-only cells")
            for (cell, count) in [(2, 2), (5, 3)] {
                let rect = geometry.rect(cell)
                let dotsAt = BoardPainter.countDotRects(count, in: rect, occupied: [])
                try expect(dotsAt.count == count && dotsAt.allSatisfy {
                    $0.maxY < rect.maxY - 3 && $0.midY > rect.minY + 0.8 * rect.height &&
                    matches(pixel(dots, x: Int($0.midX), y: Int($0.midY)), CandidateFilterColors.dots(mode: mode))
                }, "\(mode) \(count) solid pips away from the selected or annotated perimeter")
            }
            try expect(matches(pixel(dots, cell: 2, x: 50, y: 2), visual.color("aktCellColor")),
                       "\(mode) single selection remains visible over the filter")
            colors.filterPriority = .counts
            let faces = try image(colors)
            for (cell, count) in [(3, 2), (6, 3)] {
                let rect = geometry.rect(cell)
                let mark = BoardPainter.countDotRects(count, in: rect, occupied: [])[0]
                try expect(matches(pixel(faces, x: Int(mark.midX), y: Int(mark.midY)),
                                   CandidateFilterColors.fill(forCount: count, mode: mode)),
                           "\(mode) \(count) uses a face without pips")
            }
            let slot = geometry.rect(7, digit: 1)
            try expect(matches(pixel(faces, x: Int(slot.midX), y: Int(slot.minY + slot.height * 0.88)),
                               CandidateFilterColors.accent(mode: mode)) &&
                       !matches(pixel(faces, cell: 7, x: 50, y: 50), green),
                       "\(mode) secondary digit leaves a localized green underline")
            colors.onlySmallFilters = true
            let small = try image(colors)
            try expect(!matches(pixel(small, cell: 3, x: 50, y: 50),
                                CandidateFilterColors.fill(forCount: 2, mode: mode)),
                       "\(mode) candidate-only setting prevents a count face")
            colors.onlySmallFilters = false
        }
        for width in [CGFloat(26), 44, 85] {
            let rect = CGRect(x: 0, y: 0, width: width, height: width)
            let slot = width / 3
            let marked = CGRect(x: slot, y: slot * 2, width: slot, height: slot).insetBy(dx: 0.12 * slot, dy: 0.12 * slot)
            let dots = BoardPainter.countDotRects(3, in: rect, occupied: [marked])
            try expect(dots.count == 3 && dots.allSatisfy { rect.contains($0) && !$0.intersects(marked) },
                       "dots avoid a colored bottom-center candidate at \(width) points")
        }

        guard let profile = ProcessInfo.processInfo.environment["HODOKU_NATIVE_DATA_DIR"] else { throw BoardFileError.unsafeLocation }
        let directory = URL(fileURLWithPath: profile).appendingPathComponent("filter-editor-" + UUID().uuidString)
        print("Temporary filter/edit checks: \(directory.path); remove after tests")
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = NativeBoardModel(directory: directory, automaticTimers: false)
        var game = try NativePuzzleFiles.readText(String(repeating: "0", count: 81))
        var context = NativeGameContext()
        context.editingClues = true
        game.extra = context
        try model.installGame(game)
        model.generalOptions.deleteCursorDisplay = true
        model.generalOptions.deleteCursorDisplayLength = 5
        model.select(8)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.04))
        try expect(model.frame.hideSelection && model.selected == 8, "cursor timeout preserves the active cell")
        model.selectCells([8, 9])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.04))
        try expect(!model.frame.hideSelection, "multi-cell selections remain visible")
        model.generalOptions = NativeGeneralOptions()
        model.select(8)
        model.mouseOptions.editModeAutoAdvance = true
        model.enterKeyboardDigit(5)
        try expect(model.selected == 8 && model.progress.current.board.values[8] == 5, "digit stays in cell")
        model.enterKeyboardDigit(0)
        try expect(model.selectionCells == [8, 9] && model.progress.current.board.values[8] == 0, "zero wraps to next row")
        model.select(80)
        model.deleteWithKeyboard()
        try expect(model.selected == 80, "bottom right")
        model.select(7)
        model.mouseOptions.editModeAutoAdvance = false
        model.deleteWithKeyboard()
        try expect(model.selected == 7, "advance disabled")
        try expect(NativeBoardStatus(model: model).mode == "录题", "status shows actual clue-entry mode")

        var attempt = BoardProgress()
        attempt.current.board.userCandidates[2] = 1
        attempt.extra = NativeGameContext(difficulty: 4, mode: "LEARNING", score: 500)
        try model.installGame(attempt)
        model.select(0)
        model.generalOptions.colorValues = false
        model.togglePlayMenuColor(2)
        try expect(model.progress.current.marks.isEmpty, "filled cells reject coloring")
        model.generalOptions.colorValues = true
        model.togglePlayMenuColor(2)
        try expect(model.progress.current.marks.count == 1, "filled cells accept coloring")
        let almostSolved = "034678912672195348198342567859761423426853791713924856961537284287419635345286179"
        try model.installGame(NativePuzzleFiles.readText(almostSolved))
        model.generalOptions.showSudokuSolved = true
        model.select(0)
        model.edit(7)
        try expect(model.operationMessageID != "native-sudoku-solved", "conflicting full grid is not solved")
        model.edit(0)
        model.edit(5)
        try expect(model.operationMessageID == "native-sudoku-solved", "valid full grid reports completion")
        try model.installGame(attempt)
        model.select(2)
        model.mouseOptions.showCandidates = true
        var status = NativeBoardStatus(model: model)
        try expect(status.mode == "学习" && status.grade == "艰难" && status.score == 500, "recorded grade and mode")
        try expect(status.filled == 30 && status.selection == "R1C3" && status.selectedContent == "候选 1、2、4", "selected cell")
        model.mouseOptions.showCandidates = false
        try expect(NativeBoardStatus(model: model).selectedContent == "笔记 1", "status follows displayed marks")
        model.revealCandidates(all: false, active: true)
        try expect(NativeBoardStatus(model: model).selectedContent == "候选 1、2、4", "held selected-candidate preview")
        model.revealCandidates(all: false, active: false)
        model.toggleFreeze()
        model.mouseOptions.showCandidates = true
        try expect(NativeBoardStatus(model: model).selectedContent == "笔记 1", "frozen status follows captured marks")
        model.toggleFreeze()
        model.selectCells([2, 3])
        status = NativeBoardStatus(model: model)
        try expect(status.selection == "已选 2 格" && status.selectedContent == "共同候选 2"
                   && status.selectionDetail == "2 个空格，合计候选 1、2、4、6", "multi-selection intersection and union")
        model.selectCells([0, 2, 3])
        try expect(NativeBoardStatus(model: model).selectedContent == "共同候选 2", "givens do not erase the empty-cell intersection")
        model.selectCells([0, 1])
        try expect(NativeBoardStatus(model: model).selectedContent == "给定 2 格，已填 0 格", "filled selection")
        let original = model.progress.current.board
        func clickFilter(_ digit: UInt8, _ flags: NSEvent.ModifierFlags) {
            model.toggleHintDigit(digit, additive: CandidateDigitFilters.isAdditive(flags, sticky: false))
        }
        model.cycleToolbarFilter(1)
        try expect(model.hintDigits == 0, "wheel with no digit does not start filtering")
        clickFilter(9, [])
        model.toggleCountFilter(3)
        model.cycleToolbarFilter(1)
        try expect(model.hintDigits == 1 && model.countFilters == [3], "9 wraps to 1 without changing count filters")
        model.cycleToolbarFilter(-1)
        try expect(model.hintDigits == 256, "1 wraps back to 9")
        model.toggleFreeze()
        model.cycleToolbarFilter(1)
        try expect(model.hintDigits == 256, "frozen filters do not scroll")
        model.toggleFreeze()
        clickFilter(9, [])
        model.toggleCountFilter(3)
        clickFilter(4, [])
        clickFilter(6, .command)
        model.cycleToolbarFilter(1)
        try expect(NativeBoardStatus(model: model).filterSummary == "筛选 4、6（同时含有）", "Command adds a digit and disables wheel cycling")
        model.mouseOptions.useOrInsteadOfAndForFilter = true
        model.toggleCountFilter(2)
        try expect(NativeBoardStatus(model: model).filterSummary == "筛选 4、6（含其一） 或 双值格", "OR setting and count filter")
        clickFilter(6, .control)
        try expect(NativeBoardStatus(model: model).filterSummary == "筛选 4 或 双值格", "Control removes one digit")
        model.toggleCountFilter(2)
        clickFilter(4, [])
        try expect(!NativeBoardStatus(model: model).filtered && model.progress.current.board == original, "filter actions leave board intact")
        model.toggleHintDigit(4, additive: false)
        model.toggleCountFilter(3)
        let savedFilters = model.candidateFilters
        for additive in [false, true] {
            let multiple = savedFilters.applying(.digit(2, additive: true)).applying(.prioritize(.counts))
            let preview = multiple.applying(.digit(4, additive: additive), preview: true)
            try expect(preview.digits == multiple.digits && preview.counts == multiple.counts && preview.primary == .digits,
                       "previewing an active digit keeps all selected digits and promotes their family")
        }
        model.beginFilterKey(.digit(4, additive: false), code: 118, at: 500)
        try expect(model.candidateFilterPreview?.digits == savedFilters.digits && model.candidateFilterPreview?.primary == .digits
                   && model.candidateFilters == savedFilters, "holding an active digit shows it")
        try expect(model.endFilterKey(118, at: 800) && model.candidateFilters == savedFilters, "releasing the held digit restores priority")
        model.beginFilterKey(.digit(2, additive: false), code: 120, at: 1000)
        try expect(model.candidateFilterPreview?.digits == 2 && model.candidateFilterPreview?.primary == .digits
                   && model.candidateFilters == savedFilters && model.frame.digitFilter == savedFilters.digits,
                   "key preview changes only the display projection")
        try expect(!model.endFilterKey(109, at: 1260) && model.endFilterKey(120, at: 1260)
                   && model.candidateFilters == savedFilters && model.candidateFilterPreview == nil, "long hold restores both selections and priority")
        model.beginFilterKey(.digit(2, additive: false), code: 120, at: 2000)
        try expect(model.endFilterKey(120, at: 2050) && model.hintDigits == 2 && model.candidateFilters.primary == .digits
                   && model.countFilters == [3], "short filter tap applies once")
        model.beginFilterKey(.count(3), code: 109, at: 2500)
        try expect(model.candidateFilterPreview?.counts == [3] && model.candidateFilterPreview?.primary == .counts
                   && model.candidateFilters.primary == .digits, "holding an active count shows it")
        try expect(model.endFilterKey(109, at: 2800) && model.countFilters == [3]
                   && model.candidateFilters.primary == .digits, "releasing the held count restores priority")
        model.beginFilterKey(.count(2), code: 109, at: 3000)
        model.escape()
        try expect(model.candidateFilterPreview == nil && !model.endFilterKey(109, at: 3010)
                   && model.countFilters == [3], "escape cancels the held press without a late commit")
        model.applyFilter(.prioritize(.counts))
        try expect(model.candidateFilters.primary == .counts && model.hintDigits == 2 && model.countFilters == [3],
                   "family button promotes without changing selection")
        model.beginFilterKey(.count(3), code: 109, at: 4000)
        try expect(model.endFilterKey(109, at: 4050) && model.countFilters.isEmpty, "tapping an active count still removes it")
        try expect(model.candidateFilters.primary == .digits, "active family regains the full cell when the other is cleared")
        model.toggleHintDigit(2, additive: false)
        try expect(model.progress.current.board == original, "temporary and committed filters preserve board facts")
        try expect(!model.statusPaletteWheel(1, at: 1000), "play has no palette wheel")
        model.chooseTool(.color)
        let firstColor = model.color
        for tick in [1001, 1010, 1020] { _ = model.statusPaletteWheel(1, at: tick) }
        try expect(model.color == (firstColor + 1) % 6, "one color per wheel gesture")
        _ = model.statusPaletteWheel(-1, at: 1500)
        try expect(model.color == firstColor, "reverse palette wheel")
        model.toggleFreeze()
        try expect(!model.statusPaletteWheel(1, at: 2000), "frozen palette")
        model.toggleFreeze()
        attempt.extra = NativeGameContext(difficulty: 0, score: 0)
        try model.installGame(attempt)
        status = NativeBoardStatus(model: model)
        try expect(status.grade == nil && status.score == nil && status.mode == "作答", "unrated import")
        print("PASS filter AND/OR, inverse union, overlap, small markers, givens, user masks, clue editing and settings migration")
        print("PASS digit filter wheel wrap, multi-selection gating, and light/dark count faces and dotted cues")
        print("PASS board status, selected value source, frozen marks and annotation palette wheel")
    }
}
