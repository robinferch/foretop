import SwiftUI

struct MotionSearchScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var search: Search?
    private struct Search: Identifiable { let camera: String; var id: String { camera } }

    var body: some View {
        List {
            Section {
                ForEach(session.cameras) { camera in
                    Button { search = Search(camera: camera.name) } label: {
                        HStack(spacing: 14) {
                            RemoteImage(path: "api/\(camera.name)/latest.jpg", query: ["height": "180"], maxPixels: 320).frame(width: 112, height: 63).clipShape(.rect(cornerRadius: 10))
                            Text(camera.title).font(.headline)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            } footer: { Text("Choose a camera, draw an area, and find every moment when something changed there. Useful when no object was detected, like a missing parcel.") }
        }
        .navigationTitle("Motion search")
        .sheet(item: $search) { item in
            MotionSearchSheet(camera: item.camera, time: Date.now.timeIntervalSince1970 - 60) { time in
                search = nil
                model.paths[.more, default: []].append(.recording(camera: item.camera, time: time))
            }
        }
    }
}

/// Runs a recording through detection again, to see how settings behave.
struct DebugReplayScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var status: JSONValue = .null
    @State private var options = DebugOptions()
    @State private var camera = ""
    @State private var start = Date.now.addingTimeInterval(-120)
    @State private var length = 60.0
    @State private var isStarting = false

    private var isActive: Bool { status["active"].bool == true }
    private var replayCamera: String { status["replay_camera"].string ?? "" }
    private var job: JSONValue { session.socket.jobs["debug_replay"] }

    var body: some View {
        ScrollView {
            if isActive { active } else { setup }
        }
        .navigationTitle("Debug replay")
        .task {
            if camera.isEmpty { camera = session.cameras.first?.name ?? "" }
            session.socket.requestJobs()
            while !Task.isCancelled {
                if let value = try? await session.client.get("debug_replay/status", as: JSONValue.self) { status = value }
                try? await Task.sleep(for: .seconds(isActive || isStarting ? 1.5 : 5))
            }
        }
    }

    private var active: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZStack {
                Color.black
                if status["live_ready"].bool == true {
                    StillsView(camera: replayCamera, query: options.query, interval: 0.2)
                } else {
                    VStack(spacing: 12) {
                        ProgressView().tint(.white)
                        Text((job["results"]["current_step"].string ?? String(localized: "Preparing the recording")).labelName).foregroundStyle(.white)
                        if let percent = job["results"]["progress_percent"].double { ProgressView(value: min(max(percent / 100, 0), 1)).frame(width: 180) }
                    }
                }
            }
            .aspectRatio(session.config.camera(status["source_camera"].string ?? "")?.aspect ?? 16 / 9, contentMode: .fit)
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.title(status["source_camera"].string ?? "")).font(.title3.weight(.semibold))
                    if let from = status["start_time"].double, let to = status["end_time"].double { Text("\(Date(from).formatted(date: .abbreviated, time: .standard)) to \(Date(to).clock)").foregroundStyle(.secondary) }
                }
                DebugPanel(options: $options, state: session.socket.camera(replayCamera))
                NavigationLink(value: Route.setting(.camera(status["source_camera"].string ?? ""))) { Label("Change Camera Settings", systemImage: "gearshape") }
                Button("Stop Replay", systemImage: "stop.fill", role: .destructive) {
                    Task { await model.perform(String(localized: "Replay stopped")) { try await session.client.call(.post, "debug_replay/stop") }; status = .null }
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal)
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Play a recording through detection again to see why something was or wasn't detected. The replay runs beside your cameras and changes nothing.").foregroundStyle(.secondary)
            Picker("Camera", selection: $camera) { ForEach(session.cameras) { Text($0.title).tag($0.name) } }.pickerStyle(.menu)
            DatePicker("Start", selection: $start, in: ...Date.now)
            Picker("Length", selection: $length) { ForEach([30.0, 60, 120, 300], id: \.self) { Text(durationText($0)).tag($0) } }.pickerStyle(.segmented)
            Button { Task { await begin() } } label: { if isStarting { ProgressView().frame(maxWidth: .infinity) } else { Text("Start Replay").frame(maxWidth: .infinity) } }
                .buttonStyle(.glassProminent).controlSize(.large).disabled(camera.isEmpty || isStarting)
        }
        .padding()
    }

    private func begin() async {
        isStarting = true
        await model.perform {
            let end = min(start.timeIntervalSince1970 + length, Date.now.timeIntervalSince1970)
            try await session.client.call(.post, "debug_replay/start", body: ["camera": .string(camera), "start_time": .number(start.timeIntervalSince1970), "end_time": .number(end)])
            status = try await session.client.get("debug_replay/status", as: JSONValue.self)
        }
        isStarting = false
    }
}

