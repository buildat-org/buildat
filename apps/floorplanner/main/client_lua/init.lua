-- Buildat: apps/floorplanner/main/client_lua/init.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
--
-- The floor planner's client: the join dialog, the replica of the document,
-- the chat, and the editor (editor.lua). doc/plan/floorplanner_plan.md is
-- the spec; the server (main.cpp) holds the document and checks everything.
local log = buildat.Logger("floorplanner")
local cereal = require("buildat/extension/cereal")
local magic = require("buildat/extension/urho3d")

local STYLE = magic.cache:GetResource("XMLFile", "ui_utils/res/style.xml")
magic.ui.root.defaultStyle = STYLE
-- Light enough to load again by itself when a phone's browser dropped it in
-- the background (src/client/web/index.html)
buildat.set_reload_on_return(true)

-- The wire types, the same as main.cpp's structs field for field
local ENTITY = {"object",
	{"id", "int32_t"},
	{"type", "string"},
	{"ints", {"unordered_map", "string", "int32_t"}},
	{"strs", {"unordered_map", "string", "string"}},
	{"lists", {"unordered_map", "string", {"array", "int32_t"}}},
}
local TEXT = {"object", {"text", "string"}}
-- The code is the setup code of a plan with no admin, or an invite code
-- for a new account ([FP_ACCESS])
local BATCH = {"object",
	{"seq", "int32_t"},
	{"ops", {"array", {"object", {"op", "byte"}, {"ent", ENTITY}}}},
}
local BATCH_RESULT = {"object",
	{"seq", "int32_t"},
	{"error", "string"},
	{"placeholders", {"unordered_map", "int32_t", "int32_t"}},
}
local CHANGES = {"object",
	{"seq", "int32_t"},
	{"sender", "int32_t"},
	{"ents", {"array", ENTITY}},
	{"deleted", {"array", "int32_t"}},
}

--
-- The replica
--
-- doc.ents[id] is what the server last said about each entity; nothing
-- here changes it but the server's packets. An edit is a batch sent with
-- doc.send(); the result comes back as fp:changes to everybody.
local doc = {
	ents = {},
	privs = {},
	-- Called with (changed_ids, deleted_ids) after every change
	listeners = {},
	-- How many batches doc.apply_sets put into the replica (no listener
	-- is told of those)
	applied = 0,
	-- seq -> {done = function(error, placeholders), kind, inverse}, for
	-- this client's own batches
	pending = {},
	next_seq = 1,
	-- What undoes each batch of this user's, newest last
	undo_stack = {},
	redo_stack = {},
	-- Each voxel volume's voxels: definition id -> {cell key -> palette
	-- entry}, and a count per definition that grows with every change
	voxels = {},
	voxel_version = {},
	-- Other users: peer -> {name, p (their presence), preview (entity id
	-- -> the fields their drag would give it)}
	others = {},
}
local UNDO_DEPTH = 200

