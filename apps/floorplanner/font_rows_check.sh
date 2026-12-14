#!/bin/bash
# tier: full
# cost: ~1.5 min (2026-12-14)
# covers: src/lua_bindings/misc_urho3d.cpp extensions/ui_utils/init.lua apps/floorplanner/main/client_lua/panel.lua apps/floorplanner/main/client_lua/tool_structure.lua apps/floorplanner/main/client_lua/editor.lua
# [FP_FONT_ROWS_STRETCH] The editor's text size above 100 %: the panels'
# rows as tall and as wide as their text makes them, not stretched (a
# layout scaled after it had grown to its scaled children gave its
# flexible rows the excess: Structure's tabs ~100 px tall at 130 %). At
# floorplanner_font 80 (the default), 100 (none scaled) and 125 (the
# game settings' most), the touch targets (fp_touch_targets) of Floor's
# palette and a wall's properties, Structure's Wall types and Energy
# tabs (a wall's properties beside it) and Electrical's View panel: at
# 125 each button, check box and dropdown in the palette and the
# properties as tall as at 100 times 1.25 within 4 px, and as wide
# within 4 % and 2 px; at 80 Structure's "Colour" dropdown 70 px right of
# Energy (its label as wide as when made at 100 %, ui_utils' simplified
# label width), at 125 that label's room grown with its text (it
# overlapped the dropdown); the panels under the toolbar at each (they
# overlapped its second row). [FP_LABEL_ROW_STRETCH]: at each size every
# button in those panels as tall as a lone one (Floor's "Fit to
# samples...") within 1 px (ui_text_scale's rounding below 100 %), not
# the palette's entries' rows (a swatch's) or the check boxes: a
# dropdown's label (a font's line, 31 px at 100 %) or its arrow (25)
# taller than its row of 24 handed the column's flexible rows the excess
# (the View panel's tabs 33 px at 100 %, a wall's properties' buttons 23
# and Structure's second row of tabs 25 at 80).
#   apps/floorplanner/font_rows_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
check_tmp fp_font_rows; t=$CHECK_TMP
pick(){
	printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s: %s"\n' \
		"$1" "$1" "$1" "$2"
}
shot(){ printf 'frames 5\nevent fp_touch_targets %s\nscreenshot %s\n' "$1" "$t/$1_$2.png"; }
for font in 80 100 125; do
	{
		cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
wait_log 5000 Privileges:
frames 3
event fp_notices seconds 0.2
event fp_struct fixture
wait_log 5000 fp_struct: fixture
sync 5000
frames 3
event fp_struct view 2d
C
		shot floor $font
		# (the fixture's walls are 10 to 13 in a new plan)
		printf 'event fp_struct select 12\nframes 5\n'
		shot floorprops $font
		printf 'event fp_struct select\nframes 3\n'
		pick fp_design_mode Structure
		printf 'wait_log 5000 fp design mode: structure\nframes 3\n'
		shot walls $font
		printf 'event fp_energy tab\nevent fp_struct select 12\nframes 5\n'
		shot energy $font
		printf 'event fp_struct select\nframes 3\n'
		printf 'event fp_elec view 2000 1500 6000 select\nframes 10\n'
		shot elec $font
		echo quit
	} > "$t/cmds$font"
	BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=fr timeout 240 "$here/Build/bin/buildat" \
		-o launch_ui=launch_menu -w 1280x720 -u 1 -l 3 -o sound_mute=1 \
		-o floorplanner_font=$font -C "$t/c$font" -D "$t/u$font" \
		-a app/floorplanner/play -c @"$t/cmds$font" > "$t/f$font.log" 2>&1 ||
		fail "at $font %: the drive ($t/f$font.log: $(grep -a "Command sequence failed" "$t/f$font.log" | tail -1))"
done
python3 -I - "$t/f80.log" "$t/f100.log" "$t/f125.log" <<'PY' || fail "the sizes ($t/f*.log)"
import re, sys
def load(p):
    tg, wins = {}, {}
    for l in open(p, errors="replace"):
        m = re.search(r"touch targets \((\w+)\): (.*)", l)
        if m:
            tg[m.group(1)] = re.findall(r'(\w+) "([^"]*)" (-?\d+) (-?\d+) (\d+) (\d+)', m.group(2))
        m = re.search(r"the windows at (.*) \((\w+)\)$", l.strip())
        if m:
            wins[m.group(2)] = dict((k, tuple(map(int, v))) for k, *v in
                    re.findall(r"(\w+) (\d+) (\d+) (\d+) (\d+)", m.group(1)))
    return tg, wins
def panels(tg, wins, step):
    # (in the palette or the properties, not the toolbar: by its window,
    # its kind and its label, those with none in their order)
    return [(k,) + t for t in tg[step] if t[0] != "ScrollBar"
            for k, w in wins[step].items() if k in ("palette", "props") and
            w[0] <= int(t[2]) < w[0] + w[2] and w[1] <= int(t[3]) < w[1] + w[3]]
(a, wa), (c, wc), (b, wb) = load(sys.argv[1]), load(sys.argv[2]), load(sys.argv[3])
def get(tg, step, label):
    return next(tuple(map(int, t[2:])) for t in tg[step] if t[1] == label)
e, d = get(a, "walls", "Energy"), get(a, "walls", "fp_colour_by")
assert d[0] - (e[0] + e[2]) == 70, (e, d)
print("ok: at 80 %: the Colour label's room 70 px")
# No button stretched: as tall as a lone one
for size, tg, wins in ((80, a, wa), (100, c, wc), (125, b, wb)):
    lone, n = get(tg, "floor", "Fit to samples...")[3], 0
    for step in tg:
        entries = [t[3] for t in tg[step] if t[1].startswith("palette ")]
        for t in panels(tg, wins, step):
            if t[1] == "Button" and t[2] and t[4] not in entries:
                assert abs(int(t[6]) - lone) <= 1, (size, step, t, lone)
                n += 1
    assert n > 25, (size, n)
    print("ok: at %d %%: %d buttons in the panels as tall as a lone one (%d px)" % (size, n, lone))
n = 0
for step in c:
    pool = panels(c, wc, step)
    for t in panels(b, wb, step):
        m = next((x for x in pool if x[:3] == t[:3]), None)
        if m:
            pool.remove(m)
            n += 1
            want, wide = int(m[6]) * 1.25, int(m[5]) * 1.25
            assert abs(int(t[6]) - want) <= 4, (step, t, m, want)
            assert abs(int(t[5]) - wide) <= 0.04 * wide + 2, (step, t, m, wide)
    # The panels under the toolbar
    for wins in (wa, wc, wb):
        top = wins[step]["tools"]
        for k in ("palette", "props"):
            assert k not in wins[step] or wins[step][k][1] >= top[1] + top[3], (step, wins[step])
assert n > 100, n
e, d = get(b, "walls", "Energy"), get(b, "walls", "fp_colour_by")
room = d[0] - (e[0] + e[2])
assert room >= 70 * 1.2, (e, d, room)
print("ok: at 125 %%: %d buttons, check boxes and dropdowns in the panels as tall and as "
      "wide as at 100 %% times 1.25 (Wall types %d px, was ~106), the Colour label's room %d px; the "
      "panels under the toolbar" % (n, get(b, "energy", "Wall types")[3], room))
PY
echo "PASS: the panels' rows at the editor's text size 80, 100 and 125 %"
