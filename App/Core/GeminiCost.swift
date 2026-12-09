import Foundation

/// Gemini 3.1 Flash-Lite（Standard・有料）のトークン数と、円での概算。
///
/// 料金は 2026-12-08 の表。100万トークンあたり、入力テキスト 0.25 ドル、入力音声 0.50 ドル、
/// キャッシュされた入力テキスト 0.025 ドル、出力（思考トークンを含む）1.50 ドル。1 ドル = 160.55 円。
/// このアプリは文字だけを送る。キャッシュの保管料（時間課金）は発生しない。
struct GeminiUsage: Codable, Equatable, Sendable {
    var textInputTokens = 0
    var audioInputTokens = 0
    var cachedTextTokens = 0
    var outputTokens = 0

    static let yenPerDollar = Decimal(string: "160.55")!
    static let textInputDollarsPerMillion = Decimal(string: "0.25")!
    static let audioInputDollarsPerMillion = Decimal(string: "0.50")!
    static let cachedTextDollarsPerMillion = Decimal(string: "0.025")!
    static let outputDollarsPerMillion = Decimal(string: "1.50")!

    var hasTokens: Bool {
        textInputTokens + audioInputTokens + cachedTextTokens + outputTokens > 0
    }

    var estimatedYen: Decimal {
        let million = Decimal(1_000_000)
        let dollars = Decimal(textInputTokens) * Self.textInputDollarsPerMillion / million
            + Decimal(audioInputTokens) * Self.audioInputDollarsPerMillion / million
            + Decimal(cachedTextTokens) * Self.cachedTextDollarsPerMillion / million
            + Decimal(outputTokens) * Self.outputDollarsPerMillion / million
        return dollars * Self.yenPerDollar
    }

    /// 会話の末尾や履歴に置く、小さい表示。「概算 0.13円」。トークンが無ければ nil。
    var costLabel: String? {
        guard hasTokens else { return nil }
        return "概算 \(Self.formatYen(estimatedYen))"
    }

    mutating func add(_ other: GeminiUsage) {
        textInputTokens += other.textInputTokens
        audioInputTokens += other.audioInputTokens
        cachedTextTokens += other.cachedTextTokens
        outputTokens += other.outputTokens
    }

    /// 小数第2位まで。四捨五入して 0.00 円になるときは「0.01円未満」。
    static func formatYen(_ yen: Decimal) -> String {
        var rounded = Decimal()
        var source = yen
        NSDecimalRound(&rounded, &source, 2, .plain)
        if rounded == 0 { return "0.01円未満" }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return (formatter.string(from: rounded as NSDecimalNumber) ?? "0.00") + "円"
    }
}

/// ストリームの最後に付く `usageMetadata`。
struct GeminiUsageMetadata: Decodable, Sendable {
    struct Modality: Decodable, Sendable {
        var modality: String?
        var tokenCount: Int?
    }

    var promptTokenCount: Int?
    var candidatesTokenCount: Int?
    var thoughtsTokenCount: Int?
    var cachedContentTokenCount: Int?
    var promptTokensDetails: [Modality]?

    func usage() -> GeminiUsage {
        let prompt = max(promptTokenCount ?? 0, 0)
        let cached = min(max(cachedContentTokenCount ?? 0, 0), prompt)
        let audioInPrompt = promptTokensDetails?
            .filter { $0.modality?.uppercased() == "AUDIO" }
            .compactMap(\.tokenCount)
            .reduce(0, +) ?? 0
        let audio = min(max(audioInPrompt, 0), max(0, prompt - cached))
        return GeminiUsage(
            textInputTokens: max(0, prompt - cached - audio),
            audioInputTokens: audio,
            cachedTextTokens: cached,
            outputTokens: max(candidatesTokenCount ?? 0, 0) + max(thoughtsTokenCount ?? 0, 0))
    }
}
