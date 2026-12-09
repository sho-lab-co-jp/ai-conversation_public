import AVFoundation

/// マイクの音を音声認識へ渡す配線。オーディオスレッドから呼ばれるのでロックで守る。
/// 渡すのは変換済みの PCM。認識器への流し込みは、渡した関数が行う。
final class MicRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var deliver: ((AVAudioPCMBuffer) -> Void)?
    private var onDetach: (() -> Void)?
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var micMuted = false
    private var _levelDB: Float = -160
    private var _routedFrames: Int64 = 0

    /// 直近のマイク音量（dBFS）。
    var levelDB: Float { lock.withLock { _levelDB } }
    /// 認識へ送った音の長さ（認識側の形式でのフレーム数）。
    var routedFrames: Int64 { lock.withLock { _routedFrames } }

    /// 認識の 1 回分の入口をつなぐ。これ以降のマイク音が `deliver` へ流れる。
    /// `deliver` はオーディオスレッドから呼ばれる。`onDetach` は入口を閉じたときに 1 度だけ呼ばれる。
    func attach(format: AVAudioFormat,
                deliver: @escaping (AVAudioPCMBuffer) -> Void,
                onDetach: @escaping () -> Void = {}) {
        let previous = lock.withLock { () -> (() -> Void)? in
            let previous = self.onDetach
            self.onDetach = onDetach
            self.deliver = deliver
            if targetFormat != format {
                targetFormat = format
                converter = nil
            }
            _routedFrames = 0
            return previous
        }
        previous?()
    }

    /// 入口を閉じる。閉じたあとの音は認識へ流れない。
    func detach() {
        let finish = lock.withLock { () -> (() -> Void)? in
            let finish = onDetach
            onDetach = nil
            deliver = nil
            return finish
        }
        finish?()
    }

    var isAttached: Bool { lock.withLock { deliver != nil } }

    /// 自己テストで用意した音声を流している間は、実際のマイクを無視する。
    func setMicMuted(_ muted: Bool) {
        lock.withLock { micMuted = muted }
    }

    /// マイクのタップから呼ばれる。
    func handleMic(_ buffer: AVAudioPCMBuffer) {
        let send = lock.withLock { () -> ((AVAudioPCMBuffer) -> Void, AVAudioPCMBuffer)? in
            guard !micMuted else { return nil }
            _levelDB = Self.level(of: buffer)
            return takeConverted(buffer)
        }
        if let (deliver, output) = send { deliver(output) }
    }

    /// 自己テスト用：マイクの代わりに音声を流し込む。
    func inject(_ buffer: AVAudioPCMBuffer) {
        let send = lock.withLock { () -> ((AVAudioPCMBuffer) -> Void, AVAudioPCMBuffer)? in
            _levelDB = Self.level(of: buffer)
            return takeConverted(buffer)
        }
        if let (deliver, output) = send { deliver(output) }
    }

    /// 認識の形式へ変換したバッファと、それを渡す関数を取り出す。渡し先の呼び出しはロックの外で行う。
    private func takeConverted(_ input: AVAudioPCMBuffer) -> ((AVAudioPCMBuffer) -> Void, AVAudioPCMBuffer)? {
        guard let deliver, let targetFormat, input.frameLength > 0 else { return nil }
        let buffer = Self.firstChannel(of: input)
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: targetFormat)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        _routedFrames += Int64(output.frameLength)
        return (deliver, output)
    }

    /// 複数チャンネルの入力から最初のチャンネルだけを取り出す。
    /// macOS で音声処理（エコー除去）を有効にすると入力が 9 チャンネルになり、処理済みの声は最初のチャンネルにだけ入る。
    /// 全チャンネルを混ぜると声が 1/9 ほどに小さくなるので、混ぜずに最初のチャンネルを使う。
    static func firstChannel(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        let format = buffer.format
        guard format.channelCount > 1, !format.isInterleaved,
              let source = buffer.floatChannelData,
              let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
              let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let target = output.floatChannelData else { return buffer }
        output.frameLength = buffer.frameLength
        target[0].update(from: source[0], count: Int(buffer.frameLength))
        return output
    }

    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return -160 }
        var sum: Float = 0
        if let data = buffer.floatChannelData {
            let samples = data[0]
            for i in 0..<frames { sum += samples[i] * samples[i] }
        } else if let data = buffer.int16ChannelData {
            let samples = data[0]
            for i in 0..<frames {
                let v = Float(samples[i]) / 32768
                sum += v * v
            }
        } else {
            return -160
        }
        let rms = (sum / Float(frames)).squareRoot()
        return rms > 0 ? 20 * log10(rms) : -160
    }
}

enum AudioIOError: LocalizedError {
    case microphoneUnavailable
    case invalidPCM

    var errorDescription: String? {
        switch self {
        case .microphoneUnavailable: return "マイクを使えません。マイクの許可と接続を確認してください。"
        case .invalidPCM: return "音声データを再生できませんでした。"
        }
    }
}

/// マイク入力と読み上げの再生を、1 つの AVAudioEngine でまとめて扱う。
@MainActor
final class AudioIO {
    let router = MicRouter()
    let playbackFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!

    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private(set) var isRunning = false
    private(set) var usesMicrophone = false
    /// エコー除去つきで動いているか。割り込みはこれが true のときだけ使える。
    private(set) var voiceProcessing = false
    /// 音声処理を頼まれたのに使えず、なしで動かしたときの理由
    private(set) var voiceProcessingFailure: Error?
    /// iPhone の受話器（耳に当てる通話用スピーカー）から出すか。外側のスピーカーが既定。
    private var prefersReceiver = false
    private var pendingBuffers = 0
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []
    private var playbackGeneration = 0
    private var configurationObserver: NSObjectProtocol?
    /// 機器の変更などでエンジンが止まったときに呼ばれる。
    var onConfigurationChange: (() -> Void)?

    init() {
        makeEngine()
    }

