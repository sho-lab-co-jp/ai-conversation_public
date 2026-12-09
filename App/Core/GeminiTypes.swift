import Foundation

// Gemini API（generateContent / streamGenerateContent）の要求と応答の形。

struct GeminiPart: Codable, Equatable, Sendable {
    var text: String?
    var thought: Bool?
    var thoughtSignature: String?

    init(text: String? = nil, thought: Bool? = nil, thoughtSignature: String? = nil) {
        self.text = text
        self.thought = thought
        self.thoughtSignature = thoughtSignature
    }
}

struct GeminiContent: Codable, Equatable, Sendable {
    var role: String?
    var parts: [GeminiPart]

    static func user(_ text: String) -> GeminiContent {
        GeminiContent(role: "user", parts: [GeminiPart(text: text)])
    }

    static func model(_ text: String, signature: String? = nil) -> GeminiContent {
        GeminiContent(role: "model", parts: [GeminiPart(text: text, thoughtSignature: signature)])
    }
}

struct GeminiGenerationConfig: Encodable, Equatable, Sendable {
    struct ThinkingConfig: Encodable, Equatable, Sendable {
        var thinkingLevel: String
    }
    var temperature: Double?
    var maxOutputTokens: Int?
    var thinkingConfig: ThinkingConfig?

    /// 会話向け：短く、すぐ返す。
    static let conversation = GeminiGenerationConfig(
        temperature: 0.8, maxOutputTokens: 400, thinkingConfig: .init(thinkingLevel: "minimal"))
}

struct GeminiRequest: Encodable, Sendable {
    var systemInstruction: GeminiContent?
    var contents: [GeminiContent]
    var generationConfig: GeminiGenerationConfig
}

struct GeminiAPIError: Decodable, Error, Equatable, Sendable {
    var code: Int?
    var message: String?
    var status: String?

    /// エラー応答の本文から説明を取り出す。`{"error":{...}}` と `[{"error":{...}}]` の両方に対応。
    static func message(from data: Data) -> String {
        struct Wrapper: Decodable { var error: GeminiAPIError }
        let decoder = JSONDecoder()
        if let wrapper = try? decoder.decode(Wrapper.self, from: data), let message = wrapper.error.message {
            return message
        }
        if let list = try? decoder.decode([Wrapper].self, from: data), let message = list.first?.error.message {
            return message
        }
        return String(data: data.prefix(500), encoding: .utf8) ?? "不明なエラー"
    }
}

struct GeminiStreamChunk: Decodable, Sendable {
    struct Candidate: Decodable, Sendable {
        var content: GeminiContent?
        var finishReason: String?
    }
    struct PromptFeedback: Decodable, Sendable {
        var blockReason: String?
    }
    var candidates: [Candidate]?
    var promptFeedback: PromptFeedback?
    var error: GeminiAPIError?
    var usageMetadata: GeminiUsageMetadata?

    /// 思考の要約を除いた、読み上げる本文。
    var visibleText: String {
        (candidates?.first?.content?.parts ?? [])
            .filter { $0.thought != true }
            .compactMap(\.text)
            .joined()
    }

    var thoughtSignature: String? {
        candidates?.first?.content?.parts.compactMap(\.thoughtSignature).last
    }

    var finishReason: String? { candidates?.first?.finishReason }

    var usage: GeminiUsage? {
        guard let usage = usageMetadata?.usage(), usage.hasTokens else { return nil }
        return usage
    }
}

enum GeminiSSE {
    /// SSE の 1 行から JSON 部分を取り出す。`data:` 以外の行は nil。
    static func payload(of line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty, payload != "[DONE]" else { return nil }
        return payload
    }

    static func decode(line: String) throws -> GeminiStreamChunk? {
        guard let payload = payload(of: line) else { return nil }
        return try JSONDecoder().decode(GeminiStreamChunk.self, from: Data(payload.utf8))
    }
}

/// 会話の履歴。長くなりすぎたら古い順に捨てる（必ず user から始まるように保つ）。
struct ConversationMemory: Sendable {
    var maxContents = 40
    private(set) var contents: [GeminiContent] = []

    init(maxContents: Int = 40, contents: [GeminiContent] = []) {
        self.maxContents = maxContents
        self.contents = contents
        trim()
    }

    mutating func appendUser(_ text: String) {
        contents.append(.user(text))
        trim()
    }

    mutating func appendModel(_ text: String, signature: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            // 返答が空なら、対になる user 発話も残さない（次の要求で user が連続しないように）
            if contents.last?.role == "user" { contents.removeLast() }
            return
        }
        contents.append(.model(trimmed, signature: signature))
        trim()
    }

    mutating func reset() { contents.removeAll() }

    private mutating func trim() {
        while contents.count > maxContents {
            contents.removeFirst()
        }
        while let first = contents.first, first.role != "user" {
            contents.removeFirst()
        }
    }
}
