// SPDX-License-Identifier: GPL-2.0-only
// Every game's own settings in one file, in the format Android's GameSettingsTransfer.kt reads and writes.
// Android's own-screen settings, controls and touch layouts have no counterpart here and are left out. Foundation only.

import Foundation

enum GameSettingsTransfer {
    static let format = "armsx3-game-settings"
    static let formatVersion = 1
    static let sizeCap = 32 << 20
    static let stretchRange = 10...300
    // How many names the question lists before it only counts the rest.
    private static let listMax = 6

    struct Patch: Hashable {
        var hash: String
        var name: String
        var on: Bool

        func isSame(_ other: Patch) -> Bool { hash == other.hash && name == other.name }
    }

    // A nil part is one the file says nothing about, and that part of the game stays as it is.
    struct GameSet: Equatable {
        var title: String?
        var core: [String: String]?
        var patches: [Patch]?
        var stretch: Int?

        var isEmpty: Bool { core == nil && patches == nil && stretch == nil }
        // Nothing of its own, so an export leaves the game out.
        var isPlain: Bool { (core ?? [:]).isEmpty && (patches ?? []).isEmpty && (stretch ?? 100) == 100 }
    }

    struct Contents {
        var games: [String: GameSet]
        var global: [String: String]?
        // The file also holds parts only the Android app has.
        var hasAndroidParts = false
    }

    struct Plan {
        struct Game: Equatable {
            var serial: String
            var title: String
            var set: GameSet
        }

        var games: [Game]
        var global: [String: String]?
        var leftOut: [String]
        var missingPatches: [String]
        var hasAndroidParts: Bool
    }

    // MARK: - Export

    // A forced value is this app's choice and a random default this install's identity, so neither travels.
    private static func travels(_ leaf: SettingLeaf) -> Bool { leaf.forced == nil && !leaf.randomDefault }

    static func gameCore(_ dump: SettingsDump) -> [String: String] {
        pairs(dump.leaves.filter(travels)) { $0.game }
    }

    static func globalCore(_ dump: SettingsDump) -> [String: String] {
        pairs(dump.leaves.filter(travels)) { $0.global == $0.defaultValue ? nil : $0.global }
    }

    private static func pairs(_ leaves: [SettingLeaf], _ value: (SettingLeaf) -> String?) -> [String: String] {
        Dictionary(leaves.compactMap { leaf in value(leaf).map { (leaf.id, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    // `app` holds the patches the app turns on itself. They are named only once the player changed something.
    static func patchChoices(listed: [Patch], app: [Patch]) -> [Patch] {
        let own = { (patch: Patch) in app.contains { $0.isSame(patch) } }
        return listed.allSatisfy { $0.on == own($0) } ? [] : listed.filter { $0.on || own($0) }
    }

    static func write(version: String, games: [String: GameSet], global: [String: String]) throws -> Data {
        let sets = games.mapValues { set -> [String: Any] in
            var out: [String: Any] = [:]
            out["title"] = set.title
            out["core"] = set.core
            out["patches"] = set.patches?.map { ["hash": $0.hash, "name": $0.name, "on": $0.on] as [String: Any] }
            out["verticalStretch"] = set.stretch
            return out
        }
        let root: [String: Any] = ["format": format, "formatVersion": formatVersion, "version": version, "games": sets,
                                   "global": ["core": global]]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    // MARK: - Import

    static func read(_ data: Data) -> Contents? {
        guard data.count <= sizeCap, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              root["format"] as? String == format else { return nil }
        var contents = Contents(games: [:], global: nil)
        for (key, value) in root["games"] as? [String: Any] ?? [:] {
            guard let serial = serial(key), let object = value as? [String: Any] else { continue }
            let settings = object["settings"] as? [String: Any] ?? [:]
            contents.games[serial] = GameSet(
                title: object["title"] as? String, core: strings(object["core"]), patches: patches(object["patches"]),
                stretch: ((object["verticalStretch"] ?? settings["stretchY"]) as? Int).map {
                    min(max($0, stretchRange.lowerBound), stretchRange.upperBound)
                })
            if hasAndroidParts(object, settings) { contents.hasAndroidParts = true }
        }
        if let object = root["global"] as? [String: Any] {
            contents.global = strings(object["core"])
            if hasAndroidParts(object, object["settings"] as? [String: Any] ?? [:]) { contents.hasAndroidParts = true }
        }
        return contents
    }

    // The core names a game's file by it, so only what a serial can hold. Android may write BLUS-30336.
    private static func serial(_ key: String) -> String? {
        let plain = key.range(of: "^[A-Z]{4}-[0-9]{5}$", options: .regularExpression) == nil ? key : key.replacingOccurrences(of: "-", with: "")
        return plain.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) == nil ? nil : plain
    }

    private static func strings(_ value: Any?) -> [String: String]? {
        (value as? [String: Any])?.compactMapValues { $0 as? String }
    }

    private static func patches(_ value: Any?) -> [Patch]? {
        (value as? [Any])?.compactMap { item in
            guard let item = item as? [String: Any], let hash = item["hash"] as? String, !hash.isEmpty,
                  let name = item["name"] as? String, !name.isEmpty else { return nil }
            return Patch(hash: hash, name: name, on: item["on"] as? Bool ?? false)
        }
    }

    private static func hasAndroidParts(_ object: [String: Any], _ settings: [String: Any]) -> Bool {
        settings.keys.contains { $0 != "stretchY" }
            || ["controls", "touch"].contains { (object[$0] as? [String: Any])?.isEmpty == false }
            || (object["databaseOff"] as? [Any])?.isEmpty == false
    }

    // What importing would store. A part none of which can be used here is left alone rather than cleared.
    static func plan(_ contents: Contents, dump: SettingsDump, titles: [String: String], listed: [String: [Patch]]) -> Plan {
        let leaves = Dictionary(dump.leaves.filter(travels).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var leftOut = Set<String>()
        var missing = Set<String>()
        func usable(_ core: [String: String]?) -> [String: String]? {
            guard let core else { return nil }
            let kept = core.filter { path, value in
                guard let leaf = leaves[path], accepts(leaf, value) else {
                    leftOut.insert(path.components(separatedBy: SettingsModel.pathSeparator).last ?? path)
                    return false
                }
                return true
            }
            return kept.isEmpty && !core.isEmpty ? nil : kept
        }
        let games = contents.games.sorted { $0.key < $1.key }.compactMap { serial, file -> Plan.Game? in
            var set = file
            set.core = usable(file.core)
            if let wanted = file.patches {
                let here = listed[serial] ?? []
                let found = wanted.filter { patch in here.contains { $0.isSame(patch) } }
                missing.formUnion(wanted.filter { patch in patch.on && !found.contains { $0.isSame(patch) } }.map(\.name))
                set.patches = found.isEmpty && !wanted.isEmpty ? nil : found
            }
            return set.isEmpty ? nil : Plan.Game(serial: serial, title: titles[serial] ?? file.title ?? serial, set: set)
        }
        let global = usable(contents.global).flatMap { $0.isEmpty ? nil : $0 }
        return Plan(games: games, global: global, leftOut: leftOut.sorted(), missingPatches: missing.sorted(),
                    hasAndroidParts: contents.hasAndroidParts)
    }

    private static func accepts(_ leaf: SettingLeaf, _ value: String) -> Bool {
        switch leaf.type {
        case "bool": return value == "true" || value == "false"
        case "enum": return leaf.variants.contains(value)
        case "int", "uint", "float":
            guard let number = Double(value), number.isFinite else { return false }
            return number >= Double(leaf.min) ?? -.infinity && number <= Double(leaf.max) ?? .infinity
        default: return true
        }
    }

    // The game's stored settings the file does not have, which go back to the layers beneath.
    static func removals(_ core: [String: String], dump: SettingsDump) -> [[String]] {
        dump.leaves.filter { travels($0) && $0.game != nil && core[$0.id] == nil }.map(\.path)
    }

    // The listed patches whose switch has to move. One the file does not name is as the app sets it.
    static func patchChanges(_ wanted: [Patch], listed: [Patch], app: [Patch]) -> [Patch] {
        listed.compactMap { patch in
            let on = wanted.first { $0.isSame(patch) }?.on ?? app.contains { $0.isSame(patch) }
            return on == patch.on ? nil : Patch(hash: patch.hash, name: patch.name, on: on)
        }
    }

    // Block YAML with quoted scalars. The bridge counts every `{` and `[` as a nesting level, so those are escaped.
    static func yaml(_ core: [String: String]) -> String {
        final class Node {
            var value: String?
            var children: [String: Node] = [:]
        }
        let root = Node()
        for (path, value) in core {
            var node = root
            for key in path.components(separatedBy: SettingsModel.pathSeparator) {
                let next = node.children[key] ?? Node()
                node.children[key] = next
                node = next
            }
            node.value = value
        }
        func lines(_ node: Node, _ indent: String) -> String {
            node.children.sorted { $0.key < $1.key }.map { key, child in
                child.value.map { "\(indent)\(quoted(key)): \(quoted($0))\n" }
                    ?? "\(indent)\(quoted(key)):\n" + lines(child, indent + " ")
            }.joined()
        }
        return lines(root, "")
    }

    private static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let json = (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return json.replacingOccurrences(of: "{", with: "\\u007b").replacingOccurrences(of: "[", with: "\\u005b")
    }

    // MARK: - The question

    static func describe(_ plan: Plan) -> String {
        let settings = plan.games.reduce(0) { $0 + ($1.set.core?.count ?? 0) + ($1.set.stretch.map { $0 == 100 ? 0 : 1 } ?? 0) }
        let patches = plan.games.reduce(0) { $0 + ($1.set.patches?.filter(\.on).count ?? 0) }
        var parts: [String] = []
        if !plan.games.isEmpty {
            parts.append(([String(localized: "Games: \(plan.games.count)")] + short(plan.games.map(\.title))).joined(separator: "\n"))
            parts.append([String(localized: "Settings: \(settings)"), String(localized: "Patches: \(patches)")].joined(separator: "\n"))
            parts.append(String(localized: "Each of these games gets the file's settings in place of its own. Other games are not changed."))
        }
        if plan.global != nil {
            parts.append(plan.games.isEmpty ? String(localized: "This changes your settings for all games to the file's.")
                : String(localized: "Games and Global also changes your settings for all games to the file's."))
        }
        if !plan.leftOut.isEmpty {
            parts.append(([String(localized: "Can't be used here, left out:")] + short(plan.leftOut)).joined(separator: "\n"))
        }
        if !plan.missingPatches.isEmpty {
            parts.append(([String(localized: "Patches not in your list, left out. Download the patches first to bring them along:")]
                          + short(plan.missingPatches)).joined(separator: "\n"))
        }
        if plan.hasAndroidParts {
            parts.append(String(localized: "The Android app's own settings and controls in this file are left out."))
        }
        return parts.joined(separator: "\n\n")
    }

    private static func short(_ names: [String]) -> [String] {
        names.count <= listMax ? names : names.prefix(listMax) + [String(localized: "and \(names.count - listMax) more")]
    }
}
