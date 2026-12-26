import SwiftUI

/// What a field needs to know about its surroundings.
struct FormContext {
    var section: String
    var camera: String?
    var layout: SettingsLayout
    var labels: [String] = []
    var audioLabels: [String] = []
    var zones: [(id: String, title: String)] = []
    /// Global values, to show where a camera differs.
    var inherited: JSONValue?
}

/// The fields of one object, with short nested objects inline and longer ones on their own page.
struct SchemaFields: View {
    let fields: [SchemaNode]
    @Binding var value: JSONValue
    let path: [String]
    let context: FormContext

    private var visible: [SchemaNode] { context.layout.sorted(fields, path: path) }
    private func isSimple(_ node: SchemaNode) -> Bool {
        if isColor(node) { return true }
        switch node.kind {
        case .object, .map, .variant, .raw: return false
        case .list(let item): if case .object = item.kind { return false } else { return true }
        default: return true
        }
    }
    private func isInline(_ node: SchemaNode) -> Bool {
        guard case .object(let children) = node.kind, !isColor(node) else { return false }
        let shown = context.layout.sorted(children, path: path + [node.key])
        return !shown.isEmpty && shown.count <= 3 && shown.allSatisfy(isSimple)
    }
    private func isColor(_ node: SchemaNode) -> Bool { Set(node.fields.map(\.key)) == ["red", "green", "blue"] }
    private func binding(_ key: String) -> Binding<JSONValue> { Binding { value[key] } set: { value[key] = $0 } }

    var body: some View {
        let main = visible.filter { !context.layout.isAdvanced(path + [$0.key]) }
        let advanced = visible.filter { context.layout.isAdvanced(path + [$0.key]) }
        let simple = main.filter(isSimple)
        if !simple.isEmpty { Section { ForEach(simple) { row($0) } } }
        ForEach(main.filter { !isSimple($0) && isInline($0) }) { node in
            Section(node.title) { inline(node) }
        }
        let pages = main.filter { !isSimple($0) && !isInline($0) }
        if !pages.isEmpty { Section { ForEach(pages) { page($0) } } }
        if !advanced.isEmpty {
            Section {
                DisclosureGroup("Advanced") {
                    ForEach(advanced) { node in if isSimple(node) { row(node) } else { page(node) } }
                }
            }
        }
    }

    private func inline(_ node: SchemaNode) -> some View {
        ForEach(context.layout.sorted(node.fields, path: path + [node.key])) { child in
            SchemaRow(node: child, value: Binding { value[node.key][child.key] } set: { value[node.key][child.key] = $0 }, path: path + [node.key, child.key], context: context)
        }
    }

    @ViewBuilder private func row(_ node: SchemaNode) -> some View {
        if isColor(node) {
            let color = value[node.key]
            ColorPicker(selection: Binding {
                Color(red: (color["red"].double ?? 255) / 255, green: (color["green"].double ?? 255) / 255, blue: (color["blue"].double ?? 255) / 255)
            } set: { new in
                let parts = new.resolve(in: EnvironmentValues())
                value[node.key] = ["red": .number(Double(parts.red * 255).rounded()), "green": .number(Double(parts.green * 255).rounded()), "blue": .number(Double(parts.blue * 255).rounded())]
            }, supportsOpacity: false) { FieldLabel(node: node) }
        } else { SchemaRow(node: node, value: binding(node.key), path: path + [node.key], context: context) }
    }

    private func page(_ node: SchemaNode) -> some View {
        NavigationLink { SchemaPage(node: node, value: binding(node.key), path: path + [node.key], context: context) } label: { FieldLabel(node: node) }
    }
}

struct FieldLabel: View {
    let node: SchemaNode
    var isOverridden = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(node.title)
                if isOverridden { Circle().fill(Color.amber).frame(width: 7, height: 7).accessibilityLabel("Different from the global setting") }
            }
            if !node.detail.isEmpty { Text(node.detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// A page for a nested object, map, list or raw value.
struct SchemaPage: View {
    let node: SchemaNode
    @Binding var value: JSONValue
    let path: [String]
    let context: FormContext

    var body: some View {
        Form { SchemaPageContent(node: node, value: $value, path: path, context: context) }
            .navigationTitle(node.title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct SchemaPageContent: View {
    let node: SchemaNode
    @Binding var value: JSONValue
    let path: [String]
    let context: FormContext

    var body: some View {
        switch node.kind {
        case .object(let fields): SchemaFields(fields: fields, value: $value, path: path, context: context)
        case .map(let item): MapEditor(item: item, value: $value, path: path, context: context)
        case .list(let item): ListEditor(item: item, value: $value, path: path, context: context)
        case .variant(let key, let options): VariantEditor(key: key, options: options, value: $value, path: path, context: context)
        default: RawEditor(value: $value)
        }
    }
}

struct SchemaRow: View {
    let node: SchemaNode
    @Binding var value: JSONValue
    let path: [String]
    let context: FormContext

    private var inherited: JSONValue? { context.inherited.map { $0[path: path] } }
    private var isOverridden: Bool { inherited.map { !$0.isNull && $0 != value && !($0.array?.isEmpty == true && value.isNull) } ?? false }
    private var label: FieldLabel { FieldLabel(node: node, isOverridden: isOverridden) }

    var body: some View {
        content
            .accessibilityIdentifier(path.joined(separator: "."))
            .contextMenu {
                if isOverridden, let inherited { Button("Use Global Value", systemImage: "arrow.uturn.backward") { value = inherited } }
                if !node.fallback.isNull, node.fallback != value { Button("Use Default", systemImage: "arrow.counterclockwise") { value = node.fallback } }
            }
    }

    @ViewBuilder private var content: some View {
        switch node.kind {
        case .bool:
            Toggle(isOn: Binding { value.bool ?? node.fallback.bool ?? false } set: { value = .bool($0) }) { label }
        case .integer(let range): NumberField(label: label, value: $value, range: range, isWhole: true, placeholder: node.fallback.string ?? (node.isOptional ? String(localized: "Automatic") : "0"))
        case .number(let range): NumberField(label: label, value: $value, range: range, isWhole: false, placeholder: node.fallback.string ?? (node.isOptional ? String(localized: "Automatic") : "0"))
        case .choice(let options):
            Picker(selection: Binding { value.string ?? node.fallback.string ?? (node.isOptional ? "" : options.first ?? "") } set: { value = $0.isEmpty ? .null : .string($0) }) {
                if node.isOptional { Text("Default").tag("") }
                ForEach(options, id: \.self) { Text($0.labelName).tag($0) }
            } label: { label }
        case .suggestion(let options):
            VStack(alignment: .leading, spacing: 8) {
                label
                HStack {
                    TextField(node.fallback.string ?? "", text: text).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Menu("Suggestions", systemImage: "chevron.up.chevron.down") { ForEach(options, id: \.self) { option in Button(option) { value = .string(option) } } }.labelStyle(.iconOnly)
                }
            }
        case .list(let item): list(item)
        case .arguments:
            if path.last?.hasSuffix("zones") == true { zonePicker } else {
                VStack(alignment: .leading, spacing: 8) {
                    label
                    TextField("Default", text: Binding { value.array.map { _ in value.strings.joined(separator: " ") } ?? value.string ?? "" } set: { value = .string($0) }, axis: .vertical)
                        .font(.callout.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                label
                if node.isSecret { SecretField(text: text) } else {
                    TextField(node.fallback.string ?? String(localized: "Not set"), text: text, axis: node.key.contains("prompt") ? .vertical : .horizontal).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            }
        }
    }

    private var text: Binding<String> { Binding { value.string ?? "" } set: { value = $0.isEmpty && node.isOptional ? .null : .string($0) } }

    @ViewBuilder private func list(_ item: SchemaNode) -> some View {
        if case .choice(let options) = item.kind {
            OptionList(label: label, title: node.title, options: options, value: $value)
        } else if path.last?.hasSuffix("zones") == true { zonePicker } else if let options = labelOptions {
            OptionList(label: label, title: node.title, options: options, value: $value, symbol: LabelSymbol.name, allowsOther: true)
        } else {
            OptionList(label: label, title: node.title, options: [], value: $value, allowsOther: true, isNumeric: { if case .number = item.kind { true } else { false } }())
        }
    }

    private var zonePicker: some View {
        OptionList(label: label, title: node.title, options: context.zones.map(\.id), value: $value, name: { id in context.zones.first { $0.id == id }?.title ?? id.plainName })
    }

    private var labelOptions: [String]? {
        if context.section == "audio", path.last == "listen" { return context.audioLabels }
        if ["track", "labels", "objects"].contains(path.last) { return Array(Set(context.labels + (context.section == "review" ? context.audioLabels.filter { value.strings.contains($0) } : []))).sorted() }
        return nil
    }
}

private struct SecretField: View {
    @Binding var text: String
    @State private var isShown = false
    var body: some View {
        HStack {
            if isShown { TextField("Not set", text: $text).autocorrectionDisabled().textInputAutocapitalization(.never) } else { SecureField("Not set", text: $text) }
            Button(isShown ? "Hide" : "Show", systemImage: isShown ? "eye.slash" : "eye") { isShown.toggle() }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }
    }
}

struct NumberField: View {
    let label: FieldLabel
    @Binding var value: JSONValue
    let range: ClosedRange<Double>?
    let isWhole: Bool
    let placeholder: String
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var isUnit: Bool { range == 0...1 && !isWhole }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                label
                Spacer()
                TextField(placeholder, text: $text)
                    .keyboardType(isWhole ? .numbersAndPunctuation : .decimalPad)
                    .multilineTextAlignment(.trailing).monospacedDigit().frame(minWidth: 60, maxWidth: 110).focused($isFocused)
            }
            if isUnit { Slider(value: Binding { value.double ?? 0 } set: { value = .number(($0 * 100).rounded() / 100) }, in: 0...1) { Text(label.node.title) } }
        }
        .onAppear { text = value.string ?? "" }
        .onChange(of: value) { _, new in if !isFocused { text = new.string ?? "" } }
        .onChange(of: text) { _, new in
            guard isFocused else { return }
            let clean = new.replacingOccurrences(of: ",", with: ".")
            if clean.isEmpty { value = .null } else if let number = Double(clean) { value = .number(isWhole ? number.rounded() : number) }
        }
        .onChange(of: isFocused) { _, on in
            guard !on else { return }
            if let range, let number = value.double { value = .number(min(max(number, range.lowerBound), range.upperBound)) }
            text = value.string ?? ""
        }
    }
}

/// A list of strings, edited on its own page.
private struct OptionList: View {
    let label: FieldLabel
    let title: String
    let options: [String]
    @Binding var value: JSONValue
    var name: (String) -> String = { $0.labelName }
    var symbol: ((String) -> String)?
    var allowsOther = false
    var isNumeric = false

    var body: some View {
        NavigationLink {
            OptionListPage(title: title, options: options, value: $value, name: name, symbol: symbol, allowsOther: allowsOther, isNumeric: isNumeric)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                label
                Text(value.strings.isEmpty ? String(localized: "None") : value.strings.map(options.isEmpty ? { $0 } : name).joined(separator: ", ")).font(.subheadline).foregroundStyle(Color.starboard).lineLimit(3)
            }
        }
    }
}

private struct OptionListPage: View {
    let title: String
    let options: [String]
    @Binding var value: JSONValue
    let name: (String) -> String
    let symbol: ((String) -> String)?
    let allowsOther: Bool
    let isNumeric: Bool
    @State private var draft = ""
    @State private var query = ""

    private var chosen: Set<String> { Set(value.strings) }
    private var all: [String] { options + value.strings.filter { !options.contains($0) } }

    var body: some View {
        List {
            if allowsOther {
                HStack {
                    TextField(options.isEmpty ? "Add a value" : "Add another", text: $draft).autocorrectionDisabled().textInputAutocapitalization(.never).onSubmit(add)
                    Button("Add", action: add).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            ForEach(all.filter { query.isEmpty || name($0).localizedCaseInsensitiveContains(query) }, id: \.self) { option in
                Button { toggle(option) } label: {
                    HStack {
                        if let symbol { Label(name(option), systemImage: symbol(option)) } else { Text(options.isEmpty ? option : name(option)) }
                        Spacer()
                        if chosen.contains(option) { Image(systemName: "checkmark").foregroundStyle(Color.starboard).fontWeight(.semibold) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen.contains(option) ? .isSelected : [])
            }
        }
        .modifier(SearchIfLong(count: options.count, query: $query))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func toggle(_ option: String) {
        var items = value.strings
        if let index = items.firstIndex(of: option) { items.remove(at: index) } else { items.append(option) }
        store(items)
    }

    private func add() {
        let text = draft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !chosen.contains(text) else { return }
        store(value.strings + [text])
        draft = ""
    }

    private func store(_ items: [String]) { value = .array(items.map { isNumeric ? .number(Double($0) ?? 0) : .string($0) }) }
}

private struct SearchIfLong: ViewModifier {
    let count: Int
    @Binding var query: String
    func body(content: Content) -> some View { if count > 15 { content.searchable(text: $query) } else { content } }
}

/// Named entries, such as one filter per object or one AI provider per name.
private struct MapEditor: View {
    let item: SchemaNode
    @Binding var value: JSONValue
    let path: [String]
    let context: FormContext
    @State private var isAdding = false
    @State private var newKey = ""

    private var isObjectMap: Bool { ["filters", "objects", "object_prompts"].contains(path.last) && context.section != "audio" }
    private var suggestions: [String] {
        let known = context.section == "audio" ? context.audioLabels : isObjectMap ? context.labels : []
        return known.filter { value[$0].isNull }
    }
    private var isSimple: Bool {
        switch item.kind {
        case .object, .variant, .map, .raw: false
        default: true
        }
    }

    var body: some View {
        Section {
            ForEach(value.keys, id: \.self) { key in
                let entry = SchemaNode(key: key, title: isObjectMap ? key.labelName : key, detail: "", kind: item.kind, isOptional: item.isOptional, fallback: item.fallback)
                Group {
                    if isSimple { SchemaRow(node: entry, value: Binding { value[key] } set: { value[key] = $0 }, path: path + [key], context: context) } else {
                        NavigationLink { SchemaPage(node: entry, value: Binding { value[key] } set: { value[key] = $0 }, path: path + [key], context: context) } label: { Label(entry.title, systemImage: isObjectMap ? LabelSymbol.name(for: key) : "square.stack.3d.up") }
                    }
                }
                .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { value.remove(path: [key]) } }
            }
            if suggestions.isEmpty { Button("Add", systemImage: "plus") { newKey = ""; isAdding = true } } else {
                RowMenu("Add", systemImage: "plus") {
                    ForEach(suggestions.prefix(60), id: \.self) { key in Button(key.labelName) { add(key) } }
                    Button("Other") { newKey = ""; isAdding = true }
                }
            }
        } footer: { if value.keys.isEmpty { Text("Nothing here yet.") } else { Text("Swipe an entry to remove it.") } }
        .alert("Add entry", isPresented: $isAdding) {
            TextField("Name", text: $newKey).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Add") { add(newKey.trimmingCharacters(in: .whitespaces)) }
        }
    }

    private func add(_ key: String) {
        guard !key.isEmpty, value[key].isNull else { return }
        switch item.kind {
        case .object: value[key] = item.fallback.object != nil ? item.fallback : [:]
        case .variant(let kind, let options): value[key] = [kind: .string(options.keys.sorted().first ?? "")]
        case .list: value[key] = []
        case .bool: value[key] = true
        case .integer, .number: value[key] = item.fallback.isNull ? 0 : item.fallback
        case .choice(let options): value[key] = .string(options.first ?? "")
        default: value[key] = ""
        }
    }
}

private struct ListEditor: View {
    let item: SchemaNode
    @Binding var value: JSONValue
    let path: [String]
    let context: FormContext

    private var items: [JSONValue] { value.array ?? [] }

    var body: some View {
        Section {
            ForEach(items.indices, id: \.self) { index in
                NavigationLink {
                    SchemaPage(node: SchemaNode(key: "\(index)", title: "\(path.last?.labelName ?? String(localized: "Entry")) \(index + 1)", detail: "", kind: item.kind), value: Binding { items.indices.contains(index) ? items[index] : .null } set: { new in
                        var copy = items
                        if copy.indices.contains(index) { copy[index] = new }
                        value = .array(copy)
                    }, path: path + ["item"], context: context)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(items[index]["roles"].strings.isEmpty ? String(localized: "Entry \(index + 1)") : items[index]["roles"].strings.map(\.labelName).joined(separator: ", "))
                        Text(items[index]["path"].string ?? items[index]["pattern"].string ?? "").font(.footnote.monospaced()).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            .onDelete { offsets in
                var copy = items
                copy.remove(atOffsets: offsets)
                value = .array(copy)
            }
            Button("Add", systemImage: "plus") { value = .array(items + [[:]]) }
        }
    }
}

private struct VariantEditor: View {
    let key: String
    let options: [String: [SchemaNode]]
    @Binding var value: JSONValue
    let path: [String]
    let context: FormContext
    var body: some View {
        let current = value[key].string ?? ""
        Section { Picker(key.labelName, selection: Binding { current } set: { value = [key: .string($0)] }) { ForEach(options.keys.sorted(), id: \.self) { Text($0).tag($0) } } }
        SchemaFields(fields: options[current] ?? [], value: $value, path: path, context: context)
    }
}

/// Fallback for shapes the form can't draw.
private struct RawEditor: View {
    @Binding var value: JSONValue
    @State private var text = ""
    @State private var isValid = true

    var body: some View {
        Section {
            TextField("{}", text: $text, axis: .vertical).font(.callout.monospaced()).lineLimit(6...30).autocorrectionDisabled().textInputAutocapitalization(.never)
        } footer: { Text(isValid ? "Enter the value as JSON." : "This isn't valid JSON yet, so it won't be saved.").foregroundStyle(isValid ? .secondary : Color.port) }
        .onAppear {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            text = value.isNull ? "" : (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        .onChange(of: text) { _, new in
            if new.isEmpty { value = .null; isValid = true } else if let parsed = JSONValue.parse(new.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")) { value = parsed; isValid = true } else { isValid = false }
        }
    }
}
