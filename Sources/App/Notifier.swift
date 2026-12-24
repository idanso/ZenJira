#if canImport(AppKit)
import AppKit
import UserNotifications

/// Shows macOS notifications. Clicking one opens the issue.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var open: (String) -> Void = { _ in }

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asked only when the person turns on their first alert.
    func requestPermission() { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }

    func show(_ changes: [ViewChange]) {
        for change in changes.prefix(5) {
            let content = UNMutableNotificationContent()
            content.title = change.title
            content.body = change.body
            content.threadIdentifier = change.key
            content.userInfo = ["key": change.key]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let key = response.notification.request.content.userInfo["key"] as? String, issueKey(in: key) == key {
            DispatchQueue.main.async { self.open(key) }
        }
        completionHandler()
    }
}
#endif
