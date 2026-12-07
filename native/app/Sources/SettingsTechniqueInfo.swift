// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct SettingsTechniqueInfo: View {
    let kind: String
    let title: String
    let visual: NativeBoardAppearance
    let general: NativeGeneralOptions
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SettingsInfo(title: title, explanation: SettingsTechniqueGuide.explanation(kind)) {
            if let example = SettingsTechniqueGuide.samples[kind]?.example(visual: visual,
                mode: scheme == .dark ? .dark : .light, general: general) {
                let rows = example.last / 9 - example.first / 9 + 1
                let columns = example.last % 9 - example.first % 9 + 1
                SettingsBoardPreview(example: example)
                    .frame(height: min(196, 206 * CGFloat(rows) / CGFloat(columns)))
                    .accessibilityLabel("技巧棋盘示例")
            }
        }
        .accessibilityIdentifier("settings-technique-info-" + kind)
    }
}

enum SettingsTechniqueGuide {
    static func explanation(_ kind: String) -> String {
        if let description = descriptions[kind] { return description }
        if let size = fishSizes.first(where: { kind.hasSuffix($0.key) })?.value {
            let shape: String
            if kind.contains("MUTANT_") {
                shape = "用 \(size) 个基础单元与 \(size) 个覆盖单元追踪同一个数字。任一侧可混用行、列和宫。"
            } else if kind.contains("FRANKEN_") {
                shape = "用 \(size) 个基础单元与 \(size) 个覆盖单元追踪同一个数字。至少一侧纳入宫。基础侧若用行，覆盖侧则用列，也可行列互换。"
            } else {
                shape = "同一个数字在 \(size) 行中的落点受限于 \(size) 列，或行列互换。"
            }
            if kind.hasPrefix("SASHIMI_") { return shape + "去掉鳍后鱼形缺角。结合基础位置与鳍，排除覆盖单元中的候选。" }
            if kind.hasPrefix("FINNED_") { return shape + "鱼形外有额外落点（鳍）。删数还需要能看见所有相关的鳍。" }
            return shape + "覆盖单元中由鱼形占用的位置确定后，可排除其他同数字候选。"
        }
        return "查看此技巧的适用盘面和推理结果。"
    }

    private static let fishSizes = ["X_WING": 2, "SWORDFISH": 3, "JELLYFISH": 4, "SQUIRMBAG": 5, "WHALE": 6, "LEVIATHAN": 7]
    private static let descriptions = [
        "INCOMPLETE": "求解暂未覆盖剩余格子。该状态用于标记未完成的解题路径。",
        "GIVE_UP": "已启用的技巧未找到后续步骤时，求解器在这里停止。",
        "FULL_HOUSE": "一行、一列或一宫只剩一个空格时，把这个单元唯一缺少的数字填进去。",
        "NAKED_SINGLE": "一个空格只剩一个有效候选时，直接填入该数字。",
        "HIDDEN_SINGLE": "在一个行、列或宫里，某个数字只剩一个落点。即使该格还有别的候选，也应填入该数字。",
        "LOCKED_PAIR": "宫和行（或列）的交集中，两格只含同两个数字。可从该宫和对应行或列的其他格删去这两个数字。",
        "LOCKED_TRIPLE": "宫和行（或列）的交集中，三格的候选合起来只有三个数字。可在两个相交的单元中删去它们的其他落点。",
        "LOCKED_CANDIDATES_1": "宫内同一数字的候选都落在一行或一列。可以删去那一行或列在本宫之外的同数字候选。",
        "LOCKED_CANDIDATES_2": "一行或一列的同数字候选都落在同一宫。可以删去那个宫中位于本行或本列之外的同数字候选。",
        "NAKED_PAIR": "同一单元的两格合起来只有两个候选数字。其他格可删去这两个数字。",
        "NAKED_TRIPLE": "同一单元的三格合起来只有三个候选数字。其他格可删去这三个数字。",
        "NAKED_QUADRUPLE": "同一单元的四格合起来只有四个候选数字。其他格可删去这四个数字。",
        "HIDDEN_PAIR": "知道同一单元的两个数字只能放在同两格，就可以删去这两格里的其他候选。",
        "HIDDEN_TRIPLE": "知道同一单元的三个数字只能放在同三格，就可以删去这三格里的其他候选。",
        "HIDDEN_QUADRUPLE": "知道同一单元的四个数字只能放在同四格，就可以删去这四格里的其他候选。",
        "REMOTE_PAIR": "由含相同两候选的格子连成链，数字沿链交替。能同时看见一对反色格的格子可删去这两个数字。",
        "BUG_PLUS_1": "在唯一解题目中，若一个三值格之外的空格都是双值格，并且候选分布符合 BUG 模式，三值格中的异常候选必须成立。",
        "SKYSCRAPER": "在两行或两列寻找同一数字的两个共轭对，其中一端对齐。能同时看见两个未对齐端点的候选可删除。",
        "TWO_STRING_KITE": "一个行共轭对与一个列共轭对在同宫相接。能同时看见两个远端的同数字候选可删除。",
        "TURBOT_FISH": "用一条弱链连接同一数字的两个强链。可删去能同时看见两个外端的同数字候选。",
        "EMPTY_RECTANGLE": "宫内某数字的候选都落在一条行与一条列上。用宫外的共轭对推导交叉方向中可删的候选。",
        "W_WING": "两个含相同候选的双值格通过其中一个数字的强链相连。能同时看见两格的位置可删掉另一个数字。",
        "XY_WING": "一个双值枢纽连接两个双值翼格。两翼共享的第三个数字能从两翼共同可见的格子删除。",
        "XYZ_WING": "一个三值枢纽包含两个双值翼格的候选。可从同时看见枢纽和两翼的格子删除它们共享的数字。",
        "UNIQUENESS_1": "矩形四角跨两个宫。三个角只剩同一数对时，第四角必须使用数对之外的候选，才能避开双解。",
        "UNIQUENESS_2": "矩形的两个额外角都只有同一个第三候选。依唯一解条件，至少一个角取这个数字，可从两角共同可见的位置删去它。",
        "UNIQUENESS_3": "把同一单元内的两个额外角视作由额外候选构成的一组，与其他格凑成数组后再删数。",
        "UNIQUENESS_4": "额外的两个角中，矩形数对之一形成强链。可删掉这两个角里的另一个矩形数字。",
        "UNIQUENESS_5": "有三个带额外候选的角，或两个对角带同一额外候选。至少一处取额外数字，可在同时看见这些位置的格子排除它。",
        "UNIQUENESS_6": "两个对角是双值格，另两个对角带额外候选。同一个矩形数字在构成矩形的两行两列均受限时，可从带额外候选的两角删去它。",
        "HIDDEN_RECTANGLE": "从矩形角上的强链入手，证明某角的一个候选一旦成立，就会逼出可互换的双解矩形。",
        "AVOIDABLE_RECTANGLE_1": "三个角已填的是可更改数字。第四角需排除会使矩形数对互换而仍满足题目的数字。",
        "AVOIDABLE_RECTANGLE_2": "两个角已填的是可更改数字，另两个角保留相同的额外候选。可从这两个空角共同看见的格子删去额外候选。",
        "SUE_DE_COQ": "找宫和行或列交集的候选，将它们分配给宫内组和行列内组，据此删去两侧的重复候选。",
        "X_CHAIN": "只追踪一个数字，交替连接强链与弱链。两端至少一处为真，可删掉同时看见两端的同数字候选。",
        "XY_CHAIN": "沿含两个候选的格子传递推理。若两端以同一个数字收束，可删去能同时看见两端的同数字候选。",
        "NICE_LOOP": "用交替强弱关系构成环，或用交替推理链连接两个端点。由闭环的起止关系或链端条件得出填数或删数。",
        "GROUPED_NICE_LOOP": "在推理链或环中，把一个单元里的同数字候选位置作为一组参与连接，再利用起止关系得出结论。",
        "ALS_XZ": "两个几乎锁定集通过受限共用数字相连。另一个共用数字至少在一组存在，可从能看见它全部落点的格子删去。",
        "ALS_XY_WING": "一个中间几乎锁定集分别与两翼共享不同的受限共用数字，两翼的另一个共用数字由此可删去部分外部落点。",
        "ALS_XY_CHAIN": "用受限共用数字把多个几乎锁定集串起来，证明两端共享的数字至少在一端出现。",
        "DEATH_BLOSSOM": "从枢纽格的每个候选分别连接一个几乎锁定集。如果每种分支都迫使某数字在花瓣中出现，就可删去与所有相关落点相冲突的候选。",
        "SIMPLE_COLORS": "把同一数字的强链端点交替涂两色。在一色内部出现冲突时删该色，也能删掉同时看见两色的外部候选。",
        "MULTI_COLORS": "连接同一数字的多个独立双色链，利用链组之间的冲突或覆盖关系排除候选。",
        "TEMPLATE_SET": "枚举某数字在全盘的合法摆法。所有摆法都占用的格可填入该数字。",
        "TEMPLATE_DEL": "枚举某数字在全盘的合法摆法。任何摆法都未占用的格可删掉该候选。",
        "FORCING_CHAIN": "沿单条推理链检查假设。若假设导致矛盾，可排除它；若所有备选假设导向同一结果，可确认该结果。",
        "FORCING_NET": "允许多个推理分支汇合，再检查假设是否导致矛盾，或找出所有情况都会发生的结论。",
        "BRUTE_FORCE": "试填候选，发现冲突就回溯，直到找到符合数独规则的完整解。",
        "KRAKEN_FISH": "用推理链验证每个鳍成立时的后果。只有鱼形和每条鳍分支都能排除的候选才可删除。"
    ]

    struct Sample {
        let puzzle: String
        let masks: String
        let record: String
        var fixed: String = ""

        func example(visual: NativeBoardAppearance, mode: BoardColorMode, general: NativeGeneralOptions) -> SettingsBoardExample? {
            let values = puzzle.utf8.map { (49...57).contains($0) ? $0 - 48 : 0 }
            let maskBytes = Array(masks.utf8)
            guard values.count == 81, maskBytes.count == 243, fixed.isEmpty || fixed.utf8.count == 81,
                  let proof = try? NativeLogicalStep(record: record[...]) else { return nil }
            let candidates = stride(from: 0, to: maskBytes.count, by: 3).map {
                UInt16(String(decoding: maskBytes[$0..<$0 + 3], as: UTF8.self), radix: 16) ?? 0
            }
            let fixedCells = fixed.isEmpty ? values.map { $0 != 0 } : fixed.utf8.map { $0 == 49 }
            let board = NativeBoardSnapshot(values: values, fixed: fixedCells,
                candidates: candidates, userCandidates: .init(repeating: 0, count: 81))
            let step = proof.hint()
            let diagram = BoardAnswerDiagram(step: step, board: board)
            let cells = step.premises + diagram.candidates.keys.map { $0 / 10 }
            let context = proof.kind == "FULL_HOUSE" ? proof.house.map { NativeHintReference.house($0).cells } ?? [] : []
            let rows = (cells + context).map { $0 / 9 }
            let columns = (cells + context).map { $0 % 9 }
            let top = min(rows.min() ?? 0, 7), left = min(columns.min() ?? 0, 6)
            let bottom = max(top + 1, rows.max() ?? 0), right = max(left + 2, columns.max() ?? 0)
            var example = SettingsBoardExample(visual: visual, mode: mode, general: general)
            example.frame.page.board = board
            example.frame.answerDiagram = diagram
            example.first = top * 9 + left
            example.last = bottom * 9 + right
            return example
        }
    }
}
