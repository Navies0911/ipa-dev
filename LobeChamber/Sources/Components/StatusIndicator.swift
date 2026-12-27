import SwiftUI

/// Single-state-per-spot status indicator driven by the shared low-frequency `StatusClock`.
/// Steady states remain still; only `.running` steps at 4 Hz (and freezes when Reduce Motion is on).
struct StatusIndicator: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let bucket: TopicStatusBucket
    let tick: Int
    let clock: StatusClock?
    var size: CGFloat = 12

    init(bucket: TopicStatusBucket, tick: Int = 0, size: CGFloat = 12) {
        self.bucket = bucket
        self.tick = tick
        self.clock = nil
        self.size = size
    }

    /// Reads `clock.fastTick` strictly inside the `.running` branch so static rows never wake at 4 Hz.
    init(bucket: TopicStatusBucket, clock: StatusClock, size: CGFloat = 12) {
        self.bucket = bucket
        self.tick = 0
        self.clock = clock
        self.size = size
    }

    var body: some View {
        switch bucket {
        case .attention:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(theme.statusAttention)
                .frame(width: size, height: size)
                .accessibilityLabel("待确认")

        case .running:
            if reduceMotion {
                Circle()
                    .fill(theme.statusRunning)
                    .frame(width: max(6, size * 0.58), height: max(6, size * 0.58))
                    .frame(width: size, height: size)
                    .accessibilityLabel("运行中")
            } else if let clock {
                OCClockSpinnerGlyph(clock: clock, size: size, color: theme.statusRunning)
                    .accessibilityLabel("运行中")
            } else {
                OCSpinnerGlyph(tick: tick, size: size, color: theme.statusRunning)
                    .accessibilityLabel("运行中")
            }

        case .unread:
            Circle()
                .fill(theme.statusCompleted)
                .frame(width: max(6, size * 0.58), height: max(6, size * 0.58))
                .frame(width: size, height: size)
                .accessibilityLabel("已完成，未读")

        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(theme.statusError)
                .frame(width: size, height: size)
                .accessibilityLabel("失败")

        case .pinned:
            Image(systemName: "pin.fill")
                .font(.system(size: max(9, size * 0.78), weight: .medium))
                .foregroundStyle(theme.textMuted)
                .frame(width: size, height: size)
                .accessibilityLabel("已置顶")

        case .recent:
            EmptyView()
        }
    }
}

private struct OCClockSpinnerGlyph: View {
    @ObservedObject var clock: StatusClock
    let size: CGFloat
    let color: Color

    var body: some View {
        OCSpinnerGlyph(tick: clock.fastTick, size: size, color: color)
    }
}

// MARK: - Shared-Clock Companion Glyphs

/// Discrete 8-bar spinner advanced by a shared `StatusClock.fastTick` (4 Hz).
struct OCSpinnerGlyph: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tick: Int
    var size: CGFloat = 12
    var color: Color? = nil

    init(tick: Int, size: CGFloat = 12, color: Color? = nil) {
        self.tick = tick
        self.size = size
        self.color = color
    }

    var body: some View {
        let tint = color ?? theme.statusRunning
        let activeIndex = reduceMotion ? 0 : (abs(tick) % 8)
        let barWidth = max(1.25, size * 0.13)
        let barHeight = max(2.8, size * 0.30)
        let radius = (size - barHeight) / 2.0

        ZStack {
            ForEach(0..<8, id: \.self) { index in
                let distance = (activeIndex - index + 8) % 8
                let opacity = barOpacity(distance: distance)
                Capsule(style: .continuous)
                    .fill(tint.opacity(opacity))
                    .frame(width: barWidth, height: barHeight)
                    .offset(y: -radius)
                    .rotationEffect(.degrees(Double(index) * 45.0))
            }
        }
        .frame(width: size, height: size)
    }

    private func barOpacity(distance: Int) -> Double {
        switch distance {
        case 0: return 1.0
        case 1: return 0.78
        case 2: return 0.58
        case 3: return 0.42
        case 4: return 0.30
        default: return 0.18
        }
    }
}

/// 1 Hz stepped three-dot indicator (`...`) aligned with `StatusClock.fastTick` (4 ticks/sec).
struct OCBusyDots: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tick: Int
    var color: Color? = nil

    init(tick: Int, color: Color? = nil) {
        self.tick = tick
        self.color = color
    }

    var body: some View {
        let tint = color ?? theme.textMuted
        let step = reduceMotion ? 3 : (abs(tick / 4) % 4)
        HStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { idx in
                Circle()
                    .fill(tint)
                    .frame(width: 3, height: 3)
                    .opacity(idx < step ? 0.95 : 0.25)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Compact solid or hollow dot for reachability, dirty state, or header notification badges.
struct OCStatusDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let color: Color
    var size: CGFloat = 6
    var isHollow: Bool = false
    var pulseTick: Int? = nil

    init(color: Color, size: CGFloat = 6, isHollow: Bool = false, pulseTick: Int? = nil) {
        self.color = color
        self.size = size
        self.isHollow = isHollow
        self.pulseTick = pulseTick
    }

    var body: some View {
        let dim = (!reduceMotion && pulseTick.map { abs($0 / 4) % 2 == 1 } == true)
        Group {
            if isHollow {
                Circle()
                    .strokeBorder(color, lineWidth: max(1.2, size * 0.22))
            } else {
                Circle()
                    .fill(color)
            }
        }
        .frame(width: size, height: size)
        .opacity(dim ? 0.42 : 1.0)
    }
}

/// Tiny clustered activity micro-dots surfaced on collapsed project headers.
struct OCActivityDots: View {
    @Environment(\.appTheme) private var theme

    let dots: ProjectActivityDots
    var dotSize: CGFloat = 5

    init(dots: ProjectActivityDots, dotSize: CGFloat = 5) {
        self.dots = dots
        self.dotSize = dotSize
    }

    var body: some View {
        if !dots.isEmpty {
            HStack(spacing: 3) {
                if dots.hasAttention {
                    OCStatusDot(color: theme.statusAttention, size: dotSize)
                }
                if dots.hasRunning {
                    OCStatusDot(color: theme.statusRunning, size: dotSize)
                }
                if dots.hasUnread {
                    OCStatusDot(color: theme.statusCompleted, size: dotSize)
                }
                if dots.hasFailed {
                    OCStatusDot(color: theme.statusError, size: dotSize)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// Gentle opacity shimmer placeholder modifier for streaming titles or cards.
struct OCPulseModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let active: Bool
    @State private var isDimmed = false

    func body(content: Content) -> some View {
        content
            .opacity(active && !reduceMotion && isDimmed ? 0.48 : 1.0)
            .onAppear { startIfNeeded() }
            .ocOnChange(of: active) { _ in startIfNeeded() }
    }

    private func startIfNeeded() {
        guard active, !reduceMotion else {
            isDimmed = false
            return
        }
        withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
            isDimmed = true
        }
    }
}

extension View {
    func ocPulse(_ active: Bool = true) -> some View {
        modifier(OCPulseModifier(active: active))
    }
}
