import SwiftUI

/// A video with its controls. It sits above scrolling details, and fills the screen when asked to or
/// when the phone is turned. The picture keeps its place in the view tree, because moving a live
/// video layer to another view interrupts it.
struct VideoStage<Picture: View, Overlay: View, Badges: View, Controls: View, Pad: View, Details: View>: View {
    let title: String
    let aspect: Double
    /// Leaves out the page underneath and gives the picture all the room.
    var isAlone = false
    var canZoom = true
    /// Stops the controls from hiding while they're needed.
    var keepsControls = false
    @ViewBuilder var picture: Picture
    /// Drawn exactly over the picture, without the bars beside it.
    @ViewBuilder var overlay: Overlay
    @ViewBuilder var badges: Badges
    @ViewBuilder var controls: Controls
    @ViewBuilder var pad: Pad
    @ViewBuilder var details: Details

    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlOn
    @State private var isExpanded = false
    @State private var showsControls = true
    @State private var touches = 0

    private struct HideTimer: Hashable { var isActive: Bool, touches: Int }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var isFullScreen: Bool { isExpanded || heightClass == .compact }
    private var hidesControls: Bool { isFullScreen && showsControls && !keepsControls && !isVoiceOverOn && !isSwitchControlOn }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if isFullScreen { Color.black.ignoresSafeArea() }
                VStack(spacing: 0) {
                    video
                        .frame(height: isFullScreen || isAlone ? nil : min(proxy.size.width / max(aspect, 0.1), proxy.size.height * 0.62))
                        .background { Color.black }
                        .ignoresSafeArea(edges: isFullScreen ? .all : [])
                    if !isFullScreen, !isAlone { page }
                }
                if isFullScreen { bars }
                if isAlone, !isFullScreen {
                    enterButton.environment(\.colorScheme, .dark).padding().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        }
        .toolbarVisibility(isFullScreen ? .hidden : .automatic, for: .navigationBar, .tabBar)
        .background(SidebarHider(isHidden: isFullScreen))
        .statusBarHidden(isFullScreen)
        .persistentSystemOverlays(isFullScreen ? .hidden : .automatic)
        .onChange(of: heightClass) { old, new in
            // Turning the phone upright leaves full screen, however it was entered.
            if old == .compact, new == .regular { isExpanded = false }
        }
        .onChange(of: isFullScreen) { showsControls = true }
        .task(id: HideTimer(isActive: hidesControls, touches: touches)) {
            guard hidesControls else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            withAnimation(.easeOut(duration: 0.25)) { showsControls = false }
        }
    }

    private var video: some View {
        ZoomableView(isEnabled: canZoom, onTap: isFullScreen && !keepsControls ? { toggleControls() } : nil, onPullDown: isFullScreen ? { leave() } : nil) { picture }
            .overlay { overlay.aspectRatio(aspect, contentMode: .fit) }
            .overlay(alignment: .topTrailing) {
                if !isFullScreen { VStack(alignment: .trailing) { badges }.padding(10) }
            }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                buttons { enterButton }
                    .frame(maxWidth: .infinity).padding(.horizontal)
                details
            }
            .padding(.vertical, 20)
        }
    }

    private var bars: some View {
        VStack {
            HStack(alignment: .top, spacing: 14) {
                if showsControls {
                    HStack(spacing: 14) {
                        GlassCircleButton(title: String(localized: "Exit Full Screen"), symbol: "arrow.down.right.and.arrow.up.left", action: leave)
                        Text(title).font(.headline).lineLimit(1).shadow(color: .black.opacity(0.6), radius: 6).accessibilityAddTraits(.isHeader)
                    }
                    .transition(.opacity)
                }
                Spacer()
                VStack(alignment: .trailing) { badges }
            }
            Spacer()
            if showsControls {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 24) { pad; Spacer(minLength: 0); buttons {} }
                    VStack(spacing: 24) { pad; buttons {} }.frame(maxWidth: .infinity)
                }
                .simultaneousGesture(TapGesture().onEnded { touches += 1 })
                .transition(.opacity)
            }
        }
        .padding()
        // The bars lie on black or on video, whatever the app's appearance.
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }

    private var enterButton: some View {
        GlassCircleButton(title: String(localized: "Full Screen"), symbol: "arrow.up.left.and.arrow.down.right", action: enter)
    }

    private func buttons(@ViewBuilder more: () -> some View) -> some View {
        GlassEffectContainer(spacing: 12) { HStack(spacing: 12) { controls; more() } }
    }

    private func toggleControls() { withAnimation(.easeOut(duration: 0.25)) { showsControls.toggle() } }

    private func enter() {
        isExpanded = true
        if aspect > 1 { turn(.landscape) }
    }

    private func leave() {
        isExpanded = false
        turn(.portrait)
    }

    /// Turns the phone's picture without the phone. It follows the phone again the next time that moves.
    private func turn(_ orientations: UIInterfaceOrientationMask) {
        guard isPhone else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        scenes.first { $0.activationState == .foregroundActive }?.requestGeometryUpdate(.iOS(interfaceOrientations: orientations))
    }
}

/// Only a picture, without controls or a page.
extension VideoStage where Overlay == EmptyView, Badges == EmptyView, Controls == EmptyView, Pad == EmptyView, Details == EmptyView {
    init(title: String, aspect: Double, @ViewBuilder picture: () -> Picture) {
        self.init(title: title, aspect: aspect, isAlone: true, picture: picture, overlay: { EmptyView() }, badges: { EmptyView() }, controls: { EmptyView() }, pad: { EmptyView() }, details: { EmptyView() })
    }
}

/// SwiftUI hides the tab bar for a screen, but on iPad the sidebar would appear in its place, for
/// example after turning it.
private struct SidebarHider: UIViewControllerRepresentable {
    let isHidden: Bool

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.isActive = isHidden }

    final class Controller: UIViewController {
        private var wasShown = false
        var isActive = false {
            didSet {
                guard isActive != oldValue else { return }
                if isActive { hide() } else if wasShown { tabBarController?.sidebar.isHidden = false }
                if !isActive { wasShown = false }
            }
        }

        private func hide() {
            guard isActive, traitCollection.userInterfaceIdiom == .pad, let sidebar = tabBarController?.sidebar, !sidebar.isHidden else { return }
            sidebar.isHidden = true
            wasShown = true
        }

        override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate { _ in self.hide() } completion: { _ in self.hide() }
        }
    }
}
