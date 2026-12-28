class_name StationCamera
extends Camera2D
## Pan keys (rebindable WASD side, fixed arrows) / arrow keys to pan, middle-mouse drag to pan, mouse wheel to zoom.

## The player moved the camera by hand (WASD/arrows or a
## middle-drag). Main listens to unlock a camera follow: taking
## manual control of the camera ends the lock. Zooming does not
## emit this — zooming in on the followed agent keeps the lock.
signal camera_moved

@export var pan_speed := 800.0
@export var zoom_step := 1.1
@export var min_zoom := 0.25
@export var max_zoom := 3.0

var _dragging := false


func _process(delta: float) -> void:
	# Real-time input: _process delta is scaled by game speed
	# (Engine.time_scale), camera pan must not triple at 3x.
	delta /= Engine.time_scale
	var dir := Vector2.ZERO
	if HotkeyBindings.is_pressed("pan_left") or Input.is_key_pressed(KEY_LEFT):
		dir.x -= 1
	if HotkeyBindings.is_pressed("pan_right") or Input.is_key_pressed(KEY_RIGHT):
		dir.x += 1
	if HotkeyBindings.is_pressed("pan_up") or Input.is_key_pressed(KEY_UP):
		dir.y -= 1
	if HotkeyBindings.is_pressed("pan_down") or Input.is_key_pressed(KEY_DOWN):
		dir.y += 1
	if dir != Vector2.ZERO:
		position += dir.normalized() * pan_speed * delta / zoom.x
		camera_moved.emit()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_MIDDLE:
				_dragging = event.pressed
			MOUSE_BUTTON_WHEEL_UP:
				if not _wheel_over_scrollable_ui():
					_set_zoom(zoom.x * zoom_step)
			MOUSE_BUTTON_WHEEL_DOWN:
				if not _wheel_over_scrollable_ui():
					_set_zoom(zoom.x / zoom_step)
	elif event is InputEventMouseMotion and _dragging:
		position -= event.relative / zoom.x
		camera_moved.emit()


## SCROLLABLE_UI_OWNS_WHEEL (Matt, 2026-12-27): wheel over a
## scrollable UI element scrolls that element, never the game.
## _unhandled_input alone doesn't guarantee it: a ScrollContainer
## at its limit (or with content that fits) lets the wheel fall
## through, and child buttons/labels don't consume it either, so
## the event reaches here and zooms. Walk the hovered control's
## ancestry instead — that covers the build menu, People/Schedule
## lists, inspector Social/Shop scrolls, Guide/hotkeys/ledger,
## room-hours bars, and their scrollbars (children of the
## container). The Events log is a RichTextLabel, scrollable in
## its own right. Non-scrollable UI keeps zooming as before.
func _wheel_over_scrollable_ui() -> bool:
	var hovered := get_viewport().gui_get_hovered_control()
	while hovered != null:
		if hovered is ScrollContainer or (hovered is RichTextLabel and (hovered as RichTextLabel).scroll_active):
			return true
		hovered = hovered.get_parent() as Control
	return false


func _set_zoom(z: float) -> void:
	z = clampf(z, min_zoom, max_zoom)
	zoom = Vector2(z, z)
