import SwiftUI
import Foundation
import Darwin

/// `ld_ios.selftest()` 的返回：离线分类自检结果。
struct ClassifierSelfTest: Decodable {
    struct Item: Decodable {
        let short: String
        let transport: String
        let photosOk: Bool?
    }

    struct Scenario: Decodable {
        let count: Int
        let notice: String?
        let needsMerge: Bool?
        let items: [Item]?
    }

    struct Douyin: Decodable {
        let ok: Bool?
        let count: Int?
    }

    struct DouyinPhotos: Decodable {
        let ok: Bool?
        let kind: String?
        let count: Int?
        let hasMusic: Bool?
    }

    struct Cookies: Decodable {
        let ok: Bool?
        let detail: String?
    }

    struct Extract: Decodable {
        let bvOk: Bool?
        let avOk: Bool?
    }

    struct Sizes: Decodable {
        let ok: Bool?
    }

    let ok: Bool?
    let bridge: String?
    let failed: [String]?
    let twitter: Scenario?
    let split: Scenario?
    let douyin: Douyin?
    let douyinPhotos: DouyinPhotos?
    let extract: Extract?
    let sizes: Sizes?
    let cookies: Cookies?
    let error: String?
    let detail: String?
    let traceback: String?
}

/// 模拟器自检入口：`--selftest` 启动时只显示自检页，把结果打印到 stdout 并退出。
/// CI 用 `xcrun simctl launch --console booted com.videodl.ios --selftest` 捕获输出。
enum SelfTest {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("--selftest")
    }

    static var targetURL: String? {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--url"), index + 1 < args.count {
            return args[index + 1]
        }
        if let inline = args.first(where: { $0.hasPrefix("--url=") }) {
            return String(inline.dropFirst("--url=".count))
        }
        return nil
    }

    static func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

struct SelfTestView: View {
    @State private var lines: [String] = []
    @State private var started = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("解析内核自检")
                    .font(.headline)
                    .padding(.bottom, 4)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .background(Color.groupedBackground.ignoresSafeArea())
        .task {
            if !started {
                started = true
                await run()
            }
        }
    }

    @MainActor
    private func emit(_ line: String) {
        lines.append(line)
        print(line)
        fflush(stdout)
    }

    @MainActor
    private func run() async {
        emit("LD_SELFTEST_BEGIN")

        var pingOK = false
        do {
            let ping = try await SelfTest.offMain { try PythonBridge.shared.ping() }
            let ok = (ping.ok ?? false) && ping.ytDlp != nil
            pingOK = ok
            emit("LD_SELFTEST_PING ok=\(ok) python=\(ping.python ?? "nil") yt_dlp=\(ping.ytDlp ?? "nil") openssl=\(ping.openssl ?? "nil") extractors=\(ping.extractors ?? 0) certifi=\(ping.certifi ?? "nil") certifi_error=\(ping.certifiError ?? "none") yt_dlp_error=\(ping.ytDlpError ?? "none")")
            if let traceback = ping.traceback, !traceback.isEmpty {
                emit("LD_SELFTEST_TRACEBACK " + flatten(traceback))
            }
        } catch {
            emit("LD_SELFTEST_PING_ERROR \(flatten(error.localizedDescription))")
        }

        var classifyOK = false
        do {
            let classify = try await SelfTest.offMain { try PythonBridge.shared.selftest() }
            let ok = classify.ok ?? false
            classifyOK = ok
            let items = (classify.twitter?.items ?? []).map {
                "\($0.short)/\($0.transport)/photos=\($0.photosOk ?? false)"
            }.joined(separator: ",")
            emit("LD_SELFTEST_CLASSIFY ok=\(ok) bridge=\(classify.bridge ?? "nil") twitter_count=\(classify.twitter?.count ?? 0) twitter_needs_merge=\(classify.twitter?.needsMerge ?? false) twitter_items=[\(items)] douyin_ok=\(classify.douyin?.ok ?? false) douyin_count=\(classify.douyin?.count ?? 0) douyin_photos_ok=\(classify.douyinPhotos?.ok ?? false) douyin_photos_kind=\(classify.douyinPhotos?.kind ?? "nil") douyin_photos_count=\(classify.douyinPhotos?.count ?? 0) douyin_photos_music=\(classify.douyinPhotos?.hasMusic ?? false) extract_bv_ok=\(classify.extract?.bvOk ?? false) extract_av_ok=\(classify.extract?.avOk ?? false) sizes_ok=\(classify.sizes?.ok ?? false) py_cookies=\(classify.cookies?.ok ?? false) failed=\(flatten((classify.failed ?? []).joined(separator: ","))) error=\(classify.error ?? "none") detail=\(flatten(classify.detail ?? "none"))")
            if let traceback = classify.traceback, !traceback.isEmpty {
                emit("LD_SELFTEST_CLASSIFY_TRACEBACK " + flatten(traceback))
            }
        } catch {
            emit("LD_SELFTEST_CLASSIFY_ERROR \(flatten(error.localizedDescription))")
        }

        // Cookie 仓库离线自检：Netscape 解析 / 导出、按域名匹配 Cookie 头、持久化与清除
        let cookieTest = CookieVault.runSelfTest()
        let cookiesOK = cookieTest.ok
        emit("LD_SELFTEST_COOKIES ok=\(cookieTest.ok) count=\(cookieTest.count) failed=\(flatten(cookieTest.failed.joined(separator: ",")))")

        // 预计剩余时间格式化自检：按 5 秒 / 15 秒 / 1 分钟粒度取整
        let etaSamples: [(Double, String)] = [
            (5, "不到 10 秒"),
            (47, "45 秒"),
            (75, "1 分 15 秒"),
            (600, "10 分钟"),
            (3900, "1 小时 5 分"),
        ]
        let etaOK = etaSamples.allSatisfy { formatRemainingTime($0.0) == $0.1 }
        let etaRendered = etaSamples.map { "\(Int($0.0))→\(formatRemainingTime($0.0))" }.joined(separator: ",")
        emit("LD_SELFTEST_ETA ok=\(etaOK) rendered=[\(etaRendered)]")

        let url = SelfTest.targetURL ?? "https://www.bilibili.com/video/BV1GJ411x7h7"
        do {
            let result = try await SelfTest.offMain { try PythonBridge.shared.parse(url) }
            let formats = result.formats ?? []
            emit("LD_SELFTEST_PARSE ok=\(result.ok ?? false) kind=\(result.kind ?? "nil") platform=\(result.platform ?? "nil") formats=\(formats.count) photos=\(result.photos?.count ?? 0) music=\(result.music != nil) needs_merge=\(result.needsMerge ?? false) error=\(result.error ?? "none") notice=\(flatten(result.notice ?? "")) elapsed=\(String(format: "%.2f", result.elapsed ?? 0))")
            for format in formats.prefix(5) {
                emit("LD_SELFTEST_FORMAT index=\(format.index) short=\(format.short) transport=\(format.transport) ext=\(format.ext) filesize=\(format.filesize ?? 0) approx=\(format.approx) label=\(flatten(format.label))")
            }
        } catch {
            emit("LD_SELFTEST_PARSE_ERROR \(flatten(error.localizedDescription))")
        }

        let passed = pingOK && classifyOK && cookiesOK && etaOK
        emit("LD_SELFTEST_RESULT: \(passed ? "PASS" : "FAIL")")
        try? await Task.sleep(nanoseconds: 500_000_000)
        exit(passed ? 0 : 1)
    }

    private func flatten(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: " | ").replacingOccurrences(of: "\r", with: " ")
    }
}
