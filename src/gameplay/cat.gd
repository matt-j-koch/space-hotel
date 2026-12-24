## A station cat: a pet the player hires, with no needs and no
## wages beyond the upfront cost. Cats do two things: wander, and
## hunt rats. They cannot open doors — a closed door blocks them
## exactly like a rat — and they flee vacuum like a rat. A guest
## or staff member can pet a wandering cat (see Guest._try_start_
## petting / Staff._try_start_petting): the cat sits still while
## it is being pet, then goes back to wandering or hunting.
##
## A cat for sale (is_for_sale) stands in the cargo dock with the
## trader and never leaves it: it only hunts rats in its own room
## and only wanders to cells in its own room, until the player
## buys it and it joins the crew. Vacuum fleeing is the one
## exception — a cat fleeing for its life may leave the dock.
##
## Health and size sit between a person (100 HP, radius 11) and a
## rat (8 HP, radius 6): 50 HP, radius 8, and a little faster than
## either (160 px/s) so it can run a rat down. A pounce does 8
## damage — a rat's full health — so one catch kills. Cats never
## leave on their own, and raiders ignore them: they are not
## guests, staff, or machines, so they are never targeted and
## never keep a raid going.
class_name Cat
extends Node2D

signal died(cat: Cat)

const TILE_SIZE := 32
const SPEED := 160.0  # px/sec, faster than a guest or a rat, so it can run a rat down
const FACING_HYSTERESIS := 1.25  # mirrors Agent: vertical decides facing only when clearly dominant
const MAX_HEALTH := 50.0  # HP, between a rat (8) and a person (100)
const VACUUM_DAMAGE := 8.0  # HP/s in vacuum, same as a guest or a rat
const CATCH_DAMAGE := 8.0  # a pounce does a rat's full health in damage, so one catch kills
const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
## Cat sprite in res://assets/agents/: 32x32, facing right;
## _draw_agent_sprite flips it when the cat moves left or down.
const CAT_TEXTURE: Texture2D = preload("res://assets/agents/cat.png")

enum State { WANDER, HUNTING, FLEEING, PETTING, DEAD }

var health := MAX_HEALTH
var state: int = State.WANDER
var agent_name := ""  # the cat's nickname ("Razor"), set by Main at hire (at adoption, for a cat bought from a trader); "" before that
var is_for_sale := false  # true while this cat is stock in the trader's cargo dock: it stays in the dock, hunts and wanders only there, and does not count toward the 3-cat cap
var _grid: StationGrid = null
var _rooms: RoomMap = null
var _current_cell := Vector2i(-1, -1)
var _astar := AStarGrid2D.new()
# Shared nav per species (Matt, 2026-12-23): one grid, frame-deduped refresh/rebuild.
static var _shared_nav := {}
static var _nav_epoch := 0
var _nav_entry := {}
var _path: Array[Vector2i] = []
var _path_index := 0
var _path_visible := false  # path polyline drawn only while double-click focused (camera follow, Matt 2026-12-20); Main toggles via set_path_visible
var _facing_right := true  # sprite facing: cat art faces right, flipped when moving left/down
var _light_tint := Color.WHITE  # darkness tint for the sprite, pushed by Main each frame (StationView.light_tint_at); sprite only, the dead X stays readable
var _wander_timer := 0.0
var _hunt_timer := 0.0
var _hunt_rat: Rat = null
var _breath_timer := 0.0
var _breath_sig := ""
var _petter: Node2D = null  # the guest or staff member petting this cat, null when not being pet
var _pet_timer := 0.0
var _pet_duration := 4.0


func setup(station_grid: StationGrid, room_map: RoomMap) -> void:
	_grid = station_grid
	_rooms = room_map
	# A door opening or closing changes which tiles are walkable, so
	# the nav must refresh when tiles or doors change — exactly like rats.
	_grid.tiles_changed.connect(_on_tiles_changed)
	_grid.door_state_changed.connect(_on_tiles_changed)
	_grid.machines_changed.connect(_on_machines_changed)
	# The room partition itself changed (rooms merged or split):
	# rebuild with the new rooms, like guests. A floor tile the
	# player just painted joins a room, and cat walkability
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
	add_to_group("cats")


func current_cell() -> Vector2i:
	return _current_cell


func is_alive() -> bool:
	return state != State.DEAD


## What the cat is doing, for the People tab and the inspector.
func activity_text() -> String:
	match state:
		State.HUNTING:
			return "Hunting a rat"
		State.FLEEING:
			return "Fleeing"
		State.PETTING:
			return "Being pet"
		State.DEAD:
			return "Dead"
	return "Wandering"


