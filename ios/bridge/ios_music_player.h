// SPDX-License-Identifier: GPL-2.0-only
// Plays the songs a game asks for through cellMusic; no Apple header, so the C++ handler can include it.

#pragma once

#include <functional>
#include <string>

// Every call returns at once and is carried out on the main queue, in the order it was made.
namespace armsx3::ios_music
{
	// Goes on from where it was paused when `path` is the song already loaded.
	void play(const std::string& path, float rate);
	void pause();
	void stop();
	void set_volume(float volume);

	// The game has closed its music player: let the song go.
	void release();

	// Silences the song while the emulator is paused; what the game last asked for goes on after.
	void hold(bool held);

	// Called on the main thread when a song reaches its end. Once this returns, the previous function is not running.
	void set_ended(std::function<void()> ended);
}
