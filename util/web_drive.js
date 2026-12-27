#!/usr/bin/env node
// Drives a headless browser through steps, for checks of the web client
// ([WEB_CLIENT]) in a real browser: Firefox over WebDriver BiDi, Chrome over
// the DevTools protocol, with Node's own WebSocket (Node 22 or newer) and no
// packages; WebKit through Playwright (webkit() below). util/web_drive.sh
// starts the server and the browser and runs this; it can be run by hand
// against a browser already listening:
//
//   node util/web_drive.js --browser firefox|chrome|webkit --port 9334 \
//       --steps steps.json --log page.log [--var NAME=value ...]
//
// A steps file is a JSON list of steps, each a list:
//   ["nav", url]            open the page, and wait for it to load; the
//                           address gets pref=web_idle_fps=60,
//                           pref=kit_ui_mode=1, pref=fp_ui_mode=1 and
//                           pref=kit_fullscreen=0
//                           (full_rate)
//   ["wait", ms]
//   ["waitlog", regex, s]   until a line of the page's console matches, one
//                           after the last waitlog's, at most s seconds
//                           (default 60); fails the run if none does
//   ["waitlog_any", regex, s]
//                           the same over every line so far, as the native
//                           wait_log_any: one of two lines whose order
//                           varies; the next waitlog starts where it did
//   ["type", text]         as typed, character by character
//   ["key", name]           Tab, Enter, Escape, Space, Backspace, F1..F12,
//                           Up, Down, Left, Right, PageUp, PageDown, Home,
//                           End, or one character
//   ["vkey", name]          as a phone's on-screen keyboard sends it: a
//                           "key" name with no code, else text as Gboard
//                           types it (key code 229) (Chrome only)
//   ["holdkey", name, ms]   a key held down for ms: a car driven; name a
//                           list (["w", "Space"]) for keys held together
//   ["selall"]              Ctrl+A
//   ["chord", "Ctrl+Shift+z"] a key with Ctrl, Alt and Shift held
//   ["click", x, y]         left button, in CSS pixels
//   ["click", x, y, ms, b]  button b (0 left, 1 middle, 2 right) held ms
//   ["click", type, label]  left button at the centre of a UI element, as
//                           the native click <type> "<label>" finds it
//                           (doc/client_commands.txt): exact, or a prefix
//                           with a trailing *; visible and not covered
//                           (an exact one covered is asked for again,
//                           up to 10 s); none fails the run with the
//                           client's list
//   ["click", type, label, x, y]
//                           of several, the one nearest x, y (CSS pixels)
//   ["mouse", x, y]         the pointer there, no button
//   ["wheel", x, y, dy]     the mouse wheel turned over x, y by dy CSS
//                           pixels (positive scrolls down); it moves no
//                           pointer, so a "mouse" step there goes first or
//                           the UI looks for what is under the old one
//   ["tap", x, y]           a finger's touch there and up again
//   ["tap", x, y, n]        n taps there with nothing awaited between,
//                           a double tap in time (Chrome only)
//   ["tap", type, label]    a tap where the click by label would go
//   ["tap", type, label, x, y]
//   ["hold", x, y, ms]      a finger held still there for ms
//   ["hold", type, label, ms] the same where the click by label would go
//   ["drag", x0, y0, x1, y1, "touch"]
//                           the left button (or a finger) down at x0, y0,
//                           moved to x1, y1 over half a second, and up
//                           (Chrome: a finger only)
//   ["rdrag", x0, y0, x1, y1] the right button down at x0, y0, moved to x1, y1
//                           over half a second, and up
//   ["ldrag", x0, y0, x1, y1] the left button, the same (Chrome only)
//   ["mdrag", x0, y0, x1, y1] the middle button, the same
//   ["drag", type, label, x1, y1, "touch"]
//                           the same from where the click by label would go
//   ["drag_by", type, label, x, y, dx, dy]
//                           a finger's drag by dx, dy from where the tap by
//                           label (of several, the one nearest x, y) goes
//   ["at_log", regex, "tap"]  a tap where the last console line matching
//                           regex says: its two groups x, y (pixels)
//   ["at_log", regex, "drag", dx, dy, ox, oy]
//                           a finger's drag from there (plus ox, oy if
//                           given: x, y a rect's corner) by dx, dy (Chrome)
//   ["at_log", regex, "click" | "rclick"]
//                           the mouse's left (right) button there, the
//                           line's pixels the canvas's (a high-DPI page's
//                           device pixels): to CSS pixels as find() does
//   ["at_log", regex, "box", dx, dy, ox, oy]
//                           the mouse's left drag from there (plus ox, oy)
//                           by dx, dy (the canvas's pixels too)
//   ["event", "name param"] the native sequence's event line
//                           (doc/client_commands.txt): sent in the next frame
//   ["shot", path]          a PNG of the page
//   ["eval", js]            print what the expression gives
//   ["frames", n]           n frames the client rendered
//   ["idle", ms]            until the client has nothing pending, or fails
//                           naming what was ([DRIVE_WAITS]: the commands of
//                           doc/client_commands.txt, which a page cannot run)
//   ["sync", ms]            a round trip through the server
//   ["until", js, s]        the expression again every 200 ms until it is
//                           true, at most s seconds (default 20); one that
//                           throws (a page between loads) counts as false
//   ["window", n]           the steps after go to the nth top-level window
//                           (0 the first; one a page opened is 1), waited
//                           for up to 20 s
//   ["windows", n]          until there are n top-level windows (one a page
//                           opened has closed itself), at most 20 s
//   ["file", path]          the file the browser's picker gives the next
//                           time the page opens it ([HEARTH_USABILITY]),
//                           Chrome only
//   ["downloaded", name, s] until the page's download of that name is done,
//                           at most s seconds (default 20): Chrome saves
//                           downloads into ${OUT}, as ${OUT}/<name>
//                           ([KIT_EXPORT_WEB_CHECK]), Chrome only
//   ["fingers", ax0, ay0, bx0, by0, ax1, ay1, bx1, by1]
//                           two fingers down at a and b, moved together to
//                           their second places over half a second, and up:
//                           a pinch, a two-finger scroll (Chrome only)
//   ["carry", ax0, ay0, ax1, ay1, bx, by, ax2, ay2]
//                           a finger down at a0 and moved to a1, a second
//                           one tapped at b while it is there, the first
//                           moved on to a2 and up: Luanti's right click
//                           while a stack is carried (Chrome only)
//   ["touch", kind, points] one touch event, kind touchStart, touchMove or
//                           touchEnd, points [[x, y, id] | [type, label, id]...]
//                           (a label's: where the click by it would go, found
//                           once and kept: the page answers no find while a
//                           finger is down; kind "find" only finds): Chrome's
//                           every point down for a start or a move, those that
//                           lift for an end; nothing awaited (Chrome only)
//   ["viewport", w, h]      the page that size from here on, as a phone's
//                           on-screen keyboard makes it (Chrome only)
//   ["turn", o]             the phone turned: o "landscape" or "portrait",
//                           its screen and page sides swapped to match
//                           (Chrome only)
//   ["cpu", rate]           the page's CPU that many times slower, as a
//                           phone's (Chrome only)
//   ["init", js]            js run in each page loaded after it, before the
//                           page's own scripts (a capture's hooks; Chrome
//                           only)
//   ["film", dir]           each frame the page shows from here on, into dir
//                           as <ms since the epoch>.jpg, in CSS pixels;
//                           ["film", ""] ends it (Chrome only)
//   ["watch", regex, s, ms] until a console line from here on matches, the
//                           page as drawn taken every 500 ms: says each
//                           #status text (the loading stripe's while up) and each stretch over ms where
//                           neither it nor the screen changed, and fails
//                           after the match if there was one (Chrome only)
//   ["behind"], ["front"]  another tab opened over the page, which is hidden
//                           then; the page in front again (Chrome only)
//   ["lifecycle", s]        the page "frozen", as Chrome does with one left
//                           behind, or "active" again; said in the output
//                           (Chrome only)
// "--steps -": one step a line on the standard input, each answered by a line
// "step ok" or "step failed: <why>", and the run goes on after a failed one:
// for a check that drives several browsers in turn (util/tab_host_check.sh).
// ${NAME} in a string is a --var's value. The page's console goes to the
// log, a line each. Exits 1 when a step fails, with the page shot to
// ${OUT}/failed.png.
"use strict";
const fs = require("fs");
// **The drives' pages run at full rate** ([WEB_LINK_BEHIND]): a headless
// browser's page counts as unfocused and ran at web_idle_fps (5 frames a
// second), and a streaming world's packets reached it minutes late. A
// nav's address asks for 60 unless it names web_idle_fps itself.
// [KIT_PHONE_EDITING] Kit's editor in its desktop layout, where the drives
// measured their taps, unless the address names kit_ui_mode (the touch
// mode's checks), as util/check_lib.sh's BUILDAT_TEST_KIT_UI_MODE natively;
// floorplanner's fp_ui_mode the same
// And Kit's editor's Fullscreen off whatever the address says: a run never
// takes the screen
function full_rate(u) {
	const url = new URL(u);
	const prefs = url.searchParams.getAll("pref").filter(
		p => !p.startsWith("kit_fullscreen="));
	url.searchParams.delete("pref");
	for (const p of prefs)
		url.searchParams.append("pref", p);
	if (!prefs.some(p => p.startsWith("web_idle_fps=")))
		url.searchParams.append("pref", "web_idle_fps=60");
	if (!prefs.some(p => p.startsWith("kit_ui_mode=")))
		url.searchParams.append("pref", "kit_ui_mode=1");
	if (!prefs.some(p => p.startsWith("fp_ui_mode=")))
		url.searchParams.append("pref", "fp_ui_mode=1");
	url.searchParams.append("pref", "kit_fullscreen=0");
	return url.toString();
}

const args = {vars: {}};
for (let i = 2; i < process.argv.length; i++) {
	const a = process.argv[i];
	if (a === "--var") {
		const [k, ...v] = process.argv[++i].split("=");
		args.vars[k] = v.join("=");
	} else if (a.startsWith("--")) {
		args[a.slice(2)] = process.argv[++i];
	}
}
if (!args.browser || !args.port || !args.steps) {
	console.error("usage: web_drive.js --browser firefox|chrome --port N " +
			"--steps file [--log file] [--var NAME=value ...]");
	process.exit(2);
}
// A browser gone mid-run (killed, crashed) never answers what was sent to
// it, and Node exits 0 with that await left pending: a drive that stopped
// at a step read as passed
process.exitCode = 1;
process.on("beforeExit", () =>
		console.error("web_drive.js: the browser stopped answering"));
const fill = v => typeof v === "string" ?
		v.replace(/\$\{(\w+)\}/g, (_, k) => k in args.vars ? args.vars[k] : "") : v;
const steps = args.steps === "-" ? null :
		JSON.parse(fs.readFileSync(args.steps, "utf8")).map(s => s.map(fill));
const logPath = args.log || "/dev/stdout";
const lines = [];
// Where the next waitlog starts looking: past the line the last one matched
let cursor = 0;
function logLine(t) {
	lines.push(t);
	fs.appendFileSync(logPath, t + "\n");
}

// Keys: WebDriver's code points, and the DevTools protocol's key, code
// and Windows key code
const KEYS = {
	Tab: ["", "Tab", 9], Enter: ["", "Enter", 13],
	Escape: ["", "Escape", 27], Space: [" ", "Space", 32],
	Backspace: ["", "Backspace", 8], Up: ["", "ArrowUp", 38],
	Down: ["", "ArrowDown", 40], Left: ["", "ArrowLeft", 37],
	Right: ["", "ArrowRight", 39],
	PageUp: ["\uE00E", "PageUp", 33], PageDown: ["\uE00F", "PageDown", 34],
	Home: ["\uE011", "Home", 36], End: ["\uE010", "End", 35],
};
// An unshifted punctuation mark's code and virtual key, a US keyboard's
const PUNCT = {".": ["Period", 190], ",": ["Comma", 188], "-": ["Minus", 189],
	"/": ["Slash", 191], ";": ["Semicolon", 186], "=": ["Equal", 187],
	"'": ["Quote", 222], "[": ["BracketLeft", 219], "]": ["BracketRight", 221],
	"\\": ["Backslash", 220], "`": ["Backquote", 192]};
// A chord's modifiers: WebDriver's key value, CDP's modifier bit
const MODS = {Alt: ["\uE00A", 1], Ctrl: ["\uE009", 2], Shift: ["\uE008", 8]};
const chordOf = c => {
	const parts = c.split("+");
	const k = parts.pop();
	for (const m of parts)
		if (!MODS[m])
			throw new Error("chord: " + m + " is not Alt, Ctrl or Shift");
	return [parts, k];
};
for (let n = 1; n <= 12; n++)
	KEYS["F" + n] = [String.fromCharCode(0xE031 + n - 1), "F" + n, 111 + n];

