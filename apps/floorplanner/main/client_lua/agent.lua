-- Buildat: apps/floorplanner/main/client_lua/agent.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [FP_MCP] **An agent's side of the editor** (main.cpp's agents): in the
-- server's camera, a client of the server's own, "fp:agent" {key, kind,
-- ...} -- "derived", what this client derives of the plan, or "view", a
-- picture of it drawn into a texture of its own -- answered "fp:agent"
-- "<key> <failed 0|1> <text's bytes>\n<text><PNG>"; in a user's client,
-- "fp:show" {ids, layout, x, z, span, text}, their agent pointing their
-- plan view at something.
return function(E)
local S, M, magic, log, geom = E.S, E.M, E.magic, E.log, E.geom
local network = require("buildat/extension/network")
local el = E.electrical

local function doc()
	return E.doc
end

local function answer(key, failed, text, png)
	buildat.send_packet("fp:agent", key .. " " .. (failed and 1 or 0) .. " " ..
			#text .. "\n" .. text .. (png or ""))
end

local function round(v)
	return math.floor(v + 0.5)
end

-- A room's floor area in m2: its nodes' polygon
local function room_area(d, r)
	local a, nodes = 0, r.lists.nodes or {}
	for i = 1, #nodes do
		local p, q = d.ents[nodes[i]], d.ents[nodes[i % #nodes + 1]]
		if not p or not q then
			return nil
		end
		a = a + p.ints.x * q.ints.z - q.ints.x * p.ints.z
	end
	return math.floor(math.abs(a) / 2 / 1e4 + 0.5) / 100
end

local function by_id(a, b)
	return a.id < b.id
end

-- What the planner derives, as its windows show it
local function derived(q)
	local d = doc()
	local der = E.elec_derived()
	-- ([FP_MULTI_BOARD] a circuit's number, "2.3" where its building has
	-- more boards, its building first where the plan has more)
	local function label(c)
		local l = el.circuit_ref(d.ents, c)
		return l:find("[%. ]") and l or c.ints.number
	end
	-- [FP_HVAC_ENVELOPE] the plan's conditions and each room's
	local cond = E.cond_derive()
	local out = {rooms = {}, electrical = {runs = {}, boxes = {}, groups = {},
			warnings = {}}, conditions = cond.house}
	for _, r in ipairs(d.of_type("room")) do
		local n = d.ents[(r.lists.nodes or {})[1] or 0]
		out.rooms[#out.rooms + 1] = {id = r.id, name = r.strs.name,
				layout = n and n.ints.layout, area_m2 = room_area(d, r),
				conditions = cond.rooms[r.id]}
	end
	table.sort(out.rooms, by_id)
	local o = out.electrical
	for id, r in pairs(der.runs) do
		local e = d.ents[id]
		local c = d.ents[e.ints.circuit]
		o.runs[#o.runs + 1] = {id = id, name = el.box_name(d.ents, e.ints.a) ..
				" - " .. el.box_name(d.ents, e.ints.b), circuit = c and label(c),
				conductors = el.items_short(r.items, der), text = r.text,
				count = r.count, cable = r.cable, buy_cable = r.buy_cable,
				section = r.section, conduit = r.conduit, length_mm = round(r.len),
				exist = r.exist or false}
	end
	table.sort(o.runs, by_id)
	for id, b in pairs(der.boxes) do
		-- ([FP_CABINET_MAINS] a mains powered cabinet's supply circuit)
		o.boxes[#o.boxes + 1] = {id = id, name = el.box_name(d.ents, id),
				inserts = b.inserts, supply = b.supply and label(d.ents[b.supply])}
	end
	table.sort(o.boxes, by_id)
	for _, g in ipairs(der.groups) do
		local c = d.ents[g.circuit]
		o.groups[#o.groups + 1] = {name = g.name, letter = g.letter,
				kept = not g.auto, circuit = c and label(c), chain = g.chain,
				loads = g.loads}
	end
	-- [FP_EL_SIGNAL_NAMES] The legend's group lines, as it draws them
	o.group_legend = el.group_legend(d.ents, der)
	for _, w in ipairs(der.warnings) do
		o.warnings[#o.warnings + 1] = {kind = w.kind, id = w.id, text = w.text}
	end
	local rows = el.listing(d.ents, geom, der)
	o.listing = {}
	for i, r in ipairs(rows) do
		o.listing[i] = {kind = r.kind, item = r.item, qty = r.qty, unit = r.unit,
				notes = r.notes}
	end
	o.listing_csv = el.listing_csv(rows)
	-- [FP_STRUCT_WALLS] The walls with a structure: its type, the
	-- thickness it makes, what the type's values were read as
	out.structure = {}
	for _, e in ipairs(d.of_type("wall")) do
		local t = E.struct_of(e)
		if t then
			out.structure[#out.structure + 1] = {id = e.id, type = t.id,
					thickness_mm = geom.type_thickness(t), label = E.struct_label(t)}
		end
	end
	-- [FP_ENERGY] the energy results and the condensation checks
	out.energy, out.condensation = E.energy_json()
	-- [FP_STRUCT_MCP] the Quantities tab's, each wall type's Rw, each wall's
	out.quantities = E.qty_json(q.walls)
	return network.write_json(out)
end

-- The current layout's extent: its nodes' and boxes' (mm), or nil
local function extent()
	local d = doc()
	local x0, z0, x1, z1
	for _, t in ipairs({"node", "instance", "ebox"}) do
		for _, e in ipairs(d.of_type(t)) do
			local x, z = e.ints.x, e.ints.z
			if t == "ebox" then
				x, z = el.box_xz(d.ents, e, geom)
			end
			if e.ints.layout == S.layout and x and (t ~= "instance" or
					e.ints.host == 0) then
				x0, z0 = math.min(x0 or x, x), math.min(z0 or z, z)
				x1, z1 = math.max(x1 or x, x), math.max(z1 or z, z)
			end
		end
	end
	return x0, z0, x1, z1
end

-- An agent's coordinate (mm), within the plan's (main.cpp's MAX_COORD):
-- the plan view's grid steps from one edge to the other, and at 1e300 a
-- step adds nothing, so its loop never ended (the camera held 30 s by one
-- get_view, until the watchdog)
local function coord(v)
	v = tonumber(v)
	return v and v == v and math.max(-1e8, math.min(1e8, v)) or nil
end

local function vec(t)
	return type(t) == "table" and coord(t[1]) and coord(t[2]) and
			coord(t[3]) and {coord(t[1]), coord(t[2]), coord(t[3])}
end

-- The picture in the making: its texture, and the frames since
local job

-- A render target of w x h, or nil where the GPU has none that big
local function render_target(w, h)
	local tex = magic.Texture2D:new()
	tex:SetNumLevels(1)
	return tex:SetSize(w, h, magic.Graphics.GetRGBAFormat(),
			magic.TEXTURE_RENDERTARGET) and tex or nil
end

-- cam drawn into tex as the view is, after min_frames and min_us (the
-- scene settling); done(png, why) once read. ui: the UI's labels over it
-- (the server's camera's picture_ui)
local function take(tex, cam, ui, min_frames, min_us, done)
	local vp = magic.Viewport:new(E.scene, cam)
	vp.renderPath = M.world_vp.renderPath
	local surface = tex:GetRenderSurface()
	surface:SetViewport(0, vp)
	surface.updateMode = magic.SURFACE_MANUALUPDATE
	if ui then
		-- The UI (the labels) laid out at the picture's size from now, and
		-- drawn over it
		magic.picture_ui(tex)
	end
	job = {tex = tex, vp = vp, surface = surface, frames = 0,
			t = buildat.get_time_us(), min_frames = min_frames, min_us = min_us,
			done = done}
end

local function view(q)
	local d = doc()
	local lay = tonumber(q.layout)
	if lay and d.ents[lay] and d.ents[lay].type == "layout" then
		E.place.switch(lay)
	end
	local w, h = math.floor(q.w), math.floor(q.h)
	E.capture_size = {w, h}
	local over = {}
	for k, v in pairs(d.settings().ints) do
		over[k] = v
	end
	for k, v in pairs(type(q.settings) == "table" and q.settings or {}) do
		over[k] = v
	end
	E.settings_over = over
	-- The mode: Electrical, Structure ([FP_STRUCT_MCP], its Colour by) or
	-- Floor
	local mode = q.electrical == true and "electrical" or q.structure == true and
			"structure" or "floor"
	if S.mode ~= mode then
		E.set_mode(mode)
	end
	local cb = type(q.colour_by) == "string" and q.colour_by or "none"
	S.colour_by, S.colour_slab = cb:match("^%S+"), cb:match(" (%S+)$") or "floor"
	local x0, z0, x1, z1 = extent()
	local cx, cz = x0 and (x0 + x1) / 2 or 0, z0 and (z0 + z1) / 2 or 0
	local size = x0 and math.max(x1 - x0, (z1 - z0) * w / h, 2000) or 10000
	if q.view == "3d" then
		E.set_view("3d")
		local pos = vec(q.pos) or {cx, size * 0.7, cz + size * 0.8}
		local at = vec(q.look_at)
		S.pos = {x = pos[1] / 1000, y = pos[2] / 1000, z = pos[3] / 1000}
		if at or not (tonumber(q.yaw) or vec(q.pos)) then
			at = at or {cx, 0, cz}
			local dx, dy, dz = at[1] - pos[1], at[2] - pos[2], at[3] - pos[3]
			S.yaw = math.deg(math.atan2(dx, dz))
			S.pitch = math.deg(math.atan2(-dy, math.sqrt(dx * dx + dz * dz)))
		else
			S.yaw, S.pitch = tonumber(q.yaw) or 0, tonumber(q.pitch) or 0
		end
		S.pitch = math.max(-90, math.min(90, S.pitch))
	else
		E.set_view("2d")
		S.cx, S.cz = coord(q.cx) or cx, coord(q.cz) or cz
		S.span = math.max(500, math.min(200000, tonumber(q.span) or
				(x0 and math.max(z1 - z0, (x1 - x0) * h / w, 2000) * 1.15 or 10000)))
	end
	S.dirty = true
	local tex = render_target(w, h)
	if not tex then
		E.capture_size, E.settings_over = nil, nil
		return answer(q.key, true, "No render target of " .. w .. "x" .. h)
	end
	-- A 3D view's light and white settle (FpFrame.glsl's eye, a second
	-- or so)
	take(tex, q.view == "3d" and E.cam3d or E.cam2d, true,
			q.view == "3d" and 12 or 3, q.view == "3d" and 1500000 or 0,
			function(png, why)
		log:info("fp agent: picture " .. (png and #png .. " bytes" or tostring(why)))
		if png then
			answer(q.key, false, "", png)
		else
			answer(q.key, true, "No picture: " .. tostring(why))
		end
	end)
end

-- [FP_EXPORT_PICTURE] **The floor's plan saved as a PNG** (the user: "Only
-- the 2D view, without textures ... If Electrical mode is active, then as
-- seen there, with the selected View options"): the server camera's
-- picture taken in the user's own client. The floor's whole extent in the
-- plan view, in the mode the user is in with the View panel as it is; the
-- materials' flat colours (the plan look's "flat", or technical if that
-- is on); no grid, selection, pointer or tool (E.picturing, overlay.lua
-- and elec_overlay). The UI is not in it (picture_ui is the server
-- camera's alone), so the rooms' names and areas are text in the scene
-- for it, at the View panel's text size. Its scale from that size: a
-- label's em 24 px. Then the view, the mode and the camera back as they
-- were.
local PICTURE_EM_PX = 24
function E.export_picture()
	local d = doc()
	if job then
		return d.notice("A picture is being taken", "error")
	end
	local x0, z0, x1, z1 = extent()
	if not x0 then
		return d.notice("Nothing on this floor to export", "error")
	end
	-- The Electrical legend right of it, as last drawn
	-- simplified: from 3D that may be another floor's or settings' (the
	-- legend is built only in the plan view)
	local lg = S.electrical and E.elec_legend
	if lg then
		x1, z0 = math.max(x1, lg.x), math.min(z0, lg.z)
	end
	local em = E.settings().el_text
	local k = PICTURE_EM_PX / em
	-- A margin for the labels and symbols out past the walls
	local pad = 0.05 * math.max(x1 - x0, z1 - z0) + 4 * em
	local wmm, hmm = x1 - x0 + 2 * pad, z1 - z0 + 2 * pad
	-- simplified: one texture, no tiles: a floor past 8192 px a side at
	-- that scale (13.6 m at the default 40 mm text) is drawn smaller, its
	-- text under 24 px; tiles stitched into one PNG would keep the scale
	local side, tex, w, h = 8192
	while not tex and side >= 512 do
		local s = math.min(1, side / math.max(wmm * k, hmm * k))
		w = math.max(16, math.floor(wmm * k * s + 0.5))
		h = math.max(16, math.floor(hmm * k * s + 0.5))
		tex = render_target(w, h)
		side = side / 2
	end
	if not tex then
		return d.notice("Not exported: no render target for the picture", "error")
	end
	local was = {view = S.view, vp = S.vp, cx = S.cx, cz = S.cz, span = S.span,
			look = S.plan_look, pos = S.pos, yaw = S.yaw,
			pitch = S.pitch, no_plan_return = S.no_plan_return}
	E.picturing, E.capture_size = true, {w, h}
	-- (out of a viewport and back without leaving it: set_view leaves one)
	S.vp = nil
	S.plan_look = math.max(S.plan_look, 1)
	if S.view ~= "2d" or S.plan_look ~= was.look then
		E.set_view("2d")
	end
	S.cx, S.cz, S.span = (x0 + x1) / 2, (z0 + z1) / 2, hmm
	S.dirty = true
	local labels = E.scene:CreateChild("PictureLabels")
	local y = E.W(E.settings().cut) - 0.002
	for id, r in pairs(E.room_data) do
		local cx, cz = geom.centroid(r.pts)
		E.text3d(cx, y, cz, d.ents[id].strs.name .. "\n" .. E.m2(r.net), em,
				E.TEXT3D_COLOR, 0, magic.HA_CENTER, magic.VA_CENTER, labels)
	end
	local mode = S.electrical and "electrical" or "plan"
	local lay = d.ents[S.layout]
	local name = (d.plan_name ~= "" and d.plan_name or "plan") .. "-" ..
			(lay and lay.strs.name ~= "" and lay.strs.name or "floor") .. "-" ..
			mode .. ".png"
	log:info(string.format("fp picture: %s %dx%d, %.4f px/mm, from %s %d %d %d",
			mode, w, h, h / hmm, was.view, was.cx, was.cz, was.span))
	take(tex, E.cam2d, false, 3, 0, function(png, why)
		labels:Remove()
		E.picturing = nil
		S.cx, S.cz, S.span, S.plan_look = was.cx, was.cz, was.span, was.look
		if S.view ~= was.view or S.shown_look ~= (was.view == "2d" and
				was.look or 0) then
			E.set_view(was.view)
		end
		S.vp, S.no_plan_return = was.vp, was.no_plan_return
		S.pos, S.yaw, S.pitch = was.pos, was.yaw, was.pitch
		S.dirty = true
		log:info(string.format("fp picture: back %s %d %d %d %s", S.view, S.cx,
				S.cz, S.span, S.electrical and "electrical" or "plan"))
		local path
		if png then
			path, why = buildat.save_file(name, png)
		end
		log:info("fp picture: " .. (path and "exported to " .. (path ~= "" and
				path or name) or "not exported: " .. tostring(why)))
		d.notice(not path and "Not exported: " .. tostring(why) or
				(path == "" and "Exported " .. name .. " (" .. w .. "x" .. h ..
				" px): see your downloads" or "Exported to " .. path .. " (" .. w ..
				"x" .. h .. " px)"), not path and "error" or nil)
	end)
end

magic.SubscribeToEvent("Update", function()
	local j = job
	if not j then
		return
	end
	-- (a frame each until it is taken, [CLIENT_IDLE_FRAMES])
	buildat.redraw()
	j.frames = j.frames + 1
	if not j.drawn then
		if j.frames < j.min_frames or buildat.get_time_us() - j.t < j.min_us then
			return
		end
		j.drawn = j.frames
		j.surface:QueueUpdate()
		return
	end
	if j.frames < j.drawn + 2 then
		return
	end
	job = nil
	local png, why = magic.texture_png(j.tex)
	E.capture_size, E.settings_over = nil, nil
	S.dirty = true
	j.done(png, why)
end)

-- The server's camera's: the labels and nothing else of the UI (editor's
-- update, last)
function E.camera_ui(labels, n)
	local keep = {}
	for i = 1, n do
		keep[labels[i]] = true
	end
	local root = magic.ui.root
	for i = 0, root:GetNumChildren() - 1 do
		local c = root:GetChild(i)
		if c and not keep[c] then
			c.visible = false
		end
	end
end

buildat.sub_packet("fp:agent", function(data)
	-- (a few frames after, [CLIENT_IDLE_FRAMES])
	if E.doc then E.doc.woke = true end
	local q = network.parse_json(data)
	if type(q) ~= "table" or not tonumber(q.key) then
		return
	end
	E.camera = true
	local d = doc()
	if not d or not d.in_plan then
		return answer(q.key, true, "The server's camera is not in the plan")
	end
	if job then
		return answer(q.key, true, "A picture is being taken: call again")
	end
	log:info("fp agent: " .. tostring(q.kind) .. " in " .. d.plan_name)
	if q.kind == "derived" then
		local ok, text = pcall(derived, q)
		return answer(q.key, not ok, ok and text or "Not derived: " ..
				tostring(text))
	end
	view(q)
end)

-- A user's own agent pointing their plan view at something
buildat.sub_packet("fp:show", function(data)
	-- (a few frames after, [CLIENT_IDLE_FRAMES])
	if E.doc then E.doc.woke = true end
	local q = network.parse_json(data)
	local d = doc()
	if type(q) ~= "table" or not d then
		return
	end
	local lay = tonumber(q.layout)
	local ids = type(q.ids) == "table" and q.ids or {}
	local first = d.ents[tonumber(ids[1]) or 0]
	lay = lay or first and (first.ints.layout or
			first.type == "wall" and (d.ents[first.ints.a] or {ints = {}}).ints.layout)
	if lay and d.ents[lay] and d.ents[lay].type == "layout" then
		E.place.switch(lay)
	end
	if S.view ~= "2d" then
		M.pick_view("2d")
	end
	-- (Electrical first: its switch lets go of what its filter does not
	-- pick, [FP_NODES_SHOWN])
	local elec = false
	for _, id in ipairs(ids) do
		local e = d.ents[tonumber(id) or 0]
		elec = elec or e and (e.type == "ebox" or e.type == "erun")
	end
	if elec and not S.electrical then
		E.elec_toggle()
	end
	S.sel, S.sel_face, S.primary = {}, {}, nil
	for _, id in ipairs(ids) do
		local e = d.ents[tonumber(id) or 0]
		if e then
			S.sel[e.id] = e.type
			S.primary = S.primary or e.id
		end
	end
	-- Where: given, else the first thing's place
	local x, z = coord(q.x), coord(q.z)
	if not x and first then
		if first.type == "ebox" then
			x, z = el.box_xz(d.ents, first, geom)
		elseif first.type == "wall" then
			local a, b = d.ents[first.ints.a], d.ents[first.ints.b]
			if a and b then
				x, z = (a.ints.x + b.ints.x) / 2, (a.ints.z + b.ints.z) / 2
			end
		elseif first.type == "room" then
			local n = d.ents[(first.lists.nodes or {})[1] or 0]
			x, z = n and n.ints.x, n and n.ints.z
		elseif first.ints.x then
			x, z = first.ints.x, first.ints.z
		end
	end
	if x and z then
		S.cx, S.cz = x, z
	end
	if tonumber(q.span) then
		S.span = math.max(500, math.min(200000, tonumber(q.span)))
	end
	S.dirty = true
	E.refresh_panels()
	d.notice(type(q.text) == "string" and q.text or "Your agent", "agent")
end)
end
-- vim: set noet ts=4 sw=4:
