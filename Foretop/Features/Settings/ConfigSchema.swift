import Foundation

/// One field of Frigate's JSON schema, reduced to what a form needs.
nonisolated indirect enum SchemaKind: Hashable, Sendable {
    case bool
    case integer(ClosedRange<Double>?)
    case number(ClosedRange<Double>?)
    case text
    case choice([String])
    /// Text with known values, for example a model name.
    case suggestion([String])
    /// Command arguments, stored as text or as a list.
    case arguments
    case list(SchemaNode)
    case map(SchemaNode)
    case object([SchemaNode])
    /// Several shapes told apart by one key, for example detectors by `type`.
    case variant(key: String, options: [String: [SchemaNode]])
    case raw
}

nonisolated struct SchemaNode: Hashable, Sendable, Identifiable {
    var key: String
    var title: String
    var detail: String
    var kind: SchemaKind
    var isOptional = false
    var fallback: JSONValue = .null
    var id: String { key }

    var isSecret: Bool {
        let name = key.lowercased()
        return name.contains("password") || name.contains("api_key") || name.contains("secret") || name.hasSuffix("token")
    }

    var fields: [SchemaNode] { if case .object(let fields) = kind { fields } else { [] } }
    subscript(_ key: String) -> SchemaNode? { fields.first { $0.key == key } }
}

nonisolated struct ConfigSchema: Sendable {
    private let root: JSONValue
    private let definitions: JSONValue

    init(_ value: JSONValue) {
        root = value
        definitions = value["$defs"]
    }

    func section(_ name: String) -> SchemaNode? { node(name, root["properties"][name]) }

    func cameraSection(_ name: String) -> SchemaNode? { node(name, definitions["CameraConfig"]["properties"][name]) }

    private func resolve(_ value: JSONValue) -> JSONValue {
        guard let link = value["$ref"].string else { return value }
        return definitions[String(link.split(separator: "/").last ?? "")]
    }

    func node(_ key: String, _ value: JSONValue, depth: Int = 0) -> SchemaNode? {
        guard value.object != nil else { return nil }
        let target = resolve(value)
        let title = value["title"].string ?? target["title"].string ?? key.labelName
        var result = SchemaNode(key: key, title: title.settingText, detail: (value["description"].string ?? target["description"].string ?? "").settingText, kind: .raw, fallback: value["default"])
        guard depth < 8 else { return result }
        if let options = value["anyOf"].array {
            let kinds = options.filter { $0["type"].string != "null" }
            result.isOptional = kinds.count < options.count
            if kinds.count == 1 { result.kind = kind(kinds[0], depth) } else {
                let parsed = kinds.map { kind($0, depth) }
                if parsed.contains(where: { if case .list = $0 { true } else { false } }), parsed.contains(.text) { result.kind = .arguments }
                else if let choice = parsed.firstNonNil({ if case .choice(let values) = $0 { values } else { nil } }) { result.kind = .suggestion(choice) }
                else if parsed.contains(.text) { result.kind = .text }
                else if parsed.contains(where: { if case .number = $0 { true } else { false } }) { result.kind = .number(nil) }
            }
        } else { result.kind = kind(value, depth) }
        return result
    }

    private func kind(_ value: JSONValue, _ depth: Int) -> SchemaKind {
        let target = resolve(value)
        if let options = target["oneOf"].array, let key = target["discriminator"]["propertyName"].string {
            var found: [String: [SchemaNode]] = [:]
            let mapping = target["discriminator"]["mapping"].object ?? [:]
            for option in options {
                let link = option["$ref"].string ?? ""
                guard let name = mapping.first(where: { $0.value.string == link })?.key else { continue }
                found[name] = fields(resolve(option), depth).filter { $0.key != key }
            }
            return .variant(key: key, options: found)
        }
        if let values = target["enum"].array { return .choice(values.compactMap(\.string)) }
        if let only = target["const"].string { return .choice([only]) }
        switch target["type"].string {
        case "boolean": return .bool
        case "integer": return .integer(range(target))
        case "number": return .number(range(target))
        case "string": return .text
        case "array": return .list(node("item", target["items"], depth: depth + 1) ?? SchemaNode(key: "item", title: String(localized: "Item"), detail: "", kind: .text))
        case "object":
            if target["properties"].object != nil { return .object(fields(target, depth)) }
            guard let item = node("value", target["additionalProperties"], depth: depth + 1), !(target["additionalProperties"].object ?? [:]).isEmpty else { return .raw }
            return .map(item)
        default: return .raw
        }
    }

    private func fields(_ target: JSONValue, _ depth: Int) -> [SchemaNode] {
        (target["properties"].object ?? [:]).compactMap { node($0.key, $0.value, depth: depth + 1) }.sorted { $0.title < $1.title }
    }

    private func range(_ value: JSONValue) -> ClosedRange<Double>? {
        guard let low = value["minimum"].double ?? value["exclusiveMinimum"].double, let high = value["maximum"].double ?? value["exclusiveMaximum"].double, low < high else { return nil }
        return low...high
    }
}

