// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UniformTypeIdentifiers

struct SettingsTechniqueCatalog {
    struct Row: Identifiable {
        let id: String
        let index: Int
        let title: String
        let localizedTitle: String
        let family: String?
    }

    struct Page {
        let rows: [Row]
        let order: [String]
        let families: [String]
        let canReorder: Bool

        init(section: NativeSolverSection, rows: [Row]) {
            self.rows = rows
            order = rows.map(\.id)
            families = Set(rows.compactMap(\.family)).sorted {
                (categoryNames[$0] ?? $0) < (categoryNames[$1] ?? $1)
            }
            canReorder = section.orderKey != nil && Set(order).count == order.count
        }

        func visibleRows(search: String, family: String) -> [Row] {
            guard !search.isEmpty || !family.isEmpty else { return rows }
            return rows.filter { row in
                (family.isEmpty || row.family == family) && (search.isEmpty ||
                    row.id.localizedCaseInsensitiveContains(search) ||
                    row.title.localizedCaseInsensitiveContains(search) ||
                    row.localizedTitle.localizedCaseInsensitiveContains(search))
            }
        }
    }

    private let rules: [NativeSolverConfig.Rule]
    private let language: String
    private let pages: [NativeSolverSection: Page]

    private static let categories = Dictionary(uniqueKeysWithValues: LegacySettingsDefaults.rows.map { ($0[0], $0[10]) })
    static let categoryNames: [String: String] = [
        "SINGLES":"单值技巧", "INTERSECTIONS":"交叉锁定", "SUBSETS":"数组", "BASIC_FISH":"基础鱼", "FINNED_BASIC_FISH":"带鳍基础鱼",
        "FRANKEN_FISH":"Franken 鱼", "FINNED_FRANKEN_FISH":"带鳍 Franken 鱼", "MUTANT_FISH":"变异鱼", "FINNED_MUTANT_FISH":"带鳍变异鱼",
        "SINGLE_DIGIT_PATTERNS":"单数字模式", "COLORING":"着色", "UNIQUENESS":"唯一性", "CHAINS_AND_LOOPS":"链与环",
        "WINGS":"翼形", "ALMOST_LOCKED_SETS":"近锁定集", "ENUMERATIONS":"枚举", "MISCELLANEOUS":"其他技巧", "LAST_RESORT":"最终手段"
    ]

    init(config: NativeSolverConfig, general: NativeGeneralOptions) {
        rules = config.rules
        language = general.language
        let rows = config.rules.enumerated().map { index, rule in
            let title = NativeHintTechnique(key: rule.kind).name
            return Row(id: rule.kind, index: index, title: title,
                       localizedTitle: general.localized(title), family: Self.categories[rule.kind])
        }
        let sections: [NativeSolverSection] = [.solver, .allSteps, .progress, .training]
        pages = Dictionary(uniqueKeysWithValues: sections.map { section in
            (section, Page(section: section, rows: section.orderedRules(in: config).map { rows[$0] }))
        })
    }

    func matches(config: NativeSolverConfig, general: NativeGeneralOptions) -> Bool {
        config.rules == rules && general.language == language
    }

    func page(_ section: NativeSolverSection) -> Page {
        pages[section] ?? Page(section: section, rows: [])
    }
}

struct NativeSolverSettingsPage: View {
    let section: NativeSolverSection
    @Binding var preferences: NativeWorkspacePreferences
    let config: NativeSolverConfig
    let catalog: SettingsTechniqueCatalog
    let currentConfig: () -> NativeSolverConfig
    let pinnedHeading: SettingsTopicHeading?

    @State private var search = ""
    @State private var category = ""
    @State private var selected = ""
    @State private var dragSession = OrderDragSession()
    private static let dragType = UTType(exportedAs: "org.hodoku.nativecandidate.technique-order")

    private struct OrderDrag: Equatable {
        let id = UUID()
        let source: String
        let section: NativeSolverSection
        let order: [String]
    }

    private final class OrderDragSession {
        var active: OrderDrag?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if section != .steps { techniques(config) }
            ForEach(section.optionGroups.indices, id: \.self) { i in
                let group = section.optionGroups[i]
                GroupBox(label: Text(LocalizedStringKey(group.0))) {
                    VStack(alignment: .leading, spacing: 10) {
                        // Keep the nine-digit picker on its own line.
                        let digits = group.1.filter { option in
                            if case .digits = option.control { return true }
                            return false
                        }
                        SettingsColumns {
                            ForEach(group.1.filter { option in !digits.contains { $0.key == option.key } }, id: \.key) { option in
                                setting(option)
                            }
                        }
                        ForEach(digits, id: \.key) { setting($0) }
                    }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Button("恢复本页默认值") { preferences.restoreSolverPage(section, config: config) }
                .padding(.horizontal, pinnedHeading == nil ? 0 : 20)
        }
        .onChange(of: section) { _ in search = ""; selected = ""; category = ""; clearOrderDrag() }
        .onChange(of: search) { _ in clearOrderDrag() }
        .onChange(of: category) { _ in clearOrderDrag() }
        .onDisappear(perform: clearOrderDrag)
    }

    private func setting(_ option: SolverOption) -> some View {
        optionRow(option, value: config.option(option.key)) { value in
            guard option.accepts(value) else { return }
            preferences.changeSolver(config) { next in
                next.apply(option: option.key, value: value)
                for (minKey, maxKey) in [("allStepsMinFishSize", "allStepsMaxFishSize"),
                                         ("allStepsKrakenMinFishSize", "allStepsKrakenMaxFishSize")] {
                    guard option.key == minKey || option.key == maxKey,
                          let lo = Int(next.option(minKey)), let hi = Int(next.option(maxKey)), lo > hi else { continue }
                    next.apply(option: option.key == minKey ? maxKey : minKey, value: value)
                }
            }
        }
    }

    private func optionExplanation(_ key: String) -> String {
        switch key {
        case "maxFins", "maxKrakenFins", "allStepsMaxFins", "allStepsMaxKrakenFins":
            return "限制所属鱼形搜索中允许的外鳍候选数。设为 0 时不接受外鳍。"
        case "maxEndoFins", "maxKrakenEndoFins", "allStepsMaxEndoFins", "allStepsMaxKrakenEndoFins":
            return "限制所属鱼形搜索中允许的内鳍候选数。设为 0 时不接受内鳍。"
        case "checkTemplates", "allStepsCheckTemplates":
            return "开启时用数字模板检查鱼形候选。关闭时跳过这项额外筛查。"
        case "onlyOneFishPerStep": return "开启时对相同删数只保留最小的鱼形。关闭时可以看到其他鱼形证明。"
        case "fishDisplayMode": return "标准显示常规证明。统计数量显示有关候选的数量，统计格位显示它们所在的格子。"
        case "krakenMaxFishType", "allStepsMaxFishType", "allStepsKrakenMaxFishType":
            return "选择搜索包含哪些鱼形。基础鱼范围最窄，含变异鱼时搜索范围最广。"
        case "krakenMaxFishSize", "allStepsMaxFishSize", "allStepsKrakenMaxFishSize":
            return "限制搜索的最高鱼形阶数。例如设为 3 时不查四阶鱼。"
        case "allStepsMinFishSize", "allStepsKrakenMinFishSize":
            return "限制搜索的最低鱼形阶数。例如设为 3 时跳过二阶鱼。"
        case "restrictChainSize": return "开启时使用下方的最大链长。关闭时取消这项用户设定的限制。"
        case "restrictChainLength": return "开启限制链长度后，搜索排除超过此长度的链。"
        case "maxTableEntryLength": return "限制构建推理表时记录的条目数量。"
        case "anzTableLookAhead": return "限制构建推理表时向前推演的步数。"
        case "onlyOneChainPerStep": return "开启时相同删数只保留一条链证明。关闭时可看到不同的链。"
        case "allowAlsInTablingChains": return "开启后推理表中的链可包含几乎锁定集。关闭时排除这种链节点。"
        case "allowAlsOverlap": return "开启时允许参与同一步的几乎锁定集共享格子。关闭时要求集合分开。"
        case "onlyOneAlsPerStep": return "开启时相同删数只保留一个几乎锁定集步骤。关闭时保留其他符合条件的步骤。"
        case "allowErsWithOnlyTwoCandidates": return "开启时允许只剩两个候选的空矩形。关闭时跳过这种布局。"
        case "allowDualsAndSiamese": return "开启时纳入双重结构和连体鱼。关闭时搜索普通结构。"
        case "allowUniquenessMissingCandidates":
            return "开启时，唯一性技巧可考虑符合数独规则但已从盘面移除的候选。关闭时要求相关候选仍在盘面。"
        case "useZeroInsteadOfDot": return "开启时导出的单行题面用 0 代表空格。关闭时用点号。"
        case "allStepsSearchFish": return "开启时「查找全部步骤」包含鱼形搜索。关闭时跳过鱼形搜索。"
        case "allStepsFishCandidates", "allStepsKrakenFishCandidates":
            return "只搜索选中的候选数字。取消某个数字后，此组鱼形搜索会跳过该数字。"
        case "allStepsAlsChainLength": return "查找全部步骤时，限制几乎锁定集链中的集合数量。"
        case "allStepsAlsChainForwardOnly": return "开启时只按正向查找几乎锁定集链。关闭时也查找反向排列。"
        default:
            return "控制此分类的技巧搜索或显示。"
        }
    }

    private func techniques(_ config: NativeSolverConfig) -> some View {
        let page = catalog.page(section)
        let visible = page.visibleRows(search: search, family: category)
        let canReorder = page.canReorder && category.isEmpty && search.isEmpty
        return ScrollViewReader { reader in
            let scroll = ScrollView {
                techniqueList(visible, order: page.order, canReorder: canReorder, config: config)
                    .padding(.horizontal, pinnedHeading == nil ? 0 : 20)
            }
            .accessibilityIdentifier("settings-technique-list")

            VStack(alignment: .leading, spacing: 8) {
                if let pinnedHeading {
                    scroll.pinnedSettingsHeader(containsFilters: true) {
                        VStack(alignment: .leading, spacing: 8) {
                            pinnedHeading
                            techniqueControls(page, visible: visible)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.top, 11)
                        .padding(.bottom, 8)
                    }
                } else {
                    techniqueControls(page, visible: visible)
                    scroll.frame(height: 208)
                        .background(Color(NSColor.controlBackgroundColor))
                        .cornerRadius(5)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.28), lineWidth: 1))
                }
                if let position = page.order.firstIndex(of: selected), section.orderKey != nil,
                   let row = visible.first(where: { $0.id == selected }) {
                    editor(config, index: row.index, order: page.rows.map(\.index), position: position) {
                        reader.scrollTo(selected, anchor: .center)
                    }
                    .padding(.horizontal, pinnedHeading == nil ? 0 : 20)
                }
            }
        }
    }

    private func techniqueControls(_ page: SettingsTechniqueCatalog.Page, visible: [SettingsTechniqueCatalog.Row]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if section == .progress {
                ExplainedSetting("套用预设", "一次替换进度评估的已启用技巧与顺序。日常求解配置独立保存。") {
                    Picker("套用预设", selection: Binding<String>(get: { "" }, set: { preset in
                        guard !preset.isEmpty else { return }
                        preferences.changeSolver(config) { $0.progressPreset(level: Int(preset)) }
                    })) {
                        Text("选择预设…").tag("")
                        Text("中等及以下").tag("2")
                        Text("困难及以下").tag("3")
                        Text("Simple Sudoku（SSTS）").tag("ssts")
                    }.labelsHidden()
                }
            }
            SettingsColumns {
                ExplainedSetting("搜索技巧", "按技巧名称或标识筛选当前列表。清空搜索可恢复全部行。") {
                    TextField("", text: $search).accessibilityLabel("搜索技巧")
                }
                ExplainedSetting("技巧族", "只显示所选技巧族。筛选会改变列表的显示范围。") {
                    Picker("技巧族", selection: $category) {
                        Text("全部技巧族").tag("")
                        ForEach(page.families, id: \.self) { Text(LocalizedStringKey(SettingsTechniqueCatalog.categoryNames[$0] ?? $0)).tag($0) }
                    }.labelsHidden()
                }
            }
            HStack(spacing: 2) {
                Text("技巧列表").font(.subheadline.weight(.medium))
                SettingsInfo("技巧列表", techniqueListExplanation)
                    .accessibilityIdentifier("settings-technique-list-info")
            }
            if !category.isEmpty || !search.isEmpty {
                HStack {
                    Text("\(visible.count) 项").font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button("全部启用") { setEnabled(visible.map(\.index), true, config) }.disabled(visible.isEmpty)
                    Button("全部停用") { setEnabled(visible.map(\.index), false, config) }.disabled(visible.isEmpty)
                }
            }
        }
    }

    private var techniqueListExplanation: String {
        switch section {
        case .training: return "选中的技巧用于生成学习和练习题，取消后该技巧不再作为训练目标。"
        case .progress: return "左侧标记控制技巧能否用于进度评估。点名称查看顺序，拖动行尾把手可调整顺序。"
        case .allSteps: return "开启的技巧参与查找全部步骤，关闭的技巧会从此次查询范围中排除。"
        default: return "左侧标记控制技巧能否用于普通求解。点名称可以查看难度和评分，拖动行尾把手可调整搜索顺序。"
        }
    }

    @ViewBuilder private func techniqueList(_ rows: [SettingsTechniqueCatalog.Row], order: [String],
                                            canReorder: Bool, config: NativeSolverConfig) -> some View {
        #if HODOKU_SWIFTUI_27
        if #available(macOS 27, *), canReorder {
            reorderableTechniques(rows, order: order, config: config)
        } else {
            compatibleTechniqueList(rows, order: order, canReorder: canReorder, config: config)
        }
        #else
        compatibleTechniqueList(rows, order: order, canReorder: canReorder, config: config)
        #endif
    }

    private func compatibleTechniqueList(_ rows: [SettingsTechniqueCatalog.Row], order: [String], canReorder: Bool, config: NativeSolverConfig) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                if canReorder {
                    let id = row.id
                    techniqueRow(row, config: config, hasHandle: true) {
                        reorderHandle(id)
                            .onDrag { beginOrderDrag(id, order: order) }
                    }
                    .modifier(TechniqueDropTarget(type: Self.dragType,
                        acceptsTarget: { dragSession.active.map { $0.source != id } ?? false },
                        drop: { acceptOrderDrop($0, before: id) }))
                } else {
                    techniqueRow(row, config: config) { EmptyView() }
                }
            }
            if canReorder {
                Color.clear.frame(height: 8).contentShape(Rectangle())
                    .modifier(TechniqueDropTarget(type: Self.dragType,
                        acceptsTarget: { dragSession.active != nil },
                        drop: { acceptOrderDrop($0, before: nil) }))
            }
        }
    }

    private func reorderHandle(_ id: String) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.secondary)
            .frame(width: 25, height: 26)
            .contentShape(Rectangle())
            .help("拖动调整顺序")
            .accessibilityLabel("拖动调整顺序")
            .accessibilityIdentifier("settings-technique-drag-" + id)
    }

    private func beginOrderDrag(_ source: String, order: [String]) -> NSItemProvider {
        let drag = OrderDrag(source: source, section: section, order: order)
        dragSession.active = drag
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: Self.dragType.identifier, visibility: .ownProcess) { completion in
            completion(Data(drag.id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }

    private func acceptOrderDrop(_ providers: [NSItemProvider], before destination: String?) -> Bool {
        guard let drag = dragSession.active, destination != drag.source, drag.section == section,
              let provider = providers.first else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: Self.dragType.identifier) { data, _ in
            guard data == Data(drag.id.uuidString.utf8) else { return }
            DispatchQueue.main.async {
                guard dragSession.active == drag else { return }
                clearOrderDrag()
                commitTechniqueMove([drag.source], before: destination, in: drag.section, from: drag.order)
            }
        }
        return true
    }

    private func clearOrderDrag() {
        dragSession.active = nil
    }

    private func commitTechniqueMove(_ sources: [String], before destination: String?, in page: NativeSolverSection, from order: [String]) {
        guard page == section, search.isEmpty, category.isEmpty else { return }
        let current = currentConfig()
        guard page.orderedRules(in: current).map({ current.rules[$0].kind }) == order else { return }
        preferences.changeSolver(current) { $0.moveTechniques(sources, before: destination, in: page) }
    }

    #if HODOKU_SWIFTUI_27
    @available(macOS 27, *)
    private func reorderableTechniques(_ rows: [SettingsTechniqueCatalog.Row], order: [String], config: NativeSolverConfig) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                techniqueRow(row, config: config, hasHandle: true) { reorderHandle(row.id) }
            }
            .reorderable()
        }
        .reorderContainer(for: SettingsTechniqueCatalog.Row.self) { difference in
            let destination: String?
            switch difference.destination.position {
            case .before(let id): destination = id
            case .end: destination = nil
            @unknown default: return
            }
            commitTechniqueMove(difference.sources, before: destination, in: section, from: order)
        }
    }
    #endif

    private func techniqueRow<Handle: View>(_ row: SettingsTechniqueCatalog.Row, config: NativeSolverConfig, hasHandle: Bool = false,
                                           @ViewBuilder handle: () -> Handle) -> some View {
        let rule = config.rules[row.index]
        let name = LocalizedStringKey(row.title)
        let isOn = Binding(get: { enabled(rule) }, set: { setEnabled([row.index], $0, config) })
        let canEdit = section.orderKey != nil
        let isSelected = canEdit && selected == rule.kind
        return HStack(spacing: 3) {
            techniqueEnabled(name, isOn: isOn)
            // Reserve the title and info button's intrinsic width before the clickable empty area.
            HStack(spacing: 3) {
                if canEdit {
                    Button { selected = rule.kind } label: {
                        Text(name).fontWeight(isSelected ? .semibold : .regular)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 28, alignment: .leading)
                    }
                    .buttonStyle(SettingsRowStyle())
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("settings-technique-detail-" + rule.kind)
                } else {
                    Button { isOn.wrappedValue.toggle() } label: {
                        Text(name).fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 28, alignment: .leading)
                    }
                    .buttonStyle(SettingsRowStyle())
                    .focusable(false).accessibilityHidden(true)
                }
                SettingsTechniqueInfo(kind: row.id, title: row.title,
                    visual: preferences.visual ?? .init(), general: preferences.general ?? .init())
            }
            .layoutPriority(1)
            Spacer(minLength: 2)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
                .onTapGesture {
                    if canEdit { selected = rule.kind }
                    else { isOn.wrappedValue.toggle() }
                }
            if hasHandle { handle().padding(.trailing, 5) }
        }
        .frame(minHeight: 28)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(isSelected ? 0.16 : 0)))
    }

    @ViewBuilder private func techniqueEnabled(_ name: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        let control = Toggle(name, isOn: isOn)
            .toggleStyle(TechniqueEnableStyle())
            .accessibilityLabel(Text(name))
            .accessibilityValue(isOn.wrappedValue ? Text("已启用") : Text("已停用"))
        if #available(macOS 12, *) {
            control.accessibilityRepresentation { Toggle(name, isOn: isOn).toggleStyle(CheckboxToggleStyle()) }
        } else {
            control
        }
    }

    private func editor(_ config: NativeSolverConfig, index: Int, order: [Int], position: Int, reveal: @escaping () -> Void) -> some View {
        let rule = config.rules[index]
        return GroupBox(label: Text(LocalizedStringKey(NativeHintTechnique(key: rule.kind).name))) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("搜索顺序").foregroundColor(.secondary)
                    SettingsInfo("搜索顺序", "列表按此顺序尝试查找已启用的技巧。排在前面的技巧更早被检查。")
                    Text("\(position + 1) / \(order.count)").font(.body.monospacedDigit())
                        .accessibilityIdentifier("settings-technique-position-" + rule.kind)
                    Spacer()
                    ForEach([-1, 1], id: \.self) { direction in
                        Button(direction == -1 ? "上移" : "下移") {
                            guard order.indices.contains(position + direction), let key = section.orderKey else { return }
                            let other = order[position + direction]
                            preferences.changeSolver(config) { next in
                                let value = next.rules[index][keyPath: key]
                                next.rules[index][keyPath: key] = next.rules[other][keyPath: key]
                                next.rules[other][keyPath: key] = value
                            }
                            reveal()
                        }.disabled(!order.indices.contains(position + direction))
                    }
                }
                if section == .solver {
                    SettingsColumns {
                        ExplainedSetting("难度", "使用此技巧会将题目的起始评级提高到至少这一档。总分超过上限时还可升档。") {
                            Picker("难度", selection: Binding(get: { rule.level }, set: { level in
                                preferences.changeSolver(config) { $0.rules[index].level = level }
                            })) {
                                ForEach(1...5, id: \.self) { Text(LocalizedStringKey(NativeBoardAppearance.levelNames[$0])).tag($0) }
                            }.labelsHidden()
                        }
                        ExplainedSetting("基础分", "每次使用此技巧增加的分数。解题总分会影响最终难度。") {
                            SolverNumberField(label: "基础分", value: String(rule.score), range: 0...Int(Int32.max)) { value in
                                preferences.changeSolver(config) { $0.rules[index].score = value }
                            }.id(rule.kind)
                        }
                    }
                }
            }.padding(5)
        }
    }

    private func enabled(_ rule: NativeSolverConfig.Rule) -> Bool {
        switch section {
        case .training: return preferences.training.contains(rule.kind)
        case .progress: return rule.progressEnabled
        case .allSteps: return rule.allEnabled
        default: return rule.enabled
        }
    }
    private func setEnabled(_ indices: [Int], _ value: Bool, _ config: NativeSolverConfig) {
        if section == .training {
            let keys = Set(indices.map { config.rules[$0].kind })
            var next = preferences
            if value { next.training.formUnion(keys) } else { next.training.subtract(keys) }
            preferences = next
            return
        }
        preferences.changeSolver(config) { next in
            for i in indices {
                switch section {
                case .progress: next.rules[i].progressEnabled = value
                case .allSteps: next.rules[i].allEnabled = value
                default: next.rules[i].enabled = value
                }
            }
        }
    }

    private func optionRow(_ field: SolverOption, value: String, set: @escaping (String) -> Void) -> some View {
        let isDigitRow: Bool
        if case .digits = field.control { isDigitRow = true } else { isDigitRow = false }
        return ExplainedSetting(field.name, optionExplanation(field.key), stacked: isDigitRow) {
            optionControl(field, value: value, set: set)
                .disabled(field.key == "restrictChainLength" && config.option("restrictChainSize") == "false")
                .accessibilityIdentifier("settings-solver-" + field.key)
        }
    }

    @ViewBuilder private func optionControl(_ field: SolverOption, value: String, set: @escaping (String) -> Void) -> some View {
        let title = LocalizedStringKey(field.name)
        switch field.control {
        case .toggle:
            Toggle(title, isOn: Binding(get: { value == "true" }, set: { set(String($0)) })).labelsHidden()
        case .number(let range):
            if range.upperBound > 100 {
                SolverNumberField(label: field.name, value: value, range: range) { set(String($0)) }
            } else {
                HStack(spacing: 6) {
                    Text(value).font(.body.monospacedDigit())
                    Stepper(title, value: Binding(get: { Int(value) ?? range.lowerBound }, set: { set(String($0)) }), in: range)
                        .labelsHidden().accessibilityValue(Text(value))
                }
            }
        case .choices(let names):
            Picker(title, selection: Binding(get: { Int(value) ?? 0 }, set: { set(String($0)) })) {
                ForEach(names.indices, id: \.self) { Text(LocalizedStringKey(names[$0])).tag($0) }
            }.labelsHidden()
        case .digits:
            HStack(spacing: 5) {
                ForEach(0..<9) { i in
                    let bits = Array(value)
                    let checked = bits.indices.contains(i) && bits[i] == "1"
                    Button {
                        guard bits.count == 9 else { return }
                        var next = bits; next[i] = checked ? "0" : "1"; set(String(next))
                    } label: {
                        Text(String(i + 1)).frame(minWidth: 14)
                    }.buttonStyle(WorkbenchControlStyle(selected: checked, alignment: .center))
                     .accessibilityLabel("数字 \(i + 1)").accessibilityValue(checked ? "已选" : "未选")
                }
            }
        }
    }
}