-- [FP_TOUCH_EDIT] **The user's changes since editing began**, for the
-- shell's count and the "N edits made" said when editing ends: the steps
-- in the undo history between the plan as it was then and as it is. The
-- history is a line (the undo stack, then the redo stack); the undo
-- stack's height is where the plan is on it, edit_base where it was. An
-- undo or a redo moves along it (an undo of an edit older than editing is
-- a change too, its redo none); an edit made below edit_base cuts the line
-- there, so the steps from the start down to the cut (edit_extra) stay
-- counted and the cut is the new base. on_edit(entry, kind), the
-- editor's: an edit (kind nil), a redo or an undo is done; entry is what
-- undoes the edit (for an undo, what it undid, its text in said from
-- describe(entry), the editor's, taken before it was sent)
doc.edit_base, doc.edit_extra = 0, 0
function doc.edit_count()
	return doc.edit_extra + math.abs(#doc.undo_stack - doc.edit_base)
end
-- An edit about to go on the undo stack
local function edit_pushed()
	local c = #doc.undo_stack
	if c < doc.edit_base then
		doc.edit_extra = doc.edit_extra + doc.edit_base - c
		doc.edit_base = c
	end
end
-- An undo taken off the stack at height h that changed nothing (refused,
-- or all of it changed by someone else since): the line loses that step
local function undo_dropped(h)
	if doc.edit_base >= h then
		doc.edit_base = doc.edit_base - 1
	else
		doc.edit_extra = doc.edit_extra + 1
	end
end
-- A stack past UNDO_DEPTH loses its oldest
local function trim(stack)
	if #stack > UNDO_DEPTH then
		table.remove(stack, 1)
		if stack == doc.undo_stack then
			undo_dropped(1)
		end
	end
end
-- "N edits made" (n, or the count now), editing ending
local function said_edits(n)
	n = n or doc.edit_count()
	if n > 0 then
		doc.notice(n .. (n == 1 and " edit" or " edits") .. " made")
	end
end
-- (also: doc.notice's with_edit, {text, kind}, the edit's toast's second line)
local function edited(entry, kind, also)
	if doc.on_edit then
		local ok, err = pcall(doc.on_edit, entry, kind, also)
		if not ok then
			log:warning("fp edit line: " .. tostring(err))
		end
	end
end

function doc.can(priv)
	return doc.privs[priv] == true
end
-- Viewing or editing ([FP_VIEW_EDIT]): the server says which in fp:privs,
-- "edit" while editing and "can_edit" when the user's role would
function doc.set_editing(on)
	buildat.send_packet("fp:set_editing", cereal.binary_output({on = on and 1
			or 0}, {"object", {"on", "byte"}}))
end

-- [FP_MOVE_FAST] Each type's entities by id, made on the first call after
-- a change to which entities there are (doc.types_changed); a call gets
-- its own copy of the list
local by_type = nil
function doc.types_changed()
	by_type = nil
end
function doc.of_type(type)
	if not by_type then
		by_type = {}
		for _, e in pairs(doc.ents) do
			local l = by_type[e.type] or {}
			l[#l + 1] = e
			by_type[e.type] = l
		end
		for _, l in pairs(by_type) do
			table.sort(l, function(a, b) return a.id < b.id end)
		end
	end
	local out = {}
	for k, e in ipairs(by_type[type] or {}) do
		out[k] = e
	end
	return out
end

function doc.settings()
	return doc.of_type("settings")[1]
end

-- ops: {{op = "create"|"set"|"delete", ent = {id =, type =, ints =, ...}}}
-- A created entity takes a negative id, unique in the batch, which other ops
-- in it may refer to; done(error, placeholders) gets the real ids.
local OP_CODES = {create = 0, set = 1, delete = 2, restore = 3}
local LAYERED = {node = true, instance = true, image = true}
-- Undos and redos waiting for the edits in flight (doc.undo), and the
-- voxel edits in flight (doc.set_voxels)
local queued, voxel_pending = {}, {}
-- kind: nil for an edit, "undo" or "redo" for what undoes one. apply
-- ([FP_MOVE_FAST]): its sets put into the replica at once, as the server
-- will, so the change is shown without waiting for it (doc.apply_sets)
function doc.send(ops, done, kind, apply)
	-- ([FP_NOTICES] the electrical warnings before it, tool_electrical.lua)
	if doc.before_send then
		doc.before_send()
	end
	local seq = doc.next_seq
	doc.next_seq = seq + 1
	local wire = {}
	for i, op in ipairs(ops) do
		local e = op.ent
		local ints = e.ints or {}
		-- A new node, instance or picture is the current layout's
		-- ([FP_LAYOUTS]); walls and rooms are their nodes'
		if op.op == "create" and LAYERED[e.type] and not ints.layout then
			ints.layout = doc.layout or 0
		end
		wire[i] = {op = OP_CODES[op.op], ent = {id = e.id, type = e.type or "",
				ints = ints, strs = e.strs or {}, lists = e.lists or {}}}
	end
	doc.pending[seq] = {kind = kind, merge = doc.merge_tag, say = doc.say, also = doc.also,
			sent = buildat.get_time_us(), before = apply and doc.apply_sets(ops),
			done = done or function(err)
		if err ~= "" then
			doc.notice("Refused: " .. err, "error")
		end
	end}
	doc.merge_tag, doc.say, doc.also = nil, nil, nil
	if not kind then
		queued = {}
	end
	buildat.send_packet("fp:batch",
			cereal.binary_output({seq = seq, ops = wire}, BATCH))
end

-- A negative id for a new entity, unique for this session
local next_placeholder = -1
function doc.placeholder()
	next_placeholder = next_placeholder - 1
	return next_placeholder
end

-- [CLIENT_IDLE_FRAMES] Each packet is a frame (client/packet.lua); the
-- plan's have the editor give a few more (doc.woke, editor.lua's
-- M.want_frames) for what is placed on the frame after. Not others'
-- presence and previews: ten frames a second at most, one each.
local function sub_packet(name, f)
	buildat.sub_packet(name, function(data)
		doc.woke = true
		f(data)
	end)
end

local function notify(changed, deleted)
	for _, f in ipairs(doc.listeners) do
		f(changed, deleted)
	end
end

sub_packet("fp:snapshot", function(data)
	local ents = cereal.binary_input(data, {"array", ENTITY})
	doc.ents = {}
	doc.types_changed()
	local changed = {}
	for _, e in ipairs(ents) do
		doc.ents[e.id] = e
		changed[#changed + 1] = e.id
	end
	log:info("Snapshot: " .. #ents .. " entities")
	doc.joined()
	notify(changed, {})
end)

local function same(a, b)
	if type(a) ~= "table" then
		return a == b
	end
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

local function copy(t)
	local o = {}
	for k, v in pairs(t) do
		o[k] = type(v) == "table" and copy(v) or v
	end
	return o
end

local PARTS = {"ints", "strs", "lists"}
-- Whether two entities are the same, field for field
local function same_ent(a, b)
	if not a or not b or a.type ~= b.type then
		return false
	end
	for _, part in ipairs(PARTS) do
		for k, v in pairs(a[part]) do
			if not same(b[part][k], v) then
				return false
			end
		end
		for k in pairs(b[part]) do
			if a[part][k] == nil then
				return false
			end
		end
	end
	return true
end

-- [FP_MOVE_FAST] A batch's sets into the replica before the server has
-- them (doc.send's apply): id -> the entity as it was, for the undo's
-- inverse and to put back if the batch is refused. Nobody is notified;
-- the caller rebuilds what it shows. The server's echo of the same values
-- notifies nobody either (fp:changes).
-- simplified: a refusal puts back the entity as it was before this
-- batch, over a later local batch's change to it
function doc.apply_sets(ops)
	-- ([FP_FRAMING_VIEW] counted, for what is made of the replica: framing.lua)
	doc.applied = doc.applied + 1
	local before = {}
	for _, op in ipairs(ops) do
		local e = op.op == "set" and doc.ents[op.ent.id]
		if e then
			before[e.id] = before[e.id] or copy(e)
			for _, part in ipairs(PARTS) do
				for k, v in pairs(op.ent[part] or {}) do
					e[part][k] = type(v) == "table" and copy(v) or v
				end
			end
		end
	end
	return before
end

-- **Edits that are one undo step** (user, 2026-10-06: the movement keys'
-- moves during one selection): doc.merge_tag set before doc.send tags
-- that batch, and a batch's inverse whose tag is the undo stack's top's
-- goes into it. `older` is undone last, so its values stay and the newer
-- one's expected values replace its. Only sets merge; nil otherwise.
function doc.merge_inverse(older, newer)
	for _, op in ipairs(older) do
		if op.op ~= "set" then
			return nil
		end
	end
	local out, by_id = copy(older), {}
	for _, op in ipairs(out) do
		by_id[op.ent.id] = op
	end
	for _, op in ipairs(newer) do
		if op.op ~= "set" then
			return nil
		end
		local o = by_id[op.ent.id]
		if not o then
			o = copy(op)
			out[#out + 1] = o
			by_id[op.ent.id] = o
		else
			for _, part in ipairs({"ints", "strs", "lists"}) do
				for k, v in pairs(op.ent[part]) do
					if o.ent[part][k] == nil then
						o.ent[part][k] = v
					end
					o.expect[part][k] = op.expect[part][k]
				end
			end
		end
	end
	out.merge = older.merge
	return out
end

-- What undoes a batch, from what the server says it changed and the
-- replica before it: what it deleted is restored, what it made is
-- deleted, and each changed field is set back. `expect` is what a field
-- was left at, so an undo can skip one somebody else has changed since.
-- before: the entities as they were before a batch put into the replica
-- at once (doc.apply_sets)
local function inverse_of(c, before)
	local restores, sets, deletes = {}, {}, {}
	for _, e in ipairs(c.ents) do
		local old = before and before[e.id] or doc.ents[e.id]
		if not old then
			deletes[#deletes + 1] = {op = "delete", ent = {id = e.id}}
		else
			local ent = {id = e.id, ints = {}, strs = {}, lists = {}}
			local expect = {ints = {}, strs = {}, lists = {}}
			local any = false
			for _, part in ipairs({"ints", "strs", "lists"}) do
				for k, v in pairs(e[part]) do
					if not same(old[part][k], v) then
						ent[part][k] = old[part][k]
						expect[part][k] = v
						any = true
					end
				end
			end
			if any then
				sets[#sets + 1] = {op = "set", ent = ent, expect = expect}
			end
		end
	end
	for _, id in ipairs(c.deleted) do
		local old = doc.ents[id]
		if old then
			restores[#restores + 1] = {op = "restore", ent = copy(old)}
		end
	end
	local out = {}
	for _, list in ipairs({restores, sets, deletes}) do
		for _, op in ipairs(list) do
			out[#out + 1] = op
		end
	end
	return out
end

-- An undo or redo, less what has changed under it since: a field somebody
-- else has set is left as they set it
local function still_applies(ops)
	local out, skipped = {}, 0
	for _, op in ipairs(ops) do
		local cur = doc.ents[op.ent.id]
		if op.op == "restore" then
			if cur then
				skipped = skipped + 1
			else
				out[#out + 1] = op
			end
		elseif op.op == "delete" then
			if cur then
				out[#out + 1] = op
			end
		elseif cur then
			local ent = {id = op.ent.id, ints = {}, strs = {}, lists = {}}
			local any = false
			for _, part in ipairs({"ints", "strs", "lists"}) do
				for k, v in pairs(op.ent[part]) do
					if same(cur[part][k], op.expect[part][k]) then
						ent[part][k] = v
						any = true
					else
						skipped = skipped + 1
					end
				end
			end
			if any then
				out[#out + 1] = {op = "set", ent = ent}
			end
		end
	end
	return out, skipped
end

local function step(from, kind)
	local ops = table.remove(from)
	if not ops then
		doc.notice("Nothing to " .. kind, "error")
		return
	end
	local h = kind == "undo" and #from + 1
	if ops.voxels then
		-- Voxels set back, but not where somebody has set them since
		local sets, skipped = {}, 0
		local cur = doc.voxels[ops.def] or {}
		for key, v in pairs(ops.voxels) do
			if (cur[key] or 0) == ops.expect[key] then
				sets[key] = v
			else
				skipped = skipped + 1
			end
		end
		if skipped > 0 then
			doc.notice(skipped .. " voxels were changed by someone else and left as they are",
					"warn", next(sets) ~= nil)
		end
		if next(sets) then
			doc.set_voxels(ops.def, sets, kind, h)
		elseif h then
			undo_dropped(h)
		end
		return
	end
	local left, skipped = still_applies(ops)
	if skipped > 0 then
		doc.notice(skipped .. " were changed by someone else and left as they are", "warn",
				#left > 0)
	end
	if #left > 0 then
		-- (an undo named while what it deletes is still there; a name that
		-- fails loses no undo)
		if kind == "undo" and doc.describe then
			local ok, t = pcall(doc.describe, ops)
			ops.said = ok and t or nil
		end
		doc.send(left, nil, kind)
		doc.pending[doc.next_seq - 1].undid = ops
		doc.pending[doc.next_seq - 1].height = h
	elseif h then
		undo_dropped(h)
	end
end

-- **An undo or redo waits for the user's edits in flight** (user, web,
-- 2026-12-08: two quick drags, Ctrl+Z twice, the second did nothing): an
-- edit's inverse is on the stack only when its result is back, and what
-- an undo still changes is judged against the replica, which an undo
-- sent but not back has not changed yet. Run as the last one comes back
-- (the server answers every batch and voxel edit while in the plan;
-- fp:closed drops what is in flight); a new edit drops the queue.
local function drain()
	while #queued > 0 and not next(doc.pending) and not next(voxel_pending) do
		local kind = table.remove(queued, 1)
		step(kind == "undo" and doc.undo_stack or doc.redo_stack, kind)
	end
end
function doc.undo()
	queued[#queued + 1] = "undo"
	drain()
end

function doc.redo()
	queued[#queued + 1] = "redo"
	drain()
end

sub_packet("fp:changes", function(data)
	local c = cereal.binary_input(data, CHANGES)
	local own = c.seq >= 0 and doc.pending[c.seq]
	-- (for the listeners: this user's change or another's)
	doc.own_change = own and true or false
	if own then
		own.inverse = inverse_of(c, own.before)
		-- [FP_MOVE_FAST] The round trip, for a check's measures
		if doc.on_round_trip then
			doc.on_round_trip((buildat.get_time_us() - own.sent) / 1000)
		end
	end
	-- What the replica has already (doc.apply_sets) is no change
	local changed = {}
	for _, e in ipairs(c.ents) do
		if not same_ent(doc.ents[e.id], e) then
			changed[#changed + 1] = e.id
		end
		doc.ents[e.id] = e
	end
	for _, id in ipairs(c.deleted) do
		doc.ents[id] = nil
	end
	-- The lists hold the entities' tables, which these replaced
	doc.types_changed()
	if #changed > 0 or #c.deleted > 0 then
		notify(changed, c.deleted)
	end
	doc.own_change = false
end)

sub_packet("fp:batch_result", function(data)
	local r = cereal.binary_input(data, BATCH_RESULT)
	local p = doc.pending[r.seq]
	doc.pending[r.seq] = nil
	if not p then
		return
	end
	-- A refused batch that was shown at once is put back
	if r.error ~= "" and p.before and next(p.before) then
		local ids = {}
		for id, e in pairs(p.before) do
			if doc.ents[id] then
				doc.ents[id] = e
				ids[#ids + 1] = id
			end
		end
		doc.types_changed()
		notify(ids, {})
	end
	-- An edit is undone by its inverse; an undo is redone by its own, and
	-- a redo undone again
	if r.error == "" and p.inverse and #p.inverse > 0 then
		local stack = p.kind == "undo" and doc.redo_stack or doc.undo_stack
		local top = stack[#stack]
		-- (not into an entry from before editing began: the edit counts)
		local merged = p.merge and not p.kind and top and top.merge == p.merge
				and #stack > doc.edit_base and doc.merge_inverse(top, p.inverse)
		if merged then
			stack[#stack] = merged
		else
			if not p.kind then
				edit_pushed()
			end
			p.inverse.merge = not p.kind and p.merge or nil
			-- (doc.say's, the edit's name: "Split Kitchen in two")
			p.inverse.said = not p.kind and p.say or nil
			stack[#stack + 1] = p.inverse
		end
		trim(stack)
		if not p.kind then
			doc.redo_stack = {}
		end
		p.edited = p.kind == "undo" and p.undid or stack[#stack]
	elseif p.height then
		undo_dropped(p.height)
	end
	-- (before the callbacks: one that throws stalls no undo)
	drain()
	p.done(r.error, r.placeholders)
	if p.edited then
		edited(p.edited, p.kind, p.also)
	end
end)

-- The pictures the server has to trace over, by file name
doc.images = {}
sub_packet("fp:images", function(data)
	doc.images = cereal.binary_input(data, {"array", "string"})
	if doc.privs_changed then
		doc.privs_changed()
	end
end)

-- [FP_IMAGE_MATERIAL] The plan's image materials' pictures, file -> bytes,
-- as the server sends them at the join and after each upload (the editor
-- decodes each once, editor.lua's image_materials), and an upload's:
-- doc.upload_image(bytes, done), done(error, file, w, h, avg), answered in
-- order
doc.image_bytes = {}
local image_uploads = {}
sub_packet("fp:image_data", function(data)
	local r = cereal.binary_input(data, {"object", {"file", "string"},
			{"data", "string"}})
	doc.image_bytes[r.file] = r.data
	if doc.image_in then
		doc.image_in(r.file)
	end
end)
function doc.upload_image(bytes, done)
	-- (false for none: a nil would leave a hole the next answer skips)
	image_uploads[#image_uploads + 1] = done or false
	buildat.send_packet("fp:image", bytes)
end
-- [FP_FURNITURE_GLB] A GLB to the server, which reads it into a model
-- file of the plan's (main.cpp's on_model) and sends that as a picture:
-- doc.upload_model(bytes, done), done(error, file, tris, w, h, d), in order.
-- In pieces of 16 MiB ([FP_GLB_COMPAT]: a packet is at most 80 MiB), each
-- the total and its offset (u32 LE) before its bytes (main.cpp's on_model)
local model_uploads = {}
local function u32(v)
	return string.char(v % 256, math.floor(v / 256) % 256,
			math.floor(v / 65536) % 256, math.floor(v / 16777216) % 256)
end
function doc.upload_model(bytes, done)
	model_uploads[#model_uploads + 1] = done or false
	local PIECE = 16 * 1024 * 1024
	for at = 0, math.max(#bytes - 1, 0), PIECE do
		buildat.send_packet("fp:model", u32(#bytes) .. u32(at) ..
				bytes:sub(at + 1, at + PIECE))
	end
end
sub_packet("fp:model_result", function(data)
	local r = cereal.binary_input(data, {"object", {"error", "string"},
			{"file", "string"}, {"tris", "int32_t"}, {"w", "int32_t"},
			{"h", "int32_t"}, {"d", "int32_t"}})
	local done = table.remove(model_uploads, 1)
	if r.error ~= "" then
		doc.notice("Model refused: " .. r.error, "error")
	end
	if done then
		done(r.error, r.file, r.tris, r.w, r.h, r.d)
	end
end)
sub_packet("fp:image_result", function(data)
	local r = cereal.binary_input(data, {"object", {"error", "string"},
			{"file", "string"}, {"w", "int32_t"}, {"h", "int32_t"},
			{"avg", "int32_t"}})
	local done = table.remove(image_uploads, 1)
	if r.error ~= "" then
		doc.notice("Image refused: " .. r.error, "error")
	end
	if done then
		done(r.error, r.file, r.w, r.h, r.avg)
	end
end)

-- The admin's menus and the password change ([FP_ACCESS] 4): the
-- accounts, the open invites and the access settings, which the server
-- sends an admin at the join and after every change; what a request came to
local ADMIN = {"object", {"cmd", "string"}, {"name", "string"},
		{"arg", "string"}, {"on", "byte"}}
-- A plan's members ([FP_PLANS] 5): its owner, the groups it is shared
-- with ([FP_GROUPS]), and the accounts with a role in it
local MEMBERS = {"object", {"plan", "string"}, {"owner", "string"},
	{"groups", "string"},
	{"members", {"array", {"object", {"name", "string"}, {"role", "string"}}}},
}
doc.members = nil
function doc.plan_admin(cmd, name, arg)
	buildat.send_packet("fp:plan_admin", cereal.binary_output({cmd = cmd,
			name = name or "", arg = arg or "", on = 0}, ADMIN))
end
sub_packet("fp:members", function(data)
	doc.members = cereal.binary_input(data, MEMBERS)
	if doc.members_changed then
		doc.members_changed()
	end
end)
-- The server's accounts ([VANILLA_PUBLIC] 2): the join, and the admin's and
-- the user's own requests, are builtin/accounts'
local _, accounts_err, accounts = buildat.run_script_file("accounts/accounts.lua")
if type(accounts) ~= "table" then
	error("floorplanner: could not load accounts.lua: " .. tostring(accounts_err))
end
-- The editor's pause menu opens its Users and password pages
doc.accounts = accounts
-- The tutorial ([FP_TUTORIAL]), which goes on after a reload
do
	local _, terr, make = buildat.run_script_file("main/tutorial.lua")
	if type(make) ~= "function" then
		error("floorplanner: could not load tutorial.lua: " .. tostring(terr))
	end
	doc.tutorial = make(doc)
end
-- A plan members page's own requests' results
sub_packet("fp:admin_result", function(data)
	doc.admin_message = cereal.binary_input(data, TEXT).text
	if doc.members_changed then
		doc.members_changed()
	end
end)

sub_packet("fp:privs", function(data)
	local was = doc.privs.edit
	doc.privs = {}
	local list = cereal.binary_input(data, {"array", "string"})
	for _, p in ipairs(list) do
		doc.privs[p] = true
	end
	log:info("Privileges: " .. table.concat(list, " "))
	if doc.privs.edit and not was then
		doc.edit_base, doc.edit_extra = #doc.undo_stack, 0
	elseif was and not doc.privs.edit then
		said_edits()
	end
	-- A check's edit, once: editing on, then one palette entry made
	-- ([FP_ABUSE]'s check)
	if buildat.get_env("BUILDAT_FP_EDIT") and not doc.edit_script_done then
		if doc.privs.edit then
			doc.edit_script_done = true
			doc.send({{op = "create", ent = {id = doc.placeholder(),
					type = "palette"}}}, function(err)
				log:info("Scripted edit: " .. (err == "" and "done" or err))
			end)
		elseif doc.privs.can_edit then
			doc.set_editing(true)
		end
	end
	if doc.privs_changed then
		doc.privs_changed()
	end
end)

--
-- Voxels
--
local VOXELS = {"object", {"seq", "int32_t"}, {"def", "int32_t"},
	{"sets", {"unordered_map", "int32_t", "int32_t"}}}
-- The same bytes written as pairs: cereal.binary_output cannot write a map
-- with number keys, since tracing one turns the key into a string in place
-- (lua_tostring in src/lua_bindings/cereal.cpp), which breaks lua_next
local VOXELS_OUT = {"object", {"seq", "int32_t"}, {"def", "int32_t"},
	{"sets", {"array", {"object", {"k", "int32_t"}, {"v", "int32_t"}}}}}
local VOXELS_RESULT = {"object", {"seq", "int32_t"}, {"error", "string"}}

-- A cell of a volume as one number: x, y and z from -128 to 127
function doc.voxel_key(x, y, z)
	return (x + 128) + (y + 128) * 256 + (z + 128) * 65536
end

function doc.voxel_cell(key)
	return key % 256 - 128, math.floor(key / 256) % 256 - 128,
			math.floor(key / 65536) - 128
end

-- sets: cell key -> palette entry, 0 to empty the cell. Undone like a
-- batch: what the cells held before, back. height: an undo's (step()).
function doc.set_voxels(def, sets, kind, height)
	local seq = doc.next_seq
	doc.next_seq = seq + 1
	local cur = doc.voxels[def] or {}
	local inverse, expect = {}, {}
	for key, v in pairs(sets) do
		inverse[key] = cur[key] or 0
		expect[key] = v
	end
	if not kind then
		queued = {}
	end
	voxel_pending[seq] = {kind = kind, height = height, also = doc.also, undo = {voxels =
			inverse, def = def, expect = expect}}
	doc.also = nil
	local pairs_ = {}
	for key, v in pairs(sets) do
		pairs_[#pairs_ + 1] = {k = key, v = v}
	end
	buildat.send_packet("fp:voxels", cereal.binary_output({seq = seq,
			def = def, sets = pairs_}, VOXELS_OUT))
end

sub_packet("fp:voxels", function(data)
	local v = cereal.binary_input(data, VOXELS)
	local vox = doc.voxels[v.def] or {}
	doc.voxels[v.def] = vox
	for key, m in pairs(v.sets) do
		vox[key] = m ~= 0 and m or nil
	end
	doc.voxel_version[v.def] = (doc.voxel_version[v.def] or 0) + 1
	if doc.voxels_changed then
		doc.voxels_changed(v.def)
	end
end)

sub_packet("fp:voxels_result", function(data)
	local r = cereal.binary_input(data, VOXELS_RESULT)
	local p = voxel_pending[r.seq]
	voxel_pending[r.seq] = nil
	if not p then
		return
	end
	if r.error ~= "" then
		doc.notice("Refused: " .. r.error, "error")
		if p.height then
			undo_dropped(p.height)
		end
		drain()
		return
	end
	local stack = p.kind == "undo" and doc.redo_stack or doc.undo_stack
	if not p.kind then
		edit_pushed()
	end
	stack[#stack + 1] = p.undo
	trim(stack)
	if not p.kind then
		doc.redo_stack = {}
	end
	drain()
	edited(p.undo, p.kind, p.also)
end)

--
-- Drag locks, previews and presence
--
local LOCK = {"object", {"seq", "int32_t"}, {"ids", {"array", "int32_t"}}}
local LOCK_RESULT = {"object", {"seq", "int32_t"}, {"error", "string"}}
local PREVIEW = {"object", {"peer", "int32_t"}, {"ents", {"array", ENTITY}}}
local PRESENCE = {"object",
	{"view", "byte"},
	{"cx", "int32_t"}, {"cz", "int32_t"},
	{"px", "int32_t"}, {"py", "int32_t"}, {"pz", "int32_t"},
	{"yaw", "int32_t"}, {"pitch", "int32_t"},
	{"sel", {"array", "int32_t"}},
}
local PRESENCE_OUT = {"object", {"peer", "int32_t"}, {"name", "string"},
	{"p", PRESENCE}}

-- A drag takes the lock on what it moves; refused(why) when somebody else
-- holds it
local lock_waiting = {}
function doc.lock(ids, refused)
	local seq = doc.next_seq
	doc.next_seq = seq + 1
	lock_waiting[seq] = refused
	buildat.send_packet("fp:lock", cereal.binary_output({seq = seq, ids = ids},
			LOCK))
end

function doc.unlock()
	buildat.send_packet("fp:unlock", "")
end

sub_packet("fp:lock_result", function(data)
	local r = cereal.binary_input(data, LOCK_RESULT)
	local refused = lock_waiting[r.seq]
	lock_waiting[r.seq] = nil
	if refused and r.error ~= "" then
		refused(r.error)
	end
end)

-- ents: {{id =, ints = {...}}}, what a drag would make of them
function doc.preview(ents)
	local wire = {}
	for i, e in ipairs(ents) do
		wire[i] = {id = e.id, type = "", ints = e.ints, strs = {}, lists = {}}
	end
	buildat.send_packet("fp:preview", cereal.binary_output(wire,
			{"array", ENTITY}))
end

local function other(peer)
	doc.others[peer] = doc.others[peer] or {preview = {}}
	return doc.others[peer]
end

buildat.sub_packet("fp:preview", function(data)
	local p = cereal.binary_input(data, PREVIEW)
	local o = other(p.peer)
	o.preview = {}
	for _, e in ipairs(p.ents) do
		o.preview[e.id] = e.ints
	end
	if doc.others_changed then
		doc.others_changed(true)
	end
end, 0.1)

-- The fields entity id would have if the others' drags landed now, or nil
function doc.previewed(id)
	for _, o in pairs(doc.others) do
		if o.preview[id] then
			return o.preview[id]
		end
	end
	return nil
end

-- Only when it changed: each is a frame for every other editor; the
-- server keeps the last for those who enter after, and forgets it when
-- this user enters a plan (fp:entered sends it again)
-- ([CLIENT_IDLE_FRAMES])
local presence_sent = nil
function doc.send_presence(p)
	local data = cereal.binary_output(p, PRESENCE)
	if data == presence_sent then
		return
	end
	presence_sent = data
	buildat.send_packet("fp:presence", data)
end

buildat.sub_packet("fp:presence", function(data)
	local r = cereal.binary_input(data, PRESENCE_OUT)
	local o = other(r.peer)
	o.name, o.p = r.name, r.p
end, 0.1)

sub_packet("fp:gone", function(data)
	local peer = cereal.binary_input(data, {"object", {"peer", "int32_t"}}).peer
	doc.others[peer] = nil
	if doc.others_changed then
		doc.others_changed()
	end
end)

--
-- Messages: the chat's lines, and the notices the client gives itself
-- while the editor is not up (its own are toasts, notices.lua)
--
local MSG_LINES = 8
local MSG_SECONDS = 20
local messages = {}
local msg_text = magic.ui.root:CreateChild("Text")
msg_text:SetFont(magic.cache:GetResource("Font", buildat.font_sans), 14)
msg_text.horizontalAlignment = magic.HA_LEFT
msg_text.verticalAlignment = magic.VA_BOTTOM
msg_text:SetPosition(10, -44)
msg_text:SetTextEffect(magic.TE_SHADOW)
msg_text.priority = 100
-- (put in the touch mode's world, the editor's shell.lua)
doc.msg_text = msg_text

local function redraw_messages()
	local now = buildat.get_time_us()
	local keep = {}
	for _, m in ipairs(messages) do
		if now - m.t < MSG_SECONDS * 1000000 then
			keep[#keep + 1] = m
		end
	end
	while #keep > MSG_LINES do
		table.remove(keep, 1)
	end
	messages = keep
	-- (the oldest's going, [CLIENT_IDLE_FRAMES])
	if keep[1] then
		buildat.redraw(keep[1].t + MSG_SECONDS * 1000000)
	end
	local lines = {}
	for _, m in ipairs(messages) do
		lines[#lines + 1] = m.text
	end
	local text = table.concat(lines, "\n")
	if text ~= msg_text.text then
		msg_text:SetText(text)
	end
end

-- A line over the editor for a while
local function show_message(text)
	messages[#messages + 1] = {text = text, t = buildat.get_time_us()}
	redraw_messages()
end

-- kind ([FP_NOTICES]): "error" (refused, failed), "warn", "agent" (the
-- user's agent's) or nil; with_edit: the toast's second line of the edit
-- sent next (notices.lua)
function doc.notice(text, kind, with_edit)
	log:info(text)
	if with_edit then
		-- simplified: lost from the toasts (kept in the chat console) when
		-- the edit is refused or changes nothing
		doc.also = {text, kind or "info"}
	elseif not (doc.toast and doc.toast(text, kind)) then
		show_message(text)
	end
	-- The chat console's too ([CHAT_CONSOLE]), which the pause menu opens
	accounts.chat_add(text, "plan")
end

-- **The chat by group** ([FP_GROUP_CHAT]): the plan's own chat, "This
-- plan", and one for each group the user is in. What is sent goes to the
-- one the chat page has picked; over the editor show the plan's lines
-- and the picked group's.
accounts.chat_channels = function()
	local list = {{key = "plan", label = "This plan"}}
	for _, g in ipairs(doc.groups and doc.groups.groups or {}) do
		list[#list + 1] = {key = "g" .. g.id, label = g.name}
	end
	return list
end
local GROUP_CHAT = {"object", {"group", "int32_t"}, {"text", "string"},
		{"old", "byte"}}
accounts.chat_send = function(text, key)
	local group = key and tonumber(key:match("^g(%d+)$"))
	if group then
		buildat.send_packet("fp:group_chat", cereal.binary_output({
				group = group, text = text, old = 0}, GROUP_CHAT))
	else
		buildat.send_packet("fp:chat", cereal.binary_output({text = text},
				TEXT))
	end
end

sub_packet("fp:chat", function(data)
	local text = cereal.binary_input(data, TEXT).text
	log:info(text)
	show_message(text)
	accounts.chat_add(text, "plan")
end)

sub_packet("fp:group_chat", function(data)
	local c = cereal.binary_input(data, GROUP_CHAT)
	local key = "g" .. c.group
	log:info("group " .. c.group .. ": " .. c.text)
	accounts.chat_add(c.text, key, c.old == 1)
	if c.old ~= 1 and accounts.chat_shown() == key then
		show_message(c.text)
	end
end)


local chat_input = nil

-- True while a text field has the keyboard, so the editor leaves keys alone
function doc.typing()
	local f = magic.ui.focusElement
	return f ~= nil and f:GetTypeName() == "LineEdit"
end

local function close_chat()
	if chat_input then
		chat_input:Remove()
		chat_input = nil
		magic.ui:SetFocusElement(nil)
	end
end

local function open_chat(initial)
	if chat_input then
		return
	end
	chat_input = magic.ui.root:CreateChild("LineEdit")
	if editor then
		editor.panel.track(chat_input)
	end
	chat_input.textCopyable = true
	chat_input.textSelectable = true
	chat_input:SetStyleAuto()
	chat_input.horizontalAlignment = magic.HA_LEFT
	chat_input.verticalAlignment = magic.VA_BOTTOM
	chat_input.size = magic.IntVector2(
			math.min(560, magic.ui.root.width - 20), 26)
	chat_input:SetPosition(10, -10)
	chat_input:SetText(initial or "")
	chat_input:SetFocus(true)
	magic.SubscribeToEvent(chat_input, "TextFinished", function(self)
		local text = chat_input:GetText()
		close_chat()
		if text ~= "" then
			accounts.chat_send(text, accounts.chat_shown())
		end
	end)
end

--
-- The join dialog
--
local login_window = nil
-- A window of the plans pages: `width` wide, or the
-- screen's width less a margin on a narrow one, a phone's ([FP_TOUCH] 2),
-- and its texts wrap to it
local function page_window(width)
	-- Not a groups page or the plans, until one says it is
	doc.groups_page = nil
	doc.on_plans = false
	return accounts.page_window(width)
end

local page_text = accounts.page_text

-- The plans ([FP_PLANS] 4): after the join, the ones this user may read,
-- to open one or make a new one, which is theirs
-- ([FP_PLAN_LIST] age: seconds since its last edit, -1 not known; star: 0
-- none, a guest's, 1 off, 2 a favourite)
local PLAN_ROWS = {"array", {"object", {"name", "string"}, {"owner", "string"},
		{"role", "string"}, {"here", "int32_t"}, {"age", "int32_t"},
		{"star", "byte"}}}
doc.plans = {}
local auto_plan_done = false

-- **A space in a typed name is an underscore** (user, 2026-10-01): a name
-- can be written naturally, and the plan's directory still has none. The
-- ends are trimmed, and a run of spaces is one _.
local function plan_name(text)
	return (text:match("^%s*(.-)%s*$"):gsub("%s+", "_"))
end

local function open_plan(name, create)
	buildat.send_packet("fp:open", cereal.binary_output(
			{name = plan_name(name), create = create and 1 or 0},
			{"object", {"name", "string"}, {"create", "byte"}}))
end

-- **A plan's backups** ([FP_BACKUPS]): the list, for anyone who reads the
-- plan, and one opened to look at, a plan everyone in only reads; Copy
-- this plan keeps it. doc.backup is {of, label} while in one.
local BACKUPS = {"object", {"plan", "string"}, {"rows", {"array",
	{"object", {"id", "string"}, {"label", "string"}}}}}
doc.backups = nil
function doc.request_backups()
	doc.backups = nil
	buildat.send_packet("fp:backups", "")
end
-- **The branch point** ([FP_GHOST]): what it is ("" with none), and
-- with the plan's ghost setting on its entities by id, else nil; set,
-- imported from another plan or removed by an editor
local GHOST = {"object", {"info", "string"}, {"ents", {"array", ENTITY}}}
doc.ghost_info, doc.ghost, doc.ghost_gen = "", nil, 0
sub_packet("fp:ghost", function(data)
	local g = cereal.binary_input(data, GHOST)
	doc.ghost_info = g.info
	doc.ghost = nil
	for _, e in ipairs(g.ents) do
		doc.ghost = doc.ghost or {}
		doc.ghost[e.id] = e
	end
	doc.ghost_gen = doc.ghost_gen + 1
	if doc.ghost_changed then
		doc.ghost_changed()
	end
end)
function doc.branch_point(cmd, arg)
	buildat.send_packet("fp:branch_point", cereal.binary_output(
			{cmd = cmd, arg = arg or ""},
			{"object", {"cmd", "string"}, {"arg", "string"}}))
end
sub_packet("fp:backups", function(data)
	doc.backups = cereal.binary_input(data, BACKUPS)
	if doc.backups_changed then
		doc.backups_changed()
	end
end)
function doc.open_backup(id)
	buildat.send_packet("fp:open_backup", cereal.binary_output({text = id},
			TEXT))
end
sub_packet("fp:backup", function(data)
	doc.backup = cereal.binary_input(data, {"object", {"of", "string"},
			{"label", "string"}, {"restore", "byte"}})
end)
-- The backup looked at put back as the plan it is of, for one who may
-- edit that; everyone in the plan gets it again
function doc.restore_backup()
	buildat.send_packet("fp:restore_backup", "")
end
-- Out of a backup, into the plan it is of
function doc.open_plan(name)
	open_plan(name, false)
end

local ROLE_TEXT = {admin = "admin", owner = "yours", editor = "can edit",
		viewer = "can read"}

-- **The plan list** ([FP_PLAN_LIST]). What was typed in its field, the
-- filter: kept over the page drawn again, as it is whenever someone opens
-- a plan and the list comes again
local plan_filter = ""
-- And the list shown, whose scroll the next one keeps
local plan_list = nil
local ROW_H = 30
local STAR = magic.cache:GetResource("Texture2D", "main/star.png")
local AMBER, GREY = magic.Color(1.0, 0.75, 0.2), magic.Color(0.45, 0.45, 0.45)
local DIM = magic.Color(0.7, 0.7, 0.7)

-- An edit's age as people say it
local function age_text(s)
	if s < 0 then
		return ""
	elseif s < 60 then
		return "just now"
	elseif s < 3600 then
		return math.floor(s / 60) .. " min ago"
	elseif s < 86400 then
		return math.floor(s / 3600) .. " h ago"
	elseif s < 86400 * 365 then
		return math.floor(s / 86400) .. " d ago"
	end
	return math.floor(s / (86400 * 365)) .. " y ago"
end

-- The plan opened last, then the favourites, then the rest; each part by
-- the last edit, the newest first (one never timed last), then in the
-- server's order: by name, a number in it by its value
local function plans_in_order()
	local last = buildat.storage_read("last_plan")
	local rows, at = {}, {}
	for i, p in ipairs(doc.plans) do
		rows[i], at[p] = p, i
	end
	local function part(p)
		return p.name == last and 0 or p.star == 2 and 1 or 2
	end
	local function age(p)
		return p.age < 0 and math.huge or p.age
	end
	table.sort(rows, function(a, b)
		if part(a) ~= part(b) then
			return part(a) < part(b)
		elseif age(a) ~= age(b) then
			return age(a) < age(b)
		end
		return at[a] < at[b]
	end)
	return rows
end

-- A row's columns' room: its inside less the paddings and the star
local function row_rest(width)
	return width - 12 - (ROW_H + 6)
end

-- A row: a click opens the plan, one on its star (an account's, not a
-- guest's) makes it a favourite or no longer. `width` the row's inside;
-- `wide` columns, else the name over the rest. Returns the row and its
-- name's cell
local function plan_row(list, p, width, wide)
	local row = list:CreateChild("Button")
	row:SetStyleAuto()
	row:SetName("plan " .. p.name)
	row:SetLayout(magic.LM_HORIZONTAL, 6, magic.IntRect(8, 0, 4, 0))
	row:SetFixedSize(width, wide and ROW_H or ROW_H * 2 - 4)
	local function cell(parent, s, w, color)
		local c = parent:CreateChild("UIElement")
		c:SetFixedWidth(w)
		c.clipChildren = true
		local t = c:CreateChild("Text")
		t:SetStyleAuto()
		t:SetText(s)
		t:SetAlignment(magic.HA_LEFT, magic.VA_CENTER)
		if color then
			t:SetColor(color)
		end
		return c
	end
	local role = (ROLE_TEXT[p.role] or p.role) .. (p.owner ~= "" and
			p.role ~= "owner" and ", " .. p.owner .. "'s" or "")
	local here = p.here > 0 and p.here .. " here" or ""
	local rest = row_rest(width)
	local name
	if wide then
		name = cell(row, p.name, math.floor(rest * 0.46))
		cell(row, role, math.floor(rest * 0.26), DIM)
		cell(row, here, math.floor(rest * 0.1), DIM)
		cell(row, age_text(p.age), math.floor(rest * 0.18) - 18, DIM)
	else
		local col = row:CreateChild("UIElement")
		-- (each line a cell as high as a wide row's: in a lower one the
		-- clip took an underscore's stroke)
		col:SetLayout(magic.LM_VERTICAL, 0, magic.IntRect(0, 0, 0, 0))
		name = cell(col, p.name, rest)
		local more = {role}
		for _, s in ipairs({here, age_text(p.age)}) do
			if s ~= "" then
				more[#more + 1] = s
			end
		end
		cell(col, table.concat(more, ", "), rest, DIM)
	end
	if p.star > 0 then
		local b = row:CreateChild("Button")
		b:SetStyleAuto()
		b:SetName("star " .. p.name)
		b:SetFixedSize(ROW_H - 4, ROW_H - 4)
		b:SetAlignment(magic.HA_LEFT, magic.VA_CENTER)
		local s = b:CreateChild("BorderImage")
		s.texture = STAR
		s.blendMode = magic.BLEND_ALPHA
		s:SetFixedSize(ROW_H - 12, ROW_H - 12)
		s:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
		s.color = p.star == 2 and AMBER or GREY
		magic.SubscribeToEvent(b, "Released", function()
			log:info("Plan star clicked: " .. p.name)
			buildat.send_packet("fp:favourite", cereal.binary_output(
					{text = p.name}, TEXT))
		end)
	end
	magic.SubscribeToEvent(row, "Released", function()
		open_plan(p.name, false)
	end)
	return row, name
end

local show_plans
local in_picker_menu = false

-- **The menu without a plan** (user, 2026-10-02): what needs no plan
-- open -- the chat, the server's accounts and Starport page, the user's
-- own account -- from the plan picker. A plan's view settings (client
-- settings, keys, viewports) are the editor's, in the plan's menu.
local picker_menu
picker_menu = function()
	if login_window then
		login_window:Remove()
	end
	in_picker_menu = true
	local w = page_window(420)
	login_window = w
	log:info("The plan picker's menu shown")
	page_text(w, "Floor planner")
	local function page(open)
		return function()
			login_window:Remove()
			login_window = nil
			open(function() picker_menu() end)
		end
	end
	local b = accounts.page_button
	b(w, "Back to the plans", function() show_plans() end)
	b(w, "Chat...", page(accounts.chat_page))
	-- My account... local or not ([ACCOUNT_BUTTON]); Accounts... is reached
	-- through it now (account_page's own button)
	b(w, "My account...", page(accounts.account_page))
	if not doc.is_local then
		b(w, "Report this server...", function()
			require("buildat/extension/starport").open_report_here()
		end)
	end
	if buildat.get_env("BUILDAT_PAGE_HTTPS") == nil then
		b(w, "Leave to the launcher", function() buildat.leave() end)
		b(w, "Quit", function() buildat.quit() end)
	elseif not doc.is_local then
		b(w, "Log out", accounts.logout)
	end
end

show_plans = function(message)
	in_picker_menu = false
	-- (only while it is the page up: another page's window took its place)
	local scrolled = doc.on_plans and plan_list and plan_list.viewPosition.y
	if login_window then
		login_window:Remove()
	end
	local w = page_window(640)
	login_window = w
	local function text(t, color)
		page_text(w, t, color)
	end
	local function button(t, f)
		accounts.page_button(w, t, f)
	end
	doc.on_plans = true
	log:info("Plan picker: " .. #doc.plans .. " plans")
	text("Floor planner: open a plan")
	if message and message ~= "" then
		text(message, magic.Color(1.0, 0.4, 0.4))
	end
	-- The invites to a group ([FP_GROUPS]), here rather than in a dialog
	-- that the page, drawn again, would cover
	for _, inv in ipairs(doc.groups and doc.groups.invites or {}) do
		log:info("Invited to the group " .. inv.name .. " by " .. inv.by)
		text(inv.by .. " invites you to the group \"" .. inv.name .. "\"",
				magic.Color(1.0, 0.8, 0.4))
		local r = w:CreateChild("UIElement")
		r:SetLayout(magic.LM_HORIZONTAL, 6, magic.IntRect(0, 0, 0, 0))
		-- [FP_ABUSE] 2: the block on a row of its own, under the two
		local r2 = w:CreateChild("UIElement")
		r2:SetLayout(magic.LM_HORIZONTAL, 6, magic.IntRect(0, 0, 0, 0))
		for i, a in ipairs({{"Accept", "accept"}, {"Decline", "decline"},
				{"No invites from this group", "block"}}) do
			local b = (i < 3 and r or r2):CreateChild("Button")
			b:SetStyleAuto()
			b.minHeight = 28
			local bt = b:CreateChild("Text")
			bt:SetStyleAuto()
			bt:SetText(a[1])
			bt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
			magic.SubscribeToEvent(b, "Released", function()
				doc.group_cmd(a[2], inv.id)
			end)
		end
	end
	-- [FP_PLAN_LIST] 6: the field filters the list as it is typed, and Enter
	-- or New plan makes a plan of its name
	text("Find a plan, or name a new one:")
	local top = w:CreateChild("UIElement")
	top:SetLayout(magic.LM_HORIZONTAL, 6, magic.IntRect(0, 0, 0, 0))
	local e = top:CreateChild("LineEdit")
	e:SetStyleAuto()
	e.minHeight = 26
	e.textSelectable = true
	e:SetText(plan_filter)
	local function create()
		local n = e:GetText()
		if n ~= "" then
			open_plan(n, true)
		end
	end
	magic.SubscribeToEvent(e, "TextFinished", create)
	accounts.page_button(top, "New plan", create)
	-- 4: a row a plan in a list that scrolls (world_menu's ListView: the
	-- wheel, its bar, a finger), its columns where the page is wide enough,
	-- else the name over the rest
	local list = w:CreateChild("ListView")
	list:SetStyleAuto()
	-- The page's inside less the list's bar and borders
	local inner = w.width - 32 - list.verticalScrollBar.width - 8
	local wide = inner >= 460
	local rows = plans_in_order()
	-- [FP_PLAN_LIST_LONG_NAME]: a row whose name is wider than the wide
	-- row's name column takes the two lines; each row's height kept for
	-- the list's. (The text's own width its minWidth: the page's layout
	-- stretches its width)
	local row_wide, heights = {}, {}
	if wide then
		local probe = w:CreateChild("Text")
		probe:SetStyleAuto()
		local name_w = math.floor(row_rest(inner) * 0.46)
		for _, p in ipairs(rows) do
			probe:SetText(p.name)
			row_wide[p] = probe.minWidth <= name_w
		end
		probe:Remove()
	end
	for i, p in ipairs(rows) do
		heights[i] = row_wide[p] and ROW_H or ROW_H * 2 - 4
	end
	-- (`first`: the rows built logged, for a check, not each typed letter's)
	local function fill(first)
		list:RemoveAllItems()
		local want = plan_name(plan_filter):lower()
		local shown = {}
		for _, p in ipairs(rows) do
			if p.name:lower():find(want, 1, true) then
				shown[#shown + 1] = p
				local row, c = plan_row(list, p, inner, row_wide[p])
				list:AddItem(row)
				if first then
					log:info("Plan row " .. p.name .. ": h " .. row.height ..
							", its name " .. c:GetChild(0).minWidth .. " px in " ..
							c.width)
				end
			end
		end
		-- What a check reads: the rows in order, a favourite starred
		local names = {}
		for i, p in ipairs(shown) do
			names[i] = (p.star == 2 and "*" or "") .. p.name
		end
		log:info("Plan list (\"" .. plan_filter .. "\"): " .. #shown .. " of " ..
				#rows .. ": " .. table.concat(names, ", "))
		return #shown
	end
	local n = fill(true)
	list:SetFixedHeight(0)
	local empty = page_text(w, #rows == 0 and "There are no plans yet" or
			"No plan has that in its name")
	empty.visible = n == 0
	magic.SubscribeToEvent(e, "TextChanged", function()
		plan_filter = e:GetText()
		n = fill()
		empty.visible = n == 0
	end)
	button("Import a plan...", function() doc.show_import() end)
	button("Groups...", function() doc.show_groups() end)
	-- The basics, step by step ([FP_TUTORIAL])
	button("Tutorial", function() doc.tutorial.start() end)
	button("Menu...", picker_menu)
	-- The list as high as its rows, up to the screen's room beside the
	-- page's other lines, three rows at least.
	-- simplified: measured once; a window resized meanwhile keeps it
	local room = magic.ui.root.height - (w.height - list.height) - 16
	local three, all = 0, 0
	for i, h in ipairs(heights) do
		all = all + h
		three = i <= 3 and all or three
	end
	list:SetFixedHeight(math.max(three + 8, math.min(room, all + 8)))
	list.visible = #rows > 0
	if scrolled then
		list.viewPosition = magic.IntVector2(0, scrolled)
	end
	plan_list = list
	e:SetFocus(true)
end

-- **A plan from a file** ([FP_EXPORT] 3): on the web the browser's file
-- picker; on native the client's list of <user>/exports, where an export
-- goes. Then a name for it, which a new plan of this user's gets.
local IMPORT = {"object", {"name", "string"}, {"file", "string"}}
local picking = false

local function page(title)
	if login_window then
		login_window:Remove()
	end
	local w = page_window(420)
	login_window = w
	local function text(t, color)
		page_text(w, t, color)
	end
	local function button(t, f)
		accounts.page_button(w, t, f)
	end
	text(title)
	return w, text, button
end

-- The file being imported, for its page again when the server refuses
local importing = nil

local function import_as(file_name, data, message)
	importing = {file_name, data}
	local w, text, button = page("Import " .. file_name .. " as a new plan:")
	if message then
		text(message, magic.Color(1.0, 0.4, 0.4))
	end
	-- The file's name as a plan's: letters, digits, _ and -
	local name = file_name:gsub("%.fpplan$", ""):gsub("[^%w_%-]", "_")
			:gsub("^_+", ""):sub(1, 40)
	local e = w:CreateChild("LineEdit")
	e:SetStyleAuto()
	e.minHeight = 26
	e.textSelectable = true
	e:SetText(name ~= "" and name or "imported")
	local function go()
		local n = plan_name(e:GetText())
		if n == "" then
			return
		end
		text("Sending " .. math.floor(#data / 1024 + 0.5) .. " KiB...")
		buildat.send_packet("fp:import", cereal.binary_output(
				{name = n, file = data}, IMPORT))
	end
	magic.SubscribeToEvent(e, "TextFinished", go)
	button("Import", go)
	button("Back", function()
		importing = nil
		show_plans()
	end)
	e:SetFocus(true)
end

function doc.show_import(message)
	local _, text, button = page("Import a plan from a file (.fpplan)")
	if message then
		text(message, magic.Color(1.0, 0.4, 0.4))
	end
	-- The browser's picker, or on native the client's list of
	-- <user>/exports, where "Export this plan" puts them
	button("Choose a file...", function()
		picking = buildat.pick_file(".fpplan")
	end)
	button("Back", function() show_plans() end)
end

-- **Groups** ([FP_GROUPS]; user, 2026-10-07): a user's groups, their
-- members and the plans shared into them, the invites to the user, and
-- what the user's plans take of their storage. The server sends it at
-- the join and after every change; a group's admins invite, remove and
-- make admins, and any member shares their own plans into it.
local GROUPS = {"object",
	{"groups", {"array", {"object", {"id", "int32_t"}, {"name", "string"},
		{"role", "string"},
		{"members", {"unordered_map", "string", "string"}},
		{"invites", {"array", "string"}},
		{"shares", {"array", {"object", {"plan", "string"},
			{"rest", {"object", {"owner", "string"}, {"role", "string"}}}}}},
		-- [FP_ABUSE] 1: whether the group is trusted, and who in it is not
		{"trusted", "byte"}, {"untrusted", {"array", "string"}},
	}}},
	{"invites", {"array", {"object", {"id", "int32_t"}, {"name", "string"},
		{"by", "string"}}}},
	{"own_plans", {"array", "string"}},
	{"used_kib", "int32_t"}, {"limit_kib", "int32_t"},
}
local GROUP_REQUEST = {"object", {"cmd", "string"}, {"group", "int32_t"},
		{"name", "string"}, {"arg", "string"}}
doc.groups = nil
doc.groups_page = nil -- the open groups page's redraw
local group_message = nil
local invites_asked = {}

local function group_cmd(cmd, group, name, arg)
	buildat.send_packet("fp:group", cereal.binary_output({cmd = cmd,
			group = group or 0, name = name or "", arg = arg or ""},
			GROUP_REQUEST))
end
doc.group_cmd = group_cmd

-- An invite asks at once: in a plan by a dialog, on the plans page in
-- its list; again at the next join if not answered
local function ask_invites()
	for _, inv in ipairs(doc.groups.invites) do
		if not invites_asked[inv.id] then
			invites_asked[inv.id] = true
			log:info("Invited to the group " .. inv.name .. " by " .. inv.by)
			require("buildat/extension/ui_utils").show_confirm_dialog(
					inv.by .. " invites you to the group \"" .. inv.name .. "\"",
					function() group_cmd("accept", inv.id) end,
					function() group_cmd("decline", inv.id) end, "Accept",
					"Decline")
			return
		end
	end
end

local group_script_done = false
-- The script's requests not answered yet; each has one fp:group_result
local group_script_left = 0
sub_packet("fp:groups", function(data)
	doc.groups = cereal.binary_input(data, GROUPS)
	log:info("Groups: " .. #doc.groups.groups .. ", invites to me: " ..
			#doc.groups.invites)
	-- A check's requests, a line each, "cmd group [name [arg]]", once
	local script = buildat.get_env("BUILDAT_FP_GROUP")
	if script and not group_script_done then
		group_script_done = true
		for l in script:gmatch("[^\n]+") do
			local cmd, group, name, arg = l:match("^(%S+)%s+(%d+)%s*(%S*)%s*(%S*)")
			if cmd then
				group_script_left = group_script_left + 1
				group_cmd(cmd, tonumber(group), name, arg)
			end
		end
	end
	-- And a check's chat lines, "key text" a line ("plan" or "g<id>"), once
	local say = buildat.get_env("BUILDAT_FP_CHAT")
	if say and not doc.chat_script_done then
		doc.chat_script_done = true
		for l in say:gmatch("[^\n]+") do
			local key, text = l:match("^(%S+)%s+(.+)$")
			if key then
				accounts.chat_send(text, key)
			end
		end
	end
	if doc.in_plan then
		ask_invites()
	elseif doc.on_plans then
		show_plans()
	end
	if doc.groups_page then
		doc.groups_page()
	end
end)
sub_packet("fp:group_result", function(data)
	local t = cereal.binary_input(data, TEXT).text
	if t ~= "" then
		log:info("Group: " .. t)
		group_message = t
		if doc.groups_page then
			doc.groups_page()
		end
	end
	-- After the answer's own line
	if group_script_left > 0 then
		group_script_left = group_script_left - 1
		if group_script_left == 0 then
			log:info("Group script: done")
		end
	end
end)

local function hrow(w)
	local r = w:CreateChild("UIElement")
	r:SetLayout(magic.LM_HORIZONTAL, 6, magic.IntRect(0, 0, 0, 0))
	return r
end
local function small_button(r, t, f)
	local b = r:CreateChild("Button")
	b:SetStyleAuto()
	b.minHeight = 26
	local bt = b:CreateChild("Text")
	bt:SetStyleAuto()
	bt:SetText(t)
	bt:SetAlignment(magic.HA_CENTER, magic.VA_CENTER)
	b.minWidth = bt.width + 16
	magic.SubscribeToEvent(b, "Released", f)
	return b
end
local function row_text(r, t)
	local l = r:CreateChild("Text")
	l:SetStyleAuto()
	l:SetText(t)
	l.minWidth = 150
	return l
end
local function name_field(w, on_go)
	local e = w:CreateChild("LineEdit")
	e:SetStyleAuto()
	e.minHeight = 26
	e.textSelectable = true
	magic.SubscribeToEvent(e, "TextFinished", function() on_go(e:GetText()) end)
	return e
end
local function kib_text(kib)
	return require("buildat/extension/ui_utils").format_bytes(kib * 1024)
end

local function show_group(id)
	local g = nil
	for _, x in ipairs(doc.groups.groups) do
		if x.id == id then
			g = x
		end
	end
	if not g then
		return doc.show_groups()
	end
	local w, text, button = page("Group: " .. g.name)
	doc.groups_page = function() show_group(id) end
	if group_message then
		text(group_message, magic.Color(1.0, 0.4, 0.4))
		group_message = nil
	end
	local me = accounts.name
	local admin = g.role == "admin"
	-- [FP_ABUSE] 1: trust comes through a trusted group only
	local new = {}
	for _, n in ipairs(g.untrusted) do
		new[n] = true
	end
	text(g.trusted == 1 and "A trusted group: a new member becomes trusted after " ..
			"editing here on 3 days, or when an admin vouches for them." or
			"Not a trusted group: it gives no trust until all its admins " ..
			"are trusted.")
	text("Members:")
	local names = {}
	for n in pairs(g.members) do
		names[#names + 1] = n
	end
	table.sort(names)
	for _, n in ipairs(names) do
		local r = hrow(w)
		row_text(r, n .. (g.members[n] == "admin" and " (admin)" or "") ..
				(new[n] and " (new)" or ""))
		if admin and g.trusted == 1 and new[n] and n ~= me then
			small_button(r, "Vouch", function() group_cmd("vouch", id, n) end)
		end
		if admin and n ~= me then
			if g.members[n] == "admin" then
				small_button(r, "Not admin", function() group_cmd("admin", id, n, "0") end)
			else
				small_button(r, "Make admin", function() group_cmd("admin", id, n, "1") end)
			end
			small_button(r, "Remove", function() group_cmd("remove", id, n) end)
		end
	end
	if admin then
		for _, n in ipairs(g.invites) do
			local r = hrow(w)
			row_text(r, n .. " (invited)")
			small_button(r, "Cancel the invite", function() group_cmd("cancel", id, n) end)
		end
		text("Invite by name:")
		local e = name_field(w, function(t)
			if t ~= "" then
				group_cmd("invite", id, t)
			end
		end)
		button("Invite", function()
			if e:GetText() ~= "" then
				group_cmd("invite", id, e:GetText())
			end
		end)
	end
	text("Plans shared here (open one from the plans; a copy is yours):")
	local shared = {}
	for _, sh in ipairs(g.shares) do
		shared[sh.plan] = true
		local r = hrow(w)
		row_text(r, sh.plan .. " (" .. sh.rest.owner .. "'s, " ..
				(sh.rest.role == "editor" and "can edit" or "can read") .. ")")
		if sh.rest.owner == me then
			local other = sh.rest.role == "editor" and "viewer" or "editor"
			small_button(r, other == "editor" and "Make editable" or
					"Make read-only", function()
				group_cmd("share", id, sh.plan, other)
			end)
			small_button(r, "Unshare", function() group_cmd("unshare", id, sh.plan) end)
		end
	end
	if #g.shares == 0 then
		text("  none yet")
	end
	local first = true
	for _, plan in ipairs(doc.groups.own_plans) do
		if not shared[plan] then
			if first then
				text("Share a plan of yours:")
				first = false
			end
			local r = hrow(w)
			row_text(r, plan)
			small_button(r, "Read-only", function() group_cmd("share", id, plan, "viewer") end)
			small_button(r, "Editable", function() group_cmd("share", id, plan, "editor") end)
		end
	end
	button("Leave the group", function() group_cmd("leave", id) end)
	if admin then
		button("Delete the group", function()
			require("buildat/extension/ui_utils").show_confirm_dialog(
					"Delete the group \"" .. g.name .. "\"? Its plans stay " ..
					"their owners'; they are no longer shared here.",
					function() group_cmd("delete", id) end, nil, "Delete")
		end)
	end
	button("Back", function() doc.show_groups() end)
end

function doc.show_groups()
	if not doc.groups then
		doc.groups_page = doc.show_groups
		group_cmd("list")
		return
	end
	local w, text, button = page("Groups")
	doc.groups_page = doc.show_groups
	if group_message then
		text(group_message, magic.Color(1.0, 0.4, 0.4))
		group_message = nil
	end
	local gs = doc.groups
	text("Your plans take " .. kib_text(gs.used_kib) ..
			(gs.limit_kib > 0 and " of " .. kib_text(gs.limit_kib) or ""))
	for _, g in ipairs(gs.groups) do
		local n = 0
		for _ in pairs(g.members) do
			n = n + 1
		end
		button(g.name .. "  (" .. n .. (n == 1 and " member" or " members") ..
				(g.role == "admin" and ", admin" or "") ..
				(g.trusted == 1 and ", trusted" or "") .. ")", function()
			show_group(g.id)
		end)
	end
	if #gs.groups == 0 then
		text("You are not in any group. A group's members share plans with " ..
				"each other.")
	end
	text("A new group, by name:")
	local e = name_field(w, function(t)
		if t ~= "" then
			group_cmd("create", 0, t)
		end
	end)
	button("Create group", function()
		if e:GetText() ~= "" then
			group_cmd("create", 0, e:GetText())
		end
	end)
	button("Back", function() show_plans() end)
end

-- The picked file, once it has been read
local function poll_picked()
	if not picking then
		return
	end
	-- (looked for ten times a second, [CLIENT_IDLE_FRAMES])
	buildat.redraw(buildat.get_time_us() + 100000)
	local file_name, data = buildat.picked_file()
	if file_name then
		picking = false
		import_as(file_name, data)
	elseif data then
		picking = false
		doc.show_import(data)
	end
end

-- The open plan as a file: the server sends it, and the client saves it
-- as a download or into <user>/exports
function doc.export_plan()
	buildat.send_packet("fp:export", "")
end

sub_packet("fp:export_data", function(data)
	local r = cereal.binary_input(data, {"object", {"error", "string"},
			{"name", "string"}, {"file", "string"}})
	if r.error ~= "" then
		doc.notice("Not exported: " .. r.error, "error")
		return
	end
	local path, why = buildat.save_file(r.name .. ".fpplan", r.file)
	if not path then
		doc.notice("Not exported: " .. why, "error")
	elseif path == "" then
		doc.notice("Exported " .. r.name .. ".fpplan (" ..
				math.floor(#r.file / 1024 + 0.5) .. " KiB): see your downloads")
	else
		doc.notice("Exported to " .. path)
	end
end)

sub_packet("fp:plans", function(data)
	doc.plans = cereal.binary_input(data, PLAN_ROWS)
	local list = {}
	for _, p in ipairs(doc.plans) do
		list[#list + 1] = p.name .. " (" .. p.role .. ")"
	end
	log:info("Plans: " .. table.concat(list, ", "))
	if doc.in_plan then
		return
	end
	-- A scripted client's plan, or the one the launcher named, once: opened,
	-- or made when there is none of the name
	if not auto_plan_done then
		auto_plan_done = true
		local want = buildat.get_env("BUILDAT_FP_PLAN")
		if not want and doc.launch_plan and doc.launch_plan ~= "" then
			want = doc.launch_plan
		end
		-- **Else the plan this client had open** (user, 2026-09-30), when
		-- it is still one this user may open; the editor puts its view back
		local last = buildat.storage_read("plan") or ""
		if not want and last ~= "" then
			for _, p in ipairs(doc.plans) do
				if p.name == last then
					log:info("Opening the plan open last: " .. last)
					open_plan(last, false)
					return
				end
			end
		end
		if want then
			local exists = false
			for _, p in ipairs(doc.plans) do
				exists = exists or p.name == want
			end
			open_plan(want, not exists)
			return
		end
	end
	show_plans()
end)

sub_packet("fp:open_result", function(data)
	local err = cereal.binary_input(data, TEXT).text
	if err == "" then
		return
	end
	log:info("Plan refused: " .. err)
	if importing then
		import_as(importing[1], importing[2], err)
	elseif doc.in_plan then
		doc.notice(err, "error")
	else
		show_plans(err)
	end
end)

sub_packet("fp:entered", function(data)
	importing = nil
	presence_sent = nil
	doc.image_bytes = {}
	local entered = cereal.binary_input(data, {"object", {"text", "string"},
			{"now", "double"}})
	doc.plan_name = entered.text
	-- The server's clock then, Unix seconds, and ours ([FP_PDF_EXPORT]'s
	-- date: the sandbox has no year)
	doc.server_time = {entered.now, buildat.get_time_us()}
	doc.in_plan = true
	doc.view_restored = false
	doc.backup = nil
	-- A backup (its name begins with _) is not what a next join opens.
	-- "plan" is what the next join opens, and Other plan... clears it;
	-- "last_plan" stays, first in the plan list ([FP_PLAN_LIST] 1)
	if doc.plan_name:sub(1, 1) ~= "_" then
		buildat.storage_write("plan", doc.plan_name)
		buildat.storage_write("last_plan", doc.plan_name)
	end
	-- The list's filter and scroll done with: a name typed for a new plan
	-- was the filter
	plan_filter, plan_list = "", nil
	log:info("Entered the plan " .. doc.plan_name)
	-- A check's copy of the first plan entered
	local copy = buildat.get_env("BUILDAT_FP_COPY")
	if copy and not doc.copy_done then
		doc.copy_done = true
		doc.copy_plan(copy)
	end
	-- And its roles in it, "name role" a line ([FP_MCP]'s check)
	local roles = buildat.get_env("BUILDAT_FP_ROLES")
	if roles and not doc.roles_done then
		doc.roles_done = true
		for n, r in roles:gmatch("(%S+) (%S+)") do
			doc.plan_admin("role", n, r)
		end
	end
end)

-- Out of the plan ([FP_OTHER_PLAN], [FP_PLANS] 4): nothing of it is kept,
-- the editor waits under the plans page, which fp:plans brings
sub_packet("fp:closed", function(data)
	local why = cereal.binary_input(data, TEXT).text
	local made = doc.privs.edit and doc.edit_count()
	doc.in_plan = false
	doc.joined_once = false
	doc.ents, doc.voxels, doc.voxel_version = {}, {}, {}
	doc.others, doc.privs = {}, {}
	doc.ghost_info, doc.ghost = "", nil
	doc.undo_stack, doc.redo_stack, queued = {}, {}, {}
	-- (the server answers nothing sent to a closed plan)
	doc.pending, voxel_pending = {}, {}
	doc.suspend_editor()
	-- (the editor suspended first: among the chat's lines, over the plans page)
	if made then
		said_edits(made)
	end
	if why ~= "" then
		doc.notice(why)
	end
end)

-- Back to the plans, which is also where the next join starts
function doc.close_plan()
	buildat.storage_write("plan", "")
	buildat.send_packet("fp:leave_plan", "")
end

-- The open plan copied as `name`, which is then the one open and the
-- copier's ([FP_COPY]); the server refuses a name a plan has already
function doc.copy_plan(name)
	buildat.send_packet("fp:copy_plan", cereal.binary_output(
			{text = plan_name(name)},
			TEXT))
end

-- The name a copy is offered ([FP_PLAN_LIST] 6): the next version's, the
-- first not taken -- a letter after a digit at the end the next letter
-- ("_1e" -> "_1f"), else the last number one more ("_2" -> "_3", "v09" ->
-- "v10"); with neither, or past z or 40 letters, the plan's own and _n,
-- the lowest n no plan has. Taken in any case, as the server compares
-- ([SECURITY_RUN_1])
function doc.copy_name()
	local taken = {}
	for _, p in ipairs(doc.plans or {}) do
		taken[p.name:lower()] = true
	end
	local base = doc.backup and doc.backup.of or
			doc.plan_name ~= "" and doc.plan_name or "plan"
	local name = base
	while true do
		local head, letter = name:match("^(.*%d)(%a)$")
		local a, digits, b = name:match("^(.-)(%d+)(%D*)$")
		if letter and letter:lower() ~= "z" then
			name = head .. string.char(letter:byte() + 1)
		elseif not letter and digits and #digits <= 9 then
			local d = tostring(tonumber(digits) + 1)
			name = a .. string.rep("0", #digits - #d) .. d .. b
		else
			break
		end
		if #name > 40 then
			break
		elseif not taken[name:lower()] then
			return name
		end
	end
	local n = 1
	while taken[(base .. "_" .. n):lower()] do
		n = n + 1
	end
	return base .. "_" .. n
end

-- The editor is loaded once joined: it needs the document to show anything
local editor = nil
function doc.suspend_editor()
	if editor then
		editor.suspend()
	end
end
function doc.joined()
	doc.joined_once = true
	if login_window then
		login_window:Remove()
		login_window = nil
	end
	magic.ui:SetFocusElement(nil)
	if editor then
		editor.resume()
	else
		local ok, err, m = buildat.run_script_file("main/editor.lua")
		if not ok or type(m) ~= "table" then
			error("floorplanner: could not load editor.lua: " .. tostring(err))
		end
		editor = m
		doc.editor = m
		editor.panel.track(msg_text)
		editor.start(doc)
	end
	-- Where this client was in the plan, last time: once a visit, since a
	-- snapshot can come again within one
	if not doc.view_restored then
		doc.view_restored = true
		editor.restore_view()
	end
end

-- The join first ([VANILLA_PUBLIC] 2), then the plans to pick
accounts.notice = function(text)
	doc.notice(text)
end
accounts.on_joined = function()
	doc.logged_in = true
	doc.is_local = accounts.hello["local"] == 1
end
-- The plan the launcher named, for its own user; before fp:plans
sub_packet("fp:launch", function(data)
	doc.launch_plan = cereal.binary_input(data, TEXT).text
end)
-- The plan picker menu has "My account..."; no corner button ([ACCOUNT_BUTTON])
accounts.no_account_button()
accounts.start({title = "Floor planner", env = "BUILDAT_FP"})

-- Whether a field had the focus last frame: Urho's UI takes a LineEdit's
-- focus on Esc before KeyDown gets here, so Esc in a field would otherwise
-- reach the editor as a bare Esc and open the pause menu
local was_typing = false
-- The chat opens on the frame after T: the key's own text comes after its
-- KeyDown and went into the new field, which then began with a "t"
local chat_pending = false

-- Esc before a plan has been open: back a page -- an account page to
-- where it was opened from, the picker's menu to the plans -- and from
-- the join or the plans, leaving
local function escape_without_editor()
	if accounts.page then
		accounts.back()
	elseif in_picker_menu then
		show_plans()
	else
		buildat.leave()
	end
end

magic.SubscribeToEvent("KeyDown", function(event_type, event_data)
	local key = event_data:GetInt("Key")
	if chat_input then
		if key == magic.KEY_ESCAPE then
			close_chat()
		end
		return
	end
	if doc.typing() or (key == magic.KEY_ESCAPE and was_typing) then
		was_typing = false
		if editor and editor.nudge(key, event_data:GetInt("Qualifiers") % 2 == 1) then
			return
		end
		-- Up and Down out of a menu's text field to the item next to it
		if editor and editor.menu_key(key) then
			return
		end
		-- Esc in a field drops what was typed: the panel comes back with
		-- what it had. In the join dialog, before there is an editor, it
		-- is the dialog's cancel, which is leaving.
		if key == magic.KEY_ESCAPE then
			magic.ui:SetFocusElement(nil)
			if editor then
				editor.refresh_panels()
			else
				escape_without_editor()
			end
		end
		return
	end
	if editor and doc.ui_hidden then
		-- A viewport's hidden menus come back, and the key does nothing else
		editor.show_ui()
		return
	-- The chat key, but not one being bound in the client's settings
	-- window ([FP_KEYS_STORE])
	elseif editor and key == editor.keys.key("chat") and not (editor.S.paused and
			editor.S.pause_page == "client settings") then
		chat_pending = true
	elseif key == magic.KEY_ESCAPE and not editor then
		escape_without_editor()
	elseif editor then
		editor.key_down(key, event_data)
	end
end)

magic.SubscribeToEvent("Update", function(event_type, event_data)
	if chat_pending then
		chat_pending = false
		open_chat("")
	end
	was_typing = doc.typing()
	redraw_messages()
	msg_text.visible = not doc.ui_hidden
	poll_picked()
	if editor then
		editor.update(event_data:GetFloat("TimeStep"))
	end
	-- [CLIENT_IDLE_FRAMES] **No frames while nothing changes**, with a plan
	-- open: what changes asks for one (editor.lua's M.want_frames, the
	-- packets above); the plans and the account pages draw on
	buildat.idle(editor ~= nil and not editor.S.suspended)
end)

-- vim: set noet ts=4 sw=4:
