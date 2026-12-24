import SwiftUI

struct AppTheme: Sendable, Equatable {
    let preset: ThemePreset
    let isDark: Bool

    // Surfaces
    let bgCanvas, bgSidebar, bgElevated, bgTile, bgTileInset: Color
    let bgUserBubble, borderUserBubble: Color

    // Text (textMuted maintains >= 4.5:1 WCAG AA contrast across all 4 variants & tiles)
    let textPrimary, textSecondary, textMuted, textSeparator: Color

    // Accent & Links & Inline Code
    let accentPrimary, accentPrimaryFg, link: Color
    let inlineCodeText, inlineCodeBg: Color
    let selectionFill, divider: Color

    // Status (strictly reserved for state — never decorative)
    let statusRunning, statusAttention, statusCompleted, statusError: Color
    let statusRunningBg, statusAttentionBg, statusCompletedBg, statusErrorBg: Color

    // Code & Diff (Vitesse-inspired palette)
    let codeBg, diffAddedBg, diffRemovedBg: Color
    let syntaxComment, syntaxKeyword, syntaxString, syntaxNumber, syntaxFunction, syntaxType, syntaxVariable, syntaxOperator: Color

    // Semantic accent & ambient tokens (computed; preserves memberwise init & Equatable)
    var accentSoftBg: Color {
        accentPrimary.opacity(isDark ? 0.16 : 0.10)
    }

    var accentBorder: Color {
        accentPrimary.opacity(isDark ? 0.42 : 0.34)
    }

    var ambientGlow: RadialGradient {
        RadialGradient(
            colors: [
                accentPrimary.opacity(isDark ? 0.14 : 0.065),
                accentPrimary.opacity(isDark ? 0.045 : 0.02),
                .clear,
            ],
            center: UnitPoint(x: 0.5, y: 0.16),
            startRadius: 12,
            endRadius: 360
        )
    }

    static func resolve(preset: ThemePreset, colorScheme: ColorScheme) -> AppTheme {
        let dark = (colorScheme == .dark)
        switch (preset, dark) {
        case (.porcelain, false): return porcelainLight
        case (.porcelain, true):  return porcelainDark
        case (.studio, false):    return studioLight
        case (.studio, true):     return studioDark
        }
    }
}

// MARK: - Presets

private extension AppTheme {
    static let porcelainLight = AppTheme(
        preset: .porcelain,
        isDark: false,
        bgCanvas: Color(hex: "#FCFBF8"),
        bgSidebar: Color(hex: "#F5F3EF"),
        bgElevated: Color(hex: "#FFFFFF"),
        bgTile: Color(hex: "#F2F0EB"),
        bgTileInset: Color(hex: "#EAE7E0"),
        bgUserBubble: Color(hex: "#F3EAE3"),
        borderUserBubble: Color(hex: "#E3D2C5"),
        textPrimary: Color(hex: "#22211D"),
        textSecondary: Color(hex: "#4D4B45"),
        textMuted: Color(hex: "#66645C"),
        textSeparator: Color(hex: "#A9A59B"),
        accentPrimary: Color(hex: "#B55017"),
        accentPrimaryFg: Color(hex: "#FFFFFF"),
        link: Color(hex: "#236B8E"),
        inlineCodeText: Color(hex: "#27606A"),
        inlineCodeBg: Color(hex: "#ECEAE4"),
        selectionFill: Color(hex: "#22211D", opacity: 0.08),
        divider: Color(hex: "#E4E0D8"),
        statusRunning: Color(hex: "#2B6CB8"),
        statusAttention: Color(hex: "#8F6A10"),
        statusCompleted: Color(hex: "#4A742E"),
        statusError: Color(hex: "#B7473D"),
        statusRunningBg: Color(hex: "#2B6CB8", opacity: 0.11),
        statusAttentionBg: Color(hex: "#8F6A10", opacity: 0.11),
        statusCompletedBg: Color(hex: "#4A742E", opacity: 0.11),
        statusErrorBg: Color(hex: "#B7473D", opacity: 0.11),
        codeBg: Color(hex: "#F8F7F4"),
        diffAddedBg: Color(hex: "#1F8A36", opacity: 0.14),
        diffRemovedBg: Color(hex: "#C4413B", opacity: 0.14),
        syntaxComment: Color(hex: "#6A7E6A"),
        syntaxKeyword: Color(hex: "#15764E"),
        syntaxString: Color(hex: "#BE5B47"),
        syntaxNumber: Color(hex: "#177B8F"),
        syntaxFunction: Color(hex: "#4D8618"),
        syntaxType: Color(hex: "#0E8091"),
        syntaxVariable: Color(hex: "#B37024"),
        syntaxOperator: Color(hex: "#B54B4E")
    )

