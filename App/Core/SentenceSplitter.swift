import Foundation

/// Gemini が少しずつ返す文章を、読み上げに向いた「文」の単位へ切り出す。
///
/// 1 文目が届いた時点で音声合成を始められるので、全文を待つより早く話し始められる。
struct SentenceSplitter {
    /// 句点がなくてもこの長さを超えたら、最後の読点で区切る。
    var softLimit = 48
    /// 句読点がまったくなくても、この長さで区切る。
    var hardLimit = 120
    /// 最初の 1 文だけは最初の読点でも区切る（「そうですね、」をすぐ話し始めるため）。
    var splitFirstAtComma = true
    private(set) var buffer = ""
    private var emitted = 0

    static let terminators: Set<Character> = ["。", "！", "？", "!", "?", "\n", "♪", "…"]
    static let closers: Set<Character> = ["」", "』", "）", ")", "】", "”", "’", "〉", "》", "]"]
    static let commas: Set<Character> = ["、", "，", ","]

    init(softLimit: Int = 48, hardLimit: Int = 120, splitFirstAtComma: Bool = true) {
        self.softLimit = softLimit
        self.hardLimit = max(hardLimit, softLimit)
        self.splitFirstAtComma = splitFirstAtComma
    }

    /// 届いた文字列を足し、言い切った文があれば返す。
    mutating func append(_ text: String) -> [String] {
        buffer += text
        var sentences: [String] = []
        while let sentence = nextSentence() {
            sentences.append(sentence)
            emitted += 1
        }
        return sentences
    }

    /// 最後に残った文字列を返して空にする。
    mutating func flush() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }

    private mutating func nextSentence() -> String? {
        let characters = Array(buffer)
        guard !characters.isEmpty else { return nil }
        let terminator = characters.firstIndex(where: { Self.terminators.contains($0) })

        if splitFirstAtComma, emitted == 0,
           let comma = characters.firstIndex(where: { Self.commas.contains($0) }), comma >= 2,
           terminator.map({ comma < $0 }) ?? true {
            return take(characters, upTo: comma + 1) ?? nextSentence()
        }

        if let index = terminator {
            var end = index + 1
            // 「！？」「。」」のような続きの記号も同じ文に含める。
            while end < characters.count,
                  Self.terminators.contains(characters[end]) || Self.closers.contains(characters[end]) {
                end += 1
            }
            // 記号の並びがまだ続くかもしれないので、改行以外は次の文字が届くまで待つ。
            if end == characters.count && characters[index] != "\n" {
                return nil
            }
            return take(characters, upTo: end) ?? nextSentence()
        }

        if characters.count >= softLimit,
           let comma = characters.lastIndex(where: { Self.commas.contains($0) }), comma >= 8 {
            return take(characters, upTo: comma + 1) ?? nextSentence()
        }
        if characters.count >= hardLimit {
            return take(characters, upTo: hardLimit) ?? nextSentence()
        }
        return nil
    }

    /// 先頭から `end` 文字を取り出す。空白だけなら捨てて nil。
    private mutating func take(_ characters: [Character], upTo end: Int) -> String? {
        let sentence = String(characters[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = String(characters[end...])
        return sentence.isEmpty ? nil : sentence
    }
}
