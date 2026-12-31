extends CanvasLayer
## Bottom UI for Space Station Hotel — Events / People / Schedule /
## Stores / Building tabs.
##
## Owns layout only, like the top bar (ui.gd). It reads state through
## Main's public getters (see SEAM_PATCH.md) and forwards button
## presses to Main's public wrappers. The four tabs:
## - Events: the persistent warnings (no staff to build, blocked
##   repairs), then the scrolling event log, with the Events
##   ON/OFF toggle at the bottom (Matt, 2026-12-20).
## - People: every agent aboard, with stats and need bars, plus the
##   hire/fire buttons (they live here now, not in the top bar).
##   A read-only roster: job priorities moved to the Schedule
##   tab (Matt, 2026-12-14).
## - Schedule: staff shifts (phase 3 step 6) — the station
##   default pattern plus one 24-box timetable per crew member,
##   three states (Sleep / Work / Free) on the reusable
##   TimetableControl, with the member's job-priority buttons
##   right of the timetable (Matt, 2026-12-14: shift pattern and
##   priorities in one place). Greyed rows inherit the station
##   default live; painting a row gives that member their own
##   pattern, Reset returns them to the default. Bots show as a
##   disabled all-Work row (always on shift) with their five
##   priority buttons; for-sale bots get no row. The station
##   default row carries the default priority template
##   (Matt, 2026-12-14): editing it shapes the next hire (or
##   adopted bot) only — existing staff keep their own values,
##   unlike the shift pattern's live inheritance.
## - Building: category tabs down the left, a search box on
##   top, and an icon grid of tool cards — sprite, name and
##   cost (Matt, 2026-12-27; the seven scrolling text columns
##   of 2026-12-15 had outgrown the panel). Locked tools are
##   greyed with their licence named on the card. Search
##   filters across every category; picking a category tab
##   clears it. The selected tool reads on the top bar only;
##   no "Tool:" line here.
## - Stores: tracked resources (meals, drinks, medical, fuel,
##   EVA suits) plus the fuel Chart button, moved down from the
##   top bar (Matt, 2026-12-19). Built in code and inserted
##   before Building, so no scene change.
## process_mode is Always (set in bottom_ui.tscn) so tabs and buttons
## work while paused. Refresh is a pull on a 0.25s Timer, matching
## Main's HUD cadence. Tab cycles tabs (Main forwards the key); every
## button here has focus_mode none so Tab and Space are never stolen
## by a focused button.

var _main: Node = null
# Need icons replace R/H/F letters (Matt, 2026-12-28). NEED_ICONS
const NEED_ICON_REST: Texture2D = preload("res://assets/icons/rest.png")
const NEED_ICON_HUNGER: Texture2D = preload("res://assets/icons/hunger.png")
const NEED_ICON_FUN: Texture2D = preload("res://assets/icons/fun.png")
# Faction icon column on People (Matt, 2026-12-30): icon only,
# faction name is the tooltip. Indexed by Guest.Faction like the
# inspector; -1 (staff/bot/trader/rat/cat) leaves the cell blank.
# Marker PEOPLE_FACTION_COLUMN.
const FACTION_ICONS: Array[Texture2D] = [
	preload("res://assets/icons/icon_fleet.png"),
	preload("res://assets/icons/icon_confederacy.png"),
	preload("res://assets/icons/icon_symber.png"),
	preload("res://assets/icons/icon_tiankong.png"),
	preload("res://assets/icons/icon_raiders.png"),
]
var _timer: Timer
var _log_version := -1  # last log version drawn; -1 forces the first draw
var _people_rows := {}  # agent key String -> Dictionary of row controls
var _headers_built := {}  # section name String -> bool, one per People section
var _schedule_rows := {}  # staff key String -> Dictionary of Schedule-tab row controls
var _schedule_default_row := {}  # the station-default row controls, built once
var _schedule_header_built := false  # priority kind titles above the Schedule rows, built once
var _menu_cards := {}  # tool enum value int -> card Dictionary {button, sub}, built by _build_menu
var _build_category := 0  # selected MENU_CATEGORIES index in the Building tab
var _build_search: LineEdit = null  # Building-tab search box, built by _build_menu
var _category_buttons: Array[Button] = []  # one toggle per category, built by _build_menu
var _meal_default_button: Button = null  # "New hires eat: ..." template control in PeopleActions, built in _wire_actions
var _applicant_row: HBoxContainer = null  # skilled-applicant prompt in the Events tab, built in _wire_actions
var _applicant_label: Label = null
var _applicant_accept: Button = null
var _events_button: Button = null  # Events ON/OFF toggle at the bottom of the Events tab, built in _wire_actions
var _stores_values := {}  # Stores-tab row name -> value Label, built once

## Schedule tab (phase 3 step 6): the three shift states in
## paint order (left press cycles Sleep -> Work -> Free;
## right-drag erase paints Work, the safe default). Colours:
## indigo sleep, green work (the service bars' open green),
## amber free. The labels must match Staff.SCHEDULE_LABELS.
const TIMETABLE_SCENE := "res://src/ui/timetable_control.tscn"
const SCHEDULE_STATE_COLORS: Array[Color] = [Color(0.25, 0.30, 0.65), Color(0.35, 0.75, 0.40), Color(0.90, 0.65, 0.25)]
const SCHEDULE_STATE_LABELS: Array[String] = ["Sleep", "Work", "Free"]
const SCHEDULE_WORK_STATE := 1  # erase state + bot rows; Staff.ScheduleState.WORK
const SCHEDULE_DEFAULT_KEY := "__station_default__"
const COL_SCHEDULE_NAME := 230

## People-tab column widths (RimWorld-style tables, Matt,
## 2026-12-09): the header rows and the staff/bot rows share
## these fixed widths, so the titles line up with the values
## below. Only the thought column is flexible (expand-fill). The
## group labels span their columns: their width is the cells
## plus the separations between them, so the total fixed width —
## and the thought column's width — matches the data rows
## exactly. A bot's power cell spans the three need bars, so bot
## rows line up with staff rows. (Job priorities live on the
## Schedule tab now; COL_PRIO sizes those buttons and their
## kind titles there, a bot's five buttons sitting in the human
## kind order with spacers for the kinds it cannot do.)
const ROW_SEP := 8
const COL_NAME := 180
const COL_FACTION := 52  # faction icon only (20px, centred); header spells Faction
const COL_HP := 78
const COL_NEED := 72
const COL_SAT := 60
const COL_WALLET := 130
const COL_STAY := 100
const COL_TYPE := 175
const COL_WEAPON := 85
const COL_SKILL := 48
const COL_TRAIT := 100
# Guests carry up to two personalities (Matt, 2026-12-17), so
# their trait column is wider than staff's single trait and sits
# left of Type: "Light Sleeper, High roller" fits without
# crowding Thought. Type narrows to fund it; the longest type
# ("Overnight traveller · VIP") still fits.
const COL_TRAIT_GUEST := 200
const COL_PRIO := 48
const COL_FIRE := 55
const COL_MEAL := 78  # preferred meal tier button (Matt, 2026-12-15), before Fire; bots show a dash
const COL_NEEDS_GROUP := COL_NEED * 3 + ROW_SEP * 2
const COL_SKILLS_GROUP := COL_SKILL * 6 + ROW_SEP * 5
const COL_PRIOS_GROUP := COL_PRIO * 8 + ROW_SEP * 7
const COL_POWER := COL_NEED * 3 + ROW_SEP * 2
## Skill columns: [key in the "skills" record, header label].
const SKILL_COLUMNS: Array = [
	["Soc", "Social"], ["Bld", "Build"], ["Rep", "Repair"],
	["Cook", "Cook"], ["Cln", "Clean"], ["Cmb", "Combat"],
]
## Longest job/type label shown in its column before it is cut
## off (the full text is the tooltip).
const TYPE_COLUMN_CHARS := 27

# [tool enum value, button label, hotkey hint] — order matches the old
# top-bar build menu. Costs come from Main at runtime (tool_cost_for),
# never from a copied table, so prices can't drift. Only the four
# basic tools have hotkeys (Matt, 2026-12-09): 1 floor, 2 wall,
# 3 door, 4 staff door. A "-" hint means the tool has no hotkey
# and is picked from this menu only. The floor/wall variant paints
# sit with FLOOR/WALL: this menu is the one building menu, tile
# tools included.
const MENU_TOOLS: Array = [
	[StationView.Tool.FLOOR, "Floor", "1"],
	[StationView.Tool.WALL, "Wall", "2"],
	[StationView.Tool.CHECKERED_FLOOR, "Checkered floor", "-"],
	[StationView.Tool.CARPETED_FLOOR, "Carpeted floor", "-"],
	[StationView.Tool.CASINO_FLOOR, "Casino floor", "-"],
	[StationView.Tool.LAMINATED_FLOOR, "Laminated floor", "-"],
	[StationView.Tool.REINFORCED_FLOOR, "Reinforced floor", "-"],
	[StationView.Tool.POLISHED_WALL, "Polished wall", "-"],
	[StationView.Tool.DOOR, "Door", "3"],
	[StationView.Tool.STAFF_DOOR, "Staff door", "4"],
	[StationView.Tool.LIFE_SUPPORT, "Life support", "-"],
	[StationView.Tool.LIFE_SUPPORT_MK_II, "Life support Mk II", "-"],
	[StationView.Tool.BED, "Bed", "-"],
	[StationView.Tool.CREW_BUNK, "Crew bunk", "-"],
	[StationView.Tool.DOUBLE_BED, "Double bed", "-"],
	[StationView.Tool.NIGHTSTAND, "Nightstand", "-"],
	[StationView.Tool.LAMP, "Lamp", "-"],
	[StationView.Tool.WALL_LIGHT, "Wall light", "-"],
	[StationView.Tool.ROOM_PHONE, "Room phone", "-"],
	[StationView.Tool.DRESSER, "Dresser", "-"],
	[StationView.Tool.BASIC_TABLE, "Basic Table", "-"],
	[StationView.Tool.ELEGANT_TABLE, "Elegant table", "-"],
	[StationView.Tool.LARGE_TABLE, "Large table", "-"],
	[StationView.Tool.HOLOVISION, "Holovision", "-"],
	[StationView.Tool.SABACC, "Sabacc", "-"],
	[StationView.Tool.HOLO_CHESS, "Holo-chess", "-"],
	[StationView.Tool.TELESCOPE, "Telescope", "-"],
	[StationView.Tool.REC_CONSOLE, "Rec console", "-"],
	[StationView.Tool.SUIT_RACK, "Spacesuit Rack", "-"],
	[StationView.Tool.BAR, "Bar", "-"],
	[StationView.Tool.BEER_FRIDGE, "Beer fridge", "-"],
	[StationView.Tool.BARSTOOL, "Barstool", "-"],
	[StationView.Tool.WINE_RACK, "Wine rack", "-"],
	[StationView.Tool.LIQUOR_SHELF, "Liquor shelf", "-"],
	[StationView.Tool.JUKEBOX, "Jukebox", "-"],
	[StationView.Tool.GENERATOR, "Generator", "-"],
	[StationView.Tool.KITCHEN, "Kitchen", "-"],
	[StationView.Tool.GOURMET_KITCHEN, "Gourmet kitchen", "-"],
	[StationView.Tool.REFRIGERATOR, "Refrigerator", "-"],
	[StationView.Tool.VENDING, "Vending", "-"],
	[StationView.Tool.WINDOW, "Window", "-"],
	[StationView.Tool.REINFORCED_WINDOW, "Reinforced window", "-"],
	[StationView.Tool.VENT, "Vent", "-"],
	[StationView.Tool.MEDICAL_BED, "Medical bed", "-"],
	[StationView.Tool.MEDICAL_VENDING, "Med. supplies", "-"],
	[StationView.Tool.TOILET, "Toilet", "-"],
	[StationView.Tool.SHOWER, "Shower", "-"],
	[StationView.Tool.CHAIR, "Chair", "-"],
	[StationView.Tool.ELEGANT_CHAIR, "Elegant chair", "-"],
	[StationView.Tool.SOFA, "Sofa", "-"],
	[StationView.Tool.BOOTH, "Booth", "-"],
	[StationView.Tool.REACTOR, "Reactor", "-"],
	[StationView.Tool.PLANT, "Plant", "-"],
	[StationView.Tool.FERN, "Fern", "-"],
	[StationView.Tool.FOUNTAIN, "Fountain", "-"],
	[StationView.Tool.FUEL_PUMP, "Fuel pump", "-"],
	[StationView.Tool.FUEL_TANK, "Fuel tank", "-"],
	[StationView.Tool.LARGE_FUEL_TANK, "Large fuel tank", "-"],
	[StationView.Tool.VERY_LARGE_FUEL_TANK, "Very large fuel tank", "-"],
	[StationView.Tool.TRASHCAN, "Trashcan", "-"],
	[StationView.Tool.COFFEE, "Coffee machine", "-"],
	[StationView.Tool.POSTER, "Poster", "-"],
	[StationView.Tool.BARSIGN, "Bar sign", "-"],
	[StationView.Tool.CLOCK, "Wall clock", "-"],
	[StationView.Tool.CAT_BED, "Cat bed", "-"],
	[StationView.Tool.MOUSETRAP, "Mousetrap", "-"],
	[StationView.Tool.CAT_TOY, "Cat toy", "-"],
	[StationView.Tool.CRYOPOD, "Cryopod", "-"],
	[StationView.Tool.CANDLE, "Candle", "-"],
	[StationView.Tool.NUTS, "Nut bowl", "-"],
]

# Building-tab categories (Matt, 2026-12-15): [header, tools in
# display order]. Every MENU_TOOLS tool appears in exactly one
# category (sim_building_tab.py checks this against the Tool
# enum, NONE excluded). Ambiguous placements: barstool in
# Extras with the other chairs (Matt, 2026-12-15); medical bed /
# med. supplies in their own Medical category (Matt, same day);
# rec console in Recreation (it fills recreation; the crew bunk
# is the Rest item); booth in Dining with the tables (it is
# dining seating); nightstand/dresser/room phone in Extras
# (hotel-room dressing, not rest itself); telescope in
# Recreation (gaming set).
const MENU_CATEGORIES: Array = [
	["Structure", [
		StationView.Tool.FLOOR, StationView.Tool.WALL,
		StationView.Tool.DOOR, StationView.Tool.STAFF_DOOR,
		StationView.Tool.WINDOW, StationView.Tool.REINFORCED_WINDOW,
		StationView.Tool.POLISHED_WALL,
		StationView.Tool.CHECKERED_FLOOR, StationView.Tool.CARPETED_FLOOR,
		StationView.Tool.CASINO_FLOOR, StationView.Tool.LAMINATED_FLOOR,
		StationView.Tool.REINFORCED_FLOOR,
	]],
	["Mechanics", [
		StationView.Tool.LIFE_SUPPORT, StationView.Tool.LIFE_SUPPORT_MK_II,
		StationView.Tool.GENERATOR, StationView.Tool.REACTOR,
		StationView.Tool.VENT, StationView.Tool.SUIT_RACK,
		StationView.Tool.FUEL_PUMP, StationView.Tool.FUEL_TANK,
		StationView.Tool.LARGE_FUEL_TANK, StationView.Tool.VERY_LARGE_FUEL_TANK,
	]],
	["Dining", [
		StationView.Tool.BASIC_TABLE, StationView.Tool.LARGE_TABLE,
		StationView.Tool.ELEGANT_TABLE, StationView.Tool.BOOTH,
		StationView.Tool.KITCHEN, StationView.Tool.GOURMET_KITCHEN,
		StationView.Tool.REFRIGERATOR, StationView.Tool.VENDING, StationView.Tool.COFFEE, StationView.Tool.CANDLE,
	]],
	["Recreation", [
		StationView.Tool.HOLO_CHESS, StationView.Tool.HOLOVISION,
		StationView.Tool.SABACC, StationView.Tool.TELESCOPE,
		StationView.Tool.REC_CONSOLE, StationView.Tool.BAR,
		StationView.Tool.BEER_FRIDGE, StationView.Tool.WINE_RACK,
		StationView.Tool.LIQUOR_SHELF,
		StationView.Tool.JUKEBOX, StationView.Tool.NUTS,
	]],
	["Rest", [
		StationView.Tool.BED, StationView.Tool.DOUBLE_BED,
		StationView.Tool.CREW_BUNK,
	]],
	["Medical", [
		StationView.Tool.MEDICAL_BED, StationView.Tool.MEDICAL_VENDING, StationView.Tool.CRYOPOD,
	]],
	["Furnishings", [  # was "Extras" — renamed with the licence merge (Matt, 2026-12-31) so the word means one thing
		StationView.Tool.CHAIR, StationView.Tool.ELEGANT_CHAIR,
		StationView.Tool.SOFA, StationView.Tool.BARSTOOL,
		StationView.Tool.LAMP, StationView.Tool.WALL_LIGHT,
		StationView.Tool.NIGHTSTAND, StationView.Tool.DRESSER,
		StationView.Tool.ROOM_PHONE, StationView.Tool.PLANT,
		StationView.Tool.FERN, StationView.Tool.FOUNTAIN,
		StationView.Tool.TOILET, StationView.Tool.SHOWER,
		StationView.Tool.TRASHCAN,
		StationView.Tool.POSTER, StationView.Tool.BARSIGN, StationView.Tool.CLOCK,
		StationView.Tool.CAT_BED, StationView.Tool.MOUSETRAP, StationView.Tool.CAT_TOY,
	]],
]



