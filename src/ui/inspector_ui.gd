extends CanvasLayer
## The character menu: a pop-up panel for one agent, opened by
## left-clicking the agent on the map with no tool selected, or by
## clicking its People row. Its own scene (not part of the bottom
## UI) so it can sit in the middle of the screen, off to one side,
## vertically centred on the right edge.
##
## Main instantiates one copy of this scene per open inspector
## (select_person), each bound to its own agent key; the X closes
## just that copy. The panel reads its agent's record
## (get_people()) on every refresh, so it updates live; when the
## agent leaves or dies the key goes stale and the inspector
## closes itself. A light (wall light or lamp) is inspected the
## same way, with a "light:x,y" key: its section has RGB sliders,
## an intensity slider and an on/off button, read from Main.get_light()
## on every refresh, and it closes itself when the light is erased.
## People inspectors are tabbed (Matt, 2026-12-24, option A):
## Overview (trait, thought, needs, wallet, HP, current job),
## Social (full relationship list + recent interaction log with
## opinion deltas), and a third tab by kind — Satisfaction for
## guests (per-cause ledger), Work for staff/bots (skills, work
## speed, meal tier, last job; job priorities live on the
## Schedule tab), Shop for the trader. Bots have no opinion, so
## no Social tab. Raiders/rats/cats and room/light/fuel
## inspectors stay untabbed. Each open copy keeps its own tab.
## No section titles (Matt, 2026-12-20): personality, thought,
## needs and wallet values stand alone, HP reads "100/100 HP".

var _main: Node = null
var _person_key: String = ""  # get_people() key of the agent this copy shows, or "light:x,y" for a light
var _light_anchor := Vector2i(-1, -1)
var _light_is_wall := false  # wall-light overlay vs lamp sharing the cell  # light cell when this copy inspects a light, else (-1,-1)
var _fuel_anchor := Vector2i(-1, -1)  # tank anchor when this copy inspects a fuel tank, else (-1,-1)
var _fuel_qty := 10  # trader-shop fuel quantity the +/- buttons adjust
var _tab := "overview"  # this copy's tab: "overview" | "social" | "third" (Satisfaction/Work/Shop by kind)
var _insp: Dictionary = {}  # inspector control name String -> Control, built once
var _dragging := false
var _drag_offset := Vector2.ZERO  # panel position minus the mouse position at drag start

func bind(main: Node, key: String, cascade_index: int) -> void:
	_main = main
	_person_key = key
	if key.begins_with("walllight:") or key.begins_with("light:"):
		_light_is_wall = key.begins_with("walllight:")
		var parts: PackedStringArray = key.trim_prefix("walllight:").trim_prefix("light:").split(",")
		if parts.size() == 2:
			_light_anchor = Vector2i(int(parts[0]), int(parts[1]))
	if key.begins_with("fuel:"):
		var fparts: PackedStringArray = key.trim_prefix("fuel:").split(",")
		if fparts.size() == 2:
			_fuel_anchor = Vector2i(int(fparts[0]), int(fparts[1]))
	_build_inspector()
	_wire_actions()
	# Later inspectors cascade down-left from the first, so they
	# do not stack exactly on top of each other. Capped at four
	# steps; beyond that new ones open on the last cascade spot.
	var c: int = mini(cascade_index, 4)
	var panel: PanelContainer = %InspectorPanel
	panel.offset_left -= 40.0 * c
	panel.offset_top += 40.0 * c
	panel.offset_right -= 40.0 * c
	panel.offset_bottom += 40.0 * c
	refresh()


func _wire_actions() -> void:
	# Called from bind() after the scene tree is ready; kept separate
	# so refresh() never re-connects a signal.
	%InspectorClose.pressed.connect(_on_inspector_close)
	%InspectorPanel.gui_input.connect(_on_panel_gui_input)
	%InspectorHeader.gui_input.connect(_on_header_gui_input)


func _on_inspector_close() -> void:
	if _main != null:
		_main.deselect_person(_person_key)
	refresh()


func _on_panel_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_raise()


func _raise() -> void:
	# Clicking anywhere on the window brings it to the top:
	# select_person() raises the open inspector instead of
	# opening a second one for the same agent.
	if _main != null:
		_main.select_person(_person_key)


# --- Dragging ------------------------------------------------------------
#
# The panel drags by its header (the name bar), like a window. The
# X button is a child of the header and keeps its own clicks, so a
# click on the X closes instead of dragging; the name label ignores
# the mouse (set in the scene) so a click on the name still drags.
# Motion is tracked in _input so a fast drag keeps working after
# the mouse leaves the header.

func _on_header_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_raise()
			_begin_drag(event.global_position)
		else:
			_dragging = false


func _input(event: InputEvent) -> void:
	if not _dragging:
		return
	if event is InputEventMouseMotion:
		var panel: PanelContainer = %InspectorPanel
		panel.position = _clamp_panel_position(event.global_position + _drag_offset)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_dragging = false


func _begin_drag(mouse_global: Vector2) -> void:
	var panel: PanelContainer = %InspectorPanel
	# First drag: pin the panel to absolute viewport coordinates.
	# It starts anchored center-right, which moves with the window;
	# a dragged panel stays where it was dropped.
	if panel.anchor_left != 0.0 or panel.anchor_top != 0.0:
		var global_pos := panel.global_position
		var panel_size := panel.size
		panel.anchor_left = 0.0
		panel.anchor_top = 0.0
		panel.anchor_right = 0.0
		panel.anchor_bottom = 0.0
		panel.offset_left = global_pos.x
		panel.offset_top = global_pos.y
		panel.offset_right = global_pos.x + panel_size.x
		panel.offset_bottom = global_pos.y + panel_size.y
	_dragging = true
	_drag_offset = panel.position - mouse_global


func _clamp_panel_position(pos: Vector2) -> Vector2:
	# Keep the panel reachable: at least 100px visible horizontally
	# and 60px vertically, so it can never be shoved fully off-screen.
	var panel: PanelContainer = %InspectorPanel
	var vp := get_viewport().get_visible_rect().size
	var size := panel.size
	pos.x = clampf(pos.x, -size.x + 100.0, vp.x - 100.0)
	pos.y = clampf(pos.y, -size.y + 60.0, vp.y - 60.0)
	return pos


func _need_bar(parent: Control, letter: String) -> ProgressBar:
	var tag := Label.new()
	tag.text = letter
	tag.add_theme_font_size_override("font_size", 14)
	parent.add_child(tag)
	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(56, 12)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# Fill colour follows the need level (NeedBarColors),
	# set with the value on every refresh.
	NeedBarColors.set_need_value(bar, 0.0)
	parent.add_child(bar)
	return bar


func _build_inspector() -> void:
	var body: VBoxContainer = %InspectorContent
	var personality := Label.new()
	personality.add_theme_font_size_override("font_size", 14)
	body.add_child(personality)
	_insp["personality"] = personality
	# Current thought (Matt, 2026-12-20): guests, staff, bots and
	# the trader, live from the person record on every refresh.
	var thought := Label.new()
	thought.add_theme_font_size_override("font_size", 14)
	thought.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(thought)
	_insp["thought"] = thought
	var needs_row := HBoxContainer.new()
	needs_row.add_theme_constant_override("separation", 8)
	body.add_child(needs_row)
	_insp["rest"] = _need_bar(needs_row, "R")
	_insp["hunger"] = _need_bar(needs_row, "H")
	_insp["rec"] = _need_bar(needs_row, "F")
	_insp["needs_row"] = needs_row
	var sat := Label.new()
	sat.add_theme_font_size_override("font_size", 14)
	body.add_child(sat)
	_insp["sat"] = sat
	var ledger := Label.new()
	ledger.add_theme_font_size_override("font_size", 14)
	ledger.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(ledger)
	_insp["ledger"] = ledger
	var wallet := Label.new()
	wallet.add_theme_font_size_override("font_size", 14)
	body.add_child(wallet)
	_insp["wallet"] = wallet
	var stats := Label.new()
	stats.add_theme_font_size_override("font_size", 14)
	stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(stats)
	_insp["stats"] = stats
	var work := Label.new()
	work.add_theme_font_size_override("font_size", 14)
	work.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(work)
	_insp["work"] = work
	# Body labels, bars and layout containers ignore the mouse, so
	# a click anywhere on the window falls through to the panel
	# and raises it. Only the header (drag) and the X (close) keep
	# their own clicks. The body is built once, so one walk here
	# covers it; refresh() never creates controls.
	for child in %InspectorPanel.get_children():
		if child is Control:
			_ignore_mouse_recursive(child)
	# Tab bar + Social scroll: built after the walk so buttons
	# keep clicks and the scroll keeps its wheel, then moved to
	# the top of the body.
	_build_tabs()
	_build_social()
	# The trader's shop: built AFTER the mouse-ignore walk above,
	# so its buttons keep their clicks (the walk would set them
	# MOUSE_FILTER_IGNORE). It is built for every inspector, but
	# only shown for a trader (see _refresh_shop).
	_build_shop()
	# The light section: built after the walk too, for the same
	# reason — its sliders and button keep their clicks. Built for
	# every inspector, shown only for a light (see refresh()).
	_build_light()
	_build_fuel()


