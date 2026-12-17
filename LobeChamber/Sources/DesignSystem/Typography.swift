import SwiftUI

enum OCTypography {
    static let displayEmpty = Font.system(size: 26, weight: .semibold)
    static let headerTitle = Font.system(size: 16, weight: .medium)
    static let proseBody = Font.system(size: 16, weight: .regular)
    static let proseH1 = Font.system(size: 22, weight: .semibold)
    static let proseH2 = Font.system(size: 19, weight: .semibold)
    static let proseH3 = Font.system(size: 17, weight: .medium)
    static let proseH4 = Font.system(size: 15.5, weight: .semibold)
    static let uiLabel = Font.system(size: 15, weight: .regular)
    static let uiLabelMedium = Font.system(size: 15, weight: .medium)
    static let uiCaption = Font.system(size: 13, weight: .medium)
    static let uiCaptionRegular = Font.system(size: 13, weight: .regular)
    static let uiMicro = Font.system(size: 12, weight: .regular)
    static let uiMicroMedium = Font.system(size: 12, weight: .medium)

    static func code(size: CGFloat = 13.5, weight: Font.Weight = .regular) -> Font {
        Font.system(size: max(10, size), weight: weight, design: .monospaced)
    }

    static let proseLineSpacing: CGFloat = 6
    static let codeLineSpacing: CGFloat = 4.5
}

enum OCSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 6
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let xxxl: CGFloat = 32
}

enum OCRadius {
    static let inlineCode: CGFloat = 6
    static let chip: CGFloat = 8
    static let tile: CGFloat = 12
    static let card: CGFloat = 16
    static let bubble: CGFloat = 18
    static let composer: CGFloat = 24
    static let sheet: CGFloat = 24
}

enum OCMetrics {
    static let headerHeight: CGFloat = 56
    static let headerButtonSize: CGFloat = 40
    static let minRowHeight: CGFloat = 44
    static let minControlSize: CGFloat = 36
    static let minTapTarget: CGFloat = 44
    static let hairline: CGFloat = 0.5
}
