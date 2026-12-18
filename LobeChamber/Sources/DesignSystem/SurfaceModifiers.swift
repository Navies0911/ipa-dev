import SwiftUI

// MARK: - OpenChamber 3-Tier Surface System ("Controls stand up, layout lies flat")

private struct OCSurfaceButtonModifier: ViewModifier {
    @Environment(\.appTheme) private var theme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(theme.bgElevated, in: shape)
            .overlay {
                shape
                    .strokeBorder(
                        Color.black.opacity(theme.isDark ? 0.55 : 0.11),
                        lineWidth: OCMetrics.hairline
                    )
            }
            .overlay {
                if theme.isDark {
                    shape
                        .inset(by: OCMetrics.hairline)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: OCMetrics.hairline)
                }
            }
            .shadow(
                color: Color.black.opacity(theme.isDark ? 0.38 : 0.07),
                radius: 2,
                x: 0,
                y: 1
            )
    }
}

/// Strictly opaque raised surface (e.g. persistent floating composer) so streaming text
/// beneath it never triggers per-frame backdrop blur recomposition.
private struct OCSurfaceRaisedModifier: ViewModifier {
    @Environment(\.appTheme) private var theme
    let cornerRadius: CGFloat
    let isFocused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(theme.bgElevated, in: shape)
            .overlay {
                shape
                    .inset(by: OCMetrics.hairline)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(theme.isDark ? 0.09 : 0.75),
                                Color.white.opacity(theme.isDark ? 0.03 : 0.0),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: OCMetrics.hairline
                    )
            }
            .overlay {
                shape
                    .strokeBorder(
                        isFocused
                            ? theme.accentBorder
                            : Color.black.opacity(theme.isDark ? 0.58 : 0.09),
                        lineWidth: isFocused ? 1.0 : OCMetrics.hairline
                    )
            }
            .shadow(
                color: isFocused
                    ? theme.accentPrimary.opacity(theme.isDark ? 0.24 : 0.14)
                    : Color.black.opacity(theme.isDark ? 0.36 : 0.08),
                radius: isFocused ? 16 : 12,
                x: 0,
                y: isFocused ? 6 : 4
            )
    }
}

/// Translucent transient surface (menus, popovers, jump-to-bottom pill).
/// Uses Liquid Glass on iOS 26+ when compiled with Xcode 26+, falling back to `.ultraThinMaterial`.
private struct OCSurfaceFloatingModifier: ViewModifier {
    @Environment(\.appTheme) private var theme
    let cornerRadius: CGFloat
    let interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
                .shadow(
                    color: Color.black.opacity(theme.isDark ? 0.42 : 0.11),
                    radius: 20,
                    x: 0,
                    y: 10
                )
        } else {
            fallbackFloating(content: content, shape: shape)
        }
        #else
        fallbackFloating(content: content, shape: shape)
        #endif
    }

    private func fallbackFloating(content: Content, shape: RoundedRectangle) -> some View {
        content
            .background(
                theme.bgElevated.opacity(theme.isDark ? 0.55 : 0.65),
                in: shape
            )
            .background(.ultraThinMaterial, in: shape)
            .overlay {
                shape
                    .strokeBorder(
                        Color.black.opacity(theme.isDark ? 0.52 : 0.10),
                        lineWidth: OCMetrics.hairline
                    )
            }
            .overlay {
                if theme.isDark {
                    shape
                        .inset(by: OCMetrics.hairline)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: OCMetrics.hairline)
                }
            }
            .shadow(
                color: Color.black.opacity(theme.isDark ? 0.48 : 0.13),
                radius: 24,
                x: 0,
                y: 12
            )
    }
}

/// Flat borderless tone step for cards, grouped rows, and list tiles.
private struct OCTileModifier: ViewModifier {
    @Environment(\.appTheme) private var theme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(
                theme.bgTile,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
    }
}

/// Subtle tactile press feedback respecting `accessibilityReduceMotion`.
struct OCTactileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pressedScale: CGFloat = 0.975
    var pressedOpacity: Double = 0.88

    init(pressedScale: CGFloat = 0.975, pressedOpacity: Double = 0.88) {
        self.pressedScale = pressedScale
        self.pressedOpacity = pressedOpacity
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? pressedOpacity : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Consistent theme-tinted 0.5pt horizontal hairline divider.
struct OCHairline: View {
    @Environment(\.appTheme) private var theme
    var opacity: Double = 1.0

    init(opacity: Double = 1.0) {
        self.opacity = opacity
    }

    var body: some View {
        Rectangle()
            .fill(theme.divider.opacity(opacity))
            .frame(height: OCMetrics.hairline)
    }
}

private struct OCThemedSheetListModifier: ViewModifier {
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(theme.bgCanvas.ignoresSafeArea())
    }
}

extension View {
    func ocSurfaceButton(cornerRadius: CGFloat = 12) -> some View {
        modifier(OCSurfaceButtonModifier(cornerRadius: cornerRadius))
    }

    func ocSurfaceRaised(cornerRadius: CGFloat = 24, isFocused: Bool = false) -> some View {
        modifier(OCSurfaceRaisedModifier(cornerRadius: cornerRadius, isFocused: isFocused))
    }

    func ocSurfaceFloating(cornerRadius: CGFloat = 18, interactive: Bool = false) -> some View {
        modifier(OCSurfaceFloatingModifier(cornerRadius: cornerRadius, interactive: interactive))
    }

    func ocTile(cornerRadius: CGFloat = 12) -> some View {
        modifier(OCTileModifier(cornerRadius: cornerRadius))
    }

    func ocThemedSheetList() -> some View {
        modifier(OCThemedSheetListModifier())
    }
}
