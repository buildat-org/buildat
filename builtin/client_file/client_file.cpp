// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2014 Perttu Ahola <celeron55@gmail.com>
#include "core/log.h"
#include "interface/module.h"
#include "interface/server.h"
#include "interface/server_config.h"
#include "interface/event.h"
#include "interface/sha1.h"
#include "interface/file_watch.h"
#include "interface/fs.h"
#include "interface/compress.h"
#include "interface/protocol.h"
#include "interface/thread.h"
#ifndef BUILDAT_WEB_MODULE
#include "interface/select_handler.h"
#endif
#include "client_file/api.h"
#include "network/api.h"
#include "main_context/api.h"
#include <Image.h>
#include <MemoryBuffer.h>
#include <VectorBuffer.h>
namespace magic = Urho3D;
#include <cereal/archives/portable_binary.hpp>
#include <cereal/types/string.hpp>
#include <cereal/types/vector.hpp>
#include <cereal/types/tuple.hpp>
#include <fstream>
#include <streambuf>
#include <algorithm>
#define MODULE "client_file"

using interface::Event;

struct FileInfo {
	ss_ name;
	// What the file holds, for a file that has no path behind it. A
	// path-backed file is read from disk when it is sent instead: a game
	// whose media is hundreds of megabytes should cost the server none of
	// it. Luanti's m_media holds a path and a hash for the same reason.
	ss_ content;
	ss_ hash;
	ss_ path; // Empty if not a physical file
	FileInfo(const ss_ &name, const ss_ &content, const ss_ &hash, const ss_ &path):
		name(name), content(content), hash(hash), path(path){}
};

// How much a bunch of file contents is packed to before it is sent. Luanti
// uses the same number and says why in sendRequestedMedia: too many packets
// on one side, over-large split packets on the other. A file bigger than
// this goes on its own, whole.
static const size_t FILE_BUNCH_SIZE = 5000;

// A packet body, compressed when that is worth doing.
//
// The gain on a game's media is small -- PNG and OGG are compressed already
// -- and it is real on models, translation files and the announce packet,
// which is a few thousand names and hashes. Luanti compresses for protocol
// 48 and up and buildat is compared with it, so this is not a feature to be
// without.
//
// A flag byte says which it is, because zstd on incompressible data is
// larger than the data: the smaller of the two is sent and the client is
// told which it got. Trying costs one pass over the bytes and saves a game's
// worth of bandwidth on the half of it that does compress.
static ss_ pack_packet(const ss_ &body)
{
	std::ostringstream os(std::ios::binary);
	interface::compress_zstd(body, os);
	ss_ compressed = os.str();
	if(compressed.size() + 1 >= body.size() + 1)
		return ss_(1, interface::PACKET_PLAIN) + body;
	return ss_(1, interface::PACKET_ZSTD) + compressed;
}

static bool read_whole_file(const ss_ &path, ss_ &content_out)
{
	std::ifstream f(path, std::ios::binary);
	if(!f.good())
		return false;
	content_out.assign((std::istreambuf_iterator<char>(f)),
			std::istreambuf_iterator<char>());
	return true;
}

namespace client_file {

struct Module;

struct FileWatchThread: public interface::ThreadedThing
{
	Module *m_module = nullptr;

	FileWatchThread(Module *module):
		m_module(module)
	{}

	void run(interface::Thread *thread);
	void on_crash(interface::Thread *thread);
};

struct Module: public interface::Module, public client_file::Interface
{
	interface::Server *m_server;
	sm_<ss_, sp_<FileInfo>> m_files;
	sp_<interface::FileWatch> m_watch;
	// [FILE_TRANSFER_LATENCY] **What each peer asked for and has not been
	// sent**, in order, each name once and only names there are: a file
	// is read when it is its turn, and a peer's bunches go down the
	// network's bulk lane only while less than BULK_MARK of them waits
	// there, so neither a 28 MB file nor a request naming one a thousand
	// times is held in memory per peer -- the whole request used to be
	// read and queued at once, and every game packet waited behind it.
	// simplified: not kept over a reload of this module (on_unload); a
	// client waits for what was not sent until it connects again
	struct Wanted {
		std::deque<interface::FileHash> files;
		set_<ss_> names;
		// For the log line that says whether compressing was worth it
		size_t asked = 0;
		size_t bytes_sent = 0;
		size_t bytes_raw = 0;
	};
	sm_<network::PeerInfo::Id, Wanted> m_wanted;
	// The requests of each peer for files there are not: the first few are
	// logged, as a peer can send any number
	sm_<network::PeerInfo::Id, int> m_bad_requests;
	static const int BAD_REQUESTS_LOGGED = 5;
	static const size_t BULK_MARK = 1024 * 1024;
	// A file sent alone, packed: the peers fetching it at once share one
	// copy. By name and hash.
	sm_<ss_, std::weak_ptr<const ss_>> m_packed;
	up_<interface::Thread> m_thread;

