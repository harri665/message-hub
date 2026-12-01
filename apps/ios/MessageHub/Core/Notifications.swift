import Foundation
import UIKit
import UserNotifications

/// Notifications for new messages. With push set up on the hub (APNS_* settings) they come from the hub through
/// Apple's push service, so they arrive while the app is closed, like the desktop app's background mode. Without it,
/// the app posts them itself from the live feed while it runs. Each one carries its chat: tapping opens it, Reply
/// answers from the notification, and opening a chat clears its notifications.
@MainActor
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifications()
    weak var app: AppModel?

    nonisolated static let category = "message"
    nonisolated static let replyAction = "reply"
    nonisolated static let readAction = "read"

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    func configure() {
        center.delegate = self
        let reply = UNTextInputNotificationAction(identifier: Self.replyAction, title: "Reply", options: [],
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        let read = UNNotificationAction(identifier: Self.readAction, title: "Mark as Read", options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [reply, read], intentIdentifiers: [],
                                                                 options: [])])
    }

    /// Asks once (after sign-in), then registers with Apple's push service whenever allowed.
    func registerIfAllowed(demo: Bool = false) {
        guard !demo, app?.demo != true else { return }
        center.getNotificationSettings { settings in
            Task { @MainActor in
                switch settings.authorizationStatus {
                case .notDetermined:
                    let ok = (try? await self.center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
                    if ok { UIApplication.shared.registerForRemoteNotifications() }
                case .authorized, .provisional, .ephemeral:
                    UIApplication.shared.registerForRemoteNotifications()
                default:
                    break
                }
            }
        }
    }

    func post(tid: String, title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        c.threadIdentifier = tid
        c.categoryIdentifier = Self.category
        c.userInfo = ["tid": tid]
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    /// Clears a chat's notifications once it is on screen.
    func withdraw(tid: String) {
        center.getDeliveredNotifications { list in
            let ids = list.filter { $0.request.content.threadIdentifier == tid || ($0.request.content.userInfo["tid"] as? String) == tid }
                .map(\.request.identifier)
            if !ids.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    func setBadge(_ n: Int) {
        center.setBadgeCount(n) { _ in }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        let tid = notification.request.content.userInfo["tid"] as? String ?? notification.request.content.threadIdentifier
        let reading = await MainActor.run { () -> Bool in
            guard let app = self.app else { return false }
            if !tid.isEmpty { app.scheduleThreads(0) }
            return app.active && app.chat?.tid == tid
        }
        return reading ? [] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let tid = info["tid"] as? String ?? response.notification.request.content.threadIdentifier
        guard !tid.isEmpty else { return }
        switch response.actionIdentifier {
        case Self.replyAction:
            let text = (response as? UNTextInputNotificationResponse)?.userText ?? ""
            _ = await self.reply(tid: tid, text: text)
        case Self.readAction:
            await MainActor.run { self.app?.markRead(tid) }
        default:
            await MainActor.run { self.app?.navigateTo = tid }
        }
    }

    private func reply(tid: String, text: String) async -> Bool {
        guard let app else { return false }
        return await app.sendTo(tid, text: text)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Before launch finishes, so a tap on the notification that launched the app is delivered.
        MainActor.assumeIsolated { Notifications.shared.configure() }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in
            Prefs.pushToken = token
            Notifications.shared.app?.registerPush(token: token)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // No push (a build without the push entitlement, or the simulator): live-feed notifications still work in front.
    }
}