## The petting side of the interaction. Called by the guest or
## staff member starting a pet (see _start_petting): the cat sits
## still for `duration` seconds. stop_being_pet is the early
## release (the petter finished, left, or died); the PETTING
## branch in _process is the backstop, so a petter who vanishes
## mid-pet does not leave the cat sitting here forever.
func start_being_pet(petter: Node2D, duration: float) -> void:
	if state == State.DEAD:
		return
	_petter = petter
	_pet_timer = 0.0
	_pet_duration = duration
	_path.clear()
	state = State.PETTING


func stop_being_pet(petter: Node2D) -> void:
	if _petter != petter:
		return
	_petter = null
	if state == State.PETTING:
		state = State.WANDER
		_wander_timer = 0.0  # decide at once (hunt or wander)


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
	_tick_breath_check(delta)
	match state:
		State.WANDER:
			_wander_timer -= delta
			_move_along_path(delta)
			_try_catch_rat()
			if _path.is_empty() and _wander_timer <= 0.0:
				_decide()
		State.HUNTING:
			_hunt_timer -= delta
			if _hunt_timer <= 0.0:
				_hunt_timer = 0.5
				_repath_hunt()
			if state != State.HUNTING:
				# The re-path decided something else (the rat
				# died or is unreachable): do not walk a stale
				# path toward a dead rat's cell.
				return
			_move_along_path(delta)
			_try_catch_rat()
		State.FLEEING:
			_move_along_path(delta)
		State.PETTING:
			# Being pet: sit still. The petter ends this on time
			# (or early, if they leave); the extra second is the
			# backstop, and the petter's own timer is shorter, so
			# they always finish first and the cat never ends a
			# pet early.
			_pet_timer += delta
			if _pet_timer >= _pet_duration + 1.0:
				_petter = null
				state = State.WANDER
				_wander_timer = 0.0
	queue_redraw()


func _tick_air_and_health(delta: float) -> void:
	# Vacuum hurts, and the cat flees as soon as the air goes, not
	# only when health is low. A cat in vacuum dies in about 6s
	# (50 HP at 8 HP/s) — longer than a rat's 1s, so it can wait
	# out a brief air loss. But like guests and rats it cannot
	# cross vacuum floor: only an open door to a breathable room
	# is walkable from vacuum, so a cat deep in a vacuum room
	# stays and takes damage (see _start_fleeing's fallback).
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
	# When the path is empty the cat is idle, waiting for a timer:
	# do nothing, so the timer counts down. (The rat had the same
	# bug: _arrive() reset the wander timer every frame, so the
	# timer never reached 0 and the rat never picked a new target.)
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
	elif state == State.HUNTING:
		# Arrived where the rat was: it moved on. Re-path at once.
		_hunt_timer = 0.0


## Hunt or wander: the nearest living rat with a route to it is
## the target; otherwise pick a wander target. Called when the
## cat has nothing to do, and whenever a hunt fails (the rat died
## or went behind a closed door).
func _decide() -> void:
	var target := _nearest_huntable_rat()
	if target != null:
		_hunt_rat = target
		state = State.HUNTING
		_hunt_timer = 0.0  # re-path at once
	else:
		_hunt_rat = null
		state = State.WANDER
		_pick_wander_target()


func _nearest_huntable_rat() -> Rat:
	var rats: Array = get_tree().get_nodes_in_group("rats")
	# Nearest first, so the cat chases the closest rat. A rat with
	# no route (behind a closed door) is skipped, not chased.
	# A cat for sale only hunts rats in its own room (the cargo
	# dock): chasing one out of the dock would leave the dock.
	var my_room: RoomMap.Room = null
	if is_for_sale:
		my_room = _rooms.room_at(_current_cell)
		if my_room == null:
			return null
	rats.sort_custom(func(a: Variant, b: Variant) -> bool:
		var da: int = abs(a.current_cell().x - _current_cell.x) + abs(a.current_cell().y - _current_cell.y)
		var db: int = abs(b.current_cell().x - _current_cell.x) + abs(b.current_cell().y - _current_cell.y)
		return da < db)
	for rat in rats:
		var r: Rat = rat
		if not r.is_alive():
			continue
		if my_room != null:
			var rat_room := _rooms.room_at(r.current_cell())
			if rat_room == null or rat_room.id != my_room.id:
				continue
		if _path_to(r.current_cell()).is_empty():
			continue
		return r
	return null


func _repath_hunt() -> void:
	# The rat moved: re-path to where it is now. If it died or
	# there is no route (it went behind a closed door), decide
	# again: another rat, or wander. A cat for sale also gives up
	# when the rat leaves its room (the cargo dock): the hunt
	# stays in the dock.
	if _hunt_rat == null or not is_instance_valid(_hunt_rat) or not _hunt_rat.is_alive():
		_decide()
		return
	if is_for_sale:
		var my_room := _rooms.room_at(_current_cell)
		var rat_room := _rooms.room_at(_hunt_rat.current_cell())
		if my_room == null or rat_room == null or rat_room.id != my_room.id:
			_decide()
			return
	var path := _path_to(_hunt_rat.current_cell())
	if path.is_empty():
		_decide()
		return
	_path = path
	_path_index = 0


func _try_catch_rat() -> void:
	# A rat on the cat's own tile is caught: one pounce kills.
	# Only one catch per frame, so two rats sharing the tile do
	# not both die at once.
	for rat in get_tree().get_nodes_in_group("rats"):
		var r: Rat = rat
		if not r.is_alive():
			continue
		if r.current_cell() != _current_cell:
			continue
		r.take_hit(CATCH_DAMAGE)
		# Caught one: stop walking and look for the next rat (or
		# wander) at once.
		_hunt_rat = null
		_path.clear()
		state = State.WANDER
		_wander_timer = 0.0
		return


func _pick_wander_target() -> void:
	# A cat for sale wanders only inside its own room (the cargo
	# dock): it never leaves the dock unless purchased.
	if is_for_sale:
		var my_room := _rooms.room_at(_current_cell)
		if my_room == null or my_room.cells.is_empty():
			_wander_timer = 2.0
			return
		for _attempt in 5:
			var c: Vector2i = my_room.cells[randi_range(0, my_room.cells.size() - 1)]
			if c == _current_cell:
				continue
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
		return
	# Pick a random breathable room, then a random cell in it. A
	# room's cells are all floor, so this finds a valid target
	# almost every time. (The rat had the same fix: picking a
	# random cell from the whole grid almost never lands on floor.)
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
		# A cat never wanders onto a machine tile: machines are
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
	# _tick_air_and_health will kill the cat if air never returns.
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
	# back empty. (The rat had this bug: every path came back
	# empty and the rat never moved.)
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
			_astar.set_point_solid(c, not _is_cat_walkable(c))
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
	if state != State.WANDER and state != State.HUNTING and state != State.FLEEING:
		return
	if _path.is_empty():
		return
	for i in range(_path_index, _path.size()):
		if _diagonal_step_blocked(i) or _astar.is_point_solid(_path[i]):
			_path.clear()
			if state == State.WANDER:
				_decide()
			elif state == State.HUNTING:
				_repath_hunt()
			elif state == State.FLEEING:
				# A door closed on the flee path: try fleeing again
				# (it re-paths to the nearest breathable cell, or
				# falls back to WANDER if none is reachable).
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
			_astar.set_point_solid(cell, not _is_cat_walkable(cell))
	_breath_sig = _breathable_signature()


func _on_machines_changed(cells: Array) -> void:
	_refresh_nav_cells(cells)
	_validate_path()


func _on_rooms_changed() -> void:
	_rebuild_nav(true)
	_validate_path()


func _is_cat_walkable(c: Vector2i) -> bool:
	var t := _grid.get_tile(c)
	# A cat goes through any open door (regular or staff) or an open
	# vent, and only when the room beyond has air. A closed door or
	# vent blocks it: cats cannot open doors. Like rats, they
	# squeeze through an open staff door just like any other open
	# door: a staff room is only cat-proof while its door is shut.
	if t == StationGrid.Tile.DOOR or t == StationGrid.Tile.STAFF_DOOR or t == StationGrid.Tile.VENT:
		if not _grid.is_door_open(c):
			return false
		return _leads_to_breathable(c)
	if t == StationGrid.Tile.FLOOR:
		# Machines are solid: a cat paths around a bed, never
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
	# Mirrors Agent._update_facing: the cat art faces right, so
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


## Main pushes the darkness tint for the cell this cat
## stands on, every frame; redraw only on change. Mirrors
## Agent.set_light_tint.
func set_light_tint(tint: Color) -> void:
	if tint != _light_tint:
		_light_tint = tint
		queue_redraw()


func _draw_agent_sprite(texture: Texture2D) -> void:
	# Mirrors Agent._draw_agent_sprite: 32x32 art, centred on the
	# cat, flipped with a -1 x-scale around the centre when
	# facing left; the transform is reset before returning, so
	# the dead X drawn after it is never flipped. The sprite's
	# only tint is the light tint, so the cat darkens and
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
	draw_polyline(pts, Color(1.0, 0.7, 0.3, 0.5), 2.0)


func _draw() -> void:
	_draw_path()
	# The sprite is the read now, tinted only by the room light;
	# a dead cat keeps the X over the sprite.
	_draw_agent_sprite(CAT_TEXTURE)
	if state == State.DEAD:
		var font := ThemeDB.fallback_font
		draw_string(font, Vector2(-3, 3), "X", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.WHITE)
