import Charts
import SwiftUI

struct SystemScreen: View {
    @Environment(ServerSession.self) private var session
    @State private var page = Page.general
    @State private var history: [JSONValue] = []
    @State private var gpuInfo: InfoText?

    enum Page: String, CaseIterable, Identifiable {
        case general, cameras, storage, enrichments
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .general: "General"
            case .cameras: "Cameras"
            case .storage: "Storage"
            case .enrichments: "AI"
            }
        }
    }

    private var stats: JSONValue { session.socket.stats.isNull ? history.last ?? .null : session.socket.stats }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Picker("Page", selection: $page) { ForEach(Page.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                switch page {
                case .general: general
                case .cameras: cameras
                case .storage: StorageMetrics(stats: stats)
                case .enrichments: enrichments
                }
            }
            .padding()
        }
        .navigationTitle("System")
        .toolbar {
            if session.isAdmin {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Hardware Information", systemImage: "cpu") {
                        Button("VA-API Information") { Task { await info("vainfo") } }
                        Button("NVIDIA Information") { Task { await info("nvinfo") } }
                    }
                }
            }
        }
        .sheet(item: $gpuInfo) { info in SheetScaffold(title: info.title) { ScrollView { Text(info.text).font(.footnote.monospaced()).textSelection(.enabled).padding() } } }
        .task { await load() }
        .onChange(of: session.socket.stats) { _, next in
            guard !next.isNull, next["service"]["last_updated"] != history.last?["service"]["last_updated"] else { return }
            history.append(next)
            if history.count > 400 { history.removeFirst(100) }
        }
    }

    private func load() async {
        if let entries = try? await session.client.get("stats/history", as: [JSONValue].self) { history = entries }
        else if let now = try? await session.client.get("stats", as: JSONValue.self) { history = [now] }
    }

    private func info(_ command: String) async {
        let value = (try? await session.client.get(command, as: JSONValue.self)) ?? .null
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let text = value["stdout"].string.map { $0 + (value["stderr"].string ?? "") } ?? String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
        gpuInfo = InfoText(title: command == "vainfo" ? "VA-API" : "NVIDIA", text: value.isNull ? String(localized: "This server didn't return any information.") : text)
    }

    private struct InfoText: Identifiable { let title: String; let text: String; var id: String { title } }

    private func series(_ name: String, _ value: (JSONValue) -> Double?) -> MetricSeries {
        MetricSeries(name: name, points: history.compactMap { entry in
            guard let time = entry["service"]["last_updated"].double, let value = value(entry) else { return nil }
            return MetricPoint(date: Date(time), value: value)
        })
    }

    // MARK: Pages

    @ViewBuilder private var general: some View {
        let service = stats["service"]
        let current = service["version"].string?.split(separator: "-").first.map(String.init) ?? ""
        let latest = service["latest_version"].string ?? ""
        VStack(spacing: 10) {
            LabeledContent("Version", value: current)
            if !latest.isEmpty, latest != "unknown", latest != current, latest != "disabled" { LabeledContent("Newest version") { Text(latest).foregroundStyle(Color.amber) } }
            if let uptime = service["uptime"].double { LabeledContent("Running for", value: Duration.seconds(uptime).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2))) }
        }
        .padding().background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))

        let detectors = stats["detectors"].keys
        MetricChart(title: String(localized: "Detector speed"), unit: "ms", series: detectors.map { name in series(name) { $0["detectors"][name]["inference_speed"].double } }, warning: 50)
        if stats["detectors"].object?.values.contains(where: { !$0["temperature"].isNull }) == true {
            MetricChart(title: String(localized: "Detector temperature"), unit: "°C", series: detectors.map { name in series(name) { $0["detectors"][name]["temperature"].double } })
        }
        MetricChart(title: String(localized: "Whole system"), unit: "%", series: [
            series("CPU") { $0["cpu_usages"]["frigate.full_system"]["cpu"].double },
            series(String(localized: "Memory")) { $0["cpu_usages"]["frigate.full_system"]["mem"].double },
        ], maximum: 100)
        let gpus = stats["gpu_usages"].keys
        if !gpus.isEmpty {
            MetricChart(title: "GPU", unit: "%", series: gpus.map { name in series(name) { Self.percent($0["gpu_usages"][name]["gpu"]) } }, maximum: 100)
            MetricChart(title: String(localized: "GPU memory"), unit: "%", series: gpus.map { name in series(name) { Self.percent($0["gpu_usages"][name]["mem"]) } }, maximum: 100)
            let codecs = gpus.flatMap { name in [("dec", "decoder"), ("enc", "encoder")].map { key, title in series("\(name) \(title)") { Self.percent($0["gpu_usages"][name][key]) } } }.filter { !$0.points.isEmpty }
            if !codecs.isEmpty { MetricChart(title: String(localized: "GPU video"), unit: "%", series: codecs, maximum: 100) }
            let heat = gpus.map { name in series(name) { $0["gpu_usages"][name]["temp"].double } }.filter { !$0.points.isEmpty }
            if !heat.isEmpty { MetricChart(title: String(localized: "GPU temperature"), unit: "°C", series: heat) }
        }
        let npus = stats["npu_usages"].keys
        if !npus.isEmpty { MetricChart(title: "NPU", unit: "%", series: npus.map { name in series(name) { Self.percent($0["npu_usages"][name]["npu"]) } }, maximum: 100) }
        let processes = stats["processes"].keys
        MetricChart(title: String(localized: "Process CPU"), unit: "%", series: processes.map { name in series(name.labelName) { $0["processes"][name]["cpu"].double } })
        MetricChart(title: String(localized: "Process memory"), unit: "%", series: processes.map { name in series(name.labelName) { $0["processes"][name]["mem"].double } })
    }

    private static func percent(_ value: JSONValue) -> Double? { value.double ?? value.string.flatMap { Double($0.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) } }

    @ViewBuilder private var cameras: some View {
        MetricChart(title: String(localized: "All cameras"), unit: "fps", series: [
            series(String(localized: "Camera")) { $0["camera_fps"].double }, series(String(localized: "Detection")) { $0["detection_fps"].double }, series(String(localized: "Skipped")) { $0["skipped_fps"].double },
        ])
        ForEach(session.cameras) { camera in CameraMetrics(camera: camera, stats: stats["cameras"][camera.name], cpu: stats["cpu_usages"], fps: [
            series(String(localized: "Camera")) { $0["cameras"][camera.name]["camera_fps"].double },
            series(String(localized: "Detection")) { $0["cameras"][camera.name]["detection_fps"].double },
            series(String(localized: "Skipped")) { $0["cameras"][camera.name]["skipped_fps"].double },
        ]) }
    }

    @ViewBuilder private var enrichments: some View {
        let keys = stats["embeddings"].keys
        if keys.isEmpty {
            ContentUnavailableView("No AI features in use", systemImage: "sparkles", description: Text("Turn on semantic search, face recognition or plate recognition in Frigate Settings to see how fast they run."))
        }
        ForEach(keys.filter { $0.hasSuffix("_speed") }, id: \.self) { key in
            MetricChart(title: Self.title(key), unit: "ms", series: [series(Self.title(key)) { $0["embeddings"][key].double }])
        }
        let rates = keys.filter { !$0.hasSuffix("_speed") }
        if !rates.isEmpty { MetricChart(title: String(localized: "Runs per second"), unit: "/s", series: rates.map { key in series(Self.title(key)) { $0["embeddings"][key].double } }) }
    }

    private static func title(_ key: String) -> String { key.replacingOccurrences(of: "_speed", with: "").labelName }
}