func _build_tabs() -> void:
	var body: VBoxContainer = %InspectorContent
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 4)
	body.add_child(bar)
	body.move_child(bar, 0)
	_insp["tab_bar"] = bar
	for tab_id in ["overview", "social", "third"]:
		var button := Button.new()
		button.toggle_mode = true
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_theme_font_size_override("font_size", 14)
		button.pressed.connect(_on_tab_pressed.bind(tab_id))
		bar.add_child(button)
		_insp["tab_%s" % tab_id] = button


func _on_tab_pressed(tab_id: String) -> void:
	_tab = tab_id
	refresh()


## Social tab: full relationships + interaction log in one
## scroll, so a long list never stretches the fixed panel.
func _build_social() -> void:
	var body: VBoxContainer = %InspectorContent
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 400)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	body.move_child(scroll, 3)  # under tab bar, trait, thought
	_insp["social_scroll"] = scroll
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 10)
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rows)
	var relationships := Label.new()
	relationships.add_theme_font_size_override("font_size", 14)
	relationships.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	relationships.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(relationships)
	_insp["relationships"] = relationships
	var social_log := Label.new()
	social_log.add_theme_font_size_override("font_size", 14)
	social_log.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	social_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(social_log)
	_insp["social_log"] = social_log


## Tab bar state for this kind; returns the effective tab.
## Untabbed kinds (raider/rat/cat) read as Overview.
func _apply_tabs(kind: String) -> String:
	var tabbed: bool = kind == "guest" or kind == "staff" or kind == "bot" or kind == "trader"
	(_insp["tab_bar"] as HBoxContainer).visible = tabbed
	if not tabbed:
		return "overview"
	if kind == "bot" and _tab == "social":
		_tab = "overview"
	var third_text := "Satisfaction" if kind == "guest" else ("Shop" if kind == "trader" else "Work")
	(_insp["tab_overview"] as Button).text = "Overview"
	(_insp["tab_social"] as Button).text = "Social"
	(_insp["tab_social"] as Button).visible = kind != "bot"
	(_insp["tab_third"] as Button).text = third_text
	for tab_id in ["overview", "social", "third"]:
		(_insp["tab_%s" % tab_id] as Button).set_pressed_no_signal(_tab == tab_id)
	return _tab


# The most stock a trader can ever offer: 7 licence rows + 1 weapon
# upgrade + 2 cats + 2 staffbots, trimmed to 10 by Main (see
# MAX_TRADER_STOCK) so the licences are never the rows cut. Rows
# are slots, refilled from the live stock on every refresh: the
# stock shrinks as the player buys, so a slot's index is always
# its index into the current stock.
const MAX_SHOP_ROWS := 10


func _build_shop() -> void:
	var body: VBoxContainer = %InspectorContent
	var shop_head := Label.new()
	shop_head.text = "Trader's stock"
	shop_head.add_theme_font_size_override("font_size", 14)
	shop_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(shop_head)
	_insp["shop_head"] = shop_head
	var credits := Label.new()
	credits.add_theme_font_size_override("font_size", 14)
	credits.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(credits)
	_insp["shop_credits"] = credits
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 200)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	_insp["shop_scroll"] = scroll
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 4)
	scroll.add_child(rows)
	_insp["shop_rows"] = rows
	for i in MAX_SHOP_ROWS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rows.add_child(row)
		var label := Label.new()
		label.add_theme_font_size_override("font_size", 14)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(label)
		var buy := Button.new()
		buy.text = "Buy"
		buy.focus_mode = Control.FOCUS_NONE
		# bind() captures the slot per button; a lambda here would
		# capture the loop variable instead.
		buy.pressed.connect(_on_shop_buy.bind(i))
		row.add_child(buy)
		_insp["shop_row_%d" % i] = row
		_insp["shop_label_%d" % i] = label
		_insp["shop_buy_%d" % i] = buy
	var empty := Label.new()
	empty.text = "Nothing to sell right now — everything is unlocked or the crew is full."
	empty.add_theme_font_size_override("font_size", 14)
	empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(empty)
	_insp["shop_empty"] = empty
	# Fuel buying (Matt, 2026-12-15): quantity stepper, cost,
	# buy button, and the price-history chart — the buying
	# decision happens here, so the chart is in front of the
	# player at that moment. Shown only when fuel is offered
	# (Fuel I owned; see _refresh_shop).
	var fuel_head := Label.new()
	fuel_head.text = "Fuel"
	fuel_head.add_theme_font_size_override("font_size", 14)
	fuel_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(fuel_head)
	_insp["fuel_head"] = fuel_head
	var fuel_label := Label.new()
	fuel_label.add_theme_font_size_override("font_size", 14)
	fuel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	fuel_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(fuel_label)
	_insp["fuel_label"] = fuel_label
	var fuel_row := HBoxContainer.new()
	fuel_row.add_theme_constant_override("separation", 6)
	fuel_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(fuel_row)
	_insp["fuel_row"] = fuel_row
	for step in [-10, -1, 1, 10]:
		var step_button := Button.new()
		step_button.text = "%+d" % step
		step_button.focus_mode = Control.FOCUS_NONE
		step_button.pressed.connect(_on_fuel_qty.bind(step))
		fuel_row.add_child(step_button)
	var fuel_buy := Button.new()
	fuel_buy.text = "Buy fuel"
	fuel_buy.focus_mode = Control.FOCUS_NONE
	fuel_buy.pressed.connect(_on_fuel_buy)
	fuel_row.add_child(fuel_buy)
	_insp["fuel_buy"] = fuel_buy
	var fuel_chart := FuelChartControl.new()
	body.add_child(fuel_chart)
	_insp["fuel_chart"] = fuel_chart
	var dismiss := Button.new()
	dismiss.text = "Send the trader on their way"
	dismiss.focus_mode = Control.FOCUS_NONE
	dismiss.pressed.connect(_on_shop_dismiss)
	body.add_child(dismiss)
	_insp["shop_dismiss"] = dismiss


## The light section: an on/off button, R/G/B sliders and an
## intensity slider. Sliders run 0-100 (colour channels map to
## 0.0-1.0, intensity to 0.0-1.0). Built once; refresh() sets the
## values with set_value_no_signal so a refresh never fires the
## handlers. The labels ignore the mouse (they sit above the panel
## raise-through), the sliders and button keep their clicks.
func _build_light() -> void:
	# The light section starts HIDDEN: it is only for light
	# inspectors, and _refresh_light() shows it. Building it visible
	# meant the button and sliders showed on every agent window
	# until refresh() hid them (Matt, 2026-12-08, still showing).
	var body: VBoxContainer = %InspectorContent
	var head := Label.new()
	head.text = "Light"  # _refresh_light overwrites this with the light's name
	head.add_theme_font_size_override("font_size", 14)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.visible = false
	body.add_child(head)
	_insp["light_head"] = head
	var toggle := Button.new()
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.pressed.connect(_on_light_toggle)
	toggle.visible = false
	body.add_child(toggle)
	_insp["light_toggle"] = toggle
	for channel in ["R", "G", "B"]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.visible = false
		body.add_child(row)
		var tag := Label.new()
		tag.text = channel
		tag.add_theme_font_size_override("font_size", 14)
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(tag)
		var slider := HSlider.new()
		slider.min_value = 0.0
		slider.max_value = 100.0
		slider.step = 1.0
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.value_changed.connect(_on_light_color_changed)
		row.add_child(slider)
		var val := Label.new()
		val.add_theme_font_size_override("font_size", 14)
		val.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(val)
		_insp["light_row_%s" % channel] = row
		_insp["light_%s" % channel] = slider
		_insp["light_%s_val" % channel] = val
	var irow := HBoxContainer.new()
	irow.add_theme_constant_override("separation", 8)
	irow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	irow.visible = false
	body.add_child(irow)
	var itag := Label.new()
	itag.text = "Intensity"
	itag.add_theme_font_size_override("font_size", 14)
	itag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	irow.add_child(itag)
	var islider := HSlider.new()
	islider.min_value = 0.0
	islider.max_value = 100.0
	islider.step = 1.0
	islider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	islider.value_changed.connect(_on_light_intensity_changed)
	irow.add_child(islider)
	var ival := Label.new()
	ival.add_theme_font_size_override("font_size", 14)
	ival.mouse_filter = Control.MOUSE_FILTER_IGNORE
	irow.add_child(ival)
	_insp["light_row_intensity"] = irow
	_insp["light_intensity"] = islider
	_insp["light_intensity_val"] = ival


func _on_light_toggle() -> void:
	if _main != null:
		_main.toggle_light(_light_anchor, _light_is_wall)
	refresh()