## Building-tab layout knobs (Matt, 2026-12-27): tune these
## against the 280px bottom panel. Category tabs stack down
## the left; cards flow in the grid right of them under the
## search box. Card height = icon + two name lines + cost
## line + padding; two rows show without scrolling.
const BUILD_CATEGORY_W := 128
const BUILD_CARD_W := 108
const BUILD_CARD_H := 104
const BUILD_CARD_ICON := 40
const BUILD_SEARCH_H := 30

func bind(main: Node) -> void:
	_main = main
	_build_stores_tab()
	_build_menu()
	_wire_actions()
	refresh()


func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = 0.25
	_timer.ignore_time_scale = true  # UI refresh is real-time at any game speed
	_timer.autostart = true
	_timer.timeout.connect(refresh)
	add_child(_timer)


func cycle_tab(dir: int) -> void:
	var tabs: TabContainer = %BottomTabs
	var count := tabs.get_tab_count()
	if count == 0:
		return
	tabs.current_tab = (tabs.current_tab + dir + count) % count
	if _build_search != null and _build_search.has_focus():
		_build_search.release_focus()  # game keys belong to the game again


func refresh() -> void:
	if _main == null:
		return
	_refresh_events()
	_refresh_people()
	_refresh_schedule()
	_refresh_stores()
	_refresh_building()


func _refresh_events() -> void:
	if _events_button != null:
		_events_button.text = "Events: %s" % ("ON" if _main.get_events_enabled() else "OFF")
	# Skilled applicant prompt (events build): visible only
	# while a candidate waits; Accept greys out when the
	# station cannot afford the 100cr.
	if _applicant_row != null:
		var applicant: Dictionary = _main.get_applicant()
		_applicant_row.visible = not applicant.is_empty()
		if not applicant.is_empty():
			_applicant_label.text = "Skilled applicant: %s (%s) — joins for %dcr, waits %ds" % [String(applicant["name"]), String(applicant["skills"]), int(applicant["cost"]), int(applicant["seconds_left"])]
			_applicant_accept.text = "Accept (%dcr)" % int(applicant["cost"])
			_applicant_accept.disabled = not bool(applicant["affordable"])
	var warnings: String = _main.get_warnings()
	%WarningsLabel.text = warnings
	%WarningsLabel.visible = not warnings.is_empty()
	# Rebuild the log text only when Main says it changed: rebuilding
	# every 0.25s would yank the scroll position back to the bottom
	# while the player is reading older lines.
	var version: int = _main.get_log_version()
	if version != _log_version:
		_log_version = version
		var lines: Array = _main.get_log_lines()
		%EventLog.text = "\n".join(lines)


func _refresh_people() -> void:
	var people: Array = _main.get_people()
	_build_headers()
	var seen := {}
	var counts := {"guest": 0, "staff": 0, "bot": 0, "raider": 0, "rat": 0, "cat": 0, "trader": 0}
	for p in people:
		var d: Dictionary = p
		var key: String = d["key"]
		seen[key] = true
		counts[d["kind"]] = int(counts[d["kind"]]) + 1
		var row: Dictionary = _people_rows.get(key, {})
		if row.is_empty():
			row = _make_person_row(d)
			_people_rows[key] = row
		_update_person_row(row, d)
	for key in _people_rows.keys():
		if not seen.has(key):
			var old: Dictionary = _people_rows[key]
			(old["root"] as Control).queue_free()
			_people_rows.erase(key)
	# Empty sections hide, so the list is just the agents aboard.
	%GuestsHeader.visible = int(counts["guest"]) > 0
	%GuestsRows.visible = int(counts["guest"]) > 0
	var staff_total: int = int(counts["staff"]) + int(counts["bot"])
	%StaffHeader.visible = staff_total > 0
	%StaffRows.visible = staff_total > 0
	%RaidersHeader.visible = int(counts["raider"]) > 0
	%RaidersRows.visible = int(counts["raider"]) > 0
	%RatsHeader.visible = int(counts["rat"]) > 0
	%RatsRows.visible = int(counts["rat"]) > 0
	%CatsHeader.visible = int(counts["cat"]) > 0
	%CatsRows.visible = int(counts["cat"]) > 0
	%TradersHeader.visible = int(counts["trader"]) > 0
	%TradersRows.visible = int(counts["trader"]) > 0
	%HireButton.text = "Hire staff 50cr (%d)" % _main.get_human_staff_count()  # no staff cap (Matt 2026-12-16): count only, no /max
	if _meal_default_button != null:
		# Explicit String: _main is typed Node, custom getters
		# return Variant and := cannot infer.
		var meal_label: String = _main.get_default_meal_tier_label()
		_meal_default_button.text = "New hires eat: %s" % meal_label


func _refresh_building() -> void:
	# No selected-tool line here: the top bar already shows it
	# (Matt, 2026-12-15). Cards pick up their cost once Main is
	# bound, so the menu shows prices without duplicating the
	# cost tables. Cards are reached through _menu_cards by
	# tool, not by child index.
	for i in MENU_TOOLS.size():
		var tool: int = MENU_TOOLS[i][0]
		# Explicit int: _main is typed Node, and Main's custom
		# getters are not on Node's interface, so the call returns
		# Variant and := cannot infer the type (parse error).
		var cost: int = _main.tool_cost_for(tool)
		var label: String = MENU_TOOLS[i][1]
		var key: String = MENU_TOOLS[i][2]
		var card: Dictionary = _menu_cards.get(tool, {})
		if card.is_empty():
			continue
		var button: Button = card["button"]
		var sub: Label = card["sub"]
		# A locked tool (its tier licence is not yet owned) is
		# greyed out and its card names the licence instead of
		# the build cost; the tooltip adds the licence price.
		# The lock itself is enforced in the view's set_tool, so
		# a locked card is display only; the check here just
		# keeps the menu honest.
		var locked: bool = _main.is_tool_locked(tool)
		button.disabled = locked
		button.modulate = Color(0.55, 0.55, 0.55, 0.8) if locked else Color.WHITE
		if locked:
			var licence: String = _main.get_tier_label_for_tool(tool)
			sub.text = licence
			button.tooltip_text = "Locked — buy %s from a trader (%dcr)" % [licence, _main.get_licence_price_for_tool(tool)]
		else:
			sub.text = "%dcr" % cost if cost > 0 else ""
			button.tooltip_text = _tool_button_tooltip(label, key)


# --- Stores tab ------------------------------------------------------------
# Tracked resources moved off the top bar (Matt, 2026-12-19),
# EVA suits added. Code-built tab inserted before Building so
# bottom_ui.tscn is untouched; Tab cycling picks it up from
# the TabContainer count automatically.

const STORES_ROWS := ["MEALS", "DRINKS", "MEDICAL", "FUEL", "EVA SUITS"]


func _build_stores_tab() -> void:
	if not _stores_values.is_empty():
		return
	var tabs: TabContainer = %BottomTabs
	var page := VBoxContainer.new()
	page.name = "Stores"
	for row_name in STORES_ROWS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		var caption := Label.new()
		caption.text = row_name
		caption.custom_minimum_size.x = 110
		row.add_child(caption)
		var value := Label.new()
		row.add_child(value)
		_stores_values[row_name] = value
		page.add_child(row)
		if row_name == "FUEL":
			var chart_button := Button.new()
			chart_button.text = "Chart"
			chart_button.focus_mode = Control.FOCUS_NONE
			chart_button.pressed.connect(_on_fuel_chart_button)
			row.add_child(chart_button)
	tabs.add_child(page)
	# Before Building (the last scene tab): Events / People /
	# Schedule / Stores / Building.
	tabs.move_child(page, tabs.get_tab_count() - 2)


