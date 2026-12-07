// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Combine
import SwiftUI

private enum SettingsTopic: String, CaseIterable, Identifiable {
    case general, levelsFonts, colors, colorku, solver, steps, allSteps, progress, training, generator
    var id: Self { self }

    var item: (title: String, icon: String, keywords: String) {
        switch self {
        case .general: return ("通用", "gearshape", "语言 外观 主题 深色 浅色 鼠标 单击 双击 操作音效 纯净模式 Quiet Play Ruhemodus 连击 粒子 触感 候选数 高亮 筛选 区域 光标 窗口 历史 版式 字号 提示")
        case .levelsFonts: return ("难度与字体", "textformat.size", "级别 等级 名称 分数 评分 上限 字体 字号 前景 背景 大小 比例 线宽")
        case .colors: return ("棋盘配色", "paintpalette", "颜色 数字 题面 格子 候选数 选中 高亮 删除 提示 边框 网格 ALS 着色")
        case .colorku: return ("彩色数独", "circle.grid.3x3", "ColorKu 数字 色球 调色盘 偏差 错误")
        case .solver: return ("求解顺序与评分", "list.number", "求解器 技巧 启用 顺序 分值 排序 步骤 难度")
        case .steps: return ("技巧选项", "slider.horizontal.3", "求解步骤 链 鱼 鳍 模板 ALS 唯一性 训练 Death Blossom 缓存")
        case .allSteps: return ("查找全部步骤", "magnifyingglass", "查找 所有技巧 候选数字 普通鱼 海怪鱼 Kraken ALS 范围 鱼鳍 长度")
        case .progress: return ("进度评估", "chart.bar", "进度提示 解题 评分 技巧 启用 顺序 预设")
        case .training: return ("训练技巧", "graduationcap", "学习 练习 模式 特定技巧")
        case .generator: return ("出题与图案", "square.grid.3x3", "新题 难度 普通 学习 练习 生成器 给定数 题型 模式 .hpat 导入 导出 唯一解")
        }
    }

    var isTechniqueList: Bool {
        self == .solver || self == .progress || self == .training
    }

    static let groups: [(String, [Self])] = [
        ("工作台", [.general, .levelsFonts, .colors, .colorku]),
        ("求解", [.solver, .steps, .allSteps, .progress]),
        ("新题", [.training, .generator])
    ]

    func matches(_ query: String, options: NativeGeneralOptions) -> Bool {
        query.isEmpty || (options.localized(item.title) + " " + item.title + " " + item.keywords).localizedCaseInsensitiveContains(query)
    }
}

final class SettingsEditor: ObservableObject {
    @Published private(set) var preferences: NativeWorkspacePreferences
    private let workspace: NativeDesktopWorkspace
    private var changes: AnyCancellable?
    private(set) var techniqueCatalog: SettingsTechniqueCatalog
    var solverConfig: NativeSolverConfig { workspace.board.solverConfig }

    init(workspace: NativeDesktopWorkspace) {
        self.workspace = workspace
        let initial = workspace.preferences
        preferences = initial
        let general = initial.general ?? NativeGeneralOptions()
        techniqueCatalog = SettingsTechniqueCatalog(config: workspace.board.solverConfig, general: general)
        changes = workspace.$preferences.removeDuplicates().dropFirst().sink { [weak self] value in
            guard let self else { return }
            let config = self.solverConfig
            let general = value.general ?? NativeGeneralOptions()
            if !self.techniqueCatalog.matches(config: config, general: general) {
                self.techniqueCatalog = SettingsTechniqueCatalog(config: config, general: general)
            }
            self.preferences = value
        }
    }

    func save(_ value: NativeWorkspacePreferences) throws -> Bool {
        guard value != workspace.preferences else { return false }
        var next = value
        if next.historyLimit < workspace.preferences.historyLimit {
            next.history = Array(next.history.prefix(next.historyLimit))
        }
        try workspace.updatePreferences(next)
        return true
    }
}

struct NativeSettingsView: View {
    @StateObject private var editor: SettingsEditor
    @State private var topic = SettingsTopic.general
    @ObservedObject var search: SettingsSearch
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var failure: String?
    @State private var retry: NativeWorkspacePreferences?
    private let saveFeedback: (Bool) -> Void

    init(workspace: NativeDesktopWorkspace, search: SettingsSearch, saveFeedback: @escaping (Bool) -> Void = { _ in }) {
        _editor = StateObject(wrappedValue: SettingsEditor(workspace: workspace))
        self.search = search
        self.saveFeedback = saveFeedback
    }

    private var general: NativeGeneralOptions { editor.preferences.general ?? NativeGeneralOptions() }
    private var query: String { search.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var results: [SettingsTopic] { SettingsTopic.allCases.filter { $0.matches(query, options: general) } }

    private var preferences: Binding<NativeWorkspacePreferences> {
        Binding(get: { editor.preferences }, set: apply)
    }

    private func apply(_ value: NativeWorkspacePreferences) {
        do {
            guard try editor.save(value) else { return }
            failure = nil
            retry = nil
            saveFeedback(true)
        } catch {
            saveFeedback(false)
            failure = error.localizedDescription
            retry = value
        }
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if geometry.size.width >= 650 {
                    HStack(spacing: 0) {
                        sidebar.frame(width: 174)
                        Divider()
                        detail
                    }
                } else {
                    if !results.isEmpty {
                        Picker("设置分类", selection: $topic) {
                            ForEach(results) { item in Text(LocalizedStringKey(item.item.title)).tag(item) }
                        }.accessibilityIdentifier("settings-category")
                        .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                    detail
                }
                if let failure = failure {
                    Divider()
                    HStack {
                        Image(systemName: "exclamationmark.triangle")
                        Text("设置未能生效。"+failure)
                        Spacer()
                        if let value = retry { Button("重试") { apply(value) } }
                    }.padding(10)
                }
            }
            .onChange(of: query) { _ in
                if !results.contains(topic), let first = results.first { topic = first }
            }
        }
        .environment(\.locale, general.locale)
        .font(general.useDefaultFontSize ? .body : .system(size: CGFloat(general.customFontSize)))
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(SettingsTopic.groups.indices, id: \.self) { index in
                    let items = SettingsTopic.groups[index].1.filter(results.contains)
                    if !items.isEmpty {
                        Text(LocalizedStringKey(SettingsTopic.groups[index].0)).font(.caption.weight(.semibold))
                            .foregroundColor(.secondary).padding(.leading, 8).padding(.top, 12)
                        ForEach(items) { item in
                            let selected = topic == item
                            Button { topic = item } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: item.item.icon).frame(width: 21)
                                        .foregroundColor(selected ? .accentColor : .secondary)
                                    Text(LocalizedStringKey(item.item.title))
                                        .fontWeight(selected ? .semibold : .regular)
                                    Spacer(minLength: 0)
                                }.padding(.vertical, 6).padding(.horizontal, 8)
                            }.buttonStyle(SettingsRowStyle(selected: selected))
                            .accessibilityIdentifier("settings-topic-" + item.rawValue)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }.padding(.horizontal, 10).padding(.bottom, 16)
        }.background(colorScheme == .light ? SettingsSurface.sidebar : Color.primary.opacity(0.025))
    }

    @ViewBuilder private var detail: some View {
        if results.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.title)
                Text("没有匹配的设置分类")
                Button("清除搜索") { search.text = "" }
            }.foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ZStack {
                GeometryReader { geometry in
                    if topic.isTechniqueList && geometry.size.height >= 340 {
                        page(pinnedHeading: heading)
                            .toggleStyle(SettingsSwitchStyle())
                            .padding(.bottom, 12)
                    } else {
                        ScrollView {
                            page()
                                .toggleStyle(SettingsSwitchStyle())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 10)
                        }
                        .pinnedSettingsHeader { topicHeader(width: geometry.size.width) }
                    }
                }
                .id(topic)
                .transition(reduceMotion ? .identity : .opacity)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: topic)
            .background(colorScheme == .light ? SettingsSurface.page : .clear)
            .groupBoxStyle(SettingsGroupBoxStyle())
        }
    }

    private var heading: SettingsTopicHeading {
        SettingsTopicHeading(title: topic.item.title, key: topic.rawValue)
    }

    @ViewBuilder private func topicHeader(width: CGFloat) -> some View {
        if topic == .levelsFonts {
            SettingsTypographyHeader(title: heading, width: width,
                visual: editor.preferences.visual ?? .init(), general: general)
        } else {
            heading
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 11)
        }
    }

    @ViewBuilder private func page(pinnedHeading: SettingsTopicHeading? = nil) -> some View {
        switch topic {
        case .general: NativeGeneralSettingsPage(preferences: preferences)
        case .levelsFonts: NativeAppearanceSettingsPage(section: .levelsFonts, preferences: preferences)
        case .colors: NativeAppearanceSettingsPage(section: .colors, preferences: preferences)
        case .colorku: NativeAppearanceSettingsPage(section: .colorku, preferences: preferences)
        case .solver: solverPage(.solver, pinnedHeading: pinnedHeading)
        case .steps: solverPage(.steps)
        case .allSteps: solverPage(.allSteps)
        case .progress: solverPage(.progress, pinnedHeading: pinnedHeading)
        case .training: solverPage(.training, pinnedHeading: pinnedHeading)
        case .generator: NativeGeneratorSettingsPage(preferences: preferences, config: editor.solverConfig,
            showTraining: { topic = .training; search.text = "" })
        }
    }

    private func solverPage(_ section: NativeSolverSection, pinnedHeading: SettingsTopicHeading? = nil) -> some View {
        NativeSolverSettingsPage(section: section, preferences: preferences, config: editor.solverConfig,
            catalog: editor.techniqueCatalog, currentConfig: { editor.solverConfig }, pinnedHeading: pinnedHeading)
    }
}

