// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
#pragma once
#include "interface/server.h"
#include "interface/module.h"
#include <functional>

// **Voice chat** ([VOICE_CHAT]): players talk to the players near them, to
// their team or to everyone, over the game's own connection.
// - The client captures and encodes (src/lua_bindings/voice.cpp: the
//   preference voice_chat, off by default for the microphone), sends each
//   40 ms frame here, and plays what is forwarded to it.
// - **This module forwards, it does not mix**: for each frame it picks who
//   hears it -- the same room, voice on there, the channel's rule, not muted
//   by a moderator nor by the listener -- and sends each listener the frame
//   with a gain and a pan of their own. The server decides who hears what,
//   so a modified client hears only what it was sent.
// - **The app places the players** (Kit: kit/game_rules' voice): where
//   each talks from and hears at, their room (only one room hears itself),
//   their team, and the room's channel and range. A peer never placed is in
//   no voice at all.
// - **Nothing is recorded**: a frame goes out as it came and is forgotten.
//   The log has counts each 10 s (frames, bytes, talkers, drops), a
//   moderator's mute, and nothing of who said what to whom.
//
// Channels: "proximity" (the default) -- those within range hear, louder
// nearer (full within a quarter of the range, then falling to nothing at
// it) and panned to the side they are on; "team" -- the speaker's team
// hears at full, anywhere in the room (a speaker in no team: proximity);
// "global" -- the whole room at full.
//
// Packets, client to server: voice:hello (JSON {listen}: whether it plays
// what it is sent), voice:up (a frame: [u8 codec][u16 seq][the codec's
// block]; codec 1 is IMA ADPCM, 16 kHz, 40 ms, 327 bytes in all),
// voice:mute (JSON {peer, mute}: the listener's own; the server stops
// sending them that speaker), voice:admin_mute (JSON {name, mute}: a
// moderator's). Server to client: voice:down ([u32 speaker][u8 gain, 128 is
// 1][s8 pan, -127 left, 127 right] and the frame), voice:who (JSON {peer,
// name, talking}: a speaker it hears began or stopped), voice:state (JSON
// {on, channel, range, muted, moderator}). The client half is
// client_lua/module.lua, which this module starts on a peer once it is
// placed with voice on.
//
// simplified: no report: a report would carry who and when, never audio
// (none is kept to carry); builtin/chat's report into builtin/moderation
// is the pattern
namespace voice
{
	struct Place
	{
		size_t peer = 0;
		ss_ name;
		ss_ room;
		double pos[3] = {0, 0, 0}; // metres
		double yaw = 0; // degrees, Urho3D's: 0 faces +z, 90 faces +x
		ss_ team;
		// The room's rules
		bool on = false;
		ss_ channel = "proximity";
		double range = 20;
	};

	struct Interface
	{
		// These peers' places, replacing what they had
		virtual void set_places(const sv_<Place> &places) = 0;
		// Out of voice: nobody hears them, they hear nobody
		virtual void remove(size_t peer) = 0;
		// The names talking now (a frame in the last 300 ms)
		virtual sv_<ss_> talking() = 0;
		// A moderator's mute, by name, in the server's save "_voice"
		virtual void set_muted(const ss_ &name, bool muted) = 0;
		virtual bool is_muted(const ss_ &name) = 0;
	};

	inline bool access(interface::Server *server,
			std::function<void(voice::Interface*)> cb)
	{
		return server->access_module("voice", [&](interface::Module *module){
			cb((voice::Interface*)module->check_interface());
		});
	}
}
// vim: set noet ts=4 sw=4:
