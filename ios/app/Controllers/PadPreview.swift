// SPDX-License-Identifier: GPL-2.0-only
// Which connected controller Controller Preview shows, and when a held Circle leaves it. Foundation only, for the host test.

import Foundation

struct PadPreview<ID: Hashable> {
    struct Pad {
        var id: ID
        // Through the player's button mapping, as a game gets it.
        var snapshot: GamepadSnapshot
        // Circle by its place on the controller or by what is mapped to it, so a remap never locks a player in.
        var circle: Bool
    }

    static var leaveHold: TimeInterval { 2 }

    private(set) var shown: ID?
    private(set) var snapshot = GamepadSnapshot(mask: 0, lx: 128, ly: 128, rx: 128, ry: 128, l2: 0, r2: 0)
    private var engaged = Set<ID>()
    private var circleSince: TimeInterval?
    // A Circle already down as the preview opens, or as another controller takes over, has to be let go first.
    private var circleReady = false

    // True once Circle was held long enough. Another controller takes over on a new press or a full push of a stick,
    // so one whose stick drifts never keeps taking the picture.
    mutating func update(_ pads: [Pad], at now: TimeInterval) -> Bool {
        let active = Set(pads.filter { Self.isEngaged($0.snapshot) }.map(\.id))
        let next = pads.first { active.contains($0.id) && !engaged.contains($0.id) }
            ?? pads.first { $0.id == shown } ?? pads.first
        engaged = active
        if next?.id != shown {
            shown = next?.id
            circleSince = nil
            circleReady = false
        }
        guard let next else {
            snapshot = Self().snapshot
            return false
        }
        snapshot = next.snapshot
        guard next.circle else {
            circleReady = true
            circleSince = nil
            return false
        }
        guard circleReady else { return false }
        let since = circleSince ?? now
        circleSince = since
        return now - since >= Self.leaveHold
    }

    private static func isEngaged(_ snapshot: GamepadSnapshot) -> Bool {
        snapshot.mask != 0 || [snapshot.lx, snapshot.ly, snapshot.rx, snapshot.ry].contains { abs(Int($0) - 128) > 96 }
    }

    // -1 to 1, right and down positive.
    static func axis(_ value: UInt8) -> Double { max((Double(value) - 128) / 127, -1) }

    static func travel(_ value: UInt8) -> Double { Double(value) / 255 }

    // The pressed buttons' names, in the pad's own order.
    static func names(_ mask: UInt32) -> [String] {
        GamepadMapping.table.filter { mask & (1 << $0.bit) != 0 }.compactMap { GamepadMapping.keyForButton[$0.button] }
    }
}
