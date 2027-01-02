class_name ShuttleSystem
extends RefCounted
## Shuttles: how guests arrive at and leave the station now that the
## dock block is gone. A shuttle docks at an airlock, a room with a
## door out to the vacuum and a regular door into the station (see
## RoomMap._compute_airlocks). One shuttle per airlock at a time.
## A trader's ship is the exception: it docks at a cargo dock, a
## bigger airlock-like room with a run of exterior doors (see
## RoomMap._compute_cargo_docks), never at a standard airlock.
##
## Lifecycle: Main calls dock_shuttle() on the arrival timer (or the
## player presses [G], or an event does). The shuttle opens the
## airlock's outer door, seals it so it does not vent (see
## Atmosphere.set_door_sealed), and pressurises the airlock room,
## so guests can stand in it even with no life support there. Its
## guests all step off at once onto free floor tiles in the airlock
## room (the manifest is capped by the room's free tiles at dock
## time, so they all fit), and wait there until the whole manifest
## has disembarked before proceeding into the station together.
## The first two guests off a shuttle travel as a pair (see
## Guest.set_group). Every guest on one shuttle shares a single
## stay length, rolled when the shuttle docks, so the group starts
## leaving together instead of one waiting in the airlock for
## another whose stay was much longer.
##
## The shuttle stays until every guest it brought is accounted for:
## waiting at its airlock to board, dead, or trapped. Trapped means
## a guest who has been trying to leave for 45 seconds without
## reaching an airlock, usually because the way there is blocked;
## the shuttle does not wait for them forever, and they can catch a
## later shuttle. When it leaves, everyone waiting at its airlock
## boards, even guests from another shuttle. Departure is the
## arrival in reverse: the passengers all proceed to the airlock,
## and once they are all present there, they board and it departs.
##
## Airlocks are keyed by their exterior door cell, not by room id:
## rooms are rebuilt from scratch after any edit and their ids shift,
## but a door cell only changes when the player edits that tile.
## Main drives this from _process (update), after Atmosphere, and
## shows shuttle_event messages in the HUD.

signal shuttle_event(text: String)
signal shuttle_docked  # a guest shuttle docked (ledger); trader ships do not count

const TRAPPED_AFTER := 45.0  # seconds trying to leave without reaching an airlock
const BLOCKED_AFTER := 10.0  # seconds stuck retrying departure (not walking to the airlock) before the shuttle leaves without them
const SPAWN_STALL_AFTER := 10.0  # seconds with no one stepping off before a shuttle gives up on its remaining guests
const APPROACH_TIME := 4.0  # seconds a shuttle takes to fly in from deep space to the airlock, so arrivals are visible instead of appearing
const APPROACH_DIST := 8.0  # tiles out from the airlock where the approach starts
const TILE_SIZE := 32  # px per tile; must match StationView.TILE_SIZE, used to place the approaching ship in pixels
const MAX_MANIFEST := 6  # most guests one shuttle ever brings, whatever the airlock size; the station itself has no guest cap

const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]

var _grid: StationGrid
var _rooms: RoomMap
var _atmosphere: Atmosphere
var _guests: Array  # Main's guest list, passed by reference
var _spawn_guest: Callable  # (shuttle_id: int, archetype: int, purpose: int) -> Guest (null when no free tile); -1 means pick normally
var _pick_purpose: Callable  # () -> int, Main's _pick_purpose (uniform over the licensed, currently-served purposes, -1 when no service is open); invalid means every shuttle is Diners
var _reservations = null  # PoiReservations, for counting free disembark tiles; null means count every floor tile
var _shuttles: Array = []  # shuttle dicts: {"id", "door_cell", "anchor_cell", "manifest", "pending", "guests", "archetype", "purpose", "stay", "spawn_stall"}
var _approaching: Array = []  # shuttles still flying in: {"id", "door_cell", "anchor_cell", "manifest", "archetype", "purpose", "t", "centre"}; t goes 0->1 over APPROACH_TIME, centre is the ship's current pixel position (the view draws it there)
var _next_id := 0


