import SwiftUI
import Combine
import WebKit
import UniformTypeIdentifiers

// MARK: - 平台预设

struct LoginPlatform: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    let tint: Color
    let url: URL
    let hint: String

    static let all: [LoginPlatform] = [
        LoginPlatform(
            id: "douyin", name: "抖音", icon: "music.note.tv.fill",
            tint: Color(red: 0.12, green: 0.12, blue: 0.15),
            url: URL(string: "https://www.douyin.com/")!,
            hint: "应用内登录已强制使用桌面版（PC）网页。抖音公开视频和图文都不登录也能解析，登录后保存一份 Cookie 可以作为备用。在网页里登录后点右上角「保存登录状态」。"
        ),
        LoginPlatform(
            id: "youtube", name: "YouTube", icon: "play.rectangle.fill",
            tint: Theme.red,
            url: URL(string: "https://www.youtube.com/")!,
            hint: "应用内登录已强制使用桌面版（PC）网页。Google 经常不允许在 App 内置网页里登录，如果看到「此浏览器或应用可能不安全」，请关闭后用「导入 cookies.txt」。"
        ),
        LoginPlatform(
            id: "bilibili", name: "哔哩哔哩", icon: "tv.fill",
            tint: Color(red: 0.98, green: 0.45, blue: 0.62),
            url: URL(string: "https://www.bilibili.com/")!,
            hint: "应用内登录已强制使用桌面版（PC）网页。登录后可以解析会员 / 需要登录才能看的内容。保存后回到解析页重试。"
        ),
        LoginPlatform(
            id: "x", name: "X（Twitter）", icon: "at",
            tint: Color(red: 0.14, green: 0.16, blue: 0.20),
            url: URL(string: "https://x.com/")!,
            hint: "应用内登录已强制使用桌面版（PC）网页，用于需要登录才能查看的帖子；公开视频无需登录。X 需要代理（VPN）才能加载。"
        ),
        LoginPlatform(
            id: "tiktok", name: "TikTok", icon: "music.note",
            tint: Theme.violet,
            url: URL(string: "https://www.tiktok.com/")!,
            hint: "应用内登录已强制使用桌面版（PC）网页。在网页里登录后保存登录状态。TikTok 需要代理（VPN）才能加载。"
        )
    ]
}

// MARK: - 登录与 Cookie 中心

struct LoginHubView: View {
    var onCookiesUpdated: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vault = CookieVault.shared
    @State private var activeSheet: LoginSheet?
    @State private var showFileImporter = false
    @State private var alertText: String?
    @State private var lastMessage: String?

    private enum LoginSheet: Identifiable {
        case platform(LoginPlatform)
        case paste

        var id: String {
            switch self {
            case .platform(let platform): return "platform-\(platform.id)"
            case .paste: return "paste"
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let lastMessage {
                    Section {
                        InfoBanner(text: lastMessage, color: Theme.green, icon: "checkmark.circle.fill")
                            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    ForEach(LoginPlatform.all) { platform in
                        Button {
                            activeSheet = .platform(platform)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: platform.icon)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(platform.tint)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(platform.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(platform.url.host ?? "")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.tertiaryLabel)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("应用内登录")
                } footer: {
                    Text("应用内登录会强制使用桌面版（PC）网页（桌面版 Safari 内核标识），兼容只支持电脑版登录的网站；在网页里登录完成后点右上角「保存登录状态」。Cookie 只保存在本机，用于解析和下载，不会上传到其他地方。")
                }

                Section {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("从「文件」导入 cookies.txt", systemImage: "doc.badge.plus")
                    }
                    Button {
                        activeSheet = .paste
                    } label: {
                        Label("粘贴 cookies.txt 内容", systemImage: "doc.on.clipboard")
                    }
                } header: {
                    Text("导入电脑浏览器的 Cookies")
                } footer: {
                    Text("在电脑浏览器安装「Get cookies.txt LOCALLY」扩展 → 登录网站后导出 cookies.txt → 通过微信 / 隔空投送 / iCloud 云盘传到手机 → 在这里导入。YouTube 等不允许应用内登录的网站推荐用这种方式。")
                }

                if !vault.cookies.isEmpty {
                    Section {
                        ForEach(Array(vault.siteSummary.prefix(12))) { site in
                            HStack {
                                Text(site.domain)
                                    .font(.subheadline)
                                Spacer()
                                Text("\(site.count) 条")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button(role: .destructive) {
                            vault.clear()
                            lastMessage = "已清除全部登录状态"
                        } label: {
                            Label("清除全部登录状态", systemImage: "trash")
                        }
                    } header: {
                        Text("已保存的登录状态（共 \(vault.count) 条）")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.groupedBackground.ignoresSafeArea())
            .navigationTitle("登录与 Cookie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .platform(let platform):
                    WebLoginView(platform: platform) { result in
                        lastMessage = "已保存 \(result.parsed) 条 Cookie（当前共 \(result.total) 条）。回到解析页重新解析即可。"
                        onCookiesUpdated?()
                    }
                case .paste:
                    CookiePasteView { result in
                        lastMessage = "已导入 \(result.parsed) 条 Cookie（当前共 \(result.total) 条）。回到解析页重新解析即可。"
                        onCookiesUpdated?()
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.plainText, .data],
                allowsMultipleSelection: false
            ) { result in
                handleFile(result)
            }
            .alert("提示", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertText ?? "")
            }
        }
    }

    private func handleFile(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            alertText = "选择文件失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                let text = String(decoding: data, as: UTF8.self)
                let imported = CookieVault.shared.importNetscape(text)
                if imported.parsed > 0 {
                    lastMessage = "已导入 \(imported.parsed) 条 Cookie（当前共 \(imported.total) 条）。回到解析页重新解析即可。"
                    onCookiesUpdated?()
                } else {
                    alertText = "文件里没有识别到有效的 Cookie。请确认导入的是 Netscape 格式的 cookies.txt（每行用制表符分隔）。"
                }
            } catch {
                alertText = "读取文件失败：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - 粘贴 cookies.txt

struct CookiePasteView: View {
    let onImport: (CookieVault.MergeResult) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("把电脑浏览器导出的 cookies.txt 内容（Netscape 格式，每行以制表符分隔）粘贴到下面：")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let errorText {
                    InfoBanner(text: errorText, color: Theme.red, icon: "xmark.octagon.fill")
                }
                TextEditor(text: $text)
                    .font(.system(size: 11, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.fieldBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(16)
            .background(Color.groupedBackground.ignoresSafeArea())
            .navigationTitle("粘贴 cookies.txt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") { importPasted() }
                        .fontWeight(.semibold)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func importPasted() {
        let result = CookieVault.shared.importNetscape(text)
        if result.parsed > 0 {
            onImport(result)
            dismiss()
        } else {
            errorText = "没有识别到有效的 Cookie 行。请确认粘贴的是 Netscape 格式的 cookies.txt 内容。"
        }
    }
}

// MARK: - 应用内网页登录

final class WebLoginModel: ObservableObject {
    /// 桌面版 Safari 的 User-Agent：让网站在应用内网页里返回电脑版（PC）页面，而不是手机版。
    static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

    let dataStore = WKWebsiteDataStore.nonPersistent()
    @Published var isLoading = true
    @Published var title = ""
    @Published var loadError: String?
    @Published var saving = false
    /// 默认强制桌面版网页（PC），遇到只支持手机版的网站时可以手动切回手机版
    @Published var desktopMode = true
}

struct WebLoginView: View {
    let platform: LoginPlatform
    let onSaved: (CookieVault.MergeResult) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = WebLoginModel()
    @State private var saveNotice: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                hintBar
                ZStack(alignment: .top) {
                    WebView(
                        url: platform.url,
                        dataStore: model.dataStore,
                        desktop: model.desktopMode,
                        isLoading: $model.isLoading,
                        title: $model.title,
                        loadError: $model.loadError
                    )
                    // 切换桌面版 / 手机版时用新的配置重建 WKWebView
                    .id(model.desktopMode ? "desktop" : "mobile")
                    if model.isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.vertical, 6)
                    }
                }
            }
            .background(Color.groupedBackground.ignoresSafeArea())
            .navigationTitle("\(platform.name) 登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.saving ? "保存中…" : "保存登录状态") {
                        saveCookies()
                    }
                    .fontWeight(.semibold)
                    .disabled(model.saving)
                }
            }
        }
    }

