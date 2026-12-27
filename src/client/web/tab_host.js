// [TAB_HOST] **A game in this tab, played by friends**: their browsers'
// clients in the server that runs in the host's page (index.html's
// start_local()), over WebRTC data channels. This is the page's part, on
// both sides: the introduction service (apps/tab_service; doc/tab_service.txt
// has its messages), the sealed boxes that go through it, the channels, and
// the panel a player is asked and told in. doc/tab_host.txt is for players
// and for who runs a page.
//
// Nothing here contacts anybody before the host presses "Let friends join"
// or a guest who opened a #tab= link presses Join. The host's button is in
// the page's own panel and not in the client's UI: a game's scripts draw
// and press there, and may only ask for the panel (op() below).
//
// The boxes: what the two sides say through the service is sealed with keys
// made from the link's secret, so that the service neither reads it nor puts
// itself between them (the WebRTC certificates' fingerprints are in it). All
// WebCrypto, HKDF-SHA-256 and AES-256-GCM:
//   K0 = HKDF(secret, salt: GAME, info: "buildat-tab/1 knock")
//   Kg = HKDF(secret, salt: Ng Nh, info: "buildat-tab/1 guest" GAME)
//   Kh = HKDF(secret, salt: Ng Nh, info: "buildat-tab/1 host" GAME)
//   knock   K0, 12 random IV bytes in front   {"n": Ng}
//   accept  K0, the same                      {"n": Nh, "ng": Ng}
//   guest   Kg, the IV a counter from 0       {"sdp"} or {"candidate"}
//   host    Kh, the same                      the same
// with "buildat-tab/1 <the box's kind>" GAME as additional data; base64url.
// One that does not open ends the attempt; a knock's is not answered.
window.BuildatTab = (function(){
	'use strict';
	var GAME = '[A-Z2-7]{26}', SECRET = '[A-HJ-NP-Z2-9]{26}';
	var LINK = new RegExp('^#tab=(' + GAME + ')\\.(' + SECRET + ')$');
	var V = 'buildat-tab/1 ';
	// A channel's messages, and what is let wait in it
	var CHUNK = 16384, HIGH = 1 << 20, LOW = 1 << 18;
	var MAX_GUESTS = 8, OPEN_S = 30;
	var ICE_URL = /^(stun|turn|turns):[A-Za-z0-9.\-\[\]:]{1,253}(\?transport=(udp|tcp))?$/;
	var LOST = 'the connection to the host was lost';
	var RELAY_OFF = 'The relay is not available now. ';
	var RELAY_USED = 'This game\'s free relay is used up for today. ';
	var ELSEWHERE = 'Another network, or the same Wi-Fi as the host, may work.';

	// The service's address and its privacy text's, by configure()
	var service_url = 'wss://connect.buildat.org/v1/tab';
	var service_name = 'connect.buildat.org', privacy = '';
	// url: https://host[:port] (http:// for a loopback one), as the other
	// default hosts are given
	function configure(url, privacy_url){
		if(url){
			service_url = url.replace(/^http/, 'ws').replace(/\/+$/, '') + '/v1/tab';
			service_name = url.replace(/^https?:\/\//, '').replace(/\/+$/, '');
		}
		privacy = privacy_url || '';
	}

	function kept(key, value){
		try {
			if(value === undefined)
				return JSON.parse(sessionStorage.getItem(key));
			if(value === null)
				sessionStorage.removeItem(key);
			else
				sessionStorage.setItem(key, JSON.stringify(value));
		} catch(e){}
		return null;
	}
	function log(t){ console.log('tab: ' + t); }
	function seconds(at){ return Math.max(1, Math.ceil((at - Date.now()) / 1000)); }

	// ---- The boxes
	var enc = new TextEncoder(), dec = new TextDecoder();
	function b64(b){
		return btoa(String.fromCharCode.apply(null, b)).replace(/\+/g, '-')
				.replace(/\//g, '_').replace(/=+$/, '');
	}
	function unb64(s){
		if(typeof s !== 'string' || !/^[A-Za-z0-9_-]*$/.test(s))
			throw new Error('not base64url');
		return Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')),
				function(c){ return c.charCodeAt(0); });
	}
	function random(n){ return crypto.getRandomValues(new Uint8Array(n)); }
	function nonce(s){
		var b = unb64(s);
		if(b.length !== 16)
			throw new Error('not a nonce');
		return b;
	}
	async function derive(secret, salt, info){
		var k = await crypto.subtle.importKey('raw', enc.encode(secret), 'HKDF',
				false, ['deriveKey']);
		return crypto.subtle.deriveKey({name: 'HKDF', hash: 'SHA-256', salt: salt,
				info: enc.encode(V + info)}, k, {name: 'AES-GCM', length: 256},
				false, ['encrypt', 'decrypt']);
	}
	function knock_key(game, secret){
		return derive(secret, enc.encode(game), 'knock');
	}
	async function signal_keys(game, secret, ng, nh){
		var salt = new Uint8Array(32);
		salt.set(ng);
		salt.set(nh, 16);
		return {guest: await derive(secret, salt, 'guest' + game),
				host: await derive(secret, salt, 'host' + game)};
	}
	function counter(n){
		var iv = new Uint8Array(12);
		new DataView(iv.buffer).setUint32(8, n);
		return iv;
	}
	function gcm(kind, game, iv){
		return {name: 'AES-GCM', iv: iv, additionalData: enc.encode(V + kind + game)};
	}
	// n: the signal's number; none for a knock and an accept, whose IV goes
	// along (iv: a check's own)
	async function seal(key, kind, game, value, n, iv){
		var own = n === undefined ? iv || random(12) : counter(n);
		var c = new Uint8Array(await crypto.subtle.encrypt(gcm(kind, game, own),
				key, enc.encode(JSON.stringify(value))));
		if(n !== undefined)
			return b64(c);
		var all = new Uint8Array(12 + c.length);
		all.set(own);
		all.set(c, 12);
		return b64(all);
	}
	async function open(key, kind, game, box, n){
		var b = unb64(box), iv = n === undefined ? b.slice(0, 12) : counter(n);
		var v = JSON.parse(dec.decode(await crypto.subtle.decrypt(
				gcm(kind, game, iv), key, n === undefined ? b.slice(12) : b)));
		if(!v || typeof v !== 'object')
			throw new Error('not an object');
		return v;
	}

	// ---- The service's connection
	// on: {open(), msg(m), gone(why)}. A ping is answered here, from the
	// message's own event: a hidden page's timers may run once a minute
	function service(on){
		var ws, over = false, heard = Date.now(), opened = false, timer;
		function gone(why){
			if(over)
				return;
			over = true;
			clearInterval(timer);
			try { ws.close(); } catch(e){}
			on.gone(why);
		}
		try {
			ws = new WebSocket(service_url);
		} catch(e){
			setTimeout(gone, 0, String(e));
			timer = 0;
			return {send: function(){}, close: function(){ over = true; }};
		}
		ws.binaryType = 'arraybuffer';
		ws.onopen = function(){
			opened = true;
			heard = Date.now();
			on.open();
		};
		ws.onmessage = function(e){
			var m;
			heard = Date.now();
			try {
				m = JSON.parse(typeof e.data === 'string' ? e.data :
						dec.decode(e.data));
			} catch(x){}
			if(over || !m || typeof m !== 'object')
				return;
			if(m.op === 'ping')
				ws.send('{"op":"pong"}');
			else
				on.msg(m);
		};
		ws.onclose = function(e){ gone(e.reason || 'closed'); };
		// It pings every 25 s; an address that answers nothing at all is not
		// waited for as long as the browser would
		timer = setInterval(function(){
			if(Date.now() - heard > (opened ? 90000 : 15000))
				gone('silent');
		}, 5000);
		return {
			send: function(m){
				if(!over && ws.readyState === 1)
					ws.send(JSON.stringify(m));
			},
			close: function(){
				over = true;
				clearInterval(timer);
				ws.close();
			},
		};
	}

	// ---- One attempt's connection: the signals both ways, each sealed and
	// opened in turn (a box is numbered)
	function attempt(o){ // {game, side, keys, servers, relay, send(box), fail(why)}
		var theirs = o.side === 'host' ? 'guest' : 'host';
		var out = Promise.resolve(), into = out, n_out = 0, n_in = 0, over = false;
		var urls = 0;
		var servers = (Array.isArray(o.servers) ? o.servers : []).map(function(s){
			var u = [].concat(s && s.urls || []).filter(function(u){
				return typeof u === 'string' && ICE_URL.test(u) && urls++ < 4;
			});
			return u.length && {urls: u, username: String(s.username || ''),
					credential: String(s.credential || '')};
		}).filter(Boolean);
		var relayed = servers.some(function(s){ return /^turn/.test(s.urls.join()); });
		var pc = new RTCPeerConnection({iceServers: servers,
				iceTransportPolicy: o.relay ? 'relay' : 'all'});
		function fail(why){
			if(over)
				return;
			over = true;
			o.fail(why);
		}
		function signal(v){
			// (the service passes 40 of a side's)
			if(over || n_out >= 40)
				return;
			var n = n_out++;
			out = out.then(function(){
				return seal(o.keys[o.side], o.side, o.game, v, n);
			}).then(function(box){
				if(!over)
					o.send(box);
			}).catch(fail);
		}
		// By the relay only, the relay's address is all that is said
		pc.onicecandidate = function(e){
			var c = e.candidate && e.candidate.candidate && e.candidate.toJSON();
			if(!c || o.relay && !/ typ relay( |$)/.test(c.candidate))
				return;
			if(o.relay)
				c.candidate = c.candidate.replace(/ raddr \S+ rport \d+/,
						' raddr 0.0.0.0 rport 9');
			signal({candidate: c});
		};
		// Said before it is set: the candidates come after that
		async function say(sdp){
			signal({sdp: sdp.sdp});
			await pc.setLocalDescription(sdp);
		}
		return {
			pc: pc,
			relayed: relayed,
			offer: function(){ pc.createOffer().then(say).catch(fail); },
			signal: function(box){
				var n = n_in++;
				into = into.then(async function(){
					if(over)
						return;
					var v = await open(o.keys[theirs], theirs, o.game, box, n);
					if(typeof v.sdp === 'string'){
						if(/^m=(?!application )/m.test(v.sdp))
							throw new Error('more than a data channel is offered');
						await pc.setRemoteDescription({type: o.side === 'host' ?
								'offer' : 'answer', sdp: v.sdp});
						if(o.side === 'host')
							await say(await pc.createAnswer());
					} else if(v.candidate)
						await pc.addIceCandidate(v.candidate).catch(function(){});
				}).catch(fail);
			},
			// Its channel is open: what is heard from now on is the channel's
			done: function(){ over = true; },
			end: function(){
				over = true;
				pc.close();
			},
		};
	}

	// ---- A data channel as a stream of bytes
	// on: {open(), data(Uint8Array), room(), gone(why)}; counted: what comes
	// is held to twice the rates that the server holds a guest to
	// (network_web.cpp): the server's rule acts first, and keeps them out for a
	// while; this one is for when its thread stands
	var RATES = [[4000, 40000], [2 << 20, 32 << 20]]; // [a second, burst]
	function stream(pc, dc, on, counted){
		var q = [], queued = 0, over = false, closing = 0, away = 0;
		var left = [RATES[0][1], RATES[1][1]], left_at = Date.now();
		function too_much(bytes){
			var now = Date.now(), s = Math.max(0, now - left_at) / 1000;
			left_at = now;
			return [1, bytes].filter(function(n, i){
				left[i] = Math.min(RATES[i][1], left[i] + s * RATES[i][0]) - n;
				return left[i] < 0;
			}).length > 0;
		}
		dc.binaryType = 'arraybuffer';
		dc.bufferedAmountLowThreshold = LOW;
		function end(why){
			if(over)
				return;
			over = true;
			clearTimeout(closing);
			clearTimeout(away);
			q = [];
			pc.close();
			on.gone(why);
		}
		function pump(){
			while(!over && q.length && dc.readyState === 'open' &&
					dc.bufferedAmount < HIGH){
				queued -= q[0].length;
				try {
					dc.send(q.shift());
				} catch(e){
					return end(LOST);
				}
			}
			if(closing && !q.length)
				dc.close();
		}
		dc.onopen = function(){ on.open(); };
		dc.onclose = function(){ end(LOST); };
		dc.onbufferedamountlow = function(){
			pump();
			if(!over && on.room)
				on.room();
		};
		dc.onmessage = function(e){
			if(over || closing)
				return;
			if(!(e.data instanceof ArrayBuffer) || e.data.byteLength > CHUNK)
				return end('it sent what is no part of a game');
			if(counted && too_much(e.data.byteLength))
				return end('it sent too much');
			on.data(new Uint8Array(e.data));
		};
		pc.onconnectionstatechange = function(){
			var s = pc.connectionState;
			clearTimeout(away);
			if(s === 'failed' || s === 'closed')
				end(LOST);
			else if(s === 'disconnected') // (it may come back)
				away = setTimeout(end, 15000, LOST);
		};
		return {
			data: function(d){
				if(over || closing)
					return;
				for(var i = 0; i < d.length; i += CHUNK)
					q.push(d.subarray(i, i + CHUNK));
				queued += d.length;
				pump();
			},
			buffered: function(){ return over ? 0 : queued + dc.bufferedAmount; },
			// Once what is in it is sent, and in 5 s whatever is
			close: function(){
				if(over || closing)
					return;
				closing = setTimeout(end, 5000, 'closed');
				pump();
			},
			end: end,
		};
	}

	// ---- The screen kept on while on() says so and the page is in front
	function keep_screen(on){
		var lock = null;
		function ask(){
			if(lock && !on()){
				if(lock.release)
					lock.release();
				lock = null;
			}
			if(lock || !on() || !navigator.wakeLock ||
					document.visibilityState !== 'visible')
				return;
			lock = {};
			navigator.wakeLock.request('screen').then(function(w){
				lock = w;
				w.onrelease = function(){ lock = null; };
				ask();
			}, function(){ lock = null; });
		}
		document.addEventListener('visibilitychange', ask);
		return ask;
	}

	// ---- The panel (index.html's #tab)
	// what: [text | {tag, text, ...}], each a paragraph; buttons: [[text, f]],
	// the first the form's own (Enter)
	var form = document.getElementById('tab'), guard = 0;
	// **A press meant for the game under it** is not taken: a panel's buttons
	// work once it has been seen for GUARD ms with nothing pressed
	var GUARD = 800;
	function guarded(on){
		clearTimeout(guard);
		guard = on && setTimeout(function(){
			guard = 0;
			form.querySelectorAll('button').forEach(function(b){
				b.disabled = false;
			});
		}, GUARD);
	}
	['pointerdown', 'keydown', 'visibilitychange'].forEach(function(e){
		window.addEventListener(e, function(){
			if(guard)
				guarded(true);
		}, true);
	});
	// The keys are the panel's while they go to it (SDL hears the window's)
	['keydown', 'keyup', 'keypress'].forEach(function(e){
		window.addEventListener(e, function(ev){
			if(form.contains(ev.target))
				ev.stopImmediatePropagation();
		}, true);
	});
	function panel(what, buttons, small){
		form.textContent = '';
		form.className = small ? 'small' : '';
		what.forEach(function(t){
			if(!t)
				return;
			var p = document.createElement('p');
			if(typeof t === 'string')
				p.textContent = t;
			else
				p.appendChild(t);
			form.appendChild(p);
		});
		var row = document.createElement('p');
		(buttons || []).forEach(function(b, i){
			var e = document.createElement('button');
			e.type = i ? 'button' : 'submit';
			e.textContent = b[0];
			e.disabled = true;
			if(i)
				e.onclick = b[1];
			row.appendChild(e);
		});
		form.onsubmit = function(){
			if(buttons && buttons.length && !guard)
				buttons[0][1]();
			return false;
		};
		if(row.firstChild)
			form.appendChild(row);
		guarded(!!row.firstChild);
		form.style.display = 'block';
	}
	function hide(){
		guarded(false);
		form.style.display = 'none';
		form.textContent = '';
		document.getElementById('canvas').focus({preventScroll: true});
	}
	function shown(){ return form.style.display === 'block'; }
	function title(t){
		var e = document.createElement('b');
		e.textContent = t;
		return e;
	}
	function check(text, on){
		var l = document.createElement('label'), i = document.createElement('input');
		i.type = 'checkbox';
		i.name = 'relay';
		i.checked = !!on;
		l.appendChild(i);
		l.appendChild(document.createTextNode(' ' + text));
		return l;
	}
	function who(){
		var s = document.createElement('small');
		s.textContent = service_name + (service_name === 'connect.buildat.org' ?
				', run by the Buildat project,' : '') + ' introduces the two ' +
				'browsers to each other. It sees their IP addresses and when ' +
				'they connect. It does not see the game. Where the two cannot ' +
				'connect directly, and with "relay only", a relay run by the ' +
				'same passes the game on, encrypted: it cannot read it. ';
		if(privacy){
			var a = document.createElement('a');
			a.href = privacy;
			a.target = '_blank';
			a.rel = 'noopener';
			a.textContent = 'Privacy';
			s.appendChild(a);
		}
		return s;
	}
	function impossible(){
		return !window.RTCPeerConnection ? 'This browser cannot connect to ' +
				'other browsers (it has no WebRTC, or it is turned off).' :
				!window.crypto || !crypto.subtle ? 'This page has to be opened ' +
				'by its https:// address for this.' : '';
	}
	var PHONE = window.matchMedia && matchMedia('(pointer: coarse)').matches;
	var APPLE = /iPhone|iPad|iPod/.test(navigator.userAgent) ||
			(/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);

	// ---- **The host's side**. p: start_local()'s pipe to the server in this
	// page. What gives op(what), the client's word (accounts.lua's invite
	// page), which answers how it stands, as JSON:
	//   {on, ready, text, base, share}   base: the link's start
	// what: "state"; "ask", the panel shown; "stop", asked in the panel too
	// while friends are in; "share", the browser's share sheet with the link
	function host(p){
		// {relay, name: the game's, left: when a page that hosted was left},
		// for the page after it (resume())
		var KEY = 'buildat_tab_host';
		var S = {on: false, ready: false, text: '', relay: false};
		var link = null, k0 = null, ws = null, tries = 0, retry = null, retry_at = 0;
		var conns = {}, bad = {}, release = null;
		var in_game = 0;
		var wake = keep_screen(function(){ return S.on && in_game > 0; });
		function say(text, ready){
			if(text && S.text !== text)
				log('host: ' + text);
			S.text = text;
			S.ready = !!ready;
		}
		function state(){
			return JSON.stringify({on: S.on, ready: S.ready, text: S.text +
					(retry ? ' Trying again in ' + seconds(retry_at) + ' s.' : ''),
					base: location.origin + location.pathname,
					share: !!navigator.share});
		}
		function drop_ws(){
			clearTimeout(retry);
			retry = null;
			if(ws){
				ws.send({op: 'unhost'});
				ws.close();
			}
			ws = null;
			// Those not in yet went by it
			for(var id in conns)
				if(!conns[id].open)
					drop(id);
		}
		function keep(left){
			kept(KEY, S.on ? {relay: S.relay, name: S.name, left: left} : null);
		}
		function off(text){
			S.on = false;
			keep();
			drop_ws();
			say(text || '');
			log('host: off');
			if(release)
				release();
			release = null;
			wake();
		}
		function again(text, s){
			var wait = s || [1, 2, 4, 8][tries] || 15;
			tries++;
			if(!s)
				wait *= 1 + Math.random() / 3;
			clearTimeout(retry);
			retry_at = Date.now() + wait * 1000;
			retry = setTimeout(connect, wait * 1000);
			say(text);
		}
		function connect(){
			clearTimeout(retry);
			retry = null;
			if(!S.on || ws || (navigator.locks && !release))
				return;
			if(!link)
				return say('Waiting for the game\'s link...');
			if(!tries)
				say('Connecting to the introduction service...');
			var me = ws = service({
				open: function(){ me.send({op: 'host', v: 1, token: link.token}); },
				msg: message,
				gone: function(why){
					if(ws !== me)
						return;
					ws = null;
					for(var id in conns)
						if(!conns[id].open)
							drop(id);
					if(why === 'replaced')
						return off('This game was opened to friends in another ' +
								'tab or window, which has it now.');
					if(why === 'old_version')
						return off('Reload the page to update: the introduction ' +
								'service does not take this version of it.');
					if(why === 'bad_token')
						return off('The introduction service does not take this ' +
								'game\'s link. Make a new link.');
					log('host: the service is gone: ' + why);
					again('Not ready: the introduction service (' + service_name +
							') is not reachable.' + (in_game ? ' Friends in the ' +
							'game play on.' : ''));
				},
			});
		}
		var ERRORS = {
			busy: 'The service that connects friends is full right now. Your ' +
					'game goes on; try the link again later.',
			too_many_games: 'Too many games are hosted from your network right now.',
			slow_down: 'The introduction service asks to wait.',
		};
		function message(m){
			var c = conns[m.conn];
			if(m.op === 'hosting'){
				tries = 0;
				var caps = m.caps || {};
				if(S.relay && (m.relay === false || caps.relay_mb_left <= 0)){
					// (asked again every ten minutes: it does not say so by
					// itself, and takes only so many an hour from one address)
					retry_at = Date.now() + 600000;
					retry = setTimeout(function(){
						drop_ws();
						connect();
					}, 600000);
					return say('Nobody can join now: you chose the relay only, and ' +
							(m.relay === false ? 'the relay is not available' :
							'today\'s free relay is used up for this game') +
							'. To let in those who can connect directly, press ' +
							'Stop, and let friends join with that tick off.');
				}
				say('Ready: friends can join by the link.' + (m.relay === false ?
						' The relay is not available now, so only those who can ' +
						'connect directly can.' : caps.relay_mb_left <= 0 ?
						' Today\'s free relay is used up for this game. Friends ' +
						'who can connect directly still can.' : ''), true);
			} else if(m.op === 'knock')
				knock(m);
			else if(m.op === 'ice' && c && !c.a && c.keys)
				ice(m.conn, c, m);
			else if(m.op === 'signal' && c && c.a)
				c.a.signal(m.box);
			else if(m.op === 'error' && c && !c.open)
				drop(m.conn);
			else if(m.op === 'error' && !m.conn && ERRORS[m.code]){
				// Not registered, with the connection open: a new one, later
				var text = ERRORS[m.code];
				ws.close();
				ws = null;
				again(text, Math.min(Math.max(+m.retry || 30, 1), 3600));
			}
		}
		function drop(id){
			var c = conns[id];
			delete conns[id];
			if(!c)
				return;
			clearTimeout(c.clock);
			if(c.a)
				c.a.end();
		}
		async function knock(m){
			var c = conns[m.conn], me = ws, game = link.game, secret = link.secret;
			var from = String(m.from);
			// Given out again, as nobody answered
			if(c && c.answer)
				return ws.send(c.answer);
			if(c || typeof m.conn !== 'string' || !/^[A-Za-z0-9_-]{1,64}$/.test(m.conn) ||
					!/^[A-Za-z0-9_-]{1,32}$/.test(from) || bad[from] >= 10)
				return;
			if(Object.keys(conns).length >= MAX_GUESTS)
				return ws.send({op: 'refuse', conn: m.conn, why: 'full'});
			c = conns[m.conn] = {from: from};
			c.clock = setTimeout(function(){
				log('host: a guest did not get through');
				drop(m.conn);
			}, OPEN_S * 1000);
			var v, k, ng, nh = random(16), box;
			// (a promise: a new link made meanwhile has its own)
			k0 = k0 || knock_key(game, secret);
			try {
				k = await k0;
				v = await open(k, 'knock', game, m.box);
				ng = nonce(v.n);
			} catch(e){
				// Not answered: it has another secret than this link's
				bad[from] = (bad[from] || 0) + 1;
				log('host: a knock with another secret');
				return drop(m.conn);
			}
			c.game = game;
			try {
				c.keys = await signal_keys(game, secret, ng, nh);
				box = await seal(k, 'accept', game, {n: b64(nh), ng: v.n});
			} catch(e){
				log('host: a knock\'s answer: ' + e);
				return drop(m.conn);
			}
			if(conns[m.conn] !== c || ws !== me)
				return;
			log('host: a guest is let in');
			ws.send(c.answer = {op: 'accept', conn: m.conn, box: box});
		}
		function ice(id, c, m){
			var me = ws, g = null, ch = null;
			try {
				c.a = attempt({game: c.game, side: 'host', keys: c.keys,
						servers: m.servers, relay: S.relay,
						send: function(box){
					me.send({op: 'signal', conn: id, box: box});
				}, fail: function(why){
					log('host: a guest\'s connection: ' + why);
					drop(id);
				}});
			} catch(e){
				log('host: ' + e);
				return drop(id);
			}
			c.a.pc.ondatachannel = function(e){
				if(ch)
					return ch.end('it opened another channel');
				if(e.channel.label !== 'buildat' || !e.channel.ordered)
					return drop(id);
				var opened = function(){
					if(c.open || conns[id] !== c)
						return;
					clearTimeout(c.clock);
					c.open = true;
					in_game++;
					c.a.done();
					me.send({op: 'done', conn: id});
					log('host: a guest\'s channel is open');
					g = p.guest(c.from, ch);
					if(!g)
						ch.close();
					wake();
				};
				ch = stream(c.a.pc, e.channel, {
					open: opened,
					data: function(d){
						opened();
						if(g)
							g.data(d);
					},
					room: function(){
						if(g)
							g.room();
					},
					gone: function(why){
						if(c.open)
							in_game--;
						log('host: a guest\'s channel is gone: ' + why);
						if(g)
							g.close();
						if(conns[id] === c)
							drop(id);
						wake();
					},
				}, true);
				if(e.channel.readyState === 'open')
					opened();
			};
		}
		// The server's link, at first, as it changes and null
		p.on_host = function(l){
			if(typeof l === 'string')
				l = JSON.parse(l);
			if(l && l.name && S.on && S.name && S.name !== l.name)
				// (a switch: this page is about to be loaded again, and the
				// next one asks by the name of the game that was opened)
				l = null;
			if(l && l.name){
				S.name = String(l.name);
				if(S.on)
					keep();
				resume();
			}
			if(l && link && l.token === link.token && l.secret === link.secret)
				return;
			link = l && new RegExp('^' + GAME + '$').test(l.game) &&
					new RegExp('^' + SECRET + '$').test(l.secret) ? l : null;
			k0 = null;
			bad = {};
			drop_ws();
			tries = 0;
			connect();
		};
		// A lock of the browser's, held while it hosts: a second tab of the
		// app has the same saves, and so the same link. After a reload the
		// page before may have it for a moment yet
		function start(relay){
			S.on = true;
			S.relay = relay;
			keep();
			tries = 0;
			say('Connecting to the introduction service...');
			var asked = 0;
			(function ask(){
				if(!S.on || release)
					return;
				if(!navigator.locks)
					return connect();
				navigator.locks.request('buildat-tab-host', {ifAvailable: true},
						function(l){
					if(!S.on)
						return;
					if(l)
						return new Promise(function(r){
							release = r;
							connect();
						});
					if(asked++ < 10)
						setTimeout(ask, 500);
					else
						off('A game is open to friends in another tab of this ' +
								'browser already. Press Stop there, or close it, ' +
								'first.');
				});
			})();
		}
		// before: the game that friends were in, when it is asked by itself
		function show(before){
			var no = impossible();
			if(no)
				return panel([title('Let friends join'), no], [['Close', hide]]);
			var relay = check('Use the relay only: they do not see your address; ' +
					'theirs you may still see, unless they choose it too. The ' +
					'game may be slower.', S.relay);
			panel([title('Let friends join'),
				S.text && !S.on ? S.text : '',
				before === undefined ? '' : before === S.name ? 'Friends were in ' +
				'this game. Let them in again?' : 'Friends were in ' +
				(before ? '"' + before + '"' : 'the game before') + '. Let them into this one too?',
				'Friends open a link and play in this game, with a name alone. ' +
				'The game runs in this tab: keep it open and in front. When it ' +
				'is closed, the game ends for everybody.',
				PHONE ? 'Keep this page open and in front. If you leave it or the ' +
				'phone locks, your friends may drop out.' : '',
				APPLE ? 'Hosting on an iPhone or an iPad is untested.' : '',
				'Friends connect to this browser directly, so you and they can ' +
				'see each other\'s IP address.', relay, who()],
				[['Let friends join', function(){
					var r = relay.firstChild.checked;
					hide();
					start(r);
				}], ['Cancel', hide]]);
			log('host: asked' + (before === undefined ? '' : ' by itself'));
		}
		// **On by itself only after a reload of this tab with the same game in
		// it.** Another game's makers did not ask for it, nor did a tab that is
		// a copy or that the browser brought back: there the panel asks, but
		// not where the tab before is there and hosts. Once the game's name is
		// known, and only while the page is young: a game opened later in it
		// is opened anew
		var was = impossible() ? null : kept(KEY);
		var nav = (performance.getEntriesByType('navigation') || [])[0];
		var reload = !!was && Date.now() - was.left < 60000 && !!nav &&
				nav.type === 'reload';
		if(was)
			kept(KEY, {relay: was.relay, name: was.name});
		window.addEventListener('pagehide', function(){
			if(S.on)
				keep(Date.now());
		});
		function resume(){
			var w = was;
			was = null;
			if(!w || S.on)
				return;
			if(reload && performance.now() < 60000 && w.name === S.name)
				return start(!!w.relay);
			kept(KEY, null);
			S.relay = !!w.relay;
			var ask = function(l){
				if(l && !S.on && !shown())
					show(String(w.name || ''));
			};
			if(navigator.locks)
				navigator.locks.request('buildat-tab-host', {ifAvailable: true}, ask);
			else
				ask(true);
		}
		function stop(){
			off();
			// Those in the game out, and the server let to answer
			// "Invite friends" as before
			p.host(false);
			p.host(true);
		}
		p.host(true);
		return function(what){
			if(what === 'ask' && !S.on && !shown())
				show();
			else if(what === 'stop' && S.on && !in_game)
				stop();
			else if(what === 'stop' && S.on && !shown())
				panel([title('Stop?'), (in_game > 1 ? in_game + ' friends are' :
					'A friend is') + ' in the game. They are out when you stop. ' +
					'The link works again when you let friends join again.'],
					[['Stop', function(){
						hide();
						stop();
					}], ['Cancel', hide]]);
			else if(what === 'share' && link && navigator.share)
				navigator.share({title: document.title, text: 'Join my game',
						url: location.origin + location.pathname + '#tab=' +
						link.game + '.' + link.secret}).catch(function(){});
			return state();
		};
	}

	// ---- **The guest's side**. hash: the address's "#tab=..."; o: {name: the
	// one used last, name_ok: a regex, named(name) once it is asked, joined():
	// the channel is open, the client may start}. What it gives:
	//   pipe           as start_local()'s, for the client's stream
	//   ready()        the client is loaded: joins begin (the host's server
	//                  waits 10 s for a client's first word)
	//   lost(reason)   the client's connection ended: whether the page joins
	//                  again by itself, which it then says and does
	function guest(hash, o){
		var KEY = 'buildat_tab_guest';
		var m = LINK.exec(hash), game = m && m[1], secret = m && m[2];
		var was = kept(KEY), back = !!was && was.game === game;
		var relay = back && was.relay, asked = false, loaded = false;
		var ws = null, a = null, ch = null, clock = null, timer = null;
		var tries = 0, since = 0, open_at = 0, heard = 0, again_n = back && was.n || 0;
		var pipe = {q: [], closed: null, gone: null,
			open: function(){},
			send: function(d){
				if(ch)
					ch.data(d);
			},
			close: function(){
				if(ch)
					ch.close();
			}};
		function stop(){
			clearTimeout(clock);
			clearInterval(timer);
			if(ws)
				ws.close();
			ws = null;
			if(a && !ch)
				a.end();
			a = null;
		}
		var shown = '';
		function say(text, buttons){
			if(shown !== text)
				log('guest: ' + text);
			shown = text;
			panel([text], buttons);
		}
		function fail(text){
			stop();
			say(text, [['Try again', function(){
				tries = since = 0;
				join();
			}]]);
		}
		// In s, counted down; after 10 minutes of it the player is asked
		function later(text, s){
			stop();
			since = since || Date.now();
			if(Date.now() - since > 600000)
				return fail(text);
			var at = Date.now() + s * 1000;
			function tick(){
				var left = at - Date.now();
				if(left <= 0)
					return join();
				panel([text + ' Trying again in ' + seconds(at) + ' s.']);
			}
			log('guest: ' + text + ' Again in ' + s + ' s');
			shown = text;
			timer = setInterval(tick, 500);
			tick();
		}
		function wait(){ return [5, 10, 20][tries++] || 30; }
		var AWAY = 'The host\'s game is not open right now. You join as it is ' +
				'back. Is the host playing? Then this link is an old one: ask for ' +
				'the new one.';
		var ASLEEP = 'This link does not work any more, or the host\'s tab is ' +
				'asleep. ';
		function join(){
			stop();
			say('Connecting to the host\'s game...');
			var ng = random(16), me, away = false, relay_why = '', k0;
			function error(m){
				var s = Math.min(Math.max(+m.retry || 0, 1), 600);
				switch(m.code){
				case 'no_host': // (it lets this wait for the host a minute)
					away = true;
					since = since || Date.now();
					return say(AWAY);
				case 'refused':
					return m.why === 'full' ? fail('The game is full.') :
							fail('The host lets nobody in right now.');
				case 'no_answer':
					return back ? later('The host\'s tab is asleep' + (since &&
							Date.now() - since > 120000 ? ', or this link has been ' +
							'replaced: ask for a new one.' : '.'), wait()) :
							fail(ASLEEP + 'Ask for a new link.');
				case 'old_version':
					stop();
					return say('Reload the page to update.', [['Reload', function(){
						location.reload();
					}]]);
				case 'busy':
					return later('The service that connects friends is full right ' +
							'now.', Math.max(s, 15));
				case 'busy_game':
					return later('Many are joining this game right now.', Math.max(s, 5));
				case 'slow_down':
					return later('Many tries came from your network.', Math.max(s, 5));
				case 'timeout':
					return blocked();
				default:
					return fail('The introduction service refused this page (' +
							String(m.code).slice(0, 40) + ').');
				}
			}
			function blocked(){
				fail('You and the host could not be connected. ' +
						(relay_why === 'relay_game_cap' ? RELAY_USED :
						relay_why || relay ? RELAY_OFF : '') + ELSEWHERE);
			}
			async function accepted(m){
				var v, keys, me_a;
				try {
					v = await open(k0, 'accept', game, m.box);
					if(v.ng !== b64(ng))
						throw new Error('an answer to another knock');
					keys = await signal_keys(game, secret, ng, nonce(v.n));
				} catch(e){
					if(ws === me)
						fail('The host\'s answer was not the host\'s: nobody was ' +
								'let in. Ask for a new link.');
					return;
				}
				if(ws !== me || a)
					return;
				relay_why = m.relay_why || '';
				a = me_a = attempt({game: game, side: 'guest', keys: keys,
						servers: m.servers, relay: relay, send: function(box){
					me.send({op: 'signal', conn: m.conn, box: box});
				}, fail: function(why){
					log('guest: the connection: ' + why);
					if(a === me_a)
						blocked();
				}});
				if(relay && !a.relayed)
					return blocked();
				clock = setTimeout(blocked, OPEN_S * 1000);
				var s = stream(a.pc, a.pc.createDataChannel('buildat', {ordered: true}), {
					open: function(){
						if(a !== me_a)
							return;
						me_a.done();
						ch = s;
						stop();
						open_at = heard = Date.now();
						kept(KEY, {game: game, relay: relay, n: again_n});
						log('guest: the channel is open');
						hide();
						o.joined();
						setInterval(watch, 1000);
						wake();
					},
					data: function(d){
						heard = Date.now();
						pipe.q.push(d);
					},
					gone: function(why){
						if(ch !== s)
							return a === me_a && blocked();
						log('guest: the channel is gone: ' + why);
						pipe.closed = pipe.gone = why;
						ch = null;
						hide();
						wake();
					},
				});
				a.offer();
			}
			me = ws = service({
				open: async function(){
					k0 = await knock_key(game, secret);
					var box = await seal(k0, 'knock', game, {n: b64(ng)});
					me.send({op: 'join', v: 1, game: game, box: box});
				},
				msg: function(m){
					if(ws !== me)
						return;
					if(m.op === 'accepted' && !a)
						accepted(m);
					else if(m.op === 'signal' && a)
						a.signal(m.box);
					else if(m.op === 'error')
						error(m);
				},
				gone: function(why){
					// (an attempt under way may do without it, but for its last
					// signals: the clock says)
					if(ws !== me || a)
						return;
					if(away)
						return later(AWAY, wait());
					log('guest: the service is gone: ' + why);
					later('The introduction service (' + service_name + ') is ' +
							'not reachable.', wait());
				},
			});
		}
		var wake = keep_screen(function(){ return !!ch; });
		// **The host's tab asleep**: its server says something every few
		// seconds; the client waits 30 s for it
		function watch(){
			var quiet = ch && Date.now() - heard > 15000;
			if(quiet)
				panel(['The host\'s tab is asleep. Waiting...'], null, true);
			else if(form.className === 'small')
				hide();
		}
		function begin(){
			if(asked && loaded)
				join();
			else if(asked)
				panel(['Loading the game\'s client...']);
		}
		function ask(){
			var input = document.createElement('input');
			var label = document.createElement('label');
			input.name = 'name';
			input.maxLength = 20;
			input.spellcheck = false;
			input.autocomplete = 'nickname';
			input.value = o.name || '';
			label.textContent = 'Your name in it ';
			label.appendChild(input);
			var why = document.createElement('span');
			var box = check('Use the relay only: they do not see your address; ' +
					'theirs you may still see, unless they choose it too. The ' +
					'game may be slower.', false);
			panel([title('You are invited to a game'),
				'It runs in the browser of the one who invited you, and ends as ' +
				'they close it. You need no account.', label, why,
				'You connect to their browser directly, so you and they can see ' +
				'each other\'s IP address.', box, who()], [['Join', function(){
					var n = input.value.trim().replace(/\s+/g, '_');
					if(!o.name_ok.test(n)){
						why.textContent = 'A name is 1 to 20 letters a-z, digits, - and _';
						return;
					}
					relay = box.firstChild.checked;
					asked = true;
					input.blur();
					o.named(n);
					begin();
				}]]);
			input.focus();
			input.select();
			log('guest: asked');
		}
		var no = !m ? 'This link is not whole. Copy all of it, and open it again.' :
				impossible();
		if(no)
			say(no);
		else if(back){
			asked = true;
			begin();
		} else
			ask();
		return {
			pipe: pipe,
			ready: function(){
				loaded = true;
				if(!no)
					begin();
			},
			lost: function(reason, restarting){
				var by_itself = restarting || reason.indexOf(LOST) >= 0 ||
						/^nothing from the server|not in the game, or takes no|shutting down/
						.test(reason);
				// (in it for a minute: a run of failures it is not)
				var n = Date.now() - open_at > 60000 ? 0 : again_n;
				kept(KEY, {game: game, relay: relay, n: by_itself ? n + 1 : 0});
				if(!by_itself || n >= 5)
					return false;
				log('guest: joining again, ' + (n + 1));
				panel(['Disconnected: ' + reason + '.', 'Joining again...']);
				setTimeout(function(){ location.reload(); }, 500 + n * 3000);
				return true;
			},
		};
	}
	return {configure: configure, host: host, guest: guest,
			box: {knock_key: knock_key, signal_keys: signal_keys, seal: seal,
				open: open, b64: b64, unb64: unb64}};
})();