function connect(url) {
	const ws = new WebSocket(url);
	let id = 0;
	const pending = {};
	const handlers = [];
	ws.onmessage = m => {
		const d = JSON.parse(m.data);
		if (d.id && pending[d.id]) {
			pending[d.id](d);
			delete pending[d.id];
		} else if (d.method) {
			for (const h of handlers) h(d);
		}
	};
	const send = (method, params = {}, extra = {}) => new Promise((res, rej) => {
		const i = ++id;
		pending[i] = d => d.error ? rej(new Error(method + ": " +
				JSON.stringify(d.error) + " " + (d.message || ""))) : res(d.result);
		ws.send(JSON.stringify(Object.assign({id: i, method, params}, extra)));
	});
	return new Promise((res, rej) => {
		ws.onopen = () => res({ws, send, on: h => handlers.push(h)});
		ws.onerror = e => rej(new Error("cannot connect to " + url));
	});
}

// What each step does, in each protocol
async function firefox() {
	const c = await connect(`ws://127.0.0.1:${args.port}/session`);
	// WEB_DRIVE_INSECURE=1: a certificate of a check's own CA is taken
	// simplified: the browser's override, not the CA put in the profile
	await c.send("session.new", {capabilities: {alwaysMatch:
			{acceptInsecureCerts: !!process.env.WEB_DRIVE_INSECURE}}});
	c.on(d => {
		if (d.method === "log.entryAdded")
			logLine(d.params.text);
	});
	await c.send("session.subscribe", {events: ["log.entryAdded"]});
	const top = async n => (await c.send("browsingContext.getTree",
			{maxDepth: 0})).contexts[n].context;
	let ctx = await top(0);
	// WEB_DRIVE_VIEWPORT=WxH[@dpr]: another screen, a high-DPI one with @2
	const vp = (process.env.WEB_DRIVE_VIEWPORT || "1200x800")
			.match(/^(\d+)x(\d+)(?:@([\d.]+))?$/);
	if (!vp)
		throw new Error("WEB_DRIVE_VIEWPORT is WxH or WxH@dpr");
	await c.send("browsingContext.setViewport", {context: ctx,
			viewport: {width: +vp[1], height: +vp[2]},
			...(vp[3] ? {devicePixelRatio: +vp[3]} : {})});
	const keys = list => c.send("input.performActions", {context: ctx,
			actions: [{type: "key", id: "k", actions: list}]});
	const press = v => [{type: "keyDown", value: v}, {type: "keyUp", value: v}];
	const ops = {
		nav: u => c.send("browsingContext.navigate", {context: ctx, url: u,
				wait: "complete"}),
		type: t => keys([...t].flatMap(press)),
		key: k => keys(press(KEYS[k] ? KEYS[k][0] : k)),
		holdkey: (k, ms) => {
			const v = [].concat(k).map(x => KEYS[x] ? KEYS[x][0] : x);
			return keys([...v.map(x => ({type: "keyDown", value: x})),
					{type: "pause", duration: ms},
					...v.map(x => ({type: "keyUp", value: x}))]);
		},
		chord: ch => {
			const [mods, k] = chordOf(ch);
			const v = mods.map(m => MODS[m][0]);
			return keys([...v.map(x => ({type: "keyDown", value: x})),
					...press(KEYS[k] ? KEYS[k][0] : k),
					...v.reverse().map(x => ({type: "keyUp", value: x}))]);
		},
		selall: () => keys([{type: "keyDown", value: ""},
				...press("a"), {type: "keyUp", value: ""}]),
		click: (x, y, ms = 50, button = 0) => c.send("input.performActions",
				{context: ctx, actions: [{type: "pointer", id: "m", actions: [
				{type: "pointerMove", x, y}, {type: "pointerDown", button},
				{type: "pause", duration: ms}, {type: "pointerUp", button}]}]}),
		mouse: (x, y) => c.send("input.performActions", {context: ctx,
				actions: [{type: "pointer", id: "m", actions: [
				{type: "pointerMove", x, y}]}]}),
		wheel: (x, y, dy) => c.send("input.performActions", {context: ctx,
				actions: [{type: "wheel", id: "w", actions: [
				{type: "scroll", x, y, deltaX: 0, deltaY: dy}]}]}),
		tap: (x, y) => c.send("input.performActions", {context: ctx,
				actions: [{type: "pointer", id: "t", parameters:
				{pointerType: "touch"}, actions: [
				{type: "pointerMove", x, y}, {type: "pointerDown", button: 0},
				{type: "pause", duration: 50}, {type: "pointerUp", button: 0}]}]}),
		hold: (x, y, ms) => c.send("input.performActions", {context: ctx,
				actions: [{type: "pointer", id: "t", parameters:
				{pointerType: "touch"}, actions: [
				{type: "pointerMove", x, y}, {type: "pointerDown", button: 0},
				{type: "pause", duration: ms}, {type: "pointerUp", button: 0}]}]}),
		drag: (x0, y0, x1, y1, kind) => c.send("input.performActions", {
				context: ctx, actions: [{type: "pointer", id: kind === "touch" ?
				"t" : "m", parameters: {pointerType: kind === "touch" ?
				"touch" : "mouse"}, actions: [
				{type: "pointerMove", x: x0, y: y0},
				{type: "pointerDown", button: 0},
				...[1, 2, 3, 4, 5, 6, 7, 8, 9, 10].map(i => ({type: "pointerMove",
					duration: 50, x: Math.round(x0 + (x1 - x0) * i / 10),
					y: Math.round(y0 + (y1 - y0) * i / 10)})),
				{type: "pointerUp", button: 0}]}]}),
		rdrag: (...a) => ops.button_drag(2, ...a),
		mdrag: (...a) => ops.button_drag(1, ...a),
		button_drag: (button, x0, y0, x1, y1) => c.send("input.performActions", {
				context: ctx, actions: [{type: "pointer", id: "m", actions: [
				{type: "pointerMove", x: x0, y: y0},
				{type: "pointerDown", button},
				...[1, 2, 3, 4, 5, 6, 7, 8, 9, 10].map(i => ({type: "pointerMove",
					duration: 50, x: Math.round(x0 + (x1 - x0) * i / 10),
					y: Math.round(y0 + (y1 - y0) * i / 10)})),
				{type: "pointerUp", button}]}]}),
		shot: async p => {
			const r = await c.send("browsingContext.captureScreenshot", {context: ctx});
			fs.writeFileSync(p, Buffer.from(r.data, "base64"));
		},
		count: async () => (await c.send("browsingContext.getTree",
				{maxDepth: 0})).contexts.length,
		window: async n => {
			const until = Date.now() + 20000;
			for (;;) {
				const t = (await c.send("browsingContext.getTree",
						{maxDepth: 0})).contexts[n];
				if (t) {
					ctx = t.context;
					return;
				}
				if (Date.now() > until)
					throw new Error("no window " + n);
				await new Promise(r => setTimeout(r, 200));
			}
		},
		value: async js => {
			const r = await c.send("script.evaluate", {expression: js,
					target: {context: ctx}, awaitPromise: true});
			if (r.type === "exception")
				throw new Error(r.exceptionDetails.text);
			return r.result && r.result.value;
		},
		eval: js => ops.value(js).then(v => console.log("eval:", JSON.stringify(v)),
				e => console.log("eval: threw", e.message)),
	};
	return {ops, end: async () => {
		await c.send("session.end", {});
		c.ws.close();
	}};
}

async function chrome() {
	const pages = async () => (await (await fetch(
			`http://127.0.0.1:${args.port}/json/list`)).json())
			.filter(t => t.type === "page");
	const page = (await pages())[0];
	// A connection to each window the steps went to, each one's console
	// in the log
	const conns = {};
	const attach = async t => {
		const x = await connect(t.webSocketDebuggerUrl);
		x.on(d => {
			if (d.method === "Runtime.consoleAPICalled")
				logLine(d.params.args.map(a => a.value !== undefined ? a.value :
						a.description).join(" "));
			else if (d.method === "Log.entryAdded")
				logLine("[" + d.params.entry.source + "] " + d.params.entry.text);
			else if (d.method === "Page.loadEventFired" && loaded)
				loaded();
		});
		await x.send("Runtime.enable");
		await x.send("Log.enable");
		await x.send("Page.enable");
		return conns[t.id] = x;
	};
	let loaded = null;
	let c = await attach(page);
	// WEB_DRIVE_VIEWPORT as for Firefox, the screen that size too; TOUCH=1
	// a phone's: touch events and (pointer: coarse)
	const vp = (process.env.WEB_DRIVE_VIEWPORT || "1200x800")
			.match(/^(\d+)x(\d+)(?:@([\d.]+))?$/);
	if (!vp)
		throw new Error("WEB_DRIVE_VIEWPORT is WxH or WxH@dpr");
	const touch = process.env.TOUCH === "1";
	// The screen's sides and orientation, kept over a "viewport"
	let sw = +vp[1], sh = +vp[2], so = null;
	let over = null; // the tab "behind" opened
	let film = null; // where "film" puts the frames
	const metrics = (w, h, o) => {
		so = o || so;
		return c.send("Emulation.setDeviceMetricsOverride", {
			width: w, height: h, deviceScaleFactor: +(vp[3] || 1),
			mobile: touch, screenWidth: sw, screenHeight: sh,
			screenOrientation: so});
	};
	// The screen's orientation by its sides: Chrome's own default reads
	// landscape for a tall phone
	await metrics(sw, sh, {type: sw > sh ? "landscapePrimary" :
			"portraitPrimary", angle: 0});
	// The picker answered here with the "file" step's path, or with nothing
	let file = null;
	await c.send("Page.setInterceptFileChooserDialog", {enabled: true});
	c.on(d => {
		if (d.method !== "Page.fileChooserOpened")
			return;
		logLine("[web_drive] the file picker opened; " + (file || "nothing"));
		if (file)
			c.send("DOM.setFileInputFiles", {files: [file],
					backendNodeId: d.params.backendNodeId});
		file = null;
	});
	// Downloads into ${OUT}, not the user's own directory; the paths of
	// those done, for "downloaded"
	const downloads = [];
	if (args.vars.OUT) {
		await c.send("Browser.setDownloadBehavior", {behavior: "allow",
				downloadPath: args.vars.OUT, eventsEnabled: true});
		c.on(d => {
			if (d.method === "Browser.downloadProgress" &&
					d.params.state === "completed")
				downloads.push(d.params.filePath);
		});
	}
	if (touch)
		await c.send("Emulation.setTouchEmulationEnabled", {enabled: true,
				maxTouchPoints: 5});
	// A chord's modifiers as keys of their own: SDL keeps Ctrl's state from
	// its key's events, not from the flag on the key pressed with it
	const MODKEYS = {Alt: ["Alt", "AltLeft", 18], Ctrl: ["Control", "ControlLeft", 17],
		Shift: ["Shift", "ShiftLeft", 16]};
	const key = async (k, mods = [], ms = 0) => {
		// A digit's code is Digit2, not Key2, which SDL maps to nothing; a
		// punctuation mark's is a US keyboard's (its char code as a key is
		// another key: "." is 46, Delete); a shifted one (":") has only its
		// char
		const [, code, vk] = KEYS[k] || (/[0-9a-z]/i.test(k) ? [k,
				(/[0-9]/.test(k) ? "Digit" : "Key") + k.toUpperCase(),
				k.toUpperCase().charCodeAt(0)] : PUNCT[k] ? [k].concat(PUNCT[k]) :
				[k, "", 0]);
		const name = KEYS[k] ? (k === "Space" ? " " : code) : k;
		const bits = mods.reduce((a, m) => a | MODS[m][1], 0);
		const base = {key: name, code, windowsVirtualKeyCode: vk, modifiers: bits};
		for (const m of mods)
			await c.send("Input.dispatchKeyEvent", {type: "rawKeyDown", key: MODKEYS[m][0],
					code: MODKEYS[m][1], windowsVirtualKeyCode: MODKEYS[m][2], modifiers: bits});
		await c.send("Input.dispatchKeyEvent", Object.assign({type: "rawKeyDown"}, base));
		if (!KEYS[k] && mods.length === 0)
			await c.send("Input.dispatchKeyEvent", {type: "char", text: k});
		if (ms)
			await new Promise(r => setTimeout(r, ms));
		await c.send("Input.dispatchKeyEvent", Object.assign({type: "keyUp"}, base));
		for (const m of mods.slice().reverse())
			await c.send("Input.dispatchKeyEvent", {type: "keyUp", key: MODKEYS[m][0],
					code: MODKEYS[m][1], windowsVirtualKeyCode: MODKEYS[m][2], modifiers: 0});
	};
	const ops = {
		count: async () => (await pages()).length,
		// The first window, or the nth of the others in the browser's list
		window: async n => {
			const until = Date.now() + 20000;
			for (;;) {
				const t = n === 0 ? page :
						(await pages()).filter(p => p.id !== page.id)[n - 1];
				if (t) {
					c = conns[t.id] || await attach(t);
					return;
				}
				if (Date.now() > until)
					throw new Error("no window " + n);
				await new Promise(r => setTimeout(r, 200));
			}
		},
		nav: async u => {
			const done = new Promise(r => loaded = r);
			await c.send("Page.navigate", {url: u});
			await done;
		},
		type: async t => {
			for (const ch of t)
				await key(ch);
		},
		key: k => key(k),
		// A phone's on-screen keyboard's: a named key with no code, as
		// Android's sends Backspace and the arrows; a character as Gboard
		// types it, key code 229 around the text put into the focused field
		vkey: async k => {
			const base = KEYS[k] ? {key: k === "Space" ? " " : KEYS[k][1], code: "",
					windowsVirtualKeyCode: KEYS[k][2]} :
					{key: "Unidentified", code: "", windowsVirtualKeyCode: 229};
			await c.send("Input.dispatchKeyEvent", Object.assign({type: "rawKeyDown"}, base));
			if (!KEYS[k])
				await c.send("Input.insertText", {text: k});
			await c.send("Input.dispatchKeyEvent", Object.assign({type: "keyUp"}, base));
		},
		holdkey: (k, ms) => Promise.all([].concat(k).map(x => key(x, [], ms))),
		selall: () => key("a", ["Ctrl"]),
		chord: ch => {
			const [mods, k] = chordOf(ch);
			return key(k, mods);
		},
		click: async (x, y, ms = 0, b = 0) => {
			const button = ["left", "middle", "right"][b];
			for (const type of ["mouseMoved", "mousePressed", "mouseReleased"]) {
				if (type === "mouseReleased" && ms)
					await new Promise(r => setTimeout(r, ms));
				await c.send("Input.dispatchMouseEvent", {type, x, y,
						button, clickCount: 1});
			}
		},
		mouse: (x, y) => c.send("Input.dispatchMouseEvent", {type: "mouseMoved",
				x, y}),
		wheel: (x, y, dy) => c.send("Input.dispatchMouseEvent", {
				type: "mouseWheel", x, y, deltaX: 0, deltaY: dy}),
		tap: (x, y, n = 1) => Promise.all(Array.from({length: n}, () => [
			c.send("Input.dispatchTouchEvent", {type: "touchStart",
					touchPoints: [{x, y}]}),
			c.send("Input.dispatchTouchEvent", {type: "touchEnd",
					touchPoints: []})]).flat()),
		file: p => {
			if (!fs.existsSync(p))
				throw new Error("no file " + p);
			file = p;
		},
		downloaded: async (name, s = 20) => {
			const until = Date.now() + s * 1000;
			while (!downloads.some(p => p.endsWith("/" + name))) {
				if (Date.now() > until)
					throw new Error("no download " + name + " done (" +
							(downloads.join(", ") || "none") + ")");
				await new Promise(r => setTimeout(r, 200));
			}
		},
		hold: async (x, y, ms) => {
			await c.send("Input.dispatchTouchEvent", {type: "touchStart",
					touchPoints: [{x, y}]});
			await new Promise(r => setTimeout(r, ms));
			await c.send("Input.dispatchTouchEvent", {type: "touchEnd",
					touchPoints: []});
		},
		carry: async (ax0, ay0, ax1, ay1, bx, by, ax2, ay2) => {
			const move = async (x0, y0, x1, y1, extra) => {
				for (let i = 1; i <= 5; i++) {
					await new Promise(r => setTimeout(r, 50));
					await c.send("Input.dispatchTouchEvent", {type: "touchMove",
							touchPoints: [{x: x0 + (x1 - x0) * i / 5,
								y: y0 + (y1 - y0) * i / 5, id: 1}, ...extra]});
				}
			};
			const a1 = {x: ax1, y: ay1, id: 1};
			await c.send("Input.dispatchTouchEvent", {type: "touchStart",
					touchPoints: [{x: ax0, y: ay0, id: 1}]});
			await move(ax0, ay0, ax1, ay1, []);
			await new Promise(r => setTimeout(r, 300));
			await c.send("Input.dispatchTouchEvent", {type: "touchStart",
					touchPoints: [a1, {x: bx, y: by, id: 2}]});
			await new Promise(r => setTimeout(r, 100));
			// touchEnd's points are the ones that lift
			await c.send("Input.dispatchTouchEvent", {type: "touchEnd",
					touchPoints: [{x: bx, y: by, id: 2}]});
			await new Promise(r => setTimeout(r, 500));
			await move(ax1, ay1, ax2, ay2, []);
			await new Promise(r => setTimeout(r, 300));
			await c.send("Input.dispatchTouchEvent", {type: "touchEnd",
					touchPoints: []});
		},
		touch: (type, touchPoints) => c.send("Input.dispatchTouchEvent", {type,
				touchPoints}),
		rdrag: (...a) => ops.mouse_drag("right", 2, ...a),
		ldrag: (...a) => ops.mouse_drag("left", 1, ...a),
		mdrag: (...a) => ops.mouse_drag("middle", 4, ...a),
		mouse_drag: async (button, buttons, x0, y0, x1, y1) => {
			const mouse = (type, x, y) => c.send("Input.dispatchMouseEvent", {type,
					x, y, button, buttons, clickCount: 1});
			await c.send("Input.dispatchMouseEvent", {type: "mouseMoved", x: x0, y: y0});
			await mouse("mousePressed", x0, y0);
			for (let i = 1; i <= 10; i++) {
				await new Promise(r => setTimeout(r, 50));
				await mouse("mouseMoved", Math.round(x0 + (x1 - x0) * i / 10),
						Math.round(y0 + (y1 - y0) * i / 10));
			}
			await mouse("mouseReleased", x1, y1);
		},
		// One finger; a mouse drag is not here yet
		drag: (x0, y0, x1, y1) => ops.fingers(x0, y0, null, null, x1, y1),
		fingers: async (ax0, ay0, bx0, by0, ax1, ay1, bx1, by1) => {
			const a = f => ({x: ax0 + (ax1 - ax0) * f, y: ay0 + (ay1 - ay0) * f,
					id: 1});
			const at = f => bx0 === null ? [a(f)] : [a(f), {x: bx0 +
					(bx1 - bx0) * f, y: by0 + (by1 - by0) * f, id: 2}];
			await c.send("Input.dispatchTouchEvent", {type: "touchStart",
					touchPoints: at(0)});
			for (let i = 1; i <= 10; i++) {
				await new Promise(r => setTimeout(r, 50));
				await c.send("Input.dispatchTouchEvent", {type: "touchMove",
						touchPoints: at(i / 10)});
			}
			await c.send("Input.dispatchTouchEvent", {type: "touchEnd",
					touchPoints: []});
		},
		viewport: (w, h) => metrics(w, h),
		turn: o => {
			const land = o === "landscape";
			const a = Math.min(sw, sh), b = Math.max(sw, sh);
			[sw, sh] = land ? [b, a] : [a, b];
			return metrics(sw, sh, {type: land ? "landscapePrimary" :
					"portraitPrimary", angle: land ? 90 : 0});
		},
		cpu: rate => c.send("Emulation.setCPUThrottlingRate", {rate}),
		film: async dir => {
			if (!dir)
				return c.send("Page.stopScreencast");
			fs.mkdirSync(dir, {recursive: true});
			if (!film) {
				const x = c;
				x.on(d => {
					if (d.method !== "Page.screencastFrame")
						return;
					fs.writeFileSync(`${film}/${Math.round(
							d.params.metadata.timestamp * 1000)}.jpg`,
							Buffer.from(d.params.data, "base64"));
					x.send("Page.screencastFrameAck",
							{sessionId: d.params.sessionId}).catch(() => {});
				});
			}
			film = dir;
			await c.send("Page.startScreencast", {format: "jpeg", quality: 80,
					maxWidth: sw, maxHeight: sh, everyNthFrame: 1});
		},
		behind: async () => {
			over = (await c.send("Target.createTarget",
					{url: "about:blank"})).targetId;
		},
		// The focus a person's click on the tab gives is not given by itself
		front: async () => {
			await c.send("Page.bringToFront");
			await c.send("Target.closeTarget", {targetId: over});
			await c.send("Runtime.evaluate", {expression:
					"window.dispatchEvent(new Event('focus'))"});
		},
		lifecycle: state => c.send("Page.setWebLifecycleState", {state})
				.then(() => console.log("lifecycle:", state)),
		init: js => c.send("Page.addScriptToEvaluateOnNewDocument", {source: js}),
		// The screen and #status, or the loading stripe's line while it is
		// up ([JOIN_STRIPES]), for watch
		look: async () => {
			const r = await c.send("Page.captureScreenshot", {format: "png"});
			const st = await c.send("Runtime.evaluate", {expression:
					"(function(){ var l = document.getElementById('load');" +
					" if(l && l.style.display !== 'none') return" +
					" document.getElementById('load1').textContent;" +
					" return (document.getElementById('status') || {})" +
					".textContent || ''; })()",
					returnByValue: true});
			return {png: r.data, status: st.result.value};
		},
		shot: async p => {
			const r = await c.send("Page.captureScreenshot", {format: "png"});
			fs.writeFileSync(p, Buffer.from(r.data, "base64"));
		},
		value: async js => {
			const r = await c.send("Runtime.evaluate", {expression: js,
					awaitPromise: true, returnByValue: true});
			if (r.exceptionDetails)
				throw new Error(r.exceptionDetails.text);
			return r.result && r.result.value;
		},
		eval: js => ops.value(js).then(v => console.log("eval:", JSON.stringify(v)),
				e => console.log("eval: threw", e.message)),
	};
	return {ops, end: async () => {
		// The tab closed, another left so that the browser stays: the
		// client says that it leaves. The browser is killed next, which a
		// server takes for a lost connection and holds the player's place,
		// as it does for a page left by an address or a link, which Back
		// may bring back ([CLIENT_RESUME])
		await c.send("Target.createTarget", {url: "about:blank"});
		await Promise.race([c.send("Page.close"),
				new Promise(r => setTimeout(r, 5000))]);
		await new Promise(r => setTimeout(r, 300));
		c.ws.close();
	}};
}

