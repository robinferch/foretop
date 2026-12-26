import SwiftUI

/// What the timeline draws for one day.
struct TimelineData {
    var items: [ReviewItem] = []
    var motion: [MotionSample] = []
    var gaps: [TimeSpan] = []
    var bucket = 60.0
    var peak = 1.0

    init(items: [ReviewItem] = [], motion: [MotionSample] = [], gaps: [TimeSpan] = [], bucket: Double = 60) {
        self.items = items
        self.motion = motion.filter { ($0.motion ?? 0) > 0 }.sorted { $0.start_time < $1.start_time }
        self.gaps = gaps
        self.bucket = bucket
        // A single spike shouldn't flatten the rest of the day, and a quiet day should look quiet.
        let sorted = self.motion.map { $0.motion ?? 0 }.sorted()
        peak = max(sorted.isEmpty ? 1 : sorted[Int(Double(sorted.count - 1) * 0.97)], (sorted.last ?? 0) * 0.4, 1)
    }

    static func load(_ session: ServerSession, cameras: [String], from start: Double, to end: Double, filter: ReviewFilter = ReviewFilter()) async throws -> TimelineData {
        let names = cameras.joined(separator: ",")
        async let items = session.client.get("review", ["cameras": names, "after": "\(start)", "before": "\(end)", "labels": filter.labelQuery, "zones": filter.zoneQuery], as: [ReviewItem].self)
        async let motion = session.client.get("review/activity/motion", ["cameras": names, "after": "\(start)", "before": "\(end)", "scale": "30"], as: [MotionSample].self)
        async let gaps = session.client.get("recordings/unavailable", ["cameras": names, "after": "\(start)", "before": "\(end)", "scale": "30"], as: [TimeSpan].self)
        return TimelineData(items: try await items, motion: (try? await motion) ?? [], gaps: (try? await gaps) ?? [], bucket: 30)
    }
}

/// Foretop's log line: time runs down the screen past a fixed playhead. Motion is a centred
/// waveform, alerts and detections are coloured marks along the edge.
struct TimelineRail: View {
    @Binding var time: Double
    let range: ClosedRange<Double>
    let data: TimelineData
    var selection: ClosedRange<Double>?
    var onScrub: (Double) -> Void
    var onSettle: (Double) -> Void
    @State private var scale = 0.35 // points per second
    @State private var dragStart: Double?
    @State private var pinchStart: Double?

    var body: some View {
        GeometryReader { proxy in
            RailCanvas(time: time, scale: scale, range: range, data: data, selection: selection)
                .contentShape(.rect)
                .gesture(drag(proxy.size.height))
                .simultaneousGesture(MagnifyGesture().onChanged { value in
                    if pinchStart == nil { pinchStart = scale }
                    scale = min(max((pinchStart ?? scale) * value.magnification, 0.02), 6)
                }.onEnded { _ in pinchStart = nil })
                .onTapGesture(coordinateSpace: .local) { point in
                    let target = clamp(time + (point.y - proxy.size.height / 2) / scale)
                    // Tapping near a mark goes to its start.
                    let hit = point.x < 64 ? data.items.first { target >= $0.start_time - 12 / scale && target <= ($0.end_time ?? $0.start_time) + 12 / scale } : nil
                    settle(hit?.start_time ?? target)
                }
        }
        .overlay(alignment: .bottomTrailing) { zoomButtons }
        .sensoryFeedback(.selection, trigger: Int(time / markInterval)) { _, _ in dragStart != nil }
        .accessibilityElement()
        .accessibilityLabel("Timeline")
        .accessibilityValue(Date(time).formatted(date: .omitted, time: .standard))
        .accessibilityAdjustableAction { direction in settle(clamp(time + (direction == .increment ? 30 : -30))) }
        .accessibilityIdentifier("timeline")
    }

    private var markInterval: Double { RailCanvas.interval(scale) }
    private func clamp(_ value: Double) -> Double { min(max(value, range.lowerBound), range.upperBound) }

    private func settle(_ target: Double) {
        withAnimation(.snappy) { time = target }
        onSettle(target)
    }

