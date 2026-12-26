#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""PadPreview.swift compiled on the host: which controller Controller Preview shows, how a held Circle leaves it, and what
its readings say."""

import tempfile
import unittest
from pathlib import Path

from swiftc_host import compile_and_run

CONTROLLERS = Path(__file__).resolve().parents[1] / "app" / "Controllers"
SOURCES = [CONTROLLERS / name for name in ("GamepadMapping.swift", "MotionMath.swift", "PadPreview.swift")]

DRIVER = r"""
import Foundation
typealias P = PadPreview<Int>

func pad(_ id: Int, _ mask: UInt32 = 0, lx: UInt8 = 128, circle: Bool = false) -> P.Pad {
    P.Pad(id: id, snapshot: GamepadSnapshot(mask: mask, lx: lx, ly: 128, rx: 128, ry: 128, l2: 0, r2: 0), circle: circle)
}
func shown(_ p: P) -> String { p.shown.map(String.init) ?? "none" }

var p = P()
var line: [String] = []
for pads in [[], [pad(1), pad(2)], [pad(1), pad(2, 16)], [pad(1), pad(2)], [pad(1, lx: 255), pad(2)], [pad(1, lx: 255), pad(2, 1)],
             [pad(1, lx: 255), pad(2)], [pad(1, lx: 150), pad(2)], [pad(1)]] {
    _ = p.update(pads, at: 0)
    line.append(shown(p))
}
print("S1 " + line.joined(separator: " "))

func run(_ steps: [(Double, P.Pad)]) -> String {
    var p = P()
    return steps.map { p.update([$0.1], at: $0.0) ? "1" : "0" }.joined()
}
let up = pad(1), down = pad(1, 32, circle: true)
print("L1 held=\(run([(0, up), (1, down), (2.9, down), (3, down)])) tapped=\(run([(0, up), (1, down), (2, up), (3.5, down)])) "
      + "opened=\(run([(0, down), (5, down), (6, up), (7, down), (9, down)]))")

// A second controller taking over starts its own two seconds.
var two = P()
_ = two.update([pad(1), pad(2)], at: 0)
_ = two.update([down, pad(2)], at: 1)
print("L2 \(two.update([down, pad(2, 32, circle: true)], at: 3) ? 1 : 0) \(shown(two))")

print("R1 \(P.names(1 << 4 | 1 << 16 | 1)) \(P.axis(0)) \(P.axis(128)) \(P.axis(255)) \(P.travel(255))")
"""

LINES = [
    "S1 none 1 2 2 1 2 2 2 1",
    "L1 held=0001 tapped=0000 opened=00001",
    "L2 0 2",
    'R1 ["Up", "Cross", "PS Button"] -1.0 0.0 1.0 1.0',
]


class ThePreview(unittest.TestCase):
    def test_which_pad_it_shows_and_when_it_closes(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(LINES, compile_and_run(SOURCES, DRIVER, tmp).splitlines())


if __name__ == "__main__":
    unittest.main()
