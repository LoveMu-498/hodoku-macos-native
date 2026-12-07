// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

enum BoardColorMode {
    case light, dark, print
    static var screen: Self {
        NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
    }
}

extension NativeBoardAppearance {
    // SudokuAppearancePalette maps only factory swatches. User-selected ARGB values survive
    // both appearance changes and Java re-export. Print uses the configured palette unchanged.
    private static let lightScreen: [String: [UInt32]] = [
        "candidateColor": [0x435064], "aktCellColor": [0xf59e0b], "arrowColor": [0xff0000],
        "hintCandidateBackColor": [0x3fda65], "hintCandidateDeleteBackColor": [0xff7684],
        "hintCandidateCannibalisticBackColor": [0xeb0000], "hintCandidateFinBackColor": [0x7fbbff],
        "hintCandidateEndoFinBackColor": [0xd8b2ff], "hintCandidateAlsBackColors": [0xdcefc2, 0xe9e1ff, 0xcbe8e7, 0xf9e5ca],
        "hintCandidateColor": [0], "hintCandidateDeleteColor": [0], "hintCandidateCannibalisticColor": [0],
        "hintCandidateFinColor": [0], "hintCandidateEndoFinColor": [0], "hintCandidateAlsColors": [0x366522, 0x614096, 0x17666c, 0x7e530b]
    ]
    private static let darkScreen: [String: [UInt32]] = [
        "defaultCellColor": [0x22272e], "alternateCellColor": [0x272d35], "cellFixedValueColor": [0xf2f0ea],
        "cellValueColor": [0x77b7ff], "candidateColor": [0xb6bdc8], "innerGridColor": [0x525b68], "gridColor": [0x9aa5b4],
        "aktCellColor": [0xffe066], "possibleCellColor": [0x24473b], "possibleFixedCellColor": [0x315447],
        "invalidCellColor": [0x5a2530], "wrongValueColor": [0xff9cad], "deviationColor": [0xffb0bc],
        "hintCandidateBackColor": [0x23523a], "hintCandidateDeleteBackColor": [0x5b2933],
        "hintCandidateCannibalisticBackColor": [0x6b2d39], "hintCandidateFinBackColor": [0x253f5a],
        "hintCandidateEndoFinBackColor": [0x3f3158], "hintCandidateColor": [0x91e2af], "hintCandidateDeleteColor": [0xff9cac],
        "hintCandidateCannibalisticColor": [0xffb1bd], "hintCandidateFinColor": [0x8bc7ff], "hintCandidateEndoFinColor": [0xc7afff],
        "hintCandidateAlsBackColors": [0x31452b, 0x3c3456, 0x294347, 0x4a3c24],
        "hintCandidateAlsColors": [0xb8e4a9, 0xdac7ff, 0x9fe2e0, 0xffc48a], "arrowColor": [0xff7183]
    ]

    func rendered(_ mode: BoardColorMode) -> Self {
        guard mode != .print else { return self }
        var result = self
        for (key, mapped) in mode == .dark ? Self.darkScreen : Self.lightScreen {
            for index in mapped.indices where colors[key]![index] == Self.colorDefaults[key]![index] {
                result.colors[key]![index] = mapped[index] | 0xff000000
            }
        }
        return result
    }

    func chainStrokeColor(_ edge: ChainToolEdge, invalid: Bool) -> CGColor {
        let background = Self.luminance(color("defaultCellColor"))
        let dark = background < 0.179
        let preferred = invalid ? Self.cgColor(dark ? 0xffff7183 : 0xffcf304a)
            : annotationColor(edge.color, light: !edge.strong)
        return Self.contrastingStroke(preferred, background: background, minimum: 3)
    }

    func alsRingColor(_ group: Int, at cell: Int) -> CGColor {
        let key = (cell / 27 + (cell % 9) / 3) % 2 == 1 ? "alternateCellColor" : "defaultCellColor"
        return Self.contrastingStroke(annotationColor(group), background: Self.luminance(color(key)), minimum: 3.5)
    }

    func hypothesisPreviewColor(_ group: Int, over background: CGColor) -> CGColor {
        let luminance = Self.luminance(background)
        return Self.contrastingStroke(annotationColor(group, light: luminance < 0.179), background: luminance, minimum: 4.5)
    }

    func rectangleBaseColor(_ group: Int, mode: BoardColorMode) -> CGColor {
        let dark = mode == .dark
        let tint = annotationColor(group, light: dark).components!
        let amount: CGFloat = dark ? 0.55 : 0.44
        let end: CGFloat = dark ? 1 : 0
        return CGColor(srgbRed: tint[0] + (end - tint[0]) * amount,
                       green: tint[1] + (end - tint[1]) * amount,
                       blue: tint[2] + (end - tint[2]) * amount, alpha: 1)
    }

    private static func luminance(_ color: CGColor) -> CGFloat {
        let rgb = color.components!.prefix(3).map {
            $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
    }

    private static func contrastingStroke(_ preferred: CGColor, background: CGFloat, minimum: CGFloat) -> CGColor {
        let rgb = preferred.components!
        let toward: CGFloat = background < 0.179 ? 1 : 0
        for step in 0...10 {
            let weight = CGFloat(step) / 10
            let adjusted = CGColor(srgbRed: rgb[0] + (toward - rgb[0]) * weight,
                                   green: rgb[1] + (toward - rgb[1]) * weight,
                                   blue: rgb[2] + (toward - rgb[2]) * weight, alpha: 1)
            let foreground = luminance(adjusted)
            if (max(background, foreground) + 0.05) / (min(background, foreground) + 0.05) >= minimum {
                return adjusted
            }
        }
        return CGColor(srgbRed: toward, green: toward, blue: toward, alpha: 1)
    }

    func levelColors(_ index: Int, dark: Bool) -> NativeDifficultyAppearance {
        var level = levels[index]
        if dark {
            let defaults = Self.levelDefaults[index]
            let backgrounds: [UInt32] = [0xff2b2e33, 0xff2a2e32, 0xff294335, 0xff4a4628, 0xff5a3b28, 0xff5b3035]
            if level.background == defaults.background { level.background = backgrounds[index] }
            if level.foreground == defaults.foreground { level.foreground = 0xfff2f0e9 }
        }
        return level
    }
}

enum CandidateFilterColors {
    static func accent(forCount count: Int? = nil, mode: BoardColorMode) -> CGColor {
        let hex: UInt32
        switch count {
        case 2: hex = mode == .dark ? 0xa0b8ff : 0x516bb9
        case 3: hex = mode == .dark ? 0xefad71 : 0xa0531f
        default: hex = mode == .dark ? 0x9cd0b6 : 0x2c694f
        }
        return NativeBoardAppearance.cgColor(0xff000000 | hex)
    }

    static func fill(forCount count: Int, mode: BoardColorMode) -> CGColor {
        let hex: UInt32
        if count == 2 {
            hex = mode == .dark ? 0x354361 : 0xe2e8fb
        } else {
            hex = mode == .dark ? 0x503d32 : 0xf5e6d7
        }
        return NativeBoardAppearance.cgColor(0xff000000 | hex)
    }

    static func dots(mode: BoardColorMode) -> CGColor {
        NativeBoardAppearance.cgColor(mode == .dark ? 0xff9eabb8 : 0xff6e7a88)
    }
}
