import Foundation

/// AI の返答を、音声合成でそのまま読める日本語に整える。
/// 記号・Markdown・絵文字・URL を取り除き、読めない文なら空文字を返す。
enum SpeechTextCleaner {
    static func clean(_ text: String) -> String {
        var s = text

        // [ラベル](URL) → ラベル
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        // URL は読まない
        s = s.replacingOccurrences(of: #"https?://[^\s　]+"#, with: "", options: .regularExpression)
        // 行頭の見出し・箇条書き・番号
        s = s.replacingOccurrences(of: #"(?m)^[ \t　]*(#{1,6}|[-*+・●■◆▶]|\d{1,2}[.)．])[ \t　]+"#, with: "",
                                   options: .regularExpression)
        // 強調・コードの記号
        for token in ["**", "__", "~~", "`", "*", "#", "|"] {
            s = s.replacingOccurrences(of: token, with: "")
        }
        // 「3〜5」は「3から5」、それ以外の波ダッシュは長音にする
        s = s.replacingOccurrences(of: #"(\d)\s*[〜～~]\s*(\d)"#, with: "$1から$2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[〜～]"#, with: "ー", options: .regularExpression)
        // 括弧書きの顔文字など、読めない記号だけの括弧を消す
        s = s.replacingOccurrences(of: #"[（(][^\p{L}\p{N}）)]*[）)]"#, with: "", options: .regularExpression)

        s = removingEmoji(s)

        // 改行・連続する空白を 1 つにまとめる
        s = s.replacingOccurrences(of: #"[\s　]+"#, with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)

        // 文頭に残った閉じ括弧や読点は読まない
        let leading: Set<Character> = ["、", "。", "，", "．", ",", ".", "」", "』", "）", ")", " "]
        while let first = s.first, leading.contains(first) {
            s.removeFirst()
        }

        // 文字・数字が 1 つもなければ読み上げない
        guard s.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) })
        else { return "" }
        return s
    }

    static func removingEmoji(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !isEmojiLike(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    private static func isEmojiLike(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200D, 0xFE0E, 0xFE0F, 0x20E3: return true          // 結合子・異体字セレクタ
        case 0x1F3FB...0x1F3FF: return true                       // 肌の色
        case 0xE0020...0xE007F: return true                       // タグ文字
        default: break
        }
        let properties = scalar.properties
        if properties.isEmojiPresentation { return true }
        // 数字や # など ASCII の「絵文字にもなる文字」は残す
        return properties.isEmoji && scalar.value > 0x238C
    }
}
