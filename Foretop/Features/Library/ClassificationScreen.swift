import SwiftUI

struct ClassificationScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var isCreating = false

    private var models: [String] { session.config.classificationModels }

    var body: some View {
        List {
            if models.isEmpty {
                ContentUnavailableView {
                    Label("No models yet", systemImage: "square.grid.3x3.square")
                } description: { Text("Teach Frigate to tell states apart, like an open or closed gate, or to add details to objects, like who a cat is.") } actions: {
                    Button("Create Model") { isCreating = true }.buttonStyle(.glassProminent)
                }
                .listRowBackground(Color.clear)
            }
            ForEach(models, id: \.self) { name in
                let config = session.config.raw["classification"]["custom"][name]
                NavigationLink { ClassificationModelScreen(name: name) } label: {
                    HStack {
                        Label {
                            VStack(alignment: .leading) {
                                Text(name.plainName).font(.headline)
                                Text(config["state_config"].object != nil ? "State of \(config["state_config"]["cameras"].keys.map(session.title).formatted(.list(type: .and)))" : "Details for \(config["object_config"]["objects"].strings.map(\.labelName).formatted(.list(type: .and)))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: config["state_config"].object != nil ? "switch.2" : "tag") }
                        Spacer()
                        if config["enabled"].bool == false { Text("Off").foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .navigationTitle("Classification")
        .toolbar { Button("Create Model", systemImage: "plus") { isCreating = true } }
        .sheet(isPresented: $isCreating) { ClassificationWizard() }
        .task { await session.reloadConfig() }
    }
}

private struct ClassificationModelScreen: View {
    let name: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var state = Loadable<JSONValue>.loading
    @State private var waiting = 0
    @State private var isEditing = false
    @State private var confirmsDelete = false
    @State private var isNaming = false
    @State private var newName = ""

    private var training: String { session.socket.modelState[name].string ?? "" }
    private var categories: [(name: String, files: [String])] { (state.value?["categories"].object ?? [:]).map { ($0.key, $0.value.strings) }.sorted { $0.0 < $1.0 } }

    var body: some View {
        List {
            if let value = state.value {
                Section {
                    NavigationLink { TrainingScreen(kind: .model(name), changed: load) } label: { LabeledContent("Recent classifications", value: "\(waiting)") }
                } footer: { Text("Sort recent pictures into categories to improve the model.") }
                Section("Categories") {
                    ForEach(categories, id: \.name) { category in
                        NavigationLink { CategoryScreen(model: name, name: category.name, files: category.files, others: categories.map(\.name), changed: load) } label: {
                            HStack(spacing: 14) {
                                Group { if let first = category.files.first { RemoteImage(path: "clips/\(name)/dataset/\(category.name)/\(first)", maxPixels: 160) } else { Color.tile } }
                                    .frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 10))
                                VStack(alignment: .leading) {
                                    Text(category.name.labelName).font(.headline)
                                    Text("\(category.files.count) pictures").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Button("Add Category", systemImage: "plus") { newName = ""; isNaming = true }
                }
                Section {
                    if training == "training" {
                        HStack { ProgressView(); Text("Training. This can take several minutes.") }
                    } else {
                        Button("Train Model", systemImage: "sparkles") {
                            Task { await model.perform(String(localized: "Training started")) { try await session.client.call(.post, "classification/\(name)/train") }; session.socket.requestModels() }
                        }
                        .disabled(categories.count { !$0.files.isEmpty } < 2 && session.config.raw["classification"]["custom"][name]["object_config"].isNull)
                    }
                } footer: { Text(summary(value["training_metadata"])) }
            } else { LoadView(state: state, retry: load) { _ in EmptyView() } }
        }
        .navigationTitle(name.plainName)
        .toolbar {
            Menu("More", systemImage: "ellipsis") {
                Button("Edit", systemImage: "pencil") { isEditing = true }
                Button("Delete Model", systemImage: "trash", role: .destructive) { confirmsDelete = true }
            }
        }
        .sheet(isPresented: $isEditing) { ClassificationEditSheet(name: name) }
        .alert("Add category", isPresented: $isNaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Add") { Task { await model.perform { try await session.client.call(.post, "classification/\(name)/dataset/\(newName.pathSegment)/create") }; await load() } }
        }
        .confirmationDialog("Delete \(name.plainName)?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete Model and Pictures", role: .destructive) {
                Task {
                    let done = await model.perform(String(localized: "Model deleted")) {
                        try await session.removeConfig(["classification", "custom", name], topic: "config/classification/custom/\(name)")
                        try await session.client.call(.delete, "classification/\(name)")
                    }
                    if done { dismiss() }
                }
            }
        }
        .task(id: training) { await load() }
    }

    private func summary(_ data: JSONValue) -> String {
        guard data["has_trained"].bool == true else { return String(localized: "This model hasn't been trained yet. It needs pictures in at least two categories.") }
        let date = data["last_training_date"].string.map { String($0.prefix(10)) }.flatMap(Date.from(dayKey:))
        let fresh = data["new_images_count"].int ?? 0
        var parts = [String(localized: "This model is trained.")]
        if let date { parts = [String(localized: "Last trained on \(date.formatted(date: .long, time: .omitted)).")] }
        if fresh > 0 { parts.append(String(localized: "\(fresh) new pictures since then.")) }
        return parts.joined(separator: " ")
    }

    private func load() async {
        await $state.load { try await session.client.get("classification/\(name)/dataset", as: JSONValue.self) }
        waiting = (try? await session.client.get("classification/\(name)/train", as: [String].self))?.count ?? 0
    }
}

private struct CategoryScreen: View {
    let model: String
    @State var name: String
    @State var files: [String]
    let others: [String]
    let changed: () async -> Void
    @Environment(AppModel.self) private var app
    @Environment(ServerSession.self) private var session
    @State private var isRenaming = false
    @State private var newName = ""

    var body: some View {
        ScrollView {
            if files.isEmpty { ContentUnavailableView("No pictures yet", systemImage: "photo.on.rectangle") }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(files, id: \.self) { file in
                    RemoteImage(path: "clips/\(model)/dataset/\(name)/\(file)", maxPixels: 320).aspectRatio(1, contentMode: .fit).clipShape(.rect(cornerRadius: 12))
                        .contextMenu {
                            Menu("Move to", systemImage: "arrow.right") {
                                ForEach(others.filter { $0 != name }, id: \.self) { target in
                                    Button(target.labelName) { run(file, String(localized: "Moved")) { try await session.client.call(.post, "classification/\(model)/dataset/\(name.pathSegment)/reclassify", body: ["id": .string(file), "new_category": .string(target)]) } }
                                }
                            }
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                run(file, String(localized: "Deleted")) { try await session.client.call(.post, "classification/\(model)/dataset/\(name.pathSegment)/delete", body: ["ids": [.string(file)]]) }
                            }
                        }
                }
            }
            .padding(.horizontal)
        }
        .navigationTitle(name.labelName)
        .toolbar { Button("Rename", systemImage: "pencil") { newName = name; isRenaming = true } }
        .alert("Rename category", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                Task {
                    if await app.perform(String(localized: "Renamed"), { try await session.client.call(.put, "classification/\(model)/dataset/\(name.pathSegment)/rename", body: ["new_category": .string(newName)]) }) { name = newName; await changed() }
                }
            }
        }
    }

    private func run(_ file: String, _ success: String, _ work: @escaping () async throws -> Void) {
        Task { if await app.perform(success, work) { files.removeAll { $0 == file }; await changed() } }
    }
}

private struct ClassificationEditSheet: View {
    let name: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var isEnabled = true
    @State private var attempts = 200.0
    @State private var onMotion = true
    @State private var interval: Double?
    @State private var object = "person"
    @State private var kind = "sub_label"

    private var config: JSONValue { session.config.raw["classification"]["custom"][name] }
    private var isState: Bool { config["state_config"].object != nil }

    var body: some View {
        SheetScaffold(title: String(localized: "Edit model"), confirm: String(localized: "Save"), onConfirm: save) {
            Form {
                Toggle("Use this model", isOn: $isEnabled)
                LabeledContent("Recent pictures to keep") { TextField("200", value: $attempts, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                if isState {
                    Toggle("Run when something moves", isOn: $onMotion)
                    LabeledContent("Also run every") { TextField("Never", value: $interval, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing); Text("s") }
                } else {
                    Picker("Object", selection: $object) { ForEach(session.config.trackedLabels, id: \.self) { Text($0.labelName).tag($0) } }
                    Picker("Result is saved as", selection: $kind) { Text("Name").tag("sub_label"); Text("Attribute").tag("attribute") }
                }
            }
        }
        .onAppear {
            isEnabled = config["enabled"].bool ?? true
            attempts = config["save_attempts"].double ?? (isState ? 100 : 200)
            onMotion = config["state_config"]["motion"].bool ?? true
            interval = config["state_config"]["interval"].double
            object = config["object_config"]["objects"].strings.first ?? "person"
            kind = config["object_config"]["classification_type"].string ?? "sub_label"
        }
    }

    private func save() async -> Bool {
        var change: JSONValue = ["enabled": .bool(isEnabled), "save_attempts": .number(attempts)]
        if isState {
            change["state_config"] = ["motion": .bool(onMotion)]
            if interval != nil || !config["state_config"]["interval"].isNull { change["state_config"]["interval"] = interval.map(JSONValue.number) ?? .null }
        } else {
            change["name"] = .string(name)
            change["object_config"] = ["objects": [.string(object)], "classification_type": .string(kind)]
        }
        return await model.perform(String(localized: "Model saved")) { try await session.save(["classification": ["custom": [name: change]]], topic: "config/classification/custom/\(name)") }
    }
}

/// Name and categories → camera areas or object → sort examples → train.
private struct ClassificationWizard: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var name = ""
    @State private var isState = true
    @State private var object = "person"
    @State private var kind = "sub_label"
    @State private var classes = ["", ""]
    /// Square crops, x1 y1 x2 y2 in 0...1.
    @State private var crops: [String: CGRect] = [:]
    @State private var examples: [String] = []
    @State private var sorted: [String: String] = [:]
    @State private var current = 0
    @State private var isWorking = false

    private var key: String { name.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "_") }
    private var names: [String] { classes.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    private var canContinue: Bool {
        switch step {
        case 0: !key.isEmpty && key.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } && !session.config.classificationModels.contains(key) && Set(names).count == names.count && names.count >= (isState ? 2 : 1)
        case 1: !crops.isEmpty
        default: true
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case 0: define
                case 1: areas
                default: sort
                }
            }
            .navigationTitle(["New model", "Choose areas", "Sort examples"][step])
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking { ProgressView() } else { Button(step == 2 && current >= names.count - 1 ? "Create" : "Next") { Task { await next() } }.disabled(!canContinue) }
                }
            }
        }
        .showsToasts(inSheet: true)
        .interactiveDismissDisabled(step > 0)
    }

    private var define: some View {
        Form {
            TextField("Model name", text: $name).autocorrectionDisabled()
            Section {
                Picker("Purpose", selection: $isState) { Text("State of a place").tag(true); Text("Details of an object").tag(false) }.pickerStyle(.inline).labelsHidden()
            } footer: { Text(isState ? "For things that don't move, like a gate that is open or closed." : "For things Frigate tracks, like telling two dogs apart.") }
            if !isState {
                Picker("Object", selection: $object) { ForEach(session.config.trackedLabels, id: \.self) { Text($0.labelName).tag($0) } }
                Picker("Result is saved as", selection: $kind) { Text("Name").tag("sub_label"); Text("Attribute").tag("attribute") }
            }
            Section(isState ? "States" : "Categories") {
                ForEach(classes.indices, id: \.self) { index in TextField(isState ? ["Open", "Closed"][min(index, 1)] : "Category", text: $classes[index]) }
                    .onDelete { classes.remove(atOffsets: $0) }
                Button("Add", systemImage: "plus") { classes.append("") }
            }
        }
    }

    private var areas: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Turn on the cameras that show it, then move the square over the spot.").foregroundStyle(.secondary)
                ForEach(session.cameras) { camera in
                    Toggle(camera.title, isOn: Binding { crops[camera.name] != nil } set: { crops[camera.name] = $0 ? square(camera) : nil }).font(.headline)
                    if crops[camera.name] != nil {
                        CropEditor(camera: camera, crop: Binding { crops[camera.name] ?? .zero } set: { crops[camera.name] = $0 })
                    }
                }
            }
            .padding()
        }
    }

    private func square(_ camera: CameraConfig) -> CGRect {
        let side = 0.3, wide = camera.aspect > 1
        let width = wide ? side / camera.aspect : side, height = wide ? side : side * camera.aspect
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    private var sort: some View {
        ScrollView {
            if examples.isEmpty { ContentUnavailableView("No examples yet", systemImage: "photo.on.rectangle", description: Text("Create the model now, then sort pictures as Frigate collects them.")) } else {
                Text("Choose every picture that shows “\(names[min(current, names.count - 1)])”.").font(.headline).padding()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                    ForEach(examples.filter { sorted[$0] == nil || sorted[$0] == names[current] }, id: \.self) { file in
                        Button { sorted[file] = sorted[file] == nil ? names[current] : nil } label: {
                            RemoteImage(path: "clips/\(key)/train/\(file)", maxPixels: 320).aspectRatio(1, contentMode: .fit)
                                .overlay(alignment: .topTrailing) { if sorted[file] != nil { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.starboard, .white).padding(6) } }
                                .clipShape(.rect(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func next() async {
        switch step {
        case 0 where isState: step = 1
        case 0, 1: await generate()
        default: if current < names.count - 1, !examples.isEmpty { current += 1 } else { await create() }
        }
    }

    private func corners(_ rect: CGRect) -> JSONValue { .array([rect.minX, rect.minY, rect.maxX, rect.maxY].map { .number(min(max($0, 0), 1)) }) }

    private func generate() async {
        isWorking = true
        await model.perform {
            if isState {
                try await session.client.call(.post, "classification/generate_examples/state", body: ["model_name": .string(key), "cameras": .object(crops.mapValues(corners))], timeout: 300)
            } else {
                try await session.client.call(.post, "classification/generate_examples/object", body: ["model_name": .string(key), "label": .string(object)], timeout: 300)
            }
            examples = try await session.client.get("classification/\(key)/train", as: [String].self)
            step = 2
        }
        isWorking = false
    }

    private func create() async {
        isWorking = true
        let done = await model.perform(String(localized: "Model created")) {
            var config: JSONValue = ["enabled": true, "name": .string(key), "threshold": 0.8]
            if isState { config["state_config"] = ["cameras": .object(crops.mapValues { ["crop": corners($0)] }), "motion": true] }
            else { config["object_config"] = ["objects": [.string(object)], "classification_type": .string(kind)] }
            try await session.save(["classification": ["custom": [key: config]]], topic: "config/classification/custom/\(key)")
            for file in examples {
                if let category = sorted[file] ?? (isState ? nil : "none") {
                    try await session.client.call(.post, "classification/\(key)/dataset/categorize", body: ["training_file": .string(file), "category": .string(category)])
                }
            }
            let leftover = isState ? examples.filter { sorted[$0] == nil } : []
            if !leftover.isEmpty { try await session.client.call(.post, "classification/\(key)/train/delete", body: ["ids": .array(leftover.map(JSONValue.string))]) }
            let used = Set(sorted.values)
            for category in names where !used.contains(category) { try await session.client.call(.post, "classification/\(key)/dataset/\(category.pathSegment)/create") }
            if isState ? used.count == names.count : !used.isEmpty { try await session.client.call(.post, "classification/\(key)/train") }
        }
        isWorking = false
        if done { dismiss() }
    }
}

/// Moves and resizes a square on a camera picture.
private struct CropEditor: View {
    let camera: CameraConfig
    @Binding var crop: CGRect
    @State private var start: CGRect?

    var body: some View {
        VStack {
            GeometryReader { proxy in
                let size = proxy.size
                RemoteImage(path: "api/\(camera.name)/latest.jpg", maxPixels: 1200, contentMode: .fit)
                    .overlay(alignment: .topLeading) {
                        Rectangle().fill(Color.starboard.opacity(0.15)).border(Color.starboard, width: 2.5)
                            .frame(width: crop.width * size.width, height: crop.height * size.height)
                            .offset(x: crop.minX * size.width, y: crop.minY * size.height)
                    }
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                        let from = start ?? crop
                        start = from
                        crop.origin = CGPoint(x: min(max(from.minX + value.translation.width / size.width, 0), 1 - from.width), y: min(max(from.minY + value.translation.height / size.height, 0), 1 - from.height))
                    }.onEnded { _ in start = nil })
            }
            .aspectRatio(camera.aspect, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 14))
            Slider(value: Binding { camera.aspect > 1 ? crop.height : crop.width } set: { resize($0) }, in: 0.1...1) { Text("Size") }
        }
    }

    private func resize(_ side: Double) {
        let width = camera.aspect > 1 ? side / camera.aspect : side, height = camera.aspect > 1 ? side : side * camera.aspect
        let x = min(max(crop.midX - width / 2, 0), 1 - width), y = min(max(crop.midY - height / 2, 0), 1 - height)
        crop = CGRect(x: x, y: y, width: width, height: height)
    }
}
