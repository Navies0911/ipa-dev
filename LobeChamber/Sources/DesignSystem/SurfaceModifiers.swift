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
/// When `accent` is supplied, renders the model's signature luminous top light strip,
/// gradient border ring, and soft ambient halo (with an optional gentle breathing pulse while active).
private struct OCSurfaceRaisedModifier: ViewModifier {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let cornerRadius: CGFloat
    let isFocused: Bool
    let accent: ModelAccent?
    let isGlowingActive: Bool
    let glowIntensity: Double

    @State private var pulsePhase: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let dark = theme.isDark
        let clampedIntensity = min(1.35, max(0.7, glowIntensity))
        let breathBoost: Double = (isGlowingActive && pulsePhase && !reduceMotion) ? 1.24 : 1.0
        let lit = isFocused || isGlowingActive

        content
            .background(theme.bgElevated, in: shape)
            .overlay {
                if let accent {
                    // Subtle signature top-edge luminous light bar clipped inside the composer
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [Color.clear] + accent.gradientColors + [Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(height: lit ? 2.5 : 1.8)
                        .opacity(
                            min(
                                1.0,
                                (lit ? (dark ? 0.95 : 0.85) : (dark ? 0.62 : 0.48)) * clampedIntensity * breathBoost
                            )
                        )
                        .blur(radius: lit ? 0.6 : 0.4)
                        Spacer(minLength: 0)
                    }
                    .clipShape(shape)
                    .allowsHitTesting(false)
                } else {
                    shape
                        .inset(by: OCMetrics.hairline)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(dark ? 0.09 : 0.75),
                                    Color.white.opacity(dark ? 0.03 : 0.0),
                                    Color.clear,
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: OCMetrics.hairline
                        )
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if let accent {
                    if dark {
                        shape
                            .inset(by: 1.0)
                            .strokeBorder(Color.white.opacity(0.055), lineWidth: OCMetrics.hairline)
                            .allowsHitTesting(false)
                    }
                }
            }
            .overlay {
                if let accent {
                    shape
                        .strokeBorder(
                            accent.linearGradient,
                            lineWidth: lit ? 1.45 : 0.95
                        )
                        .opacity(
                            min(
                                1.0,
                                (lit ? (dark ? 0.88 : 0.72) : (dark ? 0.34 : 0.24)) * clampedIntensity * breathBoost
                            )
                        )
                        .allowsHitTesting(false)
                } else {
                    shape
                        .strokeBorder(
                            isFocused
                                ? theme.accentBorder
                                : Color.black.opacity(dark ? 0.58 : 0.09),
                            lineWidth: isFocused ? 1.0 : OCMetrics.hairline
                        )
                        .allowsHitTesting(false)
                }
            }
            .shadow(
                color: {
                    if let accent {
                        let base = lit ? (dark ? 0.34 : 0.20) : (dark ? 0.14 : 0.08)
                        return accent.glow.opacity(min(0.55, base * clampedIntensity * breathBoost))
                    }
                    return isFocused
                        ? theme.accentPrimary.opacity(dark ? 0.24 : 0.14)
                        : Color.black.opacity(dark ? 0.36 : 0.08)
                }(),
                radius: accent != nil ? (lit ? 18 : 11) : (isFocused ? 16 : 12),
                x: 0,
                y: lit ? 4 : 3
            )
            .animation(.easeInOut(duration: 0.34), value: accent?.key)
            .onAppear { syncPulse() }
            .onChange(of: isGlowingActive) { _, _ in syncPulse() }
            .onChange(of: reduceMotion) { _, _ in syncPulse() }
    }

    private func syncPulse() {
        guard isGlowingActive && accent != nil && !reduceMotion else {
            pulsePhase = false
            return
        }
        pulsePhase = false
        withAnimation(.easeInOut(duration: 1.9).repeatForever(autoreverses: true)) {
            pulsePhase = true
        }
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

/// Subtle bordered tone step for cards, grouped rows, and list tiles matching Web's dark/light depth.
private struct OCTileModifier: ViewModifier {
    @Environment(\.appTheme) private var theme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(theme.bgTile, in: shape)
            .overlay {
                shape.strokeBorder(
                    theme.isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.055),
                    lineWidth: OCMetrics.hairline
                )
            }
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

    func ocSurfaceRaised(
        cornerRadius: CGFloat = 24,
        isFocused: Bool = false,
        accent: ModelAccent? = nil,
        isGlowingActive: Bool = false,
        glowIntensity: Double = 1.0
    ) -> some View {
        modifier(OCSurfaceRaisedModifier(
            cornerRadius: cornerRadius,
            isFocused: isFocused,
            accent: accent,
            isGlowingActive: isGlowingActive,
            glowIntensity: glowIntensity
        ))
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
