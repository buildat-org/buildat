// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2014 Perttu Ahola <celeron55@gmail.com>
#pragma once
#include "core/types.h"
#include "core/version.h"
#include "interface/aitta.h"
#include "interface/record.h"
#include "interface/sha256.h"
#include <cereal/types/vector.hpp>

namespace interface
{
	// **The hello** ([COMPAT_BREAK_07] 8a): the first packet each way,
	// core:hello (packet type 2, known to both ends without a definition).
	// A server and a client play together when their protocol ranges
	// overlap; otherwise the server says network:goodbye with the reason
	// and the client shows it.
	//
	// **One protocol number per minor release** (0.7 is 1): a patch only
	// adds, behind a feature name, and a minor may raise PROTOCOL_MIN. It
	// covers everything on the wire, Magic's replicated attributes too: a
	// change to them is a new number.
	static const uint32_t PROTOCOL_MIN = 1;
	static const uint32_t PROTOCOL_MAX = 1;

	// What was added since the minor, by name; served Lua's buildat.has()
	// (doc/client_api.txt lists them)
	static inline sv_<ss_> protocol_features()
	{
		return {
			"core_require", // 0.7.10, [CLIENT_CORE]
			"sound_from_samples", // 0.7.10, [SOUND_FROM_SAMPLES]
			"synth_blocks", // 0.7.10, [SYNTH_BLOCKS]
			"voice_chat", // 0.8.x, [VOICE_CHAT]: buildat.voice
			"resume", // 0.8.50, [CLIENT_RESUME]: below
		};
	}

	// **A connection taken up again** ([CLIENT_RESUME], the feature
	// "resume"): a peer the server lets do it, logged in, is given
	// network:resume_token; the server keeps such a peer for hold_ms once
	// its connection is gone, and a new connection that shows the token goes
	// on with the old one's stream, both ways, from the first packet the
	// other end did not get (PacketStream's ReceivedPackets and
	// SentPackets). Every field below is a u64, least byte first; a packet
	// of another length is refused.
	//   network:resume_token  s->c  peer, hold_ms, then the token
	//   network:got           both  packets got: as a token comes, and each
	//                               RESUME_GOT_BYTES
	// On the new connection, whose hello has RESUMING among its features,
	// the client's second packet and the server's answer, the last ones
	// that are the new connection's own:
	//   network:resume        c->s  peer, n, packets got, bytes got, then
	//                               resume_proof(): n is higher than any
	//                               before, so that a proof is good once
	//   network:resumed       s->c  packets got, bytes got
	// or network:goodbye with why not, and nothing more.
	//   network:leaving       c->s  empty: the client leaves for good. Its
	//                               connection's end alone, a page's close
	//                               1001 too, is a lost one
	//   network:probe         c->s  empty: a network:keepalive is the answer,
	//                               whatever the server's modules are at
	static const char *const RESUMING = "resuming";
	static const size_t RESUME_TOKEN_BYTES = 32;
	static const size_t RESUME_GOT_BYTES = 64 * 1024;

	static inline ss_ u64s(const sv_<uint64_t> &v)
	{
		ss_ r;
		for(uint64_t x : v)
			for(int i = 0; i < 8; i++)
				r += (char)(x >> (8 * i) & 0xff);
		return r;
	}

	// n of them and `more` bytes after: false for any other length
	static inline bool read_u64s(const ss_ &data, size_t n, size_t more,
			sv_<uint64_t> *v)
	{
		if(data.size() != n * 8 + more)
			return false;
		v->assign(n, 0);
		for(size_t i = 0; i < n * 8; i++)
			(*v)[i / 8] |= (uint64_t)(uint8_t)data[i] << (8 * (i % 8));
		return true;
	}

	// All of it but itself, so that a count cannot be changed on the way
	static inline ss_ resume_proof(const ss_ &token, const ss_ &fields)
	{
		return sha256::hmac(token, fields);
	}

	struct Hello
	{
		uint32_t protocol_min = 0;
		uint32_t protocol_max = 0;
		ss_ version; // the engine's, BUILDAT_VERSION
		uint32_t api = 0; // the engine API, served Lua's buildat.api
		sv_<ss_> features;

		static Hello own()
		{
			Hello h;
			h.protocol_min = PROTOCOL_MIN;
			h.protocol_max = PROTOCOL_MAX;
			h.version = BUILDAT_VERSION;
			h.api = aitta::ENGINE_API;
			h.features = protocol_features();
			return h;
		}
	};

	template<class Archive>
			void serialize(Archive &archive, Hello &v)
	{
		Record<Archive> r(archive, "hello", 1, 0);
		r.ar(v.protocol_min, v.protocol_max, v.version, v.api, v.features);
		r.end();
	}

	static inline ss_ hello_data(const Hello &h)
	{
		std::ostringstream os(std::ios::binary);
		{
			cereal::PortableBinaryOutputArchive ar(os);
			ar(h);
		}
		return os.str();
	}

	// Throws on a hello that cannot be read
	static inline Hello hello_of(const ss_ &data)
	{
		Hello h;
		std::istringstream is(data, std::ios::binary);
		try {
			cereal::PortableBinaryInputArchive ar(is);
			ar(h);
		} catch(cereal::Exception &e){
			throw RecordError(ss_()+"An unreadable hello: "+e.what());
		}
		return h;
	}

	// **The file transfer**: core:announce_files is a list of FileHash,
	// core:request_files the same list back, core:file_contents a list of
	// FileContent. The server's two go after a compression byte
	// (PACKET_PLAIN or PACKET_ZSTD).
	static const uint8_t HASH_SHA1 = 1;
	static const char PACKET_PLAIN = 0;
	static const char PACKET_ZSTD = 1;

	struct FileHash
	{
		ss_ name;
		ss_ hash;
	};

	struct FileContent
	{
		ss_ name;
		ss_ hash;
		ss_ content;
	};

	template<class Archive>
			void file_hash_algorithm(Archive &ar, const ss_ &name)
	{
		uint8_t algorithm = HASH_SHA1;
		ar(algorithm);
		if(algorithm != HASH_SHA1)
			throw RecordError(ss_()+"\""+name.substr(0, 100)+"\" is hashed "
					"by algorithm "+itos((int64_t)algorithm)+
					", which this does not know");
	}

	template<class Archive>
			void serialize(Archive &archive, FileHash &v)
	{
		Record<Archive> r(archive, "FileHash", 1, 0);
		r.ar(v.name);
		file_hash_algorithm(r.ar, v.name);
		r.ar(v.hash);
		r.end();
	}

	template<class Archive>
			void serialize(Archive &archive, FileContent &v)
	{
		Record<Archive> r(archive, "FileContent", 1, 0);
		r.ar(v.name);
		file_hash_algorithm(r.ar, v.name);
		r.ar(v.hash, v.content);
		r.end();
	}

	// Empty when this end plays with theirs; otherwise why not, for a
	// player: theirs is "the server" or "the client"
	static inline ss_ hello_refusal(const Hello &h, const ss_ &theirs)
	{
		if(h.protocol_max < PROTOCOL_MIN)
			return "The "+theirs+" runs Buildat "+h.version.substr(0, 40)+
					", which is older than this one ("+BUILDAT_VERSION+
					") can play with";
		if(h.protocol_min > PROTOCOL_MAX)
			return "The "+theirs+" runs Buildat "+h.version.substr(0, 40)+
					", which is newer than this one ("+BUILDAT_VERSION+
					") can play with";
		return "";
	}
}
// vim: set noet ts=4 sw=4:
