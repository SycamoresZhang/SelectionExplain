import Foundation

/// 命令行自检：`SelectionExplain --selftest`，用来验证 API 配置与流式解析是否正常。
enum CLI {
    static func selftest() {
        let cfg = AppSettings.shared.config()
        print("endpoint: \(cfg.endpoint?.absoluteString ?? "nil")")
        print("model: \(cfg.model)")
        Task { @MainActor in
            do {
                var count = 0
                try await LLMClient.stream(text: "测试", config: cfg) { delta in
                    count += 1
                    print(delta, terminator: "")
                    fflush(stdout)
                }
                print("\n--- OK, chunks: \(count)")
                exit(0)
            } catch {
                print("\n--- FAILED: \(error.localizedDescription)")
                exit(1)
            }
        }
        RunLoop.main.run()
    }
}
