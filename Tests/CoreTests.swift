import Foundation
import Testing

@Suite("文の切り出し")
struct SentenceSplitterTests {
    @Test func 句点で区切る() {
        var splitter = SentenceSplitter()
        #expect(splitter.append("こんにちは。今日は") == ["こんにちは。"])
        // 文末の記号で終わっているときは、「！？」と続くかもしれないので次の文字を待つ
        #expect(splitter.append("いい天気ですね！").isEmpty)
        #expect(splitter.flush() == "今日はいい天気ですね！")
    }

    @Test func 少しずつ届いても順に文を返す() {
        var splitter = SentenceSplitter()
        var sentences: [String] = []
        for piece in ["こんに", "ちは。", "元気", "ですか？", "私は", "元気です"] {
            sentences += splitter.append(piece)
        }
        if let rest = splitter.flush() { sentences.append(rest) }
        #expect(sentences == ["こんにちは。", "元気ですか？", "私は元気です"])
    }

    @Test func 続く記号と閉じ括弧を同じ文に含める() {
        var splitter = SentenceSplitter()
        var sentences = splitter.append("「本当！？」と")
        sentences += splitter.append("言いました。次")
        #expect(sentences == ["「本当！？」", "と言いました。"])
        #expect(splitter.flush() == "次")
    }

    @Test func 長い文は読点で区切る() {
        var splitter = SentenceSplitter(softLimit: 20, hardLimit: 60, splitFirstAtComma: false)
        let sentences = splitter.append("今日はとても天気がよかったので、近くの公園まで歩いて行ってみることに")
        #expect(sentences == ["今日はとても天気がよかったので、"])
    }

    @Test func 最初の文だけは最初の読点で区切る() {
        var splitter = SentenceSplitter()
        var sentences = splitter.append("そうですね、例えば散歩、読書、昼寝などは")
        sentences += splitter.append("いかがですか。次は、")
        #expect(sentences == ["そうですね、", "例えば散歩、読書、昼寝などはいかがですか。"])
        #expect(splitter.flush() == "次は、")
    }

    @Test func 句点が先なら読点では区切らない() {
        var splitter = SentenceSplitter()
        #expect(splitter.append("はい。では、") == ["はい。"])
    }

    @Test func 句読点がなくても上限で区切る() {
        var splitter = SentenceSplitter(softLimit: 10, hardLimit: 12)
        let sentences = splitter.append(String(repeating: "あ", count: 30))
        #expect(sentences.count == 2)
        #expect(sentences.allSatisfy { $0.count == 12 })
        #expect(splitter.flush()?.count == 6)
    }

    @Test func 改行はすぐ区切る() {
        var splitter = SentenceSplitter()
        #expect(splitter.append("はい\n") == ["はい"])
    }
}

@Suite("読み上げ用の整形")
struct SpeechTextCleanerTests {
    @Test func Markdownを除く() {
        #expect(SpeechTextCleaner.clean("**大事**なのは `休む` ことです。") == "大事なのは 休む ことです。")
        #expect(SpeechTextCleaner.clean("- 散歩をする") == "散歩をする")
        #expect(SpeechTextCleaner.clean("## まとめ") == "まとめ")
        #expect(SpeechTextCleaner.clean("1. 早く寝る") == "早く寝る")
    }

    @Test func 絵文字とURLを除く() {
        #expect(SpeechTextCleaner.clean("楽しいね😊✨") == "楽しいね")
        #expect(SpeechTextCleaner.clean("詳しくは https://example.com を見てね。") == "詳しくは を見てね。")
        #expect(SpeechTextCleaner.clean("[公式サイト](https://example.com)です") == "公式サイトです")
    }

    @Test func 数字は残す() {
        #expect(SpeechTextCleaner.clean("3時に会いましょう。") == "3時に会いましょう。")
        #expect(SpeechTextCleaner.clean("3〜5個") == "3から5個")
        #expect(SpeechTextCleaner.clean("そうだね〜") == "そうだねー")
    }

    @Test func 読めないものは空にする() {
        #expect(SpeechTextCleaner.clean("😊") == "")
        #expect(SpeechTextCleaner.clean("」。") == "")
        #expect(SpeechTextCleaner.clean("(^_^)") == "")
    }
}

@Suite("話し終わりの判定")
struct TurnDetectorTests {
    @Test func 文字が出るまでは終わらない() {
        var detector = TurnDetector(silenceTimeout: 1.0)
        detector.observe(level: -70, at: 0)
        #expect(!detector.shouldEndTurn(at: 10))
    }

    @Test func 認識結果が止まって静かになったら終わる() {
        var detector = TurnDetector(silenceTimeout: 1.0)
        detector.observe(text: "こんにち", at: 0.5)
        detector.observe(level: -20, at: 0.6)
        detector.observe(text: "こんにちは", at: 1.0)
        #expect(!detector.shouldEndTurn(at: 1.5))
        for t in stride(from: 1.0, through: 2.0, by: 0.05) { detector.observe(level: -70, at: t) }
        #expect(detector.shouldEndTurn(at: 2.05))
    }

    @Test func まだ声が出ていれば待つ() {
        var detector = TurnDetector(silenceTimeout: 1.0)
        for t in stride(from: 0.0, through: 1.0, by: 0.05) { detector.observe(level: -70, at: t) }
        detector.observe(text: "えーと", at: 1.0)
        detector.observe(level: -20, at: 1.9)       // 認識は止まっているが声は出ている
        #expect(!detector.shouldEndTurn(at: 2.1))
        #expect(detector.shouldEndTurn(at: 3.0))     // 倍の時間待ったら終わり
    }

    @Test func 同じ文字列では更新しない() {
        var detector = TurnDetector(silenceTimeout: 1.0)
        detector.observe(text: "はい", at: 0)
        detector.observe(text: "はい", at: 0.9)
        #expect(detector.lastTextChange == 0)
    }

    @Test func 長すぎる発話は区切る() {
        var detector = TurnDetector(silenceTimeout: 1.0, maxTurnDuration: 5)
        for t in stride(from: 0.0, through: 6.0, by: 0.1) {
            detector.observe(text: "あ" + String(repeating: "い", count: Int(t * 10)), at: t)
            detector.observe(level: -20, at: t)
        }
        #expect(detector.shouldEndTurn(at: 6.0))
    }
}

@Suite("Gemini の要求と応答")
struct GeminiTypesTests {
    @Test func 要求のJSON() throws {
        let request = GeminiRequest(
            systemInstruction: GeminiContent(role: nil, parts: [GeminiPart(text: "短く話す")]),
            contents: [.user("こんにちは")],
            generationConfig: .conversation)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as! [String: Any]
        let config = json["generationConfig"] as! [String: Any]
        let thinking = config["thinkingConfig"] as! [String: Any]
        #expect(thinking["thinkingLevel"] as? String == "minimal")
        let contents = json["contents"] as! [[String: Any]]
        #expect(contents.first?["role"] as? String == "user")
        #expect((json["systemInstruction"] as! [String: Any])["role"] == nil)
    }

    @Test func SSEの1行を読む() throws {
        let line = #"data: {"candidates": [{"content": {"parts": [{"text": "こんにちは！"}],"role": "model"},"index": 0}],"modelVersion": "gemini-3.1-flash-lite"}"#
        let chunk = try #require(try GeminiSSE.decode(line: line))
        #expect(chunk.visibleText == "こんにちは！")
        #expect(chunk.finishReason == nil)
        #expect(try GeminiSSE.decode(line: "") == nil)
        #expect(try GeminiSSE.decode(line: ": keep-alive") == nil)
    }

    @Test func 思考の署名と終了理由() throws {
        let line = #"data: {"candidates": [{"content": {"parts": [{"text": "","thoughtSignature": "abc"}],"role": "model"},"finishReason": "STOP","index": 0}]}"#
        let chunk = try #require(try GeminiSSE.decode(line: line))
        #expect(chunk.visibleText == "")
        #expect(chunk.thoughtSignature == "abc")
        #expect(chunk.finishReason == "STOP")
    }

    @Test func 思考の要約は読まない() throws {
        let line = #"data: {"candidates": [{"content": {"parts": [{"text": "考え中","thought": true},{"text": "答え"}]}}]}"#
        #expect(try GeminiSSE.decode(line: line)?.visibleText == "答え")
    }

    @Test func エラー本文からメッセージを取り出す() {
        let single = Data(#"{"error": {"code": 400, "message": "API key not valid.", "status": "INVALID_ARGUMENT"}}"#.utf8)
        let list = Data(#"[{"error": {"code": 429, "message": "Quota exceeded", "status": "RESOURCE_EXHAUSTED"}}]"#.utf8)
        #expect(GeminiAPIError.message(from: single) == "API key not valid.")
        #expect(GeminiAPIError.message(from: list) == "Quota exceeded")
    }

    @Test func 履歴は古い順に捨て必ずuserから始まる() {
        var memory = ConversationMemory(maxContents: 4)
        for i in 0..<5 {
            memory.appendUser("質問\(i)")
            memory.appendModel("答え\(i)", signature: nil)
        }
        #expect(memory.contents.count == 4)
        #expect(memory.contents.first?.role == "user")
        #expect(memory.contents.first?.parts.first?.text == "質問3")
    }

    @Test func 空の返答なら対の発話も残さない() {
        var memory = ConversationMemory()
        memory.appendUser("もしもし")
        memory.appendModel("  ", signature: nil)
        #expect(memory.contents.isEmpty)
    }
}

@Suite("ヘッジ要求")
struct HedgedStreamTests {
    struct Failure: Error {}

    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var started: [Int] = []
        private var terminated: [Int] = []
        func start(_ i: Int) { lock.withLock { started.append(i) } }
        func terminate(_ i: Int) { lock.withLock { terminated.append(i) } }
        var startedList: [Int] { lock.withLock { started } }
        var terminatedList: [Int] { lock.withLock { terminated } }
    }

    /// `delay` 秒後に要素を流す（または失敗する）偽の流れ。
    static func fake(_ index: Int, _ elements: [String], delay: Double, fail: Bool = false,
                     log: Log) -> AsyncThrowingStream<String, Error> {
        log.start(index)
        return AsyncThrowingStream { continuation in
            let task = Task {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                if fail { continuation.finish(throwing: Failure()); return }
                for element in elements { continuation.yield(element) }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
                log.terminate(index)
            }
        }
    }

    static func collect(_ stream: AsyncThrowingStream<String, Error>) async throws -> [String] {
        var result: [String] = []
        for try await element in stream { result.append(element) }
        return result
    }

    @Test func 速ければ1本目だけを使う() async throws {
        let log = Log()
        let stream = HedgedStream.race(delays: [0, 0.3],
            make: { i in Self.fake(i, ["a\(i)", "b\(i)"], delay: 0.02, log: log) },
            onWinner: { "勝者\($0)" }, emptyError: Failure())
        #expect(try await Self.collect(stream) == ["勝者0", "a0", "b0"])
        try await Task.sleep(for: .milliseconds(400))
        #expect(log.startedList == [0])
    }

    @Test func 遅ければ2本目を送り先に来た方を使う() async throws {
        let log = Log()
        let started = ContinuousClock.now
        let stream = HedgedStream.race(delays: [0, 0.1],
            make: { i in Self.fake(i, ["x\(i)"], delay: i == 0 ? 2.0 : 0.05, log: log) },
            onWinner: { "勝者\($0)" }, emptyError: Failure())
        #expect(try await Self.collect(stream) == ["勝者1", "x1"])
        #expect(ContinuousClock.now - started < .seconds(1))
        try await Task.sleep(for: .milliseconds(100))
        #expect(log.terminatedList.contains(0))   // 遅い 1 本目は取り消される
    }

    @Test func 失敗したら待たずに次を送る() async throws {
        let log = Log()
        let started = ContinuousClock.now
        let stream = HedgedStream.race(delays: [0, 5],
            make: { i in Self.fake(i, ["ok\(i)"], delay: 0.02, fail: i == 0, log: log) },
            emptyError: Failure())
        #expect(try await Self.collect(stream) == ["ok1"])
        #expect(ContinuousClock.now - started < .seconds(1))
    }

    @Test func すべて失敗したらエラー() async {
        let log = Log()
        let stream = HedgedStream.race(delays: [0, 0.05, 0.1],
            make: { i in Self.fake(i, [], delay: 0.01, fail: true, log: log) },
            emptyError: Failure())
        await #expect(throws: Failure.self) { _ = try await Self.collect(stream) }
        #expect(Set(log.startedList) == [0, 1, 2])
    }
}

@Suite("聞き取りの選別")
struct UtteranceFilterTests {
    @Test("かな 1 文字や記号だけは無視する")
    func ignoresNoise() {
        #expect(!UtteranceFilter.isMeaningful("あ"))
        #expect(!UtteranceFilter.isMeaningful("ん。"))
        #expect(!UtteranceFilter.isMeaningful("ア"))
        #expect(!UtteranceFilter.isMeaningful("、？"))
        #expect(!UtteranceFilter.isMeaningful(""))
    }

    @Test("2 文字以上や、漢字・数字 1 文字は返事をする")
    func keepsWords() {
        #expect(UtteranceFilter.isMeaningful("はい"))
        #expect(UtteranceFilter.isMeaningful("うん。"))
        #expect(UtteranceFilter.isMeaningful("嫌"))
        #expect(UtteranceFilter.isMeaningful("5"))
        #expect(UtteranceFilter.isMeaningful("もしもし、聞こえますか？"))
    }
}

@Suite("自分の声の聞き返しの判定")
struct EchoFilterTests {
    let spoken = "こんにちは。なんだか楽しそうな音が聞こえてきましたね。何かいいことがあったのでしょうか。"

    @Test("話している文言の一部はエコーとみなす")
    func detectsEcho() {
        #expect(EchoFilter.isEcho("こんにちは。", spoken: spoken))
        #expect(EchoFilter.isEcho("こん", spoken: spoken))
        #expect(EchoFilter.isEcho("楽しそうな音が聞こえてきました", spoken: spoken))
    }

    @Test("聞き取りが少し違っていてもエコーとみなす")
    func toleratesSmallDifferences() {
        #expect(EchoFilter.isEcho("なんだか楽しそうな音が聞こえて来ましたね", spoken: spoken))
    }

    @Test("別の言葉はエコーではない")
    func keepsRealSpeech() {
        #expect(!EchoFilter.isEcho("ちょっと待って", spoken: spoken))
        #expect(!EchoFilter.isEcho("こんにちは。ちょっと待ってください", spoken: spoken))
        #expect(!EchoFilter.isEcho("ありがとう", spoken: ""))
        #expect(!EchoFilter.isEcho("", spoken: spoken))
    }
}

@Suite("会話履歴")
struct ConversationHistoryTests {
    @Test("タイトルは最初のユーザー発言で、長いときは切る")
    func titleUsesFirstUserLine() {
        let messages = [
            HistoryMessage(id: UUID(), role: .notice, text: "お知らせ"),
            HistoryMessage(id: UUID(), role: .user, text: "  明日の天気を教えて。  "),
            HistoryMessage(id: UUID(), role: .assistant, text: "晴れそうです。"),
        ]
        #expect(HistoryConversation.title(from: messages) == "明日の天気を教えて。")
        let long = HistoryMessage(id: UUID(), role: .user, text: String(repeating: "あ", count: 40))
        #expect(HistoryConversation.title(from: [long]) == String(repeating: "あ", count: 28) + "…")
        #expect(HistoryConversation.title(from: [HistoryMessage(id: UUID(), role: .notice, text: "だけ")]) == "会話")
        #expect(HistoryConversation.title(from: [
            HistoryMessage(id: UUID(), role: .assistant, text: "おはよう。よく眠れた？")
        ]) == "おはよう。よく眠れた？")
    }

    @Test("新しい会話が先頭になり、空の会話は残さない")
    func ordersAndDropsEmpty() {
        var history = ConversationHistory()
        let older = HistoryConversation(id: UUID(), updatedAt: Date(timeIntervalSince1970: 10),
                                        messages: [HistoryMessage(id: UUID(), role: .user, text: "古い")], contents: [])
        let newer = HistoryConversation(id: UUID(), updatedAt: Date(timeIntervalSince1970: 20),
                                        messages: [HistoryMessage(id: UUID(), role: .user, text: "新しい")], contents: [])
        history.upsert(older)
        history.upsert(newer)
        #expect(history.conversations.map(\.title) == ["新しい", "古い"])

        var revised = older
        revised.updatedAt = Date(timeIntervalSince1970: 30)
        revised.messages = [HistoryMessage(id: UUID(), role: .user, text: "更新")]
        history.upsert(revised)
        #expect(history.conversations.map(\.title) == ["更新", "新しい"])

        history.upsert(HistoryConversation(id: newer.id, updatedAt: Date(), messages: [
            HistoryMessage(id: UUID(), role: .user, text: "   "),
        ], contents: []))
        #expect(history.conversations.map(\.id) == [revised.id])
    }

    @Test("ファイルに書いて読み戻す")
    func roundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let conversation = HistoryConversation(
            id: UUID(), updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            messages: [HistoryMessage(id: UUID(), role: .assistant, text: "こんにちは")],
            contents: [.user("さっきの話"), .model("こんにちは", signature: "sig")]
        )
        ConversationHistoryStore.save([conversation], to: url)
        let loaded = ConversationHistoryStore.load(from: url)
        #expect(loaded == [conversation])
    }

    @Test("概算を足す前の履歴も読める")
    func loadsHistoryWithoutUsage() throws {
        let id = UUID()
        let messageID = UUID()
        let json = """
        [{"id":"\(id.uuidString)","updatedAt":"2026-12-08T06:00:00Z","messages":[{"id":"\(messageID.uuidString)","role":"user","text":"こんにちは"}],"contents":[]}]
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(json.utf8).write(to: url)
        let loaded = try #require(ConversationHistoryStore.load(from: url).first)
        #expect(loaded.usage == GeminiUsage())
        #expect(loaded.usage.costLabel == nil)
        #expect(loaded.title == "こんにちは")
    }
}

@Suite("声をかける時刻")
struct CallReminderTests {
    @Test("時刻順に足し、同じ時刻は足さない")
    func addsInOrderWithoutDuplicates() {
        let morning = CallReminder(hour: 8, minute: 5)
        let night = CallReminder(hour: 21, minute: 30)
        let noon = CallReminder(hour: 12, minute: 0)
        let once = CallReminder.adding(night, to: [])
        let twice = CallReminder.adding(morning, to: once ?? [])
        let thrice = CallReminder.adding(noon, to: twice ?? [])
        #expect(thrice?.map(\.label) == ["08:05", "12:00", "21:30"])
        #expect(CallReminder.adding(CallReminder(hour: 8, minute: 5), to: thrice ?? []) == nil)
        #expect(CallReminder.adding(CallReminder(hour: 24, minute: 0), to: []) == nil)
        #expect(morning.notificationID == "call-08-05")
    }

    @Test("時刻を変え、他と同じ時刻にはしない")
    func replacesTimeWithoutDuplicates() {
        let morning = CallReminder(hour: 8, minute: 5)
        let night = CallReminder(hour: 21, minute: 30)
        let items = [morning, night]
        let earlier = CallReminder.replacing(night.id, hour: 7, minute: 0, in: items)
        #expect(earlier?.map(\.label) == ["07:00", "08:05"])
        #expect(earlier?.first?.id == night.id)
        #expect(CallReminder.replacing(night.id, hour: 8, minute: 5, in: items) == nil)
        #expect(CallReminder.replacing(night.id, hour: 24, minute: 0, in: items) == nil)
        #expect(CallReminder.replacing(UUID(), hour: 9, minute: 0, in: items) == nil)
        #expect(CallReminder.replacing(night.id, hour: 21, minute: 30, in: items)?.map(\.id) == [morning.id, night.id])
    }

    @Test("保存して読み戻す")
    func storesTimes() {
        let defaults = UserDefaults(suiteName: "call-reminder-\(UUID().uuidString)")!
        let items = [CallReminder(hour: 7, minute: 15), CallReminder(hour: 22, minute: 0)]
        CallReminderStore.save(items, to: defaults)
        #expect(CallReminderStore.load(from: defaults).map(\.label) == ["07:15", "22:00"])
        CallReminderStore.save([CallReminder(hour: 99, minute: 0)], to: defaults)
        #expect(CallReminderStore.load(from: defaults).isEmpty)
    }
}

@Suite("1日15分の上限")
struct DailyTalkAllowanceTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 9 * 60 * 60)!
        return calendar
    }

    private func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    @Test("その日は15分から減り、日付が変わると戻る")
    func countsOnlyTheCurrentDay() {
        let today = date("2026-12-08 23:50")
        var allowance = DailyTalkAllowance(day: "", usedSeconds: 0)
        #expect(allowance.remaining(at: today, calendar: calendar) == 15 * 60)

        allowance.add(10 * 60, at: today, calendar: calendar)
        #expect(allowance.remaining(at: today, calendar: calendar) == 5 * 60)
        #expect(DailyTalkAllowance.remainingLabel(seconds: allowance.remaining(at: today, calendar: calendar)) == "今日の残り 5分")

        allowance.add(5 * 60, at: today, calendar: calendar)
        #expect(allowance.remaining(at: today, calendar: calendar) == 0)
        #expect(DailyTalkAllowance.remainingLabel(seconds: 0) == nil)
        #expect(DailyTalkAllowance.remainingLabel(seconds: 59) == "今日の残り 59秒")

        let tomorrow = date("2026-12-09 00:01")
        #expect(allowance.remaining(at: tomorrow, calendar: calendar) == 15 * 60)
        allowance.add(30, at: tomorrow, calendar: calendar)
        #expect(allowance.usedSeconds == 30)
        #expect(allowance.day == "2026-12-09")
    }

    @Test("0以下は足さず、15分を超えて数えない")
    func ignoresNonPositiveAndCaps() {
        var allowance = DailyTalkAllowance(day: "2026-12-08", usedSeconds: 14 * 60)
        let now = date("2026-12-08 12:00")
        allowance.add(0, at: now, calendar: calendar)
        allowance.add(-5, at: now, calendar: calendar)
        #expect(allowance.usedSeconds == 14 * 60)
        allowance.add(10 * 60, at: now, calendar: calendar)
        #expect(allowance.usedSeconds == 15 * 60)
    }

    @Test("設定にキーがあれば、埋め込んだキーと同じでも上限は外れる")
    func ownKeyLiftsTheLimit() {
        #expect(!DailyTalkAllowance.usesOwnKey(typed: "", bundled: "embedded"))
        #expect(!DailyTalkAllowance.usesOwnKey(typed: "   ", bundled: "embedded"))
        #expect(DailyTalkAllowance.usesOwnKey(typed: "  embedded  ", bundled: "embedded"))
        #expect(DailyTalkAllowance.usesOwnKey(typed: "mine", bundled: "embedded"))
        #expect(DailyTalkAllowance.usesOwnKey(typed: "mine", bundled: ""))
    }

    @Test("端末内の記録を書いて読み戻す")
    func storesTheDay() {
        let defaults = UserDefaults(suiteName: "daily-talk-\(UUID().uuidString)")!
        let stored = DailyTalkAllowance(day: "2026-12-08", usedSeconds: 90)
        DailyTalkAllowanceStore.save(stored, to: defaults)
        #expect(DailyTalkAllowanceStore.load(from: defaults) == stored)
    }
}

@Suite("利用料の概算")
struct GeminiCostTests {
    @Test("応答のトークン数を料金の内訳にする")
    func parsesUsageMetadata() throws {
        let line = #"data: {"usageMetadata":{"promptTokenCount":1000,"candidatesTokenCount":80,"thoughtsTokenCount":20,"cachedContentTokenCount":200,"promptTokensDetails":[{"modality":"TEXT","tokenCount":900},{"modality":"AUDIO","tokenCount":100}]}}"#
        let usage = try #require(try GeminiSSE.decode(line: line)?.usage)
        #expect(usage.textInputTokens == 700)
        #expect(usage.audioInputTokens == 100)
        #expect(usage.cachedTextTokens == 200)
        #expect(usage.outputTokens == 100)
    }

    @Test("Flash-Lite の料金を円にする")
    func convertsToYen() {
        var text = GeminiUsage(textInputTokens: 1_000_000)
        #expect(GeminiUsage.formatYen(text.estimatedYen) == "40.14円")
        var output = GeminiUsage(outputTokens: 1_000_000)
        #expect(GeminiUsage.formatYen(output.estimatedYen) == "240.83円")
        var cached = GeminiUsage(cachedTextTokens: 1_000_000)
        #expect(GeminiUsage.formatYen(cached.estimatedYen) == "4.01円")
        var audio = GeminiUsage(audioInputTokens: 1_000_000)
        #expect(GeminiUsage.formatYen(audio.estimatedYen) == "80.28円")
        #expect(GeminiUsage(textInputTokens: 1_000).costLabel == "gemini-3.1-flash-lite 概算 0.04円")
        #expect(GeminiUsage(textInputTokens: 100).costLabel == "gemini-3.1-flash-lite 概算 0.01円未満")
        text.add(output)
        #expect(text.textInputTokens == 1_000_000)
        #expect(text.outputTokens == 1_000_000)
    }

    @Test("3.5 Flash-Lite は別の単価で、モデル名も出す")
    func pricesGemini35FlashLite() {
        let model = "gemini-3.5-flash-lite"
        #expect(GeminiUsage.formatYen(GeminiUsage(textInputTokens: 1_000_000, model: model).estimatedYen) == "48.17円")
        #expect(GeminiUsage.formatYen(GeminiUsage(audioInputTokens: 1_000_000, model: model).estimatedYen) == "48.17円")
        #expect(GeminiUsage.formatYen(GeminiUsage(cachedTextTokens: 1_000_000, model: model).estimatedYen) == "4.82円")
        #expect(GeminiUsage.formatYen(GeminiUsage(outputTokens: 1_000_000, model: model).estimatedYen) == "401.38円")
        #expect(GeminiUsage(textInputTokens: 1_000, model: model).costLabel == "gemini-3.5-flash-lite 概算 0.05円")
        #expect(GeminiUsage(textInputTokens: 100, model: "models/gemini-3.5-flash-lite").costLabel
                == "gemini-3.5-flash-lite 概算 0.01円未満")
        #expect(GeminiUsage(textInputTokens: 1_000, model: "gemini-unknown").costLabel == "gemini-unknown の料金表がありません")
    }
}

@Suite("認識中の全文")
struct LiveTranscriptTests {
    @Test("SpeechTranscriber は確定した断片を足し、途中結果は置き換える")
    func appliesSegments() {
        var transcript = LiveTranscript()
        transcript.applySegment("こんに", isFinal: false)
        #expect(transcript.text == "こんに")
        transcript.applySegment("こんにちは", isFinal: false)
        #expect(transcript.text == "こんにちは")
        transcript.applySegment("こんにちは。", isFinal: true)
        #expect(transcript.text == "こんにちは。")
        transcript.applySegment("今日は", isFinal: false)
        #expect(transcript.text == "こんにちは。今日は")
        transcript.applySegment("今日は晴れ。", isFinal: true)
        #expect(transcript.text == "こんにちは。今日は晴れ。")
    }

    @Test("従来の音声認識は、その時点の全文で置き換える")
    func appliesFullHypothesis() {
        var transcript = LiveTranscript()
        transcript.applyFullHypothesis("こんに", isFinal: false)
        transcript.applyFullHypothesis("こんにちは", isFinal: false)
        #expect(transcript.text == "こんにちは")
        transcript.applyFullHypothesis("こんにちは。", isFinal: true)
        #expect(transcript.text == "こんにちは。")
        transcript.applyFullHypothesis("次の文", isFinal: false)
        #expect(transcript.text == "次の文")
    }

    @Test("空の確定では、直前の途中結果を残す")
    func keepsPartialWhenFinalIsEmpty() {
        var transcript = LiveTranscript()
        transcript.applyFullHypothesis("こんにちは", isFinal: false)
        transcript.applyFullHypothesis("", isFinal: true)
        #expect(transcript.text == "こんにちは")
    }
}