struct MetricPoint: Identifiable, Hashable {
    let date: Date
    let value: Double
    var id: Date { date }
}

struct MetricSeries: Identifiable {
    let name: String
    let points: [MetricPoint]
    var id: String { name }
}

struct MetricChart: View {
    let title: String
    let unit: String
    let series: [MetricSeries]
    var maximum: Double?
    var warning: Double?
    @State private var picked: Date?

    private static let palette: [Color] = [.starboard, .amber, .blue, .purple, .pink, .cyan, .brown, .gray]
    private func value(_ line: MetricSeries) -> Double? {
        guard let picked else { return line.points.last?.value }
        return line.points.min { abs($0.date.timeIntervalSince(picked)) < abs($1.date.timeIntervalSince(picked)) }?.value
    }
    /// Many processes: draw the busiest, list them all.
    private var drawn: [MetricSeries] { Array(series.sorted { ($0.points.map(\.value).max() ?? 0) > ($1.points.map(\.value).max() ?? 0) }.prefix(Self.palette.count)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if let picked { Text(picked.formatted(date: .omitted, time: .shortened)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary) }
            }
            if series.allSatisfy(\.points.isEmpty) { Text("No readings yet").foregroundStyle(.secondary) } else {
                Chart {
                    ForEach(drawn) { line in
                        ForEach(line.points) { point in
                            LineMark(x: .value("Time", point.date), y: .value(unit, point.value), series: .value("Name", line.name)).foregroundStyle(by: .value("Name", line.name)).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                        }
                    }
                    if let warning, (series.flatMap(\.points).map(\.value).max() ?? 0) > warning * 0.7 {
                        RuleMark(y: .value("Slow", warning)).foregroundStyle(Color.port.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    if let picked { RuleMark(x: .value("Time", picked)).foregroundStyle(.secondary) }
                }
                .chartForegroundStyleScale(domain: drawn.map(\.name), range: Array(Self.palette.prefix(max(drawn.count, 1))))
                .chartYScale(domain: 0...max(maximum ?? 0, (series.flatMap(\.points).map(\.value).max() ?? 1) * 1.15, 1))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisGridLine(); AxisValueLabel(format: .dateTime.hour().minute()) } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
                .chartLegend(.hidden)
                .chartXSelection(value: $picked)
                .frame(height: 130)
                VStack(spacing: 4) {
                    ForEach(drawn.enumerated().map { ($0.offset, $0.element) }, id: \.1.id) { index, line in
                        HStack {
                            Circle().fill(Self.palette[index]).frame(width: 8, height: 8)
                            Text(line.name)
                            Spacer()
                            if let value = value(line) { Text("\(decimalText(value, value < 10 ? 1 : 0)) \(unit)").monospacedDigit().foregroundStyle(warning.map { value > $0 } == true ? Color.port : .secondary) }
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
    }
}

private struct CameraMetrics: View {
    let camera: CameraConfig
    let stats: JSONValue
    let cpu: JSONValue
    let fps: [MetricSeries]
    @Environment(ServerSession.self) private var session
    @State private var probe: ProbeRequest?

    private var quality: (String, Color)? {
        switch stats["connection_quality"].string {
        case "excellent": (String(localized: "Good connection"), .starboard)
        case "fair": (String(localized: "Fair connection"), .amber)
        case "poor": (String(localized: "Poor connection"), .port)
        case "unusable": (String(localized: "Unusable connection"), .port)
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(camera.title).font(.title3.weight(.semibold))
                Spacer()
                if session.isAdmin { Button("Stream Details", systemImage: "info.circle") { probe = ProbeRequest(camera: camera.name) }.labelStyle(.iconOnly) }
            }
            if let quality {
                let reconnects = stats["reconnects_last_hour"].int ?? 0, stalls = stats["stalls_last_hour"].int ?? 0
                Label(quality.0 + (reconnects + stalls > 0 ? String(localized: " · \(reconnects) reconnects, \(stalls) stalls in the last hour") : ""), systemImage: "wifi").font(.subheadline).foregroundStyle(quality.1)
            }
            MetricChart(title: String(localized: "Frames"), unit: "fps", series: fps)
            HStack {
                usage(String(localized: "Decoding"), "ffmpeg_pid"); usage(String(localized: "Capture"), "capture_pid"); usage(String(localized: "Detection"), "pid")
            }
        }
        .sheet(item: $probe) { ProbeSheet(request: $0) }
    }

    private func usage(_ title: String, _ key: String) -> some View {
        let process = cpu[stats[key].string ?? ""]
        return VStack(spacing: 2) {
            Text("\(process["cpu"].string ?? "–") %").font(.headline.monospacedDigit())
            Text("\(title) CPU").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ProbeRequest: Identifiable {
    var camera: String?
    var path: String?
    var id: String { camera ?? path ?? "" }
}

/// What ffprobe says about a camera's streams, plus the keyframe check.
struct ProbeSheet: View {
    let request: ProbeRequest
    @Environment(ServerSession.self) private var session
    @State private var state = Loadable<[JSONValue]>.loading
    @State private var keyframes: JSONValue = .null

    var body: some View {
        SheetScaffold(title: request.camera.map(session.title) ?? String(localized: "Stream details")) {
            List {
                switch state {
                case .loaded(let results):
                    ForEach(Array(results.enumerated()), id: \.offset) { index, result in
                        Section("Stream \(index + 1)") {
                            if result["return_code"].int == 0 {
                                ForEach(Array((result["stdout"]["streams"].array ?? []).enumerated()), id: \.offset) { _, stream in
                                    let isVideo = stream["width"].double ?? 0 > 0
                                    DetailRow(title: isVideo ? String(localized: "Video") : String(localized: "Audio"), value: stream["codec_long_name"].string ?? stream["codec_name"].string ?? String(localized: "Unknown"))
                                    if isVideo {
                                        DetailRow(title: String(localized: "Resolution"), value: "\(stream["width"].string ?? "") × \(stream["height"].string ?? "")")
                                        DetailRow(title: String(localized: "Frame rate"), value: Self.rate(stream["avg_frame_rate"].string ?? stream["r_frame_rate"].string ?? ""))
                                    }
                                }
                            } else { Text(Self.lines(result["stderr"])).font(.footnote.monospaced()).foregroundStyle(Color.port) }
                        }
                    }
                default: LoadView(state: state, retry: load) { _ in EmptyView() }
                }
                if !keyframes.isNull {
                    Section {
                        ForEach(Array((keyframes["streams"].array ?? [keyframes]).enumerated()), id: \.offset) { _, entry in
                            DetailRow(title: String(localized: "Check"), value: (entry["severity"].string ?? String(localized: "Unknown")).labelName)
                            if let gap = entry["max_gap"].double ?? entry["max_interval"].double { DetailRow(title: String(localized: "Longest gap"), value: "\(decimalText(gap, 1)) s") }
                            if let gap = entry["avg_gap"].double ?? entry["avg_interval"].double { DetailRow(title: String(localized: "Average gap"), value: "\(decimalText(gap, 1)) s") }
                        }
                    } header: { Text("Keyframes") } footer: { Text("Long gaps between keyframes make live view slow to start and recordings less exact.") }
                }
            }
        }
        .task { await load() }
    }

    private static func rate(_ text: String) -> String {
        let parts = text.split(separator: "/").compactMap { Double($0) }
        guard parts.count == 2, parts[1] > 0 else { return text }
        return "\(decimalText(parts[0] / parts[1], 1)) fps"
    }
    private static func lines(_ value: JSONValue) -> String { value.array?.compactMap(\.string).joined(separator: "\n") ?? value.string ?? String(localized: "The stream couldn't be read.") }

    private func load() async {
        await $state.load { try await session.client.get("ffprobe", ["paths": request.camera.map { "camera:\($0)" } ?? request.path, "detailed": "true"], as: [JSONValue].self) }
        if let camera = request.camera, let result = try? await session.client.get("keyframe_analysis", ["camera": camera], as: JSONValue.self) { keyframes = result }
    }
}

private struct StorageMetrics: View {
    let stats: JSONValue
    @Environment(ServerSession.self) private var session
    @State private var usage: [(name: String, size: Double, percent: Double, bandwidth: Double)] = []
    @State private var firstRecording: Date?

    private var recordings: JSONValue { stats["service"]["storage"]["/media/frigate/recordings"] }
    private var total: Double { recordings["total"].double ?? 0 }
    private var frigate: Double { usage.map(\.size).reduce(0, +) }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Recordings").font(.headline)
                if total > 0 {
                    let used = recordings["used"].double ?? 0
                    GeometryReader { proxy in
                        HStack(spacing: 2) {
                            Rectangle().fill(Color.starboard).frame(width: proxy.size.width * min(frigate / total, 1))
                            Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: proxy.size.width * max(min((used - frigate) / total, 1), 0))
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(height: 16).background(Color(.tertiarySystemFill)).clipShape(.capsule)
                    .accessibilityHidden(true)
                    row("Frigate", frigate, .starboard)
                    row(String(localized: "Other files"), max(used - frigate, 0), .secondary)
                    row(String(localized: "Free"), recordings["free"].double ?? 0, Color(.tertiarySystemFill))
                    if let firstRecording { Text("Oldest recording: \(firstRecording.formatted(date: .long, time: .omitted))").font(.subheadline).foregroundStyle(.secondary).padding(.top, 4) }
                }
            }
            .padding().background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))

            if !usage.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("By camera").font(.headline)
                    let biggest = usage.map(\.size).max() ?? 1
                    ForEach(usage, id: \.name) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.name)
                                Spacer()
                                Text(sizeText(megabytes: item.size)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            Capsule().fill(Color(.tertiarySystemFill)).frame(height: 6).overlay(alignment: .leading) {
                                GeometryReader { Capsule().fill(Color.starboard).frame(width: max($0.size.width * item.size / max(biggest, 0.001), 4)) }
                            }
                            if item.bandwidth > 0 { Text("\(sizeText(megabytes: item.bandwidth)) per hour").font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                }
                .padding().background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
            }

            VStack(alignment: .leading, spacing: 14) {
                Text("Working storage").font(.headline)
                ForEach([("/tmp/cache", String(localized: "Recording cache")), ("/dev/shm", String(localized: "Shared memory"))], id: \.0) { path, title in
                    let entry = stats["service"]["storage"][path]
                    if let total = entry["total"].double, total > 0 {
                        VStack(alignment: .leading, spacing: 6) {
                            LabeledContent(title, value: "\(sizeText(megabytes: entry["used"].double ?? 0)) of \(sizeText(megabytes: total))")
                            ProgressView(value: min((entry["used"].double ?? 0) / total, 1))
                            if let minimum = entry["min_shm"].double, total < minimum { Label("Too small. Frigate recommends at least \(sizeText(megabytes: minimum)).", systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Color.amber) }
                        }
                    }
                }
            }
            .padding().background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
        }
        .task { await load() }
    }

    private func row(_ title: String, _ value: Double, _ color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(title)
            Spacer()
            Text("\(sizeText(megabytes: value)) (\(decimalText(value / max(total, 1) * 100, 1)) %)").monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    private func load() async {
        if session.isAdmin, let value = try? await session.client.get("recordings/storage", as: JSONValue.self) {
            usage = (value.object ?? [:]).map { ($0.key, $0.value["usage"].double ?? 0, $0.value["usage_percent"].double ?? 0, $0.value["bandwidth"].double ?? 0) }.sorted { $0.1 > $1.1 }
        }
        if let days = try? await session.client.get("recordings/summary", ["timezone": TimeZone.current.identifier], as: JSONValue.self) { firstRecording = days.keys.first.flatMap(Date.from(dayKey:)) }
    }
}
