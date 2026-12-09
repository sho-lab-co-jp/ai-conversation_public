import AVFoundation
import Foundation
import Observation
import SBV2CoreML
#if os(iOS)
import UIKit
#endif

struct ChatMessage: Identifiable, Equatable {
    enum Role: Equatable { case user, assistant, notice }
    var id = UUID()
    var role: Role
    var text: String
    var isLive = false
}

private extension HistoryMessage {
    init(_ message: ChatMessage) {
        self.init(id: message.id, role: Role(message.role), text: message.text)
    }
}

private extension HistoryMessage.Role {
    init(_ role: ChatMessage.Role) {
        switch role {
        case .user: self = .user
        case .assistant: self = .assistant
        case .notice: self = .notice
        }
    }
}

private extension ChatMessage {
    init(_ message: HistoryMessage) {
        self.init(id: message.id, role: Role(message.role), text: message.text)
    }
}

private extension ChatMessage.Role {
    init(_ role: HistoryMessage.Role) {
        switch role {
        case .user: self = .user
        case .assistant: self = .assistant
        case .notice: self = .notice
        }
    }
}

enum ConversationPhase: Equatable {
    case idle, listening, thinking, speaking

    var label: String {
        switch self {
        case .idle: return "待機中"
        case .listening: return "聞いています"
        case .thinking: return "考えています"
        case .speaking: return "話しています"
        }
    }
}

enum SetupStepState: Equatable {
    case waiting
    case running(Double?)
    case done
    case failed(String)
}

struct SetupProgress: Equatable {
    var speech: SetupStepState = .waiting
    var common: SetupStepState = .waiting
    var voice: SetupStepState = .waiting
    var warmUp: SetupStepState = .waiting
    var downloadDetail = ""
}

/// 1 往復の記録を、並行して動く処理（Gemini 受信と読み上げ）から書き込むための入れ物。
@MainActor
private final class TurnTrace {
    var record: TurnRecord
    var usage: GeminiUsage?
    init(_ record: TurnRecord) { self.record = record }
}

/// 耳（音声認識）・頭（Gemini）・口（SBV2）をつないで会話を進める。
///
/// 流れ：聞く → 話し終わりを判定 → 文字起こしを確定 → Gemini へ送る →
/// 返答を 1 文ずつ受け取り次第すぐ合成 → 順に再生 → また聞く。
@MainActor
@Observable
final class ConversationEngine {
    let settings: AppSettings

    private(set) var phase: ConversationPhase = .idle
    private(set) var isActive = false
    /// いまの返答で、ここまでに声に出した文
    @ObservationIgnored private var speakingText = ""
    #if os(macOS)
    @ObservationIgnored private var activity: NSObjectProtocol?
    #endif
    private(set) var isReady = false
    private(set) var isPreparing = false
    private(set) var setup = SetupProgress()
    private(set) var messages: [ChatMessage] = []
    /// たまった会話。新しいものが先頭。
    private(set) var conversations: [HistoryConversation] = []
    /// いま画面に出している会話。まだ一言もなければ nil。
    private(set) var currentConversationID: UUID?

    /// 画面に、続きから話せる記録が残っている。
    var hasConversationRecord: Bool {
        messages.contains {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    /// いまの会話で使ったトークン数。会話を終えると、概算の金額になる。
    private(set) var sessionUsage = GeminiUsage()
    /// アプリのキーで、その日に会話していた時間。自分のキーがある端末では数えない。
    private var allowance = DailyTalkAllowanceStore.load()
    @ObservationIgnored private var allowanceMark: TimeInterval?
    @ObservationIgnored private var stoppingForAllowance = false

    /// アプリのキーを使っているとき、今日まだ話せる時間。
    var dailyAllowanceLabel: String? {
        guard !settings.hasOwnAPIKey else { return nil }
        let seconds = allowance.remaining(at: Date())
        return DailyTalkAllowance.remainingLabel(seconds: seconds) ?? "今日の15分を使い切りました"
    }

    /// 会話が終わっているときだけ出す、小さい概算表示。
    var estimatedCostLabel: String? {
        guard !isActive else { return nil }
        return sessionUsage.costLabel
    }
    private(set) var liveTranscript = ""
    private(set) var micLevel: Double = 0
    private(set) var records: [TurnRecord] = []
    var errorMessage: String?
    /// 準備画面に出す、いま使う音声認識の説明。
    private(set) var earDetail = ""
    /// 音声認識が端末内で完結するか。サーバを使うときだけ false。
    private(set) var recognizesOnDevice = true

    @ObservationIgnored private let audio: AudioIO
    @ObservationIgnored private let listener: SpeechListener
    @ObservationIgnored let voice = VoiceEngine()
    @ObservationIgnored let store = ModelStore()
    @ObservationIgnored private var memory = ConversationMemory()
    @ObservationIgnored private var history = ConversationHistory()
    @ObservationIgnored private var detector = TurnDetector()
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var responseTask: Task<Void, Never>?
    @ObservationIgnored private var endingTurn = false
    @ObservationIgnored private var turnSource = "microphone"
    @ObservationIgnored private var lastGeminiContact: TimeInterval = -.infinity

    init(settings: AppSettings) {
        self.settings = settings
        let audio = AudioIO()
        self.audio = audio
        self.listener = SpeechListener(router: audio.router)
        listener.onChange = { [weak self] text in self?.transcriptChanged(text) }
        listener.onFailure = { [weak self] message in
            guard let self, self.isActive else { return }
            self.errorMessage = message
            Task { await self.stopConversation() }
        }
        listener.onBackendChange = { [weak self] in
            self?.noteEarBackendChange()
        }
        refreshEarDescription()
        audio.onConfigurationChange = { [weak self] in
            guard let self, self.isActive, !self.audio.isRunning else { return }
            self.errorMessage = "音声の入出力が切り替わったため、会話を止めました。"
            Task { await self.stopConversation() }
        }
        loadSavedConversations()
    }

    /// iPhone には通話用の受話器スピーカーがある。iPad と Mac にはない。
    var canUseReceiver: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private func ms(_ seconds: TimeInterval) -> Int { Int((seconds * 1000).rounded()) }

    /// 割り込みを使えるか。エコー除去つきでマイクが動いているときだけ（なしだと自分の声で割り込んでしまう）。
    private var bargeInActive: Bool { settings.bargeIn && audio.voiceProcessing }

    /// 返答中に聞こえた言葉が、相手の発言か。雑音（「あ。」など）や、自分の声の聞き返しは除く。
    private func isRealSpeech(_ heard: String) -> Bool {
        UtteranceFilter.isMeaningful(heard) && !EchoFilter.isEcho(heard, spoken: speakingText)
    }

    var hasModels: Bool { store.isCommonInstalled(settings.commonVariant) && store.isVoiceInstalled }
    var hasAPIKey: Bool { !settings.effectiveAPIKey.isEmpty }

    private func refreshEarDescription() {
        earDetail = listener.detail
        recognizesOnDevice = listener.recognizesOnDevice
    }

    /// 会話中に端末内の認識からサーバ認識へ落ちたとき、そのことを残す。
    private func noteEarBackendChange() {
        let wasOnDevice = recognizesOnDevice
        refreshEarDescription()
        guard wasOnDevice, !recognizesOnDevice, isActive else { return }
        messages.append(ChatMessage(role: .notice,
                                    text: "この端末では端末内の音声認識を使えなかったため、Apple のサーバで認識します。"))
        touchHistory()
    }

    // MARK: 準備

    /// 音声認識モデル・声モデルを用意し、声を読み込んで温めておく。
    func prepare() async {
        guard !isPreparing else { return }
        isPreparing = true
        isReady = false
        errorMessage = nil
        // ダウンロード中に画面が消えると取得が止まるので、準備の間は自動ロックしない
        setIdleTimerDisabled(true)
        defer {
            isPreparing = false
            if !isActive { setIdleTimerDisabled(false) }
        }

        var current: WritableKeyPath<SetupProgress, SetupStepState> = \.speech
        do {
            setup.speech = .running(nil)
            try await listener.prepare { [weak self] fraction in
                if fraction < 1 { self?.setup.speech = .running(fraction) }
            }
            refreshEarDescription()
            setup.speech = .done

            store.removeStaleDownloads()
            let variant = settings.commonVariant
            current = \.common
            if !store.isCommonInstalled(variant) {
                try await download(variant.manifestURL, into: store.commonFolder(variant), step: \.common)
            }
            setup.common = .done

            current = \.voice
            if !store.isVoiceInstalled {
                try await download(VoiceModel.manifestURL, into: store.voiceFolder, step: \.voice)
            }
            setup.voice = .done
            setup.downloadDetail = ""

            current = \.warmUp
            setup.warmUp = .running(nil)
            try await voice.prepare(paths: store.paths(variant), style: settings.voiceStyle, speed: settings.speechSpeed)
            setup.warmUp = .done
            isReady = true
        } catch {
            setup[keyPath: current] = .failed(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    private func download(_ manifest: URL, into folder: URL,
                          step: WritableKeyPath<SetupProgress, SetupStepState>) async throws {
        setup[keyPath: step] = .running(0)
        let throttle = ProgressThrottle()
        try await store.install(manifestURL: manifest, into: folder) { [weak self] done, total in
            guard throttle.shouldReport(done: done, total: total) else { return }
            Task { @MainActor in
                guard let self else { return }
                self.setup[keyPath: step] = .running(Double(done) / Double(max(total, 1)))
                let formatter = ByteCountFormatter()
                self.setup.downloadDetail = "\(formatter.string(fromByteCount: done)) / \(formatter.string(fromByteCount: total))"
            }
        }
    }

    /// 共通モデルの版を変えたときなど、読み込み直しが必要なときに呼ぶ。
    func invalidatePreparation() async {
        await stopConversation()
        isReady = false
        setup = SetupProgress()
    }

    func applyVoiceSettings() {
        voice.apply(style: settings.voiceStyle, speed: settings.speechSpeed)
    }

    // MARK: 会話の開始・終了

    func startConversation(startListening: Bool = true) async {
        guard isReady, !isActive else { return }
        errorMessage = nil
        guard hasAPIKey else {
            errorMessage = GeminiClientError.missingAPIKey.localizedDescription
            return
        }
        guard !refuseIfDailyAllowanceExhausted() else { return }
        guard await Self.requestMicrophone() else {
            errorMessage = "マイクの使用が許可されていません。設定でこのアプリのマイクを許可してください。"
            return
        }
        do {
            audio.router.setMicMuted(false)
            try await audio.start(microphone: true, voiceProcessing: settings.bargeIn,
                                   receiver: canUseReceiver && settings.playThroughReceiver)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        turnSource = "microphone"
        if settings.bargeIn, !audio.voiceProcessing {
            let reason = audio.voiceProcessingFailure?.localizedDescription ?? ""
            messages.append(ChatMessage(role: .notice,
                                        text: "この機器ではエコー除去を使えないため、割り込みなしで会話します。\(reason)"))
            touchHistory()
        }
        activate()
        if startListening { await listen() }
    }

    /// 通知から出た電話。新しい会話を受話器で始め、AI から先に話しかける。
    func startIncomingCall() async {
        guard isReady else { return }
        errorMessage = nil
        guard hasAPIKey else {
            errorMessage = GeminiClientError.missingAPIKey.localizedDescription
            return
        }
        guard !refuseIfDailyAllowanceExhausted() else { return }
        guard await Self.requestMicrophone() else {
            errorMessage = "マイクの使用が許可されていません。設定でこのアプリのマイクを許可してください。"
            return
        }
        if canUseReceiver { setPlayThroughReceiver(true) }
        await beginNewConversation()
        await startConversation(startListening: false)
        guard isActive else { return }
        turnSource = "incoming-call"
        let record = TurnRecord(index: records.count + 1, source: turnSource, userText: "", replyText: "")
        await respond(to: Self.incomingGreetingPrompt, record: record, startedAt: now)
    }

    private static let incomingGreetingPrompt = """
    相手はいま通知から電話に出たところで、まだ何も話していません。あなたから先に話しかけて、会話を始めてください。今の時刻に合う短い挨拶を1〜2文で。最後に、答えやすい質問を1つだけ添えてください。
    """

    func stopConversation() async {
        guard isActive || audio.isRunning else { return }
        let wasActive = isActive
        isActive = false
        if wasActive { flushTalkTime() }
        monitorTask?.cancel()
        monitorTask = nil
        responseTask?.cancel()
        responseTask = nil
        voice.cancel()
        audio.stopPlayback()
        await listener.cancelTurn()
        audio.stop()
        phase = .idle
        liveTranscript = ""
        micLevel = 0
        setIdleTimerDisabled(false)
    }

    func toggleConversation() async {
        if isActive { await stopConversation() } else { await startConversation() }
    }

    /// いまの画面を空にしてから、新しい会話を始める。過去の会話は履歴に残す。
    /// マイクを使えないときは、表示中の記録を消さない。
    func startFreshConversation() async {
        guard isReady, !isActive else { return }
        errorMessage = nil
        guard hasAPIKey else {
            errorMessage = GeminiClientError.missingAPIKey.localizedDescription
            return
        }
        guard !refuseIfDailyAllowanceExhausted() else { return }
        guard await Self.requestMicrophone() else {
            errorMessage = "マイクの使用が許可されていません。設定でこのアプリのマイクを許可してください。"
            return
        }
        await beginNewConversation()
        await startConversation()
    }

    /// いまの会話を履歴に残したまま、空の新しい会話を始める。
    func beginNewConversation() async {
        await stopConversation()
        currentConversationID = nil
        sessionUsage = GeminiUsage()
        memory.reset()
        messages.removeAll()
        records.removeAll()
        liveTranscript = ""
        errorMessage = nil
    }

    /// 履歴から会話を開き、続きを話せるようにする。
    func openConversation(id: UUID) async {
        guard id != currentConversationID, let conversation = history.conversation(id: id) else { return }
        await stopConversation()
        show(conversation)
        records.removeAll()
        liveTranscript = ""
        errorMessage = nil
    }

    /// 履歴から 1 件消す。表示中なら画面も空にする。
    func deleteConversation(id: UUID) async {
        if id == currentConversationID { await beginNewConversation() }
        history.delete(id: id)
        persistHistory()
    }

    /// 受話器スピーカーと外側のスピーカーを切り替える。会話中なら、その場で出力先も変える。
    func setPlayThroughReceiver(_ enabled: Bool) {
        guard canUseReceiver else { return }
        settings.playThroughReceiver = enabled
        do {
            try audio.updateReceiver(enabled)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// AI が話している途中で止めて、こちらの番にする。
    func interrupt() {
        guard isActive, phase == .thinking || phase == .speaking else { return }
        cancelResponse()
        Task { await listen() }
    }

    private func activate() {
        isActive = true
        if turnSource != "self-test", !LaunchOptions.selfTest, !settings.hasOwnAPIKey {
            allowanceMark = now
        } else {
            allowanceMark = nil
        }
        setIdleTimerDisabled(true)
        startMonitor()
    }

    /// 日付が変わっていれば15分に戻し、使い切りの案内を出し直す。
    func refreshDailyAllowance() {
        let current = allowance.normalized(at: Date())
        if current != allowance {
            allowance = current
            DailyTalkAllowanceStore.save(allowance)
        }
        if settings.hasOwnAPIKey || allowance.remaining(at: Date()) > 0,
           errorMessage == DailyTalkAllowance.exhaustedMessage {
            errorMessage = nil
        }
    }

    /// 上限に達しているときは true。画面の会話は消さない。
    private func refuseIfDailyAllowanceExhausted() -> Bool {
        refreshDailyAllowance()
        guard !settings.hasOwnAPIKey, allowance.remaining(at: Date()) <= 0 else { return false }
        errorMessage = DailyTalkAllowance.exhaustedMessage
        return true
    }

    /// 会話している時間だけを足す。1秒未満は、止めたときにまとめて足す。
    private func noteTalkTime() {
        guard isActive, turnSource != "self-test", !LaunchOptions.selfTest else { return }
        guard !settings.hasOwnAPIKey else {
            allowanceMark = nil
            return
        }
        let time = now
        guard let mark = allowanceMark else {
            allowanceMark = time
            return
        }
        let delta = time - mark
        guard delta >= 1 else { return }
        allowanceMark = time
        // 一時停止で大きく飛んだ分は、会話していた時間として丸ごと足さない
        var updated = allowance
        updated.add(min(delta, 15), at: Date())
        allowance = updated
        DailyTalkAllowanceStore.save(allowance)
        guard allowance.remaining(at: Date()) <= 0 else { return }
        Task { await stopForDailyAllowance() }
    }

    private func flushTalkTime() {
        guard turnSource != "self-test", !LaunchOptions.selfTest, !settings.hasOwnAPIKey,
              let mark = allowanceMark else {
            allowanceMark = nil
            return
        }
        let delta = min(max(0, now - mark), 15)
        allowanceMark = nil
        guard delta > 0 else { return }
        var updated = allowance
        updated.add(delta, at: Date())
        allowance = updated
        DailyTalkAllowanceStore.save(allowance)
    }

    private func stopForDailyAllowance() async {
        guard isActive, !stoppingForAllowance else { return }
        stoppingForAllowance = true
        defer { stoppingForAllowance = false }
        await stopConversation()
        errorMessage = DailyTalkAllowance.exhaustedMessage
    }

    private func cancelResponse() {
        responseTask?.cancel()
        responseTask = nil
        voice.cancel()
        audio.stopPlayback()
    }

    static func requestMicrophone() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    private func setIdleTimerDisabled(_ disabled: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = disabled
        #else
        // 会話中は、ウインドウが裏に回っても App Nap でタイマーが遅れないようにする
        if disabled, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "音声で会話中")
        } else if !disabled, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        #endif
    }

    // MARK: 聞く

    private func listen() async {
        guard isActive else { return }
        detector = TurnDetector(silenceTimeout: settings.silenceTimeout)
        liveTranscript = ""
        endingTurn = false
        phase = .listening
        warmUpGemini()
        do {
            try await listener.beginTurn()
        } catch {
            errorMessage = error.localizedDescription
            await stopConversation()
        }
    }

    /// 相手が話している間に Gemini への接続を張っておく（しばらく通信していなければ）。
    private func warmUpGemini() {
        let time = now
        guard time - lastGeminiContact > 40, hasAPIKey else { return }
        lastGeminiContact = time
        let client = GeminiClient(apiKey: settings.effectiveAPIKey, model: settings.effectiveModel)
        Task { [weak self] in
            do {
                try await client.warmUp()
            } catch GeminiClientError.http(let code, let message) where [400, 401, 403, 404].contains(code) {
                // キーやモデル名の誤りは、話し終える前に知らせる
                self?.errorMessage = GeminiClientError.http(code, message).localizedDescription
            } catch {
                // 通信の一時的な失敗は、本番の要求で改めて扱う
            }
        }
    }

    private func transcriptChanged(_ text: String) {
        liveTranscript = text
        detector.observe(text: text, at: now)
    }

    /// 50ms ごとに音量を見て、話し終わり（または割り込み）を判定する。
    private func startMonitor() {
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, self.isActive else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        noteTalkTime()
        let time = now
        let level = audio.router.levelDB
        switch phase {
        case .listening:
            let normalized = Double(min(max((level + 60) / 50, 0), 1))
            micLevel = max(normalized, micLevel * 0.8)
            detector.observe(level: level, at: time)
            if !endingTurn, listener.isListening, detector.shouldEndTurn(at: time) {
                endingTurn = true
                Task { await self.finishUserTurn() }
            }
        case .thinking, .speaking:
            micLevel = 0
            if bargeInActive, listener.isListening, isRealSpeech(liveTranscript) {
                // 相手が話し始めたので、返答をやめて聞く側に回る
                cancelResponse()
                phase = .listening
            }
        case .idle:
            micLevel = 0
        }
    }

    private func finishUserTurn() async {
        let detectedAt = now
        let waitMs = detector.lastTextChange.map { ms(detectedAt - $0) }
        phase = .thinking
        micLevel = 0
        let text = await listener.endTurn()
        let finalizedAt = now
        liveTranscript = ""
        guard isActive else { return }
        guard UtteranceFilter.isMeaningful(text) else {
            // 雑音を「あ」などと拾っただけなので、返事をせずに聞き続ける
            await listen()
            return
        }
        messages.append(ChatMessage(role: .user, text: text))
        var record = TurnRecord(index: records.count + 1, source: turnSource, userText: text, replyText: "")
        record.endpointWaitMs = waitMs
        record.transcriptFinalizeMs = ms(finalizedAt - detectedAt)
        responseTask?.cancel()
        responseTask = Task { [weak self] in
            await self?.respond(to: text, record: record, startedAt: finalizedAt)
        }
    }

    // MARK: 考えて話す

    private func respond(to userText: String, record: TurnRecord, startedAt: TimeInterval) async {
        let trace = TurnTrace(record)
        phase = .thinking
        speakingText = ""
        if bargeInActive {
            // 返答中も聞き続け、相手が話し始めたら割り込めるようにする
            detector = TurnDetector(silenceTimeout: settings.silenceTimeout)
            endingTurn = false
            try? await listener.beginTurn()
        }
        memory.appendUser(userText)
        touchHistory()
        let reply = ChatMessage(role: .assistant, text: "", isLive: true)
        messages.append(reply)

        let (sentences, sink) = AsyncStream<String>.makeStream()
        let speaker = Task { @MainActor [weak self] in
            guard let self else { return }
            for await sentence in sentences {
                if Task.isCancelled { return }
                do {
                    let began = self.now
                    let chunk = try await self.voice.synthesize(sentence)
                    if Task.isCancelled { return }
                    try self.audio.enqueue(pcm: chunk.pcm)
                    self.speakingText += sentence
                    trace.record.spokenSentences.append(sentence)
                    trace.record.audioSeconds += chunk.duration
                    if trace.record.firstAudioMs == nil {
                        trace.record.firstAudioMs = self.ms(self.now - startedAt)
                        trace.record.firstSynthesisMs = self.ms(self.now - began)
                    }
                    if self.phase == .thinking { self.phase = .speaking }
                } catch {
                    if Task.isCancelled { return }
                    trace.record.error = "読み上げ：\(error.localizedDescription)"
                }
            }
            if !Task.isCancelled { await self.audio.waitUntilDrained() }
        }

        let client = GeminiClient(apiKey: settings.effectiveAPIKey, model: settings.effectiveModel)
        var full = ""
        var signature: String?
        var splitter = SentenceSplitter()
        func speak(_ sentence: String) {
            let cleaned = SpeechTextCleaner.clean(sentence)
            if !cleaned.isEmpty { sink.yield(cleaned) }
        }
        do {
            for try await event in client.streamReplyHedged(system: settings.systemInstruction(), contents: memory.contents) {
                switch event {
                case .attempt(let index):
                    trace.record.geminiAttempt = index + 1
                case .text(let piece):
                    if trace.record.geminiFirstTokenMs == nil {
                        trace.record.geminiFirstTokenMs = ms(now - startedAt)
                    }
                    full += piece
                    updateMessage(reply.id, text: full)
                    splitter.append(piece).forEach(speak)
                case .signature(let value):
                    signature = value
                case .usage(let reported):
                    // 途中のチャンクにも同じ合計が入ることがあるので、最後の報告で置き換える
                    trace.usage = reported
                case .finished:
                    break
                }
            }
            if let rest = splitter.flush() { speak(rest) }
            lastGeminiContact = now
        } catch {
            if !Task.isCancelled {
                let message = error.localizedDescription
                errorMessage = message
                trace.record.error = message
                if full.isEmpty {
                    removeMessage(reply.id)
                    messages.append(ChatMessage(role: .notice, text: message))
                    sink.yield("すみません、うまく返事を考えられませんでした。")
                }
            }
        }
        sink.finish()
        await withTaskCancellationHandler {
            await speaker.value
        } onCancel: {
            speaker.cancel()
        }

        let cancelled = Task.isCancelled
        finishMessage(reply.id)
        memory.appendModel(full, signature: signature)
        if let reported = trace.usage { sessionUsage.add(reported) }
        touchHistory()
        trace.record.replyText = full
        trace.record.totalMs = ms(now - startedAt)
        trace.record.interrupted = cancelled
        records.append(trace.record)
        ConversationLog.write(records, name: "conversation-log.json")

        guard !cancelled else { return }
        guard isActive else {
            phase = .idle
            return
        }
        if bargeInActive, listener.isListening, isRealSpeech(liveTranscript) {
            // 返答の終わりぎわに相手が話し始めていたので、そのまま聞き続ける
            phase = .listening
        } else if bargeInActive {
            // 返答中に拾ったのは雑音か自分の声だけなので、捨てて聞き直す
            await listener.cancelTurn()
            guard isActive, !Task.isCancelled else { return }
            await listen()
        } else {
            // 自分の声の余韻をマイクが拾わないよう、少しだけ間を置いてから聞く
            try? await Task.sleep(for: .milliseconds(250))
            guard isActive, !Task.isCancelled else { return }
            await listen()
        }
    }

    private func updateMessage(_ id: UUID, text: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text = text
    }

    private func finishMessage(_ id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].isLive = false
        if messages[index].text.isEmpty { messages.remove(at: index) }
    }

    private func removeMessage(_ id: UUID) {
        messages.removeAll { $0.id == id }
    }

    private func loadSavedConversations() {
        history = ConversationHistory(conversations: ConversationHistoryStore.load())
        conversations = history.conversations
        // 自己テストは、保存済みの会話に続けて話さない
        guard !LaunchOptions.selfTest, let latest = conversations.first else { return }
        show(latest)
    }

    private func show(_ conversation: HistoryConversation) {
        currentConversationID = conversation.id
        messages = conversation.messages.map(ChatMessage.init)
        memory = ConversationMemory(contents: conversation.contents)
        sessionUsage = conversation.usage
    }

    /// 画面の発言と Gemini に渡す履歴を、端末内の一覧へ書き出す。自己テストは残さない。
    private func touchHistory() {
        guard turnSource != "self-test" else { return }
        let stored = messages
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map(HistoryMessage.init)
        guard !stored.isEmpty else { return }
        let id = currentConversationID ?? UUID()
        currentConversationID = id
        history.upsert(HistoryConversation(
            id: id, updatedAt: Date(), messages: stored, contents: memory.contents, usage: sessionUsage))
        persistHistory()
    }

    private func persistHistory() {
        conversations = history.conversations
        ConversationHistoryStore.save(conversations)
    }

    // MARK: 自己テスト用の入口

    /// マイクを使わずに再生だけ動かし、会話を始める（自己テスト用）。
    func startWithoutMicrophone() async throws {
        guard isReady else { throw SpeechListenerError.notPrepared }
        audio.router.setMicMuted(true)
        try await audio.start(microphone: false, voiceProcessing: false, receiver: false)
        turnSource = "self-test"
        activate()
        await listen()
    }

    /// マイクの代わりに音声を流し込む。実時間と同じ速さで流す。
    func inject(pcm: Data, sampleRate: Double, trailingSilence: TimeInterval = 1.5) async {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return }
        let samples = pcm.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let chunk = Int(sampleRate / 10)
        var offset = 0
        let silenceChunks = Int(trailingSilence * 10)
        let total = (samples.count + chunk - 1) / chunk + silenceChunks
        for index in 0..<total {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk)),
                  let channel = buffer.floatChannelData?[0] else { return }
            buffer.frameLength = AVAudioFrameCount(chunk)
            for i in 0..<chunk {
                let source = offset + i
                channel[i] = source < samples.count ? samples[source] : 0
            }
            offset += chunk
            audio.router.inject(buffer)
            if index < total - 1 { try? await Task.sleep(for: .milliseconds(100)) }
            if phase != .listening { break }
        }
    }

    var isListeningForInput: Bool { phase == .listening && listener.isListening }
}

/// ダウンロードの進み具合を、画面が追いつく頻度（0.5% ごと）に間引く。
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = -1.0

    func shouldReport(done: Int64, total: Int64) -> Bool {
        let fraction = Double(done) / Double(max(total, 1))
        return lock.withLock {
            guard fraction - last >= 0.005 || done == total else { return false }
            last = fraction
            return true
        }
    }
}
