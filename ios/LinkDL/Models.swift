import Foundation

// MARK: - 解析结果

struct MediaFormat: Codable, Identifiable, Hashable {
    let index: Int
    let formatId: String
    let short: String
    let label: String
    let kind: String        // "video" | "audio"
    let transport: String   // "direct" | "merge"
    let ext: String
    let height: Int
    let width: Int
    let fps: Double
    let vcodec: String
    let acodec: String
    let tbr: Double
    let filesize: Int64?
    let approx: Bool
    let url: String
    let httpHeaders: [String: String]?
    let photosOk: Bool
    let audioUrl: String?
    let audioFormatId: String?
    let audioExt: String?
    let audioHeaders: [String: String]?
    let audioFilesize: Int64?

    var id: Int { index }
    var isAudio: Bool { kind == "audio" }
    /// 图文作品里的一张图片（抖音图文等）
    var isPhoto: Bool { kind == "photo" }
    var isMerge: Bool { transport == "merge" && audioUrl != nil }

    /// 预计占用空间文案：如「占用约 66.6 MB」「占用 12.0 MB」；没有大小时显示「大小未知」。
    var storageText: String {
        guard let filesize, filesize > 0 else { return "大小未知" }
        return (approx ? "占用约 " : "占用 ") + formatBytes(filesize)
    }

    /// 简短大小文案：如「约 66.6 MB」；没有大小时为 nil。
    var sizeShortText: String? {
        guard let filesize, filesize > 0 else { return nil }
        return (approx ? "约 " : "") + formatBytes(filesize)
    }
}

struct PlaylistEntry: Codable, Hashable {
    let title: String?
    let url: String
    let duration: Double?
    let thumbnail: String?
    let uploader: String?
}

/// 图文作品里的一张图片（抖音图文等）。
struct PhotoEntry: Codable, Hashable, Identifiable {
    let index: Int
    let url: String
    let width: Int?
    let height: Int?
    let ext: String?
    let httpHeaders: [String: String]?

    var id: Int { index }
    var pixelWidth: Int { width ?? 0 }
    var pixelHeight: Int { height ?? 0 }
}

/// 图文作品的背景音乐（可选下载）。
struct MusicEntry: Codable, Hashable {
    let url: String
    let title: String?
    let duration: Double?
}

/// 把图文作品的背景音乐整理成下载格式（仅音频）。
enum MusicFormat {
    static func make(from music: MusicEntry?) -> MediaFormat? {
        guard let music, !music.url.isEmpty else { return nil }
        let path = (music.url.split(separator: "?").first.map(String.init) ?? "").lowercased()
        let ext: String
        if path.hasSuffix(".m4a") {
            ext = "m4a"
        } else if path.hasSuffix(".aac") {
            ext = "aac"
        } else if path.hasSuffix(".wav") {
            ext = "wav"
        } else if path.hasSuffix(".ogg") {
            ext = "ogg"
        } else {
            ext = "mp3"
        }
        var parts = ["背景音乐（\(ext.uppercased())）"]
        if let duration = music.duration, duration > 0 {
            parts.append(formatDuration(duration))
        }
        let headers = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Referer": "https://www.douyin.com/",
        ]
        return MediaFormat(
            index: 9000,
            formatId: "douyin-music",
            short: ext.uppercased(),
            label: parts.joined(separator: " · "),
            kind: "audio",
            transport: "direct",
            ext: ext,
            height: 0,
            width: 0,
            fps: 0,
            vcodec: "",
            acodec: ext,
            tbr: 0,
            filesize: nil,
            approx: true,
            url: music.url,
            httpHeaders: headers,
            photosOk: false,
            audioUrl: nil,
            audioFormatId: nil,
            audioExt: nil,
            audioHeaders: nil,
            audioFilesize: nil
        )
    }
}

struct ParseResponse: Decodable {
    let ok: Bool?
    let error: String?
    let detail: String?
    let raw: String?
    let kind: String?
    let title: String?
    let uploader: String?
    let duration: Double?
    let thumbnail: String?
    let platform: String?
    let extractor: String?
    let webpageUrl: String?
    let formats: [MediaFormat]?
    let notice: String?
    let needsMerge: Bool?
    let isLive: Bool?
    let elapsed: Double?
    let entries: [PlaylistEntry]?
    let count: Int?
    let photos: [PhotoEntry]?
    let music: MusicEntry?
    let needLogin: Bool?

    // ping
    let python: String?
    let ytDlp: String?
    let openssl: String?
    let certifi: String?
    let certifiError: String?
    let ytDlpError: String?
    let traceback: String?
    let extractors: Int?
}

struct ParseFailure: Equatable {
    let error: String
    let detail: String
    let raw: String
    var needLogin: Bool = false
}

enum ParsePhase {
    case idle
    case loading
    case video(ParseResponse)
    case photos(ParseResponse)
    case playlist(ParseResponse)
    case failed(ParseFailure)

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

// MARK: - 历史记录

struct HistoryItem: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var url: String
    var platform: String
    var uploader: String
    var thumbnail: String
    var duration: Double
    var date: Date
    var note: String
}

// MARK: - 下载任务

enum DownloadState: String, Codable {
    case queued, downloading, merging, completed, failed, cancelled
}

/// 持久化到 UserDefaults 的已完成任务。
struct CompletedRecord: Codable {
    let id: UUID
    let title: String
    let quality: String
    let format: MediaFormat
    let filename: String
    let localPath: String
    let createdAt: Date
    var savedToPhotos: Bool
}

// MARK: - 小工具

extension JSONDecoder {
    static var snakeCase: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

func formatBytes(_ bytes: Int64) -> String {
    guard bytes > 0 else { return "0 B" }
    let value = Double(bytes)
    if value < 1024 { return "\(Int(value)) B" }
    let kb = value / 1024
    if kb < 1024 { return String(format: "%.0f KB", kb) }
    let mb = kb / 1024
    if mb < 1024 { return String(format: "%.1f MB", mb) }
    return String(format: "%.2f GB", mb / 1024)
}

func formatDuration(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "" }
    let total = Int(seconds.rounded())
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}

func formatSpeed(_ bytesPerSecond: Double) -> String {
    guard bytesPerSecond > 0 else { return "" }
    return formatBytes(Int64(bytesPerSecond)) + "/s"
}

/// 预计剩余时间：显示时按粒度取整（5 秒 / 15 秒 / 1 分钟），避免数值每秒大幅跳动。
/// 例：不到 10 秒 / 35 秒 / 1 分 15 秒 / 12 分钟 / 1 小时 5 分
func formatRemainingTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "" }
    if seconds < 10 { return "不到 10 秒" }
    let clamped = min(seconds, 3650 * 24 * 3600)
    let total: Int
    if clamped < 60 {
        total = max(10, Int((clamped / 5).rounded()) * 5)
    } else if clamped < 3600 {
        total = Int((clamped / 15).rounded()) * 15
    } else {
        total = Int((clamped / 60).rounded()) * 60
    }
    if total < 60 {
        return "\(total) 秒"
    }
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
    }
    if s == 0 {
        return "\(m) 分钟"
    }
    return "\(m) 分 \(s) 秒"
}

private let historyDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = "MM月dd日 HH:mm"
    return f
}()

func formatHistoryDate(_ date: Date) -> String {
    historyDateFormatter.string(from: date)
}
