import Foundation
import Combine

enum AppTab: Hashable {
    case home
    case downloads
    case history
    case settings
}

/// 页面状态：解析结果、历史记录、诊断信息，以及下载管理器。
/// 所有修改都在主线程进行（UI 调用 + `await MainActor.run` 回写）。
final class AppStore: ObservableObject {

    @Published var selectedTab: AppTab = .home
    @Published var inputText: String = ""
    @Published private(set) var phase: ParsePhase = .idle
    @Published private(set) var history: [HistoryItem] = []
    @Published private(set) var pingInfo: ParseResponse?
    @Published private(set) var pingError: String?
    @Published private(set) var pinging = false

    let downloads = DownloadManager()

    private var generation = 0
    private var lastPageURL: String = ""
    private static let historyKey = "ld.history.v1"

    init() {
        loadHistory()
    }

    // MARK: 输入与解析

    func paste(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        generation += 1
        inputText = trimmed
        phase = .idle
    }

    func clearInput() {
        generation += 1
        inputText = ""
        phase = .idle
    }

    func parseInput() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        startParse(text)
    }

    func parse(url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        inputText = trimmed
        startParse(trimmed)
    }

    private func startParse(_ text: String) {
        generation += 1
        let current = generation
        phase = .loading
        Task { [weak self] in
            let result: Result<ParseResponse, Error> = await Self.offMain {
                try PythonBridge.shared.parse(text)
            }
            await MainActor.run {
                guard let self, self.generation == current else { return }
                self.apply(result, input: text)
            }
        }
    }

    private func apply(_ result: Result<ParseResponse, Error>, input: String) {
        switch result {
        case .failure(let error):
            phase = .failed(ParseFailure(error: "解析出错", detail: error.localizedDescription, raw: ""))
        case .success(let response):
            if response.ok == false {
                phase = .failed(ParseFailure(
                    error: response.error ?? "解析失败",
                    detail: response.detail ?? "",
                    raw: response.raw ?? "",
                    needLogin: response.needLogin ?? false
                ))
            } else if response.kind == "photos" {
                phase = .photos(response)
                recordHistory(response: response, input: input)
            } else if response.kind == "playlist" {
                phase = .playlist(response)
                recordHistory(response: response, input: input)
            } else {
                phase = .video(response)
                recordHistory(response: response, input: input)
            }
        }
    }

    // MARK: 下载

    func download(format: MediaFormat, from response: ParseResponse) {
        let title = response.title ?? "未命名"
        let pageURL = nonEmpty(response.webpageUrl) ?? nonEmpty(lastPageURL) ?? inputText
        let platform = response.platform ?? ""
        downloads.enqueue(format: format, title: title, pageURL: pageURL, platform: platform)
    }

    /// 图文作品：把每张图片都作为一个独立下载任务加入队列（完成后自动存相册）。
    func downloadPhotos(from response: ParseResponse) {
        let photos = response.photos ?? []
        guard !photos.isEmpty else { return }
        let title = response.title ?? "未命名"
        let pageURL = nonEmpty(response.webpageUrl) ?? nonEmpty(lastPageURL) ?? inputText
        let platform = response.platform ?? ""
        downloads.enqueuePhotos(photos, title: title, pageURL: pageURL, platform: platform)
    }

    /// 图文作品的背景音乐（MP3 等，仅音频）。
    func downloadMusic(from response: ParseResponse) {
        guard let format = MusicFormat.make(from: response.music) else { return }
        let title = response.title ?? "未命名"
        let pageURL = nonEmpty(response.webpageUrl) ?? nonEmpty(lastPageURL) ?? inputText
        let platform = response.platform ?? ""
        downloads.enqueue(format: format, title: title, pageURL: pageURL, platform: platform)
    }

    // MARK: 诊断

    func runPing() {
        guard !pinging else { return }
        pinging = true
        pingError = nil
        Task { [weak self] in
            let result: Result<ParseResponse, Error> = await Self.offMain {
                try PythonBridge.shared.ping()
            }
            await MainActor.run {
                guard let self else { return }
                self.pinging = false
                switch result {
                case .success(let info):
                    self.pingInfo = info
                case .failure(let error):
                    self.pingError = error.localizedDescription
                }
            }
        }
    }

    // MARK: 历史记录

    private func recordHistory(response: ParseResponse, input: String) {
        let page = nonEmpty(response.webpageUrl) ?? firstURL(in: input)
        lastPageURL = page
        if response.kind == "photos" {
            let count = response.photos?.count ?? response.count ?? 0
            queueHistory(
                url: page,
                title: nonEmpty(response.title) ?? "抖音图文",
                uploader: response.uploader ?? "",
                platform: response.platform ?? "",
                thumbnail: response.thumbnail ?? "",
                duration: 0,
                note: "图文 · \(count) 张图片"
            )
        } else if response.kind == "playlist" {
            let count = response.entries?.count ?? response.count ?? 0
            queueHistory(
                url: page,
                title: nonEmpty(response.title) ?? "播放列表",
                uploader: response.uploader ?? "",
                platform: response.platform ?? "",
                thumbnail: response.thumbnail ?? "",
                duration: 0,
                note: "播放列表 · \(count) 个条目"
            )
        } else {
            queueHistory(
                url: page,
                title: nonEmpty(response.title) ?? "未命名",
                uploader: response.uploader ?? "",
                platform: response.platform ?? "",
                thumbnail: response.thumbnail ?? "",
                duration: response.duration ?? 0,
                note: ""
            )
        }
    }

    private func queueHistory(url: String, title: String, uploader: String, platform: String, thumbnail: String, duration: Double, note: String) {
        guard !url.isEmpty else { return }
        let item = HistoryItem(
            title: title,
            url: url,
            platform: platform,
            uploader: uploader,
            thumbnail: thumbnail,
            duration: duration,
            date: Date(),
            note: note
        )
        history.removeAll { $0.url == url }
        history.insert(item, at: 0)
        if history.count > 100 {
            history = Array(history.prefix(100))
        }
        persistHistory()
    }

    func removeHistory(id: String) {
        history.removeAll { $0.id == id }
        persistHistory()
    }

    func clearHistory() {
        history.removeAll()
        persistHistory()
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: Self.historyKey) else { return }
        history = (try? JSONDecoder().decode([HistoryItem].self, from: data)) ?? []
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    // MARK: 工具

    private func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    private func firstURL(in text: String) -> String {
        let pattern = "https?://[^\\s]+"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return "" }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else {
            return ""
        }
        var result = ns.substring(with: match.range)
        let trailing = CharacterSet(charactersIn: "，。,.!！?？)）]】\"'”’")
        while let last = result.unicodeScalars.last, trailing.contains(last) {
            result.removeLast()
        }
        return result
    }

    private static func offMain<T>(_ work: @escaping () throws -> T) async -> Result<T, Error> {
        await withCheckedContinuation { (continuation: CheckedContinuation<Result<T, Error>, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: .success(try work()))
                } catch {
                    continuation.resume(returning: .failure(error))
                }
            }
        }
    }
}
