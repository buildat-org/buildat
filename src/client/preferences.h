// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2014 Perttu Ahola <celeron55@gmail.com>
//
// The preferences: -o and settings.json parsed, loaded, resolved and
// saved, with their self-checks, the default window size, the cache
// sweep and the render scale; included by app.cpp ([FILE_SPLITS_1203]:
// moved out as they were).

static ss_ preferences_path()
{
	return g_client_config.get<ss_>("user_path")+"/settings.json";
}

namespace app {

// Every preference -o and settings.json can carry is listed here once, so
// that the flag and the file cannot drift apart.
bool parse_preference_options(const ss_ &s, Options *opt, ss_ *error)
{
	size_t i = 0;
	while(i < s.size()){
		size_t comma = s.find(',', i);
		if(comma == ss_::npos)
			comma = s.size();
		ss_ item = s.substr(i, comma - i);
		i = comma + 1;
		if(item.empty())
			continue;
		size_t eq = item.find('=');
		if(eq == ss_::npos){
			*error = "\""+item+"\": expected key=value";
			return false;
		}
		ss_ key = item.substr(0, eq);
		ss_ value = item.substr(eq + 1);
		// **The launch UI is a name, not a number**: it is an
		// extension's directory name, so letters, digits and
		// underscores and nothing that could be a path
		if(key == "launch_ui"){
			bool ok = !value.empty() && value.size() <= 84;
			for(char c : value)
				if(!(isalnum((unsigned char)c) || c == '_'))
					ok = false;
			if(!ok){
				*error = "launch_ui: \""+value+"\" is not an extension name";
				return false;
			}
			// launch_menu_v2 took launch_menu's place and name
			// ([RETIRE_DEAD]); a preference saved before says the same
			opt->launch_ui = value == "launch_menu_v2" ? "launch_menu" : value;
			continue;
		}
		if(key == "web_address_bar"){
			if(value != "hide" && value != "show" && value != "landscape"){
				*error = "web_address_bar: hide, show or landscape";
				return false;
			}
			opt->graphics.web_address_bar = value;
			continue;
		}
		if(key == "voice_chat"){
			if(value != "off" && value != "listen" && value != "push_to_talk" &&
					value != "open_mic"){
				*error = "voice_chat: off, listen, push_to_talk or open_mic";
				return false;
			}
			opt->voice_chat = value;
			continue;
		}
		if(key == "lighting"){
			if(value != "auto" && value != "game" && value != "cartoon"){
				*error = "lighting: auto, game or cartoon";
				return false;
			}
			// [LIGHTING_PREF_LABELS] auto: unset, the device's default
			opt->lighting = value == "auto" ? "" : value;
			continue;
		}
		if(key == "screen_orientation"){
			if(value != "auto" && value != "landscape" && value != "portrait"){
				*error = "screen_orientation: auto, landscape or portrait";
				return false;
			}
			opt->graphics.screen_orientation = value;
			continue;
		}
		if(key == "kit_ui_split" || key == "fp_ui_split"){
			float t = 0, w = 0;
			char rest = 0;
			if(sscanf(value.c_str(), "%f %f%c", &t, &w, &rest) != 2 ||
					t < 0.2f || t > 0.8f || w < 0.2f || w > 0.8f){
				*error = key+": two shares, 0.2 to 0.8";
				return false;
			}
			(key == "kit_ui_split" ? opt->kit_ui_split : opt->fp_ui_split) = value;
			continue;
		}
		if(key == "default_username"){
			bool ok = !value.empty() && value.size() <= 20;
			for(char c : value)
				if(!(isalnum((unsigned char)c) || c == '_' || c == '-'))
					ok = false;
			if(!ok){
				*error = "default_username: \""+value+"\" is not 1 to 20 "
						"letters, digits, _ or -";
				return false;
			}
			opt->default_username = value;
			continue;
		}
		// fov.<app>: an app's id, and "default" takes it out
		if(key.compare(0, 4, "fov.") == 0){
			const ss_ app = key.substr(4);
			bool ok = !app.empty() && app.size() <= 64;
			for(char c : app)
				if(!(isalnum((unsigned char)c) || c == '_' || c == '-'))
					ok = false;
			if(!ok){
				*error = key+": not an app's id";
				return false;
			}
			if(value == "default"){
				opt->fov.erase(app);
				continue;
			}
			char *end = nullptr;
			long v = strtol(value.c_str(), &end, 10);
			if(value.empty() || *end != '\0' || v < 30 || v > 140){
				*error = key+": "+value+" is not 30 to 140 degrees";
				return false;
			}
			opt->fov[app] = (int)v;
			continue;
		}
		if(key == "render_scale" && value == "auto"){
			opt->graphics.render_scale_auto = true;
			continue;
		}
		if(key == "ui_size" && value == "auto"){
			opt->ui_size_auto = true;
			continue;
		}
		char *end = nullptr;
		double v = strtod(value.c_str(), &end);
		if(value.empty() || *end != '\0'){
			*error = key+": \""+value+"\" is not a number";
			return false;
		}
		bool in_range = true;
		if(key == "render_scale"){
			// Below 2 is undersampling, which is the point; above it is
			// supersampling, which the same code path gives away for free
			in_range = (v >= 0.1 && v <= 2.0);
			opt->graphics.render_scale = (float)v;
			opt->graphics.render_scale_auto = false;
		} else if(key == "vsync"){
			opt->graphics.vsync = (v != 0);
		} else if(key == "max_fps"){
			in_range = (v >= 0 && v <= 1000);
			opt->graphics.max_fps = (int)v;
		} else if(key == "web_idle_fps"){
			in_range = (v == 1 || v == 5 || v == 10 || v == 30 || v == 60);
			opt->graphics.web_idle_fps = (int)v;
		} else if(key == "multisampling"){
			in_range = (v == 1 || v == 2 || v == 4 || v == 8 || v == 16);
			opt->graphics.multisampling = (int)v;
		} else if(key == "sound_volume_db"){
			in_range = (v >= app::SOUND_OFF_DB && v <= 0.0);
			opt->sound_volume_db = (float)v;
		} else if(key == "music_volume_db"){
			in_range = (v >= app::SOUND_OFF_DB && v <= 0.0);
			opt->music_volume_db = (float)v;
		} else if(key == "sound_mute"){
			opt->sound_mute = (v != 0);
		} else if(key == "vibration"){
			opt->vibration = (v != 0);
		} else if(key == "lan_discovery"){
			opt->lan_discovery = (v != 0);
		} else if(key == "cache_per_server"){
			opt->cache_per_server = (v != 0);
		} else if(key == "ui_size"){
			in_range = (v >= 0.5 && v <= 3.0);
			opt->ui_size = (float)v;
			opt->ui_size_auto = false;
		} else if(key == "kit_editor_font"){
			in_range = (v >= 50 && v <= 150 && v == (int)v);
			opt->kit_editor_font = (int)v;
		} else if(key == "floorplanner_font"){
			in_range = (v >= 50 && v <= 150 && v == (int)v);
			opt->floorplanner_font = (int)v;
		} else if(key == "kit_ui_mode"){
			in_range = (v >= 0 && v <= 3 && v == (int)v);
			opt->kit_ui_mode = (int)v;
		} else if(key == "fp_ui_mode"){
			in_range = (v >= 0 && v <= 3 && v == (int)v);
			opt->fp_ui_mode = (int)v;
		} else if(key == "kit_fullscreen"){
			opt->kit_fullscreen = (v != 0);
		} else if(key == "kit_pause_unfocused"){
			opt->kit_pause_unfocused = (v != 0);
		} else if(key == "page_size"){
			in_range = (v >= 1 && v <= 100 && v == (int)v);
			opt->page_size = (int)v;
		} else if(key == "cache_keep"){
			in_range = (v == 0 || v == 7 || v == 14 || v == 30 || v == 90);
			opt->cache_keep = (int)v;
		} else if(key == "log_level"){
			in_range = (v >= 0 && v <= 6);
			opt->log_level = (int)v;
		} else if(key == "server_log_level"){
			in_range = (v >= 0 && v <= 6);
			opt->server_log_level = (int)v;
		} else {
			*error = "unknown preference \""+key+"\"";
			return false;
		}
		if(!in_range){
			*error = key+": "+value+" is out of range";
			return false;
		}
	}
	return true;
}

}

static void check_parse_preference_options()
{
	app::Options o;
	ss_ err;
	if(!app::parse_preference_options(
			"render_scale=0.5,vsync=0,sound_mute=1", &o, &err))
		throw Exception("parse_preference_options: "+err);
	if(o.graphics.render_scale != 0.5f || o.graphics.vsync || !o.sound_mute)
		throw Exception("parse_preference_options: wrong values");
	// What an item does not name is left alone
	if(o.graphics.max_fps != app::Options().graphics.max_fps)
		throw Exception("parse_preference_options: clobbered max_fps");
	if(o.graphics.render_scale_auto)
		throw Exception("parse_preference_options: a number left it auto");
	if(!app::parse_preference_options("render_scale=auto", &o, &err) ||
			!o.graphics.render_scale_auto)
		throw Exception("parse_preference_options: refused render_scale=auto");
	if(app::parse_preference_options("render_scale", &o, &err))
		throw Exception("parse_preference_options: took a bare key");
	if(app::parse_preference_options("render_scale=0.5x", &o, &err))
		throw Exception("parse_preference_options: took a non-number");
	if(app::parse_preference_options("render_scale=9", &o, &err))
		throw Exception("parse_preference_options: took an out-of-range value");
	if(app::parse_preference_options("multisampling=3", &o, &err))
		throw Exception("parse_preference_options: took a bad sample count");
	if(app::parse_preference_options("kit_editor_font=40", &o, &err) ||
			app::parse_preference_options("floorplanner_font=80.5", &o, &err) ||
			!app::parse_preference_options("kit_editor_font=100", &o, &err) ||
			o.kit_editor_font != 100 || o.floorplanner_font != 80)
		throw Exception("parse_preference_options: the editors' fonts");
	if(app::parse_preference_options("kit_ui_mode=4", &o, &err) ||
			!app::parse_preference_options("kit_ui_mode=3", &o, &err) ||
			o.kit_ui_mode != 3)
		throw Exception("parse_preference_options: kit_ui_mode");
	if(app::parse_preference_options("kit_ui_split=0.1 0.5", &o, &err) ||
			app::parse_preference_options("kit_ui_split=0.5", &o, &err) ||
			!app::parse_preference_options("kit_ui_split=0.300 0.600", &o, &err) ||
			o.kit_ui_split != "0.300 0.600")
		throw Exception("parse_preference_options: kit_ui_split");
	if(app::parse_preference_options("fp_ui_mode=4", &o, &err) ||
			!app::parse_preference_options("fp_ui_mode=2,fp_ui_split=0.4 0.7",
				&o, &err) ||
			o.fp_ui_mode != 2 || o.fp_ui_split != "0.4 0.7" ||
			o.kit_ui_split != "0.300 0.600")
		throw Exception("parse_preference_options: fp_ui_mode, fp_ui_split");
	if(app::parse_preference_options("page_size=0", &o, &err) ||
			app::parse_preference_options("page_size=2.5", &o, &err) ||
			!app::parse_preference_options("page_size=3", &o, &err) ||
			o.page_size != 3)
		throw Exception("parse_preference_options: page_size");
	if(app::parse_preference_options("web_idle_fps=7", &o, &err) ||
			!app::parse_preference_options("web_idle_fps=10", &o, &err) ||
			o.graphics.web_idle_fps != 10)
		throw Exception("parse_preference_options: web_idle_fps's choices");
	if(app::parse_preference_options("web_address_bar=auto", &o, &err) ||
			!app::parse_preference_options("web_address_bar=show", &o, &err) ||
			o.graphics.web_address_bar != "show" ||
			!app::parse_preference_options("web_address_bar=landscape", &o, &err) ||
			o.graphics.web_address_bar != "landscape")
		throw Exception("parse_preference_options: web_address_bar's choices");
	if(app::parse_preference_options("ui_size=4", &o, &err) ||
			!app::parse_preference_options("ui_size=1.25", &o, &err) ||
			o.ui_size != 1.25f || o.ui_size_auto ||
			!app::parse_preference_options("ui_size=auto", &o, &err) ||
			!o.ui_size_auto)
		throw Exception("parse_preference_options: ui_size's values");
	if(!app::parse_preference_options("fov.skeldat=90", &o, &err) ||
			o.fov["skeldat"] != 90 ||
			app::parse_preference_options("fov.skeldat=500", &o, &err) ||
			app::parse_preference_options("fov.a/b=90", &o, &err) ||
			app::parse_preference_options("fov.=90", &o, &err) ||
			!app::parse_preference_options("fov.skeldat=default", &o, &err) ||
			o.fov.count("skeldat"))
		throw Exception("parse_preference_options: fov.<app>'s values");
	if(app::parse_preference_options("lighting=physical", &o, &err) ||
			!app::parse_preference_options("lighting=cartoon", &o, &err) ||
			o.lighting != "cartoon" ||
			!app::parse_preference_options("lighting=auto", &o, &err) ||
			!o.lighting.empty())
		throw Exception("parse_preference_options: lighting's choices");
	if(app::parse_preference_options("nonesuch=1", &o, &err))
		throw Exception("parse_preference_options: took an unknown key");
}

static bool desktop_size(int *w, int *h)
{
	if(!SDL_WasInit(SDL_INIT_VIDEO)){
		if(SDL_InitSubSystem(SDL_INIT_VIDEO) != 0)
			return false;
	}
	SDL_DisplayMode mode;
	if(SDL_GetDesktopDisplayMode(0, &mode) != 0)
		return false;
	if(mode.w < 1 || mode.h < 1)
		return false;
	*w = mode.w;
	*h = mode.h;
	return true;
}

// Half the desktop height, at least 720p, at most 75%. 16:9. If the short
// side is already in the UI integer-scale band, nudge to n*1080 x 16:9 when
// that still leaves ~15% desktop margin. 1080p -> 1280x720; 4K -> 1920x1080.
static void pick_default_window_size(int desk_w, int desk_h, int *out_w, int *out_h)
{
	if(desk_w < MIN_WINDOW_W)
		desk_w = MIN_WINDOW_W;
	if(desk_h < 480)
		desk_h = 480;

	int h = desk_h / 2;
	if(h < 720)
		h = 720;
	int max_h = desk_h * 3 / 4;
	if(h > max_h)
		h = max_h;
	int w = h * 16 / 9;
	int max_w = desk_w * 85 / 100;
	if(w > max_w){
		w = max_w;
		h = w * 9 / 16;
	}
	if(w < MIN_WINDOW_W)
		w = MIN_WINDOW_W;
	if(h < MIN_WINDOW_H)
		h = MIN_WINDOW_H;
	if(w > desk_w)
		w = desk_w;
	if(h > desk_h)
		h = desk_h;

	int short_side = w < h ? w : h;
	float s = (float)short_side / UI_REF_SHORT;
	int n = (int)(s + 0.5f);
	if(n >= 1 &&
			s >= (float)n * (1.f - UI_SNAP_UNDER) &&
			s <= (float)n * (1.f + UI_SNAP_OVER)){
		int snap_h = n * (int)UI_REF_SHORT;
		int snap_w = snap_h * 16 / 9;
		if(snap_w <= desk_w * 85 / 100 && snap_h <= desk_h * 85 / 100 &&
				snap_w >= MIN_WINDOW_W && snap_h >= MIN_WINDOW_H){
			w = snap_w;
			h = snap_h;
		}
	}

	*out_w = w;
	*out_h = h;
}

static void check_pick_default_window_size()
{
	int w = 0;
	int h = 0;
	pick_default_window_size(1920, 1080, &w, &h);
	if(w != 1280 || h != 720)
		throw Exception("pick_default_window_size 1080p");
	pick_default_window_size(3840, 2160, &w, &h);
	if(w != 1920 || h != 1080)
		throw Exception("pick_default_window_size 4K");
}

static bool window_is_maximized(magic::Graphics *g)
{
	SDL_Window *win = g ? g->GetWindow() : nullptr;
	if(!win)
		return false;
	return (SDL_GetWindowFlags(win) & SDL_WINDOW_MAXIMIZED) != 0;
}

// [WEB_FRAME_CAP] The web client on a touchscreen: 60 frames a second at most
// by default
static bool touch_page()
{
#ifdef __EMSCRIPTEN__
	const char *t = getenv("BUILDAT_TOUCH");
	return t && t[0] == '1';
#else
	return false;
#endif
}

// Reads the saved preferences into *opt. A missing field keeps its default,
// so a file written by an older build is read by a newer one; a field that is
// present but out of range drops the whole set back to the defaults, because
// a file that has been edited into nonsense is better answered with something
// known than with half of it. The return value is about the window geometry
// alone: it is the one thing that has somewhere else to come from.
static bool load_preferences(int desk_w, int desk_h, app::Options *opt)
{
	json::json_error_t err;
	json::Value o = json::load_file(preferences_path().c_str(), &err);
	if(!o.is_object())
		return false;

	ss_ pref_err;
	const json::Value &jrs = o.get("render_scale");
	const json::Value &jvs = o.get("vsync");
	const json::Value &jmf = o.get("max_fps");
	const json::Value &jwf = o.get("web_idle_fps");
	const json::Value &jms = o.get("multisampling");
	const json::Value &jsv = o.get("sound_volume_db");
	// **The old key, read once** ([VOLUME_LAW]): a `sound_volume` in a
	// file from before is a fader position, 0 to 1. It is turned into
	// the decibels that sound the same and written back on the next
	// save, so nobody's volume jumps on an upgrade. The two cannot be
	// told apart by their values -- 0 is silence on one scale and full
	// on the other -- which is why the key is a new one.
	const json::Value &jsv_old = o.get("sound_volume");
	const json::Value &jsm = o.get("sound_mute");
	const json::Value &jvi = o.get("vibration");
	const json::Value &jmv = o.get("music_volume_db");
	const json::Value &jld = o.get("lan_discovery");
	const json::Value &jus = o.get("ui_size");
	const json::Value &jui = o.get("launch_ui");
	const json::Value &jwa = o.get("web_address_bar");
	const json::Value &jso = o.get("screen_orientation");
	const json::Value &jdu = o.get("default_username");
	const json::Value &jll = o.get("log_level");
	const json::Value &jsl = o.get("server_log_level");
	const json::Value &jps = o.get("page_size");
	const json::Value &jkf = o.get("kit_editor_font");
	const json::Value &jff = o.get("floorplanner_font");
	const json::Value &jkm = o.get("kit_ui_mode");
	const json::Value &jks = o.get("kit_ui_split");
	const json::Value &jfm = o.get("fp_ui_mode");
	const json::Value &jfs = o.get("fp_ui_split");
	const json::Value &jkfs = o.get("kit_fullscreen");
	const json::Value &jkpu = o.get("kit_pause_unfocused");
	const json::Value &jck = o.get("cache_keep");
	const json::Value &jcp = o.get("cache_per_server");
	const json::Value &jlt = o.get("lighting");
	const json::Value &jvc = o.get("voice_chat");
	// Through the same parser as -o, so that the range checks are written
	// once and a hand-edited file is refused the same way a flag is
	ss_ items;
	if(jll.is_integer())
		items += ss_()+(items.empty()?"":",")+"log_level="+itos(jll.as_integer());
	if(jsl.is_integer())
		items += ss_()+(items.empty()?"":",")+"server_log_level="+itos(jsl.as_integer());
	if(jps.is_integer())
		items += ss_()+(items.empty()?"":",")+"page_size="+itos(jps.as_integer());
	if(jkf.is_integer())
		items += ss_()+(items.empty()?"":",")+"kit_editor_font="+itos(jkf.as_integer());
	if(jff.is_integer())
		items += ss_()+(items.empty()?"":",")+"floorplanner_font="+itos(jff.as_integer());
	if(jkm.is_integer())
		items += ss_()+(items.empty()?"":",")+"kit_ui_mode="+itos(jkm.as_integer());
	// (no comma in it: one item)
	if(jks.is_string() && !jks.as_string().empty() &&
			ss_(jks.as_string()).find(',') == ss_::npos)
		items += ss_()+(items.empty()?"":",")+"kit_ui_split="+jks.as_string();
	if(jfm.is_integer())
		items += ss_()+(items.empty()?"":",")+"fp_ui_mode="+itos(jfm.as_integer());
	if(jfs.is_string() && !jfs.as_string().empty() &&
			ss_(jfs.as_string()).find(',') == ss_::npos)
		items += ss_()+(items.empty()?"":",")+"fp_ui_split="+jfs.as_string();
	if(jkfs.is_boolean())
		items += ss_()+(items.empty()?"":",")+"kit_fullscreen="+(jkfs.as_boolean()?"1":"0");
	if(jkpu.is_boolean())
		items += ss_()+(items.empty()?"":",")+"kit_pause_unfocused="+(jkpu.as_boolean()?"1":"0");
	if(jck.is_integer())
		items += ss_()+(items.empty()?"":",")+"cache_keep="+itos(jck.as_integer());
	if(jrs.is_number())
		items += ss_()+(items.empty()?"":",")+"render_scale="+ftos(jrs.as_number());
	else if(jrs.is_string() && jrs.as_string() == "auto")
		items += ss_()+(items.empty()?"":",")+"render_scale=auto";
	if(jvs.is_boolean())
		items += ss_()+(items.empty()?"":",")+"vsync="+(jvs.as_boolean()?"1":"0");
	// (every save writes it, so a page's 200 is the old default, not a choice.
	// simplified: one chosen there is 60 at the next start; 0, no limit, or
	// 144 stands)
	if(jmf.is_integer() && !(touch_page() &&
			jmf.as_integer() == app::Options().graphics.max_fps))
		items += ss_()+(items.empty()?"":",")+"max_fps="+itos(jmf.as_integer());
	if(jwf.is_integer())
		items += ss_()+(items.empty()?"":",")+"web_idle_fps="+itos(jwf.as_integer());
	if(jms.is_integer())
		items += ss_()+(items.empty()?"":",")+"multisampling="+itos(jms.as_integer());
	if(jsv.is_number()){
		items += ss_()+(items.empty()?"":",")+
				"sound_volume_db="+ftos(jsv.as_number());
	} else if(jsv_old.is_number()){
		const double v = jsv_old.as_number();
		double db = app::SOUND_OFF_DB;
		if(v > 0.0){
			db = 20.0 * log10(v);
			// Onto the step grid the settings now move on, to the
			// nearest step: the point is that nobody's volume jumps,
			// and flooring 0.5 -- which is -6.02 dB -- to -9 is a jump
			// down of a third of the gain
			db = std::floor(db / 3.0 + 0.5) * 3.0;
			if(db > 0.0)
				db = 0.0;
			if(db < app::SOUND_OFF_DB)
				db = app::SOUND_OFF_DB;
		}
		log_i(MODULE, "sound_volume %s in the settings is a fader position"
				" and is now %s dB", cs(ftos(v)), cs(ftos(db)));
		items += ss_()+(items.empty()?"":",")+"sound_volume_db="+ftos(db);
	}
	if(jsm.is_boolean())
		items += ss_()+(items.empty()?"":",")+"sound_mute="+(jsm.as_boolean()?"1":"0");
	if(jvi.is_boolean())
		items += ss_()+(items.empty()?"":",")+"vibration="+(jvi.as_boolean()?"1":"0");
	if(jmv.is_number())
		items += ss_()+(items.empty()?"":",")+"music_volume_db="+ftos(jmv.as_number());
	if(jld.is_boolean())
		items += ss_()+(items.empty()?"":",")+"lan_discovery="+(jld.as_boolean()?"1":"0");
	if(jcp.is_boolean())
		items += ss_()+(items.empty()?"":",")+"cache_per_server="+(jcp.as_boolean()?"1":"0");
	if(jus.is_number())
		items += ss_()+(items.empty()?"":",")+"ui_size="+ftos(jus.as_number());
	else if(jus.is_string() && jus.as_string() == "auto")
		items += ss_()+(items.empty()?"":",")+"ui_size=auto";
	if(jui.is_string())
		items += ss_()+(items.empty()?"":",")+"launch_ui="+jui.as_string();
	if(jwa.is_string() && !jwa.as_string().empty())
		items += ss_()+(items.empty()?"":",")+"web_address_bar="+
				jwa.as_string();
	if(jlt.is_string() && !jlt.as_string().empty())
		items += ss_()+(items.empty()?"":",")+"lighting="+jlt.as_string();
	if(jvc.is_string())
		items += ss_()+(items.empty()?"":",")+"voice_chat="+jvc.as_string();
	if(jso.is_string())
		items += ss_()+(items.empty()?"":",")+"screen_orientation="+
				jso.as_string();
	if(jdu.is_string())
		items += ss_()+(items.empty()?"":",")+"default_username="+
				jdu.as_string();
	const json::Value &jfov = o.get("fov");
	if(jfov.is_object()){
		for(json::Iterator it(jfov); it.valid(); it.next()){
			if(it.value().is_integer())
				items += ss_()+(items.empty()?"":",")+"fov."+it.key()+"="+
						itos(it.value().as_integer());
		}
	}
	if(!items.empty()){
		app::Options parsed = *opt;
		if(!app::parse_preference_options(items, &parsed, &pref_err))
			log_w(MODULE, "%s: %s; using defaults",
					cs(preferences_path()), cs(pref_err));
		else
			*opt = parsed;
	}

	// -w said what the size is, so the file does not get to
	if(opt->graphics.size_forced)
		return true;
	const json::Value &jw = o.get("width");
	const json::Value &jh = o.get("height");
	if(!jw.is_integer() || !jh.is_integer())
		return false;
	int rw = (int)jw.as_integer();
	int rh = (int)jh.as_integer();
	if(rw < MIN_WINDOW_W || rh < MIN_WINDOW_H || rw > desk_w || rh > desk_h)
		return false;
	opt->graphics.window_w = rw;
	opt->graphics.window_h = rh;
	const json::Value &jm = o.get("maximized");
	const json::Value &jf = o.get("fullscreen");
	opt->graphics.maximized = jm.is_boolean() && jm.as_boolean();
	opt->graphics.fullscreen = jf.is_boolean() && jf.as_boolean();
	return true;
}

// **The cache collected** ([CACHE_GC], user 2026-11-03): at the start, at
// most once a day (<cache>/cache_sweep holds when it last ran), a thread
// removes what has not been used for cache_keep days from the directories
// that are only cache, each file's modification time its last use (a hit
// sets it). Never anything else: installed_games, the logs, the shared
// rccpp_build (the archive's prebuilt modules, which a box reads and cannot
// mark used, and a client without a compiler cannot build again). A file
// gone under another process is a miss, fetched or built again.
// simplified: no size limit (the user's call); a client that exits
// mid-sweep leaves the rest to the next day's
static struct CacheSweep {
	std::atomic<bool> stop{false};
	std::thread thread;
	// At the process's exit too, which does not always destroy the app
	~CacheSweep()
	{
		stop = true;
		if(thread.joinable())
			thread.join();
	}
} g_cache_sweep;
static void start_cache_sweep(const ss_ &cache, int keep_days)
{
	const int64_t now = time(nullptr);
	const ss_ stamp = cache+"/cache_sweep";
	std::ifstream f(stamp);
	int64_t last = 0;
	if(keep_days <= 0 || ((f >> last) && last <= now && now - last < 86400))
		return;
	interface::fs::write_file(stamp, std::to_string(now)+"\n");
	g_cache_sweep.thread = std::thread([cache, keep_days, now](){
		const int64_t before = now - (int64_t)keep_days * 86400;
		sv_<ss_> dirs = {"remote", "luanti_media", "luanti_res",
				"luanti_client", "scripted", "tmp", "wasm2c"};
		// The boxed apps' own builds and the compiler's temporary files
		for(const auto &n : interface::fs::list_directory(cache+"/apps")){
			if(!n.is_directory)
				continue;
			dirs.push_back("apps/"+n.name+"/rccpp_build");
			dirs.push_back("apps/"+n.name+"/tmp");
		}
		size_t removed = 0;
		for(const ss_ &d : dirs)
			removed += interface::fs::remove_older(cache+"/"+d, before,
					&g_cache_sweep.stop);
		// [CACHE_PER_SERVER] A server's list keeps only what is still in
		// the store; one unused past cache_keep went above, as any file.
		// simplified: a list rewritten here counts as used today, so one
		// whose files keep expiring stays until none does; and an append
		// by a client connecting meanwhile may be lost (that file is then
		// asked for once more)
		const ss_ remote = cache+"/remote";
		for(const auto &n : interface::fs::list_directory(remote+"/servers")){
			if(n.is_directory || g_cache_sweep.stop)
				continue;
			const ss_ list = remote+"/servers/"+n.name;
			std::ifstream f(list);
			ss_ kept;
			bool dropped = false;
			for(ss_ line; std::getline(f, line);){
				if(line.size() == 40 &&
						line.find_first_not_of("0123456789abcdef") ==
						ss_::npos &&
						interface::fs::path_exists(remote+"/"+line))
					kept += line+"\n";
				else
					dropped = true;
			}
			f.close();
			if(dropped)
				interface::fs::write_file(list, kept);
		}
		if(!g_cache_sweep.stop)
			log_i(MODULE, "Cache sweep: %zu files unused for over %i days "
					"removed", removed, keep_days);
	});
}

static void save_preferences(const app::Options &opt)
{
	// Nothing that came from the command line is remembered: -o's
	// preferences, a -c run's whole set of them, and -w's size -- the rest
	// of a -w run's are, since the web page always gives -w, and the
	// window's are then what the file had
	if(opt.preferences_disabled || !opt.preference_overrides.empty())
		return;
	json::Value o = json::object();
	if(opt.graphics.size_forced){
		json::json_error_t err;
		json::Value old = json::load_file(preferences_path().c_str(), &err);
		if(old.is_object()){
			for(const char *k : {"width", "height", "maximized", "fullscreen"}){
				if(!old.get(k).is_undefined())
					o.set(k, old.get(k));
			}
		}
	} else {
		if(opt.graphics.window_w < MIN_WINDOW_W ||
				opt.graphics.window_h < MIN_WINDOW_H)
			return;
		o.set("width", opt.graphics.window_w);
		o.set("height", opt.graphics.window_h);
		o.set("maximized", opt.graphics.maximized);
		o.set("fullscreen", opt.graphics.fullscreen);
	}
	if(opt.graphics.render_scale_auto)
		o.set("render_scale", "auto");
	else
		o.set("render_scale", opt.graphics.render_scale);
	o.set("vsync", opt.graphics.vsync);
	o.set("max_fps", opt.graphics.max_fps);
	o.set("web_idle_fps", opt.graphics.web_idle_fps);
	if(!opt.graphics.web_address_bar.empty())
		o.set("web_address_bar", opt.graphics.web_address_bar);
	o.set("screen_orientation", opt.graphics.screen_orientation);
	o.set("multisampling", opt.graphics.multisampling);
	o.set("sound_volume_db", opt.sound_volume_db);
	o.set("sound_mute", opt.sound_mute);
	o.set("vibration", opt.vibration);
	o.set("music_volume_db", opt.music_volume_db);
	o.set("lan_discovery", opt.lan_discovery);
	if(opt.ui_size_auto)
		o.set("ui_size", "auto");
	else
		o.set("ui_size", opt.ui_size);
	o.set("log_level", opt.log_level);
	o.set("server_log_level", opt.server_log_level);
	o.set("launch_ui", opt.launch_ui);
	o.set("default_username", opt.default_username);
	o.set("page_size", opt.page_size);
	o.set("kit_editor_font", opt.kit_editor_font);
	o.set("floorplanner_font", opt.floorplanner_font);
	o.set("kit_ui_mode", opt.kit_ui_mode);
	if(!opt.kit_ui_split.empty())
		o.set("kit_ui_split", opt.kit_ui_split);
	o.set("fp_ui_mode", opt.fp_ui_mode);
	if(!opt.fp_ui_split.empty())
		o.set("fp_ui_split", opt.fp_ui_split);
	o.set("kit_fullscreen", opt.kit_fullscreen);
	o.set("kit_pause_unfocused", opt.kit_pause_unfocused);
	o.set("cache_keep", opt.cache_keep);
	o.set("cache_per_server", opt.cache_per_server);
	if(!opt.lighting.empty())
		o.set("lighting", opt.lighting);
	o.set("voice_chat", opt.voice_chat);
	if(!opt.fov.empty()){
		json::Value f = json::object();
		for(auto &kv : opt.fov)
			f.set(kv.first.c_str(), kv.second);
		o.set("fov", f);
	}
	o.save_file(preferences_path().c_str());
}

