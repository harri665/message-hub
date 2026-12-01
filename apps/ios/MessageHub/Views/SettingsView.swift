import SwiftUI
import UserNotifications

/// The desktop app's gear menu: the hub (its web settings for BlueBubbles, WhatsApp linking and Claude tokens), today's
/// AI use, notifications, the version, and Sign Out.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var notificationStatus = "Checking\u{2026}"

    var body: some View {
        NavigationStack {
            List {
                Section("Hub") {
                    LabeledContent("Address", value: URL(string: app.server)?.host ?? app.server)
                    LabeledContent("Connection", value: app.demo ? "Demo" : app.online ? "Live" : "Connecting\u{2026}")
                    if !app.statusText.isEmpty {
                        Text(app.statusText).font(.footnote).foregroundStyle(app.statusWarn ? Color.orange : Color.secondary)
                    }
                    Button("Hub Settings\u{2026}") { if let u = app.hubSettingsURL { openURL(u) } }
                }
                if let ai = app.aiUsage {
                    Section("AI today") {
                        LabeledContent(ai.owner.isEmpty ? "Used by this hub" : "Used by " + ai.owner, value: "\(ai.hubUsed.formatted()) Neurons")
                        LabeledContent(ai.accountKnown ? "Left on account" : "Left (this hub only)",
                                       value: "\(ai.remaining.formatted()) of \(ai.limit.formatted())")
                    }
                }
                Section {
                    LabeledContent("Notifications", value: notificationStatus)
                    Button("Notification Settings\u{2026}") {
                        if let u = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(u) }
                    }
                } header: {
                    Text("Notifications")
                } footer: {
                    Text(app.pushActive
                         ? "New messages arrive through your hub even while Message Hub is closed. Muted and archived chats stay quiet."
                         : "Your hub isn't set up to send push notifications, so you're notified while Message Hub is open. See the hub's README, Push notifications.")
                }
                Section {
                    LabeledContent("Version", value: Self.version)
                    Button("Sign Out", role: .destructive) {
                        app.logout()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                let s = await UNUserNotificationCenter.current().notificationSettings()
                switch s.authorizationStatus {
                case .authorized, .provisional, .ephemeral: notificationStatus = app.pushActive ? "On (push)" : "On (while open)"
                case .denied: notificationStatus = "Off"
                default: notificationStatus = "Not asked yet"
                }
            }
        }
    }

    static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}