	Module(interface::Server *server):
		interface::Module(MODULE),
		m_server(server),
		m_watch(interface::createFileWatch())
	{
		log_d(MODULE, "client_file construct");
	}

	~Module()
	{
		log_d(MODULE, "client_file destruct");
		if(m_thread){
			m_thread->request_stop();
			m_thread->join();
		}
	}

	void init()
	{
		log_d(MODULE, "client_file init");
		m_server->sub_event(this, Event::t("core:start"));
		m_server->sub_event(this, Event::t("core:unload"));
		m_server->sub_event(this, Event::t("core:continue"));
		m_server->sub_event(this, Event::t("network:client_connected"));
		m_server->sub_event(this,
				Event::t("network:packet_received/core:request_files"));
		m_server->sub_event(this,
				Event::t("network:packet_received/core:all_files_transferred"));
		m_server->sub_event(this, Event::t("network:bulk_room"));
		m_server->sub_event(this, Event::t("network:client_disconnected"));

		// [WEB_LOCAL_SERVER]: a web server's files never change under it, so
		// it has no watch to wait on
#ifndef BUILDAT_WEB_MODULE
		// Don't start thread in constructor because in there this module is not
		// guaranteed to be available by server->access_module()
		m_thread.reset(interface::createThread(new FileWatchThread(this)));
		m_thread->set_name("client_file/select");
		m_thread->start();
#endif
	}

	void event(const Event::Type &type, const Event::Private *p)
	{
		EVENT_VOIDN("core:start", on_start)
		EVENT_VOIDN("core:unload", on_unload)
		EVENT_VOIDN("core:continue", on_continue)
		EVENT_TYPEN("network:client_connected", on_client_connected,
				network::NewClient)
		EVENT_TYPEN("network:packet_received/core:request_files",
				on_request_files, network::Packet)
		EVENT_TYPEN("network:packet_received/core:all_files_transferred",
				on_all_files_transferred, network::Packet)
		EVENT_TYPEN("network:bulk_room", on_bulk_room, network::BulkRoom)
		EVENT_TYPEN("network:client_disconnected", on_client_disconnected,
				network::OldClient)
	}

	void on_start()
	{
		server_icon(); // read now, so the log says at start which icon is handed over
	}

	void on_unload()
	{
		log_v(MODULE, "on_unload");

		// name, content, path
		sv_<std::tuple<ss_, ss_, ss_>> file_restore_info;
		for(auto &pair : m_files){
			const FileInfo &info = *pair.second.get();
			if(info.path != ""){
				file_restore_info.push_back(std::tuple<ss_, ss_, ss_>(
						info.name, "", info.path));
			} else {
				file_restore_info.push_back(std::tuple<ss_, ss_, ss_>(
						info.name, info.content, ""));
			}
		}

		std::ostringstream os(std::ios::binary);
		{
			cereal::PortableBinaryOutputArchive ar(os);
			ar(file_restore_info);
		}
		m_server->tmp_store_data("client_file:restore_info", os.str());
	}

