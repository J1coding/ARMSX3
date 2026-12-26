#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""pad_pacing.h, compiled on the host with a driver, shows each button change until the game has read the pad once or
40 ms passed, keeps every press of a mash, and never leaves a button stuck down when too many changes wait.
Mutations of each rule must change a case; it says nothing about a device."""

import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SUBJECT = Path(__file__).resolve().parents[1] / "bridge" / "pad_pacing.h"

# Written at run time into a temporary directory, never committed.
DRIVER = r"""
#include "pad_pacing.h"
#include <cstdio>
using armsx3::bridge::pad_pacer;

int main()
{
    // A tap released before the game read the pad stays down until it has.
    { pad_pacer p; unsigned a = p.submit(1, 0, 0), b = p.submit(0, 0, 5), c = p.advance(0, 6), d = p.advance(1, 7);
      std::printf("TAP %u%u%u%u pending=%d\n", a, b, c, d, p.pending()); }
    // A press the game has read is released at once, so a one-frame input stays one frame.
    { pad_pacer p; unsigned a = p.submit(1, 0, 0), b = p.submit(0, 1, 5); std::printf("FRAME %u%u pending=%d\n", a, b, p.pending()); }
    // A game that reads nothing gets the change after 40 ms.
    { pad_pacer p; p.submit(1, 0, 100); p.submit(0, 0, 101);
      unsigned a = p.advance(0, 139), b = p.advance(0, 140); std::printf("CEILING %u%u\n", a, b); }
    // Two taps between two reads arrive as two presses, one change for each read.
    { pad_pacer p; p.submit(1, 0, 0); p.submit(0, 0, 1); p.submit(1, 0, 2); p.submit(0, 0, 3); std::printf("MASH ");
      for (unsigned r = 1; r <= 4; r++) std::printf("%u", p.advance(r, 3 + r));
      std::printf(" pending=%d\n", p.pending()); }
    // The same state again is no change, and one button never holds another.
    { pad_pacer p; p.submit(1, 0, 0); unsigned a = p.submit(1, 0, 1), b = p.submit(3, 0, 2), c = p.submit(2, 0, 3);
      std::printf("OTHERS %u%u%u\n", a, b, c); }
    // Whatever number of changes wait, the last one asked for is where the button ends.
    { std::printf("FULL ");
      for (unsigned edges = 1; edges <= 40; edges++)
      { pad_pacer p; for (unsigned e = 1; e <= edges; e++) p.submit(e & 1, 0, 0);
        unsigned last = 9, steps = 0; for (; p.pending() && steps < 9; steps++) last = p.advance(steps + 1, 0);
        if (steps > 8 || (steps && last != (edges & 1))) std::printf("bad%u ", edges); }
      std::printf("ok\n"); }
    // The PS button, the last one, is held like the others.
    { pad_pacer p; p.submit(1u << 16, 0, 0); std::printf("PS %u\n", p.submit(0, 0, 1) >> 16); }
    return 0;
}
"""

EXPECTED = [
    "TAP 1110 pending=0",
    "FRAME 10 pending=0",
    "CEILING 10",
    "MASH 0100 pending=0",
    "OTHERS 133",
    "FULL ok",
    "PS 1",
]


def run_driver(header):
    compiler = shutil.which("c++")
    if compiler is None:
        raise unittest.SkipTest("no `c++` on PATH; a skip is not a pass")
    with tempfile.TemporaryDirectory() as tmp:
        (Path(tmp) / "pad_pacing.h").write_text(header, encoding="utf-8")
        (Path(tmp) / "driver.cpp").write_text(DRIVER, encoding="utf-8")
        built = subprocess.run([compiler, "-std=c++20", "-Wall", "-Wextra", "-Werror", str(Path(tmp) / "driver.cpp"), "-o", str(Path(tmp) / "driver")],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120, universal_newlines=True)
        if built.returncode != 0:
            raise AssertionError("the driver did not compile against pad_pacing.h:\n" + built.stdout)
        ran = subprocess.run([str(Path(tmp) / "driver")], stdout=subprocess.PIPE, timeout=30, universal_newlines=True)
        return ran.stdout.splitlines()


class PadPacing(unittest.TestCase):
    def test_the_cases_hold(self):
        self.assertEqual(EXPECTED, run_driver(SUBJECT.read_text(encoding="utf-8")))

    def test_each_mutation_changes_a_case(self):
        header = SUBJECT.read_text(encoding="utf-8")
        for old, new in (
            ("!b.held || reads != b.reads || ", "true || "),
            ("reads != b.reads || ", ""),
            (" || now_ms - b.at_ms >= k_max_hold_ms", ""),
            ("b.pending == k_max_pending ? b.pending - 1", "b.pending == k_max_pending ? b.pending"),
            ("std::array<button, 17>", "std::array<button, 16>"),
        ):
            with self.subTest(old=old):
                self.assertIn(old, header)
                self.assertNotEqual(EXPECTED, run_driver(header.replace(old, new, 1)))


if __name__ == "__main__":
    unittest.main()
