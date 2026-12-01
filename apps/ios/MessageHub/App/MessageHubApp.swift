import SwiftUI

@main
struct MessageHubApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app: AppModel
    @Environment(\.scenePhase) private var phase

    init() {
        // `-demo` answers every request from built-in sample chats (screenshots and UI tests); `-reset` starts signed out.
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-reset") { Prefs.server = "" }
        let model = AppModel(demo: args.contains("-demo"))
        _app = State(initialValue: model)
        Notifications.shared.app = model
        Media.shared.app = model
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .onChange(of: phase, initial: true) { _, p in app.setActive(p == .active) }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    Media.shared.clearMemory()
                }
        }
    }
}

/// Sign-in, or the inbox beside (iPad) or in front of (iPhone) the open chat.
struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            if app.signedIn {
                MainView()
            } else {
                LoginView()
            }
        }
        .alert("Message Hub", isPresented: Binding(get: { app.error != nil }, set: { if !$0 { app.error = nil } })) {
            Button("OK", role: .cancel) { app.error = nil }
        } message: {
            Text(app.error ?? "")
        }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var app
    @State private var selection: String?
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            InboxView(selection: $selection)
        } detail: {
            if let tid = selection {
                ChatView(tid: tid).id(tid)
            } else {
                ContentUnavailableView("No Conversation Selected", systemImage: "bubble.left.and.bubble.right",
                                       description: Text("Choose a conversation from the list."))
            }
        }
        .onChange(of: app.navigateTo) { _, tid in
            guard let tid else { return }
            selection = tid
            app.navigateTo = nil
        }
        .onChange(of: selection) { old, new in
            if new == nil, let old { app.closeChat(old) }
        }
    }
}
