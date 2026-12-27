// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// Kit's agents: get_view ([KIT_AGENT_VISUALS]), the server's camera
// and Play ([KIT_AGENT_NEXT_1]).
// Included by kit_agents.cpp inside namespace kit ([FILE_SPLITS_1203]:
// moved out as it was).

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
			if(c == peer || agent_of(c) || m_away.count(c))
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
			network::send(m_server, client, "kit:view", w.q.stringify());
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

	// "kit:view" from a client: "<id> <k> <settled> [<drawn ms ago>]\n" and
	// a PNG, or why not
	void Module::on_view(const network::Packet &packet)
	{
		const ss_ &d = packet.data;
		const size_t nl = d.find('\n');
		char id[72] = {0};
		int k = -1, settled = 1, ago = 0;
		const bool head = nl != ss_::npos && nl < 80 && sscanf(
				d.substr(0, nl).c_str(), "%64s %d %d %d", id, &k, &settled,
				&ago) >= 2;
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
		w.drawn = interface::os::time_us() - std::max(0, std::min(ago, 5000)) *
				1000LL;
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
		// (a start's: a client gone before it answered owes this one none)
		if(!m_cam.peer)
			m_cam.you_sent = 0;
		// [KIT_AGENT_SECOND_PLAYER] change_scene()'s, as the app would
		sv_<sp_<ChangeScene>> moves;
		moves.swap(m_cam.moves);
		for(auto &c : moves){
			for(auto &b : std::map<int, size_t>(m_cam.parked)){
				if(b.second != c->peer)
					continue;
				ss_ scene;
				const uint64_t sid = split_scene(c->scene, scene);
				SessionScope sc(*this, sid);
				const bool joins = !m_peers.count(c->peer);
				set_peer(c->peer, body_name(b.first), c->scene, c->x, c->y, c->z);
				if(!joins && m_host.controls)
					put_player_u(c->peer, c->x, c->y, c->z, c->yaw);
			}
		}
		if(!m_play.id.empty() && now > m_play.deadline &&
				m_play.k < m_play.steps.size())
			play_finish("its input had not ended in time");
		// [KIT_REPORT_1123] a wait step's end; the run's, its steps all done
		if(!m_play.id.empty() && m_play.until && now >= m_play.until){
			m_play.until = 0;
			m_play.k++;
			play_go();
		}
		if(!m_play.id.empty() && m_play.k >= m_play.steps.size() &&
				play_drawn(now))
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
		if(packet.sender != m_cam.peer || !m_cam.running)
			return;
		m_cam.you_sent = std::max(0, m_cam.you_sent - 1);
		if(m_play.held && !m_cam.you_sent){
			m_play.held = false;
			play_start();
		}
		if(m_cam.ready)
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
		// [KIT_AGENT_PICTURE_SIZE] its own view lays its UI out at its size
		const json::Value &vl = w.q.get("views");
		for(unsigned k = 0; k < vl.size(); k++){
			if(vl.at(k).get("pos").is_undefined()){
				m_cam.ui_wh[0] = (int)json::jint(vl.at(k), "w");
				m_cam.ui_wh[1] = (int)json::jint(vl.at(k), "h");
			}
		}
		// What it may wait for its loading to settle, all views together
		w.q.set("budget", (int64_t)std::max<int64_t>(300,
				(w.deadline - now - 1200000) / 1000));
		m_cam.used = now;
		network::send(m_server, w.client, "kit:view", w.q.stringify());
	}

	// ---- [KIT_AGENT_SECOND_PLAYER] The agent's bodies: the camera's client
	// plays one, the others are parked, each a player as any other (its
	// entity, guest's name, per_player state, seat at a table) under a local
	// peer with nobody behind it. To play another, the two change places:
	// the peer's and the body's records move to the camera's peer, and its
	// client is told all of theirs, as one joining is.
	// simplified: a parked body steps no movement (one parked in the air
	// hangs there), and a chest it had open is closed

	// The body a call names: 1 unless given
	int Module::body_arg(const json::Value &a, ss_ &why)
	{
		const json::Value &v = a.get("body");
		const double n = v.is_undefined() ? 1 : v.is_number() ? v.as_number() : 0;
		if(!(n >= 1 && n <= PLAY_BODIES && n == std::floor(n)))
			why = "body: 1 to "+itos(PLAY_BODIES);
		return why.empty() ? (int)n : 1;
	}

	// The agent's bodies: {"<n>": its by}
	json::Value Module::body_list()
	{
		json::Value r = json::object();
		SessionScope sc(*this, session_of_peer(m_cam.peer));
		for(int n = 1; n <= PLAY_BODIES; n++){
			auto pi = m_peers.find(body_peer(n));
			if(pi != m_peers.end() && pi->second.player)
				r.set(itos(n), "player:"+itos(pi->second.player));
		}
		return r;
	}

	// The body the camera plays parked (its session's scope entered)
	void Module::body_park()
	{
		const size_t cam = m_cam.peer;
		size_t id = 0;
		network::access(m_server, [&](network::Interface *i){
			id = i->add_local_peer([](const ss_ &name, const ss_ &data){});
		});
		m_cam.parked[m_cam.body] = id;
		if(session_of_peer(cam))
			m_peer_session[id] = session_of_peer(cam);
		Peer p = m_peers[cam];
		p.held.clear();
		p.ui_held.clear();
		m_cam.puts = std::max(m_cam.puts, m_bodies[cam].puts);
		m_bodies[id] = m_bodies[cam];
		// (nothing of the body's undone, as a leave would: its seat kept)
		m_bodies.erase(cam);
		m_peers.erase(cam);
		leave_round(cam, false);
		m_peers[id] = p;
		world_peer(id, p.scene, p.pos[0], p.pos[1], p.pos[2]);
		log_i(MODULE, "%s parked (peer %zu)", cs(p.name), id);
	}

	// Parked body n the camera's again (its session's scope entered; the
	// camera plays none now)
	void Module::body_back(int n)
	{
		const size_t cam = m_cam.peer, id = m_cam.parked[n];
		Peer p = m_peers[id];
		p.state_sent.clear();
		p.pparams_sent = p.ui_links_sent = "-";
		p.music_key.clear();
		Body b = m_bodies[id];
		m_bodies.erase(id);
		m_peers.erase(id);
		leave_round(id, false);
		m_cam.parked.erase(n);
		m_cam.body = n;
		m_peer_session.erase(id);
		network::access(m_server, [&](network::Interface *i){
			i->remove_local_peer(id);
		});
		m_peers[cam] = p;
		world_peer(cam, p.scene, p.pos[0], p.pos[1], p.pos[2]);
		log_i(MODULE, "The server's camera plays %s", cs(p.name));
		joined(cam, true);
		send_all_mine(cam);
		if(!m_host.controls)
			return;
		// (a put past any of the others': the inputs on their way were theirs)
		b.puts = std::max(b.puts, m_cam.puts);
		m_bodies[cam] = b;
		const json::Value state = b.state;
		if(b.put)
			put_body(cam, m_bodies[cam], p.pos[0], p.pos[1], p.pos[2], b.look_yaw,
					&state, b.look_yaw);
		m_cam.puts = m_bodies[cam].puts;
	}

	// Parked body n gone
	void Module::body_drop(int n)
	{
		const size_t peer = m_cam.parked[n];
		m_cam.parked.erase(n);
		{
			SessionScope sc(*this, session_of_peer(peer));
			const ss_ name = m_peers.count(peer) ? m_peers[peer].name : "";
			leave_round(peer, false);
			drop_guest(name);
			// (and the default's, one that came to the session from there)
			SessionScope outer(*this, 0);
			drop_guest(name);
		}
		m_peer_session.erase(peer);
		network::access(m_server, [&](network::Interface *i){
			i->remove_local_peer(peer);
		});
	}

	// A peer to another scene, by the app; a parked body, of whom the app
	// knows nothing, by Kit on its next tick (camera_tick())
	void Module::change_scene(ChangeScene *c)
	{
		if(c->peer != m_cam.peer && camera_peer(c->peer))
			m_cam.moves.push_back(sp_<ChangeScene>(c));
		else
			m_server->emit_event("kit:change_scene", c);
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
		if(!m_cam.parked.empty()){
			r.set("body", (int64_t)m_cam.body);
			r.set("bodies", body_list());
		}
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
				st.set(in.type, told_state(in));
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
				const json::Value &ui = ui_of(in);
				const ss_ kind = ui_kind(in);
				if((kind != "button" && kind != "menu" && kind != "list" &&
						kind != "cover") ||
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
				// (a tap on it, not on its buttons)
				if(kind == "cover")
					o.set("cover", true);
				if(kind == "list"){
					json::Value rows = json::array();
					// ([KIT_TABLE_READY] each player's own: {title, rows})
					const json::Value &owns = in.state.get("own");
					const json::Value &own = owns.is_object() ? owns.get("player:"+
							itos(pe.player)).get("value").get("rows") : json::Value();
					const json::Value &v = own.is_array() ? own : in.state.get("value");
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
	// shown_text): {value}, {value:time}, {value:time1}, {value:int}, {value:name} (a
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
		replace("{value:name}", [&]{
			const size_t at = v.find(':');
			const ss_ id = at == ss_::npos ? v : v.substr(at + 1);
			auto it = m_entities.find(strtoull(id.c_str(), nullptr, 10));
			if(it == m_entities.end()){ // (one who left)
				auto g = m_gone_guests.find(v);
				return g != m_gone_guests.end() ? g->second : id.empty() ||
						id.find_first_not_of("0123456789") != ss_::npos ? v : ss_("somebody");
			}
			return is_bot(it->second) ? bot_own_name(it->second) :
					it->second.kind == "player" ? it->second.name : v;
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
				const json::Value &d = ui_of(in);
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
				if(value.is_object() && value.get("title").is_string())
					value = json::Value(value.get("title")); // (a list's {title, rows})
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

	ss_ Module::play_hold(size_t peer, int body, const ss_ &moved, const ss_ &why,
			bool &failed)
	{
		if(m_hold.agent != peer || !m_mcp_waits.count(peer))
			m_hold = PlayHold();
		m_hold.agent = peer;
		m_hold.body = body;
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
		json::Value ja = json::object();
		ja.set("body", (int64_t)m_hold.body);
		const ss_ text = agent_play("play_join", pi->second, peer, ja, failed);
		const bool held = m_mcp_defer == peer;
		m_mcp_defer = 0;
		m_mcp_late.clear();
		if(held)
			return;
		m_hold = PlayHold();
		mcp_answer(peer, text, failed);
	}

	// Body n the one the camera plays; "" or why not. go: also one in
	// another scene, the camera's client taken there after (the leave of the
	// one it plays)
	ss_ Module::body_play(int n, bool go)
	{
		if(n == m_cam.body)
			return "";
		const uint64_t sid = session_of_peer(m_cam.peer);
		const size_t to = m_cam.parked[n];
		SessionScope sc(*this, sid);
		auto pi = m_peers.find(to);
		// simplified: else not taken to another scene for it (play_input's
		// steps would run before the client has the scene)
		const bool here = pi != m_peers.end() &&
				pi->second.scene == m_peers[m_cam.peer].scene;
		if(session_of_peer(to) != sid || pi == m_peers.end() || (!here && !go))
			return "Body "+itos(n)+" is in another scene than body "+
					itos(m_cam.body)+", and the server's camera plays in one: "
					"play_leave with body: "+itos(m_cam.body)+", or play it into "
					"the same scene";
		body_park();
		body_back(n);
		if(!here){
			const Peer &p = m_peers[m_cam.peer];
			send_env(m_cam.peer);
			change_scene(new ChangeScene(m_cam.peer, app_scene(p.scene, sid),
					p.pos[0], p.pos[1], p.pos[2]));
		}
		return "";
	}

	ss_ Module::agent_play(const ss_ &op, Peer &p, size_t peer, const json::Value &a,
			bool &failed)
	{
		failed = true;
		const ss_ account = author_of(p);
		// [KIT_AGENT_SECOND_PLAYER]
		ss_ bad;
		const int body_n = body_arg(a, bad);
		if(!bad.empty())
			return bad;
		if(op == "play_leave"){
			if(m_cam.play != account)
				return "You play no body";
			if(!a.get("body").is_undefined()){
				if(!body_peer(body_n))
					return "You play no body "+itos(body_n)+": "+
							body_list().stringify();
				if(!m_cam.parked.empty()){
					// (the camera to the lowest other first, one in its scene
					// before the rest)
					const std::map<int, size_t> others = m_cam.parked;
					ss_ why;
					for(int go = 0; go < 2; go++)
						for(auto &o : others)
							if(body_n == m_cam.body){
								play_wait_end("play_leave");
								why = body_play(o.first, go);
							}
					if(body_n == m_cam.body)
						return why;
					body_drop(body_n);
					m_cam.used = interface::os::time_us();
					failed = false;
					return "Body "+itos(body_n)+" is gone; yours still: "+
							body_list().stringify();
				}
			}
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
			return m_cam.running ? play_hold(peer, body_n, "", "the server's camera is "
					"starting (its first start loads the game's files): call "
					"play_join again in a few seconds", failed) :
					"The server's camera could not start: "+m_cam.failed;
		const size_t cam = m_cam.peer;
		if(op == "play_join"){
			// [KIT_SIDE_SCENERY] (5) Your body in another scene (or session)
			// than the one you edit: it leaves, and joins yours as below
			ss_ moved = m_hold.agent == peer && m_mcp_waits.count(peer) ?
					m_hold.moved : "";
			if(m_cam.play == account && !m_play.id.empty())
				return "Your last call is still going: one at a time";
			bool more = false;
			if(m_cam.play == account && m_cam.play_agent != peer)
				return "The server's camera plays for another of your account's "
						"agents (bodies "+body_list().stringify()+"): one at a time; "
						"play_leave ends theirs";
			if(m_cam.play == account){
				const json::Value b = play_body();
				if(jstr(b, "scene") != p.scene || session_of_peer(cam) != sid){
					moved = jstr(b, "scene");
					play_end("play_join into the scene "+p.scene);
				} else if(body_peer(body_n)){
					const bool other = body_n != m_cam.body;
					const ss_ why = body_play(body_n);
					if(!why.empty())
						return why;
					m_cam.used = now;
					// (going to another of yours is no mistake)
					failed = !other;
					return (other ? "You play body "+itos(body_n)+" now: " :
							ss_("You play a body already: "))+
							play_body().stringify();
				} else {
					more = true;
				}
			}
			ViewWait w;
			w.session = sid;
			w.scene = p.scene;
			scene_spawn(p.scene, w.at[0], w.at[1], w.at[2]);
			if(!camera_place(w))
				return play_hold(peer, body_n, moved, "the server's camera is on its way to "
						"your scene: call play_join again in a second", failed);
			double x = w.at[0], y = w.at[1], z = w.at[2], look = 0;
			{
				SessionScope sc(*this, sid);
				scene_spawner(p.scene, x, y, z, look);
				m_cam.play = account;
				m_cam.play_agent = peer;
				if(more)
					body_park();
				else
					leave_round(cam, false);
				m_cam.body = body_n;
			}
			set_peer(cam, accounts::CAMERA_NAME, app_scene(p.scene, sid), x, y, z);
			m_cam.used = now;
			log_i(MODULE, "The server's camera plays for %s's agent", cs(account));
			if(more)
				log_i(MODULE, "%s: body %i of %zu", cs(body_name(body_n)), body_n,
						m_cam.parked.size() + 1);
			failed = false;
			// [KIT_BODY_VARS] (2) its by named: not its name, not session.by
			const json::Value pb = play_body();
			return (moved.empty() ? ss_() : "Your body left the scene "+moved+
					". ")+"You play a body (a guest's, gone when you leave): "+
					pb.stringify()+". play_input moves it; play_leave ends it, as "
					"do "+itos(PLAY_IDLE_US / 1000000)+" s unused. Your body is "+
					jstr(pb, "by", "?")+" (its by: per_player state is keyed by it, "
					"c:speed and c:body_var take it; not its name \""+
					jstr(pb, "name")+"\" nor a draft's session.by)"+(more ?
					". It is body "+itos(body_n)+": play_input, try_input and "
					"play_leave take body, 1 unless given; the others stand where "
					"they are" : ss_());
		}
		// play_input
		if(m_cam.play != account)
			return "You play no body: play_join first";
		if(!m_play.id.empty() || m_mcp_waits.count(peer))
			return "Your last call is still going: one at a time";
		if(!body_peer(body_n))
			return "You play no body "+itos(body_n)+": play_join with body: "+
					itos(body_n)+" first (yours: "+body_list().stringify()+")";
		static const std::set<ss_> FLAT = {"keys", "actions", "seconds", "yaw",
				"pitch", "jump", "use", "press", "row", "picture", "width",
				"height"};
		bool flat = false;
		for(json::Iterator it(a); a.is_object() && it; ++it)
			flat = flat || FLAT.count(it.key());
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
				const ss_ why = play_step(sl.at(i), st, p, peer, sid, body_n);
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
				const ss_ why = play_step(pr, st, p, peer, sid, body_n);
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
		// Today's caps over the whole run. [KIT_AGENT_PICTURE_SIZE] a tap's
		// size the last picture's or tap's (this call's or the last), each
		// new size PLAY_RELAY_S, the first's before step 0 (w.lay)
		size_t pics = 0, relays = 0, sized = 0;
		int64_t pixels = 0;
		int ui[2] = {m_cam.ui_wh[0], m_cam.ui_wh[1]};
		for(size_t i = 0; i < w.steps.size(); i++){
			PlayStep &st = w.steps[i];
			if(st.kind != 'i')
				w.secs += st.secs;
			if(st.kind == 'i'){
				pics++;
				pixels += (int64_t)st.wh[0] * st.wh[1];
			}
			if(st.kind != 'i' && st.kind != 'a')
				continue;
			for(int k = 0; k < 2 && st.kind == 'a'; k++)
				if(!st.wh[k])
					st.wh[k] = ui[k] ? ui[k] : PlayStep().wh[k];
			if(st.kind == 'a' && !(st.xy[0] >= 0 && st.xy[0] < st.wh[0] &&
					st.xy[1] >= 0 && st.xy[1] < st.wh[1]))
				return "steps["+itos(i)+"]: tap: [x, y] within its screen's "+
						itos(st.wh[0])+"x"+itos(st.wh[1])+" (width and height, else "
						"the last picture's)";
			if(st.kind == 'a' && st.secs > 0 && !(st.to[0] >= 0 &&
					st.to[0] < st.wh[0] && st.to[1] >= 0 && st.to[1] < st.wh[1]))
				return "steps["+itos(i)+"]: drag: its end within its screen's "+
						itos(st.wh[0])+"x"+itos(st.wh[1])+" (width and height, else "
						"the last picture's)";
			if(st.wh[0] != ui[0] || st.wh[1] != ui[1]){
				relays++;
				if(!sized){
					w.lay[0] = st.wh[0];
					w.lay[1] = st.wh[1];
				}
			}
			sized++;
			ui[0] = st.wh[0];
			ui[1] = st.wh[1];
		}
		if(w.secs + relays * PLAY_RELAY_S > PLAY_SECONDS + 1e-9)
			return "steps: "+json::Value(w.secs).stringify()+" s of keys and waits"+
					(relays ? " and "+itos(relays)+" new screen size"+(relays > 1 ?
					"s" : "")+" ("+json::Value(PLAY_RELAY_S).stringify()+" s each)" :
					ss_())+": "+json::Value(PLAY_SECONDS).stringify()+" at most";
		if(pics > PLAY_PICTURES)
			return "steps: "+itos(pics)+" pictures: "+itos(PLAY_PICTURES)+
					" at most";
		if(pixels > VIEW_CALL_PIXELS)
			return itos(pics)+" pictures of "+itos(pixels)+" pixels: "+
					itos(VIEW_CALL_PIXELS)+" pixels at most per call (smaller width "
					"and height, or fewer)";
		const ss_ no_body = body_play(body_n);
		if(!no_body.empty())
			return no_body;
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
		// [KIT_AGENT_PICTURE_SIZE] a new size laid out first (its answer
		// on_play_done()'s, the steps then); else the first steps now: one
		// that cannot run first refused, as nothing ran; a later one ends
		// the run (play_go())
		// ([KIT_AGENT_SECOND_PLAYER] nor before its client has its body)
		m_play.held = m_cam.you_sent > 0;
		if(w.lay[0] || m_play.held){
			if(!m_play.held)
				play_start();
			m_mcp_defer = peer;
			failed = false;
			return "";
		}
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
			uint64_t sid, int body)
	{
		static const std::map<ss_, char> FIELDS = {{"keys", 'k'},
				{"actions", 'k'}, {"seconds", 'k'}, {"yaw", 'k'}, {"pitch", 'k'},
				{"jump", 'k'}, {"use", 'k'}, {"press", 'p'}, {"row", 'p'},
				{"try_input", 't'}, {"wait", 'w'}, {"picture", 'i'},
				{"tap", 'a'}, {"drag", 'a'}, {"chat", 'c'}, {"width", 0},
				{"height", 0}};
		char kind = 0;
		bool wh = false;
		for(json::Iterator it(s); s.is_object() && it; ++it){
			auto f = FIELDS.find(it.key());
			if(f == FIELDS.end())
				return "a step has no field \""+cut_utf8(it.key(), 32)+"\"";
			if(!f->second){
				wh = true;
				continue;
			}
			// (a drag's own seconds)
			if(it.key() == "seconds" && !s.get("drag").is_undefined())
				continue;
			if(kind && kind != f->second)
				return "one of keys, press, try_input, wait, picture, tap, drag or "
						"chat a step ("+it.key()+" with another's fields)";
			kind = f->second;
		}
		if(!kind || (wh && kind != 'i' && kind != 'a'))
			return "a step: {keys, seconds, ...}, {press, row}, {try_input: {id, "
					"input, value}}, {wait: s}, {picture: true, width, height}, "
					"{tap: [x, y], width, height}, {drag: [x0, y0, x1, y1], "
					"seconds, width, height} or {chat: a line}";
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
			st.arg.set("body", (int64_t)body);
			ss_ why;
			try_input(p, peer, st.arg, [&](const ss_ &w){ why = w; }, true);
			return why.empty() ? why : "try_input: "+why;
		}
		if(kind == 'c'){
			// [KIT_AGENT_CHAT] (its length, a mute, the rate: builtin/chat's)
			st.arg = s.get("chat");
			if(!st.arg.is_string())
				return "chat: a line of text";
			return m_server->has_module("chat") ? "" :
					"chat: this server has no chat";
		}
		if(kind == 'w'){
			const json::Value &wv = s.get("wait");
			st.secs = wv.is_number() ? wv.as_number() : -1;
			if(!(st.secs >= 0.05 && st.secs <= PLAY_SECONDS))
				return "wait: seconds, 0.05 to "+json::Value(PLAY_SECONDS).
						stringify();
			return "";
		}
		if(kind == 'a'){
			// [KIT_AGENT_TAP] its screen's size the last one's unless given;
			// [KIT_PART_DRAG] a drag: a tap with an end and a time
			const json::Value &dv = s.get("drag");
			const bool drag = !dv.is_undefined();
			const json::Value &tv = drag ? dv : s.get("tap");
			bool ok = tv.is_array() && tv.size() == (drag ? 4 : 2) &&
					!(drag && !s.get("tap").is_undefined());
			for(unsigned i = 0; ok && i < tv.size(); i++)
				ok = tv.at(i).is_number();
			if(!ok)
				return drag ? "drag: [x0, y0, x1, y1], pixels from the screen's "
						"top left (and no tap in its step)" :
						"tap: [x, y], pixels from the screen's top left";
			if(drag){
				const json::Value &sv = s.get("seconds");
				st.secs = sv.is_undefined() ? 0.3 : sv.is_number() ?
						sv.as_number() : -1;
				if(!(st.secs >= 0.05 && st.secs <= 4))
					return "drag's seconds: 0.05 to 4";
				st.to[0] = tv.at(2).as_number();
				st.to[1] = tv.at(3).as_number();
			}
			st.xy[0] = tv.at(0).as_number();
			st.xy[1] = tv.at(1).as_number();
			st.wh[0] = st.wh[1] = 0;
			return view_size(s, st.wh);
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
			w.began.push_back(interface::os::time_us());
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
			if(st.kind == 'a'){
				// [KIT_AGENT_TAP] the camera's UI laid out at its size (its
				// size resolved and checked in agent_play()), the tap there
				// (client_lua/module.lua's kit_tap), its answer and t
				// on_play_done()'s
				m_cam.ui_wh[0] = st.wh[0];
				m_cam.ui_wh[1] = st.wh[1];
				json::Value o = json::object();
				o.set("step", (int64_t)w.k);
				o.set("x", st.xy[0]);
				o.set("y", st.xy[1]);
				o.set("width", (int64_t)st.wh[0]);
				o.set("height", (int64_t)st.wh[1]);
				if(st.secs > 0){
					o.set("x1", st.to[0]);
					o.set("y1", st.to[1]);
				}
				o.set("error", ss_("no answer")); // (till its answer comes)
				w.taps.append(o);
				char l[160], to[80] = "";
				if(st.secs > 0)
					snprintf(to, sizeof to, " %.2f %.2f %i", st.to[0], st.to[1],
							(int)(st.secs * 1000));
				snprintf(l, sizeof l, "cmd event kit_tap %s_%zu %.2f %.2f %i %i%s",
						w.id.c_str(), w.k, st.xy[0], st.xy[1], st.wh[0], st.wh[1], to);
				camera_say(l);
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
			if(st.kind == 'c'){
				ss_ why = "this server has no chat";
				chat::access(m_server, [&](chat::Interface *c){
					why = c->say_as(m_cam.play, body_name(m_cam.body),
							st.arg.as_string());
				});
				if(!why.empty())
					return "chat: "+why;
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
		m_play.ended = interface::os::time_us();
		return "";
	}

	// The steps over: the actions held let go, nothing recorded after, the
	// body as it is now (what its answer says: play_drawn() waits yet)
	void Module::play_over()
	{
		if(m_play.over)
			return;
		m_play.over = true;
		m_cam.rec = false;
		sv_<ss_> held = m_play.actions;
		if(m_play.k < m_play.steps.size())
			held.insert(held.end(), m_play.steps[m_play.k].actions.begin(),
					m_play.steps[m_play.k].actions.end());
		for(const ss_ &n : held)
			on_action(network::Packet(m_cam.peer, "kit:action", n+" 0"));
		m_play.body = play_body();
	}

	// [KIT_AGENT_DRAWN] A run's steps over: its camera's client asked what it
	// drew in each that took time (client_lua/module.lua's kit_drawn, by the
	// clock, the machine's own for both); true once it is told, or 0.5 s
	// went without (the answer then has no drawn)
	bool Module::play_drawn(int64_t now)
	{
		PlayWait &w = m_play;
		play_over();
		if(w.asked && !w.told && now - w.asked > 500000){
			log_w(MODULE, "The server's camera did not say what it drew in 0.5 s");
			return true;
		}
		if(w.asked)
			return w.told;
		ss_ at;
		w.drawn = json::array();
		for(size_t k = 0; k < w.began.size() && k < w.steps.size(); k++){
			if(!strchr("kwia", w.steps[k].kind))
				continue;
			at += " "+itos(w.began[k]);
			json::Value o = json::object();
			o.set("step", (int64_t)k);
			w.drawn.append(o);
		}
		if(at.empty())
			return true;
		w.asked = now;
		camera_say("cmd event kit_drawn "+w.id+at+" "+itos(w.ended ? w.ended : now));
		return false;
	}

	// Its answer, [{frames, by: {who: frames}}, ...], 8 at most in a by (a
	// builder's client part could forge one: counts and short words alone)
	void Module::on_play_drawn(const json::Value &a)
	{
		PlayWait &w = m_play;
		if(!w.asked || w.told || !a.is_array() || a.size() != w.drawn.size())
			return;
		for(unsigned i = 0; i < a.size(); i++){
			const json::Value &f = a.at(i).get("frames"), &by = a.at(i).get("by");
			json::Value &o = w.drawn[i];
			o.set("frames", f.is_integer() ? f.as_integer() : 0);
			json::Value b = json::object();
			for(json::Iterator it(by); by.is_object() && it && b.size() < 8; ++it)
				if(it.value().is_integer())
					b.set(cut_utf8(it.key(), 64), it.value().as_integer());
			if(b.size())
				o.set("by", b);
		}
		w.told = true;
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
		// ([KIT_AGENT_PICTURE_SIZE] when it was drawn, else now)
		pp.t = std::round(((v.drawn ? v.drawn : interface::os::time_us()) -
				m_play.since) / 10000.0) / 100;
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
		// ([KIT_AGENT_PICTURE_SIZE] "<id>_lay": the size laid out first)
		const bool lay = m_play.lay[0] != 0;
		const ss_ key = m_play.id+"_"+(lay ? ss_("lay") : itos(m_play.k));
		const ss_ &d = packet.data;
		const ss_ drawn = m_play.id+"_drawn ";
		if(packet.sender == m_cam.peer && m_play.asked && d.size() < 16384 &&
				d.compare(0, drawn.size(), drawn) == 0)
			return on_play_drawn(json::load_string(d.c_str() + drawn.size()));
		if(packet.sender != m_cam.peer || m_play.id.empty() ||
				m_play.k >= m_play.steps.size() || d.compare(0, key.size(), key) ||
				(d.size() > key.size() && d[key.size()] != ' '))
			return;
		// [KIT_AGENT_TAP] a tap's or the lay-out's "<key> <what it hit>" (the
		// camera's Lua: a builder's client part could forge one, so its known
		// fields alone, checked)
		const json::Value hit = d.size() > key.size() && d.size() < key.size() + 800 ?
				json::load_string(d.c_str() + key.size() + 1) : json::Value();
		auto str = [&](const char *n){
			const json::Value &v = hit.get(n);
			return v.is_string() ? cut_utf8(v.as_string(), 200) : ss_();
		};
		const int64_t now = interface::os::time_us();
		if(lay){
			m_play.lay[0] = 0;
			const ss_ why = str("error");
			if(!why.empty())
				return play_stop("the screen not laid out at its size: "+why);
			return play_go();
		}
		if(m_play.steps[m_play.k].kind == 'a' && m_play.taps.size()){
			json::Value &last = m_play.taps[(unsigned)m_play.taps.size() - 1];
			json::Value o = json::object();
			for(const char *n : {"step", "x", "y", "x1", "y1", "width", "height"})
				if(!last.get(n).is_undefined())
					o.set(n, last.get(n));
			o.set("t", std::round((now - m_play.since) / 10000.0) / 100);
			bool any = false;
			for(const char *n : {"pressed", "part", "used"}){
				const json::Value &v = hit.get(n);
				if(v.is_integer()){
					o.set(n, v.as_integer());
					any = true;
				}
			}
			for(const char *n : {"handler", "cancelled", "refused", "ui", "error"}){
				const ss_ v = str(n);
				if(!v.empty()){
					o.set(n, v);
					any = true;
				}
			}
			if(hit.get("nothing").is_true()){
				o.set("nothing", true);
				any = true;
			}
			if(!any)
				o.set("error", ss_("no answer"));
			last = o;
		}
		for(const ss_ &n : m_play.steps[m_play.k].actions)
			on_action(network::Packet(m_cam.peer, "kit:action", n+" 0"));
		m_play.k++;
		play_go();
	}

	// play_input's end: its actions let go, its answer and its pictures
	// (note by value: m_play's own, cleared here)
	void Module::play_finish(ss_ note, bool failed)
	{
		play_over();
		const PlayWait w = m_play;
		m_play = PlayWait();
		if(!w.view.empty())
			m_view_waits.erase(w.view);
		json::Value r = w.body;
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
		if(w.taps.size())
			r.set("taps", w.taps);
		if(w.told)
			r.set("drawn", w.drawn);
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
		while(!m_cam.parked.empty())
			body_drop(m_cam.parked.begin()->first);
		m_cam.play.clear();
		m_cam.play_agent = 0;
		m_cam.body = 1;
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
			SessionScope outer(*this, 0);
			drop_guest(name);
		}
		set_peer(cam, accounts::CAMERA_NAME, app_scene(scene, sid), pos[0],
				pos[1], pos[2]);
	}
// vim: set noet ts=4 sw=4:
