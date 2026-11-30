// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [KIT_CPP_SPLIT] Kit's agents (MCP, [KIT_AGENTS]) and their playtest
// recording ([KIT_PLAYTEST_REC]), out of kit.cpp: module.h declares these
#include "kit/module.h"

namespace kit {

	// The stored sessions' sizes and the next id, read once
	void Module::rec_load()
	{
		storage::Store *st = rec_store();
		if(m_rec_loaded || !st)
			return;
		m_rec_loaded = true;
		ss_ v;
		if(st->get("next", v))
			m_rec_next = std::max<int64_t>(1, atoll(v.c_str()));
		for(const ss_ &k : st->list("")){
			if(k.size() < 10 || k[1] != '/')
				continue;
			ss_ d;
			st->get(k, d);
			m_rec_bytes[atoll(k.substr(2, 8).c_str())] += d.size() + k.size();
		}
	}

	// A session's rows gone from the store
	void Module::rec_drop(int64_t id, const char *why)
	{
		storage::Store *st = rec_store();
		if(!st)
			return;
		st->batch([&](){
			for(const char *p : {"h", "r", "p"})
				for(const ss_ &k : st->list(rec_key(p, id)))
					st->remove(k);
		});
		log_i(MODULE, "Playtest session %lld dropped: %s", (long long)id, why);
		m_rec_bytes.erase(id);
	}

	bool Module::rec_live(int64_t id)
	{
		for(auto &r : m_recs)
			if(r.second.id == id)
				return true;
		return false;
	}

	// The game's store within its cap and its days: the oldest sessions
	// dropped (never a live one nor the newest); live ones over it alone
	// stop recording
	void Module::rec_trim()
	{
		storage::Store *st = rec_store();
		if(!st)
			return;
		const int64_t now_s = interface::os::time_us() / 1000000;
		sv_<int64_t> old;
		for(auto &b : m_rec_bytes){
			ss_ h;
			if(!rec_live(b.first) && st->get(rec_key("h", b.first), h) &&
					json::jint(json::load_string(h.c_str()), "start") <
					now_s - REC_DAYS_S)
				old.push_back(b.first);
		}
		for(int64_t id : old)
			rec_drop(id, "older than 7 days");
		const int64_t cap = rec_cap();
		auto total = [&](){
			int64_t n = 0;
			for(auto &b : m_rec_bytes)
				n += b.second;
			return n;
		};
		// (the newest kept: a session alone past the cap stopped growing
		// as it went past it, and is not lost whole at its end)
		const int64_t newest = m_rec_bytes.empty() ? 0 :
				m_rec_bytes.rbegin()->first;
		for(auto it = m_rec_bytes.begin(); it != m_rec_bytes.end() &&
				total() > cap;){
			const int64_t id = (it++)->first;
			if(!rec_live(id) && id != newest)
				rec_drop(id, ("past the cap of "+itos(cap)+" bytes").c_str());
		}
		if(total() > cap)
			for(auto &r : m_recs)
				if(!r.second.full){
					r.second.full = true;
					log_i(MODULE, "Playtest session %lld (%s) stops: past the cap "
							"of %lld bytes", (long long)r.second.id,
							cs(r.second.player), (long long)cap);
				}
	}

	// A row; one of the same key within window_us of its first adds to its n
	void Module::rec_add(Rec &r, json::Value row, const ss_ &key,
			int64_t window_us)
	{
		const int64_t now = interface::os::time_us();
		if(!key.empty()){
			auto m = r.merge.find(key);
			if(m != r.merge.end() && m->second.first < r.rows.size() &&
					now - m->second.second < window_us){
				json::Value &was = r.rows[m->second.first];
				was.set("n", json::jint(was, "n", 1) + 1);
				return;
			}
		}
		if(r.full && jstr(row, "kind") != "session")
			return;
		const ss_ kind = jstr(row, "kind");
		json::Value o = json::object();
		o.set("t", rec_t(r));
		o.set("kind", kind);
		for(json::Iterator it(row); it; ++it)
			if(it.key() != "kind")
				o.set(it.key(), *it);
		if(kind == "mark")
			r.head.set("marks", json::jint(r.head, "marks") + 1);
		if(kind == "error")
			r.head.set("errors", json::jint(r.head, "errors") + 1);
		if(!key.empty())
			r.merge[key] = std::make_pair(r.rows.size(), now);
		r.rows.push_back(o);
	}

	// Its rows since the last flush stored, and its head
	void Module::rec_flush(Rec &r)
	{
		storage::Store *st = rec_store();
		if(!st)
			return;
		rec_load();
		r.flushed = interface::os::time_us();
		ss_ chunk;
		for(const json::Value &row : r.rows)
			chunk += row.stringify()+"\n";
		r.rows.clear();
		r.merge.clear();
		json::Value h = r.head.deepcopy();
		h.set("id", r.id);
		h.set("player", r.player);
		h.set("start", r.t0 / 1000000);
		h.set("length", rec_t(r));
		json::Value sc = json::array();
		for(const ss_ &s : r.scenes)
			sc.append(s);
		h.set("scenes", sc);
		auto median = [](sv_<double> f){
			std::sort(f.begin(), f.end());
			return f[f.size() / 2];
		};
		if(!r.fps.empty())
			h.set("fps", median(r.fps));
		// [KIT_PLAYTEST_REC_2]
		if(!r.draws.empty()){
			h.set("draws", median(r.draws));
			h.set("tris", median(r.tris));
			h.set("kit_ms", median(r.kit_ms));
		}
		if(r.idle_known)
			h.set("idle_s", round1(r.idle_s));
		const ss_ hk = rec_key("h", r.id), hs = h.stringify();
		ss_ was;
		st->get(hk, was);
		char ck[48];
		snprintf(ck, sizeof ck, "%s/%06lld", rec_key("r", r.id).c_str(),
				(long long)r.chunks);
		st->batch([&](){
			if(!chunk.empty())
				st->set(ck, chunk);
			st->set(hk, hs);
			st->set("next", itos(m_rec_next));
		});
		int64_t &b = m_rec_bytes[r.id];
		if(!chunk.empty()){
			r.chunks++;
			b += chunk.size() + strlen(ck);
		}
		b += (int64_t)hs.size() - (int64_t)was.size() + (was.empty() ? hk.size() : 0);
		rec_trim();
	}

	// The body's place and scene (in its session's scope)
	bool Module::rec_body(size_t peer, double pos[3], ss_ &scene)
	{
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end())
			return false;
		scene = pi->second.scene;
		auto bi = m_bodies.find(peer);
		const json::Value &bp = bi != m_bodies.end() ?
				bi->second.state.get("pos") : json::Value();
		for(int k = 0; k < 3; k++)
			pos[k] = bp.is_array() && bp.size() == 3 && bp.at(k).is_number() ?
					bp.at(k).as_number() : pi->second.pos[k];
		return true;
	}

	// Each round's tick: its builders' recordings started, their places
	void Module::rec_round()
	{
		const int64_t now = interface::os::time_us();
		for(auto &pp : m_peers){
			const size_t peer = pp.first;
			const Peer &p = pp.second;
			auto ri = m_recs.find(peer);
			if(ri == m_recs.end()){
				if(p.name.empty() || !p.player || p.still || peer == m_cam.peer ||
						agent_of(peer) || now < m_rec_later[peer] || !rec_store())
					continue;
				if(!can_edit_u(peer)){
					m_rec_later[peer] = now + 5000000;
					continue;
				}
				rec_load();
				Rec &r = m_recs[peer];
				r.id = m_rec_next++;
				r.t0 = r.flushed = now;
				r.player = p.name;
				json::Value row = json::object();
				row.set("kind", "session");
				row.set("what", "start");
				row.set("player", p.name);
				row.set("scene", p.scene);
				rec_add(r, row);
				log_i(MODULE, "Playtest session %lld: %s's play recorded",
						(long long)r.id, cs(p.name));
				network::access(m_server, [&](network::Interface *i){
					i->send(peer, "kit:rec", "1");
				});
				ri = m_recs.find(peer);
			}
			Rec &r = ri->second;
			r.session = m_active;
			r.by = "player:"+itos(p.player);
			// In the tools: no places (an event at each change)
			if(p.editing != r.editing){
				r.editing = p.editing;
				json::Value e = json::object();
				e.set("kind", "event");
				e.set("what", "edit");
				e.set("on", p.editing);
				rec_add(r, e);
			}
			if(p.editing || now - r.sampled < 1000000)
				continue;
			const double dt = r.sampled ? (now - r.sampled) / 1e6 : 1;
			r.sampled = now;
			double pos[3];
			ss_ scene;
			if(!rec_body(peer, pos, scene))
				continue;
			double d2 = 0;
			for(int k = 0; k < 3; k++)
				d2 += (pos[k] - r.pos[k]) * (pos[k] - r.pos[k]);
			const bool moved = !r.has_pos || d2 > 0.0025 || scene != r.scene;
			if(r.has_pos && scene != r.scene){
				json::Value e = json::object();
				e.set("kind", "event");
				e.set("what", "scene");
				e.set("from", r.scene);
				e.set("to", scene);
				rec_add(r, e);
			}
			const double speed = r.has_pos ? std::sqrt(d2) / dt : 0;
			for(int k = 0; k < 3; k++)
				r.pos[k] = pos[k];
			r.has_pos = true;
			r.scene = scene;
			r.scenes.insert(scene);
			if(!moved && now - r.written < 10000000)
				continue;
			r.written = now;
			json::Value row = json::object();
			row.set("kind", "pos");
			row.set("pos", vec1(pos));
			row.set("speed", round1(speed));
			row.set("scene", scene);
			rec_add(r, row);
		}
	}

	// The server's tick: its gaps measured, the recordings flushed
	void Module::rec_tick(int64_t t0)
	{
		if(m_rec_gap_last){
			const double g = (t0 - m_rec_gap_last) / 1e3;
			m_rec_gap_sum += g;
			m_rec_gap_max = std::max(m_rec_gap_max, g);
			m_rec_gap_n++;
		}
		m_rec_gap_last = t0;
		if(t0 - m_rec_gap_since >= 5000000){
			m_rec_gap_mean_was = m_rec_gap_n ? m_rec_gap_sum / m_rec_gap_n : 0;
			m_rec_gap_max_was = m_rec_gap_max;
			m_rec_gap_sum = m_rec_gap_max = 0;
			m_rec_gap_n = 0;
			m_rec_gap_since = t0;
		}
		for(auto &r : m_recs)
			if(t0 - r.second.flushed >= 10000000)
				rec_flush(r.second);
	}

	// Their connection's end: the session's
	void Module::rec_end(size_t peer)
	{
		m_rec_later.erase(peer);
		auto ri = m_recs.find(peer);
		if(ri == m_recs.end())
			return;
		json::Value row = json::object();
		row.set("kind", "session");
		row.set("what", "end");
		rec_add(ri->second, row);
		const Rec r = ri->second;
		m_recs.erase(ri);
		Rec last = r;
		rec_flush(last);
		log_i(MODULE, "Playtest session %lld (%s) ended, %s s", (long long)r.id,
				cs(r.player), cs(ftos1(rec_t(r))));
	}

	// [KIT_PLAYTEST_REC_2] A head's client: "Firefox 145, Windows NT 10.0,
	// ANGLE (...) (GLES3)", what it has of them
	ss_ Module::rec_client_text(const json::Value &h)
	{
		ss_ s;
		for(const char *k : {"browser", "os", "renderer"})
			if(!jstr(h, k).empty())
				s += (s.empty() ? "" : ", ")+jstr(h, k);
		if(!jstr(h, "api").empty())
			s += (s.empty() ? "" : " ")+("("+jstr(h, "api")+")");
		return s.empty() ? "an unnamed GPU" : s;
	}

	// An output emitted by `by` in this round
	void Module::rec_emit(const ss_ &by, const Entity &e, const ss_ &output,
			const json::Value &value)
	{
		for(auto &rp : m_recs){
			Rec &r = rp.second;
			if(r.by != by || r.session != m_active)
				continue;
			json::Value row = json::object();
			row.set("kind", "event");
			row.set("what", "emit");
			row.set("entity", (int64_t)e.id);
			if(!e.name.empty())
				row.set("name", e.name);
			row.set("output", output);
			const ss_ v = value.stringify();
			if(!value.is_null())
				row.set("value", v.size() <= 200 ? value : json::Value(v.substr(0,
						200)));
			rec_add(r, row, "emit:"+itos(e.id)+":"+output, 1000000);
		}
	}

	// An error: to peer's recording, or (peer 0) every one in this round
	void Module::rec_error(size_t peer, const ss_ &what, uint64_t entity,
			const ss_ &type, const ss_ &handler, const ss_ &error)
	{
		json::Value row = json::object();
		row.set("kind", "error");
		row.set("what", what);
		if(entity)
			row.set("entity", (int64_t)entity);
		row.set("type", type);
		if(!handler.empty())
			row.set("handler", handler);
		row.set("error", cut_utf8(error, 300));
		const ss_ key = "err:"+what+":"+itos(entity)+":"+handler;
		for(auto &rp : m_recs)
			if(peer ? rp.first == peer : rp.second.session == m_active)
				rec_add(rp.second, row, key, 10000000);
	}

	// "kit:rec" from a recorded client: {kind: "client", platform, screen,
	// input, ...} once, {kind: "perf", fps, fps5, worst_ms, worst_at, frames,
	// ...} every 5 s. [KIT_PLAYTEST_REC_2] The client's: renderer, api, os,
	// browser (texts), msaa, vsync, max_fps, mesh_threads, memory_mb,
	// render_scale, ui_scale; a perf row's idle_s (its frames left out of
	// the figures), draws, tris, kit_ms (means a frame), render (w, h); a
	// perf row of idle time alone has no fps. Each checked alone: a number
	// clamped, a text cut and its control characters made spaces, one
	// missing or of another type left out
	void Module::on_rec(const network::Packet &packet)
	{
		Rec *r = rec_of(packet.sender);
		const json::Value j = packet.data.size() <= 2048 ?
				json::load_string(packet.data.c_str()) : json::null();
		if(!r || !j.is_object())
			return;
		auto num = [&](const char *k, double lo, double hi){
			const json::Value &v = j.get(k);
			return v.is_number() && v.as_number() >= lo && v.as_number() <= hi ?
					round1(v.as_number()) : NAN;
		};
		auto clamped = [&](const char *k, double lo, double hi){
			const json::Value &v = j.get(k);
			return v.is_number() && !std::isnan(v.as_number()) ?
					std::max(lo, std::min(hi, v.as_number())) : NAN;
		};
		auto text = [&](const char *k, size_t n){
			ss_ t;
			for(char c : cut_utf8(jstr(j, k), n))
				t += (unsigned char)c < 32 ? ' ' : c;
			return t;
		};
		const ss_ kind = jstr(j, "kind");
		const int64_t now = interface::os::time_us();
		if(kind == "client"){
			const ss_ pl = jstr(j, "platform"), in = jstr(j, "input");
			const json::Value &s = j.get("screen");
			if((pl != "native" && pl != "web") || (in != "touch" &&
					in != "keyboard/mouse") || !s.is_array() || s.size() != 2 ||
					!s.at(0u).is_number() || !s.at(1u).is_number())
				return;
			json::Value scr = json::array();
			for(unsigned k = 0; k < 2; k++)
				scr.append((int64_t)std::max(0.0, std::min(65535.0,
						s.at(k).as_number())));
			for(const char *k : {"platform", "input"})
				r->head.set(k, jstr(j, k));
			r->head.set("screen", scr);
			// (the start's row while it is not stored yet)
			json::Value *at = !r->rows.empty() && jstr(r->rows[0], "what") ==
					"start" ? &r->rows[0] : nullptr;
			json::Value row = json::object();
			row.set("kind", "session");
			row.set("what", "client");
			json::Value &o = at ? *at : row;
			o.set("platform", pl);
			o.set("screen", scr);
			o.set("input", in);
			// [KIT_PLAYTEST_REC_2] what decides a frame's cost
			static const std::pair<const char*, size_t> TEXTS[] = {
				{"renderer", 160}, {"api", 16}, {"os", 80}, {"browser", 60}};
			for(const auto &tk : TEXTS){
				const ss_ t = text(tk.first, tk.second);
				if(!t.empty()){
					o.set(tk.first, t);
					r->head.set(tk.first, t);
				}
			}
			static const struct { const char *k; double lo, hi; bool whole; }
				NUMS[] = {{"msaa", 1, 16, true}, {"max_fps", 0, 1000, true},
					{"mesh_threads", 0, 64, true}, {"memory_mb", 0, 1 << 24, true},
					{"render_scale", 0.05, 4, false}, {"ui_scale", 0.1, 8, false}};
			for(const auto &nk : NUMS){
				const double v = clamped(nk.k, nk.lo, nk.hi);
				if(!std::isnan(v))
					o.set(nk.k, nk.whole ? json::Value((int64_t)v) :
							json::Value(std::round(v * 100) / 100));
			}
			if(j.get("vsync").is_boolean())
				o.set("vsync", j.get("vsync").as_boolean());
			if(!at)
				rec_add(*r, row);
			log_i(MODULE, "Playtest session %lld: %s's client: %s, %lldx%lld, %s",
					(long long)r->id, cs(r->player), cs(pl),
					(long long)scr.at(0u).as_number(), (long long)scr.at(1u).as_number(),
					cs(in));
			log_i(MODULE, "Playtest session %lld: %s's client runs on %s", (long long)
					r->id, cs(r->player), cs(rec_client_text(r->head)));
		} else if(kind == "perf" && now - r->perf_at > 2000000){
			const double fps = num("fps", 0, 10000), fps5 = num("fps5", 0, 10000),
					worst = num("worst_ms", 0, 600000),
					idle = clamped("idle_s", 0, 600);
			const bool figures = !std::isnan(fps) && !std::isnan(fps5) &&
					!std::isnan(worst);
			// (idle time alone: a row with no figures)
			if(!figures && !(idle > 0))
				return;
			r->perf_at = now;
			json::Value row = json::object();
			row.set("kind", "perf");
			// [KIT_PLAYTEST_REC_2] the frames at the idle rate left out
			const json::Value &rs = j.get("render");
			if(rs.is_array() && rs.size() == 2 && rs.at(0u).is_number() &&
					rs.at(1u).is_number()){
				json::Value wh = json::array();
				for(unsigned k = 0; k < 2; k++)
					wh.append((int64_t)std::max(0.0, std::min(65535.0,
							rs.at(k).as_number())));
				row.set("render", wh);
				r->head.set("render", wh);
				r->idle_known = true;
			}
			if(idle > 0){
				row.set("idle_s", round1(idle));
				r->idle_s += idle;
			}
			if(!figures){
				row.set("tick_ms", round1(m_rec_gap_mean_was));
				row.set("tick_max_ms", round1(m_rec_gap_max_was));
				rec_add(*r, row);
				return;
			}
			row.set("fps", fps);
			row.set("fps5", fps5);
			row.set("worst_ms", worst);
			const double draws = clamped("draws", 0, 1e6),
					tris = clamped("tris", 0, 1e9), kms = clamped("kit_ms", 0, 1e4);
			if(!std::isnan(draws) && !std::isnan(tris) && !std::isnan(kms)){
				row.set("draws", (int64_t)std::round(draws));
				row.set("tris", (int64_t)std::round(tris));
				row.set("kit_ms", std::round(kms * 100) / 100);
				r->draws.push_back(std::round(draws));
				r->tris.push_back(std::round(tris));
				r->kit_ms.push_back(std::round(kms * 100) / 100);
			}
			const json::Value &wa = j.get("worst_at");
			if(wa.is_array() && wa.size() == 3 && wa.at(0u).is_number() &&
					wa.at(1u).is_number() && wa.at(2u).is_number()){
				double p[3];
				for(unsigned k = 0; k < 3; k++)
					p[k] = std::max(-MAX_COORD, std::min(MAX_COORD,
							wa.at(k).as_number()));
				row.set("worst_at", vec1(p));
			}
			row.set("frames", (int64_t)std::max(0.0, num("frames", 0, 1e6)));
			row.set("tick_ms", round1(m_rec_gap_mean_was));
			row.set("tick_max_ms", round1(m_rec_gap_max_was));
			r->fps.push_back(fps);
			rec_add(*r, row);
		}
	}

	// "kit:mark" from a recorded client: "<{note}>\n<PNG>" (or no PNG): the
	// note, where its body is and the picture (REC_PICTURE_MAX bytes, 1024x768
	// at most, decoded and made anew)
	void Module::on_mark(const network::Packet &packet)
	{
		const size_t peer = packet.sender;
		Rec *r = rec_of(peer);
		const int64_t now = interface::os::time_us();
		if(!r || now - r->mark_at < 2000000 || r->pictures >= 50 || r->full){
			if(peer_logs(peer))
				log_i(MODULE, "A mark from peer %zu refused: not recorded, too "
						"soon, 50 already or past the cap", peer);
			return;
		}
		r->mark_at = now;
		const ss_ &d = packet.data;
		const size_t nl = d.find('\n');
		const json::Value j = nl != ss_::npos && nl <= 4096 ?
				json::load_string(d.substr(0, nl).c_str()) : json::null();
		ss_ note;
		for(char c : cut_utf8(jstr(j, "note"), 500))
			note += (unsigned char)c < 32 ? ' ' : c;
		json::Value row = json::object();
		row.set("kind", "mark");
		row.set("note", note);
		{
			SessionScope sc(*this, session_of_peer(peer));
			double pos[3];
			ss_ scene;
			if(rec_body(peer, pos, scene)){
				row.set("pos", vec1(pos));
				row.set("scene", scene);
			}
		}
		const ss_ body = nl == ss_::npos ? ss_() : d.substr(nl + 1);
		ss_ png, why;
		int w = 0, h = 0;
		if(body.empty())
			why = "none sent";
		else if(body.size() > REC_PICTURE_MAX || body.size() < 33 ||
				body.compare(0, 8, "\x89PNG\r\n\x1a\n", 8) != 0)
			why = "not a PNG within "+itos(REC_PICTURE_MAX >> 10)+" KiB";
		else
			main_context::access(m_server, [&](main_context::Interface *imc){
				magic::Image img(imc->get_context());
				magic::MemoryBuffer in(body.data(), (unsigned)body.size());
				if(!img.Load(in) || img.IsCompressed() || img.GetWidth() > 1024 ||
						img.GetHeight() > 768)
					return;
				magic::VectorBuffer buf;
				if(img.Save(buf))
					png.assign((const char*)buf.GetData(), buf.GetSize());
				w = img.GetWidth();
				h = img.GetHeight();
			});
		if(png.empty() && why.empty())
			why = "did not decode (1024x768 at most)";
		storage::Store *st = rec_store();
		if(!png.empty() && st){
			const ss_ k = rec_key("p", r->id)+"/"+itos(r->pictures);
			st->set(k, png);
			m_rec_bytes[r->id] += png.size() + k.size();
			json::Value sz = json::array();
			sz.append(w);
			sz.append(h);
			row.set("picture", r->pictures++);
			row.set("size", sz);
		} else {
			row.set("picture", json::null());
			row.set("picture_why", why);
		}
		rec_add(*r, row);
		log_i(MODULE, "Playtest session %lld: %s marked a moment (%zu bytes of "
				"note, %s)", (long long)r->id, cs(r->player), note.size(),
				png.empty() ? cs("no picture: "+why) : cs("a picture "+itos(w)+"x"+
				itos(h)+", "+itos(png.size())+" bytes"));
		rec_flush(*r);
	}

	void Module::history(const ss_ &by, const ss_ &what)
	{
		if(m_batch)
			return;
		const int64_t t = time(nullptr);
		const ss_ where = session_where(m_active), w = cut_utf8(what, 300);
		if(!m_history.empty()){
			Change1 &l = m_history.back();
			if(l.by == by && l.what == w && l.where == where && t - l.t < 60){
				l.t = t;
				l.times++;
				return;
			}
		}
		Change1 c;
		c.t = t;
		c.by = by;
		c.what = w;
		c.where = where;
		m_history.push_back(c);
		while(m_history.size() > HISTORY_MAX)
			m_history.pop_front();
	}

	ss_ Module::utc_text(int64_t t)
	{
		char s[32] = "";
		const struct tm tmv = interface::os::utc_tm(t);
		strftime(s, sizeof s, "%Y-%m-%dT%H:%M:%SZ", &tmv);
		return s;
	}

	// get_history {since, limit}
	ss_ Module::agent_history(const json::Value &a, bool &failed)
	{
		// (as text: the entries' times sort as they read)
		ss_ since;
		const json::Value &sv = a.get("since"), &lv = a.get("limit");
		if(sv.is_number() && std::fabs(sv.as_number()) < 1e11)
			since = utc_text((int64_t)sv.as_number());
		else if(sv.is_string() && sv.as_string().size() >= 4 &&
				isdigit((unsigned char)sv.as_string()[0]))
			since = sv.as_string();
		else if(!sv.is_undefined()){
			failed = true;
			return "since: a time as the entries' (2026-11-17T10:00:00Z, or "
					"its start: 2026-11-17T10) or seconds since 1970";
		}
		const int64_t limit = lv.is_number() ? std::max<int64_t>(1,
				std::min<int64_t>(200, (int64_t)lv.as_number())) : 50;
		json::Value out = json::array();
		size_t first = m_history.size();
		while(first > 0 && (int64_t)(m_history.size() - first) < limit &&
				utc_text(m_history[first - 1].t) >= since)
			first--;
		for(size_t i = first; i < m_history.size(); i++){
			const Change1 &c = m_history[i];
			json::Value o = json::object();
			o.set("time", utc_text(c.t));
			o.set("by", c.by);
			o.set("what", c.what);
			o.set("where", c.where);
			if(c.times > 1)
				o.set("times", c.times);
			out.append(o);
		}
		return out.stringify();
	}

	const sv_<Module::AgentTool> &Module::agent_tools()
	{
		static const sv_<AgentTool> t = {
			{"get_state", "=state", "The composition as built: each authored "
				"entity's id, parent, name, position (x, y, z; y up, 1 per cell) "
				"and components (type, params, links to other entities' inputs; "
				"a scene's kit/environment's overrides: those set on it, "
				"inherited: the rest's values from above), its comments "
				"(builders' notes); whether the round is Running, and then each "
				"component's state; round: its state (Running, "
				"Ended), who started it, its phase (ended or playing; with a "
				"kit/lobby, each player's: lobby, playing or over), bodies (each "
				"player's body's c:body_var values, keyed by its by); your scene "
				"and the scenes; scenes_from: where each scene's kit/controls, "
				"kit/game_rules and kit/environment come from (own, the scene it "
				"is under that has one, root or none); how many of your edits "
				"there are to undo; the game's name (\"<author>/<name>\", "
				"list_aitta's filter) and its save; session: where you are (the "
				"main round or your draft); buildat_version: the server's "
				"Buildat version; voice_talking: who is talking in voice chat "
				"now (names; you hear nothing; experimental). main: true reads "
				"the main round's state from "
				"your draft. An entity on the app root (every scene's: the "
				"game-wide rules, a lobby and its screens) has app_root: true. "
				"scene, ids, type: only those entities (scene \"\": the app "
				"root's); state: false leaves the components' state out.",
				R"J({"type": "object", "properties": {"main": {"type": "boolean",
				"description": "From your draft: the main round's state"},
				"scene": {"type": "string", "description":
					"Only the entities in this scene (its own entity among them); \"\": the app root's"},
				"ids": {"type": "array", "items": {"type": "integer"},
					"description": "Only these entities"},
				"type": {"type": "string", "description":
					"Only the entities with a component of this type"},
				"state": {"type": "boolean", "description":
					"false: no component's state (Running)"}}})J", ""},
			{"list_types", "=types", "The types an entity can be placed as: "
				"each one's name, group and what it is. With type: its "
				"declaration, its params (each one's type, default, min, max, "
				"choices; about.params what each is), its inputs and outputs "
				"(their values' types) and what each does.",
				R"J({"type": "object", "properties": {"type": {"type": "string",
				"description": "A type, as \"kit/counter\""}}})J", ""},
			// [KIT_CUSTOM_TYPES]
			{"get_type", "=type", "A type's files (Kit's own, an installed "
				"package's or a custom one's): {type, custom, source, client "
				"(its client part; \"\": none)}, and a custom type's by (who put "
				"it last). Kit's own types serve as examples: kit/counter, "
				"kit/timer, kit/door, kit/walker (a movement), kit/ball (a seat "
				"that rolls).",
				R"J({"type": "object", "properties": {"type": {"type": "string",
				"description": "As \"kit/counter\"; \"bike\" is local/bike"}},
				"required": ["type"]})J", ""},
			// The reads (agent_read())
			{"get_guide", "=guide", "How Kit's compositions are built and run, "
				"and every type of this server's with the names of its inputs, "
				"outputs and params. Read it first. topic \"visuals\": how a "
				"game looks (camera, sky, light, ground, voxels, textures, "
				"effects), what you can and cannot see of it; read it before "
				"changing a look. topic \"music\": kit/music and the song format "
				"(jam1), every line and parameter; read it before writing a "
				"song.",
				R"J({"type": "object", "properties": {"topic": {"type": "string",
				"enum": ["visuals", "music"], "description": "None: the main guide"}}})J", ""},
			{"analyze_music", "=music", "Your ears for music: renders a song "
				"on the server and measures it, since you cannot listen. It "
				"renders the whole play order plus 0.1 s past the loop's join, "
				"or seconds of it (at most 120) from its start; in a mood (\"\": "
				"every track) or one track alone. Gives loudness (integrated "
				"LUFS; about -14 is the norm here), short-term loudness's range, "
				"peak dBFS, the energy in sub/low/mid/high/air bands (%), the "
				"same for each track (after its inserts, before the buses), the "
				"loop's join (the step there against the median step: a click is "
				"a big one), peak voices and the render's cost. The song: entity "
				"(a kit/music's) or text (a song not set yet; a parse error "
				"comes back with its line). It stalls the round while it renders "
				"(about 2 s for a minute).",
				R"J({"type": "object", "properties": {"entity": {"type": "integer",
				"description": "A kit/music entity's id"},
				"text": {"type": "string", "description": "A song's text instead"},
				"seconds": {"type": "number", "description": "From the start; none: the play order"},
				"mood": {"type": "string", "description": "A mood of the song"},
				"track": {"type": "string", "description": "One track alone"}}})J", ""},
			{"get_links", "=links", "The links: each one's entity, component, "
				"output, the entity it goes to and its input, with their value "
				"types. With id: those from it and to it.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"}}})J",
				""},
			{"get_log", "=log", "An entity's log, the last 50 lines: what its "
				"components logged (c:log) and what came to it, with the game "
				"clock's minutes and seconds; and its client part's first "
				"failure on each client (which handler, the error, whose "
				"client).",
				R"J({"type": "object", "properties": {"id": {"type": "integer"}},
				"required": ["id"]})J", ""},
			// [KIT_AGENT_VISUALS] 2 (agent_view())
			{"get_view", "view", "Pictures of the game as it is drawn (PNGs): "
				"a client of your own account in your session draws them from a "
				"camera of its own and sends them; its window's view is left as "
				"it is, and it shows \"Your agent took a picture\". With none of "
				"yours there, the server's camera draws (a client of the "
				"server's own, started when first needed: the first call may "
				"answer that it is starting; call again), from what the server "
				"has loaded around the pose. pos and look_at, or pos, yaw and "
				"pitch (degrees: yaw 0 looks along +z, 90 along +x; pitch down), "
				"positions in cells (y up); none: that client's own view (the "
				"server's camera's: over your last place, else the spawn; your "
				"body's screen, its UI too, while you play one). "
				"views: several poses in one call. preset: \"map\" (top-down, "
				"orthographic, +z up; over area [x0, z0, x1, z1] or the scene's "
				"extent), \"turn\" (count pictures around entity id, 4 unless "
				"given), \"frame\" (one on entity id's box). compare: each "
				"pose's last picture before the new one (before and after a "
				"change). width and height 512x384 unless given, 1024x768 at "
				"most; 8 views and 1572864 pixels a call at most. The scene "
				"drawn is the one that client is in (scene: refused unless one "
				"is; the server's camera goes there), as far as it has loaded "
				"it. Look before and after a change of looks, and say so when "
				"you could not. With no client of yours and no server camera it "
				"is refused. A client of yours is your builder's own, or one you "
				"run yourself on Linux with no display, from a release "
				"(https://github.com/celeron55/buildat/releases, the "
				"linux-x86_64-portable archive), unpacked, drawing off-screen "
				"with no X server and a software GL (Debian: apt-get install "
				"libgl1 libegl1 libegl-mesa0 libgl1-mesa-dri libcurl4): "
				"BUILDAT_AGENT_TOKEN=<your token> SDL_VIDEODRIVER=offscreen "
				"bin/buildat -s <host:port, or https://host> -w 640x480 -o "
				"sound_mute=1; it logs in as your account (\"Joined as <name>\") "
				"while your builder's own client is not here (a builder token "
				"works only for an account that is neither a Host nor a "
				"Steward). The token: My account, Connect an agent... (a "
				"sign-in's token stays inside your tool).",
				R"J({"type": "object", "properties": {
				"pos": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3, "description": "The camera, x, y, z"},
				"look_at": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3, "description": "What it looks at"},
				"yaw": {"type": "number"}, "pitch": {"type": "number"},
				"width": {"type": "integer"}, "height": {"type": "integer"},
				"scene": {"type": "string", "description":
					"Refused unless a client of yours is in it, or the server's camera"},
				"views": {"type": "array", "maxItems": 8, "items": {"type": "object",
					"description": "A pose: pos, and look_at or yaw and pitch; width, height"}},
				"preset": {"type": "string", "enum": ["map", "turn", "frame"]},
				"id": {"type": "integer", "description": "turn's and frame's entity"},
				"count": {"type": "integer", "description": "turn's pictures, 2 to 8"},
				"area": {"type": "array", "items": {"type": "number"}, "minItems": 4,
					"maxItems": 4, "description": "map's [x0, z0, x1, z1]"},
				"compare": {"type": "boolean"}}})J", ""},
			// [KIT_AGENT_NEXT_2] 5 (agent_show())
			{"show", "show", "Shows your builder where you work, drawn in the "
				"clients of your account (in play and in the editor): a marker "
				"(a post) at `at`, a wire box (two corners), the entities ids "
				"outlined, and label over them. Each call replaces the last; a "
				"call with none of them clears it; it is gone when you leave "
				"(idle or revoked). Every builder's editor shows your cursor "
				"(at) and selection (the first of ids) with your name. The "
				"answer says how many clients of yours it reached.",
				R"J({"type": "object", "properties": {
				"at": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3},
				"box": {"type": "array", "items": {"type": "number"},
					"minItems": 6, "maxItems": 6,
					"description": "x0, y0, z0, x1, y1, z1: two corners (cells)"},
				"ids": {"type": "array", "items": {"type": "integer"},
					"maxItems": 32},
				"label": {"type": "string", "description": "80 bytes at most"}}})J",
				""},
			// [KIT_AGENT_NEXT_1] 3a: the server's camera plays a body
			// (agent_play())
			{"play_join", "play_join", "Play the game yourself: the server's "
				"camera (get_view's) takes a player body in the scene you edit "
				"(switch_scene's), a guest's, named \"<account>'s agent\", put "
				"by the scene's spawner of players (kit/spawner with players: "
				"true) as a joining player would be, else at the scene's spawn. "
				"If you already play in another scene, the body moves to yours. "
				"The round must be Running (start). Its answer waits while the "
				"camera starts or goes to your scene, up to 7 s, then says "
				"\"Still starting\" (an error): call again. One agent plays at "
				"a time. Its answer names the body's by (\"player:<id>\"): the "
				"key of per_player state, not the body's name; and its screen's "
				"buttons and texts, as play_input's.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"play_input", "play_input", "Plays your body as a player's client "
				"does (keys predicted and all): steps, up to 16, in order: "
				"{keys, seconds, yaw, pitch, jump, use, actions}: keys held "
				"(SDL's names: W, A, S, D, Space, Left Shift, ...; up to 6) and "
				"the game's input actions (up to 4) for seconds (0.1 to 4, 1 "
				"unless given), yaw and pitch looked to first (degrees as "
				"get_view's), jump, use (an entity's id, as a click on it); "
				"{press, row}: a button on your body's screen pressed, as a "
				"click (a kit/ui_button, a pause menu item, a kit/ui_scene_list's "
				"row: Play in a lobby), by its id or label (a list's row by its "
				"title, or row from 1; an action's button: held till the end); "
				"{try_input: {id, input, value}}: try_input as your body; {wait: "
				"s}; {picture: true, width, height}: its screen then, its UI laid "
				"out as a screen of that size shows it (a fade, a pop: a wait "
				"between two). At most 6 s of keys and waits, 4 pictures. "
				"Without steps, one step's fields as parameters (press first, "
				"picture: true one at the end). Answers your body's place before "
				"and after, how far it moved, its components' states (health, "
				"score, inventory...), alive, its by and vars (c:body_var's), the "
				"outputs entities emitted meanwhile (by \"you\" when your body "
				"did it), the screen's buttons (id, label; a list's rows) and "
				"texts (each UI text up for your body, as its client shows it, "
				"{value} filled), and pictures: each one's step and t (s from "
				"the start). An output emitted again is one entry: count, the "
				"first value and t, last_value and last_t; mute: outputs left "
				"out (\"<output>\" or \"<id>:<output>\", up to 16; muted: how "
				"many were).",
				R"J({"type": "object", "properties": {
				"steps": {"type": "array", "maxItems": 16, "items": {"type": "object",
					"description": "One of: keys...; press, row; try_input; wait; picture, width, height",
					"properties": {
					"keys": {"type": "array", "items": {"type": "string"}, "maxItems": 6},
					"actions": {"type": "array", "items": {"type": "string"}, "maxItems": 4},
					"seconds": {"type": "number"}, "yaw": {"type": "number"},
					"pitch": {"type": "number"}, "jump": {"type": "boolean"},
					"use": {"type": "integer"},
					"press": {"description": "A button's entity id or its label"},
					"row": {"type": "integer", "description": "press's list's row, from 1"},
					"try_input": {"type": "object", "properties": {"id": {"type": "integer"},
						"input": {"type": "string"}, "value": {"description": "As the input's type is"}},
					"required": ["id", "input"]},
					"wait": {"type": "number", "description": "Seconds"},
					"picture": {"type": "boolean"},
					"width": {"type": "integer"}, "height": {"type": "integer"}}}},
				"keys": {"type": "array", "items": {"type": "string"}, "maxItems": 6},
				"actions": {"type": "array", "items": {"type": "string"}, "maxItems": 4},
				"seconds": {"type": "number"}, "yaw": {"type": "number"},
				"pitch": {"type": "number"}, "jump": {"type": "boolean"},
				"use": {"type": "integer"}, "picture": {"type": "boolean"},
				"width": {"type": "integer"}, "height": {"type": "integer"},
				"press": {"description": "A button's entity id or its label"},
				"row": {"type": "integer", "description": "press's list's row, from 1"},
				"mute": {"type": "array", "items": {"type": "string"}, "maxItems": 16,
					"description": "Outputs left out: \"<output>\" or \"<id>:<output>\""}}})J",
				""},
			{"play_leave", "play_leave", "Takes your body away: the server's "
				"camera stops playing (as it does after 120 s unused).",
				R"J({"type": "object", "properties": {}})J", ""},
			{"get_events", "=events", "What came for you since you last asked "
				"(the last 50): try_input's answers (what its runs emitted), "
				"what the entity you watch emitted (at most every 0.2 s: each "
				"output's last value and count), and warnings.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"get_goal_warnings", "=goals", "What a kit/goal's links leave "
				"missing, as the editor warns at Publish: nothing activates it, "
				"no target, no via, no chain of links to its validate_reachable. "
				"Then the level's warnings (publish asks about none of these): "
				"entities still with a default name (type and id); scenes with "
				"no way in (not where players join, not listed, named by no "
				"parameter or custom type); entities lacking a link from an "
				"output or to an input that at least 3 in 4 of their type have "
				"(of 4 or more); in a side view (kit/controls camera side), "
				"scenery wholly in front of the plane by more than side_clip "
				"(lower z, the foreground), which is never drawn; a text's "
				"{<word>:...} of a word Kit has no meaning for (drawn as "
				"written: {<word>:...} is reserved, Kit has {key:<action>} and "
				"{value:time}, {value:time1}, {value:int}); a link into a "
				"kit/ui_text's or kit/sign's value whose text has no {value}, "
				"which drops every value.",
				R"J({"type": "object", "properties": {}})J", ""},
			// [KIT_AGENT_FEEDBACK_1117] 11 (history())
			{"get_history", "=history", "Who changed the game and when, the "
				"newest last: builders' and agents' edits, undos, custom types, "
				"voxels and terrain (repeats counted in times), draft publishes, "
				"checkpoint restores, scenes added; each {time (UTC), by, what, "
				"where (the main round or a draft), times}. since: from that "
				"time on (as an entry's time, or seconds since 1970); limit: the "
				"last that many (50 unless given, 200 at most). Kept since the "
				"server started, the last 500 at most.",
				R"J({"type": "object", "properties": {
				"since": {"description": "A time as the entries' or seconds since 1970"},
				"limit": {"type": "integer"}}})J", ""},
			// [KIT_PLAYTEST_REC] (agent_session())
			{"get_session", "=session", "Builders' playtests as they were "
				"played (every player with edit rights is recorded, one session "
				"a connection; 1 MB a game, the oldest dropped, 7 days at most). "
				"None: the recent sessions, the newest first, each with a "
				"summary (player, start, length, scenes, median fps with the "
				"frames' draw calls, triangles, Kit ms and 3D size, time idle, "
				"marks, errors, the client's browser, OS and GPU); player: only "
				"theirs. session: its rows, each {t "
				"(seconds from its start), kind, ...}: session (start, client: "
				"platform, screen, input, renderer, api, os, browser, msaa, "
				"vsync, max_fps, render_scale, ui_scale, mesh_threads, "
				"memory_mb; end), pos (1 Hz: pos, speed, scene), "
				"event (emit: an output by them; ui, menu: a button's press; "
				"scene: a switch), perf (every 5 s: the client's median fps, "
				"fps5 its 5th percentile, the worst frame's ms and place, draws "
				"and tris (draw calls, triangles) and kit_ms (Kit's Lua) a "
				"frame, render (the 3D's size); idle_s: seconds at the idle "
				"rate (the page hidden, unfocused or a minute untouched, the "
				"window unfocused), left out of the figures, none if all idle; "
				"the server's tick_ms and tick_max_ms), error (client_part, type, "
				"budget, movement), mark (the builder's note at a moment, F8 "
				"or the pause menu's \"Mark this moment\": pos, scene and the "
				"picture their client drew then, an image after the text, 4 a "
				"call); one repeated within a second or so counted in n. kinds: "
				"only those; since: from that t; 300 rows a call (more: where "
				"to go on). Read the marks first: they are what the builder "
				"wants you to see.",
				R"J({"type": "object", "properties": {
				"player": {"type": "string", "description": "Only this player's sessions"},
				"session": {"type": "integer", "description": "A session's number, from the list"},
				"kinds": {"type": "array", "items": {"type": "string", "enum":
					["session", "pos", "event", "perf", "error", "mark"]}},
				"since": {"type": "number", "description": "Seconds from the session's start"}}})J",
				""},
			{"list_prefabs", "=prefabs", "The prefabs to place: each one's "
				"version, number of copies placed, voxel box and whether it is "
				"yours (save_prefab makes a new version). With prefab: its "
				"entities.",
				R"J({"type": "object", "properties": {"prefab": {"type": "string",
				"description": "A prefab, as \"kit/hut\""}}})J", ""},
			{"list_items", "=items", "The item types (what a kit/pickup, a shop "
				"or a starting kit gives): each one's declaration.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"list_voxel_types", "=voxel_types", "The voxels set_voxels "
				"places: each one's name, kind and whether it is solid; for a "
				"builder's voxel type, also its textures.",
				R"J({"type": "object", "properties": {}})J", ""},
			// [KIT_AGENT_NEXT_2] 6
			{"list_sounds", "=sounds", "The sounds a type's sound parameter "
				"or an item's sound_<action> names: each one's name, author, "
				"version and params (blip1's compact form). With sound: that "
				"one's parameters as put_sound takes them.",
				R"J({"type": "object", "properties": {"sound": {"type": "string",
				"description": "A sound's name, as \"kit/click\""}}})J", ""},
			{"get_voxels", "=voxels", "The voxels of a box of your scene, at "
				"most 4096 cells: a key from characters to voxel names (\".\": "
				"air, \"?\": not loaded), then each layer from y up, each of its "
				"rows from z up, each character one x from at's. The sections "
				"(64 cells a side) it reads are loaded for it, 8 a call at most "
				"(not_loaded says why a \"?\" is left). For the ground's height "
				"over a wide area, use get_ground.",
				R"J({"type": "object", "properties": {
				"at": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "Its lowest corner"},
				"size": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "Cells each way"}},
				"required": ["at", "size"]})J", ""},
			// [KIT_AGENT_VISUALS]
			{"get_ground", "=ground", "The ground's height over an area of "
				"your scene, from its kit/terrain, without loading or generating "
				"anything: rows (from z up) of heights every step cells (from x "
				"up) (a heightmap's surface, or a voxel World's generated top "
				"cell; null past a finite map), at most 1024 cells a side and "
				"4096 heights (step unless given: the least that fits); the sea "
				"level, the map's x, z, width and depth, and the voxel sections "
				"(64 cells a side, [x, y, z]) loaded there. Hand edits, caves "
				"and decorations are only in get_voxels.",
				R"J({"type": "object", "properties": {
				"at": {"type": "array", "items": {"type": "integer"},
					"minItems": 2, "maxItems": 2, "description": "x, z: its corner"},
				"size": {"type": "array", "items": {"type": "integer"},
					"minItems": 2, "maxItems": 2, "description": "Width (x) and depth (z)"},
				"step": {"type": "integer", "description": "Cells between samples, 1...64"}},
				"required": ["at", "size"]})J", ""},
			{"place", "place", "Places an entity of a type at pos, its params "
				"set at once if given (each checked as set_param checks it), "
				"under parent if given. The answer names its new id. A type with "
				"no_position takes a pos too, but has no position. A root type "
				"(list_types: root) goes on the app root; on \"scene\" puts it "
				"on your scene (its own copy). A single type (list_types: "
				"single; kit/environment, kit/controls, kit/game_rules, the "
				"World) is one on the app root and one a scene at most: a "
				"second is refused naming the one there (set its params). kit/environment goes on your "
				"scene in a game of more than one scene (in a one-scene game, on "
				"the app root while it has none); on \"root\" (or parent "
				"\"root\") puts it on the app root: the sky of every scene "
				"without its own. The answer says which. parent \"root\" also "
				"puts a type with no_position on the app root, in every scene: a "
				"game-wide lobby (kit/lobby) and its screens (a kit/ui_panel, "
				"then a kit/ui_scene_list or buttons placed under it), each "
				"linking by to_name into the scene of the player who set it off "
				"(each scene's \"the run\"); a scene's own lobby stays in its "
				"scene.",
				R"J({"type": "object", "properties": {
				"type": {"type": "string", "description": "From list_types"},
				"pos": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3, "description": "x, y, z"},
				"params": {"type": "object",
					"description": "Parameter values by name"},
				"parent": {"description":
					"An entity's id to put it under (0 or the scene's own id: the scene), or \"root\": the app root"},
				"on": {"type": "string", "enum": ["scene", "root"], "description":
					"A root type's place: your scene's own copy, or the app root"},
				"pitch": {"type": "number", "description":
					"Degrees about x in the world (90: a kit/polygon lying flat, its points the world's x and z)"}},
				"required": ["type", "pos"]})J", ""},
			{"set_param", "set", "Sets a parameter of an entity's component to "
				"value, checked against its type's declaration. Or params: "
				"several of that component's parameters at once, each checked "
				"first, all or none set, one undo. A scene's kit/environment has "
				"each parameter not set on it from the one above (get_state: "
				"overrides lists those set on it, inherited what the rest are); "
				"inherit: true instead of value makes param inherited again.",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer"},
				"comp": {"type": "integer", "description":
					"The component's index on the entity, 0 (the first) unless given"},
				"param": {"type": "string"},
				"value": {"description":
					"A number, string, boolean, array or object, as the parameter's type is"},
				"params": {"type": "object", "description":
					"Instead of param and value: {param: value, ...}"},
				"inherit": {"type": "boolean", "description":
					"Instead of value: a scene's kit/environment's param from the one above again"}},
				"required": ["id"]})J", R"J({"comp": 0})J"},
			// [KIT_GENERATORS] (4z37f)
			{"run_generator", "build", "Runs a generator (experimental; an "
				"entity whose type "
				"has on_build; get_state's generators lists them, with their last "
				"run): params (some of its parameters' values) set first, then its "
				"children built again: those it made last time replaced, "
				"hand-placed ones kept, one undo. The answer says how many were "
				"kept, new and gone; a refusal (its own error) says why.",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer", "description": "The generator's entity"},
				"comp": {"type": "integer", "description":
					"Its component's index, 0 (the first) unless given"},
				"params": {"type": "object", "description":
					"Parameter values by name, set first"}},
				"required": ["id"]})J", R"J({"comp": 0})J"},
			{"link", "link", "Links an output of an entity's component to an "
				"input of entity `to`: each time the output signals, the input "
				"gets its value. Their value types must be compatible. Or "
				"to_name, by name: each signal reaches the entity of that name "
				"in the scene of the player who set it off (if there is none, "
				"the signal is dropped), so one entity on the root (a vehicle, a "
				"lobby) reaches only that player's scene's entity (each track's "
				"\"the run\"), whereas a link by id reaches the entity it names "
				"whoever set it off.",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer", "description": "The entity whose output it is"},
				"comp": {"type": "integer", "description":
					"Its component's index, 0 (the first) unless given"},
				"output": {"type": "string"},
				"to": {"type": "integer", "description": "The entity whose input it is"},
				"to_name": {"type": "string", "description":
					"Instead of to: a name, resolved in the scene of whoever set it off"},
				"input": {"type": "string"}},
				"required": ["id", "output", "input"]})J", R"J({"comp": 0})J"},
			{"delete", "delete", "Deletes an entity, those under it and the "
				"links to them.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"}},
				"required": ["id"]})J", ""},
			{"unlink", "unlink", "Removes a link (named as link names it).",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer"}, "comp": {"type": "integer"},
				"output": {"type": "string"}, "to": {"type": "integer"},
				"to_name": {"type": "string"}, "input": {"type": "string"}},
				"required": ["id", "output", "input"]})J", R"J({"comp": 0})J"},
			{"move", "move", "Moves entity id to pos (the world's), turned to "
				"yaw, pitch and roll (degrees; each one left out is kept); or "
				"moves entities ids together by [dx, dy, dz] and turns them turn "
				"degrees around axis (y unless given) about their middle. What "
				"is under them moves along.",
				R"J({"type": "object", "properties": {
				"id": {"type": "integer"},
				"pos": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3},
				"yaw": {"type": "number"}, "pitch": {"type": "number"},
				"roll": {"type": "number"},
				"ids": {"type": "array", "items": {"type": "integer"}},
				"by": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3},
				"turn": {"type": "number"},
				"axis": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3}}})J", ""},
			{"rename", "rename", "Names an entity as builders see it (\"\": "
				"back to its type and id).",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"name": {"type": "string"}}, "required": ["id", "name"]})J", ""},
			// [KIT_AGENT_VISUALS]
			{"set_comments", "comments", "Sets an entity's comments (a scene's "
				"entity too): notes for builders, like code comments, never sent "
				"to players. Newlines are kept; 4096 bytes at most; \"\": none. "
				"One undo. get_state shows them.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"text": {"type": "string"}}, "required": ["id", "text"]})J", ""},
			{"add_component", "add_component", "Adds a component of an addable "
				"type (list_types with type says) to an entity, its params at "
				"their defaults. One component of each type per entity.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"type": {"type": "string"}}, "required": ["id", "type"]})J", ""},
			{"remove_component", "remove_component", "Removes component comp "
				"(its index) from an entity; not the first, which is what the "
				"entity is.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"comp": {"type": "integer"}}, "required": ["id", "comp"]})J", ""},
			{"set_parent", "parent", "Puts an entity (and what is under it) "
				"under parent, a positioned entity of your scene (0: the scene), "
				"keeping its place in the world; it then moves with its parent "
				"(under a kit/parallax it is drawn as a backdrop by the "
				"parallax's follow and repeat, never met). \"root\" moves an "
				"entity with no position (a kit/lobby, a kit/ui_panel with what "
				"is in it, a root type) onto the app root, into every scene from "
				"then on, its links kept; 0 moves one on the root into your "
				"scene (no position needed). A scene's entity goes under another "
				"scene (0: the root), taking the scenes under it along; it then "
				"has that scene's game-wide types where it has none of its own.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"parent": {"description": "An entity's id, 0 or \"root\""}},
				"required": ["id", "parent"]})J",
				""},
			{"duplicate", "duplicate", "Copies entities ids (each with what is "
				"under it) offset by [dx, dy, dz]; links and entity params among "
				"them point to the copies. The answer names the new ids.",
				R"J({"type": "object", "properties": {
				"ids": {"type": "array", "items": {"type": "integer"}},
				"by": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3}},
				"required": ["ids", "by"]})J", ""},
			{"place_prefab", "place", "Places a copy of a prefab "
				"(list_prefabs) at pos, turned turn degrees (a multiple of 90), "
				"its voxels written into the world; it follows the prefab's new "
				"versions. free: its voxels as a moving object instead; "
				"detached: plain entities that follow nothing.",
				R"J({"type": "object", "properties": {
				"prefab": {"type": "string"},
				"pos": {"type": "array", "items": {"type": "number"},
					"minItems": 3, "maxItems": 3},
				"turn": {"type": "number"}, "parent": {"type": "integer",
					"description": "0 or the scene's own id: the scene"},
				"free": {"type": "boolean"}, "detached": {"type": "boolean"}},
				"required": ["prefab", "pos"]})J", ""},
			// [KIT_AGENT_NEXT_2] 4 (scatter_ops(), agent_batch())
			{"scatter_prefab", "scatter", "Places copies of a prefab, each as "
				"place_prefab places one, all one undo (if one is refused, none "
				"is placed): count copies (8 unless given) at random (seed) in "
				"area [x0, z0, x1, z1], at least spacing cells apart (4 unless "
				"given), or along path (2 to 64 points [x, y, z]) every spacing "
				"cells from its first point; each on the ground (a heightmap's "
				"surface; a voxel World's generated top, hand edits not seen; "
				"none past a map) unless ground: false (then the path's own y). "
				"turn: degrees, a multiple of 90, or \"random\". 64 copies a "
				"call at most.",
				R"J({"type": "object", "properties": {
				"prefab": {"type": "string"},
				"area": {"type": "array", "items": {"type": "number"},
					"minItems": 4, "maxItems": 4},
				"count": {"type": "integer"}, "spacing": {"type": "number"},
				"seed": {"type": "integer"},
				"path": {"type": "array", "items": {"type": "array"},
					"minItems": 2, "maxItems": 64},
				"ground": {"type": "boolean"},
				"turn": {"description": "Degrees (a multiple of 90) or \"random\""},
				"free": {"type": "boolean"}, "detached": {"type": "boolean"}},
				"required": ["prefab"]})J", ""},
			{"save_prefab", "save_prefab", "Saves entities ids as the prefab "
				"\"<your account>/<name>\" (a new version if there is one), "
				"placeable from then on; they stay as they are. Or root, a "
				"placed copy of a prefab of yours: what is under it becomes the "
				"prefab's new version, and every copy follows. Either way with "
				"the voxels of box (air: its air cells too, clearing where it is "
				"placed).",
				R"J({"type": "object", "properties": {
				"ids": {"type": "array", "items": {"type": "integer"}},
				"name": {"type": "string", "description": "Letters, digits and _"},
				"root": {"type": "integer"},
				"box": {"type": "array", "items": {"type": "integer"},
					"minItems": 6, "maxItems": 6,
					"description": "x0, y0, z0, x1, y1, z1: two corners"},
				"air": {"type": "boolean"}}})J", ""},
			{"set_voxels", "set_voxel", "Places voxel (list_voxel_types; "
				"\"air\" digs) in each cell of a box of your scene, at most 512 "
				"cells, one undo. param: a shape's facing; tint: 0...15. Stops "
				"at a refused cell (one not loaded: no player near it).",
				R"J({"type": "object", "properties": {
				"voxel": {"type": "string"},
				"at": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3},
				"size": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "[1, 1, 1] unless given"},
				"param": {"type": "integer"}, "tint": {"type": "integer"}},
				"required": ["voxel", "at"]})J", ""},
			// [KIT_AGENT_NEXT_2] 4 (region_op())
			{"edit_voxels", "region", "Edits a box of voxels of your scene at "
				"once, one undo. action fill (voxel; param, tint as "
				"set_voxels'), hollow (the inside made air; voxel: the shell "
				"made of it, else left as it is), clear (air), replace (voxel's "
				"cells with `with`), copy (the box into your clipboard), paste "
				"(the copy, its low corner at `at`, turned turn degrees, a "
				"multiple of 90; air: its air cells too, else what is there "
				"stays), move (the box's cells to `to`, likewise; the box "
				"cleared first). size: 32 a side at most. The sections it "
				"touches are loaded for it, 8 a call at most: while one is being "
				"generated, it is refused with nothing changed; call again. "
				"Cells past a heightmap's map are skipped. get_voxels reads the "
				"result.",
				R"J({"type": "object", "properties": {
				"action": {"type": "string", "enum": ["fill", "hollow", "clear",
					"replace", "copy", "paste", "move"]},
				"at": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3,
					"description": "The box's low corner (paste: the copy's)"},
				"size": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "Cells each way"},
				"voxel": {"type": "string"},
				"with": {"type": "string", "description": "replace's new voxel"},
				"to": {"type": "array", "items": {"type": "integer"},
					"minItems": 3, "maxItems": 3, "description": "move's low corner"},
				"turn": {"type": "number"}, "air": {"type": "boolean"},
				"param": {"type": "integer"}, "tint": {"type": "integer"}},
				"required": ["action", "at"]})J", ""},
			{"edit_terrain", "terrain", "Edits a heightmap World's ground over "
				"an area of your scene at once (the editor's brushes on a "
				"rectangle, no falloff), one undo: tool raise or lower (by "
				"amount cells, 1 unless given, 64 at most), flatten (to level), "
				"smooth (toward the neighbours' mean, strength 1 to 5, 2 unless "
				"given; again for more). area [x0, z0, x1, z1], 256 cells a side "
				"at most. The ground's layers follow (stone where steep). "
				"get_ground reads it back. For a voxel World's ground, use "
				"edit_voxels.",
				R"J({"type": "object", "properties": {
				"tool": {"type": "string", "enum": ["raise", "lower", "flatten",
					"smooth"]},
				"area": {"type": "array", "items": {"type": "number"},
					"minItems": 4, "maxItems": 4},
				"amount": {"type": "number"}, "level": {"type": "number"},
				"strength": {"type": "integer"}},
				"required": ["tool", "area"]})J", ""},
			// [KIT_AGENT_VISUALS]
			{"put_texture", "texture_put", "Uploads a texture, as the editor's "
				"Upload does: a square PNG, its side a power of two 8...128, 64 "
				"KiB at most, decoded and saved again; it is named "
				"\"kit/up/<hash>.png\" (the same image gets the same name). Or "
				"makes a recipe texture as the editor's texture designer does: "
				"recipe, saved as \"<your account>/<name>\" (a new version if "
				"there is one); it is named \"generated/weave/weave1/...\", and "
				"every client draws it from that. The answer is its name. voxel: "
				"also makes a voxel type of yours wearing it, \"<your "
				"account>/<name>\" (a new version if there is one), placeable "
				"with set_voxels and a kit/part's or kit/polygon's voxel "
				"parameter.",
				R"J({"type": "object", "properties": {
				"png": {"type": "string", "description": "The PNG's bytes in base64"},
				"recipe": {"description": "\"weave1:...\" (list_textures: the project's and the presets'), or a table {size (16, 32, 64), pattern (none, bricks, tiles, planks, cobbles, stripes), seed (0...1048575), color_a, color_b, gap_color, speckle_color (\"#rrggbb\"), grain, contrast, balance, ridge, relief, gap, offset, jitter, variation, bevel, speckle (0...1), stretch (-1...1), octaves (1...4), count (1...16), levels (0...16)}, those not given their defaults"},
				"name": {"type": "string", "description": "A recipe's: letters, digits and _"},
				"voxel": {"type": "object", "description":
					"{name (letters, digits and _), face (all, top or bottom: which this texture is; all unless given), texture, top, bottom (the other faces': a texture's name or a recipe), kind (solid, leaves, plant, water; solid unless given), solid (true unless given), transparent, light (0...15), friction (0...10, 1 unless given), surface (a tag)}"}}})J", ""},
			// [KIT_TEXTURE_DESIGNER]
			{"list_textures", "=textures", "The textures a voxel type may "
				"wear: uploads, the project's recipe textures (name, version, "
				"recipe, texture: the name a voxel wears) and the presets' "
				"recipes. With texture (a recipe texture's name or a recipe): "
				"its recipe as put_texture's table.",
				R"J({"type": "object", "properties": {"texture": {"type": "string"}}})J", ""},
			// [KIT_AGENT_NEXT_2] 6 (agent_put_sound())
			{"put_sound", "sound", "Makes or changes a sound as the editor's "
				"sound designer does: name, made as \"<your account>/<name>\", "
				"or the whole name of a builder's sound (a new version; not "
				"Kit's or a package's: list_sounds gives its params to copy); "
				"256 sounds a game, no undo, not in a draft. The whole name is "
				"what a type's sound parameter names. sound: blip1's compact "
				"form (list_sounds), or a table {wave (square, saw, sine, noise, "
				"triangle), seed, env_attack, env_sustain, env_punch, env_decay, "
				"base_freq, freq_limit, freq_ramp, freq_dramp, vib_strength, "
				"vib_speed, arp_mod, arp_speed, duty, duty_ramp, repeat_speed, "
				"pha_offset, pha_ramp, lpf_freq, lpf_ramp, lpf_resonance, "
				"hpf_freq, hpf_ramp, volume, trem_depth, trem_speed, crackle, "
				"pluck, layers: [{at (s), wave, ...}] (15 at most)}: each 0...1 "
				"(the ramps, arp_mod and pha_offset -1...1), clamped; those not "
				"given take the designer's defaults. delete: true deletes sound "
				"name (its whole name; not Kit's or a package's). The answer is "
				"its name, version and compact form.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "Letters, digits and _"},
				"sound": {"description": "\"blip1:...\" or a table"},
				"delete": {"type": "boolean"}},
				"required": ["name"]})J", ""},
			// [KIT_CUSTOM_TYPES]
			{"put_type", "type_put", "Puts a custom type of this game, "
				"local/<name> (any builder may edit any; one undo), loaded at "
				"once, Running or not; it is the game's, so not in a draft "
				"(leave_draft first). On an error (syntax, load) the answer is "
				"the error and the version before runs on. Once taken, the "
				"entities of the type keep their params and state and run its "
				"new handlers; a movement's bodies step with its new step. "
				"source: Lua 5.1 run in Kit's box (base, string, table, math; no "
				"os, io, require, pcall or loadstring), returning a table: "
				"version = n (raise it to migrate placed ones: migrate(params, "
				"from)); about = {what, group = \"Logic\" (or World, Building, "
				"Game, Players, Vehicles, Items, UI), inputs = {name = \"what it "
				"does\"}, outputs = {...}, params = {name = \"what it is, one "
				"line\"} (the inspector's tooltip)}; params = {name = {type = "
				"\"number\"|\"string\"|\"bool\"|\"voxel\"|\"entity\"|\"position\", "
				"default, min, max, choices = {...}}}; state = {name = {default, "
				"shared = true (sent to the clients), kept = true (play never "
				"resets it: Play, Stop, rounds and restarts keep it, only "
				"clear_kept clears it, or one key of it; a game's best times by "
				"c:name(by))}}; "
				"linked_in = true: c.linked_in = {input = {id...}}, the entities "
				"linking to it, which it reaches (c:send); inputs = {name = "
				"\"none\"|\"number\"|\"string\"|\"bool\"|\"entity\"|\"position\"|\"any\"}, "
				"outputs likewise; usable = true (players use it: on_use); "
				"reads_players = true (c.players), reads_teams = true (c.teams); "
				"single = true (one on the app root and one a scene at most: "
				"a second's place there refused); no other field or function (a helper goes in a local), no kit_ "
				"param or state name (Kit's); look "
				"= {shape = \"box\"|\"sphere\", size = n or {x, y, z}, color = "
				"\"#rrggbb\", solid = true, text = \"<shared state key>\"}; zone "
				"= \"<a position param>\" (a box of cells from its place) or "
				"\"look\" (the entity's own look as drawn and turned: a "
				"kit/polygon's outline over its depth, a part's box; a spike "
				"hazard: component = true, zone = \"look\" on the polygon), "
				"on_enter(c, by) and on_leave(c, by) as a body enters and leaves "
				"it. Handlers: on_start(c) (the round starts or it is placed "
				"Running), on_input(c, input, value, by), on_use(c, by), "
				"on_timer(c, name, player) (player: \"player:<id>\" when "
				"c:after(s, name, {player = by}) set it, else nil), "
				"on_params(c, changed), on_remove(c). c: "
				"c.id, c.pos, c.params, c.state (read and write), "
				"c:params_of(type) (the params of the same entity's component of "
				"that type, a copy read at use, so always current; nil: none; "
				"c:params_of(\"kit/polygon\").points), c:emit(output, value), "
				"c:after(seconds, name, {player = by}) (then on_timer; one a name "
				"and player), c:log(...) (get_log), "
				"c:name(by), c:teleport({x, y, z}) (who set the run off). A "
				"movement (a seat's: seat = true, usable = true; or "
				"kit/controls' movement): movement = {body = {r = 0.45, h = 1.7, "
				"eye = 1.55}, camera = \"chase\"} and step = function(s, i, dt, "
				"w, p): s its state (s.pos {x, y, z} the feet, s.vel, kept "
				"between steps; s.vars what a component's c:body_var(by, key, "
				"value) set on the body: a number, boolean or short string, 16 "
				"keys, read only, the server's on both sides: a step reacts to "
				"the run's state, such as an open finish; set {public = true} "
				"also in every client's draw, other players' too), i the input "
				"(i.f, i.r forward and right -1...1, i.jump 1 when held, i.yaw "
				"degrees, i.out_of_play true while out of play: dead waiting, a "
				"kit/lobby's lobby or result, i.speed c:speed's factor: 1, 0 "
				"frozen), w the world (w:move({x, y, z, r, "
				"h}, dx, dy, dz, step_up) -> mx, my, mz, hits; w.sin, w.cos, "
				"w.sqrt, w.PI; Kit API 1's methods: w:cell, walk, move, ray, "
				"down, under, contacts, circle, segment, unbury, the rest "
				"internal: move.lua's head), p its params; it runs on the "
				"server and on each "
				"client (get_type kit/ball). [KIT_PLANE] The side view's: "
				"w:circle(x, y, r) -> {{depth, nx, ny, info}...}, w:segment(x0, "
				"y0, x1, y1) -> t, nx, ny, info (info.surface, info.friction: a "
				"voxel's, a kit/polygon's surface and friction params; "
				"\"spikes\" a step reacts to itself). [KIT_TOP_DOWN] With "
				"kit/controls' plane horizontal (w.horizontal; w.plane the y of "
				"the spawn's cell, the feet held at w.plane - 0.5, no speed up) "
				"their x, y are the world's x and z, nx, ny the normal's x and "
				"z; a kit/polygon lying flat (pitch 90) is walls there, "
				"w:under(x, y, z) -> info a floor polygon's (floor on, collision "
				"off) over its area. [KIT_TOP_DOWN] (8) movement.bodies = true "
				"there: w:circle meets the other players' bodies in the scene "
				"(in play, not seated) as circles of their body's r, info.body "
				"their by, info.vel {vx, vz}; the step pushes its own body out "
				"(the server's place is the answer, a client predicting against "
				"the others' last known places), each only where its feet's "
				"height and body h span the circle's slice; none without it. "
				"movement.own_height = true there: no height held, the step's "
				"own (s.pos[2], s.vel[2]: a car's jumps on w:down's floor), its "
				"w:circle asked at its own y (the last argument). Its file's "
				"math is w's on both sides (floor, ceil, sqrt, abs, fmod, min, "
				"max, sin, cos, atan, atan2; no random). s.events = {\"name\" | "
				"{\"name\", value}...} set in a step: outputs of its component "
				"on the app root (declare them), as by the player; s.pose = "
				"{n...} (16): what the other clients draw by (movement.pose = "
				"{\"a\", \"dir\"...} names the slots: s.pose.a written and "
				"read by name or index). A put (a teleport, a respawn) starts s "
				"afresh. s.spheres = {{x, y, "
				"z, r}...} (8; from s.pos along the world's axes, within 16, r "
				"0.01 to 8): the body's shape the zones meet (a bike's wheels "
				"and head; get_state's and play_input's shape); none: "
				"movement.zone = \"box\" its body box (kit/walker's), else its "
				"point. A step of more than 200000 Lua instructions is too slow: "
				"a put with such a step is refused (the version before runs on); "
				"in play, the body is throttled (stepped less often, logged). "
				"movement.raw_keys = true: the side "
				"camera's keys as they are (f, r); touch = \"drive\" (Gas, "
				"Brake, the stick's r), touch_buttons = {{\"Turn\", \"jump\"}} "
				"(above Brake; a third \"low\": under Gas), touch_axes "
				"(experimental) = "
				"{{\"Left\", \"r\", -1}, {\"Right\", \"r\", 1}} (a stack at the "
				"lower left, each holding f or r at that value); help = "
				"{{\"{key:forward}/{key:back}\", \"gas, brake\", \"f\"}...} and "
				"touch_help alike: the help line in play (keys, what, the input "
				"f, r, jump or down), each item gone once its input is used. "
				"client: an optional client part the clients run (sandboxed): a "
				"table of on_add(e), on_state(e, key), on_update(e, dt), "
				"on_remove(e), on_enter(e) and on_leave(e) (this client's own "
				"predicted body in its zone, tested on the client in the "
				"server's shapes, before the server's on_enter: "
				"e:predict(\"taken\", true, 1) a gem gone at once); e.state, "
				"e.node, e:log(text); require(\"buildat/module/kit\").shared one "
				"table every client part on that client shares (keys: your "
				"type's name); no node:GetScene(), no globals set in a handler; "
				"a handler that errs is off for that entity on that client, its "
				"first failure in get_log (get_guide: all a client part "
				"reaches); a movement's draw(s, node, yaw, p) draws each player's "
				"body (node at its feet, made anew when the part is put again; s "
				"its state; another's {pos, pose, vars: the public ones}; yaw "
				"the own body's as drawn between its steps, degrees; p the "
				"params, so no size is copied from the step; scenery is "
				"kit/parallax's, not a client part's; kit.shake(a), "
				"kit.effect{at, ...}, kit.mark{at, yaw, size, color} and "
				"kit.material(hex, {unlit, texture}) from any of them: get_guide); with client left out, the type's "
				"client part stays as it is; \"\" takes it away. A few lines "
				"changed: edit_type.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description":
					"local/<name> or <name>: letters, digits and _"},
				"source": {"type": "string", "description":
					"The type's file, 64 KiB at most"},
				"client": {"type": "string", "description":
					"Its client part, 32 KiB at most (left out: kept as it is; \"\": none)"}},
				"required": ["name", "source"]})J", ""},
			// [KIT_AGENT_FEEDBACK_1117] 1 (type_edits())
			{"edit_type", "type_edit", "Changes a custom type in place: each "
				"of edits replaces its find with its replace, in order, in the "
				"type's source or (client: true) its client part; each find must "
				"be there exactly once at its turn, else nothing is changed and "
				"the answer names the edit. Then the type is put as put_type "
				"puts it (its checks, loaded at once, one undo; not in a draft). "
				"get_type reads the files.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "local/<name> or <name>"},
				"edits": {"type": "array", "minItems": 1, "maxItems": 32, "items": {
					"type": "object", "properties": {
					"find": {"type": "string", "description": "Text found there exactly once"},
					"replace": {"type": "string"},
					"client": {"type": "boolean", "description":
						"In its client part (the source unless given)"}},
					"required": ["find", "replace"]}}},
				"required": ["name", "edits"]})J", ""},
			{"delete_type", "type_delete", "Deletes a custom type nothing uses "
				"(no entity, prefab or round's start has it). One undo; not in a "
				"draft.",
				R"J({"type": "object", "properties": {"name": {"type": "string"}},
				"required": ["name"]})J", ""},
			{"new_scene", "new_scene", "Makes a scene (letters, digits and _) "
				"and takes your edits there; copy: true copies your scene's "
				"World into it (without it: empty, no ground). parent: the scene "
				"it goes under (none: the root). Not in a draft: scenes are the "
				"game's.",
				R"J({"type": "object", "properties": {"name": {"type": "string"},
				"copy": {"type": "boolean"}, "parent": {"type": "string"}},
				"required": ["name"]})J", ""},
			// [KIT_SCENE_DUPLICATE]
			{"duplicate_scene", "duplicate_scene", "Copies scene name (none: "
				"yours) as a new scene beside it, as the Scenes window's "
				"Duplicate does, and takes your edits there: the next free name "
				"(track_2...), its entities new ids, the links and entity "
				"parameters among them onto the copy's, those onto entities "
				"outside it as they are, its World's voxels, heightmap and "
				"decorations. Its kit/scene_info title gets \" (<name>)\" "
				"after it; a scene list naming the scene (kit/arena's maps) "
				"gets the copy too, with that entity's links into the scene "
				"also into the copy. One undo; not in a draft. While Running "
				"it is added unlisted. Answers as import_scene.",
				R"J({"type": "object", "properties": {"name": {"type": "string"}}})J",
				""},
			// [KIT_ROOT_EDIT] the editor's Remove scene
			{"delete_scene", "remove_scene", "Removes scene name, all its "
				"entities and the links to them, one undo (its World's voxels "
				"stay), as the editor's Remove scene does. Refused for the "
				"game's first scene, one with scenes under it, one with a player "
				"in it (unlist it: they leave as they finish) and in a draft "
				"(scenes are the game's). Your edits there go to the game's "
				"first scene.",
				R"J({"type": "object", "properties": {"name": {"type": "string"}},
				"required": ["name"]})J", ""},
			{"switch_scene", "scene", "Takes your edits to another scene "
				"(get_state lists them).",
				R"J({"type": "object", "properties": {"name": {"type": "string"}},
				"required": ["name"]})J", ""},
			{"undo", "undo", "Takes back your last edit (yours only).",
				R"J({"type": "object", "properties": {}})J", ""},
			// [KIT_AGENT_NEXT_2] 4 (agent_batch())
			{"batch", "batch", "Many edits in one call, all or nothing, one "
				"undo: ops [{tool, args}] (64 at most), each as that tool alone "
				"would do it, in order. Tools: place, place_prefab, set_param, "
				"link, unlink, delete, move, rename, set_comments, "
				"add_component, remove_component, set_parent, duplicate, "
				"set_voxels, edit_voxels, edit_terrain. Every op is checked "
				"before any runs (its tool, its required args); if one is "
				"refused while they run, those before it are taken back and "
				"nothing is changed. An arg {\"id_of\": k} is the id op k (from "
				"0) made. The answer is each op's answer.",
				R"J({"type": "object", "properties": {
				"ops": {"type": "array", "maxItems": 64, "items": {"type": "object",
					"properties": {"tool": {"type": "string"},
					"args": {"type": "object"}}, "required": ["tool"]}}},
				"required": ["ops"]})J", ""},
			// [KIT_AGENT_NEXT_1] 2: the sandbox (agent_draft() and on)
			{"draft", "draft", "Moves you into a draft of your own, as the "
				"editor's Draft does: a copy of the game's start, running, for "
				"you alone; the main round (the builders' and players') is left "
				"as it is. Your edits, start and stop (in a draft: its round "
				"from its start again), get_view (the server's camera follows), "
				"get_state (its session says where you are) and playtest go "
				"there; edits to what is the game's (custom types, scenes, voxel "
				"types, items, sounds, the World, the app root's environment) "
				"are refused there; a scene's own kit/environment is the draft's "
				"(place puts one there). publish puts what you changed into the "
				"game's start; leave_draft drops it. It ends on leave_draft or "
				"after 5 minutes without a call of yours, never for lack of a "
				"connection; 8 sessions a server at most, drafts and rounds "
				"together. Your builder's Draft button takes them into it to see "
				"it.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"publish", "publish", "In your draft: writes it over the game's "
				"start, as the editor's Publish does: the entities you changed "
				"as the draft has them and the voxels you set, one edit (undo "
				"in the main round takes it back); the draft goes on. Refused "
				"while the draft has goal warnings (get_goal_warnings, which the "
				"editor's Publish asks about) unless anyway: true.",
				R"J({"type": "object", "properties": {"anyway": {"type": "boolean",
				"description": "Publish with goal warnings"}}})J", ""},
			{"leave_draft", "leave_draft", "Goes back to the main round: your "
				"draft ends, and what publish did not take goes with it (a "
				"builder in it goes back too).",
				R"J({"type": "object", "properties": {}})J", ""},
			{"checkpoint", "checkpoint", "Saves the game's start (what stop "
				"goes back to: the main round's, from a draft too) as checkpoint "
				"name, in the game's save: the composition (entities, "
				"components, params, links, comments), each component's start "
				"state and each World's edited voxels, heightmap samples and "
				"placed decorations, as a save and an export hold them. The same "
				"name again replaces it; delete: true deletes it. At most 16 "
				"checkpoints and 32 MiB a game (list_checkpoints): past either, "
				"it is refused: delete one first.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "1 to 64 bytes"},
				"delete": {"type": "boolean"}}, "required": ["name"]})J", ""},
			{"list_checkpoints", "=checkpoints", "The checkpoints: each one's "
				"name, by, time (UTC), bytes, entities and edited voxel cells; "
				"their total and the caps.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"restore_checkpoint", "restore", "Puts checkpoint name back as "
				"the game's start: the composition (one edit, which undo takes "
				"back, though not the voxels), the start states and the edited "
				"voxels (each section edited now or then generated again, its "
				"cells over it), a heightmap's edited samples and placed "
				"decorations (the map generated again under them where they "
				"differ). Only in the main round and Stopped: it is refused from "
				"a draft (the draft is a copy and stays as it is: leave_draft "
				"first) and while Running (stop first). The start as it was is "
				"kept first as the checkpoint \"before restore <name>\" "
				"(replacing one so named); refused if that passes the caps.",
				R"J({"type": "object", "properties": {"name": {"type": "string"}},
				"required": ["name"]})J", ""},
			{"diff", "=diff", "What changed. In a draft: the draft against the "
				"game's start as it is now (what publish brings). With "
				"checkpoint: that checkpoint against the start now. entities: "
				"added, removed, moved (pos in its parent's frame, yaw, pitch, "
				"roll), renamed, params (was and now), components added or "
				"removed, links, comments; voxels: the cells changed, counted "
				"per 16-cell box (its min and max cell). Each list 40 at most, "
				"the rest counted (<list>_more); summary sums it up.",
				R"J({"type": "object", "properties": {"checkpoint": {"type": "string",
				"description": "None: the draft against the start"}}})J", ""},
			// [KIT_AGENT_NEXT_1] 3b (playtest_start())
			{"playtest", "playtest", "Runs bots in your draft for seconds (the "
				"game's: real time on most servers), from its start again, then "
				"puts it back at its start (as stop: what play made gone; the "
				"voxels play wrote stay). The bots are the kit/bot prefab's (a "
				"walker that does the kit/goals a player would, one at a time) "
				"and join as players do (a kit/spawner of players places them, "
				"spread around it). Outside a draft it is refused, unless main: "
				"true and the main round is Stopped (it is started for the "
				"playtest, every player in it, and stopped after). One playtest "
				"at a time on a server. Answers at once: playtest_report reads "
				"the report.",
				R"J({"type": "object", "properties": {
				"bots": {"type": "integer", "description": "1 to 8, 2 unless given"},
				"seconds": {"type": "integer", "description": "5 to 120, 30 unless given"},
				"main": {"type": "boolean", "description": "The main round, Stopped"}}})J",
				""},
			{"playtest_report", "=playtest", "The last playtest's report (while "
				"it runs, so far): each bot's finish time (a kit/goal done whose "
				"done links to no other goal) or outcome, its goals done, deaths "
				"(time, cause: the damage type and by what, place) and stuck "
				"(kit/bot's stuck output, why); stuck spots (where bots moved "
				"under 1.5 cells in 4 s, clustered within 3 cells: place, bots, "
				"times); the goal warnings at its start; a summary.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"start", "play", "Starts the round (Play): the composition runs, "
				"live, with the players in it. Edits go on while it runs. In "
				"your draft (which always runs): its round from its start again.",
				R"J({"type": "object", "properties": {}})J", ""},
			{"stop", "stop", "Ends the round (Stop): the world goes back to "
				"its start, and what play made is gone. In your draft: its round "
				"from its start again (your edits kept, the voxels play wrote "
				"too).",
				R"J({"type": "object", "properties": {}})J", ""},
			{"try_input", "try", "Running: sends value to entity id's input "
				"as a link would; what its runs emit comes in get_events. as: who "
				"set it off (the `by` its handlers get, whose scene a link by "
				"name goes to): \"nobody\" unless given (as a link from no "
				"player: a timer's), \"me\" (your body: play_join's, a player as "
				"any other), or a player's name in the round (\"this rider "
				"crashed\").",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"input": {"type": "string"}, "value": {"description":
					"As the input's type is; none for a \"none\" input"},
				"as": {"type": "string", "description":
					"\"nobody\" (unless given), \"me\" or a player's name"}},
				"required": ["id", "input"]})J", R"J({"as": "nobody"})J"},
			{"watch", "watch", "Watches entity id's outputs (one entity at a "
				"time; 0 stops): what they emit comes in get_events.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"}},
				"required": ["id"]})J", ""},
			{"clear_kept", "clear_kept", "Resets the kept state (a type's "
				"state with kept = true: what play never resets, a game's best "
				"times) of entity id's component comp to its defaults; with key, "
				"only removes that key from each kept table that has it (one "
				"player's best from kit/records' bests, by their name; refused "
				"if none has it), the rest kept. One undo.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"comp": {"type": "integer", "description": "From 0"},
				"key": {"type": "string", "description": "Only this key of the kept tables (a player's name)"}},
				"required": ["id"]})J", R"J({"comp": 0})J"},
			// [KIT_API_1]
			{"clear_old_params", "clear_old_params", "Removes the old_params "
				"of entity id's component comp: the values an upgrade of its "
				"type left out (shown in get_state, logged). One undo.",
				R"J({"type": "object", "properties": {"id": {"type": "integer"},
				"comp": {"type": "integer", "description": "From 0"}},
				"required": ["id"]})J", R"J({"comp": 0})J"},
			{"keep", "keep", "When Stopped: puts the builds the last Stop "
				"discarded (what players built and made in play) into the start: "
				"all of them, or those named in names.",
				R"J({"type": "object", "properties": {"names": {"type": "array",
				"items": {"type": "string"}}}})J", ""},
			{"set_builder", "builder", "Grants (on: true) or removes an "
				"account's edit rights. The Host's only: needs an admin token.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "The account"},
				"on": {"type": "boolean"}}, "required": ["name", "on"]})J", "",
				"admin"},
			// [KIT_PROJECT_EXPORT]
			{"export_template", "=export", "The game's start (what stop goes "
				"back to) as a Workbench template, the files the editor's Export "
				"this game zips: {game (its name), files: {path: text}, base64: "
				"{path: its bytes}}. meta.json, LICENSE (all rights reserved), "
				"composition.json, types/<name>.lua and .client.lua, items.json, "
				"sounds.json, voxels.json, prefabs.json, weaves.json; "
				"textures/<hash>.png and edits.bin (the World's hand-edited "
				"voxels and heightmap, zlib) in base64. Zipped, they are what "
				"New's Start from: From a file... takes; as a directory, what "
				"the repo's templates/ holds. warning: the experimental parts "
				"of Kit it uses (outside Kit API 1; get_guide), as publishing "
				"says them.",
				R"J({"type": "object", "properties": {}})J", ""},
			// [KIT_SCENE_PACKAGES]
			{"export_scene", "=export_scene", "One scene of the game's start "
				"as a scene package, the files the editor's Export this scene "
				"zips, as export_template gives them: meta.json (kind scene, its "
				"game), LICENSE, composition.json (the scene entity and those "
				"under it, the scenes under it among them; the rules it has from "
				"above on an entity \"Rules from above\"; \"outside\": by name, "
				"the entities outside it that its links and entity parameters "
				"name), the custom types, rows and textures it uses, edits.bin "
				"(each scene's World's). The Scenes window's Import a scene... "
				"takes the zip into another game; import_scene takes these "
				"files.",
				R"J({"type": "object", "properties": {"scene": {"type": "string",
				"description": "Its name; none: the scene the agent is in"}}})J",
				""},
			// (kit_plan 4z37i)
			{"import_scene", "import_scene", "Adds a scene package as a new "
				"scene, as the Scenes window's Import a scene... adds a file: "
				"export_scene's files and base64 (of this game or another), "
				"checked as a file is (its files, sizes, meta.json's kind and "
				"version). It gets the next free name (track, track_2...) and "
				"its entities new ids; a link or entity parameter onto an entity "
				"outside it goes to this game's entity of that name, or is left "
				"out if there is none (dropped); its custom types and rows that "
				"this game already has stay as this game's (kept). While "
				"Running, it is added unlisted. Answers {what, scene, dropped, "
				"kept}.",
				R"J({"type": "object", "properties": {
				"files": {"type": "object", "description": "export_scene's files: {path: text}"},
				"base64": {"type": "object", "description": "export_scene's base64: {path: bytes}"},
				"parent": {"type": "string", "description": "The scene it goes under; none: the root"}},
				"required": ["files"]})J", ""},
			{"list_games", "=projects", "The app's games (its saves): each "
				"one's name, bytes on disk and whether it runs. Needs an admin "
				"token, as the Games page is an admin's.",
				R"J({"type": "object", "properties": {}})J", "", "admin"},
			{"copy_game", "=copy_project", "Copies game name as a new game, "
				"to: all of it, as saved now (a running one's round and kept "
				"state too). Needs an admin token.",
				R"J({"type": "object", "properties": {"name": {"type": "string"},
				"to": {"type": "string"}}, "required": ["name", "to"]})J", "",
				"admin"},
			{"rename_game", "=rename_project", "Renames game name to to; not "
				"the running one. Needs an admin token.",
				R"J({"type": "object", "properties": {"name": {"type": "string"},
				"to": {"type": "string"}}, "required": ["name", "to"]})J", "",
				"admin"},
			// [KIT_SERVER_PUBLISH]
			{"publish_game", "server_publish", "Publishes the game's start as "
				"a template on an Aitta the server lists, as the server: its "
				"author name and key, published_by your account (shown in the "
				"release), the LICENSE naming you. Needs the right to publish as "
				"the server (the Host's to give; an admin has it). Answers when "
				"the Aitta has taken it, naming the experimental parts of Kit "
				"it uses (outside Kit API 1: they may change).",
				R"J({"type": "object", "properties": {
				"name": {"type": "string", "description": "The package's name: a-z, 0-9 and _"},
				"version": {"type": "string", "description": "SemVer; none: the one after the last published"},
				"license": {"type": "string", "enum": ["CC0-1.0", "CC-BY-4.0",
				"CC-BY-SA-4.0", "MIT", "LicenseRef-All-rights-reserved"]},
				"description": {"type": "string", "description": "300 characters at most"},
				"title": {"type": "string", "description": "40 bytes at most; none: the game's"},
				"aitta": {"type": "string", "description": "One of list_aitta's Aittas"}},
				"required": ["name", "license", "aitta"]})J", R"J({"what": "project"})J",
				"publisher"},
			{"publish_scene", "server_publish", "Publishes one scene as a scene "
				"package (export_scene's files) on an Aitta the server lists, as "
				"the server, as publish_game does.",
				R"J({"type": "object", "properties": {
				"scene": {"type": "string", "description": "Its name; none: the scene the agent is in"},
				"name": {"type": "string"}, "version": {"type": "string"},
				"license": {"type": "string", "enum": ["CC0-1.0", "CC-BY-4.0",
				"CC-BY-SA-4.0", "MIT", "LicenseRef-All-rights-reserved"]},
				"description": {"type": "string"}, "title": {"type": "string"},
				"aitta": {"type": "string"}},
				"required": ["name", "license", "aitta"]})J", R"J({"what": "scene"})J",
				"publisher"},
			{"publish_kit_package", "server_publish", "Publishes your prefabs, "
				"voxel types, item types and sounds (as Publish my prefabs... "
				"does) as a Kit package on an Aitta the server lists, as the "
				"server, its names changed to the server author's, as "
				"publish_game does.",
				R"J({"type": "object", "properties": {
				"name": {"type": "string"}, "version": {"type": "string"},
				"license": {"type": "string", "enum": ["CC0-1.0", "CC-BY-4.0",
				"CC-BY-SA-4.0", "MIT", "LicenseRef-All-rights-reserved"]},
				"description": {"type": "string"}, "aitta": {"type": "string"}},
				"required": ["name", "license", "aitta"]})J", R"J({"what": "prefabs"})J",
				"publisher"},
			{"list_aitta", "aitta_list", "The packages of a kind on the Aittas "
				"the server lists (the Host's list; no others), the newest "
				"release of each: [{aitta, key, author, name, version, title, "
				"description, game, sha256, review, buildat_version}]. game "
				"(\"<author>/<name>\", get_state's): only those made for it.",
				R"J({"type": "object", "properties": {
				"kind": {"type": "string", "enum": ["scene", "kit", "template"]},
				"game": {"type": "string"}}, "required": ["kind"]})J", ""},
			{"install_from_aitta", "aitta_install", "Fetches a package that "
				"list_aitta lists, by its key and Aitta; the server checks its "
				"signature and asks its Aitta whose key it is. A scene is added "
				"to the game as a new scene (unlisted while Running) with the "
				"scenes under it, under parent (none: the root), a Kit package "
				"(and those it depends on) is installed into it; a template "
				"(needs an admin token) goes into New's Start from.",
				R"J({"type": "object", "properties": {
				"kind": {"type": "string", "enum": ["scene", "kit", "template"]},
				"key": {"type": "string", "description": "list_aitta's key, <fp>/<name>"},
				"aitta": {"type": "string"},
				"parent": {"type": "string", "description": "A scene's: the scene it goes under"}},
				"required": ["kind", "key", "aitta"]})J",
				""},
			{"publish_log", "=publish_log", "What was published as the server: "
				"[{time, builder: {account, starport_id}, package, kind, "
				"version, sha256, aitta}], the oldest first. Needs an admin "
				"token.",
				R"J({"type": "object", "properties": {}})J", "", "admin"},
		};
		return t;
	}

	const Module::Agent *Module::agent_of(size_t peer)
	{
		auto it = m_agent_peers.find(peer);
		auto a = it == m_agent_peers.end() ? m_agents.end() :
				m_agents.find(it->second);
		return a == m_agents.end() ? nullptr : &a->second;
	}

	void Module::on_http(const network::HttpRequest &r)
	{
		if(r.path != "/api/v1/mcp")
			return;
		if(!m_mcp.call){
			m_mcp.module = MODULE;
			m_mcp.server_name = "buildat-kit";
			m_mcp.calls_per_min = AGENT_CALLS;
			m_mcp.fails_per_min = AGENT_FAILS;
			m_mcp.on_off = [this](){
				while(!m_agents.empty())
					drop_agent(m_agents.begin()->first, "agent access is off");
			};
			m_mcp.on_banned = [this](const ss_ &id){
				drop_agent(id, "its account is banned");
			};
			// The guide, as Claude Code puts it into the model's context (a
			// resource it only lists): get_guide has it whole
			m_mcp.instructions = [this](const accounts::Interface::AgentToken &at){
				return m_hosted ? agent_guide(at.name+"'s agent", false) :
						ss_("Buildat ")+BUILDAT_VERSION+" server. Its tools "
						"refuse: "+not_hosted_text();
			};
			m_mcp.list = [this](const accounts::Interface::AgentToken &at,
					json::Value &list){
				// [KIT_AGENT_FEEDBACK_1117] 14: as account_of() and
				// may_publish() see the token's agent
				bool admin = false, publisher = false;
				accounts::access(m_server, [&](accounts::Interface *i){
					admin = at.scope == "admin" && i->is_admin(at.name);
					publisher = i->is_admin(at.name) || i->has_priv(at.name,
							"publisher");
				});
				for(const AgentTool &t : agent_tools()){
					if(t.who && !(ss_(t.who) == "admin" ? admin : admin || publisher))
						continue;
					json::Value o = json::object();
					o.set("name", t.name);
					o.set("description", t.about);
					o.set("inputSchema", json::load_string(t.schema));
					list.append(o);
				}
			};
			m_mcp.has_tool = [this](const ss_ &name){
				for(const AgentTool &x : agent_tools())
					if(name == x.name)
						return true;
				return false;
			};
			m_mcp.call = [this](const accounts::Interface::AgentToken &at,
					const ss_ &name, const json::Value &args,
					accounts::mcp::Call &c){
				const AgentTool *t = nullptr;
				for(const AgentTool &x : agent_tools())
					if(name == x.name)
						t = &x;
				m_mcp_defer = 0;
				m_mcp_late.clear();
				m_mcp_pngs.clear();
				c.text = agent_tool(at, *t, args, c.failed);
				// [KIT_SERVER_PUBLISH] its answer from a thread (mcp_answer());
				// [KIT_PLAYTEST_REC] get_session's marks' pictures
				c.defer = m_mcp_defer;
				c.late = m_mcp_late;
				c.pngs.swap(m_mcp_pngs);
				m_mcp_defer = 0;
			};
		}
		m_mcp.serve(m_server, r, m_mcp_waits);
	}

	// The agent's peer, made at its first call
	size_t Module::agent_peer(const accounts::Interface::AgentToken &at)
	{
		Agent &a = m_agents[at.id];
		a.account = at.name;
		a.scope = at.scope;
		a.label = at.label;
		a.last_us = interface::os::time_us();
		if(a.peer)
			return a.peer;
		sp_<AgentBox> box = m_agent_box;
		sp_<size_t> self = std::make_shared<size_t>(0);
		network::access(m_server, [&](network::Interface *i){
			a.peer = i->add_local_peer([box, self](const ss_ &name,
					const ss_ &data){
				std::lock_guard<std::mutex> lock(box->m);
				if(!*self)
					return;
				const bool now = box->want == *self;
				if(now && name != "kit:tried" && name != "kit:fired"){
					box->got.push_back(std::make_pair(name, data));
				} else if(name == "kit:tried" || name == "kit:fired" ||
						name == "kit:warning"){
					auto &q = box->later[*self];
					q.push_back(std::make_pair(name.substr(4),
							data.substr(0, AGENT_EVENT_BYTES)));
					while(q.size() > AGENT_EVENTS)
						q.pop_front();
				}
			});
		});
		if(!a.peer){
			m_agents.erase(at.id);
			return 0;
		}
		{
			std::lock_guard<std::mutex> lock(box->m);
			*self = a.peer;
		}
		m_agent_peers[a.peer] = at.id;
		Peer &p = m_peers[a.peer];
		p.name = at.name+"'s agent";
		p.account = at.name;
		p.scene = !m_host.world_scene.empty() || m_host.scenes.empty() ?
				m_host.world_scene : m_host.scenes.begin()->first;
		log_i(MODULE, "%s (\"%s\", %s token) is here, peer %zu", cs(p.name),
				cs(at.label), cs(at.scope), a.peer);
		return a.peer;
	}

	// A token revoked, all of them (agent access off) or an account's
	// (deleted): their agents gone at once
	void Module::on_agent_revoked(const accounts::Login &l)
	{
		drop_agents(l.name.empty() ? "agent access is off" :
				"its token was revoked", [&](const ss_ &id, const Agent &){
			return l.name.empty() || id == l.name;
		});
	}

	void Module::drop_agents(const char *why,
			const std::function<bool(const ss_&, const Agent&)> &which)
	{
		sv_<ss_> ids;
		for(auto &a : m_agents)
			if(which(a.first, a.second))
				ids.push_back(a.first);
		for(const ss_ &id : ids)
			drop_agent(id, why);
	}

	void Module::drop_agent(const ss_ &id, const char *why)
	{
		auto it = m_agents.find(id);
		if(it == m_agents.end())
			return;
		const size_t peer = it->second.peer;
		// [KIT_AGENT_NEXT_2] 5: its marker cleared, its copy gone
		json::Value shown = json::object();
		shown.set("from", it->second.account+"'s agent");
		show_to(it->second.account, shown);
		m_clipboard.erase(it->second.account+"'s agent");
		// [KIT_AGENT_NEXT_1] 2: its draft ends with it (who is in it back in
		// the default), and it is back there to leave
		{
			SessionScope sc(*this, 0);
			const uint64_t sid = session_of_peer(peer);
			auto si = m_sessions.find(sid);
			if(si != m_sessions.end() && si->second->draft &&
					si->second->by == it->second.account+"'s agent")
				end_session(sid, it->second.account+"'s agent ("+why+")");
			agent_move(peer, 0);
		}
		m_agents.erase(it);
		m_agent_peers.erase(peer);
		if(peer && peer == m_cam.play_agent)
			play_end("its agent left");
		{
			SessionScope sc(*this, 0);
			auto pi = m_peers.find(peer);
			if(pi != m_peers.end()){
				log_i(MODULE, "%s left: %s", cs(pi->second.name), why);
				leave_round(peer, false);
			}
		}
		network::access(m_server, [&](network::Interface *i){
			i->remove_local_peer(peer);
		});
		m_watches.erase(peer);
		std::lock_guard<std::mutex> lock(m_agent_box->m);
		m_agent_box->later.erase(peer);
	}

	// (kit_plan 4z37i) import_scene: export_scene's files and base64 zipped
	// and added as the editor's Import a scene... adds a file
	// (add_scene_data()'s checks); the answer kit:scene's
	ss_ Module::agent_import_scene(size_t peer, const json::Value &a, bool &failed)
	{
		failed = true;
		sv_<std::pair<ss_, ss_>> files;
		size_t total = 0;
		for(const char *k : {"files", "base64"}){
			const json::Value &o = a.get(k);
			if(!o.is_undefined() && !o.is_object())
				return ss_("Refused: ")+k+" is not an object";
			for(json::Iterator it(o); o.is_object() && it; ++it){
				const ss_ name = it.key().substr(0, 201);
				if(name.empty() || name.size() > 200 || !(*it).is_string())
					return ss_("Refused: ")+k+": "+name.substr(0, 80)+": not text, "
							"or a name past 200 bytes";
				ss_ data = (*it).as_string();
				if(k[0] == 'b' && !unbase64((*it).as_string(), data))
					return "Refused: base64: "+name+" is not base64";
				total += data.size();
				if(files.size() >= 4096 || total > MAX_SCENE_UNPACKED)
					return "Refused: past 4096 files or "+
							itos(MAX_SCENE_UNPACKED >> 20)+" MiB";
				files.push_back({name, data});
			}
		}
		if(files.empty())
			return "Refused: no files (export_scene's files and base64)";
		json::Value s = json::object();
		const ss_ why = add_scene_data(peer, interface::aitta::zip_files(files),
				s, jstr(a, "parent").substr(0, 64));
		log_i(MODULE, "A scene by agent peer %zu %s: %s", peer, why.empty() ?
				"added" : "refused", cs(why.empty() ? jstr(s, "what") : why));
		if(!why.empty())
			return "Refused: "+why;
		failed = false;
		return s.stringify();
	}

	// What the agents are told while Kit is not hosted: [KIT_GAME_NOT_HOSTED]
	// no game, why the last did not load
	ss_ Module::not_hosted_text()
	{
		if(m_not_hosted.empty())
			return "Kit is not hosted by this server's app";
		ss_ s = m_not_hosted;
		while(!s.empty() && s.back() == '.')
			s.pop_back();
		return "No game is loaded on this server: "+s+". An admin joining the "
				"server opens another game or makes one";
	}

	ss_ Module::agent_tool(const accounts::Interface::AgentToken &at,
			const AgentTool &t, const json::Value &args, bool &failed)
	{
		SessionScope top(*this, 0);
		failed = true;
		if(!m_hosted)
			return not_hosted_text();
		// Before agent_peer(): a refused token makes no peer
		if(!can_edit_account(at.name))
			return "No edit rights here: "+at.name+" is not a builder";
		const size_t peer = agent_peer(at);
		if(!peer)
			return "This server runs no agents";
		const ss_ op = t.op;
		const json::Value a = args.is_object() ? args : json::object();
		// [KIT_AGENT_NEXT_1] 2: a draft made or left at the top; the rest in
		// its session (its draft's)
		if(op == "draft" || op == "leave_draft")
			return agent_draft(op == "draft", peer, failed);
		SessionScope sc(*this, session_of_peer(peer));
		Peer &p = m_peers[peer];
		if(!p.editing){
			tools(p, peer, true);
			send_builders();
		}
		failed = false;
		// [KIT_AGENT_NEXT_1] its last place
		const json::Value &lp = a.get("pos").is_array() ? a.get("pos") :
				a.get("at");
		if(op != "view" && op[0] != '=' && lp.is_array() && lp.size() == 3 &&
				lp.at(0).is_number() && lp.at(1).is_number() &&
				lp.at(2).is_number()){
			Agent &ag = m_agents[at.id];
			for(unsigned k = 0; k < 3; k++)
				ag.at[k] = std::max(-MAX_COORD, std::min(MAX_COORD,
						lp.at(k).as_number()));
			ag.has_at = true;
			ag.at_scene = p.scene;
		}
		if(op[0] == '=')
			return agent_read(p, peer, op, a, failed);
		if(op == "import_scene")
			return agent_import_scene(peer, a, failed);
		if(op == "duplicate_scene"){
			json::Value s = json::object();
			const ss_ why = duplicate_scene(peer, jstr(a, "name").substr(0, 64),
					s);
			failed = !why.empty();
			return failed ? "Refused: "+why : s.stringify();
		}
		if(op == "view")
			return agent_view(p, peer, a, failed);
		if(op.compare(0, 5, "play_") == 0)
			return agent_play(op, p, peer, a, failed);
		if(op == "set_voxel")
			return agent_voxels(p, peer, a, failed);
		// [KIT_AGENT_NEXT_1] 2, 3b
		if(op == "publish")
			return agent_publish(peer, a, failed);
		if(op == "checkpoint" || op == "restore")
			return agent_checkpoint(op == "restore", p, a, failed);
		if(op == "playtest")
			return playtest_start(p, a, failed);
		if((op == "play" || op == "stop") && in_draft() &&
				!active_session()->bench){
			if(m_test.on && m_test.session == m_active){
				failed = true;
				return "Refused: a playtest runs in your draft (playtest_report)";
			}
			draft_again();
			return "Your draft's round runs from its start again (a draft always "
					"runs): what play made is gone, each component is at its "
					"start, and your edits are kept";
		}
		// [KIT_CUSTOM_TYPES] outside kit:edit (its 4096 bytes)
		if(op == "type_put" || op == "type_delete" || op == "type_edit"){
			const ss_ name = local_name(jstr(a, "name"));
			auto had = m_local_types.find(name);
			ss_ source = jstr(a, "source"), client = jstr(a, "client"), what,
					why;
			// [KIT_AGENT_FEEDBACK_1117] 2: a put's client left out keeps the
			// type's; 1: an edit's find-and-replace over its files
			if(had != m_local_types.end() && (op == "type_edit" ||
					!a.get("client").is_string()))
				client = jstr(had->second, "client");
			if(op == "type_edit"){
				failed = true;
				if(had == m_local_types.end())
					return "Refused: no custom type "+name.substr(0, 80)+
							" (put_type makes one)";
				source = jstr(had->second, "source");
				why = type_edits(a.get("edits"), source, client);
				if(!why.empty())
					return "Refused: "+why+"; nothing changed";
			}
			m_edit_what.clear();
			failed = !put_local(p, name, op == "type_delete", source, client,
					what, why);
			return failed ? "Refused: "+why : what;
		}
		// [KIT_AGENT_VISUALS] a texture as a client's "kit:texture" uploads
		// it (store_texture()'s checks), and a voxel type wearing it if asked
		if(op == "texture_put"){
			failed = true;
			ss_ name, made;
			const json::Value &rj = a.get("recipe");
			if(!rj.is_undefined()){
				// [KIT_TEXTURE_DESIGNER] a recipe texture, as the designer's
				// Save makes one (its "weave" op)
				ss_ recipe, why;
				if(rj.is_string())
					recipe = rj.as_string();
				else if(!weave_pack(rj, recipe, why))
					return "Refused: recipe: "+why;
				if(!weave_ok(recipe))
					return "Refused: recipe: weave1's compact form or a table";
				json::Value e = json::object();
				e.set("op", "weave");
				e.set("name", jstr(a, "name"));
				e.set("recipe", recipe);
				m_edit_what.clear();
				ss_ refused, warnings;
				if(!agent_edit(peer, e, refused, warnings))
					return "Refused: "+refused+warnings;
				name = weave_texture(recipe);
				made = m_edit_what+": "+name;
			} else {
				ss_ b64 = jstr(a, "png"), png, why;
				// (a data URL's head too)
				if(b64.compare(0, 5, "data:") == 0 && b64.find(',') != ss_::npos)
					b64 = b64.substr(b64.find(',') + 1);
				if(b64.size() > (MAX_TEXTURE_BYTES + 2) / 3 * 4 + 4096 ||
						!unbase64(b64, png))
					return "Refused: png: a PNG's bytes in base64, "+
							itos(MAX_TEXTURE_BYTES >> 10)+" KiB at most; or "
							"a recipe";
				name = store_texture(png, why);
				if(name.empty())
					return "Refused: "+why;
				log_i(MODULE, "%s uploaded texture %s", cs(p.name), cs(name));
				send_state_all();
				made = "Texture "+name;
			}
			failed = false;
			const json::Value &v = a.get("voxel");
			if(!v.is_object())
				return rj.is_undefined() ? name : made+" (a voxel type's "
						"texture, top or bottom)";
			json::Value e = v.deepcopy();
			const ss_ face = jstr(v, "face", "all");
			e.del_key("face");
			e.set("op", "voxel");
			e.set(face == "top" || face == "bottom" ? face : ss_("texture"),
					name);
			ss_ refused, warnings;
			if(!agent_edit(peer, e, refused, warnings)){
				failed = true;
				return made+"; the voxel type refused: "+refused+warnings;
			}
			return made+"; voxel type "+builder_author(author_of(p))+"/"+
					jstr(v, "name")+" wears it"+(face == "top" ||
					face == "bottom" ? " on its "+face : ss_())+warnings;
		}
		// [KIT_AGENT_NEXT_2]
		if(op == "batch" || op == "scatter"){
			// ([KIT_BUILD_SLICED] its builds one call each: one answer)
			m_build_sync++;
			const ss_ r = agent_batch(op == "scatter", p, peer, a, failed);
			m_build_sync--;
			return r;
		}
		if(op == "show")
			return agent_show(p, peer, a, failed);
		if(op == "sound")
			return agent_put_sound(p, peer, a, failed);
		return agent_op(p, peer, t, a, failed);
	}

	// The edit as an editor's client sends it
	ss_ Module::agent_op(Peer &p, size_t peer, const AgentTool &t,
			const json::Value &a, bool &failed)
	{
		const ss_ op = t.op;
		json::Value e = t.defaults[0] ? json::load_string(t.defaults) :
				json::object();
		const json::Value schema = json::load_string(t.schema);
		for(json::Iterator it(schema.get("properties")); it; ++it)
			if(!a.get(it.key()).is_undefined())
				e.set(it.key(), a.get(it.key()));
		e.set("op", op);
		m_edit_what.clear();
		const bool ran = m_session.running;
		ss_ refused, warnings;
		if(!agent_edit(peer, e, refused, warnings)){
			failed = true;
			return "Refused: "+refused+warnings;
		}
		// [KIT_BUILD_SLICED] a build it started under way: the answer as it
		// ends (build_land()), the edit's as one call's
		for(SlicedBuild &b : m_sliced)
			if(!b.live && b.peer == peer && b.bound && !b.mcp && !m_build_sync){
				b.mcp = true;
				m_mcp_defer = peer;
				m_mcp_late = "Still going after 8 s: "+itos(b.id)+"'s build under "
						"way; get_state's generators say when it ends (building, "
						"last)";
			}
		return (!m_edit_what.empty() ? m_edit_what : m_session.running != ran ?
				ss_(m_session.running ? "Running" : "Ended: the world at its "
				"start") : op == "scene" ? "In the scene "+p.scene :
				op == "try" || op == "watch" ? ss_("Done: get_events reads "
				"what comes") : ss_("Done"))+warnings;
	}

	// An edit through on_edit() as the agent's peer, what Kit sends it then
	// (its refusal, warnings) read back
	bool Module::agent_edit(size_t peer, const json::Value &e, ss_ &refused,
			ss_ &warnings)
	{
		{
			std::lock_guard<std::mutex> lock(m_agent_box->m);
			m_agent_box->want = peer;
			m_agent_box->got.clear();
		}
		on_edit(network::Packet(peer, "kit:edit", e.stringify()));
		sv_<std::pair<ss_, ss_>> got;
		{
			std::lock_guard<std::mutex> lock(m_agent_box->m);
			m_agent_box->want = 0;
			got.swap(m_agent_box->got);
		}
		for(auto &g : got){
			if(g.first == "kit:edit_refused")
				refused += (refused.empty() ? "" : "\n")+g.second;
			else if(g.first == "kit:warning")
				warnings += "\n"+g.second;
			// [KIT_AGENT_NEXT_2] a terrain edit's text (it has no m_edit_what)
			else if(g.first == "kit:terrain")
				m_edit_what = jstr(json::load_string(g.second.c_str()), "what");
		}
		return refused.empty();
	}

	// set_voxels: Kit's set_voxel each cell of the box, its undos one
	// ([KIT_AGENT_NEXT_2] all: a cell refused fails it, for a batch)
	ss_ Module::agent_voxels(Peer &p, size_t peer, const json::Value &a, bool &failed,
			bool all)
	{
		static const int64_t MAX_CELLS = 512;
		failed = true;
		int at[3], n[3] = {1, 1, 1};
		const json::Value &aj = a.get("at"), &nj = a.get("size");
		for(unsigned k = 0; k < 3; k++){
			if(!aj.is_array() || aj.size() != 3 || !aj.at(k).is_number() ||
					std::fabs(aj.at(k).as_number()) > MAX_COORD)
				return "at: three whole numbers within "+itos((int)MAX_COORD);
			at[k] = (int)std::floor(aj.at(k).as_number());
			if(nj.is_undefined())
				continue;
			if(!nj.is_array() || nj.size() != 3 || !nj.at(k).is_number() ||
					nj.at(k).as_number() < 1 || nj.at(k).as_number() > MAX_CELLS)
				return "size: three whole numbers 1 or more";
			n[k] = (int)nj.at(k).as_number();
		}
		if((int64_t)n[0] * n[1] * n[2] > MAX_CELLS)
			return "size: "+itos(MAX_CELLS)+" cells at most";
		json::Value e = json::object();
		e.set("op", "set_voxel");
		e.set("voxel", jstr(a, "voxel").substr(0, 130));
		for(const char *k : {"param", "tint"})
			if(!a.get(k).is_undefined())
				e.set(k, a.get(k));
		std::deque<Change> &u = m_undo[p.name];
		const Change *mine = nullptr;
		ss_ refused, warnings;
		int64_t done = 0;
		for(int y = 0; y < n[1] && refused.empty(); y++)
		for(int z = 0; z < n[2] && refused.empty(); z++)
		for(int x = 0; x < n[0] && refused.empty(); x++){
			json::Value pos = json::array();
			for(int c : {at[0] + x, at[1] + y, at[2] + z})
				pos.append((int64_t)c);
			e.set("pos", pos);
			const Change *was = u.empty() ? nullptr : &u.back();
			if(!agent_edit(peer, e, refused, warnings))
				break;
			done++;
			// (none if routed to an owner)
			Change *now = u.empty() || &u.back() == was ? nullptr : &u.back();
			if(!now)
				continue;
			if(!mine){
				mine = now;
				continue;
			}
			// The older one of a cell kept (its images may meet this box)
			Change &m = u[u.size() - 2];
			for(auto &c : now->cells)
				m.cells.insert(c);
			u.pop_back();
		}
		failed = done == 0 || (all && !refused.empty());
		json::Value from = json::array(), size = json::array();
		for(int k = 0; k < 3; k++){
			from.append((int64_t)at[k]);
			size.append((int64_t)n[k]);
		}
		const ss_ voxel = jstr(e, "voxel");
		const ss_ what = (voxel == "air" ? ss_("dug ") : "placed "+voxel+
				" in ")+itos(done)+" of "+itos((int64_t)n[0] * n[1] * n[2])+
				" cells of the box "+size.stringify()+" at "+from.stringify()+
				(done ? ", one undo" : ss_());
		if(done)
			log_i(MODULE, "%s: %s", cs(p.name), cs(what));
		return what+(refused.empty() ? ss_() : "; refused: "+refused)+warnings;
	}

	ss_ Module::agent_batch(bool scatter, Peer &p, size_t peer, const json::Value &a,
			bool &failed)
	{
		static const std::set<ss_> OK = {"place", "place_prefab",
			"set_param", "link", "unlink", "delete", "move", "rename",
			"set_comments", "add_component", "remove_component", "set_parent",
			"duplicate", "set_voxels", "edit_voxels", "edit_terrain"};
		failed = true;
		sv_<std::pair<const AgentTool*, json::Value>> ops;
		ss_ why, title;
		if(scatter && !scatter_ops(p, a, ops, title, why))
			return "Refused: "+why;
		const json::Value &oj = a.get("ops");
		if(!scatter && (!oj.is_array() || oj.size() == 0 ||
				oj.size() > MAX_BATCH))
			return "Refused: ops: a list of 1 to "+itos(MAX_BATCH)+
					" {tool, args}";
		for(unsigned i = 0; !scatter && i < oj.size(); i++){
			const json::Value &o = oj.at(i);
			const ss_ name = jstr(o, "tool"), k = "op "+itos(i)+": ";
			const AgentTool *t = nullptr;
			for(const AgentTool &x : agent_tools())
				if(name == x.name)
					t = &x;
			if(!t)
				return "Refused: "+k+"no tool \""+name.substr(0, 64)+"\"; nothing "
						"changed";
			if(!OK.count(name))
				return "Refused: "+k+"a batch has no "+name+" (its tools: place, "
						"place_prefab, set_param, link, unlink, delete, move, "
						"rename, set_comments, add_component, remove_component, "
						"set_parent, duplicate, set_voxels, edit_voxels, "
						"edit_terrain); nothing changed";
			const json::Value args = o.get("args").is_object() ?
					o.get("args") : json::object();
			if(!o.get("args").is_undefined() && !o.get("args").is_object())
				return "Refused: "+k+"args: an object; nothing changed";
			const json::Value schema = json::load_string(t->schema);
			const json::Value &req = schema.get("required");
			for(unsigned r = 0; r < req.size(); r++)
				if(args.get(req.at(r).as_string()).is_undefined())
					return "Refused: "+k+name+" needs "+req.at(r).as_string()+
							"; nothing changed";
			with_ids(args, i, nullptr, why);
			if(!why.empty())
				return "Refused: "+k+why+"; nothing changed";
			ops.push_back(std::make_pair(t, args));
		}
		if(!scatter)
			title = "batch of "+itos(ops.size())+" edits";
		// The cells and samples it writes at most, each op's box
		auto vol = [](const json::Value &s){
			int64_t c = 1;
			for(unsigned k = 0; k < 3; k++)
				c *= s.is_array() && s.size() == 3 && s.at(k).is_number() ?
						(int64_t)std::max(1.0, std::min(1e4,
						std::fabs(s.at(k).as_number()))) : 1;
			return c;
		};
		auto ci = m_clipboard.find(p.name);
		int64_t cells = 0, samples = 0, clip = ci == m_clipboard.end() ? 0 :
				vol(ci->second.get("voxels").get("size"));
		for(auto &o : ops){
			const ss_ n = o.first->name, act = jstr(o.second, "action");
			const json::Value &ar = o.second.get("area");
			if(n == "set_voxels" || (n == "edit_voxels" && act != "copy" &&
					act != "paste"))
				cells += vol(o.second.get("size")) * (act == "move" ? 2 : 1);
			if(n == "edit_voxels" && act == "copy")
				clip = vol(o.second.get("size"));
			if(n == "edit_voxels" && act == "paste")
				cells += clip;
			if(n == "place_prefab" && prefab(jstr(o.second, "prefab")))
				cells += vol(prefab(jstr(o.second, "prefab"))->get("voxels").
						get("size"));
			if(n == "edit_terrain" && ar.is_array() && ar.size() == 4)
				samples += (int64_t)(std::min(1e4, std::fabs(ar.at(2u).as_number() -
						ar.at(0u).as_number())) + 1) * (int64_t)(std::min(1e4,
						std::fabs(ar.at(3u).as_number() - ar.at(1u).as_number())) + 1);
		}
		if(cells > MAX_REGION_CELLS || samples > (int64_t)MAX_AREA * MAX_AREA)
			return "Refused: the "+ss_(scatter ? "copies" : "ops")+" write up to "+
					itos(cells)+" cells and "+itos(samples)+" ground samples; one "
					"call writes "+itos(MAX_REGION_CELLS)+" and "+itos((int64_t)MAX_AREA *
					MAX_AREA)+" at most; nothing changed";
		// Run on an undo stack of their own
		std::deque<Change> &u = m_undo[p.name], kept;
		kept.swap(u);
		Change all;
		std::set<uint64_t> had;
		auto take = [&]{
			for(const Change &c : u){
				for(auto &b : c.before)
					if(had.insert(b.first).second)
						all.before.push_back(b);
				all.cells.insert(c.cells.begin(), c.cells.end());
				all.samples.insert(c.samples.begin(), c.samples.end());
				all.hm_marks.insert(c.hm_marks.begin(), c.hm_marks.end());
				all.decor.insert(all.decor.end(), c.decor.begin(), c.decor.end());
				all.decor_gone.insert(all.decor_gone.end(), c.decor_gone.begin(),
						c.decor_gone.end());
				if(!all.scene)
					all.scene = c.scene;
			}
			u.clear();
		};
		sv_<uint64_t> made;
		ss_ out, refused;
		m_batch = true;
		for(size_t i = 0; i < ops.size() && refused.empty(); i++){
			why.clear();
			const json::Value args = with_ids(ops[i].second, i, &made, why);
			const uint64_t next0 = m_next_id;
			bool f = false;
			ss_ text = !why.empty() ? why : ss_(ops[i].first->op) == "set_voxel" ?
					agent_voxels(p, peer, args, f, true) :
					agent_op(p, peer, *ops[i].first, args, f);
			take();
			made.push_back(m_next_id > next0 ? next0 : 0);
			if(text.compare(0, 9, "Refused: ") == 0)
				text = text.substr(9);
			if(f || !why.empty())
				refused = "op "+itos(i)+" ("+ops[i].first->name+") refused: "+text;
			else
				out += "\n"+itos(i)+" "+ops[i].first->name+": "+text;
		}
		m_batch = false;
		const bool voxels = !all.cells.empty() || !all.samples.empty() ||
				!all.decor.empty() || !all.decor_gone.empty();
		if(!refused.empty()){
			// Those before it taken back, as an undo does
			if(voxels)
				undo_terrain(all, p);
			if(!all.before.empty())
				commit(all.before, nullptr);
			u.swap(kept);
			log_i(MODULE, "%s's %s: %s; taken back", cs(p.name), cs(title),
					cs(refused));
			return "Refused: "+refused+"; those before it taken back, nothing "
					"changed";
		}
		u.swap(kept);
		if(!all.before.empty() || voxels){
			all.stroke = all.before.empty() ? -2 : voxels ? -3 : -1;
			u.push_back(all);
			while(u.size() > UNDO_MAX)
				u.pop_front();
		}
		failed = false;
		history(p.name, title);
		log_i(MODULE, "%s: %s, %zu entities and %zu cells, one undo", cs(p.name),
				cs(title), all.before.size(), all.cells.size());
		return title+", one undo:"+out;
	}

	// A batch op's args with each {"id_of": k} as the id op k made (made
	// null: only checked); why set if one is wrong
	json::Value Module::with_ids(const json::Value &v, size_t i,
			const sv_<uint64_t> *made, ss_ &why)
	{
		if(v.is_object() && !v.get("id_of").is_undefined()){
			const json::Value &k = v.get("id_of");
			if(v.size() != 1 || !k.is_number() || k.as_number() < 0 ||
					k.as_number() >= i || k.as_number() != std::floor(k.as_number())){
				why = "{\"id_of\": k}: k an op before this one";
				return v;
			}
			const size_t n = (size_t)k.as_number();
			if(made && !(*made)[n])
				why = "op "+itos(n)+" made no entity";
			return made ? json::Value((int64_t)(*made)[n]) : v;
		}
		if(v.is_array()){
			json::Value out = json::array();
			for(unsigned n = 0; n < v.size(); n++)
				out.append(with_ids(v.at(n), i, made, why));
			return out;
		}
		if(v.is_object()){
			json::Value out = json::object();
			for(json::Iterator it(v); it; ++it)
				out.set(it.key(), with_ids(*it, i, made, why));
			return out;
		}
		return v;
	}

	// scatter_prefab's places as place_prefab ops: count at random in area
	// (spacing apart; seeded) or along path every spacing, each on the
	// ground unless ground: false
	// simplified: a voxel World's ground is its generator's (get_ground's),
	// hand edits not seen
	bool Module::scatter_ops(const Peer &p, const json::Value &a,
			sv_<std::pair<const AgentTool*, json::Value>> &ops, ss_ &title,
			ss_ &why)
	{
		const AgentTool *t = nullptr;
		for(const AgentTool &x : agent_tools())
			if(ss_(x.name) == "place_prefab")
				t = &x;
		const ss_ name = jstr(a, "prefab");
		if(!prefab(name)){
			why = "no prefab \""+name.substr(0, 130)+"\" (list_prefabs)";
			return false;
		}
		const json::Value &area = a.get("area"), &path = a.get("path"),
				&tj = a.get("turn");
		if(area.is_undefined() == path.is_undefined()){
			why = "area or path, one of them";
			return false;
		}
		auto num = [&](const char *k, double lo, double hi, double def,
				double &out){
			const json::Value &v = a.get(k);
			out = v.is_undefined() ? def : v.is_number() ? v.as_number() : NAN;
			if(!(out >= lo && out <= hi))
				why = ss_(k)+": "+dtos(lo)+" to "+dtos(hi);
			return why.empty();
		};
		double count, spacing, seed;
		if(!num("count", 1, MAX_BATCH, area.is_undefined() ? MAX_BATCH : 8,
				count) || !num("spacing", 0.5, 1024, 4, spacing) ||
				!num("seed", 0, 4294967295.0, 0, seed))
			return false;
		const bool any_turn = tj.is_string() && tj.as_string() == "random";
		if(!tj.is_undefined() && !any_turn && !(tj.is_number() &&
				std::fabs(tj.as_number()) <= 3600 &&
				std::fmod(tj.as_number(), 90.0) == 0)){
			why = "turn: a multiple of 90 degrees, or \"random\"";
			return false;
		}
		std::mt19937 rng((uint32_t)seed);
		sv_<std::array<double, 3>> at;
		auto coords = [&](const json::Value &v, unsigned n){
			bool ok = v.is_array() && v.size() == n;
			for(unsigned k = 0; ok && k < n; k++)
				ok = v.at(k).is_number() && std::fabs(v.at(k).as_number()) <=
						MAX_COORD;
			return ok;
		};
		if(!area.is_undefined()){
			if(!coords(area, 4)){
				why = "area: [x0, z0, x1, z1] within "+itos((int)MAX_COORD);
				return false;
			}
			const int x0 = (int)std::ceil(std::min(area.at(0u).as_number(),
					area.at(2u).as_number())), x1 = (int)std::floor(std::max(
					area.at(0u).as_number(), area.at(2u).as_number())),
					z0 = (int)std::ceil(std::min(area.at(1u).as_number(),
					area.at(3u).as_number())), z1 = (int)std::floor(std::max(
					area.at(1u).as_number(), area.at(3u).as_number()));
			for(int tries = 0; x0 <= x1 && z0 <= z1 && at.size() < count &&
					tries < 64 * count; tries++){
				const double x = x0 + (int)(rng() % (uint32_t)(x1 - x0 + 1)),
						z = z0 + (int)(rng() % (uint32_t)(z1 - z0 + 1));
				bool near = false;
				for(auto &q : at)
					near = near || (q[0] - x) * (q[0] - x) + (q[2] - z) *
							(q[2] - z) < spacing * spacing;
				if(!near)
					at.push_back({{x, 0, z}});
			}
		} else {
			bool ok = path.is_array() && path.size() >= 2 && path.size() <= 64;
			for(unsigned i = 0; ok && i < path.size(); i++)
				ok = coords(path.at(i), 3);
			if(!ok){
				why = "path: 2 to 64 points [x, y, z] within "+itos((int)MAX_COORD);
				return false;
			}
			// Every spacing along it from its first point
			double d = 0;
			for(unsigned i = 0; i + 1 < path.size() && at.size() < count; i++){
				double s[3], e[3];
				for(unsigned k = 0; k < 3; k++){
					s[k] = path.at(i).at(k).as_number();
					e[k] = path.at(i + 1).at(k).as_number();
				}
				const double len = std::sqrt((e[0] - s[0]) * (e[0] - s[0]) +
						(e[1] - s[1]) * (e[1] - s[1]) + (e[2] - s[2]) * (e[2] - s[2]));
				for(; d <= len + 1e-9 && at.size() < count; d += spacing){
					const double f = len > 0 ? d / len : 0;
					at.push_back({{s[0] + (e[0] - s[0]) * f, s[1] + (e[1] - s[1]) * f,
							s[2] + (e[2] - s[2]) * f}});
				}
				d -= len;
			}
		}
		// On the ground: a heightmap's surface, else the top cell's face
		size_t past = 0;
		if(!a.get("ground").is_false()){
			World *pw = world_named(p.scene);
			if(!pw || !pw->world_scene || pw->wp.none() || (!pw->wp.heightmap() &&
					pw->wp.generator == "empty")){
				why = "the scene has no ground (ground: false places at the "
						"path's own heights)";
				return false;
			}
			const world::Params &wp = pw->wp;
			sv_<std::array<double, 3>> on;
			if(wp.heightmap()){
				heightmap::access(m_server, pw->world_scene,
						[&](heightmap::Instance *map){
					for(auto &q : at){
						const int sx = (int)std::floor(q[0] + 0.5) - hm_ox(map),
								sz = (int)std::floor(q[2] + 0.5) - hm_oz(map);
						if(sx < 0 || sz < 0 || sx >= map->samples_x() ||
								sz >= map->samples_z())
							continue;
						on.push_back({{q[0], map->get_height(sx, sz), q[2]}});
					}
				});
			} else {
				world::Heights h;
				h.p = wp;
				valleys_query(h);
				if(h.p.generator == "valleys" && !h.valleys){
					why = "the valleys generator needs builtin/luanti_mapgen";
					return false;
				}
				sv_<int> top;
				for(auto &q : at){
					const int wx = (int)std::floor(q[0] + 0.5),
							wz = (int)std::floor(q[2] + 0.5);
					if(wp.finite() && !wp.in_map(wx, wz))
						continue;
					h.tops(wx, wz, 1, 1, top);
					on.push_back({{q[0], top[0] + 0.5, q[2]}});
				}
			}
			past = at.size() - on.size();
			at.swap(on);
		}
		if(at.empty()){
			why = "no place for a copy (the area past the map, or spacing "
					"wider than it)";
			return false;
		}
		for(auto &q : at){
			json::Value o = json::object(), pos = json::array();
			for(int k = 0; k < 3; k++)
				pos.append(std::round(q[k] * 100) / 100);
			o.set("prefab", name);
			o.set("pos", pos);
			if(any_turn)
				o.set("turn", (int64_t)(rng() % 4 * 90));
			else if(tj.is_number())
				o.set("turn", tj);
			for(const char *k : {"free", "detached"})
				if(a.get(k).is_boolean())
					o.set(k, a.get(k));
			ops.push_back(std::make_pair(t, o));
		}
		title = "scatter_prefab "+name+": "+itos(ops.size())+" copies"+
				(ops.size() < count && !area.is_undefined() ? " of "+
				itos((int64_t)count)+" (no room for more "+dtos(spacing)+
				" apart)" : ss_())+(past ? ", "+itos(past)+" places past the "
				"map skipped" : ss_());
		return true;
	}

	// ---- [KIT_AGENT_NEXT_2] 5: show, the agent's marker in its builder's
	// clients: "kit:agent_show" {from, color, at, box, ids: [{id, at}],
	// label} (none of them: cleared); and its cursor and selection in every
	// builder's editor (focus)
	// simplified: a client joining later has none of it until the next show
	ss_ Module::agent_show(Peer &p, size_t peer, const json::Value &a, bool &failed)
	{
		failed = true;
		const json::Value &at = a.get("at"), &box = a.get("box"),
				&ids = a.get("ids"), &label = a.get("label");
		if(!at.is_undefined() && !pos_ok(at))
			return "Refused: at: three numbers within "+itos((int)MAX_COORD);
		bool ok = box.is_undefined() || (box.is_array() && box.size() == 6);
		for(unsigned k = 0; ok && !box.is_undefined() && k < 6; k++)
			ok = box.at(k).is_number() && std::fabs(box.at(k).as_number()) <=
					MAX_COORD;
		if(!ok)
			return "Refused: box: [x0, y0, z0, x1, y1, z1] within "+
					itos((int)MAX_COORD);
		if(!ids.is_undefined() && !(ids.is_array() && ids.size() <= 32))
			return "Refused: ids: 32 entities' ids at most";
		if(!label.is_undefined() && !(label.is_string() &&
				label.as_string().size() <= 80))
			return "Refused: label: 80 bytes at most";
		json::Value m = json::object(), il = json::array();
		m.set("from", p.name);
		m.set("color", COLORS[std::max(0, p.color) % NUM_COLORS]);
		for(unsigned k = 0; k < ids.size(); k++){
			const json::Value &v = ids.at(k);
			auto e = v.is_number() && v.as_number() >= 0 ?
					m_entities.find((uint64_t)v.as_number()) : m_entities.end();
			if(e == m_entities.end())
				return "Refused: ids: no entity "+v.stringify().substr(0, 40);
			double w[3];
			world_of(e->second, w);
			json::Value o = json::object();
			o.set("id", (int64_t)e->first);
			o.set("at", vec1(w));
			il.append(o);
		}
		if(!at.is_undefined())
			m.set("at", at);
		if(!box.is_undefined())
			m.set("box", box);
		if(il.size())
			m.set("ids", il);
		if(!label.is_undefined())
			m.set("label", label);
		const bool clear = m.size() == 2;
		json::Value f = json::object();
		f.set("op", "focus");
		f.set("sel", il.size() ? il.at(0u).get("id") : json::Value((int64_t)0));
		f.set("cursor", at.is_undefined() ? json::null() : at);
		ss_ refused, warnings;
		agent_edit(peer, f, refused, warnings);
		const size_t n = show_to(p.account, m);
		failed = false;
		log_i(MODULE, "%s %s: %zu clients of %s's", cs(p.name), clear ?
				"cleared its marker" : "shows a marker", n, cs(p.account));
		return ss_(clear ? "Cleared" : "Shown")+" in "+itos(n)+" client(s) of "+
				p.account+"'s"+(n ? ss_() : " (none connected: the builders' "
				"editors still show your cursor and selection)");
	}

	// "kit:agent_show" m to an account's clients (not its agents', not the
	// server's camera); how many
	size_t Module::show_to(const ss_ &account, const json::Value &m)
	{
		sv_<size_t> theirs;
		if(m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				theirs = i->find_peers(account);
			});
		size_t n = 0;
		const ss_ data = m.stringify();
		network::access(m_server, [&](network::Interface *i){
			for(size_t c : theirs)
				if(c != m_cam.peer && !agent_of(c)){
					i->send(c, "kit:agent_show", data);
					n++;
				}
		});
		return n;
	}

	// ---- [KIT_AGENT_NEXT_2] 6: put_sound, a sound made as the editor's
	// sound designer makes one (its "sound" op), from blip1's compact form or
	// its table (packed here as extensions/blip/blip_gen.lua packs it)
	ss_ Module::agent_put_sound(Peer &p, size_t peer, const json::Value &a,
			bool &failed)
	{
		failed = true;
		const ss_ name = jstr(a, "name");
		json::Value e = json::object(), t;
		e.set("name", name);
		ss_ params, why;
		if(a.get("delete").is_true()){
			e.set("op", "sound_delete");
		} else {
			const json::Value &s = a.get("sound");
			if(s.is_string())
				params = s.as_string();
			else if(!s.is_object() || !blip_pack(s, params, why))
				return "Refused: sound: "+(why.empty() ? ss_("blip1's compact "
						"form or a table") : why);
			if(params.size() > MAX_SOUND || !blip_unpack(params, t, why))
				return "Refused: sound: "+(why.empty() ? "at most "+
						itos(MAX_SOUND)+" characters" : why);
			e.set("op", "sound");
			e.set("params", params);
		}
		m_edit_what.clear();
		ss_ refused, warnings;
		if(!agent_edit(peer, e, refused, warnings))
			return "Refused: "+refused+warnings;
		failed = false;
		return m_edit_what+(params.empty() ? ss_() : ": "+params)+warnings;
	}

	const sv_<Module::BlipParam> &Module::blip_params()
	{
		static const sv_<BlipParam> t = {
			{"env_attack", 0, 1, 0}, {"env_sustain", 0, 1, 0.3},
			{"env_punch", 0, 1, 0}, {"env_decay", 0, 1, 0.4},
			{"base_freq", 0, 1, 0.3}, {"freq_limit", 0, 1, 0},
			{"freq_ramp", -1, 1, 0}, {"freq_dramp", -1, 1, 0},
			{"vib_strength", 0, 1, 0}, {"vib_speed", 0, 1, 0},
			{"arp_mod", -1, 1, 0}, {"arp_speed", 0, 1, 0}, {"duty", 0, 1, 0},
			{"duty_ramp", -1, 1, 0}, {"repeat_speed", 0, 1, 0},
			{"pha_offset", -1, 1, 0}, {"pha_ramp", -1, 1, 0},
			{"lpf_freq", 0, 1, 1}, {"lpf_ramp", -1, 1, 0},
			{"lpf_resonance", 0, 1, 0}, {"hpf_freq", 0, 1, 0},
			{"hpf_ramp", -1, 1, 0}, {"volume", 0, 1, 0.5},
			{"trem_depth", 0, 1, 0}, {"trem_speed", 0, 1, 0},
			{"crackle", 0, 1, 0}, {"pluck", 0, 1, 0}};
		return t;
	}

	// A sound's table (blip_gen.lua's G.params() of one: wave, seed, the
	// parameters by name, clamped, the others the defaults; layers: up to
	// 15 more, each with at) packed as G.pack() packs it
	bool Module::blip_pack(const json::Value &t, ss_ &out, ss_ &why,
			bool layer)
	{
		auto put = [&](int64_t v, int chars){
			for(int i = chars - 1; i >= 0; i--)
				out += blip_b64()[(v >> (6 * i)) & 63];
		};
		int wave = 0;
		double at = 0;
		int64_t seed = 0;
		sv_<double> v;
		for(const BlipParam &d : blip_params())
			v.push_back(d.def);
		for(json::Iterator it(t); it; ++it){
			const ss_ k = it.key();
			const json::Value &x = *it;
			size_t i = 0;
			while(i < v.size() && k != blip_params()[i].name)
				i++;
			if(k == "v" && !(x.is_number() && x.as_number() == 1)){
				why = "v: 1 (blip1)";
			} else if(k == "wave"){
				while(wave < 5 && !(x.is_string() && x.as_string() ==
						blip_waves()[wave]))
					wave++;
				if(wave == 5)
					why = "wave: square, saw, sine, noise or triangle";
			} else if(k == "seed"){
				if(!(x.is_number() && x.as_number() == std::floor(x.as_number()) &&
						x.as_number() >= 0 && x.as_number() <= 16777215))
					why = "seed: a whole number 0...16777215";
				else
					seed = (int64_t)x.as_number();
			} else if(k == "at" && layer){
				if(!x.is_number())
					why = "a layer's at: a number (seconds)";
				else
					at = std::max(0.0, std::min(4.095, x.as_number()));
			} else if(k == "layers" && !layer){
				if(!x.is_array() || x.size() > 15)
					why = "layers: a list of 15 at most";
			} else if(k != "v" && i == v.size()){
				why = "no parameter "+k.substr(0, 40);
			} else if(i < v.size()){
				if(!x.is_number())
					why = k+": a number";
				else
					v[i] = std::max(blip_params()[i].lo, std::min(
							blip_params()[i].hi, x.as_number()));
			}
			if(!why.empty())
				return false;
		}
		if(layer){
			out += "+";
			put((int64_t)std::floor(at * 1000 + 0.5), 2);
		} else {
			out = "blip1:";
		}
		put(wave, 1);
		bool ext = false;
		for(size_t i = 0; i < v.size(); i++){
			if(i < BLIP_SFXR)
				put(blip_q(blip_params()[i], v[i]), 2);
			else
				ext = ext || blip_q(blip_params()[i], v[i]) !=
						blip_q(blip_params()[i], blip_params()[i].def);
		}
		put(seed, 4);
		for(size_t i = BLIP_SFXR; ext && i < v.size(); i++)
			put(blip_q(blip_params()[i], v[i]), 2);
		const json::Value &ls = t.get("layers");
		for(unsigned i = 0; !layer && i < ls.size(); i++){
			if(!ls.at(i).is_object()){
				why = "layers: tables";
				return false;
			}
			if(!ls.at(i).get("layers").is_undefined()){
				why = "a layer with layers of its own";
				return false;
			}
			if(!blip_pack(ls.at(i), out, why, true))
				return false;
		}
		return true;
	}

	// The compact form as a table (blip_gen.lua's G.unpack(), its numbers
	// to 4 places: packed again, the same); false with why if it is none
	bool Module::blip_unpack(const ss_ &s, json::Value &t, ss_ &why)
	{
		const size_t VOICE = 1 + 2 * BLIP_SFXR + 4,
				VOICE_EXT = VOICE + 2 * (blip_params().size() - BLIP_SFXR);
		why = "not blip1's compact form";
		if(s.compare(0, 6, "blip1:") != 0)
			return false;
		sv_<ss_> parts;
		size_t from = 6;
		for(;;){
			const size_t plus = s.find('+', from);
			parts.push_back(s.substr(from, plus == ss_::npos ? ss_::npos :
					plus - from));
			if(plus == ss_::npos)
				break;
			from = plus + 1;
		}
		if(parts.size() > 16){
			why = "more than 16 layers";
			return false;
		}
		auto value = [](char c) -> int {
			const char *p = strchr(blip_b64(), c);
			return c && p ? (int)(p - blip_b64()) : -1;
		};
		json::Value layers = json::array();
		for(size_t li = 0; li < parts.size(); li++){
			const ss_ &part = parts[li];
			const size_t skip = li ? 2 : 0;
			if(part.size() != VOICE + skip && part.size() != VOICE_EXT + skip)
				return false;
			for(char c : part)
				if(value(c) < 0)
					return false;
			size_t pos = 0;
			auto get = [&](int chars){
				int64_t r = 0;
				for(int i = 0; i < chars; i++)
					r = r * 64 + value(part[pos++]);
				return r;
			};
			json::Value o = json::object();
			if(li)
				o.set("at", std::min(4.095, get(2) / 1000.0));
			const int64_t w = get(1);
			if(w >= 5)
				return false;
			o.set("wave", blip_waves()[w]);
			const bool ext = part.size() == VOICE_EXT + skip;
			for(size_t i = 0; i < blip_params().size(); i++){
				const BlipParam &d = blip_params()[i];
				if(i == BLIP_SFXR)
					o.set("seed", get(4));
				const double q = i < BLIP_SFXR || ext ? (double)get(2) : -1;
				const double x = q < 0 ? d.def : d.lo < 0 ? std::max(-1.0,
						std::min(1.0, (q - 2047) / 2047)) : q / 4095;
				o.set(d.name, std::round(x * 1e4) / 1e4);
			}
			if(li)
				layers.append(o);
			else
				t = o;
		}
		if(layers.size())
			t.set("layers", layers);
		why.clear();
		return true;
	}

	// A pose ({pos, look_at | yaw, pitch}: the arguments' or a views
	// item's) into o; "" or why not
	ss_ Module::view_pose(const json::Value &a, json::Value &o)
	{
		for(const char *k : {"pos", "look_at"}){
			const json::Value &v = a.get(k);
			if(v.is_undefined())
				continue;
			if(!v.is_array() || v.size() != 3)
				return ss_(k)+": three numbers";
			json::Value l = json::array();
			for(unsigned i = 0; i < 3; i++){
				if(!v.at(i).is_number() || !std::isfinite(v.at(i).as_number()) ||
						std::fabs(v.at(i).as_number()) > MAX_COORD)
					return ss_(k)+": three numbers within "+itos((int)MAX_COORD);
				l.append(v.at(i).as_number());
			}
			o.set(k, l);
		}
		for(const char *k : {"yaw", "pitch"}){
			const json::Value &v = a.get(k);
			if(v.is_undefined())
				continue;
			if(!v.is_number() || !std::isfinite(v.as_number()))
				return ss_(k)+": a number of degrees";
			o.set(k, v.as_number());
		}
		if(o.get("pos").is_undefined() && (!o.get("look_at").is_undefined() ||
				!o.get("yaw").is_undefined() || !o.get("pitch").is_undefined()))
			return "look_at, yaw and pitch go with a pos";
		return "";
	}

	// width and height of a, over wh; "" or why not
	ss_ Module::view_size(const json::Value &a, int wh[2])
	{
		const char *names[2] = {"width", "height"};
		const int max[2] = {VIEW_MAX_W, VIEW_MAX_H};
		for(int k = 0; k < 2; k++){
			const json::Value &v = a.get(names[k]);
			if(v.is_undefined())
				continue;
			if(!v.is_number() || v.as_number() < 16 || v.as_number() > max[k])
				return ss_(names[k])+": 16 to "+itos(max[k]);
			wh[k] = (int)v.as_number();
		}
		return "";
	}

	// "from [x, y, z] looking at [...]", "its own view"
	ss_ Module::view_what(const json::Value &v)
	{
		if(v.get("pos").is_undefined())
			return "its own view";
		auto num = [&](const char *k){
			return json::Value(v.get(k).is_number() ? v.get(k).as_number() :
					0.0).stringify();
		};
		ss_ s = "from "+v.get("pos").stringify()+(!v.get("look_at").is_undefined() ?
				" looking at "+v.get("look_at").stringify() : " yaw "+num("yaw")+
				" pitch "+num("pitch"));
		if(v.get("ortho").is_number())
			s += ", orthographic, "+num("ortho")+" cells high";
		return s;
	}

	// [KIT_AGENT_NEXT_1] An entity's box, its middle and half its diagonal.
	// simplified: its own and its descendants' places, each grown by half
	// its components' "size" (a kit/part's: three numbers or one); a mesh's
	// or a prefab's voxels' real bounds are the upgrade
	bool Module::view_bounds(uint64_t id, double c[3], double &r)
	{
		double lo[3] = {INFINITY, INFINITY, INFINITY},
				hi[3] = {-INFINITY, -INFINITY, -INFINITY};
		for(auto &p : m_entities){
			const Entity &e = p.second;
			if(!e.has_pos)
				continue;
			uint64_t up = e.id;
			for(int n = 0; up && up != id && n < 64; n++){
				auto u = m_entities.find(up);
				up = u == m_entities.end() ? 0 : u->second.parent;
			}
			if(up != id)
				continue;
			double w[3], half = 0.5;
			world_of(e, w);
			for(const Instance &in : e.comps){
				const json::Value &sz = in.params.get("size");
				if(sz.is_number())
					half = std::max(half, sz.as_number() / 2);
				for(unsigned k = 0; sz.is_array() && k < sz.size() && k < 3; k++)
					if(sz.at(k).is_number())
						half = std::max(half, sz.at(k).as_number() / 2);
				// [KIT_SIDE_SCENERY] a polygon's points
				const json::Value &pts = in.params.get("points");
				for(unsigned i = 0; pts.is_array() && i < pts.size(); i++)
					for(unsigned k = 0; pts.at(i).is_array() && k < pts.at(i).size(); k++)
						if(pts.at(i).at(k).is_number())
							half = std::max(half, std::fabs(pts.at(i).at(k).as_number()));
			}
			half = std::min(half, 512.0);
			for(int k = 0; k < 3; k++){
				lo[k] = std::min(lo[k], w[k] - half);
				hi[k] = std::max(hi[k], w[k] + half);
			}
		}
		if(lo[0] > hi[0])
			return false;
		r = 0;
		for(int k = 0; k < 3; k++){
			c[k] = (lo[k] + hi[k]) / 2;
			r += (hi[k] - lo[k]) * (hi[k] - lo[k]) / 4;
		}
		r = std::max(1.0, std::sqrt(r));
		return true;
	}

	// A map's area of the scene: its entities' places and a finite World's
	// ground (x0, z0, x1, z1), and the highest place's y
	void Module::view_extent(const ss_ &scene, double a[4], double &top)
	{
		a[0] = a[1] = INFINITY;
		a[2] = a[3] = -INFINITY;
		top = 0;
		auto grow = [&](double x, double z){
			a[0] = std::min(a[0], x);
			a[1] = std::min(a[1], z);
			a[2] = std::max(a[2], x);
			a[3] = std::max(a[3], z);
		};
		for(auto &p : m_entities){
			ss_ es;
			if(!p.second.has_pos || !scene_of(p.second, &es) || es != scene)
				continue;
			double w[3];
			world_of(p.second, w);
			grow(w[0], w[2]);
			top = std::max(top, w[1]);
		}
		WorldScope ws(m_w, world_named(scene));
		if(m_w && m_w->world_scene && m_w->wp.finite() && !m_w->wp.none()){
			grow(m_w->wp.x0(), m_w->wp.z0());
			grow(m_w->wp.x0() + m_w->wp.width, m_w->wp.z0() + m_w->wp.depth);
		}
		if(a[0] > a[2]){
			double x, y, z;
			scene_spawn(scene, x, y, z);
			grow(x - 16, z - 16);
			grow(x + 16, z + 16);
		}
	}

	// [KIT_AGENT_NEXT_1] Where a session is, for a refusal
	ss_ Module::session_where(uint64_t id)
	{
		auto it = m_sessions.find(id);
		if(!id)
			return "in the main round";
		if(it == m_sessions.end())
			return "in session "+itos(id);
		const GameSession &g = *it->second;
		return g.draft ? "in a draft by "+g.by : g.bench ?
				"on the prefab bench of "+g.prefab : "in a game session (by "+
				g.by+")";
	}

	ss_ Module::agent_view(Peer &p, size_t peer, const json::Value &a, bool &failed)
	{
		failed = true;
		if(m_mcp_waits.count(peer))
			return "Your last call is still going (a picture or a publish): "
					"one at a time";
		int wh[2] = {512, 384};
		ss_ why = view_size(a, wh);
		if(!why.empty())
			return why;
		const ss_ want = jstr(a, "scene"), preset = jstr(a, "preset");
		ss_ scene = want.empty() ? p.scene : want;
		sv_<json::Value> views;
		double at[3] = {NAN, NAN, NAN};
		auto add = [&](const json::Value &pose, int w, int h){
			json::Value v = pose.deepcopy();
			v.set("w", (int64_t)w);
			v.set("h", (int64_t)h);
			views.push_back(v);
		};
		// (a preset's places to the hundredth: read as the agent's own)
		auto vec = [](double x, double y, double z){
			json::Value l = json::array();
			for(double c : {x, y, z})
				l.append(std::round(c * 100) / 100 + 0.0);
			return l;
		};
		if(preset == "map"){
			double ar[4], top = 0;
			view_extent(scene, ar, top);
			const json::Value &av = a.get("area");
			if(!av.is_undefined()){
				if(!av.is_array() || av.size() != 4)
					return "area: [x0, z0, x1, z1]";
				for(unsigned k = 0; k < 4; k++){
					if(!av.at(k).is_number() || std::fabs(av.at(k).as_number()) >
							MAX_COORD)
						return "area: four numbers within "+itos((int)MAX_COORD);
					ar[k] = av.at(k).as_number();
				}
				if(ar[2] < ar[0])
					std::swap(ar[0], ar[2]);
				if(ar[3] < ar[1])
					std::swap(ar[1], ar[3]);
			}
			const double dx = std::max(ar[2] - ar[0], 4.0),
					dz = std::max(ar[3] - ar[1], 4.0);
			if(dx > 2048 || dz > 2048)
				return "area: 2048 cells a side at most";
			const double y = std::min(top, MAX_COORD - 400) + 60;
			json::Value v = json::object();
			v.set("pos", vec((ar[0] + ar[2]) / 2, y, (ar[1] + ar[3]) / 2));
			v.set("yaw", 0.0);
			v.set("pitch", 90.0);
			v.set("ortho", std::max(dz, dx * wh[1] / wh[0]) * 1.05 + 2);
			v.set("far", y + 300);
			add(v, wh[0], wh[1]);
			double sx, sy, sz;
			scene_spawn(scene, sx, sy, sz);
			at[0] = (ar[0] + ar[2]) / 2;
			at[1] = sy;
			at[2] = (ar[1] + ar[3]) / 2;
		} else if(preset == "turn" || preset == "frame"){
			const json::Value &iv = a.get("id");
			auto e = iv.is_number() ? m_entities.find((uint64_t)iv.as_number()) :
					m_entities.end();
			double c[3], r = 1;
			if(e == m_entities.end() || !view_bounds(e->first, c, r))
				return "id: a placed entity's, to "+ss_(preset == "turn" ?
						"turn around" : "frame");
			ss_ es;
			if(scene_of(e->second, &es))
				scene = es;
			const json::Value &nv = a.get("count");
			const int n = preset == "frame" ? 1 : nv.is_number() ?
					(int)nv.as_number() : 4;
			if(n < 2 && preset == "turn")
				return "count: 2 to "+itos((int)VIEWS_MAX);
			if(n > (int)VIEWS_MAX)
				return "count: 2 to "+itos((int)VIEWS_MAX);
			// The play camera's 60 degrees or so: its box fills about half
			const double d = std::max(4.0, r * 2.4);
			for(int i = 0; i < n; i++){
				const double pi = 3.14159265358979323846,
					yaw = preset == "turn" ? i * 2 * pi / n : pi / 4;
				json::Value v = json::object();
				v.set("pos", vec(c[0] + std::sin(yaw) * d * 0.9, c[1] + d * 0.45,
						c[2] + std::cos(yaw) * d * 0.9));
				v.set("look_at", vec(c[0], c[1], c[2]));
				add(v, wh[0], wh[1]);
			}
			for(int k = 0; k < 3; k++)
				at[k] = c[k];
		} else if(!preset.empty()){
			return "preset: map, turn or frame";
		} else if(!a.get("views").is_undefined()){
			const json::Value &vs = a.get("views");
			if(!vs.is_array() || vs.size() < 1 || vs.size() > VIEWS_MAX)
				return "views: 1 to "+itos((int)VIEWS_MAX)+" poses";
			for(unsigned i = 0; i < vs.size(); i++){
				json::Value o = json::object();
				int vw[2] = {wh[0], wh[1]};
				why = !vs.at(i).is_object() ? ss_("views: objects") :
						view_pose(vs.at(i), o);
				if(why.empty() && o.get("pos").is_undefined())
					why = "views: each one's pos";
				if(why.empty())
					why = view_size(vs.at(i), vw);
				if(!why.empty())
					return "views["+itos(i)+"]: "+why;
				add(o, vw[0], vw[1]);
			}
		} else {
			json::Value o = json::object();
			why = view_pose(a, o);
			if(!why.empty())
				return why;
			add(o, wh[0], wh[1]);
		}
		if(std::isnan(at[0]) && !views[0].get("pos").is_undefined())
			for(unsigned k = 0; k < 3; k++)
				at[k] = views[0].get("pos").at(k).as_number();
		int64_t px = 0;
		for(const json::Value &v : views)
			px += json::jint(v, "w") * json::jint(v, "h");
		if(px > VIEW_CALL_PIXELS)
			return itos(views.size())+" pictures of "+itos(px)+" pixels: "+
					itos(VIEW_CALL_PIXELS)+" at most per call (smaller width and "
					"height, or fewer)";
		// The account's clients: what accounts says, so not an agent's peer
		// (none of its), a bot nor the server's camera; in the agent's
		// session, the one in its scene first
		const ss_ account = author_of(p);
		const uint64_t sid = session_of_peer(peer);
		const bool any_scene = want.empty() && preset.empty();
		size_t client = 0;
		ss_ cscene;
		sv_<ss_> elsewhere, other_scene;
		sv_<size_t> theirs;
		if(m_server->has_module("accounts"))
			accounts::access(m_server, [&](accounts::Interface *i){
				theirs = i->find_peers(account);
			});
		for(size_t c : theirs){
			if(c == peer || agent_of(c))
				continue;
			const uint64_t csid = session_of_peer(c);
			ss_ sc_name;
			{
				SessionScope sc(*this, csid);
				auto pi = m_peers.find(c);
				if(pi == m_peers.end() || pi->second.guest)
					continue;
				sc_name = pi->second.scene;
			}
			if(csid != sid){
				elsewhere.push_back(session_where(csid));
				continue;
			}
			if(!any_scene && sc_name != scene){
				other_scene.push_back(sc_name);
				continue;
			}
			if(!client || (sc_name == p.scene && cscene != p.scene)){
				client = c;
				cscene = sc_name;
			}
		}
		ss_ where;
		for(const ss_ &w : elsewhere)
			where += (where.empty() ? "" : ", ")+w;
		const bool scene_ok = m_host.scenes.count(scene) != 0;
		// [KIT_AGENT_NEXT_1] None of theirs: the server's camera, unless it
		// is off (then as before it was)
		ss_ cam_why = client ? ss_() : camera_allowed();
		const bool cam_off = !cam_why.empty() && (!m_host.camera ||
				cam_why.find(" is off") != ss_::npos);
		if(!client && (!scene_ok || (cam_off && !other_scene.empty())))
			return !other_scene.empty() ? "No client of "+account+"'s is in the "
					"scene "+scene+" (yours is in "+other_scene[0]+"): get_view "
					"draws the scene its client is in" : "scene: no scene "+scene;
		if(!client && cam_why.empty() && !m_cam.play.empty() &&
				(m_cam.play != account || session_of_peer(m_cam.peer) != sid))
			cam_why = "it plays a body for "+m_cam.play+"'s agent";
		if(!client && cam_why.empty())
			cam_why = camera_start();
		if(!client && !cam_why.empty())
			return "No client of "+account+"'s is connected to this server"+
					(where.empty() ? ss_() : " in your session (yours: "+where+")")+
					(cam_off ? ss_() : ", and the server's camera cannot draw: "+
					cam_why)+": get_view asks one to draw. Ask your builder to join "
					"with theirs, or run one yourself with your token (this tool's "
					"description says how: a release's client, headless)";
		// The camera with no pose: over what the agent placed last, else the
		// scene's spawn; ([KIT_PLAY_PICTURE_UI]) its body's own view, its
		// screen, while it plays one for the agent
		if(!client && views.size() == 1 && views[0].get("pos").is_undefined() &&
				m_cam.play.empty()){
			const Agent *ag = agent_of(peer);
			double c[3], look = 0;
			if(ag && ag->has_at && ag->at_scene == scene){
				for(int k = 0; k < 3; k++)
					c[k] = ag->at[k];
			} else if(!scene_spawner(scene, c[0], c[1], c[2], look)){
				scene_spawn(scene, c[0], c[1], c[2]);
			}
			views[0].set("pos", vec(c[0] + 6, c[1] + 5, c[2] + 6));
			views[0].set("look_at", vec(c[0], c[1] + 1, c[2]));
			for(int k = 0; k < 3; k++)
				at[k] = c[k];
		}
		std::random_device rd;
		char id[24];
		snprintf(id, sizeof id, "%08x%08x", rd(), rd());
		const int64_t now = interface::os::time_us();
		ViewWait &w = m_view_waits[id];
		w.agent = peer;
		w.account = account;
		w.session = sid;
		w.scene = client ? cscene : scene;
		w.since = now;
		w.camera = !client;
		w.compare = a.get("compare").is_true();
		w.deadline = now + (client ? VIEW_TIMEOUT_US : CAMERA_CALL_US);
		w.who = client ? account+"'s client" : ss_("The server's camera");
		for(int k = 0; k < 3; k++)
			w.at[k] = std::isnan(at[k]) ? 0 : at[k];
		json::Value vl = json::array();
		for(const json::Value &v : views){
			vl.append(v);
			w.what.push_back(itos(json::jint(v, "w"))+"x"+itos(json::jint(v, "h"))+" "+
					view_what(v));
			w.key.push_back(w.scene+"|"+itos(sid)+"|"+v.stringify());
		}
		w.png.resize(views.size());
		w.why.resize(views.size());
		w.early.resize(views.size());
		w.q = json::object();
		w.q.set("id", ss_(id));
		w.q.set("views", vl);
		if(client){
			w.client = client;
			network::access(m_server, [&](network::Interface *i){
				i->send(client, "kit:view", w.q.stringify());
			});
		}
		log_i(MODULE, "%s asks %s (peer %zu, scene %s) for %s %s", cs(p.name),
				cs(client ? account+"'s client" : ss_("the server's camera")),
				client, cs(w.scene), cs(views.size() == 1 ? ss_("a picture") :
				itos(views.size())+" pictures, the first"), cs(w.what[0]));
		// The answer comes in on_view() or view_tick()
		m_mcp_defer = peer;
		failed = false;
		return "";
	}

	// A view's PNG checked and made again; "" or why not
	ss_ Module::view_png(const ViewWait &w, size_t k, const ss_ &body, ss_ &png)
	{
		const json::Value &v = w.q.get("views").at((unsigned)k);
		const uint32_t vw = (uint32_t)json::jint(v, "w"), vh = (uint32_t)json::jint(v, "h");
		const ss_ who = w.who;
		if(body.compare(0, 8, "\x89PNG\r\n\x1a\n", 8) != 0){
			// Its why not: a line of text
			if(body.size() > 300 || body.find('\0') != ss_::npos)
				return who+" sent no PNG";
			return who+" could not draw it: "+body;
		}
		auto be32 = [&](size_t at){
			return (uint32_t)(uint8_t)body[at] << 24 |
					(uint32_t)(uint8_t)body[at + 1] << 16 |
					(uint32_t)(uint8_t)body[at + 2] << 8 | (uint8_t)body[at + 3];
		};
		if(body.size() > MAX_VIEW_BYTES || body.size() < 33 ||
				body.compare(12, 4, "IHDR") != 0 || be32(16) != vw ||
				be32(20) != vh)
			return who+" sent no PNG of "+itos(vw)+"x"+itos(vh)+" within "+
					itos((int)(MAX_VIEW_BYTES >> 20))+" MiB";
		main_context::access(m_server, [&](main_context::Interface *imc){
			magic::Image img(imc->get_context());
			magic::MemoryBuffer in(body.data(), (unsigned)body.size());
			if(!img.Load(in) || img.IsCompressed() || img.GetWidth() != (int)vw ||
					img.GetHeight() != (int)vh)
				return;
			magic::VectorBuffer buf;
			if(img.Save(buf))
				png.assign((const char*)buf.GetData(), buf.GetSize());
		});
		return png.empty() ? who+"'s PNG did not decode" : ss_();
	}

	// "kit:view" from a client: "<id> <k> <settled>\n" and a PNG, or why not
	void Module::on_view(const network::Packet &packet)
	{
		const ss_ &d = packet.data;
		const size_t nl = d.find('\n');
		char id[72] = {0};
		int k = -1, settled = 1;
		const bool head = nl != ss_::npos && nl < 80 && sscanf(
				d.substr(0, nl).c_str(), "%64s %d %d", id, &k, &settled) >= 2;
		auto it = head ? m_view_waits.find(id) : m_view_waits.end();
		if(it == m_view_waits.end() || it->second.client != packet.sender ||
				k < 0 || k >= (int)it->second.png.size() ||
				!it->second.png[k].empty() || !it->second.why[k].empty()){
			if(peer_logs(packet.sender))
				log_i(MODULE, "A picture from peer %zu refused: not one asked of "
						"it (or late)", packet.sender);
			return;
		}
		ViewWait &w = it->second;
		ss_ png;
		const ss_ why = view_png(w, k, d.substr(nl + 1), png);
		if(!why.empty()){
			log_i(MODULE, "A picture from %s (peer %zu) refused: %s", cs(w.who),
					packet.sender, cs(why));
			w.why[k] = why;
		} else {
			log_i(MODULE, "A picture from %s (peer %zu) for its agent: %s, %zu "
					"bytes%s", cs(w.who), packet.sender, cs(w.what[k]), png.size(),
					settled ? "" : ", before its loading settled");
			w.png[k] = png;
			w.early[k] = !settled;
		}
		if(++w.done == w.png.size())
			view_answer(it, "");
	}

	// The call's answer: the pictures that came (and with compare the last
	// of each pose before them), the rest's why not; late: why the rest
	// did not come
	void Module::view_answer(std::map<ss_, ViewWait>::iterator it, const ss_ &late)
	{
		const ViewWait w = it->second;
		m_view_waits.erase(it);
		if(w.camera)
			m_cam.used = interface::os::time_us();
		if(!w.run.empty())
			return play_picture(w, late);
		const int64_t now = interface::os::time_us();
		const size_t n = w.png.size();
		std::deque<LastView> &last = m_view_last[w.account];
		sv_<ss_> pngs;
		ss_ list, first_why;
		for(size_t k = 0; k < n; k++){
			const ss_ num = n > 1 ? itos(k + 1)+". " : "";
			if(w.png[k].empty()){
				const ss_ why = w.why[k].empty() ? late : w.why[k];
				if(first_why.empty())
					first_why = why;
				list += num+w.what[k]+": none: "+why+"\n";
				continue;
			}
			ss_ before;
			for(auto l = last.rbegin(); w.compare && l != last.rend(); ++l){
				if(l->key != w.key[k])
					continue;
				pngs.push_back(l->png);
				before = " (two pictures: before, "+itos((now - l->at) / 1000000)+
						" s ago, and now)";
				break;
			}
			if(w.compare && before.empty())
				before = " (no picture of this pose before it)";
			pngs.push_back(w.png[k]);
			list += num+w.what[k]+before+(w.early[k] ? " (drawn before its "
					"loading settled: far parts may be missing)" : "")+"\n";
			LastView lv;
			lv.key = w.key[k];
			lv.png = w.png[k];
			lv.at = now;
			for(auto l = last.begin(); l != last.end(); ++l)
				if(l->key == lv.key){
					last.erase(l);
					break;
				}
			last.push_back(lv);
			while(last.size() > VIEW_LAST)
				last.pop_front();
		}
		const ss_ where = ", in the scene "+w.scene+(w.camera ? " (as far as "
				"this server has it loaded round the pose)." : " (the scene that "
				"client is in, as far as it has loaded it).");
		if(pngs.empty()){
			mcp_answer(w.agent, first_why.empty() ? late : first_why, true);
			return;
		}
		// One picture as before ([KIT_AGENT_VISUALS]): "<who> drew this ..."
		const ss_ text = n == 1 && !w.compare ? w.who+" drew this "+w.what[0]+
				where+(w.early[0] ? " Drawn before its loading settled: far parts "
				"may be missing." : "") : w.who+" drew "+itos(n)+" view"+
				(n == 1 ? "" : "s")+where+" The pictures in this order:\n"+list;
		mcp_answer(w.agent, text, false, pngs);
	}

	// A picture not come in time, or its client gone (left: the peer that
	// left); the camera's waits sent once it is in its place
	void Module::view_tick(size_t left)
	{
		const int64_t now = interface::os::time_us();
		sv_<ss_> ids;
		for(auto &w : m_view_waits)
			ids.push_back(w.first);
		for(const ss_ &id : ids){
			auto it = m_view_waits.find(id);
			if(it == m_view_waits.end())
				continue;
			ViewWait &w = it->second;
			if(w.camera && !w.client){
				if(m_cam.ready && m_cam.peer && now < w.deadline &&
						camera_place(w)){
					camera_send(w);
					continue;
				}
				if(m_cam.running && now < w.deadline)
					continue;
				const ss_ why = m_cam.running ? "The server's camera is starting "
						"("+itos((now - m_cam.started) / 1000000)+" s so far; its "
						"first start loads the game's files): call get_view again "
						"in a few seconds" : "No client of "+w.account+"'s is "
						"connected to this server, and the server's camera could "
						"not start: "+(m_cam.failed.empty() ? ss_("it stopped") :
						m_cam.failed)+". get_view asks a client to "
						"draw: ask your builder to join with theirs, or run one "
						"yourself with your token (this tool's description says "
						"how: a release's client, headless)";
				log_i(MODULE, "A picture for %s's agent: %s", cs(w.account),
						cs(why));
				mcp_answer(w.agent, why, true);
				m_view_waits.erase(it);
				continue;
			}
			if(w.client != left && now < w.deadline)
				continue;
			const ss_ why = w.client == left ? w.who+" left before it sent the "
					"picture" : w.camera ? "No picture from the server's camera in "
					"time: try again" : "No picture from "+w.account+"'s client in "+
					itos((int)(VIEW_TIMEOUT_US / 1000000))+" s (it may be busy, "
					"minimized or stalled): try again";
			log_i(MODULE, "A picture for %s's agent: %s", cs(w.account), cs(why));
			view_answer(it, why);
		}
	}

	bool Module::camera_busy()
	{
		for(auto &w : m_view_waits)
			if(w.second.camera)
				return true;
		return !m_play.id.empty();
	}

	void Module::camera_tick()
	{
		camera_read();
		const int64_t now = interface::os::time_us();
		if(!m_play.id.empty() && now > m_play.deadline)
			play_finish("its input had not ended in time");
		// [KIT_REPORT_1123] a wait step's end; the run's, its steps all done
		if(!m_play.id.empty() && m_play.until && now >= m_play.until){
			m_play.until = 0;
			m_play.k++;
			play_go();
		}
		if(!m_play.id.empty() && m_play.k >= m_play.steps.size())
			play_finish(m_play.note, !m_play.note.empty());
		if(m_hold.agent)
			play_retry();
		camera_pace(m_cam.ready && m_cam.play.empty() && !camera_busy() &&
				now - m_cam.used > 2000000);
		if(!m_cam.running || now - m_cam.checked < 1000000)
			return;
		m_cam.checked = now;
		const ss_ why = camera_allowed();
		if(!why.empty())
			camera_stop(why);
		else if(!m_cam.ready && now - m_cam.started > CAMERA_JOIN_US){
			camera_stop("not in "+itos(CAMERA_JOIN_US / 1000000)+" s after its "
					"start");
			m_cam.failed = "it did not join in "+itos(CAMERA_JOIN_US / 1000000)+
					" s";
		} else if(!m_cam.play.empty() && now - m_cam.used > PLAY_IDLE_US)
			play_end("its agent's play idle");
		else if(m_cam.ready && m_cam.play.empty() && !camera_busy() &&
				now - m_cam.used > camera_idle_us())
			camera_stop("unused for "+itos(camera_idle_us() / 1000000)+" s");
	}

	void Module::on_camera_ready(const network::Packet &packet)
	{
		if(packet.sender != m_cam.peer || !m_cam.running || m_cam.ready)
			return;
		m_cam.ready = true;
		log_i(MODULE, "The server's camera is in (peer %zu, %s, %.1f s after its "
				"start)", m_cam.peer, cs(m_cam.mode), (interface::os::time_us() -
				m_cam.started) / 1e6);
	}

	// The camera in a wait's session and scene, loading round its pose: true
	// once it is there (on its way: asked to go)
	bool Module::camera_place(ViewWait &w)
	{
		const size_t cam = m_cam.peer;
		if(!m_cam.play.empty()){
			// Its body stays: drawn where it plays
			SessionScope sc(*this, session_of_peer(cam));
			auto pi = m_peers.find(cam);
			if(pi != m_peers.end())
				w.scene = pi->second.scene;
			return pi != m_peers.end();
		}
		if(session_of_peer(cam) != w.session){
			move_peer(cam, w.session);
			return false;
		}
		SessionScope sc(*this, w.session);
		auto pi = m_peers.find(cam);
		if(pi == m_peers.end())
			return false;
		if(pi->second.scene != w.scene){
			const int64_t now = interface::os::time_us();
			if(now - m_cam.moved > 3000000){
				m_cam.moved = now;
				log_i(MODULE, "The server's camera to the scene %s",
						cs(w.scene));
				m_server->emit_event("kit:change_scene", new ChangeScene(cam,
						app_scene(w.scene, w.session), w.at[0], w.at[1], w.at[2]));
			}
			return false;
		}
		world_peer(cam, w.scene, w.at[0], w.at[1], w.at[2]);
		return true;
	}

	void Module::camera_send(ViewWait &w)
	{
		const int64_t now = interface::os::time_us();
		w.client = m_cam.peer;
		w.who = "The server's camera";
		w.q.set("camera", true);
		// What it may wait for its loading to settle, all views together
		w.q.set("budget", (int64_t)std::max<int64_t>(300,
				(w.deadline - now - 1200000) / 1000));
		m_cam.used = now;
		network::access(m_server, [&](network::Interface *i){
			i->send(w.client, "kit:view", w.q.stringify());
		});
	}

	// The camera's body now: its place, scene, components' states
	json::Value Module::play_body()
	{
		json::Value r = json::object();
		SessionScope sc(*this, session_of_peer(m_cam.peer));
		auto pi = m_peers.find(m_cam.peer);
		if(pi == m_peers.end())
			return r;
		const Peer &p = pi->second;
		auto e = m_entities.find(p.player);
		double w[3] = {p.pos[0], p.pos[1], p.pos[2]};
		r.set("name", p.name);
		// [KIT_BODY_VARS] (2) the body's by (per_player state's key; not its
		// name) and its c:body_var values
		if(p.player)
			r.set("by", "player:"+itos(p.player));
		auto bi = m_bodies.find(m_cam.peer);
		if(bi != m_bodies.end() && bi->second.vars.size())
			r.set("vars", bi->second.vars);
		r.set("scene", p.scene);
		if(e != m_entities.end()){
			r.set("entity", (int64_t)e->first);
			if(e->second.has_pos)
				world_of(e->second, w);
			json::Value st = json::object();
			for(const Instance &in : e->second.comps)
				st.set(in.type, in.state);
			r.set("state", st);
			r.set("alive", player_alive(e->second));
		}
		json::Value pos = json::array();
		for(int k = 0; k < 3; k++)
			pos.append(std::round(w[k] * 100) / 100);
		r.set("pos", pos);
		// [KIT_ZONE_SHAPES] how the zones meet it (in the world)
		{
			const BodyShape bs = body_shape(m_cam.peer, p);
			json::Value sh = json::object();
			auto rd = [](double v){ return std::round(v * 1000) / 1000; };
			sh.set("kind", !bs.spheres.empty() ? "spheres" : bs.box ? "box" : "point");
			json::Value ss = json::array(), lo = json::array(), hi = json::array();
			for(const auto &c : bs.spheres){
				json::Value one = json::array();
				for(int k = 0; k < 4; k++)
					one.append(rd(c[k]));
				ss.append(one);
			}
			for(int k = 0; k < 3; k++)
				lo.append(rd(bs.lo[k])), hi.append(rd(bs.hi[k]));
			if(ss.size())
				sh.set("spheres", ss);
			if(bs.box){
				sh.set("lo", lo);
				sh.set("hi", hi);
			}
			r.set("shape", sh);
		}
		const json::Value b = screen_buttons(p);
		if(b.size())
			r.set("buttons", b);
		const json::Value tx = screen_texts(p);
		if(tx.size())
			r.set("texts", tx);
		return r;
	}

	// [KIT_AGENT_FEEDBACK_1117] 8: the buttons on a player's screen as
	// on_ui_press_u() takes their presses (a button, a pause menu item, a
	// list; in their scene or the root's, up for them): [{id, label, action,
	// rows}], 30 at most
	json::Value Module::screen_buttons(const Peer &pe)
	{
		json::Value r = json::array();
		for(auto &x : m_entities){
			const Entity &e = x.second;
			if(!e.kind.empty() || r.size() >= 30)
				continue;
			for(const Instance &in : e.comps){
				const Type &t = m_types[in.type];
				const json::Value &ui = t.decl.get("ui");
				const ss_ kind = jstr(ui, "kind");
				if((kind != "button" && kind != "menu" && kind != "list") ||
						!t.handlers.count("on_ui"))
					continue;
				ss_ scene;
				scene_of(e, &scene);
				if((scene != pe.scene && !root_ui(e)) ||
						!ui_visible(e.id, pe.player))
					break;
				auto param = [&](const char *k){
					const ss_ v = jstr(ui, k);
					const json::Value &pv = v.compare(0, 6, "param:") ? json::Value() :
							in.params.get(v.substr(6));
					return pv.is_string() ? pv.as_string() : v.compare(0, 6,
							"param:") ? v : ss_();
				};
				json::Value o = json::object();
				o.set("id", (int64_t)e.id);
				o.set("label", param("text"));
				if(!e.name.empty())
					o.set("name", e.name);
				if(!param("action").empty())
					o.set("action", param("action"));
				if(kind == "menu")
					o.set("in", "the pause menu");
				if(kind == "list"){
					json::Value rows = json::array();
					const json::Value &v = in.state.get("value");
					for(unsigned i = 0; v.is_array() && i < v.size() && i < 20; i++)
						rows.append(v.at(i).is_array() && v.at(i).size() &&
								v.at(i).at(0u).is_string() ?
								v.at(i).at(0u).as_string() : ss_());
					o.set("rows", rows);
				}
				r.append(o);
				break;
			}
		}
		return r;
	}

	// [KIT_AGENT_PLAY_TEXTS] A text as a player's client draws it (ui.lua's
	// shown_text): {value}, {value:time}, {value:time1}, {value:int} (a
	// kit/stopwatch's running value counted on), | a new line, {key:<action>}
	// a game action's key. simplified: {key:} of Kit's own actions (forward,
	// jump, use...) and a player's own bindings are left as written: the
	// keys are the client's
	ss_ Module::shown_text(ss_ s, const json::Value &value, const ss_ &scene)
	{
		auto replace = [&](const ss_ &what, const std::function<ss_()> &with){
			for(size_t at = s.find(what); at != ss_::npos; at = s.find(what, at)){
				const ss_ w = with();
				s.replace(at, what.size(), w);
				at += w.size();
			}
		};
		auto fmt = [](const char *f, double a, double b = 0){
			char buf[64];
			snprintf(buf, sizeof buf, f, a, b);
			return ss_(buf);
		};
		ss_ v;
		double n = 0;
		bool has_n = false;
		if(value.is_object() && value.get("since").is_number()){
			n = std::floor(std::max(0.0, motion_t(scene) - value.get("since").as_number()) *
					10) / 10;
			has_n = true;
			v = fmt("%.1f", n);
		} else if(value.is_string()){
			v = value.as_string();
		} else if(value.is_number()){
			v = fmt("%.14g", value.as_number());
		} else if(value.is_boolean()){
			v = value.is_true() ? "true" : "false";
		} else if(value.is_object() || value.is_array()){
			v = value.stringify();
		}
		if(!has_n && !v.empty()){
			char *end = nullptr;
			n = strtod(v.c_str(), &end);
			while(end && isspace((unsigned char)*end))
				end++;
			has_n = end && !*end && std::isfinite(n);
		}
		v = v.substr(0, 200);
		replace("{value:time}", [&]{
			if(!has_n)
				return v;
			const double t = std::max(0.0, std::floor(n + 0.5));
			return fmt("%.0f:%02.0f", std::floor(t / 60), std::fmod(t, 60));
		});
		replace("{value:time1}", [&]{
			if(!has_n && !v.empty())
				return v;
			const double t = std::max(0.0, std::floor((has_n ? n : 0) * 10 + 0.5) /
					10), m = std::floor(t / 60);
			return m > 0 ? fmt("%.0f:%04.1f", m, t - m * 60) : fmt("%.1f", t);
		});
		replace("{value:int}", [&]{
			return has_n ? fmt("%.0f", n) : v.empty() ? ss_("0") : v;
		});
		replace("{value}", [&]{ return v; });
		std::replace(s.begin(), s.end(), '|', '\n');
		for(size_t at = s.find("{key:"); at != ss_::npos; at = s.find("{key:", at + 1)){
			const size_t end = s.find('}', at);
			if(end == ss_::npos)
				break;
			const ss_ name = s.substr(at + 5, end - at - 5);
			ss_ key;
			for(auto &x : m_entities)
				for(const Instance &in : x.second.comps)
					for(const json::Value &a : actions_of(in))
						if(key.empty() && jstr(a, "name") == name)
							key = jstr(a, "key");
			if(!key.empty())
				s.replace(at, end - at + 1, key);
		}
		return s;
	}

	// [KIT_AGENT_PLAY_TEXTS] The texts on a player's screen beside its
	// buttons (screen_buttons()): each UI element up for them in their scene
	// or the root's but a button or a pause menu item, its text (a
	// kit/ui_text's, a bar's label, a panel's title...) as their client
	// shows it, their own value (to "player", "team") over everyone's;
	// [{id, name, kind (but "text"), text, clear_after, when_holding}], 30
	// at most. A full screen up (a lobby): its own alone, as the client
	// hides the rest. simplified: a clear_after's clearing and a goal's
	// when_holding are the client's (said, not applied); kit/ui_chat's lines
	// and a player list's rows not listed
	json::Value Module::screen_texts(const Peer &pe)
	{
		json::Value r = json::array();
		sv_<uint64_t> full;
		sv_<sv_<uint64_t>> in_panels;
		for(auto &x : m_entities){
			const Entity &e = x.second;
			if(!e.kind.empty() || r.size() >= 30)
				continue;
			for(const Instance &in : e.comps){
				const json::Value &d = m_types[in.type].decl.get("ui");
				if(!d.is_object())
					continue;
				const json::Value u = look_of(in, d);
				const ss_ kind = jstr(u, "kind");
				ss_ scene;
				scene_of(e, &scene);
				if(kind == "button" || kind == "menu" || (scene != pe.scene &&
						!root_ui(e)) || !ui_visible(e.id, pe.player))
					break;
				if(kind == "panel" && jstr(u, "screen") == "full")
					full.push_back(e.id);
				json::Value value = in.state.get("value");
				const json::Value &owns = in.state.get("own");
				const json::Value &own = owns.is_object() ? owns.get("player:"+
						itos(pe.player)) : json::Value();
				if(own.is_object() && !own.get("value").is_undefined() &&
						!own.get("value").is_null())
					value = own.get("value");
				auto pi = m_entities.find(pe.player);
				if(jstr(u, "source") == "health" && pi != m_entities.end())
					for(const Instance &pin : pi->second.comps)
						if(m_types[pin.type].health && pin.state.get("hp").is_number())
							value = pin.state.get("hp");
				const ss_ text = shown_text(jstr(u, "text"), value, pe.scene);
				if(text.empty())
					break;
				json::Value o = json::object();
				o.set("id", (int64_t)e.id);
				if(!e.name.empty())
					o.set("name", e.name);
				if(kind != "text")
					o.set("kind", kind);
				o.set("text", cut_utf8(text, 200));
				if(row_num(u, "clear_after") > 0)
					o.set("clear_after", row_num(u, "clear_after"));
				if(!jstr(u, "holding").empty())
					o.set("when_holding", jstr(u, "holding"));
				sv_<uint64_t> chain(1, e.id);
				for(uint64_t pid = panel_of(e); pid && chain.size() < 9;){
					chain.push_back(pid);
					auto pi = m_entities.find(pid);
					pid = pi != m_entities.end() ? panel_of(pi->second) : 0;
				}
				in_panels.push_back(chain);
				r.append(o);
				break;
			}
		}
		if(full.empty())
			return r;
		json::Value only = json::array();
		for(unsigned i = 0; i < r.size(); i++)
			if(std::find(in_panels[i].begin(), in_panels[i].end(), full[0]) !=
					in_panels[i].end())
				only.append(r.at(i));
		return only;
	}

	// play_input's press: the button (and the list's row, from 1) on the
	// body's screen it names, and its action if it is an action's; "" or
	// why not
	ss_ Module::press_target(const Peer &pe, const json::Value &press, int64_t &id,
			int64_t &row, ss_ &action)
	{
		const json::Value b = screen_buttons(pe);
		auto lower = [](ss_ s){
			for(char &c : s)
				c = tolower((unsigned char)c);
			return s;
		};
		const ss_ want = press.is_string() ? lower(press.as_string()) : "";
		sv_<std::pair<int64_t, int64_t>> found;
		for(unsigned i = 0; i < b.size(); i++){
			const json::Value &o = b.at(i);
			const int64_t oid = json::jint(o, "id");
			const json::Value &rows = o.get("rows");
			if(press.is_number()){
				if(oid == (int64_t)press.as_number())
					found.push_back(std::make_pair(oid, (int64_t)0));
			} else if(lower(jstr(o, "label")) == want ||
					lower(jstr(o, "name")) == want){
				found.push_back(std::make_pair(oid, (int64_t)0));
			} else {
				for(unsigned k = 0; rows.is_array() && k < rows.size(); k++)
					if(lower(rows.at(k).as_string()) == want)
						found.push_back(std::make_pair(oid, (int64_t)k + 1));
			}
		}
		if(found.empty())
			return "press: no button "+(press.is_string() ? "\""+cut_utf8(
					press.as_string(), 64)+"\"" : press.stringify().substr(0, 20))+
					" on your body's screen (its buttons: "+b.stringify().
					substr(0, 600)+")";
		if(found.size() > 1)
			return "press: "+itos(found.size())+" buttons have that label: "
					"press one by its id ("+b.stringify().substr(0, 600)+")";
		id = found[0].first;
		if(found[0].second)
			row = found[0].second;
		for(unsigned i = 0; i < b.size(); i++){
			const json::Value &o = b.at(i);
			if(json::jint(o, "id") != id)
				continue;
			action = jstr(o, "action");
			const json::Value &rows = o.get("rows");
			if(rows.is_array() && (row < 1 || row > (int64_t)rows.size()))
				return "press: the list "+itos(id)+"'s row: 1 to "+
						itos(rows.size())+" (row, or its title as press)";
			if(!rows.is_array() && row)
				return "press: "+itos(id)+" is not a list (no row)";
		}
		if(action == "pause_menu")
			return "press: "+itos(id)+" opens the pause menu (Escape's): "
					"press its items";
		if(action == "mute")
			return "press: "+itos(id)+" mutes a player's own client "
					"([KIT_MUTE_BUTTON]): nothing of the game's to press";
		if(!action.empty() && !m_action_names.count(action))
			return "press: "+itos(id)+"'s action "+action+" is not an action of the "
					"game";
		return "";
	}

	ss_ Module::play_hold(size_t peer, const ss_ &moved, const ss_ &why, bool &failed)
	{
		if(m_hold.agent != peer || !m_mcp_waits.count(peer))
			m_hold = PlayHold();
		m_hold.agent = peer;
		if(!moved.empty())
			m_hold.moved = moved;
		m_hold.why = (m_hold.moved.empty() ? ss_() : "Your body left the scene "+
				m_hold.moved+". ")+"Still starting after "+
				itos(CAMERA_CALL_US / 1000000)+" s: "+why;
		m_mcp_defer = peer;
		m_mcp_late = m_hold.why;
		auto w = m_mcp_waits.find(peer);
		if(w != m_mcp_waits.end())
			w->second.late = m_hold.why;
		failed = false;
		return "";
	}

	void Module::play_retry()
	{
		const size_t peer = m_hold.agent;
		auto w = m_mcp_waits.find(peer);
		if(!peer || w == m_mcp_waits.end()){
			m_hold = PlayHold();
			return;
		}
		if(interface::os::time_us() - w->second.since > CAMERA_CALL_US){
			const ss_ why = m_hold.why;
			m_hold = PlayHold();
			log_i(MODULE, "play_join held: %s", cs(why));
			return mcp_answer(peer, why, true);
		}
		SessionScope sc(*this, session_of_peer(peer));
		auto pi = m_peers.find(peer);
		if(pi == m_peers.end()){
			m_hold = PlayHold();
			return mcp_answer(peer, "Your agent's peer is gone", true);
		}
		bool failed = true;
		m_mcp_defer = 0;
		const ss_ text = agent_play("play_join", pi->second, peer, json::object(),
				failed);
		const bool held = m_mcp_defer == peer;
		m_mcp_defer = 0;
		m_mcp_late.clear();
		if(held)
			return;
		m_hold = PlayHold();
		mcp_answer(peer, text, failed);
	}

	ss_ Module::agent_play(const ss_ &op, Peer &p, size_t peer, const json::Value &a,
			bool &failed)
	{
		failed = true;
		const ss_ account = author_of(p);
		if(op == "play_leave"){
			if(m_cam.play != account)
				return "You play no body";
			play_end("play_leave");
			failed = false;
			return "Your body is gone; the server's camera plays no more";
		}
		if(!m_cam.play.empty() && m_cam.play != account)
			return "The server's camera plays for "+m_cam.play+"'s agent: one at "
					"a time";
		// The round first: the camera not started for nothing
		const uint64_t sid = session_of_peer(peer);
		bool running = false;
		{
			SessionScope sc(*this, sid);
			running = m_session.running;
		}
		if(!running){
			if(m_cam.play == account)
				play_end("the round ended");
			return "The round is Ended in your session (Stopped): nothing plays. "
					"start runs it; then "+op;
		}
		// (a body is the camera's while it is in: none to play, none started)
		if(op != "play_join" && m_cam.play != account)
			return "You play no body: play_join first";
		if(m_hold.agent && m_hold.agent != peer && m_mcp_waits.count(m_hold.agent))
			return "The server's camera is starting for another agent's play_join: "
					"one at a time";
		const ss_ why = camera_start();
		if(!why.empty())
			return "The server's camera cannot play: "+why;
		const int64_t now = interface::os::time_us();
		if(!m_cam.ready)
			return m_cam.running ? play_hold(peer, "", "the server's camera is "
					"starting (its first start loads the game's files): call "
					"play_join again in a few seconds", failed) :
					"The server's camera could not start: "+m_cam.failed;
		const size_t cam = m_cam.peer;
		if(op == "play_join"){
			// [KIT_SIDE_SCENERY] (5) Your body in another scene (or session)
			// than the one you edit: it leaves, and joins yours as below
			ss_ moved = m_hold.agent == peer && m_mcp_waits.count(peer) ?
					m_hold.moved : "";
			if(m_cam.play == account){
				const json::Value b = play_body();
				if(jstr(b, "scene") == p.scene && session_of_peer(cam) == sid)
					return "You play a body already: "+b.stringify();
				moved = jstr(b, "scene");
				play_end("play_join into the scene "+p.scene);
			}
			ViewWait w;
			w.session = sid;
			w.scene = p.scene;
			scene_spawn(p.scene, w.at[0], w.at[1], w.at[2]);
			if(!camera_place(w))
				return play_hold(peer, moved, "the server's camera is on its way to "
						"your scene: call play_join again in a second", failed);
			double x = w.at[0], y = w.at[1], z = w.at[2], look = 0;
			{
				SessionScope sc(*this, sid);
				scene_spawner(p.scene, x, y, z, look);
				m_cam.play = account;
				m_cam.play_agent = peer;
				leave_round(cam, false);
			}
			set_peer(cam, accounts::CAMERA_NAME, app_scene(p.scene, sid), x, y, z);
			m_cam.used = now;
			log_i(MODULE, "The server's camera plays for %s's agent", cs(account));
			failed = false;
			// [KIT_BODY_VARS] (2) its by named: not its name, not session.by
			const json::Value pb = play_body();
			return (moved.empty() ? ss_() : "Your body left the scene "+moved+
					". ")+"You play a body (a guest's, gone when you leave): "+
					pb.stringify()+". play_input moves it; play_leave ends it, as "
					"do "+itos(PLAY_IDLE_US / 1000000)+" s unused. Your body is "+
					jstr(pb, "by", "?")+" (its by: per_player state is keyed by it, "
					"c:speed and c:body_var take it; not its name \""+
					jstr(pb, "name")+"\" nor a draft's session.by)";
		}
		// play_input
		if(m_cam.play != account)
			return "You play no body: play_join first";
		if(!m_play.id.empty() || m_mcp_waits.count(peer))
			return "Your last call is still going: one at a time";
		static const std::set<ss_> FLAT = {"keys", "actions", "seconds", "yaw",
				"pitch", "jump", "use", "press", "row", "picture", "width",
				"height"};
		bool flat = false;
		for(json::Iterator it(a); a.is_object() && it; ++it){
			if(FLAT.count(it.key()))
				flat = true;
			else if(it.key() != "steps" && it.key() != "mute")
				return "play_input has no parameter \""+cut_utf8(it.key(), 32)+
						"\" (steps: keys, press, try_input, wait and picture)";
		}
		sv_<ss_> mute;
		const json::Value &mv = a.get("mute");
		for(unsigned i = 0; mv.is_array() && i < mv.size(); i++){
			const ss_ m = mv.at(i).is_string() ? mv.at(i).as_string() : "";
			if(m.empty() || m.size() > 64 || mute.size() >= 16)
				return "mute: up to 16 outputs, \"<output>\" or \"<id>:<output>\"";
			mute.push_back(m);
		}
		if(!mv.is_undefined() && !mv.is_array())
			return "mute: a list of outputs";
		PlayWait w;
		// [KIT_REPORT_1123] (2) steps, or as text (a client keeping an older
		// schema sends a parameter it doesn't know so): the list as a JSON
		// string
		json::Value sl = a.get("steps");
		if(sl.is_string()){
			const json::Value l = json::load_string(sl.as_cstring());
			if(!l.is_undefined())
				sl = l;
		}
		if(!sl.is_undefined()){
			if(flat)
				return "steps or the flat parameters (keys, press, picture...), "
						"not both: put them in a step";
			if(!sl.is_array() || sl.size() < 1 || sl.size() > PLAY_STEPS)
				return "steps: a list of 1 to "+itos(PLAY_STEPS)+" steps (or the "
						"list as a JSON string)";
			for(unsigned i = 0; i < sl.size(); i++){
				PlayStep st;
				const ss_ why = play_step(sl.at(i), st, p, peer, sid);
				if(!why.empty())
					return "steps["+itos(i)+"]: "+why;
				w.steps.push_back(st);
			}
		} else {
			// The flat parameters: press first, the keys, a picture at the end
			w.flat = true;
			PlayStep st;
			if(!a.get("press").is_undefined() || !a.get("row").is_undefined()){
				json::Value pr = json::object();
				pr.set("press", a.get("press"));
				if(!a.get("row").is_undefined())
					pr.set("row", a.get("row"));
				const ss_ why = play_step(pr, st, p, peer, sid);
				if(!why.empty())
					return why;
				w.steps.push_back(st);
			}
			st = PlayStep();
			ss_ why = play_keys(a, st, sid);
			if(!why.empty())
				return why;
			w.steps.push_back(st);
			st = PlayStep();
			st.kind = 'i';
			st.settle = true;
			why = view_size(a, st.wh);
			if(!why.empty())
				return why;
			if(a.get("picture").is_true())
				w.steps.push_back(st);
		}
		// Today's caps over the whole run
		size_t pics = 0;
		int64_t pixels = 0;
		for(const PlayStep &st : w.steps){
			if(st.kind == 'k' || st.kind == 'w')
				w.secs += st.secs;
			if(st.kind == 'i'){
				pics++;
				pixels += (int64_t)st.wh[0] * st.wh[1];
			}
		}
		if(w.secs > PLAY_SECONDS + 1e-9)
			return "steps: "+json::Value(w.secs).stringify()+" s of keys and waits: "+
					json::Value(PLAY_SECONDS).stringify()+" at most";
		if(pics > PLAY_PICTURES)
			return "steps: "+itos(pics)+" pictures: "+itos(PLAY_PICTURES)+
					" at most";
		if(pixels > VIEW_CALL_PIXELS)
			return itos(pics)+" pictures of "+itos(pixels)+" pixels: "+
					itos(VIEW_CALL_PIXELS)+" pixels at most per call (smaller width "
					"and height, or fewer)";
		std::random_device rd;
		char id[24];
		snprintf(id, sizeof id, "%08x%08x", rd(), rd());
		w.agent = peer;
		w.id = id;
		w.since = now;
		// simplified: the camera's whole call time, whatever the steps take;
		// a stalled camera is said late
		w.deadline = now + CAMERA_CALL_US;
		const json::Value body = play_body();
		for(unsigned k = 0; k < 3 && body.get("pos").is_array(); k++)
			w.from[k] = body.get("pos").at(k).as_number();
		m_play = w;
		m_cam.rec = true;
		m_cam.rec_session = sid;
		m_cam.rec_player = (uint64_t)json::jint(body, "entity");
		m_cam.events = json::array();
		m_cam.event_at.clear();
		m_cam.mute = mute;
		m_cam.muted = 0;
		m_cam.used = now;
		log_i(MODULE, "%s plays %zu step%s, %g s", cs(p.name), w.steps.size(),
				w.steps.size() == 1 ? "" : "s", w.secs);
		// The first steps now: one that cannot run first refused, as nothing
		// ran; a later one ends the run (play_go())
		const ss_ first = play_next();
		if(!first.empty() && m_play.k == 0){
			m_play = PlayWait();
			m_cam.rec = false;
			return w.flat ? first : "steps[0]: "+first;
		}
		if(!first.empty())
			play_stop(first);
		m_mcp_defer = peer;
		failed = false;
		return "";
	}

	// A keys step (or the flat parameters'): its drive commands and actions
	ss_ Module::play_keys(const json::Value &a, PlayStep &st, uint64_t sid)
	{
		const json::Value &sv = a.get("seconds");
		st.secs = sv.is_undefined() ? 1.0 : sv.is_number() ? sv.as_number() : -1;
		if(!(st.secs >= 0.1 && st.secs <= 4))
			return "seconds: 0.1 to 4";
		sv_<ss_> keys;
		const json::Value &kv = a.get("keys"), &av = a.get("actions");
		for(unsigned i = 0; kv.is_array() && i < kv.size(); i++){
			const ss_ k = kv.at(i).is_string() ? kv.at(i).as_string() : "";
			bool ok = !k.empty() && k.size() <= 16;
			for(char c : k)
				ok = ok && (isalnum((unsigned char)c) || c == ' ');
			if(!ok || keys.size() >= 6)
				return "keys: up to 6 key names (SDL's: W, A, S, D, Space, Left "
						"Shift, Up, ...)";
			keys.push_back(k);
		}
		if(!kv.is_undefined() && !kv.is_array())
			return "keys: a list of key names";
		{
			SessionScope sc(*this, sid);
			for(unsigned i = 0; av.is_array() && i < av.size(); i++){
				const ss_ n = av.at(i).is_string() ? av.at(i).as_string() : "";
				if(!m_action_names.count(n) || st.actions.size() >= 4)
					return "actions: up to 4 of the game's input actions (get_state "
							"lists the types' actions; none: "+n.substr(0, 32)+")";
				st.actions.push_back(n);
			}
		}
		if(!av.is_undefined() && !av.is_array())
			return "actions: a list of action names";
		const json::Value &yv = a.get("yaw"), &pv = a.get("pitch");
		if(!yv.is_undefined() || !pv.is_undefined()){
			if((!yv.is_undefined() && (!yv.is_number() ||
					!std::isfinite(yv.as_number()))) || (!pv.is_undefined() &&
					(!pv.is_number() || !std::isfinite(pv.as_number()))))
				return "yaw and pitch: degrees";
			char l[64];
			// The drive's pitch is up, get_view's down
			snprintf(l, sizeof l, "look %.2f %.2f", yv.is_number() ?
					yv.as_number() : 0.0, pv.is_number() ? -pv.as_number() : 0.0);
			st.cmds.push_back(l);
		}
		const json::Value &uv = a.get("use");
		if(!uv.is_undefined()){
			if(!uv.is_number() || uv.as_number() < 1)
				return "use: an entity's id";
			st.cmds.push_back("event kit_use "+itos((int64_t)uv.as_number()));
		}
		for(const ss_ &k : keys)
			st.cmds.push_back("keydown "+k);
		const int ms = (int)(st.secs * 1000);
		if(a.get("jump").is_true()){
			st.cmds.push_back("keydown Space");
			st.cmds.push_back("delay "+itos(std::min(ms, 150)));
			st.cmds.push_back("keyup Space");
			if(ms > 150)
				st.cmds.push_back("delay "+itos(ms - 150));
		} else {
			st.cmds.push_back("delay "+itos(ms));
		}
		for(const ss_ &k : keys)
			st.cmds.push_back("keyup "+k);
		return "";
	}

	// One of play_input's steps checked and made; "" or why not
	ss_ Module::play_step(const json::Value &s, PlayStep &st, Peer &p, size_t peer,
			uint64_t sid)
	{
		static const std::map<ss_, char> FIELDS = {{"keys", 'k'},
				{"actions", 'k'}, {"seconds", 'k'}, {"yaw", 'k'}, {"pitch", 'k'},
				{"jump", 'k'}, {"use", 'k'}, {"press", 'p'}, {"row", 'p'},
				{"try_input", 't'}, {"wait", 'w'}, {"picture", 'i'},
				{"width", 'i'}, {"height", 'i'}};
		char kind = 0;
		for(json::Iterator it(s); s.is_object() && it; ++it){
			auto f = FIELDS.find(it.key());
			if(f == FIELDS.end())
				return "a step has no field \""+cut_utf8(it.key(), 32)+"\"";
			if(kind && kind != f->second)
				return "one of keys, press, try_input, wait or picture a step ("+
						it.key()+" with another's fields)";
			kind = f->second;
		}
		if(!kind)
			return "a step: {keys, seconds, ...}, {press, row}, {try_input: {id, "
					"input, value}}, {wait: s} or {picture: true, width, height}";
		st.kind = kind;
		if(kind == 'k')
			return play_keys(s, st, sid);
		if(kind == 'p'){
			st.arg = s.get("press");
			const json::Value &rv = s.get("row");
			if(!(st.arg.is_string() || st.arg.is_number()) || !(rv.is_undefined() ||
					rv.is_number()))
				return "press: a button's id or its label; row: a list's row, "
						"from 1";
			st.row = rv.is_number() ? (int64_t)rv.as_number() : 0;
			return "";
		}
		if(kind == 't'){
			// As the agent's body, as try_input's as "me"
			const json::Value &tv = s.get("try_input");
			if(!tv.is_object())
				return "try_input: {id, input, value}";
			for(json::Iterator it(tv); it; ++it)
				if(it.key() != "id" && it.key() != "input" && it.key() != "value")
					return "try_input: {id, input, value} (as your body), no \""+
							cut_utf8(it.key(), 32)+"\"";
			st.arg = tv.deepcopy();
			st.arg.set("as", ss_("me"));
			ss_ why;
			try_input(p, peer, st.arg, [&](const ss_ &w){ why = w; }, true);
			return why.empty() ? why : "try_input: "+why;
		}
		if(kind == 'w'){
			const json::Value &wv = s.get("wait");
			st.secs = wv.is_number() ? wv.as_number() : -1;
			if(!(st.secs >= 0.05 && st.secs <= PLAY_SECONDS))
				return "wait: seconds, 0.05 to "+json::Value(PLAY_SECONDS).
						stringify();
			return "";
		}
		if(!s.get("picture").is_true())
			return "picture: true (width, height)";
		return view_size(s, st.wh);
	}

	// play_input's steps from m_play.k on: those done at once run, the next
	// that takes time started; "" or why step k could not run
	ss_ Module::play_next()
	{
		while(!m_play.id.empty() && m_play.k < m_play.steps.size()){
			PlayWait &w = m_play;
			const PlayStep &st = w.steps[w.k];
			const size_t cam = m_cam.peer;
			if(st.kind == 'k'){
				for(const ss_ &n : st.actions)
					on_action(network::Packet(cam, "kit:action", n+" 1"));
				for(const ss_ &c : st.cmds)
					camera_say("cmd "+c);
				camera_say("cmd event kit_play_done "+w.id+"_"+itos(w.k));
				return "";
			}
			if(st.kind == 'w'){
				w.until = interface::os::time_us() + (int64_t)(st.secs * 1e6);
				return "";
			}
			if(st.kind == 'i'){
				play_picture_ask(st);
				return "";
			}
			if(st.kind == 'p'){
				// [KIT_AGENT_FEEDBACK_1117] 8: a button on the body's screen
				// pressed as its client's click sends it (an action's button:
				// that action held till the end)
				SessionScope sc(*this, session_of_peer(cam));
				auto ci = m_peers.find(cam);
				if(ci == m_peers.end())
					return "press: your body is not placed yet";
				int64_t id = 0, row = st.row;
				ss_ action;
				const ss_ why = press_target(ci->second, st.arg, id, row, action);
				if(!why.empty())
					return why;
				if(!action.empty()){
					if(std::find(w.actions.begin(), w.actions.end(), action) ==
							w.actions.end()){
						w.actions.push_back(action);
						on_action(network::Packet(cam, "kit:action", action+" 1"));
					}
				} else {
					const ss_ rs = row ? " "+itos(row) : "";
					ss_ refused;
					on_ui_press_u(network::Packet(cam, "kit:ui", itos(id)+" 1"+rs),
							&refused);
					if(!refused.empty())
						return "press: "+itos(id)+" refused: "+refused;
					on_ui_press_u(network::Packet(cam, "kit:ui", itos(id)+" 0"+rs));
				}
				log_i(MODULE, "play_input pressed %s%s", cs(itos(id)), row ?
						cs(" row "+itos(row)) : "");
			}
			if(st.kind == 't'){
				SessionScope sc(*this, session_of_peer(w.agent));
				auto pi = m_peers.find(w.agent);
				if(pi == m_peers.end())
					return "try_input: your agent's peer is gone";
				ss_ why;
				try_input(pi->second, w.agent, st.arg, [&](const ss_ &s){
					why = s; });
				if(!why.empty())
					return "try_input: "+why;
			}
			w.k++;
		}
		return "";
	}

	// A picture step: the server's camera's own view, the player's screen,
	// [KIT_PLAY_PICTURE_UI] its UI laid out at the picture's size and drawn
	// over it (client_lua/module.lua's VIEW, magic.picture_ui()); now, or
	// (the flat picture) once its loading settled
	void Module::play_picture_ask(const PlayStep &st)
	{
		PlayWait &w = m_play;
		std::random_device rd;
		char id[24];
		snprintf(id, sizeof id, "%08x%08x", rd(), rd());
		const int64_t now = interface::os::time_us();
		ViewWait &v = m_view_waits[id];
		v.agent = w.agent;
		v.account = m_cam.play;
		v.session = session_of_peer(m_cam.peer);
		v.since = now;
		v.deadline = w.deadline;
		v.camera = true;
		v.run = w.id;
		json::Value view = json::object();
		view.set("w", (int64_t)st.wh[0]);
		view.set("h", (int64_t)st.wh[1]);
		if(!st.settle)
			view.set("at", (int64_t)0);
		v.what.push_back(itos(st.wh[0])+"x"+itos(st.wh[1])+" "+view_what(view));
		v.key.push_back("");
		v.png.resize(1);
		v.why.resize(1);
		v.early.resize(1);
		v.q = json::object();
		v.q.set("id", ss_(id));
		v.q.set("views", json::array().append(view));
		PlayPicture pp;
		pp.step = w.k;
		pp.t = std::round((now - w.since) / 10000.0) / 100;
		pp.wh[0] = st.wh[0];
		pp.wh[1] = st.wh[1];
		w.pics.push_back(pp);
		w.view = id;
		camera_send(v);
	}

	// A picture step's picture come (or why not): the next steps
	void Module::play_picture(const ViewWait &v, const ss_ &late)
	{
		if(m_play.id != v.run || m_play.pics.empty())
			return;
		PlayPicture &pp = m_play.pics.back();
		pp.png = v.png[0];
		pp.why = !pp.png.empty() ? ss_() : !v.why[0].empty() ? v.why[0] : late;
		pp.early = v.early[0];
		m_play.view.clear();
		m_play.k++;
		play_go();
	}

	// An emit while play_input runs, in its session
	void Module::play_fired(const Entity &e, const ss_ &output, const json::Value &value,
			const ss_ &by)
	{
		const ss_ key = itos(e.id)+":"+output;
		for(const ss_ &m : m_cam.mute){
			if(m == output || m == key){
				m_cam.muted++;
				return;
			}
		}
		const ss_ v = value.is_null() ? ss_() : value.is_string() ?
				value.as_string() : value.stringify();
		const double t = std::round((interface::os::time_us() - m_play.since) /
				10000.0) / 100;
		// The same entity's output again (one emitted every tick filled the
		// list): counted on its first entry
		auto it = m_cam.event_at.find(key);
		if(it != m_cam.event_at.end()){
			json::Value &o = m_cam.events[it->second];
			o.set("count", json::jint(o, "count") + 1);
			o.set("last_value", v.substr(0, 100));
			o.set("last_t", t);
			return;
		}
		if(m_cam.events.size() >= 40)
			return;
		json::Value o = json::object();
		o.set("id", (int64_t)e.id);
		o.set("name", e.name);
		o.set("output", output);
		if(!v.empty())
			o.set("value", v.substr(0, 100));
		o.set("t", t);
		o.set("count", (int64_t)1);
		if(!by.empty())
			o.set("by", by == "player:"+itos(m_cam.rec_player) ? ss_("you") : by);
		m_cam.event_at[key] = m_cam.events.size();
		m_cam.events.append(o);
	}

	// A keys step's commands run ("event kit_play_done <id>_<step>", the last
	// of them): its actions let go, the next steps
	void Module::on_play_done(const network::Packet &packet)
	{
		if(packet.sender != m_cam.peer || m_play.id.empty() ||
				m_play.k >= m_play.steps.size() ||
				packet.data != m_play.id+"_"+itos(m_play.k))
			return;
		for(const ss_ &n : m_play.steps[m_play.k].actions)
			on_action(network::Packet(m_cam.peer, "kit:action", n+" 0"));
		m_play.k++;
		play_go();
	}

	// play_input's end: its actions let go, its answer and its pictures
	void Module::play_finish(const ss_ &note, bool failed)
	{
		const PlayWait w = m_play;
		m_play = PlayWait();
		m_cam.rec = false;
		if(!w.view.empty())
			m_view_waits.erase(w.view);
		if(w.k < w.steps.size())
			for(const ss_ &n : w.steps[w.k].actions)
				on_action(network::Packet(m_cam.peer, "kit:action", n+" 0"));
		for(const ss_ &n : w.actions)
			on_action(network::Packet(m_cam.peer, "kit:action", n+" 0"));
		json::Value r = play_body();
		double d = 0;
		for(unsigned k = 0; k < 3 && r.get("pos").is_array(); k++)
			d += std::pow(r.get("pos").at(k).as_number() - w.from[k], 2);
		json::Value from = json::array();
		for(int k = 0; k < 3; k++)
			from.append(w.from[k]);
		r.set("from", from);
		r.set("moved", std::round(std::sqrt(d) * 100) / 100);
		r.set("events", m_cam.events);
		if(m_cam.muted)
			r.set("muted", m_cam.muted);
		m_cam.events = json::array();
		m_cam.event_at.clear();
		m_cam.used = interface::os::time_us();
		// The pictures in step order, each one's step and time (s from the
		// start, as it was asked: drawn a few frames after)
		json::Value pl = json::array();
		sv_<ss_> pngs;
		bool early = false;
		for(const PlayPicture &pp : w.pics){
			json::Value o = json::object();
			o.set("step", (int64_t)pp.step);
			o.set("t", pp.t);
			o.set("width", (int64_t)pp.wh[0]);
			o.set("height", (int64_t)pp.wh[1]);
			if(pp.png.empty()){
				o.set("none", pp.why.empty() ? ss_("the run ended first") : pp.why);
			} else {
				pngs.push_back(pp.png);
				if(pp.early)
					o.set("early", true);
				early = early || pp.early;
			}
			pl.append(o);
		}
		if(pl.size())
			r.set("pictures", pl);
		const ss_ secs = json::Value(w.secs).stringify();
		ss_ text = (w.flat ? "Played "+secs+" s" : "Played "+itos(w.steps.size())+
				" steps in "+secs+" s of keys and waits")+(note.empty() ? ss_() :
				" ("+note+")")+": "+r.stringify();
		log_i(MODULE, "The server's camera played: %s", cs(text.substr(0, 300)));
		if(!pngs.empty())
			text += "\nThe server's camera drew its pictures (your body's screen) "
					"in step order: pictures says each one's step and t"+ss_(early ?
					"; early: drawn before its loading settled, far parts may be "
					"missing" : "")+".";
		mcp_answer(w.agent, text, failed, pngs);
	}

	// A play_input waiting answered: why it ends
	void Module::play_wait_end(const ss_ &why)
	{
		if(m_play.id.empty())
			return;
		m_cam.rec = false;
		if(!m_play.view.empty())
			m_view_waits.erase(m_play.view);
		mcp_answer(m_play.agent, "No answer: "+why, true);
		m_play = PlayWait();
	}

	// Its body given back: the camera still again where it was
	void Module::play_end(const ss_ &why)
	{
		if(m_cam.play.empty())
			return;
		log_i(MODULE, "The server's camera plays for %s's agent no more: %s",
				cs(m_cam.play), cs(why));
		play_wait_end(why);
		m_cam.play.clear();
		m_cam.play_agent = 0;
		const size_t cam = m_cam.peer;
		if(!cam)
			return;
		const uint64_t sid = session_of_peer(cam);
		ss_ scene, name;
		double pos[3] = {0, 0, 0};
		{
			SessionScope sc(*this, sid);
			auto pi = m_peers.find(cam);
			if(pi == m_peers.end())
				return;
			scene = pi->second.scene;
			name = pi->second.name;
			for(int k = 0; k < 3; k++)
				pos[k] = pi->second.pos[k];
			leave_round(cam, false);
			drop_guest(name);
		}
		set_peer(cam, accounts::CAMERA_NAME, app_scene(scene, sid), pos[0],
				pos[1], pos[2]);
	}

	ss_ Module::agent_state(const Peer &p, const json::Value &a, bool &failed)
	{
		json::Value s = json::object(), scenes = json::array();
		// [SERVER_VERSION_SHOWN]
		s.set("buildat_version", ss_(BUILDAT_VERSION));
		s.set("running", m_session.running);
		s.set("scene", p.scene);
		// [VOICE_CHAT] who is talking now (an agent hears nothing)
		json::Value talking = json::array();
		voice::access(m_server, [&](voice::Interface *v){
			for(const ss_ &n : v->talking())
				talking.append(n);
		});
		s.set("voice_talking", talking);
		// [KIT_AGENT_VISUALS] its entity (a parent as 0 is)
		s.set("scene_id", (int64_t)scene_entity(p.scene));
		// [KIT_SCENE_TREE] each before those under it; under: the scene
		// each is under
		json::Value under = json::object();
		const json::Value tree = scene_tree();
		for(unsigned i = 0; i < tree.size(); i++){
			scenes.append(tree.at(i).get("name"));
			if(!jstr(tree.at(i), "up").empty())
				under.set(jstr(tree.at(i), "name"), tree.at(i).get("up"));
		}
		s.set("scenes", scenes);
		if(under.size())
			s.set("scenes_under", under);
		s.set("can_make_scenes", (bool)m_host.make_scene);
		// [KIT_AGENT_VISUALS] where each scene's controls, rules and
		// environment come from: its own, a scene's it is under, the root's
		// or none
		json::Value from = json::object();
		auto source = [&](uint64_t holder, const ss_ &scene) -> ss_ {
			auto h = m_entities.find(holder);
			if(!holder || h == m_entities.end())
				return "none";
			auto up = m_entities.find(h->second.parent);
			if(h->second.parent == 1 || up == m_entities.end())
				return "root";
			return up->second.name == scene ? ss_("own") : up->second.name;
		};
		for(unsigned i = 0; i < tree.size(); i++){
			const ss_ name = jstr(tree.at(i), "name");
			json::Value f = json::object();
			uint64_t holder = 0;
			scene_instance("kit/controls", name, &holder);
			f.set("controls", source(holder, name));
			holder = 0;
			scene_instance("kit/game_rules", name, &holder);
			f.set("rules", source(holder, name));
			holder = 0;
			env_of(name, &holder);
			f.set("environment", source(holder, name));
			from.set(name, f);
		}
		s.set("scenes_from", from);
		// The default round: Running or Ended (Stop), a kit/lobby's players'
		// states (lobby, playing, over); the arenas' rounds beside it
		json::Value round = json::object(), lobby = json::object();
		round.set("state", m_session.running ? "Running" : "Ended");
		if(m_session.running && !m_session.by.empty())
			round.set("by", m_session.by);
		std::map<uint64_t, ss_> named;
		for(auto &pp : m_peers)
			if(pp.second.player)
				named[pp.second.player] = pp.second.name;
		for(auto &e : m_entities)
			for(const Instance &in : e.second.comps){
				const json::Value &st = in.state.get("states");
				if(in.type != LOBBY_TYPE || !in.disabled.empty() || !st.is_object())
					continue;
				for(json::Iterator it(st); it; ++it){
					const ss_ k = it.key();
					const uint64_t pl = k.compare(0, 7, "player:") == 0 ?
							(uint64_t)atoll(k.c_str() + 7) : 0;
					if((*it).is_string())
						lobby.set(named.count(pl) ? named[pl] : k, *it);
				}
			}
		ss_ phase = m_session.running ? "playing" : "ended";
		if(m_session.running && lobby.size()){
			bool playing = false, over = false;
			for(json::Iterator it(lobby); it; ++it){
				playing = playing || (*it).as_string() == "playing";
				over = over || (*it).as_string() == "over";
			}
			phase = playing ? "playing" : over ? "over" : "lobby";
		}
		round.set("phase", phase);
		if(lobby.size())
			round.set("lobby", lobby);
		// [KIT_BODY_VARS] the bodies with c:body_var's values, by their by
		json::Value bodies = json::object();
		for(auto &bp : m_bodies){
			auto pp = m_peers.find(bp.first);
			if(!bp.second.vars.size() || pp == m_peers.end() || !pp->second.player)
				continue;
			json::Value o = json::object();
			o.set("name", pp->second.name);
			o.set("vars", bp.second.vars);
			bodies.set("player:"+itos(pp->second.player), o);
		}
		if(bodies.size())
			round.set("bodies", bodies);
		// [MUSIC_SYNTH] what each player hears
		json::Value music = json::object();
		for(auto &pp : m_peers){
			json::Value h = pp.second.player ? music_heard(pp.second) :
					json::null();
			if(!h.is_null())
				music.set("player:"+itos(pp.second.player), h);
		}
		if(music.size())
			round.set("music", music);
		int64_t rounds = 0;
		for(auto &gs : m_sessions)
			rounds += !gs.second->draft && !gs.second->bench;
		if(rounds)
			round.set("arena_rounds", rounds);
		s.set("round", round);
		// [KIT_AGENT_NEXT_1] 2: the session it is in: the main round or its
		// draft
		{
			GameSession *gs = active_session();
			json::Value se = json::object();
			se.set("id", (int64_t)m_active);
			se.set("kind", ss_(!gs ? "main" : gs->bench ? "bench" : gs->draft ?
					"draft" : "game"));
			se.set("where", session_where(m_active));
			s.set("session", se);
		}
		// [WB_RENAME_LEFTOVERS] list_aitta's game filter, as kit:edit_state's
		if(!m_host.project.empty())
			s.set("game", game_of(author_of(p)));
		// [KIT_AGENT_VISUALS] the save it is
		if(!m_host.project.empty())
			s.set("save", m_host.project);
		s.set("undo", (int64_t)m_undo[p.name].size());
		// [KIT_GENERATORS] (4z37f) the generators and their last runs
		const json::Value gens = generators_json(a.get("scene").is_string() ?
				a.get("scene").as_string() : ss_("*"));
		if(gens.size())
			s.set("generators", gens);
		// [KIT_AGENT_FEEDBACK_1117] 10: only a scene's, some ids' or a type's
		// entities; state false: no component's state
		const json::Value &fs = a.get("scene"), &fi = a.get("ids"),
				&ft = a.get("type");
		const bool with_state = !a.get("state").is_false();
		std::set<uint64_t> ids;
		for(unsigned i = 0; fi.is_array() && i < fi.size(); i++)
			if(fi.at(i).is_number())
				ids.insert((uint64_t)fi.at(i).as_number());
		failed = true;
		if(!fi.is_undefined() && (!fi.is_array() || fi.size() > 1000))
			return "ids: a list of entity ids, 1000 at most";
		// ([KIT_ROOT_EDIT] scene "": the app root's)
		if(!fs.is_undefined() && (!fs.is_string() || (!fs.as_string().empty() &&
				!scene_entity(fs.as_string()))))
			return "scene: no scene named "+fs.stringify().substr(0, 80)+
					" (get_state's scenes; \"\": the app root's)";
		if(!ft.is_undefined() && !ft.is_string())
			return "type: a type's name (kit/part, local/...)";
		failed = false;
		json::Value es = authored_json(true).get("entities"), kept = json::array();
		for(unsigned i = 0; i < es.size(); i++){
			const uint64_t id = (uint64_t)json::jint(es.at(i), "id", 0);
			auto it = m_entities.find(id);
			ss_ sc;
			const bool in_scene = it != m_entities.end() &&
					scene_of(it->second, &sc);
			const bool root = it != m_entities.end() && on_root(it->second);
			if((fi.is_array() && !ids.count(id)) || (fs.is_string() &&
					(it == m_entities.end() || !(fs.as_string().empty() ? root :
					(it->second.kind == "scene" && it->second.name ==
					fs.as_string()) || (in_scene && sc == fs.as_string())))))
				continue;
			// [KIT_ROOT_EDIT] the app root's marked: every scene's
			if(root)
				es[i].set("app_root", true);
			json::Value &cs_ = es[i]["components"];
			bool typed = !ft.is_string();
			for(unsigned c = 0; c < cs_.size(); c++)
				typed = typed || jstr(cs_.at(c), "type") == ft.as_string();
			if(!typed)
				continue;
			for(unsigned c = 0; with_state && m_session.running &&
					it != m_entities.end() && c < cs_.size() &&
					c < it->second.comps.size(); c++)
				cs_[c].set("state", it->second.comps[c].state);
			// [KIT_ZONE_SHAPES] a zone's kind and shape
			for(unsigned c = 0; it != m_entities.end() && it->second.has_pos &&
					c < cs_.size() && c < it->second.comps.size(); c++)
				if(!m_types[it->second.comps[c].type].zone.empty())
					cs_[c].set("zone", zone_json(it->second, it->second.comps[c]));
			// [KIT_ENV_INHERIT] a scene's environment's parameters from above
			for(unsigned c = 0; it != m_entities.end() && c < cs_.size() &&
					c < it->second.comps.size(); c++){
				const json::Value inh = env_inherited(it->second,
						it->second.comps[c]);
				if(inh.size())
					cs_[c].set("inherited", inh);
			}
			kept.append(es.at(i));
		}
		s.set("entities", kept);
		return s.stringify();
	}

	ss_ Module::agent_types(const ss_ &type, bool &failed)
	{
		if(!type.empty()){
			if(!m_palette.count(type)){
				failed = true;
				return "No type \""+type.substr(0, 64)+"\" in the palette";
			}
			json::Value o = json::object();
			const json::Value &d = m_types[type].decl;
			o.set("type", type);
			for(const char *k : {"about", "params", "inputs", "outputs",
					"no_position", "component", "root", "single", "player",
					"zone"})
				if(!d.get(k).is_undefined())
					o.set(k, d.get(k));
			o.set("addable", addable(type));
			// [KIT_CUSTOM_TYPES] the project's own (get_type, put_type)
			if(m_local_types.count(type))
				o.set("custom", true);
			return o.stringify();
		}
		json::Value list = json::array();
		for(const ss_ &t : m_palette){
			const json::Value &about = m_types[t].decl.get("about");
			json::Value o = json::object();
			o.set("type", t);
			o.set("group", jstr(about, "group"));
			o.set("what", jstr(about, "what"));
			if(m_local_types.count(t))
				o.set("custom", true);
			list.append(o);
		}
		return list.stringify();
	}

	// The reads ("=..." tools): what the account's editor shows, of its
	// session and the agent's scene
	ss_ Module::agent_read(Peer &p, size_t peer, const ss_ &op, const json::Value &a,
			bool &failed)
	{
		// [KIT_AGENT_NEXT_1] 2: from a draft, the main round's
		if(op == "=state" && a.get("main").is_true() && m_active){
			SessionScope sc(*this, 0);
			return agent_state(p, a, failed);
		}
		WorldScope ws(m_w, world_named(p.scene));
		uint64_t id = 0;
		const json::Value &iv = a.get("id");
		const bool id_ok = iv.is_number() && iv.as_number() >= 1 &&
				iv.as_number() <= 9e15 && iv.as_number() == std::floor(iv.as_number());
		if(id_ok)
			id = (uint64_t)iv.as_number();
		if(op == "=state")
			return agent_state(p, a, failed);
		// [KIT_AGENT_NEXT_1] 2, 3b
		if(op == "=checkpoints")
			return checkpoint_list();
		if(op == "=diff")
			return agent_diff(a, failed);
		if(op == "=playtest")
			return playtest_report(failed);
		if(op == "=types")
			return agent_types(jstr(a, "type"), failed);
		// [KIT_PROJECT_EXPORT]
		// [KIT_SCENE_PACKAGES] and =export_scene, one scene's
		if(op == "=export" || op == "=export_scene"){
			sv_<std::pair<ss_, ss_>> files;
			ss_ why;
			failed = op == "=export" ? !project_files(p, files, why) :
					!scene_files(author_of(p), jstr(a, "scene").empty() ? p.scene :
					jstr(a, "scene").substr(0, 64), files, why);
			if(failed)
				return "Refused: "+why;
			json::Value o = json::object(), t = json::object(),
					b = json::object();
			for(auto &f : files)
				if(f.first == "edits.bin" || f.first.compare(0, 9, "textures/") == 0)
					b.set(f.first, base64(f.second));
				else
					t.set(f.first, f.second);
			o.set("game", m_host.project);
			o.set("files", t);
			o.set("base64", b);
			// [KIT_API_1] (item 10) as a publish's
			const ss_ w = pub_experimental(files);
			if(!w.empty())
				o.set("warning", w);
			return o.stringify();
		}
		if(op == "=projects" || op == "=copy_project" ||
				op == "=rename_project"){
			bool admin = false;
			account_of(peer, &admin);
			const ss_ what = op == "=projects" ? "list" :
					op == "=copy_project" ? "copy" : "rename";
			json::Value out = json::object();
			ss_ why = !admin ? "the games are an admin's: an admin token's "
					"(an admin's account, its scope Admin)" : !m_host.projects ?
					"this app has no games" : "";
			{
				// [KIT_EDIT_TICK] a copy of this game has its last edits
				SessionScope sc(*this, 0);
				save_authored(true);
			}
			failed = !why.empty() || !m_host.projects(what, a, out, why);
			log_i(MODULE, "%s: %s %s: %s", cs(p.name), cs(what),
					cs(a.stringify().substr(0, 200)), failed ? cs("refused, "+why) :
					"done");
			return failed ? "Refused: "+why : out.stringify();
		}
		if(op == "=type"){
			json::Value o = json::object();
			ss_ why;
			if(!get_local(local_name(jstr(a, "type")), o, why)){
				failed = true;
				return why;
			}
			return o.stringify();
		}
		if(op == "=publish_log")
			return agent_publish_log(peer, failed);
		if(op == "=guide"){
			// [KIT_AGENT_VISUALS]
			const ss_ topic = jstr(a, "topic");
			if(topic == "visuals")
				return agent_visuals();
			if(topic == "music")
				return agent_music();
			if(!topic.empty()){
				failed = true;
				return "topic: \"visuals\", \"music\" or none (the main guide)";
			}
			return agent_guide(p.name, true);
		}
		// [MUSIC_SYNTH]
		if(op == "=music"){
			ss_ text = jstr(a, "text");
			if(a.get("entity").is_number()){
				auto it = m_entities.find((uint64_t)a.get("entity").as_number());
				const Instance *in = it == m_entities.end() ? nullptr :
						music_of(it->second);
				if(!in){
					failed = true;
					return "entity: a kit/music's id";
				}
				text = jstr(in->params, "song");
			}
			ss_ why;
			auto song = interface::jam::parse(text, &why);
			if(!song){
				failed = true;
				return text.empty() ? "entity or text: a song" : why;
			}
			const double sec = a.get("seconds").is_number() ?
					a.get("seconds").as_number() : 0;
			if(!(sec >= 0 && sec <= 120)){
				failed = true;
				return "seconds: 0...120";
			}
			// simplified: rendered on Kit's thread, the round waiting
			// (~33 ms a second of music); a worker thread is the upgrade
			// if agents analyze while others play
			const interface::jam::Info info = interface::jam::info(*song);
			const double whole = (double)info.end / interface::jam::RATE + 0.1;
			ss_ out = interface::jam::analyze(*song, sec > 0 ? sec :
					std::min(whole, 120.0), jstr(a, "mood"), jstr(a, "track"));
			failed = out.compare(0, 9, "{\"error\":") == 0;
			return out;
		}
		if(op == "=goals"){
			json::Value w = agent_goals();
			level_warnings(w);
			return w.stringify();
		}
		if(op == "=history")
			return agent_history(a, failed);
		if(op == "=session")
			return agent_session(a, failed);
		if(op == "=voxels")
			return agent_get_voxels(p, a, failed);
		if(op == "=ground")
			return agent_get_ground(p, a, failed);
		if(op == "=links"){
			if(!iv.is_undefined() && !id_ok){
				failed = true;
				return "id: an entity's";
			}
			auto takes = [&](uint64_t to, const ss_ &input){
				auto e = m_entities.find(to);
				for(size_t c = 0; e != m_entities.end() && c < e->second.comps.size(); c++){
					auto t = m_types.find(e->second.comps[c].type);
					if(t != m_types.end() && t->second.in_types.count(input))
						return t->second.in_types.at(input);
				}
				return ss_("?");
			};
			json::Value out = json::array();
			for(auto &x : m_entities){
				if(!authored(x.second))
					continue;
				for(size_t c = 0; c < x.second.comps.size(); c++){
					const Instance &in = x.second.comps[c];
					auto t = m_types.find(in.type);
					for(const Link &l : in.links){
						if(id && x.first != id && l.to != id)
							continue;
						json::Value o = json::object();
						o.set("id", (int64_t)x.first);
						o.set("comp", (int64_t)c);
						o.set("output", l.output);
						o.set("to", (int64_t)l.to);
						// [KIT_SCENE_PACKAGES] by name, in the player's scene
						if(!l.name.empty())
							o.set("to_name", l.name);
						o.set("input", l.input);
						o.set("sends", t != m_types.end() &&
								t->second.out_types.count(l.output) ?
								t->second.out_types.at(l.output) : ss_("?"));
						o.set("takes", takes(l.to, l.input));
						out.append(o);
					}
				}
			}
			return out.stringify();
		}
		if(op == "=log"){
			auto it = m_logs.find(id);
			if(!id_ok || (!m_entities.count(id) && it == m_logs.end())){
				failed = true;
				return "id: an entity's";
			}
			json::Value lines = json::array();
			for(size_t i = 0; it != m_logs.end() && i < it->second.size(); i++)
				lines.append(it->second[i]);
			return lines.stringify();
		}
		if(op == "=events"){
			std::deque<std::pair<ss_, ss_>> q;
			{
				std::lock_guard<std::mutex> lock(m_agent_box->m);
				auto it = m_agent_box->later.find(peer);
				if(it != m_agent_box->later.end()){
					q.swap(it->second);
					m_agent_box->later.erase(it);
				}
			}
			json::Value out = json::array();
			for(auto &e : q){
				json::Value o = json::object();
				o.set("event", e.first);
				const json::Value v = e.first == "warning" ? json::Value() :
						json::load_string(e.second.c_str());
				if(v.is_undefined())
					o.set("text", e.second);
				else
					o.set("data", v);
				out.append(o);
			}
			return out.stringify();
		}
		if(op == "=prefabs"){
			const ss_ name = jstr(a, "prefab");
			if(!name.empty()){
				const json::Value *pf = m_prefab_palette.count(name) ?
						prefab(name) : nullptr;
				if(!pf){
					failed = true;
					return "No prefab \""+name.substr(0, 130)+"\" in the palette";
				}
				json::Value o = json::object(), v = json::object();
				o.set("prefab", name);
				for(const char *k : {"version", "group", "entities"})
					if(!pf->get(k).is_undefined())
						o.set(k, pf->get(k));
				const json::Value &vx = pf->get("voxels");
				for(const char *k : {"at", "size", "air"})
					if(vx.is_object() && !vx.get(k).is_undefined())
						v.set(k, vx.get(k));
				if(vx.is_object())
					o.set("voxels", v);
				return o.stringify();
			}
			const ss_ author = prefab_author(p);
			std::map<ss_, int64_t> copies;
			for(auto &e : m_entities)
				if(authored(e.second) && is_root(e.second))
					copies[jstr(e.second.prefab, "of")]++;
			json::Value out = json::array();
			for(const ss_ &n : m_prefab_palette){
				const json::Value *pf = prefab(n);
				if(!pf)
					continue;
				json::Value o = json::object();
				o.set("prefab", n);
				o.set("version", json::jint(*pf, "version", 1));
				o.set("entities", (int64_t)pf->get("entities").size());
				o.set("copies", copies[n]);
				if(pf->get("group").is_string())
					o.set("group", pf->get("group"));
				if(pf->get("voxels").is_object())
					o.set("voxels", pf->get("voxels").get("size"));
				if(!author.empty() && jstr(*pf, "package").empty() &&
						n.compare(0, author.size() + 1, author+"/") == 0)
					o.set("own", true);
				out.append(o);
			}
			return out.stringify();
		}
		if(op == "=items"){
			json::Value out = json::object();
			for(auto &it : m_item_types)
				out.set(it.first, it.second);
			return out.stringify();
		}
		if(op == "=voxel_types"){
			const json::Value all = voxel_palette();
			json::Value out = json::array();
			for(unsigned i = 0; i < all.size(); i++){
				json::Value o = json::object();
				for(const char *k : {"name", "kind", "solid", "transparent",
						"light", "top", "bottom"})
					if(!all.at(i).get(k).is_undefined())
						o.set(k, all.at(i).get(k));
				// [KIT_TEXTURE_DESIGNER] a builder's type's texture, to edit
				if(!all.at(i).get("author").is_undefined())
					o.set("texture", all.at(i).get("texture"));
				out.append(o);
			}
			return out.stringify();
		}
		// [KIT_AGENT_NEXT_2] 6
		if(op == "=sounds"){
			const ss_ one = jstr(a, "sound");
			if(!one.empty()){
				auto it = m_sounds.find(one);
				json::Value t;
				ss_ why;
				if(it == m_sounds.end() || !blip_unpack(jstr(it->second, "params"),
						t, why)){
					failed = true;
					return it == m_sounds.end() ? "No sound "+one.substr(0, 129) :
							"Its params: "+why;
				}
				return t.stringify();
			}
			json::Value out = json::array();
			for(auto &it : m_sounds){
				json::Value o = json::object();
				o.set("name", it.first);
				for(const char *k : {"author", "version", "params", "package"})
					if(!it.second.get(k).is_undefined())
						o.set(k, it.second.get(k));
				out.append(o);
			}
			return out.stringify();
		}
		// [KIT_TEXTURE_DESIGNER]
		if(op == "=textures"){
			// The designer's presets at seed 1 (weave.preset(name, 1))
			static const char *const PRESETS[][2] = {
				{"grass", "weave1:00000g4l2936b99n4kgq97veq0mo1bsdefv00c1399f5aga3bl765"},
				{"dirt", "weave1:00000g7akpb5if134kgq98qraegb2a9f2fv00dl399f5aga3bl5j5"},
				{"stone", "weave1:00000g8f2s36iqrf4kgq94qjak9u3dfdefvaee238pgta38ebv2n5"},
				{"cobble", "weave1:04000g8b2c16eqbd4gga9164omeo272f2fv00ae2asf5k3gfl8005"},
				{"bricks", "weave1:01000g9ei997idp5ctftn164omhu172f2fv008r3ahf544d9d8005"},
				{"planks", "weave1:03000ga6u9v8an9n58dp9164omd52a9f2ub00783ahacgtbma2005"},
				{"sand", "weave1:00000gdfhs7c7bbn4kgq9a72qul415ff2nv00ae399f5aga3bl404"},
				{"regolith", "weave1:00000g9b4s37esrd4kgq94uiqabi3bsdefv00n8399f5aga3bl8p5"},
				{"metal", "weave1:02000g9vad78f3sl5kmb5164om5513sf2pi00421ah00003vqg006"},
				{"ice", "weave1:00000g8vgure7svp4kgq9164om552i82tfvvv4f38pgta38ebv005"},
			};
			const ss_ one = jstr(a, "texture");
			if(!one.empty()){
				auto it = m_weaves.find(one);
				const ss_ recipe = it != m_weaves.end() ? jstr(it->second,
						"recipe") : weave_texture_ok(one) ? "weave1:"+one.substr(23) :
						one;
				json::Value t;
				failed = !weave_unpack(recipe, &t);
				return failed ? "No recipe texture "+one.substr(0, 129) :
						t.stringify();
			}
			json::Value out = json::object(), up = json::array(),
					rs = json::array(), ps = json::object();
			for(const ss_ &t : m_textures)
				up.append(t);
			for(auto &it : m_weaves){
				json::Value o = json::object();
				o.set("name", it.first);
				o.set("version", it.second.get("version"));
				o.set("recipe", it.second.get("recipe"));
				o.set("texture", weave_texture(jstr(it.second, "recipe")));
				rs.append(o);
			}
			for(auto &pr : PRESETS)
				ps.set(pr[0], ss_(pr[1]));
			out.set("uploads", up);
			out.set("recipes", rs);
			out.set("presets", ps);
			return out.stringify();
		}
		failed = true;
		return "No read "+op;
	}

	// get_voxels: a box's voxels as characters, a key of them to names
	ss_ Module::agent_get_voxels(const Peer &p, const json::Value &a, bool &failed)
	{
		static const int64_t MAX_CELLS = 4096;
		static const char KEYS[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOP"
				"QRSTUVWXYZ0123456789";
		failed = true;
		int at[3], n[3];
		const json::Value &aj = a.get("at"), &nj = a.get("size");
		for(unsigned k = 0; k < 3; k++){
			if(!aj.is_array() || aj.size() != 3 || !aj.at(k).is_number() ||
					std::fabs(aj.at(k).as_number()) > MAX_COORD)
				return "at: three whole numbers within "+itos((int)MAX_COORD);
			if(!nj.is_array() || nj.size() != 3 || !nj.at(k).is_number() ||
					nj.at(k).as_number() < 1 || nj.at(k).as_number() > MAX_CELLS)
				return "size: three whole numbers 1 or more";
			at[k] = (int)std::floor(aj.at(k).as_number());
			n[k] = (int)nj.at(k).as_number();
		}
		if((int64_t)n[0] * n[1] * n[2] > MAX_CELLS)
			return "size: "+itos(MAX_CELLS)+" cells at most";
		auto si = m_host.scenes.find(p.scene);
		if(si == m_host.scenes.end())
			return "not in a scene of the app's";
		std::map<ss_, char> key = {{"air", '.'}};
		json::Value layers = json::array();
		bool any = false;
		// [KIT_AGENT_VISUALS] the sections it reads loaded (generated), as a
		// player near them would, MAX_LOADS a call (each takes a moment)
		static const int MAX_LOADS = 8;
		const World *pw = world_named(p.scene);
		const bool may_load = !(pw && pw->world_scene && pw->wp.none());
		std::set<std::tuple<int, int, int>> tried;
		int loads = 0, unloaded = 0, generating = 0;
		voxelworld::access(m_server, si->second, [&](voxelworld::Instance *w){
			any = true;
			const interface::VoxelFormat &f = w->get_voxel_reg()->get_format();
			for(int y = 0; y < n[1]; y++){
				json::Value rows = json::array();
				for(int z = 0; z < n[2]; z++){
					ss_ row;
					for(int x = 0; x < n[0]; x++){
						const pv::Vector3DInt32 q(at[0] + x, at[1] + y, at[2] + z);
						const pv::Vector3DInt16 sp = section_of(w, q);
						if(may_load && !loaded(w, q) && loads < MAX_LOADS &&
								sp.getY() >= WORLD_SECTION_Y0 &&
								sp.getY() <= WORLD_SECTION_Y1 &&
								tried.insert(std::make_tuple(sp.getX(), sp.getY(),
								sp.getZ())).second){
							if(!hm_section(w, q) && !loaded(w, q))
								w->load_or_generate_section(sp);
							loads++;
						}
						char ch = '?';
						const interface::VoxelDefinition *d = !loaded(w, q) ?
								nullptr : w->get_voxel_reg()->get(
								f.id.get(w->get_voxel(q, true).data));
						// [KIT_SCENES_EMPTY_CELL] id 0, nameless: loaded and
						// not generated yet ("?" as unloaded is)
						if(d && d->name.block_name.empty()){
							d = nullptr;
							generating++;
						}
						if(d){
							const ss_ &name = d->name.block_name;
							auto ki = key.find(name);
							if(ki != key.end()){
								ch = ki->second;
							} else if(key.size() - 1 < sizeof KEYS - 1){
								ch = KEYS[key.size() - 1];
								key[name] = ch;
							} else {
								ch = '*';
							}
						}
						unloaded += ch == '?';
						row += ch;
					}
					rows.append(row);
				}
				layers.append(rows);
			}
		});
		if(!any)
			return "the scene has no voxels";
		failed = false;
		json::Value o = json::object(), from = json::array(), size = json::array(),
				names = json::object();
		for(int k = 0; k < 3; k++){
			from.append((int64_t)at[k]);
			size.append((int64_t)n[k]);
		}
		for(auto &k : key)
			names.set(ss_(1, k.second), k.first);
		if(key.size() - 1 >= sizeof KEYS - 1)
			names.set("*", "another voxel (more than "+itos(sizeof KEYS - 1)+
					" in the box)");
		o.set("at", from);
		o.set("size", size);
		o.set("key", names);
		o.set("layers", layers);
		if(loads)
			o.set("sections_loaded", (int64_t)loads);
		if(unloaded)
			o.set("not_loaded", itos(unloaded)+" cells (\"?\"): "+(generating ?
					ss_("being generated; ask again in a moment") : !may_load ?
					ss_("the scene's kit/terrain surface is none") : loads >=
					MAX_LOADS ? "more sections than "+itos(MAX_LOADS)+" a call "
					"loads; ask again" : ss_("above or below the world's "
					"sections")));
		return o.stringify();
	}

	// [KIT_AGENT_VISUALS] get_ground: the ground's height over an area of the
	// agent's scene, every step cells, from its World (the heightmap's
	// samples, or the generator's ground), nothing loaded; and the voxel
	// sections loaded there
	// simplified: a voxel World's is the generator's alone (edits, caves,
	// decorations and kit/terrain_region's islands not in it); get_voxels
	// reads those
	ss_ Module::agent_get_ground(const Peer &p, const json::Value &a, bool &failed)
	{
		static const int MAX_SIDE = 1024, MAX_SAMPLES = 4096, MAX_STEP = 64;
		failed = true;
		const json::Value &aj = a.get("at"), &nj = a.get("size"),
				&sj = a.get("step");
		int at[2], n[2];
		for(unsigned k = 0; k < 2; k++){
			if(!aj.is_array() || aj.size() != 2 || !aj.at(k).is_number() ||
					std::fabs(aj.at(k).as_number()) > MAX_COORD)
				return "at: [x, z], whole numbers within "+itos((int)MAX_COORD);
			if(!nj.is_array() || nj.size() != 2 || !nj.at(k).is_number() ||
					nj.at(k).as_number() < 1 || nj.at(k).as_number() > MAX_SIDE)
				return "size: [width, depth], each 1..."+itos(MAX_SIDE);
			at[k] = (int)std::floor(aj.at(k).as_number());
			n[k] = (int)nj.at(k).as_number();
		}
		auto samples = [&](int s){
			return (int64_t)((n[0] + s - 1) / s) * ((n[1] + s - 1) / s);
		};
		int step = 1;
		if(!sj.is_undefined()){
			if(!sj.is_number() || sj.as_number() < 1 || sj.as_number() > MAX_STEP)
				return "step: 1..."+itos(MAX_STEP);
			step = (int)sj.as_number();
		} else {
			while(step < MAX_STEP && samples(step) > MAX_SAMPLES)
				step++;
		}
		if(samples(step) > MAX_SAMPLES)
			return "size and step: "+itos(MAX_SAMPLES)+" samples at most (a "
					"larger step)";
		World *pw = world_named(p.scene);
		auto si = m_host.scenes.find(p.scene);
		if(!pw || !pw->world_scene || si == m_host.scenes.end())
			return "the scene has no World";
		const world::Params &wp = pw->wp;
		if(wp.none() || (!wp.heightmap() && wp.generator == "empty"))
			return "the scene has no ground: its kit/terrain's surface is none "
					"or its generator empty";
		json::Value rows = json::array();
		if(wp.heightmap()){
			bool any = false;
			heightmap::access(m_server, pw->world_scene,
					[&](heightmap::Instance *map){
				any = true;
				const int ox = hm_ox(map), oz = hm_oz(map);
				for(int z = 0; z < n[1]; z += step){
					json::Value row = json::array();
					for(int x = 0; x < n[0]; x += step){
						const int sx = at[0] + x - ox, sz = at[1] + z - oz;
						if(sx < 0 || sz < 0 || sx >= map->samples_x() ||
								sz >= map->samples_z())
							row.append(json::null());
						else
							row.append(std::round(map->get_height(sx, sz) * 100) /
									100);
					}
					rows.append(row);
				}
			});
			if(!any)
				return "the scene's heightmap is not there";
		} else {
			world::Heights h;
			h.p = wp;
			valleys_query(h);
			if(h.p.generator == "valleys" && !h.valleys)
				return "the valleys generator needs builtin/luanti_mapgen";
			sv_<int> top;
			for(int z = 0; z < n[1]; z += step){
				json::Value row = json::array();
				for(int x = 0; x < n[0]; x += step){
					const int wx = at[0] + x, wz = at[1] + z;
					if(wp.finite() && !wp.in_map(wx, wz)){
						row.append(json::null());
						continue;
					}
					h.tops(wx, wz, 1, 1, top);
					row.append((int64_t)top[0]);
				}
				rows.append(row);
			}
		}
		// The sections loaded over the area (players near, edits, get_voxels)
		json::Value secs = json::array();
		size_t more = 0;
		voxelworld::access(m_server, si->second, [&](voxelworld::Instance *w){
			const pv::Vector3DInt16 ss = w->get_section_size_voxels();
			for(const pv::Vector3DInt16 &s : w->get_loaded_sections()){
				const int x0 = s.getX() * ss.getX(), z0 = s.getZ() * ss.getZ();
				if(x0 + ss.getX() <= at[0] || x0 >= at[0] + n[0] ||
						z0 + ss.getZ() <= at[1] || z0 >= at[1] + n[1])
					continue;
				if(secs.size() >= 256){
					more++;
					continue;
				}
				json::Value sv = json::array();
				sv.append((int64_t)s.getX());
				sv.append((int64_t)s.getY());
				sv.append((int64_t)s.getZ());
				secs.append(sv);
			}
		});
		failed = false;
		json::Value o = json::object(), from = json::array(), size = json::array();
		for(int k = 0; k < 2; k++){
			from.append((int64_t)at[k]);
			size.append((int64_t)n[k]);
		}
		o.set("at", from);
		o.set("size", size);
		o.set("step", (int64_t)step);
		o.set("surface", wp.heightmap() ? "heightmap" : "voxels");
		o.set("generator", wp.generator);
		o.set("sea_level", (int64_t)wp.sea_level);
		if(wp.finite()){
			json::Value m = json::array();
			for(int64_t v : {(int64_t)wp.x0(), (int64_t)wp.z0(),
					(int64_t)wp.width, (int64_t)wp.depth})
				m.append(v);
			o.set("map", m);
		}
		o.set("heights", rows);
		o.set("about", wp.heightmap() ? "each row z from at's up, each "
				"height x from at's, every step cells: the heightmap's surface "
				"(null: past it)" : "each row z from at's up, each value x from "
				"at's, every step cells: the top cell of the generated ground "
				"(null: past the map; water over it up to sea_level). Hand "
				"edits, caves, decorations and islands are not in it: "
				"get_voxels reads them");
		o.set("section_size", (int64_t)WORLD_SECTION);
		o.set("loaded_sections", secs);
		if(more)
			o.set("loaded_sections_more", (int64_t)more);
		return o.stringify();
	}

	// [KIT_GOALS] The editor's goal warnings (editor.lua's NT.goal_check(), of
	// the authored entities of every scene)
	json::Value Module::agent_goals()
	{
		auto goal_of = [&](uint64_t id) -> const Instance* {
			auto it = m_entities.find(id);
			for(size_t c = 0; it != m_entities.end() && authored(it->second) &&
					c < it->second.comps.size(); c++)
				if(it->second.comps[c].type == "kit/goal")
					return &it->second.comps[c];
			return nullptr;
		};
		auto there = [&](const json::Value &v){
			if(!v.is_number() || v.as_number() < 1 || v.as_number() > 9e15)
				return false;
			auto it = m_entities.find((uint64_t)v.as_number());
			return it != m_entities.end() && authored(it->second);
		};
		typedef std::map<uint64_t, sv_<uint64_t>> Next;
		Next from, into;
		std::set<uint64_t> activated;
		for(auto &x : m_entities){
			if(!authored(x.second))
				continue;
			for(const Instance &c : x.second.comps)
				for(const Link &l : c.links){
					auto to = m_entities.find(l.to);
					if(to == m_entities.end() || !authored(to->second) ||
							l.to == x.first)
						continue;
					const bool goal = goal_of(l.to);
					if(!goal || l.input == "activate"){
						from[x.first].push_back(l.to);
						into[l.to].push_back(x.first);
					}
					if(goal && l.input == "activate")
						activated.insert(l.to);
				}
		}
		auto walk = [](Next &next, uint64_t start){
			std::map<uint64_t, int> depth = {{start, 0}};
			std::deque<uint64_t> q = {start};
			while(!q.empty()){
				const uint64_t id = q.front();
				q.pop_front();
				const int d = depth[id] + 1;
				for(uint64_t to : next[id])
					if(depth.emplace(to, d).second)
						q.push_back(to);
			}
			return depth;
		};
		// The deepest goal of a walk, the lowest id of those
		auto deepest = [&](const std::map<uint64_t, int> &depth){
			uint64_t best = 0;
			int bd = -1;
			for(auto &x : depth)
				if(goal_of(x.first) && x.second > bd){
					best = x.first;
					bd = x.second;
				}
			return best;
		};
		auto label = [&](uint64_t id){
			auto it = m_entities.find(id);
			return "entity "+itos(id)+(it == m_entities.end() ? ss_() :
					" ("+it->second.name+")");
		};
		json::Value out = json::array();
		for(auto &x : m_entities){
			const Instance *c = goal_of(x.first);
			if(!c)
				continue;
			const json::Value &ps = c->params;
			const ss_ kind = jstr(ps, "kind"), pick = jstr(ps, "pick", "entity");
			auto warn = [&](const ss_ &line){
				out.append(label(x.first)+": "+line);
			};
			if(!activated.count(x.first) && !ps.get("autostart").is_true())
				warn("nothing activates it: no link to its activate, autostart off");
			if(kind == "use" && !there(ps.get("target")))
				warn("a use goal with no object to use (target)");
			if(kind == "place_item" && pick == "entity" && !there(ps.get("target")))
				warn("a place_item goal with nowhere to put it (target or pick)");
			if(kind == "attack" && pick == "entity" && !there(ps.get("target")))
				warn("an attack goal with no one to attack (target or pick)");
			if(kind == "signal" && jstr(ps, "audience") != "players" &&
					!there(ps.get("via")))
				warn("a signal goal with nothing for bots to use (via)");
			const json::Value &vr = ps.get("validate_reachable");
			if(!vr.is_number() || vr.as_number() == 0)
				continue;
			const uint64_t fin = there(vr) ? (uint64_t)vr.as_number() : 0;
			if(!goal_of(fin)){
				warn("validate reachable names no goal");
				continue;
			}
			const std::map<uint64_t, int> depth = walk(from, x.first);
			if(!depth.count(fin))
				warn("no chain of links reaches "+label(fin)+": last reached "+
						label(deepest(depth))+", first cut off "+
						label(deepest(walk(into, fin))));
		}
		return out;
	}

	// [KIT_SIDE_SCENERY] (3) Whether an authored entity's look lies wholly in
	// front of its scene's side camera's clip: kit/controls camera side, the
	// camera at lower z than the plane (lower z the foreground), what is
	// nearer than side_clip in front of the plane never drawn (controls.lua).
	// front: the farthest z its look reaches; clip: the z the view begins at.
	// simplified: a look's box (a polygon's points and depth, a size, a
	// sphere's radius) turned with the entity; a look with its own rotation or
	// an extent by a sphere round all of it, so such a one may go unwarned
	// clips: the scenes' clips found so far (a scan's), NaN where not side
	bool Module::side_clipped(const Entity &e, double &front, double &clip,
			std::map<ss_, double> *clips)
	{
		auto num = [](const json::Value &v, double def){
			return v.is_number() && std::isfinite(v.as_number()) ? v.as_number() : def;
		};
		// (scenery: not one with a movement, which goes where it steps)
		ss_ scene;
		if(!e.has_pos || !e.kind.empty() || !authored(e) || movement_on(e) ||
				!scene_of(e, &scene))
			return false;
		auto ci = clips ? clips->find(scene) : std::map<ss_, double>::iterator();
		if(clips && ci != clips->end()){
			clip = ci->second;
		} else {
			const json::Value cp = controls_params(scene);
			clip = jstr(cp, "camera") != "side" ? NAN : plane_depth(scene) -
					std::min(num(cp.get("distance"), 6), num(cp.get("side_clip"), 0.55));
			if(clips)
				(*clips)[scene] = clip;
		}
		if(std::isnan(clip))
			return false;
		double w[3];
		Turn q;
		world_of(e, w, &q);
		bool any = false;
		front = -1e300;
		for(const Instance &in : e.comps){
			const json::Value &d = m_types[in.type].decl.get("look");
			if(!d.is_object())
				continue;
			const json::Value look = look_of(in, d);
			double c[3] = {0, 0, 0}, h[3] = {0.4, 0.4, 0.4};
			const json::Value &pts = look.get("points"), &sz = look.get("size"),
					&off = look.get("offset");
			if(jstr(look, "shape") == "polygon" && pts.is_array() && pts.size()){
				double lo[2] = {1e300, 1e300}, hi[2] = {-1e300, -1e300};
				for(unsigned i = 0; i < pts.size(); i++)
					for(unsigned k = 0; k < 2; k++){
						const double v = num(pts.at(i).at(k), 0);
						lo[k] = std::min(lo[k], v);
						hi[k] = std::max(hi[k], v);
					}
				for(int k = 0; k < 2; k++){
					c[k] = (lo[k] + hi[k]) / 2;
					h[k] = (hi[k] - lo[k]) / 2;
				}
				h[2] = num(look.get("depth"), 1) / 2;
			} else if(sz.is_array()){
				for(unsigned k = 0; k < 3; k++)
					h[k] = std::fabs(num(sz.at(k), 1)) / 2;
			} else if(sz.is_number()){
				h[0] = h[1] = h[2] = std::fabs(num(sz, 0.4));
			}
			for(unsigned k = 0; k < 3 && off.is_array(); k++)
				c[k] += num(off.at(k), 0);
			const json::Value &rot = look.get("rotation");
			const bool round = !look.get("extent").is_undefined() ||
					!look.get("when").is_undefined() || (rot.is_array() &&
					(num(rot.at(0u), 0) || num(rot.at(1u), 0) || num(rot.at(2u), 0)));
			double z = w[2];
			if(round){
				z += std::sqrt(c[0] * c[0] + c[1] * c[1] + c[2] * c[2]) +
						std::sqrt(h[0] * h[0] + h[1] * h[1] + h[2] * h[2]) +
						(look.get("extent").is_undefined() ? 0 : 1e6);
			} else {
				q.apply(c);
				z += c[2];
				for(int k = 0; k < 3; k++){
					double a[3] = {0, 0, 0};
					a[k] = 1;
					q.apply(a);
					z += std::fabs(a[2]) * h[k];
				}
			}
			front = std::max(front, z);
			any = true;
		}
		return any && front < clip;
	}

	// [KIT_SIDE_SCENERY] (3) The entities a change left wholly in front of
	// the side view's clip: a line for the editor's notification and the
	// agent's answer ("": none)
	ss_ Module::side_clip_note(const sv_<std::pair<uint64_t, json::Value>> &change)
	{
		ss_ ids;
		double front = 0, clip = 0;
		size_t n = 0;
		std::map<ss_, double> clips;
		for(const auto &c : change){
			auto it = m_entities.find(c.first);
			double f, cl;
			if(it == m_entities.end() || !side_clipped(it->second, f, cl, &clips))
				continue;
			ids += (n ? ", " : "")+itos(c.first);
			if(!n++)
				front = f, clip = cl;
		}
		if(!n)
			return "";
		auto z = [](double v){
			return json::Value(std::round(v * 100) / 100).stringify();
		};
		// (a line the editor's notification shows whole at 1024 wide)
		return (n == 1 ? "Entity "+ids+" is" : "Entities "+ids+" are")+
				" wholly in front of the side view's clip (z "+z(clip)+(n == 1 ?
				"; it reaches "+z(front) : ss_())+"), never drawn: lower z is the "
				"foreground. Move "+(n == 1 ? "it" : "them")+" to z "+z(clip)+
				" or more, or raise side_clip";
	}

	// [KIT_AGENT_FEEDBACK_1117] 12: get_goal_warnings' level checks after
	// the goals' (publish asks about none): entities on a default name
	// (place's "<type> <id>"), scenes with no way in, and per type the
	// entities with no link out (in) where at least 3 of 4 of 4 or more of
	// that type have one; [KIT_SIDE_SCENERY] (3) scenery a side view clips.
	// simplified: a way in is any parameter or custom type's source naming
	// the scene, a listing or players joining there; whether that
	// teleport is ever reached is not followed
	void Module::level_warnings(json::Value &out)
	{
		auto ids = [](const sv_<uint64_t> &v){
			ss_ s;
			for(size_t i = 0; i < v.size() && i < 12; i++)
				s += (i ? ", " : "")+itos(v[i]);
			return s+(v.size() > 12 ? ", ..." : "");
		};
		sv_<uint64_t> unnamed;
		// type -> {with a link out, without}, {with one in, without}
		std::map<ss_, std::pair<sv_<uint64_t>, sv_<uint64_t>>> outs, ins;
		std::set<uint64_t> linked_to;
		std::set<ss_> named_to, mentioned;
		for(auto &x : m_entities){
			const Entity &e = x.second;
			if(!authored(e) || !e.kind.empty())
				continue;
			for(const Instance &in : e.comps){
				for(const Link &l : in.links)
					if(l.name.empty())
						linked_to.insert(l.to);
					else
						named_to.insert(l.name);
				for(json::Iterator it(in.params); it; ++it)
					if((*it).is_string() && !(*it).as_string().empty())
						mentioned.insert((*it).as_string());
			}
		}
		for(auto &x : m_entities){
			const Entity &e = x.second;
			if(!authored(e) || !e.kind.empty() || e.comps.empty())
				continue;
			if(e.name == e.comps[0].type+" "+itos(e.id))
				unnamed.push_back(e.id);
			const ss_ &t = e.comps[0].type;
			const bool in = linked_to.count(e.id) || named_to.count(e.name);
			(in ? ins[t].first : ins[t].second).push_back(e.id);
			bool o = false;
			for(const Instance &c : e.comps)
				o = o || !c.links.empty();
			(o ? outs[t].first : outs[t].second).push_back(e.id);
		}
		if(!unnamed.empty())
			out.append(itos(unnamed.size())+" entities still on a default name "
					"(type and id; rename names them): "+ids(unnamed));
		const json::Value tree = scene_tree(), listed = listed_scenes();
		std::set<ss_> ups, listed_names;
		for(unsigned i = 0; i < tree.size(); i++)
			ups.insert(jstr(tree.at(i), "up"));
		for(unsigned i = 0; i < listed.size(); i++)
			listed_names.insert(jstr(listed.at(i), "scene"));
		for(unsigned i = 0; i < tree.size(); i++){
			const ss_ s = jstr(tree.at(i), "name");
			bool in_source = false;
			for(auto &lt : m_local_types)
				in_source = in_source || jstr(lt.second, "source").find("\""+s+
						"\"") != ss_::npos;
			if(s == m_host.world_scene || ups.count(s) || listed_names.count(s) ||
					mentioned.count(s) || in_source)
				continue;
			out.append("scene "+s+": no way in (players join "+(
					m_host.world_scene.empty() ? ss_("elsewhere") :
					"in "+m_host.world_scene)+"; it is not listed by a "
					"kit/scene_info, and no parameter or custom type names it)");
		}
		auto few = [&](const char *what,
				const std::map<ss_, std::pair<sv_<uint64_t>, sv_<uint64_t>>> &m){
			for(auto &x : m){
				const size_t yes = x.second.first.size(), no = x.second.second.size();
				if(no && yes + no >= 4 && yes * 4 >= (yes + no) * 3)
					out.append(x.first+": "+itos(no)+" of "+itos(yes + no)+" have no "+
							what+" (the others do): "+ids(x.second.second));
			}
		};
		few("link out", outs);
		few("link in", ins);
		// [KIT_SIDE_SCENERY] (3) scenery a side view never draws
		std::map<ss_, double> clips;
		std::map<ss_, sv_<uint64_t>> clipped;
		for(auto &x : m_entities){
			double f, cl;
			ss_ sn;
			if(side_clipped(x.second, f, cl, &clips) && scene_of(x.second, &sn))
				clipped[sn].push_back(x.first);
		}
		for(auto &c : clipped)
			out.append("scene "+c.first+": "+itos(c.second.size())+" entities "
					"wholly in front of the side view's clip (z "+json::Value(
					std::round(clips[c.first] * 100) / 100).stringify()+": the "
					"plane less kit/controls' side_clip), never drawn; lower z is "
					"the foreground: "+ids(c.second));
		for(const ss_ &w : placeholder_warnings())
			out.append(w);
	}

	// [KIT_TEXT_PLACEHOLDER] The authored texts' {<word>:...} of a word Kit
	// has no meaning for: drawn as written, the word Kit's to give one later;
	// [KIT_LINK_DROPPED] a value linked into a text with no {value}.
	// At Play, in get_goal_warnings and (only: those) after an edit.
	// simplified: every string parameter read as a text, drawn or not
	sv_<ss_> Module::placeholder_warnings(const std::set<uint64_t> *only)
	{
		ss_ known;
		for(const char *k : TEXT_PLACEHOLDERS)
			known += ss_(known.empty() ? "" : ", ")+"{"+k+":...}";
		sv_<ss_> out;
		for(auto &x : m_entities){
			if(!authored(x.second) || (only && !only->count(x.first)))
				continue;
			for(const Instance &in : x.second.comps)
				for(json::Iterator it(in.params); it; ++it)
					if((*it).is_string())
						for(const ss_ &w : unknown_placeholders(
								(*it).as_string()))
							out.push_back("entity "+itos(x.first)+"'s "+in.type+
									" "+it.key()+": {"+w+":...} is no text "
									"placeholder of Kit's, shown as written ("
									"{<word>:...} is reserved; Kit has "+known+")");
		}
		// [KIT_LINK_DROPPED] a link into the value of a type that shows it
		// only in its text (an input value and a string param text: kit/
		// ui_text, kit/sign), its text with no {value...}: every value
		// dropped. Warned for an entity in `only` at either end of the link.
		// simplified: links by id; a to_name link is not followed
		std::map<uint64_t, std::set<uint64_t>> into;
		for(auto &x : m_entities)
			if(authored(x.second))
				for(const Instance &in : x.second.comps)
					for(const Link &l : in.links)
						if(l.input == "value" && l.name.empty())
							into[l.to].insert(x.first);
		for(auto &v : into){
			auto e = m_entities.find(v.first);
			bool asked = !only || only->count(v.first);
			for(uint64_t f : v.second)
				asked = asked || only->count(f);
			if(e == m_entities.end() || !authored(e->second) || !asked)
				continue;
			for(const Instance &in : e->second.comps){
				auto t = m_types.find(in.type);
				if(t == m_types.end() || !t->second.inputs.count("value") ||
						jstr(t->second.decl.get("params").get("text"), "type") !=
						"string" || jstr(in.params, "text").find("{value") !=
						ss_::npos)
					continue;
				ss_ from;
				for(uint64_t f : v.second)
					from += (from.empty() ? "" : ", ")+itos(f);
				out.push_back("entity "+itos(v.first)+" takes value, but its "
						"text has no {value} ("+in.type+", linked from "+from+
						"): every value is dropped; put {value} in its text");
				break;
			}
		}
		return out;
	}

	// The guide: how a composition is built and run, then the palette's
	// types by group; full (get_guide) with each one's what, inputs, outputs
	// and params' names, else (initialize's instructions, which Claude Code
	// cuts at 4096 characters) their names only, cut to fit
	// ---- [KIT_AGENT_NEXT_1] 2: the agent's sandbox. draft: its peer into a
	// draft of its own (make_draft(), the editor's Draft), where its edits,
	// start and stop (draft_again()), get_view (the server's camera follows
	// its session) and playtest go. The draft ends on leave_draft and as the
	// agent leaves (agent_idle_us() without a call, its token revoked:
	// drop_agent()), never for want of a connection: its peer is the
	// server's own and in the session as long as it is (the sweep's "nobody
	// in it" never holds). Its builder's Draft takes them into it
	// (make_draft()); their Leave draft takes them back alone.

	// The agent's peer into session `to` (0: the default) at once: no client
	// places it (the app's change_scene knows its own peers only), so its
	// Peer is made there as agent_peer() made it, in the scene of the same
	// name (else the World's), its tools on. At the top
	void Module::agent_move(size_t peer, uint64_t to)
	{
		const uint64_t from = session_of_peer(peer);
		if(from == to || (to && !m_sessions.count(to)))
			return;
		ss_ name, account, scene;
		{
			SessionScope sc(*this, from);
			auto pi = m_peers.find(peer);
			if(pi == m_peers.end())
				return;
			name = pi->second.name;
			account = pi->second.account;
			scene = pi->second.scene;
			leave_round(peer, false);
		}
		if(to)
			m_peer_session[peer] = to;
		else
			m_peer_session.erase(peer);
		SessionScope sc(*this, to);
		if(!m_host.scenes.count(scene))
			scene = !m_host.world_scene.empty() || m_host.scenes.empty() ?
					m_host.world_scene : m_host.scenes.begin()->first;
		Peer &p = m_peers[peer];
		p.name = name;
		p.account = account;
		p.scene = scene;
		if(can_edit_u(peer))
			tools(p, peer, true);
		send_builders();
		log_i(MODULE, "%s from session %s to session %s (scene %s)", cs(name),
				cs(itos(from)), cs(itos(to)), cs(scene));
	}

	// draft and leave_draft, at the top
	ss_ Module::agent_draft(bool make, size_t peer, bool &failed)
	{
		failed = true;
		const uint64_t sid = session_of_peer(peer);
		if(make){
			if(sid)
				return "Refused: you are "+session_where(sid)+" already "
						"(leave_draft first)";
			json::Value e = json::object();
			e.set("op", "draft");
			ss_ refused, warnings;
			if(!agent_edit(peer, e, refused, warnings))
				return "Refused: "+refused;
			const uint64_t id = session_of_peer(peer);
			if(!id)
				return "Refused: no draft was made";
			failed = false;
			return "In your draft (session "+itos(id)+"): a copy of the game's "
					"start, running, yours alone; the main round goes on as it "
					"is. diff says what you changed, publish puts it into the "
					"start, leave_draft drops it"+warnings;
		}
		if(!m_sessions.count(sid))
			return "Refused: not in a draft";
		const Agent *ag = agent_of(peer);
		const ss_ by = m_sessions[sid]->by;
		if(ag && by == ag->account+"'s agent")
			end_session(sid, by);
		else
			agent_move(peer, 0);
		failed = false;
		return "Back in the main round: your draft ended, what publish did not "
				"take gone with it";
	}

	// publish: the editor's Publish, refused with goal warnings unless
	// anyway (its dialog's "Publish anyway"). In the draft
	ss_ Module::agent_publish(size_t peer, const json::Value &a, bool &failed)
	{
		failed = true;
		GameSession *gs = active_session();
		if(!gs || !gs->draft || gs->bench)
			return "Refused: not in a draft (draft makes one)";
		const json::Value gw = agent_goals();
		if(gw.size() && !a.get("anyway").is_true())
			return "Refused: "+itos(gw.size())+" goal warnings, which the "
					"editor's Publish asks about (anyway: true publishes with "
					"them): "+gw.stringify();
		size_t cells = 0;
		for(auto &s : m_marks)
			cells += s.second.size();
		const size_t ents = gs->touched.size();
		json::Value e = json::object();
		e.set("op", "publish");
		ss_ refused, warnings;
		if(!agent_edit(peer, e, refused, warnings))
			return "Refused: "+refused+warnings;
		failed = false;
		return "Published into the game's start: "+itos(ents)+" entities, "+
				itos(cells)+" voxel cells (one edit; undo in the main round "
				"takes the entities back); your draft goes on"+(gw.size() ?
				", with "+itos(gw.size())+" goal warnings" : ss_())+warnings;
	}

	// A draft's round from its start again (its start and stop; a playtest's
	// before and after), entered: what play made gone and what it removed
	// back (end_round_entities()), each component at its start and its
	// on_start run, as the draft began; its edits kept.
	// simplified: the cells play wrote stay (a draft's play and edits write
	// one World); leave_draft and draft again is the clean start
	void Module::draft_again()
	{
		m_queue.clear();
		end_round_entities();
		m_discarded.clear();
		m_drives.clear();
		m_play_params.clear();
		m_player_params.clear(); // [KIT_PLAYER_PARAMS]
		m_bot_seats.clear();
		for(auto &pe : m_entities)
			for(size_t i = 0; i < pe.second.comps.size(); i++){
				to_start(pe.second, i);
				Run r;
				r.entity = pe.first;
				r.comp = i;
				r.handler = "on_start";
				queue_run(r);
			}
		if(GameSession *gs = active_session())
			gs->bots = 0;
		m_runtime_dirty = true;
		settle_bodies();
		own_voxels();
		pick_provider();
		log_i(MODULE, "Draft %s: its round from its start again",
				cs(itos(m_active)));
	}

	// ---- Checkpoints: named snapshots of the game's start (the main
	// round's, what Stop shows), the row "checkpoint:<name>" in the game's
	// own store (from a draft too): {"by", "time" (Unix seconds), "authored"
	// (the save's row of that name, load_composition()'s form), "start" (the
	// row "start": each instance's start state), "edits" (an export's
	// edits.bin, kit_world_edits zlib'd, in base64; "": none)}, at most
	// checkpoint_caps() of them. A restore (checkpoint_restore()) writes the
	// start, in the main round and Stopped only; from a draft it is refused:
	// the draft is a copy and stays as it is (one rule: a checkpoint holds
	// the start, a restore writes it).
	void Module::checkpoint_caps(size_t &count, size_t &bytes)
	{
		count = 16;
		bytes = 32 << 20;
		const char *e = getenv("BUILDAT_CHECKPOINT_CAPS");
		long c = 0, b = 0;
		if(e && sscanf(e, "%ld %ld", &c, &b) == 2 && c > 0 && b > 0){
			count = (size_t)c;
			bytes = (size_t)b;
		}
	}

	// Name -> its row's bytes
	std::map<ss_, size_t> Module::checkpoints()
	{
		std::map<ss_, size_t> r;
		for(const ss_ &k : m_kit_store->list("checkpoint:")){
			ss_ v;
			if(m_kit_store->get(k, v))
				r[k.substr(11)] = v.size();
		}
		return r;
	}

	// The start as a checkpoint's row. At the top
	ss_ Module::checkpoint_row(const ss_ &by, size_t &ents, size_t &cells)
	{
		json::Value r = json::object();
		r.set("by", by);
		r.set("time", (int64_t)time(nullptr));
		const json::Value au = authored_json();
		ents = au.get("entities").size();
		r.set("authored", au);
		r.set("start", m_start);
		json::Value scenes = json::object();
		size_t samples = 0;
		cells = 0;
		for(auto &wp : m_worlds){
			json::Value o;
			if(world_edits(wp.second, o, cells, samples))
				scenes.set(wp.second.name, o);
		}
		sv_<std::pair<ss_, ss_>> files;
		edits_file(files, scenes);
		r.set("edits", files.empty() ? ss_() : base64(files[0].second));
		return r.stringify();
	}

	// The start kept as checkpoint name (one so named replaced), within the
	// caps. At the top
	bool Module::checkpoint_put(const ss_ &name, const ss_ &by, ss_ &why, size_t &bytes,
			size_t &ents, size_t &cells)
	{
		size_t max_n = 0, max_b = 0;
		checkpoint_caps(max_n, max_b);
		const ss_ row = checkpoint_row(by, ents, cells);
		const std::map<ss_, size_t> have = checkpoints();
		size_t total = 0;
		for(auto &c : have)
			if(c.first != name)
				total += c.second;
		if(!have.count(name) && have.size() >= max_n){
			why = itos(max_n)+" checkpoints a game at most: delete one first "
					"(checkpoint with delete: true)";
			return false;
		}
		if(total + row.size() > max_b){
			why = "it would be "+itos(row.size())+" bytes, the others "+
					itos(total)+", and a game's checkpoints "+itos(max_b)+
					" bytes at most: delete one first";
			return false;
		}
		m_kit_store->set("checkpoint:"+name, row);
		bytes = row.size();
		log_i(MODULE, "%s keeps checkpoint \"%s\": %zu entities, %zu cells, "
				"%zu bytes", cs(by), cs(name), ents, cells, bytes);
		return true;
	}

	// A checkpoint's edits.bin (undefined: none); false: not readable
	bool Module::checkpoint_edits(const json::Value &c, json::Value &edits,
			ss_ &why)
	{
		const ss_ b64 = jstr(c, "edits");
		if(b64.empty())
			return true;
		ss_ z;
		if(!unbase64(b64, z)){
			why = "its voxels are not base64";
			return false;
		}
		try {
			std::istringstream is(z, std::ios::binary);
			std::ostringstream os(std::ios::binary);
			interface::decompress_zlib(is, os, 64 << 20);
			edits = json::load_string(os.str().c_str());
		} catch(std::exception &e){
			why = "its voxels: "+ss_(e.what());
			return false;
		}
		if(jstr(edits, "format") != "kit_world_edits"){
			why = "its voxels are not kit_world_edits";
			return false;
		}
		why = edits_refusal(edits);
		return why.empty();
	}

	ss_ Module::checkpoint_list()
	{
		size_t max_n = 0, max_b = 0, total = 0;
		checkpoint_caps(max_n, max_b);
		json::Value o = json::object(), l = json::array();
		for(auto &c : checkpoints()){
			ss_ row;
			m_kit_store->get("checkpoint:"+c.first, row);
			const json::Value r = json::load_string(row.c_str());
			json::Value e = json::object();
			e.set("name", c.first);
			e.set("by", jstr(r, "by"));
			char t[32] = "";
			const struct tm tmv = interface::os::utc_tm(json::jint(r, "time", 0));
			strftime(t, sizeof t, "%Y-%m-%dT%H:%M:%SZ", &tmv);
			e.set("time", ss_(t));
			e.set("bytes", (int64_t)c.second);
			e.set("entities", (int64_t)r.get("authored").get("entities").size());
			json::Value edits;
			ss_ why;
			int64_t cells = 0;
			if(checkpoint_edits(r, edits, why))
				for(json::Iterator it(edits.get("scenes"));
						edits.get("scenes").is_object() && it; ++it)
					cells += (*it).get("cells").size() / 5;
			e.set("cells", cells);
			l.append(e);
			total += c.second;
		}
		o.set("checkpoints", l);
		o.set("bytes", (int64_t)total);
		o.set("max_checkpoints", (int64_t)max_n);
		o.set("max_bytes", (int64_t)max_b);
		return o.stringify();
	}

	// checkpoint (make, delete) and restore_checkpoint, in the agent's
	// session; the start's, so at the top
	ss_ Module::agent_checkpoint(bool restore, Peer &p, const json::Value &a,
			bool &failed)
	{
		failed = true;
		const ss_ name = jstr(a, "name");
		bool ok = !name.empty() && name.size() <= (restore ? 128 : 64);
		for(unsigned char c : name)
			ok = ok && c >= 32 && c != 127;
		if(!ok)
			return "Refused: name: 1 to 64 bytes, no control characters";
		if(restore && m_active)
			return "Refused: in your draft: a restore writes the main round's "
					"start, and the draft is a copy that stays as it is "
					"(leave_draft, or publish, first)";
		const ss_ who = p.name;
		SessionScope sc(*this, 0);
		if(restore)
			return checkpoint_restore(who, name, failed);
		if(a.get("delete").is_true()){
			ss_ v;
			if(!m_kit_store->get("checkpoint:"+name, v))
				return "Refused: no checkpoint \""+name+"\" (list_checkpoints)";
			m_kit_store->remove("checkpoint:"+name);
			log_i(MODULE, "%s deletes checkpoint \"%s\"", cs(who), cs(name));
			failed = false;
			return "Checkpoint \""+name+"\" deleted";
		}
		ss_ why;
		size_t bytes = 0, ents = 0, cells = 0;
		if(!checkpoint_put(name, who, why, bytes, ents, cells))
			return "Refused: "+why;
		failed = false;
		return "Checkpoint \""+name+"\": the game's start, "+itos(ents)+
				" entities, "+itos(cells)+" edited voxel cells, "+itos(bytes)+
				" bytes";
	}

	// The checkpoint as the game's start, the start before kept as "before
	// restore <name>". At the top, Stopped
	ss_ Module::checkpoint_restore(const ss_ &who, const ss_ &name, bool &failed)
	{
		failed = true;
		ss_ row, why;
		if(!m_kit_store->get("checkpoint:"+name, row))
			return "Refused: no checkpoint \""+name+"\" (list_checkpoints)";
		if(m_host.persistent)
			return "Refused: the world is persistent: it has no start";
		if(m_session.running)
			return "Refused: the main round is Running: a restore writes its "
					"start, which Stop shows (stop first, asking the builder)";
		if(!m_session.restore.empty())
			return "Refused: "+itos(m_session.restore.size())+" sections the "
					"last Stop puts back wait for their load";
		const json::Value c = json::load_string(row.c_str());
		const json::Value &au = c.get("authored");
		json::Value edits;
		if(!au.get("entities").is_array())
			return "Refused: checkpoint \""+name+"\" has no composition";
		if(!checkpoint_edits(c, edits, why))
			return "Refused: checkpoint \""+name+"\": "+why;
		const ss_ before = cut_utf8("before restore "+name, 128);
		size_t bytes = 0, ents = 0, cells = 0;
		if(!checkpoint_put(before, who, why, bytes, ents, cells))
			return "Refused: the start as it is is kept first as \""+before+
					"\", and "+why;
		// The composition: one edit, one undo
		std::map<uint64_t, json::Value> want;
		const json::Value &es = au.get("entities");
		for(unsigned i = 0; i < es.size(); i++)
			want[(uint64_t)json::jint(es.at(i), "id", 0)] = es.at(i);
		std::map<uint64_t, ss_> have;
		const json::Value now = authored_json();
		const json::Value &ns = now.get("entities");
		for(unsigned i = 0; i < ns.size(); i++)
			have[(uint64_t)json::jint(ns.at(i), "id", 0)] = ns.at(i).stringify();
		sv_<std::pair<uint64_t, json::Value>> change;
		for(auto &w : want)
			if(w.first >= 2 && (!have.count(w.first) ||
					have[w.first] != w.second.stringify()))
				change.push_back(std::make_pair(w.first, w.second.deepcopy()));
		for(auto &h : have)
			if(!want.count(h.first))
				change.push_back(std::make_pair(h.first, json::null()));
		m_next_id = std::max(m_next_id, (uint64_t)json::jint(au, "next_id", 0));
		if(!change.empty()){
			commit(change, &m_undo[who]);
			world_check(who);
		}
		// Each instance's start state
		if(c.get("start").is_object()){
			m_start = c.get("start").deepcopy();
			m_store->set("start", m_start.stringify());
			for(auto &pe : m_entities)
				for(size_t i = 0; i < pe.second.comps.size(); i++)
					to_start(pe.second, i);
			m_runtime_dirty = true;
			save_runtime();
		}
		// The voxels: each section edited now or then generated again, the
		// checkpoint's cells over it
		size_t secs = 0, put = 0, left = 0;
		for(auto &wp : m_worlds){
			World &wd = wp.second;
			if(!wd.world_scene || wd.name.find('~') != ss_::npos)
				continue;
			CellsBy by;
			voxelworld::access(m_server, wd.world_scene,
					[&](voxelworld::Instance *w){
				w->save();
				for(const auto &s : w->section_stats())
					if(s.altered)
						by[std::make_tuple((int)s.p.getX(), (int)s.p.getY(),
								(int)s.p.getZ())];
			});
			const json::Value &sj = edits.get("scenes").get(wd.name);
			if(sj.is_object())
				edit_cells(&wd, sj, by, put, left);
			sv_<CellJob> jobs;
			for(auto &s : by)
				jobs.push_back({wd.name, s.first, s.second});
			put_sections(&wd, jobs);
			secs += jobs.size();
		}
		// [KIT_AGENT_FEEDBACK_1117] (4z26) a heightmap World's edited
		// samples and a builder's decorations the checkpoint's too where
		// they differ: their rows as a template's import writes them, the
		// map generated anew under them (regenerate_heightmap()'s way; the
		// checkpoint "before restore ..." has those of now)
		size_t maps = 0, samples = 0, decors = 0;
		ss_ map_why;
		for(auto &wp : m_worlds){
			World &wd = wp.second;
			if(!wd.world_scene || wd.name.find('~') != ss_::npos ||
					!wd.wp.heightmap())
				continue;
			WorldScope ws(m_w, &wd);
			hm_flush();
			json::Value hm = json::array(), decor = json::array(),
					sj = edits.get("scenes").get(wd.name);
			hm_decor_edits(hm, decor);
			auto text = [](const json::Value &v){
				return v.is_array() ? v.stringify() : ss_("[]");
			};
			if(text(hm) == text(sj.get("hm")) && text(decor) == text(sj.get("decor")))
				continue;
			clear_rows(m_store, world_row("hm_edit")+"/");
			m_store->remove(world_row("decor"));
			json::Value one = json::object(), sc = json::object();
			one.set("materials", (int64_t)heightmap::MAX_MATERIALS);
			if(sj.is_object())
				sc.set(wd.name, sj);
			one.set("scenes", sc);
			import_hm(one, samples, decors);
			decor_clear();
			m_w->decor_off.clear();
			m_w->hm_edits_loaded = false;
			m_w->hm_edits.clear();
			m_w->hm_edits_dirty.clear();
			m_w->hm_force = true;
			ss_ w;
			if(!apply_world(world_params(), who, false, w))
				map_why += "; the scene "+wd.name+"'s heightmap: "+w;
			m_w->hm_force = false;
			maps++;
		}
		log_i(MODULE, "%s restores checkpoint \"%s\": %zu entities changed, "
				"%zu cells in %zu sections (%zu left out), %zu heightmaps (%zu "
				"samples, %zu decorations); the start before kept as \"%s\"%s",
				cs(who), cs(name), change.size(), put, secs, left, maps, samples,
				decors, cs(before), cs(map_why));
		history(who, "restored checkpoint \""+name+"\"");
		for(auto &pp : m_peers)
			if(pp.second.editing)
				send_state(pp.first);
		failed = false;
		return "Checkpoint \""+name+"\" is the game's start again: "+
				itos(change.size())+" entities changed (one edit: undo takes it "
				"back, not the voxels), "+itos(put)+" edited voxel cells in "+
				itos(secs)+" sections generated again"+(left ? " ("+itos(left)+
				" cells of voxels this server lacks left out)" : ss_())+(maps ?
				", "+itos(maps)+" heightmaps generated again under its "+
				itos(samples)+" edited samples and "+itos(decors)+" placed "
				"decorations" : ss_())+map_why+"; the start before is the "
				"checkpoint \""+before+"\"";
	}

	void Module::diff_entities(const json::Value &was, const json::Value &now,
			DiffOut &d)
	{
		auto by_id = [](const json::Value &c){
			std::map<uint64_t, json::Value> m;
			const json::Value &es = c.get("entities");
			for(unsigned i = 0; i < es.size(); i++)
				m[(uint64_t)json::jint(es.at(i), "id", 0)] = es.at(i);
			return m;
		};
		auto types = [](const json::Value &e){
			json::Value t = json::array();
			const json::Value &cs = e.get("components");
			for(unsigned i = 0; i < cs.size(); i++)
				t.append(jstr(cs.at(i), "type"));
			return t;
		};
		auto cut = [](const json::Value &v){
			const ss_ s = jtext(v);
			return v.is_undefined() ? json::null() : s.size() <= 200 ? v :
					json::Value(cut_utf8(s, 200)+"...");
		};
		auto head = [](uint64_t id, const json::Value &e){
			json::Value h = json::object();
			h.set("id", (int64_t)id);
			h.set("name", jstr(e, "name"));
			return h;
		};
		auto links = [](const json::Value &cj){
			std::set<ss_> s;
			const json::Value &ls = cj.get("links");
			for(unsigned i = 0; i < ls.size(); i++){
				const json::Value &l = ls.at(i);
				s.insert(jstr(l, "output")+" -> "+(l.get("to").is_number() ?
						itos(json::jint(l, "to", 0)) : jstr(l, "to_name"))+"."+
						jstr(l, "input"));
			}
			return s;
		};
		const std::map<uint64_t, json::Value> w = by_id(was), n = by_id(now);
		for(auto &x : n)
			if(!w.count(x.first)){
				json::Value h = head(x.first, x.second);
				h.set("types", types(x.second));
				if(x.second.get("pos").is_array())
					h.set("pos", x.second.get("pos"));
				d.add("added", h);
			}
		for(auto &x : w)
			if(!n.count(x.first)){
				json::Value h = head(x.first, x.second);
				h.set("types", types(x.second));
				d.add("removed", h);
			}
		static const char *PLACE[] = {"pos", "yaw", "pitch", "roll", "parent"};
		for(auto &x : n){
			auto wi = w.find(x.first);
			if(wi == w.end())
				continue;
			const json::Value &a = wi->second, &b = x.second;
			if(a.stringify() == b.stringify())
				continue;
			if(jstr(a, "name") != jstr(b, "name")){
				json::Value h = head(x.first, b);
				h.set("was", jstr(a, "name"));
				d.add("renamed", h);
			}
			json::Value pw = json::object(), pn = json::object();
			for(const char *k : PLACE)
				if(jtext(a.get(k)) != jtext(b.get(k))){
					pw.set(k, a.get(k).is_undefined() ? json::Value(k[0] == 'p' &&
							k[1] == 'o' ? json::null() : json::Value(0)) : a.get(k));
					pn.set(k, b.get(k).is_undefined() ? json::Value(k[0] == 'p' &&
							k[1] == 'o' ? json::null() : json::Value(0)) : b.get(k));
				}
			if(pw.size()){
				json::Value h = head(x.first, b);
				h.set("was", pw);
				h.set("now", pn);
				d.add("moved", h);
			}
			// Its components by type (one of a type an entity)
			std::map<ss_, json::Value> ca, cb;
			for(unsigned i = 0; i < a.get("components").size(); i++)
				ca[jstr(a.get("components").at(i), "type")] =
						a.get("components").at(i);
			for(unsigned i = 0; i < b.get("components").size(); i++)
				cb[jstr(b.get("components").at(i), "type")] =
						b.get("components").at(i);
			for(auto &c : cb)
				if(!ca.count(c.first)){
					json::Value h = head(x.first, b);
					h.set("added", c.first);
					d.add("components", h);
				}
			for(auto &c : ca)
				if(!cb.count(c.first)){
					json::Value h = head(x.first, b);
					h.set("removed", c.first);
					d.add("components", h);
				}
			for(auto &c : cb){
				auto ci = ca.find(c.first);
				if(ci == ca.end())
					continue;
				const json::Value &pa = ci->second.get("params"),
						&pb = c.second.get("params");
				std::set<ss_> keys;
				for(json::Iterator it(pa); pa.is_object() && it; ++it)
					keys.insert(it.key());
				for(json::Iterator it(pb); pb.is_object() && it; ++it)
					keys.insert(it.key());
				for(const ss_ &k : keys)
					if(jtext(pa.get(k)) != jtext(pb.get(k))){
						json::Value h = head(x.first, b);
						h.set("type", c.first);
						h.set("param", k);
						h.set("was", cut(pa.get(k)));
						h.set("now", cut(pb.get(k)));
						d.add("params", h);
					}
				const std::set<ss_> la = links(ci->second), lb = links(c.second);
				if(la != lb){
					json::Value h = head(x.first, b), ad = json::array(),
							rm = json::array();
					for(const ss_ &l : lb)
						if(!la.count(l))
							ad.append(l);
					for(const ss_ &l : la)
						if(!lb.count(l))
							rm.append(l);
					h.set("type", c.first);
					h.set("added", ad);
					h.set("removed", rm);
					d.add("links", h);
				}
			}
			if(jstr(a, "comments") != jstr(b, "comments")){
				json::Value h = head(x.first, b);
				h.set("was", cut_utf8(jstr(a, "comments"), 120));
				h.set("now", cut_utf8(jstr(b, "comments"), 120));
				d.add("comments", h);
			}
		}
	}

	// A scene's edits.bin cells, "<voxel> <rest>" by place
	void Module::edit_map(const json::Value &sj,
			std::map<std::array<int, 3>, ss_> &m)
	{
		const json::Value &names = sj.get("names"), &cs = sj.get("cells");
		for(unsigned i = 0; i + 5 <= cs.size(); i += 5){
			bool ok = true;
			for(unsigned k = 0; k < 5; k++)
				ok = ok && cs.at(i + k).is_number();
			if(!ok)
				continue;
			const std::array<int, 3> p = {{(int)cs.at(i).as_number(),
					(int)cs.at(i + 1).as_number(), (int)cs.at(i + 2).as_number()}};
			m[p] = jstr_at(names, (unsigned)cs.at(i + 3).as_number())+" "+
					itos((int64_t)cs.at(i + 4).as_number());
		}
	}

	// The cells changed counted per 16-cell box, the most first
	void Module::diff_cells(const DiffCells &cells, DiffOut &d)
	{
		struct Area
		{
			size_t n = 0;
			std::array<int, 3> lo, hi;
		};
		std::map<std::pair<ss_, std::array<int, 3>>, Area> areas;
		for(auto &c : cells){
			std::array<int, 3> b;
			for(int k = 0; k < 3; k++)
				b[k] = floor_div(c.second[k], 16) * 16;
			Area &a = areas[std::make_pair(c.first, b)];
			for(int k = 0; k < 3; k++){
				a.lo[k] = a.n ? std::min(a.lo[k], c.second[k]) : c.second[k];
				a.hi[k] = a.n ? std::max(a.hi[k], c.second[k]) : c.second[k];
			}
			a.n++;
		}
		sv_<std::pair<size_t, json::Value>> list;
		auto arr = [](const std::array<int, 3> &v){
			json::Value j = json::array();
			for(int x : v)
				j.append((int64_t)x);
			return j;
		};
		for(auto &a : areas){
			json::Value j = json::object();
			j.set("scene", a.first.first);
			j.set("box", arr(a.first.second));
			j.set("cells", (int64_t)a.second.n);
			j.set("min", arr(a.second.lo));
			j.set("max", arr(a.second.hi));
			list.push_back(std::make_pair(a.second.n, j));
		}
		std::stable_sort(list.begin(), list.end(), [](
				const std::pair<size_t, json::Value> &x,
				const std::pair<size_t, json::Value> &y){
			return x.first > y.first;
		});
		json::Value v = json::object(), al = json::array();
		v.set("cells", (int64_t)cells.size());
		for(size_t i = 0; i < list.size() && i < DIFF_LIST; i++)
			al.append(list[i].second);
		v.set("areas", al);
		if(list.size() > DIFF_LIST)
			v.set("areas_more", (int64_t)(list.size() - DIFF_LIST));
		d.o.set("voxels", v);
		d.n["voxel cells"] = cells.size();
		d.n["voxel areas"] = list.size();
	}

	ss_ Module::agent_diff(const json::Value &a, bool &failed)
	{
		failed = true;
		DiffOut d;
		DiffCells cells;
		const ss_ cp = jstr(a, "checkpoint");
		ss_ against;
		if(!cp.empty()){
			ss_ row, why;
			if(!m_kit_store->get("checkpoint:"+cp, row))
				return "Refused: no checkpoint \""+cp+"\" (list_checkpoints)";
			const json::Value c = json::load_string(row.c_str());
			json::Value edits;
			if(!checkpoint_edits(c, edits, why))
				return "Refused: checkpoint \""+cp+"\": "+why;
			SessionScope sc(*this, 0);
			diff_entities(c.get("authored"), authored_json(), d);
			// Each World's edited cells then and now
			std::set<ss_> scenes;
			for(json::Iterator it(edits.get("scenes"));
					edits.get("scenes").is_object() && it; ++it)
				scenes.insert(it.key());
			std::map<ss_, json::Value> nowe;
			for(auto &wp : m_worlds){
				json::Value o;
				size_t cn = 0, sn = 0;
				if(world_edits(wp.second, o, cn, sn))
					nowe[wp.second.name] = o;
				scenes.insert(wp.second.name);
			}
			for(const ss_ &s : scenes){
				std::map<std::array<int, 3>, ss_> x, y;
				edit_map(edits.get("scenes").get(s), x);
				if(nowe.count(s))
					edit_map(nowe[s], y);
				for(auto &c : x)
					if(!y.count(c.first) || y[c.first] != c.second)
						cells.push_back(std::make_pair(s, c.first));
				for(auto &c : y)
					if(!x.count(c.first))
						cells.push_back(std::make_pair(s, c.first));
			}
			against = "checkpoint \""+cp+"\" (was) against the game's start "
					"now (now)";
		} else {
			GameSession *gs = active_session();
			if(!gs || !gs->draft || gs->bench)
				return "Refused: not in a draft: draft makes one; checkpoint: "
						"a checkpoint against the start";
			json::Value start;
			{
				SessionScope sc(*this, 0);
				start = authored_json();
			}
			diff_entities(start, authored_json(), d);
			// The cells its edits and play wrote that differ from the start's
			voxelworld::access(m_server, [&](voxelworld::Interface *ivw){
				for(auto &sec : m_marks){
					const ss_ scene = sec.first.substr(0, sec.first.find(':'));
					auto si = m_host.scenes.find(scene);
					auto di = m_default_ctx.scenes.find(scene);
					voxelworld::Instance *w = si == m_host.scenes.end() ? nullptr :
							ivw->get_instance(si->second);
					voxelworld::Instance *dw = di == m_default_ctx.scenes.end() ?
							nullptr : ivw->get_instance(di->second);
					for(auto &c : sec.second){
						const pv::Vector3DInt32 p(std::get<0>(c.first),
								std::get<1>(c.first), std::get<2>(c.first));
						if(w && dw && w->get_voxel(p).data == dw->get_voxel(p).data)
							continue;
						cells.push_back(std::make_pair(scene, std::array<int, 3>{{
								p.getX(), p.getY(), p.getZ()}}));
					}
				}
			});
			against = "the game's start (was) against your draft (now)";
		}
		diff_cells(cells, d);
		ss_ sum;
		for(const char *k : {"added", "removed", "moved", "renamed", "params",
				"components", "links", "comments", "voxel cells", "voxel areas"})
			if(d.n[k])
				sum += (sum.empty() ? "" : ", ")+itos(d.n[k])+" "+k;
		d.o.set("against", against);
		d.o.set("summary", sum.empty() ? ss_("no changes") : sum);
		failed = false;
		return d.o.stringify();
	}

	json::Value Module::vec1(const double p[3])
	{
		json::Value j = json::array();
		for(int k = 0; k < 3; k++)
			j.append(round1(p[k]));
		return j;
	}

	// In the agent's session
	ss_ Module::playtest_start(Peer &p, const json::Value &a, bool &failed)
	{
		failed = true;
		const int64_t now = interface::os::game_us();
		if(m_test.on)
			return "Refused: a playtest runs ("+itos((m_test.until - now) /
					1000000)+" s left, by "+m_test.by+"): playtest_report";
		GameSession *gs = active_session();
		const bool main = a.get("main").is_true();
		if(gs && (!gs->draft || gs->bench))
			return "Refused: not in a draft of yours";
		if(gs && main)
			return "Refused: main is the main round's, and you are in your "
					"draft (leave_draft first)";
		if(!gs && !main)
			return "Refused: not in a draft: draft first (a playtest runs in a "
					"copy of yours), or main: true for the main round, Stopped";
		if(!gs && m_host.persistent)
			return "Refused: the world is persistent: no rounds";
		if(!gs && m_session.running)
			return "Refused: the main round is Running: a playtest of it starts "
					"it from its start and stops it after, so Stopped only (stop "
					"first, asking the builder; or draft)";
		int n = 2, secs = 30;
		auto num = [&](const char *k, int lo, int hi, int &v){
			const json::Value &x = a.get(k);
			if(x.is_undefined())
				return true;
			if(!x.is_number() || x.as_number() != std::floor(x.as_number()) ||
					x.as_number() < lo || x.as_number() > hi)
				return false;
			v = (int)x.as_number();
			return true;
		};
		if(!num("bots", 1, 8, n))
			return "Refused: bots: 1 to 8";
		if(!num("seconds", 5, 120, secs))
			return "Refused: seconds: 5 to 120";
		if(!prefab("kit/bot"))
			return "Refused: no kit/bot prefab on this server";
		if(!scene_entity(p.scene))
			return "Refused: your scene "+p.scene+" is no scene of the game's";
		m_test = Playtest();
		m_test.on = true;
		m_test.main = main;
		m_test.session = m_active;
		m_test.by = p.name;
		m_test.scene = p.scene;
		m_test.seconds = secs;
		m_test.warnings = agent_goals();
		if(gs)
			draft_again();
		else
			play(p.name);
		m_test.started = m_test.next = interface::os::game_us();
		m_test.until = m_test.started + secs * 1000000LL;
		for(int k = 0; k < n; k++){
			const uint64_t id = test_bot(p.scene);
			if(id)
				m_test.bots[id].name = bot_name(m_entities[id]);
		}
		log_i(MODULE, "%s's playtest: %zu bots %s, scene %s, for %d s",
				cs(p.name), m_test.bots.size(), cs(session_where(m_active)),
				cs(p.scene), secs);
		failed = false;
		return "Playtest: "+itos(m_test.bots.size())+" bots "+(main ? "in the "
				"main round (started for it)" : "in your draft (from its start "
				"again)")+" for "+itos(secs)+" s, real time: playtest_report "
				"then (and meanwhile); get_view shows them";
	}

	// A bot of the kit/bot prefab's, made in play (gone at Stop and as its
	// draft starts again), at the spawn, joining the scene. Entered
	uint64_t Module::test_bot(const ss_ &scene)
	{
		const json::Value *pf = prefab("kit/bot");
		const uint64_t sid = scene_entity(scene);
		if(!pf || !sid)
			return 0;
		const json::Value &cs = pf->get("entities").at(0u).get("components");
		Entity n;
		n.id = m_next_id++;
		n.parent = sid;
		n.name = "bot";
		n.has_pos = true;
		scene_spawn(scene, n.pos[0], n.pos[1], n.pos[2]);
		n.made = 'g';
		for(unsigned i = 0; i < cs.size(); i++){
			Instance in;
			in.type = jstr(cs.at(i), "type");
			if(!m_types.count(in.type))
				continue;
			fresh(in);
			const json::Value &ps = cs.at(i).get("params");
			for(json::Iterator it(ps); ps.is_object() && it; ++it)
				in.params.set(it.key(), *it);
			state_defaults(in);
			n.comps.push_back(in);
		}
		if(!is_bot(n))
			return 0;
		bot_player_types(n);
		m_entities[n.id] = n;
		if(GameSession *gs = active_session())
			gs->bots++;
		bot_joins(n.id, scene);
		return n.id;
	}

	// At the top
	void Module::playtest_tick()
	{
		if(!m_test.on)
			return;
		if(m_test.session && !m_sessions.count(m_test.session))
			return playtest_end("its draft ended");
		SessionScope sc(*this, m_test.session);
		if(m_test.main && !m_session.running)
			return playtest_end("the main round was stopped");
		const int64_t now = interface::os::game_us();
		if(now >= m_test.next){
			m_test.next = now + 500000;
			playtest_sample(now);
		}
		if(now >= m_test.until)
			playtest_end("");
	}

	// Entered
	void Module::playtest_sample(int64_t now)
	{
		for(auto &b : m_test.bots){
			auto it = m_entities.find(b.first);
			if(it == m_entities.end() || !it->second.has_pos)
				continue;
			Playtest::Bot &tb = b.second;
			double w[3];
			world_of(it->second, w);
			double d2 = 0;
			for(int k = 0; k < 3; k++){
				tb.at[k] = w[k];
				d2 += (w[k] - tb.from[k]) * (w[k] - tb.from[k]);
			}
			if(!tb.seen || d2 > STUCK_M * STUCK_M){
				for(int k = 0; k < 3; k++)
					tb.from[k] = w[k];
				tb.from_us = now;
				tb.held = false;
				tb.seen = true;
				continue;
			}
			if(!tb.held && tb.finished < 0 && now - tb.from_us >= STUCK_US){
				tb.held = true;
				Playtest::Spot s;
				for(int k = 0; k < 3; k++)
					s.p[k] = tb.from[k];
				s.t = round1((tb.from_us - m_test.started) / 1e6);
				s.bot = b.first;
				m_test.spots.push_back(s);
			}
		}
	}

	// What a bot is doing (kit/bot's state). Entered
	ss_ Module::playtest_outcome(uint64_t id, const Playtest::Bot &tb)
	{
		if(tb.finished >= 0)
			return "finished at "+ftos1(tb.finished)+" s";
		auto it = m_entities.find(id);
		const Instance *in = it == m_entities.end() ? nullptr :
				bot_comp(it->second);
		if(!in)
			return "gone";
		const ss_ why = tb.stuck.size() ? jstr(tb.stuck.at(tb.stuck.size() - 1),
				"why") : ss_();
		if(in->state.get("stuck").is_true())
			return "stuck: "+why;
		// (kit/bot's "<id> <text>", 0: none)
		const json::Value &g = in->state.get("goal");
		return g.is_string() && !g.as_string().empty() ? "not there, on goal "+
				g.as_string() : ss_("no goal");
	}

	// The end: the world back at its start (its draft's again, the main
	// round's Stop), unless why says it went already
	void Module::playtest_end(const ss_ &why)
	{
		const bool gone = m_test.session && !m_sessions.count(m_test.session);
		const int64_t now = interface::os::game_us();
		if(!gone){
			SessionScope sc(*this, m_test.session);
			playtest_sample(now);
			for(auto &b : m_test.bots)
				b.second.outcome = playtest_outcome(b.first, b.second);
			if(why.empty() && m_test.main){
				stop(m_test.by);
			} else if(why.empty()){
				for(auto &b : m_test.bots)
					if(m_entities.count(b.first))
						remove_bot(b.first);
				draft_again();
			}
		}
		for(auto &b : m_test.bots)
			if(b.second.outcome.empty())
				b.second.outcome = b.second.finished >= 0 ? "finished at "+
						ftos1(b.second.finished)+" s" : ss_("gone with the draft");
		m_test.on = false;
		m_test.stopped = now;
		m_test.ended = why.empty() ? "after its "+itos(m_test.seconds)+" s, the "
				"world back at its start" : why;
		log_i(MODULE, "Playtest by %s ended (%s): %s", cs(m_test.by),
				cs(m_test.ended), cs(jstr(playtest_json(), "summary")));
	}

	// A goal done by a bot of the playtest's, and a bot's stuck output
	void Module::playtest_fired(const Entity &e, const Instance &in, const ss_ &output,
			const json::Value &value, const ss_ &by)
	{
		auto bi = m_test.bots.find(e.id);
		if(output == "stuck" && bi != m_test.bots.end()){
			json::Value s = json::object();
			s.set("t", test_t());
			s.set("why", value.is_string() ? value : json::Value(""));
			s.set("at", vec1(bi->second.at));
			test_add(bi->second.stuck, bi->second.n_stuck, s);
			return;
		}
		if(in.type != "kit/goal" || output != "done")
			return;
		const Entity *b = bot_of(by);
		bi = b ? m_test.bots.find(b->id) : m_test.bots.end();
		for(auto it = m_test.bots.begin(); bi == m_test.bots.end() &&
				it != m_test.bots.end(); ++it)
			if(value.is_string() && value.as_string() == it->second.name)
				bi = it;
		if(bi == m_test.bots.end())
			return;
		bool last = true;
		for(const Link &l : in.links){
			auto to = l.output == "done" ? m_entities.find(l.to) :
					m_entities.end();
			for(size_t c = 0; to != m_entities.end() &&
					c < to->second.comps.size(); c++)
				last = last && to->second.comps[c].type != "kit/goal";
		}
		const double t = test_t();
		json::Value g = json::object();
		g.set("t", t);
		g.set("goal", (int64_t)e.id);
		g.set("name", e.name);
		g.set("text", jstr(in.params, "text"));
		test_add(bi->second.goals, bi->second.n_goals, g);
		if(last && bi->second.finished < 0)
			bi->second.finished = t;
	}

	void Module::playtest_death(uint64_t bot, const ss_ &by, const ss_ &type)
	{
		Playtest::Bot &tb = m_test.bots[bot];
		json::Value d = json::object();
		d.set("t", test_t());
		d.set("cause", type);
		if(!by.empty())
			d.set("by", by);
		auto it = m_entities.find(bot);
		if(it != m_entities.end()){
			double w[3];
			world_of(it->second, w);
			d.set("at", vec1(w));
		}
		test_add(tb.deaths, tb.n_deaths, d);
	}

	json::Value Module::playtest_json()
	{
		const int64_t now = interface::os::game_us();
		json::Value r = json::object(), bots = json::array();
		r.set("state", m_test.on ? "running" : "done");
		r.set("where", m_test.main ? ss_("the main round") : "a draft (session "+
				itos(m_test.session)+")");
		r.set("by", m_test.by);
		r.set("scene", m_test.scene);
		r.set("seconds", round1(((m_test.on ? now : m_test.stopped) -
				m_test.started) / 1e6));
		if(m_test.on)
			r.set("left", round1((m_test.until - now) / 1e6));
		else
			r.set("ended", m_test.ended);
		size_t done = 0, deaths = 0;
		double first = -1;
		std::map<ss_, size_t> causes;
		const bool here = m_test.on && (!m_test.session ||
				m_sessions.count(m_test.session));
		SessionScope sc(*this, here ? m_test.session : m_active);
		for(auto &b : m_test.bots){
			const Playtest::Bot &tb = b.second;
			json::Value j = json::object();
			j.set("name", tb.name);
			j.set("finished", tb.finished >= 0 ? json::Value(tb.finished) :
					json::null());
			j.set("outcome", here ? playtest_outcome(b.first, tb) : tb.outcome);
			j.set("goals_done", tb.goals);
			if(tb.n_goals > TEST_LIST)
				j.set("goals_more", (int64_t)(tb.n_goals - TEST_LIST));
			j.set("deaths", tb.deaths);
			if(tb.n_deaths > TEST_LIST)
				j.set("deaths_more", (int64_t)(tb.n_deaths - TEST_LIST));
			j.set("stuck", tb.stuck);
			if(tb.n_stuck > TEST_LIST)
				j.set("stuck_more", (int64_t)(tb.n_stuck - TEST_LIST));
			j.set("at", vec1(tb.at));
			bots.append(j);
			if(tb.finished >= 0){
				done++;
				first = first < 0 ? tb.finished : std::min(first, tb.finished);
			}
			deaths += tb.n_deaths;
			for(unsigned i = 0; i < tb.deaths.size(); i++)
				causes[jstr(tb.deaths.at(i), "cause")]++;
		}
		r.set("bots", bots);
		// The stuck spells clustered within 3 cells, the most first
		struct Cluster
		{
			double p[3];
			size_t n = 0;
			double t = 0;
			std::set<uint64_t> bots;
		};
		sv_<Cluster> cl;
		for(const Playtest::Spot &s : m_test.spots){
			Cluster *c = nullptr;
			for(Cluster &x : cl){
				double d2 = 0;
				for(int k = 0; k < 3; k++)
					d2 += (x.p[k] - s.p[k]) * (x.p[k] - s.p[k]);
				if(d2 <= 9){
					c = &x;
					break;
				}
			}
			if(!c){
				cl.push_back(Cluster());
				c = &cl.back();
				c->t = s.t;
			}
			for(int k = 0; k < 3; k++)
				c->p[k] = (c->p[k] * c->n + s.p[k]) / (c->n + 1);
			c->n++;
			c->bots.insert(s.bot);
		}
		std::stable_sort(cl.begin(), cl.end(), [](const Cluster &x,
				const Cluster &y){ return x.n > y.n; });
		json::Value spots = json::array();
		for(size_t i = 0; i < cl.size() && i < TEST_LIST; i++){
			json::Value j = json::object(), names = json::array();
			j.set("at", vec1(cl[i].p));
			for(uint64_t b : cl[i].bots)
				names.append(m_test.bots[b].name);
			j.set("bots", names);
			j.set("times", (int64_t)cl[i].n);
			j.set("first", cl[i].t);
			spots.append(j);
		}
		r.set("stuck_spots", spots);
		r.set("goal_warnings", m_test.warnings);
		ss_ sum = itos(done)+" of "+itos(m_test.bots.size())+" bots finished"+
				(first >= 0 ? " (first at "+ftos1(first)+" s)" : ss_())+"; "+
				itos(deaths)+" deaths";
		ss_ cs_;
		for(auto &c : causes)
			cs_ += (cs_.empty() ? "" : ", ")+c.first+" "+itos(c.second);
		sum += (cs_.empty() ? "" : " ("+cs_+")")+"; "+itos(cl.size())+
				" stuck spots; "+itos(m_test.warnings.size())+" goal warnings";
		r.set("summary", sum);
		return r;
	}

	ss_ Module::playtest_report(bool &failed)
	{
		if(!m_test.started){
			failed = true;
			return "No playtest yet: playtest runs one";
		}
		return playtest_json().stringify();
	}

	// [KIT_AGENT_VISUALS] Whether this server's tools show an agent the view
	bool Module::has_view()
	{
		for(const AgentTool &t : agent_tools())
			if(ss_(t.name) == "get_view")
				return true;
		return false;
	}

	// [MUSIC_SYNTH] get_guide's topic "music": kit/music and jam1, the song
	// format (its one reference; doc/client_api.txt points here). The
	// parser is src/impl/jam.cpp's; a name or range it does not take is
	// an error with its line
	ss_ Module::agent_music()
	{
		return "Music in Kit: kit/music plays a song written as text (the "
			"jam1 format, below), synthesised on each client as it plays: "
			"no samples, no files. Its params: song (the text), autoplay (on "
			"for everyone from the round's start), mood (a mood's name, \"\" "
			"every track), priority. Placed on a scene (no position) it is "
			"that scene's, on the app's root every scene's; each player "
			"hears the one playing for them with the highest priority (then a "
			"scene's over the root's, then the lowest id). Its inputs: play, "
			"stop (with a player, theirs alone, else everyone's) and mood "
			"(value: a mood name, from the next bar, faded over a beat). It "
			"plays from when it was turned on, on the round's clock, so all hear "
			"the same bar; the round's end stops it; a scene change keeps it "
			"if it is still the one. With a kit/lobby the music follows each "
			"player's runs by links: the lobby's song (autoplay) played by its "
			"in_lobby and stopped by its entered, a run's song (autoplay off, "
			"a higher priority) played by the game's start (as GO) and stopped "
			"by the lobby's left: silence in the countdown and on the result "
			"until they pick Again or the lobby. get_state's round.music says what each "
			"player hears, its mood and bar. You cannot listen: "
			"analyze_music measures a song (loudness, peaks, bands, each "
			"track, the loop's join). Aim at about -17 LUFS with master "
			"gain= and ceiling= (background music, room for the game's "
			"sounds), peaks under the ceiling, no track much louder than the "
			"rest; a loop join step near the median step.\n\n"
			"## The format (jam1)\n"
			"One statement a line; an unknown line or parameter, or a value out "
			"of its range, is an error with its line number. # at a line's start or after a space "
			"starts a comment (C#3 is a note). Order: settings, instruments, "
			"tracks, then patterns, sections, play, loop, moods.\n"
			"  jam 1              # optional, the first line: the format's "
			"version (none: 1; a higher one is refused, a newer Buildat's)\n"
			"  title Scrap Heat\n"
			"  tempo 150          # beats a minute (20..400)\n"
			"  steps 16           # steps a bar\n"
			"  beat 4             # steps a beat (delay times count steps)\n"
			"  swing 0            # 0..0.5: every odd step late by this part of a step\n"
			"  reverb size=0.8 decay=1.3 damp=0.5 predelay=0.015 lowcut=200 gain=0\n"
			"  delay time=3 feedback=0.3 tone=2500 gain=0   # time in steps\n"
			"  master comp=-12 ratio=2 catk=0.01 crel=0.15 ceiling=-1 release=0.08 gain=0\n"
			"  inst NAME SOURCE|INST k=v ...   # a source (below), or an inst to copy\n"
			"  track NAME inst=INST k=v ...\n"
			"  def NAME TOKEN                  # a token alias: def em9 G3+B3+D4+F#4\n"
			"  pattern NAME [bars=N]\n"
			"  TRACK: tokens ...               # lines append; a bar a line is usual\n"
			"  TRACK: = OTHER                  # a copy of OTHER's lane above\n"
			"  TRACK~PARAM: values ...         # per-step instrument params, . keeps\n"
			"  section NAME: ENTRY ...         # ENTRY: pat, pat+pat (layered), pat*N\n"
			"  play SECTION ...\n"
			"  loop SECTION                    # where play goes after its end (first)\n"
			"  mood NAME TRACK=off|dB ...      # a set of track gains\n"
			"A lane shorter than its pattern repeats (its length divides the "
			"pattern's); layered patterns last as long as the longest.\n"
			"Melodic tokens, one a step: . rest, - hold, E2 C#3 Bb1 a note "
			"(C4 = MIDI 60), E2+G2+B2 together (8 at most), then modifiers: ! "
			"accent (velocity 1), ? soft (0.5), @0.6 a velocity, m palm mute "
			"(pluck), ~ slide into the next note, ' staccato, %30 played on "
			"30 % of the passes (picked anew on each pass, the same way on "
			"every playback). Default velocity 0.8; a note lasts its steps "
			"times the instrument's gate.\n"
			"Drum lanes (kick, snare, hat, cymbal), a character a step, "
			"spaces and | ignored: X accent, x hit, g ghost, o/O open hat, f "
			"flam, . nothing. A tom is pitched and takes melodic tokens.\n"
			"## Instrument parameters\n"
			"Times in seconds (d r fd fr decay: to fall 60 dB), gains dB, "
			"levels 0..1.\n"
			"- all: src, gain, vels (velocity to level), a d s r (amp ADSR), "
			"gate, glide, vib (cents) vibrate (Hz) vibdelay, tune (cents), "
			"chord (intervals: 0,7,12), strum (s between), spread (cents "
			"across a chord), drive (dB into a soft clip)\n"
			"- filter: ftype (none lp bp hp), cut (Hz), res (0..0.98), fenv "
			"(octaves), fa fd fs fr, ktrack, velf, poles (2 or 4), flfo "
			"(octaves) and flforate (Hz): a cutoff LFO that runs on the song's "
			"clock, not the note's, for a slow sweep across notes\n"
			"- osc: wave wave2 (saw square pulse tri sine none), mix2, "
			"detune2 (cents), oct2, pw, pwm, pwmrate, sub, noise\n"
			"- pluck (Karplus-Strong): bright, decay, pick (0..0.5), mdecay "
			"mbright (palm mute), rdecay (after the gate)\n"
			"- fm: ratio, index, idecay, ifloor, tine, tratio, tdecay\n"
			"- kick: tone (Hz), pdrop, pdecay, click\n"
			"- snare, tom: tone, pdrop, pdecay, snappy, ndecay, nfreq\n"
			"- hat, cymbal: tone (50: the TR-808's tuning), metal, noise, "
			"nfreq, odecay (open), bell\n"
			"## Track parameters\n"
			"inst, gain, pan, rev dly (sends), mono (a new note stops the "
			"others), choke (the same for drums), transpose, tune (cents), hum "
			"(up to ms late, the same every time), velr (velocity +-), seed, "
			"trem (depth) tremsteps (period), EQ hp lp (Hz) lo hi (shelf dB at "
			"lof 150 / hif 5000), compressor comp (threshold dB) ratio catk "
			"crel makeup, the guitar amp: amp (drive dB; on when set), bias, "
			"tight (Hz), hump mid (pre-drive boost dB, Hz), fizz (Hz), cab "
			"(Hz), thump thumpf mud presence (dB), ampout (dB), blend (0..1, "
			"the rest dry).\n"
			"Limits: 64 KiB of text, 32 tracks, 64 instruments, 60000 notes, "
			"30 minutes of play order, 64 voices at once (a note past them is "
			"not played).\n";
	}

	// [KIT_AGENT_VISUALS] get_guide's topic "visuals": how Workbench draws a
	// game and which types decide it (each type's file, get_type, has the
	// details), what an agent sees of it, and the rules a look's change
	// follows (a playtester's agent, 2026-11-16, claimed looks it could not
	// see)
	ss_ Module::agent_visuals()
	{
		return ss_("How a game looks in Workbench (Kit's types decide it; "
			"get_type kit/<type> reads a type's file, whose comments state the "
			"facts, and list_types with type gives its params' ranges and choices: "
			"read those, never guess a name or a range).\n\n"
			"## What you can see\n"
			"- get_state: the entities, their params and comments, the round, "
			"and scenes_from: where each scene's controls, rules and "
			"environment come from. get_voxels: the cells of a box (its "
			"sections loaded for it). get_ground: the ground's height over an "
			"area, from kit/terrain. list_voxel_types, list_prefabs, get_log, "
			"get_events.\n")+(has_view() ?
			"- get_view: a picture of the scene as a player's camera draws "
			"it: your builder's client's, else the server's camera's (a "
			"client of the server's own; its first call may say it is "
			"starting). views takes several poses at once; the presets are map "
			"(top down), turn (around an entity) and frame (on an entity); compare "
			"puts each pose's last picture before the new one. Look before "
			"and after a change of the look.\n" :
			"- No pixels: no tool here shows you the screen. The sky, the "
			"light, colours as drawn, fog, particles and what a player sees "
			"are not visible to you.\n")+
			"\n## Rules for a look's change\n"
			"- Say what you have not seen: tell the builder what you set "
			"(type, params, values) and ask them to look. Never claim a look "
			"improved or matches a picture unless you saw it.\n"
			"- Before a big change: draft, and make it there (publish takes it "
			"into the game, leave_draft drops it), or checkpoint the start "
			"(restore_checkpoint puts it back; diff says what changed since); "
			"export_scene's files are a copy outside the game. Undo takes back "
			"only your own last 50 edits.\n"
			"- One change at a time, read back with get_state, then the next.\n"
			"- Ask the builder before start or stop in the main round: they "
			"affect every player and stop puts the world back at its start (in "
			"your draft they restart it alone).\n"
			"- A voxel world is stylized: cells of 1 m, textures 8 to 128 "
			"pixels a side, simple lights. Promise a style, never "
			"photorealism.\n"
			"\n## Per scene or game-wide\n"
			"A scene's look comes from three root types, each looked up from "
			"the scene up the scene tree, the nearest copy winning whole (the app "
			"root's last; a copy is on a scene when it is right under its "
			"entity with no position): kit/controls, kit/environment and "
			"kit/game_rules (scenes_from in get_state says whose each scene "
			"has). place puts them on the app root, or with on \"scene\" on your "
			"scene; kit/environment goes on your scene in a game of more than "
			"one scene (on \"root\": the app root's, every scene's sky). Each scene "
			"has its own World (kit/terrain); a new scene has none (no ground) "
			"unless made with new_scene's copy. Game-wide: the voxel types, "
			"textures, prefabs and item "
			"types. Entities (parts, polygons, effects) are their scene's.\n"
			"\n## kit/controls: the camera\n"
			"camera first_person (the eye), chase (behind the player, distance "
			"away; chase_follow above 0: behind the way a car or other body "
			"with a heading points, following it with that many seconds of lag, "
			"chase_pitch degrees down, the mouse not turning it; first_person "
			"follows the heading so too, looking level), top_down (from height at angle and yaw; ortho: flat; dead_zone, "
			"look_ahead and look_velocity as side's, on the ground) or "
			"side (across a plane looking along +z; ortho, side_clip, dead_zone, "
			"look_ahead: lower z, toward the camera, is the foreground, higher "
			"the background; what lies wholly nearer than side_clip in front "
			"of the plane is never drawn, as get_goal_warnings and the editor "
			"say; backdrops: kit/parallax, below); fov (20...150), smoothing, "
			"offsets and roll; pointer "
			"auto, crosshair or cursor; plane vertical holds bodies at one z "
			"(side-scrollers, with kit/polygon), horizontal at one height, the "
			"feet on the bottom of the spawn's cell, moving in x and z "
			"(top-down: kit/walker with no gravity or jump; bodies pass through "
			"each other unless the movement's type says movement.bodies = true, "
			"a car's: then its step meets the others as circles, the server "
			"deciding); the effects tint and "
			"tint_amount, vignette, blur and glitch (0...1) colour the whole "
			"view, and its inputs shake, fov, glitch, tint flash them in play; "
			"its input camera changes the mode, camera_target (an entity id or "
			"[x, y, z]; 0 back) points the camera: side, top_down and chase "
			"follow it, first_person looks at it; for the player who set it "
			"off, else everyone. Out of play (waiting to respawn, a kit/lobby's "
			"lobby or result) side, top_down and chase stay on the body, a click "
			"cycling to the others; first_person is a free camera. "
			"edit_view auto, 2d or 3d is the editor's first view (auto with a "
			"plane: 2d, its right drag panning).\n"
			"\n## Side views: backdrops and parallax\n"
			"A side camera gives far scenery no depth by itself (ortho none at "
			"all). For a skyline, hills or clouds use kit/parallax "
			"(experimental: outside Kit API 1, it may change in any release), never a "
			"movement's or a type's client code: place it, then the scenery "
			"under it (place's parent, or set_parent; polygons, parts, nested "
			"too). What is under it moves with the camera by 1 - follow of "
			"its travel (follow 0: as far as the sky, 1: the world; follow_y up "
			"and down, 1 by default: a skyline's foot stays on the horizon; along z "
			"with kit/controls' plane horizontal), "
			"repeat (m, 0 none) copies it every repeat along x to fill the "
			"view. Place it where it looks right with the camera at the "
			"layer's x, behind the plane (higher z). Visual only: it is never "
			"met. get_view draws it as play does; the editor draws it where "
			"authored. A far skyline 128 wide, repeated: place kit/parallax at "
			"[0, 0, z] (z: the plane's + 20) with params {\"follow\": 0.2, "
			"\"repeat\": 128}, then kit/polygon at [0, 0, z] with parent its id "
			"and params {\"points\": [[-64, 0], [-64, 10], [-44, 10], [-44, 18], "
			"[-24, 18], [-24, 8], [0, 8], [0, 24], [16, 24], [16, 12], [40, 12], "
			"[40, 16], [64, 16], [64, 0]], \"color\": \"#4a5a78\"}.\n"
			"\n## kit/environment: sky, fog, light, weather\n"
			"sky (the sky's and the far fog's colour), fog_start and fog_end "
			"(cells), ambient (the ambient light's colour), time (hours) and "
			"day_minutes (0: the time stands), sun, moon and stars (off for "
			"underground or space), clouds (cover 0...1, height, wind), "
			"weather clear, cloudy, rain, snow or storm at intensity (it dims "
			"the light and thickens the fog; weather_fade seconds), season "
			"(the voxels' season textures), latitude, north, gravity. lighting: "
			"inherit (the default: a scene's the environment's above it, the "
			"root's fast_physical), cartoon (flat, one sun, the fog), "
			"fast_physical (physical's sky, light of the hour and voxel lamps "
			"without the shadow map or bloom) or physical (HDR, bloom, the "
			"sun's shadow map); a scene's other than inherit is that scene's. "
			"A scene's own kit/environment has only the parameters set on it "
			"(at its place or by set_param) its own, each other one the "
			"environment's above it (the root's), so one placed to change the "
			"sky keeps the root's light, fog and time; set_param inherit: true "
			"gives one back. No kit/environment: cartoon and Kit's defaults.\n"
			"\n## kit/terrain: the World (the ground)\n"
			"generator empty, flat (at level), noise (level +- height, a "
			"feature every spread cells) or valleys; seed; materials (a "
			"material set; \"\" Kit's) and its biome (Kit's: grassland, desert, "
			"rock), sea_level (water over lower ground), soil_depth; size "
			"finite (width x depth round the origin, border void, wall or "
			"water) or infinite; surface voxels, heightmap (a smooth "
			"terrain, finite) or none (no ground at all: nothing to stand on); "
			"caves; decorations (the biome's trees, bushes, flowers, grass); "
			"sky_light (caves and rooms dark, not on a heightmap). Changing them "
			"generates the unedited sections again. kit/terrain_region adds "
			"islands in a box or sphere.\n"
			"\n## Voxels, materials, textures\n"
			"Each cell holds a voxel type: its texture (top, side and bottom in a "
			"set's), kind (solid, water, leaves, plant, glass), light 0...15 "
			"(fast_physical and physical draw the nearest as lamps: 8 at "
			"most, within 8 cells of the camera), tint (set_voxels' tint: the type's palette). "
			"list_voxel_types lists them; set_voxels places them (one "
			"undo). put_texture uploads a square PNG (8...128 pixels a side, "
			"64 KiB), and its voxel argument makes a voxel type of yours wearing it.\n"
			"Or a recipe texture, seamless pixel art made of parameters (the "
			"editor's texture designer): put_texture's recipe, \"weave1:...\" "
			"or a table (list_textures: the presets' and the project's); a "
			"voxel type's texture, top and bottom take one too. A grass top on "
			"a dirt side: put_texture {\"name\": \"grass_top\", \"recipe\": "
			"\"weave1:00000g4l2936b99n4kgq97veq0mo1bsdefv00c1399f5aga3bl765\", "
			"\"voxel\": {\"name\": \"grassy\", \"face\": \"top\", \"texture\": "
			"\"weave1:00000g7akpb5if134kgq98qraegb2a9f2fv00dl399f5aga3bl5j5\"}}.\n"
			"\n## Shapes and effects off the grid\n"
			"kit/part: a box, wedge or sphere of any size and rotation, its "
			"color and material plain, metal, glass or glow (glow: unlit, "
			"bright, casting no light), or voxel: a voxel type's texture. "
			"kit/polygon: an extruded outline for side views, its points "
			"within 256 of its place (a skyline or ridge 512 wide in one "
			"piece); turned pitch 90 it lies flat, its points the world's x "
			"and z, its depth up: a top-down view's walls, edited in the plan "
			"view, or with floor on and collision off a floor patch (ice, mud) "
			"whose surface and friction a body meets under its feet; voxel wears a voxel type's textures, world-aligned so "
			"pieces side by side tile, the type's top as a band edge_depth "
			"cells deep along the edges facing up (color then unused, material "
			"kept). A grass-edged cliff: place kit/polygon with params "
			"{\"points\": [[-20, -6], [20, -6], [20, 2], [-20, 2]], \"voxel\": "
			"\"kit/grass\", \"edge_depth\": 0.25}; an uploaded texture through "
			"put_texture's voxel. kit/parallax: a side view's backdrop layer "
			"(follow, follow_y, repeat) for what is put under it, never met "
			"(above). kit/effect: "
			"particle bursts (count, shape, colors, speed, gravity, ttl, size) "
			"and a short light without shadow, on a signal or a world event "
			"(dig, place, hit, blast, respawn, pickup). Prefabs group parts "
			"and voxels as one.\n"
			"\n## Costs\n"
			"Every player's computer draws it, phones too. Light costs the "
			"most: physical's shadow map most, each voxel lamp and effect "
			"light (8 at once at most, never shadowed) more; fast_physical or "
			"cartoon for a big world. Particles: at most 1500 live per client. "
			"A big fog_end, a wide view and many parts cost frame time; fewer "
			"larger parts beat many small ones.\n";
	}

	ss_ Module::agent_guide(const ss_ &who, bool full)
	{
		static const size_t MAX_INSTRUCTIONS = 4000;
		// [SERVER_VERSION_SHOWN] the version first
		ss_ s = ss_("Buildat ")+BUILDAT_VERSION+" server. Kit runs on it: a game "
			"(the composition) its builders build together, live. You edit "
			"it as "+who+", with that "
			"account's rights; your edits are logged by that name, and undo "
			"takes back yours only (the last 50).\n"
			"- An entity has an id, a name, a place (x, y, z in cells, y up) "
			"and components; place makes one of a type, its first component. "
			"add_component adds more of the addable types. set_param sets "
			"their params, checked against the type's declaration "
			"(list_types with type: each param's type, default, min, max, "
			"choices; each input and output and what it does).\n"
			"- Links carry signals: each time a component's output fires, "
			"every input linked to it gets its value. The value types must "
			"be compatible (none, "
			"number, string, ...). get_links lists them, unlink removes one. "
			"to_name links by name, in the scene of whoever set it off (a "
			"root entity's signal reaches each scene's own).\n"
			"- Nothing runs while the round is Ended. start runs it (Play) "
			"with the players in it, edits still live; stop ends it and puts "
			"the world back at its start. Running: try_input sends an input as "
			"a link would; watch an entity to see its outputs fire; get_events "
			"reads both; get_log reads an entity's log; get_state, each "
			"component's state.\n"
			"- Prefabs place groups of entities and voxels as one "
			"(list_prefabs, place_prefab, scatter_prefab; save_prefab makes "
			"yours). Voxels: list_voxel_types, set_voxels, edit_voxels (a "
			"box), get_voxels; a heightmap's ground: edit_terrain, get_ground. "
			"batch: many edits, one undo, all or nothing. Sounds: list_sounds, "
			"put_sound; textures: list_textures, put_texture. show marks where you work for your builder. Scenes: get_state "
			"names them and yours (where you edit); switch_scene, new_scene, "
			"delete_scene. The app root (place's or set_parent's parent "
			"\"root\") holds what every scene shares: a game-wide lobby, its "
			"screens, the root types; they reach the player's scene by "
			"to_name links. "
			"move, rename, set_parent, duplicate, delete edit entities; "
			"get_goal_warnings checks kit/goal chains.\n"
			"- Custom types: put_type writes a type of this game's own, "
			"local/<name> (its description gives the file's format), live at once; "
			"edit_type changes a few lines; "
			"get_type reads a type's file (Kit's are examples), "
			"delete_type removes one. A movement of your own steps the "
			"players (kit/controls' movement): its events are its outputs, "
			"its client part's draw(s, node, yaw, p) draws them (the Crag Trial "
			"template's local/crag_bike). State with kept = true (best "
			"times) outlives Stop and restarts (a game session's its own); "
			"clear_kept clears it (with key one player's entry).\n"
			"- Work in small steps and read back: get_state (or list_types), "
			"then place, set_param, link, start, try_input, get_events, "
			"get_log, stop, fix, again. An edit's arguments are 4 KB at "
			"most. A refusal is a tool error saying why.\n"
			// [KIT_AGENT_NEXT_1] 2, 3b
			"- Make big changes in a draft (your own copy; publish or "
			"leave_draft), after a checkpoint of the start; playtest runs "
			"bots through it. get_session: how the builders played it "
			"(their marks first).\n"
			// [KIT_AGENT_VISUALS]
			"- The look: get_guide topic \"visuals\" first. "+ss_(has_view() ?
			"Look with get_view before and after a change; " :
			"You see no pixels: ")+"say what you set, never that a look "
			"improved unseen. set_comments leaves notes on an entity for the "
			"builders.\n"
			// (user, 2026-11-18: an agent linked the tag decided much better)
			// simplified: VERSION names the last cut, so a server built
			// between cuts is a little newer than its tag
			"- Buildat's source, for what the tools and this guide leave out "
			"(how a type or tool behaves, a limit, a refusal's reason): "
			"https://github.com/buildat-org/buildat/tree/v"+BUILDAT_VERSION+
			" (in builtin/kit: api.h the type API, types Kit's types, kit.cpp "
			"the server, client_lua the client).\n";
		// [KIT_SCENE_TREE] (get_guide's: the instructions are cut at 4000)
		if(full)
			// [KIT_API_1] (items 11 and 12, api.h's)
			s += "- Kit API 1: a game made with it keeps loading and playing "
				"the same way in every later Buildat. Promised: the game file's "
				"structure; each Kit type's params (defaults, meanings), inputs, "
				"outputs and state keys; the type API (c:, the handlers, the "
				"type fields, signal types); movements (s, i, p and w's 10 "
				"methods: cell, walk, move, ray, down, under, contacts, circle, "
				"segment, unbury); client parts' handlers, e and their kit's 15 "
				"names; jam1, blip1 and weave1. Kit only adds within API 1, a "
				"renamed thing keeping its old name. Not promised, changing in "
				"any release: what is marked experimental (generators, driving "
				"bots and kit/path, kit/parallax, touch_axes; publishing warns), "
				"kit.internal and w's other methods, the texts of refusals, "
				"errors, logs, these tools and this guide (never branch on an "
				"error's text), network protocols, per-run caps and rates (c:hurt "
				"16 a run, c:after 64, set_voxels 4096...: never rely on meeting "
				"one), and the editor's UI.\n"
				// [KIT_API_1] (decision 5) api.h's "Names"
				"- Names: a type table holds Kit's fields and handlers alone (a "
				"helper goes in a local); names starting kit_ are Kit's. Kit's "
				"own: a bool on from the start is enabled; inputs show/hide (UI), "
				"on/off (a switch), enable/disable (a behaviour); radius an "
				"area, range noticing, distance kept, reach an attack's; speed "
				"and top_speed m/s, other speeds relative; damage is type; read "
				"access is reads_*.\n"
				"- Scenes in a tree: a scene may sit under another "
				"(new_scene's parent, set_parent with a scene's id; get_state's "
				"scenes_under), a group (a hub or a menu, a real scene with its "
				"own World) and its tracks. Root types (kit/controls, the "
				"movement's, kit/game_rules, kit/environment, your own) are "
				"looked up from a player's scene up, the nearest copy (placed on "
				"a scene) winning, the root's last; the inventory's size, "
				"kit/player_state and the types on every player stay game-wide. "
				"A kit/ui_scene_list or kit/arena (maps \"*\") lists the listed "
				"scenes right under its scene (if none are there: all). A scene "
				"with scenes under it cannot be removed. export_scene takes the scenes "
				"under it, and the rules it has from above. A new scene is empty "
				"(no ground: its players held still until it has ground or a "
				"spawner of players).\n"
				// [KIT_GENERATORS] (4z37f)
				"- Generators (experimental: outside Kit API 1, they may change "
				"in any release; publishing warns): a type with on_build(c) builds its own children "
				"from its params (a track, a maze, scatter): c:child{type, name, "
				"pos (its frame's), yaw, pitch, params, parent} -> a number, "
				"c:link(child, output, to, input) (to: a child's number, 0 the "
				"generator, {id = n} an entity of the scene's), c:voxel_box{...}; "
				"c.entities, the scene's other entities ({id, name, types, pos, "
				"yaw}), to avoid or decorate; c.move_lib, move.lua's library; its "
				"type's children = n caps them (63 by default, 1023 at most); an error() "
				"refuses the run, its text the reason. get_state's generators "
				"lists them and their last run (children, kept, gone, its c:log "
				"lines, or why refused). run_generator (or a param's set_param) "
				"builds it again: what it made last time replaced, hand-placed "
				"entities kept, one undo. A \"points\" param with values = {{name, "
				"min, max, default}...} has more numbers per point ([x, z, r]: a "
				"track's corners, level = true: the frame's x and z, dragged in "
				"the plan view). In play c:generate(id, {seed = n}) (a generator it "
				"reaches) builds it live for the round: a new layout, nothing "
				"saved, the authored one back at stop. Brimstone Speedway's "
				"local/brim_yard is one.\n"
				// [KIT_BOT_DRIVE] (4z37i (4))
				"- Driving bots (experimental, as generators: kit/bot's drive, "
				"skill and ask, kit/path, a type's c:drive, c.body and c.path; a "
				"kit/bot walking the goals is Kit API 1's): a kit/bot with drive = true (the prefab "
				"kit/bot_driver) drives the players' movement (the scene's "
				"kit/controls movement: a race's car) along a kit/path (its "
				"path param, else the scene's first; a loop through its points, "
				"a racing line; local/brim_yard makes one), braking for the "
				"bends ahead and backing off when stuck. It is a player to the "
				"game: \"bot:<id>\" in c.players, zones, c:speed, c:body_var and "
				"the movement's events. Its one knob is skill (0...100 %, "
				"default 60: how near the line, how late it brakes, how fast): "
				"the bot's skill param or input (try_input on the bot, value a "
				"number), or its Add bot dialog. Players add them as in CTF: a "
				"kit/spawner of the prefab and kit/pause_menu_actions linked to "
				"its spawn and clear (try_input on the spawner as an agent). "
				"Brimstone Speedway's race puts them on its grid.\n"
				// [KIT_ROOT_EDIT]
				"- The app root: a game of several tracks (Crag Trial's "
				"template) has its kit/lobby and its screens there (place or "
				"set_parent with parent \"root\"; a kit/ui_panel with "
				"lobby_screen naming it and to \"player\", a kit/ui_scene_list "
				"under it linked picked -> the lobby's play), and the lobby's "
				"entered linked by to_name to each scene's \"the run\": a pick "
				"takes the player to that scene and starts its run. A lobby in "
				"a scene is that scene's alone. Links by id from the root reach "
				"the entity they name whoever set them off. get_state marks the "
				"root's (app_root; scene \"\" lists them); any scene's edits "
				"reach them.\n"
				// [KIT_MUTE_BUTTON]
				"- A mute button: place the prefab kit/mute_button (a "
				"kit/ui_button of action \"mute\", top right; set_parent it "
				"into a lobby screen). It mutes and unmutes the player's own "
				"client, its text Sound on or Sound off.\n"
				// [KIT_AGENT_FEEDBACK_1117]
				"- In a type's Lua: c:params_of(type) reads the params of the "
				"same entity's component of that type (a polygon's points), "
				"current at each run: no copy of them kept, no on_params for "
				"it. A zone = \"look\" type meets bodies by the entity's own look "
				"(a spike hazard: a component with zone = \"look\" on the "
				"spikes' kit/polygon, reacting in on_enter; under a kit/parallax "
				"layer never met), a movement's s.spheres meet zones as its "
				"wheels and head (local/crag_bike's). A kit/polygon's surface "
				"(a tag) and friction reach a movement's step in what it hits "
				"(w:circle's info.surface): a step can crash on \"spikes\" "
				"itself, at once on the client too. Out of play (dead and "
				"waiting, a kit/lobby's lobby or result) a step's i.out_of_play "
				"is true (its keys none): a bike's step can hold it still under its result "
				"card. c:body_var(by, key, value) sets s.vars.<key> on a player's "
				"body (16 keys of 32 characters, a number, boolean or string of "
				"64 bytes; nil clears; until Stop or the body goes, kept over a "
				"teleport): its step reads it on the server and in the client's "
				"prediction alike (the client re-steps with the server's), so "
				"local/crag_bike holds itself on the finish line (a kit/polygon "
				"surface \"finish\") while crag_run's finish_open, set with the "
				"last gem: no freeze from the server, no rewind (simplified: a "
				"value set under a round trip before it is needed still rewinds). "
				"c:body_var(by, key, value, {public = true}): also in every "
				"client's draw (s.vars, the other riders' too; sent as it "
				"changes): a rider's style or paint. "
				"The lobby's keep_own_body keeps the player's own body "
				"drawn for them, the camera on it, hidden from the others. "
				"A client part's on_enter(e) and on_leave(e) run on the "
				"player's own client as their predicted body meets the zone "
				"(the server's shapes), a round trip before the server's "
				"on_enter: animate there (e:predict), decide on the server. "
				"c.players (reads_players = true) lists every "
				"scene's players, each p.scene theirs and p.away true outside the "
				"component's own scene: a scene's run or HUD keeps to those not p.away. "
				"State per_player = true is a table by `by` (\"player:<id>\"): "
				"for by, v in pairs(c.state.<key>) lists it, c.state.<key>[by] = "
				"nil clears one; a body's entry is dropped when the body goes "
				"(play_leave, a guest leaving, a bot removed).\n"
				// [KIT_CLIENT_REACT] (2), (3), (4)
				"- A type's client part (put_type's client) runs on each client, "
				"in its sandbox. Its handlers get e: e.id, e.node (its "
				"replicated node: children and components of your own under "
				"it), e.state (the shared state), e:shown(key) (as drawn: a "
				"per_player state this player's own), e:predict(key, v, secs), "
				"e.mine, e.you, e:near(d), e:log(text) (that client's own log, "
				"not get_log). local kit = require(\"buildat/module/kit\") has "
				"16 names: shared, pointed, use, body_state, body_pos, seated, "
				"shake, effect, mark, clear_marks, ui_keys, press_action, "
				"key_down, key_name, key_text and material (any other is nil; "
				"kit.internal, the whole client module, is outside Kit API 1 "
				"and may change in any release). "
				"kit.shared is one table all client parts on that client share "
				"(by convention keyed by your type's name; a part's reload, a "
				"scene switch, Play and Stop keep it; clear your keys in "
				"on_remove), kit.body_state() is this client's predicted body. "
				// [RACER_FEEL] (2), (3)
				"From a handler or a movement's draw(s, node, yaw, p), on that client "
				"alone, at once: kit.shake(amount) shakes the camera (0 to 5, "
				"decaying at kit/controls' shake_decay; a crash felt the frame "
				"it is predicted); kit.effect{at = {x, y, z}, count, ...} a "
				"burst of c:effect's particles (its particle fields, clamped "
				"the same; keep a description fixed, vary at, dir and count; "
				"64 bursts live and 240 a second from all parts, the rest "
				"dropped: a stream is a small count every 0.1 s, ttl under 1 s); "
				"kit.mark{at = {x, y, z}, yaw, size, color, alpha} a flat quad on the "
				"ground (a tyre's mark: size {across, along} m, yaw as s.yaw, "
				"0.02 m above y; the newest 1024 kept, shown within 0.1 s; ~60 "
				"us each: one a wheel every metre or so, not every frame), "
				"kit.clear_marks() takes them away. "
				"Urho3D: require(\"buildat/extension/urho3d\"), the sandbox's "
				"classes; change only what you made under e.node, never Kit's "
				"own nodes. Refused: node:GetScene(), a global set in a handler "
				"(locals of the part's file, fields on e or kit.shared instead). "
				"A handler that errs is switched off "
				"for that part on that entity on that client; its first failure "
				"there is in the entity's get_log and the builders' Log (\"the "
				"client part of <type>: <handler> failed on <player>'s client: "
				"<error>\"; before your body plays, the server's camera's: "
				"\"failed on the server's camera\").\n"
				// [KIT_AGENT_NEXT_1]
				"- Play it yourself: play_join gives you a body in your scene "
				"(the round Running), a guest's, by the server's camera; "
				"play_input runs up to 16 steps in order: keys or the game's "
				"actions held for up to 4 s (looking, jumping, using an entity "
				"first), a button on its screen pressed (Play in a lobby), "
				"try_input as your body, a wait, a picture of its screen (two "
				"with a wait between catch a fade or a pop); it answers where "
				"the body went, its state (health, score, inventory) and what "
				"entities emitted meanwhile (an output emitted again is one "
				"entry with its count; mute leaves a busy one out), the "
				"pictures in step order; play_leave ends it. "
				"Walk into what you built and read what fired. try_input as "
				"\"me\" sends as your body, as a player's name as theirs. The "
				"body is a player's (its by \"player:<id>\") and its client "
				"predicts it as a player's does: per_player state, client "
				"parts and the movement's draw run there as for a player. "
				"play_join names it (\"Your body is player:<id>\"): per_player "
				"state is keyed by that by, not by the body's name "
				"(\"<account>'s agent\") nor a draft's session.by.\n"
				// [KIT_AGENT_FEEDBACK_1117] 11
				"- get_history: who changed what and when, since a time.\n"
				// [KIT_AGENT_NEXT_2]
				"- Building in bulk: edit_voxels works on a box of up to 64 a "
				"side (fill, hollow, clear, replace, copy into your clipboard, "
				"paste and move, turned in steps of 90 degrees), edit_terrain on a heightmap's "
				"rectangle of up to 256 a side, scatter_prefab places up to 64 "
				"copies of a prefab over an area or along a path, each on the "
				"ground; batch runs up to 64 edits as one (place, set_param, "
				"link, ..., the voxel and terrain tools; {\"id_of\": k} the id op "
				"k made), all refused if one is. Each is one undo. Read the "
				"result back (get_voxels, get_ground, get_state). show draws a "
				"marker (a post, a box, entities outlined, a label) in your "
				"builder's own client, in play too, to point at what you made "
				"or ask about; it goes when you leave. put_sound makes a sound "
				"as the editor's sound designer does (blip1, sfxr's parameters "
				"by name), named by a type's sound parameter; list_sounds lists "
				"them and reads one back as a table.\n"
				// [KIT_AGENT_NEXT_1] 2, 3b
				"- Your sandbox. draft moves you into your own copy of the game's "
				"start (the editor's Draft), running; your edits, start "
				"and stop (there: its round from its start again), get_view and "
				"playtest go there, the main round left as it is, and get_state's "
				"session says where you are. diff lists what you changed against "
				"the start; publish writes it into the start (refused with goal "
				"warnings unless anyway); leave_draft drops it. It ends after 5 "
				"minutes without a call of yours. checkpoint keeps the start "
				"under a name (at most 16 and 32 MiB a game), list_checkpoints lists "
				"them, diff with checkpoint compares one with the start now, "
				"restore_checkpoint puts one back (in the main round, Stopped; "
				"the start before kept as \"before restore <name>\"). playtest "
				"runs 1 to 8 bots (kit/bot: they do the kit/goal chain a "
				"player would) through your draft for up to 120 s, then puts it "
				"back at its start; playtest_report says each one's finish time "
				"or where it is, its deaths and their causes, where bots got "
				"stuck, and the goal warnings. A course a bot cannot finish is "
				"often one a player cannot either.\n";
		std::map<ss_, sv_<ss_>> groups;
		for(const ss_ &t : m_palette){
			const ss_ g = jstr(m_types[t].decl.get("about"), "group");
			groups[g.empty() ? "Other" : g].push_back(t);
		}
		s += full ? "\nThe types by group:\n" : "\nThe types by group, "
				"kit/ left out (get_guide: each one's inputs, outputs and "
				"params):\n";
		auto ports = [](const sm_<ss_, ss_> &typed){
			ss_ r;
			for(auto &x : typed)
				r += (r.empty() ? "" : ", ")+x.first+(x.second != "none" ?
						" ("+x.second+")" : ss_());
			return r;
		};
		for(auto &g : groups){
			if(!full){
				ss_ line = g.first+":";
				for(const ss_ &t : g.second)
					line += " "+(t.rfind("kit/", 0) == 0 ? t.substr(4) : t);
				line += "\n";
				if(s.size() + line.size() > MAX_INSTRUCTIONS - 40)
					return s+"... (get_guide lists them all)\n";
				s += line;
				continue;
			}
			s += "## "+g.first+"\n";
			for(const ss_ &t : g.second){
				const Type &ty = m_types[t];
				ss_ params;
				const json::Value &ps = ty.decl.get("params");
				for(json::Iterator it(ps); ps.is_object() && it; ++it)
					params += (params.empty() ? "" : ", ")+it.key();
				s += "- "+t+(addable(t) ? " (addable)" : "")+
						(m_local_types.count(t) ? " (custom)" : "")+
						// [KIT_API_1] (item 10)
						(ty.decl.get("experimental").is_true() ?
						" (experimental)" : "")+": "+
						jstr(ty.decl.get("about"), "what");
				for(auto &k : {std::make_pair(" In: ", ports(ty.in_types)),
						std::make_pair(" Out: ", ports(ty.out_types)),
						std::make_pair(" Params: ", params)})
					if(!k.second.empty())
						s += k.first+k.second+".";
				s += "\n";
			}
		}
		return s;
	}

}
// vim: set noet ts=4 sw=4:
