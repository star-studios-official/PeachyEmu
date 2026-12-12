import Foundation

/// The keys a user extracts from their own console (Lockpick_RCM `prod.keys`
/// and `title.keys`). PeachyEmu never ships keys and never downloads them.
///
/// This type holds and looks up keys. Decrypting an NCA with them is not part of
/// this build; see `NCAReader` in the roadmap.
public struct GameKeys: Codable, Sendable, Hashable {
    /// `prod.keys` entries, lowercased key name to lowercase hex value.
    public private(set) var production: [String: String]
    /// `title.keys` entries: 32 hex rights ID to 32 hex title key.
    public private(set) var titles: [String: String]

    public static let empty = GameKeys(production: [:], titles: [:])

    public init(production: [String: String], titles: [String: String]) {
        self.production = production
        self.titles = titles
    }

    /// Reads a `key = value` (or `id: value`) file. Comment lines and blank
    /// lines are skipped, so a whole Lockpick output can be pasted in.
    public static func parse(_ text: String, into keys: inout GameKeys) {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix(";") else { continue }

            let (name, value): (String, String)
            if let equals = line.firstIndex(of: "=") {
                name = String(line[line.startIndex..<equals])
                value = String(line[line.index(after: equals)...])
            } else if let colon = line.firstIndex(of: ":") {
                name = String(line[line.startIndex..<colon])
                value = String(line[line.index(after: colon)...])
            } else {
                continue
            }

            let key = name.trimmingCharacters(in: .whitespaces).lowercased()
            let hex = value.trimmingCharacters(in: .whitespaces).lowercased()
            guard !hex.isEmpty, key != "key_area_key_application_0" || hex.count == 32 else { continue }

            if key.count == 32, hex.count == 32 {
                keys.titles[key] = hex
            } else {
                keys.production[key] = hex
            }
        }
    }

    /// Reads both files from a folder, each optional.
    public static func load(from folder: URL) throws -> GameKeys {
        var keys = GameKeys.empty
        for name in ["prod.keys", "title.keys"] {
            let url = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            parse(try String(contentsOf: url, encoding: .utf8), into: &keys)
        }
        return keys
    }

    public var isEmpty: Bool { production.isEmpty && titles.isEmpty }

    public var summary: String {
        "\(production.count) prod keys, \(titles.count) title keys"
    }

    /// The `header_key` used to read an XCI header, when the user has it.
    public var headerKey: String? { production["header_key"] }

    /// A ticket's title key, by the 32 hex digits of its rights ID.
    public func titleKey(rightsID: String) -> String? {
        titles[rightsID.lowercased()]
    }
}
