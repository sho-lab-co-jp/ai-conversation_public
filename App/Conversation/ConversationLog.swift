import Foundation

/// 1 往復ぶんの記録（どこに何秒かかったか）。動作確認と調整に使う。
struct TurnRecord: Codable, Sendable {
    var index: Int
    var source: String            // "microphone" か "self-test"
    var userText: String
    var replyText: String
    var spokenSentences: [String] = []
    /// 話し終わりを判定するまでの待ち（最後に認識結果が変わってから）
    var endpointWaitMs: Int?
    /// 判定後、認識結果が確定するまで
    var transcriptFinalizeMs: Int?
    /// 認識確定から Gemini の最初の文字まで
    var geminiFirstTokenMs: Int?
    /// 何本目のヘッジ要求の返事を使ったか（1 なら最初の要求）
    var geminiAttempt: Int?
    /// 認識確定から最初の音が出るまで
    var firstAudioMs: Int?
    /// 最初の文の音声合成にかかった時間
    var firstSynthesisMs: Int?
    /// 合成した音声の長さの合計（秒）
    var audioSeconds: Double = 0
    /// 認識確定から話し終わるまで
    var totalMs: Int?
    var interrupted = false
    var error: String?
    var date = Date()
}

/// 会話の記録を JSON で保存する。iPhone では「ファイル」アプリからも見られる。
enum ConversationLog {
    static var directory: URL {
        if let custom = ProcessInfo.processInfo.environment["AICONV_REPORT_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        #if os(macOS)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("jp.co.sholab.aiconversation/Logs", isDirectory: true)
        #else
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        #endif
    }

    static func write<T: Encodable>(_ value: T, name: String) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(value).write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch {
            print("ログを書けませんでした: \(error)")
        }
    }
}
