extends CanvasLayer
## UI adapter for Space Station Hotel — top bar.
##
## Owns layout only. It never holds game rules: it reads state through
## Main's public getters and forwards button presses to Main's public
## wrappers. The build menu and hire/fire buttons live in the bottom
## UI. Every button here has focus_mode none so Space and Tab are
## never stolen by a focused button.
## Refresh is a pull on a 0.25s Timer, matching Main's HUD cadence.
##
## Condensed top bar (Matt, 2026-12-20): no box titles,
## two boxes with panel backgrounds — first box
## Time/Reputation beside Credits/Power with the
## Shuttles row spanning the full width under both
## columns (all icon rows), second box Tool/Jobs/View
## stacked —
## then agent count chips in two columns (Staff/Bots/
## Guests, Raiders/Cats/Rats; bots broken out of Staff)
## directly right of the boxes, clear space in
## the middle, Menu/Ledger unchanged at the far right.
## Paused is
## a centred pill under the bar plus the pause icon and
## "Paused" text on the speed control (clicking it resumes
## at the previous speed; spacebar also toggles), no Call
## shuttle button (G key).
## The two boxes sit at their minimum widths (Matt,
## 2026-12-20, superseding stretch-to-fill): box 1 wide
## enough for the longest shuttle text (Credits/Power
## sit beside Time/Reputation, not pushed to the right
## edge by an expanding first column), box 2 for the
## Jobs counts row; an expanding spacer holds
## the empty middle so Menu/Ledger stay at the right
## edge. Chips are fixed-width and each chip expands
## vertically so the three chip rows distribute over the
## full bar height with no dead space. Menu is enlarged,
## top-aligned and light-filled so it is easy to pick out
## (Matt, 2026-12-16); Ledger under it is the same size
## in the standard dark style, so Menu stands out alone
## (Matt, 2026-12-18), opening the non-pausing Ledger
## panel (X, Escape, or clicking Ledger again dismisses).
## VIEW names the selected overlay (blank when off), and
## the whole top UI stays interactable while paused
## (Matt, 2026-12-18). Earned/tips totals live in the
## Ledger; Stores and the Events toggle live in the
## bottom UI. Boxes are built in code (ui.tscn is just
## the bar shell) so widths live in constants the sims
## can read back. The condensed cluster fits one line
## even at 1152px; the middle spacer absorbs whatever
## width is left over. (The old expanding spacer beside
## an expanding flow split the slack and wrapped the
## boxes — 2026-12-16. That cannot recur: the group row
## no longer expands, the spacer is the row's only
## expanding child.)

const BAR_MARGIN := 12
const GROUP_SEP := 8
# Row icons (Matt, 2026-12-19): TIME / CREDITS / REPUTATION
# captions replaced by 16x16 icons from res://assets/icons/,
# tooltip naming the row. ICON_SIZE is the one lever if the
# icon size changes later. Hard preloads, like machine
# sprites: a missing icon file fails load rather than
# silently showing a blank row.
const ICON_SIZE := 16
const ICON_TIME := preload("res://assets/icons/time.png")
const ICON_CREDITS := preload("res://assets/icons/credits.png")
const ICON_REPUTATION := preload("res://assets/icons/reputation.png")
const ICON_POWER := preload("res://assets/icons/power.png")
const ICON_SHUTTLE := preload("res://assets/icons/shuttle.png")
# Speed icons (Matt, 2026-12-24): one clickable icon in the
# first box cycles 1x -> 2x -> 3x, with the speed as text
# beside it; paused swaps in the pause icon and "Paused"
# text, and clicking then resumes at the previous speed
# instead of cycling.
const ICON_SPEED_1 := preload("res://assets/icons/speed_1.png")
const ICON_SPEED_2 := preload("res://assets/icons/speed_2.png")
const ICON_SPEED_3 := preload("res://assets/icons/speed_3.png")
const ICON_SPEED_PAUSE := preload("res://assets/icons/speed_pause.png")
# Fixed width so 1x/2x/3x/Paused never shift Time or the
# box: icon 16 + sep + "Paused" at 15pt + button padding.
const SPEED_BUTTON_W := 88
# Condensed top UI (Matt, 2026-12-20): no box titles, two
# boxes. First box: Time/Reputation beside Credits/Power
# (icon rows, both columns content width), Shuttles row
# spanning the full box width underneath — the shuttle
# text runs under the Credits/Power column instead of
# pushing it to the right edge. Second box one column —
# Tool/Jobs/View stacked. Agent counts two chip columns —
# Staff/Bots/Guests, Raiders/Cats/Rats, directly right
# of the boxes. Menu/Ledger unchanged at the right edge,
# clear space between, no backdrop (Matt, 2026-12-20).
# Widths are fixed minimums, no stretch: first box for
# the longest shuttle value spanning it ("ON - no
# services open, no arrivals", ~254px at 15pt + icon 16
# + sep 8 + margins 20 = 298); the two top columns need
# only ~241 (Time icon + "Day 12: 11PM" ~128, sep 16,
# Credits icon + five-digit credits ~86, margins 20),
# so Credits/Power sit left beside Time/Reputation.
# Second box for the widest Tool row (Matt,
# 2026-12-20): caption 30 + sep 8 + longest Tool name
# "Very large fuel tank (horizontal)" ~238 + margins
# 20 = 296, so 300 fits it with no widening shift when
# that tool is selected (the Jobs counts row needs
# only ~252). Content minimums still win if a value
# outgrows these (six-digit credits), so nothing
# clips — the cluster just widens into the empty
# middle for as long as that value shows.
const FIRST_BOX_W := 300
# Independent rows inside it (Matt, 2026-12-24): no
# shared grid, so Time's width cannot push the row
# below around. Row 1 is Time at its own width (128
# fits "Day 12: 11PM" at the full 15pt value font:
# icon 16 + sep 4 + ~104 text = 124) beside Speed.
# Row 2 is Rep/Power/Credits in three equal columns
# spanning the inner width: margins 16 + 3 x 92 +
# 2 x 4 separation = 300. Row 3 is Shuttle full width.
const FIRST_BOX_TIME_W := 128
const FIRST_BOX_ROW2_COL_W := 92
const FIRST_BOX_COL_SEP := 4
const FIRST_BOX_MARGIN := 8
const SECOND_BOX_W := 300
const MENU_W := 112
const MENU_H := 52
const MENU_FONT := 18
# Menu is an important button (Matt, 2026-12-16): light
# fill with dark text against the dark bar, brighter on
# hover, darker while pressed.
const MENU_BG := Color(0.88, 0.90, 0.94)
const MENU_BG_HOVER := Color(0.97, 0.98, 1.0)
const MENU_BG_PRESSED := Color(0.70, 0.74, 0.83)
const MENU_TEXT := Color(0.08, 0.09, 0.13)

# Hotkeys page (Matt, 2026-12-16; remappable 2026-12-23):
# rebindable actions, defaults and labels live in
# HotkeyBindings (hotkeys.gd); only the fixed keys are listed
# here. Space/Escape stay fixed so pause and close can never
# be bound away; arrows always pan as an alternate.
const FIXED_HOTKEYS: Array = [
	["Space", "Pause / resume (fixed)"],
	["Escape", "Close menu / panel, unlock camera (fixed)"],
	["Arrow keys", "Pan camera (fixed alternate)"],
]

# VIEW row names (Matt, 2026-12-18), indexed by
# StationView.Overlay (OFF, ROOMS, AIR, AREAS, QUALITY,
# LIGHTING); blank when no overlay is selected.
const VIEW_NAMES: Array[String] = [
	"", "Room types", "Air pressure", "Access",
	"Room Quality", "Lighting",
]

# Guide pages (Matt, 2026-12-19): the six sections already
# in place, each a clickable page with scrolling text and a
# Back button to this list. Text is written for Matt's
# review and mirrored in the goal files as guide-text.md;
# sim_menu checks the two stay in step. Hard numbers are
# kept minimal so tuning changes do not stale the guide —
# inspectors, the top bar and the Ledger carry live values.
const GUIDE_SECTIONS: Array = [
	["Getting started", """You have inherited a derelict station and a small crew. Restore it into a waystation travellers will pay to use.

Guests only come for services you actually offer. A fresh station draws nobody until it can feed someone — build a basic table and the first shuttles will dock. From there the loop is simple to state and harder to run: guests pay for food, beds and entertainment; happy guests leave good reviews; good reviews bring more guests. Wages, repairs and expansion are what the money is for.

Watch three things in the top bar: credits, reputation and power. If the credits run dry, staff go unpaid and quit. If power runs short, machines shut down — life support is served first, staffbots last. The Ledger button under Menu keeps lifetime totals: earnings and expenses by kind, guest visits, events, and the station's size and most expensive room.

Press R to cycle the overlays: room types, air pressure, staff/guest access, room quality, and lighting. The lighting view paints floor red where a guest would find it too dark — using a machine in the dark costs satisfaction, though fairly dim is fine and machine glow does not count as light. The VIEW row in the Status box names the overlay you are looking at.

To grow beyond the starting hull you build outside it. An EVA Airlock needs a spacesuit rack, an external staff door and room to suit up. Suited staff move slowly and build the new shell from outside; the station holds a build that would trap crew rather than seal someone in. Plan the airlock before you need it — expansion is how a diner becomes a hotel."""],
	["Rooms and tiers", """Rooms label themselves from what is inside them. A room full of dining machines is a Dining room; beds make a Hotel; gaming machines make a Casino. Mixing functions — dining with beds, a bar with a kitchen — produces a combo room instead: an Inn, a Tavern, a Diner and so on. Combos serve two kinds of guest at once and reward the guests they are built for. A room that mixes everything serves nobody particularly well.

Every labelled room has a tier: Modest, Comfortable, Top-end, Renowned. Higher tiers need specific machines and more space, and guests pay more and leave happier in them. Click a room to see what it needs for the next tier; requirements already met are faded. A Renowned room shows its buff in that same place instead.

A Renowned buff helps the whole station, not just its room, for as long as the room stays Renowned. A second Renowned room of the same type adds nothing. The buffs are worth planning around: a Renowned Dining room makes meals twice as satisfying, a Renowned Bar halves everything the trader sells, a Renowned Greenhouse makes kitchen meals free to prepare, and a Renowned Medbay halves the damage staff and guests take. Kitchen meals otherwise cost the station ingredients to prepare, so a meal's price is not all profit.

Mess matters. Meals and drinks leave mess behind — half the time on the table or bar itself, which then cannot be used again until staff clean it, the rest on the floor — and a guest who sits down in a messy room gets no tier bonus for that use until staff clean it. A trashcan in the room prevents about half of messes; when it fills, staff empty it as a repair job. Machines wear with use: each use rolls a rising chance to break, so a freshly repaired machine is safe and an old one is a gamble; broken machines stop working until repaired — furniture does not wear.

Coffee machines sit on a table or bar and are free to use: three cups per fill, staff refill them, and refilling is what wears them. A cup makes guests and staff faster and holds off tiredness for a while — but the tiredness is only deferred, and lands when the coffee wears off. Sleeping it off forgives the debt. A Comfortable or Top-end Diner needs a coffee machine.
A candle on a table or bar makes meals and drinks there more satisfying and chats beside it go better; one candle covers a whole connected surface. A nut bowl on a bar gives drinkers a free serving with their drink — five servings, then staff refill it. Nuts never draw hungry guests to the station on their own.
A wall clock on a room's north wall makes jobs in that room run a little faster. Cats sleep in cat beds and wake sharper at finding rats for most of a day; a cat toy keeps them busy, and guests enjoy playing with a cat that has one. Mousetraps kill rats that run over them — and hurt guests who step on one — then staff reset them as a repair job.

Staff doors keep guests out. A room guests cannot reach without crossing a staff door is a staff room: crew bunks and rec consoles only work there, and guests never wander in. Put your generator, life support and crew quarters behind staff doors. Guests also dislike sharing a room with staff who are using it, so a crew area of their own pays for itself.

Life support only works in sealed rooms. Vents move air between rooms without letting anyone walk through. Windows let light through; vents do not."""],
	["Guests", """Every guest arrives with a purpose — a diner, a trucker, a gambler, someone staying the night — and only cares about the needs that purpose implies. A diner wants food and leaves. An overnight traveller wants food and a bed. Click a guest to see their needs, wallet and satisfaction.

Guests seek a need when it falls below their comfort level, and wealthier guests have higher standards. Beds are paid for at check-in; everything else is paid when used. A guest who cannot afford anything for a need will wander rather than complain — but a guest with no facility available at all loses satisfaction, and a guest whose satisfaction hits bottom leaves early and reviews you accordingly. Happy guests tip.

Service hours are yours to set, per room or per room type, for food, rest and fun. Closed means closed: guests will not arrive for a closed service, and guests already aboard will go without until it opens. Room lights follow the hours, so a closed room goes dark — and a guest using a machine in the dark loses satisfaction. Light your rooms; fairly dim is acceptable, pitch black is not.

Guests carry up to two personalities, shown when you click them. Most are flavour with teeth: a Foodie seeks the best meal available, an Ascetic prefers the cheapest and is happiest in Modest rooms, a Germophobe suffers around mess, a Light Sleeper suffers when others use their room. A Gamer wants holovision and nothing else — and a good session satisfies every need. A Drunk takes entertainment from the bar and sleeps on the floor. A High roller arrives with a fat wallet and lifts the mood of everyone at the Sabacc table. A Monk pays nothing and reviews you like it matters, because it does.

A few are trouble. A Thief who cannot afford something may take it anyway; staff in the room may catch them, and a caught thief who cannot pay double turns hostile. A Desperado shoots first and is treated as hostile once they fire. A Gunslinger, by contrast, will help defend the station and enjoy it. Brawlers seek each other out for a fistfight and leave friends. Healers quietly patch up everyone nearby. Spacers simply do not care about air."""],
	["Staff and schedules", """Staff are hired for a fee and paid wages continuously, sleeping or not. They have the same needs as guests — hunger, rest, recreation — and work worse as those needs fall, and better when all three are well met. A starving, exhausted or bored crew member is a liability: zero hunger kills, zero rest collapses them where they stand, and zero recreation ends in a tantrum and smashed machines.

The Schedule tab sets each member's day: Sleep, Work and Free blocks, plus job priorities. Sleep is a full night, so stagger shifts rather than sending everyone to bed at once. In Free time staff look after their own needs; in Work time they only break for critical ones. A job at the highest priority trumps the schedule entirely — it will wake sleepers. That is how you make sure someone fights raiders at 3am.

Staff eat from your stock, at the meal tier you set for them on the People tab; they fall back to cheaper meals, never dearer. They use staff-room facilities first. Their beds are free, but their meals and entertainment are charged to the station and show in the Ledger under Staff Expenses.

Each staff member has one personality: Workaholics work faster, Slackers slower, Friendly staff never bother guests, Slobs drop mess wherever they stand, Healers patch up the crew, Brawlers spar in their free time, and Drunks sleep on the floor and unwind at the bar. Staffbots have no needs and no personality, draw power, and cannot fight or build. Cats do as they please."""],
	["Fuel and the trader", """New machines are unlocked by buying licences, organised in tier paths. The trader sells them — along with cats, staffbots, weapon upgrades and fuel — but only docks at a Cargo Dock: a roomy airlock with a wide run of exterior doors. No dock, no trader. Medical licences are their own path: Medical I unlocks the medical bed and supplies, Medical II the cryopod — a guest-only pod that restores health and every need for a flat fee. Staff never use it.

The trader is also a guest. They eat, drink, sleep and pay like anyone else while they are aboard, and they stay longer if their needs are unmet.

Buy fuel from the trader, store it in tanks, and sell it to docked shuttles through a pump. The pump must sit beside an airlock's exterior door — one tile sideways and two tiles out — and serves that airlock's shuttles. Truckers always buy; other shuttles sometimes do. A trucker whose shuttle goes unfuelled notices.

The raw price drifts over time. Your margin on each sale is fixed, so when you buy matters more than what you charge. The top bar shows your stock and what it cost you on average; click it for the price chart. Buying low and holding stock is a legitimate way to make money — if you have the tank space and the credits to tie up."""],
	["Events", """Things happen. Meteorites breach hulls, raiders board, rats get into the food, generators explode, solar flares tint the lights and worse. Red alert lighting means something is actively wrong. Staff fight raiders if fighting is their job — check priorities before you need them. Bounties are paid for raiders dealt with.

Rats deserve a mention of their own: left in a room with food, they eat your meal stock. Hunt them before the kitchen empties.

Not every event is bad. A skilled applicant may ask to join the crew, and occasionally the station finds itself with more fuel or food than it had. The Ledger keeps a running count of everything that has befallen the station, if you want the full history.

Guests belong to factions, and each faction remembers how its people were treated here. Faction reputation is in the Ledger: trusted factions send more guests and their people shrug off bad moments, distrusted factions send fewer and take offence harder. Factions also offer quests — green alerts at the top left. Click one to see the requirements, deadline, reputation effects and reward choices before you accept or decline."""],
]

const HEADER_COLOR := Color(0.62, 0.68, 0.80)
const VALUE_COLOR := Color(0.96, 0.97, 1.0)
const SUB_COLOR := Color(0.72, 0.76, 0.84)
const WARN_COLOR := Color(1.0, 0.75, 0.30)
const BAD_COLOR := Color(1.0, 0.42, 0.36)
const PANEL_BG := Color(0.07, 0.08, 0.11, 0.78)
const PANEL_BORDER := Color(1.0, 1.0, 1.0, 0.13)

var _main: Node = null
var _timer: Timer

var _time_value: Label
var _credits_value: Label
var _power_value: Label
var _fuel_panel: PanelContainer
var _fuel_chart: FuelChartControl
var _fuel_dragging := false
var _fuel_drag_offset := Vector2.ZERO  # panel position minus mouse at drag start
var _rep_value: Label
var _rep_icon: TextureRect  # reputation icon; its tooltip carries avg satisfaction
var _tool_value: Label
var _arrival_value: Label
var _jobs_label: Label
var _view_value: Label
var _staff_chip: Label
var _bots_chip: Label
var _guests_chip: Label
var _raiders_chip: Label
var _cats_chip: Label
var _rats_chip: Label
var _paused_pill: PanelContainer
var _speed_button: Button  # speed icon + text, first box; pause icon while paused
var _menu_overlay: ColorRect
var _menu_panel: PanelContainer
var _menu_pages: Dictionary = {}  # page name -> VBoxContainer
var _hotkey_buttons: Dictionary = {}  # action -> binding Button
var _hotkey_note: Label
var _rebinding: String = ""  # action awaiting a key press, "" = none
# TOP_LEFT_ALERTS (Matt, 2026-12-29): alert stack under the
# top bar, top-left. Rows sync in place by key on the 0.25s
# refresh; left-click centres the camera on the alert's cell
# (when it has one), right-click dismisses that instance.
# Dismissed keys are pruned once the alert is gone, so a
# recurrence shows again.
const ALERT_COLORS: Array[Color] = [
	Color(1.0, 0.42, 0.36),  # red
	Color(1.0, 0.75, 0.30),  # amber
	Color(0.45, 0.95, 0.55),  # green
]
var _alert_stack: VBoxContainer
var _alert_rows := {}  # alert key -> PanelContainer
var _alert_labels := {}  # alert key -> Label
var _alert_cells := {}  # alert key -> Vector2i (NONE = no jump)
var _alert_quest_ids := {}  # alert key -> quest id (QUESTS_FACTION_REP)
var _dismissed_alerts := {}  # alert key -> true
var _quest_panel: PanelContainer
var _quest_id := 0
var _quest_icon: TextureRect
var _quest_title: Label
var _quest_faction: Label
var _quest_objective: Label
var _quest_time: Label
var _quest_rep_effects: Label
var _quest_accept_button: Button
var _quest_decline_button: Button
var _quest_abandon_button: Button
var _quest_reward_buttons := {}  # choice -> Button
const FACTION_ICONS: Array = [
	preload("res://assets/icons/icon_fleet.png"),
	preload("res://assets/icons/icon_confederacy.png"),
	preload("res://assets/icons/icon_symber.png"),
	preload("res://assets/icons/icon_tiankong.png"),
]
var _ledger_panel: PanelContainer
var _ledger_values := {}  # ledger key -> value Label, refreshed while open


func bind(main: Node) -> void:
	_main = main
	refresh()


