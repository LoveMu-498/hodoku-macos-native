// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

struct MergedInkLinkPreviewBar: View {
    let basis: InkLinkBasis

    var body: some View {
        HStack(spacing: 12) {
            Label(basis.title, systemImage: "link").font(.system(size: 11, weight: .semibold))
            Text(basis.endpoints)
            Text("两个起点至少一个为真").foregroundColor(.secondary)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12).padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-ink-merged-link-preview")
    }
}

struct InkLinkReviewCard: View {
    @ObservedObject var model: NativeBoardModel
    let records: [InkLinkRecord]
    let confirming: Bool
    let restoreBoardFocus: () -> Void
    @State private var selected: UUID?
    @State private var preview: NSImage?

    private var record: InkLinkRecord? { records.first { $0.id == selected } ?? records.first }

    var body: some View {
        if let record {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label(record.basis.title, systemImage: "diamond.fill").font(.headline)
                    Spacer()
                    Button {
                        model.dismissInkLinkReview()
                        restoreBoardFocus()
                    } label: {
                        Image(systemName: "xmark").padding(4)
                    }.buttonStyle(.borderless).accessibilityLabel("关闭关系依据")
                }
                if records.count > 1 {
                    Menu("选择依据") {
                        ForEach(Array(records.enumerated()), id: \.element.id) { index, option in
                            let groups = option.basis.groups.sorted().map { AnnotationPalette.names[$0] }.joined(separator: "、")
                            Button("\(index + 1). \(groups)") { selected = option.id }
                        }
                    }.accessibilityIdentifier("native-ink-link-evidence-choices")
                }
                Text(record.basis.endpoints).font(.subheadline.weight(.semibold))
                Text(record.basis.branchAssumptions)
                Text(record.proofDescription)
                if let preview {
                    Image(nsImage: preview).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 206)
                        .accessibilityLabel("记录时的涂鸦和候选")
                }
                if record.needsReview(on: model.progress.current.board) {
                    Label("部分候选或填数已恢复。请核对原依据在当前盘面仍成立。", systemImage: "exclamationmark.circle")
                        .foregroundColor(.orange)
                }
                if confirming {
                    let button = Button("确认接入") {
                        if model.confirmInkLink(record) { restoreBoardFocus() }
                    }
                    .accessibilityIdentifier("native-ink-link-confirm")
                    if #available(macOS 12, *) {
                        button.buttonStyle(.borderedProminent)
                    } else {
                        button.buttonStyle(DefaultButtonStyle())
                    }
                }
            }
            .font(.system(size: 12))
            .padding(12).frame(width: 260)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(NSColor.windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(NSColor.separatorColor)))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-ink-link-evidence")
            .onAppear { loadPreview(record) }
            .onChange(of: record.id) { _ in loadPreview(record) }
        }
    }

    private func loadPreview(_ record: InkLinkRecord) {
        let frame = record.sourceFrame(visual: model.visual, general: model.generalOptions)
        preview = (try? BoardPainter.png(frame)).flatMap(NSImage.init(data:))
    }
}