// WebKit, Safari's engine ([WEB_MESH_OFF_THREAD]: iOS has no other), over
// Playwright, which starts it itself (headless, no window; --port unused):
// NODE_PATH names Playwright's node_modules. The steps a desktop and a
// phone share; the rest are not here.
async function webkit() {
	const {webkit} = require("playwright");
	const browser = await webkit.launch();
	const vp = (process.env.WEB_DRIVE_VIEWPORT || "1200x800")
			.match(/^(\d+)x(\d+)(?:@([\d.]+))?$/);
	if (!vp)
		throw new Error("WEB_DRIVE_VIEWPORT is WxH or WxH@dpr");
	const touch = process.env.TOUCH === "1";
	const context = await browser.newContext({viewport: {width: +vp[1],
			height: +vp[2]}, deviceScaleFactor: +(vp[3] || 1), hasTouch: touch,
			isMobile: touch});
	// Each window's console in the log, a popup's too
	context.on("page", p => {
		p.on("console", m => logLine(m.text()));
		p.on("pageerror", e => logLine("[pageerror] " + e.message));
	});
	let page = await context.newPage();
	const name = k => KEYS[k] ? (k === "Space" ? " " : KEYS[k][1]) : k;
	const ops = {
		nav: u => page.goto(u, {waitUntil: "load"}),
		type: t => page.keyboard.type(t),
		key: k => page.keyboard.press(name(k)),
		holdkey: async (k, ms) => {
			for (const x of [].concat(k))
				await page.keyboard.down(name(x));
			await new Promise(r => setTimeout(r, ms));
			for (const x of [].concat(k))
				await page.keyboard.up(name(x));
		},
		selall: () => page.keyboard.press("Control+a"),
		chord: ch => {
			const [mods, k] = chordOf(ch);
			return page.keyboard.press(mods.map(m => m === "Ctrl" ? "Control" :
					m).concat(name(k)).join("+"));
		},
		click: (x, y, ms = 0, b = 0) => page.mouse.click(x, y, {delay: ms,
				button: ["left", "middle", "right"][b]}),
		mouse: (x, y) => page.mouse.move(x, y),
		wheel: (x, y, dy) => page.mouse.wheel(0, dy),
		tap: (x, y) => page.touchscreen.tap(x, y),
		shot: p => page.screenshot({path: p}),
		value: js => page.evaluate(js),
		eval: js => ops.value(js).then(v => console.log("eval:", JSON.stringify(v)),
				e => console.log("eval: threw", e.message)),
		count: async () => context.pages().length,
		window: async n => {
			const until = Date.now() + 20000;
			while (!context.pages()[n]) {
				if (Date.now() > until)
					throw new Error("no window " + n);
				await new Promise(r => setTimeout(r, 200));
			}
			page = context.pages()[n];
		},
	};
	return {ops, end: () => browser.close()};
}

