import Foundation

enum GeminiClientError: LocalizedError {
    case missingAPIKey
    case http(Int, String)
    case blocked(String)
    case api(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Gemini の APIキーがありません。設定画面で入力してください。"
        case .http(let code, let message): return "Gemini API エラー（\(code)）：\(message)"
        case .blocked(let reason): return "Gemini が返答を止めました（\(reason)）。"
        case .api(let message): return "Gemini API エラー：\(message)"
        }
    }
}

/// 頭：Gemini に会話の続きを考えてもらう。返答は少しずつ（ストリーミングで）届く。
struct GeminiClient: Sendable {
    static let defaultModel = "gemini-3.5-flash-lite"

    enum Event: Sendable, Equatable {
        /// ヘッジ要求のうち、何本目（0 始まり）の応答を使っているか
        case attempt(Int)
        case text(String)
        case signature(String)
        /// その応答で使ったトークン数。同じ応答では最後に届いたものが全体の数。
        case usage(GeminiUsage)
        case finished(String?)
    }

    var apiKey: String
    var model: String = GeminiClient.defaultModel
    var session: URLSession = .shared

    func makeRequest(system: String, contents: [GeminiContent],
                     config: GeminiGenerationConfig = .conversation) throws -> URLRequest {
        guard !apiKey.isEmpty else { throw GeminiClientError.missingAPIKey }
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        var components = URLComponents(string: "https://generativelanguage.googleapis.com")!
        components.path = "/v1beta/models/\(name.isEmpty ? Self.defaultModel : name):streamGenerateContent"
        components.queryItems = [URLQueryItem(name: "alt", value: "sse")]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        let body = GeminiRequest(
            systemInstruction: system.isEmpty ? nil : GeminiContent(role: nil, parts: [GeminiPart(text: system)]),
            contents: contents,
            generationConfig: config)
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// 接続を先に張っておく（トークンを使わないモデル情報の取得）。
    /// 最初の返答が TLS 接続を待たずに済み、APIキーの誤りも早めにわかる。
    func warmUp() async throws {
        guard !apiKey.isEmpty else { throw GeminiClientError.missingAPIKey }
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(name.isEmpty ? Self.defaultModel : name)")!)
        request.timeoutInterval = 10
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw GeminiClientError.http(http.statusCode, GeminiAPIError.message(from: data))
        }
    }

    /// 返事が始まるのが遅いとき、同じ要求をもう一度送り、先に返事が来た方を使う（ヘッジ要求）。
    ///
    /// Gemini 3.1 Flash-Lite の応答開始までの時間は大きくばらつく（2026/12 の実測で 0.8〜10 秒、まれに 30 秒超）。会話の間を空けないため、
    /// `hedgeDelays` 秒たっても最初の文字が来なければ次の要求を送る。先の要求が失敗したときは待たずに送る。
    /// 勝った要求以外は取り消す。
    func streamReplyHedged(system: String, contents: [GeminiContent],
                           config: GeminiGenerationConfig = .conversation,
                           hedgeDelays: [TimeInterval] = [1.8, 3.6, 5.4]) -> AsyncThrowingStream<Event, Error> {
        HedgedStream.race(
            delays: [0] + hedgeDelays,
            make: { _ in streamReply(system: system, contents: contents, config: config) },
            onWinner: { Event.attempt($0) },
            emptyError: GeminiClientError.api("空の応答でした"))
    }

    func streamReply(system: String, contents: [GeminiContent],
                     config: GeminiGenerationConfig = .conversation) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try makeRequest(system: system, contents: contents, config: config)
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw GeminiClientError.api("応答を読めませんでした")
                    }
                    guard http.statusCode == 200 else {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count > 64_000 { break }
                        }
                        throw GeminiClientError.http(http.statusCode, GeminiAPIError.message(from: data))
                    }
                    for try await line in bytes.lines {
                        guard let chunk = try GeminiSSE.decode(line: line) else { continue }
                        if let error = chunk.error {
                            throw GeminiClientError.api(error.message ?? "不明なエラー")
                        }
                        if let reason = chunk.promptFeedback?.blockReason {
                            throw GeminiClientError.blocked(reason)
                        }
                        let text = chunk.visibleText
                        if !text.isEmpty { continuation.yield(.text(text)) }
                        if let signature = chunk.thoughtSignature { continuation.yield(.signature(signature)) }
                        if var usage = chunk.usage {
                            let named = model.trimmingCharacters(in: .whitespacesAndNewlines)
                            usage.model = named.isEmpty ? Self.defaultModel : named
                            continuation.yield(.usage(usage))
                        }
                        if let reason = chunk.finishReason { continuation.yield(.finished(reason)) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

