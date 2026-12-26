import AVKit
import SwiftUI

struct ExportsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var state = Loadable<[ExportItem]>.loading
    @State private var cases: [ExportCase] = []
    @State private var jobs: [ExportJob] = []
    @State private var query = ""
    @State private var cameras: Set<String> = []
    @State private var isSelecting = false
    @State private var selected: Set<String> = []
    @State private var editedCase: CaseDraft?
    @State private var newExport: ExportRequest?
    @State private var showsFilter = false

    private var shown: [ExportItem] {
        (state.value ?? []).filter {
            (cameras.isEmpty || cameras.contains($0.camera)) && (query.isEmpty ? $0.export_case_id == nil : $0.name.localizedCaseInsensitiveContains(query))
        }
    }
    private var shownCases: [ExportCase] { query.isEmpty ? cases : cases.filter { $0.name.localizedCaseInsensitiveContains(query) } }

    var body: some View {
        ScrollView {
            LoadView(state: state, empty: (String(localized: "No exports yet"), "square.and.arrow.down", String(localized: "Export a recording to keep it after Frigate deletes old footage.")), isEmpty: { $0.isEmpty && cases.isEmpty && jobs.isEmpty }, retry: load) { _ in
                VStack(alignment: .leading, spacing: 20) {
                    if !jobs.isEmpty { VStack(spacing: 10) { ForEach(jobs) { ExportJobRow(job: $0) } } }
                    if !shownCases.isEmpty {
                        Text("Cases").font(.headline)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                            ForEach(shownCases) { item in
                                NavigationLink(value: Route.exportCase(item.id)) { CaseRow(item: item, exports: (state.value ?? []).filter { $0.export_case_id == item.id }) }.buttonStyle(.plain)
                            }
                        }
                    }
                    if !shown.isEmpty {
                        if !shownCases.isEmpty { Text("Exports").font(.headline) }
                        ExportGrid(items: shown, cases: cases, isSelecting: isSelecting, selected: $selected, changed: load)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 32)
            }
        }
        .refreshable { await load() }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search exports")
        .navigationTitle(isSelecting ? "\(selected.count) selected" : "Exports")
        .toolbar {
            if isSelecting {
                ToolbarItem(placement: .topBarTrailing) { Button("Done", role: .confirm) { stopSelecting() } }
                ToolbarItemGroup(placement: .bottomBar) { ExportBulkActions(selected: selected, cases: cases) { stopSelecting(); await load() } }
            } else {
                ToolbarItem(placement: .topBarTrailing) { Button("Filter", systemImage: cameras.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") { showsFilter = true } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Add", systemImage: "plus") {
                        Button("New Export", systemImage: "square.and.arrow.down") {
                            newExport = ExportRequest(cameras: session.cameras.prefix(1).map(\.name), start: Date.now.timeIntervalSince1970 - 300, end: Date.now.timeIntervalSince1970)
                        }
                        if session.isAdmin {
                            Button("New Case", systemImage: "folder.badge.plus") { editedCase = CaseDraft() }
                            Button("Select", systemImage: "checkmark.circle") { isSelecting = true }.disabled(shown.isEmpty)
                        }
                    }
                }
            }
        }
        .sheet(item: $editedCase) { CaseSheet(draft: $0) { await load() } }
        .sheet(item: $newExport, onDismiss: { Task { await load() } }) { ExportSheet(request: $0) }
        .sheet(isPresented: $showsFilter) {
            SheetScaffold(title: String(localized: "Filter")) { Form { SelectionSection(title: String(localized: "Cameras"), options: session.cameras.map(\.name), selection: $cameras, name: session.title) } }.presentationDetents([.medium])
        }
        .task {
            // Exports finish in the background, so keep the list current while it's on screen.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(jobs.isEmpty && !(state.value ?? []).contains(where: \.in_progress) ? 15 : 2))
            }
        }
    }

    private func stopSelecting() {
        isSelecting = false
        selected = []
    }

    private func load() async {
        async let folders = session.client.get("cases", as: [ExportCase].self)
        async let running = session.client.get("jobs/export", as: [ExportJob].self)
        await $state.load { try await session.client.get("exports", as: [ExportItem].self).sorted { $0.date > $1.date } }
        if let folders = try? await folders { cases = folders.sorted { $0.updated_at > $1.updated_at } }
        if let running = try? await running { jobs = running.filter { ["queued", "running"].contains($0.status) } }
    }
}

private struct ExportJobRow: View {
    let job: ExportJob
    @Environment(ServerSession.self) private var session
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(job.name.flatMap { $0.isEmpty ? nil : $0 } ?? session.title(job.camera)).font(.headline)
            if let percent = job.progress_percent, job.status == "running" { ProgressView(value: min(max(percent / 100, 0), 1)) } else { ProgressView().progressViewStyle(.linear) }
            Text(job.status == "queued" ? String(localized: "Waiting to start") : (job.current_step ?? String(localized: "Exporting")).labelName).font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
    }
}

