## A space rat: a small pest that arrives on a shuttle with guests,
## wanders room to room, and annoys guests until a staff member
## shoots it. Rats are deliberately simple: no needs and no health
## damage to guests. A living rat in a room containing a vending
## machine, either kitchen, or a refrigerator eats meal stock —
## one meal per EAT_INTERVAL seconds spent in such a room,
## cheapest stock first (StationFood.take_cheapest_meal) — so an
## ignored rat cancels a vending machine's dispensing rate. They
## stay until shot (or killed by vacuum).
## They never leave on their own: once a rat is aboard, it is on
## the station until it is killed — there is no shuttle fallback
## and no timer that sends it away.
##
## Movement: a rat wanders to random reachable floor tiles, passing
## through open doors and open vents like a guest (closed doors and
## closed vents block it; staff doors are solid, like for guests).
## It never claims a tile or a POI, and it passes through occupied
## tiles, so it never blocks a guest or a staff member and never
## gets stuck on one. It is drawn smaller than a guest.
##
## Health: 8 HP, and a laser pistol does 8 damage, so one hit still
## kills. Vacuum hurts it like a guest (8 HP/s), so a rat in vacuum
## dies in 1.0s — not instant: it can flee a tile or two and survive.
## A one-tile flee (0.25s) costs 2 HP, leaving 6.
class_name Rat
extends Node2D

signal died(rat: Rat)
signal meal_eaten(rat: Rat)  # a meal was eaten from stock; Main throttles the Events warning

const TILE_SIZE := 32
const SPEED := 128.0  # px/sec, same as a guest
const FACING_HYSTERESIS := 1.25  # mirrors Agent: vertical decides facing only when clearly dominant
const MAX_HEALTH := 8.0  # HP; a laser pistol does 8 damage, so one hit kills
const VACUUM_DAMAGE := 8.0  # HP/s in vacuum, same as a guest
const EAT_INTERVAL := 15.0  # seconds in a food room per meal eaten, matching one vending machine's dispensing interval
const FOOD_MACHINES: Array[int] = [StationGrid.Machine.VENDING, StationGrid.Machine.KITCHEN, StationGrid.Machine.GOURMET_KITCHEN, StationGrid.Machine.REFRIGERATOR]  # a room containing any of these is a room a rat can eat stock in
const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
## Rat sprite in res://assets/agents/: 32x32, facing right;
## _draw_agent_sprite flips it when the rat moves left or down.
const RAT_TEXTURE: Texture2D = preload("res://assets/agents/rat.png")

enum State { WANDER, FLEEING, DEAD }

var health := MAX_HEALTH
var state: int = State.WANDER
var _grid: StationGrid = null
var _rooms: RoomMap = null
var _food: StationFood = null
var _eat_timer := 0.0  # seconds accumulated in a food room toward the next meal; pauses outside one
var _food_room: RoomMap.Room = null  # room the cached food-room verdict belongs to
var _in_food_room := false  # cached: _food_room contains a FOOD_MACHINES machine
var _current_cell := Vector2i(-1, -1)
var _astar := AStarGrid2D.new()
# Shared nav per species (Matt, 2026-12-23): one grid, frame-deduped refresh/rebuild.
static var _shared_nav := {}
static var _nav_epoch := 0
var _nav_entry := {}
var _path: Array[Vector2i] = []
var _path_index := 0
var _path_visible := false  # path polyline drawn only while double-click focused (camera follow, Matt 2026-12-20); Main toggles via set_path_visible
var _facing_right := true  # sprite facing: rat art faces right, flipped when moving left/down
var _light_tint := Color.WHITE  # darkness tint for the sprite, pushed by Main each frame (StationView.light_tint_at); sprite only, the dead X stays readable
var _wander_timer := 0.0
var _breath_timer := 0.0
var _breath_sig := ""


func setup(station_grid: StationGrid, room_map: RoomMap, food: StationFood) -> void:
	_grid = station_grid
	_rooms = room_map
	_food = food
	# A door opening or closing changes which tiles are walkable, so
	# the nav must refresh when tiles or doors change — exactly like
	# guests and staff. Without this, a rat that spawned while the
	# airlock door was shut kept treating the (now open) door as a
	# wall and never left the airlock: its AStar was only rebuilt
	# on spawn and when air changed, never when a door opened.
	_grid.tiles_changed.connect(_on_tiles_changed)
	_grid.door_state_changed.connect(_on_tiles_changed)
	_grid.machines_changed.connect(_on_machines_changed)
	# The room partition itself changed (rooms merged or split):
	# rebuild with the new rooms, like guests. A floor tile the
	# player just painted joins a room, and rat walkability
	# depends on that room's air — the incremental refresh at
	# tiles_changed time still saw the old rooms, and the breath
	# signature does not change when a room merely gains a tile,
	# so nothing else would ever fix it. Fires only from
	# RoomMap.rebuild(), i.e. on structural changes.
	_rooms.rooms_changed.connect(_on_rooms_changed)


