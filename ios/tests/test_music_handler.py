#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""ios_music_handler.h run on the host with a recording player in place of AVAudioPlayer: what each cellMusic command
asks of the player and tells the game. Nothing here plays a sound; ios_music_player.mm is not compiled."""

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CXX = shutil.which("clang++") or shutil.which("clang++-18")

DRIVER = r"""
#include "ios_music_handler.h"

#include <cstdio>

static std::function<void()> g_ended;

namespace armsx3::ios_music
{
	void play(const std::string& path, float rate) { std::printf("play %s %.1f\n", path.c_str(), rate); }
	void pause() { std::puts("pause"); }
	void stop() { std::puts("stop"); }
	void set_volume(float volume) { std::printf("volume %.2f\n", volume); }
	void release() { std::puts("release"); }
	void hold(bool) {}
	void set_ended(std::function<void()> ended) { g_ended = std::move(ended); }
}

int main()
{
	{
		ios_music_handler handler;
		std::printf("starts at volume %.2f\n", handler.get_volume());
		g_ended(); // no game listens yet
		handler.set_event_status_callback([](u32 state) { std::printf("state %u\n", state); });
		handler.set_playback_status_callback([](music_handler_base::player_status) { std::puts("ended"); });
		handler.play("a.mp3");
		handler.play("b.mp3", true); // the next song by itself: the game is not told twice
		handler.pause();
		handler.fast_forward("b.mp3");
		handler.fast_reverse("b.mp3");
		handler.stop();
		handler.set_volume(3.0f);
		handler.set_volume(-1.0f);
		handler.set_volume(0.5f);
		std::printf("volume is %.2f\n", handler.get_volume());
		g_ended();
	}
	std::puts(g_ended ? "still listening" : "let go");
}
"""

EXPECTED = """starts at volume 1.00
play a.mp3 1.0
state 1
play b.mp3 1.0
pause
state 2
play b.mp3 2.0
state 3
play b.mp3 1.0
state 4
stop
state 0
volume 1.00
volume 0.00
volume 0.50
volume is 0.50
ended
release
let go
"""


@unittest.skipUnless(CXX, "no clang++")
class MusicHandler(unittest.TestCase):
    def test_commands(self):
        with tempfile.TemporaryDirectory() as tmp:
            source, binary = Path(tmp, "driver.cpp"), Path(tmp, "driver")
            source.write_text(DRIVER)
            build = subprocess.run([CXX, "-std=c++23", "-w", "-ffunction-sections", "-fdata-sections",
                                    "-Wl,-dead_strip" if sys.platform == "darwin" else "-Wl,--gc-sections",
                                    "-I", str(ROOT / "ios" / "bridge"), "-I", str(ROOT), "-I", str(ROOT / "rpcs3"),
                                    str(source), "-o", str(binary)], capture_output=True, text=True, timeout=300)
            self.assertEqual(build.returncode, 0, build.stderr[-4000:])
            run = subprocess.run([str(binary)], capture_output=True, text=True, timeout=30)
            self.assertEqual((run.returncode, run.stdout), (0, EXPECTED), run.stderr)


if __name__ == "__main__":
    unittest.main()
