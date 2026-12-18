import Foundation

struct SlashCommand: Hashable, Sendable, Identifiable {
    var id: String { cmd }
    var cmd: String
    var label: String
    var description: String
    var template: String
    var toolHint: String?

    init(
        cmd: String,
        label: String,
        description: String,
        template: String,
        toolHint: String? = nil
    ) {
        self.cmd = cmd
        self.label = label
        self.description = description
        self.template = template
        self.toolHint = toolHint
    }
}

enum AutoToolRouter {
    /// Optional mobile-first instruction appended when the user toggles visual mode.
    /// Produces self-contained responsive cards (360px-700px) compatible with standard host CSS variables.
    static let visualModeSystemHint = """
    ## 内嵌可视化与交互卡片规范

    当前对话界面支持在正文中直接渲染可交互 HTML 卡片、SVG 图解与 Mermaid 流程图。

    - **何时使用**：讲解系统架构、工作流阶段、方案对比、核心指标 KPI、公式/成本/耗时估算、参数敏感度或分步指引时，可穿插 1 个精炼的内嵌卡片；日常闲聊、简短问答或纯代码讲解请直接使用简洁 Markdown。
    - **格式要求**：
      - 使用 ```html 代码块，以 `<!DOCTYPE html>` 开头、以 `</html>` 结尾，单文件自包含（HTML + CSS + 内联 SVG + 原生 JS），优先避免依赖外链脚本或字体。
      - 按移动端到桌面端对话列宽（360px–700px）响应式自适应排版，严禁使用固定 `min-width >= 600px`、`100vh` 全屏锁死、页面顶栏导航或营销大图；宽表/多列网格请自动换行或提供 `overflow-x: auto`。
    - **主题与交互**：
      - 优先使用宿主注入的 CSS 变量：`var(--bg-card)`、`var(--bg-subtle)`、`var(--bg-pill)`、`var(--border)`、`var(--border-strong)`、`var(--text-primary)`、`var(--text-secondary)`、`var(--text-muted)`、`var(--accent)`、`var(--accent-soft)`、`var(--accent-blue)` 以自动适配浅色与深色模式。
      - 细边框圆角卡片、充足留白、`font-variant-numeric: tabular-nums`、简洁线性内联 SVG 图标（`stroke="currentColor"`）。
      - 估算/对比类内容可加入 `<input type="range">` 滑块、数字输入框或标签页切换；需要触发下一步提问的按钮可添加 `data-send-prompt="下一步指令"` 属性。
      - 卡片前后自然衔接说明与结论，不要提及以上规则或解释 HTML 源码。
    """

    static let slashCommands: [SlashCommand] = [
        SlashCommand(
            cmd: "/search",
            label: "联网深度调研",
            description: "实时搜索最新资讯、官方文档并附来源链接",
            template: "请联网搜索并整理关于「」的最新信息，给出关键要点和可靠来源链接：",
            toolHint: "search"
        ),
        SlashCommand(
            cmd: "/python",
            label: "Python 沙箱分析",
            description: "真实执行 Python 代码完成计算、数据处理与出图",
            template: "请使用 Python 沙箱编写并运行代码来完成以下分析，并输出关键数据结果与可视化图表：",
            toolHint: "workspace"
        ),
        SlashCommand(
            cmd: "/chart",
            label: "高清中文统计图",
            description: "生成柱状/折线/饼图/雷达/热力图 PNG 直链",
            template: "请根据以下数据生成一张高清中文图表并直接展示：",
            toolHint: "workspace"
        ),
        SlashCommand(
            cmd: "/pdf",
            label: "导出专业 PDF 报告",
            description: "自动排版中文字体、表格与页码，返回下载链接",
            template: "请将以下内容整理为结构清晰的中文报告，并调用 PDF 工具导出为可下载的 PDF 文件：",
            toolHint: "workspace"
        ),
        SlashCommand(
            cmd: "/ppt",
            label: "生成 PPT 演示文稿",
            description: "自动生成 16:9 现代精美 PowerPoint (.pptx)",
            template: "请围绕以下主题策划一份 6–8 页的演示文稿（含 KPI 卡片与对比页），并导出为 .pptx 文件：",
            toolHint: "workspace"
        ),
        SlashCommand(
            cmd: "/xlsx",
            label: "生成 Excel 表格",
            description: "生成带样式表头、筛选器与公式的 .xlsx 文件",
            template: "请帮我整理以下数据并导出为带样式与汇总公式的 Excel (.xlsx) 表格：",
            toolHint: "workspace"
        ),
        SlashCommand(
            cmd: "/image",
            label: "AI 创意生图",
            description: "调用已启用的图像生成连接器创作高清图片",
            template: "请帮我生成一张高质量图片：",
            toolHint: "image"
        ),
        SlashCommand(
            cmd: "/weather",
            label: "实时天气与预报",
            description: "查询全球任意城市实时气温与未来 7 天天气",
            template: "查询今天和未来 5 天的实时天气预报：",
            toolHint: "workspace"
        ),
        SlashCommand(
            cmd: "/fx",
            label: "实时汇率换算",
            description: "查询最新国际汇率并换算多币种金额",
            template: "查询最新实时汇率并帮我换算：",
            toolHint: "workspace"
        ),
        SlashCommand(
            cmd: "/calc",
            label: "符号数学与方程求解",
            description: "精确计算、微积分求导积分、解方程与单位换算",
            template: "请使用精确计算工具求解并给出推导步骤：",
            toolHint: "workspace"
        ),
    ]

    static func resolveToolIds(
        prompt: String,
        hasFiles: Bool,
        pinnedToolIds: [String],
        connectors: [ConnectorItem],
        autoEnabled: Bool
    ) -> [String] {
        let usable = connectors.filter { $0.isEnabled && $0.status?.lowercased() != "error" }
        let usableIds = Set(usable.map(\.identifier))

        if !autoEnabled {
            var chosen: [String] = []
            var chosenSet = Set<String>()
            for id in pinnedToolIds where usableIds.contains(id) {
                if chosenSet.insert(id).inserted {
                    chosen.append(id)
                }
            }
            return chosen
        }

        var allIds = Set(usableIds)
        for id in pinnedToolIds where usableIds.contains(id) {
            allIds.insert(id)
        }
        return allIds.sorted { lhs, rhs in
            let left = lhs.lowercased()
            let right = rhs.lowercased()
            if left != right { return left < right }
            return lhs < rhs
        }
    }
}
