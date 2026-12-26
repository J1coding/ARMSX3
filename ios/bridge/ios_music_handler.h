// SPDX-License-Identifier: GPL-2.0-only
// The player behind cellMusic, which games with custom soundtracks play the songs in dev_hdd0/music through.

#pragma once

#include "ios_music_player.h"

#include "Emu/Io/music_handler_base.h"
#include "Emu/Cell/Modules/cellMusic.h"

#include <algorithm>

class ios_music_handler final : public music_handler_base
{
public:
	ios_music_handler()
	{
		armsx3::ios_music::set_ended([this]
		{
			if (m_playback_status_callback)
			{
				m_playback_status_callback(player_status::end_of_media);
			}
		});
	}

	~ios_music_handler() override
	{
		armsx3::ios_music::set_ended(nullptr);
		armsx3::ios_music::release();
	}

	void stop() override
	{
		armsx3::ios_music::stop();
		set_state(CELL_MUSIC_PB_STATUS_STOP);
	}

	void pause() override
	{
		armsx3::ios_music::pause();
		set_state(CELL_MUSIC_PB_STATUS_PAUSE);
	}

	void play(const std::string& path, bool automatic = false) override
	{
		armsx3::ios_music::play(path, 1.0f);
		set_state(CELL_MUSIC_PB_STATUS_PLAY, automatic);
	}

	void fast_forward(const std::string& path) override
	{
		armsx3::ios_music::play(path, 2.0f);
		set_state(CELL_MUSIC_PB_STATUS_FASTFORWARD);
	}

	void fast_reverse(const std::string& path) override
	{
		// Played forward at normal speed, as on desktop and Android.
		armsx3::ios_music::play(path, 1.0f);
		set_state(CELL_MUSIC_PB_STATUS_FASTREVERSE);
	}

	void set_volume(f32 volume) override
	{
		m_volume = std::clamp(volume, 0.0f, 1.0f);
		armsx3::ios_music::set_volume(m_volume);
	}

	f32 get_volume() const override { return m_volume; }

private:
	atomic_t<f32> m_volume{1.0f};
};
