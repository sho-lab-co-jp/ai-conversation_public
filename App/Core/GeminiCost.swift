import Foundation

/// モデルごとの Standard・有料料金。100万トークンあたりのドル。1ドル = 160.55円。
///
/// このアプリは文字だけを送る。キャッシュの保管料（時間課金）は発生しないので、
/// キャッシュ分は読み出しの単価だけを使う。
struct GeminiModelPrice: Equatable, Sendable {
    var id: String
    /// 文字・画像・動画の入力。
    var textInputDollarsPerMillion: Decimal
    /// 音声の入力。3.5 Flash-Lite は文字と同じ。
    var audioInputDollarsPerMillion: Decimal
    /// キャッシュから読んだ入力。
    var cachedTextDollarsPerMillion: Decimal
    /// 出力。思考トークンを含む。
    var outputDollarsPerMillion: Decimal

    static let yenPerDollar = Decimal(string: "160.55")!

    /// 確認した料金表。モデル名がここに無いときは、円の概算を出さない。
    static let catalog: [GeminiModelPrice] = [
        // Gemini 3.1 Flash-Lite。2026-12-08 の表。
        GeminiModelPrice(
            id: "gemini-3.1-flash-lite",
            textInputDollarsPerMillion: Decimal(string: "0.25")!,
            audioInputDollarsPerMillion: Decimal(string: "0.50")!,
            cachedTextDollarsPerMillion: Decimal(string: "0.025")!,
            outputDollarsPerMillion: Decimal(string: "1.50")!),
        // Gemini 3.5 Flash-Lite。2026-12-09 の Standard 有料枠。
        // 入力は文字・画像・動画・音声がいずれも 0.30 ドル。キャッシュの読み出しは 0.03 ドル。
        // 保管料 1.00 ドル / 100万トークン / 時は、このアプリでは発生しない。
        GeminiModelPrice(
            id: "gemini-3.5-flash-lite",
            textInputDollarsPerMillion: Decimal(string: "0.30")!,
            audioInputDollarsPerMillion: Decimal(string: "0.30")!,
            cachedTextDollarsPerMillion: Decimal(string: "0.03")!,
            outputDollarsPerMillion: Decimal(string: "2.50")!),
    ]

    /// `models/gemini-3.5-flash-lite` のようなパス付きでも、末尾のモデル名で探す。
    static func price(for model: String) -> GeminiModelPrice? {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let name = trimmed.split(separator: "/").last.map(String.init)?.lowercased() ?? ""
        return catalog.first { $0.id == name }
    }
}

/// あるモデルで使ったトークン数と、円での概算。
struct GeminiUsage: Codable, Equatable, Sendable {
    var textInputTokens = 0
    var audioInputTokens = 0
    var cachedTextTokens = 0
    var outputTokens = 0
    /// このトークンを使ったモデル。古い記録に名前が無いときは 3.1 Flash-Lite として扱う。
    var model = "gemini-3.1-flash-lite"

    var hasTokens: Bool {
        textInputTokens + audioInputTokens + cachedTextTokens + outputTokens > 0
    }

    var estimatedYen: Decimal {
        guard let price = GeminiModelPrice.price(for: model) else { return 0 }
        return yen(at: price)
    }

    func yen(at price: GeminiModelPrice) -> Decimal {
        let million = Decimal(1_000_000)
        let dollars = Decimal(textInputTokens) * price.textInputDollarsPerMillion / million
            + Decimal(audioInputTokens) * price.audioInputDollarsPerMillion / million
            + Decimal(cachedTextTokens) * price.cachedTextDollarsPerMillion / million
            + Decimal(outputTokens) * price.outputDollarsPerMillion / million
        return dollars * GeminiModelPrice.yenPerDollar
    }

    /// 会話の末尾や履歴に置く、小さい表示。「gemini-3.5-flash-lite 概算 0.13円」。
    /// トークンが無ければ nil。料金表が無いモデルは、円を出さずその旨を返す。
    var costLabel: String? {
        guard hasTokens else { return nil }
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = name.isEmpty ? "gemini-3.1-flash-lite" : name
        guard let price = GeminiModelPrice.price(for: shown) else {
            return "\(shown) の料金表がありません"
        }
        return "\(price.id) 概算 \(Self.formatYen(yen(at: price)))"
    }

    mutating func add(_ other: GeminiUsage) {
        if !other.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model = other.model
        }
        textInputTokens += other.textInputTokens
        audioInputTokens += other.audioInputTokens
        cachedTextTokens += other.cachedTextTokens
        outputTokens += other.outputTokens
    }

    private enum CodingKeys: String, CodingKey {
        case textInputTokens, audioInputTokens, cachedTextTokens, outputTokens, model
    }

    init(textInputTokens: Int = 0, audioInputTokens: Int = 0, cachedTextTokens: Int = 0,
         outputTokens: Int = 0, model: String = "gemini-3.1-flash-lite") {
        self.textInputTokens = textInputTokens
        self.audioInputTokens = audioInputTokens
        self.cachedTextTokens = cachedTextTokens
        self.outputTokens = outputTokens
        self.model = model
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        textInputTokens = try container.decodeIfPresent(Int.self, forKey: .textInputTokens) ?? 0
        audioInputTokens = try container.decodeIfPresent(Int.self, forKey: .audioInputTokens) ?? 0
        cachedTextTokens = try container.decodeIfPresent(Int.self, forKey: .cachedTextTokens) ?? 0
        outputTokens = try container.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? "gemini-3.1-flash-lite"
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
