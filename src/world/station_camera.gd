class_name StationCamera
extends Camera2D
## WASD / arrow keys to pan, middle-mouse drag to pan, mouse wheel to zoom.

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
	var dir := Vector2.ZERO
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		dir.x -= 1
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		dir.x += 1
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		dir.y -= 1
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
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
				_set_zoom(zoom.x * zoom_step)
			MOUSE_BUTTON_WHEEL_DOWN:
				_set_zoom(zoom.x / zoom_step)
	elif event is InputEventMouseMotion and _dragging:
		position -= event.relative / zoom.x
		camera_moved.emit()


func _set_zoom(z: float) -> void:
	z = clampf(z, min_zoom, max_zoom)
	zoom = Vector2(z, z)