struct SettingsTopicHeading: View {
    let title: String
    let key: String

    var body: some View {
        Text(LocalizedStringKey(title)).font(.system(size: 19, weight: .semibold))
            .accessibilityAddTraits(.isHeader).accessibilityIdentifier("settings-heading-" + key)
    }
}

extension View {
    func pinnedSettingsHeader<Header: View>(containsFilters: Bool = false, header: () -> Header) -> some View {
        PinnedSettingsHeader(content: self, header: header(), containsFilters: containsFilters)
    }
}

private struct PinnedSettingsHeader<Content: View, Header: View>: View {
    let content: Content
    let header: Header
    let containsFilters: Bool

    var body: some View {
        if #available(macOS 26, *) {
            if containsFilters {
                return AnyView(SettingsFilterHeader(content: content, header: header))
            }
            return AnyView(content
                .safeAreaBar(edge: .top, spacing: 0) { header }
                .scrollEdgeEffectStyle(.soft, for: .top))
        }
        if #available(macOS 12, *) {
            return AnyView(content.safeAreaInset(edge: .top, spacing: 0) {
                header.background(SettingsHeaderSurface())
            })
        }
        return AnyView(VStack(spacing: 0) {
            header
            content
        })
    }
}

enum SettingsSurface {
    static let page = Color(red: 0.944, green: 0.949, blue: 0.962)
    static let sidebar = Color(red: 0.972, green: 0.975, blue: 0.981)
    static let group = Color.white
}

@available(macOS 26, *)
private struct SettingsFilterHeader<Content: View, Header: View>: View {
    let content: Content
    let header: Header
    @State private var overlapsContent = false

    var body: some View {
        // The nested technique list can draw through safeAreaBar on macOS 27.
        content
            .safeAreaBar(edge: .top, spacing: 0) {
                header.background(SettingsHeaderSurface(overlapsContent: overlapsContent))
            }
            .scrollEdgeEffectHidden(true, for: .top)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 1
            } action: { _, overlaps in
                overlapsContent = overlaps
            }
    }
}

private struct SettingsHeaderSurface: View {
    var overlapsContent = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var base: Color {
        scheme == .light ? SettingsSurface.page : Color(NSColor.windowBackgroundColor)
    }

    var body: some View {
        if #available(macOS 12, *), overlapsContent && !reduceTransparency {
            Rectangle().fill(.regularMaterial)
                .overlay(base.opacity(0.80))
                .mask(LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom))
        } else {
            base
        }
    }
}

private struct SettingsGroupBoxStyle: GroupBoxStyle {
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        if scheme == .light {
            VStack(alignment: .leading, spacing: 7) {
                configuration.label.font(.headline).accessibilityAddTraits(.isHeader)
                configuration.content
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 11).fill(SettingsSurface.group))
            }
        } else {
            GroupBox(label: configuration.label) { configuration.content }
                .groupBoxStyle(DefaultGroupBoxStyle())
        }
    }
}

struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let tint = Color(NSColor.systemGreen)
        let control = Toggle(isOn: configuration.$isOn) {
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.small)

        if #available(macOS 12, *) {
            control.toggleStyle(SwitchToggleStyle()).tint(tint)
        } else {
            control.toggleStyle(SwitchToggleStyle(tint: tint))
        }
    }
}

struct SettingsRowStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration, selected: selected)
    }

    private struct Surface: View {
        let configuration: Configuration
        let selected: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @State private var hovered = false

        private var background: Color {
            if !enabled { return selected ? Color.accentColor.opacity(0.08) : .clear }
            if configuration.isPressed { return selected ? Color.accentColor.opacity(0.26) : Color.primary.opacity(0.12) }
            if selected { return Color.accentColor.opacity(hovered ? 0.21 : 0.15) }
            return Color.primary.opacity(hovered ? 0.065 : 0)
        }

        var body: some View {
            configuration.label
                .foregroundColor(.primary)
                .background(RoundedRectangle(cornerRadius: 5).fill(background))
                .overlay(Capsule().fill(Color.accentColor).frame(width: 2)
                    .padding(.vertical, 5).padding(.leading, 2)
                    .opacity(focused && enabled ? 1 : 0).allowsHitTesting(false), alignment: .leading)
                .opacity(enabled ? 1 : 0.45)
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
        }
    }
}

struct SettingsColumns<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 232), spacing: 24, alignment: .leading)],
                  alignment: .leading, spacing: 9) {
            content
        }
    }
}
