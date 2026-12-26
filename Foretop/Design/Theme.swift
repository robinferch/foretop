import SwiftUI

/// Foretop's colours follow a ship's running lights: green to starboard means all is well and live,
/// red to port means an alert, and amber marks a detection.
extension Color {
    static let starboard = Color("AccentColor")
    static let port = Color("Port")
    static let amber = Color("Amber")
    static let tile = Color("Tile")
}

extension Severity {
    var color: Color {
        switch self {
        case .alert: .port
        case .detection: .amber
        case .motion: .secondary
        }
    }
    var title: String {
        switch self {
        case .alert: String(localized: "Alerts")
        case .detection: String(localized: "Detections")
        case .motion: String(localized: "Motion")
        }
    }
    var symbol: String {
        switch self {
        case .alert: "exclamationmark.triangle.fill"
        case .detection: "eye.fill"
        case .motion: "wind"
        }
    }
}

extension Font {
    /// Wide lettering, like a name painted on a hull. Used for camera names and clock times.
    static func hull(_ style: TextStyle, weight: Weight = .semibold) -> Font { .system(style, weight: weight).width(.expanded) }
}

/// The app's mark: a lookout above a masthead platform, which doubles as a camera on its mount.
struct BrandMark: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 100
            context.scaleBy(x: scale, y: scale)
            let color = GraphicsContext.Shading.color(.starboard)
            var ring = Path()
            ring.addArc(center: CGPoint(x: 50, y: 31), radius: 25, startAngle: .degrees(153), endAngle: .degrees(27), clockwise: false)
            ring.addArc(center: CGPoint(x: 50, y: 31), radius: 14.5, startAngle: .degrees(49), endAngle: .degrees(131), clockwise: true)
            ring.closeSubpath()
            context.fill(ring, with: color)
            context.fill(Path(ellipseIn: CGRect(x: 43, y: 24, width: 14, height: 14)), with: color)
            context.fill(Path(roundedRect: CGRect(x: 11, y: 46, width: 78, height: 10), cornerRadius: 5), with: .style(.primary))
            var basket = Path()
            basket.addLines([CGPoint(x: 19, y: 60), CGPoint(x: 81, y: 60), CGPoint(x: 74, y: 80), CGPoint(x: 26, y: 80)])
            basket.closeSubpath()
            context.fill(basket, with: .style(.primary))
            context.fill(Path(CGRect(x: 44, y: 84, width: 12, height: 15)), with: .style(.primary))
        }
        .accessibilityHidden(true)
    }
}

enum LabelSymbol {
    static func name(for label: String) -> String {
        switch label.replacingOccurrences(of: "-verified", with: "") {
        case "person": "figure.walk"
        case "car": "car.fill"
        case "truck": "truck.box.fill"
        case "bus", "school_bus": "bus.fill"
        case "motorcycle": "motorcycle.fill"
        case "bicycle": "bicycle"
        case "dog", "bark": "dog.fill"
        case "cat": "cat.fill"
        case "bird": "bird.fill"
        case "package": "shippingbox.fill"
        case "face": "face.smiling"
        case "license_plate": "licenseplate.fill"
        case "boat": "sailboat.fill"
        case "horse", "deer", "cow", "sheep", "fox", "raccoon", "squirrel", "rabbit", "bear": "pawprint.fill"
        case "speech", "yell", "scream": "waveform"
        case "fire_alarm", "smoke_alarm", "alarm": "bell.fill"
        case "fire": "flame.fill"
        case "umbrella": "umbrella.fill"
        case "amazon", "ups", "fedex", "dhl", "usps", "dpd", "gls", "postnl", "postnord", "royal_mail", "an_post", "purolator", "canada_post": "shippingbox.fill"
        default: "viewfinder"
        }
    }
}

// MARK: Shared pieces

