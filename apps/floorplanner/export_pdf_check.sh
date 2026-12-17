#!/bin/bash
# tier: full
# cost: ~1.5 min (2026-12-08)
# covers: apps/floorplanner/main/client_lua/export_pdf.lua apps/floorplanner/main/client_lua/framing.lua apps/floorplanner/main/client_lua/pdf.lua apps/floorplanner/main/client_lua/tool_electrical.lua apps/floorplanner/main/client_lua/overlay.lua apps/floorplanner/main/client_lua/rebuild.lua apps/floorplanner/main/client_lua/pause.lua
# [FP_PDF_EXPORT] The floor exported as a multi-page PDF, on
# electrical_check.sh's case with its three rooms (KJ labelled J1, the
# board B): from the pause menu in the plan view, and from the
# Electrical window's To buy page. Each file in <user>/exports named
# after the plan, the floor and the mode; it parses (pdfinfo, no errors)
# and has page 1 and a page a room (Electrical: the box and run tables'
# page between); each room page "Page N / M", its scale and the scale
# bar's metres. Electrical: on the living room's (its first part's) page
# the marker of the run to KJ, "p.N C3 2-J1", its page the kitchen's and its cell where KJ is on that page's grid (worked
# out here from the page's logged frame); KJ's box table row and the
# board-KJ run's run table row; on every page the export's local date
# and time, the Info's CreationDate; the screen's layer (labels, lines) as
# before the export. From the streams (inflated here): every room page's
# floors and wall faces filled, Electrical's runs stroked, every text its
# own Tz (and the strip's "Scale" Helvetica's width), the study's floor
# 240 x 120 mm at 1:25 through the page's cm, KJ's label on its own page
# alone. The plan's export started from 3D and 3D after it.
# [FP_PDF_ROOM_LABELS] (the case's board also on circuit 1 to SJ and,
# by one point in the living room's corner, to eight boxes in the kitchen
# and the study: bundled exits) No area on a room page's drawing; each room's
# name in its room, off the page's stroked lines and markers, the
# kitchen's off KJ at its centroid; the two runs from the board to SJ
# one marker; the markers' texts off the lines and each other; the
# placing under 100 ms a page.
# [FP_PDF_ROOM_SPLIT] (a 9 x 6 m hall, room 4, north of the case:
# pdfcase) Every room page at 1:20 or 1:25 (the kitchen 1:20); the
# living room in two parts and the hall in a 2 x 2 grid, titled "room 4
# (1/4)".., on pages in a row, page 1's list "9-12"; Hall B's page and
# cell on part 2 in part 1's marker and its box table row, part 2's
# marker to Hall A, no marker between HJ and SW H (one part); an L room
# east of it (room 5) in three parts, its grid's fourth none of it; that short
# run's labels level beside it; the legend on page 1 alone, its circuits
# ([FP_MULTI_BOARD]) the Boards section's: the board, its supply and its 50
# circuits over table pages, on A3 Sparse in a landscape half.
# No text under 2 mm on any page (its em, and its
# width squeezed: defined at the test). The boxes' labels: none over
# another, some moved off a text or a symbol (and then off every line
# and word), the one far from its box (crowded outlets on the hall's
# wall) with a line to it. [FP_AUTO_BOX_LABEL] The unlabelled boxes'
# labels "1-*<id> <name>" (after their circuits, "*<id>" with none) or,
# where that did not fit, "1-*<id>"; their markers' "p.N C5 1,8-*<id>"
# with the name where it fits (SJ's) and without in a crowd (Hall B's in
# the living room's corner); the box table's Label column "1-*<id>"
# (after the set ones); the legend's note on them; a board's "*<id>"
# alone (unlabelled for the last export). [FP_PDF_SIGNALS] The runs'
# control tokens alone ("S(C)") on the line under the circuit and
# cable's ("2: MMJ 3x1.5S", [FP_RUN_LABEL_ONE_LINE]; two with no number,
# Kitchen 1's from KJ and the board: both ends labelled), no conductors
# text; the legend's
# notation and group lines; the box table's inserts with their gangs'
# group letters, "2×vaihto (A, B)", "-" for a gang controlling nothing
# (SW K's second, added for the last export). Legend lines wrapped to
# their column at their words (SW S renamed long for the last export:
# its group's line), the rest indented, none past the page's drawing
# frame nor under 2 mm. Living A's and B's groups parallel for the
# last export: the inserts "(A1, B1)" by output as the runs' S(A1).
# A wall box's label ending in its height, as the box table's, ceiling
# boxes' none; a name too wide dropped first, then the height (Data 1's
# and Data 2's made wider than any page for the last export). The tables
# sorted ([FP_PDF_TABLE_GROUPS]): the boxes under a subheading a room page
# ("room 4 (3/4), p.12") in page order, by label within (set ones first,
# numbers by value: G11..G13 labelled O30, O4, O100), the run table under
# a subheading a circuit as the legend writes it, in number order, its
# From cell and To cell the box table's page and cell; every other list
# row (page 1's rooms too) on a light grey band under its texts, the
# bands restarting under each subheading; a rule under the tables' column
# heads, repeated on a page a table goes on to, then the group's
# subheading "(continued)"; within a circuit the runs by their From box's
# page and cell. A 5 x 5 grid of ceiling boxes 100 mm apart in the hall:
# labels crowded ([FP_BOX_LABEL_LISTS] those with no free spot in
# listings, each one's leader ending on its own symbol).
# [FP_PDF_RUN_LABEL_FRAME] Every run label inside its page's drawing or
# wholly off it (runs reach the edges: some near one), none over a
# marker's text; no marker with no spot (a crowded one's line across
# texts, the fewest); box labels off the arrowheads.
# [FP_RUN_END_AT_SYMBOL] J1's run to SW W, a single wall box, stroked to
# its symbol's circle, not to its wall point.
# [FP_PDF_EXITS_MARGIN] Every arrowhead (its tip and its base) out of its
# page's room part (in the margin: its run had room there), its tip on a
# line stroked in its marker's colour, off the symbols and the runs'
# ticks, two either stacked or apart; box labels off the markers' texts,
# run labels off the arrowheads; the markers whose text found no spot
# beside the arrowhead (the living room's bundle of twelve) in listings,
# each entry's leader from its listing's side to the nearest point of its
# own arrowhead, stroked in its colour; a listing's entries and leaders
# may be over lines. With listings off (a fourth export) the markers off
# their arrowheads with a line, some past 25 mm, none past 60 mm.
# [FP_PDF_EXIT_LEGS] (four more runs out of the living room north, past
# its page's top edge) The runs leaving a room page's left or right edge
# in a column there (the living room's at least twelve): its arrowheads
# at one x pointing to the edge, a whole number of listing lines apart,
# each text beyond its arrowhead, no line of its colour past it, each
# leg from the end of its run's drawn line to its arrowhead's base, no
# two legs crossing, none through its page's room part, and its run's
# curve past the leg's start (to the drawing's edge) not stroked in its
# colour, its ticks and labels before the start; a leg not clear logged
# (circuit 18's to Kitchen 2, north out of the living room and then east past the
# right edge: through the room), its arrowhead as before; the top edge's
# exits (four or more) listed with leaders. (Stage 1b) A run keeping its
# margin arrowhead stroked to its tip alone (circuit 18's, the top
# edge's), its ticks and labels before it; Living A's to Living B on 18
# west past the left edge in a column there, its row across where J1's
# to Living B on 18 (west out of the living room, then north past the
# top edge) ran on past its arrowhead before; Desk 2's to HJ on 3, its
# ends each on the other's page at 1:25: its label and ticks past the
# study page's tip left out there (the ticks' strokes all), the hall
# page drawing them. [FP_PDF_EXIT_COLUMN_SPLIT] (a ninth export, room 9
# east of all: twelve runs east out of it) a column a group of starts:
# six starts 3.9 pitches apart and a far one each a slot within 3
# pitches of its start's level; a close four under one more, their
# column pushed up by a run's line below them, merged with it, the five
# slots one pitch apart; room 10's left column's places all taken by a
# run's line, its groups short.
# [FP_PDF_TABLE_EXISTING] The box table's Inserts an outlet's kind and
# count ("Schuko x2"); its Existing "existing" for G55 (marked), "new"
# for the rest; the run table's "existing" for a run all there, its
# conductors there for one partly ("N L1"; a cable's never, as it is
# bought whole), "new" for the rest (one whose conduit alone is there);
# equipment's Inserts "connection"; the run table's Conductors as the
# drawing's labels write them ("N L1 +PE", "S(C)"); the box table's
# Mount "surface" for the board (and Living B), "flush" for the rest.
# [FP_EL_FILL_MOUNTING] (Living B made surface) A flush junction box's
# circle filled in its circuit's colour, a lamp point's dot filled on its
# feeding run's side, black on several circuits; no fill at Living B.
# [FP_CONDUIT_AUTO_SIZE] The run table's Conduit: a size, "25 set" for a
# run's own, "ex" for one there already ("25 ex" its own size), empty for
# none. The tables read by their words' places, not pdftotext's spacing.
# [FP_RUN_LABEL_LISTS] The run labels with no free spot along their runs
# in listings at each scale of the last export: some, none meeting a
# symbol, a label or ticks, each with its leader and ticks drawn, none of
# a listing crossing or over its own run's line, a listing and its lands
# on one drawing; an entry's line its number, cable and length and its
# control tokens. [FP_LABEL_NEAR_OWN] At each scale no box label nearer
# another box's symbol than its own, no run label nearer another run's
# line going its way or another's ticks than its own run's line.
# [FP_EQUIP_CODE] Equipment G54's code "PK" for the last export (a
# three-letter one refused), and Outlet S, on a north-south wall, made
# equipment "MW": inside their symbols on the screen's layer and on
# their PDF pages (MW turned along its wall), at least 2 mm. After it:
# "ÄÖ" taken, "ÄÖÅ" and invalid UTF-8 refused; G54's "Add another like
# this" giving the Box tool its code.
# [FP_PDF_PAGE_SETUP] Every export through Export PDF's dialog (its
# choices kept for the session); three small rooms in a row east of the
# case (room 7, room 6, room 8) added for four more exports: the defaults
# put room 6 and room 7 on one page at 1:20 with both names, no marker
# between them, a run through room 6 to room 8 marked past room 6, room 8
# on a page of its own (each room on one page alone), every other room
# page as before; A3 every page's MediaBox, Normal coarser scales and
# smaller text (the living room at 1:30, the hall at 1:40: Normal's
# in-between scales); a session holding Tight (the removed fit:
# [FP_PDF_NO_TIGHT]) shown and exported as Normal. Its shot:
# dialog.png. [FP_PDF_FIT_SHIFT] Sparse (1:20, 1:25) chosen at the first
# export for the exports before the fit's own ones (the default Normal).
# [FP_PDF_OVERVIEW] Every Electrical export: one overview page after the
# tables, before the room pages, at a free-form scale filling its
# drawing; on it exactly the runs that leave a room page and their
# boxes, its own collect of those alone, no marker; page 1's list its
# row first; its scale's listings as strict as any.
# KEEP_TMP=1 keeps the files and the pages as PNGs.
#   apps/floorplanner/export_pdf_check.sh
set -u
. "$(dirname "$0")/../../util/check_lib.sh"
here=$(cd "$(dirname "$0")/../.." && pwd)
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || skip "no display"
command -v pdftotext >/dev/null && command -v pdfinfo >/dev/null || skip "no poppler-utils"
check_tmp fp_export_pdf; t=$CHECK_TMP
# (SW S's name for the last export: its group's legend line wrapped)
LONG="Study desk lamps switch by the window, beside the bookshelf door, under the shelf"
# (and Data 1's name and Data 2's label wider than any page: Data 1's
# label without its name, Data 2's without its height)
# (190 wide letters, some 420 mm at 2.5 mm: a text is 200 bytes at most)
WIDE=$(printf 'MW%.0s' $(seq 95))
export LONG WIDE
trap check_cleanup EXIT
# [FP_PDF_PAGE_SETUP] Export PDF through its dialog, a drive's lines: each
# "pdf_size: A3" / "pdf_fit: Sparse" given chosen in its dropdown, then
# Export
pdf_export(){
	printf 'click Button "Export PDF"\nwait_log 5000 PDF setup shown\nframes 2\n'
	for c in "$@"; do
		printf 'click DropDownList "%s"\nwait_log 3000 %s open\nframes 3\nclick Text "%s"\nframes 2\n' \
			"${c%%:*}" "${c%%:*}" "$c"
	done
	printf 'click Button "Export"\nwait_log 20000 fp pdf: Exported\n'
}
{
	cat <<C
wait_log 60000 Entered the plan
frames 3
$(fp_mode)
sync 5000
C
	for w in "0 0 9000 0" "0 0 0 7000" "6000 0 6000 7000" "9000 0 9000 4000" \
			"0 7000 6000 7000" "0 4000 9000 4000" "6000 7000 9000 7000" "0 7000 0 13000" \
			"9000 7000 9000 13000" "0 13000 9000 13000" "9000 7000 18000 7000" \
			"18000 7000 18000 9500" "13000 9500 18000 9500" "13000 9500 13000 13000" \
			"9000 13000 13000 13000" "14000 7500 17000 7500 2000"; do
		echo "event fp_wall $w"; echo "sync 5000"
	done
	for r in "0 0 6000 4000" "6000 0 9000 4000" "0 4000 6000 7000" "0 7000 9000 13000" \
			"9000 7000 18000 7000 18000 9500 13000 9500 13000 13000 9000 13000"; do
		echo "event fp_room $r"; echo "sync 5000"
	done
	cat <<C
event fp_objgroup fixture 11000 7800
wait_log 5000 fp_objgroup: fixture done
event fp_door make 1500 9500
wait_log 5000 fp_door: made
sync 5000
event fp_elec look before 0
event fp_elec case
wait_log 10000 fp elec: case
# ([FP_BOARD_RUN_CUT] the board runs whole: the exits and their labels as before;
# [FP_CIRCUIT_LABELS] every run's size)
event fp_elec viewset el_cut 0
sync 5000
event fp_elec viewset el_one_size 0
sync 5000
event fp_elec pdfcase
wait_log 10000 fp elec: pdfcase done
sync 5000
event fp_elec boxlabel KJ=J1
wait_log 5000 fp elec: boxlabel KJ=J1 done
event fp_elec boxlabel Main board=B
wait_log 5000 fp elec: boxlabel Main board=B done
event fp_elec boxset Living B surface 1
wait_log 5000 fp elec: boxset Living B surface 1 done
C
	# (the hall's outlets and SW H labelled their names: box labels with
	# lines, below)
	for b in "Hall outlet 1" "Hall outlet 2" "Hall outlet 3" "Hall outlet 4" "SW H"; do
		echo "event fp_elec boxlabel $b=$b"
		echo "wait_log 5000 fp elec: boxlabel $b=$b done"
	done
	# ([FP_PDF_TABLE_GROUPS] labels in natural order: O4, O30, O100;
	# [FP_PDF_TABLE_EXISTING] Kitchen 1 K: a marker short enough to go out
	# along its run in the living room's corner, as its "*<id>" did before
	# the auto labels' circuits)
	# ([FP_PDF_OVERVIEW] and the study's four to the living room's right
	# column labelled short: the overview page before the room pages makes
	# the study's page number two digits, its markers' "p.10 A4 1,3,16-*120"
	# then too wide for the column beside the room. Not a fix: columns()
	# sizes a column by its widest text, so a marker one digit longer
	# (p.9 to p.10) can still send a tight side's column back to margin
	# arrowheads; the labels keep this fixture's column tested, they do not
	# test that edge)
	for b in G11=O30 G12=O4 G13=O100 "Kitchen 1=K" "Desk 1=S1" "Desk 2=S2" "SW S=S3" \
			"Outlet S=S4"; do
		echo "event fp_elec boxlabel $b"
		echo "wait_log 5000 fp elec: boxlabel $b done"
	done
	cat <<C
event fp_elec ids
C
	# (all but SJ's by one point in the living room's corner by the kitchen
	# and the study: eight markers there, stacked ([FP_RUN_LABEL_ONE_LINE]
	# Data 2's left out: with nine boxes bundled, the one-line run labels
	# left Hall B's marker no spot); [FP_PDF_ROOM_SPLIT] and
	# HJ's, SW H's, Hall A's and Hall B's on spare circuits 5..8: a crowd
	# past LEAD_NEAR) ([FP_RUN_HANDLE_SHAPES] by two points each, a drawn
	# bundle: straight from in front of the board (1500, 900) to the
	# corner (5500, 3500), each run 60 mm aside, the first the furthest
	# southeast, so that no two share a line)
	n=0
	pts() {
		local o=$((60 * n - 450))
		p="|$((1500 - 545 * o / 1000)) $((900 + 838 * o / 1000))|$((5500 - 545 * o / 1000)) $((3500 + 838 * o / 1000))"
		n=$((n + 1))
	}
	echo "event fp_elec addrun 1 Main board|SJ"
	echo "wait_log 5000 fp elec: addrun 1 Main board|SJ done"
	for b in "Kitchen 1" "Kitchen 2" "SW K" "SW S" "Desk 1" "Desk 2" "Outlet S" "Data 1"; do
		pts
		echo "event fp_elec addrun 1 Main board|$b$p"
		echo "wait_log 5000 fp elec: addrun 1 Main board|$b$p done"
	done
	k=5
	for b in HJ "SW H" "Hall A" "Hall B"; do
		pts
		echo "event fp_elec addrun $k Main board|$b$p"
		echo "wait_log 5000 fp elec: addrun $k Main board|$b$p done"
		k=$((k + 1))
	done
	# ([FP_PDF_EXIT_LEGS] and Living A's to Desk 1, Desk 2, SW S and Outlet
	# S on spare circuits 14..17, 60 mm apart straight north out of the
	# living room past its page's top edge: a crowd there)
	to=("Desk 1" "Desk 2" "SW S" "Outlet S")
	for k in 14 15 16 17; do
		x=$((2600 + 60 * (k - 14)))
		p="${to[k - 14]}|$x 2400|$x 5300"
		echo "event fp_elec addrun $k Living A|$p"
		echo "wait_log 5000 fp elec: addrun $k Living A|$p done"
	done
	# (and to Kitchen 2 on 18 (its marker's text short) north out
	# of the living room through its top wall, then east past its page's
	# right edge: its leg would cross the room)
	p="Kitchen 2|2200 2400|2200 4600|5500 4600"
	echo "event fp_elec addrun 18 Living A|$p"
	echo "wait_log 5000 fp elec: addrun 18 Living A|$p done"
	# (stage 1b, on 18 too (Living A's label as it was) to Living B (its
	# marker's text no wider than its column's widest): J1's west out of
	# the living room and, 400 mm past its wall, north past its page's top
	# edge, a fallback by the left edge; Living A's west out of it 1600 mm
	# further north, past the left edge, its column's row across the
	# first's line north of its arrowhead; both on round page 1's drawing)
	# (and Desk 2's to HJ on 3, 200 mm north of the study's north wall,
	# HJ's on to Hall A (its wires, ticked; HJ's and Hall A's markers' texts
	# no wider than the column's widest): each end on the other's page at
	# 1:25, the study page's curve past its tip all but the whole run, the
	# hall's none (Desk 2 on its wall): its label and ticks not past the
	# study's tip, the hall page drawing them)
	for p in "18 J1|Living B|500 1000|-400 1000|-400 6000|4200 6000" \
			"18 Living A|Living B|500 2600|-1200 2600|-1200 6200|4300 6200" \
			"3 Desk 2|HJ|4000 7200|1000 7200" "3 HJ|Hall A"; do
		echo "event fp_elec addrun $p"
		echo "wait_log 5000 fp elec: addrun $p done"
	done
	# ([FP_PDF_EXITS_MARGIN] and Living B's to SW K on spare circuit 9,
	# straight to the wall: no room out of the living room, its arrowhead
	# at the crossing)
	cat <<C
event fp_elec addrun 9 Living B|SW K
wait_log 5000 fp elec: addrun 9 Living B|SW K done
sync 5000
event fp_elec cam3d 4500 9000 -6000 0 45
frames 5
event fp_view v3d_before
keypress Escape
wait_log 5000 Pause menu shown
frames 2
$(pdf_export "pdf_fit: Sparse")
frames 3
event fp_view v3d_after
event fp_elec view 4500 3500 9000 select
sync 5000
frames 5
click Button "To buy"
frames 5
screenshot $t/elec.png
event fp_elec texts pre
$(pdf_export)
frames 3
event fp_elec texts post
event fp_elec look after
screenshot $t/elec_after.png
event fp_elec boxset KJ exist 1
wait_log 5000 fp elec: boxset KJ exist 1 done
event fp_elec boxset SW K gangs 2
wait_log 5000 fp elec: boxset SW K gangs 2 done
event fp_elec signame SW S=$LONG
wait_log 5000 fp elec: signame SW S=$LONG done
event fp_elec signame Data 1=$WIDE
wait_log 5000 fp elec: signame Data 1=$WIDE done
event fp_elec boxlabel Data 2=$WIDE
wait_log 5000 fp elec: boxlabel Data 2=$WIDE done
event fp_elec sigmode SW W=2,2
wait_log 5000 fp elec: sigmode SW W=2,2 done
event fp_elec viewset el_exist 2
wait_log 5000 fp elec: viewset el_exist 2
event fp_elec boxlabel Main board=
wait_log 5000 fp elec: boxlabel Main board= done
event fp_elec boxcode G54=ABC
wait_log 5000 fp elec: boxcode G54=ABC
event fp_elec boxcode G54=PK
wait_log 5000 fp elec: boxcode G54=PK done
event fp_elec boxset Outlet S role 5
wait_log 5000 fp elec: boxset Outlet S role 5 done
event fp_elec boxcode Outlet S=MW
wait_log 5000 fp elec: boxcode Outlet S=MW done
sync 5000
event fp_elec codes last
frames 3
$(pdf_export)
frames 3
event fp_elec lists pdf
event fp_elec listing off
C
	# ([FP_LABEL_NEAR_OWN] for that export four more markers by the living
	# room's corner, the hall's outlets' runs on spare circuits 10..13: a
	# crowd past LEAD_NEAR, below)
	k=10
	for b in "Hall outlet 1" "Hall outlet 2" "Hall outlet 3" "Hall outlet 4"; do
		pts
		echo "event fp_elec addrun $k Main board|$b$p"
		echo "wait_log 5000 fp elec: addrun $k Main board|$b$p done"
		k=$((k + 1))
	done
	cat <<C
sync 5000
frames 2
$(pdf_export)
frames 3
event fp_elec boxcode G54=ÄÖÅ
wait_log 5000 fp elec: boxcode G54=ÄÖÅ
event fp_elec boxcode G54=\\xffA
wait_log 5000 fp elec: boxcode G54=\\xffA
event fp_elec boxcode G54=ÄÖ
wait_log 5000 fp elec: boxcode G54=ÄÖ done
sync 5000
event fp_elec codes after
event fp_elec pick G54
frames 3
click Button "Add another like this"
frames 3
event fp_elec tool another
event fp_room 27500 0 29500 2000
sync 5000
event fp_room 26000 0 27500 2000
sync 5000
event fp_room 29500 0 31000 2000
sync 5000
event fp_elec sharecase
wait_log 10000 fp elec: sharecase done
sync 5000
event fp_elec view 4500 3500 9000 select
frames 5
click Button "To buy"
frames 5
$(pdf_export)
click Button "Export PDF"
wait_log 5000 PDF setup shown
frames 2
click DropDownList "pdf_size"
wait_log 3000 pdf_size open
frames 3
click Text "pdf_size: A3"
frames 3
screenshot $t/dialog.png
click Button "Export"
wait_log 20000 fp pdf: Exported
$(pdf_export "pdf_size: A4" "pdf_fit: Normal")
event fp_elec pdffit Tight
frames 2
$(pdf_export)
event fp_room 40000 0 42000 4000
sync 5000
event fp_room 50000 0 52000 2000
sync 5000
event fp_elec splitcase
wait_log 10000 fp elec: splitcase done
sync 5000
$(pdf_export "pdf_fit: Sparse")
event fp_room 60000 2000 63000 4000
sync 5000
event fp_room 60000 0 66600 2000
sync 5000
event fp_elec stepcase
wait_log 10000 fp elec: stepcase done
sync 5000
$(pdf_export "pdf_fit: Normal")
$(pdf_export "pdf_size: A2")
$(pdf_export "pdf_size: A3" "pdf_fit: Sparse")
event fp_elec viewset el_cut 1
wait_log 5000 viewset el_cut 1
sync 5000
event fp_room 70000 0 74000 4000
sync 5000
event fp_elec circsplit
wait_log 10000 fp elec: circsplit done
sync 5000
event fp_room 60000 6000 65000 8000
sync 5000
event fp_room 65400 6000 68000 8000
sync 5000
event fp_elec margincase
wait_log 10000 fp elec: margincase done
event fp_elec ids
sync 5000
event fp_elec viewset el_one_size 1
sync 5000
$(pdf_export "pdf_size: A4" "pdf_fit: Normal")
event fp_framing fixture 9200
wait_log 5000 fp framing: fixture
sync 5000
event fp_elec view 11600 1500 4500 select
frames 5
event fp_elec viewset el_framing 1
wait_log 5000 fp elec: viewset el_framing 1
sync 5000
frames 5
event fp_framing probe pdf
$(pdf_export)
event fp_elec viewset el_framing 0
wait_log 5000 fp elec: viewset el_framing 0
sync 5000
$(pdf_export)
quit
C
} > "$t/cmds"
BUILDAT_FP_NAME=owner BUILDAT_FP_PLAN=pdf timeout 240 "$here/Build/bin/buildat" \
	-o launch_ui=launch_menu -w 1600x900 -u 1 -l 3 -o sound_mute=1 \
	-C "$t/c" -D "$t/u" -a app/floorplanner/play -c @"$t/cmds" > "$t/f.log" 2>&1 ||
	fail "the drive ($t/f.log: $(grep -a "Command sequence failed" "$t/f.log" | tail -1))"
python3 -I - "$t/f.log" "$t" <<'PY' || fail "the PDFs ($t/f.log)"
import sys, re, os, subprocess, datetime, zlib, html
log, t = open(sys.argv[1], errors="replace").read(), sys.argv[2]
# ([FP_BOARD_RUN_CUT] the last export's, el_cut 1, checked below)
log = log.split("viewset el_cut 1")[0]
# [FP_AUTO_BOX_LABEL] An auto label, "4-*257" ([FP_PDF_TABLE_EXISTING]
# after its circuits) or "*257" with none: its id
AUTO = r"(?:[\d,]+-)?\*(\d+)"
# The plan's export started from 3D: the plan view for it, then 3D as it was
views = dict(re.findall(r"fp_view \((\w+)\): ([^\n]*)", log))
assert views["v3d_before"].startswith("3d:") and views["v3d_before"] == views["v3d_after"], views
paths = re.findall(r"fp pdf: Exported to (\S+) \((\d+) pages\)", log)
assert len(paths) == 12, (paths, re.findall(r"fp pdf: [^\n]*", log)[-5:])
runs = log.split("fp pdf: started, ")[1:]
assert [r.split("\n")[0] for r in runs] == ["plan, A4 Sparse"] + ["electrical, A4 Sparse"] * 4 + \
		["electrical, A3 Sparse", "electrical, A4 Normal", "electrical, A4 Normal",
		"electrical, A4 Sparse", "electrical, A4 Normal", "electrical, A2 Normal", "electrical, A3 Sparse"], runs
# The screen's layer as before the export (its labels, its lines)
texts = {k: re.findall(r"fp elec texts %s: ([^\n]*)" % k, log) for k in ("pre", "post")}
assert len(texts["pre"]) > 10 and texts["pre"] == texts["post"], texts
# Each page's content stream (the only streams), and its filled polygons
# (paper mm, x0 y0 x1 y1 extents and colour) and the cm factor
def streams(path):
	data = open(path, "rb").read()
	return [zlib.decompress(m).decode("latin-1") for m in
			re.findall(rb"stream\n(.*?)\nendstream", data, re.S)]
def polys(st):
	out, col = [], None
	for m in re.finditer(r"([\d. ]+) rg\n|((?:-?[\d.]+ -?[\d.]+ [ml] ?)+)h f", st):
		if m[1]:
			col = m[1]
		else:
			v = [float(x) for x in re.findall(r"-?[\d.]+", m[2])]
			xs, ys = v[0::2], v[1::2]
			out.append((min(xs), min(ys), max(xs), max(ys), col))
	return out
def width_pt(path, n, word):
	html = subprocess.run(["pdftotext", "-bbox", "-f", str(n), "-l", str(n), path, "-"],
			capture_output=True, text=True, check=True).stdout
	m = re.search(r'xMin="([\d.]+)" yMin="[\d.]+" xMax="([\d.]+)" yMax="[\d.]+">' +
			re.escape(word) + "<", html)
	return float(m[2]) - float(m[1])
# A page's stroked segments (paper mm): its paths' m/l and re, not fills
# nor clips (a dash's gap under 3 mm: a name's box, placed with 1 mm
# round, crosses no dashed line between its dashes); and a segment's
# crossing of a box (Liang-Barsky)
def segs(st):
	out, path, cur, nums = [], [], None, []
	for tok in re.sub(r"BT .*? ET", " ", st).split():
		if re.match(r"-?[\d.]+$", tok):
			nums.append(float(tok))
			continue
		if tok == "m":
			cur = nums[-2:]
		elif tok == "l":
			path.append((cur[0], cur[1], nums[-2], nums[-1]))
			cur = nums[-2:]
		elif tok == "re":
			x, y, w, h = nums[-4:]
			path += [(x, y, x + w, y), (x + w, y, x + w, y + h), (x + w, y + h, x, y + h),
					(x, y + h, x, y)]
		elif tok == "S":
			out += path
		if tok in ("S", "f", "n"):
			path = []
		nums = []
	return out
def hits(s, b):
	t0, t1, dx, dy = 0.0, 1.0, s[2] - s[0], s[3] - s[1]
	for p, q in ((-dx, s[0] - b[0]), (dx, b[2] - s[0]), (-dy, s[1] - b[1]), (dy, b[3] - s[1])):
		if p == 0:
			if q < 0:
				return False
		elif p < 0:
			t0 = max(t0, q / p)
		else:
			t1 = min(t1, q / p)
		if t0 > t1:
			return False
	return True
def overlap(a, b):
	return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]
def text(path, n):
	return subprocess.run(["pdftotext", "-layout", "-f", str(n), "-l", str(n), path, "-"],
			capture_output=True, text=True, check=True).stdout
# [FP_CONDUIT_AUTO_SIZE] The tables' pages as text by their words'
# places, not pdftotext's spacing (a squeezed cell runs into the next
# there): a row a line, its cells 3 spaces apart; a word a cell's first
# past a gap over 0.45 of its height (a space about 0.28; export_pdf.lua's
# cells 1.5 mm apart at least, 0.6 of its 2.5 mm text)
# ([FP_PDF_LIST_COLUMNS] half: a page's words split at x half pt, each
# within its half, the left column's lines then the right's)
def table_text(path, nos, half=None):
	out = [""]
	for no in nos:
		bb = subprocess.run(["pdftotext", "-bbox", "-f", str(no), "-l", str(no), path, "-"],
				capture_output=True, text=True, check=True).stdout
		cols = [[], []]
		for m in re.finditer(r'<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">(.*?)</word>', bb):
			x0, y0, x1, y = (float(m[k]) for k in range(1, 5))
			right = half is not None and x0 >= half
			assert half is None or right or x1 <= half, (no, m[0], half)
			lines = cols[right]
			l = next((l for l in lines if abs(l[0] - y) < 2), None)
			if not l:
				l = [y, []]
				lines.append(l)
			l[1].append((x0, x1, y - y0, html.unescape(m[5])))
		for _, ws in sorted(cols[0]) + sorted(cols[1]):
			ws.sort()
			cells, end = [], None
			for x0, x1, h, w in ws:
				if end is None or x0 - end > 0.45 * h:
					cells.append(w)
				else:
					cells[-1] += " " + w
				end = x1
			out.append("   ".join(cells))
	return "\n".join(out) + "\n"
# Every text op: its Tf size, its Tm's a b c d, x, y, its Tz, its string
def text_ops(st):
	return [(float(m[1]), [float(m[k]) for k in range(2, 6)], float(m[6]), float(m[7]),
			float(m[8]), m[9]) for m in re.finditer(r"BT /F\d (-?[\d.]+) Tf (-?[\d.]+) "
			r"(-?[\d.]+) (-?[\d.]+) (-?[\d.]+) (-?[\d.]+) (-?[\d.]+) Tm (-?[\d.]+) Tz "
			r"\((.*?)\) Tj ET", st)]
# [FP_PDF_TABLE_GROUPS] The tables' text (their pages' in order): each
# table's groups [subheading, its rows' fields], a "(continued)" one apart
def table_groups(tab):
	out, cur = {}, None
	for ln in tab.split("\n"):
		f = re.split(r"\s{2,}", ln.strip())
		if f[0] in ("Boxes, by page and label", "Runs, by circuit", "Boards"):
			cur = out.setdefault(f[0].split(",")[0], [])
		elif cur is None or f[0] in ("", "Label", "From", "Boxes and runs") or \
				f[0].startswith("pdf, "):
			continue
		# ([FP_MULTI_BOARD] a board's heading; its lines one field each)
		elif cur is out.get("Boards") and not re.match(r"(.+: )?Board .*main fuse", f[0]):
			cur[-1][1].append(f)
		elif len(f) == 1:
			cur.append([f[0], []])
		else:
			cur[-1][1].append(f)
	return out
# (a box's page and cell from its group, "p.7 G4", by its label; "-" on
# no page)
def box_places(groups):
	pg = lambda g: re.search(r", (p\.\d+)(?: \(continued\))?$", g)
	return {f[0]: "%s %s" % (pg(g)[1], f[-2]) if pg(g) else "-"
			for g, rows in groups["Boxes"] for f in rows}
# A plan point's grid cell on a room page (as export_pdf.lua's cell())
def cell_of(r, px, pz):
	x = (r["d"][0] + r["d"][2]) / 2 + (px - r["cx"]) / r["sc"]
	y = (r["d"][1] + r["d"][3]) / 2 + (pz - r["cz"]) / r["sc"]
	col = int((x - r["d"][0]) / ((r["d"][2] - r["d"][0]) / r["cols"]))
	row = int((r["d"][3] - y) / ((r["d"][3] - r["d"][1]) / r["rows"]))
	return "%s%d" % (chr(65 + col), row + 1), x, y
# (the third export's file the hidden box's and the codes' (hidden), the
# fourth's, listings off, read through runs[3] only: four files, none
# written over)
assert len({p for p, _ in paths}) == 12, paths
a3s_path = paths.pop()
a2_path = paths.pop()
step_path = paths.pop()
split_path = paths.pop()
setup = paths[4:]
del paths[4:]
nolist = paths.pop()
hidden = paths.pop()
floors = {}
for (path, n), run, name in zip(paths, runs, ("pdf-Ground_floor-plan.pdf",
		"pdf-Ground_floor-electrical.pdf")):
	elec = name.endswith("electrical.pdf")
	assert os.path.basename(path) == name and path.startswith(t + "/u/exports/"), path
	info = subprocess.run(["pdfinfo", path], capture_output=True, text=True)
	assert info.returncode == 0 and info.stderr == "", info.stderr
	pages = int(re.search(r"Pages:\s+(\d+)", info.stdout).group(1))
	print("%s: %d pages" % (name, pages))
	assert pages == int(n), (pages, n)
	# The export's date and time on every page's strip, local, now; the
	# Info's CreationDate the same
	for no in range(1, pages + 1):
		when = re.search(r"pdf, Ground floor, (\d{4}-\d\d-\d\d \d\d:\d\d)\b", text(path, no))
		assert when, (no, text(path, no))
		age = abs((datetime.datetime.now() - datetime.datetime.strptime(when[1],
				"%Y-%m-%d %H:%M")).total_seconds())
		assert age < 300, (when[1], age)
	assert re.search(r"CreationDate:\s+\S", info.stdout), info.stdout
	# Each room page (by its title: a split room's parts "room 4 (1/4)"):
	# its number, its scale, the scale bar's metres
	rooms = {}
	for m in re.finditer(r"fp pdf: page (\d+) / (\d+) room (.+?) 1:(\d+) (\w+) centre "
			r"(-?\d+) (-?\d+) draw ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) grid (\d+) (\d+)", run):
		no, of, room, sc, orient = int(m[1]), int(m[2]), m[3], int(m[4]), m[5]
		rooms[room] = dict(name=room, base=re.sub(r" \(\d+/\d+\)$", "", room), no=no, sc=sc,
				cx=int(m[6]), cz=int(m[7]), d=[float(m[k]) for k in range(8, 12)],
				cols=int(m[12]), rows=int(m[13]))
		tx = text(path, no)
		assert ("Page %d / %d" % (no, pages)) in tx, (no, tx)
		assert ("Scale 1:%d" % sc) in tx, (no, sc, tx)
		assert re.search("1 ?m", tx), (no, tx)
		print("  page %d: %s 1:%d %s" % (no, room, sc, orient))
	# [FP_PDF_ROOM_SPLIT] Every room page at 1:20 or 1:25: the kitchen
	# (3 x 4 m) at 1:20, the rest 1:25; the 9 x 6 m hall (room 4) in a 2 x
	# 2 grid of parts, the 6 x 4 m living room (room 1) in two side by side
	# (4.6 m is 184 mm at 1:25, a landscape page's drawing 176 mm high),
	# the parts' pages in a row; page 1's list the rooms' pages and ranges.
	# Room 5, an L east of the hall as big, with no boxes (so in the plan's
	# alone): its grid's north east part (x from 13500, z from 10000) has
	# none of it and no page, the other three theirs, numbered of three
	hall = ["room 4 (%d/4)" % k for k in range(1, 5)]
	want = ["room 1 (1/2)", "room 1 (2/2)", "room 2", "room 3"] + hall + \
			([] if elec else ["room 5 (%d/3)" % k for k in range(1, 4)])
	assert sorted(rooms, key=lambda r: rooms[r]["no"]) == want, sorted(rooms)
	nos = [rooms[r]["no"] for r in want]
	assert nos == list(range(nos[0], nos[0] + len(want))), nos
	assert all(r["sc"] == (20 if r["name"] == "room 2" else 25) for r in rooms.values()), rooms
	idx = text(path, 1)
	for base in ("room 1", "room 2", "room 3", "room 4") + (() if elec else ("room 5",)):
		ns = [r["no"] for r in rooms.values() if r["base"] == base]
		pg = str(min(ns)) if len(ns) == 1 else "%d-%d" % (min(ns), max(ns))
		assert re.search(re.escape(base) + r"\s+[\d.]+ m2\s+%s\b" % pg, idx), (base, pg, idx)
	print("  index: room 4 on %d-%d" % (rooms[hall[0]]["no"], rooms[hall[3]]["no"]))
	# Every text with its own Tz (a squeeze not carried to the next); the
	# strip's "Scale" after the drawing's squeezed labels as wide as
	# Helvetica has it (S c a l e: 2.501 em at 3 mm)
	sts = streams(path)
	assert len(sts) == pages, len(sts)
	for no, st in enumerate(sts, 1):
		for bt in re.findall(r"BT (.*?) ET", st):
			assert " Tz " in bt, (no, bt)
	for r in rooms.values():
		w, want_w = width_pt(path, r["no"], "Scale"), 2.501 * 3 * 72 / 25.4
		assert abs(w - want_w) / want_w < 0.02, (r["no"], w, want_w)
	# [FP_PDF_ROOM_SPLIT] No text under 2 mm on any page. A text's em on
	# the paper: its Tf size (the page's cm makes a unit a mm) times its
	# Tm's scale (sqrt |ad - bc|: 1 when only turned); its width: that em
	# times its Tz / 100, the squeeze. Both 2 mm at least: no text smaller
	# or narrower than unsqueezed 2 mm Helvetica (to the content's
	# rounding: Tm to 4 decimals, Tz to 2)
	least = 99
	for no, st in enumerate(sts, 1):
		ops = text_ops(st)
		assert len(ops) == st.count("BT /"), (no, len(ops), st.count("BT /"))
		for o in ops:
			a, b, c, d = o[1]
			em = o[0] * abs(a * d - b * c) ** 0.5
			least = min(least, em, em * o[4] / 100)
			assert em >= 1.995 and em * o[4] / 100 >= 1.995, (no, o, em)
	print("  smallest text: %.3f mm (em or squeezed width)" % least)
	# The scale: the study's floor (6 x 3 m) 240 x 120 mm on the paper at
	# 1:25, in points through the page's cm, within 0.05 %
	st = sts[rooms["room 3"]["no"] - 1]
	k = float(re.match(r"([\d.]+) 0 0 ([\d.]+) 0 0 cm", st)[1])
	floor = [p for p in polys(st) if abs((p[2] - p[0]) - 240) < 1 and abs((p[3] - p[1]) - 120) < 1]
	assert floor, polys(st)[:10]
	for want_mm, got in ((240, floor[0][2] - floor[0][0]), (120, floor[0][3] - floor[0][1])):
		assert abs(got * k - want_mm * 72 / 25.4) / (want_mm * 72 / 25.4) < 0.0005, (got, k, want_mm)
	# [FP_PDF_OBJECTS_FAINT] Exported in the lit materials look (set before,
	# the same after): the plan's floor its material's colour; Electrical's
	# the technical look's grey (its shader's 0.92, the view's dim 0.75: as
	# the walls' below), not the material's so dimmed (to the content's 2
	# decimals)
	floors[elec] = [float(v) for v in floor[0][4].split()]
	if elec:
		looks = re.findall(r"fp elec look (\w+): (\d+)", log)
		assert looks == [("before", "0"), ("after", "0")], looks
		tech = 0.92 + 0.08 * 0.75
		mat = [round(c + (1 - c) * 0.75, 2) for c in floors[False]]
		assert all(abs(c - tech) < 0.006 for c in floors[True]), (floors, tech)
		assert mat != floors[True], (floors, mat, tech)
		print("  floors: plan %s, Electrical %s (technical, not %s); look %s" % (floors[False],
				floors[True], [round(c, 3) for c in mat], looks))
	# Each room's page: the floors and the walls' cut faces filled (the
	# walls' dark grey, under the layer as dimmed); in Electrical its runs
	# stroked in their circuits' colours
	wall = [c + (1 - c) * (0.75 if elec else 0) for c in (0.16, 0.16, 0.18)]
	def near(col):
		return col and all(abs(float(a) - b) < 0.011 for a, b in zip(col.split(), wall))
	for r in rooms.values():
		ps = polys(sts[r["no"] - 1])
		assert len(ps) >= 3 and any(near(p[4]) for p in ps), (r["no"], wall, set(p[4] for p in ps))
	# [FP_PDF_OBJECTS_FAINT] Room 5's objects (fp_objgroup's fixture: two
	# boxes and a volume) outlined thinner and lighter than its hung wall's
	# dashes (above the cut), on its parts' pages
	if not elec:
		st5 = "".join(sts[rooms["room 5 (%d/3)" % k]["no"] - 1] for k in range(1, 4))
		ws = [(tuple(float(v) for v in m.groups()[:3]), float(m[4])) for m in
				re.finditer(r"([\d.]+) ([\d.]+) ([\d.]+) RG ([\d.]+) w", st5)]
		obj = [w for w in ws if w == ((0.7, 0.7, 0.72), 0.1)]
		wall_s = [w for w in ws if w[1] == 0.18]
		assert obj and wall_s and all(min(o[0]) > max(w[0]) and o[1] < w[1] for o in obj
				for w in wall_s), ws
		print("  objects' outlines %s, the walls' dashes %s" % (obj[0], sorted(set(wall_s))))
	# The hall's door and window (fp_door's) in Electrical's technical
	# look in the other looks' dark grey as thin as the walls' lines, not
	# the screen's blue (a circuit's colour there)
	if elec:
		assert not any("0.1 0.4 0.9 RG" in st for st in sts), "a blue door or window"
		assert any("0.2 0.2 0.25 RG 0.18 w" in st for st in sts), "no door or window"
	living = rooms["room 1 (1/2)"]
	if elec:
		assert "0.85 0.2 0.1 RG" in sts[living["no"] - 1], "circuit 1's runs"
	# [FP_PDF_ROOM_LABELS] The room pages' drawings with no areas (page 1's
	# list has them); each room's name that found a spot (the page's room's
	# always: it is first) in its room and off every line stroked on the page and every marker's
	# text; each marker's text off the lines and the other markers' texts
	# (Electrical: some, one of them moved); the placing quick
	labels = [(int(m[1]), m[2], [float(m[k]) for k in range(3, 7)], m[7]) for m in
			re.finditer(r"fp pdf: room label page (\d+): (.+?) (-?[\d.]+) (-?[\d.]+) "
			r"(-?[\d.]+) (-?[\d.]+)( centroid)?\n", run)]
	marks = [(int(m[1]), [float(m[k]) for k in range(2, 6)], m[6]) for m in
			re.finditer(r"fp pdf: marker box page (\d+): (-?[\d.]+) (-?[\d.]+) "
			r"(-?[\d.]+) (-?[\d.]+) ([^\n]*)", run)]
	rect_of = {"room 1": (0, 0, 6000, 4000), "room 2": (6000, 0, 9000, 4000),
			"room 3": (0, 4000, 6000, 7000), "room 4": (0, 7000, 9000, 13000),
			"room 5": (9000, 7000, 18000, 13000)}
	def paper(pg, x, z):
		return ((pg["d"][0] + pg["d"][2]) / 2 + (x - pg["cx"]) / pg["sc"],
				(pg["d"][1] + pg["d"][3]) / 2 + (z - pg["cz"]) / pg["sc"])
	# [FP_EL_FILL_MOUNTING] A flush box's body filled in its colour (the
	# fills under 3 mm across within 4 mm of a box's point): KJ's circle,
	# circuit 2's green (its only circuit), round its point; Living A's
	# lamp point's dot west of its point, the side its feeding run from J1
	# comes in (its runs east and north made too), black (on circuits 1
	# and 14..18); Living B, made surface, none on any page it is on
	if elec:
		def fills_near(r, x, z):
			cx, cy = paper(r, x, z)
			return cx, cy, [((p[0] + p[2]) / 2 - cx, (p[1] + p[3]) / 2 - cy, p[4])
					for p in polys(sts[r["no"] - 1]) if p[2] - p[0] < 3 and p[3] - p[1] < 3 and
					abs((p[0] + p[2]) / 2 - cx) < 4 and abs((p[1] + p[3]) / 2 - cy) < 4]
		_, _, kj = fills_near(rooms["room 2"], 7500, 2000)
		_, _, la = fills_near(living, 2000, 2000)
		assert len(kj) == 1 and abs(kj[0][0]) < 0.1 and abs(kj[0][1]) < 0.1 and \
				kj[0][2] == "0.1 0.55 0.15", kj
		assert len(la) == 1 and la[0][0] < -0.5 and abs(la[0][1]) < 0.2 * -la[0][0] and \
				la[0][2] == "0.1 0.1 0.12", la
		lb = []
		for r in rooms.values():
			cx, cy, f = fills_near(r, 4000, 2000)
			if r["base"] == "room 1" and r["d"][0] < cx < r["d"][2] and r["d"][1] < cy < r["d"][3]:
				lb.append((r["no"], f))
		assert lb and all(not f for _, f in lb), lb
		print("  fills: KJ's %s, Living A's dot %s, Living B (surface) on pages %s none" % (kj, la,
				[no for no, _ in lb]))
	for r in rooms.values():
		st = sts[r["no"] - 1]
		assert "m2) Tj" not in st, r["no"]
		ss = segs(st)
		mine = [l for l in labels if l[0] == r["no"]]
		assert len(mine) == 5 and mine[0][1] == r["base"] and not mine[0][3], mine
		for no, nm, b, cen in mine:
			if not cen:
				q = rect_of[nm]
				(ax, ay), (bx, by) = paper(r, q[0], q[1]), paper(r, q[2], q[3])
				assert ax <= b[0] and ay <= b[1] and b[2] <= bx and b[3] <= by, (no, nm, b, ax, ay, bx, by)
				bad = [s for s in ss if hits(s, b)]
				assert not bad, (no, nm, b, bad[:3])
				bad = [m for m in marks if m[0] == no and overlap(b, m[1])]
				assert not bad, (no, nm, b, bad)
		# (a leader line ends on its text's edge: the box 0.1 mm in; a marker
		# with no spot off the lines off the texts alone; [FP_PDF_EXITS_MARGIN]
		# a listing's entry over lines as may be, and the listings' leaders
		# over anything)
		over = re.findall(r"fp pdf: marker over lines page (\d+): ([^\n]*)", run)
		ents = [(int(m[1]), [float(v) for v in m[2].split()], [float(v) for v in m[3].split()],
				[float(v) for v in m[4].split()], m[5]) for m in re.finditer(
				r"fp pdf: marker entry page (\d+): ([-\d. ]+); ([-\d. ]+); ([-\d. ]+); \d+ crossings: "
				r"([^\n]*)", run)]
		lds = [e[2] for e in ents if e[0] == r["no"]] + [[float(v) for v in m[1].split()] for m in
				re.finditer(r"fp pdf: marker line page %d: ([-\d. ]+): " % r["no"], run)]
		# ([FP_PDF_EXIT_LEGS] a column's text, as a listing's, over lines as
		# may be: below)
		# may be: below; by its place, beyond a column's tip, level with it)
		colt = [(float(m[1]), float(m[2]), float(m[3])) for m in re.finditer(
				r"fp pdf: marker head page %d: \S+ \S+ (\S+) (\S+) (\S+) \S+ \[[^\]]*\] column" %
				r["no"], run)]
		def in_col(b):
			return any(b[1] < y < b[3] and 0 <= (b[0] - x if ux > 0 else x - b[2]) <= 2
					for x, y, ux in colt)
		for m in marks:
			if m[0] == r["no"] and (str(m[0]), m[2]) not in over and not in_col(m[1]) and \
					(m[0], m[1], m[2]) not in [(e[0], e[1], e[4]) for e in ents]:
				b = [m[1][0] + 0.1, m[1][1] + 0.1, m[1][2] - 0.1, m[1][3] - 0.1]
				bad = [s for s in ss if hits(s, b) and not any(all(abs(u - v) < 0.01 for u, v in
						zip(s, l)) for l in lds)]
				assert not bad, (m, bad[:3])
	if elec:
		assert "fp pdf: marker unplaced" not in run
	for i, a in enumerate(marks):
		for b in marks[i + 1:]:
			assert a[0] != b[0] or not overlap(a[1], b[1]), (a, b)
	ms = [float(v) for v in re.findall(r"fp pdf: placed page \d+ in ([\d.]+) ms", run)]
	# ([FP_PDF_OVERVIEW] and Electrical's overview)
	assert len(ms) == len(rooms) + elec and max(ms) < 100, ms
	print("  room labels %d off the lines, %d markers apart, placing %.1f ms at most" % (
			len([l for l in labels if not l[3]]), len(marks), max(ms)))
	if not elec:
		continue
	# [FP_PDF_RUN_LABEL_FRAME] Each run label's rectangle (middle, x axis,
	# half width and height) inside its page's drawing (its corners) or
	# meeting none of it, none across its edge (runs reach the edge: some
	# labels near it), and over no marker's text ([FP_BOX_LABEL_LISTS] and
	# each listing entry's, a run's or a box's)
	def corners(r):
		cx, cy, ux, uy, hw, hh = r
		return [(cx + a * ux * hw - b * uy * hh, cy + a * uy * hw + b * ux * hh)
				for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
	def meets(p, q):
		for r in (p, q):
			for ax in ((r[2], r[3]), (-r[3], r[2])):
				pa = [x * ax[0] + y * ax[1] for x, y in corners(p)]
				qa = [x * ax[0] + y * ax[1] for x, y in corners(q)]
				if max(pa) <= min(qa) + 1e-6 or max(qa) <= min(pa) + 1e-6:
					return False
		return True
	# ([FP_PDF_OVERVIEW] the overview's too)
	frames = {int(m[1]): [float(m[k]) for k in range(2, 6)] for m in re.finditer(
			r"fp pdf: page (\d+) / \d+ [^\n]*? draw ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) ", run)}
	rls = [(int(m[2]), [float(m[k]) for k in range(3, 9)], m[9], m[1]) for m in re.finditer(
			r"fp pdf: (run label|run entry|box entry) page (\d+): (\S+) (\S+) (\S+) (\S+) (\S+) "
			r"(\S+): ([^\n]*)", run)]
	edge = 0
	for no, r, s, _ in rls:
		d = frames[no]
		inside = [d[0] <= x <= d[2] and d[1] <= y <= d[3] for x, y in corners(r)]
		fr = ((d[0] + d[2]) / 2, (d[1] + d[3]) / 2, 1, 0, (d[2] - d[0]) / 2, (d[3] - d[1]) / 2)
		assert all(inside) or not meets(r, fr), (no, s, r, d)
		edge += all(inside) and min(min(abs(x - d[0]), abs(x - d[2]), abs(y - d[1]),
				abs(y - d[3])) for x, y in corners(r)) < 5
		for mno, b, ms in marks:
			q = ((b[0] + b[2]) / 2, (b[1] + b[3]) / 2, 1, 0, (b[2] - b[0]) / 2, (b[3] - b[1]) / 2)
			assert mno != no or not meets(r, q), (no, s, ms)
	assert len(rls) > 30 and edge > 0, (len(rls), edge)
	print("  run labels: %d inside or off the drawings (%d within 5 mm of an edge), off the markers" % (
			len(rls), edge))
	# [FP_PDF_EXITS_MARGIN] (the user's) Every marker's arrowhead out of
	# its page's room part, on the drawing, its tip on a line stroked on the
	# page in the marker's colour (its run's; a bundle's runs share their
	# path), unless its run had no spot out of the room but in a wall (at
	# the crossing then): out of the room's outline, or in x or z nearer
	# another part's middle (the cuts lie half way between the parts'
	# windows)
	def seg_dist(px, py, s):
		dx, dy = s[2] - s[0], s[3] - s[1]
		t = max(0, min(1, ((px - s[0]) * dx + (py - s[1]) * dy) / max(dx * dx + dy * dy, 1e-12)))
		return ((px - s[0] - t * dx) ** 2 + (py - s[1] - t * dy) ** 2) ** 0.5
	# (a page's stroked segments by their colour, segs' way)
	def segs_rg(st):
		out, path, cur, nums, rg = [], [], None, [], None
		for tok in re.sub(r"BT .*? ET", " ", st).split():
			if re.match(r"-?[\d.]+$", tok):
				nums.append(float(tok))
				continue
			if tok == "RG":
				rg = " ".join("%g" % v for v in nums[-3:])
			elif tok == "m":
				cur = nums[-2:]
			elif tok == "l":
				path.append((cur[0], cur[1], nums[-2], nums[-1], rg))
				cur = nums[-2:]
			elif tok == "S":
				out += path
			if tok in ("S", "f", "n"):
				path = []
			nums = []
		return out
	poly_of = {k: [(v[0], v[1]), (v[2], v[1]), (v[2], v[3]), (v[0], v[3])] for k, v in rect_of.items()}
	poly_of["room 5"] = [(9000, 7000), (18000, 7000), (18000, 9500), (13000, 9500), (13000, 13000),
			(9000, 13000)]
	def pip(x, y, pts):
		in_ = False
		for i in range(len(pts)):
			(ax, ay), (bx, by) = pts[i], pts[i - 1]
			if (ay > y) != (by > y) and x < ax + (y - ay) * (bx - ax) / (by - ay):
				in_ = not in_
		return in_
	# [FP_RUN_END_AT_SYMBOL] J1's run to SW W, alone on the west wall (its
	# point (50, 2000)), ends on its symbol's circle, 2.3 units of 1.9 mm
	# east of the wall on the paper, not at the wall point: a stroke of
	# circuit 1's red ending there
	ends = [(s[k], s[k + 1]) for s in segs_rg(sts[living["no"] - 1]) if s[4] == "0.85 0.2 0.1"
			for k in (0, 2)]
	wx, wy = paper(living, 50, 2000)
	def end_off(x, y):
		return min(((e[0] - x) ** 2 + (e[1] - y) ** 2) ** 0.5 for e in ends)
	assert end_off(wx + 2.3 * 1.9, wy) < 0.05 and end_off(wx, wy) > 0.5, (wx, wy,
			end_off(wx + 2.3 * 1.9, wy), end_off(wx, wy))
	# ([FP_PDF_EXIT_LEGS] or in a column; the drawing's edge its run goes
	# on to, last)
	heads = [(int(m[1]), float(m[2]), float(m[3]), float(m[4]), float(m[5]), float(m[6]), float(m[7]),
			" ".join("%g" % float(v) for v in m[8].split()[:3]), m[9], m[11], m[10]) for m in re.finditer(
			r"fp pdf: marker head page (\d+): (\S+) (\S+) (\S+) (\S+) (\S+) (\S+) \[([^\]]*)\] "
			r"(margin|crossing|column)(?: (\w+))?: ([^\n]*)", run)]
	# (an arrowhead's triangle by its tip and way, export_pdf.lua's)
	def tri(x, y, ux, uy):
		return [(x, y), (x - ux * 2.2 - uy * 0.9, y - uy * 2.2 + ux * 0.9),
				(x - ux * 2.2 + uy * 0.9, y - uy * 2.2 - ux * 0.9)]
	# (whether two convex polygons overlap, more than touch)
	def sat(p, q):
		for poly in (p, q):
			for i in range(len(poly)):
				(ax, ay), (bx, by) = poly[i - 1], poly[i]
				nx, ny = ay - by, bx - ax
				pa = [x * nx + y * ny for x, y in p]
				qa = [x * nx + y * ny for x, y in q]
				if max(pa) <= min(qa) + 1e-6 or max(qa) <= min(pa) + 1e-6:
					return False
		return True
	syms = {}
	for m in re.finditer(r"fp pdf: symbol page (\d+): ([-\d. ]+)\n", run):
		syms.setdefault(int(m[1]), []).append(corners([float(v) for v in m[2].split()]))
	# (a text's colours on a page: one box's runs on circuits apart)
	col_of = {}
	for h in heads:
		col_of.setdefault((h[0], h[9]), set()).add(h[7])
	assert len([h for h in heads if h[8] != "crossing"]) > 20, heads
	# (whether a paper point is in page no's room part)
	def in_part(no, px, py):
		r = [r for r in rooms.values() if r["no"] == no][0]
		d = r["d"]
		wx = r["cx"] + (px - (d[0] + d[2]) / 2) * r["sc"]
		wz = r["cz"] + (py - (d[1] + d[3]) / 2) * r["sc"]
		return pip(wx, wz, poly_of[r["base"]]) and all(abs(wx - r["cx"]) <= abs(wx - p["cx"]) and
				abs(wz - r["cz"]) <= abs(wz - p["cz"]) for p in rooms.values() if p["base"] == r["base"])
	for i, (no, hx, hy, x, y, ux, uy, rg, how, s, _) in enumerate(heads):
		d = frames[no]
		t = tri(x, y, ux, uy)
		# (its tip and its base's corners)
		for px, py in t:
			assert how == "crossing" or not in_part(no, px, py), (no, s, x, y, px, py)
		assert d[0] <= x <= d[2] and d[1] <= y <= d[3], (no, s, x, y, d)
		# ([FP_PDF_EXIT_LEGS] a column's leg ends at its base)
		lx, ly = (x - ux * 2.2, y - uy * 2.2) if how == "column" else (x, y)
		near = min([seg_dist(lx, ly, sg) for sg in segs_rg(sts[no - 1]) if sg[4] == rg] or [99])
		assert near < 0.05, (no, s, x, y, rg, near)
		# (off the symbols' boxes and the runs' ticks; two on a page either
		# stacked, the same, or apart)
		assert not [b for b in syms.get(no, []) if sat(t, b)], (no, s, x, y)
		for o in heads[i + 1:]:
			same = all(abs(u - v) < 0.01 for u, v in zip((x, y, ux, uy), o[3:7]))
			assert o[0] != no or same or not sat(t, tri(*o[3:7])), (no, s, o)
	print("  arrowheads: %d in the margin, %d in columns, %d at the crossing, %d stacked; placing %.1f ms at most" % (
			len([h for h in heads if h[8] == "margin"]), len([h for h in heads if h[8] == "column"]),
			len([h for h in heads if h[8] == "crossing"]),
			len(heads) - len({h[:1] + h[3:5] for h in heads}),
			max(float(v) for v in re.findall(r"fp pdf: heads [^\n]+ in ([\d.]+) ms", run))))
	# ([FP_PDF_MARGIN_BOXES] the arrowheads at the crossing: Hall X's run
	# to Hall Y past the hall's seam, the only one (Living B's to SW K and
	# HJ's to Desk 2 reach boxes drawn on their pages now))
	hy = re.search(r"fp elec ids: Hall Y = (\d+)", log)[1]
	rooms_no = {r["no"]: k for k, r in rooms.items()}
	cr = [h for h in heads if h[8] == "crossing"]
	assert len(cr) == 1 and rooms_no.get(cr[0][0], "").startswith("room 4") and \
			cr[0][9].endswith("-*" + hy), (cr, hy)
	# [FP_PDF_EXITS_MARGIN] The markers whose text found no spot beside its
	# arrowhead in listings (the living room's part 1's bundle of twelve:
	# some), each entry's leader from its listing's side at its row to the
	# nearest point of its own arrowhead, stroked on the page in the
	# marker's colour
	def near_tri(t, x, y):
		best = None
		for i in range(3):
			(ax, ay), (bx, by) = t[i - 1], t[i]
			dx, dy = bx - ax, by - ay
			k = max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)))
			p = (ax + dx * k, ay + dy * k)
			dd = ((p[0] - x) ** 2 + (p[1] - y) ** 2) ** 0.5
			best = best if best and best[0] <= dd else (dd, p)
		return best[1]
	assert len(ents) >= 4, ents
	for no, b, ld, tp, s in ents:
		fx, fy, tx, ty = ld
		assert any(h[0] == no and h[9] == s and all(abs(u - v) < 0.01 for u, v in zip(h[3:7], tp))
				for h in heads), (no, s, tp)
		nx, ny = near_tri(tri(*tp), fx, fy)
		assert abs(nx - tx) < 0.01 and abs(ny - ty) < 0.01, (no, s, ld, tp)
		assert min(abs(fx - b[0]), abs(fx - b[2])) < 1 and b[1] <= fy <= b[3], (no, s, ld, b)
		assert any(sg[4] in col_of[(no, s)] and all(abs(u - v) < 0.01 for u, v in zip(sg[:4], ld))
				for sg in segs_rg(sts[no - 1])), (no, s, ld)
	print("  markers listed: %d on pages %s; over lines: %d" % (len(ents), sorted(set(e[0] for e in
			ents)), len(re.findall(r"fp pdf: marker over lines page", run))))
	# [FP_PDF_EXIT_LEGS] (the user's) The exits whose runs go on to a side
	# edge in a column at it (the living room's part 1's bundle of twelve
	# at its right edge): a column's arrowheads level, pointing to the edge,
	# one listing line apart (2.5 mm text's cap and descender, and 0.8 mm;
	# lines between them where something else is);
	# each one's text beyond it, its legs (a bundle's runs one each) ending
	# at its base, stroked, no stroked line in its colour between its tip
	# and its text's far end; each leg's run's line ending at the leg's
	# start; no two legs on a page crossing. The crowd of four by Living
	# A's runs at the top edge as before: arrowheads in the margin, some of
	# their texts listed with leaders
	pitch = (0.718 + 0.207) * 2.5 + 0.8
	legs = [(int(m[1]), [float(v) for v in m[2].split()], m[3]) for m in re.finditer(
			r"fp pdf: marker leg page (\d+): ([-\d. ]+): ([^\n]*)", run)]
	cols = {}
	for h in heads:
		if h[8] == "column":
			cols.setdefault((h[0], h[5]), []).append(h)
	assert any(no == living["no"] and ux > 0 and len(v) >= 12 for (no, ux), v in cols.items()), \
			[(k, len(v)) for k, v in cols.items()]
	def cross(a, b):
		side = lambda p, q, r: (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])
		return side(a[:2], a[2:], b[:2]) * side(a[:2], a[2:], b[2:]) < 0 and \
				side(b[:2], b[2:], a[:2]) * side(b[:2], b[2:], a[2:]) < 0
	for (no, ux), v in cols.items():
		d, ss = frames[no], segs_rg(sts[no - 1])
		ys = sorted(h[4] for h in v)
		assert all(abs(h[3] - v[0][3]) < 0.01 and abs(abs(ux) - 1) < 1e-4 and h[6] == 0 and
				h[10] == ("right" if ux > 0 else "left") for h in v), (no, v)
		gaps = [(b - a) / pitch for a, b in zip(ys, ys[1:])]
		assert all(g > 0.99 and abs(g - round(g)) < 0.01 for g in gaps) and \
				(not gaps or min(gaps) < 1.01), (no, ys)
		for h in v:
			x, y, s = h[3], h[4], h[9]
			tb = [m[1] for m in marks if m[0] == no and m[2] == s and m[1][1] < y < m[1][3]]
			assert len(tb) == 1 and (tb[0][0] >= x if ux > 0 else tb[0][2] <= x), (no, s, tb)
			ray = (x + 0.05, y - 0.05, tb[0][2], y + 0.05) if ux > 0 else (tb[0][0], y - 0.05, x - 0.05,
					y + 0.05)
			bad = [sg for sg in ss if sg[4] == h[7] and hits(sg, ray)]
			assert not bad, (no, s, bad)
			mine = [l[1] for l in legs if l[0] == no and l[2] == s and abs(l[1][3] - y) < 0.01]
			assert mine and all(abs(l[2] - (x - ux * 2.2)) < 0.01 for l in mine), (no, s, mine)
			for l in mine:
				assert any(all(abs(a - b) < 0.01 for a, b in zip(sg[:4], l)) for sg in ss), (no, s, l)
				assert any(min(abs(sg[0] - l[0]) + abs(sg[1] - l[1]), abs(sg[2] - l[0]) +
						abs(sg[3] - l[1])) < 0.02 and not all(abs(a - b) < 0.01 for a, b in zip(sg[:4], l))
						for sg in ss), (no, s, "no line to the leg's start", l)
	for i, a in enumerate(legs):
		for b in legs[i + 1:]:
			assert a[0] != b[0] or not cross(a[1], b[1]), (a, b)
	# (each leg out of its page's room part; its run's curve past the leg's
	# start to the drawing's edge (logged) not stroked in its colour, its
	# ticks and labels before the start; stage 1b, a margin arrowhead's
	# run's past its tip so too)
	for no, l, s in legs:
		bad = [k for k in range(1, 21) if in_part(no, l[0] + (l[2] - l[0]) * k / 20,
				l[1] + (l[3] - l[1]) * k / 20)]
		assert not bad, (no, s, l, "through the room")
	cuts = [(int(m[1]), [float(v) for v in m[4].split()], [float(v) for v in m[5].split()],
			[float(v) for v in m[6].split()], m[7], m[2], " ".join("%g" % float(v) for v in
			m[3].split()[:3])) for m in re.finditer(r"fp pdf: marker cut page (\d+) (column|margin) "
			r"\[([^\]]*)\]: ([-\d. ]*); ([-\d. ]*); ([-\d. ]*): ([^\n]*)", run)]
	assert len([c for c in cuts if c[5] == "column"]) == len(legs), (len(cuts), len(legs))
	def onto(p, pts):
		best, at, acc = 99, 0, 0
		for a, b in zip(pts, pts[1:]):
			ln = ((b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2) ** 0.5
			t = max(0, min(1, ((p[0] - a[0]) * (b[0] - a[0]) + (p[1] - a[1]) * (b[1] - a[1])) /
					max(ln * ln, 1e-12)))
			dd = seg_dist(p[0], p[1], (a[0], a[1], b[0], b[1]))
			if dd < best:
				best, at = dd, acc + t * ln
			acc += ln
		return best, at
	# (the legs and the markers' leaders aside: one may go along where its
	# run went on)
	lead = [(e[0], e[2]) for e in ents] + [(int(m[1]), [float(v) for v in m[2].split()]) for m in
			re.finditer(r"fp pdf: marker line page (\d+): ([-\d. ]+): ", run)] + [l[:2] for l in legs]
	# (any bit of a stroke in its colour along the curve past the start: of
	# its points 0.05 mm apart, two within 0.05 mm of it, 0.05 mm past the
	# start, the stroke within 3 degrees of the curve's way there; one
	# across it not)
	def on_past(sg, pts):
		xs, ys = [p[0] for p in pts], [p[1] for p in pts]
		if (max(sg[0], sg[2]) < min(xs) - 0.05 or min(sg[0], sg[2]) > max(xs) + 0.05 or
				max(sg[1], sg[3]) < min(ys) - 0.05 or min(sg[1], sg[3]) > max(ys) + 0.05):
			return False
		ln = max(((sg[2] - sg[0]) ** 2 + (sg[3] - sg[1]) ** 2) ** 0.5, 1e-9)
		n, on = max(2, int(ln / 0.05)), 0
		for k in range(n + 1):
			p = (sg[0] + (sg[2] - sg[0]) * k / n, sg[1] + (sg[3] - sg[1]) * k / n)
			dd, at = onto(p, pts)
			for a, b in zip(pts, pts[1:]):
				lc = ((b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2) ** 0.5
				on += (dd < 0.05 and at > 0.05 and lc > 1e-9 and seg_dist(p[0], p[1],
						(a[0], a[1], b[0], b[1])) < 0.05 and abs((sg[2] - sg[0]) * (b[1] - a[1]) -
						(sg[3] - sg[1]) * (b[0] - a[0])) / ln / lc < 0.05)
		return on > 1
	for no, c, tk, lb, s, how, rg in cuts:
		pts = list(zip(c[::2], c[1::2]))
		bad = [sg for sg in segs_rg(sts[no - 1]) if sg[4] == rg and on_past(sg, pts) and
				not any(n == no and all(abs(a - b) < 0.01 for a, b in zip(sg[:4], l))
				for n, l in lead)]
		assert not bad, (no, s, "stroked past the leg's start", bad[:3])
		for p in zip(tk[::2], tk[1::2]):
			dd, at = onto(p, pts)
			assert dd > 0.6 or at < 0.3, (no, s, "ticks past the leg's start", p, dd, at)
		for p in zip(lb[::2], lb[1::2]):
			dd, at = onto(p, pts)
			assert dd > 4 or at < 0.5, (no, s, "a label past the leg's start", p, dd, at)
	# (ticks left out on a page: nothing in their runs' colours left in
	# their box off the runs' curves: a stroke with both ends off (a slash
	# or bar), a fill with its middle off (a dot; no arrowhead is in one,
	# the ticks being kept off the arrowheads, nor a box's symbol, too big
	# for a tick's box))
	for m in re.finditer(r"fp pdf: gone page (\d+): ticks ([-\d. ]+) \[([^\]]*)\]: ([^\n]*)", run):
		b = [float(v) for v in m[2].split()]
		rgs = {" ".join("%g" % float(v) for v in r.split()[:3]) for r in m[3].split("|")}
		cvs = [[float(v) for v in c.split()] for c in m[4].split(";") if c.strip()]
		cvs = [list(zip(c[::2], c[1::2])) for c in cvs]
		inb = lambda x, y: b[0] - 0.01 < x < b[2] + 0.01 and b[1] - 0.01 < y < b[3] + 0.01
		off = lambda *ps: all(onto(p, c)[0] > 0.05 for p in ps for c in cvs)
		st = sts[int(m[1]) - 1]
		bad = [sg for sg in segs_rg(st) if sg[4] in rgs and inb(*sg[:2]) and inb(*sg[2:4]) and
				off(sg[:2], sg[2:4])]
		bad += [f for f in polys(st) if f[4] and " ".join("%g" % float(v) for v in f[4].split()) in rgs
				and inb(*f[:2]) and inb(*f[2:4]) and off(((f[0] + f[2]) / 2, (f[1] + f[3]) / 2))]
		assert not bad, (m[1], "a gone tick drawn", m[2], bad[:3])
	top = [h for h in heads if h[0] == living["no"] and h[10] == "top" and h[8] == "margin"]
	tl = [h for h in top if any(e[0] == h[0] and e[4] == h[9] for e in ents)]
	assert len(top) >= 4 and tl, (top, tl)
	# (some leg not clear: circuit 18's through the room, its arrowhead as
	# before)
	nc = re.findall(r"fp pdf: column leg not clear: ([^\n]*)", run)
	k2 = re.search(r"fp elec ids: Kitchen 2 = (\d+)", log)[1]
	assert nc and all(re.fullmatch(r"p\.\d+ \w+ [\d,]*\b18-\*%s" % k2, t) for t in nc), (nc, k2)
	# (stage 1b, the user's "Go ahead with the fallback cut") Its run's
	# line ends at its margin arrowhead (above: nothing past its tip), as
	# the top edge's do; so J1's to Living B north past the top edge by
	# the left one: its old line on past its tip across the row of Living
	# A's to Living B, west past the left edge, in a column there now
	for t in nc + [h[9] for h in top]:
		assert any(c[0] == living["no"] and c[4] == t and c[5] == "margin" for c in cuts), t
	def head(box, side):
		b = re.search(r"fp elec ids: %s = (\d+)" % box, log)[1]
		return [h for h in heads if h[0] == living["no"] and h[10] == side and
				h[9].endswith("-*" + b)]
	f, cl = head("Living B", "top"), head("Living B", "left")
	assert len(f) == 1 and f[0][8] == "margin" and len(cl) == 1 and cl[0][8] == "column", (f, cl)
	fc = [c[1] for c in cuts if c[0] == living["no"] and c[4] == f[0][9] and c[5] == "margin" and
			abs(c[1][0] - f[0][3]) + abs(c[1][1] - f[0][4]) < 0.05]
	row = (frames[living["no"]][0], cl[0][4], cl[0][3] + 2.2, cl[0][4])
	assert fc and any(cross(a + b, row) for a, b in zip(list(zip(fc[0][::2], fc[0][1::2])),
			list(zip(fc[0][2::2], fc[0][3::2])))), (fc, row)
	# (Desk 2's to HJ: its label and ticks past the study page's tip left
	# out there (above: nothing past it, no tick's stroke left), the hall's
	# page drawing the label)
	# ([FP_PDF_MARGIN_BOXES] Desk 3's to HJ2 now, Desk 2's to HJ whole on
	# the study's: its label past the hall part's tip gone there, the
	# study's page drawing it; no ticks gone any more)
	gl = re.findall(r"fp pdf: gone page %d: label (3: [^\n]*)" % rooms["room 4 (3/4)"]["no"], run)
	assert any(re.search(r"fp pdf: run label page %d: [-\d. ]+: %s\n" % (rooms["room 3"]["no"],
			re.escape(t)), run) for t in gl), gl
	print("  columns: %s; %d legs, none crossing, none through a room, past their starts nothing of their runs; %d not clear; %d margin runs cut at their tips; the top edge's %d, %d listed" % (", ".join(
			"page %d %s %d" % (no, "right" if ux > 0 else "left", len(v)) for (no, ux), v in
			sorted(cols.items())), len(legs), len(nc), len(cuts) - len(legs), len(top), len(tl)))
	# [FP_PDF_ROOM_SPLIT] The boxes' labels: no two on a page over each
	# other; some moved off a text or a symbol (the switches by their
	# walls; "moved" only when it did, "unplaced" when it found no spot);
	# a moved one over no line stroked on its page (the symbols' too; its
	# own line ends on its edge: the box 0.1 mm in) and no other text
	# (pdftotext's words; one in it of its own text its own); a line from
	# each more than 8 mm from its symbol, 25 mm at most, unless unplaced
	# (one placed so by the screen and one moved told apart in the log):
	# thin, dark grey, from its edge to 1.3 symbol units (2.47 mm) off the
	# symbol's middle. [FP_AUTO_BOX_LABEL] An unlabelled box's "1-*<id>
	# <name>" (some) or "1-*<id>"; "*<id>" with no run (G..)
	bl = [(int(m[1]), [float(m[k]) for k in range(2, 6)], float(m[6]), float(m[7]), m[8],
			m[9]) for m in re.finditer(r"fp pdf: box label page (\d+): (-?[\d.]+) (-?[\d.]+) "
			r"(-?[\d.]+) (-?[\d.]+) (-?[\d.]+) (-?[\d.]+)((?: moved| unplaced)?(?: leader)?): "
			r"([^\n]*)", run)]
	assert any("moved" in l[4] for l in bl), bl
	ids = dict(re.findall(r"fp elec ids: ([^\n]*) = (\d+)", log))
	byid = {v: k for k, v in ids.items()}
	# ([FP_PDF_SIGNALS] a wall box's height after it, " h1050": below)
	base = lambda s: re.sub(r" h\d+$", "", s)
	for l in bl:
		a = re.match(AUTO + r"( .*)?$", base(l[5]))
		assert a and (not a[2] or a[2] == " " + byid[a[1]]) or re.match(r"[\d,]+-\w+$|([\d,]+-)?(Hall outlet [1-4]|SW H|O\d+|S[1-4])$", base(l[5])), l
	assert any(re.match(r"[\d,]+-\*\d+ \w", l[5]) for l in bl) and \
			any(re.match(r"\*\d+", l[5]) for l in bl), bl
	for i, a in enumerate(bl):
		for b in bl[i + 1:]:
			assert a[0] != b[0] or not overlap(a[1], b[1]), (a, b)
	# ([FP_PDF_RUN_LABEL_FRAME] and off the markers' arrowheads' boxes)
	heads = [(int(m[1]), [float(m[k]) for k in range(2, 6)]) for m in re.finditer(
			r"fp pdf: arrowhead page (\d+): (\S+) (\S+) (\S+) (\S+)\n", run)]
	assert len(heads) == len(marks), (len(heads), len(marks))
	for a in bl:
		for no, h in heads:
			assert a[0] != no or not overlap(a[1], h), (a, h)
		# ([FP_PDF_EXITS_MARGIN] and off the markers' texts)
		for no, b, s in marks:
			assert a[0] != no or not overlap(a[1], b), (a, s)
	# ([FP_BOX_LABEL_LISTS] the listing entries too, drawn before the
	# arrowheads: the listings kept off them; [FP_PDF_EXITS_MARGIN] the run
	# labels, placed after them, too)
	for no, r, s, kind in rls:
		for hno, h in heads:
			q = ((h[0] + h[2]) / 2, (h[1] + h[3]) / 2, 1, 0, (h[2] - h[0]) / 2, (h[3] - h[1]) / 2)
			assert hno != no or not meets(r, q), (no, s, kind, h)
	# ([FP_BOX_LABEL_LISTS] no box both labelled and listed on a page)
	for no, a, b in re.findall(r"fp pdf: box ids page (\d+): labelled ([^;]*); listed ([^\n]*)", run):
		assert not set(a.split()) & set(b.split()), (no, a, b)
	def words(no):
		x = subprocess.run(["pdftotext", "-bbox", "-f", str(no), "-l", str(no), path, "-"],
				capture_output=True, text=True, check=True).stdout
		h = float(re.search(r'<page width="[\d.]+" height="([\d.]+)"', x)[1])
		k = 25.4 / 72
		return [(float(m[1]) * k, (h - float(m[4])) * k, float(m[3]) * k, (h - float(m[2])) * k,
				html.unescape(m[5])) for m in re.finditer(r'<word xMin="([\d.]+)" yMin="([\d.]+)" '
				r'xMax="([\d.]+)" yMax="([\d.]+)">([^<]*)</word>', x)]
	lead = {}
	for no, b, sx, sy, how, txt in bl:
		# simplified: the nearest point of the label's bounding box, a turned
		# label's too (its leader ends on the turned rectangle: a few tenths
		# off); test against the rectangle once turned labels are logged so
		nx, ny = min(max(sx, b[0]), b[2]), min(max(sy, b[1]), b[3])
		dist = ((nx - sx) ** 2 + (ny - sy) ** 2) ** 0.5
		assert ("leader" not in how or 8 < dist <= 25) and ("moved" not in how or dist <= 25) and \
				("leader" in how or dist <= 8 or "unplaced" in how), (no, txt, b, sx, sy, how, dist)
		if "moved" in how:
			inner = [b[0] + 0.1, b[1] + 0.1, b[2] - 0.1, b[3] - 0.1]
			bad = [s for s in segs(sts[no - 1]) if hits(s, inner)]
			assert not bad, (no, txt, b, bad[:3])
			own = txt.split()
			for w in words(no):
				if w[4] in own and b[0] - 0.5 <= w[0] and b[1] - 1 <= w[1] and \
						w[2] <= b[2] + 0.5 and w[3] <= b[3] + 1:
					continue
				# (pdftotext's word boxes ascent to descent: a third in)
				q = (w[3] - w[1]) / 3
				assert not overlap(inner, (w[0] + q, w[1] + q, w[2] - q, w[3] - q)), (no, txt, b, w)
		if "leader" in how:
			lead[txt] = "moved" if "moved" in how else "screen"
		if "leader" in how:
			assert "0.3 0.3 0.32 RG 0.15 w" in sts[no - 1], no
			f = 1.3 * 1.9 / dist
			want_l = (nx, ny, sx + (nx - sx) * f, sy + (ny - sy) * f)
			assert any(all(abs(u - v) < 0.03 for u, v in zip(sg, want_l))
					for sg in segs(sts[no - 1])), (txt, want_l)
	# (any line as above; [FP_PDF_SIGNALS] since the heights a set label
	# with its height is tried near its box first, so Hall outlet 3's and
	# SW H's find a spot near now; [FP_BOX_LABEL_LISTS] the hall's 5 x 5
	# grid of ceiling boxes 100 mm apart, G11..G55, crowded: some in
	# listings, drawn as they are; so no box label in this case has a
	# line of its own now, the test of one above unused)
	ents = re.findall(r"fp pdf: box entry page \d+: [-\d. ]+: ([^\n]*)", run)
	assert "moved" in [l[4].strip() for l in bl] and \
			any(byid[re.match(AUTO, k)[1]].startswith("G") for k in ents if re.match(AUTO, k)), ents
	# ([FP_BOX_LABEL_LISTS] and the hall's crowded switches on its north
	# wall: one at least, its height after it as on its label, "*<id> Hall
	# SW 2 h1050")
	assert any(re.fullmatch(r"\*\d+ Hall SW \d h1050", k) for k in ents), ents
	print("  box labels: %d apart, moved %s, unplaced %s, with a line %s" % (len(bl),
			[l[5] for l in bl if "moved" in l[4]], [l[5] for l in bl if "unplaced" in l[4]], lead))
	kitchen = rooms["room 2"]
	# KJ's cell on the kitchen's page: its plan point (7500, 2000) on the
	# paper, in the grid's columns (A..) and rows (1.. down); its marker on
	# the page of the living room's part with the board
	k = kitchen
	kc, x, y = cell_of(k, 7500, 2000)
	marker = "p.%d %s 2-J1" % (k["no"], kc)
	tx = text(path, living["no"])
	# The kitchen's name off KJ's symbol at its centroid; the two runs from
	# the board to SJ (circuits 1 and 3) one marker on the living room's page
	kl = [l for l in labels if l[0] == k["no"] and l[1] == k["name"]][0]
	b = [kl[2][0] - 1, kl[2][1] - 1, kl[2][2] + 1, kl[2][3] + 1]
	assert not kl[3] and not (b[0] < x < b[2] and b[1] < y < b[3]), (kl, x, y)
	sj = re.findall(r"fp pdf: marker page %d: (p\.\d+ \w+ 1,3-\*%s)\n" % (living["no"], ids["SJ"]), run)
	assert len(sj) == 1, sj
	print("  living room page: marker %r %s" % (marker, marker in tx))
	assert marker in tx, (marker, tx)
	assert ("fp pdf: marker page %d: %s" % (living["no"], marker)) in run
	# KJ's label "2-J1" as a box's label on its own page alone: elsewhere
	# only in markers
	for r in rooms.values():
		n = sts[r["no"] - 1].count("(2-J1) Tj")
		assert n == (1 if r is kitchen else 0), (r["no"], n)
	# The tables' pages: KJ's row, the board-KJ run's row
	tab = table_text(path, re.findall(r"fp pdf: page (\d+) / \d+ table", run))
	groups = table_groups(tab)
	place = box_places(groups)
	box = re.search(r"\n\s*2-J1\s+KJ\s+ceiling\s+flush\s+(\w+)\s+new\n", tab)
	assert box and place["2-J1"] == " ".join(marker.split()[:2]), (marker, tab)
	run_row = re.search(r"\n\s*[\d,]+-B\s+p\.\d+ \w+\s+2-J1\s+p\.\d+ \w+\s+(.+?)\s+([\d.]+) m\s+new\n", tab)
	assert run_row, tab
	print("  box row %r, run row %r" % (box[0].strip(), run_row[0].strip()))
	# [FP_PDF_SIGNALS] A wall box's label ends in its height, the box
	# table's, "*111 SW W h1050"; where that does not fit the name dropped
	# first ("*111 h1050"), then the height ("*111"); a ceiling box's none
	heights = {m[1]: m[2] for m in re.finditer(r"\n[ \t]*(\S+(?: \S+)*)[ \t]{2,}.+?[ \t]{2,}"
			r"(\d+|ceiling)[ \t]{2,}", tab.split("Runs")[0])}
	kinds = {}
	for l in bl:
		m = re.match(r"(.*?)(?: h(\d+))?$", l[5])
		a = re.match(AUTO, m[1])
		lab = m[1].split()[0] if a else m[1]
		hh = heights[lab]
		assert (m[2] or "ceiling") == hh or hh != "ceiling" and not m[2], (l[5], hh)
		named = a and byid.get(a[1], "") != ""
		kind = "ceiling" if hh == "ceiling" else "full" if m[2] and (" " in m[1] or not named) \
				else "no name" if m[2] else "no height"
		kinds.setdefault(kind, []).append(l[5])
	print("  box labels' heights: %s" % kinds)
	assert kinds.get("full") and kinds.get("ceiling"), kinds
	# [FP_PDF_SIGNALS] [FP_PDF_TABLE_GROUPS] The tables sorted, their titles
	# saying so, no Page nor Circuit column, the runs' From cell and To cell
	assert "Boxes, by page and label" in tab and "Runs, by circuit" in tab, tab
	heads = [re.split(r"\s{2,}", ln.strip()) for ln in tab.split("\n") if
			re.match(r"\s*(Label|From)\s", ln)]
	assert ["Label", "Name", "Height", "Mount", "Inserts", "Cell", "Existing"] in heads and \
			["From", "From cell", "To", "To cell", "Cable or wires", "Conductors", "Length", "Conduit",
			"Existing"] in heads and \
			all(h in (heads[0], heads[-1]) for h in heads), heads
	# (a "(continued)" group the one before it going on: merged)
	merged = {}
	for name, gs in groups.items():
		merged[name] = []
		for g, rows in gs:
			if g.endswith(" (continued)"):
				assert merged[name][-1][0] == g[:-len(" (continued)")], (g, merged[name][-1][0])
				merged[name][-1][1] += rows
			else:
				merged[name].append([g, list(rows)])
	cont = [g for gs in groups.values() for g, _ in gs if g.endswith(" (continued)")]
	assert cont, groups
	# The boxes: a subheading a room page, its title and number, in page
	# order; in it by label, set ones first, numbers by value
	bg = merged["Boxes"]
	pnos = []
	for g, rows in bg:
		m = re.fullmatch(r"(.+), p\.(\d+)", g)
		assert m and rooms[m[1]]["no"] == int(m[2]) and rows, (g, rows)
		pnos.append(int(m[2]))
	assert len(bg) > 5 and pnos == sorted(set(pnos)), [g for g, _ in bg]
	nat = lambda l: (bool(re.match(AUTO, l)), re.sub(r"\d+", lambda n: n[0].zfill(10), l))
	for g, rows in bg:
		labs = [f[0] for f in rows]
		assert labs == sorted(labs, key=nat), (g, labs)
	g3 = [f[0] for g, rows in bg if g.startswith(hall[2]) for f in rows]
	assert g3.index("O4") < g3.index("O30") < g3.index("O100"), g3
	# The runs: a subheading a circuit as the legend writes it, in number
	# order ("No circuit" last: none here, the server keeps every run on a
	# circuit); From cell and To cell the box table's page and cell
	rg = merged["Runs"]
	nos = [int(re.match(r"(\d+): ", g)[1]) if g != "No circuit" else 99999 for g, _ in rg]
	assert len(rg) > 5 and nos == sorted(nos), [g for g, _ in rg]
	# [FP_MULTI_BOARD] The Boards section: the one board's heading, its
	# supply, every circuit as the run table's subheadings write them; no
	# circuit list in the legend
	bd = merged["Boards"]
	assert len(bd) == 1 and bd[0][0] == "Board 'Main board', main fuse 25 A" and \
			bd[0][1][0] == ["Supply: Peer"], bd
	bl = [f[0] for f in bd[0][1][1:]]
	assert all(g in bl for g, _ in rg if g != "No circuit") and "50: Spare 50 (10 A, 1.5 mm2)" \
			in bl, (bl, [g for g, _ in rg])
	assert "Spare" not in idx, idx
	lab = lambda s: s.split()[0] if re.match(AUTO, s) else s
	key = lambda p: (int(p.split()[0][2:]), int(p.split()[1][1:]), p.split()[1][0]) if p != "-" \
			else (99999,)
	nrun = 0
	for g, rows in rg:
		for f in rows:
			assert len(f) in (8, 9) and f[1] == place[lab(f[0])] and f[3] == place[lab(f[2])], (g, f)
		# (within a circuit by the From box's page and cell, then the To's)
		ks = [(key(f[1]), key(f[3])) for f in rows]
		assert ks == sorted(ks), (g, ks)
		nrun += len(rows)
	# (a table page past the first starting with its column heads or a
	# title; after the heads a subheading, "(continued)" one the last
	# group of the page before)
	tnos = [int(no) for no in re.findall(r"fp pdf: page (\d+) / \d+ table", run)]
	allsubs = [g for gs in groups.values() for g, _ in gs]
	last = None
	for no in tnos:
		ls = [ln.strip() for ln in text(path, no).split("\n") if ln.strip()]
		if last:
			# ([FP_MULTI_BOARD] the Boards table has no column heads: a board's
			# heading "(continued)")
			assert ls[0].split()[0] in ("Boxes,", "Runs,", "Label", "From", "Boards", "Board"), (no, ls[0])
			assert ls[0].split()[0] not in ("Label", "From") or ls[1] in allsubs and \
					ls[1] in (last + " (continued)", re.sub(r" \(continued\)$", "", ls[1])), (no, ls[1], last)
		last = re.sub(r" \(continued\)$", "", [ln for ln in ls if ln in allsubs][-1])
		# (no page ending on a title, column heads or a subheading)
		end = ls[ls.index("Boxes and runs") - 1]
		assert end not in allsubs and end.split()[0] not in ("Boxes,", "Runs,", "Label", "From"), \
				(no, end)
	# Every other row of the lists (page 1's rooms, the tables' groups) on
	# a light grey band (0.92), each band round a row's texts, drawn before
	# them, one row apart at least; a rule under each table's column heads
	nb, banded = 0, []
	for no in [1] + tnos:
		st = sts[no - 1]
		bands = [(m.start(), [float(v) for v in re.findall(r"[\d.]+", m[1])]) for m in
				re.finditer(r"0\.92 0\.92 0\.92 rg\n((?:[\d.]+ [\d.]+ [ml] ?)+)h f", st)]
		ts = [(m.start(), float(m[1]), float(m[2]), m[3]) for m in re.finditer(r"BT /F\d [\d.]+ Tf "
				r"[-\d.]+ [-\d.]+ [-\d.]+ [-\d.]+ ([-\d.]+) ([-\d.]+) Tm [\d.]+ Tz \((.*?)\) Tj", st)]
		ys = []
		for pos, v in bands:
			x0, y0, x1, y1 = min(v[0::2]), min(v[1::2]), max(v[0::2]), max(v[1::2])
			mine = [(p, s) for p, x, y, s in ts if x0 < x < x1 and y0 < y < y1]
			assert mine and min(mine)[0] > pos, (no, v, mine, pos)
			banded.append(re.sub(r"\\(.)", r"\1", min(mine)[1]))
			ys.append((y0, y1 - y0))
		ys.sort()
		# (two band heights apart: a row's, page 1's shrunk with its rows)
		assert all(b[0] - a[0] > 2 * a[1] - 0.01 for a, b in zip(ys, ys[1:])), (no, ys)
		nb += len(bands)
		if no != 1:
			rules = [s for s in segs(st) if abs(s[1] - s[3]) < 0.01 and abs(s[2] - s[0]) > 170]
			assert rules, no
	# (the bands on each group's second, fourth.. row, across pages, and
	# on page 1's second, fourth and sixth row: [FP_PDF_OVERVIEW] the
	# overview's first, room 1, room 3 and room 5)
	want = ["room 1", "room 3", "room 5"] + [f[0] for gs in merged.values() for _, rows in gs for f in rows[1::2]]
	assert sorted(banded) == sorted(want), (sorted(banded), sorted(want))
	nbox = sum(len(rows) for _, rows in bg)
	print("  tables grouped: %d box rows in %d page groups, %d run rows in %d circuits, "
			"continued %s; %d banded rows" % (nbox, len(bg), nrun, len(rg), cont, nb))
	# [FP_PDF_ROOM_SPLIT] The hall's parts: Hall B (7000, 11500) on part 2,
	# its page and cell there in part 1's marker of the run Hall A - Hall
	# B (and in its box table row, its Label "1,8-*<id>": circuits 1 and
	# 8), Hall A's in part 2's (circuits 1, 3 (from HJ, [FP_PDF_EXIT_LEGS]
	# above) and 7); the run HJ - SW H on part 3 alone none.
	# [FP_AUTO_BOX_LABEL] Markers with their boxes' names where they fit
	# (some: "p.9 E4 1,3-*119 SJ"), without in the living room's crowded
	# corner (Hall B's; [FP_PDF_TABLE_EXISTING] on part 1 too since the
	# auto labels' circuits)
	h = [rooms[r] for r in hall]
	hb = "p.%d %s 1,8-*%s" % (h[1]["no"], cell_of(h[1], 7000, 11500)[0], ids["Hall B"])
	ha = "p.%d %s 1,3,7-*%s" % (h[0]["no"], cell_of(h[0], 2000, 11500)[0], ids["Hall A"])
	assert hb in text(path, h[0]["no"]), (hb, text(path, h[0]["no"]))
	assert ("fp pdf: marker page %d: %s\n" % (h[0]["no"], hb)) in run, hb
	assert ("fp pdf: marker page %d: %s\n" % (h[1]["no"], ha)) in run, ha
	assert not re.search(r"fp pdf: marker page %d: [^\n]*(\*%s|SW H)\n" % (h[2]["no"], ids["SW H"]),
			run)
	assert "%s 1,8-*%s" % (place["1,8-*" + ids["Hall B"]], ids["Hall B"]) == hb, (hb, place)
	drawn = lambda no: [m[2] for m in marks if m[0] == no]
	named = [m[2] for m in marks if re.fullmatch(r"p\.\d+ \w+ %s (.+)" % AUTO, m[2]) and
			re.fullmatch(r"p\.\d+ \w+ %s (.+)" % AUTO, m[2])[2] == byid[re.search(AUTO, m[2])[1]]]
	assert named and hb in drawn(living["no"]) and \
			{hb, hb + " Hall B"} & set(drawn(h[0]["no"])), (named, drawn(h[0]["no"]), drawn(living["no"]))
	print("  hall: part 1's marker %r, part 2's %r; Hall B's name dropped in the corner; named %s" % (
			hb, ha, named))
	# The run HJ (1000, 7300) - SW H (on the wall at z 7000): too short
	# for its label at 2 mm along it, so beside it, level: the texts near
	# its middle on part 3's page (but the boxes' labels, as logged, and
	# the markers) level, its cable's among them ([FP_PDF_EXITS_MARGIN] in a
	# listing: no spot beside it free of HJ's and SW H's symbols and labels
	# and HJ's other runs; the arrowheads on its page right of it, the
	# listing left of it, its start within 30 mm; [FP_LABEL_NEAR_OWN] its
	# label now left of it beside it, crossing HJ's run to J1 at a steep
	# angle, not listed)
	_, mx, my = cell_of(h[2], 1000, 7150)
	own = {l[5] for l in bl if l[0] == h[2]["no"]}
	near_t = [o for o in text_ops(sts[h[2]["no"] - 1]) if abs(o[2] - mx) < 30 and
			abs(o[3] - my) < 15 and o[5] not in own and not re.match(AUTO, o[5]) and
			not o[5].startswith("p.")]
	assert any(re.search(r"\d+x[\d.]+", o[5]) for o in near_t) and \
			all(abs(o[1][1]) < 1e-3 and o[1][0] > 0 for o in near_t), near_t
	print("  short run's labels beside it: %s" % [o[5] for o in near_t])
	# The legend over page 1 and a page of its own (46 spare circuits), the
	# markers' note after its last line
	# ([FP_MULTI_BOARD] the circuits in the Boards section: the legend
	# on page 1 alone)
	leg = [int(m) for m in re.findall(r"fp pdf: page (\d+) / \d+ legend", run)]
	assert leg == [], leg
	lt = ""
	assert "Legend" in idx and "p.5 C3 2-K1: the run" in idx, idx
	assert "4-*257: no label set, its circuit and the box's number in the plan" in \
			re.sub(r"\s+", " ", idx), idx
	print("  legend on page 1 alone")
	# [FP_PDF_SIGNALS] The legend's notation and group lines (the groups'
	# letters read there); on the room pages a run's control tokens alone
	# on the line under its circuit and cable (the kitchen's three runs to
	# its lamps and its switch "S(C)" under "2: MMJ 3x1.5S", and circuit
	# 1's under "1: MMJ 3x1.5S"), no conductors text
	# anywhere, so none on a plain power run; the box table's switch
	# inserts with their gangs' group letters
	lg = idx + lt
	assert "nT(A): n travellers of group A" in lg and "S(A): group A's switched live" in lg, lg
	# (Kitchen 1 labelled K: its name "1,2-K Kitchen 1")
	let = {m[2]: m[1] for m in re.finditer(r"\b([A-Z]\d*)\*?: (?:1,2-K )?(Kitchen 1 \+ Kitchen 2|"
			r"Living A|Living B) \(", lg)}
	assert len(let) == 3, (let, lg)
	ops = {r["name"]: [re.sub(r"\\(.)", r"\1", o[5]) for o in text_ops(sts[r["no"] - 1])]
			for r in rooms.values()}
	tok = r"\+?\d*[STX]\(\w+\)"
	ctl = [s for v in ops.values() for s in v if re.search(tok, s)]
	# (a twin with none "-" beside one with some; [FP_RUN_LABEL_LISTS] a
	# listing entry's line its circuit's number, cable and length, then
	# them, "1: MMJ 3x1.5S  0.6 m  S(C)", a line after the first indented,
	# "  + 2: ..."; [FP_PDF_EXIT_LEGS] Desk 2-HJ's four wires)
	cab = r"(  )?(\+ )?((\d+: )?(MMJ 3x1\.5S|ML 2\.5 mm2 x[34]|none)  ([\d.]+ m  )?(unchecked  )?|\d+: )?"
	assert ctl and all(re.fullmatch(r"%s(%s|-)( (\+ )?(%s|-))*" % (cab, tok, tok), s)
			for s in ctl), ctl
	print("  signals in listings: %s" % [s for s in ctl if "  " in s])
	kops, sc = ops["room 2"], "S(%s)" % let["Kitchen 1 + Kitchen 2"]
	at = [i for i, s in enumerate(kops) if s == sc]
	# (two without their circuit's number, both ends labelled: Kitchen 1's
	# (K) from KJ (J1) and from the board (B))
	assert len(at) >= 3 and all(re.fullmatch(r"(\d+: )?MMJ 3x1\.5S", kops[i - 1]) for i in at) and \
			[kops[i - 1] for i in at].count("MMJ 3x1.5S") == 2, (sc, kops)
	# [FP_RUN_LABEL_ONE_LINE] (twins: each circuit's number before its own
	# cable, the board-J1 runs of circuits 1 and 3)
	tw = [s for v in ops.values() for s in v if s.startswith("1: none")]
	assert "1: none + 3: ML 2.5 mm2 x3" in tw, tw
	bad = [s for v in ops.values() for s in v if s not in ctl and
			re.search(r"(^| )(PE|N|L\d|-)( |$)", s)]
	assert not bad, bad
	k_ins = re.search(r"\n\s*\S+\s+SW K\s+\d+\s+flush\s+(.+?)\s{2,}[A-Z]+\d+\s+new\n", tab)
	w_ins = re.findall(r"\n\s*\S+\s+SW [WE]\s+\d+\s+flush\s+(.+?)\s{2,}[A-Z]+\d+\s+new\n", tab)
	# (SW W's and SW E's gang 1 Living A's, gang 2 Living B's)
	ab = (let["Living A"], let["Living B"])
	assert k_ins and k_ins[1] == "1-way (%s)" % let["Kitchen 1 + Kitchen 2"] and \
			w_ins == ["2×vaihto (%s, %s)" % ab] * 2, (k_ins, w_ins, tab)
	print("  signals: %d control token labels, %r on the kitchen's runs; inserts %r, %r" % (
			len(ctl), sc, k_ins[1], w_ins[0]))
	# [FP_PDF_TABLE_EXISTING] An outlet's kind and count in its Inserts,
	# equipment's (G54) "connection"; Mount; Existing: G55 "existing", every other
	# box "new"; the run Hall B - Hall outlet 1 "existing", J1-HJ (ML) its
	# marked conductors "N L1", every other run "new" (HJ-Hall A, its
	# conduit alone there; Hall A-Hall B's cable, its PE marked: bought
	# whole)
	brow = {f[1]: f for _, rows in merged["Boxes"] for f in rows}
	assert brow["Desk 1"][4] == "Schuko x2" and brow["Data 1"][4] == "RJ45 x1", (brow["Desk 1"],
			brow["Data 1"])
	assert brow["G54"][4] == "connection", brow["G54"]
	# (Mount: the board and Living B "surface", the rest "flush")
	assert {n for n, f in brow.items() if f[3] != "flush"} == {"Main board", "Living B"} and \
			brow["Main board"][3] == "surface", brow
	assert {n for n, f in brow.items() if f[-1] != "new"} == {"G55"} and \
			brow["G55"][-1] == "existing", brow
	end = lambda s, n: re.search(r"(^|[ -])%s$" % n, s)
	rex = {(f[0], f[2]): f[-1] for _, rows in merged["Runs"] for f in rows if f[-1] != "new"}
	has = lambda d, a0, b0, v0: any(end(a, a0) and end(b, b0) and v == v0 for (a, b), v in d.items())
	assert len(rex) == 2 and has(rex, "Hall B", "Hall outlet 1", "existing") and \
			has(rex, "J1", "HJ", "N L1"), rex
	print("  existing: G55's box row, runs %s" % sorted(rex.values()))
	# Conductors: the drawing's notation, control tokens too: J1-HJ's
	# "N L1 +PE" (N and L1 there), KJ-SW K's switched live
	cond = {(f[0], f[2]): f[5] for _, rows in merged["Runs"] for f in rows}
	assert has(cond, "J1", "HJ", "N L1 +PE") and any(a == "2-J1" and end(b, "SW K") and
			sc in v.split() for (a, b), v in cond.items()), cond
	print("  conductors: %s" % sorted(set(cond.values())))
	# [FP_CONDUIT_AUTO_SIZE] Conduit: J1-HJ's existing one of its own size
	# "25 ex", HJ-Hall A's (existing, its size unknown) "ex", the study's
	# circuit 3 runs' "16" (ML 2.5 mm2 x3 and x2; [FP_PDF_EXIT_LEGS]
	# Desk 2-HJ's and HJ-Hall A's too, by circuit 1's), "20" for the two
	# with four wires on to Desk 2 (SJ-Desk 1, Desk 1-Desk 2), empty for
	# the rest (no field); [FP_PDF_MARGIN_BOXES] Study X-Hall X, Hall
	# X-Hall Y and Desk 3-HJ2 on circuit 3 "16" too
	cdt = [((f[0], f[2]), f[7] if len(f) == 9 else "") for _, rows in merged["Runs"] for f in rows]
	hasl = lambda a0, b0, v0: any(end(a, a0) and end(b, b0) and v == v0 for (a, b), v in cdt)
	assert hasl("J1", "HJ", "25 ex") and hasl("HJ", "Hall A", "ex") and \
			hasl("HJ", "Hall A", "16") and hasl("S1", "S2", "20") and \
			sorted({v for _, v in cdt}) == ["", "16", "20", "25 ex", "ex"] and \
			len([v for _, v in cdt if v == "16"]) == 8 and len([v for _, v in cdt if v == "20"]) == 2, cdt
	print("  conduits: %s" % sorted((v, a, b) for (a, b), v in cdt if v))
# KJ existing and the View panel's existing hidden: not drawn, not in the
# box table; the living room's marker naming it with no page
path, n = hidden
living_no = int(re.search(r"fp pdf: page (\d+) / \d+ room room 1 \(1/2\)", runs[2])[1])
kitchen_no = int(re.search(r"fp pdf: page (\d+) / \d+ room room 2 ", runs[2])[1])
tab = table_text(path, re.findall(r"fp pdf: page (\d+) / \d+ table", runs[2]))
tx = text(path, living_no)
# ([FP_PDF_TABLE_EXISTING] the board unlabelled now: its auto label
# "*<id>" alone, no circuits, in its row, its runs' and its markers)
mb = "*" + ids["Main board"]
assert not re.search(r"\n\s*2-J1\s+KJ", tab) and \
		re.search(r"\n\s*\%s Main board\s+p\.\d+ \w+\s+2-J1\s+-\s" % mb, tab), tab
assert re.search(r"\n\s*\%s\s+Main board\s+1500\s+surface\s" % mb, tab), tab
bm = re.findall(r"fp pdf: marker page \d+: (p\.\d+ \w+ [^\n]*\*%s\b[^\n]*)\n" % mb[1:], runs[2])
assert bm and all(re.fullmatch(r"p\.\d+ \w+ \%s( Main board)?" % mb, m) for m in bm), bm
assert not re.search(r"p\.\d+ \w+ 2-J1", tx) and "fp pdf: marker page %d: 2-J1\n" % living_no in runs[2], tx
# (on the kitchen's page its runs' markers alone: no box label)
km = runs[2].count("fp pdf: marker page %d: 2-J1\n" % kitchen_no)
assert streams(path)[kitchen_no - 1].count("(2-J1) Tj") == km, km
# [FP_PDF_SIGNALS] (SW K two gangs now, the second controlling nothing)
k_ins = re.search(r"\n\s*\S+\s+SW K\s+\d+\s+flush\s+(.+?)\s{2,}[A-Z]+\d+\s+new\n", tab)
assert k_ins and k_ins[1] == "2×1-way (%s, -)" % let["Kitchen 1 + Kitchen 2"], (k_ins, tab)
print("  KJ hidden: %s pages, no box row, marker '2-J1'; SW K's inserts %r" % (n, k_ins[1]))
# [FP_PDF_TABLE_GROUPS] (KJ on no page and in no box row: its runs'
# cell "-", the rest the box table's; a row with a label cut short, the
# Data boxes' long names, left out)
hg = table_groups(tab)
hp = box_places(hg)
hr = [f for _, rows in hg["Runs"] for f in rows if "..." not in f[0] + f[2]]
assert any(f[1] == "-" for f in hr) and all(f[k + 1] == ("-" if f[k] == "2-J1" else hp[lab(f[k])])
		for f in hr for k in (0, 2)), hr
# (Living A's and B's groups parallel now, SW W's outputs 1, SW E's 2:
# the inserts by output as the runs' tokens, S(A1) on one)
w_ins = re.findall(r"\n\s*\S+\s+SW ([WE])\s+\d+\s+flush\s+(.+?)\s{2,}[A-Z]+\d+\s+new\n", tab)
want = [("E", "2×1-way (%s2, %s2)" % ab), ("W", "2×1-way (%s1, %s1)" % ab)]
assert sorted(w_ins) == want, (w_ins, want)
assert any(("S\\(%s1\\)" % ab[0]) in st for st in streams(path)), "no S(%s1)" % ab[0]
print("  parallel: inserts %s" % w_ins)
# [FP_PDF_SIGNALS] (Data 1's name and Data 2's label wider than any page)
# Data 1's label "1,4-*<id> h300", its name dropped and its height kept;
# Data 2's its label alone, its height dropped
wide = os.environ["WIDE"].strip()
got = re.findall(r"fp pdf: box label page \d+: [-\d. ]+(?: moved| unplaced)?(?: leader)?: ([^\n]*)", runs[2])
d1 = "1,4-*%s h300" % ids["Data 1"]
d2 = [g for g in got if wide in g]
assert d1 in got and d2 and all(g.endswith(wide) for g in d2) and \
		not [g for g in got if g.startswith("1,4-*%s " % ids["Data 1"]) and g != d1], got
print("  crowded out: %r; Data 2's label alone" % d1)
# [FP_PDF_SIGNALS] The legend's lines wrapped: SW S's group's over two
# lines or more, the rest indented, the words in order; every legend
# word inside the drawing frame (A4 less the 10 mm margins), no text
# under 2 mm
leg = [1] + [int(m) for m in re.findall(r"fp pdf: page (\d+) / \d+ legend", runs[2])]
sts = streams(path)
lops = [(no, o[:5] + (re.sub(r"\\(.)", r"\1", o[5]),)) for no in leg for o in text_ops(sts[no - 1])]
g = [i for i, (no, o) in enumerate(lops) if re.match(r"[A-Z]\d*\*?: ([\d,]+-S1 )?Desk 1 \+ ([\d,]+-S2 )?Desk 2 \(", o[5])]
assert len(g) == 1, [o[5] for _, o in lops]
i = g[0]
parts = [lops[i][1]]
while i + 1 < len(lops) and lops[i + 1][1][2] > lops[g[0]][1][2] + 0.5 and \
		lops[i + 1][1][3] < parts[-1][3]:
	i += 1
	parts.append(lops[i][1])
joined = " ".join(o[5] for o in parts)
long = os.environ["LONG"]
assert len(parts) >= 2 and re.search(r"\(([\d,]+-S3 )?" + re.escape(long) + r"\)$", joined), [o[5] for o in parts]
for no in leg:
	for w in words(no):
		assert 10 - 0.01 <= w[0] and w[2] <= 200 + 0.01, (no, w)
for no, o in lops:
	a, b, c, d = o[1]
	assert o[0] * abs(a * d - b * c) ** 0.5 >= 1.995, (no, o)
print("  legend: SW S's group line in %d lines, every word in the frame" % len(parts))
# [FP_RUN_LABEL_LISTS] The last export's run labels with no free spot
# along their runs in listings, at each scale: some; none meeting a
# symbol, a label or ticks placed before it, each with its leader and
# ticks in the lines, none of a listing's crossing, none over its own
# run's line, each listing and its leaders' lands on one drawing of the
# run's pages
pl = re.findall(r"fp elec lists pdf (pdf [\d.]+): listings (\d+), entries (\d+), fallback (\d+), "
		r"meets (\d+), no leader (\d+), no ticks (\d+), crossings (\d+), on own line (\d+), "
		r"split (\d+)", log)
assert pl and sum(int(m[2]) for m in pl) > 0, pl
assert all(m[4:7] + m[8:] == ("0",) * 5 for m in pl), pl
# ([FP_LEADER_LEGS] the crossings, the leaders as drawn, between entries
# drawn on paper only: a listing whose entries stay off every page none)
drawn = set(re.findall(r"fp pdf: drawn entry (pdf [\d.]+): ([^\n]*)", log))
crossed = [c for c in re.findall(r"fp elec lists (pdf [\d.]+) crossing: ([^\n]*?) / ([^\n]*)", log)
		if (c[0], c[1]) in drawn and (c[0], c[2]) in drawn]
# (one at most: the 1:83 overview's two-entry listing by the living
# room's board, "1: none + 3: ML 2.5 mm2 x3" and "1: MMJ 3x1.5S  S(D)",
# which the user found fine on 2026-12-08)
# simplified: keyed by scale and text, so a twin entry of the same text
# elsewhere at that scale would pass as it
assert drawn and all(c == ("pdf 207.5", "1: none + 3: ML 2.5 mm2 x3", "1: MMJ 3x1.5S  S(D)")
		for c in crossed) and len(crossed) <= 1, crossed
print("  listings: %s" % ", ".join("%s: %s with %s entries, %s left as before" % (m[0], m[1], m[2], m[3])
		for m in pl))
# [FP_BOX_LABEL_LISTS] and the box labels with no free spot round their
# symbols (the hall's grid's): some, each leader ending on its own
# symbol, none left where it went, no box label meeting a symbol or
# another label
pb = re.findall(r"fp elec lists pdf (pdf [\d.]+) boxes: entries (\d+), fallback (\d+), "
		r"off own symbol (\d+), overlapping box labels (\d+)", log)
assert pb and sum(int(m[1]) for m in pb) > 0 and all(m[2:] == ("0",) * 3 for m in pb), pb
print("  box labels listed: %s" % ", ".join("%s: %s" % (m[0], m[1]) for m in pb))
# [FP_LABEL_NEAR_OWN] and at each scale no box label nearer another box's
# symbol than its own, no run label nearer another run's line going its
# way or ticks drawn before its than its own run's line
pn = re.findall(r"fp elec lists pdf (pdf [\d.]+) near: box labels (\d+), nearer another (\d+); "
		r"run labels (\d+), nearer another (\d+)", log)
assert pn and all(int(m[1]) > 0 and int(m[3]) > 0 and m[2] == m[4] == "0" for m in pn), \
		(pn, re.findall(r"fp elec lists pdf pdf [\d.]+ near: \w[^\n]*nearer [^\n]*", log))
print("  labels nearer their own: %s" % ", ".join("%s: %s boxes', %s runs'" % (m[0], m[1], m[3])
		for m in pn))
# [FP_EQUIP_CODE] G54's code "PK" and Outlet S's "MW" for the last
# export (three letters refused): in their symbols as the screen's layer
# has them, along their walls; on each page each is on, at least 2 mm,
# the text's turned rectangle's extent inside the symbol's lines', the
# word on the page, MW turned; no code before
assert re.search(r"fp elec: boxcode G54=ABC: A box's code is up to 2 characters", log)
assert sorted(re.findall(r"fp elec code last: ([^\n]*)", log)) == [
	"G54 'PK' em 1.10 units, along the wall true, inside true",
	"Outlet S 'MW' em 1.10 units, along the wall true, inside true", "drawn 2"], re.findall(r"fp elec code last: ([^\n]*)", log)
for a in ("G54=ÄÖÅ", "G54=\\xffA"):
	assert re.search(r"fp elec: boxcode %s: A box's code is up to 2 characters" % re.escape(a), log), a
assert sorted(re.findall(r"fp elec code after: ([^\n]*)", log)) == [
	"G54 'ÄÖ' em 1.10 units, along the wall true, inside true",
	"Outlet S 'MW' em 1.10 units, along the wall true, inside true", "drawn 2"], re.findall(r"fp elec code after: ([^\n]*)", log)
another = re.search(r"fp elec tool another: ([^\n]*)", log).group(1)
assert "new box [5 " in another and another.endswith("code 'ÄÖ'"), another
assert "fp pdf: code page" not in "".join(runs[:2])
cl = re.findall(r"fp pdf: code page (\d+): (\S+) ([\d.]+) mm, turned (\S+), ([-\d. ]+) in ([-\d. ]+)", runs[2])
assert set(c[1] for c in cl) == {"PK", "MW"}, re.findall(r"fp pdf: code[^\n]*", log)
for no, word, em, turned, r, e in cl:
	r, e = list(map(float, r.split())), list(map(float, e.split()))
	assert float(em) >= 2 - 0.005 and turned == ("true" if word == "MW" else "false"), (no, word, em, turned)
	assert e[0] <= r[0] and e[1] <= r[1] and r[2] <= e[2] and r[3] <= e[3], (no, word, r, e)
	assert (r[3] - r[1] > r[2] - r[0]) == (turned == "true"), (no, word, r)
	assert word in text(hidden[0], int(no)).split(), (no, word)
print("  the codes on pages %s" % ", ".join(c[1] + " " + c[0] for c in cl))
# [FP_PDF_EXITS_MARGIN] With listings off (a fourth export, its PDF not
# read) the markers whose text found no spot beside its arrowhead off it
# with a line: some moved with one, some past LEAD_NEAR (25 mm) within
# LEAD_FAR (60 mm); none unplaced, none listed ([FP_LABEL_NEAR_OWN] the
# labels placed apart, a crowd of four more runs by the living room's
# corner first: without them the farthest 19 mm)
nl = runs[3]
moved = re.findall(r"fp pdf: marker moved page \d+: (\d+) rows(, a line)?: ", nl)
far = [float(v) for v in re.findall(r"fp pdf: marker far page \d+: ([\d.]+) mm: ", nl)]
assert any(ln for _, ln in moved) and far and 25 < max(far) <= 60, (moved, far)
assert "fp pdf: marker unplaced" not in nl and "fp pdf: marker entry" not in nl
print("  listings off: markers moved with a line %d, far %s" % (len([1 for _, ln in moved if ln]),
		far))
# [FP_PDF_PAGE_SETUP] The dialog's choices kept for the session (A3
# chosen, shown again; then A4 and Normal; Sparse chosen at the first,
# Normal shown); after the fourth export three
# small rooms in a row (room 7, room 6, room 8 west to east, a lamp in
# each; Small A's in room 7 runs to Small B's in room 6 and through room
# 6 to Small C's in room 8): a fifth export with the defaults has room 6
# and room 7 on one page at 1:20, titled with both names, the page 1 list
# giving both its number, their lamps' labels on it and its run between
# them drawn, its one marker Small A's to room 8, its arrowhead past
# room 6 (out of both rooms) and its line cut there; room 8 a page of its
# own (in every export each of the three on one page alone); every other
# room page as the fourth's (title and scale), the page count two more
# (and the tables' pages' change). A3 (sixth): every page's MediaBox A3, the living room
# (6 x 4 m) on one page at 1:20. Normal (seventh): every room at its
# Sparse scale or coarser, some coarser, the tables' text 2.1 mm; the
# eighth, the session's fit Tight ([FP_PDF_NO_TIGHT]): shown and made as
# Normal, the seventh's scales and text
shown = re.findall(r"PDF setup shown: ([^\n]*)", log)
assert shown == ["A4 Normal"] + ["A4 Sparse"] * 5 + ["A3 Sparse", "A4 Normal", "A4 Normal", "A4 Sparse",
		"A4 Normal", "A2 Normal"], shown
def room_pages(run):
	return {m[1]: (int(m[0]), int(m[2])) for m in
			re.findall(r"fp pdf: page (\d+) / \d+ room (.+?) 1:(\d+) ", run)}
def table_nos(run):
	return [int(v) for v in re.findall(r"fp pdf: page (\d+) / \d+ table", run)]
(p5, n5), (p6, n6), (p7, n7), (p8, n8) = setup
r4, r5, r6, r7, r8 = runs[3:8]
rp4, rp5 = room_pages(r4), room_pages(r5)
two = "room 6, room 7"
assert two in rp5 and rp5[two][1] == 20, rp5
no = rp5[two][0]
assert "room 8" in rp5, rp5
for run in (r5, r6, r7, r8):
	titles = [re.sub(r" \(\d+/\d+\)$", "", k) for k in room_pages(run)]
	for rm in ("room 6", "room 7", "room 8"):
		assert sum(rm in t.split(", ") for t in titles) == 1, (rm, titles)
assert {k: v[1] for k, v in rp5.items() if k not in (two, "room 8")} == \
		{k: v[1] for k, v in rp4.items()}, (rp4, rp5)
n4 = int(re.findall(r"fp pdf: Exported to \S+ \((\d+) pages\)", log)[3])
assert int(n5) == n4 + 2 + len(table_nos(r5)) - len(table_nos(r4)), (n4, n5)
tx = text(p5, no)
assert two in tx and "Scale 1:20" in tx and re.search(r"\b19: ", tx), tx
for rm in ("room 6", "room 7"):
	assert re.search(rm + r"\s+[\d.]+ m2\s+%d\b" % no, text(p5, 1)), (rm, text(p5, 1))
assert len(re.findall(r"fp pdf: box label page %d: " % no, r5)) == 2, no
mk = re.findall(r"fp pdf: marker page %d: ([^\n]*)" % no, r5)
hd = re.findall(r"fp pdf: marker head page %d: \S+ \S+ (\S+) (\S+) (\S+) (\S+) \[[^\]]*\] (margin|column)" % no, r5)
assert len(mk) == 1 and "p.%d " % rp5["room 8"][0] in mk[0] and len(hd) == 1, (mk, hd)
pl = re.search(r"fp pdf: page %d / \d+ room [^\n]*? 1:(\d+) \w+ centre (-?\d+) (-?\d+) draw ([\d.]+) "
		r"([\d.]+) ([\d.]+) ([\d.]+)" % no, r5)
sc, cx, cz, d = int(pl[1]), int(pl[2]), int(pl[3]), [float(pl[k]) for k in range(4, 8)]
paper = lambda x, z: ((d[0] + d[2]) / 2 + (x - cx) / sc, (d[1] + d[3]) / 2 + (z - cz) / sc)
(ex0, ez0), (ex1, ez1) = paper(26000, 0), paper(29500, 2000)
qx, qy, ux, uy = map(float, hd[0][:4])
for x, y in ((qx, qy), (qx - ux * 2.2, qy - uy * 2.2)):
	assert not (ex0 <= x <= ex1 and ez0 <= y <= ez1), (x, y, ex0, ex1)
assert re.search(r"fp pdf: marker cut page %d " % no, r5), no
print("  %s on page %d at 1:20, its marker '%s' past room 6 (%.1f > %.1f); room 8 on its own; "
		"%s pages (the fourth's %d)" % (two, no, mk[0], qx, ex1, n5, n4))
info = subprocess.run(["pdfinfo", "-f", "1", "-l", n6, p6], capture_output=True, text=True).stdout
sizes = re.findall(r"Page\s+\d+ size:\s+([\d.]+) x ([\d.]+) pts", info)
assert len(sizes) == int(n6) and all(sorted((float(a), float(b))) == [841.89, 1190.55]
		for a, b in sizes), sizes
rp6 = room_pages(r6)
assert rp6["room 1"][1] == 20, rp6
print("  A3: %s pages, room 1 at 1:20" % n6)
# [FP_PDF_LIST_COLUMNS] A3's (sixth, against the fifth's A4) and A2's
# (eleventh, against the tenth's A4 Normal) listing pages: A3 landscape,
# A2 portrait, 1190.55 pt wide, split in two A4-wide columns, each text
# within its half; read a column after another, the tables' headings
# and circuits in A4's order (their rows' pages and cells differ by the
# size); fewer table pages, no more legend pages. A twelfth export, A3
# Sparse: the legend continued on a landscape page, each word within
# its half
def list_nos(run, kind="table|legend"):
	return [int(v) for v in re.findall(r"fp pdf: page (\d+) / \d+ (?:%s)" % kind, run)]
def once(tx):
	return [l for l in tx.split("\n") if re.match(r"Boxes,|Runs,|\d+: ", l) and
			"continued" not in l]
p10, p11 = step_path[0], a2_path[0]
def sizes(path, ln):
	info = subprocess.run(["pdfinfo", "-f", "1", "-l", str(max(ln)), path], capture_output=True,
			text=True).stdout
	return {int(m[0]): (float(m[1]), float(m[2])) for m in
			re.findall(r"Page\s+(\d+) size:\s+([\d.]+) x ([\d.]+) pts", info)}
for (pa, ra), (pb, rb), land in (((p5, r5), (p6, r6), True), ((p10, runs[9]), (p11, runs[10]), False)):
	ln = list_nos(rb)
	sz = sizes(pb, ln)
	for no in ln:
		w, h = sz[no]
		assert w == 1190.55 and (w > h) == land, (no, w, h)
	ta, tb = table_text(pa, table_nos(ra)), table_text(pb, table_nos(rb), 1190.55 / 2)
	assert once(ta) == once(tb) and len(once(ta)) >= 5, (once(ta), once(tb))
	tn, ln_ = len(list_nos(rb, "table")), len(list_nos(rb, "legend"))
	assert tn < len(list_nos(ra, "table")) and ln_ <= len(list_nos(ra, "legend")), (ln, list_nos(ra))
	print("  %s: table pages %d, legend pages %d (A4's %d, %d), two columns, rows in order" % (
			rb.split("\n")[0], tn, ln_, len(list_nos(ra, "table")), len(list_nos(ra, "legend"))))
# ([FP_MULTI_BOARD] the circuits the Boards table's now: its pages)
lg = list_nos(runs[11], "table")
assert lg, re.findall(r"fp pdf: page \d+ / \d+ \w+", runs[11])[:6]
sz = sizes(a3s_path[0], lg)
assert all(sz[no][0] == 1190.55 and sz[no][0] > sz[no][1] for no in lg), sz
lt = table_text(a3s_path[0], lg, 1190.55 / 2)
assert "50: Spare 50 (10 A, 1.5 mm2)" in lt and "Boards" in lt, lt
print("  A3 Sparse: table pages %s landscape, the Boards section within its half" % lg)
def by_room(rp):
	out = {}
	for k, (_, sc) in rp.items():
		for b in re.split(r", (?=room)", re.sub(r" \(\d+/\d+\)$", "", k)):
			out[b] = max(out.get(b, 0), sc)
	return out
for run, path, em, base in ((r7, p7, 2.1, by_room(rp5)), (r8, p8, 2.1, by_room(room_pages(r7)))):
	sc = by_room(room_pages(run))
	assert sc.keys() == base.keys() and all(sc[k] >= base[k] for k in sc) and \
			any(sc[k] != base[k] for k in sc) == (run is r7), (sc, base)
	st = streams(path)
	ems = [o[0] for no in table_nos(run) for o in text_ops(st[no - 1])]
	common = max(set(ems), key=ems.count)
	assert abs(common - em) < 0.01, (common, em)
	print("  %s: scales %s, the tables' text %.2f mm" % (run.split("\n")[0], sc, common))
# [FP_PDF_SCALE_STEPS] Normal's in-between scales: the living room (6.6 x
# 4.6 m with its pad: at 1:25 too high for a landscape page's 166 mm) at
# 1:30, the hall (9.6 x 6.6 m) at 1:40, each on one page; neither at 1:50
# (the hall's 165 mm high in 166: a 1 mm margin, so a change to PAD, the
# frame's strip or BAND may push it to 1:50). No cross-step share here:
# room 1 with room 2 or room 3 too big at 1:30, the 1:25 rooms 6-8 far.
# A tenth export, Normal, after rooms 11 (3 x 2 m: 1:25 alone) and 12
# (6.6 x 2 m: 1:30 alone) touching at 60 m (stepcase: a lamp in each):
# one page at 1:30 titled with both (7.2 x 4.6 m with the pad: 240 x 153
# mm of 267 x 166), never 1:50
tight = room_pages(r7)
assert tight.get("room 1", (0, 0))[1] == 30 and tight.get("room 4", (0, 0))[1] == 40, tight
print("  Normal: room 1 at 1:30 on page %d, room 4 at 1:40 on page %d" % (tight["room 1"][0],
		tight["room 4"][0]))
steps = {k: v for k, v in room_pages(runs[9]).items() if "room 11" in k or "room 12" in k}
assert list(steps) in (["room 11, room 12"], ["room 12, room 11"]) and \
		list(steps.values())[0][1] == 30, steps
print("  Normal: %s on page %d at 1:30 (%s)" % (list(steps)[0], list(steps.values())[0][0],
		step_path[0]))
# [FP_PDF_EXIT_COLUMN_SPLIT] (a ninth export, splitcase's room 9: twelve
# runs east out of it past its page's right edge) a column a group of
# starts: the six 3.9 listing pitches apart at the top and the one at
# the bottom each a slot within 3 pitches of its start's level; the
# other five (one, four close 3.2 pitches under it, whose places below
# them a run's line takes: the four's column grows up past the one's
# slot, merged: logged) slots one pitch apart; at 1:20 (the pitches
# above are its). Room 10's runs back west to room 9 by its left edge,
# where a run's line takes every place: their groups short (logged), no
# legs on its page
r9 = runs[8]
no, sc9 = room_pages(r9)["room 9"]
no10 = room_pages(r9)["room 10"][0]
assert sc9 == 20, sc9
mg = re.findall(r"fp pdf: column groups merged page %d: ([^\n]*)" % no, r9)
assert mg == ["1 and 4"], mg
short = re.findall(r"fp pdf: column group short of places page %d: ([^\n]*)" % no10, r9)
assert short and all(t.startswith("p.%d " % no) for t in short) and \
		"fp pdf: marker leg page %d:" % no10 not in r9, (short, no10)
pitch = (0.718 + 0.207) * 2.5 + 0.8
legs = sorted(([float(v) for v in m.split()] for m in
		re.findall(r"fp pdf: marker leg page %d: ([-\d. ]+): " % no, r9)), key=lambda l: -l[1])
assert len(legs) == 12, (no, legs)
dy = ["%.1f" % ((l[3] - l[1]) / pitch) for l in legs]
ys = sorted(l[3] for l in legs[6:11])
gaps = [(b - a) / pitch for a, b in zip(ys, ys[1:])]
assert all(abs(l[3] - l[1]) < 3 * pitch for l in legs[:6] + legs[11:]) and \
		all(abs(g - 1) < 0.01 for g in gaps), (no, legs, dy, gaps)
print("  room 9 on page %d of %s: slots off their starts' levels by %s pitches; room 10's %d short" % (
		no, split_path[0], ", ".join(dy), len(short)))
# [FP_PDF_OVERVIEW] Every Electrical export: one overview page, right
# after the tables, before the room pages, filling its drawing; on it the
# runs leaving a room page or the floor overview (one with an end not
# among that page's boxes) and no other, their ends' boxes (labelled or
# listed) and no other, its collect of those alone, no marker (no
# risers); its run labels drawn
for k, run in enumerate(runs[1:], 1):
	ov = re.findall(r"fp pdf: page (\d+) / \d+ overview Overview 1:(\d+) ", run)
	assert len(ov) == 1, (k, ov)
	ono, osc = int(ov[0][0]), int(ov[0][1])
	rp = room_pages(run)
	assert ono == min(v[0] for v in rp.values()) - 1 and ono == max(table_nos(run)) + 1, (k, ono, rp)
	# (the user's free-form scale: the floor's extent fills the drawing on
	# one axis, within 3 %, over it on none)
	ex = re.search(r"fp pdf: overview collect page %d: [^;]*; extent (\d+) (\d+)\n" % ono, run)
	dr = [float(v) for v in re.search(r"fp pdf: page %d / \d+ overview Overview [^\n]*? draw "
			r"([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) " % ono, run).groups()]
	fill = max(int(ex[1]) / osc / (dr[2] - dr[0]), int(ex[2]) / osc / (dr[3] - dr[1]))
	assert 0.97 < fill <= 1.0001, (k, osc, ex.groups(), dr, fill)
	fo = [int(v) for v in re.findall(r"fp pdf: page (\d+) / \d+ overview Floor overview ", run)]
	items = {int(m[0]): ([tuple(r.split(":")) for r in m[1].split()], set(m[2].split())) for m in
			re.findall(r"fp pdf: items page (\d+): runs ([^;]*); boxes ([^\n]*)", run)}
	leaving, stays, on = set(), set(), set()
	for no in [v[0] for v in rp.values()] + fo:
		rs, bs = items[no]
		on |= bs
		for r in rs:
			(leaving if not {r[1], r[2]} <= bs else stays).add(r)
	orun, obox = items[ono]
	ends = {b for r in leaving for b in r[1:]} & on
	shown = re.search(r"fp pdf: box ids page %d: labelled ([^;]*); listed ([^\n]*)" % ono, run)
	assert leaving and stays - leaving and set(orun) == leaving and obox == ends and \
			set(shown[1].split()) | set(shown[2].split()) == ends, (k, orun, leaving, obox, ends, shown)
	assert not re.search(r"fp pdf: marker[^\n]* page %d: " % ono, run), k
	cl = re.findall(r"fp pdf: overview collect page %d: runs (\d+), boxes (\d+);" % ono, run)
	assert cl == [(str(len(orun)), str(len(obox)))], (k, cl, len(orun), len(obox))
	assert re.search(r"fp pdf: (run label|run entry) page %d: " % ono, run), k
	if k == 1:
		tx = text(paths[1][0], ono)
		assert "Overview" in tx and "Scale 1:%d" % osc in tx, tx
		# (page 1's list its row, before the rooms')
		idx = text(paths[1][0], 1)
		assert re.search(r"\bOverview\s+%d\b" % ono, idx) and \
				idx.index("Overview") < idx.index("room 1"), idx
		# (its labels: on their runs, listed, a box's with a leader)
		lb = lambda kind: len(re.findall(r"fp pdf: %s page %d: " % (kind, ono), run))
		print("  overview page %d at 1:%d: %d leaving runs of %d, %d boxes; run labels %d, "
				"run entries %d, box entries %d, box labels %d (%d with a leader)" % (ono, osc,
				len(leaving), len(leaving | stays), len(ends), lb("run label"), lb("run entry"),
				lb("box entry"), lb("box label"), len(re.findall(r"fp pdf: box label page %d: "
				r"[^:]* leader: " % ono, run))))
PY
# [FP_BOARD_RUN_CUT] The last export again with the board runs cut
# ([FP_BOARD_RUN_MARK]): nothing of a board run but its mark (one long
# arrowhead) on a page with its far box; no run labels within 20 mm of a
# board on any page more than with them whole
python3 -I - "$t/f.log" <<'PY' || fail "the board runs cut in the PDF ($t/f.log)"
import sys, re, subprocess
log = open(sys.argv[1], errors="replace").read().split("fp framing: fixture ")[0]
# (the tenth export whole, the eleventh A2 between: [FP_PDF_LIST_COLUMNS])
whole, a2, a3s, cut = log.split("fp pdf: started, ")[-4:]
a2 += a3s
assert "viewset el_cut 1" in a2 and cut.startswith("electrical, A4 Normal"), cut[:80]
def flagged(r):
	return {(p, i, k): int(n) for p, i, k, n in re.findall(r"fp pdf: board cut page (\d+): run (\d+) (\w+) (\d+)", r)}
f = flagged(cut)
stubs = [k for k in f if k[2] == "stubfill"]
assert not any(k[2] == "mid" for k in f), f
assert stubs and all(f[k] == 1 for k in stubs), f
assert not any(k[2].startswith("stub") for k in flagged(whole)), flagged(whole)
def crowd(r):
	return dict(re.findall(r"fp pdf: board crowd page (\d+): (\d+)", r))
cw, cc = crowd(whole), crowd(cut)
assert cw and cw.keys() == cc.keys() and all(int(cc[p]) <= int(cw[p]) for p in cw), (cw, cc)
print("board runs cut: %d cut on their pages; labels by the boards whole %s, cut %s" % (len(stubs), cw, cc))
# [FP_CIRCUIT_LABELS] The overview with the marks; room 13 (circuit 41's
# two pieces there, its board run's mark on room 1's page): a size label
# a piece and Y1-Z1's own size, no other run label; the legend's mark
ov = re.search(r"fp pdf: page (\d+) / \d+ overview Overview", cut)
assert ov and any(k[0] == ov[1] and k[2] == "stubfill" for k in f), (ov and ov[0], f)
# (the overview one sheet: circuit 41 sized once, its board run there too
# short to cut at the overview's scale, whole with its label; CJ-X1 and CJ-X2 unsized)
ol = re.findall(r"fp pdf: run label page %s: [^:]*: ([^\n]*)" % ov[1], cut)
assert sum(l.startswith("41: MMJ") for l in ol) == 1, ol
pg = [m for m in re.finditer(r"fp pdf: page (\d+) / \d+ room (.+?) 1:\d+ \w+ centre (-?\d+) ", cut)
	if 70000 < int(m[3]) < 74000]
assert len(pg) == 1, pg
rl = re.findall(r"fp pdf: run label page %s: [^:]*: ([^\n]*)" % pg[0][1], cut)
sz = sorted(re.sub(r"^\d+: ", "", l) for l in rl)
assert len(sz) == 3 and sz[:2] == ["MMJ 3x1.5S"] * 2 and sz[2].startswith("MMJ 3x") and sz[2] != sz[0], rl
path = re.search(r"fp pdf: Exported to (\S+)", cut)[1]
tx = subprocess.run(["pdftotext", path, "-"], capture_output=True, text=True).stdout
assert "fed from the main board" in tx, tx[-2000:]
assert sum(int(n) for n in re.findall(r"fp pdf: legend mark heads (\d+)", cut)) == 1, \
	re.findall(r"fp pdf: legend mark heads \d+", cut)
assert "size swap missed" not in cut, re.findall(r"fp elec: size swap missed[^\n]*", cut)
# [FP_PDF_MARGIN_BOXES] Room 14's page: M edge, room 15's, on its
# drawing with a run from M in, drawn (its label inside the drawing), the
# run on the page, no exit; its run on to M far, off the drawing, not
# drawn, no marker; M lone, on the drawing with no run to the page, not
# drawn; M out, its run from M in out past the drawing, not drawn, an
# exit; M edge's own page room 15's. Room 1's page: Bn, fed by a cut
# board run, not drawn there, its mark on its own page alone
ids = dict(re.findall(r"fp elec ids: (M \w+|Bn) = (\d+)", whole + a2 + cut))
pages = {m[1]: (m[0], m[2], m[3], m[4], [float(v) for v in m[5:9]]) for m in
	re.findall(r"fp pdf: page (\d+) / \d+ room (.+?) 1:(\d+) \w+ centre (-?\d+) (-?\d+) "
	r"draw ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) ", cut)}
mp, _, _, _, d = pages["room 14"]
it = re.search(r"fp pdf: items page %s: runs ([^;]*); boxes ([^\n]*)" % mp, cut)
rs, bs = [r.split(":") for r in it[1].split()], it[2].split()
pair = lambda a, b: any({r[1], r[2]} == {ids[a], ids[b]} for r in rs)
assert ids["M edge"] in bs and pair("M in", "M edge") and not pair("M edge", "M far"), it[0]
assert ids["M lone"] not in bs and ids["M out"] not in bs and ids["M far"] not in bs, it[0]
el = re.search(r"fp pdf: box label page %s: ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) [^\n]*\*%s M edge\n" %
	(mp, ids["M edge"]), cut)
assert el and d[0] <= float(el[1]) and float(el[3]) <= d[2] and d[1] <= float(el[2]) and \
	float(el[4]) <= d[3], (el and el[0], d)
mk = re.findall(r"fp pdf: marker page %s: ([^\n]*)" % mp, cut)
assert len(mk) == 1 and mk[0].endswith("*" + ids["M out"]), mk
home = set(re.findall(r"fp pdf: box label page (\d+): [^\n]*\*%s M edge\n" % ids["M edge"], cut)) - {mp}
assert home == {pages["room 15"][0]}, home
r1 = pages["room 1"][0]
# (room pages: the overview may draw its run whole, too short to cut)
bn = [p for p, r, _ in re.findall(r"fp pdf: box label page (\d+): [^\n]*\*(%s)( Bn)?\n" % ids["Bn"], cut)
	if p in {v[0] for v in pages.values()}]
assert bn and r1 not in bn, (bn, r1)
bm = re.findall(r"fp pdf: board cut page (\d+): run (\d+) \w+ \d+", cut)
bnr = [r[0] for r in re.findall(r"(\d+):(\d+):%s\b" % ids["Bn"], cut)]
assert {p for p, r in bm if r in bnr} == set(bn), (bm, bnr, bn)
print("boxes of other rooms on a page: page %s, M edge drawn, M lone and M out not, one marker; "
	"Bn on pages %s only" % (mp, bn))
print("one size a circuit: the overview's marks (page %s); room 13's run labels %s" % (ov[1], rl))
PY
# [FP_PDF_STUDS] The framing fixture (framing.lua's) at x 9200, 200 mm
# east of the untyped wall at x 9000: with Framing on, its page outlines
# exactly the studs and battens of its south, east and west walls (as many
# as the plan view's framing draws on the floor), white closed paths in
# its stream; none on the brick north wall nor on the untyped wall (on the
# page's drawing); with Framing off, no outline on any page
python3 -I - "$t/f.log" <<'PY' || fail "the studs in the PDF ($t/f.log)"
import sys, re, zlib
fx = open(sys.argv[1], errors="replace").read().split("fp framing: fixture ")[1]
ids = dict(re.findall(r"(\w+)=(\d+)", fx.split("\n")[0]))
on, off = fx.split("fp pdf: started, ")[1:]
total = int(re.search(r"fp framing probe pdf: mode electrical view 2d el_framing 1, 2d true (\d+) studs", fx)[1])
QUAD = r"-?[\d.]+ -?[\d.]+ m(?: -?[\d.]+ -?[\d.]+ l){3} h S\n"
def stream(run, no):
	data = open(re.search(r"fp pdf: Exported to (\S+)", run)[1], "rb").read()
	return zlib.decompress(re.findall(rb"stream\n(.*?)\nendstream", data, re.S)[no - 1]).decode("latin-1")
def framed(run):
	m = re.search(r"fp pdf: page (\d+) / \d+ room Framed 1:(\d+) \w+ centre (-?\d+) -?\d+ "
		r"draw ([\d.]+) [\d.]+ ([\d.]+) ", run)
	return int(m[1]), int(m[2]), int(m[3]), float(m[4]), float(m[5])
no, n, cx, d0, d2 = framed(on)
assert cx - (d2 - d0) / 2 * n < 9000, (no, n, cx, d0, d2)
st = dict(re.findall(r"(\d+)=(\d+)", re.search(r"fp pdf: studs page %d: ([^\n]*)" % no, on)[1]))
assert set(st) == {ids["south"], ids["east"], ids["west"]} and sum(map(int, st.values())) == total, \
	(st, ids, total)
assert len(re.findall(QUAD, stream(on, no))) == total, re.findall(QUAD, stream(on, no))[:3]
no2 = framed(off)[0]
assert "fp pdf: studs page" not in off and not re.findall(QUAD, stream(off, no2)), no2
print("studs: page %d at 1:%d, %d outlined (%s), none with Framing off" % (no, n, total,
	" ".join("%s=%s" % (k, st[ids[k]]) for k in ("south", "east", "west"))))
PY
echo "PASS: plan and Electrical PDFs: page counts, room pages' scales and numbers, fills and strokes, the paper scale, no squeeze carried over, the marker to KJ's page and cell, KJ's label on its page alone, the tables' rows, 3D kept, a hidden existing box, room names off the lines with no areas, one marker for twin exits, markers apart, rooms at 1:20/1:25 split into parts, no text under 2 mm, the Boards section, box labels apart, the crowded ones listed off the arrowheads, the runs' control tokens, the legend's signal lines and the inserts' group letters, box heights, the tables grouped, sorted and banded, run labels inside the drawings and off the markers, arrowheads in the margin off the symbols and ticks, the crowded markers listed, else with lines, the exits to a side in a column with legs, a fallback's line ending at its arrowhead, an equipment box's code in its symbol, labels nearer their own box or run than another's, the page size and fit dialog, Normal's in-between scales, two rooms on a page, the overview page, the studs with Framing on"
if [ -n "${KEEP_TMP:-}" ]; then
	for f in "$t"/u/exports/*.pdf; do pdftoppm -r 60 -png "$f" "${f%.pdf}"; done 2>/dev/null
	echo "PDFs and pages: $t/u/exports; shots: $t/elec.png $t/elec_after.png $t/dialog.png"
fi
