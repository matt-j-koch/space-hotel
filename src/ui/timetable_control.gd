class_name TimetableControl
extends Control
## Reusable 24-box timetable (phase 3 step 4, 2026-12-14).
##
## One box per hour, drag-painted like RimWorld's schedule:
## a left press paints the NEXT state after the pressed box's
## state (for the binary open/closed bars that is simply the
## opposite), dragging applies that same paint value to every
## box crossed (split hours are just two painted runs), and a
## right press drag-paints `erase_state` (closed, by default).
## Hour labels 0/6/12/18 sit under the boxes; `current_hour`
## (-1 = none) outlines that hour's box with a marker.
##
## The states are configurable, not hard-coded open/closed, so
## the staff Schedule tab can reuse this control next with
## three states:
##   bar.set_states(
##       [Color(...), Color(...), Color(...)],
##       ["Sleep", "Work", "Free"])
##   bar.erase_state = 0  # right-drag paints Sleep
## and read get_values() (one state index per hour). The
## binary convenience wrapper is set_mask()/get_mask()/
## mask_changed: bit h of the mask is hour h in state 1,
## matching RoomMap's 24-bit service-hours masks. Both
## signals fire on every painted change (live, mid-drag, so
## the room panel writes the override as you paint);
## paint_finished fires on release.
##
## `dimmed` greys the bar: the room panel uses it for a bar
## inherited from a type/station default, so an override the
## player set reads brighter than one they inherited. It is
## display only — a dimmed bar is still editable, and the
## first paint is what creates the override.
##
## process_mode is inherited: the room panel scene is
## PROCESS_MODE_ALWAYS, so painting works while paused
## (pause-and-plan), and a future Schedule tab inherits the
## same from the bottom UI.

signal values_changed(values: PackedInt32Array)
signal mask_changed(mask: int)
signal paint_finished

const HOURS := 24
const BOX_W := 18.0
const BOX_H := 22.0
const LABEL_H := 14.0
const BOX_GAP := 1.0

## State colours/labels, index = state value. Default is the
## binary service bar: 0 closed (dark slate), 1 open (green).
var state_colors: Array[Color] = [Color(0.16, 0.18, 0.22), Color(0.35, 0.75, 0.40)]
var state_labels: Array[String] = ["Closed", "Open"]
## The state a right-drag paints. 0 (closed / sleep) unless
## the owner picks another.
var erase_state := 0
## Hour to outline, 0-23, or -1 for no marker.
var current_hour := -1
## Greyed display for an inherited (not overridden) bar.
var dimmed := false
## False makes the bar read-only (no painting).
var editable := true

var _values := PackedInt32Array()  # one state index per hour, HOURS long
var _painting := false
var _paint_value := 0
var _last_hour := -1


func _init() -> void:
	_values.resize(HOURS)
	custom_minimum_size = Vector2(HOURS * BOX_W, BOX_H + LABEL_H)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE


## Replace the state set (colours + labels, same length, at
## least 2). Existing values clamp into the new range. This
## is the whole staff-schedule seam: three colours, three
## labels, and the control paints three states.
func set_states(colors: Array[Color], labels: Array[String]) -> void:
	if colors.size() < 2 or colors.size() != labels.size():
		return
	state_colors = colors.duplicate()
	state_labels = labels.duplicate()
	erase_state = clampi(erase_state, 0, state_count() - 1)
	for hour in HOURS:
		_values[hour] = clampi(_values[hour], 0, state_count() - 1)
	queue_redraw()


func state_count() -> int:
	return state_colors.size()


func get_values() -> PackedInt32Array:
	return _values.duplicate()


## Set all 24 values at once (clamped). Silent: the owner
## refreshing the bar from its model must not hear its own
## refresh back as an edit.
func set_values(values: PackedInt32Array) -> void:
	for hour in HOURS:
		var value: int = values[hour] if hour < values.size() else 0
		_values[hour] = clampi(value, 0, state_count() - 1)
	queue_redraw()


## Binary wrapper: bit h of `mask` is hour h open (state 1),
## RoomMap's service-hours mask shape.
func set_mask(mask: int) -> void:
	set_values(values_from_mask(mask))


func get_mask() -> int:
	return mask_from_values(_values)


static func values_from_mask(mask: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(HOURS)
	for hour in HOURS:
		out[hour] = 1 if (mask & (1 << hour)) != 0 else 0
	return out


static func mask_from_values(values: PackedInt32Array) -> int:
	var mask := 0
	for hour in mini(HOURS, values.size()):
		if values[hour] == 1:
			mask |= 1 << hour
	return mask


## The paint value a press starts: right press paints the
## erase state; left press paints the next state after the
## pressed box (binary: the opposite; three-state: cycles
## Sleep -> Work -> Free -> Sleep).
static func paint_value_for(current: int, count: int, erase: int, right_button: bool) -> int:
	if right_button:
		return clampi(erase, 0, count - 1)
	return (current + 1) % count


func set_current_hour(hour: int) -> void:
	var clamped: int = -1 if hour < 0 else ((hour % HOURS) + HOURS) % HOURS
	if clamped != current_hour:
		current_hour = clamped
		queue_redraw()


func set_dimmed(value: bool) -> void:
	if value != dimmed:
		dimmed = value
		queue_redraw()


func is_painting() -> bool:
	return _painting


func _hour_at(pos: Vector2) -> int:
	return clampi(int(pos.x / BOX_W), 0, HOURS - 1)


func _gui_input(event: InputEvent) -> void:
	if not editable:
		return
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index != MOUSE_BUTTON_LEFT and button.button_index != MOUSE_BUTTON_RIGHT:
			return
		if button.pressed:
			var hour := _hour_at(button.position)
			_painting = true
			_paint_value = paint_value_for(_values[hour], state_count(), erase_state, button.button_index == MOUSE_BUTTON_RIGHT)
			_last_hour = hour
			_paint_hour(hour)
			accept_event()
		elif _painting:
			_painting = false
			_last_hour = -1
			paint_finished.emit()
			accept_event()
	elif event is InputEventMouseMotion and _painting:
		var motion := event as InputEventMouseMotion
		var hour := _hour_at(motion.position)
		# Fill every box between the last painted hour and this
		# one, so a fast drag leaves no unpainted gap.
		var step: int = 1 if hour >= _last_hour else -1
		var h := _last_hour
		while h != hour:
			h += step
			_paint_hour(h)
		_last_hour = hour
		accept_event()


func _paint_hour(hour: int) -> void:
	if _values[hour] == _paint_value:
		return
	_values[hour] = _paint_value
	queue_redraw()
	values_changed.emit(get_values())
	if state_count() == 2:
		mask_changed.emit(get_mask())


func _draw() -> void:
	var font := ThemeDB.fallback_font
	for hour in HOURS:
		var rect := Rect2(hour * BOX_W + BOX_GAP * 0.5, 0.0, BOX_W - BOX_GAP, BOX_H)
		var color: Color = state_colors[clampi(_values[hour], 0, state_count() - 1)]
		if dimmed:
			# Inherited bar: pulled toward grey and translucent,
			# so it reads as "not set here" at a glance.
			var grey := (color.r + color.g + color.b) / 3.0
			color = color.lerp(Color(grey, grey, grey), 0.65)
			color.a = 0.55
		draw_rect(rect, color)
		draw_rect(rect, Color(0, 0, 0, 0.45), false, 1.0)
		if hour == current_hour:
			draw_rect(rect.grow(1.0), Color(1.0, 0.85, 0.2), false, 2.0)
			var cx := hour * BOX_W + BOX_W * 0.5
			draw_colored_polygon(
				PackedVector2Array([Vector2(cx - 4.0, BOX_H + 1.0), Vector2(cx + 4.0, BOX_H + 1.0), Vector2(cx, BOX_H + 6.0)]),
				Color(1.0, 0.85, 0.2))
	for hour in [0, 6, 12, 18]:
		var text := str(hour)
		var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10)
		draw_string(font, Vector2(hour * BOX_W + (BOX_W - ts.x) * 0.5, BOX_H + LABEL_H - 1.0),
			text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.65))
