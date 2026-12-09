import Foundation
#if os(iOS)
import UserNotifications
#endif

/// 通知をタップしたときに立てる印。画面ができる前に届いても、あとから拾える。
@MainActor
final class IncomingCallCenter {
    static let shared = IncomingCallCenter()
    static let notification = Notification.Name("incomingCallRequested")
    private(set) var pending = false

    func request() {
        pending = true
        NotificationCenter.default.post(name: Self.notification, object: nil)
    }

    func consume() {
        pending = false
    }
}

enum CallNotifier {
    static let action = "startIncomingCall"

    /// 保存されている時刻で、毎日の通知を入れ直す。
    static func sync(_ items: [CallReminder]) async {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix("call-") }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
                || settings.authorizationStatus == .ephemeral else { return }
        for item in items where item.isValid {
            let content = UNMutableNotificationContent()
            content.title = "☎️ AIちゃんから電話です♪"
            content.body = "AIちゃんが話したいそうです。タップしてスマホを10秒程 耳にあて続けると、AIちゃんがあなたに話しかけます。"
            content.sound = UNNotificationSound(named: UNNotificationSoundName("incoming-call.caf"))
            content.userInfo = ["action": action]
            var components = DateComponents()
            components.hour = item.hour
            components.minute = item.minute
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            let request = UNNotificationRequest(identifier: item.notificationID, content: content, trigger: trigger)
            try? await center.add(request)
        }
        #endif
    }

    /// 通知を許可してもらう。すでに拒否されているときは false。
    static func ensureAuthorization() async -> Bool {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .denied:
            return false
        @unknown default:
            return false
        }
        #else
        return false
        #endif
    }
}