func spawn_at(cell: Vector2i) -> void:
	_current_cell = cell
	position = _cell_centre(cell)
	reset_physics_interpolation()  # spawn placement: no glide from origin
	_rebuild_nav()
	_pick_wander_target()
	add_to_group("rats")


func current_cell() -> Vector2i:
	return _current_cell


func is_alive() -> bool:
	return state != State.DEAD


func take_hit(damage: float) -> bool:
	# A shot does `damage` HP (a laser pistol does 8, which is the
	# rat's full health, so one hit kills). Returns true when this
	# hit killed the rat.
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
	_tick_eating(delta)
	_tick_breath_check(delta)
	match state:
		State.WANDER:
			_wander_timer -= delta
			_move_along_path(delta)
			if _path.is_empty() and _wander_timer <= 0.0:
				_pick_wander_target()
		State.FLEEING:
			_move_along_path(delta)


## Eat meal stock while in a food room: one meal per
## EAT_INTERVAL seconds accumulated in such a room, cheapest
## stock first. The timer pauses outside a food room rather
## than resetting, so ducking through a door does not save the
## stock. No stock at the due moment resets the timer, so a
## restock is not instantly eaten. Dead rats never reach here
## (_process returns first).
func _tick_eating(delta: float) -> void:
	if _food == null or not _room_has_food_machine():
		return
	_eat_timer += delta
	while _eat_timer >= EAT_INTERVAL:
		_eat_timer -= EAT_INTERVAL
		if _food.take_cheapest_meal() == "":
			_eat_timer = 0.0
			return
		meal_eaten.emit(self)


## Whether the room the rat stands in contains a vending
## machine, either kitchen, or a refrigerator. The verdict is
## cached per room object and invalidated when machines or the
## room partition change, so the room's cells are scanned once
## per room entry, not every frame.
func _room_has_food_machine() -> bool:
	var room := _rooms.room_at(_current_cell)
	if room == null:
		_food_room = null
		_in_food_room = false
		return false
	if room == _food_room:
		return _in_food_room
	_food_room = room
	_in_food_room = false
	for c in room.cells:
		if _grid.get_machine(c) in FOOD_MACHINES:
			_in_food_room = true
			break
	return _in_food_room


func _tick_air_and_health(delta: float) -> void:
	# Vacuum hurts, and the rat flees as soon as the air goes, not
	# only when health is low. A rat in vacuum dies in 1.0s (8 HP
	# at 8 HP/s), so it can flee a tile or two and survive: a
	# one-tile flee costs 2 HP, leaving 6.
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


func _move_along_path(delta: float) -> void:
	# When the path is empty the rat is idle, waiting for the
	# wander timer: do nothing, so the timer counts down. The old
	# code called _arrive() here, and _arrive() resets the wander
	# timer to 1-3s — every frame — so the timer never reached 0
	# and the rat never picked a new target: it moved once and then
	# stopped forever. Only _arrive() when a path actually finishes.
	if _path.is_empty():
		return
	if _path_index >= _path.size():
		_arrive()
		return
	var target_pos := _cell_centre(_path[_path_index])
	_update_facing(target_pos - position)
	position = position.move_toward(target_pos, SPEED * delta)
	if position.distance_to(target_pos) < 1.0:
		_path_index += 1
		if _path_index >= _path.size():
			_arrive()


func _arrive() -> void:
	_path.clear()
	if state == State.FLEEING:
		state = State.WANDER
		_wander_timer = randf_range(1.0, 3.0)
	elif state == State.WANDER:
		_wander_timer = randf_range(1.0, 3.0)


