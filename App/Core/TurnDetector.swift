import Foundation

/// 「相手が話し終えたか」を判断する。
///
/// 主な手がかりは音声認識の結果の変化。話している間は途中結果がこまめに更新されるので、
/// 一定時間更新が止まったら話し終わりとみなす。マイクの音量も補助に使い、
/// まだ声が出ているうちは待つ（ただし周りがうるさくても待ちすぎない）。
struct TurnDetector {
    /// 認識結果が止まってから話し終わりとみなすまでの秒数。
    var silenceTimeout: TimeInterval
    /// 1 回の発話の上限。超えたら途中でも区切る。
    var maxTurnDuration: TimeInterval = 45

    private(set) var hasText = false
    private(set) var lastTextChange: TimeInterval?
    private(set) var lastVoice: TimeInterval?
    private(set) var turnStart: TimeInterval?
    /// 周りの雑音の大きさ（dBFS）。ゆっくり追従する。
    private(set) var noiseFloor: Float = -55
    private var lastText = ""

    init(silenceTimeout: TimeInterval = 1.0, maxTurnDuration: TimeInterval = 45) {
        self.silenceTimeout = silenceTimeout
        self.maxTurnDuration = maxTurnDuration
    }

    mutating func reset() {
        hasText = false
        lastTextChange = nil
        lastVoice = nil
        turnStart = nil
        lastText = ""
    }

    /// 認識中の全文（確定分＋途中結果）を渡す。
    mutating func observe(text: String, at now: TimeInterval) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != lastText else { return }
        lastText = trimmed
        lastTextChange = now
        if !trimmed.isEmpty {
            hasText = true
            if turnStart == nil { turnStart = now }
        }
    }

    /// マイクの音量（dBFS）を渡す。
    mutating func observe(level: Float, at now: TimeInterval) {
        guard level.isFinite else { return }
        if level < noiseFloor {
            noiseFloor = noiseFloor * 0.7 + level * 0.3      // 静かになったらすぐ下げる
        } else {
            noiseFloor += (level - noiseFloor) * 0.002        // 大きい音にはゆっくり慣れる
        }
        if isVoice(level) { lastVoice = now }
    }

    func isVoice(_ level: Float) -> Bool {
        level > max(noiseFloor + 10, -55)
    }

    func shouldEndTurn(at now: TimeInterval) -> Bool {
        guard hasText, let lastChange = lastTextChange else { return false }
        if let start = turnStart, now - start >= maxTurnDuration { return true }
        let textSilence = now - lastChange
        guard textSilence >= silenceTimeout else { return false }
        let voiceSilence = lastVoice.map { now - $0 } ?? .infinity
        // 声が止まっていれば終わり。雑音で音量が下がらなくても、倍の時間待ったら終わり。
        return voiceSilence >= silenceTimeout * 0.6 || textSilence >= silenceTimeout * 2
    }
}
