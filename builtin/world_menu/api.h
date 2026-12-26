// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
#pragma once
#include "interface/event.h"
#include "interface/server.h"
#include "interface/module.h"
#include <functional>
#include <map>

// **A world menu** ([WORLD_MENU]): an app's worlds, its saves not beginning
// with _ (those are the server's own), listed newest first; a new one
// named and given the app's options, a rename, a delete, and a play. Only
// the launcher's own client picks (builtin/accounts' is_local); another
// is told to wait for the host. The client half is client_lua/module.lua,
// which the server opens on the client itself: an app has nothing of the
// menu in its own client.
//
// The app configures it once, calls show(peer) for a client that has no
// world to be in, and starts the world it is told of by world_menu:play
// (Play). It then calls set_running(true), which closes every menu shown;
// a world it cannot start is said by calling show(peer) again.
// A world's options are kept in its save, store "world_menu", key the
// option's.
// [SKELDAT_WORLD_ADMIN] While a world runs, show_running(peer, name)
// shows a picker the list with that world marked: Play on another is
// world_menu:play as before (the app switches), on the running one the
// menu closes; the running one is not renamed or deleted; Close world is
// world_menu:close (Close). Back closes the menu.
//
// [WORKBENCH_PROJECTS] What a save is called in the menu is the app's
// (Config's noun: "world", "game"): nothing the menu says names one
// itself.
//
// [KIT_PROJECT_EXPORT] Config's copy: a world's Copy... (a name no world
// has), world_menu:copy, the app's to do (Copy); a Field's files: a choice
// that is a file the picker picks (on the web the browser's picker,
// natively <user>/exports), sent as world_menu:file before the create and
// handed on in Play's file.
//
// [KIT_BOARD_START] Config's quick: worlds made with one press, no name
// asked (its title, numbered if a world has it), on a page of their own with
// a picture and a line each: "Make a board game..." over New.
//
// Packets, client to server: world_menu:get, world_menu:play ({name}),
// world_menu:create ({name, options: {key: value}}), world_menu:rename
// ({name, to}), world_menu:copy ({name, to}), world_menu:file (a file's
// bytes, MAX_FILE at most), world_menu:delete ({name}), world_menu:close.
// Server to client: world_menu:list (JSON: {title, noun, may_pick, wait,
// running, note, copy, fields: [{key, label, default, hint, ask, choices:
// [[value, label]], notes: {value: text}, files: {value: accept}}],
// worlds: [{name, bytes, options}], presets: [{label, options}],
// selected: the world to select, once (select()), new: the new world
// screen, once (open_new()), quick: {label, open (open_quick()), items:
// [{title, line, picture, options}]}}; wait:
// the progress text, if any; running: the running world's name, if the
// menu is shown in it; note: a refusal to say), world_menu:up.
// **Presets** ([SKELDAT_HIGH_SCORES]): option sets the app offers on the
// new world screen, as "From the high scores"; picking one fills the
// fields. None, no list.
namespace world_menu
{
	typedef size_t PeerId;

	// An option of the app's on a world, asked for when one is made, or
	// (show_only) one the app writes itself and the menu only shows
	// simplified: set when the world is made and shown after, not edited;
	// an app that needs to change one adds an edit to the options screen
	struct Field
	{
		ss_ key, label, def;
		// Said beside the field where a new world is named
		ss_ hint;
		// Left out of a brace list, false (C++11: no initializer here)
		bool show_only;
		// One of these (value, label) picked, the first the default; empty,
		// typed text ([SKELDAT_WORLD_SIZES])
		std::vector<std::pair<ss_, ss_>> choices;
		// [KIT_TEMPLATES] A line under the choices, by the choice's value
		std::map<ss_, ss_> notes;
		// [KIT_PROJECT_EXPORT] The choices that are a file to pick: what its
		// name ends in (".zip"), by the choice's value
		std::map<ss_, ss_> files;
	};
	static const size_t MAX_FILE = 64 << 20;

	// [KIT_BOARD_START] One world of the quick page; picture: a resource of
	// the app's client_data
	struct Quick
	{
		ss_ title, line, picture;
		std::map<ss_, ss_> options;
	};

	struct Config
	{
		ss_ title;
		std::vector<Field> fields;
		// What one save is, in the menu's own lines: "world", "game"
		ss_ noun;
		// [KIT_PROJECT_EXPORT] Copy... (left out of a brace list: false)
		bool copy;
		// [KIT_BOARD_START] The quick page's title ("Make a board game") and
		// its worlds; none, no page
		ss_ quick_label;
		std::vector<Quick> quick;
	};
	struct Preset
	{
		ss_ label;
		std::map<ss_, ss_> options;
	};

	// world_menu:play: `peer` picked the world `name`, made by this pick
	// when `created`
	struct Play: public interface::Event::Private
	{
		PeerId peer;
		ss_ name;
		bool created;
		std::map<ss_, ss_> options;
		// [KIT_PROJECT_EXPORT] A file choice's file (Field's files), made
		// with an option of it
		ss_ file;
		Play(PeerId peer, const ss_ &name, bool created,
				const std::map<ss_, ss_> &options):
			peer(peer), name(name), created(created), options(options){}
	};

	// [KIT_PROJECT_EXPORT] world_menu:copy: `peer` (a picker) asks for the
	// world `name` copied as `to` (a name no world has); the app copies it
	// and shows the menu again
	struct Copy: public interface::Event::Private
	{
		PeerId peer;
		ss_ name, to;
		Copy(PeerId peer, const ss_ &name, const ss_ &to):
			peer(peer), name(name), to(to){}
	};

	// world_menu:close: `peer` closed the running world
	struct Close: public interface::Event::Private
	{
		PeerId peer;
		Close(PeerId peer): peer(peer){}
	};

	struct Interface
	{
		virtual void configure(const Config &config) = 0;
		// The menu to a client with no world to be in
		virtual void show(PeerId peer) = 0;
		// A world starting or running: no more picks, and the menus shown
		// close
		virtual void set_running(bool running) = 0;
		// A world being made: the menus shown say `text` and wait, and no
		// world is picked meanwhile; "" for none. set_running(true) ends it.
		virtual void progress(const ss_ &text) = 0;
		// The new world screen's presets, sent again to the menus shown
		virtual void set_presets(const std::vector<Preset> &presets) = 0;
		// The menu to a picker while the world `running` runs
		virtual void show_running(PeerId peer, const ss_ &running) = 0;
		// Whether the peer picks the worlds: the launcher's own client, or
		// an admin's account
		virtual bool is_picker(PeerId peer) = 0;
		// [SKELDAT_SAVE_WORLD_MENU] The world `name` selected in the next
		// list a picker gets (its `selected`), once; a name that is no
		// world is logged and selects nothing
		virtual void select(const ss_ &name) = 0;
		// [WORKBENCH_PROJECTS] The next list a picker gets opens the new
		// world screen, once
		virtual void open_new() = 0;
		// [KIT_BOARD_START] The same of the quick page
		virtual void open_quick() = 0;
		// [KIT_PROJECT_EXPORT] The menu to a picker again, a refusal or a
		// result said over it (a file that is no world's, a copy made)
		virtual void tell(PeerId peer, const ss_ &note) = 0;
	};

	inline bool access(interface::Server *server,
			std::function<void(world_menu::Interface*)> cb)
	{
		return server->access_module("world_menu",
				[&](interface::Module *module){
			cb((world_menu::Interface*)module->check_interface());
		});
	}
}
// vim: set noet ts=4 sw=4:
