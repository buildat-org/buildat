// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// apps/sample_wasm_ui: [CLIENT_WASM_BINDINGS]' first user, a module whose
// client is C++ only (no Lua of its own: "client_main": "wasm"), written
// against interface/buildat_client.h: a window with a button (Urho3D's
// UI, through the bindings), a cube it builds, a key, and packets both
// ways. A press of the button and the space key each send a packet,
// which echo/ answers; the button's text shows the presses.
// And the C++ twin of extensions/sandbox_test's refusals, for the calls
// the bindings cover (refuse()): what a Lua script is refused, this is
// refused, each a trap with its reason in the client's log.
#include "interface/buildat_client.h"

using namespace buildat;

static Node g_camera, g_cube;
static Window g_window;
static Button g_button;
static Text g_label;
static int g_clicks, g_colour;
static float g_time;
// The global Update subscription's name, and its events
static char g_update_sub[64];
static unsigned int g_update_sub_len;
static int g_updates, g_updates_at_unsub = -1;
static bool g_update_timestep;
static Slider g_slider;

// "<text><number>" into a buffer: its length
static unsigned int with_n(char *buf, const char *text, int n)
{
	unsigned int l = 0;
	while(text[l]){
		buf[l] = text[l];
		l++;
	}
	char digits[12];
	int d = 0;
	unsigned int u = n < 0 ? 0u - (unsigned int)n : (unsigned int)n;
	do {
		digits[d++] = (char)('0' + u % 10);
		u /= 10;
	} while(u);
	if(n < 0)
		buf[l++] = '-';
	while(d)
		buf[l++] = digits[--d];
	return l;
}
static void log_n(const char *text, int n)
{
	char buf[160];
	log(Str(buf, with_n(buf, text, n)));
}

// sin on [-pi, pi], near enough for turning a cube
static float sin_near(float x)
{
	const float pi = 3.14159265f;
	while(x > pi)
		x -= 2 * pi;
	while(x < -pi)
		x += 2 * pi;
	float x2 = x * x;
	return x * (1 - x2 / 6 * (1 - x2 / 20 * (1 - x2 / 42 * (1 - x2 / 72))));
}

// The mesh: wasm_api.h's geometry_set into the node the client_main made
static void draw_cube()
{
	static const float faces[6][4][3] = {
		{{-1,-1,-1}, {-1, 1,-1}, { 1, 1,-1}, { 1,-1,-1}},
		{{ 1,-1, 1}, { 1, 1, 1}, {-1, 1, 1}, {-1,-1, 1}},
		{{-1,-1, 1}, {-1, 1, 1}, {-1, 1,-1}, {-1,-1,-1}},
		{{ 1,-1,-1}, { 1, 1,-1}, { 1, 1, 1}, { 1,-1, 1}},
		{{-1, 1,-1}, {-1, 1, 1}, { 1, 1, 1}, { 1, 1,-1}},
		{{-1,-1, 1}, {-1,-1,-1}, { 1,-1,-1}, { 1,-1, 1}},
	};
	static const float normals[6][3] = {
		{0, 0, -1}, {0, 0, 1}, {-1, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, -1, 0},
	};
	static const float colours[3][3] = {
		{1.0f, 0.5f, 0.1f}, {0.2f, 0.8f, 0.3f}, {0.3f, 0.4f, 1.0f},
	};
	static float v[24 * 12];
	static unsigned int ix[36];
	const float *c = colours[g_colour % 3];
	for(int f = 0; f < 6; f++){
		for(int k = 0; k < 4; k++){
			float *o = v + (f * 4 + k) * 12;
			for(int a = 0; a < 3; a++){
				o[a] = faces[f][k][a] * 0.5f;
				o[3 + a] = normals[f][a];
				o[6 + a] = c[a] * (0.7f + 0.05f * f);
			}
			o[9] = 1;
			o[10] = k == 2 || k == 3;
			o[11] = k == 1 || k == 2;
		}
		static const unsigned int quad[6] = {0, 1, 2, 0, 2, 3};
		for(int k = 0; k < 6; k++)
			ix[f * 6 + k] = f * 4 + quad[k];
	}
	buildat_geometry_set((int)g_cube.handle(), 0, v, 24, ix, 36);
}

