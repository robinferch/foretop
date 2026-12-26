import SwiftUI
import UserNotifications

struct NotificationsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var push = PushRegistration.shared
    @State private var relay = ""
    @State private var accessKey = ""
    @State private var isWorking = false
    @State private var isDenied = false

    private var settings: JSONValue { session.config.raw["notifications"] }
    private var isReady: Bool { settings["enabled"].bool == true || session.config.cameras.contains { $0.raw["notifications"]["enabled"].bool == true } }

    var body: some View {
        Form {
            if !isReady {
                Section {
                    Label("Notifications are off on this Frigate server.", systemImage: "bell.slash")
                    if session.isAdmin { NavigationLink("Turn On in Frigate", value: Route.setting(.section("notifications"))) }
                } footer: { Text(session.isAdmin ? "Frigate also needs a contact email address there." : "Ask an admin to turn them on.") }
            }
            Section {
                if push.isOn(session.id) {
                    LabeledContent("This device") { Label("Gets alerts", systemImage: "checkmark.circle.fill").foregroundStyle(Color.starboard) }
                    Button("Send Test Alert") { session.socket.send("notification_test", ""); model.show(.info, String(localized: "Test sent. It should arrive in a few seconds.")) }
                    Button("Turn Off on This Device", role: .destructive) { Task { isWorking = true; await push.disable(session.id); isWorking = false } }.disabled(isWorking)
                } else {
                    TextField("Address", text: $relay, prompt: Text(verbatim: "https://push.example.com")).keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Access key (optional)", text: $accessKey)
                    Button { Task { await enable() } } label: { HStack { Text("Turn On Alerts"); Spacer(); if isWorking { ProgressView() } } }.disabled(relay.isEmpty || isWorking || !isReady)
                }
                if isDenied { Button("Open iOS Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) } } }
            } header: { Text("Alerts") } footer: {
                Text("Frigate sends alerts through a small relay to Apple. They are encrypted on your server and only this device can read them.")
            }
            Section {
                ForEach(session.cameras) { camera in CameraAlerts(camera: camera) }
            } header: { Text("Cameras") } footer: { Text("Pausing applies to everyone who gets alerts from this server.") }
            if session.isAdmin, isReady { Section { NavigationLink("Frigate's Notification Settings", value: Route.setting(.section("notifications"))) } }
        }
        .navigationTitle("Notifications")
        .task {
            relay = ProfileStore.defaults.string(forKey: "pushRelay") ?? PushRegistration.defaultRelay
            accessKey = PushRegistration.accessKey
            isDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        }
    }

    private func enable() async {
        isWorking = true
        await model.perform(String(localized: "Alerts are on")) { try await push.enable(session, relay: relay, accessKey: accessKey) }
        isDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        isWorking = false
    }
}

private struct CameraAlerts: View {
    let camera: CameraConfig
    @Environment(ServerSession.self) private var session

    var body: some View {
        let state = session.socket.camera(camera.name)
        let isOn = state.toggles[.notifications] ?? camera.raw["notifications"]["enabled"].bool ?? false
        HStack {
            VStack(alignment: .leading) {
                Text(camera.title)
                if let until = state.notificationsSuspendedUntil, until > .now { Text("Paused until \(until.clock)").font(.subheadline).foregroundStyle(Color.amber) }
                else if !isOn { Text("Off").font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
            if session.isAdmin {
                Menu {
                    if let until = state.notificationsSuspendedUntil, until > .now { Button("Resume Now", systemImage: "bell") { suspend(0) } }
                    if isOn {
                        Section("Pause") {
                            Button("5 Minutes") { suspend(5) }
                            Button("10 Minutes") { suspend(10) }
                            Button("30 Minutes") { suspend(30) }
                            Button("1 Hour") { suspend(60) }
                            Button("12 Hours") { suspend(720) }
                            Button("24 Hours") { suspend(1440) }
                        }
                    }
                    Button(isOn ? "Turn Off Until Restart" : "Turn On") { session.socket.set(.notifications, !isOn, camera: camera.name) }
                } label: {
                    Label("Alerts from \(camera.title)", systemImage: state.notificationsSuspendedUntil.map { $0 > .now } == true ? "bell.slash" : "bell")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .padding(.vertical, -8)
                .padding(.trailing, -12)
            }
        }
    }

    private func suspend(_ minutes: Int) { session.socket.send("\(camera.name)/notifications/suspend", .number(Double(minutes))) }
}
