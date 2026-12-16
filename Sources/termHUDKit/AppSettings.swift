import Foundation

/// Which screen edge the terminal panel drops in from when shown without an explicit dock
/// transition from MacHUD.
public enum DropEdge: String, Codable, CaseIterable, Sendable {
    case top, bottom, left, right
}

/// termHUD's settings: the values behind Resources/settings.json, persisted as JSON in
/// `<home>/preferences.json`. Values arrive over the socket as strings (`settings set k=v`),
/// so `applying(_:)` parses and validates them all before changing anything.
public struct AppSettings: Codable, Equatable, Sendable {
    /// Absolute path to the shell executable, or empty to use the user's login shell.
    public var shell: String
    /// Font family or PostScript name, or empty for the system monospaced font.
    public var fontName: String
    /// Terminal font size in points (`fontSizeRange`).
    public var fontSize: Double
    /// Terminal background opacity over HUD glass (`opacityRange`).
    public var opacity: Double
    /// Screen edge used when sliding in from a hotkey or menu toggle without a dock edge.
    public var dropEdge: DropEdge
    /// Keep the login shell alive while the panel is hidden; false terminates it on hide.
    public var keepSessionOnHide: Bool

    public static let defaultFontSize: Double = 13
    public static let fontSizeRange: ClosedRange<Double> = 9...32
    public static let defaultOpacity: Double = 0.9
    public static let opacityRange: ClosedRange<Double> = 0.3...1.0

    /// The keys `settings get` reports and `settings set` accepts (Resources/settings.json).
    public static let keys: Set<String> = [
        "shell", "fontName", "fontSize", "opacity", "dropEdge", "keepSessionOnHide",
    ]

    public init(
        shell: String = "",
        fontName: String = "",
        fontSize: Double = AppSettings.defaultFontSize,
        opacity: Double = AppSettings.defaultOpacity,
        dropEdge: DropEdge = .top,
        keepSessionOnHide: Bool = true
    ) {
        self.shell = shell
        self.fontName = fontName
        self.fontSize = fontSize
        self.opacity = opacity
        self.dropEdge = dropEdge
        self.keepSessionOnHide = keepSessionOnHide
    }

    /// Saved values are merged over the defaults key by key: a key missing from
    /// `preferences.json` (written before the setting existed) or one that does not decode
    /// keeps its default, and every other saved value is kept.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        let rawShell = Self.value(c, .shell, default: d.shell)
        shell = Self.isValidShellSetting(rawShell) ? rawShell : d.shell
        let rawFont = Self.value(c, .fontName, default: d.fontName)
        fontName = Self.isValidFontName(rawFont) ? rawFont : d.fontName
        let rawFontSize = Self.value(c, .fontSize, default: d.fontSize)
        fontSize = (rawFontSize.isFinite && Self.fontSizeRange.contains(rawFontSize)) ? rawFontSize : d.fontSize
        let rawOpacity = Self.value(c, .opacity, default: d.opacity)
        opacity = (rawOpacity.isFinite && Self.opacityRange.contains(rawOpacity)) ? rawOpacity : d.opacity
        dropEdge = Self.value(c, .dropEdge, default: d.dropEdge)
        keepSessionOnHide = Self.value(c, .keepSessionOnHide, default: d.keepSessionOnHide)
    }

    private static func value<T: Decodable, K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K, default fallback: T) -> T {
        ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }

    public enum SettingsError: Error, Equatable, CustomStringConvertible {
        case unknownKey(String)
        case invalid(key: String, value: String, reason: String? = nil)

        public var description: String {
            switch self {
            case .unknownKey(let key):
                return "unknown setting \(key)"
            case .invalid(let key, let value, let reason):
                if let reason { return "\(key) \(reason)" }
                return "invalid value \(value) for \(key)"
            }
        }
    }

    /// The settings with `values` applied; validates all entries before applying any.
    public func applying(_ values: [String: String]) throws -> AppSettings {
        var next = self
        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            switch key {
            case "shell":
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard Self.isValidShellSetting(trimmed) else {
                    throw SettingsError.invalid(key: key, value: value, reason: "must be empty or an absolute path")
                }
                next.shell = trimmed
            case "fontName":
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard Self.isValidFontName(trimmed) else {
                    throw SettingsError.invalid(key: key, value: value, reason: "must be a single line")
                }
                next.fontName = trimmed
            case "fontSize":
                guard let size = Double(value), size.isFinite, Self.fontSizeRange.contains(size) else {
                    throw SettingsError.invalid(
                        key: key,
                        value: value,
                        reason: "must be a number between \(Int(Self.fontSizeRange.lowerBound)) and \(Int(Self.fontSizeRange.upperBound))"
                    )
                }
                next.fontSize = size
            case "opacity":
                guard let alpha = Double(value), alpha.isFinite, Self.opacityRange.contains(alpha) else {
                    throw SettingsError.invalid(
                        key: key,
                        value: value,
                        reason: "must be a number between \(Self.opacityRange.lowerBound) and \(Self.opacityRange.upperBound)"
                    )
                }
                next.opacity = alpha
            case "dropEdge":
                guard let edge = DropEdge(rawValue: value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
                    throw SettingsError.invalid(key: key, value: value, reason: "must be top, bottom, left or right")
                }
                next.dropEdge = edge
            case "keepSessionOnHide":
                guard let flag = Self.bool(value) else {
                    throw SettingsError.invalid(key: key, value: value)
                }
                next.keepSessionOnHide = flag
            default:
                throw SettingsError.unknownKey(key)
            }
        }
        return next
    }

    /// `settings get`'s payload (typed JSON matching Resources/settings.json).
    public var json: [String: Any] {
        [
            "shell": shell,
            "fontName": fontName,
            "fontSize": fontSize,
            "opacity": opacity,
            "dropEdge": dropEdge.rawValue,
            "keepSessionOnHide": keepSessionOnHide,
        ]
    }

    static func isValidShellSetting(_ value: String) -> Bool {
        if value.isEmpty { return true }
        guard value.hasPrefix("/") else { return false }
        return !value.unicodeScalars.contains { scalar in
            scalar == "\0" || CharacterSet.newlines.contains(scalar)
        }
    }

    static func isValidFontName(_ value: String) -> Bool {
        !value.unicodeScalars.contains { scalar in
            scalar == "\0" || CharacterSet.newlines.contains(scalar)
        }
    }

    static func bool(_ value: String) -> Bool? {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default: return nil
        }
    }

    // MARK: Persistence

    /// Reads the settings at `url`, saved values over the defaults (see `init(from:)`); defaults
    /// when the file is missing or not a JSON object.
    public static func load(from url: URL) -> AppSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return settings
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