	void on_continue()
	{
		log_v(MODULE, "on_continue");
		ss_ data = m_server->tmp_restore_data("client_file:restore_info");
		// name, content, path
		sv_<std::tuple<ss_, ss_, ss_>> file_restore_info;
		std::istringstream is(data, std::ios::binary);
		{
			cereal::PortableBinaryInputArchive ar(is);
			ar(file_restore_info);
		}
		for(auto &tuple : file_restore_info){
			const ss_ &name = std::get<0>(tuple);
			const ss_ &content = std::get<1>(tuple);
			const ss_ &path = std::get<2>(tuple);
			log_i(MODULE, "Restoring: %s", cs(name));
			if(path != ""){
				add_file_path(name, path);
			} else {
				add_file_content(name, content);
			}
		}
	}

	// One packet with every file's name and hash in it, rather than a packet
	// per file: a Luanti game is thousands of files, and thousands of packets
	// at connect is thousands of packets. Luanti's TOCLIENT_ANNOUNCE_MEDIA is
	// the same one packet.
	void announce_files(network::PeerInfo::Id peer,
			const sv_<interface::FileHash> &files)
	{
		std::ostringstream os(std::ios::binary);
		{
			cereal::PortableBinaryOutputArchive ar(os);
			ar(files);
		}
		const ss_ packet = pack_packet(os.str());
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(peer, "core:announce_files", packet);
		});
	}

	// **The server's icon, for the client's list of servers** ([LAUNCH_WORLD]
	// (4), 2026-10-03): what the admin puts at <user>/apps/<app>/
	// server_icon.png, else the first picture in the app's launcher/ --
	// the one its tile on the grid wears. A PNG of 64 KB at most, read
	// once, sent once a connect as core:server_icon; the client checks it
	// again and keeps it by its hash. Nothing is sent where there is none.
	// 64 pixels a side at most, as the client and Starport take
	// ([SERVER_ICONS]): a larger one is scaled down where the server has
	// main_context (Urho3D's Image), else passed over with a warning.
	ss_ m_server_icon;
	bool m_server_icon_read = false;
	const ss_& server_icon()
	{
		if(m_server_icon_read)
			return m_server_icon;
		m_server_icon_read = true;
		sv_<ss_> candidates;
		candidates.push_back(m_server->get_config().get<ss_>("user_path")+
				"/apps/"+m_server->get_app_id()+"/server_icon.png");
		const ss_ launcher = m_server->get_modules_path()+"/launcher";
		sv_<ss_> pngs;
		for(const interface::fs::Node &n : interface::fs::list_directory(launcher))
			if(!n.is_directory && n.name.size() > 4 &&
					n.name.compare(n.name.size() - 4, 4, ".png") == 0)
				pngs.push_back(launcher+"/"+n.name);
		std::sort(pngs.begin(), pngs.end());
		candidates.insert(candidates.end(), pngs.begin(), pngs.end());
		for(const ss_ &path : candidates){
			const ss_ data = fit_icon(interface::fs::read_icon_png(path), path);
			if(data.empty())
				continue;
			m_server_icon = data;
			log_i(MODULE, "The server's icon: %s (%zu bytes)", cs(path),
					data.size());
			break;
		}
		return m_server_icon;
	}
	// The PNG as it is when it fits, else scaled to fit and saved as a
	// PNG again; "" when it cannot be
	ss_ fit_icon(const ss_ &data, const ss_ &path)
	{
		const unsigned side = interface::fs::SERVER_ICON_SIDE;
		if(data.empty() || interface::fs::icon_png_ok(data, side))
			return data;
		ss_ out;
		if(m_server->has_module("main_context"))
			main_context::access(m_server, [&](main_context::Interface *imc){
				magic::Image img(imc->get_context());
				magic::MemoryBuffer in(data.data(), (unsigned)data.size());
				if(!img.Load(in) || img.IsCompressed())
					return;
				const int w = img.GetWidth(), h = img.GetHeight();
				const int big = std::max(w, h);
				if(!img.Resize(std::max(1, (int)(w * side / big)),
						std::max(1, (int)(h * side / big))))
					return;
				magic::VectorBuffer buf;
				if(!img.Save(buf))
					return;
				out.assign((const char*)buf.GetData(), buf.GetSize());
			});
		if(!interface::fs::icon_png_ok(out, side)){
			log_w(MODULE, "%s is larger than %u pixels a side and could not "
					"be scaled down; not the server's icon", cs(path), side);
			return "";
		}
		log_i(MODULE, "%s scaled down to %u pixels a side", cs(path), side);
		return out;
	}

	ss_ get_server_icon()
	{
		return server_icon();
	}

	void on_client_connected(const network::NewClient &client_connected)
	{
		if(!server_icon().empty()){
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send(client_connected.info.id, "core:server_icon",
						server_icon());
			});
		}
		log_v(MODULE, "Announcing %zu files to new client %zu", m_files.size(),
				client_connected.info.id);

		sv_<interface::FileHash> files;
		files.reserve(m_files.size());
		for(auto &pair : m_files){
			const FileInfo &info = *pair.second.get();
			files.push_back(interface::FileHash{info.name, info.hash});
		}
		announce_files(client_connected.info.id, files);
		network::access(m_server, [&](network::Interface *inetwork){
			inetwork->send(client_connected.info.id,
					"core:tell_after_all_files_transferred", "");
		});
	}

	void on_request_files(const network::Packet &packet)
	{
		sv_<interface::FileHash> requested;
		std::istringstream is(packet.data, std::ios::binary);
		{
			cereal::PortableBinaryInputArchive ar(is);
			ar(requested);
		}
		log_v(MODULE, "%zu files requested by peer %zu", requested.size(),
				packet.sender);
		Wanted &w = m_wanted[packet.sender];
		size_t unknown = 0;
		int &bad = m_bad_requests[packet.sender];
		for(interface::FileHash &f : requested){
			if(m_files.count(f.name) == 0){
				if(unknown++ == 0 && ++bad <= BAD_REQUESTS_LOGGED)
					log_w(MODULE, "Requested file does not exist: \"%s\"",
							cs(f.name.substr(0, 100)));
				continue;
			}
			if(w.names.insert(f.name).second){
				w.files.push_back(std::move(f));
				w.asked++;
			}
		}
		if(unknown > 0 && bad <= BAD_REQUESTS_LOGGED)
			log_w(MODULE, "%zu requested by peer %zu do not exist%s",
					unknown, packet.sender, bad == BAD_REQUESTS_LOGGED ?
					"; its next ones are not logged" : "");
		pump(packet.sender);
	}

	void on_bulk_room(const network::BulkRoom &room)
	{
		pump(room.peer);
	}

	void on_client_disconnected(const network::OldClient &old)
	{
		m_wanted.erase(old.info.id);
		m_bad_requests.erase(old.info.id);
	}

	// The peer's next bunches into the bulk lane, while it has room
	void pump(network::PeerInfo::Id peer)
	{
		auto it = m_wanted.find(peer);
		if(it == m_wanted.end())
			return;
		Wanted &w = it->second;
		for(;;){
			size_t waiting = BULK_MARK;
			network::access(m_server, [&](network::Interface *inetwork){
				waiting = inetwork->bulk_bytes(peer);
			});
			if(waiting >= BULK_MARK)
				return;
			sp_<const ss_> packet = next_bunch(w);
			if(!packet)
				break;
			w.bytes_sent += packet->size();
			network::access(m_server, [&](network::Interface *inetwork){
				inetwork->send_bulk(peer, "core:file_contents", packet);
			});
		}
		log_v(MODULE, "%zu files to peer %zu: %zu bytes over the wire for "
				"%zu of content", w.asked, peer, w.bytes_sent, w.bytes_raw);
		m_wanted.erase(it);
	}

	// One bunch of what the peer waits for: files packed to
	// FILE_BUNCH_SIZE, and a file of that size or over alone, its packet
	// shared. Null when nothing is left.
	sp_<const ss_> next_bunch(Wanted &w)
	{
		sv_<interface::FileContent> bunch;
		size_t bunch_size = 0;
		ss_ alone_key;
		while(!w.files.empty() && bunch_size < FILE_BUNCH_SIZE){
			const interface::FileHash &f = w.files.front();
			auto fit = m_files.find(f.name);
			if(fit == m_files.end()){
				w.names.erase(f.name);
				w.files.pop_front();
				continue;
			}
			const FileInfo &info = *fit->second.get();
			const ss_ key = info.name+"\n"+info.hash;
			auto c = m_packed.find(key);
			if(c != m_packed.end()){
				sp_<const ss_> p = c->second.lock();
				if(p && !bunch.empty())
					break; // alone, next
				if(p){
					w.names.erase(f.name);
					w.files.pop_front();
					return p;
				}
				m_packed.erase(c);
			}
			// **A file changed since its announce is sent as it is now**,
			// under its new hash, which the client takes: dropped, the
			// client waited for it forever (2026-10-13: devtest's dynamic
			// testnodes_generated_ck.png, asked for by a client that
			// connected during the mods' load, replaced by the static one
			// of the same name when the media were served)
			if(info.hash != f.hash)
				log_v(MODULE, "Requested file changed since: \"%s\": "
						"requested %s, sending %s", cs(info.name),
						cs(interface::sha1::hex(f.hash)),
						cs(interface::sha1::hex(info.hash)));
			ss_ content;
			if(info.path.empty()){
				content = info.content;
			} else if(!read_whole_file(info.path, content)){
				log_w(MODULE, "Cannot read \"%s\" from \"%s\"",
						cs(info.name), cs(info.path));
				w.names.erase(f.name);
				w.files.pop_front();
				continue;
			}
			// A large one goes alone, read again on its turn
			// simplified: a read twice, rather than its size asked first
			if(content.size() >= FILE_BUNCH_SIZE && !bunch.empty())
				break;
			// The hash is not checked against what was just read. The
			// client checks it anyway -- it has to, since a file can change
			// between the announce and the request -- and hashing every
			// file again on every request is what a large game would pay
			// for it.
			if(content.size() >= FILE_BUNCH_SIZE)
				alone_key = key;
			bunch_size += content.size();
			bunch.push_back(interface::FileContent{info.name, info.hash,
					std::move(content)});
			w.names.erase(f.name);
			w.files.pop_front();
		}
		if(bunch.empty())
			return nullptr;
		std::ostringstream os(std::ios::binary);
		{
			cereal::PortableBinaryOutputArchive ar(os);
			ar(bunch);
		}
		const ss_ body = os.str();
		w.bytes_raw += body.size();
		sp_<const ss_> packet(new ss_(pack_packet(body)));
		if(!alone_key.empty())
			m_packed[alone_key] = packet;
		return packet;
	}

	void on_all_files_transferred(const network::Packet &packet)
	{
		network::emit_of_peer(m_server, packet.sender,
				"client_file:files_transmitted",
				new FilesTransmitted(packet.sender));
	}

	// Interface for FileWatchThread

	sv_<int> get_sockets()
	{
		return m_watch->get_fds();
	}

	void handle_active_socket(int fd)
	{
		log_d(MODULE, "handle_active_socket(): fd=%i", fd);
		m_watch->report_fd(fd);
	}

	// Interface

	// content is what the file holds now and is only there to be hashed; it
	// is kept only when there is no path to read it from again.
	// announce: false leaves the telling to the caller (add_file_paths),
	// which does it once for many; the return is whether anything changed
	bool set_file(const ss_ &name, const ss_ &content, const ss_ &path,
			bool announce = true)
	{
		ss_ hash = interface::sha1::calculate(content);

		auto it = m_files.find(name);
		if(it != m_files.end() && it->second->hash == hash &&
				it->second->path == path){
			log_d(MODULE, "File stayed the same: %s: %s", cs(name),
					cs(interface::sha1::hex(hash)));
			return false;
		}

		if(path.empty()){
			log_v(MODULE, "File updated: %s: %s", cs(name),
					cs(interface::sha1::hex(hash)));
			m_files[name] = sp_<FileInfo>(
					new FileInfo(name, content, hash, path));
		} else {
			log_v(MODULE, "File added: %s: %s (%s)", cs(name),
					cs(interface::sha1::hex(hash)), cs(path));
			m_files[name] = sp_<FileInfo>(new FileInfo(name, "", hash, path));
		}

		// Tell the connected clients, which is what makes an edited file
		// reach a running client. One entry in the same packet the whole set
		// goes out in at connect.
		if(!announce)
			return true;
		sv_<interface::FileHash> files{interface::FileHash{name, hash}};
		announce_to_all(files);
		return true;
	}

	// A batch announced after connect ends with client_file:files_transmitted
	// for the peer, as the connect's does, so a module can hold what
	// needs the files until they are in (luanti's texture modifiers)
	void announce_to_all(const sv_<interface::FileHash> &files,
			bool tell_when_done = false)
	{
		sv_<network::PeerInfo::Id> peers;
		network::access(m_server, [&](network::Interface *inetwork){
			peers = inetwork->list_peers();
		});
		for(const network::PeerInfo::Id &peer : peers){
			announce_files(peer, files);
			if(tell_when_done){
				network::access(m_server, [&](network::Interface *inetwork){
					inetwork->send(peer,
							"core:tell_after_all_files_transferred", "");
				});
			}
		}
	}

	// simplified: no file watch on these (watch_client_files is a
	// development switch, and a game's media is not what it is for)
	void add_file_paths(const sv_<std::pair<ss_, ss_>> &name_paths)
	{
		sv_<interface::FileHash> changed;
		for(const auto &np : name_paths){
			ss_ content;
			if(!read_whole_file(np.second, content)){
				log_w(MODULE, "client_file::add_file_paths(): Couldn't open "
						"\"%s\" from \"%s\"", cs(np.first), cs(np.second));
				continue;
			}
			if(set_file(np.first, content, np.second, false))
				changed.push_back(interface::FileHash{np.first,
						m_files[np.first]->hash});
			m_server->add_file_path(np.first, np.second);
		}
		if(!changed.empty())
			announce_to_all(changed, true);
	}

	void add_file_content(const ss_ &name, const ss_ &content)
	{
		set_file(name, content, "");
	}

	void add_file_path(const ss_ &name, const ss_ &path)
	{
		ss_ content;
		if(!read_whole_file(path, content))
			throw Exception("client_file::add_file_path(): Couldn't open \""+
					name+"\" from \""+path+"\"");
		set_file(name, content, path);

		// Tell path to server so that it can be used in network-synced Scene
		m_server->add_file_path(name, path);

		if(!m_server->get_config().get<bool>("watch_client_files"))
			return;

		ss_ dir_path = interface::fs::strip_file_name(path);
		m_watch->add(dir_path, [this, name, path](const ss_ &path_){
			if(path_ != path){
				//log_d(MODULE, "Ignoring file watch callback: %s (we want %s)",
				//		cs(path_), cs(path));
				return;
			}
			log_d(MODULE, "File watch callback: %s (%s)", cs(name), cs(path_));
			ss_ content;
			if(!read_whole_file(path, content)){
				log_w(MODULE, "client_file: Couldn't open updated file "
						"\"%s\" from \"%s\"", cs(name), cs(path));
				return;
			}
			if(content.empty()){
				log_w(MODULE, "client_file: Updated file is empty: "
						"\"%s\" from \"%s\"", cs(name), cs(path));
				return;
			}
			set_file(name, content, path);
		});
	}

	void* get_interface()
	{
		return dynamic_cast<Interface*>(this);
	}
};

void FileWatchThread::run(interface::Thread *thread)
{
#ifndef BUILDAT_WEB_MODULE
	interface::SelectHandler handler;

	while(!thread->stop_requested()){
		sv_<int> sockets;
		// We can avoid implementing our own mutex locking in Module by using
		// interface::Server::access_module() instead of directly accessing it.
		client_file::access(m_module->m_server,
				[&](client_file::Interface *iclient_file)
		{
			sockets = m_module->get_sockets();
		});

		sv_<int> active_sockets;
		bool ok = handler.check(500000, sockets, active_sockets);
		(void)ok; // Unused

		if(active_sockets.empty())
			continue;

		client_file::access(m_module->m_server,
				[&](client_file::Interface *iclient_file)
		{
			for(int fd: active_sockets){
				m_module->handle_active_socket(fd);
			}
		});
	}
#endif
}

void FileWatchThread::on_crash(interface::Thread *thread)
{
	m_module->m_server->shutdown(1, "FileWatchThread crashed");
}

extern "C" {
	BUILDAT_EXPORT void* createModule_client_file(interface::Server *server){
		return (void*)(new Module(server));
	}
}
}
// vim: set noet ts=4 sw=4:
