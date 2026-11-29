// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2014 Perttu Ahola <celeron55@gmail.com>
#pragma once
#include "core/types.h"
extern "C" {
	struct lua_State;
	typedef struct lua_State lua_State;
}

namespace lua_bindings
{
	void init(lua_State *L);
	// What the collector let go of, released ([HOLD_REF_UAF]): each frame,
	// out of any Lua call; with true at the end, and at once from then on
	void release_held_refs(bool from_now_at_once = false);
	// [VOICE_CHAT] (voice.cpp) the preference voice_chat as the microphone
	// reads it: 0 off, 1 listen, 2 push_to_talk, 3 open_mic; and the
	// microphone and the speakers' streams let go, while the Context lives
	void voice_set_mode(int mode);
	void voice_close(const char *why);
}
// vim: set noet ts=4 sw=4:
