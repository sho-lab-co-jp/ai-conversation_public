import Foundation
import SBV2CoreML

/// 口：Style-Bert-VITS2 を Core ML で動かし、文章を音声（PCM）にする。端末内で完結する。
@MainActor
final class VoiceEngine {
    private let synthesizer = SpeechSynthesizer()
    private(set) var info: VoiceInfo?
    private(set) var options = SpeechOptions()
    private(set) var loadedPaths: String?

    var isReady: Bool { info != nil }
    var styles: [String] { info?.styles.keys.sorted() ?? [] }

    /// モデルを読み込み、1 回試しに合成して準備を済ませる。
    func prepare(paths: ModelPaths, style: String, speed: Double) async throws {
        let key = "\(paths.bert.path)|\(paths.voice.path)"
        if loadedPaths != key || info == nil {
            info = nil
            let loaded = try await synthesizer.load(paths)
            info = loaded
            loadedPaths = key
        }
        apply(style: style, speed: speed)
        try await synthesizer.warmUp(options: options)
    }

    /// 声のスタイル・速さを変える。モデルの読み直しは要らない。
    func apply(style: String, speed: Double) {
        guard let info else { return }
        let resolvedStyle = info.styles[style] != nil
            ? style
            : (info.styles["Neutral"] != nil ? "Neutral" : info.styles.min { $0.value < $1.value }?.key ?? "Neutral")
        let speaker = info.speakers.values.min() ?? 0
        let clamped = Float(min(max(speed, 0.5), 3.0))
        options = SpeechOptions(speakerID: speaker, style: resolvedStyle, speed: clamped)
    }

    func synthesize(_ text: String) async throws -> SpeechChunk {
        try await synthesizer.synthesize(text, options: options)
    }

    /// 合成中のものを取り消す（モデルは残す）。
    func cancel() {
        synthesizer.cancel()
    }
}