// [DRIVE_WAITS] The client fills Module.buildatFrames each frame (a frame
// asked for by Module.buildatRedraw: [CLIENT_IDLE_FRAMES]), and
// on Module.buildatDriveAsk (1 idle, 2 sync) Module.buildatPending ("" for
// nothing) or Module.buildatSyncSent (-1: no server), whose answer is in
// Module.buildatSynced (app.cpp's web_drive_waits())
async function drive_wait(b, op, a) {
	const v = js => b.ops.value(js).catch(() => null);
	const poll = () => new Promise(r => setTimeout(r, 50));
	const until = Date.now() + (op === "frames" ? 60000 : a);
	const over = what => {
		if (Date.now() > until)
			throw new Error(what);
	};
	if (op === "frames") {
		const end = (await v("Module.buildatRedraw = 1, Module.buildatFrames | 0")) + a;
		while ((await v("Module.buildatRedraw = 1, Module.buildatFrames | 0")) < end) {
			over("not " + a + " frames in 60 s");
			await poll();
		}
	} else if (op === "sync") {
		const want = (await v("Module.buildatDriveAsk |= 2, " +
				"Module.buildatSyncSent | 0")) + 1;
		for (;;) {
			const [sent, got] = await v("[Module.buildatSyncSent | 0, " +
					"Module.buildatSynced | 0]") || [0, 0];
			if (sent < 0)
				throw new Error("no server");
			if (sent >= want && got >= want)
				break;
			over("no answer in " + a + " ms");
			await poll();
		}
	} else {
		let left = "no answer from the page";
		for (;;) {
			// Asked from the next frame on, as the native command does
			const f = (await v("Module.buildatRedraw = 1, Module.buildatFrames | 0")) + 1;
			while ((await v("Module.buildatRedraw = 1, Module.buildatFrames | 0")) < f) {
				over("no frame from the page in " + a + " ms");
				await poll();
			}
			await v("Module.buildatPending = null, Module.buildatDriveAsk |= 1");
			let p = null;
			while ((p = await v("Module.buildatPending")) === null &&
					Date.now() <= until)
				await poll();
			if (p === "")
				break;
			left = p === null ? left : p;
			over("not in " + a + " ms: " + left);
		}
	}
	console.log(op + ": done");
}

