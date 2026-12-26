import PhotosUI
import SwiftUI

/// "event-camera-…" file names carry the event, time, guess and score.
nonisolated struct TrainingImage: Identifiable, Hashable, Sendable {
    let file: String
    let event: String
    let time: Double
    let guess: String
    let score: Double
    var id: String { file }

    init?(_ file: String) {
        let parts = file.replacingOccurrences(of: ".webp", with: "").split(separator: "-").map(String.init)
        guard parts.count >= 5, let time = Double(parts[2]), let score = Double(parts[4]) else { return nil }
        self.file = file
        event = "\(parts[0])-\(parts[1])"
        self.time = time
        guess = parts[3]
        self.score = score
    }
}

struct FacesScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var state = Loadable<[String: [String]]>.loading
    @State private var isNaming = false
    @State private var newName = ""
    @State private var tested: PhotosPickerItem?
    @State private var result: String?

    private var people: [String] { (state.value ?? [:]).keys.filter { $0 != "train" }.sorted() }

    var body: some View {
        List {
            if !session.config.faceRecognition {
                Section { NavigationLink(value: Route.setting(.section("face_recognition"))) { Label("Face recognition is off. Turn it on in settings.", systemImage: "exclamationmark.triangle") } }
            }
            if let faces = state.value {
                Section {
                    NavigationLink { TrainingScreen(kind: .faces, changed: load) } label: { Label { LabeledContent("Recent recognitions", value: "\(faces["train"]?.count ?? 0)") } icon: { Image(systemName: "clock") } }
                } footer: { Text("Assign these pictures to people to improve recognition.") }
                Section("People") {
                    ForEach(people, id: \.self) { name in
                        NavigationLink { FaceScreen(name: name, files: faces[name] ?? [], people: people, changed: load) } label: {
                            HStack(spacing: 14) {
                                if let first = faces[name]?.first { RemoteImage(path: "clips/faces/\(name)/\(first)", maxPixels: 160).frame(width: 52, height: 52).clipShape(.circle) } else { Image(systemName: "person.crop.circle").font(.system(size: 46)).foregroundStyle(.tertiary) }
                                VStack(alignment: .leading) {
                                    Text(name).font(.headline)
                                    Text("\(faces[name]?.count ?? 0) pictures").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Button("Add Person", systemImage: "person.badge.plus") { newName = ""; isNaming = true }
                }
                Section {
                    PhotosPicker(selection: $tested, matching: .images) { Label("Test a Photo", systemImage: "questionmark.circle") }
                    if let result { Text(result) }
                } footer: { Text("Shows who Frigate recognises in a photo. The photo isn't added to the library.") }
            } else { LoadView(state: state, retry: load) { _ in EmptyView() } }
        }
        .refreshable { await load() }
        .navigationTitle("Faces")
        .alert("Add person", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Add") { Task { await model.perform(String(localized: "\(newName) added")) { try await session.client.call(.post, "faces/\(newName.pathSegment)/create") }; await load() } }
        }
        .onChange(of: tested) { _, item in if let item { Task { await test(item) } } }
        .task { await load() }
    }

    private func load() async { await $state.load { try await session.client.get("faces", as: [String: [String]].self) } }

    private func test(_ item: PhotosPickerItem) async {
        result = nil
        await model.perform {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let answer = try await session.client.upload("faces/recognize", file: data.jpeg, filename: "face.jpg", mimeType: "image/jpeg")
            result = answer["face_name"].string.map { String(localized: "\($0), \(percentText(answer["score"].double ?? 0)) sure") } ?? answer["message"].string ?? String(localized: "No face recognised.")
        }
        tested = nil
    }
}

extension String {
    /// Percent-encodes a name so it can stand in a URL path.
    nonisolated var pathSegment: String { addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?"))) ?? self }
}

extension Data {
    /// Photos can be HEIC, which Frigate can't read.
    var jpeg: Data { ImageLoader.decode(self, maxPixels: 2048)?.jpegData(compressionQuality: 0.92) ?? self }
}

private struct FaceScreen: View {
    @State var name: String
    @State var files: [String]
    let people: [String]
    let changed: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [PhotosPickerItem] = []
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var confirmsDelete = false
    @State private var isUploading = false

    var body: some View {
        ScrollView {
            if files.isEmpty { ContentUnavailableView("No pictures yet", systemImage: "face.dashed", description: Text("Add clear photos taken from the front, with a single face in each.")) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(files, id: \.self) { file in
                    RemoteImage(path: "clips/faces/\(name)/\(file)", maxPixels: 320).aspectRatio(1, contentMode: .fit).clipShape(.rect(cornerRadius: 12))
                        .contextMenu {
                            Menu("Move to", systemImage: "arrow.right") { ForEach(people.filter { $0 != name }, id: \.self) { target in Button(target) { move(file, target) } } }
                            Button("Delete", systemImage: "trash", role: .destructive) { remove([file]) }
                        }
                }
            }
            .padding(.horizontal)
        }
        .overlay { if isUploading { ProgressView("Uploading").padding(24).glassEffect(.regular, in: .rect(cornerRadius: 20)) } }
        .navigationTitle(name)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { PhotosPicker(selection: $photos, maxSelectionCount: 20, matching: .images) { Label("Add Photos", systemImage: "plus") } }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Rename", systemImage: "pencil") { newName = name; isRenaming = true }
                    Button("Delete Person", systemImage: "trash", role: .destructive) { confirmsDelete = true }
                }
            }
        }
        .alert("Rename", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                Task {
                    if await model.perform(String(localized: "Renamed"), { try await session.client.call(.put, "faces/\(name.pathSegment)/rename", body: ["new_name": .string(newName)]) }) { name = newName; await changed() }
                }
            }
        }
        .confirmationDialog("Delete \(name) and all pictures?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { remove(files, all: true) }
        }
        .onChange(of: photos) { _, items in if !items.isEmpty { Task { await upload(items) } } }
    }

    private func upload(_ items: [PhotosPickerItem]) async {
        isUploading = true
        var failed: [String] = []
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                try await session.client.upload("faces/\(name.pathSegment)/register", file: data.jpeg, filename: "face.jpg", mimeType: "image/jpeg")
            } catch { failed.append(error.localizedDescription) }
        }
        photos = []
        isUploading = false
        if failed.isEmpty { model.show(.success, String(localized: "Photos added")) } else { model.show(.failure, String(localized: "\(failed.count) of \(items.count) photos weren't added. \(failed[0])")) }
        files = (try? await session.client.get("faces", as: [String: [String]].self))?[name] ?? files
        await changed()
    }

    private func remove(_ ids: [String], all: Bool = false) {
        Task {
            if await model.perform(String(localized: "Deleted"), { try await session.client.call(.post, "faces/\(name.pathSegment)/delete", body: ["ids": .array(ids.map(JSONValue.string))]) }) {
                files.removeAll { ids.contains($0) }
                await changed()
                if all { dismiss() }
            }
        }
    }

    private func move(_ file: String, _ target: String) {
        Task {
            if await model.perform(String(localized: "Moved to \(target)"), { try await session.client.call(.post, "faces/\(name.pathSegment)/reclassify", body: ["id": .string(file), "new_name": .string(target)]) }) {
                files.removeAll { $0 == file }
                await changed()
            }
        }
    }
}

/// Recent guesses that can be confirmed or corrected, for faces and custom models.
struct TrainingScreen: View {
    enum Kind: Hashable { case faces, model(String) }
    let kind: Kind
    let changed: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var state = Loadable<[TrainingImage]>.loading
    @State private var names: [String] = []
    @State private var selected: Set<String> = []
    @State private var isNaming = false
    @State private var newName = ""
    @State private var guess = ""
    @State private var minimum = 0.0

    private var folder: String { if case .model(let name) = kind { "clips/\(name)/train" } else { "clips/faces/train" } }
    private var groups: [(event: String, images: [TrainingImage])] {
        let shown = (state.value ?? []).filter { (guess.isEmpty || $0.guess == guess) && $0.score >= minimum }
        return Dictionary(grouping: shown, by: \.event).map { ($0.key, $0.value.sorted { $0.time < $1.time }) }.sorted { ($0.images.first?.time ?? 0) > ($1.images.first?.time ?? 0) }
    }

    var body: some View {
        ScrollView {
            LoadView(state: state, empty: (String(localized: "Nothing to sort"), "checkmark.circle", String(localized: "New pictures appear here after the next recognition.")), isEmpty: \.isEmpty, retry: load) { _ in
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(groups, id: \.event) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(Date(group.images[0].time).formatted(date: .abbreviated, time: .shortened)).font(.subheadline.weight(.medium))
                                Spacer()
                                Button("Select All") { selected.formUnion(group.images.map(\.id)) }.font(.subheadline)
                                NavigationLink("Object", value: Route.object(group.event)).font(.subheadline)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) { ForEach(group.images) { cell($0) } }
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
        .navigationTitle(selected.isEmpty ? "Recent" : "\(selected.count) selected")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Filter", systemImage: guess.isEmpty && minimum == 0 ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") {
                    Picker("Guess", selection: $guess) {
                        Text("Any guess").tag("")
                        ForEach(Array(Set((state.value ?? []).map(\.guess))).sorted(), id: \.self) { Text($0.labelName).tag($0) }
                    }
                    Picker("Score", selection: $minimum) { ForEach([0, 0.5, 0.7, 0.8, 0.9], id: \.self) { Text($0 == 0 ? "Any score" : "At least \(percentText($0))").tag($0) } }
                }
            }
            if !selected.isEmpty {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Delete", systemImage: "trash", role: .destructive) { remove() }
                    Spacer()
                    Menu("Assign") {
                        ForEach(names, id: \.self) { name in Button(name.plainName) { assign(name) } }
                        Button("New", systemImage: "plus") { newName = ""; isNaming = true }
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .alert("New name", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Assign") { assign(newName) }
        }
        .task { await load() }
    }

    private func cell(_ image: TrainingImage) -> some View {
        Button { if selected.contains(image.id) { selected.remove(image.id) } else { selected.insert(image.id) } } label: {
            RemoteImage(path: "\(folder)/\(image.file)", maxPixels: 320).aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    Text("\(image.guess.labelName) \(percentText(image.score))").font(.caption2.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(image.score >= 0.9 ? Color.starboard.opacity(0.85) : .black.opacity(0.6), in: .capsule).padding(5)
                }
                .overlay(alignment: .topTrailing) { if selected.contains(image.id) { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.starboard, .white).padding(6) } }
                .clipShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if kind == .faces {
                Button("Recognise Again", systemImage: "arrow.clockwise") {
                    Task { await model.perform(String(localized: "Checked again")) { try await session.client.call(.post, "faces/reprocess", body: ["training_file": .string(image.file)]) }; await load() }
                }
            }
        }
    }

    private func load() async {
        await $state.load {
            switch kind {
            case .faces:
                let faces = try await session.client.get("faces", as: [String: [String]].self)
                names = faces.keys.filter { $0 != "train" }.sorted()
                return (faces["train"] ?? []).compactMap(TrainingImage.init)
            case .model(let name):
                names = try await session.client.get("classification/\(name)/dataset", as: JSONValue.self)["categories"].keys
                if !names.contains("none"), session.config.raw["classification"]["custom"][name]["object_config"].object != nil { names.append("none") }
                return try await session.client.get("classification/\(name)/train", as: [String].self).compactMap(TrainingImage.init)
            }
        }
    }

    private func assign(_ name: String) {
        let files = Array(selected)
        Task {
            await model.perform(String(localized: "Assigned to \(name.plainName)")) {
                for file in files {
                    switch kind {
                    case .faces: try await session.client.call(.post, "faces/train/\(name.pathSegment)/classify", body: ["training_file": .string(file)])
                    case .model(let target): try await session.client.call(.post, "classification/\(target)/dataset/categorize", body: ["training_file": .string(file), "category": .string(name)])
                    }
                }
            }
            selected = []
            await load()
            await changed()
        }
    }

    private func remove() {
        let ids: JSONValue = ["ids": .array(selected.map(JSONValue.string))]
        Task {
            await model.perform(String(localized: "Deleted")) {
                switch kind {
                case .faces: try await session.client.call(.post, "faces/train/delete", body: ids)
                case .model(let name): try await session.client.call(.post, "classification/\(name)/train/delete", body: ids)
                }
            }
            selected = []
            await load()
            await changed()
        }
    }
}
