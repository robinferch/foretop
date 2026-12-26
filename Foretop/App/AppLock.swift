import LocalAuthentication
import Observation
import SwiftUI

/// Optional Face ID gate, because this app shows the inside of people's homes.
@Observable final class AppLock {
    private(set) var isLocked: Bool
    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "appLock")
            if !isEnabled { isLocked = false }
        }
    }
    @ObservationIgnored private var left: Date?

    init() {
        let enabled = UserDefaults.standard.bool(forKey: "appLock")
        isEnabled = enabled
        isLocked = enabled
    }

    func enteredBackground() { left = .now }

    func becameActive() {
        guard isEnabled else { return }
        if let left, Date.now.timeIntervalSince(left) > 30 { isLocked = true }
        left = nil
    }

    func unlock() async {
        let context = LAContext()
        if (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Unlock your cameras"))) == true { isLocked = false }
    }

    func enable() async {
        if (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Turn on App Lock"))) == true { isEnabled = true }
    }
}

struct LockScreen: View {
    @Environment(AppLock.self) private var lock

    var body: some View {
        VStack(spacing: 20) {
            BrandMark().frame(width: 72, height: 72)
            Text("Foretop is locked").font(.title2.weight(.semibold))
            Button("Unlock", systemImage: "faceid") { Task { await lock.unlock() } }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .task { await lock.unlock() }
    }
}
