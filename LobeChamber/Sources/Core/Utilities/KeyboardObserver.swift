import Observation
import SwiftUI
import UIKit

/// Tracks the visible docked software keyboard height above the window's bottom safe area.
/// Using explicit UIKit frame observation paired with `.ignoresSafeArea(.keyboard, edges: .bottom)`
/// keeps the composer cleanly above English, Pinyin candidate, emoji, and iOS 26 Liquid Glass keyboards
/// without overlap or stale safe-area insets.
@MainActor
@Observable
final class KeyboardObserver {
    /// Extra bottom inset (in points) required beyond the hardware bottom safe area.
    private(set) var height: CGFloat = 0

    var isVisible: Bool { height > 1 }

    @ObservationIgnored private let tokenBag = NotificationTokenBag()

    init() {
        let center = NotificationCenter.default
        let changeToken = center.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            let endFrame = info?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            let duration = info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            Task { @MainActor [weak self] in
                self?.handleFrameChange(endFrameScreen: endFrame, duration: duration)
            }
        }
        let willHideToken = center.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.22
            Task { @MainActor [weak self] in
                self?.applyHeight(0, duration: duration)
            }
        }
        let didHideToken = center.addObserver(
            forName: UIResponder.keyboardDidHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                if let self, self.height != 0 {
                    self.height = 0
                }
            }
        }
        tokenBag.store([changeToken, willHideToken, didHideToken])
    }

    private func handleFrameChange(endFrameScreen: CGRect?, duration: Double) {
        guard let endFrameScreen else { return }
        guard let window = Self.activeKeyWindow() else {
            applyHeight(0, duration: duration)
            return
        }

        let endInWindow = window.convert(endFrameScreen, from: window.screen.coordinateSpace)
        let bounds = window.bounds
        let isDockedHorizontally = endInWindow.width >= bounds.width - 40
        let isDockedAtBottom = endInWindow.maxY >= bounds.maxY - 24

        let target: CGFloat
        if endInWindow.height > 1 && isDockedHorizontally && isDockedAtBottom {
            let rawOverlap = max(0, bounds.maxY - endInWindow.minY)
            // Hardware bottom safe area (e.g. home indicator) stays reserved by SwiftUI
            // when only `.keyboard` safe area is ignored.
            target = max(0, rawOverlap - window.safeAreaInsets.bottom)
        } else {
            target = 0
        }

        applyHeight(target, duration: duration)
    }

    private func applyHeight(_ target: CGFloat, duration: Double) {
        let rounded = (target * 2).rounded() / 2
        guard abs(rounded - height) > 0.5 else { return }
        if duration > 0.01 {
            // Closely tracks UIKit's private keyboard curve (rawValue 7).
            withAnimation(.timingCurve(0.38, 0.7, 0.125, 1.0, duration: min(0.45, duration))) {
                height = rounded
            }
        } else {
            height = rounded
        }
    }

    private static func activeKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
        return scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first
    }
}

private final class NotificationTokenBag: @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []

    func store(_ newTokens: [NSObjectProtocol]) {
        lock.lock()
        tokens.append(contentsOf: newTokens)
        lock.unlock()
    }

    deinit {
        lock.lock()
        let copy = tokens
        tokens.removeAll()
        lock.unlock()
        for token in copy {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

/// Tracks live UIView anchors whose bounds should NOT trigger the global tap-outside keyboard
/// dismissal gesture (e.g. the composer dock, send button, and floating thinking-effort slider).
/// Evaluates `convert(bounds, to: window)` at touch time so frames never go stale during
/// keyboard animations or rotation.
@MainActor
final class KeyboardDismissExclusionRegistry {
    static let shared = KeyboardDismissExclusionRegistry()
    private let views = NSHashTable<UIView>.weakObjects()

    func register(_ view: UIView) {
        views.add(view)
    }

    func unregister(_ view: UIView) {
        views.remove(view)
    }

    func contains(_ pointInWindow: CGPoint, in window: UIWindow?) -> Bool {
        guard let window else { return false }
        for view in views.allObjects {
            guard view.window === window, !view.isHidden, view.alpha > 0.01 else { continue }
            let rect = view.convert(view.bounds, to: window)
            if !rect.isEmpty && rect.contains(pointInWindow) {
                return true
            }
        }
        return false
    }
}

/// Invisible background anchor that keeps taps inside its bounds from firing the global
/// `endEditing(true)` recognizer while still letting touches pass straight through to SwiftUI.
struct KeyboardKeepOpenRegion: UIViewRepresentable {
    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        KeyboardDismissExclusionRegistry.shared.register(view)
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        KeyboardDismissExclusionRegistry.shared.register(uiView)
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: ()) {
        KeyboardDismissExclusionRegistry.shared.unregister(uiView)
    }

    final class AnchorView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                KeyboardDismissExclusionRegistry.shared.register(self)
            } else {
                KeyboardDismissExclusionRegistry.shared.unregister(self)
            }
        }
    }
}
