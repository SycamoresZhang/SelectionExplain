import Foundation

struct LLMConfig {
    var endpoint: URL?
    var apiKey: String
    var model: String
}

struct LLMError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 兼容 OpenAI Chat Completions 格式的单次、无状态请求（支持流式输出）。
enum LLMClient {
    static let systemPrompt = """
    你是一个随手的词典和概念解释助手。用户会给你一个词、一个术语、代码中的符号，或一小句话。请直接用简体中文解释它：
    1. 第一句用一句话说清它是什么；
    2. 再用一两句补充最关键的用途、特点或易错点；遇到编程或数学概念时，给一个最小示例；
    3. 全文不超过 120 字，不要寒暄、不要复述问题、不要反问，不要用标题、列表或加粗等 Markdown 格式。
    """

    /// 智谱免费 Flash 模型之间互为备选：某个模型繁忙/限流时自动换一个（并发限制按"模型 × 账户"分别计算）
    private static let zhipuFreeModels = ["glm-4.5-flash", "glm-4-flash", "glm-4.7-flash"]

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 10     // 10 秒没收到任何数据就认为超时，避免占着并发名额干等
        c.timeoutIntervalForResource = 60
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }()

    /// 可重试的错误（限流、短暂过载、超时、连接抖动）
    private struct RetryableError: Error {
        let message: String
    }

    // MARK: - Public API

    /// 流式请求；每个增量通过 onDelta 在主线程回调。
    /// 智谱免费模型会自动轮换备选 + 多轮重试，尽量不让用户看到失败。
    static func stream(text: String,
                       config: LLMConfig,
                       onDelta: @escaping @MainActor (String) -> Void) async throws {
        let models = candidateModels(for: config)
        let deadline = Date().addingTimeInterval(30)
        var lastMessage = ""

        for round in 0..<2 {
            for m in models {
                try Task.checkCancellation()
                if Date() > deadline { break }
                var c = config
                c.model = m
                do {
                    try await streamOnce(text: text, config: c, onDelta: onDelta)
                    return
                } catch let retry as RetryableError {
                    lastMessage = retry.message
                }
            }
            if round == 0 {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 1_200_000_000)
            }
        }
        if lastMessage.isEmpty { lastMessage = "模型繁忙，请稍后再试" }
        throw LLMError(lastMessage + "（已自动重试/切换到备选免费模型，仍失败，请稍等几秒再试）")
    }

    /// 设置页「测试连接」用：发一条极短的普通请求，免费模型同样会自动换备选。
    static func testConnection(config: LLMConfig) async -> Result<String, LLMError> {
        let models = candidateModels(for: config)
        let deadline = Date().addingTimeInterval(25)
        var lastError = LLMError("请求失败")

        for round in 0..<2 {
            for m in models {
                if Date() > deadline { break }
                var c = config
                c.model = m
                do {
                    let request = try makeRequest(
                        config: c,
                        messages: [["role": "user", "content": "只回复：ok"]],
                        stream: false,
                        maxTokens: 8
                    )
                    let (data, response) = try await session.data(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        lastError = LLMError("网络响应异常")
                        continue
                    }
                    if http.statusCode != 200 {
                        lastError = LLMError(errorMessage(from: data, status: http.statusCode))
                        continue
                    }
                    guard let content = try? parseNonStreamBody(data) else {
                        lastError = LLMError("接口返回了无法识别的内容")
                        continue
                    }
                    return .success("连接成功（\(m) 回复：\(content.prefix(12))）")
                } catch {
                    if let e = error as? LLMError {
                        lastError = e
                    } else {
                        lastError = LLMError(friendly(error))
                    }
                }
            }
            if round == 0 {
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
        return .failure(lastError)
    }

    // MARK: - Core

    private static func candidateModels(for config: LLMConfig) -> [String] {
        let primary = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if let host = config.endpoint?.host?.lowercased(), host.contains("bigmodel.cn"),
           zhipuFreeModels.contains(primary) {
            return [primary] + zhipuFreeModels.filter { $0 != primary }
        }
        return [primary]
    }

    private static func streamOnce(text: String,
                                   config: LLMConfig,
                                   onDelta: @escaping @MainActor (String) -> Void) async throws {
        do {
            let request = try makeRequest(
                config: config,
                messages: [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": "请解释：\(text)"]
                ],
                stream: true,
                maxTokens: 400
            )

            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw RetryableError(message: "网络响应异常")
            }

            if http.statusCode != 200 {
                var data = Data()
                for try await b in bytes {
                    data.append(b)
                    if data.count >= 8192 { break }
                }
                let message = errorMessage(from: data, status: http.statusCode)
                if [408, 429, 500, 502, 503, 504].contains(http.statusCode) {
                    throw RetryableError(message: message)
                }
                throw LLMError(message)
            }

            // 少数服务端/代理会忽略 stream 直接返回 JSON，这里也兼容。
            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if contentType.contains("application/json") {
                var data = Data()
                for try await b in bytes { data.append(b) }
                let content = try parseNonStreamBody(data)
                await onDelta(content)
                return
            }

            var gotAny = false
            for try await line in bytes.lines {
                try Task.checkCancellation()
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("data:") else { continue }
                let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let data = payload.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

                if let err = obj["error"] as? [String: Any], let m = err["message"] as? String {
                    throw LLMError("接口报错：\(m)")
                }
                if let choices = obj["choices"] as? [[String: Any]],
                   let delta = choices.first?["delta"] as? [String: Any],
                   let content = delta["content"] as? String,
                   !content.isEmpty {
                    gotAny = true
                    await onDelta(content)
                }
            }
            if !gotAny { throw RetryableError(message: "模型没有返回内容") }
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as LLMError {
            throw e
        } catch let e as RetryableError {
            throw e
        } catch {
            if Task.isCancelled { throw CancellationError() }
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain,
               [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost,
                NSURLErrorNotConnectedToInternet, NSURLErrorDNSLookupFailed, NSURLErrorCannotFindHost].contains(ns.code) {
                throw RetryableError(message: friendly(error))
            }
            throw LLMError(friendly(error))
        }
    }

    private static func makeRequest(config: LLMConfig,
                                    messages: [[String: String]],
                                    stream: Bool,
                                    maxTokens: Int) throws -> URLRequest {
        guard let url = config.endpoint else {
            throw LLMError("API 地址格式不正确，请到设置里检查")
        }
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw LLMError("还没有填写 API Key：点菜单栏图标 → 设置…")
        }
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw LLMError("还没有填写模型名称，请到设置里检查")
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("SelectionExplain/0.1", forHTTPHeaderField: "User-Agent")

        var body: [String: Any] = [
            "model": model,
            "stream": stream,
            "temperature": 0.2,
            "max_tokens": maxTokens,
            "messages": messages
        ]
        // 智谱（bigmodel.cn）和火山方舟（volces.com）的模型都可能默认开启"深度思考"，首字会慢；
        // 划词解释不需要思考过程，自动关掉
        if let host = url.host?.lowercased(), host.contains("bigmodel.cn") || host.contains("volces.com") {
            body["thinking"] = ["type": "disabled"]
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    private static func parseNonStreamBody(_ data: Data) throws -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError("接口返回了无法识别的内容")
        }
        if let err = obj["error"] as? [String: Any], let m = err["message"] as? String {
            throw LLMError("接口报错：\(m)")
        }
        if let err = obj["error"] as? String {
            throw LLMError("接口报错：\(err)")
        }
        if let choices = obj["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any],
           let content = message["content"] as? String,
           !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }
        throw LLMError("接口返回了无法识别的内容")
    }

    private static func errorMessage(from data: Data, status: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = obj["error"] as? [String: Any], let m = err["message"] as? String {
                return "接口报错（HTTP \(status)）：\(m)"
            }
            if let err = obj["error"] as? String, !err.isEmpty {
                return "接口报错（HTTP \(status)）：\(err)"
            }
            if let m = obj["message"] as? String, !m.isEmpty {
                return "接口报错（HTTP \(status)）：\(m)"
            }
        }
        if let s = String(data: data, encoding: .utf8),
           !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请求失败（HTTP \(status)）：\(s.prefix(140))"
        }
        return "请求失败（HTTP \(status)）"
    }

    private static func friendly(_ error: Error) -> String {
        if let e = error as? LLMError { return e.message }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return "网络未连接或连接中断"
            case NSURLErrorTimedOut:
                return "请求超时（模型繁忙或网络不稳）"
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
                return "连不上服务器，请检查 API 地址和网络"
            case NSURLErrorServerCertificateUntrusted, NSURLErrorSecureConnectionFailed:
                return "TLS 连接失败，请检查 API 地址"
            case NSURLErrorCancelled:
                return "已取消"
            default:
                break
            }
        }
        return ns.localizedDescription
    }
}
