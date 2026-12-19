import Foundation
import Combine

/// 一条保存下来的 Cookie（字段与 Netscape cookies.txt 对应）。
struct StoredCookie: Codable, Hashable {
    var domain: String      // 小写；以 "." 开头表示包含子域名
    var path: String
    var secure: Bool
    var expires: Double     // Unix 时间戳；0 表示会话 Cookie
    var name: String
    var value: String
    var httpOnly: Bool

    var isExpired: Bool {
        expires > 0 && expires < Date().timeIntervalSince1970
    }

    var cookieDomain: String {
        domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
    }
}

extension StoredCookie {
    /// 把 WKWebView 里的 HTTPCookie 转成仓库格式。
    init?(cookie: HTTPCookie) {
        let rawDomain = cookie.domain.lowercased()
        guard !rawDomain.isEmpty, !cookie.name.isEmpty else { return nil }
        let expires = cookie.expiresDate?.timeIntervalSince1970 ?? 0
        if expires > 0 && expires < Date().timeIntervalSince1970 { return nil }
        self.init(
            domain: rawDomain,
            path: cookie.path.isEmpty ? "/" : cookie.path,
            secure: cookie.isSecure,
            expires: expires,
            name: cookie.name,
            value: cookie.value,
            httpOnly: cookie.isHTTPOnly
        )
    }
}

/// 登录状态（Cookie）仓库：导入 / 导出 Netscape cookies.txt、保存到本机，
/// 解析前写临时文件给 yt-dlp，下载媒体时按域名匹配 Cookie 请求头。
final class CookieVault: ObservableObject {
    static let shared = CookieVault()

    struct MergeResult {
        let parsed: Int
        let total: Int
    }

    struct SiteCount: Identifiable, Hashable {
        let domain: String
        let count: Int
        var id: String { domain }
    }

    struct SelfTestResult {
        let ok: Bool
        let count: Int
        let failed: [String]
    }

    private let lock = NSLock()
    private var items: [StoredCookie] = []
    private let directory: URL
    private var storeURL: URL { directory.appendingPathComponent("cookies.json") }

