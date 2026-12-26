// SPDX-License-Identifier: GPL-2.0-only
// The game's songs on AVAudioPlayer, compiled with -fobjc-arc, which the stop below checks.

#if !__has_feature(objc_arc)
#error "ios_music_player.mm needs ARC: ios/bridge/CMakeLists.txt sets -fobjc-arc on it."
#endif

#import <AVFoundation/AVFoundation.h>

#include "ios_music_player.h"
#include "ios/core/ios_stderr_witness.h"

#include <mutex>
#include <utility>

@interface ARMSX3GameMusicPlayer : NSObject <AVAudioPlayerDelegate>
@end

namespace
{
	std::mutex g_ended_mutex;
	std::function<void()> g_ended;

	// Main thread only, everything below.
	ARMSX3GameMusicPlayer* g_delegate = nil;
	AVAudioPlayer* g_player = nil;
	NSString* g_path = nil;
	float g_volume = 1.0f;
	// Playing as far as the game knows: a hold leaves this set.
	bool g_playing = false;
	bool g_held = false;

	void on_main(dispatch_block_t block)
	{
		dispatch_async(dispatch_get_main_queue(), block);
	}

	void apply()
	{
		if (g_playing && !g_held)
		{
			[g_player play];
		}
		else
		{
			[g_player pause];
		}
	}

	// The audio session's own observers stop and restart the game's sound; the song follows the same two events.
	void observe_session()
	{
		static dispatch_once_t once;
		dispatch_once(&once, ^{
			NSNotificationCenter* centre = [NSNotificationCenter defaultCenter];
			[centre addObserverForName:AVAudioSessionInterruptionNotification
			                    object:nil
			                     queue:[NSOperationQueue mainQueue]
			                usingBlock:^(NSNotification* note) {
				const NSUInteger type = [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
				const NSUInteger options = [note.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue];
				// iOS has already paused the player when an interruption begins.
				if (type == AVAudioSessionInterruptionTypeEnded && (options & AVAudioSessionInterruptionOptionShouldResume))
				{
					apply();
				}
			}];
			[centre addObserverForName:AVAudioSessionRouteChangeNotification
			                    object:nil
			                     queue:[NSOperationQueue mainQueue]
			                usingBlock:^(NSNotification* note) {
				// Pulled headphones must not move the song to the speaker.
				if ([note.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue] ==
				    AVAudioSessionRouteChangeReasonOldDeviceUnavailable)
				{
					[g_player pause];
				}
			}];
		});
	}

	bool load(NSString* path)
	{
		if (g_player && [g_path isEqualToString:path])
		{
			return true;
		}

		[g_player stop];
		g_path = nil;
		NSError* error = nil;
		g_player = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:&error];
		if (!g_player)
		{
			// The code alone: the core's log already has the path.
			utils::stderr_witness_printf("ARMSX3: a game's song did not open, code=%ld\n", static_cast<long>(error.code));
			return false;
		}

		if (!g_delegate)
		{
			g_delegate = [ARMSX3GameMusicPlayer new];
		}
		g_player.delegate = g_delegate;
		g_player.enableRate = YES;
		g_path = path;
		return true;
	}
}

@implementation ARMSX3GameMusicPlayer
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer*)player successfully:(BOOL)flag
{
	// The song before, when the game has already asked for another.
	if (player != g_player)
	{
		return;
	}

	g_playing = false;
	std::lock_guard lock(g_ended_mutex);
	if (g_ended)
	{
		g_ended();
	}
}
@end

namespace armsx3::ios_music
{
	void play(const std::string& path, float rate)
	{
		NSString* file = [NSFileManager.defaultManager stringWithFileSystemRepresentation:path.c_str() length:path.size()];
		on_main(^{
			observe_session();
			g_playing = load(file);
			g_player.volume = g_volume;
			g_player.rate = rate;
			apply();
		});
	}

	void pause()
	{
		on_main(^{
			g_playing = false;
			apply();
		});
	}

	void stop()
	{
		on_main(^{
			g_playing = false;
			apply();
			g_player.currentTime = 0;
		});
	}

	void set_volume(float volume)
	{
		on_main(^{
			g_volume = volume;
			g_player.volume = volume;
		});
	}

	void release()
	{
		on_main(^{
			[g_player stop];
			g_player = nil;
			g_path = nil;
			g_volume = 1.0f;
			g_playing = false;
			g_held = false;
		});
	}

	void hold(bool held)
	{
		on_main(^{
			g_held = held;
			apply();
		});
	}

	void set_ended(std::function<void()> ended)
	{
		std::lock_guard lock(g_ended_mutex);
		g_ended = std::move(ended);
	}
}
