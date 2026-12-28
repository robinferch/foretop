import SwiftUI

/// Plays the preview footage of every camera at once, skipping quiet stretches.
struct MotionReview: View {
    let start: Double
    let end: Double
    let cameras: Set<String>
    @Environment(ServerSession.self) private var session
    @State private var sources: [ScrubSource] = []
    @State private var data = TimelineData()
    @State private var active: [Int: Set<String>] = [:]
    @State private var time = 0.0
    @State private var isPlaying = false
    @State private var speed = 8.0
    @State private var skipsQuiet = true
    @State private var isLoaded = false

    private var range: ClosedRange<Double> { start...min(end, Date.now.timeIntervalSince1970) }
    private func moving(_ camera: String) -> Bool { active[Int(time / 30)]?.contains(camera) ?? false }

    var body: some View {
        GeometryReader { proxy in
            let isWide = proxy.size.width > proxy.size.height
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: isWide ? 260 : 160), spacing: 8)], spacing: 8) {
                        ForEach(sources, id: \.camera) { source in tile(source) }
                    }
                    .padding(.horizontal)
                }
                VStack(spacing: 0) {
                    controls
                    TimelineRail(time: $time, range: range, data: data) { target in
                        isPlaying = false
                        show(target)
                    } onSettle: { show($0) }
                }
                .frame(width: isWide ? 320 : nil, height: isWide ? nil : proxy.size.height * 0.5)
            }
        }
        .overlay { if !isLoaded { ProgressView() } }
        .task { await load() }
        .task(id: isPlaying) { await play() }
        .onDisappear {
            isPlaying = false
            sources.forEach { $0.close() }
        }
    }

    private func tile(_ source: ScrubSource) -> some View {
        NavigationLink(value: Route.recording(camera: source.camera, time: time)) {
            ScrubPreview(source: source)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    Text(session.title(source.camera)).font(.caption.weight(.semibold)).foregroundStyle(.white).shadow(radius: 2).padding(8)
                }
                .clipShape(.rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.amber, lineWidth: moving(source.camera) ? 3 : 0) }
                .opacity(moving(source.camera) || !isPlaying ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(moving(source.camera) ? String(localized: "\(session.title(source.camera)), motion") : session.title(source.camera))
    }

    private var controls: some View {
        HStack(spacing: 16) {
            Button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill") { isPlaying.toggle() }
                .labelStyle(.iconOnly).font(.title3).frame(width: 48, height: 48)
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
            VStack(alignment: .leading) {
                Text(Date(time).clock).font(.headline.weight(.semibold)).monospacedDigit()
                Text(Date(time).dayTitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Picker("Speed", selection: $speed) { ForEach([4.0, 8, 12, 16, 32], id: \.self) { Text("\(Int($0))×").tag($0) } }
                Toggle("Skip Quiet Parts", isOn: $skipsQuiet)
            } label: { Text("\(Int(speed))×").font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel("Speed")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func load() async {
        guard !isLoaded else { return }
        let names = session.cameras.filter { $0.inReview && (cameras.isEmpty || cameras.contains($0.name)) }.map(\.name)
        sources = names.map { ScrubSource(session: session, camera: $0) }
        let range = range
        time = range.lowerBound
        async let timeline = TimelineData.load(session, cameras: names, from: range.lowerBound, to: range.upperBound)
        await withTaskGroup(of: Void.self) { group in
            for source in sources { group.addTask { await source.load(from: range.lowerBound, to: range.upperBound) } }
        }
        if let loaded = try? await timeline {
            data = loaded
            for sample in loaded.motion where (sample.motion ?? 0) > 0 {
                // The combined answer names every camera that moved in this bucket.
                let names = (sample.camera ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                active[Int(sample.start_time / 30), default: []].formUnion(names)
            }
            time = loaded.motion.first?.start_time ?? range.lowerBound
        }
        isLoaded = true
        show(time)
    }

    private func show(_ target: Double) { sources.forEach { $0.show(target) } }

    private func play() async {
        guard isPlaying else { return }
        if time >= range.upperBound - 1 { time = data.motion.first?.start_time ?? range.lowerBound }
        while isPlaying, !Task.isCancelled, time < range.upperBound {
            try? await Task.sleep(for: .milliseconds(250))
            var next = time + 0.25 * speed
            if skipsQuiet, active[Int(next / 30)] == nil {
                guard let jump = data.motion.first(where: { $0.start_time > next }) else { break }
                next = jump.start_time
            }
            time = next
            show(next)
        }
        isPlaying = false
    }
}

/// Plays a GIF from the server, falling back to a still while it loads.
struct AnimatedRemoteImage: View {
    let path: String
    let still: String
    @Environment(ServerSession.self) private var session
    @State private var frame: UIImage?

    var body: some View {
        ZStack {
            RemoteImage(path: still)
            if let frame { Image(uiImage: frame).resizable().aspectRatio(contentMode: .fill) }
        }
        .clipped()
        .task(id: path) {
            guard let data = try? await session.client.data(path), let source = CGImageSourceCreateWithData(data as CFData, nil) else { return }
            let count = CGImageSourceGetCount(source)
            guard count > 1 else { return }
            var index = 0
            while !Task.isCancelled {
                if let image = CGImageSourceCreateImageAtIndex(source, index, nil) { frame = UIImage(cgImage: image) }
                index = (index + 1) % count
                try? await Task.sleep(for: .milliseconds(110))
            }
        }
    }
}
