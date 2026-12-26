import SwiftUI
import UserNotifications

@main struct ForetopApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @State private var lock = AppLock()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(lock)
                .tint(.starboard)
                .onOpenURL { model.open(link: $0.absoluteString) }
                .onAppear {
                    delegate.model = model
                    #if DEBUG
                    model.openLaunchLink()
                    #endif
                }
                .onChange(of: phase) { _, phase in
                    switch phase {
                    case .active:
                        MediaProxy.shared.start()
                        lock.becameActive()
                        // Reconnect after iOS suspended the socket.
                        if let session = model.session, session.socket.status == .offline { Task { await session.connect() } }
                    case .background:
                        lock.enteredBackground()
                        if !PlaybackActivity.isActive { model.session?.suspend() }
                    default: break
                    }
                }
        }
    }
}

/// Tells the app that audio or Picture in Picture still needs the connection in the background.
enum PlaybackActivity { static var isActive = false }

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var model: AppModel? {
        didSet {
            guard let pending = pendingLink else { return }
            pendingLink = nil
            model?.open(link: pending.0, serverID: pending.1)
        }
    }
    private var pendingLink: (String, UUID?)?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        PushRegistration.shared.received(token: token)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        PushRegistration.shared.failed(error)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let link = info["url"] as? String ?? "/"
        let server = (info["server"] as? String).flatMap(UUID.init(uuidString:))
        await MainActor.run {
            if let model { model.open(link: link, serverID: server) } else { pendingLink = (link, server) }
        }
    }
}
