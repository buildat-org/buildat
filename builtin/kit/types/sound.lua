-- A sound player ([KIT_SOUNDS]): "play" plays `sound`, one of the
-- game's sounds, at it (heard nearer louder) or, with everywhere, as
-- loud for every player in its scene; only_them: to whom set it off alone,
-- vibrate: their phone too ([KIT_SOUND_TO])
return {
	version = 1,
	look = {shape = "sphere", size = 0.25, color = "#30b0e0"},
	params = {
		sound = {cat = "look", type = "sound", default = "kit/click"},
		everywhere = {cat = "look", type = "bool", default = false},
		only_them = {cat = "look", type = "bool", default = false},
		vibrate = {cat = "look", type = "number", default = 0, min = 0, max = 400},
	},
	about = {
		group = "World",
		what = "Plays a sound at its place, or at full volume for everyone in its scene.",
		inputs = {
			play = "Plays it.",
		},
		params = {
			sound = "The game's sound it plays.",
			everywhere = "As loud for every player in its scene, not louder nearer.",
			only_them = "Only the player who set it off hears it (their turn, their own tap).",
			vibrate = "Milliseconds the phone of the player who set it off vibrates (0 none; where the browser can: Android's Chrome and its kin).",
		},
	},
	inputs = {play = "none"},
	on_input = function(c, input, value, by)
		local only = c.params.only_them
		if by or not only then
			c:sound(c.params.sound, {everywhere = c.params.everywhere, to = only and by or nil})
		end
		if c.params.vibrate > 0 then
			c:vibrate(by, c.params.vibrate)
		end
		c:log("plays", c.params.sound, "by", c:name(by))
	end,
}
