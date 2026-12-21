import SwiftUI

// MARK: - 视频解析结果

struct VideoResultView: View {
    let response: ParseResponse
    @EnvironmentObject private var store: AppStore
    @State private var selectedIndex: Int?
    @State private var queuedFormatIndex: Int?

    private var formats: [MediaFormat] { response.formats ?? [] }

    private var selected: MediaFormat? {
        if let selectedIndex, let match = formats.first(where: { $0.index == selectedIndex }) {
            return match
        }
        return formats.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if let notice = response.notice, !notice.isEmpty {
                InfoBanner(text: notice, color: Theme.amber, icon: "exclamationmark.triangle.fill")
            }
            if response.isLive == true {
                InfoBanner(text: "这是直播内容，解析结果可能不完整，通常无法直接下载。", color: Theme.red, icon: "dot.radiowaves.left.and.right")
            }

            if formats.isEmpty {
                Text("没有找到可以直接下载的格式。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                formatSection
            }

            if queuedFormatIndex != nil {
                queuedBanner
            }
        }
        .card()
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 6) {
                Text(response.title ?? "未命名")
                    .font(.headline)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if let platform = response.platform, !platform.isEmpty {
                        PlatformBadge(text: platform)
                    }
                    if let uploader = response.uploader, !uploader.isEmpty {
                        Text(uploader)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 10) {
                    if let duration = response.duration, duration > 0 {
                        Label(formatDuration(duration), systemImage: "clock")
                    }
                    if let elapsed = response.elapsed, elapsed > 0 {
                        Label(String(format: "%.1f 秒", elapsed), systemImage: "bolt.fill")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var thumbnail: some View {
        Group {
            if let thumb = response.thumbnail, !thumb.isEmpty, let url = URL(string: thumb) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        thumbPlaceholder
                    default:
                        thumbPlaceholder.overlay(ProgressView().controlSize(.small))
                    }
                }
            } else {
                thumbPlaceholder
            }
        }
        .frame(width: 112, height: 74)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var thumbPlaceholder: some View {
        ZStack {
            LinearGradient(
                colors: [Theme.indigo.opacity(0.9), Theme.violet.opacity(0.9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: response.isLive == true ? "dot.radiowaves.left.and.right" : "play.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.9))
        }
    }

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("选择格式")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("共 \(formats.count) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                ForEach(formats) { format in
                    FormatRow(format: format, selected: selected?.index == format.index) {
                        selectedIndex = format.index
                    }
                }
            }

            if let current = selected {
                if let size = current.sizeShortText {
                    Label("所选格式占用空间：\(size)\(current.isMerge ? "（画面 + 声音合并后）" : "")", systemImage: "internaldrive")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if current.isMerge {
                    Label("该清晰度的画面和声音是分开的，下载完成后会自动合并成 MP4。", systemImage: "arrow.triangle.merge")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if current.isAudio {
                    Label("仅下载音频，不会保存到相册。", systemImage: "music.note")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                guard let current = selected else { return }
                store.download(format: current, from: response)
                queuedFormatIndex = current.index
            } label: {
                Label("下载所选格式", systemImage: "arrow.down.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Theme.indigo)
            .disabled(selected == nil)
        }
    }

    private var queuedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.green)
            Text("已加入下载队列")
                .font(.footnote.weight(.medium))
            Spacer()
            Button("查看进度") {
                store.selectedTab = .downloads
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(Theme.indigo)
        }
        .padding(10)
        .background(Theme.green.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - 格式行

struct FormatRow: View {
    let format: MediaFormat
    let selected: Bool
    let onTap: () -> Void

    private var badgeBackground: AnyShapeStyle {
        if selected {
            return AnyShapeStyle(Theme.buttonGradient)
        }
        return AnyShapeStyle(Theme.indigo.opacity(0.13))
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Text(format.short.isEmpty ? "格式" : format.short)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(selected ? Color.white : Theme.indigo)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .frame(width: 62, height: 30)
                    .background(badgeBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(format.label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Label(format.storageText, systemImage: "internaldrive")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    HStack(spacing: 6) {
                        if format.isAudio {
                            TagView(text: "仅音频", color: Theme.green)
                        } else if format.isMerge {
                            TagView(text: "需合并", color: Theme.amber)
                        } else {
                            TagView(text: "直链", color: Theme.green)
                        }
                        if format.photosOk && !format.isAudio {
                            TagView(text: "可存相册", color: Theme.indigo)
                        }
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Theme.indigo : Color.tertiaryLabel)
            }
            .padding(10)
            .background(selected ? Theme.indigo.opacity(0.10) : Color.fieldBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected ? Theme.indigo.opacity(0.55) : Color.clear, lineWidth: 1.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 播放列表结果

struct PlaylistResultView: View {
    let response: ParseResponse
    @EnvironmentObject private var store: AppStore

    private var entries: [PlaylistEntry] { response.entries ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "list.and.film")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.indigo)
                    .frame(width: 48, height: 48)
                    .background(Theme.indigo.opacity(0.13))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    Text(response.title ?? "播放列表")
                        .font(.headline)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if let platform = response.platform, !platform.isEmpty {
                            PlatformBadge(text: platform)
                        }
                        Text(countText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let notice = response.notice, !notice.isEmpty {
                InfoBanner(text: notice, color: Theme.amber, icon: "info.circle.fill")
            }

            if entries.isEmpty {
                Text("这个列表里没有可以解析的条目。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { idx, entry in
                        Button {
                            store.selectedTab = .home
                            store.parse(url: entry.url)
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.title ?? entry.url)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    HStack(spacing: 8) {
                                        if let uploader = entry.uploader, !uploader.isEmpty {
                                            Text(uploader).lineLimit(1)
                                        }
                                        if let duration = entry.duration, duration > 0 {
                                            Text(formatDuration(duration))
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.tertiaryLabel)
                            }
                            .padding(10)
                            .background(Color.fieldBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .card()
    }

    private var countText: String {
        let total = response.count ?? entries.count
        if total > entries.count {
            return "共 \(total) 个条目 · 显示前 \(entries.count) 个"
        }
        return "共 \(total) 个条目"
    }
}

// MARK: - 图文结果（抖音图文等）

struct PhotosResultView: View {
    let response: ParseResponse
    @EnvironmentObject private var store: AppStore
    @State private var queuedPhotos = 0
    @State private var queuedMusic = false

    private var photos: [PhotoEntry] { response.photos ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if let notice = response.notice, !notice.isEmpty {
                InfoBanner(text: notice, color: Theme.amber, icon: "photo.on.rectangle.angled")
            }

            if photos.isEmpty {
                Text("没有找到可以下载的图片。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                photoGrid
                downloadSection
            }

            if queuedPhotos > 0 || queuedMusic {
                queuedBanner
            }
        }
        .card()
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let cover = coverURL {
                    AsyncImage(url: cover) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .failure:
                            placeholder
                        default:
                            placeholder.overlay(ProgressView().controlSize(.small))
                        }
                    }
                } else {
                    placeholder
                }
            }
            .frame(width: 112, height: 74)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Text(response.title ?? "抖音图文")
                    .font(.headline)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    PlatformBadge(text: (response.platform?.isEmpty == false) ? response.platform! : "抖音")
                    if let uploader = response.uploader, !uploader.isEmpty {
                        Text(uploader)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 10) {
                    Label("图文 · 共 \(photos.count) 张图片", systemImage: "photo.on.rectangle.angled")
                    if let elapsed = response.elapsed, elapsed > 0 {
                        Label(String(format: "%.1f 秒", elapsed), systemImage: "bolt.fill")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var coverURL: URL? {
        if let thumb = response.thumbnail, !thumb.isEmpty, let url = URL(string: thumb) { return url }
        if let first = photos.first, let url = URL(string: first.url) { return url }
        return nil
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Theme.indigo.opacity(0.9), Theme.violet.opacity(0.9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.9))
        }
    }

    private var photoGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("图片预览")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("共 \(photos.count) 张")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(photos) { photo in
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(
                            AsyncImage(url: URL(string: photo.url)) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                case .failure:
                                    Image(systemName: "photo")
                                        .foregroundStyle(.secondary)
                                default:
                                    ProgressView().controlSize(.small)
                                }
                            }
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            Text("\(photo.index)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.55))
                                .clipShape(Capsule())
                                .padding(5)
                        }
                }
            }
        }
    }

    private var downloadSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                store.downloadPhotos(from: response)
                queuedMusic = false
                queuedPhotos = photos.count
            } label: {
                Label("下载全部图片（\(photos.count) 张）", systemImage: "arrow.down.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Theme.indigo)

            if response.music != nil {
                Button {
                    store.downloadMusic(from: response)
                    queuedPhotos = 0
                    queuedMusic = true
                } label: {
                    Label("下载背景音乐（MP3）", systemImage: "music.note")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(Theme.indigo)
            }

            Label("图片会按顺序保存到「文件」App 的 Downloads 文件夹（无水印 WebP）；开启自动保存相册时会转成 JPEG 存入系统相册。", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var queuedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.green)
            Text(queuedPhotos > 0 ? "已加入下载队列（\(queuedPhotos) 张图片）" : "背景音乐已加入下载队列")
                .font(.footnote.weight(.medium))
            Spacer()
            Button("查看进度") {
                store.selectedTab = .downloads
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(Theme.indigo)
        }
        .padding(10)
        .background(Theme.green.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
