import SwiftUI

enum Theme {
    /// Mealie's warm orange, tuned for contrast in light and dark.
    static let accent = Color("AccentColor")
    static let cardRadius: CGFloat = 20
    static let titleFont = Font.system(.largeTitle, design: .serif, weight: .bold)
    static let headingFont = Font.system(.title2, design: .serif, weight: .semibold)
    static let cardTitleFont = Font.system(.headline, design: .serif, weight: .semibold)
    static let gridSpacing: CGFloat = 14

    /// Soft warm wash behind welcome and empty screens.
    static var warmBackground: some View {
        LinearGradient(colors: [accent.opacity(0.16), accent.opacity(0.03)], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

/// Large and inline navigation titles in the serif design, so every screen shares one voice.
@MainActor
func applySerifNavigationTitles() {
    func serif(_ style: UIFont.TextStyle, bold: Bool) -> UIFont {
        let base = UIFont.preferredFont(forTextStyle: style)
        var descriptor = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
        if bold { descriptor = descriptor.withSymbolicTraits(.traitBold) ?? descriptor }
        return UIFont(descriptor: descriptor, size: 0)
    }
    let bar = UINavigationBar.appearance()
    bar.largeTitleTextAttributes = [.font: serif(.largeTitle, bold: true)]
    bar.titleTextAttributes = [.font: serif(.headline, bold: true)]
}
