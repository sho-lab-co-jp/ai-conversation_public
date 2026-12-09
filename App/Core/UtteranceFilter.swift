import Foundation

/// 聞き取った言葉が、返事をするに値するか。雑音や息を「あ」「ん」などの 1 文字として拾うことがあるので、それは無視する。
enum UtteranceFilter {
    static func isMeaningful(_ text: String) -> Bool {
        let letters = text.filter { $0.isLetter || $0.isNumber }
        if letters.count >= 2 { return true }
        guard let only = letters.first else { return false }
        // 1 文字でも、漢字・数字・アルファベットなら意味があるとみなす（「嫌」「5」など）。ひらがな・カタカナ 1 文字は無視する。
        return !only.unicodeScalars.allSatisfy { (0x3040...0x30FF).contains($0.value) || (0xFF66...0xFF9F).contains($0.value) }
    }
}
