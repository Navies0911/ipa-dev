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
            colors: [accentPrimary.opacity(isDark ? 0.13 : 0.075), .clear],
            center: UnitPoint(x: 0.5, y: 0.14),
            startRadius: 10,
            endRadius: 340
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
        bgCanvas: Color(hex: "#FCFCFD"),
        bgSidebar: Color(hex: "#F4F5F8"),
        bgElevated: Color(hex: "#FFFFFF"),
        bgTile: Color(hex: "#F1F3F7"),
        bgTileInset: Color(hex: "#E8EBF1"),
        bgUserBubble: Color(hex: "#EEF2F9"),
        borderUserBubble: Color(hex: "#D8E2F2"),
        textPrimary: Color(hex: "#1F242D"),
        textSecondary: Color(hex: "#4B5563"),
        textMuted: Color(hex: "#5B6678"),
        textSeparator: Color(hex: "#9AA3B2"),
        accentPrimary: Color(hex: "#2563EB"),
        accentPrimaryFg: Color(hex: "#FFFFFF"),
        link: Color(hex: "#2563EB"),
        inlineCodeText: Color(hex: "#275D7A"),
        inlineCodeBg: Color(hex: "#ECEFF5"),
        selectionFill: Color(hex: "#1F242D", opacity: 0.08),
        divider: Color(hex: "#E1E5ED"),
        statusRunning: Color(hex: "#2B6CB8"),
        statusAttention: Color(hex: "#8F6A10"),
        statusCompleted: Color(hex: "#4A742E"),
        statusError: Color(hex: "#B7473D"),
        statusRunningBg: Color(hex: "#2B6CB8", opacity: 0.11),
        statusAttentionBg: Color(hex: "#8F6A10", opacity: 0.11),
        statusCompletedBg: Color(hex: "#4A742E", opacity: 0.11),
        statusErrorBg: Color(hex: "#B7473D", opacity: 0.11),
        codeBg: Color(hex: "#F6F7FA"),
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
        bgCanvas: Color(hex: "#13161C"),
        bgSidebar: Color(hex: "#0E1116"),
        bgElevated: Color(hex: "#1B1F27"),
        bgTile: Color(hex: "#181C24"),
        bgTileInset: Color(hex: "#222733"),
        bgUserBubble: Color(hex: "#222734"),
        borderUserBubble: Color(hex: "#323B4F"),
        textPrimary: Color(hex: "#E2E6EE"),
        textSecondary: Color(hex: "#A4ADBC"),
        textMuted: Color(hex: "#909BAC"),
        textSeparator: Color(hex: "#525B6B"),
        accentPrimary: Color(hex: "#60A5FA"),
        accentPrimaryFg: Color(hex: "#0E1116"),
        link: Color(hex: "#60A5FA"),
        inlineCodeText: Color(hex: "#7EC0DE"),
        inlineCodeBg: Color(hex: "#202530"),
        selectionFill: Color(hex: "#E2E6EE", opacity: 0.11),
        divider: Color(hex: "#252B36"),
        statusRunning: Color(hex: "#4EA1E8"),
        statusAttention: Color(hex: "#D18A1C"),
        statusCompleted: Color(hex: "#74AE4E"),
        statusError: Color(hex: "#DE5D4C"),
        statusRunningBg: Color(hex: "#4EA1E8", opacity: 0.15),
        statusAttentionBg: Color(hex: "#D18A1C", opacity: 0.15),
        statusCompletedBg: Color(hex: "#74AE4E", opacity: 0.15),
        statusErrorBg: Color(hex: "#DE5D4C", opacity: 0.15),
        codeBg: Color(hex: "#0B0D12"),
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
                bgCanvas: "#FCFCFD",
                bgTile: "#F1F3F7",
                bgElevated: "#FFFFFF",
                bgCard: "#FFFFFF",
                bgSubtle: "#F4F5F8",
                bgPill: "#E8EBF1",
                border: "rgba(24, 24, 27, 0.085)",
                borderStrong: "rgba(24, 24, 27, 0.16)",
                textPrimary: "#1F242D",
                textSecondary: "#4B5563",
                textMuted: "#5B6678",
                accent: "#2563EB",
                accentSoft: "rgba(37, 99, 235, 0.10)",
                accentBlue: "#2563EB",
                accentBlueSoft: "rgba(37, 99, 235, 0.10)",
                link: "#2563EB",
                divider: "#E1E5ED",
                codeBg: "#F6F7FA"
            )
        case (.studio, true):
            return OCWebPalette(
                bgCanvas: "#13161C",
                bgTile: "#181C24",
                bgElevated: "#1B1F27",
                bgCard: "#1B1F27",
                bgSubtle: "#161920",
                bgPill: "#222733",
                border: "rgba(255, 255, 255, 0.095)",
                borderStrong: "rgba(255, 255, 255, 0.18)",
                textPrimary: "#E2E6EE",
                textSecondary: "#A4ADBC",
                textMuted: "#909BAC",
                accent: "#60A5FA",
                accentSoft: "rgba(96, 165, 250, 0.14)",
                accentBlue: "#60A5FA",
                accentBlueSoft: "rgba(96, 165, 250, 0.14)",
                link: "#60A5FA",
                divider: "#252B36",
                codeBg: "#0B0D12"
            )
        }
    }
}

// MARK: - Environment

struct AppThemeKey: EnvironmentKey {
    static let defaultValue: AppTheme = .resolve(preset: .porcelain, colorScheme: .light)
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}