func _on_light_color_changed(_value: float) -> void:
	if _main == null:
		return
	var r: float = (_insp["light_R"] as HSlider).value / 100.0
	var g: float = (_insp["light_G"] as HSlider).value / 100.0
	var b: float = (_insp["light_B"] as HSlider).value / 100.0
	_main.set_light_color(_light_anchor, Color(r, g, b), _light_is_wall)
	refresh()


func _on_light_intensity_changed(_value: float) -> void:
	if _main == null:
		return
	_main.set_light_intensity(_light_anchor, (_insp["light_intensity"] as HSlider).value / 100.0, _light_is_wall)
	refresh()


func _on_shop_buy(slot: int) -> void:
	if _main != null:
		_main.buy_trader_item(_person_key, slot)


func _on_shop_dismiss() -> void:
	if _main != null:
		_main.dismiss_trader(_person_key)


func _on_fuel_qty(step: int) -> void:
	_fuel_qty = clampi(_fuel_qty + step, 0, 50)
	refresh()


func _on_fuel_buy() -> void:
	if _main != null:
		_main.buy_fuel(_person_key, _fuel_qty)
	refresh()


## The fuel-tank section: stock/capacity and blended cost.
## The pump has no inspector (Matt, 2026-12-16). Built after
## the mouse-ignore walk like the light section; shown only
## for a tank inspector.
func _build_fuel() -> void:
	var body: VBoxContainer = %InspectorContent
	var head := Label.new()
	head.add_theme_font_size_override("font_size", 14)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.visible = false
	body.add_child(head)
	_insp["fuel_machine_head"] = head
	var label := Label.new()
	label.add_theme_font_size_override("font_size", 14)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.visible = false
	body.add_child(label)
	_insp["fuel_machine_label"] = label


func _hide_fuel_machine() -> void:
	(_insp["fuel_machine_head"] as Label).visible = false
	(_insp["fuel_machine_label"] as Label).visible = false


func _refresh_fuel_machine() -> void:
	var d: Dictionary = _main.get_fuel_machine(_fuel_anchor)
	if d.is_empty():
		_main.deselect_person(_person_key)
		return
	var panel: PanelContainer = %InspectorPanel
	panel.visible = true
	%InspectorName.text = String(d["name"])
	(_insp["personality"] as Label).visible = false
	(_insp["needs_row"] as HBoxContainer).visible = false
	(_insp["sat"] as Label).visible = false
	(_insp["ledger"] as Label).visible = false
	(_insp["wallet"] as Label).visible = false
	(_insp["stats"] as Label).visible = false
	(_insp["thought"] as Label).visible = false
	(_insp["tab_bar"] as HBoxContainer).visible = false
	(_insp["social_scroll"] as ScrollContainer).visible = false
	(_insp["work"] as Label).visible = false
	_hide_light()
	var head: Label = _insp["fuel_machine_head"] as Label
	head.text = String(d["name"])
	head.visible = true
	var label: Label = _insp["fuel_machine_label"] as Label
	label.visible = true
	var tank_avg := int(d.get("fuel_avg_cost", -1))
	label.text = "Fuel stock: %d / %d units\nBlended cost: %s" % [int(d["fuel_stock"]), int(d["fuel_capacity"]), ("%dcr per unit" % tank_avg) if tank_avg >= 0 else "—"]
	_refresh_shop(d, false)


func _ignore_mouse_recursive(c: Control) -> void:
	if c == %InspectorHeader:
		return  # the header keeps its clicks for dragging
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in c.get_children():
		if child is Control:
			_ignore_mouse_recursive(child)


func refresh() -> void:
	if _main == null:
		return
	if _light_anchor != Vector2i(-1, -1):
		_refresh_light()
		return
	if _fuel_anchor != Vector2i(-1, -1):
		_refresh_fuel_machine()
		return
	# An agent inspector: the light section (on/off button, RGB and
	# intensity sliders) is for lights only, so hide it here. It was
	# never hidden on this path, so it showed up in every agent
	# window (Matt, 2026-12-08).
	_hide_light()
	_hide_fuel_machine()
	var d: Dictionary = _main.get_person(_person_key)
	if d.is_empty():
		# The agent left or died: close this inspector.
		_main.deselect_person(_person_key)
		return
	var panel: PanelContainer = %InspectorPanel
	panel.visible = true
	var kind: String = d["kind"]
	%InspectorName.text = String(d["name"])
	var tab := _apply_tabs(kind)
	var overview: bool = tab == "overview"
	var personality: String = String(d.get("trait", ""))
	var personality_label: Label = _insp["personality"] as Label
	personality_label.visible = overview and not personality.is_empty()
	# No titles (Matt, 2026-12-20): values stand alone for
	# staff/guest/bot and, same treatment, the trader.
	personality_label.text = personality
	var thought_label: Label = _insp["thought"] as Label
	thought_label.visible = overview and (kind == "guest" or kind == "staff" or kind == "bot" or kind == "trader")
	if thought_label.visible:
		var thought_text: String = String(d.get("thought", ""))
		thought_label.text = thought_text if not thought_text.is_empty() else "—"
	# Social tab: every relationship, best first, then the
	# recent interaction log with opinion deltas.
	(_insp["social_scroll"] as ScrollContainer).visible = tab == "social"
	if tab == "social":
		var rel_label: Label = _insp["relationships"] as Label
		var rel_rows: Array = d.get("relationships", [])
		if rel_rows.is_empty():
			rel_label.text = "No relationships yet."
		else:
			var lines: Array[String] = []
			for row in rel_rows:
				lines.append("%s %s (%+d)" % [String(row["tier"]), String(row["name"]), int(row["value"])])
			rel_label.text = "\n".join(lines)
		var log_label: Label = _insp["social_log"] as Label
		var log_rows: Array = d.get("social_log", [])
		if log_rows.is_empty():
			log_label.text = "No interactions yet."
		else:
			var log_lines: Array[String] = []
			for row in log_rows:
				log_lines.append("%+d %s — %s" % [int(row["delta"]), String(row["name"]), String(row["label"])])
			log_label.text = "\n".join(log_lines)
	var needs_row: HBoxContainer = _insp["needs_row"] as HBoxContainer
	needs_row.visible = overview and (kind == "guest" or kind == "staff" or kind == "trader")
	if needs_row.visible:
		# Non-demanded needs (a Diner's rest/recreation) grey
		# out; staff/trader records carry no flags and default
		# to demanded.
		NeedBarColors.set_need_value(_insp["rest"] as ProgressBar, float(d["rest"]), bool(d.get("rest_demanded", true)))
		NeedBarColors.set_need_value(_insp["hunger"] as ProgressBar, float(d["hunger"]), bool(d.get("hunger_demanded", true)))
		NeedBarColors.set_need_value(_insp["rec"] as ProgressBar, float(d["rec"]), bool(d.get("rec_demanded", true)))
	var sat_label: Label = _insp["sat"] as Label
	var ledger_label: Label = _insp["ledger"] as Label
	if kind == "guest" and tab == "third":
		sat_label.visible = true
		ledger_label.visible = true
		sat_label.text = "Satisfaction %d" % int(d["sat"])
		ledger_label.text = _ledger_text(d.get("sat_ledger", {}), d.get("sat_recent", []))
	else:
		sat_label.visible = false
		ledger_label.visible = false
	var wallet_label: Label = _insp["wallet"] as Label
	if overview and kind == "guest":
		wallet_label.visible = true
		wallet_label.text = "%dcr · spent %dcr · stay %ds" % [int(d["wallet"]), int(d["spent"]), int(d["stay"])]
	elif overview and kind == "trader":
		wallet_label.visible = true
		wallet_label.text = "%dcr · spent %dcr · leaves in %ds" % [int(d["wallet"]), int(d["spent"]), int(d["stay"])]
	else:
		wallet_label.visible = false
	var stats_label: Label = _insp["stats"] as Label
	var work_label: Label = _insp["work"] as Label
	work_label.visible = false
	if overview and (kind == "staff" or kind == "bot"):
		stats_label.visible = true
		stats_label.text = "%d/%d HP\n%s" % [int(d["hp"]), int(d["max_hp"]), String(d["job"])]
	elif overview and kind == "guest":
		stats_label.visible = true
		stats_label.text = "%d/%d HP" % [int(d["hp"]), int(d["max_hp"])]
	elif kind == "raider":
		stats_label.visible = true
		stats_label.text = "HP %d/%d · %s" % [int(d["hp"]), int(d["max_hp"]), String(d["detail"])]
	elif kind == "rat":
		stats_label.visible = true
		stats_label.text = "HP %d/%d" % [int(d["hp"]), int(d["max_hp"])]
	elif kind == "cat":
		stats_label.visible = true
		stats_label.text = "HP %d/%d\n%s" % [int(d["hp"]), int(d["max_hp"]), String(d["job"])]
	elif overview and kind == "trader":
		stats_label.visible = true
		stats_label.text = "%d/%d HP\n%s" % [int(d["hp"]), int(d["max_hp"]), String(d["job"])]
	else:
		stats_label.visible = false
	if tab == "third" and (kind == "staff" or kind == "bot"):
		work_label.visible = true
		var last_job: String = String(d.get("last_job", ""))
		if last_job.is_empty():
			last_job = "—"
		# Need work-speed multiplier + meal tier (Matt,
		# 2026-12-15): staff only; a bot reads neither.
		var work_line := ""
		if kind == "staff":
			work_line = "\nWork speed x%.2f · Eats: %s" % [float(d.get("work_mult", 1.0)), String(d.get("meal_tier_label", "Vending"))]
		work_label.text = "%s\nLast job: %s%s" % [String(d["detail"]), last_job, work_line]
	# The trader's shop lives on its Shop tab.
	_refresh_shop(d, kind == "trader" and tab == "third")

## Hide the whole light section (on/off button, RGB sliders,
## intensity slider). Called from the agent path of refresh(), so
## an agent inspector never shows light controls.
func _hide_light() -> void:
	(_insp["light_head"] as Label).visible = false
	(_insp["light_toggle"] as Button).visible = false
	for channel in ["R", "G", "B"]:
		(_insp["light_row_%s" % channel] as HBoxContainer).visible = false
	(_insp["light_row_intensity"] as HBoxContainer).visible = false


## Fill the light section for a light inspector, or hide it
## for an agent. The agent sections are hidden here too, so a
## light inspector shows only its name, the on/off button, the
## RGB sliders and the intensity slider. Slider values are set
## with set_value_no_signal so a refresh never fires the handlers
## (the handlers write back to Main, which would loop).
func _refresh_light() -> void:
	_hide_fuel_machine()
	var d: Dictionary = _main.get_light(_light_anchor, _light_is_wall)
	if d.is_empty():
		# The light was erased: close this inspector.
		_main.deselect_person(_person_key)
		return
	var panel: PanelContainer = %InspectorPanel
	panel.visible = true
	%InspectorName.text = String(d["name"])
	(_insp["personality"] as Label).visible = false
	(_insp["needs_row"] as HBoxContainer).visible = false
	(_insp["sat"] as Label).visible = false
	(_insp["ledger"] as Label).visible = false
	(_insp["wallet"] as Label).visible = false
	(_insp["stats"] as Label).visible = false
	(_insp["thought"] as Label).visible = false
	(_insp["tab_bar"] as HBoxContainer).visible = false
	(_insp["social_scroll"] as ScrollContainer).visible = false
	(_insp["work"] as Label).visible = false
	(_insp["light_head"] as Label).text = String(d["name"])
	(_insp["light_head"] as Label).visible = true
	var toggle: Button = _insp["light_toggle"] as Button
	toggle.visible = true
	toggle.text = "Turn off" if bool(d["on"]) else "Turn on"
	var color: Color = d["color"]
	for channel in ["R", "G", "B"]:
		(_insp["light_row_%s" % channel] as HBoxContainer).visible = true
		var slider: HSlider = _insp["light_%s" % channel] as HSlider
		var v: int
		if channel == "R":
			v = int(roundf(color.r * 100.0))
		elif channel == "G":
			v = int(roundf(color.g * 100.0))
		else:
			v = int(roundf(color.b * 100.0))
		slider.set_value_no_signal(float(v))
		(_insp["light_%s_val" % channel] as Label).text = str(v)
	(_insp["light_row_intensity"] as HBoxContainer).visible = true
	var islider: HSlider = _insp["light_intensity"] as HSlider
	var iv: int = int(roundf(float(d["intensity"]) * 100.0))
	islider.set_value_no_signal(float(iv))
	(_insp["light_intensity_val"] as Label).text = str(iv)
	_refresh_shop(d, false)