struct Chip: View {
    let title: String
    var symbol: String?
    var isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .foregroundStyle(isOn ? Color(.systemBackground) : .primary)
            .background(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(Color(.secondarySystemFill)), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Shows loading, error, empty and loaded states the same way everywhere.
struct LoadView<Value, Content: View>: View {
    let state: Loadable<Value>
    var empty: (title: String, symbol: String, text: String)?
    var isEmpty: (Value) -> Bool = { _ in false }
    let retry: () async -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 240)
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't load this", systemImage: "wifi.exclamationmark")
            } description: { Text(message) } actions: {
                Button("Try Again") { Task { await retry() } }.buttonStyle(.bordered)
            }
        case .loaded(let value):
            if isEmpty(value), let empty {
                ContentUnavailableView(empty.title, systemImage: empty.symbol, description: Text(empty.text))
            } else {
                content(value)
            }
        }
    }
}

enum Loadable<Value> {
    case loading, loaded(Value), failed(String)

    var value: Value? { if case .loaded(let value) = self { value } else { nil } }
}

extension Binding {
    /// Runs a request and stores the outcome. Keeps what's on screen when a refresh fails.
    func load<Item>(_ work: () async throws -> Item) async where Value == Loadable<Item> {
        do { wrappedValue = .loaded(try await work()) } catch is CancellationError {} catch {
            if wrappedValue.value == nil { wrappedValue = .failed(error.localizedDescription) }
        }
    }
}

struct ToastView: View {
    let toast: Toast
    private var symbol: String {
        switch toast.kind {
        case .success: "checkmark.circle.fill"
        case .failure: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }
    }
    private var color: Color {
        switch toast.kind {
        case .success: .starboard
        case .failure: .port
        case .info: .secondary
        }
    }
    var body: some View {
        Label { Text(toast.text).font(.subheadline.weight(.medium)) } icon: { Image(systemName: symbol).foregroundStyle(color) }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .padding(.horizontal)
            .accessibilityAddTraits(.isStaticText)
    }
}

/// A row in a sheet or list with a value on the right that wraps instead of truncating.
struct DetailRow: View {
    let title: String
    let value: String
    var body: some View {
        LabeledContent(title) { Text(value).multilineTextAlignment(.trailing).textSelection(.enabled) }
    }
}

struct SheetScaffold<Content: View>: View {
    let title: String
    var confirm: String?
    var canConfirm = true
    var onConfirm: () async -> Bool = { true }
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                    if let confirm {
                        ToolbarItem(placement: .confirmationAction) {
                            if isWorking { ProgressView() } else {
                                Button(confirm) {
                                    isWorking = true
                                    Task {
                                        if await onConfirm() { dismiss() }
                                        isWorking = false
                                    }
                                }
                                .disabled(!canConfirm)
                            }
                        }
                    }
                }
        }
        .showsToasts(inSheet: true)
    }
}

/// A menu that fills its row, so tapping anywhere in the row opens it.
struct RowMenu<Items: View>: View {
    let title: LocalizedStringKey
    var systemImage: String?
    @ViewBuilder var items: Items

    init(_ title: LocalizedStringKey, systemImage: String? = nil, @ViewBuilder items: () -> Items) {
        self.title = title
        self.systemImage = systemImage
        self.items = items()
    }

    var body: some View {
        Menu { items } label: {
            Group {
                if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
    }
}

// MARK: Formatting

extension Date {
    init(_ seconds: Double) { self.init(timeIntervalSince1970: seconds) }
    var clock: String { formatted(date: .omitted, time: .standard) }
    var shortClock: String { formatted(date: .omitted, time: .shortened) }
    var dayTitle: String {
        if Calendar.current.isDateInToday(self) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(self) { return String(localized: "Yesterday") }
        return formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
    /// Frigate keys days in the viewer's time zone as yyyy-MM-dd.
    var dayKey: String { formatted(.iso8601.year().month().day().timeZone(separator: .omitted).dateSeparator(.dash)).prefix(10).description }
    static func from(dayKey: String) -> Date? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

func durationText(_ seconds: Double) -> String {
    Duration.seconds(max(seconds, 0).rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
}

func decimalText(_ value: Double, _ digits: Int) -> String { value.formatted(FloatingPointFormatStyle<Double>.number.precision(.fractionLength(digits))) }

func percentText(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }

func sizeText(megabytes: Double) -> String {
    ByteCountFormatStyle(style: .file).format(Int64(max(megabytes, 0) * 1_000_000))
}
