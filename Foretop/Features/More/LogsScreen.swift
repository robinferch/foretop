import SwiftUI

struct LogsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var service = "frigate"
    @State private var lines: [LogLine] = []
    @State private var firstLine = 0
    @State private var problem: String?
    @State private var query = ""
    @State private var levels: Set<LogLine.Level> = []
    @State private var follows = true
    @State private var position = ScrollPosition()
    @State private var shared: SharedFile?

    private var shown: [LogLine] {
        lines.filter { (levels.isEmpty || levels.contains($0.level)) && (query.isEmpty || $0.text.localizedCaseInsensitiveContains(query)) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if firstLine > 0 { Button("Load Earlier Lines") { Task { await loadEarlier() } }.frame(maxWidth: .infinity).padding() }
                ForEach(shown) { LogRow(line: $0) }
                if let problem { Text(problem).foregroundStyle(.secondary).padding() }
            }
            .scrollTargetLayout()
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .defaultScrollAnchor(.top, for: .alignment)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 80 } action: { _, atEnd in follows = atEnd }
        .overlay(alignment: .bottomTrailing) {
            if !follows { GlassCircleButton(title: String(localized: "Jump to Newest"), symbol: "arrow.down.to.line") { withAnimation { position.scrollTo(edge: .bottom) } }.padding() }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Service", selection: $service) {
                Text("Frigate").tag("frigate")
                Text("go2rtc").tag("go2rtc")
                Text("nginx").tag("nginx")
            }
            .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8).background(.bar)
        }
        .searchable(text: $query, prompt: "Search log")
        .navigationTitle("Logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Filter", systemImage: levels.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") {
                    ForEach(LogLine.Level.allCases, id: \.self) { level in
                        Toggle(level.title, isOn: Binding { levels.contains(level) } set: { if $0 { levels.insert(level) } else { levels.remove(level) } })
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Share Log", systemImage: "square.and.arrow.up") {
                    Task { await model.perform { shared = SharedFile(url: try await session.client.download("api/logs/\(service)?download=true", filename: "\(service) \(Date.now.fileStamp).log")) } }
                }
            }
        }
        .sheet(item: $shared) { ShareSheet(items: [$0.url]) }
        .task(id: service) { await run() }
    }

    private func run() async {
        lines = []
        problem = nil
        do {
            let total = try await session.client.get("logs/\(service)", ["start": "0", "end": "1"], as: JSONValue.self)["totalLines"].int ?? 0
            firstLine = max(total - 300, 0)
            lines = try await fetch(firstLine, total)
            var next = total
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                let page = try await session.client.get("logs/\(service)", ["start": "\(next)"], as: JSONValue.self)
                let count = page["totalLines"].int ?? next
                if count < next { return await run() } // The log was rotated or Frigate restarted.
                lines += page["lines"].strings.enumerated().map { LogLine(id: next + $0.offset, raw: $0.element) }
                guard count > next else { continue }
                next = count
                if follows { position.scrollTo(edge: .bottom) }
            }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func fetch(_ start: Int, _ end: Int) async throws -> [LogLine] {
        try await session.client.get("logs/\(service)", ["start": "\(start)", "end": "\(end)"], as: JSONValue.self)["lines"].strings.enumerated().map { LogLine(id: start + $0.offset, raw: $0.element) }
    }

    private func loadEarlier() async {
        let start = max(firstLine - 500, 0)
        guard let earlier = try? await fetch(start, firstLine) else { return }
        lines = earlier + lines
        firstLine = start
    }
}

nonisolated struct LogLine: Identifiable, Hashable, Sendable {
    enum Level: CaseIterable, Sendable {
        case debug, info, warning, error
        var title: String {
            switch self {
            case .debug: String(localized: "Debug")
            case .info: String(localized: "Info")
            case .warning: String(localized: "Warnings")
            case .error: String(localized: "Errors")
            }
        }
    }
    let id: Int
    let time: String
    let text: String
    let level: Level

    init(id: Int, raw: String) {
        self.id = id
        // "2026-12-26 17:43:43.220256207  [2026-12-26 17:43:43] frigate.app  INFO : text"
        let parts = raw.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        if parts.count == 3, parts[0].count == 10, parts[1].contains(":") {
            time = String(parts[1].prefix(8))
            var rest = String(parts[2]).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("[20"), let end = rest.firstIndex(of: "]") { rest = String(rest[rest.index(after: end)...]).trimmingCharacters(in: .whitespaces) }
            text = rest
        } else {
            time = ""
            text = raw
        }
        let head = text.prefix(90).uppercased()
        level = head.contains("ERROR") || head.contains("CRITICAL") || head.contains("FATAL") || head.contains(" ERR ") ? .error
            : head.contains("WARN") || head.contains(" WRN ") ? .warning
            : head.contains("DEBUG") || head.contains(" DBG ") || head.contains(" TRC ") ? .debug : .info
    }
}

private struct LogRow: View {
    let line: LogLine
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Rectangle().fill(line.level == .error ? Color.port : line.level == .warning ? .amber : .clear).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                if !line.time.isEmpty { Text(line.time).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary) }
                Text(line.text).font(.caption.monospaced()).foregroundStyle(line.level == .debug ? .secondary : .primary)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 3)
        .padding(.trailing)
        .contentShape(.rect)
        .contextMenu { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.text } }
    }
}

/// Raw WebSocket traffic, for people who build automations.
struct MessagesScreen: View {
    @Environment(ServerSession.self) private var session
    @State private var query = ""
    @State private var isPaused = false
    @State private var frozen: [SocketMessage] = []

    private var shown: [SocketMessage] { (isPaused ? frozen : session.socket.log).reversed().filter { query.isEmpty || $0.topic.localizedCaseInsensitiveContains(query) || $0.payload.localizedCaseInsensitiveContains(query) } }

    var body: some View {
        List(shown) { message in
            NavigationLink { MessageDetail(message: message) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(message.topic).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(message.date.clock).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Text(message.payload.prefix(160)).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .listStyle(.plain)
        .overlay { if shown.isEmpty { ContentUnavailableView("Waiting for messages", systemImage: "antenna.radiowaves.left.and.right", description: Text("Everything Frigate sends to its apps shows up here.")) } }
        .searchable(text: $query, prompt: "Topic or text")
        .navigationTitle("Live messages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(isPaused ? "Resume" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill") {
                frozen = session.socket.log
                isPaused.toggle()
            }
        }
        .onAppear { session.socket.recordsLog = true }
        .onDisappear { session.socket.recordsLog = false }
    }
}

private struct MessageDetail: View {
    let message: SocketMessage
    private var pretty: String {
        guard let value = JSONValue.parse(message.payload), value.object != nil || value.array != nil else { return message.payload }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? message.payload
    }
    var body: some View {
        ScrollView { Text(pretty).font(.footnote.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
            .navigationTitle(message.topic)
            .toolbar { ShareLink(item: pretty) }
    }
}
