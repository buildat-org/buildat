// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's agents: playtest recording ([KIT_PLAYTEST_REC]), its sessions'
// rows, and on_rec and on_mark.
// Included by kit_agents.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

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
				if(p.name.empty() || !p.player || p.still || camera_peer(peer) ||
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
				network::send(m_server, peer, "kit:rec", "1");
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
	// the figures), draws, tris, kit_ms (means a frame), render (w, h),
	// battery (percent) and charging; a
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
			// [KIT_REC_BATTERY] (Chrome's, on the web)
			const double bat = num("battery", 0, 100);
			if(!std::isnan(bat)){
				row.set("battery", (int64_t)bat);
				row.set("charging", j.get("charging").is_true());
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
// vim: set noet ts=4 sw=4:
