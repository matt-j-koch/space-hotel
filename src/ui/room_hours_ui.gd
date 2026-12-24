extends CanvasLayer
## The room service-hours panel (phase 3 step 4, 2026-12-14):
## opened by clicking a room's floor in the ROOMS overlay
## with no tool selected (Main._on_agent_clicked owns that
## precedence: agent, then machine/door toggle, then this
## panel, then empty space). It shows one 24-box timetable
## bar per service need present in the room
## (Room.service_needs), the cascade source of each bar
## (room override / type default / station default), a
## current-hour marker, and per-bar + whole-room reset.
## Inherited bars are greyed (TimetableControl.dimmed);
## painting one creates the room override. The Defaults
## section edits the station Food/Rest/Fun bars and one
## room type's default bars (selector: every type with
## sheet/player defaults, plus the selected room's type so
## its bars can gain type hours). Reset semantics: a room
## bar clears to the type/station cascade, a type bar goes
## back to the sheet mask (or clears to station when the
## sheet lists none), a station bar goes back to its
## starting mask.
##
## Owns layout only, like the other UI scenes: it reads and
## writes through RoomMap's service-hours API (reached via
## Main.get_room_map()) and Main.get_current_hour(). The
## selected room is remembered by CELL and re-resolved on
## every refresh, so a room rebuild (merge/split/relabel)
## keeps the panel on whatever room now holds that cell,
## and the panel closes itself when the cell stops being
## room floor. Refresh is a 0.25s poll (the hour marker and
## open/closed text) plus rooms_changed /
## service_hours_changed, and it updates bars in place —
## a rebuild only happens when the set of bars changes, and
## never mid-drag, so painting is never interrupted.
## process_mode is Always (room_hours_ui.tscn): hours are
## set while paused, pause-and-plan.

signal panel_closed

const TIMETABLE_SCENE := "res://src/ui/timetable_control.tscn"

var _main: Node = null
var _selected_cell := Vector2i(-1, -1)
var _defaults_open := false
var _selected_type := ""
var _bars: Dictionary = {}  # row key String -> {kind, need, room_type, label, bar, reset}
var _signature := ""
var _dragging := false
var _drag_offset := Vector2.ZERO
var _timer: Timer


func bind(main: Node) -> void:
	_main = main
	%RoomClose.pressed.connect(close_panel)
	%ResetRoomButton.pressed.connect(_on_reset_room)
	%DefaultsButton.pressed.connect(_on_toggle_defaults)
	%RoomHeader.gui_input.connect(_on_header_gui_input)
	var rooms: RoomMap = _main.get_room_map()
	rooms.rooms_changed.connect(refresh)
	rooms.service_hours_changed.connect(refresh)
	refresh()


func _ready() -> void:
	_timer = Timer.new()
	_timer.wait_time = 0.25
	_timer.ignore_time_scale = true  # UI refresh is real-time at any game speed
	_timer.autostart = true
	_timer.timeout.connect(refresh)
	add_child(_timer)


## Open (or move) the panel onto the room holding `cell`.
## Main calls this from the overlay click; the room type
## becomes the defaults selector's type, so the type bars
## shown are this room's type first.
func open_room(cell: Vector2i) -> void:
	_selected_cell = cell
	if _main != null:
		var rooms: RoomMap = _main.get_room_map()
		var room := rooms.room_at(cell)
		if room != null and not room.room_type.is_empty():
			_selected_type = room.room_type
	%RoomPanel.visible = true
	# Force a rebuild for the new room. The sentinel must not
	# be "": that is the genuine signature of a room with no
	# service bars (Mechanical, EVA Airlock, Crew Quarters),
	# and resetting to it skipped the rebuild, leaving the
	# previous room's bars on screen (Matt, 2026-12-15: the
	# Diner's Food bar showing on the Mechanical room). No
	# real signature contains a newline.
	_signature = "\nforce-rebuild"
	refresh()


func close_panel() -> void:
	if not %RoomPanel.visible:
		return
	%RoomPanel.visible = false
	_selected_cell = Vector2i(-1, -1)
	panel_closed.emit()


func is_open() -> bool:
	return %RoomPanel.visible


func selected_cell() -> Vector2i:
	return _selected_cell


func _on_toggle_defaults() -> void:
	_defaults_open = not _defaults_open
	refresh()


func _on_reset_room() -> void:
	if _main == null:
		return
	var rooms: RoomMap = _main.get_room_map()
	var room := rooms.room_at(_selected_cell)
	if room == null:
		return
	for need in rooms.room_service_needs(room):
		rooms.clear_service_override(room, need)
	refresh()


func _on_bar_mask_changed(mask: int, key: String) -> void:
	if _main == null or not _bars.has(key):
		return
	var record: Dictionary = _bars[key]
	var rooms: RoomMap = _main.get_room_map()
	var need := String(record["need"])
	match String(record["kind"]):
		"room":
			var room := rooms.room_at(_selected_cell)
			if room != null:
				rooms.set_service_override(room, need, mask)
		"station":
			rooms.set_station_service_mask(need, mask)
		"type":
			rooms.set_type_service_mask(String(record["room_type"]), need, mask)
	refresh()


func _on_bar_reset(key: String) -> void:
	if _main == null or not _bars.has(key):
		return
	var record: Dictionary = _bars[key]
	var rooms: RoomMap = _main.get_room_map()
	var need := String(record["need"])
	match String(record["kind"]):
		"room":
			var room := rooms.room_at(_selected_cell)
			if room != null:
				rooms.clear_service_override(room, need)
		"station":
			rooms.reset_station_service_mask(need)
		"type":
			rooms.reset_type_service_mask(String(record["room_type"]), need)
	refresh()


func _on_type_selected(index: int, options: Array[String]) -> void:
	if index >= 0 and index < options.size():
		_selected_type = options[index]
		refresh()


# --- Refresh ---------------------------------------------------------------

func refresh() -> void:
	if _main == null or not %RoomPanel.visible:
		return
	var rooms: RoomMap = _main.get_room_map()
	var room := rooms.room_at(_selected_cell)
	if room == null:
		# The selected cell stopped being room floor (erased,
		# walled over): the panel has nothing to show.
		close_panel()
		return
	var hour: int = _main.get_current_hour()
	%RoomName.text = room.label if not room.label.is_empty() else "Unnamed room"
	var info := "%d tiles" % room.cells.size()
	if not room.room_type.is_empty() and room.room_type != room.label:
		info += " · %s" % room.room_type
	if room.is_staff_only:
		info += " · staff-only (guests cannot use these services)"
	info += "\nDrag to paint hours, right-drag erases. Greyed bars are inherited; painting one sets this room's override. Now %02d:00." % hour
	%RoomInfo.text = info
	%DefaultsButton.text = "Hide defaults" if _defaults_open else "Station / type defaults"
	var any_override := false
	for need in rooms.room_service_needs(room):
		if rooms.service_hours_source(room, need) == "override":
			any_override = true
	%ResetRoomButton.disabled = not any_override

	var rows := _desired_rows(rooms, room)
	var signature := _rows_signature(rows, rooms, room)
	if signature != _signature:
		if _any_painting():
			return  # rebuild on paint_finished, never mid-drag
		_signature = signature
		_rebuild(rows, rooms, room)
	for key in _bars.keys():
		_update_row(String(key), rooms, room, hour)


## The bars to show, in order: this room's, then (defaults
## open) the station's, then the selected type's.
func _desired_rows(rooms: RoomMap, room: RoomMap.Room) -> Array:
	var rows: Array = []
	for need in rooms.room_service_needs(room):
		rows.append({"key": "room:" + need, "kind": "room", "need": need, "room_type": ""})
	if not _defaults_open:
		return rows
	for need in RoomMap.SERVICE_NEEDS:
		rows.append({"key": "station:" + need, "kind": "station", "need": need, "room_type": ""})
	var room_type := _effective_selected_type(rooms, room)
	for need in RoomMap.SERVICE_NEEDS:
		var has_type_hours: bool = rooms.type_service_mask(room_type, need) >= 0 \
			or rooms.default_type_service_mask(room_type, need) >= 0
		var room_has_bar: bool = room_type == room.room_type and room.service_needs.has(need)
		if has_type_hours or room_has_bar:
			rows.append({"key": "type:" + room_type + ":" + need, "kind": "type", "need": need, "room_type": room_type})
	return rows


func _type_options(rooms: RoomMap, room: RoomMap.Room) -> Array[String]:
	var options := rooms.type_service_types()
	if not room.room_type.is_empty() and not options.has(room.room_type):
		options.append(room.room_type)
	return options


func _effective_selected_type(rooms: RoomMap, room: RoomMap.Room) -> String:
	var options := _type_options(rooms, room)
	if options.has(_selected_type):
		return _selected_type
	if options.has(room.room_type):
		return room.room_type
	return options[0] if not options.is_empty() else ""


func _rows_signature(rows: Array, rooms: RoomMap, room: RoomMap.Room) -> String:
	var parts: Array[String] = []
	for row in rows:
		var record: Dictionary = row
		parts.append(String(record["key"]))
	if _defaults_open:
		parts.append("defaults:" + ",".join(PackedStringArray(_type_options(rooms, room))))
		parts.append("type:" + _effective_selected_type(rooms, room))
	# The next-tier section rebuilds with the bars, so its
	# lines are part of the signature: placing a required
	# machine (or growing the room) changes a line's text or
	# met flag and the section redraws on the next refresh.
	var next_tier := rooms.next_tier_requirements(room)
	if not next_tier.is_empty():
		parts.append("next:" + String(next_tier["tier_name"]))
		var lines: Array = next_tier["lines"]
		for line in lines:
			var record: Dictionary = line
			parts.append("%s:%s" % [String(record["text"]), "met" if bool(record["met"]) else "unmet"])
	var buff_text := rooms.renowned_buff_text(room)
	if not buff_text.is_empty():
		parts.append("buff:" + buff_text)
	return "|".join(PackedStringArray(parts))


func _any_painting() -> bool:
	for key in _bars.keys():
		var record: Dictionary = _bars[key]
		var bar: TimetableControl = record["bar"]
		if bar.is_painting():
			return true
	return false


func _rebuild(rows: Array, rooms: RoomMap, room: RoomMap.Room) -> void:
	var body: VBoxContainer = %BarsVBox
	for child in body.get_children():
		body.remove_child(child)
		child.queue_free()
	_bars.clear()
	if rooms.room_service_needs(room).is_empty():
		_add_note(body, "No service bars in this room. A dining table gives Food, a bed gives Rest, a gaming machine or bar gives Fun; production, hygiene and utility machines have no bar.")
	var section := ""
	var next_tier_shown := false
	for row in rows:
		var record: Dictionary = row
		var kind := String(record["kind"])
		if kind != section:
			if kind != "room" and not next_tier_shown:
				# Next-tier requirements sit between this
				# room's bars and the defaults sections.
				_add_next_tier_section(body, rooms, room)
				next_tier_shown = true
			section = kind
			match kind:
				"room":
					_add_heading(body, "This room")
				"station":
					_add_heading(body, "Station defaults")
				"type":
					_add_heading(body, "Type defaults")
					_add_type_selector(body, rooms, room)
		_add_bar_row(body, record)
	if not next_tier_shown:
		_add_next_tier_section(body, rooms, room)
	if _defaults_open and section != "type":
		# No type bars at all (a type with no sheet hours and
		# no bars in this room): still show the selector so
		# another type can be picked.
		_add_heading(body, "Type defaults")
		_add_type_selector(body, rooms, room)
		_add_note(body, "No type hours for this type yet; pick a room with a service bar to add some.")


func _add_heading(body: VBoxContainer, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 15)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(label)


func _add_note(body: VBoxContainer, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 13)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(label)


## "Needed for <next tier>:" (Matt, 2026-12-16): the next
## tier's requirements for a tiered room, one line per
## requirement slot, met lines in faded lighter grey so the
## unmet ones stand out. A Renowned room shows its buff in
## the same slot instead. Nothing for Top-end combo rooms
## (combo ceiling, no buff) or multi-purpose and utility
## rooms — RoomMap decides.
func _add_next_tier_section(body: VBoxContainer, rooms: RoomMap, room: RoomMap.Room) -> void:
	var next_tier := rooms.next_tier_requirements(room)
	if next_tier.is_empty():
		var buff_text := rooms.renowned_buff_text(room)
		if not buff_text.is_empty():
			_add_note(body, buff_text)
		return
	_add_heading(body, "Needed for %s:" % String(next_tier["tier_name"]))
	var lines: Array = next_tier["lines"]
	for line in lines:
		var record: Dictionary = line
		var label := Label.new()
		label.text = "  " + String(record["text"])
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_font_size_override("font_size", 13)
		if bool(record["met"]):
			label.add_theme_color_override("font_color", Color(0.62, 0.62, 0.62))
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		body.add_child(label)