func _pick_wander_target() -> void:
	# Pick a random breathable room, then a random cell in it. A
	# room's cells are all floor, so this finds a valid target
	# almost every time. The old code picked a random cell from the
	# whole grid (64x48, mostly empty space), so with a small
	# starter station only ~2% of picks were a floor tile at all:
	# five tries usually all failed and the rat waited 2s to try
	# again, sitting still for minutes at a time.
	var rooms := _rooms.rooms
	if rooms.is_empty():
		_wander_timer = 2.0
		return
	for _attempt in 5:
		var room: RoomMap.Room = rooms[randi_range(0, rooms.size() - 1)]
		if not room.is_breathable():
			continue
		if room.cells.is_empty():
			continue
		var c: Vector2i = room.cells[randi_range(0, room.cells.size() - 1)]
		if c == _current_cell:
			continue
		# A rat never wanders onto a machine tile: machines are
		# solid for it, so the path would fail anyway — skip the
		# wasted attempt.
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		var path := _path_to(c)
		if path.is_empty():
			continue
		_path = path
		_path_index = 0
		_wander_timer = randf_range(4.0, 8.0)
		return
	_wander_timer = 2.0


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
	# _tick_air_and_health will kill the rat if air never returns.
	state = State.WANDER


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
	# back empty — so _pick_wander_target never found a route and
	# the rat never moved. This was the rats-don't-move bug, three
	# reports in: the nav, the timer and the target picking were
	# all fine, but every path came back empty at this line.
	# Guest and staff already convert (see their _path_to); the
	# rat was missing it.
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
			_astar.set_point_solid(c, not _is_rat_walkable(c))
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
	if state != State.WANDER and state != State.FLEEING:
		return
	if _path.is_empty():
		return
	for i in range(_path_index, _path.size()):
		if _diagonal_step_blocked(i) or _astar.is_point_solid(_path[i]):
			_path.clear()
			if state == State.WANDER:
				_pick_wander_target()
			elif state == State.FLEEING:
				# A door closed on the flee path: try fleeing again
				# (it re-paths to the nearest breathable cell, or
				# falls back to WANDER if none is reachable). Without
				# this, a fleeing rat with a cleared path would stand
				# still in FLEEING forever: _move_along_path no longer
				# calls _arrive() on an empty path.
				_start_fleeing()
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
			_astar.set_point_solid(cell, not _is_rat_walkable(cell))
	_breath_sig = _breathable_signature()


func _on_machines_changed(cells: Array) -> void:
	_food_room = null  # a food machine may have appeared or gone; re-derive the cached verdict
	_refresh_nav_cells(cells)
	_validate_path()


func _on_rooms_changed() -> void:
	_food_room = null  # room objects are rebuilt; the cached verdict's room is stale
	_rebuild_nav(true)
	_validate_path()


func _is_rat_walkable(c: Vector2i) -> bool:
	var t := _grid.get_tile(c)
	# A rat goes through any open door (regular or staff) or an open
	# vent, and only when the room beyond has air. A closed door or
	# vent blocks it, like a wall. Rats are not staff, but they
	# squeeze through an open staff door just like any other open
	# door: a staff room is only rat-proof while its door is shut.
	if t == StationGrid.Tile.DOOR or t == StationGrid.Tile.STAFF_DOOR or t == StationGrid.Tile.VENT:
		if not _grid.is_door_open(c):
			return false
		return _leads_to_breathable(c)
	if t == StationGrid.Tile.FLOOR:
		# Machines are solid: a rat paths around a bed, never
		# through it. A worn machine is broken
		# down and can be stepped over (see blocks_path).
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
	# Mirrors Agent._update_facing: the rat art faces right, so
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


## Main pushes the darkness tint for the cell this rat
## stands on, every frame; redraw only on change. Mirrors
## Agent.set_light_tint.
func set_light_tint(tint: Color) -> void:
	if tint != _light_tint:
		_light_tint = tint
		queue_redraw()


func _draw_agent_sprite(texture: Texture2D) -> void:
	# Mirrors Agent._draw_agent_sprite: 32x32 art, centred on the
	# rat, flipped with a -1 x-scale around the centre when
	# facing left; the transform is reset before returning, so
	# the dead X drawn after it is never flipped. The sprite's
	# only tint is the light tint, so the rat darkens and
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
	draw_polyline(pts, Color(0.8, 0.8, 0.8, 0.5), 2.0)


func _draw() -> void:
	_draw_path()
	# The sprite is the read now, tinted only by the room light;
	# a dead rat keeps the X over the sprite.
	_draw_agent_sprite(RAT_TEXTURE)
	if state == State.DEAD:
		var font := ThemeDB.fallback_font
		draw_string(font, Vector2(-3, 3), "X", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.WHITE)
