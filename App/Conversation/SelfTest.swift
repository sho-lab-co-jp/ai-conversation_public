import Foundation

/// 人がいなくても「耳 → 頭 → 口」を通しで確かめる自己テスト。
///
/// 質問文を SBV2 で音声にし、それをマイクの代わりに音声認識へ流し込む。
/// あとは通常の会話と同じ経路（話し終わりの判定 → Gemini → 合成 → 再生）で進む。
/// 結果は Logs/self-test.json に書き出す。起動引数 `--self-test` で実行される。
@MainActor
enum SelfTest {
    struct Turn: Codable {
        var question: String
        var transcript: String
        var similarity: Double
        var reply: String
        var record: TurnRecord?
    }

    struct Report: Codable {
        var status = "running"
        var platform: String
        var device: String
        var os = ProcessInfo.processInfo.operatingSystemVersionString
        var geminiModel: String
        var commonModel: String
        var setupSeconds: Double?
        var turns: [Turn] = []
        var error: String?
        var date = Date()
    }

    nonisolated static let questions = [
        "こんにちは。今日はどんな一日になると思いますか？",
        "週末におすすめの過ごし方を一つ教えてください。",
        "さっきの話を、もう少しだけ詳しく教えて。",
    ]

    static func run(engine: ConversationEngine, questions: [String] = questions) async -> Report {
        #if os(iOS)
        let platform = "iOS"
        #else
        let platform = "macOS"
        #endif
        var report = Report(platform: platform, device: machineIdentifier(),
                            geminiModel: engine.settings.effectiveModel,
                            commonModel: engine.settings.commonVariant.rawValue)
        ConversationLog.write(report, name: "self-test.json")

        let setupStart = ProcessInfo.processInfo.systemUptime
        if !engine.isReady { await engine.prepare() }
        report.setupSeconds = ProcessInfo.processInfo.systemUptime - setupStart
        guard engine.isReady else {
            report.status = "failed"
            report.error = engine.errorMessage ?? "準備に失敗しました"
            ConversationLog.write(report, name: "self-test.json")
            return report
        }

        do {
            try await engine.startWithoutMicrophone()
            for question in questions {
                let expected = engine.records.count + 1
                try await waitUntil(timeout: 20) { engine.isListeningForInput }
                let audio = try await engine.voice.synthesize(question)
                await engine.inject(pcm: audio.pcm, sampleRate: Double(audio.sampleRate))
                try await waitUntil(timeout: 90) { engine.records.count >= expected }
                let record = engine.records.last
                let transcript = record?.userText ?? ""
                report.turns.append(Turn(question: question, transcript: transcript,
                                         similarity: similarity(question, transcript),
                                         reply: record?.replyText ?? "", record: record))
                ConversationLog.write(report, name: "self-test.json")
            }
            let passed = report.turns.allSatisfy {
                $0.similarity >= 0.6 && !$0.reply.isEmpty && $0.record?.error == nil && ($0.record?.audioSeconds ?? 0) > 0
            }
            report.status = passed ? "passed" : "failed"
            if !passed && report.error == nil { report.error = "期待どおりでない往復があります（turns を確認）" }
        } catch {
            report.status = "failed"
            report.error = error.localizedDescription
        }
        await engine.stopConversation()
        ConversationLog.write(report, name: "self-test.json")
        return report
    }

    struct Timeout: LocalizedError {
        var errorDescription: String? { "自己テストが時間内に進みませんでした。" }
    }

    private static func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw Timeout() }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// 句読点と空白を除いた文字単位の一致度（1 - 編集距離 / 長い方の長さ）。
    static func similarity(_ a: String, _ b: String) -> Double {
        func normalize(_ s: String) -> [Character] {
            Array(s.filter { $0.isLetter || $0.isNumber })
        }
        let x = normalize(a), y = normalize(b)
        guard !x.isEmpty || !y.isEmpty else { return 1 }
        var previous = Array(0...y.count)
        for i in 1...max(x.count, 1) where !x.isEmpty {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in stride(from: 1, through: y.count, by: 1) {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        let distance = x.isEmpty ? y.count : previous[y.count]
        return 1 - Double(distance) / Double(max(x.count, y.count))
    }

    static func machineIdentifier() -> String {
        var info = utsname()
        uname(&info)
        #if os(macOS)
        // Mac では uname が "arm64" を返すので、機種名（例：Mac16,5）を読む
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        if sysctlbyname("hw.model", &model, &size, nil, 0) == 0 {
            return String(cString: model)
        }
        #endif
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
