-- Buildat: builtin/kit/client_lua/environment.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- [KIT_ENVIRONMENT] The environment of the scene ("kit:environment",
-- kit/environment): the sky's colour (the fog's), the fog, the ambient
-- light and the sun by the hour, the clock going on here between the
-- server's word, and the weather drawn about the camera under open sky. The
-- app's own Zone and Sun are the ones changed (made when there are none)
-- and given back as they were when the environment goes. module.lua runs
-- this file with what it shares.
--   kit.environment() -> what it is now (nil: none)
-- [KIT_LIGHTING] (kit_plan 4o) And the scene's lighting (the message's
-- lighting, [KIT_LIGHTING_SCENE]: the server resolves a scene's own or the
-- root's, so a scene change switches it), where the app draws through Kit's
-- views (kit.viewport: Workbench; skeldat's own HDR path stays its own):
--   cartoon  today's look: LDR, the ambient, one sun, the fog
--   physical sky_render's path (HDR: exposure, bloom, tonemap), the light
--            of the hour by extensions/voxel_light's terms (physical_sky's
--            radiances), the voxels' albedo decoded (KitVoxel*Phys*.xml),
--            the voxel types that give light drawn as point lights
--   fast_physical  ([KIT_FAST_PHYSICAL]) physical without the sun's shadow
--            map and the bloom
--   kit.physical() -> physical (or fast_physical) is drawn now
--   kit.lit_viewport(vp, role, finish, node): the lighting's render path
--     on a Kit view (role "play": the app's, which makes the look Kit's;
--     "editor": the editor's 3D and 2D), finish(rp) adding a view's own;
--     node: its camera's (nil: the app's), where the sky and the lamps
--     are looked at from
return function(K)
local M, O, log = K.M, K.O, K.log
local magic = require("buildat/extension/urho3d")
local network = require("buildat/extension/network")
local replicate = require("buildat/extension/replicate")

local env = {d = nil, orig = nil, zone = nil, sun = nil, light = nil,
		t = 0, h = 12, weather = "clear", open = true, check_t = 0}
function M.environment()
	return env.d
end

local function hex_colour(s, f)
	f = f or 1
	if type(s) ~= "string" or not s:match("^#%x%x%x%x%x%x$") then
		return nil
	end
	return magic.Color(tonumber(s:sub(2, 3), 16) / 255 * f,
			tonumber(s:sub(4, 5), 16) / 255 * f,
			tonumber(s:sub(6, 7), 16) / 255 * f)
end

local function env_nodes()
	local scene = replicate.main_scene
	if not scene then
		return false
	end
	if not env.zone then
		local zn = scene:GetChild("Zone")
		env.zone = zn and zn:GetComponent("Zone")
		if not env.zone then
			zn = scene:CreateChild("kit_env_zone")
			env.zone = zn:CreateComponent("Zone")
			env.zone.boundingBox = magic.BoundingBox(-100000, 100000)
			env.made_zone = zn
		end
		local sn = scene:GetChild("Sun")
		env.light = sn and sn:GetComponent("Light")
		if not env.light then
			sn = scene:CreateChild("kit_env_sun")
			env.light = sn:CreateComponent("Light")
			env.light.lightType = magic.LIGHT_DIRECTIONAL
			env.made_sun = sn
		end
		env.sun = sn
		local z, l = env.zone, env.light
		local function copy(c)
			return magic.Color(c.r, c.g, c.b)
		end
		env.orig = {ambient = copy(z.ambientColor), fog = copy(z.fogColor),
			fog_start = z.fogStart, fog_end = z.fogEnd,
			brightness = l.brightness, direction = sn.direction,
			colour = copy(l.color), shadows = l.castShadows}
	end
	return true
end

-- ---- [KIT_LIGHTING] The lighting: the render path of Kit's views
local LIT = {mode = "cartoon", views = {}, sky_render = nil, lamps = {},
		lamp_nodes = {}, scan = nil}

-- sky_render (and with it physical_sky and voxel_light), loaded when
-- physical is first drawn: cartoon costs nothing
local function sky_render()
	if not LIT.sky_render then
		local ok, err, sr = buildat.run_script_file("sky_render/init.lua")
		assert(ok and type(sr) == "table", "kit: sky_render: " ..
				tostring(err))
		LIT.sky_render = sr
	end
	return LIT.sky_render
end

-- physical (fast_physical too) is drawn where the app draws through Kit's
-- views
function M.physical()
	return LIT.mode ~= "cartoon" and LIT.views.play ~= nil
end

-- [KIT_STUNTS_PERF] The play view's path (nil: none of Kit's): ui.lua's
-- kit/ui_view draws by it where the app gives no O.viewport (Workbench)
function M.play_path()
	local v = LIT.views.play
	return v and v.vp.renderPath or nil
end
-- [KIT_HOVER_BOX_NIGHT] The light of the hour on a white face turned to the
-- sun, over noon's (cartoon: as drawn, 1 at most), for what is drawn unlit
-- (the hover frames): 1 with no environment. Floored so a frame still shows
-- in the dark: under physical the meter's gain is 12x at most
-- (sky_render's lum_range), so 0.05 is a dim colour on the screen at night
-- (fast_physical, the place frame's green: 44 of 255 on a field at
-- midnight, 145 in a tunnel; unlit full green was white).
-- simplified: the sky's light outside, not the voxel light where the frame
-- is; a cave by day draws it as bright as outside (seen, but bright)
local function lum(c)
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
end
function M.light_level()
	if not env.zone or not env.light then
		return 1
	end
	local l = lum(env.zone.ambientColor) + env.light.brightness *
			lum(env.light.color)
	if not M.physical() then
		return math.max(0.25, math.min(1, l))
	end
	if not LIT.noon then
		local sr = sky_render()
		local t = sr.terms(1, sr.dome(sr.sky_radiance(sr.PHYS.day_zenith,
				sr.PHYS.day_horizon, 1)))
		LIT.noon = lum(t.ambient) + t.sun * lum(t.sun_color) / math.pi
	end
	return math.max(0.05, math.min(1, l / LIT.noon))
end

-- [KIT_FAST_PHYSICAL] physical without the shadow map and the bloom
local function fast()
	return LIT.mode == "fast_physical"
end

local function lit_path(view)
	local rp
	if M.physical() then
		rp = sky_render().render_path(magic, view.base)
		rp:SetEnabled("BloomHDR", not fast())
	else
		rp = view.base:Clone()
	end
	if view.finish then
		view.finish(rp)
	end
	-- [KIT_LIGHTING_SCENE] a sign's text over the tonemapped frame
	-- (module.lua's text3d), after a view's own
	if M.physical() then
		rp:Append(magic.cache:GetResource("XMLFile", "kit/KitTextPass.xml"))
	end
	view.vp.renderPath = rp
	LIT.grey, LIT.key = nil, nil
end

-- [KIT_PHYS_HEIGHTMAP_PALE] A heightmap's ground decoded to linear under
-- physical, as the voxels are
local function ground_look()
	require("buildat/module/heightmap").set_technique(M.physical() and
			"heightmap/HeightmapBlendLinear.xml" or nil)
end

function M.lit_viewport(vp, role, finish, node)
	local view = {vp = vp, base = vp.renderPath, finish = finish}
	LIT.views[role] = view
	LIT.view_node = node or O.camera
	if role == "play" then
		magic.renderer.HDRRendering = M.physical()
	end
	lit_path(view)
	ground_look()
	if LIT.relight then
		LIT.relight()
	end
end

-- The lighting changed: the views' paths, HDR, the voxels' techniques.
-- [KIT_FORCE_CARTOON] physical (or fast_physical) drawn as cartoon where
-- the client's preference says so (a weak device; unset, software GL)
local MODES = {cartoon = true, fast_physical = true, physical = true}
local function set_lighting(mode)
	mode = MODES[mode] and mode or "cartoon"
	local forced = mode ~= "cartoon" and
			buildat.get_preference("lighting") == "cartoon"
	if forced ~= (LIT.forced or false) then
		LIT.forced = forced
		if forced then
			log:info("kit: lighting " .. mode .. " drawn as cartoon (the" ..
					" client's preference)")
		end
	end
	mode = forced and "cartoon" or mode
	if mode == LIT.mode then
		return false
	end
	local was_phys = M.physical()
	LIT.mode = mode
	local phys = M.physical()
	log:info("kit: lighting " .. mode .. (phys and (fast() and
			" (HDR, metered; no shadow map, no bloom)" or " (HDR, metered)") or
			LIT.views.play and "" or " (the app draws its own)"))
	ground_look()
	if not LIT.views.play then
		return true
	end
	magic.renderer.HDRRendering = phys
	for _, view in pairs(LIT.views) do
		lit_path(view)
	end
	-- The voxels' techniques: the two physicals' the same
	if phys ~= was_phys then
		require("buildat/module/voxelworld").remesh_all()
		if M.relit then
			M.relit()
		end
	end
	return true
end

-- The hue of the hour (skeldat's, its day colours alone): the zenith's
-- and the horizon's from night through dawn to day, day 0..1, lit the
-- hour's level; physical_sky's radiances
local function hue_of_hour(PHYS, t, lit)
	local function three(night, dawn, day)
		local a, b, k
		if t < 0.5 then
			a, b, k = night, dawn, t * 2
		else
			a, b, k = dawn, day, (t - 0.5) * 2
		end
		local function one(v, w)
			local x = (v + (w - v) * k) * lit
			return x > 0 and x ^ 2.2 or 0
		end
		return {r = one(a.r, b.r), g = one(a.g, b.g), b = one(a.b, b.b)}
	end
	local dz, dh = PHYS.day_zenith, PHYS.day_horizon
	local nz = {r = dz.r * 0.10, g = dz.g * 0.10, b = dz.b * 0.14}
	local nh = {r = dh.r * 0.10, g = dh.g * 0.10, b = dh.b * 0.14}
	return three(nz, {r = (dz.r + nz.r) * 0.5, g = (dz.g + nz.g) * 0.5,
			b = (dz.b + nz.b) * 0.5}, dz),
		three(nh, {r = dh.r * 0.75, g = dh.g * 0.52, b = dh.b * 0.45}, dh)
end

local function clamp01(x)
	return math.max(0, math.min(1, x))
end

-- Toward the sun at the hour h, at the environment's latitude and north
-- (physical_sky's, floorplanner's): on the equinox, so it rises at 6 and
-- sets at 18 everywhere; its height the sine of its elevation. A north
-- off the axes keeps the voxels' faces each lit their own.
local function sun_toward(h)
	if not LIT.sun_toward then
		local ok, err, ps = buildat.run_script_file("physical_sky/init.lua")
		assert(ok and type(ps) == "table", "kit: physical_sky: " ..
				tostring(err))
		LIT.sun_toward = ps.sun_toward
	end
	local d = env.d or {}
	return LIT.sun_toward(tonumber(d.latitude) or 25,
			tonumber(d.north) or 0, 80, h * 60)
end

-- ---- The sky: sky_render's dome (physical_sky's), drawn by its
-- PhysicalSky.glsl under physical and cartoon_sky's CartoonSky.glsl under
-- cartoon (Luanti's sky: the gradient, the sun's and the moon's squares,
-- the stars, a flat two-tone layer of cloud), the two taking the same
-- parameters (builtin/luanti's sky_dome.lua swaps them so too). What it
-- is before the hour says: voxel_shading's sky_defaults, Luanti's moon
-- and clouds (luanti_client's sky_model.lua's numbers: its cloud drift
-- is at its clouds' height, 120)
local SKY = {
	defaults = {zenith = {r = 0.13, g = 0.24, b = 0.58},
		horizon = {r = 0.55, g = 0.66, b = 0.84}, cloud_cover = 0.4,
		cloud_light = 1.0, sun_half = 0.075,
		sun_color = {r = 1.7, g = 1.66, b = 1.52}},
	schedule = {MOON_HALF = 0.048, CLOUD_ALPHA_DEFAULT = 229 / 255,
		CLOUD_SPEED_DEFAULT = {0, -2}, CLOUD_WIND_PER_NODE = 0.0054},
	CLOUD_HEIGHT = 120,
	STAR_DENSITY = 0.004,
	CLOUD = {r = 0.9, g = 0.92, b = 0.95},
	SUN_TINT = {r = 244 / 255, g = 125 / 255, b = 29 / 255},
	-- cartoon's zenith: the sky's colour deepened, the horizon's the fog's
	ZENITH = {0.55, 0.65, 0.9},
}
-- The dome, made once there is a sky to draw (where Kit draws the app's
-- view), its technique the mode's
-- [KIT_SIDE_SCENERY] (4) none under an orthographic camera (the view's on
-- screen): Urho3D's Skybox is a unit box about the camera, which ortho
-- drew as a cell's square in the middle; the sky is the fog's colour the
-- view clears to there
local function sky_dome(on)
	local scene = replicate.main_scene
	on = on and LIT.views.play ~= nil and not LIT.ortho
	if on and not LIT.dome and scene then
		LIT.dome = sky_render().new_dome(scene, {x = 0, y = -1, z = 0},
				SKY.defaults, log, SKY.schedule)
		LIT.techniques = {
			physical = magic.cache:GetResource("Technique",
					"physical_sky/PhysicalSky.xml"),
			cartoon = magic.cache:GetResource("Technique",
					"cartoon_sky/CartoonSky.xml")}
	end
	local dome = LIT.dome
	if not dome then
		return nil
	end
	dome:enabled(on)
	local mode = M.physical() and "physical" or "cartoon"
	if on and LIT.dome_mode ~= mode then
		LIT.dome_mode = mode
		dome.material:SetTechnique(0, LIT.techniques[mode])
	end
	return on and dome
end

local function bool(v, default)
	if type(v) == "boolean" then
		return v
	end
	return default
end

-- ---- [KIT_LIGHTING] The weather, a modifier on the environment's own
-- values (user, 2026-11-02): the parameters (and what the signals set)
-- are the scene with no weather, and a weather pushes some of them by
-- floors and factors, scaled by its intensity (0..1) -- an overcast scene
-- stays overcast when rain starts. clear leaves them all; storm's wind is
-- a floor in cells a second. Both lightings read the same final values.
local WEATHER_MOD = {
	clear = {},
	cloudy = {cover = 0.7, light = 0.9},
	rain = {cover = 0.8, light = 0.8},
	snow = {cover = 0.8, light = 0.8},
	storm = {cover = 0.95, light = 0.55, fog = 0.5, wind = 10},
}
local function weather_of(d)
	return WEATHER_MOD[d.weather] and d.weather or "clear"
end
local function intensity_of(d)
	return clamp01(tonumber(d.intensity) or 1)
end

-- The final values the environment's d says: the base under its weather
local function target(d)
	local m = WEATHER_MOD[weather_of(d)]
	local i = intensity_of(d)
	local function factor(f)
		return 1 - (1 - (f or 1)) * i
	end
	return {
		cover = math.max(clamp01(tonumber(d.cloud_cover) or 0.4),
				(m.cover or 0) * i),
		height = math.max(10, tonumber(d.cloud_height) or SKY.CLOUD_HEIGHT),
		wind = math.max(math.max(0, tonumber(d.cloud_wind_speed) or 2),
				(m.wind or 0) * i),
		dir = tonumber(d.cloud_wind_dir) or 180,
		light = factor(m.light), fog = factor(m.fog),
		sun = bool(d.sun, true), moon = bool(d.moon, true),
		stars = bool(d.stars, true),
	}
end

-- A change fades over weather_fade seconds (the clouds roll in): the
-- numbers from where they are to the new ones; the switches, the wind's
-- direction and the time at once
local FADE_KEYS = {"cover", "height", "wind", "light", "fog"}
local FADE = {cur = nil, from = nil, to = nil, t = 0, dur = 0}
local function fade_to(d, snap)
	local to = target(d)
	local same = FADE.to ~= nil
	for k, v in pairs(to) do
		same = same and FADE.to[k] == v
	end
	if same then
		return
	end
	local dur = math.max(0, tonumber(d.weather_fade) or 0)
	if snap or not FADE.cur or dur <= 0 then
		FADE.cur, FADE.to, FADE.dur = to, to, 0
		return
	end
	local from = {}
	for k, v in pairs(FADE.cur) do
		from[k] = v
	end
	FADE.from, FADE.to, FADE.t, FADE.dur, FADE.half = from, to, 0, dur,
			false
	log:info(string.format("kit: weather: fading to %s over %.1f s",
			weather_of(d), dur))
end

-- The values now: the fade's, the rest its target's
local function values()
	if not FADE.cur then
		fade_to(env.d, true)
	end
	local v = {}
	for k, x in pairs(FADE.to) do
		v[k] = x
	end
	for _, k in ipairs(FADE_KEYS) do
		v[k] = FADE.cur[k]
	end
	return v
end

-- How much sky the view sees (0..1): with the World's sky light on, the
-- column over the camera looked up, eased (skeldat's gate, by one ray);
-- off, the open sky everywhere
local GATE = {seen = 1, want = 1, t = 0}

-- How overcast the values are (0..1): a cover over a half grows into it
local function overcast(v)
	return clamp01((v.cover - 0.5) / 0.5)
end

-- [KIT_CLOUDS_DIM_SUN] How much of the sun's (or the moon's) direct light
-- the clouds let through, both lightings: all up to a cover of 0.2, none
-- from 0.9, a smoothstep between -- cloudy's 0.7 0.2, rain's 0.8 0.06,
-- storm's 0.95 0 ([KIT_CLOUDS_TOO_BRIGHT]). The weather's light factor is
-- on top of it.
local function sun_through(v)
	local k = clamp01((v.cover - 0.2) / 0.7)
	return 1 - k * k * (3 - 2 * k)
end

-- The sky's line in the log, when it changes
local function sky_log(mode, s)
	if FADE.dur > 0 then
		return
	end
	local line = string.format("kit: sky: %s, %.1f o'clock, sun %d, moon %d,"..
			" stars %.2f, clouds %.2f at %d, wind %.1f toward %d; %s %.2f:"..
			" light %.2f, fog %.2f, sun through %.2f, shadows %d, toward the sun"..
			" %.2f %.2f %.2f", mode, env.h,
			s.sun and 1 or 0, s.moon and 1 or 0, s.stars, s.v.cover,
			math.floor(s.v.height + 0.5), s.v.wind, math.floor(s.v.dir + 0.5),
			weather_of(env.d), intensity_of(env.d), s.v.light, s.v.fog,
			sun_through(s.v), env.light.castShadows and 1 or 0,
			sun_toward(env.h))
	if line ~= LIT.sky_line then
		LIT.sky_line = line
		log:info(line)
	end
end

-- The sky of the hour, both modes: the sun, the moon and the stars where
-- they are and as switched, the clouds' cover and drift (their height
-- slows what is seen of a wind: the layer is drawn at one scale)
-- simplified: the height changes the drift alone; the shaders have no
-- height (a cloud height uniform, unset reading Luanti's 120, is the way)
local function sky_bodies(dome, v, tx, height, tz, day)
	local up, moon_up = clamp01(height / 0.05), clamp01(-height / 0.05)
	local s = {v = v, sun = v.sun and up > 0, moon = v.moon and moon_up > 0,
		stars = v.stars and (1 - day) * (1 - day) or 0, up = up,
		moon_up = moon_up}
	if dome then
		dome:set_sun_direction({x = -tx, y = -height, z = -tz})
		dome:set_moon_look(s.moon and SKY.schedule.MOON_HALF or 0)
		dome:set_star_look(v.stars and SKY.STAR_DENSITY or 0, nil, s.stars)
		dome:set_look(nil, nil, v.cover)
		local a = math.rad(v.dir)
		local k = v.wind * SKY.CLOUD_HEIGHT / v.height
		dome:set_clouds(nil, {math.sin(a) * k, math.cos(a) * k})
		-- [KIT_SUN_THROUGH_CLOUDS] the discs as dim as the light let through
		dome:set_sun_through(sun_through(v))
		local g = GATE.seen
		dome:set_outside(sky_render().physical_sky.outside(g))
	end
	return s
end

-- The meter's range on the views held at key k (nil: sky_render's)
local function meter_key(k)
	if k == LIT.key then
		return
	end
	LIT.key = k
	local r = k and {k, k} or sky_render().EXPOSURE.lum_range
	for _, view in pairs(LIT.views) do
		view.vp.renderPath:SetShaderParameter("AutoExposureLumRange",
				magic.Vector2(r[1], r[2]))
	end
end

-- physical's light of the hour: the sun (or the moon) and the ambient by
-- voxel_light's terms, the fog the horizon's radiance, the dome
-- [KIT_PHYS_SHADOWS] Under physical the sun (or the moon) casts shadows
-- from a shadow map, sky_render's (skeldat's): the voxels, the voxel
-- objects (a heightmap's decorations), the looks and the heightmap's
-- ground. None under cartoon nor fast_physical, and none once the clouds
-- took the light.
-- Only where Kit draws the app's view: another app's own sun stays its own
-- [KIT_RTS] kit/environment's fill, for a world with no sky (the sun and the
-- moon off: underground): the light from nearly straight above at fill times
-- noon's sun (physical: noon's terms), with no shadow, and noon's ambient --
-- its floors bright, its walls by the ambient, the voxels' corner shade (their
-- AO, the World's sky light off) on both. Cheap: the one light and the zone.
-- true: it is on
-- [KIT_RTS] Under physical the meter is held at a lit day's key (sky_render's
-- lum_range top) while the fill is on: the light is the same everywhere, and
-- a metered frame that is mostly unseen rock (fog of war's x0.1, a cut's dark
-- backs) took the 12x gain and washed the lit room out to white (Deepcore,
-- 4z37zzo). simplified: the cap's key for any fill; a fill's own key (its
-- light on a grey floor) is the way if one reads too dark or too bright
local function fill_light(v)
	local f = tonumber(env.d.fill) or 0
	env.filled = f > 0 and not v.sun and not v.moon
	if not env.filled then
		if M.physical() then
			meter_key(nil)
		end
		return
	end
	env.sun.direction = magic.Vector3(-0.3, -1, -0.15)
	if not M.physical() then
		env.zone.ambientColor = hex_colour(env.d.ambient, 1) or env.orig.ambient
		env.light.brightness = 0.8 * f
		env.light.color = env.orig.colour
		return
	end
	local sr = sky_render()
	local z, h = hue_of_hour(sr.PHYS, 1, 1)
	z, h = sr.sky_radiance(z, h, 1)
	local t = sr.terms(1, sr.dome(z, h))
	env.zone.ambientColor = magic.Color(t.ambient.r, t.ambient.g, t.ambient.b)
	env.light.brightness = t.sun * f / math.pi
	env.light.color = magic.Color(t.sun_color.r, t.sun_color.g, t.sun_color.b)
	meter_key(sr.EXPOSURE.lum_range[2])
