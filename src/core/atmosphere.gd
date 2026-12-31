class_name Atmosphere
extends RefCounted
## Moves air between rooms. Each room holds one number (0 = vacuum, 1 = full).
##
## Per tick:
##  1. Open doors between two rooms equalize their air (weighted by room size).
##  2. Rooms with breach tiles or an open door onto space lose air. A hole in a
##     big room drains it slowly; the same hole in a closet drains it fast.
##     A door sealed by a docked shuttle does not vent, even open: the
##     shuttle is docked to it. See set_door_sealed().
##  3. Powered life support machines add air to their room, but only if that
##     room is sealed (no breach tiles, no open door onto space).
##
## Call `update(delta)` every frame. The sim itself ticks at TICK seconds.

signal air_changed

const TICK := 0.25
const DOOR_FLOW := 0.8       # fraction of the air difference equalized per second
const LEAK_COEFF := 2.5      # air lost per second = LEAK_COEFF * holes / room size
const SUPPORT_OUTPUT := 3.0  # tiles' worth of air one machine adds per second

var _grid: StationGrid
var _rooms: RoomMap
var _power = null  # StationPower, optional: life support only adds air when powered
var _accum := 0.0
var _sealed_doors := {}  # Vector2i -> true, exterior doors a docked shuttle is sealed to


func _init(grid: StationGrid, room_map: RoomMap, power_system = null) -> void:
	_grid = grid
	_rooms = room_map
	_power = power_system


## Mark an exterior door as sealed by a docked shuttle (or unseal
## it when the shuttle leaves). A sealed door does not vent its
## room, even when it is open.
func set_door_sealed(cell: Vector2i, sealed: bool) -> void:
	if sealed:
		_sealed_doors[cell] = true
	else:
		_sealed_doors.erase(cell)


func update(delta: float) -> void:
	_accum += minf(delta, 0.5)  # avoid a burst of catch-up ticks after a hitch
	var changed := false
	while _accum >= TICK:
		_accum -= TICK
		if _step(TICK):
			changed = true
	if changed:
		air_changed.emit()


## Returns true if any room's air changed noticeably.
func _step(dt: float) -> bool:
	var rooms := _rooms.rooms
	var before := PackedFloat32Array()
	for r in rooms:
		before.append(r.air)

	# 1. Open doors: equalize between rooms, or vent to space.
	var open_to_space := {}  # Room -> number of open doors onto space
	for link in _rooms.door_links:
		if not _grid.is_door_open(link.cell):
			continue
		if link.room_b == null:
			if not _sealed_doors.has(link.cell):
				open_to_space[link.room_a] = open_to_space.get(link.room_a, 0) + 1
		else:
			_equalize(link.room_a, link.room_b, dt)

	# 2. Leaks.
	for r in rooms:
		var holes: int = r.breach_cells.size() + open_to_space.get(r, 0)
		if holes > 0:
			r.air -= LEAK_COEFF * float(holes) / float(r.cells.size()) * dt
			# Venting sucks messes out into space: any mess in a
			# room that is venting is cleared. remove_mess only
			# emits when a mess was actually there, so this is a
			# no-op on a clean room.
			for mc in _grid.mess_cells():
				var mcell: Vector2i = mc
				if _rooms.room_at(mcell) == r:
					_grid.remove_mess(mcell)

	# 3. Life support. Only in sealed rooms, and only when the unit
	# is switched on AND receiving power. An unpowered life support
	# adds no air, exactly as if it were switched off. A broken
	# (worn) life support adds no air either, until repaired. A
	# life support Mk II pressurizes at triple the rate (3x,
	# Matt 2026-12-31, on 4 power — see station_grid POWER_USE)
	# SUPPORT_OUTPUT). A multi-tile unit is one machine: it is
	# counted once, on its anchor cell, or a 2x2 Mk II would
	# pressurize once per footprint tile.
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue
		var m := _grid.get_machine(c)
		var output := 0.0
		if m == StationGrid.Machine.LIFE_SUPPORT:
			output = SUPPORT_OUTPUT
		elif m == StationGrid.Machine.LIFE_SUPPORT_MK_II:
			output = SUPPORT_OUTPUT * 3.0  # LIFE_SUPPORT_MK_II_TRIPLE
		else:
			continue
		if not _grid.is_machine_on(c):
			continue
		if _grid.is_worn(c):
			continue
		if _power != null and not _power.is_powered(c):
			continue
		var r := _rooms.room_at(c)
		if r == null or not r.is_sealed() or open_to_space.has(r):
			continue
		r.air += output / float(r.cells.size()) * dt

	var changed := false
	for i in rooms.size():
		rooms[i].air = clampf(rooms[i].air, 0.0, 1.0)
		if absf(rooms[i].air - before[i]) > 0.0005:
			changed = true
	return changed


func _equalize(a: RoomMap.Room, b: RoomMap.Room, dt: float) -> void:
	var na := float(a.cells.size())
	var nb := float(b.cells.size())
	var avg := (a.air * na + b.air * nb) / (na + nb)
	var f := minf(DOOR_FLOW * dt, 1.0)
	a.air += (avg - a.air) * f
	b.air += (avg - b.air) * f