private struct CaseRow: View {
    let item: ExportCase
    let exports: [ExportItem]
    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let cover = exports.first { RemoteImage(path: cover.thumb_path.mediaPath, maxPixels: 240) } else { Color.tile.overlay { Image(systemName: "folder.fill").foregroundStyle(.secondary) } }
            }
            .frame(width: 72, height: 72)
            .clipShape(.rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.headline)
                if let text = item.description, !text.isEmpty { Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                Text("\(exports.count) exports").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
        .contentShape(.rect)
    }
}

private struct ExportGrid: View {
    let items: [ExportItem]
    let cases: [ExportCase]
    let isSelecting: Bool
    @Binding var selected: Set<String>
    let changed: () async -> Void
    @State private var playing: ExportItem?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 18) {
            ForEach(items) { item in
                Button {
                    if isSelecting { if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) } }
                    else if !item.in_progress { playing = item }
                } label: { ExportCard(item: item, isSelected: isSelecting ? selected.contains(item.id) : nil) }
                    .buttonStyle(.plain)
                    .contextMenu { if !isSelecting, !item.in_progress { ExportMenu(item: item, cases: cases, changed: changed) } }
                    .accessibilityIdentifier("export")
            }
        }
        .fullScreenCover(item: $playing) { ExportPlayer(item: $0, cases: cases, changed: changed) }
    }
}

private struct ExportCard: View {
    let item: ExportItem
    let isSelected: Bool?
    @Environment(ServerSession.self) private var session
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RemoteImage(path: item.thumb_path.mediaPath, maxPixels: 700)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if item.in_progress { ProgressView().tint(.white).controlSize(.large) } else if isSelected == nil {
                        Image(systemName: "play.fill").font(.title3).foregroundStyle(.white).frame(width: 46, height: 46).background(.black.opacity(0.45), in: .circle)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let isSelected { Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(isSelected ? Color.starboard : .white).padding(10) }
                }
                .clipShape(.rect(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name.plainName).font(.headline).lineLimit(2)
                Text("\(session.title(item.camera)) · \(Date(item.date).formatted(date: .abbreviated, time: .shortened))").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct ExportMenu: View {
    let item: ExportItem
    let cases: [ExportCase]
    let changed: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session

    var body: some View {
        if session.isAdmin {
            Menu("Move to Case", systemImage: "folder") {
                ForEach(cases.filter { $0.id != item.export_case_id }) { target in Button(target.name) { move(target.id) } }
                if item.export_case_id != nil { Button("Remove from Case", systemImage: "folder.badge.minus") { move(nil) } }
            }
            Button("Debug Replay", systemImage: "ladybug") {
                Task {
                    if await model.perform(nil, { try await session.client.call(.post, "debug_replay/start_from_export", body: ["export_id": .string(item.id)]) }) { model.navigate(.tool(.debugReplay), in: .more) }
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                Task {
                    await model.perform(String(localized: "Export deleted")) { try await session.client.call(.post, "exports/delete", body: ["ids": [.string(item.id)]]) }
                    await changed()
                }
            }
        }
    }

    private func move(_ target: String?) {
        Task {
            await model.perform(target == nil ? String(localized: "Removed from case") : String(localized: "Moved")) {
                try await session.client.call(.post, "exports/reassign", body: ["ids": [.string(item.id)], "export_case_id": target.map(JSONValue.string) ?? .null])
            }
            await changed()
        }
    }
}

private struct ExportBulkActions: View {
    let selected: Set<String>
    let cases: [ExportCase]
    let done: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var confirms = false

    private var ids: JSONValue { .array(selected.map(JSONValue.string)) }

    var body: some View {
        Menu("Move to Case", systemImage: "folder") {
            ForEach(cases) { target in Button(target.name) { move(.string(target.id)) } }
            Button("Remove from Case", systemImage: "folder.badge.minus") { move(.null) }
        }
        .disabled(selected.isEmpty)
        Button("Delete", systemImage: "trash", role: .destructive) { confirms = true }
            .disabled(selected.isEmpty)
            .confirmationDialog("Delete \(selected.count) exports?", isPresented: $confirms, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task {
                        await model.perform(String(localized: "Exports deleted")) { try await session.client.call(.post, "exports/delete", body: ["ids": ids]) }
                        await done()
                    }
                }
            }
    }

    private func move(_ target: JSONValue) {
        Task {
            await model.perform(String(localized: "Moved")) { try await session.client.call(.post, "exports/reassign", body: ["ids": ids, "export_case_id": target]) }
            await done()
        }
    }
}

struct ExportPlayer: View {
    let item: ExportItem
    let cases: [ExportCase]
    let changed: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var shared: SharedFile?
    @State private var isBusy = false
    @State private var renames = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Group { if let player { VideoPlayer(player: player) } else { Color.black } }
                .background(.black)
                .navigationTitle(name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) {
                        if isBusy { ProgressView() } else { Button("Share", systemImage: "square.and.arrow.up") { Task { await share() } } }
                    }
                    if session.isAdmin {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu("More", systemImage: "ellipsis") {
                                Button("Rename", systemImage: "pencil") { renames = true }
                                ExportMenu(item: item, cases: cases) { await changed(); dismiss() }
                            }
                        }
                    }
                }
        }
        .showsToasts(inSheet: true)
        .alert("Rename export", isPresented: $renames) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                Task {
                    await model.perform(String(localized: "Renamed")) { try await session.client.call(.patch, "export/\(item.id)/rename", body: ["name": .string(name)]) }
                    await changed()
                }
            }
        }
        .sheet(item: $shared) { ShareSheet(items: [$0.url]) }
        .onAppear {
            name = item.name.plainName
            AudioSession.activatePlayback()
            player = AVPlayer(url: session.mediaURL(item.video_path.mediaPath))
            player?.play()
        }
        .onDisappear { player?.pause() }
    }

    private func share() async {
        isBusy = true
        await model.perform { shared = SharedFile(url: try await session.client.download(item.video_path.mediaPath, filename: "\(name.replacingOccurrences(of: "/", with: "-")).mp4")) }
        isBusy = false
    }
}

struct CaseDraft: Identifiable {
    var id = UUID()
    var existing: ExportCase?
}

struct CaseSheet: View {
    let draft: CaseDraft
    let changed: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var name = ""
    @State private var text = ""

    var body: some View {
        SheetScaffold(title: draft.existing == nil ? String(localized: "New case") : String(localized: "Edit case"), confirm: String(localized: "Save"), canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty, onConfirm: save) {
            Form {
                TextField("Name", text: $name)
                TextField("Description", text: $text, axis: .vertical).lineLimit(3...8)
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            name = draft.existing?.name ?? ""
            text = draft.existing?.description ?? ""
        }
    }

    private func save() async -> Bool {
        let body: JSONValue = ["name": .string(name), "description": .string(text)]
        let done = await model.perform(String(localized: "Case saved")) {
            if let existing = draft.existing { try await session.client.call(.patch, "cases/\(existing.id)", body: body) } else { try await session.client.call(.post, "cases", body: body) }
        }
        if done { await changed() }
        return done
    }
}

struct ExportCaseScreen: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var state = Loadable<[ExportItem]>.loading
    @State private var cases: [ExportCase] = []
    @State private var edited: CaseDraft?
    @State private var confirms = false
    @State private var shared: SharedFile?
    @State private var isBusy = false

    private var item: ExportCase? { cases.first { $0.id == id } }

    var body: some View {
        ScrollView {
            LoadView(state: state, empty: (String(localized: "This case is empty"), "folder", String(localized: "Move exports here from their menu, or choose this case when you export.")), isEmpty: \.isEmpty, retry: load) { exports in
                VStack(alignment: .leading, spacing: 16) {
                    if let text = item?.description, !text.isEmpty { Text(text).textSelection(.enabled) }
                    ExportGrid(items: exports, cases: cases, isSelecting: false, selected: .constant([]), changed: load)
                }
                .padding(.horizontal)
            }
        }
        .navigationTitle(item?.name ?? String(localized: "Case"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isBusy { ProgressView() } else { Button("Share as ZIP", systemImage: "square.and.arrow.up") { Task { await share() } }.disabled(state.value?.isEmpty != false) }
            }
            if session.isAdmin {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Edit", systemImage: "pencil") { edited = CaseDraft(existing: item) }
                        Button("Delete Case", systemImage: "trash", role: .destructive) { confirms = true }
                    }
                }
            }
        }
        .confirmationDialog("Delete this case?", isPresented: $confirms, titleVisibility: .visible) {
            Button("Delete Case and Exports", role: .destructive) { delete(exports: true) }
            Button("Delete Case, Keep Exports", role: .destructive) { delete(exports: false) }
        }
        .sheet(item: $edited) { CaseSheet(draft: $0) { await load() } }
        .sheet(item: $shared) { ShareSheet(items: [$0.url]) }
        .task { await load() }
    }

    private func load() async {
        cases = (try? await session.client.get("cases", as: [ExportCase].self)) ?? cases
        await $state.load { try await session.client.get("exports", as: [ExportItem].self).filter { $0.export_case_id == id }.sorted { $0.date > $1.date } }
    }

    private func delete(exports: Bool) {
        Task {
            if await model.perform(String(localized: "Case deleted"), { try await session.client.call(.delete, "cases/\(id)", ["delete_exports": exports ? "true" : "false"]) }) { dismiss() }
        }
    }

    private func share() async {
        isBusy = true
        await model.perform { shared = SharedFile(url: try await session.client.download("api/cases/\(id)/download", filename: "\((item?.name ?? String(localized: "Case")).replacingOccurrences(of: "/", with: "-")).zip")) }
        isBusy = false
    }
}
