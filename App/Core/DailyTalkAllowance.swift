import Foundation

/// アプリに入っている APIキーで話せる、1日の時間。自分のキーを入れた端末では使わない。
struct DailyTalkAllowance: Equatable, Sendable {
    static let limit: TimeInterval = 15 * 60
    static let exhaustedMessage = "今日の15分を使い切りました。設定で自分の Gemini APIキーを入れると、この端末では上限なく話せます。"

    /// `yyyy-MM-dd`。空なら、まだその日の記録がない。
    var day: String
    var usedSeconds: TimeInterval

    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// 日付が変わっていたら、使った時間を 0 に戻した値。
    func normalized(at date: Date, calendar: Calendar = .current) -> DailyTalkAllowance {
        let key = Self.dayKey(for: date, calendar: calendar)
        guard day == key else { return DailyTalkAllowance(day: key, usedSeconds: 0) }
        return self
    }

    func remaining(at date: Date, calendar: Calendar = .current) -> TimeInterval {
        max(0, Self.limit - normalized(at: date, calendar: calendar).usedSeconds)
    }

    mutating func add(_ seconds: TimeInterval, at date: Date, calendar: Calendar = .current) {
        guard seconds > 0 else { return }
        var current = normalized(at: date, calendar: calendar)
        current.usedSeconds = min(Self.limit, current.usedSeconds + seconds)
        self = current
    }

    /// 設定に入っている文字列が、アプリへ埋め込んだキーとは別のキーか。
    /// 同じキーを貼り付けただけでは、上限は外れない。
    static func usesOwnKey(typed: String, bundled: String) -> Bool {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let embedded = bundled.trimmingCharacters(in: .whitespacesAndNewlines)
        return !key.isEmpty && key != embedded
    }

    /// 残っているあいだだけ出す短い表示。使い切りは、説明の文のほうに任せる。
    static func remainingLabel(seconds: TimeInterval) -> String? {
        let whole = Int(seconds.rounded(.down))
        guard whole > 0 else { return nil }
        let minutes = whole / 60
        if minutes >= 1 { return "今日の残り \(minutes)分" }
        return "今日の残り \(whole)秒"
    }
}

/// その日に会話していた秒数。端末内の UserDefaults に置く。
enum DailyTalkAllowanceStore {
    static let dayKey = "dailyTalkDay"
    static let usedKey = "dailyTalkSeconds"

    static func load(from defaults: UserDefaults = .standard) -> DailyTalkAllowance {
        DailyTalkAllowance(
            day: defaults.string(forKey: dayKey) ?? "",
            usedSeconds: defaults.object(forKey: usedKey) as? Double ?? 0
        )
    }

    static func save(_ value: DailyTalkAllowance, to defaults: UserDefaults = .standard) {
        defaults.set(value.day, forKey: dayKey)
        defaults.set(value.usedSeconds, forKey: usedKey)
    }
}