    static let porcelainDark = AppTheme(
        preset: .porcelain,
        isDark: true,
        bgCanvas: Color(hex: "#11100F"),
        bgSidebar: Color(hex: "#0C0B0A"),
        bgElevated: Color(hex: "#1B1918"),
        bgTile: Color(hex: "#181615"),
        bgTileInset: Color(hex: "#211F1D"),
        bgUserBubble: Color(hex: "#2B1D14"),
        borderUserBubble: Color(hex: "#462E1F"),
        textPrimary: Color(hex: "#ECE8DE"),
        textSecondary: Color(hex: "#B8B3A7"),
        textMuted: Color(hex: "#989489"),
        textSeparator: Color(hex: "#57544D"),
        accentPrimary: Color(hex: "#DE7E49"),
        accentPrimaryFg: Color(hex: "#11100F"),
        link: Color(hex: "#66A8C4"),
        inlineCodeText: Color(hex: "#80BAC4"),
        inlineCodeBg: Color(hex: "#1E1D1B"),
        selectionFill: Color(hex: "#ECE8DE", opacity: 0.11),
        divider: Color(hex: "#262422"),
        statusRunning: Color(hex: "#4EA1E8"),
        statusAttention: Color(hex: "#D18A1C"),
        statusCompleted: Color(hex: "#74AE4E"),
        statusError: Color(hex: "#DE5D4C"),
        statusRunningBg: Color(hex: "#4EA1E8", opacity: 0.15),
        statusAttentionBg: Color(hex: "#D18A1C", opacity: 0.15),
        statusCompletedBg: Color(hex: "#74AE4E", opacity: 0.15),
        statusErrorBg: Color(hex: "#DE5D4C", opacity: 0.15),
        codeBg: Color(hex: "#0B0A09"),
        diffAddedBg: Color(hex: "#4D934E", opacity: 0.18),
        diffRemovedBg: Color(hex: "#E0605C", opacity: 0.18),
        syntaxComment: Color(hex: "#7D917D"),
        syntaxKeyword: Color(hex: "#42A354"),
        syntaxString: Color(hex: "#D88574"),
        syntaxNumber: Color(hex: "#2FA69B"),
        syntaxFunction: Color(hex: "#7EB056"),
        syntaxType: Color(hex: "#4BA1B5"),
        syntaxVariable: Color(hex: "#C8965A"),
        syntaxOperator: Color(hex: "#DC6C6E")
    )

