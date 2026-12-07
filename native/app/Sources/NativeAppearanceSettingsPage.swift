// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

enum NativeAppearanceSection { case levelsFonts, colors, colorku }

struct NativeAppearanceSettingsPage: View {
    let section: NativeAppearanceSection
    @Environment(\.colorScheme) private var scheme
    @Binding var preferences: NativeWorkspacePreferences
    @Environment(\.colorScheme) private var colorScheme
    private var visual: NativeBoardAppearance { preferences.visual ?? NativeBoardAppearance() }

    private func edit(_ change: (inout NativeBoardAppearance) -> Void) {
        var copy = visual
        change(&copy)
        if copy != visual { preferences.visual = copy }
    }
    private func colorBinding(_ value: UInt32, write: @escaping (UInt32) -> Void) -> Binding<Color> {
        Binding(get: { Color(NativeBoardAppearance.cgColor(value)) }, set: { next in
            guard let c = NSColor(next).usingColorSpace(.sRGB) else { return }
            func byte(_ component: CGFloat) -> UInt32 { UInt32((min(1, max(0, component)) * 255).rounded()) }
            let packed = byte(c.alphaComponent) << 24 | byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
            write(packed)
        })
    }
    private func swatch(_ title: String, _ key: String, _ index: Int) -> some View {
        ColorPicker(LocalizedStringKey(title), selection: colorBinding(visual.colors[key]![index]) { value in
            edit { $0.colors[key]![index] = value }
        })
        .labelsHidden().frame(width: 44)
        .accessibilityIdentifier("settings-color-\(key)-\(index)")
    }

    private func swatchRow(_ title: String, _ key: String, _ index: Int = 0, label: String? = nil) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Text(LocalizedStringKey(label ?? title)).fixedSize(horizontal: false, vertical: true)
                SettingsInfo(title: title, explanation: colorExplanation(key, index)) {
                    SettingsBoardPreview(example: .color(key, index: index, visual: visual,
                        mode: colorScheme == .dark ? .dark : .light, general: preferences.general ?? .init()))
                        .frame(height: 104).accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
            swatch(title, key, index)
        }
    }

    private func pairedSwatches(_ name: String, first: String, second: String,
                                index: Int = 0, secondIndex: Int? = nil,
                                labels: (String, String) = ("文字", "底色")) -> some View {
        HStack(spacing: 12) {
            Text(LocalizedStringKey(name)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            swatchRow(name + labels.0, first, index, label: labels.0).frame(maxWidth: 118)
            Divider().frame(height: 18).accessibilityHidden(true)
            swatchRow(name + labels.1, second, secondIndex ?? index, label: labels.1).frame(maxWidth: 118)
        }
    }

    private func colorExplanation(_ key: String, _ index: Int) -> String {
        switch key {
        case "gridColor": return "标出九宫边界的粗线。"
        case "innerGridColor": return "分隔同一宫内各格的细线。"
        case "defaultCellColor": return "普通宫的背景色。"
        case "alternateCellColor": return "交替宫的背景色，用于辨认相邻宫。"
        case "cellFixedValueColor": return "题目给定的数字颜色。"
        case "cellValueColor": return "玩家填入且未标为冲突或偏差的数字颜色。"
        case "candidateColor": return "空格中的普通候选数字颜色。"
        case "wrongValueColor": return "同一行、列或宫重复时，用于标出冲突的颜色。"
        case "deviationColor": return "答案已知时，用于标出与答案不同的数字或被误删的正确候选。"
        case "aktCellColor": return "当前选中格子的边框颜色。"
        case "possibleCellColor": return "正向数字筛选命中未填格时使用的颜色。"
        case "possibleFixedCellColor": return "开启已填数字筛选标记后，命中的已填格使用的颜色。"
        case "invalidCellColor": return "反向筛选中标出的格子使用的颜色。"
        case "arrowColor": return "推理图中连接候选的箭头颜色。"
        case "coloringColors":
            return index % 2 == 0 ? "本组主色。示例显示整格染色和候选标色。" : "本组副色。示例显示整格染色和候选标色。"
        case "colorKuColors":
            if index == 9 { return "ColorKu 色点上表示规则冲突的叉号颜色。" }
            if index == 10 { return "ColorKu 色点上表示答案偏差的叉号颜色。" }
            return "ColorKu 用这种色点代替对应数字。"
        default:
            return key.contains("Back") ? "预览中候选标记的底色，与该角色的文字色一起显示。"
                                        : "预览中候选标记的文字色，与该角色的底色一起显示。"
        }
    }
    private func block<Content: View>(_ title: String, resetKeys: [String] = [], @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(LocalizedStringKey(title)).font(.headline)
                if !resetKeys.isEmpty {
                    Spacer()
                    resetColors(title, keys: resetKeys)
                }
            }
            VStack(alignment: .leading, spacing: 9) { content() }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(RoundedRectangle(cornerRadius: 9)
                    .fill(scheme == .light ? SettingsSurface.group : Color(NSColor.controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Color(NSColor.separatorColor).opacity(scheme == .light ? 0 : 1), lineWidth: 0.5))
        }
    }
    private func resetColors(_ title: String, keys: [String]) -> some View {
        let defaults = NativeBoardAppearance.colorDefaults
        let label = Text("恢复默认值") + Text(" ") + Text(LocalizedStringKey(title))
        return Button {
            edit { value in
                for key in keys { value.colors[key] = defaults[key] }
            }
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label).accessibilityLabel(label)
        .accessibilityIdentifier("settings-reset-colors-" + keys[0])
        .disabled(keys.allSatisfy { visual.colors[$0] == defaults[$0] })
    }

    private func pairs(_ rows: [(String, String)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 28, alignment: .leading)], alignment: .leading, spacing: 9) {
            ForEach(rows.indices, id: \.self) { i in swatchRow(rows[i].0, rows[i].1) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch section {
            case .colors: colors
            case .colorku: colorku
            case .levelsFonts: levelsFonts
            }
            Button(section == .colorku ? LocalizedStringKey("恢复默认色盘") : LocalizedStringKey("恢复本页默认值")) {
                edit { value in
                    switch section {
                    case .colors:
                        for (key, group) in NativeBoardAppearance.colorDefaults where key != "colorKuColors" { value.colors[key] = group }
                    case .colorku: value.colors["colorKuColors"] = NativeBoardAppearance.colorDefaults["colorKuColors"]
                    case .levelsFonts:
                        value.levels = NativeBoardAppearance.levelDefaults
                        value.factors = NativeBoardAppearance.factorDefaults
                        value.fonts = NativeBoardAppearance.fontDefaults
                    }
                }
            }.disabled(isDefault)
        }
    }
    private var isDefault: Bool {
        switch section {
        case .colors: return visual.colors.filter { $0.key != "colorKuColors" } == NativeBoardAppearance.colorDefaults.filter { $0.key != "colorKuColors" }
        case .colorku: return visual.colors["colorKuColors"] == NativeBoardAppearance.colorDefaults["colorKuColors"]
        case .levelsFonts: return visual.levels == NativeBoardAppearance.levelDefaults && visual.factors == NativeBoardAppearance.factorDefaults && visual.fonts == NativeBoardAppearance.fontDefaults
        }
    }
    private var colors: some View {
        let boardColors = [("宫线", "gridColor"), ("格线", "innerGridColor"), ("格子背景", "defaultCellColor"),
            ("交替宫背景", "alternateCellColor"), ("题面数字", "cellFixedValueColor"), ("填入数字", "cellValueColor"),
            ("候选数", "candidateColor"), ("冲突", "wrongValueColor"), ("偏离解答", "deviationColor"), ("选区", "aktCellColor")]
        let filters = [("符合条件", "possibleCellColor"), ("已填格", "possibleFixedCellColor"), ("反向筛选", "invalidCellColor")]
        let hints = [("依据", ""), ("删除", "Delete"), ("鳍", "Fin"), ("内鳍", "EndoFin"), ("自食候选", "Cannibalistic")]
        let hintKeys = hints.flatMap { _, suffix in
            ["hintCandidate" + suffix + "Color", "hintCandidate" + suffix + "BackColor"]
        } + ["arrowColor"]
        return Group {
            block("棋盘与数字", resetKeys: boardColors.map(\.1)) { pairs(boardColors) }
            block("筛选", resetKeys: filters.map(\.1)) { pairs(filters) }
            block("提示与推理", resetKeys: hintKeys) {
                ForEach(hints, id: \.0) { name, suffix in
                    pairedSwatches(name, first: "hintCandidate" + suffix + "Color",
                                   second: "hintCandidate" + suffix + "BackColor")
                }
                Divider()
                swatchRow("推理箭头", "arrowColor")
            }
            block("几乎锁定集（ALS）", resetKeys: ["hintCandidateAlsColors", "hintCandidateAlsBackColors"]) {
                ForEach(0..<4) { i in
                    pairedSwatches("集合 \(i + 1)", first: "hintCandidateAlsColors",
                                   second: "hintCandidateAlsBackColors", index: i)
                }
            }
            block("标色组", resetKeys: ["coloringColors"]) {
                ForEach(0..<6) { i in
                    pairedSwatches("色组 \(i + 1)", first: "coloringColors", second: "coloringColors",
                                   index: i * 2, secondIndex: i * 2 + 1, labels: ("主色", "副色"))
                }
            }
        }
    }
    private var colorku: some View {
        Group {
            ExplainedSetting("用颜色表示数字", "开启时用色点表示题面数字、填入数字和候选。关闭时显示数字。") {
                Toggle("用颜色表示数字", isOn: Binding(get: { preferences.general?.showColorKu ?? false }, set: { enabled in
                    var options = preferences.general ?? NativeGeneralOptions()
                    options.showColorKu = enabled
                    preferences.general = options
                })).labelsHidden()
            }
            block("数字色盘") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 143), spacing: 28, alignment: .leading)], alignment: .leading, spacing: 9) {
                    ForEach(1..<10) { digit in swatchRow("数字 \(digit)", "colorKuColors", digit - 1) }
                }
            }
            block("错误标记") {
                SettingsColumns {
                    swatchRow("冲突数字", "colorKuColors", 9)
                    swatchRow("偏离解答", "colorKuColors", 10)
                }
            }
        }
    }
    private var levelsFonts: some View {
        Group {
            block("难度与评分上限") {
                HStack {
                    Spacer()
                    HStack(spacing: 3) {
                        Text("分数上限")
                        SettingsInfo("分数上限", "完成推演后，若总分超过当前档上限，评级可继续升档。实际评级也取决于最难的解题步骤。")
                    }.frame(width: 76)
                    HStack(spacing: 1) {
                        Text("文字")
                        SettingsInfo("难度文字色", "更改棋盘信息栏难度徽标上的文字颜色。")
                    }.frame(width: 48)
                    HStack(spacing: 1) {
                        Text("底色")
                        SettingsInfo("难度底色", "更改棋盘信息栏难度徽标的背景。")
                    }.frame(width: 48)
                }.font(.caption).foregroundColor(.secondary)
                ForEach(visual.levels.indices, id: \.self) { i in
                    let level = visual.levels[i], name = NativeBoardAppearance.levelNames[i]
                    let displayed = visual.levelColors(i, dark: colorScheme == .dark)
                    HStack {
                        Text(LocalizedStringKey(name)).padding(.horizontal, 6).padding(.vertical, 2)
                            .foregroundColor(Color(NativeBoardAppearance.cgColor(displayed.foreground)))
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color(NativeBoardAppearance.cgColor(displayed.background))))
                        Spacer()
                        if (1...4).contains(i) {
                            AppearanceNumberField(value: String(level.maxScore), label: name + "分数上限") { text in
                                guard let number = Int32(text), number >= 0 else { return false }
                                edit { $0.levels[i].maxScore = number }; return true
                            }.frame(width: 76)
                        } else {
                            Text(i == 0 ? "—" : "无上限").foregroundColor(.secondary).frame(width: 76)
                        }
                        ColorPicker(name + "文字", selection: colorBinding(level.foreground) { c in edit { $0.levels[i].foreground = c } })
                            .labelsHidden().frame(width: 48)
                        ColorPicker(name + "底色", selection: colorBinding(level.background) { c in edit { $0.levels[i].background = c } })
                            .labelsHidden().frame(width: 48)
                    }
                }
            }
            block("字体") {
                ForEach(["defaultValueFont", "defaultCandidateFont", "bigFont", "smallFont"], id: \.self) { key in
                    AppearanceFontRow(title: ["defaultValueFont":"棋盘数字", "defaultCandidateFont":"候选数", "bigFont":"打印标题", "smallFont":"打印评分"][key]!,
                        font: visual.fonts[key]!, printFont: ["bigFont","smallFont"].contains(key)) { f in edit { $0.fonts[key] = f } }
                }
            }
            block("棋盘比例") {
                SettingsColumns {
                    ForEach(["valueFontFactor","candidateFontFactor","hintBackFactor","boxLineFactor"], id: \.self) { key in
                        let title = ["valueFontFactor":"数字字号／格宽","candidateFontFactor":"候选字号／格宽","hintBackFactor":"提示标记大小","boxLineFactor":"宫线粗细"][key]!
                        ExplainedSetting(title, factorExplanation(key)) {
                            AppearanceNumberField(value: String(visual.factors[key]!), label: title) { text in
                                guard let value = Double(text), value.isFinite, value > 0 else { return false }
                                edit { $0.factors[key] = value }; return true
                            }.frame(width: 76)
                        }
                    }
                }
            }
        }
    }

    private func factorExplanation(_ key: String) -> String {
        switch key {
        case "valueFontFactor": return "棋盘数字按格宽乘以这个比例绘制。调大后数字相对格子更大。"
        case "candidateFontFactor": return "候选数按格宽乘以这个比例绘制。调大后候选数字更大。"
        case "hintBackFactor": return "扩大或缩小提示图中围绕候选的色块。"
        default: return "控制宫边界线相对普通格线的粗细。"
        }
    }
}

private struct AppearanceNumberField: View {
    let value: String
    let label: String
    let update: (String) -> Bool
    @State private var draft = ""
    var body: some View {
        TextField(label, text: Binding(get: { draft }, set: { draft = $0; _ = update($0) }), onEditingChanged: { focused in
            if !focused { draft = value }
        }).multilineTextAlignment(.trailing).accessibilityLabel(label)
            .onAppear { draft = value }.onChange(of: value) { newValue in
                if Double(draft) != Double(newValue) { draft = newValue }
            }
    }
}

private struct AppearanceFontRow: View {
    let title: String
    let font: NativePaintFont
    let printFont: Bool
    let update: (NativePaintFont) -> Void
    private static let families = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    private func binding<T>(_ path: WritableKeyPath<NativePaintFont, T>) -> Binding<T> {
        Binding(get: { font[keyPath: path] }, set: { next in var copy = font; copy[keyPath: path] = next; update(copy) })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                Text(LocalizedStringKey(title)).font(.subheadline)
                SettingsInfo(title, printFont ? "调整打印纸面上的字体、字形和字号。"
                                             : "调整棋盘上的字体和字形。大小由下方的棋盘比例决定。")
            }
            HStack {
                Picker(LocalizedStringKey(title + "字体"), selection: binding(\.name)) {
                    if !Self.families.contains(font.name) { Text(font.name).tag(font.name) }
                    ForEach(Self.families, id: \.self) { name in Text(name).tag(name) }
                }.labelsHidden()
                Picker(LocalizedStringKey(title + "字形"), selection: binding(\.style)) {
                    ForEach(0..<4) { i in Text(LocalizedStringKey(["常规","粗体","斜体","粗斜体"][i])).tag(i) }
                }.labelsHidden().frame(width: 74)
                if printFont {
                    AppearanceNumberField(value: String(font.size), label: title + "字号") { text in
                        guard let n = Int(text), n > 0, n <= Int(Int32.max) else { return false }
                        var next = font; next.size = n; update(next); return true
                    }.frame(width: 44)
                    Text("pt").font(.caption).foregroundColor(.secondary)
                }
            }
        }
    }
}
