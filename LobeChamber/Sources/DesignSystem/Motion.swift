import SwiftUI
import UIKit

enum OCMotion {
    static let popup = Animation.ocSpring(duration: 0.24, bounce: 0.08)
    static let layout = Animation.ocSpring(duration: 0.20, bounce: 0.0)

    static func popup(reduceMotion: Bool) -> Animation? {
        reduceMotion ? .easeOut(duration: 0.12) : popup
    }

    static func layout(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : layout
    }
}

@MainActor
enum OCHaptics {
    static var isEnabled: Bool = true

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard isEnabled else { return }
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
    }

    static func selection() {
        guard isEnabled else { return }
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
    }

    static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard isEnabled else { return }
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type)
    }
}
