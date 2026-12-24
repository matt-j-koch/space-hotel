## A raider: an armed intruder who attaches to the hull, breaks in,
## and attacks guests and staff and smashes equipment until driven
## off or killed. Modelled on the rat (own AStar, vacuum damage and
## fleeing, take_hit), but with a purpose: it picks the nearest
## living guest, staff member, or machine, walks to it, and attacks
## it. It cannot pass a closed door — it breaks the door down (5s),
## leaving it broken-open until the player rebuilds it for 5cr — and
## it cannot pass through a vent at all. Half the raiders carry a
## laser pistol (ranged: shoots from anywhere in the same room) and
## half a laser sword (melee: must be adjacent). Either weapon does
## 8 HP per hit, every 2.0s. A raider leaves after 120s, or when no
## living agent remains — so a station with nobody left alive is not
## besieged forever. 0 HP is dead, like everyone else.
##
## Health: 24 HP, and a laser pistol does 8 damage, so three hits
## kill (about 6 shots, ~12s, at average Combat). Vacuum hurts it
## like a guest (8 HP/s), so a raider in vacuum dies in 3.0s and
## flees to breathable air the same way a guest does.
class_name Raider
extends Node2D

signal died(raider: Raider)
signal left(raider: Raider)
signal shot_fired(from_pos: Vector2, to_pos: Vector2)

const TILE_SIZE := 32
const SPEED := 128.0  # px/sec, same as a guest
const FACING_HYSTERESIS := 1.25  # mirrors Agent: vertical decides facing only when clearly dominant
const MAX_HEALTH := 24.0  # HP; a laser pistol does 8 damage, so three hits kill
const VACUUM_DAMAGE := 8.0  # HP/s in vacuum, same as a guest
const DAMAGE := 8.0  # HP per hit on a guest or staff member
const ATTACK_INTERVAL := 2.0  # seconds between attacks
const BREAK_TIME := 5.0  # seconds to break a door or a machine
const LEAVE_TIME := 120.0  # seconds after arrival before the raider leaves
const DECIDE_INTERVAL := 1.0  # seconds between re-picking a target while walking
const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
const NONE_CELL := Vector2i(-1, -1)

enum Weapon { PISTOL, SWORD }
enum State { TO_TARGET, ATTACKING, BREAKING, FLEEING, LEAVING, DEAD }

## Sprite per weapon, in res://assets/agents/: a pistol raider
## gets the ranged sprite, a sword raider the melee one. Both
## 32x32, facing right; _draw_agent_sprite flips them when the
## raider moves left or down.
const RAIDER_TEXTURES := {
	Weapon.PISTOL: preload("res://assets/agents/raider_ranged.png"),
	Weapon.SWORD: preload("res://assets/agents/raider_melee.png"),
}

var health := MAX_HEALTH
var agent_name := ""  # display name ('"Razor" Kade'), assigned by Main at spawn; empty in tests
var state: int = State.TO_TARGET
var weapon: int = Weapon.PISTOL
var _grid: StationGrid = null
var _rooms: RoomMap = null
var _current_cell := NONE_CELL
var _astar := AStarGrid2D.new()
# Shared nav per species (Matt, 2026-12-23): one grid, frame-deduped refresh/rebuild.
static var _shared_nav := {}
static var _nav_epoch := 0
var _nav_entry := {}
var _path: Array[Vector2i] = []
var _path_index := 0
var _path_visible := false  # path polyline drawn only while double-click focused (camera follow, Matt 2026-12-20); Main toggles via set_path_visible
var _facing_right := true  # sprite facing: raider art faces right, flipped when moving left/down
var _light_tint := Color.WHITE  # darkness tint for the sprite, pushed by Main each frame (StationView.light_tint_at); sprite only, the dead X stays readable
var _entry_cell := NONE_CELL  # the interior cell the raider came through, for leaving
# The raider ship: the hull wall it attached to, and the interior
# floor cell beside that wall. The view draws one black ship per
# distinct wall, so every raider from the same raid shares one
# ship visual (they all get the same wall/entry at spawn).
var _ship_wall := NONE_CELL
var _ship_entry := NONE_CELL
# Untyped on purpose: the target is a Guest or a Staff member, and
# there is no shared base class with is_alive() / current_cell() /
# take_damage(). Typing it Node2D would make those calls a parse
# error ("not found in base Node2D"); leaving it untyped makes
# them dynamic, like the group loops below.
var _target_agent = null  # a living Guest, Staff member or Trader being chased, or null
var _target_machine := NONE_CELL  # a machine cell being smashed, or NONE_CELL
var _break_kind := ""  # "door" or "machine", while BREAKING
var _break_cell := NONE_CELL
var _break_timer := 0.0
var _attack_timer := 0.0
var _fixture_brightness: Callable  # StationView.fixture_brightness_at via Main; invalid means lit
var _decide_timer := 0.0
var _leave_timer := LEAVE_TIME
var _breath_timer := 0.0
var _breath_sig := ""


func setup(station_grid: StationGrid, room_map: RoomMap, fixture_brightness: Callable = Callable()) -> void:
	_grid = station_grid
	_rooms = room_map
	_fixture_brightness = fixture_brightness
	# A door opening, closing, or breaking changes which tiles are
	# walkable, so the nav must refresh when tiles or doors change
	# — exactly like guests, staff, and rats.
	_grid.tiles_changed.connect(_on_tiles_changed)
	_grid.door_state_changed.connect(_on_tiles_changed)
	_grid.machines_changed.connect(_on_machines_changed)
	# The room partition itself changed (rooms merged or split):
	# rebuild with the new rooms, like guests. A floor tile the
	# player just painted joins a room, and raider walkability
	# depends on that room's air — the incremental refresh at
	# tiles_changed time still saw the old rooms, and the breath
	# signature does not change when a room merely gains a tile,
	# so nothing else would ever fix it. Fires only from
	# RoomMap.rebuild(), i.e. on structural changes.
	_rooms.rooms_changed.connect(_on_rooms_changed)


func spawn_at(cell: Vector2i, raider_weapon: int, wall: Vector2i = NONE_CELL, entry: Vector2i = NONE_CELL) -> void:
	_current_cell = cell
	_entry_cell = cell
	_ship_wall = wall
	_ship_entry = entry
	weapon = raider_weapon
	position = _cell_centre(cell)
	reset_physics_interpolation()  # spawn placement: no glide from origin
	_rebuild_nav()
	_decide()
	add_to_group("raiders")


func current_cell() -> Vector2i:
	return _current_cell


## The hull wall this raider's ship attached to, or NONE_CELL.
func ship_wall() -> Vector2i:
	return _ship_wall


## The interior floor cell beside that wall (the room's entry).
func ship_entry() -> Vector2i:
	return _ship_entry


func is_alive() -> bool:
	return state != State.DEAD


## One-line HUD status: '"Razor" Kade: HP 24'. When no name was
## assigned (tests), the plain "Raider" label stands.
func status_line() -> String:
	var who := agent_name if not agent_name.is_empty() else "Raider"
	return "%s: HP %d" % [who, int(health)]


func take_hit(damage: float) -> bool:
	# A shot does `damage` HP (a laser pistol does 8; a raider has
	# 24 HP, so three hits kill). Returns true when this hit killed
	# the raider.
	if state == State.DEAD:
		return false
	health -= damage
	if health <= 0.0:
		health = 0.0
		_die()
		return true
	return false


func _die() -> void:
	state = State.DEAD
	_path.clear()
	_target_agent = null
	_target_machine = NONE_CELL
	died.emit(self)


func _physics_process(delta: float) -> void:
	if _grid == null or state == State.DEAD:
		return
	var cell := Vector2i(position / TILE_SIZE)
	if cell != _current_cell and _grid.in_bounds(cell):
		_current_cell = cell
	_tick_air_and_health(delta)
	if state == State.DEAD:
		return
	_tick_breath_check(delta)
	# The raid ends after 120s, or when no living agent remains:
	# a station with nobody left alive is not besieged forever.
	# Either way the raider walks back to where it came in and leaves.
	_leave_timer -= delta
	if _leave_timer <= 0.0 and state != State.LEAVING:
		_start_leaving()
		return
	# No living agent remains: the raid is over, whatever the
	# timer says. The raider walks back to where it came in and
	# leaves, instead of smashing machines for the full 120s.
	if state != State.LEAVING and not _any_living_agent():
		_start_leaving()
		return
	match state:
		State.TO_TARGET:
			_decide_timer -= delta
			if _decide_timer <= 0.0:
				_decide_timer = DECIDE_INTERVAL
				_decide()
			_move_along_path(delta)
			_check_attack_range()
		State.ATTACKING:
			_tick_attacking(delta)
		State.BREAKING:
			_tick_breaking(delta)
		State.FLEEING:
			_move_along_path(delta)
		State.LEAVING:
			_move_along_path(delta)


func _tick_air_and_health(delta: float) -> void:
	# Vacuum hurts, and the raider flees as soon as the air goes,
	# not only when health is low. A raider in vacuum dies in 3.0s
	# (24 HP at 8 HP/s), so it can flee several tiles and survive.
	if not _cell_is_breathable(_current_cell):
		health -= VACUUM_DAMAGE * delta
		if health <= 0.0:
			health = 0.0
			_die()
			return
		if state != State.FLEEING:
			_start_fleeing()


func _tick_breath_check(delta: float) -> void:
	_breath_timer -= delta
	if _breath_timer > 0.0:
		return
	_breath_timer = 0.5
	if _breathable_signature() != _breath_sig:
		_rebuild_nav(true)
		_validate_path()


## Pick the nearest target: a living guest or staff member, or a
## machine. Candidates are tried in Manhattan-distance order and
## the first one with a path wins. Agents are preferred over
## machines at the same distance (a tie goes to the agent), so a
## raider hunts people first and smashes equipment when no one is
## near. A machine is smashed from beside it, never from on top
## of it, and a target standing on a machine (a guest asleep in a
## bed) is approached from beside it too. A target in a room only
## reachable through a vent is never picked: the path fails and
## the next candidate is tried.
## True when at least one agent is still alive — a guest or a
## staff member. The raid ends when no living agent remains,
## whatever the timer says: staff alone keep a raid going.
func _any_living_agent() -> bool:
	for g in get_tree().get_nodes_in_group("guests"):
		if g.is_alive():
			return true
	for s in get_tree().get_nodes_in_group("staff"):
		if s.is_alive():
			return true
	# Traders count too: a raid with only a trader left aboard
	# does not end while they are still alive and fighting.
	for t in get_tree().get_nodes_in_group("traders"):
		if t.is_alive():
			return true
	return false