end

local function body_shadows()
	if not LIT.views.play then
		return
	end
	local on = M.physical() and not fast() and env.light.brightness > 0 and
			not env.filled
	if on and not LIT.shadows_set then
		LIT.shadows_set = true
		sky_render().cast_shadows(magic, env.light)
	end
	env.light.castShadows = on
end

local function phys_light(v)
	local d = env.d
	local sr = sky_render()
	local PHYS = sr.PHYS
	local tx, height, tz = sun_toward(env.h)
	local day = clamp01((height + 0.15) / 0.3)
	local lit = (0.175 + 0.825 * day) ^ 2.2
	local zenith, horizon = hue_of_hour(PHYS, day, lit)
	zenith, horizon = sr.sky_radiance(zenith, horizon, height)
	-- Under cover the sky is the clouds' grey, and the meter's grey lower
	-- (physical_sky's overcast and middle_grey), so a storm reads dark
	local oc = overcast(v)
	zenith, horizon = sr.physical_sky.overcast(zenith, horizon, SKY.CLOUD, oc,
			sr.physical_sky.OVERCAST_DIM)
	local t = sr.terms(height, sr.dome(zenith, horizon))
	LIT.terms = t
	local grey = sr.physical_sky.middle_grey(sr.EXPOSURE.middle_grey, oc)
	if grey ~= LIT.grey then
		LIT.grey = grey
		for _, view in pairs(LIT.views) do
			view.vp.renderPath:SetShaderParameter("AutoExposureMiddleGrey",
					grey)
		end
	end
	local dome = sky_dome(true)
	local s = sky_bodies(dome, v, tx, height, tz, day)
	local a = t.ambient
	env.zone.ambientColor = magic.Color(a.r, a.g, a.b)
	-- [TUNNEL_SKY] where the view sees no sky the sky and the fog are the
	-- light of the place
	local enc, gate = sr.enclosed(t, GATE.seen)
	local fc = sr.physical_sky.fog(horizon, enc, gate)
	env.zone.fogColor = magic.Color(fc.r, fc.g, fc.b)
	local fe = (tonumber(d.fog_end) or env.orig.fog_end) * v.fog
	local fs = (tonumber(d.fog_start) or env.orig.fog_start) * v.fog
	env.zone.fogStart, env.zone.fogEnd = fs, math.max(fe, fs + 1)
	-- [KIT_PHYS_SUN_PI] sky_render's terms are PBRVoxel's: the sun's and
	-- the moon's irradiance lit by albedo / pi, the ambient by albedo.
	-- KitVoxel's diffuse is Urho's (no 1/pi), so the light is given over
	-- pi here; at their full value the sun stood pi times over the
	-- ambient, and the shadows were skeldat's darkened that much
	if s.sun then
		env.sun.direction = magic.Vector3(-tx, -height, -tz)
		env.light.brightness = t.sun * s.up * v.light * sun_through(v) /
				math.pi
		env.light.color = magic.Color(t.sun_color.r, t.sun_color.g,
				t.sun_color.b)
	else
		env.sun.direction = magic.Vector3(tx, height, tz)
		env.light.brightness = s.moon and t.moon * s.moon_up * v.light *
				sun_through(v) / math.pi or 0
		env.light.color = magic.Color(t.moon_color.r, t.moon_color.g,
				t.moon_color.b)
	end
	if dome then
		dome:set_look(zenith, horizon, nil)
		dome:set_dawn_glow(t.glow.r, t.glow.g, t.glow.b, t.glow_tint)
		local half = SKY.defaults.sun_half
		dome:set_sun_look(v.sun and half or 0, SKY.defaults.sun_color)
		dome:set_sun_radiance(sr.sun_disc(height, half, t.sun_color))
		dome:set_cloud_lit(sr.cloud_lit(SKY.CLOUD, zenith, horizon, height,
				1 - 0.8 * v.cover))
		dome:set_indoors(enc, 1)
	end
	fill_light(v)
	body_shadows()
	sky_log(LIT.mode, s)
end

-- [KIT_FAR_CLIP] The view reaches past the fog: the play camera's and the
-- editor's 3D camera's far clip a tenth past fog_end (the parameter, not the
-- weather's thinner fog), never under the app's own, and the zone around it.
-- Each camera by its slot, its own far clip read once (a wrapper fetched
-- again is another table)
local REACH = {}
function M.reach_camera(slot, cam)
	REACH[slot] = REACH[slot] or {base = cam.farClip}
	REACH[slot].cam = cam
	REACH.want = false -- set again on the next light
end
local function reach()
	-- by the node Kit keeps (GetComponent's wrapper is new each call)
	if O.camera and REACH.play_node ~= O.camera then
		local c = O.camera:GetComponent("Camera")
		if c then
			REACH.play_node = O.camera
			M.reach_camera("play", c)
		end
	end
	local fe = env.d and tonumber(env.d.fog_end)
	local want = fe and fe * 1.1 or nil
	if want == REACH.want then
		return
	end
	REACH.want = want
	-- [KIT_3D_GAINS_1] (4z38) the looks culled there too (module.lua's cull): past
	-- it the fog has them all
	M.set_look_reach(want)
	local said = {}
	for _, slot in ipairs({"play", "editor"}) do
		local r = REACH[slot]
		if r then
			r.cam.farClip = want and math.max(r.base, want) or r.base
			said[#said + 1] = slot .. " " .. string.format("%.0f", r.cam.farClip)
		end
	end
	-- simplified: the app's zone grown to the far clip around the origin
	-- and kept so (a view more than 4 km out is under the default zone)
	if want and env.zone and not env.made_zone then
		env.zone.boundingBox = magic.BoundingBox(-(want + 4096), want + 4096)
	end
	log:info("kit: the far clip: " .. table.concat(said, ", ") ..
			" (fog_end " .. tostring(fe) .. ")")
end

-- The light of the hour h (0 to 24): the sun up from 6 to 18
local function env_light()
	local d = env.d
	if not d or not env_nodes() then
		return
	end
	reach()
	local v = values()
	if M.physical() then
		return phys_light(v)
	end
	local tx, up, tz = sun_toward(env.h)
	local day = math.max(0, math.min(1, up * 2 + 0.3))
	local f = (0.25 + 0.75 * day) * v.light
	env.zone.fogColor = hex_colour(d.sky, f) or env.orig.fog
	-- Under cover the ambient greyer, half way to its grey at full
	local amb = hex_colour(d.ambient, 0.35 + 0.65 * day) or env.orig.ambient
	local oc = overcast(v)
	local grey = (amb.r + amb.g + amb.b) / 3
	local function g(c)
		return c + (grey - c) * 0.5 * oc
	end
	env.zone.ambientColor = magic.Color(g(amb.r), g(amb.g), g(amb.b))
	local fe = tonumber(d.fog_end) or env.orig.fog_end
	local fs = tonumber(d.fog_start) or env.orig.fog_start
	-- the fog's start closer than its end (today's storm: 0.4 and 0.5)
	fe, fs = fe * v.fog, fs * (1 - (1 - v.fog) * 1.2)
	env.zone.fogStart, env.zone.fogEnd = fs, math.max(fe, fs + 1)
	env.light.brightness = 0.8 * math.max(0, math.min(1, up * 1.5 + 0.1)) *
			v.light * sun_through(v)
	env.light.color = env.orig.colour
	env.sun.direction = magic.Vector3(-tx, -math.max(up, 0.15), -tz)
	-- The sky: its horizon the fog's colour, its zenith the sky's colour
	-- deepened, the clouds lit by the hour
	local dome = sky_dome(true)
	local s = sky_bodies(dome, v, tx, up, tz, day)
	if dome then
		local h = env.zone.fogColor
		local z = SKY.ZENITH
		local function zen(c, k)
			return c * (k + (0.95 - k) * oc)
		end
		dome:set_look({r = zen(h.r, z[1]), g = zen(h.g, z[2]),
				b = zen(h.b, z[3])}, {r = h.r, g = h.g, b = h.b}, nil)
		dome:set_dawn_glow(0, 0, 0, 0)
		dome:set_sun_look(v.sun and SKY.defaults.sun_half or 0, SKY.SUN_TINT)
		local c = SKY.CLOUD
		local k = (0.3 + 0.7 * day) * v.light
		dome.set_param("CloudColor", c.r * k, c.g * k, c.b * k)
		dome:set_indoors({r = 0.39, g = 0.39, b = 0.39}, 0.35 + 0.65 * day)
	end
	fill_light(v)
	body_shadows()
	sky_log("cartoon", s)
end

LIT.relight = env_light

local function env_restore()
	-- [KIT_FAR_CLIP] the app's own far clips back
	for _, slot in ipairs({"play", "editor"}) do
		local r = REACH[slot]
		if r then
			r.cam.farClip = r.base
		end
	end
	REACH.want = false
	M.set_look_reach(nil)
	if not env.zone then
		return
	end
	if env.made_zone then
		env.made_zone:Remove()
	else
		env.zone.ambientColor, env.zone.fogColor = env.orig.ambient,
				env.orig.fog
		env.zone.fogStart, env.zone.fogEnd = env.orig.fog_start,
				env.orig.fog_end
	end
	if env.made_sun then
		env.made_sun:Remove()
	else
		env.light.brightness = env.orig.brightness
		env.light.color = env.orig.colour
		env.light.castShadows = env.orig.shadows
		env.sun.direction = env.orig.direction
	end
	env.zone, env.light, env.sun, env.made_zone, env.made_sun = nil, nil,
			nil, nil, nil
	LIT.shadows_set = nil
end

-- ---- The voxel types that give light, under physical: a point light at
-- each of the nearest, in voxel_light's lamp colour (its terms' lamp, a
-- glowstone's at a torch's faces) scaled by the type's level, its reach
-- the level in cells. Found by a scan of the cells about the camera, a
-- slice a frame.
-- simplified: within 8 cells across and 4 up and down of the camera, 8
-- lights at most, scanned again every half second; a world lit by lamps
-- farther off wants the mesher's lamp channel (the format has none:
-- [KIT_VOXEL_FORMAT]'s light_sky alone) or a lamp list the server keeps
local LAMP_R, LAMP_RY, LAMP_MAX = 8, 4, 8

local function view_pos()
	local n = LIT.view_node or O.camera
	return n and n.worldPosition
end

local function lamps_off()
	for _, n in ipairs(LIT.lamp_nodes) do
		n:Remove()
	end
	LIT.lamp_nodes, LIT.scan, LIT.placed = {}, nil, nil
end

-- The lamp level of a voxel type's id (nil: none), its name kept in names
local function lamp_level(reg, names, id)
	if id == 0 then
		return nil
	end
	local name = names[id]
	if name == nil then
		local def = reg:get_by_id(id)
		name = def and def.name.block_name or false
		names[id] = name
	end
	return name and (LIT.lamps[name] or
			LIT.lamps[name:match("^(.-):[^/]*$") or ""])
end

local function lamps_place(found, p)
	table.sort(found, function(a, b)
		return (a[1] - p.x) ^ 2 + (a[2] - p.y) ^ 2 + (a[3] - p.z) ^ 2 <
			(b[1] - p.x) ^ 2 + (b[2] - p.y) ^ 2 + (b[3] - p.z) ^ 2
	end)
	local scene = replicate.main_scene
	local t = LIT.terms
	for i = 1, LAMP_MAX do
		local f = found[i]
		local n = LIT.lamp_nodes[i]
		if f and t and scene then
			if not n then
				n = scene:CreateChild("kit_lamp")
				local l = n:CreateComponent("Light")
				l.lightType = magic.LIGHT_POINT
				LIT.lamp_nodes[i] = n
			end
			n.enabled = true
			n.position = magic.Vector3(f[1], f[2], f[3])
			local l = n:GetComponent("Light")
			local k = f[4] / 15
			l.range = f[4]
			l.color = magic.Color(t.lamp.r * k, t.lamp.g * k, t.lamp.b * k)
		elseif n then
			n.enabled = false
		end
	end
	if #found ~= LIT.lamps_logged then
		LIT.lamps_logged = #found
		log:info("kit: lamps: " .. #found .. " lit about the camera")
	end
end

local lamps_chunk -- below

local function lamps_update(dt)
	if not M.physical() or not next(LIT.lamps) then
		if #LIT.lamp_nodes > 0 then
			lamps_off()
		end
		return
	end
	local p = view_pos()
	if not p then
		return
	end
	local voxelworld = require("buildat/module/voxelworld")
	local reg = voxelworld.get_voxel_registry()
	if not reg then
		return
	end
	if not LIT.lamp_sub then
		LIT.lamp_sub = true
		voxelworld.sub_geometry_update(lamps_chunk)
	end
	local s = LIT.scan
	if not s then
		s = {wait = 0}
		LIT.scan = s
	end
	if not s.at then
		s.wait = s.wait - dt
		if s.wait > 0 then
			return
		end
		local at = {math.floor(p.x + 0.5), math.floor(p.y + 0.5),
			math.floor(p.z + 0.5)}
		-- [KIT_FAST_PHYSICAL] Again where the camera moved to another cell,
		-- else every 3 s (a lamp placed or dug): scanned every half second
		-- it was 9 ms of the web's frame and 2.6 of the native's
		local l = s.last
		s.still = (s.still or 0) + 0.5
		-- ([KIT_STILL_FRAMES] nor where nothing has come since the last)
		if l and l[1] == at[1] and l[2] == at[2] and l[3] == at[3] and
				(s.still < 3 or buildat.woken and buildat.woken() < s.from) then
			s.wait = 0.5
			return
		end
		s.at, s.last, s.still, s.from = at, at, 0, buildat.get_time_us()
		s.x, s.found, s.names = -LAMP_R, {}, s.names or {}
	end
	M.wake(nil, "sky")
	-- A slice of x a frame ([KIT_FAST_PHYSICAL]: four, 612 cells looked up
	-- in Lua, were the frame's spikes under physical: p90 30 to 47 ms)
	local c = s.at
	local stop = s.x
	for x = s.x, stop do
		for y = -LAMP_RY, LAMP_RY do
			for z = -LAMP_R, LAMP_R do
				local level = lamp_level(reg, s.names, reg:id_of(
						voxelworld.get_static_voxel(
						magic.Vector3(c[1] + x, c[2] + y, c[3] + z))))
				if level then
					s.found[#s.found + 1] = {c[1] + x, c[2] + y,
						c[3] + z, level}
				end
			end
		end
	end
	s.x = stop + 1
	if s.x > LAMP_R then
		lamps_place(s.found, p)
		LIT.placed, LIT.placed_at = s.found, s.at
		s.at, s.wait = nil, 0.5
	end
end

-- [KIT_LAMP_PROMPT] A chunk meshed again (an edit, the client's own
-- predicted write included, or a chunk streamed in): its cells in the box
-- the lamps were last found in scanned at once, from its volume, their
-- lamps in place of the ones found there before; and in a sweep under way,
-- in the slices it has passed. A chunk off the box (far: streaming) is
-- left alone. Measured (kit_fast_physical_check, all 2601 cells of the box
-- in one chunk): 0.6-0.9 ms natively, 2 ms on the web (a VoxelInstance a
-- cell, as the sweep reads them, was 2.5-5.8 ms natively)
lamps_chunk = function(node)
	local voxelworld = require("buildat/module/voxelworld")
	local size = voxelworld.chunk_size_voxels
	local reg = voxelworld.get_voxel_registry()
	if not LIT.placed or not size or not reg or not M.physical() or
			not next(LIT.lamps) then
		return
	end
	local wp = node.worldPosition
	local lo = {math.floor(wp.x - size.x / 2 + 1), math.floor(wp.y - size.y / 2 + 1),
		math.floor(wp.z - size.z / 2 + 1)}
	local dim = {size.x, size.y, size.z}
	local reach = {LAMP_R, LAMP_RY, LAMP_R}
	-- The chunk's cells in the box about c (to x below xmax): nil if none
	local function within(c, xmax)
		local a, b = {}, {}
		for k = 1, 3 do
			a[k] = math.max(lo[k], c[k] - reach[k])
			b[k] = math.min(lo[k] + dim[k] - 1, c[k] + reach[k])
		end
		b[1] = math.min(b[1], xmax or b[1])
		if a[1] > b[1] or a[2] > b[2] or a[3] > b[3] then
			return nil
		end
		return a, b
	end
	local s = LIT.scan
	local a, b = within(LIT.placed_at)
	local sa, sb
	if s and s.at then
		sa, sb = within(s.at, s.at[1] + s.x - 1)
	end
	if not a and not sa then
		return
	end
	local vol = voxelworld.get_volume(node)
	if not vol then
		return
	end
	local t0 = buildat.get_time_us()
	-- The chunk's lamps in the union of both
	local u0, u1 = a or sa, b or sb
	if a and sa then
		u0 = {math.min(a[1], sa[1]), math.min(a[2], sa[2]), math.min(a[3], sa[3])}
		u1 = {math.max(b[1], sb[1]), math.max(b[2], sb[2]), math.max(b[3], sb[3])}
	end
	-- Each first plane's word's level (false: none), kept for these lamps: a
	-- word read as a number makes no VoxelInstance (half the cost)
	if LIT.lamp_words_of ~= LIT.lamps then
		LIT.lamp_words_of, LIT.lamp_words, LIT.lamp_names = LIT.lamps, {}, {}
	end
	local words, names, got, n = LIT.lamp_words, LIT.lamp_names, {}, 0
	for x = u0[1], u1[1] do
		for y = u0[2], u1[2] do
			for z = u0[3], u1[3] do
				n = n + 1
				local w = vol:get_plane_at(0, x - lo[1], y - lo[2], z - lo[3])
				local level = words[w]
				if level == nil then
					level = lamp_level(reg, names, reg:id_of(buildat.VoxelInstance(w)))
							or false
					words[w] = level
				end
				if level then
					got[#got + 1] = {x, y, z, level}
				end
			end
		end
	end
	-- A list's lamps in a..b replaced by the chunk's there
	local function patch(list, a, b)
		local out = {}
		local function inside(f)
			return f[1] >= a[1] and f[1] <= b[1] and f[2] >= a[2] and
					f[2] <= b[2] and f[3] >= a[3] and f[3] <= b[3]
		end
		for _, f in ipairs(list) do
			if not inside(f) then
				out[#out + 1] = f
			end
		end
		for _, f in ipairs(got) do
			if inside(f) then
				out[#out + 1] = f
			end
		end
		return out
	end
	if sa then
		s.found = patch(s.found, sa, sb)
	end
	if a then
		LIT.placed = patch(LIT.placed, a, b)
		local p = view_pos()
		if p then
			lamps_place(LIT.placed, p)
		end
	end
	log:info(string.format("kit: lamps: a chunk's %d cells scanned in %.2f ms",
			n, (buildat.get_time_us() - t0) / 1000))
end

-- The weather's drops: a billboard set about the camera, the drops in the
-- world's space falling and wrapped round it
local WEATHER_LOOK = {
	rain = {n = 400, size = {0.03, 0.6}, colour = {0.65, 0.7, 0.85, 0.55},
		speed = 16, drift = 0, face = "y"},
	storm = {n = 700, size = {0.04, 0.8}, colour = {0.6, 0.65, 0.8, 0.6},
		speed = 22, drift = 4, face = "y"},
	snow = {n = 500, size = {0.12, 0.12}, colour = {1, 1, 1, 0.9},
		speed = 2, drift = 0.6, face = "xyz"},
}
local WR = 14 -- the drops' box about the camera, half its side
local weather = {node = nil, set = nil, kind = nil, drops = {}}

-- The app's camera, kit.controls' or kit.editor's
local function camera_pos()
	return O.camera and O.camera.worldPosition
end

-- Open sky above p: no voxel there over the next 64 cells, known or not
local function open_sky(p)
	local voxelworld = require("buildat/module/voxelworld")
	local reg = voxelworld.get_voxel_registry()
	if not reg then
		return true
	end
	local x, z = math.floor(p.x + 0.5), math.floor(p.z + 0.5)
	for y = math.floor(p.y + 1.5), math.floor(p.y + 64) do
		local id = reg:id_of(voxelworld.get_static_voxel(
				magic.Vector3(x, y, z)))
		local def = id ~= 0 and reg:get_by_id(id)
		if def and def.physically_solid then
			return false, string.format("%s at (%d, %d, %d)",
					tostring(def.name and def.name.block_name), x, y, z)
		end
	end
	return true
end

local function weather_off()
	if weather.node then
		weather.node:Remove()
	end
	weather.node, weather.set, weather.kind, weather.drops, weather.n = nil,
			nil, nil, {}, nil
end

local function weather_on(kind, at, n)
	weather_off()
	local w = WEATHER_LOOK[kind]
	local scene = replicate.main_scene
	if not w or not scene then
		return
	end
	weather.kind, weather.n = kind, n
	weather.node = scene:CreateChild("kit_weather")
	local set = weather.node:CreateComponent("BillboardSet")
	set.numBillboards = n
	set.faceCameraMode = w.face == "y" and magic.FC_ROTATE_Y or
			magic.FC_ROTATE_XYZ
	local m = magic.Material:new()
	m:SetTechnique(0, magic.cache:GetResource("Technique",
			"Techniques/NoTextureUnlitAlpha.xml"))
	m:SetShaderParameter("MatDiffColor", magic.Color(w.colour[1],
			w.colour[2], w.colour[3], w.colour[4]))
	set.material = m
	weather.set = set
	log:info(string.format("kit: weather drawn: %s, %d drops about"..
			" (%.0f, %.0f, %.0f)", kind, n, at.x, at.y, at.z))
	for i = 0, n - 1 do
		local b = set:GetBillboard(i)
		b.size = magic.Vector2(w.size[1], w.size[2])
		b.enabled = true
		weather.drops[i] = {at.x + (math.random() * 2 - 1) * WR,
			at.y + (math.random() * 2 - 1) * WR,
			at.z + (math.random() * 2 - 1) * WR, math.random() * 6.28}
	end
end

local function wrap(v, c)
	return c + ((v - c + WR) % (2 * WR)) - WR
end

-- The sky's gate: with the World's sky light on, whether the view's
-- column is open (looked at four times a second), eased over half a second
local function gate_update(dt)
	if not M.sky_light() then
		GATE.want = 1
	else
		GATE.t = GATE.t - dt
		local p = GATE.t <= 0 and view_pos()
		if p then
			GATE.t = 0.25
			GATE.want = open_sky(p) and 1 or 0
		end
	end
	if GATE.seen ~= GATE.want then
		M.wake(nil, "sky")
		local k = math.min(1, dt * 2)
		GATE.seen = math.abs(GATE.want - GATE.seen) < 0.01 and GATE.want or
				GATE.seen + (GATE.want - GATE.seen) * math.max(k, 0.05)
		env_light()
	end
end

-- The fade's step: the values on toward the target, the light with them
local function fade_update(dt)
	if FADE.dur <= 0 then
		return
	end
	M.wake(nil, "sky")
	FADE.t = FADE.t + dt
	local k = math.min(1, FADE.t / FADE.dur)
	for _, key in ipairs(FADE_KEYS) do
		FADE.cur[key] = FADE.from[key] + (FADE.to[key] - FADE.from[key]) * k
	end
	if k >= 0.5 and not FADE.half then
		FADE.half = true
		log:info(string.format("kit: weather: half way: clouds %.2f,"..
				" light %.2f", FADE.cur.cover, FADE.cur.light))
	end
	if k >= 1 then
		FADE.cur, FADE.dur = FADE.to, 0
	end
	env_light()
end

local function env_update(dt)
	lamps_update(dt)
	local d = env.d
	if not d then
		return
	end
	-- [KIT_SIDE_SCENERY] (4) the view's camera ortho or not: the dome off or on
	local vn, cam
	if O.camera then
		if M.view_camera then
			vn, cam = M.view_camera()
		else
			vn, cam = O.camera, O.camera:GetComponent("Camera")
		end
	end
	local ortho = cam ~= nil and cam.orthographic == true
	if ortho ~= (LIT.ortho or false) then
		LIT.ortho = ortho
		log:info("kit: sky: " .. (ortho and "the fog's colour (an ortho view)" or
				"the dome"))
		env_light()
	end
	-- [KIT_FORCE_CARTOON] the preference changed in the settings
	-- simplified: looked at once a second and in a still game's frames, not told
	LIT.pref_t = (LIT.pref_t or 0) - dt
	if LIT.pref_t <= 0 or M.was_still() then
		LIT.pref_t = 1
		if set_lighting(d.lighting) then
			fade_to(d, true)
			env_light()
		end
	end
	fade_update(dt)
	gate_update(dt)
	-- [KIT_STILL_FRAMES] The day by the clock: a still stretch is not in dt
	local now = buildat.get_time_us() / 1e6
	local real = math.min(10, now - (env.now or now))
	env.now = now
	if (tonumber(d.day_minutes) or 0) > 0 then
		env.h = (env.h + real / 60 / d.day_minutes * 24) % 24
		env.t = env.t + real
		if env.t >= 1 then
			env.t = 0
			env_light()
		end
		M.wake(1 - env.t, "sky")
	end
	-- What moves slowly is drawn ten times a second: the clouds' drift
	-- (under a pixel of a phone's a frame) where the view reaches over the
	-- horizon, and physical lighting's glints on water and leaves and its
	-- metering of the view.
	-- simplified: under physical whether or not there is water or a leaf
	local v = FADE.cur
	if M.physical() or v and v.wind > 0 and v.cover > 0 and cam and not ortho and
			math.deg(math.asin(math.max(-1, math.min(1, vn.worldDirection.y)))) +
			cam.fov / 2 > 0 then
		M.wake(0.1, "sky")
	end
	local p = camera_pos()
	if not p then
		return
	end
	env.check_t = env.check_t - dt
	if env.check_t <= 0 then
		env.check_t = 0.25
		local open, what = open_sky(p)
		if open ~= env.open then
			env.open = open
			log:info("kit: weather " .. (open and "under open sky" or
					"under cover: " .. what))
		end
	end
	-- [KIT_LIGHTING] the intensity scales the drops: a drizzle to a downpour
	local n = math.floor((WEATHER_LOOK[d.weather] and
			WEATHER_LOOK[d.weather].n or 0) * intensity_of(d) + 0.5)
	local kind = n > 0 and env.open and d.weather or nil
	if kind ~= weather.kind or (kind and n ~= weather.n) then
		if kind then
			weather_on(kind, p, n)
		else
			weather_off()
		end
	end
	local w = kind and WEATHER_LOOK[kind]
	if not w or not weather.set then
		return
	end
	M.wake(nil, "sky")
	for i = 0, weather.n - 1 do
		local q = weather.drops[i]
		q[4] = q[4] + dt
		q[1] = wrap(q[1] + math.sin(q[4]) * w.drift * dt, p.x)
		q[2] = wrap(q[2] - w.speed * dt, p.y)
		q[3] = wrap(q[3] + math.cos(q[4] * 0.7) * w.drift * dt, p.z)
		weather.set:GetBillboard(i).position = magic.Vector3(q[1], q[2],
				q[3])
	end
	weather.set:Commit()
end

buildat.sub_packet("kit:environment", function(data)
	local d = network.parse_json(data)
	if type(d) ~= "table" then
		return
	end
	if d.on ~= true then
		if env.d then
			log:info("kit: environment: none")
		end
		env.d = nil
		weather_off()
		env_restore()
		sky_dome(false)
		LIT.lamps = {}
		set_lighting("cartoon")
		FADE.cur, FADE.to, FADE.dur = nil, nil, 0
		return
	end
	local was = env.d and env.d.weather
	local first = env.d == nil
	env.d = d
	env.h = (tonumber(d.time) or 15) % 24
	LIT.lamps = type(d.lamps) == "table" and d.lamps or {}
	-- At once when the environment comes or the lighting changes, else
	-- faded
	fade_to(d, set_lighting(d.lighting) or first)
	env_light()
	log:info(string.format("kit: environment: from the %s, %s, %.1f o'clock,"..
			" sky %s, fog %s-%s, gravity %s, weather %s, season %s, ambient %s,"..
			" sun %s, latitude %s",
			tostring(d.from), tostring(d.entity), env.h, tostring(d.sky),
			tostring(d.fog_start), tostring(d.fog_end), tostring(d.gravity),
			tostring(d.weather), tostring(d.season), tostring(d.ambient),
			tostring(d.sun), tostring(d.latitude)))
	if d.weather ~= was then
		log:info("kit: weather " .. tostring(d.weather))
	end
end)
magic.SubscribeToEvent("Update", function(_, ev)
	env_update(ev:GetFloat("TimeStep"))
end)
-- [KIT_LIGHTING_FAST_SKY_FLAKE] A check's meter: "kit_meter <rate>" the
-- views' adaptation (a million: each frame metered as it is), none
-- sky_render's again. At 0.6 a second a shot after a big change (an
-- overcast's) was metered by how many frames the host drew in the wait.
-- A lighting change makes the paths anew, at sky_render's rate
magic.SubscribeToEvent("command_seq:kit_meter", function(_, data)
	local rate = tonumber(data:GetString("Param")) or (LIT.sky_render and
			LIT.sky_render.EXPOSURE.adapt_rate)
	if not rate then
		return
	end
	for _, view in pairs(LIT.views) do
		view.vp.renderPath:SetShaderParameter("AutoExposureAdaptRate", rate)
	end
	log:info("kit: meter adapting at " .. rate)
end)
end
-- vim: set noet ts=4 sw=4:
