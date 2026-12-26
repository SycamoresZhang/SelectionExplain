import Foundation

/// 应用配置，保存在 UserDefaults（~ 用户偏好），API Key 仅存在本机。
final class AppSettings {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    static let defaultBase = "https://api.deepseek.com"
    static let defaultModel = "deepseek-chat"

    var baseURL: String {
        get {
            let v = (d.string(forKey: "baseURL") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? Self.defaultBase : v
        }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "baseURL") }
    }

    var model: String {
        get {
            let v = (d.string(forKey: "model") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? Self.defaultModel : v
        }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "model") }
    }

    var apiKey: String {
        get { (d.string(forKey: "apiKey") ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "apiKey") }
    }

    var clipboardFallback: Bool {
        get {
            if d.object(forKey: "clipboardFallback") == nil { return true }
            return d.bool(forKey: "clipboardFallback")
        }
        set { d.set(newValue, forKey: "clipboardFallback") }
    }

    func config() -> LLMConfig {
        LLMConfig(endpoint: Self.endpoint(from: baseURL), apiKey: apiKey, model: model)
    }

    /// 把用户填的地址规范成 .../chat/completions
    static func endpoint(from base: String) -> URL? {
        var s = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty,
              let comps = URLComponents(string: s),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host, !host.isEmpty else { return nil }
        while s.hasSuffix("/") { s.removeLast() }
        if s.lowercased().hasSuffix("/chat/completions") { return URL(string: s) }
        return URL(string: s + "/chat/completions")
    }
}
