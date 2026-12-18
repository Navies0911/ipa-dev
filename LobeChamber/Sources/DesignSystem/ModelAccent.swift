import SwiftUI

/// Brand-aligned signature palette for each model family / smart-routing mode.
/// Powers the composer's luminous glow strip, focused border, send button, model dots,
/// and draggable thinking-effort slider.
struct ModelAccent: Sendable, Equatable {
    let key: String
    let primary: Color
    let secondary: Color
    let gradientColors: [Color]
    let glow: Color
    let foreground: Color
    let usesGradientDot: Bool

    var linearGradient: LinearGradient {
        LinearGradient(
            colors: gradientColors,
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    var buttonGradient: LinearGradient {
        LinearGradient(
            colors: [primary, secondary],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    func softBackground(isDark: Bool) -> Color {
        primary.opacity(isDark ? 0.17 : 0.11)
    }

    func borderColor(isDark: Bool, focused: Bool) -> Color {
        if focused {
            return primary.opacity(isDark ? 0.65 : 0.52)
        }
        return primary.opacity(isDark ? 0.28 : 0.20)
    }

    static func resolve(modelId: String?, theme: AppTheme) -> ModelAccent {
        let lower = (modelId ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dark = theme.isDark

        // Smart-routing groups (checked before vendor keywords when unambiguous)
        if lower.contains("auto-smart") {
            let c1 = Color(hex: dark ? "#38BDF8" : "#0284C7")
            let c2 = Color(hex: dark ? "#A78BFA" : "#7C3AED")
            let c3 = Color(hex: dark ? "#F472B6" : "#DB2777")
            return ModelAccent(
                key: "auto-smart",
                primary: c2,
                secondary: c3,
                gradientColors: [c1, c2, c3],
                glow: c2,
                foreground: .white,
                usesGradientDot: true
            )
        }
        if lower.contains("engineering") {
            let c1 = Color(hex: dark ? "#34D399" : "#059669")
            let c2 = Color(hex: dark ? "#22D3EE" : "#0891B2")
            return ModelAccent(
                key: "engineering",
                primary: c2,
                secondary: c1,
                gradientColors: [c1, c2, Color(hex: dark ? "#38BDF8" : "#0284C7")],
                glow: c2,
                foreground: dark ? Color(hex: "#071316") : .white,
                usesGradientDot: true
            )
        }
        if lower.contains("high-quality") {
            let c1 = Color(hex: dark ? "#C084FC" : "#9333EA")
            let c2 = Color(hex: dark ? "#F472B6" : "#DB2777")
            return ModelAccent(
                key: "high-quality",
                primary: c1,
                secondary: c2,
                gradientColors: [Color(hex: dark ? "#A855F7" : "#7E22CE"), c1, c2],
                glow: c1,
                foreground: .white,
                usesGradientDot: true
            )
        }
        if lower.contains("balanced") {
            let c1 = Color(hex: dark ? "#818CF8" : "#4F46E5")
            let c2 = Color(hex: dark ? "#60A5FA" : "#2563EB")
            return ModelAccent(
                key: "balanced",
                primary: c1,
                secondary: c2,
                gradientColors: [c1, c2],
                glow: c1,
                foreground: .white,
                usesGradientDot: true
            )
        }
        if lower.contains("fast-accurate") || lower.contains("fast-cheap") || lower.hasSuffix("/fast") {
            let c1 = Color(hex: dark ? "#FBBF24" : "#D97706")
            let c2 = Color(hex: dark ? "#FB923C" : "#EA580C")
            return ModelAccent(
                key: "fast",
                primary: c1,
                secondary: c2,
                gradientColors: [c1, c2],
                glow: c1,
                foreground: dark ? Color(hex: "#181004") : .white,
                usesGradientDot: true
            )
        }

        // Direct model vendors
        if lower.contains("claude") || lower.contains("anthropic") {
            // Signature Anthropic terracotta / warm coral-amber
            let c1 = Color(hex: dark ? "#E58969" : "#C96442")
            let c2 = Color(hex: dark ? "#F0A882" : "#DE7E56")
            return ModelAccent(
                key: "claude",
                primary: c1,
                secondary: c2,
                gradientColors: [Color(hex: dark ? "#D97757" : "#B85535"), c1, c2],
                glow: c1,
                foreground: dark ? Color(hex: "#170D09") : .white,
                usesGradientDot: false
            )
        }
        if lower.contains("gpt") || lower.contains("openai") || lower.contains("codex")
            || lower.contains("/o1") || lower.contains("/o3") || lower.contains("/o4") {
            // Signature OpenAI emerald / mint-teal
            let c1 = Color(hex: dark ? "#19C39A" : "#10A37F")
            let c2 = Color(hex: dark ? "#34D399" : "#0D8A6B")
            return ModelAccent(
                key: "openai",
                primary: c1,
                secondary: c2,
                gradientColors: [Color(hex: dark ? "#10A37F" : "#0B8769"), c1, Color(hex: dark ? "#2DD4BF" : "#14B8A6")],
                glow: c1,
                foreground: dark ? Color(hex: "#041611") : .white,
                usesGradientDot: false
            )
        }
        if lower.contains("gemini") || lower.contains("google") {
            // Signature Google Gemini blue -> violet -> rose aurora
            let blue = Color(hex: dark ? "#60A5FA" : "#4285F4")
            let violet = Color(hex: dark ? "#A78BFA" : "#9B72CB")
            let rose = Color(hex: dark ? "#F07A85" : "#D96570")
            return ModelAccent(
                key: "gemini",
                primary: blue,
                secondary: violet,
                gradientColors: [blue, violet, rose],
                glow: violet,
                foreground: .white,
                usesGradientDot: true
            )
        }
        if lower.contains("deepseek") {
            // Signature DeepSeek electric royal blue
            let c1 = Color(hex: dark ? "#6B86FF" : "#4D6BFE")
            let c2 = Color(hex: dark ? "#38BDF8" : "#2563EB")
            return ModelAccent(
                key: "deepseek",
                primary: c1,
                secondary: c2,
                gradientColors: [Color(hex: dark ? "#4D6BFE" : "#3B5BDB"), c1, c2],
                glow: c1,
                foreground: .white,
                usesGradientDot: false
            )
        }
        if lower.contains("qwen") {
            let c1 = Color(hex: dark ? "#8B5CF6" : "#615CED")
            let c2 = Color(hex: dark ? "#A78BFA" : "#7C3AED")
            return ModelAccent(
                key: "qwen",
                primary: c1,
                secondary: c2,
                gradientColors: [c1, c2],
                glow: c1,
                foreground: .white,
                usesGradientDot: false
            )
        }
        if lower.contains("kimi") || lower.contains("moonshot") {
            let c1 = Color(hex: dark ? "#38BDF8" : "#0EA5E9")
            let c2 = Color(hex: dark ? "#818CF8" : "#6366F1")
            return ModelAccent(
                key: "kimi",
                primary: c1,
                secondary: c2,
                gradientColors: [c1, c2],
                glow: c1,
                foreground: dark ? Color(hex: "#06131C") : .white,
                usesGradientDot: false
            )
        }
        if lower.contains("glm") || lower.contains("zhipu") {
            let c1 = Color(hex: dark ? "#60A5FA" : "#2563EB")
            let c2 = Color(hex: dark ? "#38BDF8" : "#0284C7")
            return ModelAccent(
                key: "glm",
                primary: c1,
                secondary: c2,
                gradientColors: [c1, c2],
                glow: c1,
                foreground: .white,
                usesGradientDot: false
            )
        }
        if lower.contains("grok") || lower.contains("xai") {
            let c1 = Color(hex: dark ? "#E2E8F0" : "#475569")
            let c2 = Color(hex: dark ? "#94A3B8" : "#1E293B")
            return ModelAccent(
                key: "grok",
                primary: c1,
                secondary: c2,
                gradientColors: [c1, c2],
                glow: c1,
                foreground: dark ? Color(hex: "#0B0E12") : .white,
                usesGradientDot: false
            )
        }
        if lower.contains("mistral") {
            let c1 = Color(hex: dark ? "#FB923C" : "#F97316")
            let c2 = Color(hex: dark ? "#FACC15" : "#EAB308")
            return ModelAccent(
                key: "mistral",
                primary: c1,
                secondary: c2,
                gradientColors: [c1, c2],
                glow: c1,
                foreground: dark ? Color(hex: "#1C1003") : .white,
                usesGradientDot: false
            )
        }
        if lower.contains("llama") || lower.contains("meta") {
            let c1 = Color(hex: dark ? "#38BDF8" : "#0081FB")
            let c2 = Color(hex: dark ? "#60A5FA" : "#0064E0")
            return ModelAccent(
                key: "llama",
                primary: c1,
                secondary: c2,
                gradientColors: [c1, c2],
                glow: c1,
                foreground: .white,
                usesGradientDot: false
            )
        }

        // Fallback to active app theme accent
        return ModelAccent(
            key: "theme-\(theme.preset.rawValue)",
            primary: theme.accentPrimary,
            secondary: theme.accentPrimary,
            gradientColors: [theme.accentPrimary, theme.accentPrimary.opacity(0.85)],
            glow: theme.accentPrimary,
            foreground: theme.accentPrimaryFg,
            usesGradientDot: false
        )
    }
}

/// Small crisp colored indicator dot for model pills and picker rows.
struct ModelAccentDot: View {
    let accent: ModelAccent
    var size: CGFloat = 7
    var glowing: Bool = false

    var body: some View {
        Circle()
            .fill(accent.usesGradientDot ? AnyShapeStyle(accent.buttonGradient) : AnyShapeStyle(accent.primary))
            .frame(width: size, height: size)
            .shadow(
                color: glowing ? accent.glow.opacity(0.65) : .clear,
                radius: glowing ? 4 : 0,
                x: 0,
                y: 0
            )
    }
}
