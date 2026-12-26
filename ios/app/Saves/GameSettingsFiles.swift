// SPDX-License-Identifier: GPL-2.0-only
// GameSettingsTransfer on this install: what the core and the app hold for each game, and an import put into them.

import Foundation

@MainActor enum GameSettingsFiles {
    enum Failure: Error { case nothing, running, failed }

    // nil when no game has anything of its own.
    static func export() async throws -> (url: URL, games: Int)? {
        guard let all = await dump(nil) else { throw Failure.failed }
        let titles = LibraryModel.cachedTitles()
        let (config, configStatus) = await Rpcs3Bridge.configDirectory()
        guard configStatus == 0 else { throw Failure.failed }
        let folder = URL(fileURLWithPath: config, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("custom_configs").path)) ?? []
        let configured = files.filter { $0.hasPrefix("config_") && $0.hasSuffix(".yml") }.map { String($0.dropFirst(7).dropLast(4)) }
        let switched = (try? String(contentsOf: folder.appendingPathComponent("patch_config.yml"), encoding: .utf8)) ?? ""
        let bundled = Set(BundledPatches.entries.map(\.serial))

        var games: [String: GameSettingsTransfer.GameSet] = [:]
        for serial in Set(configured).union(titles.keys).union(SettingsStore.shared.verticalStretch.keys) {
            var set = GameSettingsTransfer.GameSet(title: titles[serial], core: [:], patches: [],
                                                   stretch: SettingsStore.shared.verticalStretch[serial] ?? 100)
            if configured.contains(serial) {
                guard let game = await dump(serial) else { throw Failure.failed }
                set.core = GameSettingsTransfer.gameCore(game)
            }
            // Reading a game's patches walks the whole list, so only a game that can have a switch moved is asked.
            if bundled.contains(serial) || switched.contains(serial) {
                let listed = await rows(serial).map(patch)
                set.patches = listed.isEmpty ? nil : GameSettingsTransfer.patchChoices(listed: listed, app: app(serial))
            }
            if !set.isPlain { games[serial] = set }
        }
        guard !games.isEmpty else { return nil }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let data = try GameSettingsTransfer.write(version: version, games: games, global: GameSettingsTransfer.globalCore(all))
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let url = out.appendingPathComponent("ARMSX3-game-settings.json")
        try data.write(to: url, options: .atomic)
        return (url, games.count)
    }

    static func plan(_ url: URL) async throws -> GameSettingsTransfer.Plan {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= GameSettingsTransfer.sizeCap,
              let contents = (try? Data(contentsOf: url)).flatMap(GameSettingsTransfer.read) else { throw Failure.nothing }
        guard let all = await dump(nil) else { throw Failure.failed }
        var listed: [String: [GameSettingsTransfer.Patch]] = [:]
        for (serial, set) in contents.games where set.patches?.isEmpty == false { listed[serial] = await rows(serial).map(patch) }
        let plan = GameSettingsTransfer.plan(contents, dump: all, titles: LibraryModel.cachedTitles(), listed: listed)
        guard !plan.games.isEmpty || plan.global != nil else { throw Failure.nothing }
        return plan
    }

    // The new settings are stored before the ones the file lacks are removed, so a failure never leaves a game with neither.
    static func apply(_ plan: GameSettingsTransfer.Plan, withGlobal: Bool) async throws {
        let session = EmulatorSession.shared
        guard !session.isRunning else { throw Failure.running }
        if withGlobal, let global = plan.global {
            guard await session.applySettings(GameSettingsTransfer.yaml(global), serial: nil).status == 0 else { throw Failure.failed }
        }
        for game in plan.games {
            let serial = game.serial
            if let core = game.set.core {
                if !core.isEmpty {
                    guard await session.applySettings(GameSettingsTransfer.yaml(core), serial: serial).status == 0 else { throw Failure.failed }
                }
                guard let stored = await dump(serial) else { throw Failure.failed }
                let removals = GameSettingsTransfer.removals(core, dump: stored)
                if !removals.isEmpty {
                    guard await session.resetSettings(removals, serial: serial, liveIds: []).status == 0 else { throw Failure.failed }
                }
                followMove(core["Input/Output@@Move"] == "Fake", serial)
            }
            if let stretch = game.set.stretch { SettingsStore.shared.verticalStretch[serial] = stretch == 100 ? nil : stretch }
            if let wanted = game.set.patches {
                let rows = await rows(serial)
                for change in GameSettingsTransfer.patchChanges(wanted, listed: rows.map(patch), app: app(serial)) {
                    guard let row = rows.first(where: { $0.hash == change.hash && $0.name == change.name }),
                          await Rpcs3Bridge.setPatchEnabled(change.on, hash: row.hash, patchDescription: row.name, serial: serial,
                                                            appVersion: row.appVersion) == 0 else { throw Failure.failed }
                }
            }
        }
    }

    // The Controllers pane keeps the PS Move's player beside the core's switch, so the two stay together.
    private static func followMove(_ on: Bool, _ serial: String) {
        let store = SettingsStore.shared
        if !on {
            store.moveSlot[serial] = nil
            store.movePointer[serial] = nil
        } else if store.moveSlot[serial] == nil {
            store.moveSlot[serial] = 0
            store.movePointer[serial] = 0
        }
    }

    private static func dump(_ serial: String?) async -> SettingsDump? {
        let (data, status) = await EmulatorSession.shared.settingsDump(serial: serial)
        return status == 0 ? data.flatMap(SettingsModel.decode) : nil
    }

    private static func rows(_ serial: String) async -> [PatchRow] {
        let (json, status) = await Rpcs3Bridge.patches(forSerial: serial)
        return status == 0 ? PatchRow.decode(json) : []
    }

    private nonisolated static func patch(_ row: PatchRow) -> GameSettingsTransfer.Patch {
        GameSettingsTransfer.Patch(hash: row.hash, name: row.name, on: row.enabled)
    }

    private static func app(_ serial: String) -> [GameSettingsTransfer.Patch] {
        BundledPatches.entries.filter { $0.serial == serial }.map { GameSettingsTransfer.Patch(hash: $0.hash, name: $0.name, on: true) }
    }
}