private struct TechniqueDropTarget: ViewModifier {
    let type: UTType
    let acceptsTarget: () -> Bool
    let drop: ([NSItemProvider]) -> Bool
    @State private var targeted = false

    func body(content: Content) -> some View {
        content.overlay(
            Rectangle().fill(Color.accentColor).frame(height: 2)
                .opacity(targeted ? 1 : 0)
                .allowsHitTesting(false).accessibilityHidden(true),
            alignment: .top
        )
        .onDrop(of: [type], isTargeted: Binding(get: { targeted },
            set: { targeted = $0 && acceptsTarget() }), perform: drop)
    }
}

private struct TechniqueEnableStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Image(systemName: configuration.isOn ? "checkmark" : "minus")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(configuration.isOn ? .primary : .secondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowStyle())
        .help(configuration.isOn ? Text("停用此技巧") : Text("启用此技巧"))
        .padding(.leading, 3)
    }
}

private struct SolverNumberField: View {
    let label, value: String
    let range: ClosedRange<Int>
    let change: (Int) -> Void
    @State private var draft: String
    @State private var editing = false

    init(label: String, value: String, range: ClosedRange<Int>, change: @escaping (Int) -> Void) {
        self.label = label
        self.value = value
        self.range = range
        self.change = change
        _draft = State(initialValue: value)
    }

    var body: some View {
        TextField(LocalizedStringKey(label), text: Binding(get: { draft }, set: { input in
            draft = input
            if let number = Int(input), range.contains(number), number != Int(value) { change(number) }
        }), onEditingChanged: { active in
            editing = active
            if !active { draft = value }
        }, onCommit: { draft = value })
        .multilineTextAlignment(.trailing).frame(width: 68)
        .onChange(of: value) { newValue in
            if !editing || Int(draft) != Int(newValue) { draft = newValue }
        }
    }
}
