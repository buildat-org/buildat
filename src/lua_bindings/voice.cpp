// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [VOICE_CHAT] The client's half of voice chat: the microphone, the codec
// and the speakers' streams. builtin/voice is the rest (its api.h says
// what voice chat is); its client Lua carries the frames this makes and
// hands this the ones the server forwards.
//
// **The microphone is the user's** ([VOICE_CHAT] privacy): it opens only
// while the preference voice_chat says push_to_talk or open_mic (off and
// listen, the default, never open it), only while served code runs (a
// connection, not the launcher), and in push to talk only at the first
// press of the client's voice key, which the key store holds and no
// server can bind. From then on it stays open until the connection ends or
// the preference changes, and samples are kept only while the key is held
// (or, with open mic, while the level says someone speaks). Nothing here
// records or stores what it hears; the log says when the microphone
// opens and closes, never what passed through it.
//
// **The codec**: IMA ADPCM, 4 bits a sample at 16 kHz mono (64 kbit/s), in
// frames of 40 ms: a frame is [u8 codec 1][u16 seq][s16 predictor][u8 step
// index][u8 0][320 bytes of nibbles], 327 bytes, decodable on its own.
// simplified: no Opus (a 3rdparty library for three toolchains); its
// codec byte is the upgrade path, at 16-24 kbit/s with loss concealment.
//
// **Playback**: a SoundStream for each speaker on a SoundSource of sound
// type "Voice" (the master volume applies), the server's gain and pan set
// on it. A jitter buffer in the stream: it starts at 80 ms queued, an
// underrun plays silence and waits for 80 ms again, and past 400 ms queued
// (a burst after a stall) the oldest is dropped down to 120 ms. A lost
// frame is silence. On the web SDL's callback runs on the page's thread,
// so a long frame is heard as a gap there (jam's [MUSIC_WEB_RING] is the
// upgrade).
//
// The checks' knobs, never a player's: BUILDAT_VOICE_TEST_SOURCE=tone:<hz>
// or a .wav (16-bit mono 16 kHz) is the microphone instead of the device,
// at the wall clock's pace; BUILDAT_VOICE_TEST_SINK=1 logs, each second
// and each speaker, what the client would play (frames, a frequency by
// zero crossings, the level after the gain, frames lost).
#include "lua_bindings/util.h"
#include "lua_bindings/init.h"
#include "client/app.h"
#include "core/log.h"
#include "interface/os.h"
#include <Audio/SoundSource.h>
#include <Audio/SoundStream.h>
#include <Core/Context.h>
#include <Input/Input.h>
#include <Scene/Scene.h>
#include <Scene/Node.h>
#include <UI/UI.h>
#include <UI/LineEdit.h>
#include <SDL/SDL.h>
#include <atomic>
#include <cmath>
#include <cstring>
#include <deque>
#include <fstream>
#include <map>
#include <mutex>
#include <vector>
#define MODULE "voice"

using namespace Urho3D;

