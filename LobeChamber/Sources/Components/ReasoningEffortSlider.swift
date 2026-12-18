import SwiftUI
import UIKit

/// Tactile, GPT/Claude-inspired draggable reasoning-effort slider with continuous tracking,
/// detent notches, progressive luminous aura, floating drag pill, progressive haptics,
/// and spring snap on release. Commits only on release/tap to avoid spamming network updates.
struct ReasoningEffortSlider: View {
    let levels: [ReasoningEffort]
    let selection: ReasoningEffort
    let accent: ModelAccent
    var compact: Bool = false
    var showHeader: Bool = true
    var showCloseButton: Bool = false
    var hapticsEnabled: Bool = true
    var onPreviewChange: ((ReasoningEffort?) -> Void)? = nil
    var onDragStateChange: ((Bool) -> Void)? = nil
    var onClose: (() -> Void)? = nil
    let onCommit: (ReasoningEffort) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isDragging: Bool = false
    @State private var dragFraction: CGFloat? = nil
    @State private var hoveredIndex: Int? = nil
    @State private var maxPulse: Bool = false

    private var selectedIndex: Int {
        levels.firstIndex(of: selection) ?? 0
    }

    private var displayIndex: Int {
        if let idx = hoveredIndex, levels.indices.contains(idx) {
            return idx
        }
        return selectedIndex
    }

    private var displayEffort: ReasoningEffort {
        guard levels.indices.contains(displayIndex) else { return selection }
        return levels[displayIndex]
    }

    private var denominator: CGFloat {
        CGFloat(max(1, levels.count - 1))
    }

    private var effectiveFraction: CGFloat {
        if let dragFraction {
            return min(1, max(0, dragFraction))
        }
        return CGFloat(selectedIndex) / denominator
    }

    /// Semantic intensity in 0...1 used to scale track glow, thumb aura, and haptic weight.
    nonisolated static func intensity(for effort: ReasoningEffort) -> Double {
        switch effort {
        case .auto: return 0.28
        case .none: return 0.12
        case .low: return 0.34
        case .medium: return 0.56
        case .high: return 0.78
        case .xhigh: return 0.92
        case .max: return 1.0
        }
    }

    /// Number of active micro signal bars (0...4) for compact composer pill trigger.
    nonisolated static func barCount(for effort: ReasoningEffort) -> Int {
        switch effort {
        case .none: return 0
        case .auto: return 2
        case .low: return 1
        case .medium: return 2
        case .high: return 3
        case .xhigh, .max: return 4
        }
    }

    private var currentIntensity: Double {
        let base = Self.intensity(for: displayEffort)
        if displayEffort == .none { return 0.08 }
        return base
    }

    private var isPeak: Bool {
        displayEffort == .xhigh || displayEffort == .max
    }

    private var isNeutral: Bool {
        displayEffort == .auto || displayEffort == .none
    }

    private var fillStyle: LinearGradient {
        if displayEffort == .none {
            return LinearGradient(
                colors: [theme.textSeparator.opacity(0.65), theme.textMuted.opacity(0.75)],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        if displayEffort == .auto {
            return LinearGradient(
                colors: [accent.primary.opacity(0.65), accent.secondary.opacity(0.72)],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        return accent.linearGradient
    }

    var body: some View {
        if levels.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: compact ? 9 : 11) {
                if showHeader {
                    headerRow
                }

                sliderTrack
                    .frame(height: compact ? 42 : 46)
                    .zIndex(2)

                labelsRow

                Text(displayEffort.desc)
                    .font(.system(size: compact ? 11 : 11.5))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.16), value: displayEffort)
            }
            .onChange(of: selection) { _, _ in
                if !isDragging {
                    dragFraction = nil
                    hoveredIndex = nil
                }
            }
            .onChange(of: levels) { _, newLevels in
                if !isDragging {
                    dragFraction = nil
                    hoveredIndex = nil
                } else if let idx = hoveredIndex, !newLevels.indices.contains(idx) {
                    hoveredIndex = newLevels.firstIndex(of: selection) ?? 0
                }
            }
            .onAppear {
                updatePeakPulse()
            }
            .onChange(of: isPeak) { _, _ in
                updatePeakPulse()
            }
            .onDisappear {
                if isDragging {
                    isDragging = false
                    dragFraction = nil
                    hoveredIndex = nil
                    onPreviewChange?(nil)
                    onDragStateChange?(false)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("推理思考等级")
            .accessibilityValue("\(displayEffort.label)，\(displayEffort.desc)")
            .accessibilityAdjustableAction { direction in
                guard levels.count > 1 else { return }
                let nextIdx: Int
                switch direction {
                case .increment: nextIdx = min(levels.count - 1, selectedIndex + 1)
                case .decrement: nextIdx = max(0, selectedIndex - 1)
                @unknown default: return
                }
                guard nextIdx != selectedIndex else { return }
                let target = levels[nextIdx]
                triggerDetentHaptic(for: target)
                onCommit(target)
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(
                        (isNeutral ? theme.textMuted : accent.primary)
                            .opacity(theme.isDark ? (0.14 + currentIntensity * 0.16) : (0.10 + currentIntensity * 0.12))
                    )
                    .frame(width: 24, height: 24)
                Image(systemName: isPeak ? "sparkles" : (displayEffort == .none ? "bolt.fill" : "brain"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isNeutral ? theme.textSecondary : accent.primary)
                    .contentTransition(.symbolEffect(.replace))
            }

            Text("思考深度")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.textPrimary)

            Spacer(minLength: 4)

            Text(displayEffort.label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isNeutral ? theme.textSecondary : accent.primary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(
                    (isNeutral ? theme.bgTileInset : accent.softBackground(isDark: theme.isDark)),
                    in: Capsule()
                )
                .overlay {
                    if !isNeutral {
                        Capsule()
                            .strokeBorder(accent.primary.opacity(theme.isDark ? 0.36 : 0.24), lineWidth: OCMetrics.hairline)
                    }
                }
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.16), value: displayEffort)

            if showCloseButton, let onClose {
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 24, height: 24)
                        .background(theme.bgTileInset, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起思考等级面板")
            }
        }
    }

    private var sliderTrack: some View {
        let thumbRadius: CGFloat = compact ? 13 : 14
        let trackHeight: CGFloat = compact ? 8 : 9

        return GeometryReader { geo in
            let totalWidth = geo.size.width
            let usableWidth = max(1, totalWidth - thumbRadius * 2)
            let fraction = effectiveFraction
            let thumbX = thumbRadius + usableWidth * fraction
            let fillWidth = max(trackHeight, thumbX + trackHeight * 0.35)
            let glowStrength = (0.18 + currentIntensity * 0.48) * (isDragging ? 1.25 : 1.0)
                * (isPeak && maxPulse && !reduceMotion ? 1.18 : 1.0)

            ZStack(alignment: .leading) {
                // Recessed base track
                Capsule()
                    .fill(theme.bgTileInset)
                    .frame(height: trackHeight)
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                Color.black.opacity(theme.isDark ? 0.35 : 0.06),
                                lineWidth: OCMetrics.hairline
                            )
                    }

                // Active luminous progress fill
                Capsule()
                    .fill(fillStyle)
                    .frame(width: min(totalWidth, fillWidth), height: trackHeight)
                    .shadow(
                        color: (displayEffort == .none ? Color.clear : accent.glow.opacity(theme.isDark ? glowStrength : glowStrength * 0.55)),
                        radius: isDragging ? 11 : (isPeak ? 9 : 5),
                        x: 0,
                        y: 0
                    )

                // Detent notch dots
                ForEach(Array(levels.enumerated()), id: \.element.id) { idx, _ in
                    let stepFrac = CGFloat(idx) / denominator
                    let x = thumbRadius + usableWidth * stepFrac
                    let isPassed = stepFrac <= fraction + 0.001
                    let isCurrent = idx == displayIndex
                    Circle()
                        .fill(
                            isCurrent
                                ? Color.clear
                                : (isPassed
                                    ? Color.white.opacity(theme.isDark ? 0.72 : 0.85)
                                    : theme.textSeparator.opacity(theme.isDark ? 0.55 : 0.65))
                        )
                        .frame(width: isPassed ? 4 : 3.5, height: isPassed ? 4 : 3.5)
                        .position(x: x, y: geo.size.height / 2)
                }

                // Expanding aura halo behind thumb
                if displayEffort != .none {
                    Circle()
                        .fill(accent.glow.opacity(theme.isDark ? (isDragging ? 0.36 : 0.16 + currentIntensity * 0.14) : (isDragging ? 0.24 : 0.10 + currentIntensity * 0.10)))
                        .frame(
                            width: thumbRadius * (isDragging ? 2.9 : (isPeak && maxPulse && !reduceMotion ? 2.65 : 2.25)),
                            height: thumbRadius * (isDragging ? 2.9 : (isPeak && maxPulse && !reduceMotion ? 2.65 : 2.25))
                        )
                        .blur(radius: isDragging ? 8 : 5)
                        .position(x: thumbX, y: geo.size.height / 2)
                        .allowsHitTesting(false)
                }

                // Tactile thumb knob
                ZStack {
                    Circle()
                        .fill(theme.isDark ? Color(hex: "#F6F5F2") : Color.white)
                        .shadow(
                            color: Color.black.opacity(theme.isDark ? 0.50 : 0.18),
                            radius: isDragging ? 7 : 4,
                            x: 0,
                            y: isDragging ? 3 : 2
                        )
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    (displayEffort == .none ? theme.textSeparator : accent.primary)
                                        .opacity(isDragging ? 0.85 : 0.45),
                                    lineWidth: isDragging ? 2.0 : 1.25
                                )
                        }

                    Circle()
                        .fill(
                            displayEffort == .none
                                ? AnyShapeStyle(theme.textMuted.opacity(0.65))
                                : AnyShapeStyle(accent.buttonGradient)
                        )
                        .frame(
                            width: isDragging ? (compact ? 10 : 11) : (compact ? 8 : 9),
                            height: isDragging ? (compact ? 10 : 11) : (compact ? 8 : 9)
                        )
                        .shadow(
                            color: displayEffort == .none ? .clear : accent.glow.opacity(0.7),
                            radius: 3
                        )
                }
                .frame(width: thumbRadius * 2, height: thumbRadius * 2)
                .scaleEffect(isDragging && !reduceMotion ? 1.14 : 1.0)
                .position(x: thumbX, y: geo.size.height / 2)
                .animation(.spring(duration: 0.22, bounce: 0.25), value: isDragging)
                .zIndex(2)

                // Floating value bubble while scrubbing (GPT/Claude tactile feedback)
                if isDragging {
                    Text(displayEffort.shortLabel)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(displayEffort == .none ? theme.textPrimary : accent.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            displayEffort == .none
                                ? AnyShapeStyle(theme.bgElevated)
                                : AnyShapeStyle(accent.buttonGradient),
                            in: Capsule()
                        )
                        .shadow(
                            color: (displayEffort == .none ? Color.black : accent.glow).opacity(0.35),
                            radius: 8,
                            x: 0,
                            y: 3
                        )
                        .fixedSize()
                        .position(
                            x: min(max(24, thumbX), totalWidth - 24),
                            y: geo.size.height / 2 - thumbRadius - 16
                        )
                        .transition(.scale(scale: 0.72).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .zIndex(5)
                }
            }
            .contentShape(Rectangle())
            .animation(.spring(duration: 0.18, bounce: 0.2), value: isDragging)
            .animation(
                isDragging ? nil : .spring(duration: 0.28, bounce: 0.22),
                value: effectiveFraction
            )
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        let raw = (value.location.x - thumbRadius) / usableWidth
                        let clamped = min(1, max(0, raw))
                        let nearest = Int((clamped * denominator).rounded())
                        let safeIdx = min(levels.count - 1, max(0, nearest))

                        // Subtle magnetic pull toward nearest detent while keeping silky motion
                        let stepFrac = CGFloat(safeIdx) / denominator
                        let blended = clamped + (stepFrac - clamped) * 0.14

                        if !isDragging {
                            isDragging = true
                            onDragStateChange?(true)
                        }
                        dragFraction = blended

                        if hoveredIndex != safeIdx {
                            hoveredIndex = safeIdx
                            let nextEffort = levels[safeIdx]
                            triggerDetentHaptic(for: nextEffort)
                            onPreviewChange?(nextEffort)
                        }
                    }
                    .onEnded { value in
                        let raw = (value.location.x - thumbRadius) / usableWidth
                        let clamped = min(1, max(0, raw))
                        let safeIdx = min(levels.count - 1, max(0, Int((clamped * denominator).rounded())))
                        let chosen = levels[safeIdx]

                        withAnimation(.spring(duration: 0.28, bounce: 0.22)) {
                            isDragging = false
                            dragFraction = nil
                            hoveredIndex = nil
                        }
                        onPreviewChange?(nil)
                        onDragStateChange?(false)

                        if chosen != selection {
                            onCommit(chosen)
                        }
                    }
            )
        }
    }

    private var labelsRow: some View {
        let thumbRadius: CGFloat = compact ? 13 : 14
        return GeometryReader { geo in
            let usableWidth = max(1, geo.size.width - thumbRadius * 2)
            ZStack {
                ForEach(Array(levels.enumerated()), id: \.element.id) { idx, level in
                    let x = thumbRadius + usableWidth * (CGFloat(idx) / denominator)
                    let isSelected = idx == displayIndex
                    Button {
                        withAnimation(.spring(duration: 0.26, bounce: 0.2)) {
                            dragFraction = nil
                            hoveredIndex = nil
                        }
                        if level != selection {
                            triggerDetentHaptic(for: level)
                            onCommit(level)
                        }
                    } label: {
                        Text(level.shortLabel)
                            .font(.system(size: compact ? 10.5 : 11, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(
                                isSelected
                                    ? (level == .auto || level == .none ? theme.textPrimary : accent.primary)
                                    : theme.textMuted
                            )
                            .fixedSize()
                            .padding(.vertical, 2)
                            .padding(.horizontal, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(x: x, y: geo.size.height / 2)
                }
            }
        }
        .frame(height: 18)
    }

    private func updatePeakPulse() {
        guard isPeak && !reduceMotion else {
            maxPulse = false
            return
        }
        maxPulse = false
        withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
            maxPulse = true
        }
    }

    private func triggerDetentHaptic(for effort: ReasoningEffort) {
        guard hapticsEnabled else { return }
        switch effort {
        case .auto, .none, .low:
            let gen = UISelectionFeedbackGenerator()
            gen.prepare()
            gen.selectionChanged()
        case .medium:
            let gen = UIImpactFeedbackGenerator(style: .light)
            gen.prepare()
            gen.impactOccurred(intensity: 0.65)
        case .high:
            let gen = UIImpactFeedbackGenerator(style: .medium)
            gen.prepare()
            gen.impactOccurred(intensity: 0.72)
        case .xhigh, .max:
            let gen = UIImpactFeedbackGenerator(style: .rigid)
            gen.prepare()
            gen.impactOccurred(intensity: effort == .max ? 0.95 : 0.78)
        }
    }
}

/// Compact 4-bar intensity glyph for the composer's reasoning effort trigger pill.
struct ReasoningIntensityBars: View {
    let effort: ReasoningEffort
    let color: Color
    let inactiveColor: Color

    var body: some View {
        let active = ReasoningEffortSlider.barCount(for: effort)
        let heights: [CGFloat] = [4.5, 7, 9.5, 12]
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<4, id: \.self) { idx in
                Capsule()
                    .fill(idx < active ? color : inactiveColor)
                    .frame(width: 2.2, height: heights[idx])
            }
        }
        .frame(height: 12, alignment: .bottom)
    }
}