func setup(station_grid: StationGrid, room_map: RoomMap, atmosphere: Atmosphere, guests: Array, spawn_guest: Callable, reservations = null, pick_purpose: Callable = Callable()) -> void:
	_grid = station_grid
	_rooms = room_map
	_atmosphere = atmosphere
	_guests = guests
	_spawn_guest = spawn_guest
	_reservations = reservations
	_pick_purpose = pick_purpose


func update(delta: float) -> void:
	# Approaching shuttles fly in from deep space first: advance
	# each one's progress, and dock it (open the door, seal it,
	# start disembarking) the moment it reaches the airlock. An
	# approaching shuttle whose airlock is gone (the player rebuilt
	# it mid-approach) turns away instead of docking nowhere.
	for shuttle in _approaching.duplicate():
		var room := room_for_shuttle(shuttle)
		# A trader's ship approaches a cargo dock, not an airlock:
		# the room must still qualify, or the ship turns away.
		var is_trader_approach := bool(shuttle.get("is_trader", false))
		if room == null or (not room.is_cargo_dock if is_trader_approach else not room.is_airlock):
			_approaching.erase(shuttle)
			continue
		shuttle["t"] = float(shuttle["t"]) + delta / APPROACH_TIME
		shuttle["centre"] = _approach_centre(shuttle)
		if float(shuttle["t"]) >= 1.0:
			_approaching.erase(shuttle)
			_dock_now(shuttle)
	for shuttle in _shuttles.duplicate():
		var room := room_for_shuttle(shuttle)
		var is_trader_docked := bool(shuttle.get("is_trader", false))
		if room == null or (not room.is_cargo_dock if is_trader_docked else not room.is_airlock):
			# The airlock (or cargo dock) is gone (player rebuilt
			# it): the shuttle leaves now instead of waiting on a
			# room that no longer exists. Anyone waiting there
			# still boards.
			_depart_shuttle(shuttle)
			continue
		if is_trader_docked:
			# A trader's ship holds ALL of the cargo dock's outer
			# doors open and sealed, and keeps the dock
			# pressurised, so the trader and their goods can stand
			# in it with no life support. It never unloads or
			# departs on its own: it stays until the trader boards
			# it (Main calls depart_trader), or until the cargo
			# dock is rebuilt away underneath it (handled above).
			for d in room.outer_doors:
				_grid.set_door_open(d, true)
				_atmosphere.set_door_sealed(d, true)
			room.air = 1.0
			continue
		# Hold the outer door open while docked, and keep the
		# airlock pressurised: the shuttle's air fills the small
		# room, so guests can stand in it with no life support.
		_grid.set_door_open(shuttle["door_cell"], true)
		room.air = 1.0
		# Guests all step off at once onto free floor tiles in the
		# airlock room, and wait there until the whole manifest has
		# disembarked before proceeding into the station (see
		# Guest.State.ARRIVING). If a tile is blocked, the rest
		# stay aboard and disembarking is retried next update; the
		# stall timer below gives up on them after 10s with no one
		# stepping off, and the guests already off are released
		# then (see is_fully_disembarked).
		if shuttle["pending"] > 0:
			shuttle["spawn_stall"] = float(shuttle["spawn_stall"]) + delta
			while int(shuttle["pending"]) > 0:
				var guest: Guest = _spawn_guest.call(shuttle["id"], shuttle["archetype"], shuttle["purpose"])
				if guest == null:
					break
				shuttle["pending"] = int(shuttle["pending"]) - 1
				shuttle["spawn_stall"] = 0.0
				(shuttle["guests"] as Array).append(guest)
				if (shuttle["guests"] as Array).size() == 2:
					var first: Guest = (shuttle["guests"] as Array)[0]
					first.set_group(shuttle["id"], guest)
					guest.set_group(shuttle["id"], first)
		# Leave once every guest brought is accounted for: waiting
		# at this airlock, dead, or trapped. Guests still out in
		# the station, enjoying their stay or walking to the
		# airlock, keep the shuttle waiting. A shuttle whose
		# remaining guests cannot disembark (no free tile in the
		# airlock, e.g. the room shrank after docking) does not
		# wait forever: after 10s with no one stepping off, it
		# leaves with whoever arrived, and the rest stay aboard,
		# never having arrived. A pickup shuttle (empty manifest)
		# has no manifest guests to wait on, so it leaves when
		# every guest trying to leave is accounted for instead
		# (see _pickup_ready).
		var ready_to_leave := false
		if int(shuttle["manifest"]) == 0:
			ready_to_leave = _pickup_ready(shuttle)
		else:
			var stalled := int(shuttle["pending"]) > 0 and float(shuttle["spawn_stall"]) > SPAWN_STALL_AFTER
			ready_to_leave = (int(shuttle["pending"]) == 0 or stalled) and _all_accounted_for(shuttle)
		if ready_to_leave:
			_depart_shuttle(shuttle)


## Start a shuttle's approach to a free airlock. Returns false
## when there is no free airlock. `archetype` is -1 for the normal
## reputation mix, or one archetype for the whole shuttle (the VIP
## event docks a one-guest VIP shuttle). `purpose` is -1 for "pick
## one" (Main's _pick_purpose, uniform over the licensed,
## currently-served purposes; -1 when no service is open,
## in which case no shuttle approaches at all), or one
## purpose for the whole shuttle: a shuttle is
## a group travelling together, so every guest off it shares the
## purpose, and the shared stay is rolled from that purpose's
## range (see _roll_shuttle_stay). The shuttle does not dock
## at once: it flies in from APPROACH_DIST tiles out over
## APPROACH_TIME seconds (see update), and only then opens the
## door, seals it, and starts disembarking. While it is
## approaching, its airlock is reserved — no second shuttle
## approaches or docks there. The manifest is capped by the
## airlock room's free floor tiles now, so every guest on it fits
## when it arrives. A manifest of 0 is a pickup shuttle: it brings
## no one, it only collects guests trying to leave (see
## _pickup_ready for when it leaves).
func dock_shuttle(manifest_size: int, archetype: int = -1, purpose: int = -1, quest_spec: Dictionary = {}) -> bool:
	# Try the airlocks in a random order, not room-id order: with
	# more than one airlock, always taking the first free one meant
	# every shuttle used the same (usually the newest, lowest-id)
	# airlock and the original never saw a shuttle at all, even
	# though it was free. Shuffling spreads arrivals across all
	# free airlocks.
	var airlocks := _rooms.airlock_rooms()
	airlocks.shuffle()
	for room in airlocks:
		# _shuttle_at_room returns {} when the airlock is free, not
		# null: an empty Dictionary is not null in GDScript, so a
		# null check here made every airlock look occupied and no
		# shuttle ever docked. An approaching shuttle reserves
		# its airlock too, so a second shuttle never approaches
		# the same one.
		if not _shuttle_at_room(room).is_empty():
			continue
		if _approaching_at_room(room):
			continue
		var door: Vector2i = room.outer_door
		if door == Vector2i(-1, -1):
			continue
		# The manifest cannot exceed the airlock room's free floor
		# tiles, nor the per-shuttle cap (6): a guest only steps
		# off onto a free tile, and the guests already off hold
		# those tiles while they wait to board, so a bigger
		# manifest strands the rest aboard forever: the shuttle
		# will not leave while anyone is still pending, and no
		# tile ever frees up. A room with no free tile at all
		# cannot receive a shuttle yet.
		# A manifest of 0 is a pickup shuttle: it brings no one,
		# it only collects guests trying to leave, so the
		# free-tile cap does not apply to it and it may dock at
		# any free airlock.
		var manifest := mini(mini(manifest_size, MAX_MANIFEST), _free_tiles_in(room))
		if manifest <= 0 and manifest_size > 0:
			continue
		# QUEST_NEIGHBOUR_FIXES: a quest party that must arrive
		# together (gunslingers) only docks where it all fits;
		# a capped manifest would strand the rest behind the
		# first shuttle holding the airlock.
		if bool(quest_spec.get("exact_fit", false)) and manifest < manifest_size:
			continue
		# A shuttle with guests gets one purpose for the whole
		# manifest (see the dock_shuttle comment). A pickup
		# shuttle brings no one, so its purpose is -1 and it
		# docks even when every service is closed: departing
		# guests still need collecting. An explicit purpose
		# is a forcing seam and bypasses the gate; the picked
		# purpose is -1 when no service is open for any
		# licensed purpose, and then no shuttle approaches —
		# checked here, before the approach starts, so a
		# shuttle never docks and then fails to spawn.
		var shuttle_purpose := purpose
		if manifest > 0 and shuttle_purpose < 0:
			shuttle_purpose = int(_pick_purpose.call()) if _pick_purpose.is_valid() else Guest.Purpose.DINER
			if shuttle_purpose < 0:
				return false
		_next_id += 1
		var shuttle := {
			"id": _next_id,
			"door_cell": door,
			"anchor_cell": _anchor_for_door(room, door),
			"manifest": manifest,
			"archetype": archetype,
			"purpose": shuttle_purpose,
			"quest_spec": quest_spec.duplicate(),
			"t": 0.0,
			"centre": Vector2.ZERO,
		}
		shuttle["centre"] = _approach_centre(shuttle)
		_approaching.append(shuttle)
		return true
	return false