func _decide() -> void:
	if state == State.FLEEING or state == State.LEAVING or state == State.BREAKING:
		return
	_target_agent = null
	_target_machine = NONE_CELL
	var candidates: Array = []
	for g in get_tree().get_nodes_in_group("guests"):
		if not g.is_alive() or g.has_trait(Guest.Trait.DESPERADO):
			continue
		var d: int = abs(g.current_cell().x - _current_cell.x) + abs(g.current_cell().y - _current_cell.y)
		candidates.append({"kind": "agent", "agent": g, "dist": d})
	for s in get_tree().get_nodes_in_group("staff"):
		if not s.is_alive():
			continue
		var d2: int = abs(s.current_cell().x - _current_cell.x) + abs(s.current_cell().y - _current_cell.y)
		candidates.append({"kind": "agent", "agent": s, "dist": d2})
	# Traders are armed and fight back, so raiders target them like
	# any other person — never the cats, who are still ignored.
	for t in get_tree().get_nodes_in_group("traders"):
		if not t.is_alive():
			continue
		var d4: int = abs(t.current_cell().x - _current_cell.x) + abs(t.current_cell().y - _current_cell.y)
		candidates.append({"kind": "agent", "agent": t, "dist": d4})
	for c in _grid.machine_cells():
		if _grid.is_worn(c):
			continue  # already broken; smashing it again is pointless
		if _grid.wear_limit_for(_grid.get_machine(c)) < 0:
			continue  # never wears (a chair): nothing to break
		var d3: int = abs(c.x - _current_cell.x) + abs(c.y - _current_cell.y)
		candidates.append({"kind": "machine", "cell": c, "dist": d3})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		# abs() returns Variant in Godot 4, so declare int explicitly.
		var da: int = int(a["dist"])
		var db: int = int(b["dist"])
		if da != db:
			return da < db
		# A tie goes to the agent: hunt people first.
		return String(a["kind"]) == "agent" and String(b["kind"]) != "agent")
	for cand in candidates:
		if String(cand["kind"]) == "agent":
			# Untyped on purpose (see _target_agent): the agent is
			# a Guest or a Staff member, and Node2D has no
			# current_cell(), so typing it Node2D would be a parse
			# error. Dynamic calls are fine here.
			var agent = cand["agent"]
			var dest: Vector2i = agent.current_cell()
			if _grid.get_machine(dest) != StationGrid.Machine.NONE:
				# The target is standing on a machine (a guest
				# asleep in a bed): stop beside them instead of
				# walking onto the bed.
				dest = _nearest_adjacent_tile(dest)
				if dest == NONE_CELL:
					continue
			var path := _path_to(dest)
			if path.is_empty() and dest != _current_cell:
				continue
			_target_agent = agent
			_target_machine = NONE_CELL
			_path = path
			_path_index = 0
			state = State.TO_TARGET
			_check_attack_range()
			return
		else:
			# Machines are broken from beside them, never from
			# on top of them: path to the nearest walkable tile
			# next to the machine's footprint.
			var mcell: Vector2i = cand["cell"]
			var anchor := _grid.machine_anchor(mcell)
			var side := _nearest_machine_side_tile(anchor, _grid.get_machine(anchor))
			if side == NONE_CELL:
				continue
			var path2 := _path_to(side)
			if path2.is_empty() and side != _current_cell:
				continue
			_target_agent = null
			_target_machine = anchor
			_path = path2
			_path_index = 0
			state = State.TO_TARGET
			if path2.is_empty():
				# Already standing beside the machine: break it now.
				_start_breaking("machine", anchor)
			return
	# Nothing reachable: no living agent and no unbroken machine
	# with a path (the station may be a single sealed room, or
	# everything is behind vents). Wait and try again.
	_path.clear()
	state = State.TO_TARGET


## The nearest walkable tile beside `cell` (8-neighbourhood,
## orthogonal first by Manhattan distance), or NONE_CELL when
## every neighbour is a wall, a machine or out of bounds. The
## raider's own tile counts when it is already beside the target.
func _nearest_adjacent_tile(cell: Vector2i) -> Vector2i:
	var best := NONE_CELL
	var best_d: int = 99999
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
			Vector2i(1, -1), Vector2i(-1, -1), Vector2i(1, 1), Vector2i(-1, 1)]:
		# d comes from an untyped array literal, so d is Variant
		# and `var n := cell + d` cannot infer a type (Godot parse
		# error). Declare Vector2i explicitly.
		var n: Vector2i = cell + d
		if not _grid.in_bounds(n):
			continue
		if not _is_raider_walkable(n):
			continue
		var dist: int = abs(n.x - _current_cell.x) + abs(n.y - _current_cell.y)
		if dist < best_d:
			best_d = dist
			best = n
	return best


## The nearest walkable tile beside the machine anchored at
## `anchor` (beside any footprint tile), or NONE_CELL when the
## machine is boxed in. Raiders break machines from beside them,
## never standing on them.
func _nearest_machine_side_tile(anchor: Vector2i, machine: int) -> Vector2i:
	var best := NONE_CELL
	var best_d: int = 99999
	for offset in _grid.machine_footprint(machine, _grid.machine_facing(anchor)):
		var base: Vector2i = anchor + offset
		var n := _nearest_adjacent_tile(base)
		if n == NONE_CELL:
			continue
		var dist: int = abs(n.x - _current_cell.x) + abs(n.y - _current_cell.y)
		if dist < best_d:
			best_d = dist
			best = n
	return best


## In range to attack the target agent? A pistol shoots from
## anywhere in the same room; a sword needs an adjacent tile.
## When in range, stop walking and start attacking. The target may
## have been freed (a staff member killed by another raider is
## removed at once): is_instance_valid guards that, so a dangling
## reference re-decides instead of erroring.
func _check_attack_range() -> void:
	if _target_agent == null or not is_instance_valid(_target_agent) or not _target_agent.is_alive():
		_target_agent = null
		return
	if weapon == Weapon.PISTOL:
		if _rooms.room_at(_current_cell) == _rooms.room_at(_target_agent.current_cell()) and _rooms.room_at(_current_cell) != null:
			_path.clear()
			state = State.ATTACKING
			_attack_timer = 0.0  # hit at once, then every interval
			return
	else:
		var d: int = abs(_target_agent.current_cell().x - _current_cell.x) + abs(_target_agent.current_cell().y - _current_cell.y)
		if d <= 1:
			_path.clear()
			state = State.ATTACKING
			_attack_timer = 0.0
			return


func _tick_attacking(delta: float) -> void:
	if _target_agent == null or not is_instance_valid(_target_agent) or not _target_agent.is_alive():
		_target_agent = null
		_decide()
		return
	# The target moved out of range: a pistol needs the same room,
	# a sword needs an adjacent tile. Chase it again.
	if weapon == Weapon.PISTOL:
		if _rooms.room_at(_current_cell) != _rooms.room_at(_target_agent.current_cell()) or _rooms.room_at(_current_cell) == null:
			_decide()
			return
	else:
		var d: int = abs(_target_agent.current_cell().x - _current_cell.x) + abs(_target_agent.current_cell().y - _current_cell.y)
		if d > 1:
			_decide()
			return
	_attack_timer -= delta
	if _attack_timer > 0.0:
		return
	_attack_timer = ATTACK_INTERVAL
	_attack()


func _brightness() -> float:
	if not _fixture_brightness.is_valid():
		return 1.0
	return float(_fixture_brightness.call(_current_cell))


func _dark_move_multiplier() -> float:
	return Agent.dark_move_multiplier_for(_brightness())


func _attack() -> void:
	# 8 HP per hit, every 2.0s. A pistol shot shows a laser bolt
	# (like a staff shot, so the player sees it coming); a sword
	# swing is melee, no bolt. Either way the target takes the
	# damage at once; a hurt guest or staff member then seeks a
	# medical bed under the existing below-90 rules, and a guest
	# in the same room flees.
	if weapon == Weapon.PISTOL:
		# Darkness hit penalty (Matt, 2026-12-23): raiders always
		# hit in the light; in the dark the shot can miss wide.
		# Sword (melee) is exempt.
		var hit := randf() < clampf(1.0 - Agent.dark_hit_penalty_for(_brightness()), 0.05, 0.95)
		shot_fired.emit(position, _target_agent.position if hit else _target_agent.position + Vector2(24, -12))
		if not hit:
			return
	_target_agent.take_damage(DAMAGE)
	if not _target_agent.is_alive():
		_decide()


## Start breaking a door or a machine: 5s of work, then it breaks.
func _start_breaking(kind: String, cell: Vector2i) -> void:
	_break_kind = kind
	_break_cell = cell
	_break_timer = BREAK_TIME
	state = State.BREAKING


func _tick_breaking(delta: float) -> void:
	_break_timer -= delta
	if _break_timer > 0.0:
		return
	if _break_kind == "door":
		_grid.break_door(_break_cell)
	elif _break_kind == "machine":
		_grid.break_machine(_break_cell)
	_break_kind = ""
	_break_cell = NONE_CELL
	# Back to walking BEFORE re-deciding: _decide() returns early
	# while the state is still BREAKING, so without this the raider
	# would sit in BREAKING forever after its first break, doing
	# nothing (the break timer is already spent, so _tick_breaking
	# would just call _decide() again every frame, forever).
	state = State.TO_TARGET
	_decide()


func _start_fleeing() -> void:
	for cell in _nearest_breathable_cells():
		if cell == _current_cell:
			continue
		var path := _path_to(cell)
		if path.is_empty():
			continue
		_path = path
		_path_index = 0
		state = State.FLEEING
		return
	# Nowhere breathable to run to. Stay put and take damage;
	# _tick_air_and_health will kill the raider if air never returns.
	state = State.TO_TARGET


func _start_leaving() -> void:
	# Walk back to the cell the raider came in through, then leave.
	# If it cannot be reached (the way back is sealed), leave at
	# once instead of standing around forever.
	state = State.LEAVING
	_target_agent = null
	_target_machine = NONE_CELL
	_break_kind = ""
	_break_cell = NONE_CELL
	var path := _path_to(_entry_cell)
	if path.is_empty():
		_leave()
		return
	_path = path
	_path_index = 0


func _leave() -> void:
	state = State.DEAD
	_path.clear()
	left.emit(self)


func _move_along_path(delta: float) -> void:
	# When the path is empty the raider is idle, waiting for the
	# next decide: do nothing, so no timer is reset by a per-frame
	# call (the rats bug — an idle _arrive() that reset a timer
	# every frame froze the agent forever).
	if _path.is_empty():
		return
	if _path_index >= _path.size():
		_arrive()
		return
	var next: Vector2i = _path[_path_index]
	# A closed door on the path: stop and break it down (5s) instead
	# of walking through. After the break the door is broken-open
	# and the path is valid again, so the raider resumes walking.
	if (_grid.get_tile(next) == StationGrid.Tile.DOOR or _grid.get_tile(next) == StationGrid.Tile.STAFF_DOOR) and not _grid.is_door_open(next):
		_start_breaking("door", next)
		return
	var target_pos := _cell_centre(next)
	_update_facing(target_pos - position)
	position = position.move_toward(target_pos, SPEED * _dark_move_multiplier() * delta)
	if position.distance_to(target_pos) < 1.0:
		_path_index += 1
		if _path_index >= _path.size():
			_arrive()


func _arrive() -> void:
	_path.clear()
	if state == State.FLEEING:
		state = State.TO_TARGET
		_decide()
	elif state == State.LEAVING:
		_leave()
	elif state == State.TO_TARGET:
		# Arrived beside a machine: break it. Arrived at an
		# agent's cell (or the agent moved): re-decide, which
		# re-checks attack range first.
		if _target_machine != NONE_CELL:
			_start_breaking("machine", _target_machine)
		else:
			_decide()


## Breathable floor cells, nearest first.
func _nearest_breathable_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for y in _grid.size.y:
		for x in _grid.size.x:
			var c := Vector2i(x, y)
			if _grid.get_tile(c) != StationGrid.Tile.FLOOR:
				continue
			# Fleeing to empty floor, not onto a machine.
			if _grid.get_machine(c) != StationGrid.Machine.NONE:
				continue
			if not _rooms.is_breathable(c):
				continue
			cells.append(c)
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da: int = abs(a.x - _current_cell.x) + abs(a.y - _current_cell.y)
		var db: int = abs(b.x - _current_cell.x) + abs(b.y - _current_cell.y)
		return da < db)
	return cells


func _path_to(target: Vector2i) -> Array[Vector2i]:
	var path: Array[Vector2i] = []
	if _grid == null or not _grid.in_bounds(target):
		return path
	if _astar.is_point_solid(target):
		return path
	# Shared grid: open own tile only for this query (flee vacuum).
	var current_was_solid := _astar.is_point_solid(_current_cell)
	_astar.set_point_solid(_current_cell, false)
	# get_id_path returns cell coordinates as Vector2 values, so
	# each one must be converted to Vector2i: appending a Vector2
	# to an Array[Vector2i] does not convert it, and the path came
	# back empty — the raider could never path to a target in
	# another room (same bug as the rat's _path_to; guest and
	# staff already convert).
	var raw := _astar.get_id_path(_current_cell, target)
	if current_was_solid:
		_astar.set_point_solid(_current_cell, true)
	if raw.is_empty():
		return path
	for p in raw:
		path.append(Vector2i(p))
	if not path.is_empty() and path[0] == _current_cell:
		path.remove_at(0)
	return path


func _ensure_shared_nav() -> Dictionary:
	if _grid == null:
		return _nav_entry
	var key := str(_grid.get_instance_id())
	if not _shared_nav.has(key):
		_shared_nav[key] = {"astar": AStarGrid2D.new(), "built": false, "frame": -1, "refresh_frame": -1, "refresh_hash": 0, "epoch": -1}
	_nav_entry = _shared_nav[key]
	_astar = _nav_entry["astar"]
	return _nav_entry


func _rebuild_nav(force: bool = false) -> void:
	if _grid == null:
		return
	var entry := _ensure_shared_nav()
	var frame := Engine.get_process_frames()
	if bool(entry["built"]) and int(entry["epoch"]) == _nav_epoch and (int(entry["frame"]) == frame or not force):
		_breath_sig = _breathable_signature()
		return
	entry["frame"] = frame
	_astar.region = Rect2i(Vector2i.ZERO, _grid.size)
	_astar.cell_size = Vector2(TILE_SIZE, TILE_SIZE)
	# Diagonal movement (Matt, 2026-12-20): ONLY_IF_NO_OBSTACLES
	# allows a diagonal only when both orthogonal corner cells
	# are walkable in this nav, so it never expands the
	# reachable set and cannot slip past a closed door, staff
	# door, vent or wall corner. See Agent._rebuild_nav.
	_astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_astar.update()
	for y in _grid.size.y:
		for x in _grid.size.x:
			var c := Vector2i(x, y)
			_astar.set_point_solid(c, not _is_raider_walkable(c))
	entry["built"] = true
	entry["epoch"] = _nav_epoch
	_breath_sig = _breathable_signature()


## True when the step into _path[index] is diagonal and one of
## the two orthogonal corner cells has become solid in this
## nav since the path was planned. Mirrors
## Agent._diagonal_step_blocked: ONLY_IF_NO_OBSTACLES guarantees
## both corners were walkable at planning time, and this
## re-check in _validate_path stops a corner that closes
## mid-route (a door shut, a wall painted) being cut through.
func _diagonal_step_blocked(index: int) -> bool:
	if index < 0 or index >= _path.size():
		return false
	var from_cell: Vector2i = _current_cell if index == _path_index else _path[index - 1]
	var to_cell: Vector2i = _path[index]
	var delta: Vector2i = to_cell - from_cell
	if absi(delta.x) != 1 or absi(delta.y) != 1:
		return false
	return _astar.is_point_solid(Vector2i(to_cell.x, from_cell.y)) or _astar.is_point_solid(Vector2i(from_cell.x, to_cell.y))

func _validate_path() -> void:
	if state != State.TO_TARGET and state != State.FLEEING and state != State.LEAVING:
		return
	if _path.is_empty():
		return
	for i in range(_path_index, _path.size()):
		if _diagonal_step_blocked(i) or _astar.is_point_solid(_path[i]):
			_path.clear()
			if state == State.TO_TARGET:
				_decide()
			elif state == State.FLEEING:
				_start_fleeing()
			elif state == State.LEAVING:
				_start_leaving()
			return


func _on_tiles_changed(cells: Array) -> void:
	_refresh_nav_cells(cells)
	_validate_path()


## Refresh the nav solidity of just the given cells (see
## Agent._refresh_nav_cells): a door toggle used to rebuild the
## whole 40,000-cell AStar on every open and close.
func _refresh_nav_cells(cells: Array) -> void:
	if _grid == null:
		return
	var entry := _ensure_shared_nav()
	if not bool(entry["built"]):
		_rebuild_nav(true)
		return
	var frame := Engine.get_process_frames()
	var hash_value := hash(cells)
	if int(entry["refresh_frame"]) == frame and int(entry["refresh_hash"]) == hash_value:
		_breath_sig = _breathable_signature()
		return
	entry["refresh_frame"] = frame
	entry["refresh_hash"] = hash_value
	_nav_epoch += 1
	entry["epoch"] = _nav_epoch
	for c in cells:
		var cell: Vector2i = c
		if _grid.in_bounds(cell):
			_astar.set_point_solid(cell, not _is_raider_walkable(cell))
	_breath_sig = _breathable_signature()


func _on_machines_changed(cells: Array) -> void:
	_refresh_nav_cells(cells)
	_validate_path()


func _on_rooms_changed() -> void:
	_rebuild_nav(true)
	_validate_path()


## A raider walks like a guest, except it paths through closed
## doors it can break: a door is walkable when the room beyond has
## air, open or closed (a closed one is broken down on arrival).
## A vent is never walkable, open or closed: raiders are humanoid,
## they cannot crawl through a grille, so a vent-only room is safe
## from them. A floor tile is walkable when its room is breathable.
func _is_raider_walkable(c: Vector2i) -> bool:
	var t := _grid.get_tile(c)
	if t == StationGrid.Tile.DOOR or t == StationGrid.Tile.STAFF_DOOR:
		return _leads_to_breathable(c)
	if t == StationGrid.Tile.FLOOR:
		# Machines are solid: a raider paths around a bed,
		# never through it — so items cannot be used to
		# cheese a raid by blocking a corridor the raider then
		# walks straight through. A worn machine is broken down
		# and can be stepped over (see blocks_path).
		if _grid.blocks_path(c):
			return false
		return _rooms.is_breathable(c)
	return false


func _leads_to_breathable(c: Vector2i) -> bool:
	for d in DIRS:
		if _rooms.is_breathable(c + d):
			return true
	return false


func _cell_is_breathable(c: Vector2i) -> bool:
	if not _grid.in_bounds(c):
		return false
	var t := _grid.get_tile(c)
	if t == StationGrid.Tile.DOOR or t == StationGrid.Tile.VENT:
		return _leads_to_breathable(c)
	return _rooms.is_breathable(c)


func _breathable_signature() -> String:
	var sig := ""
	for r in _rooms.rooms:
		sig += "1" if r.is_breathable() else "0"
	return sig


func _cell_centre(c: Vector2i) -> Vector2:
	return Vector2(c) * TILE_SIZE + Vector2(TILE_SIZE * 0.5, TILE_SIZE * 0.5)


func _update_facing(step: Vector2) -> void:
	# Mirrors Agent._update_facing: the raider art faces right, so
	# moving right or up keeps it and moving left or down flips
	# it. Standing still keeps the last facing. Diagonal steps
	# face their horizontal direction unless the vertical
	# component is clearly dominant (FACING_HYSTERESIS), so a
	# near-vertical step does not flicker the sprite.
	if step == Vector2.ZERO:
		return
	if absf(step.y) > absf(step.x) * FACING_HYSTERESIS:
		_facing_right = step.y < 0.0
	elif step.x != 0.0:
		_facing_right = step.x > 0.0


## Main pushes the darkness tint for the cell this raider
## stands on, every frame; redraw only on change. Mirrors
## Agent.set_light_tint.
func set_light_tint(tint: Color) -> void:
	if tint != _light_tint:
		_light_tint = tint
		queue_redraw()


func _draw_agent_sprite(texture: Texture2D) -> void:
	# Mirrors Agent._draw_agent_sprite: 32x32 art, centred on the
	# raider, flipped with a -1 x-scale around the centre when
	# facing left; the transform is reset before returning, so
	# the dead X drawn after it is never flipped. The sprite's
	# only tint is the light tint, so the raider darkens and
	# colours with the room light (Matt, 2026-12-14).
	var rect := Rect2(Vector2(-16, -16), Vector2(32, 32))
	if not _facing_right:
		draw_set_transform(Vector2.ZERO, 0.0, Vector2(-1, 1))
	draw_texture_rect(texture, rect, false, _light_tint)
	if not _facing_right:
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Main sets this on the double-click focused (camera-followed)
## agent only; every other agent's path stays hidden (Matt,
## 2026-12-20). Redraws on change so the line appears/vanishes
## with the focus, not on the next movement tick.
func set_path_visible(visible: bool) -> void:
	if visible != _path_visible:
		_path_visible = visible
		queue_redraw()


## Path polyline, focused agent only — mirrors Agent._draw_path.
## Cats/rats/raiders never drew one before; focused-only is the
## same rule as guest/staff/trader now.
func _draw_path() -> void:
	if not _path_visible or _path.is_empty() or _path_index >= _path.size():
		return
	var pts := PackedVector2Array([Vector2.ZERO])
	for i in range(_path_index, _path.size()):
		pts.append(_cell_centre(_path[i]) - position)
	draw_polyline(pts, Color(1.0, 0.3, 0.3, 0.5), 2.0)


func _draw() -> void:
	_draw_path()
	# The sprite shows the weapon (ranged/melee), tinted only
	# by the room light; a dead raider keeps the X over it.
	var texture: Texture2D = RAIDER_TEXTURES[weapon]
	_draw_agent_sprite(texture)
	if state == State.DEAD:
		var font := ThemeDB.fallback_font
		draw_string(font, Vector2(-3, 3), "X", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.WHITE)
