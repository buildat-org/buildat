// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2014 Perttu Ahola <celeron55@gmail.com>
#pragma once
#include "core/types.h"
#include <deque>
#include <functional>

namespace interface
{
	// Bytes read from a socket and not yet taken as packets: taken from the
	// front by an offset, the front dropped on an append once it is half
	// of the whole ([EVENT_DISPATCH]: a deque copied byte by byte)
	struct InputBuffer
	{
		ss_ data;
		size_t at = 0;
		size_t size() const { return data.size() - at; }
		bool empty() const { return at == data.size(); }
		const char* begin() const { return data.data() + at; }
		void clear(){ data.clear(); at = 0; }
		void append(const char *p, size_t n){
			if(at > 0 && at * 2 >= data.size()){
				data.erase(0, at);
				at = 0;
			}
			data.append(p, n);
		}
		void append(const ss_ &s){ append(s.data(), s.size()); }
	};

	typedef size_t PacketType;

	// What one end of a stream may define, and the longest name; a reader ends
	// a stream over them as an unreadable one, a writer throws. The most seen
	// in use: 46 types (Kit's server to an editor), 37 bytes (2026-12-26).
	static const size_t MAX_PACKET_TYPES = 1024;
	static const size_t MAX_PACKET_NAME = 128;

	struct UnknownPacketReceived: public Exception {
		ss_ msg;
		UnknownPacketReceived(const ss_ &msg): Exception(msg){}
	};

	struct OutgoingPacketTypeRegistry
	{
		sm_<ss_, PacketType> m_types;
		sm_<PacketType, ss_> m_names;
		PacketType m_next_type = 100;

		void set(PacketType type, const ss_ &name){
			m_types[name] = type;
			m_names[type] = name;
		}
		PacketType get(const ss_ &name){
			auto it = m_types.find(name);
			if(it != m_types.end())
				return it->second;
			if(name.size() > MAX_PACKET_NAME)
				throw Exception("A packet's name of "+itos(name.size())+
						" bytes, over "+itos(MAX_PACKET_NAME)+": "+name);
			if(m_next_type >= 100 + MAX_PACKET_TYPES)
				throw Exception("Out of packet types ("+
						itos(MAX_PACKET_TYPES)+") at "+name);
			PacketType type = m_next_type++;
			m_types[name] = type;
			m_names[type] = name;
			return type;
		}
		ss_ get_name(PacketType type){
			auto it = m_names.find(type);
			if(it != m_names.end())
				return it->second;
			throw UnknownPacketReceived(ss_()+"Packet type not known: "+itos(type));
		}
	};

	struct IncomingPacketTypeRegistry
	{
		sm_<ss_, PacketType> m_types;
		sm_<PacketType, ss_> m_names;

		void set(PacketType type, const ss_ &name){
			m_types[name] = type;
			m_names[type] = name;
		}
		PacketType get_type(const ss_ &name){
			auto it = m_types.find(name);
			if(it != m_types.end())
				return it->second;
			throw UnknownPacketReceived(ss_()+"Packet not known: "+name);
		}
		ss_ get_name(PacketType type){
			auto it = m_names.find(type);
			if(it != m_names.end())
				return it->second;
			throw UnknownPacketReceived(ss_()+"Packet not known: "+itos(type));
		}
	};

	struct PacketStream
	{
		OutgoingPacketTypeRegistry m_outgoing_types;
		IncomingPacketTypeRegistry m_incoming_types;
		PacketType m_highest_known_type = 99;
		// How much of this stream has been read. Only the error message
		// wants it, and it is what tells a lost type definition from a
		// stream read at the wrong offset: a definition arrives before the
		// first payload that uses it, so an unknown type early is a
		// definition that went missing and one after megabytes of traffic
		// is framing.
		uint64_t m_input_offset = 0;
		// The largest packet, or fragment sequence, the reader takes: a
		// size comes off the wire as 32 bits, and a peer that announced
		// 4 GB was buffered until it came ([SECURITY_RUN_1]). Over it is
		// an UnknownPacketReceived, as an unreadable stream is. A server
		// sets its own (builtin/network).
		size_t m_max_packet_bytes = 256 * 1024 * 1024;

		// Bulk is sliced ([NET_CHANNELS]): a payload over FRAGMENT_BYTES
		// goes down the wire as core:fragment packets of that size, each
		// carrying the sequence's id, its index and count and the
		// payload's type, and the reader hands the whole back under its
		// own name. What it buys is that a small packet queued behind a
		// megabyte waits one fragment, not the megabyte, once the queue
		// in front of the socket takes it first. On the wire nothing
		// else changes: a payload under the size is what it always was.
		static const size_t FRAGMENT_BYTES = 64 * 1024;
		uint32_t m_next_fragment_id = 1;
		struct Fragments {
			ss_ name;
			size_t count = 0;
			sv_<ss_> parts;
			size_t have = 0;
			size_t bytes = 0;
		};
		sm_<uint32_t, Fragments> m_incoming_fragments;
		size_t incoming_bytes() const {
			size_t n = 0;
			for(const auto &pair : m_incoming_fragments)
				n += pair.second.bytes;
			return n;
		}

		// [u16 type][u8 flags][u32 size], then the payload. No flag is
		// defined; a reader refuses one it does not know.
		static const size_t HEADER_BYTES = 7;

		// Types 0-2 are known to both ends without a definition; core:hello
		// is the first packet each way (interface/protocol.h)
		PacketStream(){
			m_outgoing_types.set(0, "core:define_packet_type");
			m_incoming_types.set(0, "core:define_packet_type");
			m_outgoing_types.set(1, "core:fragment");
			m_incoming_types.set(1, "core:fragment");
			m_outgoing_types.set(2, "core:hello");
			m_incoming_types.set(2, "core:hello");
		}

		// budget_us: stop after a packet whose handling took the total
		// over this, leaving the rest in socket_buffer for the caller's
		// next turn; 0 drains everything, which is what it did before
		// there was a budget ([PACKET_STALL]: one update took every
		// buffered packet, and one of them can be 80 ms). Gives how many
		// packets it read, those that cb is not told of (a type's
		// definition, a fragment) with the rest. max_packets stops it after
		// so many of them, 0 not.
		size_t input(InputBuffer &socket_buffer,
				std::function<void(const ss_&name, const ss_&data)> cb,
				int64_t budget_us = 0, size_t max_packets = 0);

		// [LOAD_IN_FLIGHT] What is arriving and not yet whole: a packet
		// whose header is in socket_buffer and whose body is not all there,
		// or else the fragment sequence furthest along. False when nothing
		// is; an unknown type gives an empty name. size is a fragment
		// sequence's full count of fragments' worth, a little over.
		bool in_flight(const InputBuffer &socket_buffer, ss_ *name,
				size_t *have, size_t *size);

		// The callback is told whether what it is given may be thrown away
		// when a peer is behind: a payload may, and the
		// core:define_packet_type that names a type may never. The type is
		// counted as known as soon as it is written, so a definition
		// dropped is a definition never sent again, and that peer cannot
		// read anything of that type for the rest of the session.
		void output(const ss_ &name, const ss_ &data,
				std::function<void(ss_ &&packet_data, bool droppable)> cb,
				bool droppable = true);

		// [FILE_TRANSFER_LATENCY] A payload's fragments made one at a time,
		// as a sender's socket has room for them, rather than all at once:
		// begin_fragments() names the sequence (a new type's definition
		// goes through cb, as output() does) and fragment() frames its
		// index'th piece. On the wire it is what output() writes.
		struct FragmentSequence {
			uint32_t id = 0;
			PacketType type = 0;
			size_t count = 0;
		};
		FragmentSequence begin_fragments(const ss_ &name, size_t size,
				std::function<void(ss_ &&packet_data, bool droppable)> cb);
		ss_ fragment(const FragmentSequence &seq, size_t index,
				const ss_ &data);


	private:
		void send_new_types(
				std::function<void(ss_ &&packet_data, bool droppable)> cb);
	};

	// **A stream that goes on over another connection** ([CLIENT_RESUME]):
	// each end numbers the stream's packets from its first, the hello, and
	// at a resume tells the other how many whole ones it got and of how
	// many bytes; that other goes on from the next. Both ends count as they
	// read and write bytes, whatever is in the packets; the bytes are what
	// shows a count gone wrong. packet_stream.cpp's self_check() cuts a
	// stream at every byte.

	// What one end has read
	struct ReceivedPackets
	{
		uint64_t packets = 0; // whole ones
		uint64_t bytes = 0; // of them
		// The next one's bytes so far, not in the two above
		size_t partial = 0;

		void take(const char *p, size_t n);
		// The connection is gone: the part of a packet at the end of what
		// was read comes again, whole
		void drop_partial(InputBuffer &buffer);

	private:
		unsigned char m_header[PacketStream::HEADER_BYTES];
		size_t m_left = 0;
	};

	// What one end has written, and what of it the other has not confirmed
	struct SentPackets
	{
		// Off, a packet is counted only
		bool keep = false;

		// A packet, framing being its bytes that are not the stream's (a
		// WebSocket frame's header). Kept ones are written as next() gives
		// them, one add() to one next() while connected
		void add(const ss_ &packet, size_t framing = 0);
		const ss_* next();
		size_t kept_bytes() const { return m_kept_bytes; }
		// Of what next() has still to give
		size_t waiting_bytes() const { return m_waiting_bytes; }
		uint64_t given() const { return m_packets + m_next; }
		// Over max bytes unconfirmed, all are let go: the stream can go on
		// after a cut again once the other end has confirmed them
		void limit(size_t max){
			if(m_kept_bytes > max && m_waiting_bytes == 0)
				forget();
		}
		void forget();
		// The other end has got this many: false if that is not possible
		bool confirm(uint64_t packets);
		// It goes on from there over a new connection: false if it cannot
		bool resume(uint64_t packets, uint64_t bytes);

	private:
		struct Kept {
			ss_ data;
			size_t framing;
		};
		std::deque<Kept> m_kept;
		size_t m_next = 0; // of m_kept, what next() gives
		size_t m_kept_bytes = 0;
		size_t m_waiting_bytes = 0;
		uint64_t m_packets = 0, m_bytes = 0; // before m_kept
	};
}
// vim: set noet ts=4 sw=4:
