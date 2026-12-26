import SwiftUI

/// A zone, motion mask or object mask as stored in the configuration.
struct CameraArea: Identifiable, Hashable {
    enum Kind: Hashable { case zone, motionMask, objectMask(String?) }
    var kind: Kind
    var key: String
    var raw: JSONValue

    var id: String { "\(kind)|\(key)" }
    var title: String { raw["friendly_name"].string.flatMap { $0.isEmpty ? nil : $0 } ?? key.plainName }
    var color: Color {
        switch kind {
        case .zone:
            let parts = (raw["color"].array ?? []).compactMap(\.double)
            return parts.count == 3 ? Color(red: parts[0] / 255, green: parts[1] / 255, blue: parts[2] / 255) : .starboard
        case .motionMask: return .gray
        case .objectMask: return .amber
        }
    }

    func path(_ camera: String) -> [String] {
        switch kind {
        case .zone: ["cameras", camera, "zones", key]
        case .motionMask: ["cameras", camera, "motion", "mask", key]
        case .objectMask(nil): ["cameras", camera, "objects", "mask", key]
        case .objectMask(let label?): ["cameras", camera, "objects", "filters", label, "mask", key]
        }
    }

    func topic(_ camera: String) -> String {
        switch kind {
        case .zone: "config/cameras/\(camera)/zones"
        case .motionMask: "config/cameras/\(camera)/motion"
        case .objectMask: "config/cameras/\(camera)/objects"
        }
    }

    static func all(_ camera: CameraConfig) -> [CameraArea] {
        let raw = camera.raw
        func read(_ value: JSONValue, _ kind: Kind) -> [CameraArea] {
            (value.object ?? [:]).filter { $0.value["coordinates"].isNull == false }.map { CameraArea(kind: kind, key: $0.key, raw: $0.value) }.sorted { $0.key < $1.key }
        }
        let general = read(raw["objects"]["mask"], .objectMask(nil))
        // Frigate copies the general masks into every filter; list them once.
        let known = Set(general.map(\.key))
        let filtered = raw["objects"]["filters"].keys.flatMap { label in read(raw["objects"]["filters"][label]["mask"], .objectMask(label)).filter { !known.contains($0.key) } }
        return read(raw["zones"], .zone) + read(raw["motion"]["mask"], .motionMask) + general + filtered
    }
}

struct MasksScreen: View {
    let camera: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var edited: CameraArea?
    @State private var removing: CameraArea?

    private var config: CameraConfig? { session.config.camera(camera) }
    private var areas: [CameraArea] { config.map(CameraArea.all) ?? [] }

    var body: some View {
        List {
            if let config {
                Section {
                    ZStack {
                        RemoteImage(path: "api/\(camera)/latest.jpg", maxPixels: 1200, contentMode: .fit)
                        Canvas { context, size in
                            for area in areas where area.raw["enabled"].bool != false {
                                let path = PolygonEditor.path(PolygonEditor.parse(area.raw["coordinates"].string ?? area.raw["coordinates"].strings.joined(separator: ","), size: config.detectSize), size)
                                context.fill(path, with: .color(area.color.opacity(0.25)))
                                context.stroke(path, with: .color(area.color), lineWidth: 2)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    .aspectRatio(config.aspect, contentMode: .fit)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(session.title(camera))
                    .accessibilityAddTraits(.isImage)
                    .listRowInsets(EdgeInsets())
                }
                group(String(localized: "Zones"), String(localized: "Areas you give a name, to limit alerts or measure speed."), .zone) { if case .zone = $0.kind { true } else { false } }
                group(String(localized: "Motion masks"), String(localized: "Motion here is ignored. Use it for trees, flags and clocks."), .motionMask) { if case .motionMask = $0.kind { true } else { false } }
                group(String(localized: "Object masks"), String(localized: "Objects standing here are ignored."), .objectMask(nil)) { if case .objectMask = $0.kind { true } else { false } }
            }
        }
        .navigationTitle("Masks and zones")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $edited) { AreaEditor(camera: camera, area: $0) }
        .confirmationDialog("Delete \(removing?.title ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { area in
            Button("Delete", role: .destructive) { Task { await delete(area) } }
        }
    }

    private func group(_ title: String, _ note: String, _ kind: CameraArea.Kind, _ matches: @escaping (CameraArea) -> Bool) -> some View {
        Section {
            ForEach(areas.filter(matches)) { area in
                Button { edited = area } label: {
                    HStack {
                        RoundedRectangle(cornerRadius: 4).fill(area.color).frame(width: 16, height: 16)
                        VStack(alignment: .leading) {
                            Text(area.title)
                            if case .objectMask(let label?) = area.kind { Text("Only \(label.labelName)").font(.subheadline).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if area.raw["enabled"].bool == false { Text("Off").foregroundStyle(.secondary) }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) { removing = area }
                    Button("Duplicate", systemImage: "plus.square.on.square") { edited = CameraArea(kind: area.kind, key: "", raw: area.raw.merging(["friendly_name": .string(String(localized: "\(area.title) copy"))])) }.tint(.gray)
                }
            }
            Button("Add", systemImage: "plus") { edited = CameraArea(kind: kind, key: "", raw: ["coordinates": "0.3,0.3,0.7,0.3,0.7,0.7,0.3,0.7", "enabled": true]) }.accessibilityIdentifier("add-\(title)")
        } header: { Text(title) } footer: { Text(note) }
    }

    private func delete(_ area: CameraArea) async {
        await model.perform(String(localized: "Deleted")) {
            if area.kind == .zone { try await Self.unlink(area.key, camera: camera, session: session) }
            try await session.removeConfig(area.path(camera), topic: area.topic(camera))
        }
    }

    /// Alerts and detections may still require a zone that is going away.
    static func unlink(_ zone: String, camera: String, session: ServerSession) async throws {
        for kind in ["alerts", "detections"] {
            let zones = session.config.raw["cameras"][camera]["review"][kind]["required_zones"].strings
            if zones.contains(zone) {
                try await session.save(.nested(["cameras", camera, "review", kind, "required_zones"], .array(zones.filter { $0 != zone }.map(JSONValue.string))), topic: "config/cameras/\(camera)/review")
            }
        }
    }
}

private struct AreaEditor: View {
    let camera: String
    let area: CameraArea
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var name = ""
    @State private var isEnabled = true
    @State private var points: [CGPoint] = []
    @State private var history: [[CGPoint]] = []
    @State private var object = ""
    @State private var inertia = 3.0
    @State private var loitering = 0.0
    @State private var estimatesSpeed = false
    @State private var distances = ["10", "10", "10", "10"]
    @State private var threshold = ""
    @State private var objects: Set<String> = []
    @State private var requiredForAlerts = false
    @State private var requiredForDetections = false

    private var config: CameraConfig? { session.config.camera(camera) }
    private var isZone: Bool { area.kind == .zone }
    private var isNew: Bool { area.key.isEmpty }
    private var key: String {
        let base = String(name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }).trimmingCharacters(in: ["_"])
        return isNew ? (base.isEmpty ? "area_\(Int(Date.now.timeIntervalSince1970))" : base) : area.key
    }
    private var problem: String? {
        if points.count < 3 { return String(localized: "Draw at least three points.") }
        if isNew, config.map(CameraArea.all)?.contains(where: { $0.kind == area.kind && $0.key == key }) == true { return String(localized: "Another area already has this name.") }
        if isZone, isNew, session.config.cameras.contains(where: { $0.name == key }) { return String(localized: "A zone can't have the same name as a camera.") }
        if estimatesSpeed, points.count != 4 { return String(localized: "Speed estimation needs exactly four points.") }
        return nil
    }

    var body: some View {
        SheetScaffold(title: isNew ? (isZone ? String(localized: "New zone") : String(localized: "New mask")) : area.title, confirm: String(localized: "Save"), canConfirm: problem == nil && !name.trimmingCharacters(in: .whitespaces).isEmpty, onConfirm: save) {
            Form {
                Section {
                    PolygonEditor(points: $points, aspect: config?.aspect ?? 16 / 9, color: area.color,
                                  others: (config.map(CameraArea.all) ?? []).filter { $0.id != area.id }.map { (PolygonEditor.parse($0.raw["coordinates"].string ?? "", size: config?.detectSize ?? .zero), $0.color) },
                                  background: AnyView(RemoteImage(path: "api/\(camera)/latest.jpg", maxPixels: 1400, contentMode: .fit)))
                        .listRowInsets(EdgeInsets())
                    HStack {
                        Button("Undo", systemImage: "arrow.uturn.backward") { if history.count > 1 { history.removeLast(); points = history.last ?? points } }.disabled(history.count < 2)
                        Spacer()
                        Button("Clear", systemImage: "xmark") { points = [] }
                    }
                    .buttonStyle(.borderless)
                } footer: { Text(problem ?? String(localized: "Drag a point to move it. Tap next to the outline to add one. \(points.count) points.")).foregroundStyle(problem == nil ? .secondary : Color.port) }
                Section {
                    TextField("Name", text: $name)
                    Toggle("Active", isOn: $isEnabled)
                    if case .objectMask = area.kind {
                        Picker("Applies to", selection: $object) {
                            Text("All objects").tag("")
                            ForEach(config?.raw["objects"]["track"].strings ?? [], id: \.self) { Text($0.labelName).tag($0) }
                        }
                        .disabled(!isNew)
                    }
                }
                if isZone { zoneOptions }
            }
        }
        .onAppear(perform: fill)
        .onChange(of: points) { _, new in
            guard history.last != new else { return }
            history.append(new)
            if history.count > 60 { history.removeFirst() }
        }
    }

    @ViewBuilder private var zoneOptions: some View {
        Section {
            Toggle("Required for alerts", isOn: $requiredForAlerts)
            Toggle("Required for detections", isOn: $requiredForDetections)
        } footer: { Text("When a zone is required, objects outside it don't create alerts or detections.") }
        Section {
            Stepper("Must be inside for \(Int(inertia)) frames", value: $inertia, in: 1...30)
            LabeledContent("Loitering time") { TextField("0", value: $loitering, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing); Text("s") }
        }
        SelectionSection(title: String(localized: "Objects"), options: config?.raw["objects"]["track"].strings ?? [], selection: $objects, symbol: LabelSymbol.name)
        Section {
            Toggle("Estimate speed", isOn: $estimatesSpeed)
            if estimatesSpeed {
                ForEach(0..<4, id: \.self) { index in
                    LabeledContent("Side \(["A", "B", "C", "D"][index]), points \(index + 1) to \(index == 3 ? 1 : index + 2)") { TextField("0", text: $distances[index]).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                }
                LabeledContent("Only count objects faster than") { TextField("Any", text: $threshold).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            }
        } footer: { if estimatesSpeed { Text("Enter the real length of each side in \(session.config.raw["ui"]["unit_system"].string == "imperial" ? "feet" : "metres").") } }
    }

    private func fill() {
        name = area.raw["friendly_name"].string ?? (isNew ? "" : area.key.plainName)
        isEnabled = area.raw["enabled"].bool ?? true
        points = PolygonEditor.parse(area.raw["coordinates"].string ?? area.raw["coordinates"].strings.joined(separator: ","), size: config?.detectSize ?? CGSize(width: 1, height: 1))
        history = [points]
        if case .objectMask(let label) = area.kind { object = label ?? "" }
        inertia = area.raw["inertia"].double ?? 3
        loitering = area.raw["loitering_time"].double ?? 0
        objects = Set(area.raw["objects"].strings)
        let sides = area.raw["distances"].strings
        estimatesSpeed = sides.count == 4
        if sides.count == 4 { distances = sides }
        threshold = area.raw["speed_threshold"].string ?? ""
        let review = config?.raw["review"] ?? .null
        requiredForAlerts = !isNew && review["alerts"]["required_zones"].strings.contains(area.key)
        requiredForDetections = !isNew && review["detections"]["required_zones"].strings.contains(area.key)
    }

    private func save() async -> Bool {
        var target = area
        target.key = key
        if case .objectMask = area.kind { target.kind = .objectMask(object.isEmpty ? nil : object) }
        var value: JSONValue = ["friendly_name": .string(name.trimmingCharacters(in: .whitespaces)), "enabled": .bool(isEnabled), "coordinates": .string(PolygonEditor.text(points))]
        if isZone {
            value["inertia"] = .number(inertia)
            value["loitering_time"] = .number(loitering)
            value["objects"] = .array(objects.sorted().map(JSONValue.string))
            if estimatesSpeed { value["distances"] = .string(distances.map { $0.replacingOccurrences(of: ",", with: ".") }.joined(separator: ",")) } else if !area.raw["distances"].strings.isEmpty { value["distances"] = "" }
            let speed = Double(threshold.replacingOccurrences(of: ",", with: "."))
            if estimatesSpeed, let speed { value["speed_threshold"] = .number(speed) } else if !area.raw["speed_threshold"].isNull { value["speed_threshold"] = "" }
        }
        return await model.perform(String(localized: "Saved")) {
            try await session.save(.nested(target.path(camera), value), topic: target.topic(camera))
            guard isZone else { return }
            for (kind, isRequired) in [("alerts", requiredForAlerts), ("detections", requiredForDetections)] {
                let zones = config?.raw["review"][kind]["required_zones"].strings ?? []
                guard zones.contains(target.key) != isRequired else { continue }
                let next = isRequired ? zones + [target.key] : zones.filter { $0 != target.key }
                try await session.save(.nested(["cameras", camera, "review", kind, "required_zones"], .array(next.map(JSONValue.string))), topic: "config/cameras/\(camera)/review")
            }
        }
    }
}

/// Changes motion settings live over the WebSocket, then saves them.
struct MotionTunerScreen: View {
    let camera: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var threshold = 30.0
    @State private var area = 10.0
    @State private var contrast = true
    @State private var isLoaded = false

    private var saved: JSONValue { session.config.raw["cameras"][camera]["motion"] }
    private var isChanged: Bool { threshold != (saved["threshold"].double ?? 30) || area != (saved["contour_area"].double ?? 10) || contrast != (saved["improve_contrast"].bool ?? true) }

    var body: some View {
        Form {
            Section {
                StillsView(camera: camera, query: ["motion": "1", "bbox": "0"], interval: 0.25)
                    .aspectRatio(session.config.camera(camera)?.aspect ?? 16 / 9, contentMode: .fit).background(.black).listRowInsets(EdgeInsets())
            } footer: { Text("Red boxes show motion. Adjust until people and cars always show up, and leaves and shadows mostly don't.") }
            Section {
                LabeledContent("Threshold", value: "\(Int(threshold))")
                Slider(value: $threshold, in: 15...80, step: 1) { Text("Threshold") }
            } footer: { Text("How much a pixel has to change. Lower notices more.") }
            Section {
                LabeledContent("Smallest area", value: "\(Int(area))")
                Slider(value: $area, in: 5...100, step: 1) { Text("Smallest area") }
            } footer: { Text("How big a change has to be. Lower notices smaller things.") }
            Section { Toggle("Improve contrast", isOn: $contrast) } footer: { Text("Helps in dark scenes.") }
        }
        .navigationTitle("Motion tuner")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Save") { Task { await save() } }.disabled(!isChanged) }
        .onAppear {
            threshold = saved["threshold"].double ?? 30
            area = saved["contour_area"].double ?? 10
            contrast = saved["improve_contrast"].bool ?? true
            Task { isLoaded = true }
        }
        .onChange(of: threshold) { _, new in send("motion_threshold", .number(new)) }
        .onChange(of: area) { _, new in send("motion_contour_area", .number(new)) }
        .onChange(of: contrast) { _, new in send("improve_contrast", .string(new ? "ON" : "OFF")) }
        .onDisappear {
            // Put the running values back if nothing was saved.
            guard isChanged else { return }
            send("motion_threshold", saved["threshold"])
            send("motion_contour_area", saved["contour_area"])
            send("improve_contrast", .string(saved["improve_contrast"].bool == false ? "OFF" : "ON"))
        }
    }

    private func send(_ topic: String, _ value: JSONValue) { if isLoaded { session.socket.send("\(camera)/\(topic)/set", value) } }

    private func save() async {
        await model.perform(String(localized: "Motion settings saved")) {
            try await session.save(.nested(["cameras", camera, "motion"], ["threshold": .number(threshold), "contour_area": .number(area), "improve_contrast": .bool(contrast)]), topic: "config/cameras/\(camera)/motion")
        }
    }
}

struct RegionGridScreen: View {
    let camera: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var revision = 0
    @State private var confirms = false
    var body: some View {
        Form {
            Section {
                RemoteImage(path: "api/\(camera)/grid.jpg", query: ["v": "\(revision)"], maxPixels: 1400, contentMode: .fit).aspectRatio(session.config.camera(camera)?.aspect ?? 16 / 9, contentMode: .fit).listRowInsets(EdgeInsets())
            } footer: { Text("Frigate learns how big objects are in each part of the picture. Clear this after you move or zoom the camera.") }
            Button("Clear Region Grid", systemImage: "trash", role: .destructive) { confirms = true }
        }
        .navigationTitle("Region grid")
        .confirmationDialog("Clear the region grid?", isPresented: $confirms, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                Task { if await model.perform(String(localized: "Cleared. Restart Frigate to start learning again."), { try await session.client.call(.delete, "\(camera)/region_grid") }) { revision += 1; session.restartNeeded = true } }
            }
        }
    }
}