namespace lua_bindings {
namespace voice {

static const int RATE = 16000;
static const int FRAME = 640; // 40 ms
static const int BLOCK = 4 + FRAME / 2;
static const int PAYLOAD = 3 + BLOCK; // codec, seq, block
static const uint8_t CODEC_ADPCM = 1;
static const double PI = 3.14159265358979323846;
enum { MODE_OFF, MODE_LISTEN, MODE_PTT, MODE_OPEN };

// ---- IMA ADPCM

static const int16_t STEP[89] = {7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19,
	21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107,
	118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449,
	494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552,
	1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871,
	5358, 5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899,
	15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767};
static const int8_t INDEX_STEP[16] = {-1, -1, -1, -1, 2, 4, 6, 8,
	-1, -1, -1, -1, 2, 4, 6, 8};

struct Adpcm { int pred = 0, index = 0; };

static int adpcm_step(Adpcm &s, int nibble)
{
	const int step = STEP[s.index];
	int diff = step >> 3;
	if(nibble & 4) diff += step;
	if(nibble & 2) diff += step >> 1;
	if(nibble & 1) diff += step >> 2;
	s.pred += (nibble & 8) ? -diff : diff;
	s.pred = s.pred < -32768 ? -32768 : s.pred > 32767 ? 32767 : s.pred;
	s.index += INDEX_STEP[nibble];
	s.index = s.index < 0 ? 0 : s.index > 88 ? 88 : s.index;
	return s.pred;
}

// FRAME samples into BLOCK bytes; the step index goes on from the last
// frame's (`s`), the predictor starts at the first sample
static void encode(Adpcm &s, const int16_t *in, uint8_t *out)
{
	s.pred = in[0];
	out[0] = (uint8_t)(s.pred & 0xff);
	out[1] = (uint8_t)((s.pred >> 8) & 0xff);
	out[2] = (uint8_t)s.index;
	out[3] = 0;
	for(int i = 0; i < FRAME; i++){
		const int step = STEP[s.index];
		int diff = in[i] - s.pred, nibble = 0;
		if(diff < 0){ nibble = 8; diff = -diff; }
		if(diff >= step){ nibble |= 4; diff -= step; }
		if(diff >= step >> 1){ nibble |= 2; diff -= step >> 1; }
		if(diff >= step >> 2){ nibble |= 1; }
		adpcm_step(s, nibble);
		if(i & 1)
			out[4 + i / 2] |= (uint8_t)(nibble << 4);
		else
			out[4 + i / 2] = (uint8_t)nibble;
	}
}

// BLOCK bytes into FRAME samples; false: not a block
static bool decode(const uint8_t *in, int16_t *out)
{
	Adpcm s;
	s.pred = (int16_t)(in[0] | in[1] << 8);
	s.index = in[2];
	if(s.index > 88)
		return false;
	for(int i = 0; i < FRAME; i++)
		out[i] = (int16_t)adpcm_step(s, (in[4 + i / 2] >> ((i & 1) * 4)) & 15);
	return true;
}

// A 440 Hz tone at -10 dBFS through the codec: within 20 dB of it
// The codec through a 440 Hz tone, <frames> of it: its SNR (dB). Throws
// under 20 dB
static double self_check(int frames)
{
	int16_t in[FRAME], out[FRAME];
	uint8_t block[BLOCK];
	Adpcm s;
	double sig = 0, err = 0;
	for(int f = 0; f < frames; f++){
		for(int i = 0; i < FRAME; i++)
			in[i] = (int16_t)(10000 * sin(2 * PI * 440 * (f * FRAME + i) / RATE));
		encode(s, in, block);
		if(!decode(block, out))
			throw Exception("voice: the ADPCM self-check's block");
		for(int i = 0; f > 0 && i < FRAME; i++){
			sig += (double)in[i] * in[i];
			err += (double)(in[i] - out[i]) * (in[i] - out[i]);
		}
	}
	const double snr = 10 * log10(sig / std::max(1.0, err));
	if(snr < 20)
		throw Exception("voice: the ADPCM self-check: SNR "+ftos(snr)+" dB");
	return snr;
}

static double level_db(const int16_t *s, int n)
{
	double sum = 0;
	for(int i = 0; i < n; i++)
		sum += (double)s[i] * s[i];
	return sum <= 0 ? -120 : 10 * log10(sum / n / (32768.0 * 32768.0));
}

// ---- Playback

class VoiceStream: public SoundStream
{
public:
	VoiceStream(){ SetFormat(RATE, true, false); }
	void push(const int16_t *s, size_t n)
	{
		std::lock_guard<std::mutex> lock(m);
		q.insert(q.end(), s, s + n);
		if(q.size() > (size_t)RATE * 400 / 1000)
			q.erase(q.begin(), q.end() - RATE * 120 / 1000);
	}
	size_t queued()
	{
		std::lock_guard<std::mutex> lock(m);
		return q.size();
	}
	// The audio thread's
	unsigned GetData(signed char *dest, unsigned bytes) override
	{
		std::lock_guard<std::mutex> lock(m);
		int16_t *out = (int16_t*)dest;
		const size_t n = bytes / 2;
		if(!playing && q.size() >= (size_t)RATE * 80 / 1000)
			playing = true;
		size_t k = playing ? std::min(n, q.size()) : 0;
		std::copy(q.begin(), q.begin() + k, out);
		q.erase(q.begin(), q.begin() + k);
		if(k < n){
			memset(out + k, 0, (n - k) * 2);
			playing = false;
		}
		return (unsigned)(n * 2);
	}
private:
	std::mutex m;
	std::deque<int16_t> q;
	bool playing = false;
};

struct Sink
{
	int64_t since = 0;
	int frames = 0, lost = 0, crossings = 0, samples = 0;
	double sum = 0, gain = 0, pan = 0;
};

struct Speaker
{
	SharedPtr<Node> node;
	SharedPtr<VoiceStream> stream;
	ss_ name;
	int64_t last_us = 0;
	int last_seq = -1;
	Sink sink;
};

// Heap state never freed at exit: close() releases it while the Context
// lives (CApp::run(), a connection's end)
struct State
{
	std::atomic<int> mode{MODE_LISTEN};
	int key = KEY_V;
	bool said_closed = false;
	// Push to talk: the key read down last frame; why this press is not
	// talk (nullptr: it is), kept until the key is up
	bool key_was_down = false;
	const char *ignored = nullptr;
	// The microphone: SDL's device, or the test source
	SDL_AudioDeviceID dev = 0;
	bool open = false;
	std::vector<int16_t> cb; // the callback's, under the device's lock
	ss_ test;
	double tone = 0;
	std::vector<int16_t> wav;
	int64_t test_t0 = 0, test_made = 0;
	std::vector<int16_t> pcm;
	Adpcm enc;
	uint16_t seq = 0;
	int vad_left = 0;
	bool talking = false;
	int64_t talked_us = 0;
	int64_t sent = 0, sent_bytes = 0;
	SharedPtr<Scene> scene;
	std::map<uint32_t, Speaker> speakers;
	bool sink = false;
};
static State &g = *new State;

static void capture_cb(void*, Uint8 *stream, int len)
{
	const int16_t *s = (const int16_t*)stream;
	g.cb.insert(g.cb.end(), s, s + len / 2);
	if(g.cb.size() > (size_t)RATE)
		g.cb.erase(g.cb.begin(), g.cb.end() - RATE);
}

static void close_capture(const char *why)
{
	if(!g.open)
		return;
	if(g.dev)
		SDL_CloseAudioDevice(g.dev);
	g.dev = 0;
	g.open = false;
	g.cb.clear();
	g.pcm.clear();
	g.talking = false;
	log_i(MODULE, "voice: the microphone closed (%s)", why);
}

static bool read_wav(const ss_ &path, std::vector<int16_t> &out, ss_ &why)
{
	std::ifstream f(path, std::ios::binary);
	ss_ d((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
	// simplified: the canonical 44-byte header, 16-bit mono 16 kHz only
	if(d.size() < 44 || d.compare(0, 4, "RIFF") != 0 ||
			d.compare(8, 4, "WAVE") != 0){
		why = "not a WAV file";
		return false;
	}
	auto u16 = [&](size_t at){ return (int)(uint8_t)d[at] | (uint8_t)d[at + 1] << 8; };
	auto u32 = [&](size_t at){ return (uint32_t)u16(at) | (uint32_t)u16(at + 2) << 16; };
	if(u16(20) != 1 || u16(22) != 1 || u32(24) != (uint32_t)RATE ||
			u16(34) != 16){
		why = "not 16-bit mono PCM at 16 kHz";
		return false;
	}
	out.resize((d.size() - 44) / 2);
	memcpy(out.data(), d.data() + 44, out.size() * 2);
	return !out.empty();
}

static bool open_capture()
{
	const char *t = getenv("BUILDAT_VOICE_TEST_SOURCE");
	g.test = t ? t : "";
	g.enc = Adpcm();
	g.pcm.clear();
	if(!g.test.empty()){
		ss_ why;
		g.tone = 0;
		g.wav.clear();
		if(g.test.compare(0, 5, "tone:") == 0)
			g.tone = atof(g.test.c_str() + 5);
		else if(!read_wav(g.test, g.wav, why)){
			log_w(MODULE, "voice: the test source %s: %s", cs(g.test), cs(why));
			return false;
		}
		if(g.wav.empty() && !(g.tone > 0 && g.tone < RATE / 2)){
			log_w(MODULE, "voice: the test source: tone:<hz> or a .wav");
			return false;
		}
		g.test_t0 = interface::os::time_us();
		g.test_made = 0;
		g.open = true;
		log_i(MODULE, "voice: the microphone opened (the test source %s)",
				cs(g.test));
		return true;
	}
	if(!SDL_WasInit(SDL_INIT_AUDIO) && SDL_InitSubSystem(SDL_INIT_AUDIO) != 0){
		log_w(MODULE, "voice: no audio: %s", SDL_GetError());
		return false;
	}
	SDL_AudioSpec want, have;
	SDL_zero(want);
	want.freq = RATE;
	want.format = AUDIO_S16SYS;
	want.channels = 1;
	want.samples = 512;
	want.callback = capture_cb;
	// SDL converts to this from whatever the device has (the browser's
	// rate on the web, where this asks getUserMedia)
	g.dev = SDL_OpenAudioDevice(nullptr, 1, &want, &have, 0);
	if(!g.dev){
		log_w(MODULE, "voice: the microphone did not open: %s", SDL_GetError());
		return false;
	}
	g.cb.clear();
	SDL_PauseAudioDevice(g.dev, 0);
	g.open = true;
	log_i(MODULE, "voice: the microphone opened (the default capture device, "
			"%d Hz)", have.freq);
	return true;
}

// The samples captured since the last call, onto g.pcm
static void take_samples()
{
	if(g.test.empty()){
		SDL_LockAudioDevice(g.dev);
		g.pcm.insert(g.pcm.end(), g.cb.begin(), g.cb.end());
		g.cb.clear();
		SDL_UnlockAudioDevice(g.dev);
		return;
	}
	const int64_t due = (interface::os::time_us() - g.test_t0) * RATE / 1000000;
	int64_t n = std::min<int64_t>(due - g.test_made, RATE);
	for(; n > 0; n--, g.test_made++){
		int16_t v = g.wav.empty() ?
				(int16_t)(10000 * sin(2 * PI * g.tone * g.test_made / RATE)) :
				g.wav[g.test_made % g.wav.size()];
		g.pcm.push_back(v);
	}
}

static Context* context_of(lua_State *L)
{
	lua_getfield(L, LUA_REGISTRYINDEX, "__buildat_app");
	app::App *a = (app::App*)lua_touserdata(L, -1);
	lua_pop(L, 1);
	return a && a->get_scene() ? a->get_scene()->GetContext() : nullptr;
}

// The voice key held, not typing into a field and without Ctrl (Kit's
// editor pastes with Ctrl+V). A press that was either is none until the
// key is up: Ctrl let go before the V of a paste does not talk.
static bool key_held(lua_State *L)
{
	Context *c = context_of(L);
	Input *in = c ? c->GetSubsystem<Input>() : nullptr;
	const bool down = in && g.key > 0 && in->GetKeyDown(g.key);
	if(!down){
		if(g.key_was_down)
			log_i(MODULE, "voice: the voice key up, %lld frames sent",
					(long long)g.sent);
		g.key_was_down = false;
		g.ignored = nullptr;
		return false;
	}
	g.key_was_down = true;
	if(g.ignored)
		return false;
	UI *ui = c->GetSubsystem<UI>();
	UIElement *f = ui ? ui->GetFocusElement() : nullptr;
	g.ignored = in->GetQualifierDown(QUAL_CTRL) ? "Ctrl held" :
			f && f->IsInstanceOf<LineEdit>() ? "a text field has the keys" :
			nullptr;
	if(g.ignored)
		log_i(MODULE, "voice: the voice key ignored: %s", g.ignored);
	return !g.ignored;
}

// poll() -> {frame, ...} or nil, talking: what was said since the last
// call, each a voice:up payload, while the user talks; nil with the
// microphone closed. Called each frame by builtin/voice's client Lua.
static int l_poll(lua_State *L)
{
	const int mode = g.mode.load();
	if(mode < MODE_PTT){
		close_capture("voice_chat is not push_to_talk or open_mic");
		if(!g.said_closed){
			g.said_closed = true;
			log_i(MODULE, "voice: the microphone stays closed: voice_chat is %s",
					mode == MODE_OFF ? "off" : "listen");
		}
		lua_pushnil(L);
		lua_pushboolean(L, 0);
		return 2;
	}
	const bool held = mode == MODE_PTT && key_held(L);
	if(mode == MODE_PTT && !g.open && !held && !g.said_closed){
		g.said_closed = true;
		log_i(MODULE, "voice: push to talk: the microphone opens at the "
				"first press of the voice key");
	}
	if(!g.open && (mode == MODE_OPEN || held) && !open_capture()){
		// Not again: the user's preference is to talk, the device is not
		// there; a change of the preference tries again
		g.mode = MODE_LISTEN;
	}
	if(!g.open){
		lua_pushnil(L);
		lua_pushboolean(L, 0);
		return 2;
	}
	take_samples();
	lua_newtable(L);
	int n = 0;
	size_t at = 0;
	bool talked = false;
	for(; at + FRAME <= g.pcm.size(); at += FRAME){
		const int16_t *s = g.pcm.data() + at;
		bool talk = held;
		if(mode == MODE_OPEN){
			// simplified: a fixed level gate (-45 dBFS) held 400 ms, no
			// noise estimate; the upgrade is Opus's or a WebRTC VAD
			if(level_db(s, FRAME) > -45)
				g.vad_left = 10;
			talk = g.vad_left > 0;
			if(g.vad_left > 0)
				g.vad_left--;
		}
		if(!talk)
			continue;
		uint8_t p[PAYLOAD];
		p[0] = CODEC_ADPCM;
		p[1] = (uint8_t)(g.seq & 0xff);
		p[2] = (uint8_t)(g.seq >> 8);
		encode(g.enc, s, p + 3);
		if(!g.test.empty() && g.seq % 25 == 0)
			log_i(MODULE, "voice test: frame %u captured at %lld us", g.seq,
					(long long)(g.test_t0 + (g.test_made - (int64_t)(g.pcm.size()
					- at - FRAME)) * 1000000 / RATE));
		g.seq++;
		g.sent++;
		g.sent_bytes += PAYLOAD;
		lua_pushlstring(L, (const char*)p, PAYLOAD);
		lua_rawseti(L, -2, ++n);
		talked = true;
	}
	g.pcm.erase(g.pcm.begin(), g.pcm.begin() + at);
	const int64_t now = interface::os::time_us();
	if(talked)
		g.talked_us = now;
	// Talking: a frame went in the last 100 ms (they go 40 ms apart), or
	// the key is held
	g.talking = held || now - g.talked_us < 100000;
	if(n == 0){
		lua_pop(L, 1);
		lua_pushnil(L);
	}
	lua_pushboolean(L, g.talking);
	return 2;
}

static void sink_frame(Speaker &sp, uint32_t id, const int16_t *s, int seq,
		double gain, double pan)
{
	Sink &k = sp.sink;
	const int64_t now = interface::os::time_us();
	if(!k.since)
		k.since = now;
	k.frames++;
	for(int i = 0; i < FRAME; i++){
		k.sum += (double)s[i] * s[i] * gain * gain;
		if(i > 0 && (s[i - 1] < 0) != (s[i] < 0))
			k.crossings++;
	}
	k.samples += FRAME;
	k.gain = gain;
	k.pan = pan;
	if(seq % 25 == 0)
		log_i(MODULE, "voice sink: frame %d from %s arrived at %lld us, %d ms "
				"queued", seq, cs(sp.name), (long long)now,
				(int)(sp.stream->queued() * 1000 / RATE));
	if(now - k.since < 1000000)
		return;
	const double secs = (double)k.samples / RATE;
	log_i(MODULE, "voice sink: %s (%u): %d frames, %.0f Hz, %.1f dBFS, "
			"gain %.2f, pan %.2f, %d lost", cs(sp.name), id, k.frames,
			k.crossings / 2.0 / secs,
			k.sum <= 0 ? -120.0 : 10 * log10(k.sum / k.samples / (32768.0 * 32768.0)),
			k.gain, k.pan, k.lost);
	k = Sink();
}

// play(speaker, name, packet, volume): a voice:down packet ([u32 speaker]
// [u8 gain, 128 = 1][s8 pan, 127 = right] then a voice:up payload) for
// that speaker's stream, at the server's gain times volume (the
// listener's own for that speaker, 0...2). false: not a frame
static int l_play(lua_State *L)
{
	const uint32_t id = (uint32_t)luaL_checknumber(L, 1);
	const ss_ name = lua_checkcppstring(L, 2);
	const ss_ data = lua_checkcppstring(L, 3);
	double vol = luaL_checknumber(L, 4);
	vol = vol != vol || vol < 0 ? 0 : vol > 2 ? 2 : vol;
	const uint8_t *d = (const uint8_t*)data.data();
	int16_t pcm[FRAME];
	if(data.size() != 6 + (size_t)PAYLOAD || d[6] != CODEC_ADPCM ||
			!decode(d + 9, pcm)){
		lua_pushboolean(L, 0);
		return 1;
	}
	Context *c = context_of(L);
	if(!c)
		return 0;
	const double gain = d[4] / 128.0 * vol;
	const double pan = (int8_t)d[5] / 127.0;
	const int seq = d[7] | d[8] << 8;
	if(!g.scene)
		g.scene = new Scene(c);
	// A speaker not heard for a minute: their stream gone
	const int64_t now = interface::os::time_us();
	for(auto it = g.speakers.begin(); it != g.speakers.end();)
		it = it->first != id && now - it->second.last_us > 60000000 ?
				g.speakers.erase(it) : std::next(it);
	Speaker &sp = g.speakers[id];
	if(!sp.node){
		sp.node = g.scene->CreateChild("voice");
		sp.stream = new VoiceStream();
		SoundSource *src = sp.node->CreateComponent<SoundSource>();
		src->SetSoundType("VoiceChat"); // (not "Voice": an app's own)
		src->Play(sp.stream);
	}
	sp.name = name.substr(0, 64);
	if(sp.last_seq >= 0){
		const int gap = (seq - sp.last_seq - 1) & 0xffff;
		if(gap > 0 && gap < 25){
			// A lost frame is silence ([u16] wraps; a long gap is a new talk)
			static const int16_t zero[FRAME] = {};
			for(int i = 0; i < gap; i++)
				sp.stream->push(zero, FRAME);
			sp.sink.lost += gap;
		}
	}
	sp.last_seq = seq;
	sp.last_us = now;
	sp.stream->push(pcm, FRAME);
	SoundSource *src = sp.node->GetComponent<SoundSource>();
	src->SetGain((float)gain);
	src->SetPanning((float)pan);
	if(g.sink)
		sink_frame(sp, id, pcm, seq, gain, pan);
	lua_pushboolean(L, 1);
	return 1;
}

// stop(speaker): their stream gone (they left)
static int l_stop(lua_State *L)
{
	g.speakers.erase((uint32_t)luaL_checknumber(L, 1));
	return 0;
}

// stats() -> {mode, open, talking, sent, sent_bytes, speakers}
static int l_stats(lua_State *L)
{
	static const char *MODES[] = {"off", "listen", "push_to_talk", "open_mic"};
	lua_newtable(L);
	lua_pushstring(L, MODES[g.mode.load()]);
	lua_setfield(L, -2, "mode");
	lua_pushboolean(L, g.open);
	lua_setfield(L, -2, "open");
	lua_pushboolean(L, g.talking);
	lua_setfield(L, -2, "talking");
	lua_pushnumber(L, (double)g.sent);
	lua_setfield(L, -2, "sent");
	lua_pushnumber(L, (double)g.sent_bytes);
	lua_setfield(L, -2, "sent_bytes");
	lua_pushinteger(L, (lua_Integer)g.speakers.size());
	lua_setfield(L, -2, "speakers");
	return 1;
}

// Trusted: the voice key's code (the key store's "voice"; 0 none)
static int l_set_key(lua_State *L)
{
	g.key = luaL_checkinteger(L, 1);
	return 0;
}

// close([game]): the microphone and the streams let go; the connection
// ended (the sandbox's reset), or with true the game's voice went off
static int l_close(lua_State *L)
{
	voice_close(lua_toboolean(L, 1) ? "the game's voice is off" :
			"the connection ended");
	return 0;
}

} // namespace voice

void voice_set_mode(int mode)
{
	using namespace voice;
	if(mode < MODE_OFF || mode > MODE_OPEN || mode == g.mode.load())
		return;
	g.mode = mode;
	g.said_closed = false;
	if(mode < MODE_PTT)
		close_capture("voice_chat changed");
}

void voice_close(const char *why)
{
	using namespace voice;
	close_capture(why);
	g.speakers.clear();
	g.scene.Reset();
	g.said_closed = false;
	g.key_was_down = false;
	g.ignored = nullptr;
	g.seq = 0;
}

void init_voice(lua_State *L)
{
	using namespace voice;
	self_check(3);
	g.sink = getenv("BUILDAT_VOICE_TEST_SINK") != nullptr;
	if(g.sink){
		// The codec's cost, for the checks: 10 s of a talker's audio
		const int64_t t0 = interface::os::time_us();
		const double snr = self_check(250);
		log_i(MODULE, "voice test: the codec: %.1f dB SNR on a tone, %.1f us "
				"to encode and decode 40 ms", snr,
				(interface::os::time_us() - t0) / 250.0);
	}
	static const luaL_Reg fns[] = {
		{"__buildat_voice_poll", guarded<l_poll>},
		{"__buildat_voice_play", guarded<l_play>},
		{"__buildat_voice_stop", guarded<l_stop>},
		{"__buildat_voice_stats", guarded<l_stats>},
		{"__buildat_voice_set_key", guarded<l_set_key>},
		{"__buildat_voice_close", guarded<l_close>},
		{nullptr, nullptr},
	};
	for(const luaL_Reg *f = fns; f->name; f++){
		lua_pushcfunction(L, f->func);
		lua_setglobal(L, f->name);
	}
}

} // namespace lua_bindings
// vim: set noet ts=4 sw=4:
