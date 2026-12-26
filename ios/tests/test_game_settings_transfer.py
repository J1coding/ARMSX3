#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""GameSettingsTransfer.swift compiled on the host and run over the settings dump fixtures: what an export holds, what an
import of an Android file, of an unknown setting and of an empty part would store, and the text handed to the core."""

import json
import tempfile
import unittest
from pathlib import Path

from swiftc_host import compile_and_run

IOS = Path(__file__).resolve().parents[1]
SOURCES = [IOS / "app" / "Settings" / name for name in ("SettingsModel.swift", "GameSettingsTransfer.swift")]
FIXTURES = IOS / "tests" / "fixtures"

ANDROID = {
    "format": "armsx3-game-settings", "formatVersion": 1, "version": "1.9.10",
    "games": {
        # stretchY is the one setting of Android's own screens that has a counterpart.
        "BLUS-30336": {"title": "Android Game", "settings": {"stretchY": 120, "hwAat": True},
                       "core": {"Video@@Frame limit": "60", "Video@@Not Here": "1"},
                       "patches": [{"hash": "PPU-1", "name": "Listed", "on": True}, {"hash": "PPU-2", "name": "Gone", "on": True}]},
        # None of it can be used, so nothing of the game is cleared.
        "BCES00001": {"core": {"Video@@Frame limit": "sideways"}},
        # An empty part clears.
        "BCES00002": {"core": {}, "patches": []},
        "../config": {"core": {"Video@@Frame limit": "60"}},
    },
    # The renderer is forced here, so it does not come along.
    "global": {"core": {"Video@@Renderer": "OpenGL", "Audio@@Master Volume": "40"}},
}

DRIVER = r"""
import Foundation
typealias T = GameSettingsTransfer

func load(_ path: String) -> SettingsDump { SettingsModel.decode(try! Data(contentsOf: URL(fileURLWithPath: path)))! }
let all = load(@@ALL@@), game = load(@@GAME@@)
func show(_ core: [String: String]?) -> String { core.map { $0.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",") } ?? "nil" }
func show(_ patches: [T.Patch]?) -> String { patches.map { $0.map { "\($0.name):\($0.on ? 1 : 0)" }.joined(separator: ",") } ?? "nil" }
func patch(_ hash: String, _ name: String, _ on: Bool) -> T.Patch { T.Patch(hash: hash, name: name, on: on) }

print("E1 \(show(T.gameCore(game)))")
print("E2 \(T.globalCore(all).count)")
let app = [patch("A", "own", true)]
print("E3 same=\(show(T.patchChoices(listed: [patch("A", "own", true), patch("B", "other", false)], app: app))) "
      + "off=\(show(T.patchChoices(listed: [patch("A", "own", false), patch("B", "other", false)], app: app))) "
      + "on=\(show(T.patchChoices(listed: [patch("A", "own", true), patch("B", "other", true)], app: app)))")

let set = T.GameSet(title: "Tïtle", core: ["Input/Output@@Move": "Fake"], patches: [patch("A", "own", false)], stretch: 130)
let back = T.read(try! T.write(version: "1", games: ["BLES00001": set], global: ["Audio@@Master Volume": "40"]))!
print("R1 \(back.games == ["BLES00001": set] ? 1 : 0) global=\(show(back.global)) android=\(back.hasAndroidParts ? 1 : 0)")
print("R2 \(T.read(Data("[]".utf8)) == nil ? "nil" : "read") \(T.read(Data("{\"games\":{}}".utf8)) == nil ? "nil" : "read")")

let file = T.read(try! Data(contentsOf: URL(fileURLWithPath: @@ANDROID@@)))!
let plan = T.plan(file, dump: all, titles: ["BCES00002": "Here"], listed: ["BLUS30336": [patch("PPU-1", "Listed", false)]])
for game in plan.games {
    print("P1 \(game.serial) \(game.title) core=\(show(game.set.core)) patches=\(show(game.set.patches)) stretch=\(game.set.stretch.map(String.init) ?? "nil")")
}
print("P2 global=\(show(plan.global)) left=\(plan.leftOut) missing=\(plan.missingPatches) android=\(plan.hasAndroidParts ? 1 : 0)")

print("C1 \(T.removals(["Video@@Frame limit": "60"], dump: game)) \(T.removals([:], dump: game))")
print("C2 \(show(T.patchChanges([patch("B", "other", true)], listed: [patch("A", "own", false), patch("B", "other", false), patch("C", "third", true)], app: app)))")
print("Y1 " + T.yaml(["Input/Output@@Move": "Fake", "Video@@Vulkan@@Adapter": "a: \"b\" {[#", "Video@@Frame limit": "60"])
    .replacingOccurrences(of: "\n", with: "|"))
"""

GAME_CORE = "Video@@Frame limit=30"
CASES = [
    "E1 " + GAME_CORE,
    "E3 same= off=own:0 on=own:1,other:1",
    "R1 1 global=Audio@@Master Volume=40 android=0",
    "R2 nil nil",
    "P1 BCES00002 Here core= patches= stretch=nil",
    "P1 BLUS30336 Android Game core=Video@@Frame limit=60 patches=Listed:1 stretch=120",
    'P2 global=Audio@@Master Volume=40 left=["Frame limit", "Not Here", "Renderer"] missing=["Gone"] android=1',
    'C1 [] [["Video", "Frame limit"]]',
    "C2 own:1,other:1,third:0",
    r'Y1 "Input/Output":| "Move": "Fake"|"Video":| "Frame limit": "60"| "Vulkan":|  "Adapter": "a: \"b\" \u007b\u005b#"|',
]


class TheFile(unittest.TestCase):
    def test_what_an_export_holds_and_an_import_stores(self):
        leaves = json.loads((FIXTURES / "settings-dump-all.json").read_text(encoding="utf-8"))["leaves"]
        changed = [l for l in leaves if l["global"] != l["default"] and l["forced"] is None and not l["randomDefault"]]
        with tempfile.TemporaryDirectory() as tmp:
            android = Path(tmp) / "android.json"
            android.write_text(json.dumps(ANDROID), encoding="utf-8")
            driver = DRIVER
            for name, path in (("ALL", FIXTURES / "settings-dump-all.json"), ("GAME", FIXTURES / "settings-dump-game.json"),
                               ("ANDROID", android)):
                driver = driver.replace("@@%s@@" % name, json.dumps(str(path)))
            out = compile_and_run(SOURCES, driver, tmp).splitlines()
        self.assertEqual(sorted(CASES + ["E2 %d" % len(changed)]), sorted(out))


if __name__ == "__main__":
    unittest.main()