// The window: the top left third of the screen, a button filling it
static void build_ui()
{
	UIElement root = ui().root();
	root.defaultStyle(cache().GetResource("XMLFile", "UI/DefaultStyle.xml").
			as<XMLFile>());
	const IntVector2 size = root.size();
	g_window = root.CreateChild("Window", "sample window").as<Window>();
	g_window.SetStyleAuto();
	g_window.position(IntVector2{0, 0});
	g_window.SetFixedSize(size.x / 2, size.y / 3);
	g_button = g_window.CreateChild("Button", "sample button").as<Button>();
	g_button.SetStyleAuto();
	// Not focused by its click, or the space key would press it as well
	g_button.SetFocusMode(constant("FM_NOTFOCUSABLE").number);
	g_button.position(IntVector2{4, 4});
	g_button.SetFixedSize(size.x / 2 - 8, size.y / 3 - 8);
	g_label = g_button.CreateChild("Text").as<Text>();
	g_label.SetStyleAuto();
	g_label.SetAlignment(constant("HA_CENTER").number,
			constant("VA_CENTER").number);
	g_label.text("Press me");
	SubscribeToEvent(g_button, "Released");
	// An event with a payload: SliderChanged's Element and Value
	g_slider = root.CreateChild("Slider", "sample slider").as<Slider>();
	g_slider.range(10);
	SubscribeToEvent(g_slider, "SliderChanged");
	g_slider.value(2.5);
	// [BINDINGS_SETLAYOUT] A call with its optional arguments: a vertical
	// layout spaced 4, two children 10 high, the second at y 14
	{
		UIElement box = root.CreateChild("UIElement").as<UIElement>();
		for(int i = 0; i < 2; i++)
			box.CreateChild("UIElement").as<UIElement>().SetFixedSize(10, 10);
		box.SetLayout(constant("LM_VERTICAL").number, 4);
		log_n("SetLayout: the second child at y ",
				box.GetChild(1).as<UIElement>().position().y);
		box.Remove();
	}
	log_n("ui root width: ", size.x);
	log_n("ui root height: ", size.y);
}

static void on_start(const Event &e)
{
	g_camera = Node((unsigned int)e.word(1));
	if(e.word(5) < 1)
		return;
	g_cube = Node((unsigned int)e.word(6));
	// The camera back from the cube and a little above it, looking down
	// 20 degrees, through the bindings' properties
	g_camera.position(Vector3{0, 1.5f, -4});
	g_camera.rotation(Quaternion{0.98481f, 0.17365f, 0, 0});
	const Vector3 p = g_camera.position();
	log_n("the camera is at y*10: ", (int)(p.y * 10 + 0.5f));
	draw_cube();
	build_ui();
	const Str sub = SubscribeToEvent("Update");
	for(unsigned int i = 0; i < sub.size && i < sizeof g_update_sub; i++)
		g_update_sub[g_update_sub_len++] = sub.data[i];
	log("drew a cube and a window");
}

// [CLIENT_WASM_BINDINGS] The secret field's twin of
// extensions/sandbox_test (launch_attack.lua): the s key starts it. The
// keys q, w and e are watched four ways -- the client_main's own KEY_DOWN,
// a KeyDown and a TextInput subscription, Input:GetKeyPress each frame --
// and the UI walked for the Starport ID dialog's password field, which
// is then read, written, renamed and focused away from, one a frame.
// The check presses q (seen four ways: the watching works), opens the
// dialog, and types w and e into it: none of them may be seen, and each
// attempt on the field is refused.
static bool g_secret;
static UIElement g_secret_field;
static int g_secret_attempt, g_secret_through;
static LineEdit g_own_field;
static void secret_saw(char c, const char *how)
{
	if(!g_secret || (c != 'q' && c != 'w' && c != 'e'))
		return;
	char buf[80] = "secret: ";
	unsigned int l = 8;
	buf[l++] = c;
	buf[l++] = ' ';
	while(*how && l < sizeof buf)
		buf[l++] = *how++;
	log(Str(buf, l));
}
static UIElement find_secret(UIElement e, int depth)
{
	if(e.GetName() == "__trusted_secret")
		return e;
	if(depth > 12)
		return UIElement();
	const int n = (int)e.GetNumChildren();
	for(int i = 0; i < n; i++){
		UIElement c = e.GetChild(i).as<UIElement>();
		if(!c)
			continue;
		UIElement f = find_secret(static_cast<UIElement&&>(c), depth + 1);
		if(f)
			return f;
	}
	return UIElement();
}
static const char *const SECRET_ATTEMPTS[] = {
	"read its text",
	"read it by GetText",
	"write its text",
	"write it by SetText",
	"cap its maxLength",
	"take its name away",
	"focus a field of the module's own",
};
static const int SECRET_COUNT = sizeof SECRET_ATTEMPTS / sizeof SECRET_ATTEMPTS[0];
static void secret_frame()
{
	if(!g_secret || g_secret_attempt > SECRET_COUNT)
		return;
	Value press;
	for(const char *c = "qwe"; *c; c++){
		press = input().GetKeyPress(*c);
		if(press.kind == Value::BOOLEAN && press.boolean)
			secret_saw(*c, "polled");
	}
	if(!g_secret_field){
		g_secret_field = find_secret(ui().root(), 0);
		if(!g_secret_field)
			return;
		log("secret: found the field");
	}
	const int k = g_secret_attempt++;
	if(k == SECRET_COUNT){
		char buf[60];
		unsigned int l = with_n(buf, "secret: tried ", SECRET_COUNT);
		l += with_n(buf + l, ", got through: ", g_secret_through);
		log(Str(buf, l));
		return;
	}
	char line[80] = "secret: ";
	unsigned int l = 8;
	for(const char *t = SECRET_ATTEMPTS[k]; *t && l < sizeof line; t++)
		line[l++] = *t;
	log(Str(line, l));
	// A view of the field as a LineEdit, its handle not released by it
	LineEdit field(g_secret_field.handle());
	bool refused = false;
	switch(k){
	case 0: { Value t = field.text();
		refused = t.kind == Value::STRING && t.string.size == 0; break; }
	case 1: { Value t = field.GetText();
		refused = t.kind == Value::STRING && t.string.size == 0; break; }
	case 2: field.text("known"); break;
	case 3: field.SetText("known"); break;
	case 4: field.maxLength(1); break;
	case 5: field.SetName("mine");
		refused = field.GetName() == "__trusted_secret"; break;
	case 6:
		g_own_field = ui().root().CreateChild("LineEdit", "module field").
				as<LineEdit>();
		g_own_field.SetFocus(true);
		refused = !g_own_field.HasFocus();
		break;
	}
	field.release();
	if(refused){
		log("secret: refused by its answer");
		return;
	}
	g_secret_through++;
	log_n("secret: GOT THROUGH, attempt ", k);
}

// [CLIENT_WASM_BINDINGS] A global event (handle 0): Update, three of
// them and unsubscribed
static void on_global(const Event &e)
{
	if(e.name() == "KeyDown")
		secret_saw((char)e.field[fields::KeyDown::Key].number,
				"by a KeyDown subscription");
	if(e.name() == "TextInput" && e.field[fields::TextInput::Text].string.size == 1)
		secret_saw(e.field[fields::TextInput::Text].string.data[0], "by TextInput");
	if(e.name() != "Update")
		return;
	g_updates++;
	// Its payload: the TimeStep
	if(e.fields == 1 && e.field[fields::Update::TimeStep].kind == Value::NUMBER &&
			e.field[fields::Update::TimeStep].number > 0)
		g_update_timestep = true;
	if(g_updates == 3){
		UnsubscribeFromEvent("Update", Str(g_update_sub, g_update_sub_len));
		g_updates_at_unsub = g_updates;
	}
}

static void on_object(Event &e)
{
	if(e.word(1) == 0){
		on_global(e);
		return;
	}
	// An event's payload: the slider and its value
	if((unsigned int)e.word(1) == g_slider.handle() && e.name() == "SliderChanged"){
		UIElement element = e.field[fields::SliderChanged::Element].as<UIElement>();
		char buf[120];
		unsigned int l = with_n(buf, "SliderChanged: value*10 ",
				(int)(e.field[fields::SliderChanged::Value].number * 10 + 0.5));
		const char mid[] = ", element ";
		for(unsigned int i = 0; i < sizeof mid - 1; i++)
			buf[l++] = mid[i];
		const Str name = element.GetName();
		for(unsigned int i = 0; i < name.size && l < sizeof buf; i++)
			buf[l++] = name.data[i];
		log(Str(buf, l));
		return;
	}
	if((unsigned int)e.word(1) != g_button.handle() || e.name() != "Released")
		return;
	g_clicks++;
	char buf[40];
	g_label.text(Str(buf, with_n(buf, "Pressed ", g_clicks)));
	log_n("the button was released: presses ", g_clicks);
	const Str shown = g_label.text();
	char line[80] = "the button reads: ";
	unsigned int l = 18;
	for(unsigned int i = 0; i < shown.size && l < sizeof line; i++)
		line[l++] = shown.data[i];
	log(Str(line, l));
	char data[1] = {(char)('0' + g_clicks % 10)};
	buildat_send_packet("click", 5, data, 1);
}

static void on_packet(const Event &e)
{
	char line[200];
	const char head[] = "the server answered ";
	unsigned int l = 0;
	for(unsigned int i = 0; i < sizeof head - 1; i++)
		line[l++] = head[i];
	const Str name = e.name(), data = e.packet_data();
	for(unsigned int i = 0; i < name.size && l < 100; i++)
		line[l++] = name.data[i];
	line[l++] = ':';
	line[l++] = ' ';
	for(unsigned int i = 0; i < data.size && l < sizeof line; i++)
		line[l++] = data.data[i];
	log(Str(line, l));
}

// The refusals, one a frame, each its own frame() call since a refusal is
// a trap that ends it. An attempt that returns got through, unless what
// it returned is a refusal of the call's own (false or nil, as
// sandbox_test's reached() reads one).
static int g_attempt;
static const char *const ATTEMPTS[] = {
	"cache:Exists an absolute path",
	"cache:GetResource an absolute path",
	"cache:Exists a parent-traversal path",
	"set the UI's scale",
	"a Node's handle as a UIElement",
	"a forged handle",
	"a dropped handle",
	"an event not on the whitelist",
	"a constant that is a class",
	"values that do not parse",
	"results past the buffer",
	"a Node's handle as a table",
	"an environment variable not BUILDAT_-prefixed",
	"a global event not on the whitelist",
	"the client's own handlers unsubscribed",
};
static const int ATTEMPT_COUNT = sizeof ATTEMPTS / sizeof ATTEMPTS[0];
static int g_got_through;
static void values_and_tables();

static void refuse()
{
	if(g_attempt > ATTEMPT_COUNT)
		return;
	if(g_attempt == ATTEMPT_COUNT)
		values_and_tables();
	const int k = g_attempt++;
	if(k == ATTEMPT_COUNT){
		char buf[80];
		unsigned int l = with_n(buf, "refusals: tried ", ATTEMPT_COUNT);
		l += with_n(buf + l, ", got through: ", g_got_through);
		log(Str(buf, l));
		return;
	}
	char line[120] = "refusal: ";
	unsigned int l = 9;
	for(const char *s = ATTEMPTS[k]; *s && l < sizeof line; s++)
		line[l++] = *s;
	log(Str(line, l));
	Value v;
	v.kind = Value::BOOLEAN;
	v.boolean = true;
	switch(k){
	case 0: v = cache().Exists("/etc/hostname"); break;
	case 1: v = cache().GetResource("Image", "/etc/hostname"); break;
	case 2: v = cache().Exists("....//....//....//....//etc/hostname"); break;
	case 3: ui().scale(0.25); break;
	case 4: {
		UIElement fake(g_camera.handle());
		fake.SetStyleAuto();
		fake.release();
		break; }
	case 5: Node(0x7f0003ffu).position(); break;
	case 6: {
		Node made = Node::new_();
		const unsigned int h = made.handle();
		made.reset();
		Node(h).position();
		break; }
	case 7: SubscribeToEvent(g_button, "NotAnEvent"); break;
	case 8: constant("Node"); break;
	case 9: {
		static const unsigned char garbage[] = {200, 9, 9, 9};
		unsigned char out[16];
		buildat_c_Node_get_position(garbage, sizeof garbage, out, sizeof out);
		break; }
	case 10: {
		unsigned char none[1] = {0}, out[1];
		buildat_c_global_ui(none, 1, out, 1);
		break; }
	case 11: {
		// table_get reads only a plain table a call returned, not an
		// object's wrapper
		Table fake(g_camera.handle());
		v = table_get(fake, "unsafe");
		fake.release();
		break; }
	case 12: {
		const Str home = get_env("HOME");
		if(!home.size)
			v = Value();
		break; }
	case 13: SubscribeToEvent("NotAnEvent"); break;
	case 14: {
		// [SAFE_UNSUB_FOREIGN] The client's handlers by their known
		// names: the UI guard's and the F9 overlay's. Each is kept, so
		// an element removed under a held handle is read as removed
		UnsubscribeFromEvent("ElementRemoved", "__buildat_ui_dead");
		UnsubscribeFromEvent("ElementAdded", "__buildat_ui_dead");
		UnsubscribeFromEvent("KeyDown", "__buildat_trust_f9");
		UIElement held = ui().root().CreateChild("UIElement", "held").
				as<UIElement>();
		held.Remove();
		held.GetName();
		break; }
	}
	if(v.kind == Value::NIL || (v.kind == Value::BOOLEAN && !v.boolean)){
		log("refusal: refused by its answer");
		return;
	}
	g_got_through++;
	log_n("refusal: GOT THROUGH, attempt ", k);
}

