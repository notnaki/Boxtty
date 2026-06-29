import AppKit
import UserNotifications

/// Routes a tapped notification back to opening its thread. Kept as a small NSObject delegate
/// since AppState isn't an NSObject.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((Int) -> Void)?

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let id = response.notification.request.content.userInfo["threadId"] as? Int {
            let cb = onOpen
            Task { @MainActor in NSApp.activate(ignoringOtherApps: true); cb?(id) }
        }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