## Fill the shop section for a trader inspector, or hide it for
## every other kind. Stock rows are slots refilled from the live
## stock (see _build_shop); unaffordable stock stays visible but
## cannot be bought, so the player can see what to save for.
func _refresh_shop(d: Dictionary, show_shop: bool) -> void:
	var is_trader := show_shop and String(d["kind"]) == "trader"
	(_insp["shop_head"] as Label).visible = is_trader
	(_insp["shop_credits"] as Label).visible = is_trader
	(_insp["shop_scroll"] as ScrollContainer).visible = is_trader
	(_insp["shop_dismiss"] as Button).visible = is_trader
	# Kind-gated reads: this runs for every inspector kind, and
	# kind-specific keys must never be typed-read off another
	# kind's record (fuel tank "stock" int vs trader shop Array
	# crashed here, 2026-12-16). Non-traders get empty shop data.
	var stock: Array = []
	var offer: Dictionary = {}
	if is_trader:
		var raw_stock: Variant = d.get("stock", [])
		if raw_stock is Array:
			stock = raw_stock
		var raw_offer: Variant = d.get("fuel_offer", {})
		if raw_offer is Dictionary:
			offer = raw_offer
	var fuel_offered := is_trader and bool(offer.get("offered", false))
	(_insp["fuel_head"] as Label).visible = fuel_offered
	(_insp["fuel_label"] as Label).visible = fuel_offered
	(_insp["fuel_row"] as HBoxContainer).visible = fuel_offered
	(_insp["fuel_chart"] as FuelChartControl).visible = fuel_offered
	if fuel_offered:
		var raw := int(offer.get("raw_price", 0))
		(_insp["fuel_label"] as Label).text = "Raw price %dcr · trader has %d · tank %d/%d (avg %s)\nBuy %d units for %dcr" % [raw, int(offer.get("remaining", 0)), int(offer.get("stock", 0)), int(offer.get("capacity", 0)), ("%dcr" % int(offer.get("avg_cost", -1))) if int(offer.get("avg_cost", -1)) >= 0 else "—", _fuel_qty, _fuel_qty * raw]
		(_insp["fuel_chart"] as FuelChartControl).set_data(d.get("fuel_chart", {}))
	if not is_trader:
		(_insp["shop_empty"] as Label).visible = false
		for i in MAX_SHOP_ROWS:
			(_insp["shop_row_%d" % i] as HBoxContainer).visible = false
		return
	# Explicit int: _main is typed Node, and Main's custom getters
	# are not on Node's interface, so the call returns Variant and
	# := cannot infer the type (parse error).
	var credits: int = _main.get_credits()
	(_insp["shop_credits"] as Label).text = "Credits: %dcr" % credits
	for i in MAX_SHOP_ROWS:
		var row: HBoxContainer = _insp["shop_row_%d" % i] as HBoxContainer
		var label: Label = _insp["shop_label_%d" % i] as Label
		var buy: Button = _insp["shop_buy_%d" % i] as Button
		if i >= stock.size():
			row.visible = false
			continue
		var entry: Dictionary = stock[i]
		var price := int(entry.get("price", 0))
		row.visible = true
		label.text = "%s — %dcr" % [String(entry.get("label", "Item")), price]
		buy.disabled = credits < price
	(_insp["shop_empty"] as Label).visible = stock.is_empty()


## RimWorld-style satisfaction list (Matt, 2026-12-21): the
## recent entries newest first, each "+18 Kitchen meal", then
## the net total over the whole visit from the per-label
## ledger (recent entries are capped in guest.gd, the ledger
## is not, so the net can cover more than the lines shown).
## Falls back to per-label subtotals, biggest first, if a
## record carries a ledger but no recent list.
func _ledger_text(ledger: Dictionary, recent: Array) -> String:
	if ledger.is_empty() and recent.is_empty():
		return "No satisfaction changes yet."
	var net := 0.0
	for key in ledger.keys():
		net += float(ledger[key])
	var lines: Array = []
	if not recent.is_empty():
		var shown: Array = recent.slice(maxi(0, recent.size() - 12))
		shown.reverse()
		for entry in shown:
			var e: Dictionary = entry
			var v: float = float(e.get("amount", 0.0))
			if is_zero_approx(v):
				continue
			lines.append("%s%s %s" % ["+" if v >= 0.0 else "", _sat_number(v), String(e.get("label", ""))])
	else:
		var keys: Array = ledger.keys()
		keys.sort_custom(func(a: Variant, b: Variant) -> bool: return absf(float(ledger[a])) > absf(float(ledger[b])))
		for key in keys:
			var v: float = float(ledger[key])
			if is_zero_approx(v):
				continue
			lines.append("%s%s %s" % ["+" if v >= 0.0 else "", _sat_number(v), String(key)])
	if lines.is_empty():
		return "No satisfaction changes yet."
	lines.append("Net %s%s this visit" % ["+" if net >= 0.0 else "", _sat_number(net)])
	return "\n".join(lines)


func _sat_number(v: float) -> String:
	if is_equal_approx(v, roundf(v)):
		return str(int(roundf(v)))
	return "%.1f" % v
