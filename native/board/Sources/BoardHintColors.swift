// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

/// Resolves the colors of the proof candidates actually visible in the current preview.
struct BoardHintColors {
    struct Pair {
        let ink: CGColor
        let fill: CGColor
    }
    let visual: NativeBoardAppearance
    var mode: BoardColorMode = .light

    var rccStroke: CGColor {
        NativeBoardAppearance.cgColor(mode == .dark ? 0xffffcd73 : 0xff855400)
    }

    func pair(for role: BoardAnswerDiagram.Role) -> Pair {
        let key: String
        switch role {
        case .premise, .context: key = "hintCandidate"
        case .fin: key = "hintCandidateFin"
        case .restrictedCommon:
            return Pair(ink: rccStroke,
                        fill: NativeBoardAppearance.cgColor(mode == .dark ? 0xff45371e : 0xffffedc2))
        case .endoFin: key = "hintCandidateEndoFin"
        case .deletion: key = "hintCandidateDelete"
        case .cannibalistic: key = "hintCandidateCannibalistic"
        case let .als(i):
            return Pair(ink: visual.color("hintCandidateAlsColors", index: i % 4),
                        fill: visual.color("hintCandidateAlsBackColors", index: i % 4))
        case let .coloring(i):
            return Pair(ink: visual.color("candidateColor"), fill: visual.color("coloringColors", index: i))
        }
        return Pair(ink: visual.color(key + "Color"), fill: visual.color(key + "BackColor"))
    }
}
