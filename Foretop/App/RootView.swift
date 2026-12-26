import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        @Bindable var model = model
        Group {
            if let session = model.session {
                SessionView(session: session).id(ObjectIdentifier(session))
            } else {
                WelcomeView()
            }
        }
        .sheet(isPresented: $model.isAddingServer) { ServerEditor() }
        .sheet(item: $model.editingServer) { ServerEditor(profile: $0) }
        .showsToasts()
        .preferredColorScheme(["light": .light, "dark": .dark][appearance])
        .overlay { if lock.isLocked { LockScreen() } }
        .sensoryFeedback(trigger: model.toast) { _, new in
            switch new?.kind {
            case .success: .success
            case .failure: .error
            default: nil
            }
        }
    }
}

/// Shows messages on whatever is in front, so an error in a sheet isn't hidden behind it.
private struct ToastPresenter: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var level = 0
    let isSheet: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let toast = model.toast, level == model.sheetDepth {
                    ToastView(toast: toast)
                        .padding(.bottom, isSheet ? 16 : 72)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        // Never in the way of the buttons underneath.
                        .allowsHitTesting(false)
                        .task(id: toast.id) {
                            AccessibilityNotification.Announcement(toast.text).post()
                            try? await Task.sleep(for: .seconds(toast.kind == .failure ? 6 : 2.5))
                            if !Task.isCancelled, model.toast?.id == toast.id { model.toast = nil }
                        }
                }
            }
            .animation(.snappy, value: model.toast)
            .onAppear {
                guard isSheet else { return }
                model.sheetDepth += 1
                level = model.sheetDepth
            }
            .onDisappear { if isSheet { model.sheetDepth -= 1 } }
    }
}

extension View {
    func showsToasts(inSheet: Bool = false) -> some View { modifier(ToastPresenter(isSheet: inSheet)) }
}

struct SessionView: View {
    let session: ServerSession
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch session.phase {
            case .connecting: ConnectingView(name: session.profile.name)
            case .failed(let error): ConnectionProblemView(session: session, error: error)
            case .ready: MainTabs()
            }
        }
        .environment(session)
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab("Live", systemImage: "video.fill", value: AppTab.live) { stack(.live) { LiveDashboard() } }
            Tab("Review", systemImage: "play.rectangle.on.rectangle.fill", value: AppTab.review) { stack(.review) { ReviewScreen() } }
            Tab("Exports", systemImage: "square.and.arrow.down.fill", value: AppTab.exports) { stack(.exports) { ExportsScreen() } }
            Tab("More", systemImage: "ellipsis", value: AppTab.more) { stack(.more) { MoreScreen() } }
            Tab("Explore", systemImage: "magnifyingglass", value: AppTab.explore, role: .search) { stack(.explore) { ExploreScreen() } }
        }
        .onAppear { model.tabsAppeared() }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .safeAreaInset(edge: .top, spacing: 0) {
            if session.socket.restarting {
                StatusStrip(text: String(localized: "Frigate is restarting"), symbol: "arrow.triangle.2.circlepath", color: .amber)
            } else if session.socket.status == .offline {
                StatusStrip(text: String(localized: "Offline. Reconnecting"), symbol: "wifi.slash", color: .port)
            }
        }
    }

    private func stack(_ tab: AppTab, @ViewBuilder content: () -> some View) -> some View {
        NavigationStack(path: model.binding(for: tab)) {
            content().navigationDestination(for: Route.self) { RouteView(route: $0) }
        }
    }
}

struct StatusStrip: View {
    let text: String
    let symbol: String
    let color: Color
    var body: some View {
        Label(text, systemImage: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(.bar)
    }
}

struct RouteView: View {
    let route: Route
    var body: some View {
        switch route {
        case .camera(let name): CameraScreen(name: name)
        case .birdseye: BirdseyeScreen()
        case .recording(let camera, let time): RecordingScreen(camera: camera, time: time)
        case .review(let id): ReviewLinkScreen(id: id)
        case .object(let id): ObjectScreen(id: id)
        case .similar(let id): SimilarScreen(id: id)
        case .exportCase(let id): ExportCaseScreen(id: id)
        case .tool(let tool): ToolView(tool: tool)
        case .setting(let page): SettingsPageView(page: page)
        }
    }
}

struct ConnectingView: View {
    let name: String
    @State private var slow = false
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 20) {
            BrandMark().frame(width: 64, height: 64)
            Text("Connecting to \(name)").font(.headline)
            ProgressView()
            if slow { Button("Choose Another Server") { model.isAddingServer = true }.buttonStyle(.bordered) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(for: .seconds(6))
            slow = true
        }
    }
}

struct ConnectionProblemView: View {
    let session: ServerSession
    let error: APIError
    @Environment(AppModel.self) private var model

    var body: some View {
        if case .untrusted(let certificate) = error {
            TrustPrompt(certificate: certificate) { model.trust(certificate) } cancel: { model.editingServer = session.profile }
        } else {
            ContentUnavailableView {
                Label("Can't connect to \(session.profile.name)", systemImage: "network.slash")
            } description: {
                Text(error.localizedDescription)
            } actions: {
                Button("Try Again") { Task { await session.connect() } }.buttonStyle(.glassProminent)
                Button("Edit Server") { model.editingServer = session.profile }
                ForEach(model.servers.filter { $0.id != session.id }) { other in
                    Button("Switch to \(other.name)") { model.open(other) }
                }
            }
        }
    }
}
