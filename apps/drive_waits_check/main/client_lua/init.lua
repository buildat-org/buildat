-- apps/drive_waits_check's client ([DRIVE_WAITS]): at its start asks the
-- server to act (answered half a second later) and fills a queue of 300
-- that drains 5 a frame, registered as the idle source "dwc queue". "dwc:
-- drained" when it is empty. In a command sequence, `event check` says
-- whether the answer is in and how long the queue is, and `event mark`
-- how many frames this has seen. util/drive_waits_check.sh reads the lines.
local log = buildat.Logger("dwc")
local magic = require("buildat/extension/urho3d")
local queue, frames, acted = 300, 0, false

buildat.idle_source("dwc queue", function()
	return queue
end)
buildat.sub_packet("main:acted", function(data)
	acted = true
	log:info("dwc: acted")
end)
magic.SubscribeToEvent("Update", function()
	frames = frames + 1
	if queue > 0 then
		queue = math.max(0, queue - 5)
		if queue == 0 then
			log:info("dwc: drained")
		end
	end
end)
magic.SubscribeToEvent("command_seq:check", function(event_type, event_data)
	log:info("dwc: check: acted " .. (acted and "yes" or "no") ..
			", queue " .. queue)
end)
magic.SubscribeToEvent("command_seq:mark", function(event_type, event_data)
	log:info("dwc: mark: frame " .. frames)
end)
-- `event timed`: 3 s of frames asked for 30 ms ahead each while idling, the
-- time they stepped against the time that went ([WEB_FRAME_CAP])
magic.SubscribeToEvent("command_seq:timed", function(event_type, event_data)
	local t0, n, dt = buildat.get_time_us(), 0, 0
	buildat.idle(true)
	magic.SubscribeToEvent("Update", function(_, data)
		if not t0 then
			return
		end
		local went = buildat.get_time_us() - t0
		n = n + 1
		dt = dt + (n > 1 and data:GetFloat("TimeStep") or 0)
		if went > 3e6 then
			buildat.idle(false)
			log:info(string.format("dwc: timed: %d frames, %.2f of the time stepped", n,
					dt / went * 1e6))
			t0 = nil
		else
			buildat.redraw(buildat.get_time_us() + 30000)
		end
	end)
	buildat.redraw()
end)
-- `event fit_box`: a box one pixel taller than the root is at the UI fit's
-- floor (half the scale), which the fit has to keep at the floor and not
-- read as the root's own (src/client/app.cpp's update_ui_fit())
magic.SubscribeToEvent("command_seq:fit_box", function(event_type, event_data)
	local s = magic.ui:GetScale()
	local h = math.floor(magic.graphics.height / (s * 0.5) + 0.5) + 1
	local box = magic.ui.root:CreateChild("UIElement")
	box:SetName("fit_box")
	box:SetFixedSize(100, h)
	log:info("dwc: fit_box " .. h .. " high at scale " .. s)
end)
-- `event fit_follow`: a box sized as the root two frames late, a HUD that
-- follows it in its Update: a window shrunk makes a fit by it, which goes
-- back to x1 once it is the root's size again
magic.SubscribeToEvent("command_seq:fit_follow", function(event_type, event_data)
	local box = magic.ui.root:CreateChild("UIElement")
	box:SetName("fit_follow")
	local sizes = {}
	magic.SubscribeToEvent("Update", function()
		table.insert(sizes, {magic.ui.root.width, magic.ui.root.height})
		if #sizes > 3 then
			table.remove(sizes, 1)
		end
		box:SetFixedSize(sizes[1][1], sizes[1][2])
	end)
	log:info("dwc: fit_follow")
end)
buildat.send_packet("main:act", "")
log:info("dwc: started")
