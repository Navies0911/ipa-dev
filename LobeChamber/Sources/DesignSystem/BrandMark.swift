import SwiftUI

/// Minimal geometric lotus emblem scaled smoothly from a 32×32 coordinate grid.
/// Inherits the enclosing foreground style (defaults to `Color.primary`).
struct BrandMark: View {
    var size: CGFloat = 44

    init(size: CGFloat = 44) {
        self.size = size
    }

    var body: some View {
        let strokeWidth = max(1.2, size * (1.75 / 32.0))
        let baseStrokeWidth = max(1.1, size * (1.6 / 32.0))

        ZStack {
            CenterPetalShape()
                .stroke(
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                )

            SidePetalsShape()
                .stroke(
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                )
                .opacity(0.72)

            BaseLineShape()
                .stroke(
                    style: StrokeStyle(lineWidth: baseStrokeWidth, lineCap: .round)
                )
                .opacity(0.45)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Refined rounded-square framed emblem for hero states (Sign-In, Empty Chat, Loading).
struct BrandBadge: View {
    @Environment(\.appTheme) private var theme
    var size: CGFloat = 56
    var cornerRadius: CGFloat = 18

    init(size: CGFloat = 56, cornerRadius: CGFloat = 18) {
        self.size = size
        self.cornerRadius = cornerRadius
    }

    var body: some View {
        BrandMark(size: size * 0.56)
            .foregroundStyle(theme.accentPrimary)
            .frame(width: size, height: size)
            .background(
                theme.accentSoftBg.opacity(0.45),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .ocSurfaceButton(cornerRadius: cornerRadius)
            .accessibilityHidden(true)
    }
}

private struct CenterPetalShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 32.0
        let sy = rect.height / 32.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        path.move(to: pt(16, 5.5))
        path.addCurve(to: pt(20, 16), control1: pt(18.6, 9.3), control2: pt(20, 12.6))
        path.addCurve(to: pt(16, 23.6), control1: pt(20, 19.1), control2: pt(18.4, 21.8))
        path.addCurve(to: pt(12, 16), control1: pt(13.6, 21.8), control2: pt(12, 19.1))
        path.addCurve(to: pt(16, 5.5), control1: pt(12, 12.6), control2: pt(13.4, 9.3))
        path.closeSubpath()
        return path
    }
}

private struct SidePetalsShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 32.0
        let sy = rect.height / 32.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        // Left petal
        path.move(to: pt(16, 23.6))
        path.addCurve(to: pt(6, 15.6), control1: pt(11.2, 23.0), control2: pt(7.5, 20.1))
        path.addCurve(to: pt(14.4, 19.1), control1: pt(9.3, 15.3), control2: pt(12.3, 16.6))

        // Right petal
        path.move(to: pt(16, 23.6))
        path.addCurve(to: pt(26, 15.6), control1: pt(20.8, 23.0), control2: pt(24.5, 20.1))
        path.addCurve(to: pt(17.6, 19.1), control1: pt(22.7, 15.3), control2: pt(19.7, 16.6))
        return path
    }
}

private struct BaseLineShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 32.0
        let sy = rect.height / 32.0
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 11.5 * sx, y: rect.minY + 26.2 * sy))
        path.addLine(to: CGPoint(x: rect.minX + 20.5 * sx, y: rect.minY + 26.2 * sy))
        return path
    }
}
