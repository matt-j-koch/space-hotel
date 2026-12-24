class_name HotkeyBindings
extends RefCounted
## Remappable hotkeys (Matt, 2026-12-23). One owner for every
## rebindable key: defaults, the player's bindings, persistence
## to user://hotkeys.cfg, and conflict handling. Call sites ask
## matches()/is_pressed() instead of hardcoding KEY_* checks.
##
## Space (pause) and Escape (close/unlock) stay fixed — they are
## the keys that get the player out of trouble, so they can
## never be bound away. Arrow-key panning is also fixed as an
## alternate; the WASD side is rebindable. Assigning a key that
## another action already uses swaps the two bindings, so no
## action is ever left keyless.

const SAVE_PATH := "user://hotkeys.cfg"
const SECTION := "bindings"

## action -> [default keycode, label]. Order is the order the
## Menu Hotkeys page lists them in.
const ACTIONS: Dictionary = {
	"tool_floor": [KEY_1, "Floor tool"],
	"tool_wall": [KEY_2, "Wall tool"],
	"tool_door": [KEY_3, "Door tool"],
	"tool_staff_door": [KEY_4, "Staff door tool"],
	"rotate": [KEY_X, "Rotate placement"],
	"overlay": [KEY_R, "Cycle overlay (rooms / air / areas / quality / lighting / off)"],
	"hire": [KEY_H, "Hire staff (50cr)"],
	"fire": [KEY_F, "Fire most recent hire"],
	"call_shuttle": [KEY_G, "Call a shuttle now"],
	"toggle_shuttles": [KEY_T, "Toggle shuttle schedule"],
	"toggle_events": [KEY_E, "Toggle random events"],
	"cycle_tabs": [KEY_TAB, "Cycle bottom tabs (Shift = back)"],
	"pan_left": [KEY_A, "Pan camera left"],
	"pan_right": [KEY_D, "Pan camera right"],
	"pan_up": [KEY_W, "Pan camera up"],
	"pan_down": [KEY_S, "Pan camera down"],
	"speed_slower": [KEY_MINUS, "Game speed slower (1x/2x/3x)"],
	"speed_faster": [KEY_EQUAL, "Game speed faster (1x/2x/3x)"],
}

static var _bindings: Dictionary = {}
static var _loaded: bool = false


static func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_bindings = {}
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		for action in ACTIONS:
			var saved: int = int(cfg.get_value(SECTION, String(action), 0))
			# A saved binding wins only if it is a real, bindable
			# key not already restored for another action; a
			# hand-edited or stale file can never leave two
			# actions on one key or an action on Space/Escape.
			if _bindable(saved) and _action_for_key(saved) == "":
				_bindings[action] = saved
	# Actions with no (valid) saved binding take their default,
	# or a still-free default key when theirs was taken by a
	# saved binding (a swapped pair restores as a swap).
	var free_defaults: Array = []
	for action in ACTIONS:
		var entry: Array = ACTIONS[action]
		# Only defaults of already-bound actions are spare;
		# taking a missing action's default would cascade.
		if _bindings.has(action) and _action_for_key(int(entry[0])) == "":
			free_defaults.append(int(entry[0]))
	for action in ACTIONS:
		if not _bindings.has(action):
			var entry: Array = ACTIONS[action]
			if _action_for_key(int(entry[0])) == "":
				_bindings[action] = int(entry[0])
			else:
				_bindings[action] = int(free_defaults.pop_front())


static func _defaults() -> Dictionary:
	var out: Dictionary = {}
	for action in ACTIONS:
		var entry: Array = ACTIONS[action]
		out[action] = int(entry[0])
	return out


static func _bindable(keycode: int) -> bool:
	return keycode != 0 and keycode != KEY_SPACE and keycode != KEY_ESCAPE


static func _action_for_key(keycode: int) -> String:
	for action in _bindings:
		if int(_bindings[action]) == keycode:
			return String(action)
	return ""


static func actions() -> Array:
	return ACTIONS.keys()


static func label(action: String) -> String:
	var entry: Array = ACTIONS[action]
	return String(entry[1])


static func key_for(action: String) -> int:
	_ensure_loaded()
	return int(_bindings.get(action, 0))


static func key_name(keycode: int) -> String:
	return OS.get_keycode_string(keycode)


## True when this key event is the action's bound key. Callers
## still check pressed/echo themselves, as before.
static func matches(event: InputEventKey, action: String) -> bool:
	return event.keycode == key_for(action)


static func is_pressed(action: String) -> bool:
	return Input.is_key_pressed(key_for(action) as Key)


## Bind keycode to action. Returns the action it swapped with,
## "" for a clean bind, or "fixed" when the key is Space/Escape
## and the bind was refused. Persists immediately.
static func set_binding(action: String, keycode: int) -> String:
	_ensure_loaded()
	if not _bindable(keycode):
		return "fixed"
	var other := _action_for_key(keycode)
	if other == action:
		return ""
	if other != "":
		_bindings[other] = int(_bindings[action])
	_bindings[action] = keycode
	_save()
	return other


static func reset_defaults() -> void:
	_loaded = true
	_bindings = _defaults()
	_save()


static func _save() -> void:
	var cfg := ConfigFile.new()
	for action in _bindings:
		cfg.set_value(SECTION, String(action), int(_bindings[action]))
	cfg.save(SAVE_PATH)
