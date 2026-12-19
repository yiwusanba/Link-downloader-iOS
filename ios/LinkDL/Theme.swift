import SwiftUI
import UIKit

enum Theme {
    static let indigo = Color(red: 0.427, green: 0.478, blue: 0.988)
    static let violet = Color(red: 0.639, green: 0.416, blue: 0.988)
    static let pink = Color(red: 0.925, green: 0.396, blue: 0.749)
    static let amber = Color(red: 0.949, green: 0.631, blue: 0.169)
    static let green = Color(red: 0.157, green: 0.729, blue: 0.482)
    static let red = Color(red: 0.933, green: 0.333, blue: 0.373)

    static let heroGradient = LinearGradient(
        colors: [Color(red: 0.404, green: 0.451, blue: 0.980), Color(red: 0.627, green: 0.396, blue: 0.969)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let buttonGradient = LinearGradient(
        colors: [Color(red: 0.451, green: 0.478, blue: 0.988), Color(red: 0.647, green: 0.427, blue: 0.976)],
        startPoint: .leading,
        endPoint: .trailing
    )
}

extension Color {
    static let groupedBackground = Color(uiColor: UIColor.systemGroupedBackground)
    static let cardBackground = Color(uiColor: UIColor.secondarySystemGroupedBackground)
    static let fieldBackground = Color(uiColor: UIColor.tertiarySystemGroupedBackground)
    static let tertiaryLabel = Color(uiColor: UIColor.tertiaryLabel)
    static let separatorLine = Color(uiColor: UIColor.separator)
}

private struct CardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

extension View {
    /// 统一的卡片容器：圆角、内边距、卡片底色。
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardModifier(padding: padding))
    }
}
