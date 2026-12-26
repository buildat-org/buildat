// SPDX-License-Identifier: Apache-2.0 OR MIT
// util/tab_guests_check.sh's page: a server built for the web, run by node,
// with what src/client/web/index.html does for its streams done for TCP
// connections, so that raw_client.py and a native client can be the page's
// own client and its guests:
//   node tab_guests.js <web/local/<app>/buildat_server.js> [args of main()]
// Prints "tab: ports <the page's client's> <the guests'> <guests' whose
// channel sends nothing on>", and what the server tells the page of its
// guests. Lines on stdin: "host on", "host off", "stop", "package" (from
// there on as the engine's server for packages), and what no page does, for
// the newest guest: "big", 5 MiB as one message; "empty", 100000 empty ones;
// "late", its close and then more from it; and "churn", 100 guests one after
// another that open, fill what may wait of them and close, in one go. A
// guest's tag is its source address. TAB_USER=<dir>: /user is read from there, and written at the end.
'use strict';
const fs = require('fs'), net = require('net'), path = require('path'), vm = require('vm');
const js = path.resolve(process.argv[2]);
process.argv[1] = js;
process.chdir(path.dirname(js));
const say = m => console.log('tab: ' + m);
let page = null, page_got = 0, page_gone = 0, last = 0, ready = null;
const guests = new Map();
const started = new Promise(r => { ready = r; });

function post(m){
	if(m.guest){
		const g = guests.get(m.guest);
		if(!g)
			return;
		if(m.closed){
			guests.delete(m.guest);
			say('guest ' + m.guest + ' dropped');
			// (closed also under one that reads nothing)
			g.s.end();
			setTimeout(() => g.s.destroy(), 500);
			return;
		}
		if(m.d.length > 16384)
			say('BAD: a message of ' + m.d.length);
		g.got += m.d.length;
		g.most = Math.max(g.most, g.got - g.gone);
		if(g.most > 1024 * 1024 + 16384)
			say('BAD: ' + g.most + ' in the page');
		if(!g.stuck)
			g.s.write(m.d);
		room(g);
	} else if(m.d){
		page_got += m.d.length;
		if(page)
			page.write(m.d);
	} else if(m.closed){
		if(page)
			page.end();
	} else if(m.host !== undefined){
		say('link ' + JSON.stringify(m.host));
	}
}
function room(g){
	const gone = g.stuck ? 0 : g.got - g.s.writableLength;
	if(gone > g.gone)
		Module.buildatTake({op: 'guest', n: g.n, gone: g.gone = gone});
}
setInterval(() => {
	guests.forEach(room);
	const gone = page_got - (page ? page.writableLength : 0);
	if(gone > page_gone)
		Module.buildatTake({op: 'gone', gone: page_gone = gone});
}, 250).unref();

const user = process.env.TAB_USER;
function keep(p){
	const to = user + p.slice('/user'.length);
	if(FS.isDir(FS.stat(p).mode)){
		fs.mkdirSync(to, {recursive: true});
		FS.readdir(p).filter(f => f !== '.' && f !== '..')
				.forEach(f => keep(p + '/' + f));
	} else {
		fs.writeFileSync(to, FS.readFile(p));
	}
}
function bring(from, p){
	FS.mkdirTree(p);
	for(const e of fs.readdirSync(from, {withFileTypes: true})){
		if(e.isDirectory())
			bring(from + '/' + e.name, p + '/' + e.name);
		else
			FS.writeFile(p + '/' + e.name, fs.readFileSync(from + '/' + e.name));
	}
}

globalThis.Module = {
	arguments: process.argv.slice(3),
	buildatPost: post,
	onRuntimeInitialized: () => ready(),
	preRun: [() => { if(user && fs.existsSync(user)) bring(user, '/user'); }],
	onExit: status => { if(user) keep('/user'); say('exit ' + status); process.exit(status); },
};
globalThis.require = require;
globalThis.__filename = js;
globalThis.__dirname = path.dirname(js);
globalThis.module = module;
globalThis.exports = exports;
vm.runInThisContext(fs.readFileSync(js, 'utf8'), {filename: js});

function listen(on){
	return new Promise(r => {
		const l = net.createServer({noDelay: true}, on);
		l.listen(0, '127.0.0.1', () => r(l.address().port));
	});
}
const guest = stuck => s => {
	const g = {s, stuck, n: ++last, got: 0, gone: 0, most: 0};
	const tell = m => {
		if(guests.has(g.n))
			Module.buildatTake(Object.assign({op: 'guest', n: g.n}, m));
	};
	guests.set(g.n, g);
	tell({from: s.remoteAddress.replace(/\./g, '-')});
	s.on('data', d => tell({d: new Uint8Array(d)}));
	s.on('drain', () => room(g));
	s.on('error', () => {});
	s.on('close', () => { tell({closed: 1}); guests.delete(g.n); });
};
started.then(async () => {
	const ports = [await listen(s => {
		page = s;
		Module.buildatTake({op: 1});
		s.on('data', d => {
			if(page === s)
				Module.buildatTake({op: 0, d: new Uint8Array(d)});
		});
		s.on('error', () => {});
		s.on('close', () => {
			if(page === s)
				Module.buildatTake({op: 2});
		});
	}), await listen(guest(false)), await listen(guest(true))];
	say('ports ' + ports.join(' '));
	require('readline').createInterface({input: process.stdin}).on('close', () => process.exit(1)).on('line', l => {
		if(l === 'stop')
			Module._buildat_server_stop();
		else if(l === 'big')
			Module.buildatTake({op: 'guest', n: last, d: new Uint8Array(5 << 20)});
		else if(l === 'empty'){
			for(let i = 0; i < 100000; i++)
				Module.buildatTake({op: 'guest', n: last, d: new Uint8Array(0)});
		} else if(l === 'late'){
			for(const m of [{closed: 1}, {d: new Uint8Array(1000)}, {gone: 1000}, {closed: 1}, {d: new Uint8Array(1000)}])
				Module.buildatTake(Object.assign({op: 'guest', n: last}, m));
			say('late ones sent');
		} else if(l === 'churn'){
			const d = new Uint8Array(3 << 20);
			for(let i = 0; i < 100; i++)
				for(const m of [{from: 'churn'}, {d}, {closed: 1}])
					Module.buildatTake(Object.assign({op: 'guest', n: last + 1 + i}, m));
			last += 100;
			say('churned');
		} else if(l === 'package')
			globalThis.package_ = true;
		else
			Module.buildatTake({op: 'host', on: l === 'host on'});
	});
});
