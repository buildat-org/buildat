-- Buildat: extensions/ui_utils/text_field.lua
-- http://www.apache.org/licenses/LICENSE-2.0
-- Copyright 2026 Perttu Ahola <celeron55@gmail.com>
-- SPDX-License-Identifier: Apache-2.0 OR MIT
--
-- [KIT_TYPE_EDITOR] **Long texts in a multi-line LineEdit**, for every app
-- (ui_utils's functions, read by init.lua):
--   text_bar(parent, field, name[, width])  a scroll bar for it
--   code_field(field[, on_caret])           Lua in colours, the caret's line
-- Both keep themselves up with the field each frame until it is removed.
-- A served script tests for them: a client older than 0.8.47 has neither.
return function(M, magic, log)

local tickers, sub = {}, nil

-- The fields' handler subscribed anew: a left game's end drops this
-- extension's, the launcher's fields' too (client/sandbox.lua calls this
-- after it)
function M.safe.fields_tick()
	if sub then
		magic.UnsubscribeFromEvent("Update", sub)
	end
	sub = magic.SubscribeToEvent("Update", function()
		for i = #tickers, 1, -1 do
			local t = tickers[i]
			local ok, err = pcall(function() return t[1].visible end)
			if ok then
				-- (one that fails goes, and says so; the others run on)
				ok, err = pcall(t[2])
				if not ok then
					log:warning("a field's bar or colours stopped: " ..
							tostring(err))
				end
			end
			if not ok then
				table.remove(tickers, i)
			end
		end
	end)
end

