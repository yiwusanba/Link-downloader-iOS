import Foundation
import Combine

// MARK: - 任务模型

enum PhotoSaveState: Equatable {
    case idle
    case saving
    case saved
    case failed(String)
}

struct DownloadTask: Identifiable, Equatable {
    let id: UUID
    let title: String
    /// 来源网页地址（解析时的输入 / 规范化的 webpage_url）
    let sourceURL: String
    let platform: String
    let format: MediaFormat
    let qualityLabel: String
    let filename: String
    let createdAt: Date

    var state: DownloadState = .queued
    var progress: Double = 0
    var receivedBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var speed: Double = 0
    /// 平滑后的预计剩余秒数：只在下载中、已知总大小且速度有效时有值
    var estimatedRemainingSeconds: Double?
    var stageText: String = "等待开始"
    var errorMessage: String?
    var localPath: String?
    var photoState: PhotoSaveState = .idle

    var isActive: Bool {
        state == .queued || state == .downloading || state == .merging
    }

    var canSaveToPhotos: Bool {
        format.photosOk && !format.isAudio
    }
}

// MARK: - 文件名

enum FileNaming {
    static func sanitize(_ raw: String, maxLength: Int = 60) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|\r\n\t").union(.controlCharacters)
        var text = raw.components(separatedBy: forbidden).joined(separator: " ")
        text = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if text.isEmpty { text = "未命名" }
        if text.count > maxLength {
            text = String(text.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.isEmpty { text = "未命名" }
        return text
    }

    static func qualityLabel(_ format: MediaFormat) -> String {
        if format.isPhoto {
            let short = sanitize(format.short, maxLength: 12).replacingOccurrences(of: " ", with: "")
            return short.isEmpty ? "图片" : short
        }
        if format.isAudio {
            let short = sanitize(format.short, maxLength: 10).replacingOccurrences(of: " ", with: "")
            return short.isEmpty ? "音频" : short
        }
        if format.height > 0 {
            // 竖屏视频按短边算（1080x1920 -> 1080P）
            let shortSide = format.width > 0 ? min(format.width, format.height) : format.height
            return format.fps >= 50 ? "\(shortSide)P60" : "\(shortSide)P"
        }
        let short = sanitize(format.short, maxLength: 12).replacingOccurrences(of: " ", with: "")
        return short.isEmpty ? "视频" : short
    }

    static func filename(format: MediaFormat, title: String) -> String {
        let base = sanitize(title)
        let tag = qualityLabel(format)
        var ext = format.isMerge ? "mp4" : (format.ext.isEmpty ? (format.isAudio ? "m4a" : "mp4") : format.ext.lowercased())
        ext = ext.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: " ", with: "")
        if ext.isEmpty { ext = "mp4" }
        return "\(base)_\(tag).\(ext)"
    }
}

// MARK: - 下载管理

/// 负责实际下载（URLSession 原生下载）、分轨合并（AVFoundation）、写入「文件」目录与保存相册。
///
/// 线程约定：所有可变状态只在主线程读写 —— 创建 `URLSession` 时 `delegateQueue` 设为 `OperationQueue.main`，
/// 下载回调、合并完成回调都会回到主线程。
final class DownloadManager: NSObject, ObservableObject {

    @Published private(set) var tasks: [DownloadTask] = []
    @Published private(set) var records: [CompletedRecord] = []
    @Published private(set) var savingRecordIDs: Set<UUID> = []
    @Published var notice: String?
    @Published var autoSavePhotos: Bool {
        didSet { UserDefaults.standard.set(autoSavePhotos, forKey: Keys.autoSavePhotos) }
    }

