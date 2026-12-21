import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @FocusState private var inputFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    hero
                    inputCard
                    resultSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(Color.groupedBackground.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("解析")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        if let text = UIPasteboard.general.string, !text.isEmpty {
                            store.paste(text)
                        }
                    } label: {
                        Label("粘贴", systemImage: "doc.on.clipboard")
                    }
                    .tint(Theme.indigo)
                }
            }
        }
    }

    // MARK: 顶部横幅

    private var hero: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Theme.heroGradient)
            .frame(height: 138)
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 150, height: 150)
                    .offset(x: 50, y: -62)
            }
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(Color.white.opacity(0.09))
                    .frame(width: 84, height: 84)
                    .offset(x: 24, y: 30)
            }
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.to.line.compact")
                            .font(.system(size: 12, weight: .bold))
                        Text("链接解析下载器")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.18))
                    .clipShape(Capsule())

                    Text("粘贴链接，一键解析")
                        .font(.system(size: 23, weight: .bold, design: .rounded))
                        .padding(.top, 4)

                    Text("B 站 · YouTube · 抖音 等上千个网站的视频、图文与音频")
                        .font(.system(size: 12))
                        .opacity(0.9)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(Color.white)
                .padding(18)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: 输入区

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("视频 / 图文链接", systemImage: "link")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !store.inputText.isEmpty {
                    Button("清空") {
                        inputFocused = false
                        store.clearInput()
                    }
                    .font(.footnote.weight(.medium))
                    .tint(Theme.indigo)
                }
            }

            ZStack(alignment: .topLeading) {
                if store.inputText.isEmpty {
                    Text("粘贴视频 / 图文链接或分享文案，例如 https://www.bilibili.com/video/BV… 或 av170001")
                        .font(.subheadline)
                        .foregroundStyle(Color.tertiaryLabel)
                        .padding(.top, 9)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextField("", text: $store.inputText, axis: .vertical)
                    .lineLimit(2...5)
                    .font(.system(size: 15))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.URL)
                    .focused($inputFocused)
                    .submitLabel(.search)
                    .onSubmit {
                        inputFocused = false
                        store.parseInput()
                    }
            }
            .padding(10)
            .background(Color.fieldBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 10) {
                Button {
                    if let text = UIPasteboard.general.string, !text.isEmpty {
                        store.paste(text)
                    }
                } label: {
                    Label("粘贴", systemImage: "doc.on.clipboard")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(Theme.indigo)

                Button {
                    inputFocused = false
                    store.parseInput()
                } label: {
                    HStack(spacing: 6) {
                        if store.phase.isLoading {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Color.white)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text(store.phase.isLoading ? "解析中…" : "开始解析")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(Theme.indigo)
                .disabled(store.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.phase.isLoading)
            }
        }
        .card()
    }

    // MARK: 结果区

    @ViewBuilder
    private var resultSection: some View {
        switch store.phase {
        case .idle:
            TipsCard()
        case .loading:
            LoadingCard()
        case .failed(let failure):
            FailureCard(failure: failure) {
                store.parseInput()
            }
        case .video(let response):
            VideoResultView(response: response)
                .id("video-" + (response.webpageUrl ?? response.title ?? UUID().uuidString))
        case .photos(let response):
            PhotosResultView(response: response)
                .id("photos-" + (response.webpageUrl ?? response.title ?? UUID().uuidString))
        case .playlist(let response):
            PlaylistResultView(response: response)
                .id("playlist-" + (response.webpageUrl ?? response.title ?? UUID().uuidString))
        }
    }
}

// MARK: - 使用提示

struct TipsCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "lightbulb.fill")
                    .foregroundStyle(Theme.amber)
                Text("使用提示")
                    .font(.subheadline.weight(.semibold))
            }
            tipRow(index: "1", title: "复制分享链接", detail: "在视频 App 里点「分享 → 复制链接」，或直接复制包含链接的分享文案")
            tipRow(index: "2", title: "粘贴并解析", detail: "粘贴到上方输入框，点击「开始解析」")
            tipRow(index: "3", title: "选择格式下载", detail: "每个清晰度都会标出预计占用的存储空间；选好后开始下载，完成后文件存到「文件」App，并自动保存一份到相册（可在设置里关闭）")
            Divider()
            Text("解析能力来自 yt-dlp，支持 B 站、YouTube、抖音等上千个网站。B 站链接可直接粘贴 BV 号或 av 号（例如 av170001）。抖音链接已内置免登录解析：视频直接列出无水印 1080P / 720P / 540P 直链，图文作品可下载全部无水印图片和背景音乐。YouTube 等平台若提示需要登录或人机验证，可到「设置 → 登录与 Cookie」应用内登录或导入 cookies.txt。需要付费或仅提供分片流媒体（如部分 VP9 / AV1 高清画面）的内容可能无法下载。请仅下载你有权保存的内容。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private func tipRow(index: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(index)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
                .frame(width: 22, height: 22)
                .background(Theme.buttonGradient)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 解析中

struct LoadingCard: View {
    @State private var start = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView()
                    .tint(Theme.indigo)
                Text("正在解析链接…")
                    .font(.headline)
            }
            TimelineView(.periodic(from: start, by: 1)) { context in
                let seconds = max(0, Int(context.date.timeIntervalSince(start)))
                Text("已等待 \(seconds) 秒 · 首次解析需要启动内嵌的解析内核，大约 5～15 秒；之后会快很多")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }
}

// MARK: - 解析失败

struct FailureCard: View {
    let failure: ParseFailure
    let onRetry: () -> Void
    @State private var showRaw = false
    @State private var showLogin = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.amber)
                VStack(alignment: .leading, spacing: 4) {
                    Text(failure.error)
                        .font(.headline)
                    if !failure.detail.isEmpty {
                        Text(failure.detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !failure.raw.isEmpty {
                DisclosureGroup(isExpanded: $showRaw) {
                    Text(failure.raw)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                } label: {
                    Text("技术详情")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            if failure.needLogin {
                Button {
                    showLogin = true
                } label: {
                    Label("去登录 / 导入 Cookie", systemImage: "person.badge.key.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.indigo)

                Button(action: onRetry) {
                    Label("重新解析", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.indigo)
            } else {
                Button(action: onRetry) {
                    Label("重新解析", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.indigo)
            }
        }
        .card()
        .sheet(isPresented: $showLogin) {
            // 保存好登录状态后自动收起并重新解析一次
            LoginHubView {
                showLogin = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    onRetry()
                }
            }
        }
    }
}