    static let studioLight = AppTheme(
        preset: .studio,
        isDark: false,
        bgCanvas: Color(hex: "#FCFCFA"),
        bgSidebar: Color(hex: "#F5F4F0"),
        bgElevated: Color(hex: "#FFFFFF"),
        bgTile: Color(hex: "#F4F3EF"),
        bgTileInset: Color(hex: "#ECEAE4"),
        bgUserBubble: Color(hex: "#EEF2F9"),
        borderUserBubble: Color(hex: "#D5E0F5"),
        textPrimary: Color(hex: "#16181D"),
        textSecondary: Color(hex: "#4C535F"),
        textMuted: Color(hex: "#5D6470"),
        textSeparator: Color(hex: "#9AA0AA"),
        accentPrimary: Color(hex: "#2563EB"),
        accentPrimaryFg: Color(hex: "#FFFFFF"),
        link: Color(hex: "#2563EB"),
        inlineCodeText: Color(hex: "#1F5568"),
        inlineCodeBg: Color(hex: "#ECEAE4"),
        selectionFill: Color(hex: "#2563EB", opacity: 0.088),
        divider: Color(hex: "#18181B", opacity: 0.075),
        statusRunning: Color(hex: "#2563EB"),
        statusAttention: Color(hex: "#9A6B0D"),
        statusCompleted: Color(hex: "#3F7A38"),
        statusError: Color(hex: "#C2413A"),
        statusRunningBg: Color(hex: "#2563EB", opacity: 0.11),
        statusAttentionBg: Color(hex: "#9A6B0D", opacity: 0.11),
        statusCompletedBg: Color(hex: "#3F7A38", opacity: 0.11),
        statusErrorBg: Color(hex: "#C2413A", opacity: 0.11),
        codeBg: Color(hex: "#F4F3EF"),
        diffAddedBg: Color(hex: "#1F8A36", opacity: 0.14),
        diffRemovedBg: Color(hex: "#C4413B", opacity: 0.14),
        syntaxComment: Color(hex: "#6A7E6A"),
        syntaxKeyword: Color(hex: "#15764E"),
        syntaxString: Color(hex: "#BE5B47"),
        syntaxNumber: Color(hex: "#177B8F"),
        syntaxFunction: Color(hex: "#4D8618"),
        syntaxType: Color(hex: "#0E8091"),
        syntaxVariable: Color(hex: "#B37024"),
        syntaxOperator: Color(hex: "#B54B4E")
    )

    static let studioDark = AppTheme(
        preset: .studio,
        isDark: true,
        bgCanvas: Color(hex: "#0E1015"),
        bgSidebar: Color(hex: "#0A0C10"),
        bgElevated: Color(hex: "#171A22"),
        bgTile: Color(hex: "#13161D"),
        bgTileInset: Color(hex: "#1E222C"),
        bgUserBubble: Color(hex: "#1B2232"),
        borderUserBubble: Color(hex: "#2B364E"),
        textPrimary: Color(hex: "#F3F5F9"),
        textSecondary: Color(hex: "#A6B0C0"),
        textMuted: Color(hex: "#8C96A8"),
        textSeparator: Color(hex: "#525B6B"),
        accentPrimary: Color(hex: "#60A5FA"),
        accentPrimaryFg: Color(hex: "#0A0C10"),
        link: Color(hex: "#60A5FA"),
        inlineCodeText: Color(hex: "#81C0D6"),
        inlineCodeBg: Color(hex: "#1E222C"),
        selectionFill: Color(hex: "#60A5FA", opacity: 0.14),
        divider: Color(hex: "#FFFFFF", opacity: 0.072),
        statusRunning: Color(hex: "#4EA1E8"),
        statusAttention: Color(hex: "#D69324"),
        statusCompleted: Color(hex: "#74AE4E"),
        statusError: Color(hex: "#E06152"),
        statusRunningBg: Color(hex: "#4EA1E8", opacity: 0.15),
        statusAttentionBg: Color(hex: "#D69324", opacity: 0.15),
        statusCompletedBg: Color(hex: "#74AE4E", opacity: 0.15),
        statusErrorBg: Color(hex: "#E06152", opacity: 0.15),
        codeBg: Color(hex: "#0A0C10"),
        diffAddedBg: Color(hex: "#4D934E", opacity: 0.18),
        diffRemovedBg: Color(hex: "#E0605C", opacity: 0.18),
        syntaxComment: Color(hex: "#7D917D"),
        syntaxKeyword: Color(hex: "#42A354"),
        syntaxString: Color(hex: "#D88574"),
        syntaxNumber: Color(hex: "#2FA69B"),
        syntaxFunction: Color(hex: "#7EB056"),
        syntaxType: Color(hex: "#4BA1B5"),
        syntaxVariable: Color(hex: "#C8965A"),
        syntaxOperator: Color(hex: "#DC6C6E")
    )
}

// MARK: - CSS Hex Palette (for sandboxed WKWebView cards)

