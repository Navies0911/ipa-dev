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

    private static let searchRegex = try? NSRegularExpression(
        pattern: "(联网|搜索|搜一下|查一下|查一查|最新|今天|今日|昨天|本周|近期|新闻|热搜|动态|发布会|股价|价格|行情|官网|文档|攻略|评测|对比一下.*202[567]|github|arxiv|reddit|hacker\\s?news|http://|https://|web\\s?search|latest|news\\b)",
        options: [.caseInsensitive]
    )

    private static let imageRegex = try? NSRegularExpression(
        pattern: "(生图|画一张|画个|画一个.*(图|插画|海报|头像|logo|壁纸|图标|照片|风景)|生成.*(图片|图像|海报|封面|插画|配图|头像|概念图|效果图|logo)|画幅|绘一张|文生图|以图生图|generate\\s+(an?\\s+)?image|draw\\s+(a|an|me)\\b|illustration|poster)",
        options: [.caseInsensitive]
    )

    private static let workspaceRegex = try? NSRegularExpression(
        pattern: "(python|运行代码|跑一下代码|执行代码|沙箱|数据分析|拟合|回归|蒙特卡洛|图表|柱状图|折线图|饼图|雷达图|热力图|散点图|画个图|可视化图表|导出|生成\\s*(pdf|word|docx|excel|xlsx|ppt|pptx|csv|zip|压缩包|文件|html|二维码|qrcode)|做成\\s*(pdf|word|excel|ppt|表格|文件|压缩包|网页)|发我文件|给我文件|下载链接|打包|二维码|天气|气温|下雨|预报|汇率|换算|美元|人民币|日元|欧元|港币|英镑|几点|时间|时区|星期几|工作日|倒计时|解方程|求导|积分|化简|因式分解|微积分|计算一下|精确计算|解析(文档|pdf|excel|word|ppt)|读取(pdf|excel|word|ppt)|base64|sha256|md5|uuid|jwt|正则|cron|diff|yaml|json格式|rss|抓取网页)",
        options: [.caseInsensitive]
    )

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

        var chosen: [String] = []
        var chosenSet = Set<String>()
        for id in pinnedToolIds where usableIds.contains(id) {
            if chosenSet.insert(id).inserted {
                chosen.append(id)
            }
        }

        guard autoEnabled else { return chosen }

        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)

        if let searchConn = usable.first(where: { $0.identifier.lowercased().contains("search") }),
           matches(searchRegex, in: trimmed),
           chosenSet.insert(searchConn.identifier).inserted {
            chosen.append(searchConn.identifier)
        }

        if let imageConn = usable.first(where: { $0.identifier.lowercased().contains("image") }),
           matches(imageRegex, in: trimmed),
           chosenSet.insert(imageConn.identifier).inserted {
            chosen.append(imageConn.identifier)
        }

        if let workspaceConn = usable.first(where: { $0.identifier.lowercased().contains("workspace") }),
           (hasFiles || matches(workspaceRegex, in: trimmed)),
           chosenSet.insert(workspaceConn.identifier).inserted {
            chosen.append(workspaceConn.identifier)
        }

        return chosen
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex, !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
