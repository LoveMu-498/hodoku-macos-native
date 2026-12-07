// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct SettingsInfo<Preview: View>: View {
    let title: String
    let explanation: String
    @ViewBuilder let preview: () -> Preview

    @State private var visible = false
    @State private var pinned = false
    @State private var hover = HoverDelay()

    private final class HoverDelay {
        var pending: DispatchWorkItem?

        func cancel() {
            pending?.cancel()
            pending = nil
        }
    }

    var body: some View {
        Button {
            hover.cancel()
            pinned.toggle()
            visible = pinned
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
                .frame(width: 18, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(LocalizedStringKey(title)) + Text("说明"))
        .accessibilityHint(Text(LocalizedStringKey(explanation)))
        .onHover(perform: scheduleHover)
        .popover(isPresented: $visible, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 8) {
                Text(LocalizedStringKey(title)).font(.headline)
                preview()
                Text(LocalizedStringKey(explanation)).font(.callout).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(13).frame(width: 236, alignment: .leading)
            .onHover { inside in
                if inside { hover.cancel() } else { scheduleHover(false) }
            }
        }
        .onChange(of: visible) { showing in
            if !showing { pinned = false }
        }
        .onDisappear { hover.cancel() }
    }

    private func scheduleHover(_ inside: Bool) {
        hover.cancel()
        guard !pinned, visible != inside else { return }
        let change = DispatchWorkItem { [weak hover] in
            hover?.pending = nil
            visible = inside
        }
        hover.pending = change
        DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? 0.35 : 0.15), execute: change)
    }
}

extension SettingsInfo where Preview == EmptyView {
    init(_ title: String, _ explanation: String) {
        self.init(title: title, explanation: explanation) { EmptyView() }
    }
}

struct ExplainedSetting<Control: View>: View {
    let title: String
    let explanation: String
    @ViewBuilder let control: () -> Control
    var stacked = false

    init(_ title: String, _ explanation: String, stacked: Bool = false, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.explanation = explanation
        self.control = control
        self.stacked = stacked
    }

    private var label: some View {
        HStack(spacing: 2) {
            Text(LocalizedStringKey(title)).fixedSize(horizontal: false, vertical: true)
            SettingsInfo(title, explanation)
        }
    }

    @ViewBuilder var body: some View {
        if stacked {
            VStack(alignment: .leading, spacing: 4) {
                label
                control()
            }
        } else {
            HStack(spacing: 8) {
                label
                Spacer(minLength: 0)
                control()
            }
        }
    }
}