func _add_type_selector(body: VBoxContainer, rooms: RoomMap, room: RoomMap.Room) -> void:
	var options := _type_options(rooms, room)
	var selector := OptionButton.new()
	selector.focus_mode = Control.FOCUS_NONE
	for option in options:
		selector.add_item(option)
	var selected := _effective_selected_type(rooms, room)
	selector.selected = maxi(0, options.find(selected))
	selector.item_selected.connect(_on_type_selected.bind(options))
	body.add_child(selector)


func _add_bar_row(body: VBoxContainer, record: Dictionary) -> void:
	var key := String(record["key"])
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	body.add_child(row)
	var label := Label.new()
	label.custom_minimum_size = Vector2(128, 0)
	label.add_theme_font_size_override("font_size", 13)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(label)
	var scene := load(TIMETABLE_SCENE) as PackedScene
	var bar := scene.instantiate() as TimetableControl
	bar.mask_changed.connect(_on_bar_mask_changed.bind(key))
	bar.paint_finished.connect(refresh)
	row.add_child(bar)
	var reset := Button.new()
	reset.text = "Reset"
	reset.focus_mode = Control.FOCUS_NONE
	reset.pressed.connect(_on_bar_reset.bind(key))
	row.add_child(reset)
	_bars[key] = {
		"kind": String(record["kind"]),
		"need": String(record["need"]),
		"room_type": String(record["room_type"]),
		"label": label,
		"bar": bar,
		"reset": reset,
	}


## Push the live model into one existing row: mask, greyed
## state, current-hour marker, source text, reset enabled.
## Never rebuilds, so it is safe mid-drag and on the poll.
func _update_row(key: String, rooms: RoomMap, room: RoomMap.Room, hour: int) -> void:
	var record: Dictionary = _bars[key]
	var need := String(record["need"])
	var label: Label = record["label"]
	var bar: TimetableControl = record["bar"]
	var reset: Button = record["reset"]
	var need_label := String(RoomMap.SERVICE_LABELS[need])
	var mask := 0
	var source := ""
	match String(record["kind"]):
		"room":
			mask = rooms.effective_service_mask(room, need)
			source = String({"override": "room override", "type": "type default", "station": "station default"}[rooms.service_hours_source(room, need)])
			bar.set_dimmed(rooms.service_hours_source(room, need) != "override")
			reset.disabled = rooms.service_hours_source(room, need) != "override"
			reset.tooltip_text = "Clear this room's override, back to the type/station default"
		"station":
			mask = rooms.station_service_mask(need)
			source = "station default"
			bar.set_dimmed(false)
			reset.disabled = mask == rooms.default_station_service_mask(need)
			reset.tooltip_text = "Back to the starting station hours"
		"type":
			var room_type := String(record["room_type"])
			var type_mask := rooms.type_service_mask(room_type, need)
			if type_mask >= 0:
				mask = type_mask
				source = "type default"
				bar.set_dimmed(false)
			else:
				mask = rooms.station_service_mask(need)
				source = "station (no type hours)"
				bar.set_dimmed(true)
			reset.disabled = type_mask < 0 or type_mask == rooms.default_type_service_mask(room_type, need)
			reset.tooltip_text = "Back to the sheet hours for this type (or clear to station)"
	var open_now: bool = RoomMap.service_mask_open_at(mask, hour)
	label.text = "%s\n%s · %s" % [need_label, "open" if open_now else "closed", source]
	bar.set_mask(mask)
	bar.set_current_hour(hour)
	bar.tooltip_text = "%s: %s. Drag to paint, right-drag erases." % [need_label, source]


# --- Dragging (by the header, like the inspector) ---------------------------

func _on_header_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_dragging = true
			var panel: PanelContainer = %RoomPanel
			_drag_offset = panel.position - event.global_position
		else:
			_dragging = false


func _input(event: InputEvent) -> void:
	if not _dragging:
		return
	if event is InputEventMouseMotion:
		var panel: PanelContainer = %RoomPanel
		panel.position = event.global_position + _drag_offset
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_dragging = false
