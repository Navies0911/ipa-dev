import SwiftUI
import UIKit

// MARK: - Animation Compatibility (iOS 16.5+)

extension Animation {
    /// Uses iOS 17's `Animation.spring(duration:bounce:)` when available and maps to the
    /// mathematically equivalent `spring(response:dampingFraction:)` on iOS 16.5.
    static func ocSpring(duration: TimeInterval = 0.5, bounce: Double = 0.0) -> Animation {
        if #available(iOS 17.0, *) {
            return .spring(duration: duration, bounce: bounce)
        } else {
            let damping = max(0.05, min(1.0, 1.0 - bounce))
            return .spring(response: max(0.05, duration), dampingFraction: damping)
        }
    }
}

// MARK: - ToolbarItemPlacement Compatibility (iOS 16.5+)

extension ToolbarItemPlacement {
    static var ocTopBarLeading: ToolbarItemPlacement {
        if #available(iOS 17.0, *) {
            return .topBarLeading
        }
        return .navigationBarLeading
    }

    static var ocTopBarTrailing: ToolbarItemPlacement {
        if #available(iOS 17.0, *) {
            return .topBarTrailing
        }
        return .navigationBarTrailing
    }
}

// MARK: - SF Symbols Compatibility (iOS 16.5+)

enum OCSymbols {
    /// `network.slash` was added in SF Symbols 5 (iOS 17.0); falls back to `wifi.slash` on iOS 16.5.
    static var networkSlash: String {
        if #available(iOS 17.0, *) {
            return "network.slash"
        }
        return "wifi.slash"
    }

    /// `photo.badge.exclamationmark` was added in SF Symbols 5 (iOS 17.0); falls back to `photo` on iOS 16.5.
    static var photoError: String {
        if #available(iOS 17.0, *) {
            return "photo.badge.exclamationmark"
        }
        return "photo"
    }
}

// MARK: - onChange Compatibility (iOS 16.5+)

private struct OCOnChangeWithOldValueModifier<V: Equatable>: ViewModifier {
    let value: V
    let action: (_ oldValue: V, _ newValue: V) -> Void
    @State private var previousValue: V

    init(value: V, action: @escaping (_ oldValue: V, _ newValue: V) -> Void) {
        self.value = value
        self.action = action
        self._previousValue = State(initialValue: value)
    }

    func body(content: Content) -> some View {
        content.onChange(of: value) { newValue in
            let oldValue = previousValue
            previousValue = newValue
            action(oldValue, newValue)
        }
    }
}

// MARK: - Sensory Feedback Compatibility (iOS 16.5+)

enum OCHapticEvent {
    case impactLight
    case impactSoft
    case success
    case error
    case selection
}

extension View {
    /// iOS 16.5+ compatible replacement for iOS 17's two-parameter `.onChange(of:_:)` when only the new value is needed.
    @ViewBuilder
    func ocOnChange<V: Equatable>(
        of value: V,
        perform action: @escaping (_ newValue: V) -> Void
    ) -> some View {
        if #available(iOS 17.0, *) {
            self.onChange(of: value) { _, newValue in
                action(newValue)
            }
        } else {
            self.onChange(of: value, perform: action)
        }
    }

    /// iOS 16.5+ compatible replacement for iOS 17's two-parameter `.onChange(of:_:)` preserving `(oldValue, newValue)`.
    @ViewBuilder
    func ocOnChange<V: Equatable>(
        of value: V,
        perform action: @escaping (_ oldValue: V, _ newValue: V) -> Void
    ) -> some View {
        if #available(iOS 17.0, *) {
            self.onChange(of: value) { oldValue, newValue in
                action(oldValue, newValue)
            }
        } else {
            self.modifier(OCOnChangeWithOldValueModifier(value: value, action: action))
        }
    }

    /// iOS 16.5+ compatible replacement for `.contentTransition(.symbolEffect(.replace))`.
    @ViewBuilder
    func ocSymbolReplaceTransition() -> some View {
        if #available(iOS 17.0, *) {
            self.contentTransition(.symbolEffect(.replace))
        } else {
            self.contentTransition(.opacity)
        }
    }

    /// iOS 16.5+ compatible replacement for `.sensoryFeedback(_:trigger:condition:)`.
    @ViewBuilder
    func ocSensoryFeedback<T: Equatable>(
        _ event: OCHapticEvent,
        trigger: T,
        isEnabled: @escaping () -> Bool
    ) -> some View {
        if #available(iOS 17.0, *) {
            switch event {
            case .impactLight:
                self.sensoryFeedback(.impact(weight: .light), trigger: trigger) { _, _ in isEnabled() }
            case .impactSoft:
                self.sensoryFeedback(.impact(flexibility: .soft), trigger: trigger) { _, _ in isEnabled() }
            case .success:
                self.sensoryFeedback(.success, trigger: trigger) { _, _ in isEnabled() }
            case .error:
                self.sensoryFeedback(.error, trigger: trigger) { _, _ in isEnabled() }
            case .selection:
                self.sensoryFeedback(.selection, trigger: trigger) { _, _ in isEnabled() }
            }
        } else {
            self.onChange(of: trigger) { _ in
                guard isEnabled() else { return }
                switch event {
                case .impactLight:
                    let gen = UIImpactFeedbackGenerator(style: .light)
                    gen.prepare()
                    gen.impactOccurred()
                case .impactSoft:
                    let gen = UIImpactFeedbackGenerator(style: .soft)
                    gen.prepare()
                    gen.impactOccurred()
                case .success:
                    let gen = UINotificationFeedbackGenerator()
                    gen.prepare()
                    gen.notificationOccurred(.success)
                case .error:
                    let gen = UINotificationFeedbackGenerator()
                    gen.prepare()
                    gen.notificationOccurred(.error)
                case .selection:
                    let gen = UISelectionFeedbackGenerator()
                    gen.prepare()
                    gen.selectionChanged()
                }
            }
        }
    }

    /// iOS 16.5+ compatible pinch zoom gesture using `MagnifyGesture` on iOS 17+ and `MagnificationGesture` on iOS 16.5.
    @ViewBuilder
    func ocMagnifyGesture(
        updating state: GestureState<CGFloat>,
        onEnded: @escaping (CGFloat) -> Void
    ) -> some View {
        if #available(iOS 17.0, *) {
            self.gesture(
                MagnifyGesture()
                    .updating(state) { value, current, _ in
                        current = value.magnification
                    }
                    .onEnded { value in
                        onEnded(value.magnification)
                    }
            )
        } else {
            self.gesture(
                MagnificationGesture()
                    .updating(state) { value, current, _ in
                        current = value
                    }
                    .onEnded { value in
                        onEnded(value)
                    }
            )
        }
    }
}

// MARK: - ContentUnavailableView Compatibility (iOS 16.5+)

/// Native `ContentUnavailableView` on iOS 17+, with a visually matched fallback on iOS 16.5.
struct OCContentUnavailableView<LabelContent: View, DescriptionContent: View, ActionsContent: View>: View {
    @Environment(\.appTheme) private var theme

    private let labelBuilder: () -> LabelContent
    private let descriptionBuilder: () -> DescriptionContent
    private let actionsBuilder: () -> ActionsContent
    private let hasDescription: Bool
    private let hasActions: Bool

    init(
        @ViewBuilder label: @escaping () -> LabelContent,
        @ViewBuilder description: @escaping () -> DescriptionContent = { EmptyView() },
        @ViewBuilder actions: @escaping () -> ActionsContent = { EmptyView() }
    ) {
        self.labelBuilder = label
        self.descriptionBuilder = description
        self.actionsBuilder = actions
        self.hasDescription = DescriptionContent.self != EmptyView.self
        self.hasActions = ActionsContent.self != EmptyView.self
    }

    var body: some View {
        if #available(iOS 17.0, *) {
            ContentUnavailableView {
                labelBuilder()
            } description: {
                descriptionBuilder()
            } actions: {
                actionsBuilder()
            }
        } else {
            VStack(spacing: 12) {
                labelBuilder()
                    .labelStyle(OCUnavailableLabelStyle(theme: theme))

                if hasDescription {
                    descriptionBuilder()
                        .font(.system(size: 14))
                        .foregroundStyle(theme.textMuted)
                        .multilineTextAlignment(.center)
                }

                if hasActions {
                    actionsBuilder()
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension OCContentUnavailableView where LabelContent == Label<Text, Image>, DescriptionContent == Text, ActionsContent == EmptyView {
    init(_ title: String, systemImage: String, description: Text) {
        self.init {
            Label(title, systemImage: systemImage)
        } description: {
            description
        } actions: {
            EmptyView()
        }
    }
}

extension OCContentUnavailableView where LabelContent == Label<Text, Image>, DescriptionContent == EmptyView, ActionsContent == EmptyView {
    init(_ title: String, systemImage: String) {
        self.init {
            Label(title, systemImage: systemImage)
        } description: {
            EmptyView()
        } actions: {
            EmptyView()
        }
    }
}

struct OCSearchUnavailableView: View {
    @Environment(\.appTheme) private var theme
    let text: String

    var body: some View {
        if #available(iOS 17.0, *) {
            ContentUnavailableView.search(text: text)
        } else {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            OCContentUnavailableView(
                trimmed.isEmpty ? "无结果" : "无“\(trimmed)”的结果",
                systemImage: "magnifyingglass",
                description: Text("请检查拼写或尝试新的搜索词。")
            )
        }
    }
}

private struct OCUnavailableLabelStyle: LabelStyle {
    let theme: AppTheme

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 10) {
            configuration.icon
                .font(.system(size: 38, weight: .regular))
                .foregroundStyle(theme.textMuted)
            configuration.title
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(theme.textPrimary)
                .multilineTextAlignment(.center)
        }
    }
}
