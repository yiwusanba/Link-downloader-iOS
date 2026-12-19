import SwiftUI

/// 小圆角标签（平台名、清晰度、状态等）。
struct TagView: View {
    let text: String
    var color: Color = Theme.indigo
    var filled: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .foregroundStyle(filled ? Color.white : color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(filled ? AnyShapeStyle(color) : AnyShapeStyle(color.opacity(0.14)))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// 平台徽标（哔哩哔哩 / YouTube / 抖音 …）。
struct PlatformBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.indigo)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Theme.indigo.opacity(0.13))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// 提示条（注意事项、错误说明等）。
struct InfoBanner: View {
    let text: String
    var color: Color = Theme.amber
    var icon: String = "info.circle.fill"

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(color)
                .padding(.top, 1)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(color.opacity(0.11))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// 空状态占位。
struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Theme.indigo.opacity(0.7))
            Text(title)
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

/// 列表分组标题。
struct GroupTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}
