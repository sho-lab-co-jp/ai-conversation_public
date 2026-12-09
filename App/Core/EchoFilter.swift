import Foundation

/// 聞こえた言葉が、いま自分（AI）が話している言葉の聞き返し（エコー）かどうかを見分ける。
/// エコー除去が効き始める前の出だしなどで、自分の声を相手の声として拾うことがあるため。
enum EchoFilter {
    /// `heard` が `spoken` のどこかとほぼ同じ文言なら true。
    static func isEcho(_ heard: String, spoken: String, tolerance: Double = 0.34) -> Bool {
        let pattern = normalize(heard), text = normalize(spoken)
        guard !pattern.isEmpty, !text.isEmpty else { return false }
        let distance = approximateDistance(of: pattern, in: text)
        return Double(distance) <= Double(pattern.count) * tolerance
    }

    private static func normalize(_ text: String) -> [Character] {
        Array(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// `pattern` と、`text` の中でいちばん近い部分との編集距離（Sellers の方法）。
    static func approximateDistance(of pattern: [Character], in text: [Character]) -> Int {
        var column = Array(0...pattern.count)
        var best = pattern.count
        for character in text {
            var diagonal = column[0]
            column[0] = 0
            for row in 1...pattern.count {
                let above = column[row]
                let cost = pattern[row - 1] == character ? 0 : 1
                column[row] = min(diagonal + cost, above + 1, column[row - 1] + 1)
                diagonal = above
            }
            best = min(best, column[pattern.count])
        }
        return best
    }
}