## Dock a trader's ship at a free cargo dock: the same approach
## as a guest shuttle, but the ship carries no manifest — it is a
## visiting merchant, not an arrival — and it docks at a cargo
## dock, never at a standard airlock. The ship anchors at the
## dock's primary door (the middle of its exterior-door run) and
## holds all of the dock's outer doors open while it is there.
## Main spawns the Trader agent when it sees the docked trader
## shuttle. Returns false when no cargo dock is free (Main retries
## in 15s). A station with no cargo dock never sees a trader.
func dock_trader() -> bool:
	# One trader at a time: a second trader ship never approaches
	# while one is docked or flying in. Main guards this too (it
	# only calls dock_trader when no trader is aboard or
	# approaching), but the invariant belongs here — the system
	# should not be able to hold two traders at once.
	if not docked_trader().is_empty() or approaching_trader():
		return false
	var docks := _rooms.cargo_dock_rooms()
	docks.shuffle()
	for room in docks:
		if not _shuttle_at_room(room).is_empty():
			continue
		if _approaching_at_room(room):
			continue
		var door: Vector2i = room.primary_door
		if door == Vector2i(-1, -1):
			continue
		_next_id += 1
		var shuttle := {
			"id": _next_id,
			"door_cell": door,
			"anchor_cell": _anchor_for_door(room, door),
			"manifest": 0,
			"archetype": -1,
			"purpose": -1,
			"is_trader": true,
			"t": 0.0,
			"centre": Vector2.ZERO,
		}
		shuttle["centre"] = _approach_centre(shuttle)
		_approaching.append(shuttle)
		return true
	return false


## The docked trader shuttle, or {} when no trader is docked.
func docked_trader() -> Dictionary:
	for shuttle in _shuttles:
		if bool(shuttle.get("is_trader", false)):
			return shuttle
	return {}


## True while a trader's ship is flying in (approach unfinished).
func approaching_trader() -> bool:
	for shuttle in _approaching:
		if bool(shuttle.get("is_trader", false)):
			return true
	return false


## Send the trader's ship away now (called when the trader boards
## it after the visit ends). The ship never auto-departs, so this
## is the only way it leaves — unless the airlock was rebuilt away
## underneath it, in which case update() already departed it.
func depart_trader() -> void:
	var shuttle := docked_trader()
	if shuttle.is_empty():
		return
	_depart_shuttle(shuttle)


## The ship's current pixel centre while it approaches: the door
## tile's centre, pushed out into space by the remaining approach
## distance (APPROACH_DIST tiles at t=0, at the door at t=1).
## The view draws the approaching shuttle at this centre.
func _approach_centre(shuttle: Dictionary) -> Vector2:
	var door: Vector2i = shuttle["door_cell"]
	var anchor: Vector2i = shuttle["anchor_cell"]
	var out := door - anchor
	var door_centre := (Vector2(door) + Vector2(0.5, 0.5)) * TILE_SIZE
	var dist := APPROACH_DIST * (1.0 - clampf(float(shuttle["t"]), 0.0, 1.0))
	return door_centre + Vector2(out) * dist * TILE_SIZE


## Dock an approaching shuttle now that it has reached the airlock:
## open the outer door, seal it against venting, pressurise the
## room, and start disembarking. This is the old dock_shuttle's
## tail, run on arrival instead of on request.
func _dock_now(shuttle: Dictionary) -> void:
	var door: Vector2i = shuttle["door_cell"]
	if bool(shuttle.get("is_trader", false)):
		# A trader's ship: no manifest, no stay, no disembarking.
		# Main spawns the Trader agent from this docked dict.
		# The keys mirror the guest dict so any reader (the view,
		# status_text) can rely on them existing. All of the cargo
		# dock's outer doors open and seal, and the docked dict
		# keeps the whole list so departure can close them again.
		var dock_room := room_for_shuttle(shuttle)
		var dock_doors: Array = [door]
		if dock_room != null:
			dock_doors = dock_room.outer_doors.duplicate()
			for d in dock_doors:
				_grid.set_door_open(d, true)
				_atmosphere.set_door_sealed(d, true)
		_shuttles.append({
			"id": shuttle["id"],
			"door_cell": door,
			"door_cells": dock_doors,
			"anchor_cell": shuttle["anchor_cell"],
			"manifest": 0,
			"pending": 0,
			"guests": [],
			"archetype": -1,
			"purpose": -1,
			"is_trader": true,
			"stay": 0.0,
			"spawn_stall": 0.0,
		})
		shuttle_event.emit("A trader docked at the Cargo Dock.")
		return
	_grid.set_door_open(door, true)
	_atmosphere.set_door_sealed(door, true)
	var manifest: int = shuttle["manifest"]
	var quest_spec: Dictionary = shuttle.get("quest_spec", {})
	var stay := _roll_shuttle_stay(int(shuttle["purpose"]))
	if quest_spec.has("stay") and float(quest_spec["stay"]) > 0.0:
		stay = float(quest_spec["stay"])
	var docked := {
		"id": shuttle["id"],
		"door_cell": door,
		"anchor_cell": shuttle["anchor_cell"],
		"manifest": manifest,
		"pending": manifest,
		"guests": [],
		"archetype": shuttle["archetype"],
		"purpose": shuttle["purpose"],
		"quest_spec": quest_spec,
		"stay": stay,
		"spawn_stall": 0.0,
	}
	_shuttles.append(docked)
	shuttle_docked.emit()
	if manifest == 0:
		shuttle_event.emit("A shuttle docked at the Airlock to pick up departing guests.")
	else:
		shuttle_event.emit("Shuttle docked at the Airlock, %d guest%s aboard." % [manifest, "" if manifest == 1 else "s"])


## True when a shuttle is already approaching this airlock room
## (or cargo dock: a trader approaches its primary door, which is
## not the room's outer_door — an airlock has one exterior door,
## a cargo dock has a run of them).
func _approaching_at_room(room: RoomMap.Room) -> bool:
	for shuttle in _approaching:
		if shuttle["door_cell"] == room.outer_door:
			return true
		if room.is_cargo_dock and shuttle["door_cell"] == room.primary_door:
			return true
	return false


## One-line summary of every airlock, for the arrival note, so the
## player can see why no shuttle is coming: free tiles out of total
## tiles per airlock, and whether a shuttle is docked there.
## e.g. "#0: 0/2 free, #1: 2/2 free (docked), #8: 1/2 free".
func airlock_status() -> String:
	var parts: Array[String] = []
	for room in _rooms.airlock_rooms():
		var label := "#%d: %d/%d free" % [room.id, _free_tiles_in(room), room.cells.size()]
		if not _shuttle_at_room(room).is_empty():
			label += " (docked)"
		elif _approaching_at_room(room):
			label += " (incoming)"
		parts.append(label)
	if parts.is_empty():
		return "no airlocks"
	return ", ".join(parts)


## The shuttles currently docked, for the view to draw. A copy, so
## drawing never sees the list change under it.
func docked_shuttles() -> Array:
	return _shuttles.duplicate()


## The shuttles still flying in, for the view to draw at their
## current approach centre. A copy, like docked_shuttles().
func approaching_shuttles() -> Array:
	return _approaching.duplicate()


## Number of airlocks with no shuttle docked at them and none
## approaching: an approaching shuttle reserves its airlock.
func free_airlock_count() -> int:
	var n := 0
	for room in _rooms.airlock_rooms():
		if _shuttle_at_room(room).is_empty() and not _approaching_at_room(room):
			n += 1
	return n


## True when a shuttle is docked at the airlock with this outer door.
## A trader's ship holds every outer door of its cargo dock, so any
## of them counts as docked (the view uses this to keep the LEAK tag
## off a docked cargo dock's doors).
func is_docked_at(door_cell: Vector2i) -> bool:
	for shuttle in _shuttles:
		if shuttle["door_cell"] == door_cell:
			return true
		if bool(shuttle.get("is_trader", false)):
			var room := room_for_shuttle(shuttle)
			if room != null and room.outer_doors.has(door_cell):
				return true
	return false


## The airlock room a shuttle is docked at, resolved fresh each
## time from its anchor cell, since room ids shift on rebuild.
## Returns null when the room is gone.
func room_for_shuttle(shuttle: Dictionary) -> RoomMap.Room:
	return _rooms.room_at(shuttle["anchor_cell"])


## The airlock room a shuttle id is docked at, or null when no such
## shuttle is docked (it already left, or the id is stale).
func room_for_shuttle_id(shuttle_id: int) -> RoomMap.Room:
	var shuttle := _shuttle_by_id(shuttle_id)
	if shuttle.is_empty():
		return null
	return room_for_shuttle(shuttle)


## One stay length for every guest on a shuttle, rolled when it
## docks, so the group starts leaving together. The stay comes
## from the shuttle's purpose (every guest off it shares the
## purpose, so the purpose's range is the group's range): a
## Diner shuttle stays 30-60s, an Overnight shuttle 300-420s.
## A pickup shuttle has no purpose (-1) and no stay.
func _roll_shuttle_stay(purpose: int) -> float:
	if purpose < 0:
		return 0.0
	var params: Dictionary = Guest.PURPOSE_PARAMS[purpose]
	return randf_range(float(params["stay_min"]), float(params["stay_max"]))


## The shared stay length of a shuttle, in seconds, or -1 when no
## such shuttle is docked. Main passes it to each guest it spawns
## off the shuttle, so they all stay the same length.
func shuttle_stay(shuttle_id: int) -> float:
	var shuttle := _shuttle_by_id(shuttle_id)
	if shuttle.is_empty():
		return -1.0
	return float(shuttle["stay"])


## QUESTS_FACTION_REP: the quest guest spec this shuttle carries,
## {} for an ordinary shuttle. Main reads it per guest spawned.
## QUEST_NEIGHBOUR_FIXES: quest guests still travelling in,
## per quest id (approaching manifest + docked pending).
func quest_in_flight_map() -> Dictionary:
	var out := {}
	for shuttle in _approaching:
		var spec: Dictionary = shuttle.get("quest_spec", {})
		var qid: int = int(spec.get("quest_id", 0))
		if qid > 0:
			out[qid] = int(out.get(qid, 0)) + int(shuttle["manifest"])
	for shuttle in _shuttles:
		var spec: Dictionary = shuttle.get("quest_spec", {})
		var qid: int = int(spec.get("quest_id", 0))
		if qid > 0 and int(shuttle.get("pending", 0)) > 0:
			out[qid] = int(out.get(qid, 0)) + int(shuttle["pending"])
	return out


## QUEST_NEIGHBOUR_FIXES: abandoning/failing a quest turns its
## inbound shuttle away and stops a docked one disembarking.
func cancel_quest_shuttles(quest_id: int) -> void:
	for shuttle in _approaching.duplicate():
		var spec: Dictionary = shuttle.get("quest_spec", {})
		if int(spec.get("quest_id", 0)) == quest_id:
			_approaching.erase(shuttle)
	for shuttle in _shuttles:
		var spec: Dictionary = shuttle.get("quest_spec", {})
		if int(spec.get("quest_id", 0)) == quest_id:
			shuttle["pending"] = 0
			shuttle["quest_spec"] = {}


## QUEST_NEIGHBOUR_FIXES: largest party one airlock can
## receive, for quest eligibility (gunslingers fit together).
func largest_airlock_capacity() -> int:
	var best := 0
	for room in _rooms.airlock_rooms():
		best = maxi(best, mini(MAX_MANIFEST, _free_tiles_in(room)))
	return best


func quest_spec_for_shuttle(shuttle_id: int) -> Dictionary:
	var shuttle := _shuttle_by_id(shuttle_id)
	if shuttle.is_empty():
		return {}
	var spec: Dictionary = shuttle.get("quest_spec", {})
	return spec.duplicate()


## True when a shuttle's whole manifest has disembarked, or the
## shuttle has given up on the rest (stalled: no one stepped off
## for 10s), or it is gone. Arriving guests wait in the airlock
## until this is true, then proceed into the station together.
func is_fully_disembarked(shuttle_id: int) -> bool:
	var shuttle := _shuttle_by_id(shuttle_id)
	if shuttle.is_empty():
		return true
	if int(shuttle["pending"]) <= 0:
		return true
	return float(shuttle["spawn_stall"]) > SPAWN_STALL_AFTER


## A free airlock for a departing guest to head for: their own
## shuttle's airlock if it is still docked, else any docked
## shuttle's. Returns {} when no shuttle is docked anywhere.
func find_boarding_airlock(preferred_shuttle_id: int) -> Dictionary:
	var preferred := _shuttle_by_id(preferred_shuttle_id)
	# _shuttle_by_id returns {} for a stale id, not null, so check
	# is_empty(): passing an empty Dictionary to room_for_shuttle
	# would try to resolve a room from a missing anchor cell.
	# Guests never board a trader's ship: it is a merchant vessel,
	# not a passenger shuttle, and a guest waiting at its door
	# would be stranded there until the trader left.
	if not preferred.is_empty() and not bool(preferred.get("is_trader", false)):
		var room := room_for_shuttle(preferred)
		if room != null:
			return {"room": room, "door_cell": preferred["door_cell"]}
	for shuttle in _shuttles:
		if bool(shuttle.get("is_trader", false)):
			continue
		var other_room := room_for_shuttle(shuttle)
		if other_room != null:
			return {"room": other_room, "door_cell": shuttle["door_cell"]}
	return {}


## One line per docked shuttle for the HUD: how many have arrived,
## how many are still aboard waiting to step off, and how many are
## waiting at the airlock to board. Empty when no shuttle is docked.
func status_text() -> String:
	var lines: Array[String] = []
	for shuttle in _shuttles:
		if bool(shuttle.get("is_trader", false)):
			lines.append("Trader docked at the Cargo Dock")
			continue
		var arrived := (shuttle["guests"] as Array).size()
		var waiting := 0
		for guest in _guests:
			if guest.state == Guest.State.LEAVING and guest._waiting_door == shuttle["door_cell"]:
				waiting += 1
		var parts: Array[String] = ["%d arrived" % arrived]
		if int(shuttle["pending"]) > 0:
			parts.append("%d still aboard" % int(shuttle["pending"]))
		if waiting > 0:
			parts.append("%d waiting to board" % waiting)
		lines.append("Shuttle %d: %s" % [int(shuttle["id"]), ", ".join(parts)])
	return "\n".join(lines)


## Floor tiles in a room a guest could step off onto: no machine,
## and not claimed as a stopping tile by another agent. The shuttle
## pressurises the room, so its current air level does not matter.
func _free_tiles_in(room: RoomMap.Room) -> int:
	var n := 0
	for c in room.cells:
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		if _reservations != null and not _reservations.is_tile_free(c, -1):
			continue
		n += 1
	return n


## A floor cell of the airlock room next to the outer door, used to
## find the room again after a rebuild. Falls back to the door cell
## itself (room_at returns null for a door, so this only matters
## when no floor neighbour exists, which cannot happen for a real
## airlock room).
func _anchor_for_door(room: RoomMap.Room, door: Vector2i) -> Vector2i:
	for d in DIRS:
		var n: Vector2i = door + d
		if _grid.get_tile(n) == StationGrid.Tile.FLOOR and _rooms.room_at(n) == room:
			return n
	return door


func _shuttle_by_id(shuttle_id: int) -> Dictionary:
	for shuttle in _shuttles:
		if int(shuttle["id"]) == shuttle_id:
			return shuttle
	return {}


func _shuttle_at_room(room: RoomMap.Room) -> Dictionary:
	for shuttle in _shuttles:
		if room_for_shuttle(shuttle) == room:
			return shuttle
	return {}


## True when every guest the shuttle brought is dead, trapped, or
## waiting at this shuttle's airlock to board. A guest who left on
## another shuttle (a trapped guest catching a later one) no longer
## counts: their reference is freed, so it is skipped.
func _all_accounted_for(shuttle: Dictionary) -> bool:
	for guest in shuttle["guests"] as Array:
		if not is_instance_valid(guest):
			continue
		if not guest.is_alive():
			continue
		if guest.state == Guest.State.LEAVING:
			# Waiting at an airlock to board: accounted for, whether
			# it is this shuttle's airlock (they will board it) or
			# a different one (they are boarding another shuttle, or
			# they are stranded at an airlock with no shuttle, and
			# either way this shuttle cannot board them from there
			# and must not wait for them forever). Without this, a
			# guest stranded at a second airlock stalls this shuttle
			# for good: they are LEAVING (so the blocked rule does
			# not apply) and their _depart_wait was reset to 0 when
			# they started boarding (so the trapped rule does not
			# apply either).
			continue
		# A guest who has been trying to leave for a while but is
		# not actually walking to the airlock is stuck in the
		# retry loop: the airlock room is full of other waiting
		# guests, so no tile ever frees up for them. The shuttle
		# does not wait the full trapped time for them; they catch
		# the next shuttle instead. A guest who IS walking there
		# (DEPARTING) is not stuck, however slow the walk is.
		if (guest.state == Guest.State.IDLE or guest.state == Guest.State.WANDER) and float(guest._depart_wait) > BLOCKED_AFTER:
			continue
		if float(guest._depart_wait) > TRAPPED_AFTER:
			continue
		return false
	return true


## True when a pickup shuttle (empty manifest) can leave: every guest
## trying to leave is dead, trapped, waiting at an airlock, or
## heading to a different airlock. A guest still walking to THIS
## airlock keeps it waiting; a guest stuck retrying (IDLE/WANDER
## with _depart_wait past BLOCKED_AFTER) is accounted for, so the
## shuttle does not wait forever for someone who cannot reach it.
## A normal shuttle waits on its manifest instead (see
## _all_accounted_for); a pickup has no manifest, so it waits on
## the departing guests.
func _pickup_ready(shuttle: Dictionary) -> bool:
	var door: Vector2i = shuttle["door_cell"]
	for guest in _guests:
		if not is_instance_valid(guest):
			continue
		if not guest.is_alive():
			continue
		if not guest._trying_to_leave:
			continue
		if guest.state == Guest.State.LEAVING:
			continue  # waiting at an airlock (this one or another); accounted for
		if guest.state == Guest.State.DEPARTING and guest._target_door != door:
			continue  # walking to a different airlock; accounted for
		if (guest.state == Guest.State.IDLE or guest.state == Guest.State.WANDER) and float(guest._depart_wait) > BLOCKED_AFTER:
			continue  # stuck retrying; accounted for
		if float(guest._depart_wait) > TRAPPED_AFTER:
			continue  # trapped; accounted for
		return false
	return true


## Close up the airlock and board everyone waiting at it, manifest
## or not: a trapped guest from an earlier shuttle who made it here
## leaves on this one.
func _depart_shuttle(shuttle: Dictionary) -> void:
	var boarded := 0
	for guest in _guests.duplicate():
		if guest.state == Guest.State.LEAVING and guest._waiting_door == shuttle["door_cell"]:
			guest.board_shuttle()
			boarded += 1
	if bool(shuttle.get("is_trader", false)):
		# Close and unseal every outer door of the cargo dock,
		# not just the primary one the ship anchored at.
		var doors: Array = shuttle.get("door_cells", [shuttle["door_cell"]])
		for d in doors:
			_grid.set_door_open(d, false)
			_atmosphere.set_door_sealed(d, false)
	else:
		_grid.set_door_open(shuttle["door_cell"], false)
		_atmosphere.set_door_sealed(shuttle["door_cell"], false)
	_shuttles.erase(shuttle)
	if bool(shuttle.get("is_trader", false)):
		shuttle_event.emit("The trader's ship departed.")
	else:
		shuttle_event.emit("Shuttle departed with %d guest%s." % [boarded, "" if boarded == 1 else "s"])