struct OCWebPalette: Sendable, Equatable {
    let bgCanvas: String
    let bgTile: String
    let bgElevated: String
    let bgCard: String
    let bgSubtle: String
    let bgPill: String
    let border: String
    let borderStrong: String
    let textPrimary: String
    let textSecondary: String
    let textMuted: String
    let accent: String
    let accentSoft: String
    let accentBlue: String
    let accentBlueSoft: String
    let link: String
    let divider: String
    let codeBg: String
}

extension AppTheme {
    var webPalette: OCWebPalette {
        switch (preset, isDark) {
        case (.porcelain, false):
            return OCWebPalette(
                bgCanvas: "#FCFBF8",
                bgTile: "#F2F0EB",
                bgElevated: "#FFFFFF",
                bgCard: "#FFFFFF",
                bgSubtle: "#F4F3EF",
                bgPill: "#EAE7E0",
                border: "rgba(34, 33, 29, 0.10)",
                borderStrong: "rgba(34, 33, 29, 0.18)",
                textPrimary: "#22211D",
                textSecondary: "#4D4B45",
                textMuted: "#66645C",
                accent: "#B55017",
                accentSoft: "rgba(181, 80, 23, 0.12)",
                accentBlue: "#2563EB",
                accentBlueSoft: "rgba(37, 99, 235, 0.10)",
                link: "#236B8E",
                divider: "#E4E0D8",
                codeBg: "#F8F7F4"
            )
        case (.porcelain, true):
            return OCWebPalette(
                bgCanvas: "#11100F",
                bgTile: "#181615",
                bgElevated: "#1B1918",
                bgCard: "#1B1918",
                bgSubtle: "#161413",
                bgPill: "#23211F",
                border: "rgba(255, 255, 255, 0.10)",
                borderStrong: "rgba(255, 255, 255, 0.18)",
                textPrimary: "#ECE8DE",
                textSecondary: "#B8B3A7",
                textMuted: "#989489",
                accent: "#DE7E49",
                accentSoft: "rgba(222, 126, 73, 0.16)",
                accentBlue: "#60A5FA",
                accentBlueSoft: "rgba(96, 165, 250, 0.14)",
                link: "#66A8C4",
                divider: "#262422",
                codeBg: "#0B0A09"
            )
        case (.studio, false):
            return OCWebPalette(
                bgCanvas: "#FCFCFA",
                bgTile: "#F4F3EF",
                bgElevated: "#FFFFFF",
                bgCard: "#FFFFFF",
                bgSubtle: "#F5F4F0",
                bgPill: "#ECEAE4",
                border: "rgba(24, 24, 27, 0.075)",
                borderStrong: "rgba(24, 24, 27, 0.14)",
                textPrimary: "#16181D",
                textSecondary: "#4C535F",
                textMuted: "#5D6470",
                accent: "#2563EB",
                accentSoft: "rgba(37, 99, 235, 0.10)",
                accentBlue: "#2563EB",
                accentBlueSoft: "rgba(37, 99, 235, 0.10)",
                link: "#2563EB",
                divider: "rgba(24, 24, 27, 0.075)",
                codeBg: "#F4F3EF"
            )
        case (.studio, true):
            return OCWebPalette(
                bgCanvas: "#0E1015",
                bgTile: "#13161D",
                bgElevated: "#171A22",
                bgCard: "#171A22",
                bgSubtle: "#13161D",
                bgPill: "#1E222C",
                border: "rgba(255, 255, 255, 0.072)",
                borderStrong: "rgba(255, 255, 255, 0.14)",
                textPrimary: "#F3F5F9",
                textSecondary: "#A6B0C0",
                textMuted: "#8C96A8",
                accent: "#60A5FA",
                accentSoft: "rgba(96, 165, 250, 0.14)",
                accentBlue: "#60A5FA",
                accentBlueSoft: "rgba(96, 165, 250, 0.14)",
                link: "#60A5FA",
                divider: "rgba(255, 255, 255, 0.072)",
                codeBg: "#0A0C10"
            )
        }
    }
}

// MARK: - Environment

struct AppThemeKey: EnvironmentKey {
    static let defaultValue: AppTheme = .resolve(preset: .studio, colorScheme: .dark)
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}