func _on_fuel_chart_button() -> void:
	if _main != null:
		_main.toggle_fuel_chart()


func _refresh_stores() -> void:
	if _stores_values.is_empty():
		return
	var stores: Dictionary = _main.get_store_counts()
	(_stores_values["MEALS"] as Label).text = "kitchen %d · gourmet %d · vending %d" % [
		int(stores["kitchen"]), int(stores["gourmet"]), int(stores["vending"])]
	(_stores_values["DRINKS"] as Label).text = "beer %d · wine %d · liquor %d" % [
		int(stores["beer"]), int(stores["wine"]), int(stores["liquor"])]
	(_stores_values["MEDICAL"] as Label).text = "%d" % int(stores["medical"])
	var fuel_avg := int(stores.get("fuel_avg_cost", -1))
	(_stores_values["FUEL"] as Label).text = "%d / %d · sell %dcr · avg %s" % [int(stores.get("fuel", 0)), int(stores.get("fuel_capacity", 0)), int(stores.get("fuel_sell_price", 0)), ("%dcr" % fuel_avg) if fuel_avg >= 0 else "—"]
	(_stores_values["EVA SUITS"] as Label).text = "%d free / %d total" % [
		int(stores.get("suits_free", 0)), int(stores.get("suits_total", 0))]


# --- Schedule tab ----------------------------------------------------------
#
# One row per crew member plus the station-default row on top,
# built once and updated in place like the People rows: rows are
# keyed by the staff key from get_staff_schedule_rows(), created
# when a member joins the crew and freed when they leave or die
# (a member walking out keeps their row until they are gone).
# Inherited rows are greyed (TimetableControl.dimmed), painting
# one creates that member's override; the default row is always
# bright and editing it re-shifts every inheriting member live.
# Rows are never created or freed mid-drag, so a paint is never
# interrupted by the 0.25s poll or a Main refresh.

func _refresh_schedule() -> void:
	var hour: int = _main.get_current_hour()
	%ScheduleInfo.text = "Staff shifts — drag to paint Sleep → Work → Free, right-drag paints Work. Greyed rows follow the station default; painting a row gives that member their own schedule. Job priorities sit right of each timetable: left-click up, right-click down (0 never, 5 trumps). The station default row's priorities are the template new hires start with; existing staff keep their own. Now %02d:00." % hour
	_build_schedule_header()
	if _schedule_default_row.is_empty():
		_schedule_default_row = _make_schedule_row(SCHEDULE_DEFAULT_KEY, true)
	# Explicit Array: _main is typed Node, so the call returns
	# Variant and := cannot infer the type (parse error).
	var rows: Array = _main.get_staff_schedule_rows()
	if not _any_schedule_painting():
		var seen := {}
		for r in rows:
			var d: Dictionary = r
			var key: String = d["key"]
			seen[key] = true
			if not _schedule_rows.has(key):
				_schedule_rows[key] = _make_schedule_row(key, false, bool(d["is_bot"]))
		for key in _schedule_rows.keys():
			if not seen.has(key):
				var old: Dictionary = _schedule_rows[key]
				(old["root"] as Control).queue_free()
				_schedule_rows.erase(key)
	# Explicit PackedInt32Array: same Variant reason as above.
	var default_values: PackedInt32Array = _main.get_staff_schedule_default()
	_update_schedule_row(_schedule_default_row, "Station default", default_values, false, hour, "new hires inherit this")
	# Explicit Dictionary: _main is typed Node, so the call
	# returns Variant and := cannot infer the type.
	var default_prios: Dictionary = _main.get_default_job_priorities()
	_update_prio_buttons(_schedule_default_row, {"priorities": default_prios})
	for r in rows:
		var d: Dictionary = r
		var key: String = d["key"]
		if not _schedule_rows.has(key):
			continue  # joined mid-drag; the row builds on paint_finished
		var row: Dictionary = _schedule_rows[key]
		var values: PackedInt32Array = d["values"]
		var note := ""
		if bool(d["is_bot"]):
			note = "bot — always on shift"
		elif bool(d["has_override"]):
			note = "own schedule"
		else:
			note = "station default"
		if bool(d["leaving"]):
			note += " · leaving"
		_update_schedule_row(row, String(d["name"]), values, bool(d["is_bot"]), hour, "%s now · %s" % [String(d["state_label"]), note])
		_update_prio_buttons(row, d)
		(row["reset"] as Button).disabled = bool(d["is_bot"]) or not bool(d["has_override"])
		(row["bar"] as TimetableControl).set_dimmed(not bool(d["is_bot"]) and not bool(d["has_override"]))


func _any_schedule_painting() -> bool:
	if not _schedule_default_row.is_empty():
		var default_bar: TimetableControl = _schedule_default_row["bar"]
		if default_bar.is_painting():
			return true
	for key in _schedule_rows.keys():
		var row: Dictionary = _schedule_rows[key]
		var bar: TimetableControl = row["bar"]
		if bar.is_painting():
			return true
	return false


## The priority kind titles above the Schedule rows, built
## once, before the station-default row: spacers over the name
## and timetable columns, then one centred title per kind over
## the priority buttons, so the buttons can show just the
## value like they did on the People tab.
func _build_schedule_header() -> void:
	if _schedule_header_built or _main == null:
		return
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", ROW_SEP)
	(%ScheduleRows as VBoxContainer).add_child(header)
	header.add_child(_header_spacer(COL_SCHEDULE_NAME))
	header.add_child(_header_spacer(int(TimetableControl.HOURS * TimetableControl.BOX_W)))
	# Explicit Array: _main is typed Node, so the call returns
	# Variant and := cannot infer the type (parse error).
	var kinds: Array = _main.job_priority_kinds(false)
	for k in kinds:
		header.add_child(_header_label(_main.job_priority_label(String(k)), COL_PRIO, true))
	_schedule_header_built = true


## One Schedule row: name/state label, the 24-box bar, the
## job-priority buttons, Reset. The default row's buttons edit
## the station default template (all eight kinds; new hires
## copy it, existing staff are untouched) and its Reset
## restores Skipper's pattern and the starting template; a
## member row's Reset clears their schedule override back to
## the default. Priority buttons sit in the human kind order,
## with spacers for the kinds a bot cannot do, so bot rows
## line up with staff rows and the header.
func _make_schedule_row(key: String, is_default: bool, is_bot: bool = false) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", ROW_SEP)
	(%ScheduleRows as VBoxContainer).add_child(row)
	var name_label := Label.new()
	name_label.custom_minimum_size = Vector2(COL_SCHEDULE_NAME, 0)
	name_label.add_theme_font_size_override("font_size", 14)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(name_label)
	var scene := load(TIMETABLE_SCENE) as PackedScene
	var bar := scene.instantiate() as TimetableControl
	bar.set_states(SCHEDULE_STATE_COLORS, SCHEDULE_STATE_LABELS)
	bar.erase_state = SCHEDULE_WORK_STATE
	bar.values_changed.connect(_on_schedule_values_changed.bind(key))
	bar.paint_finished.connect(refresh)
	row.add_child(bar)
	var prios := {}
	# Explicit Array: _main is typed Node, so the call returns
	# Variant and := cannot infer the type (parse error).
	var all_kinds: Array = _main.job_priority_kinds(false)
	var my_kinds: Array = _main.job_priority_kinds(is_bot)
	for k in all_kinds:
		var kstr: String = String(k)
		if kstr in my_kinds:
			var pb := Button.new()
			pb.custom_minimum_size = Vector2(COL_PRIO, 0)
			pb.focus_mode = Control.FOCUS_NONE
			pb.add_theme_font_size_override("font_size", 13)
			pb.tooltip_text = ("Default %s priority for new hires (left-click up, right-click down)" if is_default else "%s priority (left-click up, right-click down)") % _main.job_priority_label(kstr)
			pb.pressed.connect(_on_prio_button.bind(key, kstr))
			pb.gui_input.connect(_on_prio_button_gui_input.bind(key, kstr))
			row.add_child(pb)
			prios[kstr] = pb
		else:
			row.add_child(_header_spacer(COL_PRIO))
	var reset := Button.new()
	reset.text = "Reset"
	reset.focus_mode = Control.FOCUS_NONE
	reset.tooltip_text = "Back to the starting pattern (sleep 0–8, work 8–20, free 20–24) and default priorities (fight 5, fix 4, rest 3)" if is_default else "Clear this member's schedule, back to the station default"
	reset.pressed.connect(_on_schedule_reset.bind(key))
	row.add_child(reset)
	return {"root": row, "name": name_label, "bar": bar, "prios": prios, "reset": reset}


## Priority buttons: just the value — the kind is the title in
## the header above the Schedule rows. Colour follows the
## value (RimWorld-style: green is highest, dark is never).
func _update_prio_buttons(row: Dictionary, d: Dictionary) -> void:
	if not row.has("prios"):
		return
	var prios: Dictionary = row["prios"]
	var pd: Dictionary = d.get("priorities", {})
	for k in prios.keys():
		var pb: Button = prios[k]
		var v: int = int(pd.get(k, 0))
		pb.text = "%d" % v
		pb.add_theme_color_override("font_color", _prio_color(v))


## Push the live model into one existing row: label, values,
## current-hour marker. set_values is silent, so refreshing a
## bar never hears itself back as an edit — safe mid-drag.
func _update_schedule_row(row: Dictionary, name_text: String, values: PackedInt32Array, is_bot: bool, hour: int, note: String) -> void:
	(row["name"] as Label).text = "%s\n%s" % [name_text, note]
	var bar: TimetableControl = row["bar"]
	bar.set_values(values)
	bar.set_current_hour(hour)
	bar.editable = not is_bot
	bar.tooltip_text = "Bot: always on shift, no schedule" if is_bot else "%s: drag to paint Sleep → Work → Free, right-drag paints Work" % name_text


func _on_schedule_values_changed(values: PackedInt32Array, key: String) -> void:
	if _main == null:
		return
	if key == SCHEDULE_DEFAULT_KEY:
		_main.set_staff_schedule_default(values)
	else:
		_main.set_staff_schedule(key, values)


func _on_schedule_reset(key: String) -> void:
	if _main == null:
		return
	if key == SCHEDULE_DEFAULT_KEY:
		_main.reset_staff_schedule_default()
		_main.reset_default_job_priorities()
	else:
		_main.reset_staff_schedule(key)


# Building-menu card name: the hotkey hint shows only when the
# tool has one — a card without a hotkey shows just the label
# (Matt, 2026-12-09: no "[-]" on the menu). The "-" hint is
# still the stored value in MENU_TOOLS; it is just not
# displayed. Cost (or the locking licence) is the card's
# second line, filled by _refresh_building.
func _tool_card_name(label: String, key: String) -> String:
	return "%s [%s]" % [label, key] if key != "-" else label


func _tool_button_tooltip(label: String, key: String) -> String:
	return "Select %s (%s)" % [label, key] if key != "-" else "Select %s" % label


func _build_menu() -> void:
	# Category tabs left, search + icon grid right (Matt,
	# 2026-12-27), built in code inside the scene's BuildMenu
	# HBox so bottom_ui.tscn and the 280px panel are untouched.
	# Every card is built once; category/search only toggle
	# visibility, so refresh and lock state never rebuild.
	var menu: HBoxContainer = %BuildMenu
	menu.add_theme_constant_override("separation", 10)
	var tabs_box := VBoxContainer.new()
	tabs_box.custom_minimum_size.x = BUILD_CATEGORY_W
	tabs_box.add_theme_constant_override("separation", 4)
	menu.add_child(tabs_box)
	var group := ButtonGroup.new()
	for ci in MENU_CATEGORIES.size():
		var tab := Button.new()
		tab.text = String(MENU_CATEGORIES[ci][0])
		tab.toggle_mode = true
		tab.button_group = group
		tab.button_pressed = ci == _build_category
		tab.focus_mode = Control.FOCUS_NONE
		tab.custom_minimum_size.y = 29  # 7 tabs + separations fit the panel content height
		tab.alignment = HORIZONTAL_ALIGNMENT_LEFT
		tab.add_theme_font_size_override("font_size", 15)
		tab.pressed.connect(_on_build_category.bind(ci))
		tabs_box.add_child(tab)
		_category_buttons.append(tab)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 6)
	menu.add_child(right)
	_build_search = LineEdit.new()
	_build_search.placeholder_text = "Search building…"
	_build_search.custom_minimum_size.y = BUILD_SEARCH_H
	_build_search.clear_button_enabled = true
	# The search box is the one control here that takes focus:
	# while typing, key events land in the LineEdit instead of
	# _unhandled_input, so game hotkeys never fire mid-search.
	# Escape clears and releases focus (see gui_input below).
	_build_search.text_changed.connect(_on_build_search_changed)
	_build_search.gui_input.connect(_on_build_search_gui_input)
	right.add_child(_build_search)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 6)
	scroll.add_child(flow)
	var entries := {}
	for entry in MENU_TOOLS:
		entries[int(entry[0])] = entry
	# Cards in category order, so the grid reads in the same
	# order the old columns did within each category.
	for category in MENU_CATEGORIES:
		var tools: Array = category[1]
		for tool_value in tools:
			var tool: int = tool_value
			flow.add_child(_make_tool_card(tool, entries[tool]))
	_apply_build_filter()


## One tool card: sprite over name over cost/licence, the
## whole card a button. Children ignore the mouse so the
## button takes every click and the tooltip.
func _make_tool_card(tool: int, entry: Array) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(BUILD_CARD_W, BUILD_CARD_H)
	# Focus none, like every button in this UI: a focused
	# button swallows Space and Tab, and those belong to
	# the game.
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = _tool_button_tooltip(String(entry[1]), String(entry[2]))
	# bind() captures the tool per button; a lambda here
	# would capture the loop variable instead.
	b.pressed.connect(_on_tool_button.bind(tool))
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 4
	box.offset_top = 4
	box.offset_right = -4
	box.offset_bottom = -4
	box.add_theme_constant_override("separation", 2)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(box)
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(BUILD_CARD_ICON, BUILD_CARD_ICON)
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST  # pixel art stays crisp
	icon.texture = StationView.tool_menu_icon(tool)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(icon)
	var name_label := Label.new()
	name_label.text = _tool_card_name(String(entry[1]), String(entry[2]))
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.clip_text = true
	name_label.custom_minimum_size.y = 34  # two 13px lines, cards stay one height
	name_label.add_theme_font_size_override("font_size", 13)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(name_label)
	var sub := Label.new()
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 13)
	sub.add_theme_color_override("font_color", Color(0.85, 0.85, 0.6))
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(sub)
	_menu_cards[tool] = {"button": b, "sub": sub}
	return b


func _on_build_category(ci: int) -> void:
	_build_category = ci
	if _build_search != null and not _build_search.text.is_empty():
		_build_search.text = ""  # picking a category ends the search
	_apply_build_filter()


func _on_build_search_changed(_text: String) -> void:
	_apply_build_filter()


func _on_build_search_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_build_search.text = ""
		_build_search.release_focus()
		_build_search.accept_event()
		_apply_build_filter()


## Visibility only: a non-empty search shows name matches
## across every category; otherwise the selected category's
## cards show. Cards are never rebuilt, so lock/cost refresh
## and scroll state survive filtering.
func _apply_build_filter() -> void:
	var query := ""
	if _build_search != null:
		query = _build_search.text.strip_edges().to_lower()
	var in_category := {}
	var tools: Array = MENU_CATEGORIES[_build_category][1]
	for tool_value in tools:
		in_category[int(tool_value)] = true
	for entry in MENU_TOOLS:
		var tool: int = entry[0]
		var card: Dictionary = _menu_cards.get(tool, {})
		if card.is_empty():
			continue
		var button: Button = card["button"]
		if query.is_empty():
			button.visible = in_category.has(tool)
		else:
			button.visible = String(entry[1]).to_lower().contains(query)


func _on_tool_button(tool: int) -> void:
	if _main != null:
		_main.select_tool(tool)


func _on_hire_button() -> void:
	if _main != null:
		_main.hire_staff()


func _on_fire_person_button(key: String) -> void:
	if _main != null:
		_main.fire_staff_by_key(key)


## Meal tier (Matt, 2026-12-15): per-member button in the staff
## table cycles Vending -> Kitchen -> Gourmet through Main;
## the template control cycles the new-hire default. Both are
## settings, so they work while paused.
func _on_meal_button(key: String) -> void:
	if _main != null:
		_main.cycle_meal_tier(key)


func _on_meal_default_button() -> void:
	if _main != null:
		_main.cycle_default_meal_tier()


func _on_prio_button(key: String, kind: String) -> void:
	if _main == null:
		return
	if key == SCHEDULE_DEFAULT_KEY:
		_main.cycle_default_job_priority(kind, 1)
	else:
		_main.cycle_job_priority(key, kind, 1)


func _on_prio_button_gui_input(event: InputEvent, key: String, kind: String) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		if _main == null:
			return
		if key == SCHEDULE_DEFAULT_KEY:
			_main.cycle_default_job_priority(kind, -1)
		else:
			_main.cycle_job_priority(key, kind, -1)


func _prio_color(v: int) -> Color:
	# RimWorld-style: green is the highest priority, dark is never.
	match v:
		5:
			return Color(0.4, 0.9, 0.4)
		4:
			return Color(0.7, 0.9, 0.4)
		3:
			return Color(0.95, 0.85, 0.3)
		2:
			return Color(0.95, 0.6, 0.2)
		1:
			return Color(0.6, 0.6, 0.6)
		_:
			return Color(0.35, 0.35, 0.35)


func _wire_actions() -> void:
	# Called from bind() after the scene tree is ready; kept separate
	# so refresh() never re-connects a signal.
	%HireButton.pressed.connect(_on_hire_button)
	# Meal tier template above the staff table (Matt, 2026-12-15),
	# beside Hire: "New hires eat: Vending", cycling on click.
	# Template only — existing staff keep their own tier, edited
	# in the table's Meal column. Built in code; %PeopleActions is
	# the unique-named HBox in bottom_ui.tscn holding Hire.
	if _meal_default_button == null:
		_meal_default_button = Button.new()
		_meal_default_button.focus_mode = Control.FOCUS_NONE
		_meal_default_button.tooltip_text = "Preferred meal tier for new hires (existing staff keep their own; edit theirs in the Meal column)"
		_meal_default_button.pressed.connect(_on_meal_default_button)
		(%PeopleActions as HBoxContainer).add_child(_meal_default_button)
	# Skilled applicant prompt at the top of the Events tab,
	# above the warnings/log: label + Accept/Decline, hidden
	# until Main reports a waiting applicant. Built in code
	# like the meal template, so no scene change.
	if _applicant_row == null:
		_applicant_row = HBoxContainer.new()
		_applicant_row.add_theme_constant_override("separation", ROW_SEP)
		_applicant_label = Label.new()
		_applicant_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_applicant_row.add_child(_applicant_label)
		_applicant_accept = Button.new()
		_applicant_accept.focus_mode = Control.FOCUS_NONE
		_applicant_accept.text = "Accept"
		_applicant_accept.pressed.connect(func() -> void: _main.accept_applicant())
		_applicant_row.add_child(_applicant_accept)
		var decline := Button.new()
		decline.focus_mode = Control.FOCUS_NONE
		decline.text = "Decline"
		decline.pressed.connect(func() -> void: _main.decline_applicant())
		_applicant_row.add_child(decline)
		_applicant_row.visible = false
		var events_box := %WarningsLabel.get_parent() as VBoxContainer
		events_box.add_child(_applicant_row)
		events_box.move_child(_applicant_row, 0)
	# Events ON/OFF toggle at the bottom of the Events tab
	# (Matt, 2026-12-20; moved from the top bar's Station
	# box). Appended last to the tab's VBox, so it sits
	# below the expanding event log. Built in code, no
	# scene change. process_mode is Always (bottom_ui.tscn)
	# and Main.toggle_events() has no paused guard, so it
	# works while paused as it did in the top bar.
	if _events_button == null:
		_events_button = Button.new()
		_events_button.focus_mode = Control.FOCUS_NONE
		_events_button.text = "Events: ON"
		_events_button.pressed.connect(_on_events_button)
		var events_box := %WarningsLabel.get_parent() as VBoxContainer
		events_box.add_child(_events_button)


func _on_events_button() -> void:
	if _main != null:
		_main.toggle_events()
		refresh()  # label updates at once, paused included


# --- People rows -----------------------------------------------------------
#
# One row per agent, built once and updated in place: rows are keyed by
# the agent key from get_people(), created when an agent arrives and
# freed when they leave. A row shows what its kind has — guests get
# satisfaction, need bars, wallet and stay; staff get need bars, skills
# and their job; bots get power state instead of needs; raiders get
# their weapon; cats get a name, HP and their activity; traders get
# a name, HP, need bars, wallet, their activity and the seconds left
# before they leave (they use facilities like guests, so their rows
# read like a guest's, minus satisfaction); rats get just a name and HP.

func _need_bar(parent: Control, icon: Texture2D, need_name: String) -> ProgressBar:
	# One need bar is a single fixed-width column (icon + bar:
	# 16 + ROW_SEP + 48 = COL_NEED), so rows and header line up.
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", ROW_SEP)
	box.custom_minimum_size = Vector2(COL_NEED, 0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(box)
	var tag := TextureRect.new()
	tag.texture = icon
	tag.custom_minimum_size = Vector2(16, 16)
	tag.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tag.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tag.tooltip_text = need_name
	tag.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_child(tag)
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(48, 12)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.tooltip_text = need_name
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	# Fill colour follows the need level (NeedBarColors),
	# set with the value on every refresh.
	NeedBarColors.set_need_value(bar, 0.0)
	box.add_child(bar)
	return bar


## Staff/bot columns between the needs and the thought: one
## value cell per skill, then the trait and the current job. The
## titles live in the header above, so the cells show just the
## value.
func _add_staff_columns(row: HBoxContainer, out: Dictionary) -> void:
	var skills := {}
	for entry in SKILL_COLUMNS:
		var key: String = String(entry[0])
		var cell := Label.new()
		cell.custom_minimum_size = Vector2(COL_SKILL, 0)
		cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cell.add_theme_font_size_override("font_size", 14)
		row.add_child(cell)
		skills[key] = cell
	out["skills"] = skills
	var trait_label := Label.new()
	trait_label.custom_minimum_size = Vector2(COL_TRAIT, 0)
	trait_label.clip_text = true
	trait_label.add_theme_font_size_override("font_size", 14)
	row.add_child(trait_label)
	out["trait"] = trait_label


func _header_spacer(w: int) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(w, 0)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _header_label(text: String, w: int, centered: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	if w > 0:
		l.custom_minimum_size = Vector2(w, 0)
	if centered:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## A section's two header rows, built from explicit cell lists.
## Each cell is [text, width, centered]: text "" is a spacer,
## width -1 is the expand-fill thought column. The caller lists
## the cells in the same order and widths as the data rows, so
## the titles line up with the values below. A group label spans
## its columns: its width is the cells plus the separations
## between them. Both rows are the first children of the
## section's Rows container, so they scroll with the rows and
## hide with the section.
func _build_header(rows: VBoxContainer, group_cells: Array, name_cells: Array) -> void:
	var group := HBoxContainer.new()
	group.add_theme_constant_override("separation", ROW_SEP)
	for cell in group_cells:
		var text: String = String(cell[0])
		var w: int = int(cell[1])
		if w < 0:
			var sp := Control.new()
			sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
			group.add_child(sp)
		elif text.is_empty():
			group.add_child(_header_spacer(w))
		else:
			group.add_child(_header_label(text, w))
	rows.add_child(group)
	var names := HBoxContainer.new()
	names.add_theme_constant_override("separation", ROW_SEP)
	for cell in name_cells:
		var text: String = String(cell[0])
		var w: int = int(cell[1])
		var centered: bool = bool(cell[2])
		if w < 0:
			var title := _header_label(text, 0, centered)
			title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			names.add_child(title)
		elif text.is_empty():
			names.add_child(_header_spacer(w))
		else:
			names.add_child(_header_label(text, w, centered))
	rows.add_child(names)


## The six section headers, each built once. The group row
## carries the group labels ("Needs:", "Skills:") over their
## columns; the name row carries each column's title.
func _build_headers() -> void:
	_build_guest_header()
	_build_staff_header()
	_build_trader_header()
	_build_raider_header()
	_build_rat_header()
	_build_cat_header()


func _build_guest_header() -> void:
	if bool(_headers_built.get("guest", false)) or _main == null:
		return
	_build_header(%GuestsRows, [
		["", COL_NAME, false], ["", COL_FACTION, false], ["", COL_HP, false], ["", COL_SAT, false],
		["Needs:", COL_NEEDS_GROUP, false],
		["", COL_WALLET, false], ["", COL_STAY, false],
		["", COL_TRAIT_GUEST, false], ["", COL_TYPE, false],
		["", -1, false],
	], [
		["Guest", COL_NAME, false], ["Faction", COL_FACTION, true], ["HP", COL_HP, false], ["Sat", COL_SAT, true],
		["Rest", COL_NEED, true], ["Hunger", COL_NEED, true], ["Fun", COL_NEED, true],
		["Wallet", COL_WALLET, false], ["Stay", COL_STAY, false],
		["Trait", COL_TRAIT_GUEST, false], ["Type", COL_TYPE, false],
		["Thought", -1, false],
	])
	_headers_built["guest"] = true


func _build_staff_header() -> void:
	if bool(_headers_built.get("staff", false)) or _main == null:
		return
	var name_cells: Array = [
		["Staff", COL_NAME, false], ["Faction", COL_FACTION, true], ["HP", COL_HP, false],
		["Rest", COL_NEED, true], ["Hunger", COL_NEED, true], ["Fun", COL_NEED, true],
	]
	for entry in SKILL_COLUMNS:
		name_cells.append([String(entry[1]), COL_SKILL, true])
	name_cells.append(["Trait", COL_TRAIT, false])
	name_cells.append(["Thought", -1, false])
	name_cells.append(["Meal", COL_MEAL, true])
	name_cells.append(["", COL_FIRE, false])
	_build_header(%StaffRows, [
		["", COL_NAME, false], ["", COL_FACTION, false], ["", COL_HP, false],
		["Needs:", COL_NEEDS_GROUP, false],
		["Skills:", COL_SKILLS_GROUP, false],
		["", COL_TRAIT, false],
		["", -1, false],
		["", COL_MEAL, false],
		["", COL_FIRE, false],
	], name_cells)
	_headers_built["staff"] = true


func _build_trader_header() -> void:
	if bool(_headers_built.get("trader", false)) or _main == null:
		return
	_build_header(%TradersRows, [
		["", COL_NAME, false], ["", COL_FACTION, false], ["", COL_HP, false],
		["Needs:", COL_NEEDS_GROUP, false],
		["", COL_WALLET, false], ["", COL_STAY, false],
		["", -1, false],
	], [
		["Trader", COL_NAME, false], ["Faction", COL_FACTION, true], ["HP", COL_HP, false],
		["Rest", COL_NEED, true], ["Hunger", COL_NEED, true], ["Fun", COL_NEED, true],
		["Wallet", COL_WALLET, false], ["Stay", COL_STAY, false],
		["Thought", -1, false],
	])
	_headers_built["trader"] = true


func _build_raider_header() -> void:
	if bool(_headers_built.get("raider", false)) or _main == null:
		return
	_build_header(%RaidersRows, [
		["", COL_NAME, false], ["", COL_FACTION, false], ["", COL_HP, false],
		["", COL_WEAPON, false], ["", -1, false],
	], [
		["Raider", COL_NAME, false], ["Faction", COL_FACTION, true], ["HP", COL_HP, false],
		["Weapon", COL_WEAPON, false], ["Thought", -1, false],
	])
	_headers_built["raider"] = true


func _build_rat_header() -> void:
	if bool(_headers_built.get("rat", false)) or _main == null:
		return
	_build_header(%RatsRows, [
		["", COL_NAME, false], ["", COL_FACTION, false], ["", COL_HP, false], ["", -1, false],
	], [
		["Rat", COL_NAME, false], ["Faction", COL_FACTION, true], ["HP", COL_HP, false], ["Thought", -1, false],
	])
	_headers_built["rat"] = true


func _build_cat_header() -> void:
	if bool(_headers_built.get("cat", false)) or _main == null:
		return
	_build_header(%CatsRows, [
		["", COL_NAME, false], ["", COL_FACTION, false], ["", COL_HP, false],
		["", -1, false],
	], [
		["Cat", COL_NAME, false], ["Faction", COL_FACTION, true], ["HP", COL_HP, false],
		["Thought", -1, false],
	])
	_headers_built["cat"] = true


func _make_person_row(d: Dictionary) -> Dictionary:
	var kind: String = d["kind"]
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", ROW_SEP)
	var parent: VBoxContainer
	match kind:
		"guest":
			parent = %GuestsRows
		"staff", "bot":
			parent = %StaffRows
		"raider":
			parent = %RaidersRows
		"cat":
			parent = %CatsRows
		"trader":
			parent = %TradersRows
		_:
			parent = %RatsRows
	parent.add_child(row)
	var out := {"root": row, "kind": kind}
	var name_label := Label.new()
	name_label.custom_minimum_size = Vector2(COL_NAME, 0)
	name_label.add_theme_font_size_override("font_size", 14)
	row.add_child(name_label)
	out["name"] = name_label
	var faction_icon := TextureRect.new()
	faction_icon.custom_minimum_size = Vector2(COL_FACTION, 20)
	faction_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	faction_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	faction_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(faction_icon)
	out["faction_icon"] = faction_icon
	var hp_label := Label.new()
	hp_label.custom_minimum_size = Vector2(COL_HP, 0)
	hp_label.add_theme_font_size_override("font_size", 14)
	row.add_child(hp_label)
	out["hp"] = hp_label
	if kind == "guest":
		var sat_label := Label.new()
		sat_label.custom_minimum_size = Vector2(COL_SAT, 0)
		sat_label.add_theme_font_size_override("font_size", 14)
		row.add_child(sat_label)
		out["sat"] = sat_label
		out["rest"] = _need_bar(row, NEED_ICON_REST, "Rest")
		out["hunger"] = _need_bar(row, NEED_ICON_HUNGER, "Hunger")
		out["rec"] = _need_bar(row, NEED_ICON_FUN, "Fun")
		var wallet_label := Label.new()
		wallet_label.custom_minimum_size = Vector2(COL_WALLET, 0)
		wallet_label.add_theme_font_size_override("font_size", 14)
		row.add_child(wallet_label)
		out["wallet"] = wallet_label
		var stay_label := Label.new()
		stay_label.custom_minimum_size = Vector2(COL_STAY, 0)
		stay_label.add_theme_font_size_override("font_size", 14)
		row.add_child(stay_label)
		out["stay"] = stay_label
		# The guest's trait (up to two personalities) and type
		# (purpose + VIP) get their own columns, trait left of
		# type so double traits fit (Matt, 2026-12-17). The trait
		# label clips, so it can never overlap the columns after
		# it; the full text is the tooltip.
		var trait_label := Label.new()
		trait_label.custom_minimum_size = Vector2(COL_TRAIT_GUEST, 0)
		trait_label.clip_text = true
		trait_label.add_theme_font_size_override("font_size", 14)
		row.add_child(trait_label)
		out["trait"] = trait_label
		var type_label := Label.new()
		type_label.custom_minimum_size = Vector2(COL_TYPE, 0)
		type_label.add_theme_font_size_override("font_size", 14)
		row.add_child(type_label)
		out["type"] = type_label
	elif kind == "staff":
		out["rest"] = _need_bar(row, NEED_ICON_REST, "Rest")
		out["hunger"] = _need_bar(row, NEED_ICON_HUNGER, "Hunger")
		out["rec"] = _need_bar(row, NEED_ICON_FUN, "Fun")
		_add_staff_columns(row, out)
	elif kind == "bot":
		var power_label := Label.new()
		power_label.custom_minimum_size = Vector2(COL_POWER, 0)
		power_label.add_theme_font_size_override("font_size", 14)
		row.add_child(power_label)
		out["power"] = power_label
		_add_staff_columns(row, out)
	elif kind == "trader":
		out["rest"] = _need_bar(row, NEED_ICON_REST, "Rest")
		out["hunger"] = _need_bar(row, NEED_ICON_HUNGER, "Hunger")
		out["rec"] = _need_bar(row, NEED_ICON_FUN, "Fun")
		var wallet_label := Label.new()
		wallet_label.custom_minimum_size = Vector2(COL_WALLET, 0)
		wallet_label.add_theme_font_size_override("font_size", 14)
		row.add_child(wallet_label)
		out["wallet"] = wallet_label
		var stay_label := Label.new()
		stay_label.custom_minimum_size = Vector2(COL_STAY, 0)
		stay_label.add_theme_font_size_override("font_size", 14)
		row.add_child(stay_label)
		out["stay"] = stay_label
	elif kind == "raider":
		# The weapon is the raider's one distinguishing column.
		var weapon_label := Label.new()
		weapon_label.custom_minimum_size = Vector2(COL_WEAPON, 0)
		weapon_label.add_theme_font_size_override("font_size", 14)
		row.add_child(weapon_label)
		out["weapon"] = weapon_label
	elif kind == "cat":
		pass  # activity is the merged Thought line
	# No kind gets a detail label any more: every section is a
	# table now, and each value has its own titled column.
	var thought_label := Label.new()
	thought_label.add_theme_font_size_override("font_size", 14)
	thought_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(thought_label)
	out["thought"] = thought_label
	# Meal tier column (Matt, 2026-12-15), before Fire: a cycling
	# button for staff, a dash for bots (no needs, no meals).
	if kind == "staff":
		var meal_button := Button.new()
		meal_button.custom_minimum_size = Vector2(COL_MEAL, 0)
		meal_button.focus_mode = Control.FOCUS_NONE
		meal_button.add_theme_font_size_override("font_size", 14)
		meal_button.tooltip_text = "Preferred meal tier for %s — eats this tier when in stock, falls back to cheaper, never above it. Click to cycle." % String(d["name"])
		meal_button.pressed.connect(_on_meal_button.bind(String(d["key"])))
		row.add_child(meal_button)
		out["meal"] = meal_button
	elif kind == "bot":
		var meal_dash := Label.new()
		meal_dash.custom_minimum_size = Vector2(COL_MEAL, 0)
		meal_dash.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		meal_dash.add_theme_font_size_override("font_size", 14)
		meal_dash.text = "—"
		row.add_child(meal_dash)
		out["meal_dash"] = meal_dash
	# Fire is the rightmost element of a staff/bot row.
	if kind == "staff" or kind == "bot":
		var fire_button := Button.new()
		fire_button.custom_minimum_size = Vector2(COL_FIRE, 0)
		fire_button.text = "Fire"
		fire_button.focus_mode = Control.FOCUS_NONE
		fire_button.tooltip_text = "Fire %s" % String(d["name"])
		fire_button.pressed.connect(_on_fire_person_button.bind(String(d["key"])))
		row.add_child(fire_button)
		out["fire"] = fire_button
	# Rows are clickable: they select the agent in the inspector.
	# The children are display-only, so they ignore the mouse and
	# the click reaches the row itself. The Fire button is the
	# exception: it keeps its own input, so clicking it fires the
	# member instead of selecting them.
	for child in row.get_children():
		if child is Button:
			continue
		(child as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Faction icon keeps PASS so its tooltip (faction name) shows;
	# PASS still lets the row click select the agent.
	faction_icon.mouse_filter = Control.MOUSE_FILTER_PASS
	row.gui_input.connect(_on_row_clicked.bind(String(d["key"])))
	return out


func _on_row_clicked(event: InputEvent, key: String) -> void:
	# Clicking a row opens the inspector for that agent; clicking
	# the row of the agent already shown closes it again.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if _main == null:
			return
		if _main.is_selected(key):
			_main.deselect_person(key)
		else:
			_main.select_person(key)


func _update_person_row(row: Dictionary, d: Dictionary) -> void:
	var name_text: String = String(d["name"])
	if bool(d.get("for_sale", false)):
		name_text += " · For sale"
	(row["name"] as Label).text = name_text
	(row["hp"] as Label).text = "HP %d/%d" % [int(d["hp"]), int(d["max_hp"])]
	var faction_id: int = int(d.get("faction_id", -1))
	var faction_icon: TextureRect = row["faction_icon"] as TextureRect
	if faction_id >= 0 and faction_id < FACTION_ICONS.size():
		faction_icon.texture = FACTION_ICONS[faction_id]
		faction_icon.tooltip_text = String(d.get("faction", ""))
	else:
		faction_icon.texture = null
		faction_icon.tooltip_text = ""
	var kind: String = d["kind"]
	if kind == "guest":
		(row["sat"] as Label).text = "Sat %d" % int(d["sat"])
		# Non-demanded needs grey out (see inspector).
		NeedBarColors.set_need_value(row["rest"] as ProgressBar, float(d["rest"]), bool(d.get("rest_demanded", true)))
		NeedBarColors.set_need_value(row["hunger"] as ProgressBar, float(d["hunger"]), bool(d.get("hunger_demanded", true)))
		NeedBarColors.set_need_value(row["rec"] as ProgressBar, float(d["rec"]), bool(d.get("rec_demanded", true)))
		(row["wallet"] as Label).text = "Cr %d · spent %d" % [int(d["wallet"]), int(d["spent"])]
		(row["stay"] as Label).text = "Stay %ds" % int(d["stay"])
		_set_truncated(row["type"], String(d["detail"]), TYPE_COLUMN_CHARS)
		(row["trait"] as Label).text = String(d.get("trait", ""))
		(row["trait"] as Label).tooltip_text = String(d.get("trait", ""))
		(row["thought"] as Label).text = String(d["thought"])
	elif kind == "staff":
		NeedBarColors.set_need_value(row["rest"] as ProgressBar, float(d["rest"]))
		NeedBarColors.set_need_value(row["hunger"] as ProgressBar, float(d["hunger"]))
		NeedBarColors.set_need_value(row["rec"] as ProgressBar, float(d["rec"]))
		_update_staff_columns(row, d)
		(row["thought"] as Label).text = String(d["thought"])
	elif kind == "bot":
		(row["power"] as Label).text = "(OFF)" if not bool(d["powered"]) else ""
		_update_staff_columns(row, d)
		(row["thought"] as Label).text = String(d["thought"])
	elif kind == "raider":
		(row["weapon"] as Label).text = String(d["detail"])
	elif kind == "cat":
		(row["thought"] as Label).text = String(d["thought"])
	elif kind == "trader":
		# THOUGHT_ACTION_MERGED: one merged line in Thought.
		NeedBarColors.set_need_value(row["rest"] as ProgressBar, float(d["rest"]))
		NeedBarColors.set_need_value(row["hunger"] as ProgressBar, float(d["hunger"]))
		NeedBarColors.set_need_value(row["rec"] as ProgressBar, float(d["rec"]))
		(row["wallet"] as Label).text = "Cr %d · spent %d" % [int(d["wallet"]), int(d["spent"])]
		(row["stay"] as Label).text = "Leaves in %ds" % int(d["stay"])
		(row["thought"] as Label).text = String(d["thought"])
	# Rats show name and HP only.
	# Staff/bot rows carry a Fire button: hidden for for-sale
	# bots (stock, not crew), disabled while the member is
	# already walking out.
	if row.has("meal"):
		(row["meal"] as Button).text = String(d.get("meal_tier_label", "Vending"))
	if row.has("fire"):
		var fire_button: Button = row["fire"]
		fire_button.visible = not bool(d.get("for_sale", false))
		fire_button.disabled = bool(d.get("leaving", false))


## Set a fixed-width column label, cutting it off with an
## ellipsis (the full text is the tooltip), so a long value can
## never push the columns after it out of line with the header.
func _set_truncated(label: Label, text: String, max_chars: int) -> void:
	if text.length() > max_chars:
		label.text = text.substr(0, max_chars) + "…"
	else:
		label.text = text
	label.tooltip_text = text


## Staff/bot columns: skill values, trait, and current job. The
## job label is cut off at the column width (the full text is the
## tooltip), so a long job can never push the thought and Fire
## columns out of line with the header.
func _update_staff_columns(row: Dictionary, d: Dictionary) -> void:
	if row.has("skills"):
		var sk: Dictionary = d.get("skills", {})
		var cells: Dictionary = row["skills"]
		for key in cells.keys():
			(cells[key] as Label).text = "%d" % int(sk.get(key, 0))
	if row.has("trait"):
		(row["trait"] as Label).text = String(d.get("trait", ""))
		(row["trait"] as Label).tooltip_text = String(d.get("trait", ""))