// [WEB_DRIVE_LABEL_CLICK] The centre of a UI element, in CSS pixels, as
// the native `click <type> "<label>" [x y]` finds it: the client answers
// Module.buildatFind in the next frame (web_drive_waits()), in the
// canvas's pixels; while a UI fit is due (up to half a second after input)
// it waits for the fit, which would move the place ([WB_TOUCH_NEW_PROJECT])
async function find(b, type, label, hx, hy) {
	const cv = "document.getElementById('canvas')";
	// JSON both ways: Firefox's BiDi hands an array back as remote values
	const json = async js => JSON.parse(await b.ops.value(`JSON.stringify(${js})`));
	const [l, t, k] = await json(`(function(){ var c = ${cv},` +
			" r = c.getBoundingClientRect();" +
			" return [r.left, r.top, c.width / r.width]; })()");
	const line = `click ${type} "${label}"` + (hx === undefined ? "" :
			` ${Math.round((hx - l) * k)} ${Math.round((hy - t) * k)}`);
	await b.ops.value(`Module.buildatFound = null, Module.buildatFind = ` +
			JSON.stringify(line));
	const until = Date.now() + 10000;
	let r = null;
	for (;;) {
		while ((r = await json("Module.buildatFound").catch(() => null)) === null) {
			if (Date.now() > until)
				throw new Error("no answer from the page to " + line);
			await new Promise(r => setTimeout(r, 50));
		}
		// Covered for now (a notification over it goes by itself,
		// [KIT_NARROW_RESCALE]): asked again until the deadline
		const mine = typeof r === "string" &&
				r.split("\n").find(s => s.includes(`"${label}" at`));
		const covered = mine && mine.includes("covered by") ||
				typeof r === "string" && r.includes('"load_cover"');
		if (!covered || Date.now() > until)
			break;
		await new Promise(r => setTimeout(r, 200));
		await b.ops.value(`Module.buildatFound = null, Module.buildatFind = ` +
				JSON.stringify(line));
	}
	if (typeof r === "string")
		throw new Error(r);
	return [l + r[0] / k, t + r[1] / k];
}

