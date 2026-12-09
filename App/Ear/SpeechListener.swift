import AVFoundation
import Speech

enum SpeechListenerError: LocalizedError {
    case unavailable
    case japaneseUnsupported
    case noAudioFormat
    case notPrepared

    var errorDescription: String? {
        switch self {
        case .unavailable: return "この端末では SpeechTranscriber（iOS 26 / macOS 26 以降の音声認識）を使えません。"
        case .japaneseUnsupported: return "この端末の音声認識は日本語に対応していません。"
        case .noAudioFormat: return "音声認識に渡す音の形式を決められませんでした。"
        case .notPrepared: return "音声認識の準備ができていません。"
        }
    }
}

/// 耳：iOS 26 / macOS 26 の SpeechAnalyzer + SpeechTranscriber でリアルタイムに文字起こしする。
///
/// 相手の発話 1 回ごとに解析器を作り直す。話し終わりで `endTurn()` を呼ぶと
/// それまでの音で結果を確定し、全文を返す。
@MainActor
final class SpeechListener {
    let requestedLocale = Locale(identifier: "ja-JP")
    private let router: MicRouter
    private(set) var locale: Locale?
    private(set) var analyzerFormat: AVAudioFormat?
    private var analyzer: SpeechAnalyzer?
    private var resultsTask: Task<Void, Never>?
    private var turnID = 0

    /// 確定した文字列
    private(set) var finalized = ""
    /// 認識途中の文字列（あとで変わることがある）
    private(set) var volatile = ""
    var text: String { finalized + volatile }
    var isListening: Bool { analyzer != nil }
    /// 文字起こしが変わるたびに呼ばれる。
    var onChange: ((String) -> Void)?

    private let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)

    init(router: MicRouter) {
        self.router = router
    }

    private func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        // 途中結果（volatile）と速報（fast）を返す「リアルタイム認識」のプリセット
        SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
    }

    /// 日本語の認識モデルを用意する（未取得ならダウンロード）。
    func prepare(progress: @escaping @MainActor (Double) -> Void) async throws {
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
        self.analyzerFormat = format
    }

    /// 相手の発話 1 回分の認識を始める。呼んだ直後からマイクの音が認識へ流れる。
    func beginTurn() async throws {
        await cancelTurn()
        guard let locale, let analyzerFormat else { throw SpeechListenerError.notPrepared }
        turnID += 1
        let id = turnID
        finalized = ""
        volatile = ""

        let transcriber = makeTranscriber(locale: locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: options)
        self.analyzer = analyzer
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        router.attach(continuation, format: analyzerFormat)

        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, self.turnID == id else { return }
                    let piece = String(result.text.characters)
                    if result.isFinal {
                        self.finalized += piece
                        self.volatile = ""
                    } else {
                        self.volatile = piece
                    }
                    self.onChange?(self.text)
                }
            } catch {
                // 取り消し時などは結果の途中で終わる。直前までの文字列を使う。
            }
        }
        try await analyzer.start(inputSequence: stream)
    }

    /// 話し終わり：残りの音で結果を確定させ、全文を返す。
    func endTurn(timeout: TimeInterval = 2.5) async -> String {
        router.detach()
        guard let analyzer else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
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
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 結果を使わずに認識をやめる。
    func cancelTurn() async {
        router.detach()
        turnID += 1
        resultsTask?.cancel()
        resultsTask = nil
        if let analyzer {
            self.analyzer = nil
            await analyzer.cancelAndFinishNow()
        }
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
