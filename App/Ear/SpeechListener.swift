import AVFoundation
import Speech

enum SpeechListenerError: LocalizedError {
    case unavailable
    case japaneseUnsupported
    case noAudioFormat
    case notPrepared
    case notAuthorized

    var errorDescription: String? {
        switch self {
        case .unavailable: return "この端末では音声認識を使えません。"
        case .japaneseUnsupported: return "この端末の音声認識は日本語に対応していません。"
        case .noAudioFormat: return "音声認識に渡す音の形式を決められませんでした。"
        case .notPrepared: return "音声認識の準備ができていません。"
        case .notAuthorized: return "音声認識が許可されていません。設定アプリで、このアプリの音声認識を許可してください。"
        }
    }

    /// SpeechTranscriber では始められないとき、従来の音声認識へ切り替える。
    fileprivate var usesLegacyInstead: Bool {
        switch self {
        case .unavailable, .japaneseUnsupported, .noAudioFormat: return true
        case .notPrepared, .notAuthorized: return false
        }
    }
}

/// 耳。まず iOS 26 / macOS 26 の SpeechAnalyzer + SpeechTranscriber でリアルタイムに文字起こしする。
/// その API を使えない端末では、従来の SFSpeechRecognizer に切り替える。
///
/// 相手の発話 1 回ごとに認識を作り直す。話し終わりで `endTurn()` を呼ぶと、
/// それまでの音で結果を確定し、全文を返す。
@MainActor
final class SpeechListener {
    private enum Backend {
        case undecided
        case transcriber
        case legacyOnDevice
        case legacyServer
    }

    let requestedLocale = Locale(identifier: "ja-JP")
    private let router: MicRouter
    private var backend: Backend = .undecided
    private var locale: Locale?
    private var inputFormat: AVAudioFormat?
    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<Void, Never>?
    private var turnID = 0
    private var transcript = LiveTranscript()

    private var recognizer: SFSpeechRecognizer?
    private var legacyRequest: SFSpeechAudioBufferRecognitionRequest?
    private var legacyTask: SFSpeechRecognitionTask?
    private var legacyGeneration = 0
    /// やり直しで捨てる世代。その世代のコールバックは結果に使わない。
    private var ignoredGeneration: Int?
    private var legacyFinished = false
    private var legacyWait: CheckedContinuation<Void, Never>?
    /// 端末内の従来認識が使えず、サーバ認識へ切り替えたあとは戻さない。
    private var fellBackToServer = false

    var text: String { transcript.text }
    private(set) var isListening = false
    /// 文字起こしが変わるたびに呼ばれる。
    var onChange: ((String) -> Void)?
    /// 認識を始められず、聞き直しても回復しないときに呼ばれる。
    var onFailure: ((String) -> Void)?
    /// 使う認識方式が変わったときに呼ばれる（サーバへ切り替えたときなど）。
    var onBackendChange: (() -> Void)?

    /// 準備画面に出す説明。
    var detail: String {
        switch backend {
        case .transcriber:
            return "Apple の SpeechTranscriber（端末内）"
        case .legacyOnDevice:
            return "Apple の従来の音声認識（端末内）"
        case .legacyServer:
            return "Apple の従来の音声認識（Apple のサーバ）"
        case .undecided:
            return SpeechTranscriber.isAvailable
                ? "Apple の SpeechTranscriber（端末内）"
                : "Apple の従来の音声認識"
        }
    }

    /// 音声が端末の外へ出ない認識か。方式が決まる前は、端末内で試す前提にしておく。
    var recognizesOnDevice: Bool {
        if case .legacyServer = backend { return false }
        return true
    }

    private let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)
    /// 従来の音声認識へ渡す形式。16kHz・モノラルの PCM。
    private let legacyFormat = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)

    init(router: MicRouter) {
        self.router = router
    }

    private func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        // 途中結果（volatile）と速報（fast）を返す「リアルタイム認識」のプリセット
        SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
    }

    /// 日本語の認識を用意する。SpeechTranscriber が使えなければ、従来の音声認識を使う。
    func prepare(progress: @escaping @MainActor (Double) -> Void) async throws {
        if SpeechTranscriber.isAvailable {
            do {
                try await prepareTranscriber(progress: progress)
                return
            } catch let error as SpeechListenerError where error.usesLegacyInstead {
                // この端末では新しい音声認識を使えない。従来の方式で続ける。
            }
        }
        try await prepareLegacy(progress: progress)
    }

    private func prepareTranscriber(progress: @escaping @MainActor (Double) -> Void) async throws {
        guard SpeechTranscriber.isAvailable else { throw SpeechListenerError.unavailable }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) else {
            throw SpeechListenerError.japaneseUnsupported
        }
        let transcriber = makeTranscriber(locale: locale)

        let reserved = await AssetInventory.reservedLocales
        if !reserved.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) {
            _ = try? await AssetInventory.reserve(locale: locale)
        }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            let observation = request.progress.observe(\.fractionCompleted, options: [.new]) { value, _ in
                let fraction = value.fractionCompleted
                Task { @MainActor in progress(fraction) }
            }
            defer { observation.invalidate() }
            try await request.downloadAndInstall()
        }
        progress(1)

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechListenerError.noAudioFormat
        }
        // モデルを先に読み込んでおき、最初の発話から速く認識できるようにする
        let warm = SpeechAnalyzer(modules: [transcriber], options: options)
        try await warm.prepareToAnalyze(in: format)
        await warm.cancelAndFinishNow()

        self.locale = locale
        self.inputFormat = format
        backend = .transcriber
        onBackendChange?()
    }

    private func prepareLegacy(progress: @escaping @MainActor (Double) -> Void) async throws {
        let status = await Self.speechAuthorization()
        guard status == .authorized else { throw SpeechListenerError.notAuthorized }
        guard let recognizer = SFSpeechRecognizer(locale: requestedLocale) else {
            throw SpeechListenerError.japaneseUnsupported
        }
        guard recognizer.isAvailable else { throw SpeechListenerError.unavailable }
        guard let legacyFormat else { throw SpeechListenerError.noAudioFormat }

        self.recognizer = recognizer
        self.locale = requestedLocale
        self.inputFormat = legacyFormat
        backend = recognizer.supportsOnDeviceRecognition ? .legacyOnDevice : .legacyServer
        onBackendChange?()
        progress(1)
    }

    private static func speechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined { return current }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    /// 相手の発話 1 回分の認識を始める。呼んだ直後からマイクの音が認識へ流れる。
    func beginTurn() async throws {
        await cancelTurn()
        guard backend != .undecided, let inputFormat else { throw SpeechListenerError.notPrepared }
        turnID += 1
        let id = turnID
        transcript.reset()
        do {
            switch backend {
            case .transcriber:
                try await beginTranscriberTurn(id: id, format: inputFormat)
            case .legacyOnDevice, .legacyServer:
                try beginLegacyTurn(format: inputFormat)
            case .undecided:
                throw SpeechListenerError.notPrepared
            }
            isListening = true
        } catch {
            await cancelTurn()
            throw error
        }
    }

    private func beginTranscriberTurn(id: Int, format: AVAudioFormat) async throws {
        guard let locale else { throw SpeechListenerError.notPrepared }
        let transcriber = makeTranscriber(locale: locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: options)
        self.analyzer = analyzer
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        router.attach(format: format, deliver: { buffer in
            continuation.yield(AnalyzerInput(buffer: buffer))
        }, onDetach: {
            continuation.finish()
        })

        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, self.turnID == id else { return }
                    let piece = String(result.text.characters)
                    self.transcript.applySegment(piece, isFinal: result.isFinal)
                    self.onChange?(self.text)
                }
            } catch {
                // 取り消し時などは結果の途中で終わる。直前までの文字列を使う。
            }
        }
        try await analyzer.start(inputSequence: stream)
    }

    private func beginLegacyTurn(format: AVAudioFormat) throws {
        guard let recognizer else { throw SpeechListenerError.notPrepared }
        legacyGeneration += 1
        let generation = legacyGeneration
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = backend == .legacyOnDevice
        request.addsPunctuation = true
        request.taskHint = .dictation
        legacyRequest = request
        legacyFinished = false

        router.attach(format: format, deliver: { buffer in
            request.append(buffer)
        })

        legacyTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let spoken = result.map { String($0.bestTranscription.formattedString) }
            let isFinal = result?.isFinal ?? false
            Task { @MainActor in
                guard let self, self.legacyGeneration == generation, self.ignoredGeneration != generation else { return }
                if let spoken {
                    self.transcript.applyFullHypothesis(spoken, isFinal: isFinal)
                    self.onChange?(self.text)
                    if isFinal { self.finishLegacyWait() }
                }
                if let error {
                    self.handleLegacyError(error, generation: generation)
                }
            }
        }
    }

    private func handleLegacyError(_ error: Error, generation: Int) {
        guard legacyGeneration == generation, ignoredGeneration != generation else { return }
        let ns = error as NSError
        if Self.isCancellation(ns) || Self.isNoSpeech(ns) {
            finishLegacyWait()
            return
        }
        // 端末内の従来認識がすぐに失敗したときは、同じ発話からサーバ認識で聞き直す。
        if isListening, backend == .legacyOnDevice, !fellBackToServer, transcript.text.isEmpty {
            fellBackToServer = true
            backend = .legacyServer
            onBackendChange?()
            restartLegacyTurn()
            return
        }
        if isListening, transcript.text.isEmpty {
            onFailure?("音声認識を開始できませんでした。\(error.localizedDescription)")
        }
        finishLegacyWait()
    }

    /// いまの認識タスクを捨て、同じ発話の続きを新しいタスクで聞く。
    private func restartLegacyTurn() {
        guard isListening, let inputFormat else { return }
        ignoredGeneration = legacyGeneration
        router.detach()
        legacyTask?.cancel()
        legacyTask = nil
        legacyRequest = nil
        ignoredGeneration = nil
        do {
            try beginLegacyTurn(format: inputFormat)
        } catch {
            onFailure?(error.localizedDescription)
        }
    }

    private static func isCancellation(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError { return true }
        if error.domain == "kAFAssistantErrorDomain" && (error.code == 216 || error.code == 301) { return true }
        let description = error.localizedDescription.lowercased()
        return description.contains("cancel") || description.contains("キャンセル")
    }

    /// 無音のまま区切ったとき。失敗ではなく、聞く側は空の結果で次へ進む。
    private static func isNoSpeech(_ error: NSError) -> Bool {
        error.domain == "kAFAssistantErrorDomain" && error.code == 1110
    }

    /// 話し終わり：残りの音で結果を確定させ、全文を返す。
    func endTurn(timeout: TimeInterval = 2.5) async -> String {
        isListening = false
        router.detach()
        switch backend {
        case .transcriber:
            await finishTranscriber(timeout: timeout)
        case .legacyOnDevice, .legacyServer:
            await finishLegacy(timeout: timeout)
        case .undecided:
            break
        }
        return transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func finishTranscriber(timeout: TimeInterval) async {
        guard let analyzer else { return }
        self.analyzer = nil
        let results = resultsTask
        resultsTask = nil
        let finished = await Self.race(timeout: timeout) {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            await results?.value
        }
        if !finished {
            await analyzer.cancelAndFinishNow()
            results?.cancel()
        }
    }

    private func finishLegacy(timeout: TimeInterval) async {
        let request = legacyRequest
        legacyRequest = nil
        request?.endAudio()
        if !legacyFinished {
            let finished = await Self.race(timeout: timeout) {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    if self.legacyFinished {
                        continuation.resume()
                    } else {
                        self.legacyWait = continuation
                    }
                }
            }
            if !finished {
                ignoredGeneration = legacyGeneration
                legacyTask?.cancel()
                ignoredGeneration = nil
                finishLegacyWait()
            }
        }
        legacyTask = nil
    }

    private func finishLegacyWait() {
        legacyFinished = true
        let waiter = legacyWait
        legacyWait = nil
        waiter?.resume()
    }

    /// 結果を使わずに認識をやめる。
    func cancelTurn() async {
        router.detach()
        turnID += 1
        isListening = false
        legacyGeneration += 1
        ignoredGeneration = nil
        resultsTask?.cancel()
        resultsTask = nil
        if let analyzer {
            self.analyzer = nil
            await analyzer.cancelAndFinishNow()
        }
        legacyTask?.cancel()
        legacyTask = nil
        legacyRequest = nil
        finishLegacyWait()
        transcript.reset()
    }

    /// `work` が `timeout` 秒以内に終われば true。終わらなくても待ち続けない。
    private static func race(timeout: TimeInterval, _ work: @escaping @MainActor () async -> Void) async -> Bool {
        final class Once { var done = false }
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            Task { @MainActor in
                await work()
                if !once.done { once.done = true; continuation.resume(returning: true) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeout))
                if !once.done { once.done = true; continuation.resume(returning: false) }
            }
        }
    }
}