(async () => {
	const b = args.browser === "firefox" ? await firefox() :
			args.browser === "chrome" ? await chrome() :
			args.browser === "webkit" ? await webkit() : null;
	if (!b) {
		console.error("web_drive.js: --browser is firefox, chrome or webkit");
		process.exit(2);
	}
	let failed = null;
	const touch_at = {};
	const out = args.vars.OUT;
	async function* given() {
		if (steps)
			return yield* steps;
		for await (const l of require("readline").createInterface({input: process.stdin})) {
			failed = null;
			yield JSON.parse(l).map(fill);
			console.log(failed ? "step failed: " + failed.replace(/\n/g, " | ") : "step ok");
		}
	}
	for await (const [op, ...args] of given()) {
		const [a, c] = args;
		console.log("step:", op, a !== undefined ? a : "", c !== undefined ? c : "");
		try {
			if (op === "wait") {
				await new Promise(r => setTimeout(r, a));
			} else if (op === "waitlog" || op === "waitlog_any") {
				const re = new RegExp(a);
				const until = Date.now() + (c || 60) * 1000;
				const from = op === "waitlog" ? cursor : 0;
				for (;;) {
					const i = lines.findIndex((l, k) => k >= from && re.test(l));
					if (i >= 0) {
						if (op === "waitlog")
							cursor = i + 1;
						break;
					}
					if (Date.now() > until)
						throw new Error("no console line matched /" + a + "/");
					await new Promise(r => setTimeout(r, 200));
				}
			} else if (op === "watch") {
				const re = new RegExp(a);
				const until = Date.now() + (c || 60) * 1000, still = args[2];
				const t0 = Date.now(), at = () => ((Date.now() - t0) / 1000).toFixed(1);
				let last = null, since = Date.now(), status = null, over = 0;
				cursor = lines.length;
				const stretch = () => {
					const ms = Date.now() - since;
					if (ms > still) {
						over++;
						console.log(`watch: still ${(ms / 1000).toFixed(1)} s to ${at()} s` +
								` (status "${status}")`);
					}
				};
				for (;;) {
					const l = await b.ops.look();
					if (l.status !== status)
						console.log(`watch: ${at()} s "${l.status}"`);
					if (last === null || l.png !== last || l.status !== status) {
						stretch();
						since = Date.now();
					}
					last = l.png;
					status = l.status;
					const i = lines.findIndex((l, k) => k >= cursor && re.test(l));
					if (i >= 0) {
						cursor = i + 1;
						stretch();
						break;
					}
					if (Date.now() > until)
						throw new Error("no console line matched /" + a + "/");
					await new Promise(r => setTimeout(r, 500));
				}
				if (over)
					throw new Error(`${over} stretches over ${still} ms with nothing changed`);
			} else if (op === "frames" || op === "idle" || op === "sync") {
				await drive_wait(b, op, a);
			} else if (op === "event") {
				await b.ops.value("(Module.buildatEvents = Module.buildatEvents || [])" +
						".push(" + JSON.stringify("event " + a) + ")");
			} else if (op === "until") {
				const until = Date.now() + (c || 20) * 1000;
				while (!await b.ops.value(a).catch(() => false)) {
					if (Date.now() > until)
						throw new Error("never true: " + a);
					await new Promise(r => setTimeout(r, 200));
				}
			} else if (op === "windows") {
				const until = Date.now() + 20000;
				while (await b.ops.count() !== a) {
					if (Date.now() > until)
						throw new Error((await b.ops.count()) + " windows, not " + a);
					await new Promise(r => setTimeout(r, 200));
				}
			} else if ((op === "click" || op === "tap") && typeof a === "string") {
				const [x, y] = await find(b, a, c, args[2], args[3]);
				console.log(op + ": " + a + " \"" + c + "\" at " + x + ", " + y);
				await b.ops[op](x, y);
			} else if (op === "hold" && typeof a === "string") {
				const [x, y] = await find(b, a, c);
				console.log(op + ": " + a + " \"" + c + "\" at " + x + ", " + y);
				await b.ops.hold(x, y, args[2]);
			} else if (op === "drag_by") {
				const [x, y] = await find(b, a, c, args[2], args[3]);
				console.log(op + ": " + a + " \"" + c + "\" from " + x + ", " + y);
				await b.ops.drag(x, y, x + args[4], y + args[5]);
			} else if (op === "drag" && typeof a === "string") {
				const [x, y] = await find(b, a, c);
				console.log(op + ": " + a + " \"" + c + "\" from " + x + ", " + y);
				await b.ops.drag(x, y, ...args.slice(2));
			} else if (op === "touch") {
				// One touch event as it is: its points [x, y, id] or
				// [type, label, id] (where the click by label would go)
				// (a label's place kept from its first: the page does not
				// answer a find while a finger is down)
				const pts = [];
				for (const p of c) {
					const k = p[0] + "\n" + p[1];
					if (typeof p[0] === "string" && !touch_at[k])
						touch_at[k] = await find(b, p[0], p[1]);
					const [x, y] = typeof p[0] === "string" ? touch_at[k] : p;
					pts.push({x, y, id: p[2]});
				}
				console.log("touch: " + a + " " + JSON.stringify(pts));
				if (a !== "find")
					await b.ops.touch(a, pts);
			} else if (op === "at_log") {
				// The last console line matching a: its two numbers (pixels)
				const re = new RegExp(a);
				const l = [...lines].reverse().find(l => re.test(l));
				const m = l && l.match(re);
				if (!m || m.length < 3)
					throw new Error("no console line with a place: /" + a + "/");
				if (c === "click" || c === "rclick" || c === "box") {
					const [l, t, k] = JSON.parse(await b.ops.value("JSON.stringify(" +
							"(function(){ var c = document.getElementById('canvas')," +
							" r = c.getBoundingClientRect();" +
							" return [r.left, r.top, c.width / r.width]; })())"));
					const x = l + (Number(m[1]) + (args[4] || 0)) / k,
							y = t + (Number(m[2]) + (args[5] || 0)) / k;
					console.log(c + " at " + x.toFixed(1) + ", " + y.toFixed(1) +
							" CSS (the page's line, canvas/CSS " + k.toFixed(2) + ")");
					if (c === "box")
						await b.ops.drag(Math.round(x), Math.round(y),
								Math.round(x + args[2] / k), Math.round(y + args[3] / k));
					else
						await b.ops.click(Math.round(x), Math.round(y), 50,
								c === "click" ? 0 : 2);
					continue;
				}
				const x = Number(m[1]) + (args[4] || 0),
						y = Number(m[2]) + (args[5] || 0);
				console.log(c + " at " + x + ", " + y + " (the page's line)");
				if (c === "tap")
					await b.ops.tap(x, y);
				else
					await b.ops.drag(x, y, x + args[2], y + args[3]);
			} else if (op === "nav") {
				await b.ops.nav(full_rate(args[0]));
			} else if (b.ops[op]) {
				await b.ops[op](...args);
			} else {
				throw new Error("no such step");
			}
		} catch (e) {
			failed = op + ": " + e.message;
			// What the page showed when it failed: a tap at a stale
			// position reads as "no line matched" otherwise
			if (out)
				await b.ops.shot(out + "/failed.png").catch(() => {});
			if (steps)
				break;
		}
	}
	await b.end().catch(() => {});
	if (failed) {
		console.error("web_drive.js: " + failed);
		process.exit(1);
	}
	process.exit(0);
})().catch(e => {
	console.error("web_drive.js: " + e.message);
	process.exit(1);
});
