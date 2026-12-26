// SPDX-License-Identifier: GPL-2.0-only
// Holds each button change until the game has read the pad once, so a tap shorter than a game frame still counts.
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>

namespace armsx3::bridge
{
	// One port's buttons, bit i being button i; the caller serialises every call with the game's pad reads.
	class pad_pacer
	{
	public:
		// The longest hold, for a game that is not reading the pad (paused, loading).
		static constexpr std::uint64_t k_max_hold_ms = 40;
		static constexpr std::uint8_t k_max_pending = 8;

		// Takes the buttons asked for and returns the ones the game may see now.
		std::uint32_t submit(std::uint32_t mask, std::uint64_t reads, std::uint64_t now_ms)
		{
			for (std::size_t i = 0; i < m_buttons.size(); i++)
			{
				button& b = m_buttons[i];
				// Each waiting change flips the button, so a count is the whole queue.
				const bool wanted = b.shown != ((b.pending & 1) != 0);
				if (wanted != (((mask >> i) & 1u) != 0))
				{
					// When full, this change and the one waiting before it cancel out, so no press is left stuck down.
					b.pending = b.pending == k_max_pending ? b.pending - 1 : b.pending + 1;
				}
			}

			return advance(reads, now_ms);
		}

		// Shows each button's next waiting change if the game has read its last one.
		std::uint32_t advance(std::uint64_t reads, std::uint64_t now_ms)
		{
			std::uint32_t shown = 0;
			for (std::size_t i = 0; i < m_buttons.size(); i++)
			{
				button& b = m_buttons[i];
				if (b.pending != 0 && (!b.held || reads != b.reads || now_ms - b.at_ms >= k_max_hold_ms))
				{
					b = {.reads = reads, .at_ms = now_ms, .pending = static_cast<std::uint8_t>(b.pending - 1), .shown = !b.shown, .held = true};
				}
				shown |= b.shown ? 1u << i : 0u;
			}
			return shown;
		}

		bool pending() const
		{
			for (const button& b : m_buttons)
			{
				if (b.pending != 0)
				{
					return true;
				}
			}
			return false;
		}

	private:
		struct button
		{
			std::uint64_t reads = 0;
			std::uint64_t at_ms = 0;
			std::uint8_t pending = 0;
			bool shown = false;
			bool held = false;
		};

		// RPCS3_IOS_PAD_BUTTON_PS is the last one.
		std::array<button, 17> m_buttons{};
	};
}
