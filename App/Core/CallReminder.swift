import Foundation

/// 毎日鳴らす、声かけの時刻。
struct CallReminder: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var hour: Int
    var minute: Int

    init(id: UUID = UUID(), hour: Int, minute: Int) {
        self.id = id
        self.hour = hour
        self.minute = minute
    }

    var isValid: Bool { (0...23).contains(hour) && (0...59).contains(minute) }

    /// 通知の識別子。同じ時刻は同じ通知になる。
    var notificationID: String { String(format: "call-%02d-%02d", hour, minute) }

    var label: String { String(format: "%02d:%02d", hour, minute) }

    /// まだ無い時刻なら、時刻順に足して返す。無効な時刻や重複は nil。
    static func adding(_ time: CallReminder, to items: [CallReminder]) -> [CallReminder]? {
        guard time.isValid else { return nil }
        if items.contains(where: { $0.hour == time.hour && $0.minute == time.minute }) { return nil }
        return (items + [time]).sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }

    /// 指定した項目の時刻を変えて、時刻順に返す。同じ時刻のままなら並びだけ整える。
    /// 見つからない、無効、他の項目と重複するときは nil。
    static func replacing(_ id: UUID, hour: Int, minute: Int, in items: [CallReminder]) -> [CallReminder]? {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        if items.contains(where: { $0.id != id && $0.hour == hour && $0.minute == minute }) { return nil }
        var next = items
        next[index].hour = hour
        next[index].minute = minute
        return next.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }
}

enum CallReminderStore {
    static let key = "callReminders"

    static func load(from defaults: UserDefaults = .standard) -> [CallReminder] {
        guard let data = defaults.data(forKey: key),
              let items = try? JSONDecoder().decode([CallReminder].self, from: data) else { return [] }
        return items.filter(\.isValid).sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
    }

    static func save(_ items: [CallReminder], to defaults: UserDefaults = .standard) {
        let valid = items.filter(\.isValid).sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        guard let data = try? JSONEncoder().encode(valid) else { return }
        defaults.set(data, forKey: key)
    }
}