    private let recordStore = RecordStore()
    private var activeMap: [UUID: ActiveDownload] = [:]
    private var sessionMap: [Int: UUID] = [:]

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 6
        config.httpMaximumConnectionsPerHost = 4
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let queue = OperationQueue.main
        queue.maxConcurrentOperationCount = 1
        return URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }()

    override init() {
        let saved = UserDefaults.standard.object(forKey: Keys.autoSavePhotos) as? Bool
        autoSavePhotos = saved ?? true
        super.init()
        records = recordStore.load()
        cleanupStaleTemp()
    }

    // MARK: 目录与文件

    static var downloadsDirectory: URL {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static var downloadsPath: String { downloadsDirectory.path }

    private static var tempRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("LinkDL-parts", isDirectory: true)
    }

    static func fileSize(_ url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let number = attrs[.size] as? NSNumber else { return 0 }
        return number.int64Value
    }

    private func uniqueDestination(filename: String) -> URL {
        let fm = FileManager.default
        let dir = Self.downloadsDirectory
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var candidate = dir.appendingPathComponent(filename)
        if !fm.fileExists(atPath: candidate.path) { return candidate }
        let ns = filename as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        var n = 2
        while n < 1000 {
            let name = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            candidate = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
        return dir.appendingPathComponent("\(base)-\(Int(Date().timeIntervalSince1970)).\(ext)")
    }

    private func cleanupTemp(id: UUID) {
        let dir = Self.tempRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    private func cleanupStaleTemp() {
        try? FileManager.default.removeItem(at: Self.tempRoot)
    }

    func diskUsage() -> (files: Int, bytes: Int64) {
        let fm = FileManager.default
        let dir = Self.downloadsDirectory
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else {
            return (0, 0)
        }
        var total: Int64 = 0
        for item in items {
            let values = try? item.resourceValues(forKeys: [.fileSizeKey])
            total += Int64(values?.fileSize ?? 0)
        }
        return (items.count, total)
    }

    // MARK: 对外操作

    var activeCount: Int {
        tasks.filter { $0.isActive }.count
    }

    @discardableResult
    func enqueue(format: MediaFormat, title: String, pageURL: String, platform: String) -> UUID {
        let id = UUID()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanTitle.isEmpty ? "未命名" : cleanTitle
        let filename = FileNaming.filename(format: format, title: displayTitle)
        let task = DownloadTask(
            id: id,
            title: displayTitle,
            sourceURL: pageURL,
            platform: platform,
            format: format,
            qualityLabel: FileNaming.qualityLabel(format),
            filename: filename,
            createdAt: Date(),
            state: .downloading,
            stageText: format.isMerge ? "正在下载画面…" : "准备下载…"
        )
        tasks.insert(task, at: 0)
        let active = ActiveDownload(id: id, format: format)
        activeMap[id] = active
        startPart(active, urlString: format.url, headers: format.httpHeaders, stage: .primary)
        return id
    }

    /// 图文作品：每张图片一个下载任务（按顺序入队，完成后走相册保存时按图片写入）。
    func enqueuePhotos(_ photos: [PhotoEntry], title: String, pageURL: String, platform: String) {
        for photo in photos {
            let rawExt = (photo.ext ?? "").lowercased()
            let ext = rawExt.isEmpty ? "jpg" : rawExt
            let width = photo.pixelWidth
            let height = photo.pixelHeight
            var label = "第 \(photo.index) 张"
            if width > 0 && height > 0 { label += " · \(width)×\(height)" }
            label += " · \(ext.uppercased())"
            let format = MediaFormat(
                index: 1000 + photo.index,
                formatId: "photo-\(photo.index)",
                short: "图\(photo.index)",
                label: label,
                kind: "photo",
                transport: "direct",
                ext: ext,
                height: 0,
                width: 0,
                fps: 0,
                vcodec: "",
                acodec: "",
                tbr: 0,
                filesize: nil,
                approx: true,
                url: photo.url,
                httpHeaders: photo.httpHeaders,
                photosOk: true,
                audioUrl: nil,
                audioFormatId: nil,
                audioExt: nil,
                audioHeaders: nil,
                audioFilesize: nil
            )
            enqueue(format: format, title: title, pageURL: pageURL, platform: platform)
        }
    }

    func cancel(id: UUID) {
        guard let active = activeMap[id], !active.cancelled else { return }
        active.cancelled = true
        active.currentTask?.cancel()
        if let index = tasks.firstIndex(where: { $0.id == id }) {
            tasks[index].speed = 0
            tasks[index].estimatedRemainingSeconds = nil
            tasks[index].stageText = "正在取消…"
        }
    }

    func retry(id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard activeMap[id] == nil else { return }
        let old = tasks[index]
        tasks.remove(at: index)
        enqueue(format: old.format, title: old.title, pageURL: old.sourceURL, platform: old.platform)
    }

    func remove(id: UUID) {
        if activeMap[id] != nil {
            cancel(id: id)
        }
        activeMap.removeValue(forKey: id)
        let staleKeys = sessionMap.filter { $0.value == id }.map { $0.key }
        for key in staleKeys { sessionMap.removeValue(forKey: key) }
        cleanupTemp(id: id)
        tasks.removeAll { $0.id == id }
    }

    func clearFinished() {
        tasks.removeAll { !$0.isActive }
    }

    // MARK: 保存相册

    func saveToPhotos(id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        guard let path = tasks[index].localPath else { return }
        if case .saving = tasks[index].photoState { return }
        tasks[index].photoState = .saving
        let url = URL(fileURLWithPath: path)
        let isPhoto = tasks[index].format.isPhoto
        Task { @MainActor [weak self] in
            do {
                if isPhoto {
                    try await PhotoSaver.savePhoto(at: url)
                } else {
                    try await PhotoSaver.saveVideo(at: url)
                }
                self?.handlePhotoResult(id: id, success: true, message: "已保存到系统相册")
            } catch {
                self?.handlePhotoResult(id: id, success: false, message: error.localizedDescription)
            }
        }
    }

    private func handlePhotoResult(id: UUID, success: Bool, message: String) {
        if let index = tasks.firstIndex(where: { $0.id == id }) {
            tasks[index].photoState = success ? .saved : .failed(message)
        }
        if let rIndex = records.firstIndex(where: { $0.id == id }) {
            if success {
                records[rIndex].savedToPhotos = true
                persistRecords()
            }
        }
    }

    func saveRecordToPhotos(id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        if savingRecordIDs.contains(id) { return }
        let path = records[index].localPath
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            notice = "找不到本地文件，可能已经被删除。"
            return
        }
        savingRecordIDs.insert(id)
        let isPhoto = records[index].format.isPhoto
        Task { @MainActor [weak self] in
            do {
                if isPhoto {
                    try await PhotoSaver.savePhoto(at: url)
                } else {
                    try await PhotoSaver.saveVideo(at: url)
                }
                guard let self else { return }
                self.savingRecordIDs.remove(id)
                if let rIndex = self.records.firstIndex(where: { $0.id == id }) {
                    self.records[rIndex].savedToPhotos = true
                    self.persistRecords()
                }
            } catch {
                guard let self else { return }
                self.savingRecordIDs.remove(id)
                self.notice = "保存到相册失败：\(error.localizedDescription)"
            }
        }
    }

    func deleteRecord(id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let path = records[index].localPath
        if !path.isEmpty {
            try? FileManager.default.removeItem(atPath: path)
        }
        records.remove(at: index)
        persistRecords()
    }

    func clearNotice() {
        notice = nil
    }

    private func persistRecords() {
        recordStore.save(records)
    }

    // MARK: 下载阶段

    private func startPart(_ active: ActiveDownload, urlString: String, headers: [String: String]?, stage: PartStage) {
        active.stage = stage
        active.partWritten = 0
        active.partExpected = 0
        active.resetSpeedTracking()

        guard let request = Self.makeRequest(urlString: urlString, headers: headers) else {
            markFailed(active, message: "下载地址无效（不是 http/https 直链）")
            return
        }

        if let index = tasks.firstIndex(where: { $0.id == active.id }) {
            tasks[index].state = .downloading
            tasks[index].speed = 0
            tasks[index].estimatedRemainingSeconds = nil
            tasks[index].errorMessage = nil
            if stage == .audio {
                tasks[index].stageText = "正在下载声音…"
                if active.totalExpected == 0, let audioSize = active.format.audioFilesize, audioSize > 0 {
                    active.totalExpected = active.completedBytes + audioSize
                }
            } else if active.format.isMerge {
                tasks[index].stageText = "正在下载画面…"
            } else if active.format.isPhoto {
                tasks[index].stageText = "正在下载图片…"
            } else if active.format.isAudio {
                tasks[index].stageText = "正在下载音频…"
            } else {
                tasks[index].stageText = "正在下载视频…"
            }
            tasks[index].progress = min(tasks[index].progress, 0.99)
        }

        let task = session.downloadTask(with: request)
        active.currentTask = task
        sessionMap[task.taskIdentifier] = active.id
        task.resume()
    }

    private static func makeRequest(urlString: String, headers: [String: String]?) -> URLRequest? {
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        var hasUserAgent = false
        if let headers {
            for (key, value) in headers where !key.isEmpty {
                if key.lowercased() == "user-agent" { hasUserAgent = true }
                request.setValue(value, forHTTPHeaderField: key)
            }
        }
        if !hasUserAgent {
            request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        }
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        // 登录后才能拿到的媒体地址（如抖音登录态）可能校验 Cookie：按域名匹配补上
        if request.value(forHTTPHeaderField: "Cookie") == nil {
            let cookie = CookieVault.shared.cookieHeader(for: url)
            if !cookie.isEmpty {
                request.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
        }
        return request
    }

    private static func partExtension(_ active: ActiveDownload) -> String {
        if active.stage == .audio {
            let ext = (active.format.audioExt ?? "m4a").lowercased()
            return ext.isEmpty ? "m4a" : ext
        }
        if active.format.isMerge {
            let ext = active.format.ext.lowercased()
            return ext.isEmpty ? "mp4" : ext
        }
        let ext = active.format.ext.lowercased()
        if !ext.isEmpty { return ext }
        return active.format.isAudio ? "m4a" : "mp4"
    }

    private func finishDirect(_ active: ActiveDownload, tempURL: URL) {
        guard let index = tasks.firstIndex(where: { $0.id == active.id }) else {
            cleanupTemp(id: active.id)
            return
        }
        let dest = uniqueDestination(filename: tasks[index].filename)
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: tempURL, to: dest)
        } catch {
            markFailed(active, message: "写入下载目录失败：\(error.localizedDescription)")
            return
        }
        complete(active, finalURL: dest)
    }

    private func startMerge(_ active: ActiveDownload, videoURL: URL, audioURL: URL) {
        guard let index = tasks.firstIndex(where: { $0.id == active.id }) else { return }
        tasks[index].state = .merging
        tasks[index].stageText = "正在合并音视频…"
        tasks[index].progress = max(tasks[index].progress, 0.99)
        tasks[index].speed = 0
        tasks[index].estimatedRemainingSeconds = nil
        let filename = tasks[index].filename
        let dest = uniqueDestination(filename: filename)
        Task { @MainActor [weak self] in
            do {
                try await MediaMerger.merge(videoURL: videoURL, audioURL: audioURL, outputURL: dest)
                self?.complete(active, finalURL: dest)
            } catch {
                self?.markFailed(active, message: "合并失败：\(error.localizedDescription)")
            }
        }
    }

    private func complete(_ active: ActiveDownload, finalURL: URL) {
        activeMap.removeValue(forKey: active.id)
        cleanupTemp(id: active.id)
        guard let index = tasks.firstIndex(where: { $0.id == active.id }) else { return }
        let size = Self.fileSize(finalURL)
        tasks[index].state = .completed
        tasks[index].progress = 1
        tasks[index].speed = 0
        tasks[index].estimatedRemainingSeconds = nil
        tasks[index].stageText = "已下载"
        tasks[index].localPath = finalURL.path
        tasks[index].receivedBytes = size
        tasks[index].totalBytes = size
        tasks[index].errorMessage = nil
        let task = tasks[index]
        let record = CompletedRecord(
            id: task.id,
            title: task.title,
            quality: task.qualityLabel,
            format: task.format,
            filename: finalURL.lastPathComponent,
            localPath: finalURL.path,
            createdAt: Date(),
            savedToPhotos: false
        )
        records.insert(record, at: 0)
        if records.count > 200 { records = Array(records.prefix(200)) }
        persistRecords()

        if task.canSaveToPhotos {
            if autoSavePhotos {
                saveToPhotos(id: task.id)
            } else {
                tasks[index].photoState = .idle
            }
        }
    }

    private func markFailed(_ active: ActiveDownload, message: String) {
        // 可能是被新任务替换前/移除后的迟到回调
        if activeMap[active.id] !== active {
            return
        }
        activeMap.removeValue(forKey: active.id)
        cleanupTemp(id: active.id)
        guard let index = tasks.firstIndex(where: { $0.id == active.id }) else { return }
        tasks[index].state = .failed
        tasks[index].speed = 0
        tasks[index].estimatedRemainingSeconds = nil
        tasks[index].stageText = "下载失败"
        tasks[index].errorMessage = message
    }

    private func markCancelled(_ active: ActiveDownload) {
        if activeMap[active.id] !== active {
            return
        }
        activeMap.removeValue(forKey: active.id)
        cleanupTemp(id: active.id)
        guard let index = tasks.firstIndex(where: { $0.id == active.id }) else { return }
        tasks[index].state = .cancelled
        tasks[index].speed = 0
        tasks[index].estimatedRemainingSeconds = nil
        tasks[index].stageText = "已取消"
    }

    private func handleProgress(downloadTask: URLSessionDownloadTask, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = sessionMap[downloadTask.taskIdentifier], let active = activeMap[id] else { return }
        active.partWritten = totalBytesWritten
        if totalBytesExpectedToWrite > 0 {
            active.partExpected = totalBytesExpectedToWrite
            // 优先用服务器返回的真实 Content-Length 修正预计总量（yt-dlp 的 filesize 常是按码率估算的）
            if active.stage == .audio {
                active.totalExpected = active.completedBytes + totalBytesExpectedToWrite
            } else if active.totalExpected == 0 || active.format.approx {
                let audioExpected = active.format.isMerge ? (active.format.audioFilesize ?? 0) : 0
                if !active.format.isMerge || audioExpected > 0 {
                    active.totalExpected = active.completedBytes + totalBytesExpectedToWrite + audioExpected
                }
            }
        }
        guard let index = tasks.firstIndex(where: { $0.id == active.id }) else { return }
        let base = active.completedBytes
        let written = active.partWritten
        let partExpected = active.partExpected
        if active.totalExpected > 0 {
            let total = active.totalExpected
            let received = base + written
            tasks[index].totalBytes = total
            tasks[index].receivedBytes = received
            tasks[index].progress = min(max(Double(min(received, total)) / Double(total), 0), 0.995)
        } else {
            let partFraction: Double = partExpected > 0 ? min(max(Double(written) / Double(partExpected), 0), 1) : 0
            let progress: Double
            if active.format.isMerge {
                progress = active.stage == .audio ? 0.5 + 0.5 * partFraction : 0.5 * partFraction
            } else {
                progress = partFraction
            }
            tasks[index].progress = min(max(progress, 0), 0.995)
            tasks[index].receivedBytes = base + written
            tasks[index].totalBytes = partExpected > 0 ? base + partExpected : 0
        }

        updateSpeedAndETA(active, index: index, written: written, now: Date().timeIntervalSince1970)
    }

    /// 更新平滑速度与预计剩余时间。
    /// - 速度：取最近 8 秒的滑动平均（每 0.5 秒采样一次，约每秒发布一次），避免单次回调抖动；
    /// - ETA：用滑动平均速度估算后再做自适应平滑，变化小的时候慢速跟随、突变时加快跟随；
    /// - 开头数据不足 1 秒时不显示 ETA，避免一开始出现离谱的数字。
    private func updateSpeedAndETA(_ active: ActiveDownload, index: Int, written: Int64, now: TimeInterval) {
        if active.partStartTime == 0 {
            active.partStartTime = now
            active.speedSamples = [(time: now, bytes: 0)]
            return
        }
        if let last = active.speedSamples.last, now - last.time < 0.5 { return }
        active.speedSamples.append((time: now, bytes: written))
        // 只保留最近 8 秒的样本（至少保留 2 个）
        while active.speedSamples.count > 2,
              let first = active.speedSamples.first,
              now - first.time > 8 {
            active.speedSamples.removeFirst()
        }
        // 约每秒刷新一次速度 / ETA；进度条仍随每次回调实时前进
        if active.lastPublishTime > 0, now - active.lastPublishTime < 1.0 { return }

        let elapsed = now - active.partStartTime
        let speed: Double
        if let first = active.speedSamples.first, let last = active.speedSamples.last,
           last.time - first.time >= 1.5 {
            speed = max(Double(last.bytes - first.bytes) / (last.time - first.time), 0)
        } else if elapsed >= 1.0 {
            // 开头样本还不够时先用本次分段的总平均速度
            speed = max(Double(written) / elapsed, 0)
        } else {
            return
        }

        active.lastPublishTime = now
        active.smoothedSpeed = active.smoothedSpeed > 0 ? active.smoothedSpeed * 0.3 + speed * 0.7 : speed
        tasks[index].speed = active.smoothedSpeed

        let total = active.totalExpected
        if total > 0, active.smoothedSpeed > 0 {
            let remaining = max(Double(total - (active.completedBytes + written)), 0)
            let rawETA = remaining / active.smoothedSpeed
            if let previous = active.smoothedETA {
                let relativeChange = abs(rawETA - previous) / max(previous, 1)
                let alpha: Double = relativeChange > 0.35 ? 0.45 : 0.15
                active.smoothedETA = previous + (rawETA - previous) * alpha
            } else {
                active.smoothedETA = rawETA
            }
            tasks[index].estimatedRemainingSeconds = active.smoothedETA
        } else {
            active.smoothedETA = nil
            tasks[index].estimatedRemainingSeconds = nil
        }
    }

    // MARK: 内部类型

    private enum PartStage {
        case primary
        case audio
    }

    private final class ActiveDownload {
        let id: UUID
        let format: MediaFormat
        var stage: PartStage = .primary
        var currentTask: URLSessionDownloadTask?
        var videoFile: URL? = nil
        var partWritten: Int64 = 0
        var partExpected: Int64 = 0
        var completedBytes: Int64 = 0
        var totalExpected: Int64 = 0
        var partStartTime: TimeInterval = 0
        var speedSamples: [(time: TimeInterval, bytes: Int64)] = []
        var smoothedSpeed: Double = 0
        var smoothedETA: Double?
        var lastPublishTime: TimeInterval = 0
        var cancelled = false

        init(id: UUID, format: MediaFormat) {
            self.id = id
            self.format = format
            self.totalExpected = format.filesize ?? 0
        }

        /// 每次开始新的分段（画面 / 声音）时重置速度与 ETA 统计
        func resetSpeedTracking() {
            partStartTime = 0
            speedSamples.removeAll(keepingCapacity: true)
            smoothedSpeed = 0
            smoothedETA = nil
            lastPublishTime = 0
        }
    }

    private enum Keys {
        static let autoSavePhotos = "ld.autoSavePhotos"
    }
}

// MARK: - URLSessionDownloadDelegate

extension DownloadManager: URLSessionDownloadDelegate {

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        handleProgress(downloadTask: downloadTask, totalBytesWritten: totalBytesWritten, totalBytesExpectedToWrite: totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = sessionMap.removeValue(forKey: downloadTask.taskIdentifier), let active = activeMap[id] else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            markFailed(active, message: "下载失败：服务器返回 HTTP \(http.statusCode)")
            return
        }
        let fm = FileManager.default
        let dir = Self.tempRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        let ext = Self.partExtension(active)
        let name = (active.stage == .audio ? "audio" : (active.format.isMerge ? "video" : "media")) + "." + ext
        let dest = dir.appendingPathComponent(name)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: location, to: dest)
        } catch {
            markFailed(active, message: "保存临时文件失败：\(error.localizedDescription)")
            return
        }

        let actual = Self.fileSize(dest)
        active.completedBytes += max(active.partWritten, actual)
        active.partWritten = 0
        active.partExpected = 0
        active.resetSpeedTracking()
        if let index = tasks.firstIndex(where: { $0.id == active.id }) {
            tasks[index].speed = 0
            tasks[index].estimatedRemainingSeconds = nil
            tasks[index].receivedBytes = active.completedBytes
        }

        if active.stage == .primary {
            if active.format.isMerge, let audioURL = active.format.audioUrl, !audioURL.isEmpty {
                active.videoFile = dest
                if let index = tasks.firstIndex(where: { $0.id == active.id }) {
                    tasks[index].stageText = "画面已就绪，正在连接声音…"
                }
                startPart(active, urlString: audioURL, headers: active.format.audioHeaders, stage: .audio)
            } else {
                finishDirect(active, tempURL: dest)
            }
        } else {
            guard let videoURL = active.videoFile else {
                markFailed(active, message: "缺少画面文件，无法合并")
                return
            }
            startMerge(active, videoURL: videoURL, audioURL: dest)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = sessionMap[task.taskIdentifier] else { return }
        sessionMap.removeValue(forKey: task.taskIdentifier)
        guard let active = activeMap[id] else { return }
        guard let error else { return }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
            markCancelled(active)
        } else if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCannotWriteToFile {
            markFailed(active, message: "写入临时文件失败（可能存储空间不足）")
        } else if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorTimedOut {
            markFailed(active, message: "下载超时，请检查网络后重试")
        } else {
            markFailed(active, message: "下载出错：\(error.localizedDescription)")
        }
    }
}

// MARK: - 下载记录持久化

private struct RecordStore {
    private var fileURL: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("LinkDL", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("records.json")
    }

    func load() -> [CompletedRecord] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CompletedRecord].self, from: data)) ?? []
    }

    func save(_ records: [CompletedRecord]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