    private var hintBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: model.desktopMode ? "desktopcomputer" : "iphone")
                    .font(.caption)
                    .foregroundStyle(model.desktopMode ? Theme.indigo : .secondary)
                Text(model.desktopMode ? "已强制桌面版网页（PC）" : "当前为手机版网页")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(model.desktopMode ? Theme.indigo : .secondary)
                Spacer(minLength: 8)
                Button(model.desktopMode ? "改用手机版" : "改用桌面版") {
                    saveNotice = nil
                    model.loadError = nil
                    model.isLoading = true
                    model.desktopMode.toggle()
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .tint(Theme.indigo)
            }
            Text(platform.hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let saveNotice {
                Text(saveNotice)
                    .font(.caption)
                    .foregroundStyle(Theme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.loadError, !error.isEmpty {
                Text("页面加载失败：\(error)")
                    .font(.caption)
                    .foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.cardBackground)
    }

    private func saveCookies() {
        guard !model.saving else { return }
        model.saving = true
        saveNotice = nil
        model.dataStore.httpCookieStore.getAllCookies { cookies in
            let stored = cookies.compactMap { StoredCookie(cookie: $0) }
                .filter { !CookieVault.isThirdPartyTracker($0.domain) }
            let result = CookieVault.shared.merge(stored)
            Task { @MainActor in
                model.saving = false
                if result.parsed == 0 {
                    saveNotice = "还没有拿到 Cookie：请先在网页里完成登录，再点「保存登录状态」。"
                } else {
                    onSaved(result)
                    dismiss()
                }
            }
        }
    }
}

private struct WebView: UIViewRepresentable {
    let url: URL
    let dataStore: WKWebsiteDataStore
    /// true：强制电脑版页面（桌面 UA + 桌面排版）；false：手机版页面
    let desktop: Bool
    @Binding var isLoading: Bool
    @Binding var title: String
    @Binding var loadError: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        if desktop {
            // 请求桌面版网页：配合下面的桌面版 Safari UA，让只支持 PC 登录的网站也返回电脑版页面
            config.defaultWebpagePreferences.preferredContentMode = .desktop
        }
        let webView = WKWebView(frame: .zero, configuration: config)
        if desktop {
            webView.customUserAgent = WebLoginModel.desktopUserAgent
        }
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    /// 导航回调都在主线程触发；标成 @MainActor 后可以直接读写 SwiftUI 状态，不用再手动切线程。
    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: WebView

        init(_ parent: WebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.isLoading = true
            parent.loadError = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
            parent.title = webView.title ?? ""
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            finishWithError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            // 重定向 / 用户取消导致的 NSURLErrorCancelled 不算加载失败
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            finishWithError(error)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            // target="_blank" 的链接直接在当前网页打开
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        private func finishWithError(_ error: Error) {
            parent.isLoading = false
            parent.loadError = error.localizedDescription
        }
    }
}