-- f() each frame while the element e is there
local function each_frame(e, f)
	tickers[#tickers + 1] = {e, f}
	M.safe.fields_tick()
end

-- The height the field shows its text in
local function view_height(f)
	local c = f.clipBorder
	return math.max(1, f.height - c.top - c.bottom)
end

-- text_bar(parent, field, name[, width]) -> the ScrollBar, a child of parent:
-- beside the field in a row, or placed by the caller. Its knob is the part
-- of the text shown; dragged, it scrolls the text. width: 16, a finger's
-- where the caller knows of one. Named "<name> bar"; the log says its range
-- as it changes and where it scrolled to (for a check).
function M.safe.text_bar(parent, f, name, width)
	local b = parent:CreateChild("ScrollBar")
	b:SetStyleAuto()
	b.orientation = magic.O_VERTICAL
	b:SetFixedWidth(width or 16)
	b:SetName(name .. " bar")
	magic.SubscribeToEvent(b, "ScrollBarChanged", function(_, _, data)
		local y = math.floor(data:GetFloat("Value") * view_height(f) + 0.5)
		if y ~= -f.childOffset.y then
			f.childOffset = magic.IntVector2(f.childOffset.x, -y)
			log:info(name .. " scrolled to " .. -f.childOffset.y .. " by its bar")
		end
	end)
	local said
	each_frame(b, function()
		if not pcall(function() return f.visible end) then
			return
		end
		-- (in views: the text's height over the field's, as a ScrollView's)
		local vh = view_height(f)
		local range = math.max(0, f.textElement.height / vh - 1)
		if math.abs(b.range - range) > 1e-3 then
			b.range = range
		end
		local v = -f.childOffset.y / vh
		if math.abs(b.value - v) > 1e-3 then
			b.value = v
		end
		local s = string.format("%.2f", range)
		if s ~= said then
			said = s
			log:info(name .. "'s scroll bar: " .. s ..
					" views more than its field")
		end
	end)
	return b
end

-- ---- Lua in colours

local KEYWORDS = {}
for w in ([[and break do else elseif end for function if in local not or
		repeat return then until while]]):gmatch("%a+") do
	KEYWORDS[w] = "keyword"
end
for _, w in ipairs({"true", "false", "nil"}) do
	KEYWORDS[w] = "number"
end
local COLORS = {
	comment = {0.52, 0.68, 0.52},
	string = {0.95, 0.76, 0.48},
	number = {0.80, 0.68, 1},
	keyword = {0.45, 0.78, 1},
}

-- One line s from the state st: add(first byte, last byte, kind) for each of
-- its parts, and the state it ends in: 0, n + 1 in a long comment of n equals
-- signs, -n - 1 in such a long string. simplified: a quoted string ends with
-- its line (one continued by a backslash is coloured to the line's end only)
local function scan(s, st, add)
	local i, n = 1, #s
	if st ~= 0 then
		local _, e = s:find("]" .. ("="):rep(math.abs(st) - 1) .. "]", 1, true)
		add(1, e or n, st > 0 and "comment" or "string")
		if not e then
			return st
		end
		i = e + 1
	end
	while true do
		i = s:find("[%w_\"'%-%[]", i)
		if not i then
			return 0
		end
		local c = s:sub(i, i)
		local comment = c == "-" and s:sub(i + 1, i + 1) == "-"
		local eq = (comment or c == "[") and
				s:match("^%[(=*)%[", comment and i + 2 or i)
		local e = i
		if eq then
			local _
			_, e = s:find("]" .. eq .. "]", i + (comment and 4 or 2) + #eq, true)
			add(i, e or n, comment and "comment" or "string")
			if not e then
				return comment and #eq + 1 or -#eq - 1
			end
		elseif comment then
			add(i, n, "comment")
			return 0
		elseif c == '"' or c == "'" then
			e = i + 1
			while true do
				e = s:find("[\\" .. c .. "]", e)
				if not e or s:sub(e, e) == c then
					break
				end
				e = e + 2
			end
			e = e or n
			add(i, e, "string")
		elseif c:find("%d") then
			local _
			_, e = s:find("^0[xX]%x*", i)
			if not e then
				_, e = s:find("^[%d%.]+", i)
				local _, x = s:find("^[eE][%+%-]?%d+", e + 1)
				e = x or e
			end
			add(i, e, "number")
		elseif c ~= "-" and c ~= "[" then
			local _
			_, e = s:find("^[%w_]+", i)
			local kind = KEYWORDS[s:sub(i, e)]
			if kind then
				add(i, e, kind)
			end
		end
		i = e + 1
	end
end
do
	local function parts(s, st)
		local t = {}
		local out = scan(s, st, function(a, b, kind)
			t[#t + 1] = kind:sub(1, 1) .. s:sub(a, b)
		end)
		return table.concat(t, "|") .. ";" .. out
	end
	for _, c in ipairs({
		{"local x = 1.5e-3 -- it's", 0, "klocal|n1.5e-3|c-- it's;0"},
		{[[if a["b\"c"] ~= 'd' then return nil end]], 0,
			[[kif|s"b\"c"|s'd'|kthen|kreturn|nnil|kend;0]]},
		{"a --[[ b ]] or [==[ c", 0, "c--[[ b ]]|kor|s[==[ c;-3"},
		{"--[=[ long", 0, "c--[=[ long;2"},
		{"still ]] on", 2, "cstill ]] on;2"},
		{"end ]=] x1 = 0xFF - y[2]", 2, "cend ]=]|n0xFF|n2;0"},
		{"\"open", 0, "s\"open;0"},
	}) do
		assert(parts(c[1], c[2]) == c[3], parts(c[1], c[2]))
	end
end
-- The state after s alone: most lines have no long bracket in them
local function state_after(s, st)
	if st == 0 and not s:find("%[=*%[") then
		return 0
	end
	return scan(s, st, function() end)
end
-- The characters in s
local function chars(s)
	if not s:find("[\128-\255]") then
		return #s
	end
	return select(2, s:gsub("[^\128-\191]", ""))
end

-- code_field(field[, on_caret]) -> h. The Lua typed or shown in the field
-- (multi-line, its text plain) has its comments, strings, numbers and
-- keywords coloured. **Kept quick on a long text**: a change scans the lines
-- it changed (and those a long bracket reaches), and only the lines in sight
-- and a view's length around them are coloured, more as it scrolls.
-- on_caret(line, column, lines) is called as the caret moves; h.go_to(line)
-- puts the caret at the line's start, a third down the field.
function M.safe.code_field(f, on_caret)
	-- lines: the text's; states[i], line i's at its start; starts[i], the
	-- characters before it; from and to, the lines coloured
	local text, lines, states, starts = nil, {}, {0}, {0}
	local from, to = 1, 0
	local caret, goal
	local col = {}
	for k, c in pairs(COLORS) do
		col[k] = magic.Color(unpack(c))
	end

	local function read(s)
		local new = {}
		for l in (s .. "\n"):gmatch("([^\n]*)\n") do
			new[#new + 1] = l
		end
		local a, b, d = 0, 0, #new - #lines
		local least = math.min(#new, #lines)
		while a < least and new[a + 1] == lines[a + 1] do
			a = a + 1
		end
		while b < least - a and new[#new - b] == lines[#lines - b] do
			b = b + 1
		end
		local st, was = {}, states
		for i = 1, a + 1 do
			st[i] = was[i] or 0
		end
		for i = a + 1, #new - 1 do
			st[i + 1] = state_after(new[i], st[i])
			-- (past the change and as it was: so is the rest)
			if i >= #new - b and st[i + 1] == was[i + 1 - d] then
				for k = i + 2, #new do
					st[k] = was[k - d]
				end
				break
			end
		end
		starts = {0}
		for i = 1, #new do
			starts[i + 1] = starts[i] + chars(new[i]) + 1
		end
		text, lines, states = s, new, st
		from, to = 1, 0
	end
	local function line_at(char)
		local a, b = 1, #lines
		while a < b do
			local m = math.floor((a + b + 1) / 2)
			if starts[m] <= char then
				a = m
			else
				b = m - 1
			end
		end
		return a
	end
	-- simplified: a line's first 8 KB only: each of its parts is a range,
	-- set again at each key; the ones in sight is the upgrade
	local COLORED = 8192
	local function color(a, b)
		local t = f.textElement
		t:ClearColorRanges()
		for i = a, b do
			local s = lines[i]
			local ascii = not s:find("[\128-\255]")
			-- (the parts come in order: the characters in the bytes before
			-- the last one asked for)
			local bytes, count = 0, 0
			local function at(n)
				if ascii then
					return n
				end
				count = count + chars(s:sub(bytes + 1, n))
				bytes = n
				return count
			end
			scan(s, states[i], function(x, y, kind)
				if x <= COLORED then
					local from_char = at(x - 1)
					t:AddColorRange(starts[i] + from_char, at(y) - from_char,
							col[kind])
				end
			end)
		end
		from, to = a, b
	end
	local function tick()
		local s = f:GetText()
		if s ~= text then
			read(s)
			caret = nil
		end
		local shown = f:GetCharsShown()
		local a, b = line_at(shown.x), line_at(shown.y)
		if a < from or b > to then
			local more = b - a + 1
			color(math.max(1, a - more), math.min(#lines, b + more))
		end
		if goal and f.height > 1 then
			f.cursorPosition = starts[math.max(1, math.min(goal, #lines))]
			local y = f.cursor.position.y - f.textElement.position.y -
					math.floor(view_height(f) / 3)
			f.childOffset = magic.IntVector2(f.childOffset.x, -math.max(0,
					math.min(y, f.textElement.height - view_height(f))))
			goal = nil
		end
		local c = f.cursorPosition
		if c ~= caret then
			caret = c
			if on_caret then
				local l = line_at(c)
				on_caret(l, c - starts[l] + 1, #lines)
			end
		end
	end
	-- (a frame on, the field laid out by then)
	each_frame(f, tick)
	return {go_to = function(line)
		goal = line
	end}
end

end
-- vim: set noet ts=4 sw=4:
