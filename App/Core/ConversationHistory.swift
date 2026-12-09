import Foundation

/// 画面に残す 1 発言。Gemini へ渡す中身（`contents`）とは別に持つ。
struct HistoryMessage: Codable, Equatable, Identifiable, Sendable {
    enum Role: String, Codable, Sendable {
        case user, assistant, notice
    }

    var id: UUID
    var role: Role
    var text: String
}

/// 1 回の会話。一覧のタイトルは最初のユーザー発言から作る。
struct HistoryConversation: Equatable, Identifiable, Sendable {
    var id: UUID
    var updatedAt: Date
    var messages: [HistoryMessage]
    /// 続きから話すとき、Gemini に渡す直近のやり取り。
    var contents: [GeminiContent]
    /// この会話で Gemini が報告したトークン数の合計。終了後の概算に使う。
    var usage: GeminiUsage = .init()

    var title: String { Self.title(from: messages) }

    static func title(from messages: [HistoryMessage]) -> String {
        func line(_ role: HistoryMessage.Role) -> String? {
            let text = messages.first { $0.role == role }?.text
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text
        }
        // 相手がまだ話していない電話では、AI の最初の挨拶をタイトルにする。
        guard let text = line(.user) ?? line(.assistant) else { return "会話" }
        let limit = 28
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "…"
    }
}

extension HistoryConversation: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, updatedAt, messages, contents, usage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        messages = try container.decode([HistoryMessage].self, forKey: .messages)
        contents = try container.decode([GeminiContent].self, forKey: .contents)
        // 概算を足す前の履歴には usage が無い
        usage = try container.decodeIfPresent(GeminiUsage.self, forKey: .usage) ?? .init()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(messages, forKey: .messages)
        try container.encode(contents, forKey: .contents)
        try container.encode(usage, forKey: .usage)
    }
}

/// 会話の蓄積。新しいものが先頭。空の会話は残さない。
struct ConversationHistory: Equatable, Sendable {
    private(set) var conversations: [HistoryConversation]

    init(conversations: [HistoryConversation] = []) {
        self.conversations = conversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    mutating func upsert(_ conversation: HistoryConversation) {
        conversations.removeAll { $0.id == conversation.id }
        let hasText = conversation.messages.contains {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard hasText else { return }
        conversations.append(conversation)
        conversations.sort { $0.updatedAt > $1.updatedAt }
    }

    mutating func delete(id: UUID) {
        conversations.removeAll { $0.id == id }
    }

    func conversation(id: UUID) -> HistoryConversation? {
        conversations.first { $0.id == id }
    }
}

/// 会話履歴の読み書き。端末内の Application Support に置く（「ファイル」アプリには出さない）。
enum ConversationHistoryStore {
    static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("jp.co.sholab.aiconversation/History/conversations.json")
    }

    static func load(from url: URL = defaultFileURL) -> [HistoryConversation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([HistoryConversation].self, from: data)) ?? []
    }

    static func save(_ conversations: [HistoryConversation], to url: URL = defaultFileURL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(conversations).write(to: url, options: .atomic)
        } catch {
            print("会話履歴を書けませんでした: \(error)")
        }
    }
}