extension Sequence {
    nonisolated func firstNonNil<T>(_ transform: (Element) -> T?) -> T? {
        for element in self { if let value = transform(element) { return value } }
        return nil
    }
}

/// Which fields to show, in what order, taken from Frigate's own settings page.
nonisolated struct SettingsLayout: Sendable {
    enum Scope: String, Sendable { case global, camera }
    var order: [String] = []
    var hidden: [String] = []
    var advanced: [String] = []
    var needsRestart: [String] = []
    var documentation: String?

    static let catalog: JSONValue = Bundle.main.url(forResource: "SettingsCatalog", withExtension: "json").flatMap { try? JSONValue.parse(Data(contentsOf: $0)) } ?? .null

    init(section: String, scope: Scope, catalog: JSONValue = SettingsLayout.catalog) {
        let base = catalog[section]["base"], own = catalog[section][scope.rawValue]
        func list(_ key: String) -> [String] { own[key].array != nil ? own[key].strings : base[key].strings }
        order = list("fieldOrder")
        hidden = list("hiddenFields")
        advanced = list("advancedFields")
        needsRestart = list("restartRequired")
        documentation = base["docs"].string
    }

    static func matches(_ patterns: [String], _ path: [String]) -> Bool {
        patterns.contains { pattern in
            let parts = pattern.split(separator: ".").map(String.init)
            return parts.count == path.count && zip(parts, path).allSatisfy { $0 == "*" || $0 == $1 }
        }
    }

    func isHidden(_ path: [String]) -> Bool { path.last == "enabled_in_config" || path.last == "raw_mask" || Self.matches(hidden, path) }
    func isAdvanced(_ path: [String]) -> Bool { Self.matches(advanced, path) }

    /// Whether any changed key sits at or below a restart-only path.
    func restarts(for change: JSONValue, path: [String] = []) -> Bool {
        if !path.isEmpty, Self.matches(needsRestart, path) { return true }
        return (change.object ?? [:]).contains { restarts(for: $0.value, path: path + [$0.key]) }
    }

    func sorted(_ fields: [SchemaNode], path: [String]) -> [SchemaNode] {
        func rank(_ node: SchemaNode) -> Int { order.firstIndex(of: (path + [node.key]).joined(separator: ".")) ?? (node.key == "enabled" ? -1 : 1000) }
        return fields.filter { !isHidden(path + [$0.key]) }.sorted { (rank($0), $0.title) < (rank($1), $1.title) }
    }
}

extension JSONValue {
    /// What has to be sent to turn `old` into `self`. Removed keys become "", which Frigate reads as "delete".
    nonisolated func changes(from old: JSONValue) -> JSONValue? {
        if self == old { return nil }
        guard let new = object, let before = old.object else { return isNull ? "" : self }
        var result: [String: JSONValue] = [:]
        for (key, value) in new {
            if let previous = before[key] { if let change = value.changes(from: previous) { result[key] = change } } else if !value.isNull { result[key] = value }
        }
        for key in before.keys where new[key] == nil { result[key] = "" }
        return result.isEmpty ? nil : .object(result)
    }

    nonisolated func merging(_ other: JSONValue) -> JSONValue {
        guard case .object(var mine) = self, case .object(let theirs) = other else { return other.isNull ? self : other }
        for (key, value) in theirs { mine[key] = (mine[key] ?? .null).merging(value) }
        return .object(mine)
    }

    nonisolated static func nested(_ path: [String], _ value: JSONValue) -> JSONValue { path.reversed().reduce(value) { .object([$1: $0]) } }
}