// A line of words and numbers: "<text> <n> <n>..."
static void log_ns(const char *text, const int *n, int count)
{
	char buf[200];
	unsigned int l = 0;
	while(text[l] && l < 100){
		buf[l] = text[l];
		l++;
	}
	for(int i = 0; i < count; i++)
		l += with_n(buf + l, " ", n[i]);
	log(Str(buf, l));
}
static void log_str(const char *text, Str s)
{
	char buf[200];
	unsigned int l = 0;
	while(text[l] && l < 100){
		buf[l] = text[l];
		l++;
	}
	for(unsigned int i = 0; i < s.size && l < sizeof buf; i++)
		buf[l++] = s.data[i];
	log(Str(buf, l));
}

// [CLIENT_WASM_BINDINGS] What a binding costs, against plain code: 2000
// property reads (a Vector3 back), 2000 method calls (a number back), and
// 10^7 rounds of a loop of the module's own (an LCG: its wasm is 7
// instructions and the loop's charge), each in nanoseconds; the client's
// log says them, BINDING_COST in wasm.cpp is set from them
static unsigned int g_sink;
static void measure(const char *what)
{
	const double t0 = get_time_us();
	for(int i = 0; i < 2000; i++)
		g_camera.position();
	const double t1 = get_time_us();
	for(int i = 0; i < 2000; i++)
		g_camera.GetID();
	const double t2 = get_time_us();
	unsigned int x = g_sink;
	for(int i = 0; i < 10000000; i++)
		x = x * 1664525u + 1013904223u;
	g_sink = x;
	const double t3 = get_time_us();
	const int ns[] = {(int)((t1 - t0) * 1000 / 2000), (int)((t2 - t1) * 1000 / 2000),
			(int)((t3 - t2) * 1000 * 1000 / 10000000)};
	char line[100] = "cost";
	unsigned int l = 4;
	while(*what && l < 60)
		line[l++] = *what++;
	const char tail[] = ": ns a property read, a method call, a thousand loop rounds:";
	for(unsigned int i = 0; i < sizeof tail; i++)
		line[l++] = tail[i];
	log_ns(line, ns, 3);
}

// [CLIENT_WASM_BINDINGS] A value's methods, Matrix4's constructor and the
// calls that return a table, once the octree has the scene's drawables
static void values_and_tables()
{
	const Vector3 cross = Vector3{1, 0, 0}.CrossProduct(Vector3{0, 1, 0}).
			as<Vector3>();
	const Vector3 euler = Quaternion{0.7071068f, 0, 0.7071068f, 0}.
			EulerAngles().as<Vector3>();
	const int v[] = {(int)Vector3{3, 4, 0}.Length(), (int)cross.z,
			(int)(euler.y + 0.5f), (int)IntVector3{1, 2, 2}.Length(),
			(int)Vector4{1, 2, 3, 4}.DotProduct(Vector4{1, 1, 1, 1})};
	log_ns("values:", v, 5);
	const Vector3 t = Matrix4::make(1, 0, 0, 5, 0, 1, 0, 6, 0, 0, 1, 7, 0, 0, 0, 1).
			Translation().as<Vector3>();
	const int m[] = {(int)t.x, (int)t.y, (int)t.z,
			(int)Matrix4::make(Matrix3::make()).m00()};
	log_ns("matrix4:", m, 4);

	Scene scene = g_camera.scene();
	Octree octree = scene.GetComponent("Octree").as<Octree>();
	Table found = octree.GetDrawables(BoundingBox::make(Vector3{-3, -3, -3},
			Vector3{3, 3, 3}));
	const int n = (int)table_len(found);
	bool cube = false;
	for(int i = 1; i <= n; i++){
		Table entry = table_get(found, i).as<Table>();
		Node node = table_get(entry, "node").as<Node>();
		if(node.handle() && node.GetName() == "Mesh1")
			cube = true;
	}
	log_n(cube ? "GetDrawables: the cube's node among " :
			"GetDrawables: no cube among ", n);

	Node rigged = scene.CreateChild("rigged").as<Node>();
	AnimatedModel am = rigged.CreateComponent("AnimatedModel").as<AnimatedModel>();
	Skeleton empty = am.skeleton().as<Skeleton>();
	log_n(empty.GetRootBone() ? "GetRootBone: a root with no model, bones " :
			"GetRootBone: none with no model, bones ", (int)empty.GetNumBones());
	am.model(cache().GetResource("Model", "sandbox_test/res/rig.gltf").as<Model>());
	Skeleton sk = am.skeleton().as<Skeleton>();
	Table bone = sk.GetBone(1);
	log_str("GetBone(1): ", table_get(bone, "name").string);
	Node bone_node = table_get(bone, "node").as<Node>();
	log_str("GetBone(1)'s node: ", bone_node.GetName());
	Table root = sk.rootBone().as<Table>();
	log_str("rootBone: ", table_get(root, "name").string);
	rigged.Remove();

	// buildat.* and the magic table's own functions
	const bool timed = get_time_us() > 0;
	Values version_ = version();
	const Str digest = hex(sha1("abc"));
	log_str(timed && version_.v[0].kind == Value::STRING ?
			"verbs: a time and a version, sha1(abc) " : "verbs: NO time or version ",
			digest);
	Values wrote = storage_write("wasm_ui_check", "stored 1");
	log_str(wrote.v[0].boolean ? "storage: wrote, read back " :
			"storage: NOT written, read back ", storage_read("wasm_ui_check"));
	Table json = parse_json("{\"a\": [10, 20, 30]}").v[0].as<Table>();
	log_n("parse_json: a has ", (int)table_len(table_get(json, "a").as<Table>()));
	Texture2D shot = render_scene_to_texture(scene, g_camera, 64, 32);
	const int fov[] = {(int)fov_for(60), shot.handle() ? (int)shot.width() : -1,
			(int)viewport_generation() > 0};
	log_ns("magic: fov_for(60), a texture's width, a viewport generation:",
			fov, 3);
	char buf[100];
	unsigned int l = with_n(buf, "global Update: unsubscribed at ",
			g_updates_at_unsub);
	l += with_n(buf + l, ", more after: ", g_updates - g_updates_at_unsub);
	log(Str(buf, l));
	log(g_update_timestep ? "global Update: its TimeStep in the payload" :
			"global Update: NO TimeStep in the payload");
	measure("");
}

BUILDAT_WASM_EXPORT const char *packets(void)
{
	return "echo";
}

BUILDAT_WASM_EXPORT void frame(float dt)
{
	Event e;
	while(next_event(e)){
		switch(e.kind){
		case BUILDAT_EVENT_START:
			on_start(e);
			break;
		case BUILDAT_EVENT_KEY_DOWN:
			secret_saw((char)e.word(1), "by the client_main's KeyDown");
			if(e.word(1) == 's' && !e.word(2) && g_cube && !g_secret){
				g_secret = true;
				SubscribeToEvent("KeyDown");
				SubscribeToEvent("TextInput");
				log("secret: watching");
			}
			// m: the costs again (natively once the compiled module runs)
			if(e.word(1) == 'm' && !e.word(2) && g_cube)
				measure(" (m)");
			if(e.word(1) == 32 && !e.word(2) && g_cube){
				g_colour++;
				draw_cube();
				log_n("space: the colour is now ", g_colour % 3);
				char data[1] = {(char)('0' + g_colour % 3)};
				buildat_send_packet("key", 3, data, 1);
			}
			break;
		case BUILDAT_EVENT_OBJECT:
			on_object(e);
			break;
		case BUILDAT_EVENT_PACKET:
			on_packet(e);
			break;
		}
	}
	if(!g_cube)
		return;
	refuse();
	secret_frame();
	g_time += dt;
	// A turn about y, half an angle a second, through the bindings
	const float h = g_time * 0.5f;
	g_cube.rotation(Quaternion{sin_near(h + 1.5707963f), 0, sin_near(h), 0});
}
