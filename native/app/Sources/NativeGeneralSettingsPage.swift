// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct NativeGeneralSettingsPage: View {
    @Binding var preferences: NativeWorkspacePreferences

    private var general: NativeGeneralOptions { preferences.general ?? NativeGeneralOptions() }
    private func option<T>(_ path: WritableKeyPath<NativeGeneralOptions, T>) -> Binding<T> {
        Binding(get: { general[keyPath: path] }, set: { value in
            var next = general
            next[keyPath: path] = value
            preferences.general = next
        })
    }
    private func mouse(_ path: WritableKeyPath<NativeMouseOptions, Bool>) -> Binding<Bool> {
        Binding(get: { (preferences.mouse ?? NativeMouseOptions())[keyPath: path] }, set: { value in
            var next = preferences.mouse ?? NativeMouseOptions()
            next[keyPath: path] = value
            preferences.mouse = next
        })
    }

    private func switchRow(_ title: String, _ explanation: String, _ binding: Binding<Bool>, id: String = "") -> some View {
        ExplainedSetting(title, explanation) {
            Toggle(LocalizedStringKey(title), isOn: binding).labelsHidden()
                .accessibilityIdentifier(id)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            section("窗口与外观") {
                ExplainedSetting("外观", "跟随系统时随 macOS 切换。选浅色或深色可固定 HoDoKu 的外观。液态玻璃的透亮程度随系统设置。") {
                    Picker("外观", selection: $preferences.appearance) {
                        Text("跟随系统").tag("SYSTEM")
                        Text("浅色").tag("LIGHT")
                        Text("深色").tag("DARK")
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 310)
                    .controlSize(.regular)
                    .accessibilityIdentifier("settings-appearance")
                }
                SettingsColumns {
                    ExplainedSetting("语言", "跟随系统使用 macOS 的首选语言。手动选择会立即切换应用菜单和界面语言。") {
                        Picker("语言", selection: option(\.language)) {
                            Text("跟随系统").tag("")
                            Text(verbatim: "简体中文").tag("zh")
                            Text(verbatim: "English").tag("en")
                            Text(verbatim: "Deutsch").tag("de")
                            if !["", "zh", "en", "de"].contains(general.language) {
                                Text(verbatim: general.locale.localizedString(forIdentifier: general.language) ?? general.language).tag(general.language)
                            }
                        }.labelsHidden()
                    }
                    switchRow("恢复上次的窗口布局", "开启时，下次启动恢复上次退出时的窗口位置、尺寸和布局。关闭时，按应用默认布局打开。", option(\.saveWindowLayout))
                    ExplainedSetting("题目历史上限", "决定保留多少条近期题目。下调时会移除超出上限的旧记录，设为 0 则清空题目历史。") {
                        WholeNumberSetting("题目历史上限", value: $preferences.historyLimit, minimum: 0, unit: "道", commitWhenFinished: true)
                    }
                    switchRow("使用系统界面字号", "开启时使用系统界面字号。关闭后可自定应用界面字号。棋盘数字和候选数在「难度与字体」中分别调整。", option(\.useDefaultFontSize))
                    if !general.useDefaultFontSize {
                        ExplainedSetting("界面字号", "调整使用应用界面字号的文本和控件。") {
                            WholeNumberSetting("界面字号", value: option(\.customFontSize), minimum: 1, unit: "磅")
                        }
                    }
                }
            }
            section("棋盘显示") {
                SettingsColumns {
                    switchRow("显示全部候选数", "开启时显示普通候选。关闭时只显示手写候选，临时查看候选的快捷键仍可使用。", mouse(\.showCandidates), id: "settings-show-candidates")
                    switchRow("标出违反数独规则的数字和候选", "开启时标出与同行、列或宫中数字冲突的填入数字和候选。关闭后隐藏这些冲突标记。", option(\.showWrongValues))
                    switchRow("标出与答案的偏差", "取得唯一解后，开启可标出填错的数字和误删的正确候选。关闭后隐藏答案比对标记。", mouse(\.showDeviations))
                    switchRow("用 ColorKu 色点显示数字", "开启时用色点表示题面数字、填入数字和候选。关闭时显示数字。", option(\.showColorKu))
                    switchRow("分别描绘九宫的边框", "开启时九宫之间留出间距，各画独立边框。关闭时九宫相邻，共用宫界。", Binding(get: { general.drawMode == 0 }, set: { option(\.drawMode).wrappedValue = $0 ? 0 : 1 }))
                    switchRow("允许为已填数字的格子着色", "开启时填过数字的格子也可以手动着色。关闭时只能给未填格着色，已有标色保留。", option(\.colorValues))
                }
            }
            section("鼠标与选择") {
                SettingsColumns {
                    switchRow("单击填数", "开启时单击可见候选即可填入。关闭时单击选择格子，按通常的双击或键盘方式填数。", mouse(\.singleClickMode))
                    switchRow("按住 Shift 选择区域", "开启时 Shift 可扩展选区。关闭时 Shift 单击可切换所点位置的候选。", mouse(\.useShiftForRegionSelect))
                    switchRow("选中单元格时仅显示边框", "浅色下，开启只画边框，关闭会加浅色底纹。深色下只画边框。", option(\.onlySmallCursors))
                    switchRow("闲置后隐藏单格选择标记", "开启时单格标记在闲置后隐藏，选中的格子仍保留。关闭时持续显示标记。", option(\.deleteCursorDisplay))
                    if general.deleteCursorDisplay {
                        ExplainedSetting("停留时间", "设置单格选择标记闲置多久后隐藏。") {
                            WholeNumberSetting("停留时间", value: option(\.deleteCursorDisplayLength), minimum: 0, unit: "毫秒")
                        }
                    }
                    switchRow("录题时删除后移到下一格", "录题时，开启后用键盘删除会移到下一格。关闭时停留在原格。", mouse(\.editModeAutoAdvance))
                }
            }
            section("筛选与反馈") {
                SettingsColumns {
                    switchRow("选择已填数字时自动高亮同数", "开启时选择已填格会自动筛选该数字。关闭时选择格子不会改动当前筛选。", mouse(\.autoHighlighting))
                    switchRow("在已填数字上显示筛选标记", "开启时正向数字筛选也标记已填入相同数字的格子。关闭时正向筛选只标记未填格。", mouse(\.highlightingGivens))
                    switchRow("只标记匹配的候选数", "开启时在格内标记候选位置。关闭时，优先的筛选用整格底色，另一类用短标或灰点。", mouse(\.onlySmallFilters))
                    switchRow("多数字筛选匹配任一选中数字", "开启时，包含任意一个选中数字即可匹配。关闭时，未填格须同时包含所有选中数字。", mouse(\.useOrInsteadOfAndForFilter))
                    switchRow("解出数独时显示提示", "开启时，正确完成棋盘会显示完成提示。关闭时仍记录完成结果，省略提示。", option(\.showSudokuSolved))
                    switchRow("纯净模式", "开启时关闭作答粒子、数字滚动、连击提示、作答音效和触感。关闭时恢复这些反馈，声音仍由操作音效开关控制。", option(\.purePlayMode), id: "settings-pure-play")
                    switchRow("播放操作音效", "开启后，填删、撤销、保存等有音效的操作会播放提示音。关闭时这些操作静音。", mouse(\.operationSoundsEnabled))
                }
            }
            Button("恢复本页默认值") {
                var next = preferences
                next.general = NativeGeneralOptions()
                next.mouse = NativeMouseOptions()
                next.appearance = "SYSTEM"
                next.historyLimit = 50
                preferences = next
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        GroupBox(label: Text(title).font(.headline)) {
            VStack(alignment: .leading, spacing: 7, content: content)
                .frame(maxWidth: .infinity, alignment: .leading).padding(5)
        }
    }

}

private struct WholeNumberSetting: View {
    let title: LocalizedStringKey
    @Binding var value: Int
    let minimum: Int
    let unit: LocalizedStringKey
    let commitWhenFinished: Bool
    @State private var editing: String?

    init(_ title: LocalizedStringKey, value: Binding<Int>, minimum: Int, unit: LocalizedStringKey, commitWhenFinished: Bool = false) {
        self.title = title
        _value = value
        self.minimum = minimum
        self.unit = unit
        self.commitWhenFinished = commitWhenFinished
    }

    private func valid(_ text: String?) -> Int? {
        guard let text, let n = Int(text), (minimum...Int(Int32.max)).contains(n) else { return nil }
        return n
    }

    private func finish() {
        if let n = valid(editing), value != n { value = n }
        editing = nil
    }

    var body: some View {
        HStack(spacing: 6) {
            TextField(title, text: Binding(get: { editing ?? String(value) }, set: {
                editing = $0
                if !commitWhenFinished, let number = valid($0) { value = number }
            }), onEditingChanged: { if !$0 { finish() } }, onCommit: finish)
                .multilineTextAlignment(.trailing).frame(width: 55)
            Stepper(title, value: $value, in: minimum...Int(Int32.max)).labelsHidden()
            Text(unit).foregroundColor(.secondary)
        }
    }
}
