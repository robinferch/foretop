import SwiftUI

/// Finds moments when something changed inside a drawn area.
struct MotionSearchSheet: View {
    let camera: String
    let time: Double
    let open: (Double) -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var points: [CGPoint] = [CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.3), CGPoint(x: 0.7, y: 0.7), CGPoint(x: 0.3, y: 0.7)]
    @State private var from = Date.now
    @State private var to = Date.now
    @State private var threshold = 30.0
    @State private var minimumArea = 5.0
    @State private var parallel = false
    @State private var job: String?
    @State private var status: JSONValue = .null
    @State private var problem: String?

    private var config: CameraConfig? { session.config.camera(camera) }
    private var isRunning: Bool { job != nil && !["success", "failed", "cancelled"].contains(status["status"].string ?? "") }
    private var results: [(time: Double, change: Double)] {
        (status["results"].array ?? []).compactMap { entry in entry["timestamp"].double.map { ($0, entry["change_percentage"].double ?? 0) } }
    }

    var body: some View {
        SheetScaffold(title: String(localized: "Search for motion")) {
            Form {
                Section {
                    PolygonEditor(points: $points, aspect: config?.aspect ?? 16 / 9, background: AnyView(RemoteImage(path: "api/\(camera)/recordings/\(time)/snapshot.jpg", maxPixels: 1200, contentMode: .fit)))
                        .listRowInsets(EdgeInsets())
                } footer: { Text("Drag the points around the area that matters. Tap to add a point.") }
                Section("When") {
                    DatePicker("From", selection: $from, in: ...Date.now)
                    DatePicker("To", selection: $to, in: ...Date.now)
                }
                Section {
                    LabeledContent("Sensitivity threshold") { Text(threshold, format: .number.precision(.fractionLength(0))) }
                    Slider(value: $threshold, in: 1...255, step: 1) { Text("Sensitivity threshold") }
                    LabeledContent("Smallest change") { Text("\(minimumArea.formatted(.number.precision(.fractionLength(1)))) % of area") }
                    Slider(value: $minimumArea, in: 0.1...100) { Text("Smallest change") }
                    Toggle("Search faster, using more CPU", isOn: $parallel)
                } footer: { Text("A lower threshold also finds subtle changes, such as shadows.") }
                if job != nil { resultsSection }
            }
            .safeAreaInset(edge: .bottom) {
                Button { Task { isRunning ? await cancel() : await start() } } label: { Text(isRunning ? "Stop Search" : "Search").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent).controlSize(.large).padding()
                    .disabled(points.count < 3 || to <= from)
            }
        }
        .onAppear {
            from = Date(time - 3600)
            to = min(Date(time + 3600), .now)
        }
        .task(id: job) { await poll() }
        .onDisappear { if isRunning { Task { await cancel() } } }
    }

    private var resultsSection: some View {
        Section {
            if isRunning {
                if let progress = status["progress"].double { ProgressView(value: min(max(progress > 1 ? progress / 100 : progress, 0), 1)) } else { ProgressView() }
                if let at = status["scanning_timestamp"].double { Text("Checking \(Date(at).formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.secondary) }
            } else if results.isEmpty { Text(problem ?? status["error_message"].string ?? String(localized: "No motion found in this area.")).foregroundStyle(.secondary) }
            ForEach(results, id: \.time) { result in
                Button { open(result.time - 2) } label: {
                    HStack(spacing: 12) {
                        RemoteImage(path: "api/\(camera)/recordings/\(result.time)/snapshot.jpg?height=180", maxPixels: 320).frame(width: 112, height: 63).clipShape(.rect(cornerRadius: 8))
                        VStack(alignment: .leading) {
                            Text(Date(result.time).clock).font(.headline.monospacedDigit())
                            Text("\(result.change.formatted(.number.precision(.fractionLength(1)))) % changed").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        } header: { Text("Results") }
    }

    private func start() async {
        status = .null
        problem = nil
        await model.perform {
            let body: JSONValue = [
                "start_time": .number(from.timeIntervalSince1970), "end_time": .number(to.timeIntervalSince1970),
                "polygon_points": .array(points.map { .array([.number($0.x), .number($0.y)]) }),
                "threshold": .number(threshold.rounded()), "min_area": .number(minimumArea), "parallel": .bool(parallel), "max_results": 50,
            ]
            job = try await session.client.call(.post, "\(camera)/search/motion", body: body)["job_id"].string
        }
    }

    private func poll() async {
        guard let job else { return }
        while !Task.isCancelled, isRunning {
            do { status = try await session.client.get("\(camera)/search/motion/\(job)", as: JSONValue.self) } catch {
                problem = error.localizedDescription
                status = ["status": "failed"]
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func cancel() async {
        guard let job else { return }
        _ = try? await session.client.call(.post, "\(camera)/search/motion/\(job)/cancel")
        status["status"] = "cancelled"
    }
}
