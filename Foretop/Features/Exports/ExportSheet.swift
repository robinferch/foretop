import SwiftUI

struct ExportRequest: Identifiable {
    let id = UUID()
    var cameras: [String]
    var start: Double
    var end: Double
    /// Set when several review items are exported at once.
    var items: [ReviewItem] = []

    init(cameras: [String], start: Double, end: Double) {
        self.cameras = cameras
        self.start = start
        self.end = end
    }

    init(items: [ReviewItem]) {
        self.items = items
        cameras = Array(Set(items.map(\.camera))).sorted()
        start = items.map(\.start_time).min() ?? 0
        end = items.map { $0.end_time ?? Date.now.timeIntervalSince1970 }.max() ?? 0
    }
}

struct ExportSheet: View {
    let request: ExportRequest
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var name = ""
    @State private var cameras: Set<String> = []
    @State private var start = Date.now
    @State private var end = Date.now
    @State private var speed = 1.0
    @State private var source = "recordings"
    @State private var cases: [ExportCase] = []
    @State private var caseID = ""
    @State private var newCase = ""

    private static let newCaseTag = "new"

    var body: some View {
        SheetScaffold(title: request.items.isEmpty ? String(localized: "Export") : String(localized: "Export \(request.items.count) items"), confirm: String(localized: "Export"), canConfirm: !cameras.isEmpty && end > start && (caseID != Self.newCaseTag || !newCase.isEmpty), onConfirm: submit) {
            Form {
                if request.items.isEmpty {
                    Section {
                        TextField("Name", text: $name)
                        DatePicker("From", selection: $start, in: ...Date.now)
                        DatePicker("To", selection: $end, in: ...Date.now)
                        LabeledContent("Length", value: durationText(end.timeIntervalSince(start)))
                    }
                    Section("Speed") {
                        Picker("Speed", selection: $speed) {
                            Text("Real time").tag(1.0)
                            Text("5× timelapse").tag(5.0)
                            Text("25× timelapse").tag(25.0)
                            Text("60× timelapse").tag(60.0)
                        }
                        Picker("Quality", selection: $source) {
                            Text("Full recording").tag("recordings")
                            Text("Small preview").tag("preview")
                        }
                    }
                }
                Section("Case") {
                    Picker("Add to case", selection: $caseID) {
                        Text("None").tag("")
                        ForEach(cases) { Text($0.name).tag($0.id) }
                        if session.isAdmin { Text("New case").tag(Self.newCaseTag) }
                    }
                    if caseID == Self.newCaseTag { TextField("Case name", text: $newCase) }
                }
                if request.items.isEmpty {
                    SelectionSection(title: String(localized: "Cameras"), options: session.cameras.map(\.name), selection: $cameras, name: session.title)
                }
            }
        }
        .onAppear {
            cameras = Set(request.cameras)
            start = Date(request.start)
            end = Date(request.end)
        }
        .task { cases = (try? await session.client.get("cases", as: [ExportCase].self)) ?? [] }
    }

    private func submit() async -> Bool {
        await model.perform(String(localized: "Export started. Find it in Exports.")) {
            var target = caseID == Self.newCaseTag || caseID.isEmpty ? nil : caseID
            let title = name.trimmingCharacters(in: .whitespaces)
            let span = "start/\(start.timeIntervalSince1970)/end/\(end.timeIntervalSince1970)"
            if speed == 1, source == "recordings", cameras.count > 1 || !request.items.isEmpty {
                let items: [JSONValue] = request.items.isEmpty
                    ? cameras.sorted().map { camera in
                        ["camera": .string(camera), "start_time": .number(start.timeIntervalSince1970), "end_time": .number(end.timeIntervalSince1970), "friendly_name": .string(title.isEmpty ? session.title(camera) : "\(title) (\(session.title(camera)))")]
                    }
                    : request.items.map { item in
                        ["camera": .string(item.camera), "start_time": .number(item.start_time - 5), "end_time": .number((item.end_time ?? Date.now.timeIntervalSince1970) + 5), "image_path": .string(item.thumb_path), "friendly_name": .string("\(item.title), \(session.title(item.camera))")]
                    }
                for slice in stride(from: 0, to: items.count, by: 50).map({ Array(items[$0..<min($0 + 50, items.count)]) }) {
                    var body: JSONValue = ["items": .array(slice)]
                    if let target { body["export_case_id"] = .string(target) } else if caseID == Self.newCaseTag { body["new_case_name"] = .string(newCase) }
                    let result = try await session.client.call(.post, "exports/batch", body: body)
                    target = target ?? result["export_case_id"].string
                }
                return
            }
            if caseID == Self.newCaseTag { target = try await session.client.call(.post, "cases", body: ["name": .string(newCase)])["id"].string }
            for camera in cameras.sorted() {
                var body: JSONValue = ["source": .string(source)]
                if !title.isEmpty { body["name"] = .string(cameras.count > 1 ? "\(title) (\(session.title(camera)))" : title) }
                if let target { body["export_case_id"] = .string(target) }
                if speed > 1 {
                    body["ffmpeg_output_args"] = .string("-vf setpts=\(1 / speed)*PTS -r 30")
                    if title.isEmpty { body["name"] = .string(String(localized: "\(session.title(camera)) \(Int(speed))× timelapse")) }
                }
                try await session.client.call(.post, speed > 1 ? "export/custom/\(camera)/\(span)" : "export/\(camera)/\(span)", body: body)
            }
        }
    }
}
