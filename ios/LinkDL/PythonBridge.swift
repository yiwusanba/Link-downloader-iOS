import Foundation

enum PythonBridgeError: LocalizedError {
    case startFailed(String)
    case callFailed(String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .startFailed(let message):
            return "Python 运行时启动失败：\(message)"
        case .callFailed(let message):
            return "解析内核出错：\(message)"
        case .badResponse(let message):
            return "解析结果无法读取：\(message)"
        }
    }
}

/// Swift 与内嵌 Python（ld_ios.py）之间的桥。
/// 所有调用串行执行；C 层负责 GIL，Python 层负责把异常变成 JSON。
final class PythonBridge {
    static let shared = PythonBridge()

    private let queue = DispatchQueue(label: "com.videodl.ios.python", qos: .userInitiated)
    private var started = false

    private init() {}

    private func ensureStarted() throws {
        if started { return }
        guard let resourcePath = Bundle.main.resourcePath else {
            throw PythonBridgeError.startFailed("找不到 App 资源目录")
        }
        let code = resourcePath.withCString { ld_python_start($0) }
        if code != 0 {
            let message = String(cString: ld_python_last_error())
            throw PythonBridgeError.startFailed(message.isEmpty ? "错误码 \(code)" : message)
        }
        started = true
    }

    /// 调用 ld_ios 里的函数，返回 UTF-8 字符串。
    func call(_ function: String, _ argument: String = "") throws -> String {
        try queue.sync {
            try ensureStarted()
            let pointer: UnsafeMutablePointer<CChar>? = function.withCString { fn in
                argument.withCString { arg in
                    ld_python_call(fn, arg)
                }
            }
            guard let pointer else {
                let message = String(cString: ld_python_last_error())
                throw PythonBridgeError.callFailed(message.isEmpty ? "未知错误" : message)
            }
            defer { ld_python_free(pointer) }
            return String(cString: pointer)
        }
    }

    func decode<T: Decodable>(_ type: T.Type, _ function: String, _ argument: String = "") throws -> T {
        let json = try call(function, argument)
        do {
            return try JSONDecoder.snakeCase.decode(type, from: Data(json.utf8))
        } catch {
            throw PythonBridgeError.badResponse("\(error.localizedDescription) · \(json.prefix(160))")
        }
    }

    func parse(_ text: String) throws -> ParseResponse {
        // 每次解析前把已保存的登录 Cookie 写成临时 cookies.txt 交给 yt-dlp；没有 Cookie 时传空路径清除
        let cookiePath = CookieVault.shared.writeNetscapeFileForBridge()
        _ = try? call("set_cookies", cookiePath)
        return try decode(ParseResponse.self, "parse", text)
    }

    func ping() throws -> ParseResponse {
        try decode(ParseResponse.self, "ping", "")
    }

    /// 离线分类自检：不访问网络，验证格式整理逻辑（X/Twitter 直链、分轨合并等）。
    func selftest() throws -> ClassifierSelfTest {
        try decode(ClassifierSelfTest.self, "selftest", "")
    }
}