// **Whether the GPU is the CPU** (SwiftShader, llvmpipe, softpipe,
// Microsoft's basic renderer): by the GL renderer's name natively and by
// WebGL's unmasked one on the web (Chrome gives it; a browser that does not
// reads as a GPU). Asked once a GL context is up; until then false and
// asked again.
static bool soft_gl()
{
	static int known = -1;
	if(known >= 0)
		return known;
#ifdef __EMSCRIPTEN__
	known = EM_ASM_INT({
		try {
			var gl = document.createElement('canvas').getContext('webgl');
			var info = gl && gl.getExtension('WEBGL_debug_renderer_info');
			var name = info ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : '';
			var lose = gl && gl.getExtension('WEBGL_lose_context');
			if(lose)
				lose.loseContext();
			return /swiftshader|llvmpipe|softpipe|basic render|software/i.test(name)
					? 1 : 0;
		} catch(e){}
		return 0;
	});
#else
	typedef const unsigned char *(*GetString)(unsigned int);
	GetString gs = (GetString)SDL_GL_GetProcAddress("glGetString");
	const char *r = gs ? (const char*)gs(0x1F01) : nullptr; // GL_RENDERER
	if(!r)
		return false;
	ss_ name = r;
	std::transform(name.begin(), name.end(), name.begin(), ::tolower);
	known = 0;
	for(const char *w : {"swiftshader", "llvmpipe", "softpipe",
			"basic render", "software"})
		if(name.find(w) != ss_::npos)
			known = 1;
#endif
	return known;
}

// What render_scale "auto" is: natively 1, the bypass
static float auto_render_scale()
{
#ifdef __EMSCRIPTEN__
	// **The web's render scale default** (user, 2026-09-30): a browser is
	// not a performance setup. The 3D gets about a 1080p frame's pixels
	// (2.1 M) of the page's canvas, a screen of over 3000 device pixels on
	// a side (4K) half at most, and a GPU that is the CPU (SwiftShader,
	// llvmpipe, Microsoft's basic renderer) half at most too; rounded down
	// to a step the settings offer. Only while render_scale is "auto".
	return (float)EM_ASM_DOUBLE({
		var dpr = window.devicePixelRatio || 1;
		var s = Math.min(1, Math.sqrt(2.1e6 /
				(window.innerWidth * window.innerHeight * dpr * dpr)));
		if(Math.max(screen.width, screen.height) * dpr > 3000)
			s = Math.min(s, 0.5);
		if($0)
			s = Math.min(s, 0.5);
		// (no [a, b] here: a comma outside parentheses splits the macro)
		var steps = '1 0.75 0.67 0.5 0.33 0.25'.split(' ');
		for(var i = 0; i < steps.length; i++){
			if(+steps[i] <= s + 0.001)
				return +steps[i];
		}
		return 0.25;
	}, soft_gl());
#else
	return 1.0f;
#endif
}

// A render scale of "auto" made a number, for now: at the start, on a
// resize and when the setting is chosen
static void settle_render_scale(app::Options *opt)
{
	if(opt->graphics.render_scale_auto)
		opt->graphics.render_scale = auto_render_scale();
}

static void resolve_preferences(app::Options *opt)
{
	int desk_w = 0;
	int desk_h = 0;
	if(!desktop_size(&desk_w, &desk_h)){
		desk_w = 1920;
		desk_h = 1080;
	}
	// -w says what the size is, so nothing else has to; -c reads no file at
	// all, and then the size can only come from the default
	bool size_ok = opt->graphics.size_forced;
	if(touch_page())
		opt->graphics.max_fps = 60;
	if(!opt->preferences_disabled && load_preferences(desk_w, desk_h, opt)){
		size_ok = true;
		if(!g_client_config.get<bool>("log_level_given"))
			log_set_max_level(opt->log_level);
		g_server_log_level_pref = opt->server_log_level;
	}
	if(!size_ok)
		pick_default_window_size(desk_w, desk_h,
				&opt->graphics.window_w, &opt->graphics.window_h);
}