    private static let trackerSuffixes: [String] = [
        "doubleclick.net", "google-analytics.com", "googletagmanager.com",
        "googlesyndication.com", "googleadservices.com", "scorecardresearch.com",
    ]

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = base.appendingPathComponent("LinkDL", isDirectory: true)
        }
        loadFromDisk()
    }

    // MARK: 读取

    var cookies: [StoredCookie] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    var count: Int { cookies.count }

    var siteSummary: [SiteCount] {
        var counts: [String: Int] = [:]
        for c in cookies {
            counts[Self.baseDomain(c.domain), default: 0] += 1
        }
        return counts.map { SiteCount(domain: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.domain < $1.domain }
    }

    // MARK: 修改

    @discardableResult
    func merge(_ newCookies: [StoredCookie]) -> MergeResult {
        let now = Date().timeIntervalSince1970
        let clean = newCookies.filter {
            !$0.name.isEmpty && !$0.cookieDomain.isEmpty && ($0.expires <= 0 || $0.expires > now)
        }
        lock.lock()
        var map: [String: StoredCookie] = [:]
        for c in items where c.expires <= 0 || c.expires > now {
            map[Self.key(c)] = c
        }
        for c in clean {
            map[Self.key(c)] = c
        }
        items = map.values.sorted { ($0.domain, $0.path, $0.name) < ($1.domain, $1.path, $1.name) }
        let snapshot = items
        lock.unlock()
        save(snapshot)
        notifyChanged()
        return MergeResult(parsed: clean.count, total: snapshot.count)
    }

    func importNetscape(_ text: String) -> MergeResult {
        merge(Self.parseNetscape(text))
    }

    func clear() {
        lock.lock()
        items = []
        lock.unlock()
        save([])
        notifyChanged()
    }

    // MARK: 给解析 / 下载用

    func netscapeText() -> String {
        let list = cookies
        guard !list.isEmpty else { return "" }
        var lines = ["# Netscape HTTP Cookie File", "# 由 链接解析下载器 生成，供 yt-dlp 使用"]
        for c in list {
            let domain = c.domain
            let include = domain.hasPrefix(".") ? "TRUE" : "FALSE"
            let secure = c.secure ? "TRUE" : "FALSE"
            let expires = c.expires > 0 ? String(Int(c.expires.rounded())) : "0"
            let domainField = c.httpOnly ? "#HttpOnly_" + domain : domain
            let path = Self.clean(c.path.isEmpty ? "/" : c.path)
            let name = Self.clean(c.name)
            let value = Self.clean(c.value)
            lines.append([domainField, include, path, secure, expires, name, value].joined(separator: "\t"))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 把当前 Cookie 写成临时 cookies.txt，返回路径；没有 Cookie 时返回空字符串。
    func writeNetscapeFileForBridge() -> String {
        let text = netscapeText()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("linkdl_cookies.txt")
        if text.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return ""
        }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url.path
        } catch {
            return ""
        }
    }

    /// 按域名 / 路径 / 安全协议匹配出 Cookie 请求头（给 URLSession 下载用）。
    func cookieHeader(for url: URL) -> String {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return "" }
        let scheme = url.scheme?.lowercased() ?? "http"
        let requestPath = url.path.isEmpty ? "/" : url.path
        let now = Date().timeIntervalSince1970
        let matched = cookies.filter { c in
            guard c.expires <= 0 || c.expires > now else { return false }
            guard !c.secure || scheme == "https" else { return false }
            return Self.domainMatches(host: host, cookieDomain: c.domain)
                && Self.pathMatches(requestPath: requestPath, cookiePath: c.path)
        }
        guard !matched.isEmpty else { return "" }
        // 同一名字按路径更长的优先（RFC 6265）
        let ordered = matched.sorted { $0.path.count > $1.path.count }
        var values: [String: String] = [:]
        var order: [String] = []
        for c in ordered where values[c.name] == nil {
            values[c.name] = c.value
            order.append(c.name)
        }
        var header = ""
        for name in order {
            guard let value = values[name] else { continue }
            let pair = "\(name)=\(value)"
            if header.count + pair.count + 2 > 6000 { break }
            header += header.isEmpty ? pair : "; " + pair
        }
        return header
    }

    // MARK: 解析 / 导出工具

    static func parseNetscape(_ text: String) -> [StoredCookie] {
        var result: [StoredCookie] = []
        let now = Date().timeIntervalSince1970
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            var httpOnly = false
            if line.hasPrefix("#HttpOnly_") {
                httpOnly = true
                line = String(line.dropFirst("#HttpOnly_".count))
            } else if line.hasPrefix("#") {
                continue
            }
            let parts = line.components(separatedBy: "\t")
            guard parts.count >= 7 else { continue }
            var domain = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            guard !domain.isEmpty else { continue }
            let includeSubdomains = parts[1].trimmingCharacters(in: .whitespaces).uppercased() == "TRUE"
            if includeSubdomains && !domain.hasPrefix(".") {
                domain = "." + domain
            }
            var path = parts[2].trimmingCharacters(in: .whitespaces)
            if path.isEmpty { path = "/" }
            let secure = parts[3].trimmingCharacters(in: .whitespaces).uppercased() == "TRUE"
            let expires = Double(parts[4].trimmingCharacters(in: .whitespaces)) ?? 0
            let name = parts[5].trimmingCharacters(in: .whitespaces)
            let value = parts[6...].joined(separator: "\t")
            guard !name.isEmpty else { continue }
            if expires > 0 && expires < now { continue }
            result.append(StoredCookie(domain: domain, path: path, secure: secure, expires: expires,
                                       name: name, value: value, httpOnly: httpOnly))
        }
        return result
    }

    /// 过滤常见的第三方广告 / 统计 Cookie，避免网页里顺带加载的追踪 Cookie 被塞进 cookies.txt。
    static func isThirdPartyTracker(_ domain: String) -> Bool {
        let d = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        return trackerSuffixes.contains { d == $0 || d.hasSuffix("." + $0) }
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func key(_ c: StoredCookie) -> String {
        "\(c.domain)\t\(c.path)\t\(c.name)"
    }

    private static func domainMatches(host: String, cookieDomain: String) -> Bool {
        let d = cookieDomain.hasPrefix(".") ? String(cookieDomain.dropFirst()) : cookieDomain
        guard !d.isEmpty else { return false }
        return host == d || host.hasSuffix("." + d)
    }

    private static func pathMatches(requestPath: String, cookiePath: String) -> Bool {
        let cp = cookiePath.isEmpty ? "/" : cookiePath
        if cp == "/" { return true }
        if requestPath == cp { return true }
        if requestPath.hasPrefix(cp) {
            return cp.hasSuffix("/") || requestPath.dropFirst(cp.count).hasPrefix("/")
        }
        return false
    }

    private static func baseDomain(_ domain: String) -> String {
        let d = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        let parts = d.split(separator: ".").map(String.init)
        if parts.count >= 2 { return parts.suffix(2).joined(separator: ".") }
        return d
    }

    // MARK: 持久化

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([StoredCookie].self, from: data) else { return }
        let now = Date().timeIntervalSince1970
        lock.lock()
        items = decoded.filter { !$0.name.isEmpty && ($0.expires <= 0 || $0.expires > now) }
        lock.unlock()
    }

    private func save(_ snapshot: [StoredCookie]) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: storeURL, options: .atomic)
        } catch {
            // 写盘失败不阻断使用，内存里仍然有效
        }
    }

    private func notifyChanged() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
}

// MARK: - 离线自检

extension CookieVault {
    /// 不联网、不碰 App 真实数据：在临时目录里验证解析、导出、域名匹配、持久化与清除。
    static func runSelfTest() -> SelfTestResult {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ld-cookie-selftest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }

        let vault = CookieVault(directory: dir)
        let sample = [
            "# Netscape HTTP Cookie File",
            ".youtube.com\tTRUE\t/\tTRUE\t4102444800\tLOGIN_INFO\tabc123",
            "#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t0\tSAPISID\tsapisid_value",
            ".youtube.com\tTRUE\t/\tTRUE\t1\tEXPIRED_COOKIE\told",
            "v.douyin.com\tFALSE\t/\tFALSE\t0\ts_v_web_id\tverify_xxx",
            ".bilibili.com\tTRUE\t/\tFALSE\t0\tSESSDATA\tabc%2Cdef",
        ].joined(separator: "\n")
        let first = vault.importNetscape(sample)

        var failed: [String] = []
        if first.parsed != 4 || first.total != 4 { failed.append("import_count") }

        let ytHeader = URL(string: "https://www.youtube.com/watch?v=abc").map { vault.cookieHeader(for: $0) } ?? ""
        if !ytHeader.contains("SAPISID=sapisid_value") { failed.append("header_httpOnly") }
        if !ytHeader.contains("LOGIN_INFO=abc123") { failed.append("header_domain") }
        if ytHeader.contains("EXPIRED_COOKIE") { failed.append("header_expired") }

        let otherHeader = URL(string: "https://scontent.cdninstagram.com/x").map { vault.cookieHeader(for: $0) } ?? ""
        if !otherHeader.isEmpty { failed.append("header_no_cross_domain") }

        let dyHeader = URL(string: "https://v.douyin.com/abc/").map { vault.cookieHeader(for: $0) } ?? ""
        if !dyHeader.contains("s_v_web_id=verify_xxx") { failed.append("header_douyin") }
        let dyMain = URL(string: "https://www.douyin.com/video/1").map { vault.cookieHeader(for: $0) } ?? ""
        if dyMain.contains("s_v_web_id") { failed.append("header_host_only") }

        let text = vault.netscapeText()
        if !text.contains("#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t0\tSAPISID\tsapisid_value") {
            failed.append("export_httpOnly")
        }
        if !text.contains("v.douyin.com\tFALSE\t/\tFALSE\t0\ts_v_web_id\tverify_xxx") {
            failed.append("export_host")
        }

        let reloaded = CookieVault(directory: dir)
        if reloaded.count != 4 { failed.append("persist") }

        let roundtrip = CookieVault(directory: dir.appendingPathComponent("rt"))
        let second = roundtrip.importNetscape(text)
        if second.parsed != 4 || roundtrip.count != 4 { failed.append("roundtrip") }

        let bridgePath = vault.writeNetscapeFileForBridge()
        if bridgePath.isEmpty || !fm.fileExists(atPath: bridgePath) { failed.append("bridge_file") }
        if !bridgePath.isEmpty { try? fm.removeItem(atPath: bridgePath) }

        vault.clear()
        let afterClear = URL(string: "https://www.youtube.com/").map { vault.cookieHeader(for: $0) } ?? ""
        if vault.count != 0 || !afterClear.isEmpty { failed.append("clear") }

        return SelfTestResult(ok: failed.isEmpty, count: first.total, failed: failed)
    }
}