/// Edits config.yml directly.
struct ConfigFileScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var text = ""
    @State private var original = ""
    @State private var problem: String?
    @State private var isLoading = true
    @State private var confirmsRestart = false

    var body: some View {
        VStack(spacing: 0) {
            if let problem {
                ScrollView { Text(problem).font(.footnote.monospaced()).foregroundStyle(Color.port).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }.frame(maxHeight: 160)
                Divider()
            }
            CodeEditor(text: $text)
        }
        .overlay { if isLoading { ProgressView() } }
        .navigationTitle("config.yml")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { ShareLink(item: text) }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Save") {
                    Button("Save Only", systemImage: "square.and.arrow.down") { Task { await save("saveonly") } }
                    Button("Save and Restart", systemImage: "arrow.triangle.2.circlepath") { confirmsRestart = true }
                    if text != original { Button("Discard Changes", systemImage: "arrow.uturn.backward", role: .destructive) { text = original; problem = nil } }
                }
            }
        }
        .navigationBarBackButtonHidden(text != original)
        .toolbar { if text != original { ToolbarItem(placement: .topBarLeading) { BackWithWarning() } } }
        .confirmationDialog("Save and restart Frigate?", isPresented: $confirmsRestart, titleVisibility: .visible) { Button("Save and Restart") { Task { await save("restart") } } } message: { Text("Recording and detection stop for about a minute.") }
        .task {
            await model.perform {
                let raw = try await session.client.get("config/raw", as: JSONValue.self)
                text = raw.string ?? ""
                original = text
            }
            isLoading = false
        }
    }

    private func save(_ option: String) async {
        problem = nil
        do {
            try await session.client.saveConfigFile(text, option: option)
            original = text
            if option == "restart" { model.show(.success, String(localized: "Saved. Frigate is restarting.")) } else { model.show(.success, String(localized: "Saved")); session.restartNeeded = true }
        } catch { problem = error.localizedDescription }
    }
}

private struct BackWithWarning: View {
    @Environment(\.dismiss) private var dismiss
    @State private var asks = false
    var body: some View {
        Button("Back", systemImage: "chevron.left") { asks = true }
            .confirmationDialog("Discard your changes?", isPresented: $asks, titleVisibility: .visible) { Button("Discard Changes", role: .destructive) { dismiss() } }
    }
}

/// A plain-text editor without the "helpful" substitutions that break YAML.
struct CodeEditor: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.spellCheckingType = .no
        view.isFindInteractionEnabled = true
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 40, right: 10)
        view.delegate = context.coordinator
        let bar = UIToolbar()
        bar.items = [
            UIBarButtonItem(title: String(localized: "Indent"), primaryAction: UIAction { [weak view] _ in view?.insertText("  ") }),
            UIBarButtonItem(title: "-", primaryAction: UIAction { [weak view] _ in view?.insertText("- ") }),
            UIBarButtonItem(title: ":", primaryAction: UIAction { [weak view] _ in view?.insertText(": ") }),
            .flexibleSpace(),
            UIBarButtonItem(image: UIImage(systemName: "keyboard.chevron.compact.down"), primaryAction: UIAction { [weak view] _ in view?.resignFirstResponder() }),
        ]
        bar.sizeToFit()
        view.inputAccessoryView = bar
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) { if view.text != text { view.text = text } }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        let parent: CodeEditor
        init(_ parent: CodeEditor) { self.parent = parent }
        func textViewDidChange(_ view: UITextView) { parent.text = view.text }
    }
}