    /// エンジンを作り直す。音声処理の有無を切り替えたあとの古いエンジンは、うまく起動しないことがあるため。
    private func makeEngine() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        engine.attach(player)
        // 再生の経路（プレーヤー → ミキサー → スピーカー）は、音声処理を有効にする前に組む。
        // 先に音声処理を有効にすると、macOS では出力の形式が 0Hz のままになり起動に失敗する（-10875）。
        engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }
    }

    /// エンジンを動かす。`microphone` が false なら再生だけ（自己テスト用）。
    /// 音声処理つきで動かせないときは、音声処理なしで動かし `voiceProcessingFailure` に理由を残す。
    /// `receiver` が true のときは、iPhone の受話器スピーカーから出す。
    func start(microphone: Bool, voiceProcessing: Bool, receiver: Bool = false) async throws {
        #if os(iOS)
        let receiverChanged = prefersReceiver != receiver
        #endif
        prefersReceiver = receiver
        if isRunning, usesMicrophone == microphone, self.voiceProcessing == voiceProcessing {
            #if os(iOS)
            if receiverChanged { try applyOutputRoute() }
            #endif
            return
        }
        stop()
        voiceProcessingFailure = nil
        let processing = microphone && voiceProcessing
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if microphone {
            // iPhone・iPad では、エコー除去だけを OS に頼む（通話用の音声処理より、離れた声や最初の一言を拾いやすい）。
            // 使えない機器では、通話用の音声処理（.voiceChat）に切り替える。
            let sessionEcho = processing && session.isEchoCancelledInputAvailable
            try session.setCategory(.playAndRecord, mode: processing && !sessionEcho ? .voiceChat : .default,
                                    options: playAndRecordOptions())
            if session.isEchoCancelledInputAvailable {
                try? session.setPrefersEchoCancelledInput(sessionEcho)
            }
            try session.setActive(true)
            if sessionEcho, session.isEchoCancelledInputEnabled {
                try applyOutputRoute()
                try await startEngine(microphone: true, voiceProcessing: false)
                self.voiceProcessing = true
                return
            }
            if sessionEcho {
                // 頼んだのに有効にならなかったので、通話用の音声処理でやり直す
                try? session.setPrefersEchoCancelledInput(false)
                try session.setCategory(.playAndRecord, mode: .voiceChat, options: playAndRecordOptions())
                try session.setActive(true)
            }
            try applyOutputRoute()
        } else {
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        }
        #endif

        do {
            try await startEngine(microphone: microphone, voiceProcessing: processing)
        } catch where processing {
            voiceProcessingFailure = error
            try await startEngine(microphone: microphone, voiceProcessing: false)
        }
    }

    /// 新しいエンジンで起動する。音声処理の切り替え直後は機器の準備が追いつかず失敗することがあるので、少し待って何度か試す。
    private func startEngine(microphone: Bool, voiceProcessing: Bool) async throws {
        var lastError: Error = AudioIOError.microphoneUnavailable
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(300 * attempt)) }
            makeEngine()
            do {
                try configureAndStart(microphone: microphone, voiceProcessing: voiceProcessing)
                isRunning = true
                usesMicrophone = microphone
                self.voiceProcessing = voiceProcessing
                return
            } catch {
                lastError = error
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            }
        }
        throw lastError
    }

    /// 会話中に、受話器と外側のスピーカーを切り替える。イヤホンをつないでいるときは、そちらを優先する。
    func updateReceiver(_ receiver: Bool) throws {
        prefersReceiver = receiver
        #if os(iOS)
        guard isRunning, usesMicrophone else { return }
        try applyOutputRoute()
        #endif
    }

    #if os(iOS)
    /// 受話器のときはスピーカーへ固定しない。イヤホンや Bluetooth があるときは、OS の通常の経路に任せる。
    private func playAndRecordOptions() -> AVAudioSession.CategoryOptions {
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP]
        if !prefersReceiver { options.insert(.defaultToSpeaker) }
        return options
    }

    private func applyOutputRoute() throws {
        let session = AVAudioSession.sharedInstance()
        guard session.category == .playAndRecord else { return }
        let external = session.currentRoute.outputs.contains {
            $0.portType != .builtInReceiver && $0.portType != .builtInSpeaker
        }
        try session.setCategory(.playAndRecord, mode: session.mode, options: playAndRecordOptions())
        if external || prefersReceiver {
            // スピーカーへの一時的な強制を取り消す。受話器モードでイヤホンが無いときは、通話と同じ受話器が既定になる。
            try session.overrideOutputAudioPort(.none)
        } else {
            try session.overrideOutputAudioPort(.speaker)
        }
    }
    #endif

    private func configureAndStart(microphone: Bool, voiceProcessing: Bool) throws {
        if microphone {
            let input = engine.inputNode
            if voiceProcessing {
                try input.setVoiceProcessingEnabled(true)
                // ほかのアプリの音を下げすぎない
                input.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
                // 音声処理を有効にすると出力側の形式も変わるので、ミキサー → スピーカーをつなぎ直す
                engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw AudioIOError.microphoneUnavailable
            }
            let router = self.router
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                router.handleMic(buffer)
            }
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        stopPlayback()
        if usesMicrophone {
            engine.inputNode.removeTap(onBus: 0)
        }
        engine.stop()
        isRunning = false
        usesMicrophone = false
        voiceProcessing = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    // MARK: 再生

    var isPlaying: Bool { pendingBuffers > 0 }

    /// 合成した音声（Float32・モノラル・44.1kHz）を再生キューへ足す。前の音声の直後に続けて流れる。
    func enqueue(pcm: Data) throws {
        let count = pcm.count / MemoryLayout<Float>.stride
        guard count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: AVAudioFrameCount(count)),
              let channel = buffer.floatChannelData?[0] else {
            throw AudioIOError.invalidPCM
        }
        buffer.frameLength = AVAudioFrameCount(count)
        pcm.copyBytes(to: UnsafeMutableRawBufferPointer(start: channel, count: count * MemoryLayout<Float>.stride))
        if !engine.isRunning { try engine.start() }
        pendingBuffers += 1
        let generation = playbackGeneration
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.bufferFinished(generation: generation) }
        }
        if !player.isPlaying { player.play() }
    }

    /// キューの音声を最後まで再生し終えるのを待つ。
    func waitUntilDrained() async {
        guard pendingBuffers > 0 else { return }
        await withCheckedContinuation { drainWaiters.append($0) }
    }

    func stopPlayback() {
        playbackGeneration += 1
        player.stop()
        pendingBuffers = 0
        resumeWaiters()
    }

    private func bufferFinished(generation: Int) {
        guard generation == playbackGeneration else { return }
        pendingBuffers = max(0, pendingBuffers - 1)
        if pendingBuffers == 0 { resumeWaiters() }
    }

    private func resumeWaiters() {
        let waiters = drainWaiters
        drainWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func handleConfigurationChange() {
        // エンジンが動き続けているなら、起動直後の一時的な通知なので何もしない
        guard isRunning, !engine.isRunning else { return }
        let microphone = usesMicrophone, processing = voiceProcessing
        isRunning = false
        Task { @MainActor in
            do {
                try await start(microphone: microphone, voiceProcessing: processing, receiver: prefersReceiver)
            } catch {
                stop()
            }
            onConfigurationChange?()
        }
    }
}
