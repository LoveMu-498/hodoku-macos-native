// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

struct BoardProgressFeedbackReadout: View {
    struct Reading: Equatable {
        let filled: Int
        let earned: Int?
    }

    let reading: Reading
    let board: NativeBoardSnapshot
    let wide: Bool
    let effects: BoardCandidateEffects
    let general: NativeGeneralOptions
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var badge: BoardComboFeedback?
    @State private var dismissBadge: DispatchWorkItem?

    private var animated: Bool { enabled && !reduceMotion }

    var body: some View {
        HStack(spacing: wide ? 8 : 5) {
            HStack(spacing: 0) {
                rollingNumber(reading.filled, text: Text(String(reading.filled)))
                Text("/81")
            }
            .fixedSize()
            .background(BoardCandidateEffectAnchor(effects: effects, isDestination: true).accessibilityHidden(true))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("已填 \(reading.filled) 格，共 81 格")
            .accessibilityIdentifier("native-filled-progress").help("已填 \(reading.filled) 格")
            if wide, let earned = reading.earned {
                rollingNumber(earned, text: Text("已得 \(earned) 分"))
                    .fixedSize().accessibilityIdentifier("native-earned-score")
                    .help("按当前盘面已完成的参考解题步骤计分。")
            }
        }
        .font(.system(size: 12).monospacedDigit()).foregroundColor(.secondary)
        .overlay(Group {
            if enabled, let feedback = badge {
                comboBadge(feedback)
                    .fixedSize()
                    .offset(y: -33)
                    .transition(animated ? .opacity.combined(with: .offset(y: 4)) : .identity)
            }
        }.allowsHitTesting(false), alignment: .topLeading)
        .onChange(of: enabled) { if !$0 { updateBadge(nil) } }
        .onReceive(effects.arrivals) { feedback in
            updateBadge(enabled && feedback?.showsBadge == true ? feedback : nil)
        }
        .onDisappear { dismissBadge?.cancel() }
    }

    private func updateBadge(_ feedback: BoardComboFeedback?) {
        dismissBadge?.cancel()
        withAnimation(animated ? .easeOut(duration: 0.16) : nil) { badge = feedback }
        guard let feedback else { return }
        let timeout = DispatchWorkItem { updateBadge(nil) }
        dismissBadge = timeout
        let hold = feedback.technique == nil ? 1.25 : 1.55 + Double(feedback.techniqueLevel) * 0.13
        DispatchQueue.main.asyncAfter(deadline: .now() + hold, execute: timeout)
    }

    @ViewBuilder private func rollingNumber(_ value: Int, text: Text) -> some View {
        if #available(macOS 14, *), animated {
            text.contentTransition(.numericText(value: Double(value)))
                .animation(.easeOut(duration: 0.30).delay(effects.progressDelay(for: board)), value: value)
        } else {
            text
        }
    }

    private func comboBadge(_ feedback: BoardComboFeedback) -> some View {
        let style = feedback.strength
        let accent: Color = style == .strong ? .orange : style == .accent ? Color(NSColor.systemTeal) : .blue
        return HStack(spacing: 7) {
            Image(systemName: style == .strong ? "sparkles" : style == .accent ? "bolt.fill" : "checkmark")
                .foregroundColor(accent)
                .accessibilityHidden(true)
            if let technique = feedback.technique {
                Text(verbatim: general.localized(technique.technique.name))
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: 235, alignment: .leading)
                Text(verbatim: general.localized(NativeBoardAppearance.levelNames[technique.level]))
                    .font(.caption).foregroundColor(.secondary)
            }
            if feedback.count >= 2 {
                Text("连击 ×\(feedback.count)")
                    .foregroundColor(feedback.technique == nil ? .primary : .secondary)
            }
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .foregroundColor(.primary)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(Color(NSColor.windowBackgroundColor)))
        .overlay(Capsule().strokeBorder(accent.opacity(0.28)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-board-combo")
    }
}
