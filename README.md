![Buildat](client/data/buildat_logo.png)

Buildat
=======
A small engine and platform for networked 3D apps and games. In the
engine, the server runs C++ modules that it compiles at runtime, and the
client runs the app's Lua, sent by the server, in a sandbox. A player
installs only the client and gets each game by joining its server. The
platform is a public server list and login (Starport), signed apps
(Aitta) and forums (Hearth): apps on the same engine, which anyone can
run.

What runs on it:

* **Workbench** (`apps/workbench`) -- games made in an editor, together and
  while they run: voxels, components placed and linked (Kit), and components
  of the game's own in Lua. An AI agent can edit a game too, over MCP.
* **Luanti games** -- `apps/vanilla` runs a Luanti game and world
  (VoxeLibre and others, installed from ContentDB) inside buildat_server,
  and `extensions/luanti_client` plays on a real Luanti server.
* **A web client** -- every server serves a browser client on its own
  port.
* **Starport** (`apps/starport`, https://starport.buildat.org) -- a public
  server list and an optional login, the Starport ID. Both are opt-in and
  designed with privacy in mind; see [doc/starport.txt](doc/starport.txt).
* **Aitta** (`apps/aitta`) -- a registry of signed apps that a server
  installs.
* **Hearth** (`apps/hearth`) -- a forum.
* **Floorplanner** (`apps/floorplanner`).
* Voxel demo: `apps/demo_digger`, an infinite world streamed around the
  players and saved.

Download a build for Linux or Windows from
[Releases](https://github.com/buildat-org/buildat/releases), or build it
as below. More at https://www.buildat.org.

The apps
--------
Each directory in `apps/` is an app: pick it in the launch menu, or run
`bin/buildat_server -m ../apps/<name>`. An app says what it is in
`main/meta.json`'s `"kind"` -- world, arena, app, other, experiment or
check. The launch menu's "Local app" list is grouped by it, and a
Starport listing uses it as its kind unless `starport.json` names one.

* Games (world, arena): `vanilla` (Luanti games), `demo_digger`,
  `demo_bomber_drone` (a drone over demo_digger's terrain),
  `demo_board_game`, `demo_skelenti` (a Luanti game in a Buildat app),
  `sample_vanilla_falling_blocks` (vanilla with voxel bodies that fall),
  `skeldat` (a bounded voxel world that bones and skeletons take over),
  `hillclimb` (laps of a circuit on a hill, or a timed climb, on generated
  ground).
* Apps: `workbench`, `starport`, `aitta`, `hearth`, `floorplanner`.
* Other: `play`, which serves the web client and has no game of its own.
  Its page starts on the launch menu. A Starport lists its origin in
  `web_clients` (doc/starport.txt). `tab_service`, which introduces the
  friends of a game that runs in a browser to its host
  (doc/tab_service.txt).
* Experiments, not developed now: `demo_undermine` (demo_digger's world,
  which collapses), `demo_aggregate` (demo_undermine's world made of
  mixtures) and `sample_material_wall`.
* Checks and test scenes: `box_test` (a hostile app the server's
  sandbox must contain), `sample_lighting_scene` (in one section or
  eight), `sample_luanti_glue`, `sample_falling_blocks`,
  `sample_heightmap` (a ball on builtin/heightmap's hills),
  `sample_voxel_objects` (builtin/voxel_objects' houses on those hills),
  `sample_server_entities`, `sample_client_scene`, `sample_ui`,
  `sample_module_calls`, `sample_kit` (an app hosting Kit, components
  composed in Lua), `sample_wasm` (a module's wasm/ called from
  the client's Lua), `sample_rust` (a module in Rust on both sides, its
  server half a .wasm), `blip_check` (extensions/blip's sounds), `sim_rate_check`
  (the server's --sim-rate).

Further reading:

* [doc/architecture.txt](doc/architecture.txt) -- what the engine is made of:
  client, server, modules, extensions, the launch grid, the network, voxels
* [doc/conventions.txt](doc/conventions.txt) -- coding style, naming, commit
  messages, coordinates
* [doc/client_api.txt](doc/client_api.txt) -- the Lua API an app's client
  code and an extension see
* [doc/client_commands.txt](doc/client_commands.txt) -- driving the client from
  a command file: keys, mouse, look, screenshot, the scan events
* [doc/luanti_module.txt](doc/luanti_module.txt) -- builtin/luanti: a Luanti
  app running inside buildat_server, and how it is checked
* [doc/luanti_client.txt](doc/luanti_client.txt) -- extensions/luanti_client:
  playing on a real Luanti server over its own protocol
* [doc/compatibility.txt](doc/compatibility.txt) -- what stays the same
  between versions, and upgrading a server from 0.6
* [doc/aitta.txt](doc/aitta.txt) -- packing an app, signing it, publishing
  it to an Aitta registry (apps/aitta) and installing it
* [doc/starport.txt](doc/starport.txt) -- the server list and the Starport
  ID: what is opt-in, and what a Starport holds
* [doc/hearth.txt](doc/hearth.txt) -- apps/hearth, a forum: its HTML
  face, the client's requests, its limits, its variables and its check
* [doc/tab_service.txt](doc/tab_service.txt) -- running apps/tab_service,
  which introduces the friends of a game in a browser's tab to its host
* [doc/tab_host.txt](doc/tab_host.txt) -- a game in a browser's tab, played
  with friends by a link: for the host, those who join, and who runs a page
* [doc/magic.txt](doc/magic.txt) -- Magic, Buildat's fork of Urho3D 1.7.1:
  what it carries that Urho3D does not
* [doc/developer_notes.txt](doc/developer_notes.txt) -- small things worth
  knowing when working on the engine
* [doc/whynot.txt](doc/whynot.txt) -- what was decided against, and why

Buildat Linux How-To
====================

Install dependencies
----------------------

	$ # A compiler and cmake, plus the X, sound and GL headers Magic needs
	$ sudo apt-get install build-essential cmake \
	        libx11-dev libxrandr-dev libasound2-dev libgl1-mesa-dev \
	        libcurl4-openssl-dev
	$ sudo dnf install gcc-c++ cmake \
	        libX11-devel libXrandr-devel alsa-lib-devel mesa-libGL-devel \
	        libcurl-devel

The server also needs a C++ compiler at run time, not just at build time: it
compiles app modules as it loads them. It looks for `c++` in PATH.

The checks (`util/run_all.sh`) also want `ss`, for the ports they wait
on, and LuaJIT, for the Lua ones:

	$ sudo apt-get install iproute2 luajit
	$ sudo dnf install iproute luajit

They are tuned for the Debug build below. `util/checks_in_docker.sh`
builds Release with `BUILDAT_CI=1`, where a timing is reported but does
not fail a check.

Build
-------

Magic, Buildat's fork of Urho3D 1.7.1 (doc/magic.txt), is bundled in
`3rdparty/Urho3D` and is configured and built as part of
this project (shared library, Lua, safe Lua). `-DURHO3D_LIB_TYPE=SHARED` is
required for the module interface.

    $ cd $wherever_buildat_is
    $ mkdir Build  # A capital B keeps it out of the way in tab completion
    $ cd Build
    $ cmake .. -DCMAKE_BUILD_TYPE=Debug
    $ make -j4

You can use -DBUILD_SERVER=false or -DBUILD_CLIENT=false if you don't need the
server or the client, respectively.

`-DPORTABLE=TRUE`, the default, keeps the cache and the user's own things
beside the program, in `cache/` and `user/`. That is what development wants.
`-DPORTABLE=FALSE` puts them where the platform says instead
(`$XDG_DATA_HOME/buildat` and `$XDG_CACHE_HOME/buildat` on Linux,
`%APPDATA%\buildat` and `%LOCALAPPDATA%\buildat\cache` on Windows,
`~/Library/Application Support/buildat` and `~/Library/Caches/buildat` on
macOS), which is what an installed copy wants. A portable build does the
same when a file named `installed` is beside its executable, as the Windows
installer puts it. `-C` and `-D` override either.

The build compiles through ccache when it finds one (the web build does
not); `-DBUILDAT_CCACHE=OFF` turns it off.

Optional: `-DURHO3D_LUAJIT=TRUE` builds the bundled LuaJIT instead of Lua.
`URHO3D_HOME` still overrides the bundled tree if you need an external build.

### The web client

A server also serves a client for web browsers, on its own port: open
`http://<server>:<port>/` and it connects back to the server it came from.
It is built separately, with
[emsdk](https://emscripten.org/docs/getting_started/downloads.html) 3.1.60:

    $ ~/emsdk/emsdk install 3.1.60 && ~/emsdk/emsdk activate 3.1.60
    $ util/build_web.sh

It builds in `Build-web/` and `Build-web-mt/` and writes `web/`, which the
server serves from by default; `buildat_server -W <dir>` serves another.
`buildat_mt.*` is the client with threads, which meshes the world on
workers; the page runs it where the page is cross-origin isolated.
Elsewhere it runs `buildat.*`, which meshes on the page's own thread.
Behind an https reverse proxy the page connects over wss. The page's
address takes `?log=4` for a verbose log, `scale=` for the UI scale,
`pref=<key>=<value>` (repeatable) and `isolated=0` for a page that is
not cross-origin isolated (the client without threads; by default the
page is isolated where the browser allows it). It takes no other
command-line options, because anybody can write a link. The server
accepts a WebSocket only from its own page's origin.

Play
----

    $ $wherever_buildat_is/Build/bin/buildat

This opens the launch menu: pick a local app, a server to connect to, or
an extension that runs on its own (so far, a Luanti client). Pick with
the arrow keys or the mouse and press Enter.

Keys in any app: F9 to F12 belong to the client and every other key to
the app. No script hears these four:

* F9: turns the client's own overlay on and off. It shows the Starport
  trust colour, the IDs logged in and a three-character code at its
  bottom left. It is shown whenever the launcher comes up and hidden
  when a game starts. No script hears F9, so an overlay that does not go
  away on it is not the client's. The same code is in the window title
  and at the top right of every Starport field; no script can read it.
* F10: the on-screen profiler, render and resource stats; Ctrl+F10: draw
  physics debug geometry
* F11: fullscreen on and off
* F12: a screenshot into `screenshots` under the user path; Ctrl+F12:
  the sandbox test extension

Engine settings
---------------

The user sets these once and every app honours them: `render_scale` (3D
viewports drawn at a fraction of the window size, with the UI left at
native resolution), `vsync`, `max_fps`, `multisampling`, `sound_volume`,
`sound_mute`, `page_size` (the most items a Page Up or Down moves), and
`default_username`, the name an app offers when it asks for one. They
are kept in `user/settings.json` beside the remembered window size. The
launch menu's Settings, "Display and sound", edits them; `-o` sets them
for one run without saving them:

    $ bin/buildat -o render_scale=0.5,vsync=0,sound_mute=1

`user/` holds what the user made, chose or deliberately downloaded;
`cache/` holds what the program can recreate by itself. In the
default portable build both sit in the buildat directory; `-D` and `-C` move
them, and `-DPORTABLE=FALSE` puts them where the platform says (see Build).

See [doc/client_api.txt](doc/client_api.txt) for what an app does to honour
`render_scale`, and what the client does not get to decide.

Saves
-----

An app can persist its world. `apps/demo_digger` does: it opens or creates the
save `user/apps/demo_digger/saves/world`, and what you dig is there next time.
Delete that directory to start over. Every other app generates its world
and forgets it. Saving is opt-in: an arena game whose world is gone when
the match ends should not save one.

Behind it is a key-to-blob store for each save, in one vendored SQLite
database, with a namespace for each module. See `builtin/storage/api.h`.

Server and client
-----------------

For development or hosting, run the two binaries separately:

Terminal 1:

    $ $wherever_buildat_is/Build
    $ bin/buildat_server -m ../apps/demo_board_game

Terminal 2:

    $ $wherever_buildat_is/Build
    $ bin/buildat -s localhost

A game started from the launcher listens on 127.0.0.1 only, and the
launcher's client owns it through a token the two share. apps/vanilla's
pause menu has "Open to LAN", which opens it to the network;
apps/workbench's has "Invite friends...", which makes a link and a QR code
that friends join by with a name alone, in a browser too. A dedicated
server announces itself to the LAN with `--lan-announce NAME` (or
`BUILDAT_LAN_ANNOUNCE`), and the launcher's connect screen lists the
servers it hears under "On this network". `--compile-only` compiles and
loads the app's modules and exits, with 1 and the failed module's name
if one failed. Use it before a timed run, so that the first compile
does not count.

A server with no admin logs a setup code, and the first player to join
with it becomes the admin. A script that sets up a server can name the
admin instead in `<user>/first_admin`, one line, read at the next start
and removed:
`name <name> <password>` makes that account the admin, and `code <code>`
(8 or more characters) is the setup code in place of the log's, for a
Starport ID's join too. On a server that has an admin it is ignored.

A server's user directory (`-D`) holds all of its state: saves,
accounts, the Starport listing's secret and installed Aitta apps. It
holds no absolute paths, so a copy runs on another machine as it is
(stop the old server first, or both announce the same listing). While
the server is stopped, `cp -a` or a zip copies it. While it runs, write
an empty `<user>/apps/<app>/save_now`: the server saves what its games
hold and removes the file, and a filesystem or VM snapshot taken after
that loses nothing. A plain copy of a running server can still catch a
save's SQLite database out of step with its `-wal` file; stop the server
for that. The secrets in it are `apps/<app>/saves/_server` (password
hashes, TOTP secrets, the SMTP password), `starport_state.json` and
`starport_claim.txt` (the listing), and `health_token.txt`.
A running world is written every `--save-interval` seconds (5.3 by
default; a hard stop loses at most that), and `--max-disk-mb` caps what
an app writes: over it, a world forgets land nobody changed.
`bin/buildat_server --help` lists the other options.

On Linux the server confines itself before it loads an app (Landlock and
seccomp): the app writes `<user>/apps/<app>`, its own `<user>/shared/<app>`
and its own cache, reads the install and the other apps' shared
directories, and reaches nothing else of yours. It binds TCP only on its
own port and connects only to ports 80, 443, 465, 587, 29500 and 29595,
plus what `--connect-ports`, `BUILDAT_CONNECT_PORTS` or a line in
`<user>/connect_ports` adds ("any", or "8080,30000"); the
services on 127.0.0.1 are your other programs. Where the kernel cannot
make the sandbox, the server refuses to start; `--unconfined` (or
`BUILDAT_UNCONFINED=1`) runs it without one. `apps/box_test/check.sh` is
the check.

On Windows (8 or newer) the server restarts itself inside a per-app
AppContainer with a job object, with the same directories. A local
client joins it by a named pipe, since an AppContainer cannot reach
loopback; other players connect over the network as before. A server
started with no desktop, from a service or an SSH login, cannot be
sandboxed yet and says so. `BUILDAT_WINDOWS_SANDBOX=0` turns the sandbox
off. A container has no port rules: a sandboxed server connects to any
host and port until an administrator runs `bin\sandbox_firewall.ps1`
(`-ConnectPorts 8080,30000` for more), which gives each app's sandbox the
Linux ports by a firewall rule. An app's sandbox is made at its first
sandboxed start, so run the script again after a new app's first start.

Client command sequence (CI / visual checks)
--------------------------------------------

The client can run a command script and exit: screenshots, delays, and
injected keyboard and mouse input:

    $ bin/buildat -c $'delay 2000\nscreenshot /tmp/menu.png'
    $ bin/buildat -c @commands.txt

See [doc/client_commands.txt](doc/client_commands.txt).

Modify something and see stuff happen
---------------------------------------

Edit something and then restart the client (CTRL+C in terminal 2):

    $ cd $wherever_buildat_is
    $ vim apps/demo_board_game/main/client_lua/init.lua
    $ vim apps/demo_board_game/main/main.cpp
    $ vim builtin/network/network.cpp

The server can do that part for you while you develop: `-R` makes it restart
a module when its source changes, and `-w` pushes an edited client script to
the clients that have it. Both are off by default -- a restart throws away
whatever the module was holding, and neither belongs in a run whose output
is being measured.

Buildat Windows How-To
======================

The Windows build is a cross build from Linux, made in a container
(Docker):

    $ util/package_in_docker.sh windows

It writes `Build/package/out/buildat-<version>-<hash>-win64.zip`, which
carries the compiler the server needs at run time and the web client the
server gives a browser. Unpack it and run `bin\buildat.exe`. A native
build on Windows (MSYS2, Mingw-w64) is not tested.

It also writes `buildat-<version>-<hash>-win64-setup.exe` (NSIS,
`util/installer.nsi`): the same build, installed for the current user
only, without admin rights, to `%LOCALAPPDATA%\Programs\Buildat`, with a
Start menu entry and an uninstaller in Add/Remove Programs. The
installed copy keeps its data in `%APPDATA%\buildat` and
`%LOCALAPPDATA%\buildat\cache`; uninstalling leaves them. Neither file is
signed, so Windows names no publisher.

A crash on Windows writes a minidump, `crash-<exe>-<time>.dmp`, into
the cache (the newest five are kept, the sandboxed server's too), and
the launcher reports it at the next start.