    private func drag(_ height: Double) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if dragStart == nil { dragStart = time }
                time = clamp((dragStart ?? time) - value.translation.height / scale)
                onScrub(time)
            }
            .onEnded { value in
                let target = clamp((dragStart ?? time) - value.predictedEndTranslation.height / scale)
                dragStart = nil
                withAnimation(.easeOut(duration: abs(target - time) * scale > 40 ? 0.5 : 0.15)) { time = target }
                onScrub(target)
                onSettle(target)
            }
    }

    private var zoomButtons: some View {
        GlassEffectContainer {
            VStack(spacing: 0) {
                Button { withAnimation(.snappy) { scale = min(scale * 2, 6) } } label: { Label("Zoom In", systemImage: "plus").frame(width: 44, height: 44).contentShape(.rect) }
                Button { withAnimation(.snappy) { scale = max(scale / 2, 0.02) } } label: { Label("Zoom Out", systemImage: "minus").frame(width: 44, height: 44).contentShape(.rect) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .padding(12)
    }
}

private struct RailCanvas: View, Animatable {
    var time: Double
    var scale: Double
    let range: ClosedRange<Double>
    let data: TimelineData
    let selection: ClosedRange<Double>?

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { MainActor.assumeIsolated { AnimatablePair(time, scale) } }
        set { MainActor.assumeIsolated { time = newValue.first; scale = newValue.second } }
    }

    static func interval(_ scale: Double) -> Double {
        [5, 10, 30, 60, 300, 600, 1800, 3600, 7200].first { $0 * scale >= 56 } ?? 7200
    }

    var body: some View {
        Canvas { context, size in
            let centre = size.height / 2
            func y(_ moment: Double) -> Double { centre + (moment - time) * scale }
            let visible = max(range.lowerBound, time - centre / scale)...max(range.lowerBound, min(range.upperBound, time + centre / scale))
            let axis = (size.width - 74) / 2 + 30

            // Times without recordings.
            for gap in data.gaps where gap.end_time > visible.lowerBound && gap.start_time < visible.upperBound {
                let top = y(max(gap.start_time, visible.lowerBound)), bottom = y(min(gap.end_time, visible.upperBound))
                context.fill(Path(CGRect(x: 30, y: top, width: size.width - 104, height: max(bottom - top, 1))), with: .color(.secondary.opacity(0.08)))
                if bottom - top > 44 {
                    context.draw(Text("Not recorded").font(.caption).foregroundStyle(.tertiary), at: CGPoint(x: axis, y: (top + bottom) / 2))
                }
            }

            // Motion waveform. Merge samples that would share a pixel row.
            let step = max(data.bucket, 3 / scale)
            var bars = Path()
            var slot = -Double.infinity, level = 0.0
            func flush() {
                guard level > 0 else { return }
                let half = max(min(level / data.peak, 1), 0.03) * (size.width - 120) / 2
                bars.addRoundedRect(in: CGRect(x: axis - half, y: y(slot) + 0.75, width: half * 2, height: max(step * scale - 1.5, 1)), cornerSize: CGSize(width: 1.5, height: 1.5))
            }
            for sample in data.motion where sample.start_time >= visible.lowerBound - step && sample.start_time <= visible.upperBound {
                let next = (sample.start_time / step).rounded(.down) * step
                if next != slot { flush(); slot = next; level = 0 }
                level = max(level, sample.motion ?? 0)
            }
            flush()
            context.fill(bars, with: .color(.primary.opacity(0.32)))

            if let selection {
                let rect = CGRect(x: 22, y: y(selection.lowerBound), width: size.width - 96, height: (selection.upperBound - selection.lowerBound) * scale)
                context.fill(Path(roundedRect: rect, cornerRadius: 8), with: .color(.starboard.opacity(0.18)))
                context.stroke(Path(roundedRect: rect, cornerRadius: 8), with: .color(.starboard), lineWidth: 1.5)
            }

            // Alerts and detections.
            for item in data.items.sorted(by: { ($0.severity == .alert ? 1 : 0) < ($1.severity == .alert ? 1 : 0) }) where item.severity != .motion {
                let end = item.end_time ?? range.upperBound
                guard end > visible.lowerBound, item.start_time < visible.upperBound else { continue }
                let top = y(item.start_time)
                let rect = CGRect(x: 12, y: top, width: 8, height: max((end - item.start_time) * scale, 8))
                context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(item.severity.color.opacity(item.has_been_reviewed ? 0.4 : 1)))
            }

            // Clock marks.
            let mark = Self.interval(scale)
            let offset = Double(TimeZone.current.secondsFromGMT(for: Date(time)))
            var moment = ((visible.lowerBound + offset) / mark).rounded(.up) * mark - offset
            while moment <= visible.upperBound {
                let at = y(moment)
                context.stroke(Path { $0.move(to: CGPoint(x: size.width - 70, y: at)); $0.addLine(to: CGPoint(x: size.width - 62, y: at)) }, with: .color(.secondary.opacity(0.6)), lineWidth: 1)
                if abs(at - centre) > 18 {
                    let text = Date(moment).formatted(mark < 60 ? .dateTime.hour().minute().second() : .dateTime.hour().minute())
                    context.draw(Text(text).font(.caption2.monospacedDigit()).foregroundStyle(.secondary), at: CGPoint(x: size.width - 8, y: at), anchor: .trailing)
                }
                moment += mark
            }

            // Playhead.
            context.fill(Path(CGRect(x: 0, y: centre - 1, width: size.width, height: 2)), with: .color(.starboard))
            context.fill(Path(ellipseIn: CGRect(x: axis - 5, y: centre - 5, width: 10, height: 10)), with: .color(.starboard))
        }
    }
}