func _ready() -> void:
	# Top UI stays interactable while paused (Matt,
	# 2026-12-18): Always here as well as in ui.tscn, so
	# buttons and the refresh timer never depend on the
	# scene copy being current.
	process_mode = Node.PROCESS_MODE_ALWAYS
	# No backdrop behind the top bar (Matt, 2026-12-20):
	# outside the boxes, chips and buttons the station
	# shows through clear. ui.tscn's TopBar is a plain
	# MarginContainer now; clear it here too so a stale
	# scene copy (old PanelContainer + dark stylebox)
	# cannot bring the backdrop back. The shell and its
	# containers ignore the mouse, so clicks on the clear
	# area reach the station; boxes/chips already ignore,
	# icons keep tooltips, buttons keep clicks.
	var top_bar: Control = %TopBar
	top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if top_bar is PanelContainer:
		(top_bar as PanelContainer).add_theme_stylebox_override(
			"panel", StyleBoxEmpty.new())
	for shell_name in ["Margin", "Margin/VBox"]:
		var shell: Node = top_bar.get_node_or_null(shell_name)
		if shell is Control:
			(shell as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_bar()
	_timer = Timer.new()
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_timer.wait_time = 0.25
	_timer.ignore_time_scale = true  # UI refresh is real-time at any game speed
	_timer.autostart = true
	_timer.timeout.connect(refresh)
	add_child(_timer)


## The fuel Chart button lives on the bottom UI's Stores tab
## now (Matt, 2026-12-19); Main delegates here.
func toggle_fuel_chart() -> void:
	_on_fuel_chart_button()


func _on_fuel_chart_button() -> void:
	if _fuel_panel != null:
		_fuel_panel.visible = not _fuel_panel.visible
		if _fuel_panel.visible and _main != null:
			var chart: Dictionary = _main.get_fuel_chart()
			_fuel_chart.set_data(chart)


func _on_fuel_close() -> void:
	if _fuel_panel != null:
		_fuel_panel.visible = false
	_fuel_dragging = false


# --- Fuel panel dragging ---------------------------------------------
#
# The chart panel drags by its header (title bar), like the
# inspector (Matt, 2026-12-15). The X button is a child of the
# header and keeps its own clicks, so clicking it closes instead
# of dragging; the title label ignores the mouse so a click on
# the title still drags. Motion is tracked in _input so a fast
# drag keeps working after the mouse leaves the header. Works
# paused: pause is simulation state, not a tree pause, and the
# panel is pure UI.

func _on_fuel_header_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_begin_fuel_drag(event.global_position)
		else:
			_fuel_dragging = false


func _input(event: InputEvent) -> void:
	# Rebinding capture: the next key press becomes the binding
	# (Escape cancels, Space is refused as fixed). Handled here
	# in _input so the press never reaches Main/the view as a
	# game key — rebinding Hire to G must not call a shuttle.
	if _rebinding != "" and event is InputEventKey and event.pressed and not event.echo:
		var key_event := event as InputEventKey
		if key_event.keycode == KEY_ESCAPE:
			_rebinding = ""
			_refresh_hotkey_page("Rebind cancelled.")
		else:
			var swapped: String = HotkeyBindings.set_binding(_rebinding, key_event.keycode)
			var action := _rebinding
			_rebinding = ""
			if swapped == "fixed":
				_refresh_hotkey_page("Space and Escape are fixed and cannot be bound.")
			elif swapped != "":
				_refresh_hotkey_page("%s is now %s — swapped with %s." % [
					HotkeyBindings.label(action),
					HotkeyBindings.key_name(HotkeyBindings.key_for(action)),
					HotkeyBindings.label(swapped)])
			else:
				_refresh_hotkey_page("%s is now %s." % [
					HotkeyBindings.label(action),
					HotkeyBindings.key_name(HotkeyBindings.key_for(action))])
		get_viewport().set_input_as_handled()
		return
	# Escape dismisses the ledger panel. This layer's _input
	# runs before Main's _unhandled_input, and marking the
	# event handled keeps that same Escape from also peeling
	# the inspector/camera in Main. While the pause menu is
	# open Escape belongs to the menu (Main closes it first),
	# so the ledger underneath waits for the next Escape.
	if event is InputEventKey and event.pressed and not event.echo \
			and event.keycode == KEY_ESCAPE \
			and is_ledger_open() and not is_menu_open():
		hide_ledger()
		get_viewport().set_input_as_handled()
		return
	if not _fuel_dragging:
		return
	if event is InputEventMouseMotion:
		_fuel_panel.position = _clamp_fuel_panel_position(
			event.global_position + _fuel_drag_offset)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_fuel_dragging = false


func _begin_fuel_drag(mouse_global: Vector2) -> void:
	# First drag: pin the panel to absolute viewport coordinates.
	# It starts anchored centre-screen, which moves with the
	# window; a dragged panel stays where it was dropped (same
	# pattern as the inspector).
	if _fuel_panel.anchor_left != 0.0 or _fuel_panel.anchor_top != 0.0:
		var global_pos := _fuel_panel.global_position
		var panel_size := _fuel_panel.size
		_fuel_panel.anchor_left = 0.0
		_fuel_panel.anchor_top = 0.0
		_fuel_panel.anchor_right = 0.0
		_fuel_panel.anchor_bottom = 0.0
		_fuel_panel.offset_left = global_pos.x
		_fuel_panel.offset_top = global_pos.y
		_fuel_panel.offset_right = global_pos.x + panel_size.x
		_fuel_panel.offset_bottom = global_pos.y + panel_size.y
	_fuel_dragging = true
	_fuel_drag_offset = _fuel_panel.position - mouse_global


func _clamp_fuel_panel_position(pos: Vector2) -> Vector2:
	# Keep the panel reachable: at least 100px visible
	# horizontally and 60px vertically, so it can never be
	# shoved fully off-screen (inspector clamp).
	var vp := get_viewport().get_visible_rect().size
	var panel_size := _fuel_panel.size
	pos.x = clampf(pos.x, -panel_size.x + 100.0, vp.x - 100.0)
	pos.y = clampf(pos.y, -panel_size.y + 60.0, vp.y - 60.0)
	return pos


func refresh() -> void:
	if _main == null:
		return
	if is_ledger_open():
		_refresh_ledger()
	# Explicit int/String types: _main is typed Node, and Main's
	# custom getters are not on Node's interface, so calls return
	# Variant and := cannot infer the type (parse error).
	_time_value.text = _main.get_time_string()
	var credits: int = _main.get_credits()
	_credits_value.text = "%dcr" % credits
	_credits_value.add_theme_color_override(
		"font_color", BAD_COLOR if credits < 0 else VALUE_COLOR)
	# Power: red on deficit, amber at capacity, plain otherwise.
	var used: int = _main.get_power_used()
	var generated: int = _main.get_power_generated()
	var deficit: int = _main.get_power_deficit()
	_power_value.text = "%d / %d" % [used, generated]
	# No spare/at-capacity sub-label (Matt, 2026-12-19): the
	# value colour alone carries deficit (red) / at capacity
	# (amber) / plain.
	if deficit > 0:
		_power_value.add_theme_color_override("font_color", BAD_COLOR)
	elif generated > 0 and used >= generated:
		_power_value.add_theme_color_override("font_color", WARN_COLOR)
	else:
		_power_value.add_theme_color_override("font_color", VALUE_COLOR)
	if _fuel_panel != null and _fuel_panel.visible:
		var chart: Dictionary = _main.get_fuel_chart()
		_fuel_chart.set_data(chart)
	_rep_value.text = "%d" % _main.get_reputation()
	# Avg satisfaction lives in the reputation icon's
	# two-line tooltip (Matt, 2026-12-20), updated live
	# here; "--" until the first guest departs.
	_rep_icon.tooltip_text = "Reputation\nAvg guest satisfaction: %s" \
		% _main.get_avg_satisfaction()
	# Tool name only, no "(5cr)" cost suffix (Matt,
	# 2026-12-20); prices live on the Building tab.
	_tool_value.text = _main.get_tool_name()
	var arrival: String = _main.get_arrival_status()
	_arrival_value.text = arrival.strip_edges().trim_prefix("Shuttle schedule: ")
	_jobs_label.text = "pending %d · blueprints %d" % [
		_main.get_jobs_pending(), _main.get_blueprint_count(),
	]
	var overlay_mode: int = _main.get_overlay_mode()
	_view_value.text = VIEW_NAMES[overlay_mode] \
		if overlay_mode >= 0 and overlay_mode < VIEW_NAMES.size() else ""
	# Count chips. Staff is humans only; bots have their
	# own chip (Matt, 2026-12-20). Raiders read red while
	# any are aboard.
	_staff_chip.text = "STAFF %d" % _main.get_human_staff_count()
	_bots_chip.text = "BOTS %d" % _main.get_bot_count()
	_guests_chip.text = "GUESTS %d" % _main.get_guest_count()
	var raiders: int = _main.get_raider_count()
	_raiders_chip.text = "RAIDERS %d" % raiders
	_raiders_chip.add_theme_color_override(
		"font_color", BAD_COLOR if raiders > 0 else VALUE_COLOR)
	_cats_chip.text = "CATS %d" % _main.get_cat_count()
	_rats_chip.text = "RATS %d" % _main.get_rat_count()
	var paused: bool = _main.is_paused()
	_paused_pill.visible = paused
	var speed: float = _main.get_game_speed()
	if paused:
		_speed_button.icon = ICON_SPEED_PAUSE
		_speed_button.text = "Paused"
		_speed_button.tooltip_text = \
			"Paused (click to resume at %dx)" % int(speed)
	else:
		_speed_button.icon = _speed_icon(int(speed))
		_speed_button.text = "%dx" % int(speed)
		_speed_button.tooltip_text = \
			"Game speed: %dx (click to cycle)" % int(speed)
	_refresh_alerts()
	if _quest_panel != null and _quest_panel.visible:
		_refresh_quest_window()
	_fit_bar_height()


## Sync the alert stack with Main.get_alerts(): create rows
## for new keys, update text/cell in place (countdowns tick
## without rebuilding under the mouse), free rows whose alert
## resolved, hide dismissed instances. Dismissals for keys no
## longer present are forgotten, so the same condition
## recurring later alerts again.
func _refresh_alerts() -> void:
	if _alert_stack == null:
		return
	var alerts: Array = _main.get_alerts()
	var present := {}
	for entry in alerts:
		var alert: Dictionary = entry
		var key: String = alert["key"]
		present[key] = true
		_alert_cells[key] = alert["cell"] if bool(alert["has_cell"]) \
			else Vector2i(-1, -1)
		_alert_quest_ids[key] = int(alert.get("quest_id", 0))
		if not _alert_rows.has(key):
			_make_alert_row(key, int(alert["severity"]))
		var label: Label = _alert_labels[key]
		label.text = String(alert["text"])
		var row: PanelContainer = _alert_rows[key]
		row.visible = not _dismissed_alerts.has(key)
		var alert_tooltip := String(alert.get("tooltip", ""))
		row.tooltip_text = alert_tooltip if not alert_tooltip.is_empty() \
			else (("Left-click: centre camera\n" \
			+ "Right-click: dismiss") if bool(alert["has_cell"]) \
			else "Right-click: dismiss")
		_alert_stack.move_child(row, _alert_stack.get_child_count() - 1)
	for key in _alert_rows.keys():
		if not present.has(key):
			(_alert_rows[key] as PanelContainer).queue_free()
			_alert_rows.erase(key)
			_alert_labels.erase(key)
			_alert_cells.erase(key)
			_alert_quest_ids.erase(key)
	for key in _dismissed_alerts.keys():
		if not present.has(key):
			_dismissed_alerts.erase(key)


func _make_alert_row(key: String, severity: int) -> void:
	var color: Color = ALERT_COLORS[clampi(severity, 0, 2)]
	var row := PanelContainer.new()
	row.add_theme_stylebox_override("panel", _panel_style(
		Color(color.r * 0.22, color.g * 0.22, color.b * 0.22, 0.88),
		Color(color.r, color.g, color.b, 0.85)))
	row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.gui_input.connect(_on_alert_gui_input.bind(key))
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 4)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(margin)
	_alert_labels[key] = _label(margin, "", 14, color)
	_alert_rows[key] = row
	_alert_stack.add_child(row)


func _on_alert_gui_input(event: InputEvent, key: String) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			var quest_id: int = int(_alert_quest_ids.get(key, 0))
			if quest_id > 0:
				# Quest alert opens the quest window (Matt,
				# 2027-01-01), same stack/manner as alerts.
				_open_quest_window(quest_id)
				return
			if key == "trader_docked" and _main != null:
				# Trader alert opens the shop, not a camera jump
				# (Matt, 2026-12-29).
				_main.open_trader_inspector()
				return
			var cell: Vector2i = _alert_cells.get(key, Vector2i(-1, -1))
			if cell != Vector2i(-1, -1) and _main != null:
				_main.center_camera_on_cell(cell)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			if int(_alert_quest_ids.get(key, 0)) > 0:
				return  # quest alerts are not dismissible; decline in the window
			_dismissed_alerts[key] = true
			if _alert_rows.has(key):
				(_alert_rows[key] as PanelContainer).visible = false


## The bar shell in ui.tscn is anchored top-wide; its height
## follows the content so wrapped groups (narrow window) grow the
## bar instead of clipping. The paused pill hangs below it.
func _fit_bar_height() -> void:
	var vbox: VBoxContainer = %VBox
	var height: float = vbox.get_combined_minimum_size().y + 16.0
	%TopBar.offset_bottom = height
	if _alert_stack != null:
		_alert_stack.offset_top = height + 6.0
	_paused_pill.offset_top = height + 6.0
	_paused_pill.offset_bottom = height + 40.0


