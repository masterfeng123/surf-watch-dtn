import Foundation
import Security

/// 岸上 AI Agent：有 API 金鑰就用 Claude（附網路搜尋查即時浪況），沒有就用離線示範模式。
enum Agent {
    static var hasKey: Bool { !(Keychain.read(Keychain.apiKey) ?? "").isEmpty }
    static func answer(_ question: String, spot: String) async -> String {
        guard let key = Keychain.read(Keychain.apiKey), !key.isEmpty else {
            return LocalAgent.answer(question)
        }
        do {
            return try await ClaudeClient(apiKey: key).ask(question, spot: spot)
        } catch {
            return LocalAgent.answer(question) + "（AI 連線失敗）"
        }
    }
}

enum ClaudeError: Error { case badResponse, http(Int, String), tooManyTurns }

/// Swift 沒有官方 SDK，直接呼叫 Messages API（raw HTTP）。
struct ClaudeClient {
    let apiKey: String
    static let model = "claude-opus-5-6"

    static let system = """
    你是衝浪者 Apple Watch 上的語音助理。使用者正在海上衝浪，你的回覆會被壓縮成文字傳回手錶，在他坐在板上等浪時用語音念出來。
    規則：
    - 繁體中文，口語，最多 80 字，絕對不超過 120 字。
    - 順序固定：先講結論，再給關鍵數字（時間、浪高、週期、風速風向、潮汐），最後一句建議。
    - 不寒暄、不用 Markdown、不列點、不附網址、不說「根據搜尋結果」。
    - 需要即時浪況、潮汐、天氣時才用網路搜尋，找不到就直說不確定。
    - 如果是「幫我記」「跟某人說」這類指令，簡短確認即可。
    - 安全優先：發現雷雨、離岸流、大浪警報要放在第一句。
    """

    func ask(_ question: String, spot: String) async throws -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_TW")
        df.dateFormat = "yyyy-MM-dd EEEE HH:mm"
        var messages: [[String: Any]] = [[
            "role": "user",
            "content": "現在時間：\(df.string(from: Date()))（台灣）\n浪點：\(spot)\n衝浪者說：\(question)",
        ]]

        for _ in 0..<4 {
            let body: [String: Any] = [
                "model": Self.model,
                "max_tokens": 4000,
                "output_config": ["effort": "low"],
                "fallbacks": "default",
                "system": Self.system,
                "tools": [["type": "web_search_20260318", "name": "web_search", "max_uses": 3]],
                "messages": messages,
            ]
            var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            req.httpMethod = "POST"
            req.timeoutInterval = 120
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw ClaudeError.badResponse }
            guard http.statusCode == 200 else {
                throw ClaudeError.http(http.statusCode, String(decoding: data, as: UTF8.self))
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ClaudeError.badResponse
            }
            let stop = json["stop_reason"] as? String
            let content = json["content"] as? [[String: Any]] ?? []

            if stop == "pause_turn" {           // 伺服器端搜尋還沒做完：原樣接回去繼續
                messages.append(["role": "assistant", "content": content])
                continue
            }
            if stop == "refusal" { return "這個問題我沒辦法回答，換個問法試試。" }

            return content
                .filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }
                .joined()
        }
        throw ClaudeError.tooManyTurns
    }
}

/// 沒有金鑰時的示範回覆
enum LocalAgent {
    static func answer(_ q: String) -> String {
        if q.hasPrefix("幫我記") || q.contains("記錄") || q.contains("記一下") {
            var notes = UserDefaults.standard.stringArray(forKey: "notes") ?? []
            notes.append(q)
            UserDefaults.standard.set(notes, forKey: "notes")
            let df = DateFormatter(); df.dateFormat = "HH:mm"
            return "已記錄 \(df.string(from: Date()))：\(q.replacingOccurrences(of: "幫我記", with: ""))"
        }
        return "離線模式：收到「\(q)」。在 iPhone 設定 API 金鑰後，就能查即時浪況和潮汐。"
    }
}

/// 回覆壓縮：去掉 Markdown、網址、換行，限 120 字、2 KB
enum Compressor {
    static func pack(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[*#>`_\[\]]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s*\n+\s*"#, with: "，", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count > 120 { t = String(t.prefix(119)) + "…" }
        while t.utf8.count > 2048 { t.removeLast() }
        return t.isEmpty ? "（沒有回覆）" : t
    }
}

enum Keychain {
    static let apiKey = "anthropic_api_key"

    static func save(_ value: String, for account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
}