func _build_bar() -> void:
	var vbox: VBoxContainer = %VBox
	vbox.add_theme_constant_override("separation", 6)
	# One horizontal row: two minimum-width boxes with
	# the agent count chips directly right of them, an
	# expanding spacer holding the empty middle, then
	# the Menu/Ledger column at the extreme right edge
	# (Matt, 2026-12-20). The spacer is the row's ONLY
	# expanding child; boxes and chips are fixed width.
	# (The 2026-12-16 two-row bug was a spacer beside an
	# expanding flow splitting the slack — the group row
	# does not expand now, so the spacer takes it all.)
	# Bar height is the Menu/Ledger column (52 + 8 + 52 =
	# 112): three rows of icon rows / chips distribute
	# through it (rows and chips expand vertically), so
	# nothing sits in a fourth row and no dead space opens
	# inside the boxes.
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", GROUP_SEP)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(row)
	var groups := HBoxContainer.new()
	groups.add_theme_constant_override("separation", GROUP_SEP)
	groups.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(groups)

	# First box (Matt, 2026-12-20; independent rows
	# 2026-12-24), no title. Three rows, each sized on
	# its own — no shared grid columns, so Time's width
	# cannot move anything below it:
	#   Time       Speed
	#   Rep        Power     Credits   (equal thirds)
	#   Shuttle    (full width)
	# Each row expands vertically, so the three bands
	# stay even with the second box and chips.
	var first := _box(groups, FIRST_BOX_W)
	first.add_theme_constant_override("margin_left", FIRST_BOX_MARGIN)
	first.add_theme_constant_override("margin_right", FIRST_BOX_MARGIN)
	var first_rows := _column(first)
	var first_row1 := HBoxContainer.new()
	first_row1.add_theme_constant_override("separation", 8)
	first_row1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	first_row1.size_flags_vertical = Control.SIZE_EXPAND_FILL
	first_rows.add_child(first_row1)
	_time_value = _icon_pair(first_row1, ICON_TIME, "Time", false, FIRST_BOX_TIME_W)
	# Time keeps its own width; Speed sits beside it
	# rather than being pushed to the right edge.
	_time_value.get_parent().size_flags_horizontal = Control.SIZE_FILL
	_speed_button = _button(first_row1, "1x", _on_speed_cycle)
	_speed_button.flat = true
	_speed_button.icon = ICON_SPEED_1
	_speed_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_speed_button.add_theme_font_size_override("font_size", 15)
	_speed_button.add_theme_color_override("font_color", VALUE_COLOR)
	_speed_button.custom_minimum_size = Vector2(SPEED_BUTTON_W, 24)
	_speed_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_speed_button.tooltip_text = "Game speed: 1x (click to cycle)"
	# No avg-satisfaction row (Matt, 2026-12-20): it is
	# the second line of the reputation icon's tooltip,
	# filled live in refresh(); keep_icon stores the
	# icon rect so refresh can rewrite the tooltip.
	var first_row2 := HBoxContainer.new()
	first_row2.add_theme_constant_override("separation", FIRST_BOX_COL_SEP)
	first_row2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	first_row2.size_flags_vertical = Control.SIZE_EXPAND_FILL
	first_rows.add_child(first_row2)
	_rep_value = _icon_pair(first_row2, ICON_REPUTATION,
		"Reputation\nAvg guest satisfaction: --", true, FIRST_BOX_ROW2_COL_W)
	_power_value = _icon_pair(first_row2, ICON_POWER, "Power", false, FIRST_BOX_ROW2_COL_W)
	_credits_value = _icon_pair(first_row2, ICON_CREDITS, "Credits", false, FIRST_BOX_ROW2_COL_W)
	_arrival_value = _icon_pair(first_rows, ICON_SHUTTLE, "Shuttles")
	# Second box, one column (Matt, 2026-12-20), no
	# title: Tool, Jobs, View stacked. Rows expand
	# vertically over the box height, labels centred.
	var second := _box(groups, SECOND_BOX_W)
	var second_rows := _column(second)
	_tool_value = _pair(second_rows, "TOOL", true)
	_jobs_label = _pair(second_rows, "JOBS")
	_view_value = _pair(second_rows, "VIEW")

	# Agent count chips, two columns (Matt, 2026-12-20):
	# Staff/Bots/Guests, then Raiders/Cats/Rats — bots
	# broken out of the Staff chip. Directly right of
	# the smaller boxes. Each chip expands vertically (see
	# _chip), so the three rows distribute over the full
	# bar height with no dead space above the list;
	# SIZE_EXPAND_FILL vertically stretches the columns
	# to the row height. No Call shuttle button;
	# G calls a shuttle.
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", 6)
	# Fixed width, like the boxes.
	chips.size_flags_horizontal = Control.SIZE_FILL
	chips.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chips.custom_minimum_size.y = 2 * MENU_H + GROUP_SEP
	groups.add_child(chips)
	var chips_col := _column(chips, 6)
	_staff_chip = _chip(chips_col)
	_bots_chip = _chip(chips_col)
	_guests_chip = _chip(chips_col)
	var chips_col_2 := _column(chips, 6)
	_raiders_chip = _chip(chips_col_2)
	_cats_chip = _chip(chips_col_2)
	_rats_chip = _chip(chips_col_2)

	# Empty middle (Matt, 2026-12-20): expanding spacer
	# between the left cluster and Menu/Ledger, the
	# station showing through clear (no backdrop,
	# Matt, 2026-12-20).
	var bar_spacer := Control.new()
	bar_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bar_spacer)

	# Menu button at the extreme right edge (Matt,
	# 2026-12-16): enlarged, top-aligned in its own column
	# so it sits in the bar's top-right corner, and
	# light-filled with dark text — an important button,
	# easy to pick out against the dark bar. Ledger button
	# directly under it (Matt, 2026-12-18), same size and
	# column but standard dark style to match the other
	# top-bar buttons, so Menu still stands out alone:
	# the column stays MENU_W wide, so
	# the left cluster loses no width. The column
	# (52 + 8 + 52 = 112) sets the condensed bar's height;
	# the three icon/chip rows distribute through it.
	var menu_box := VBoxContainer.new()
	menu_box.alignment = BoxContainer.ALIGNMENT_BEGIN
	menu_box.add_theme_constant_override("separation", GROUP_SEP)
	menu_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(menu_box)
	_big_button(menu_box, "Menu", _on_menu_button, true)
	_big_button(menu_box, "Ledger", _on_ledger_button)

	# Paused pill: centred banner under the bar, not a text line.
	_paused_pill = PanelContainer.new()
	_paused_pill.add_theme_stylebox_override("panel", _panel_style(
		Color(0.12, 0.10, 0.02, 0.92), Color(1.0, 0.85, 0.2, 0.8)))
	_paused_pill.anchor_left = 0.5
	_paused_pill.anchor_right = 0.5
	_paused_pill.offset_left = -170.0
	_paused_pill.offset_right = 170.0
	_paused_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_paused_pill.visible = false
	var pill_label := _label(_paused_pill, "PAUSED — press Space to resume", 14,
		Color(1.0, 0.85, 0.2))
	pill_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(_paused_pill)

	# Alert stack (Matt, 2026-12-29): top-left under the bar,
	# rows shrink to their text. The stack itself ignores the
	# mouse; only the rows take clicks.
	_alert_stack = VBoxContainer.new()
	_alert_stack.add_theme_constant_override("separation", 4)
	_alert_stack.anchor_left = 0.0
	_alert_stack.anchor_top = 0.0
	_alert_stack.offset_left = BAR_MARGIN
	_alert_stack.offset_right = BAR_MARGIN + 448
	_alert_stack.offset_top = 118.0
	_alert_stack.offset_bottom = 718.0
	_alert_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_alert_stack)

	# Fuel price-history panel: hidden until the Stores FUEL
	# Chart button opens it; refresh() feeds it while visible.
	# Movable by its header, X at the top right closes (Matt,
	# 2026-12-15) — no big Close button at the bottom. The
	# trader-shop chart stays embedded in the inspector (the
	# buying decision happens there); this panel is the
	# standalone top-bar one.
	_fuel_panel = PanelContainer.new()
	_fuel_panel.add_theme_stylebox_override("panel", _panel_style(Color(0.05, 0.06, 0.09, 0.95), PANEL_BORDER))
	_fuel_panel.anchor_left = 0.5
	_fuel_panel.anchor_top = 0.5
	_fuel_panel.anchor_right = 0.5
	_fuel_panel.anchor_bottom = 0.5
	_fuel_panel.offset_left = -230.0
	_fuel_panel.offset_right = 230.0
	_fuel_panel.offset_top = -125.0
	_fuel_panel.offset_bottom = 125.0
	_fuel_panel.visible = false
	var fuel_box := VBoxContainer.new()
	fuel_box.add_theme_constant_override("separation", 6)
	_fuel_panel.add_child(fuel_box)
	var fuel_header := HBoxContainer.new()
	fuel_header.add_theme_constant_override("separation", 8)
	fuel_header.mouse_filter = Control.MOUSE_FILTER_STOP
	fuel_header.gui_input.connect(_on_fuel_header_gui_input)
	fuel_box.add_child(fuel_header)
	_label(fuel_header, "Fuel price history", 14, VALUE_COLOR)
	var fuel_spacer := Control.new()
	fuel_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fuel_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fuel_header.add_child(fuel_spacer)
	var fuel_close := Button.new()
	fuel_close.text = "X"
	fuel_close.focus_mode = Control.FOCUS_NONE
	fuel_close.pressed.connect(_on_fuel_close)
	fuel_header.add_child(fuel_close)
	_fuel_chart = FuelChartControl.new()
	fuel_box.add_child(_fuel_chart)
	add_child(_fuel_panel)

	# Ledger panel before the menu overlay, so the overlay
	# (later child) draws over it when Menu opens with the
	# ledger up.
	_build_ledger()
	_build_quest_window()
	_build_menu()


# --- Pause menu ------------------------------------------------------
#
# Menu button (Matt, 2026-12-16): centred overlay over a dimmed
# station. Main owns pause state (open pauses, close restores
# the prior state); this layer owns the overlay and its pages.
# The UI is process_mode Always (ui.tscn), so buttons work
# while the tree is paused. Guide pages are GUIDE_SECTIONS
# (Matt, 2026-12-19); Save/Load are disabled stubs until save/load
# is designed as its own system. Quit asks first, because
# quitting loses the station.

func _on_menu_button() -> void:
	if _main != null:
		_main.open_menu()


## Speed icon click cycles 1x -> 2x -> 3x -> 1x while
## running (Matt, 2026-12-24); while paused it resumes at
## the previous speed instead — pause is separate from
## speed in Main, so toggling pause restores it exactly.
## Spacebar toggles pause the same way. Hotkeys -/= set
## the stored speed directly, including while paused
## (staying paused; the resume tooltip and the text on
## resume show the new speed). refresh() repaints icon,
## text and tooltip either way.
func _on_speed_cycle() -> void:
	if _main != null:
		if _main.is_paused():
			_main.toggle_pause()
		else:
			var speed: float = _main.get_game_speed()
			_main.set_game_speed(float(int(speed) % 3 + 1))
	refresh()


func _speed_icon(speed: int) -> Texture2D:
	match speed:
		2:
			return ICON_SPEED_2
		3:
			return ICON_SPEED_3
		_:
			return ICON_SPEED_1


func show_menu() -> void:
	_show_menu_page("main")
	_menu_overlay.visible = true


func hide_menu() -> void:
	_menu_overlay.visible = false


func is_menu_open() -> bool:
	return _menu_overlay != null and _menu_overlay.visible


func _show_menu_page(page: String) -> void:
	for key in _menu_pages:
		(_menu_pages[key] as Control).visible = String(key) == page
	if page == "hotkeys":
		_rebinding = ""
		_refresh_hotkey_page("Click a key, then press the new key. Escape cancels.")
	# Guide and Hotkeys pages get a wider, taller panel;
	# every other page keeps the compact menu size.
	if _menu_panel != null:
		var guide: bool = page == "guide" or page.begins_with("guide_") or page == "hotkeys"
		_menu_panel.offset_left = -300.0 if guide else -210.0
		_menu_panel.offset_right = 300.0 if guide else 210.0
		_menu_panel.offset_top = -290.0 if guide else -230.0
		_menu_panel.offset_bottom = 290.0 if guide else 230.0


func _on_resume_button() -> void:
	if _main != null:
		_main.close_menu()


func _on_quit_confirmed() -> void:
	if _main != null:
		_main.quit_game()


func _build_menu() -> void:
	_menu_overlay = ColorRect.new()
	_menu_overlay.color = Color(0.0, 0.0, 0.0, 0.55)
	_menu_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu_overlay.visible = false
	add_child(_menu_overlay)

	var panel := PanelContainer.new()
	_menu_panel = panel
	panel.add_theme_stylebox_override("panel", _panel_style(
		Color(0.05, 0.06, 0.09, 0.97), PANEL_BORDER))
	panel.anchor_left = 0.5
	panel.anchor_top = 0.5
	panel.anchor_right = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -210.0
	panel.offset_right = 210.0
	panel.offset_top = -230.0
	panel.offset_bottom = 230.0
	_menu_overlay.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	panel.add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)
	var title := _label(root, "SPACE STATION HOTEL", 16, VALUE_COLOR)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	# Main page: Resume first, then the menu options.
	var main_page := _menu_page(root, "main")
	_button(main_page, "Resume", _on_resume_button)
	_button(main_page, "Guide", func() -> void: _show_menu_page("guide"))
	_button(main_page, "Hotkeys", func() -> void: _show_menu_page("hotkeys"))
	var save_button := _button(main_page, "Save (coming soon)", func() -> void: pass)
	save_button.disabled = true
	var load_button := _button(main_page, "Load (coming soon)", func() -> void: pass)
	load_button.disabled = true
	_button(main_page, "Quit", func() -> void: _show_menu_page("quit"))

	# Guide (Matt, 2026-12-19): the six sections already in
	# place, each a button to its own page; every page has
	# scrolling text and a Back button at the bottom
	# returning to the section list.
	var guide_page := _menu_page(root, "guide")
	_label(guide_page, "Guide", 15, VALUE_COLOR)
	for i in GUIDE_SECTIONS.size():
		var entry: Array = GUIDE_SECTIONS[i]
		var page_key := "guide_%d" % i
		_button(guide_page, String(entry[0]),
			_show_menu_page.bind(page_key))
	var guide_spacer := Control.new()
	guide_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	guide_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	guide_page.add_child(guide_spacer)
	_menu_back(guide_page)
	for i in GUIDE_SECTIONS.size():
		var entry: Array = GUIDE_SECTIONS[i]
		var section_page := _menu_page(root, "guide_%d" % i)
		_label(section_page, String(entry[0]), 15, VALUE_COLOR)
		var scroll := ScrollContainer.new()
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		section_page.add_child(scroll)
		# Right gutter the text never uses, so the scroll bar
		# overlays empty space instead of the words (the
		# ledger totals lesson).
		var text_margin := MarginContainer.new()
		text_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text_margin.add_theme_constant_override("margin_right", 18)
		scroll.add_child(text_margin)
		var body := _label(text_margin, String(entry[1]), 13, SUB_COLOR)
		body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_menu_back(section_page, "Back", "guide")

	# Hotkeys page: one row per rebindable action (label +
	# current key button), fixed keys listed under, reset at
	# the bottom. Rows scroll so the page fits the panel at
	# any action count; right gutter keeps the scroll bar off
	# the buttons (ledger lesson).
	var hotkeys_page := _menu_page(root, "hotkeys")
	_label(hotkeys_page, "Hotkeys", 15, VALUE_COLOR)
	_hotkey_note = _label(hotkeys_page, "", 12, SUB_COLOR)
	var hotkey_scroll := ScrollContainer.new()
	hotkey_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hotkey_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	hotkeys_page.add_child(hotkey_scroll)
	var hotkey_rows := VBoxContainer.new()
	hotkey_rows.add_theme_constant_override("separation", 6)
	hotkey_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hotkey_scroll.add_child(hotkey_rows)
	for action in HotkeyBindings.actions():
		var action_name := String(action)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hotkey_rows.add_child(row)
		var name_label := _label(row, HotkeyBindings.label(action_name), 13, VALUE_COLOR)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var bind_button := _button(row, "", _on_rebind_button.bind(action_name))
		bind_button.custom_minimum_size.x = 130
		_hotkey_buttons[action_name] = bind_button
	for entry in FIXED_HOTKEYS:
		var pair: Array = entry
		var fixed_row := HBoxContainer.new()
		fixed_row.add_theme_constant_override("separation", 10)
		fixed_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hotkey_rows.add_child(fixed_row)
		var fixed_name := _label(fixed_row, String(pair[1]), 13, SUB_COLOR)
		fixed_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var fixed_key := _label(fixed_row, String(pair[0]), 13, SUB_COLOR)
		fixed_key.custom_minimum_size.x = 130
		fixed_key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(hotkeys_page, "Reset to defaults", _on_reset_hotkeys)
	_menu_back(hotkeys_page)

	# Quit confirm: no autosave, quitting loses the station.
	var quit_page := _menu_page(root, "quit")
	_label(quit_page, "Quit to desktop?", 15, VALUE_COLOR)
	_label(quit_page, "There is no autosave yet —\nthe station will be lost.", 13, SUB_COLOR)
	_button(quit_page, "Quit", _on_quit_confirmed)
	_menu_back(quit_page, "Cancel")


func _menu_page(parent: Container, page: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.visible = false
	parent.add_child(box)
	_menu_pages[page] = box
	return box


func _menu_back(parent: Container, text: String = "Back",
		target: String = "main") -> void:
	_button(parent, text, _show_menu_page.bind(target))


func _on_rebind_button(action: String) -> void:
	_rebinding = action
	_refresh_hotkey_page("Press a key for %s — Escape cancels." % HotkeyBindings.label(action))


func _on_reset_hotkeys() -> void:
	_rebinding = ""
	HotkeyBindings.reset_defaults()
	_refresh_hotkey_page("Hotkeys reset to defaults.")


func _refresh_hotkey_page(note: String) -> void:
	if _hotkey_note != null:
		_hotkey_note.text = note
	for action in _hotkey_buttons:
		var button := _hotkey_buttons[action] as Button
		if String(action) == _rebinding:
			button.text = "Press a key..."
		else:
			button.text = HotkeyBindings.key_name(HotkeyBindings.key_for(String(action)))


# --- Quest window (QUESTS_FACTION_REP, Matt 2027-01-01) --------------
# Clicking a quest alert opens this centred window: requirements,
# time to complete, reputation effects, reward choices, and a
# Decline option whose hover tooltip shows the reputation malus.
# Reward buttons are listed from the offer on and enabled when
# the quest completes (choice at completion).

func _build_quest_window() -> void:
	_quest_panel = PanelContainer.new()
	_quest_panel.add_theme_stylebox_override("panel", _panel_style(
		Color(0.05, 0.06, 0.09, 0.95), PANEL_BORDER))
	_quest_panel.anchor_left = 0.5
	_quest_panel.anchor_top = 0.5
	_quest_panel.anchor_right = 0.5
	_quest_panel.anchor_bottom = 0.5
	_quest_panel.offset_left = -300.0
	_quest_panel.offset_right = 300.0
	_quest_panel.offset_top = -280.0
	_quest_panel.offset_bottom = 280.0
	_quest_panel.visible = false
	add_child(_quest_panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	_quest_panel.add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	root.add_child(header)
	_quest_icon = TextureRect.new()
	_quest_icon.custom_minimum_size = Vector2(28, 28)
	_quest_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_quest_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_quest_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(_quest_icon)
	_quest_title = _label(header, "Quest", 17, VALUE_COLOR)
	var header_spacer := Control.new()
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(header_spacer)
	_button(header, "X", _close_quest_window)
	_quest_faction = _quest_wrap_label(root, 13, SUB_COLOR)
	_quest_objective = _quest_wrap_label(root, 14, VALUE_COLOR)
	_quest_time = _quest_wrap_label(root, 13, SUB_COLOR)
	_label(root, "Reputation effects", 14, VALUE_COLOR)
	_quest_rep_effects = _quest_wrap_label(root, 13, SUB_COLOR)
	_label(root, "Reward choices (choose one on completion)", 14, VALUE_COLOR)
	for choice in ["cash", "reputation", "applicant", "discount"]:
		var reward_button := _button(root, choice, _on_quest_reward.bind(choice))
		reward_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_quest_reward_buttons[choice] = reward_button
	var quest_actions := HBoxContainer.new()
	quest_actions.add_theme_constant_override("separation", 8)
	root.add_child(quest_actions)
	_quest_accept_button = _button(quest_actions, "Accept quest", _on_quest_accept)
	_quest_decline_button = _button(quest_actions, "Decline", _on_quest_decline)
	_quest_abandon_button = _button(quest_actions, "Abandon quest", _on_quest_abandon)
	_button(quest_actions, "Close", _close_quest_window)


func _quest_wrap_label(parent: Container, size: int, color: Color) -> Label:
	var label := _label(parent, "", size, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _open_quest_window(quest_id: int) -> void:
	_quest_id = quest_id
	_quest_panel.visible = true
	_refresh_quest_window()


func _close_quest_window() -> void:
	_quest_panel.visible = false
	_quest_id = 0


func _refresh_quest_window() -> void:
	if _main == null or _quest_id <= 0:
		_close_quest_window()
		return
	var payload: Dictionary = _main.get_quest_window(_quest_id)
	if payload.is_empty():
		_close_quest_window()
		return
	var faction: int = int(payload["faction"])
	_quest_icon.texture = FACTION_ICONS[faction]
	_quest_title.text = "%s (%s)" % [String(payload["title"]), String(payload["rarity"])]
	_quest_faction.text = "%s — reputation %d (%s)" % [
		String(payload["faction_name"]), int(round(float(payload["rep"]))),
		String(payload["standing"])]
	_quest_objective.text = String(payload["objective"])
	_quest_time.text = String(payload["time_text"])
	_quest_rep_effects.text = String(payload["rep_effects"])
	var state: String = String(payload["state"])
	(_quest_reward_buttons["cash"] as Button).text = "Cash: %dcr" % int(payload["cash"])
	(_quest_reward_buttons["reputation"] as Button).text = "Reputation: +%d %s" % [
		int(payload["rep_reward"]), String(payload["faction_name"])]
	(_quest_reward_buttons["applicant"] as Button).text = String(payload["applicant_text"])
	(_quest_reward_buttons["discount"] as Button).text = String(payload["discount_text"])
	for choice in _quest_reward_buttons:
		(_quest_reward_buttons[choice] as Button).disabled = state != "reward"
	_quest_accept_button.visible = state == "offer"
	_quest_decline_button.visible = state == "offer"
	_quest_decline_button.tooltip_text = String(payload["decline_tooltip"])
	_quest_abandon_button.visible = state == "active"
	_quest_abandon_button.tooltip_text = String(payload["abandon_tooltip"])


func _on_quest_accept() -> void:
	if _main != null:
		_main.accept_quest(_quest_id)
	_refresh_quest_window()


func _on_quest_decline() -> void:
	if _main != null:
		_main.decline_quest(_quest_id)
	_close_quest_window()


func _on_quest_abandon() -> void:
	if _main != null:
		_main.abandon_quest(_quest_id)
	_close_quest_window()


func _on_quest_reward(choice: String) -> void:
	if _main != null and bool(_main.claim_quest_reward(_quest_id, choice)):
		_close_quest_window()
	else:
		_refresh_quest_window()


# --- Ledger panel ----------------------------------------------------
#
# Ledger button under Menu (Matt, 2026-12-18): totals panel,
# rows in LEDGER_ROWS, values from Main.get_ledger(). Unlike the
# menu it does not pause: the station keeps running behind
# the centred panel. Dismissed by the X, by Escape (see
# _input), or by clicking Ledger again (toggle, like the
# fuel chart panel).

func _on_ledger_button() -> void:
	if _ledger_panel != null:
		_ledger_panel.visible = not _ledger_panel.visible
		if _ledger_panel.visible:
			_refresh_ledger()


func _on_ledger_close() -> void:
	hide_ledger()


func hide_ledger() -> void:
	if _ledger_panel != null:
		_ledger_panel.visible = false


func is_ledger_open() -> bool:
	return _ledger_panel != null and _ledger_panel.visible


## Ledger rows (Matt, 2026-12-18): [label, key, indent] or
## ["section", title]. Keys match Main.get_ledger(); a key
## Main has not counted yet reads 0.
const LEDGER_ROWS := [
	["Station size", "station_size", 0],
	["Room count", "room_count", 0],
	["Renowned rooms", "renowned_rooms", 0],
	["Most expensive room", "most_expensive_room", 0],
	["section", "Earnings"],
	["Total", "earn_total", 1],
	["Dining", "earn_dining", 1],
	["Entertainment", "earn_entertainment", 1],
	["Lodging", "earn_lodging", 1],
	["Medical Treatment", "earn_medical", 1],
	["Fuel", "earn_fuel", 1],
	["Tips", "earn_tips", 1],
	["Raider Bounty", "earn_bounty", 1],
	["Quests", "earn_quests", 1],
	["section", "Expenses"],
	["Total", "expense_total", 1],
	["Wages", "expense_wages", 1],
	["Construction", "expense_construction", 1],
	["Trade unlocks", "expense_trade_unlocks", 1],
	["Food", "expense_food", 1],
	["Fuel", "expense_fuel", 1],
	["Staff Expenses", "expense_staff_expenses", 1],
	["section", "Guest visits"],
	["Shuttles docked", "shuttles_docked", 1],
	["Meals served", "meals_served", 1],
	["Entertainment given", "entertainment_given", 1],
	["Overnight stays", "overnight_stays", 1],
	["VIPs", "visits_vips", 1],
	["Diners", "visits_diners", 1],
	["Truckers", "visits_truckers", 1],
	["Gamblers", "visits_gamblers", 1],
	["Leisure Seekers", "visits_leisure", 1],
	["Lodgers", "visits_lodgers", 1],
	["Revellers", "visits_revellers", 1],
	["Overnight Travellers", "visits_overnight", 1],
	["Traders", "visits_traders", 1],
	["section", "Events"],
	["Micrometeorite impacts", "event_meteorite", 1],
	["VIP arrivals", "event_vip", 1],
	["Food poisonings", "event_bad_food", 1],
	["Raids", "event_raiders", 1],
	["Generator explosions", "event_generator_explosion", 1],
	["Reactor explosions", "event_reactor_explosion", 1],
	["Blue solar flares", "event_blue_flare", 1],
	["Red solar flares", "event_red_flare", 1],
	["Price shocks", "event_price_shock", 1],
	["Rat infestations", "event_rat_infestation", 1],
	["Fuel self-replications", "event_self_replicating_fuel", 1],
	["Food self-replications", "event_self_replicating_food", 1],
	["Skilled applicants", "event_skilled_applicant", 1],
	["Raiders killed", "raiders_killed", 0],
	["Staff killed", "staff_killed", 0],
	["Guests killed", "guests_killed", 0],
	["Rats killed", "rats_killed", 0],
	["Messes cleaned", "messes_cleaned", 0],
	["Cats pet", "cats_pet", 0],
	["Staff hired", "staff_hired", 0],
	["Staff fired", "staff_fired", 0],
	["Bots purchased", "bots_purchased", 0],
	["Services stolen", "services_stolen", 0],
	["Machines repaired", "machines_repaired", 0],
	["section", "Factions"],
	["Outer Fleet", "faction_0", 1],
	["Rim Confederacy", "faction_1", 1],
	["Symber Corporation", "faction_2", 1],
	["Tiankong Zhi Ren", "faction_3", 1],
	["Quests completed", "quests_completed", 1],
	["Quests failed", "quests_failed", 1],
	["Quests declined/expired", "quests_declined", 1],
	["Licence discount", "licence_discount", 1],
]


func _refresh_ledger() -> void:
	if _main == null:
		return
	var data: Dictionary = _main.get_ledger()
	for key in _ledger_values.keys():
		var label: Label = _ledger_values[key]
		label.text = String(data.get(key, "0"))


func _build_ledger() -> void:
	_ledger_panel = PanelContainer.new()
	_ledger_panel.add_theme_stylebox_override("panel", _panel_style(
		Color(0.05, 0.06, 0.09, 0.95), PANEL_BORDER))
	_ledger_panel.anchor_left = 0.5
	_ledger_panel.anchor_top = 0.5
	_ledger_panel.anchor_right = 0.5
	_ledger_panel.anchor_bottom = 0.5
	# 560 wide (Matt, 2026-12-18: expanded a bit so the
	# scroll bar does not eat into the number totals).
	_ledger_panel.offset_left = -280.0
	_ledger_panel.offset_right = 280.0
	_ledger_panel.offset_top = -330.0
	_ledger_panel.offset_bottom = 330.0
	_ledger_panel.visible = false
	add_child(_ledger_panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	_ledger_panel.add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)
	# Header row: title left, X at the top right (fuel panel
	# pattern). The spacer is inside this panel, not beside
	# the top bar row, so it cannot affect the bar layout.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	root.add_child(header)
	_label(header, "Ledger", 16, VALUE_COLOR)
	var header_spacer := Control.new()
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(header_spacer)
	_button(header, "X", _on_ledger_close)
	# Scrollable rows: totals only for now (Matt, 2026-12-18);
	# over-time tabs can sit above this list later.
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	# Right gutter inside the scroll area: the vertical
	# scroll bar overlays the scroll container's right edge,
	# so reserve 24px the rows never use and the
	# right-aligned totals end clear of the bar instead of
	# underneath it (Matt, 2026-12-18).
	var rows_margin := MarginContainer.new()
	rows_margin.add_theme_constant_override("margin_right", 24)
	rows_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rows_margin)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 3)
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows_margin.add_child(rows)
	for entry_v in LEDGER_ROWS:
		var entry: Array = entry_v
		if String(entry[0]) == "section":
			var section := _label(rows, String(entry[1]), 15, VALUE_COLOR)
			section.add_theme_constant_override("line_spacing", 6)
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		rows.add_child(row)
		var caption := _label(row, String(entry[0]), 13, SUB_COLOR)
		if int(entry[2]) > 0:
			caption.add_theme_constant_override("line_spacing", 0)
			caption.text = "    " + caption.text
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(spacer)
		var value := _label(row, "0", 13, VALUE_COLOR)
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_ledger_values[String(entry[1])] = value


## One title-less box (Matt, 2026-12-20): panel
## background, caller adds its columns/row to the
## returned margin. Fixed minimum width, no stretch
## (Matt, 2026-12-20: shrink to minimum sizes, empty
## middle) — content minimums still win if a value
## outgrows the constant, so nothing clips. Values
## left-align; any spare width inside the box lands
## right of the value in the expanding column/pair.
func _box(parent: Container, width: int) -> MarginContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _panel_style(PANEL_BG, PANEL_BORDER))
	# Minimum height = Menu/Ledger column (52 + 8 + 52):
	# the row sizes to its tallest child, so without
	# this the boxes would sit ~81px tall with dead space
	# under them beside the 112px column.
	panel.custom_minimum_size = Vector2(width, 2 * MENU_H + GROUP_SEP)
	panel.size_flags_horizontal = Control.SIZE_FILL
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(margin)
	return margin


## A vertical column of rows/chips inside a box or the
## chips cluster. Rows/chips expand vertically inside it
## and distribute over the box height.
func _column(parent: Container, separation: int = 2) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", separation)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(column)
	return column


## A "LABEL  value" row: muted small label at its natural
## width (the old fixed 86px caption column went with the
## condensed second box, Matt, 2026-12-20),
## larger bright value. The row expands vertically so it
## fills its box height, labels centred. expand takes
## the spare width (Tool pair). Returns the value label
## for refresh() to fill.
func _pair(parent: Container, label_text: String,
		expand: bool = false) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if expand:
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row)
	var caption := _label(row, label_text, 11, HEADER_COLOR)
	caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var value := _label(row, "--", 15, VALUE_COLOR)
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return value


## An icon row: ICON_SIZE square icon where _pair puts its
## caption, tooltip naming the row, value beside it.
## Returns the value label for refresh() to fill. Nearest
## filter keeps the pixel art crisp; IGNORE_SIZE lets the
## rect (ICON_SIZE) rule if the art size changes later.
## The icon keeps the default mouse filter so its tooltip
## shows; the row around it ignores the mouse as usual.
## The row expands vertically so the column's rows
## distribute over the bar height, value centred.
## keep_icon stores the rect in _rep_icon (reputation
## only) so refresh() can rewrite its live tooltip.
func _icon_pair(parent: Container, icon: Texture2D, tooltip: String,
		keep_icon: bool = false, cell_width: int = 0, font_size: int = 15) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4 if cell_width > 0 else 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if cell_width > 0:
		# Fixed grid cell: icon+value left-aligned inside
		# its fixed column (Matt, 2026-12-24).
		row.custom_minimum_size.x = cell_width
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row)
	var rect := TextureRect.new()
	rect.texture = icon
	rect.custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rect.tooltip_text = tooltip
	if keep_icon:
		_rep_icon = rect
	row.add_child(rect)
	var value := _label(row, "--", font_size, VALUE_COLOR)
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if cell_width > 0:
		value.clip_text = true
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return value


func _chip(parent: Container) -> Label:
	var panel := PanelContainer.new()
	# Each chip expands vertically so the three chip rows
	# fill the bar height between them (Matt, 2026-12-17:
	# no dead space above the agent list).
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _panel_style(PANEL_BG, PANEL_BORDER))
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 3)
	margin.add_theme_constant_override("margin_bottom", 3)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(margin)
	var label := _label(margin, "--", 12, VALUE_COLOR)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label


func _button(parent: Container, text: String, handler: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(handler)
	parent.add_child(button)
	return button


## The big top-right buttons (Menu, and Ledger under it —
## Matt, 2026-12-18: about the same size). One helper owns
## the MENU_* size/font so the two can never drift apart.
## Only Menu is light-filled (light = true): an important
## button that stands out. Ledger keeps the standard dark
## theme style of the other top-bar buttons (Events,
## Chart), so no stylebox/font-colour overrides for it.
## Fixed size: no expand flags, so the column stays
## MENU_W wide and the boxes/chips keep their width.
func _big_button(parent: Container, text: String,
		handler: Callable, light: bool = false) -> Button:
	var button := _button(parent, text, handler)
	button.custom_minimum_size = Vector2(MENU_W, MENU_H)
	button.add_theme_font_size_override("font_size", MENU_FONT)
	if light:
		button.add_theme_stylebox_override("normal",
			_panel_style(MENU_BG, MENU_TEXT))
		button.add_theme_stylebox_override("hover",
			_panel_style(MENU_BG_HOVER, MENU_TEXT))
		button.add_theme_stylebox_override("pressed",
			_panel_style(MENU_BG_PRESSED, MENU_TEXT))
		button.add_theme_color_override("font_color", MENU_TEXT)
		button.add_theme_color_override("font_hover_color", MENU_TEXT)
		button.add_theme_color_override("font_pressed_color", MENU_TEXT)
	return button


func _label(parent: Container, text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label


func _panel_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	return style
