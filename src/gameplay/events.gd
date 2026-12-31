class_name StationEvents
extends RefCounted
## Random events: the shocks that break the sim out of steady state.
## Nothing unexpected ever happens in the base sim, guests arrive on
## a steady timer and use the same facilities, so events are the
## cheapest way to make one run feel different from the last. Each
## event reuses a system that already exists (breaches and air,
## arrivals, satisfaction, fuel, food, power, lighting), so no new
## sim machinery was needed to add them.
##
## Roster and weights are Matt's sheet Events tab (2026-12-16):
## power surge and cruise liner were deleted there ("not fun" /
## "not special anymore") and are gone from the code. The pick is
## weighted by EVENT_WEIGHTS, renormalised among the events that
## can fire right now, so a gated-out event's share spreads over
## the rest instead of wasting the roll. Scheduling: the first
## event comes 90s after the game starts, then one every 90-180s;
## if nothing can fire, the timer tries again in 30s. Main drives
## this from _process (update) and shows the message via the
## event_happened signal. Events can be toggled with [E] in Main;
## a flare already running finishes its minute regardless (Main
## owns the flare timer, not this class).

signal event_happened(text: String)
signal event_fired(event_name: String)  # ledger counter key, emitted once per fired event

const FIRST_EVENT_DELAY := 90.0
const MIN_INTERVAL := 90.0
const MAX_INTERVAL := 180.0
const RETRY_DELAY := 30.0
const BAD_FOOD_PENALTY := 15.0
## Share of fired events, sheet Events tab Chance column
## (Matt 2026-12-16). Sums to 100; renormalised over the
## can-fire subset at pick time.
const EVENT_WEIGHTS := {
	"meteorite": 16.0,
	"raiders": 16.0,
	"bad_food": 14.0,
	"vip": 10.0,
	"price_shock": 8.0,
	"blue_flare": 7.0,
	"red_flare": 7.0,
	"rat_infestation": 7.0,
	"skilled_applicant": 6.0,
	"self_replicating_fuel": 4.0,
	"self_replicating_food": 4.0,
	"generator_explosion": 0.7,
	"reactor_explosion": 0.3,
}
const PRICE_SHOCK_AMOUNT := 8  # cr the raw fuel price moves, clamped inside the hidden band
const FLARE_SECONDS := 60.0  # both solar flares: power/repair effect and light override last one minute
const BLUE_FLARE_POWER := 50  # extra power capacity during a blue flare
const RAT_INFESTATION_COUNT := 8  # rats spawned in a food room
const APPLICANT_COST := 100  # cr the skilled applicant asks to join (Main charges it on accept)

const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
const NONE_CELL := Vector2i(-1, -1)
const RAIDER_MIN := 1
const RAIDER_MAX := 8  # Matt 2026-12-16 (was 4): bigger stations draw bigger raids

var _grid: StationGrid
var _rooms: RoomMap
var _guests: Array  # Main's guest list, passed by reference
var _staff: Array  # Main's staff list, passed by reference (raid size counts them too)
var _shuttles: ShuttleSystem  # VIP arrivals dock a shuttle
var _power: StationPower
var _food: StationFood
var _fuel: StationFuel
var trader: Trader = null  # the trader aboard right now, set by Main on spawn and cleared when the visit ends (raid size counts them too); null between visits
var _timer := FIRST_EVENT_DELAY
var _start_raider_approach: Callable = Callable()  # Main's raider approach starter: start_approach(wall, entry, count); Main flies the ship in and spawns the raiders when it attaches
## Main-owned effects, handed over in setup as callables so
## this class never reaches into Main's agent lists or view:
## - "licence_owned": (tier_id: String) -> bool
## - "spawn_rats": (room: RoomMap.Room, count: int) -> int spawned
## - "applicant_arrive": () -> bool (false: no airlock cell / one already waiting)
## - "start_flare": (blue: bool) -> void (power bonus + light override, Main-timed)
## - "kill_agents_in_blast": (cells: Array) -> int killed (Main owns every agent list)
var _hooks: Dictionary = {}


func setup(station_grid: StationGrid, room_map: RoomMap, guests: Array, staff: Array, shuttles: ShuttleSystem, power: StationPower, food: StationFood, fuel: StationFuel, hooks: Dictionary) -> void:
	_grid = station_grid
	_rooms = room_map
	_guests = guests
	_staff = staff
	_shuttles = shuttles
	_power = power
	_food = food
	_fuel = fuel
	_hooks = hooks


## Main hands over its raider approach starter after setup: the
## event only picks the wall and the count, Main owns the ship's
## approach and the raiders.
func set_raider_approach_starter(starter: Callable) -> void:
	_start_raider_approach = starter


func update(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0:
		return
	if _fire_random_event():
		_timer = randf_range(MIN_INTERVAL, MAX_INTERVAL)
	else:
		_timer = RETRY_DELAY


## Pick one event by weight among those that can fire right
## now (weights renormalise over that subset) and fire it.
## A fire that still fails (state moved between gate and
## effect) drops out and the pick renormalises again.
## Returns false when nothing could fire.
func _fire_random_event() -> bool:
	var candidates: Array[String] = []
	for event_name in EVENT_WEIGHTS.keys():
		var name: String = event_name
		if _can_fire(name):
			candidates.append(name)
	while not candidates.is_empty():
		var picked := _weighted_pick(candidates)
		if _fire(picked):
			event_fired.emit(picked)
			return true
		candidates.erase(picked)
	return false


## Weighted pick from `candidates` by EVENT_WEIGHTS.
static func weighted_pick(candidates: Array, roll: float) -> String:
	var total := 0.0
	for event_name in candidates:
		total += float(EVENT_WEIGHTS[event_name])
	var target := roll * total
	for event_name in candidates:
		target -= float(EVENT_WEIGHTS[event_name])
		if target < 0.0:
			return String(event_name)
	return String(candidates[candidates.size() - 1])


func _weighted_pick(candidates: Array[String]) -> String:
	return weighted_pick(candidates, randf())


func _can_fire(event_name: String) -> bool:
	match event_name:
		"meteorite":
			return not _intact_hull_walls().is_empty()
		"vip":
			return _shuttles.free_airlock_count() > 0
		"bad_food":
			# Renowned Kitchen (Matt, 2026-12-18): meals can no
			# longer be bad — the event leaves the pool and its
			# weight renormalises over the rest.
			return not _rooms.has_renowned("Kitchen") and _dining_room_with_guests() != null
		"raiders":
			return not _hull_walls().is_empty() and _start_raider_approach.is_valid()
		"generator_explosion":
			return not _machine_anchors(StationGrid.Machine.GENERATOR).is_empty()
		"reactor_explosion":
			return not _machine_anchors(StationGrid.Machine.REACTOR).is_empty()
		"blue_flare":
			return true
		"red_flare":
			return not _power_sources().is_empty()
		"price_shock":
			return _licence_owned("fuel_1")
		"rat_infestation":
			return _food_room() != null
		"skilled_applicant":
			return _shuttles.free_airlock_count() > 0
		"self_replicating_fuel":
			return _fuel != null and not _fuel.tank_anchors().is_empty() and _fuel.stock() < _fuel.capacity()
		"self_replicating_food":
			return _food != null and _food.meals_below_cap()
	return false


func _fire(event_name: String) -> bool:
	match event_name:
		"meteorite":
			return _fire_meteorite()
		"vip":
			return _fire_vip()
		"bad_food":
			return _fire_bad_food()
		"raiders":
			return _fire_raiders()
		"generator_explosion":
			return _fire_explosion(StationGrid.Machine.GENERATOR, 1, "Generator explosion!")
		"reactor_explosion":
			return _fire_explosion(StationGrid.Machine.REACTOR, 2, "Reactor explosion!")
		"blue_flare":
			return _fire_flare(true)
		"red_flare":
			return _fire_flare(false)
		"price_shock":
			return _fire_price_shock()
		"rat_infestation":
			return _fire_rat_infestation()
		"skilled_applicant":
			return _fire_applicant()
		"self_replicating_fuel":
			return _fire_self_replicating_fuel()
		"self_replicating_food":
			return _fire_self_replicating_food()
	return false


func _licence_owned(tier_id: String) -> bool:
	var hook: Callable = _hooks.get("licence_owned", Callable())
	return hook.is_valid() and bool(hook.call(tier_id))


## Anchor cells of every built machine of one type.
func _machine_anchors(machine: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in _grid.machine_anchors():
		var cell: Vector2i = c
		if _grid.get_machine(cell) == machine:
			out.append(cell)
	return out


## Every generator and reactor anchor (red flare targets).
func _power_sources() -> Array[Vector2i]:
	var out := _machine_anchors(StationGrid.Machine.GENERATOR)
	out.append_array(_machine_anchors(StationGrid.Machine.REACTOR))
	return out


## Explosion (sheet: "Remove generator + all adjacent tiles" /
## "Remove reactor + tiles 2 away"): the machine's footprint
## expanded by `radius` tiles (Chebyshev, so diagonals count)
## is removed outright — machines in the blast go whole,
## blueprints in the blast are cancelled, and every tile in
## the blast becomes space. EXPLOSION_KILLS_AGENTS (Matt,
## 2026-12-31): any agent standing on a tile the explosion
## removes dies in the blast. Air, rooms and nav follow from
## the tile changes as usual.
func _fire_explosion(machine: int, radius: int, headline: String) -> bool:
	var anchors := _machine_anchors(machine)
	if anchors.is_empty():
		return false
	var anchor: Vector2i = anchors[randi() % anchors.size()]
	var blast: Dictionary = {}
	for cell in _grid.machine_footprint_cells(anchor):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				var c: Vector2i = cell + Vector2i(dx, dy)
				if _grid.in_bounds(c):
					blast[c] = true
	# Agents on removed tiles die first, while the tiles still
	# exist, so death handling (claims, suits, alerts) runs as
	# an indoor death, not a vacuum one. Main owns the lists.
	var killed := 0
	var kill_hook: Callable = _hooks.get("kill_agents_in_blast", Callable())
	if kill_hook.is_valid():
		killed = int(kill_hook.call(blast.keys()))
	# Machines first, whole, so a multi-tile machine clipped by
	# the blast does not leave footprint tiles behind; then
	# blueprints; then the tiles themselves to space.
	var removed_machines := 0
	for c in blast.keys():
		var cell: Vector2i = c
		if _grid.get_machine(cell) != StationGrid.Machine.NONE:
			if _grid.remove_machine(cell):
				removed_machines += 1
	for c in blast.keys():
		var cell: Vector2i = c
		if _grid.has_blueprint(cell):
			_grid.remove_blueprint(cell)
	for c in blast.keys():
		var cell: Vector2i = c
		_grid.set_tile(cell, StationGrid.Tile.SPACE)
	var message := "%s The blast removed %d machine%s and %d tiles." % [headline, removed_machines, "" if removed_machines == 1 else "s", blast.size()]
	if killed > 0:
		message += " %d agent%s died in the blast." % [killed, "" if killed == 1 else "s"]
	event_happened.emit(message)
	return true


## Solar flares (sheet): blue grants +50 power capacity for a
## minute and sets the lights blue; red breaks every
## generator and reactor (the existing worn/repair flow) and
## sets the lights orange. The light colour is Main's
## override layer — stored player colours are never written.
## Main owns the minute timer and the power bonus.
func _fire_flare(blue: bool) -> bool:
	if not blue:
		var sources := _power_sources()
		if sources.is_empty():
			return false
		for anchor in sources:
			_grid.break_machine(anchor)
	var hook: Callable = _hooks.get("start_flare", Callable())
	if hook.is_valid():
		hook.call(blue)
	if blue:
		event_happened.emit("Blue solar flare! +%d power capacity for a minute, lights blue." % BLUE_FLARE_POWER)
	else:
		event_happened.emit("Red solar flare! Every generator and reactor needs repair, lights orange.")
	return true


## Fuel price shock: raw price moves PRICE_SHOCK_AMOUNT cr,
## direction random, clamped inside the hidden band. The
## message gives direction only — the band bounds are never
## displayed (Matt, fuel build).
func _fire_price_shock() -> bool:
	if _fuel == null:
		return false
	var moved := _fuel.apply_price_shock(PRICE_SHOCK_AMOUNT)
	if moved > 0:
		event_happened.emit("Fuel price shock! The raw price jumped up.")
	elif moved < 0:
		event_happened.emit("Fuel price shock! The raw price crashed down.")
	else:
		event_happened.emit("Fuel price shock! The market shuddered, price unchanged.")
	return true


## A room with food prep/storage: vending machine, either
## kitchen, or a refrigerator (the rat stock-eating set).
func _food_room() -> RoomMap.Room:
	var rooms_seen: Dictionary = {}
	for c in _grid.machine_cells():
		var machine := _grid.get_machine(c)
		if machine != StationGrid.Machine.VENDING and machine != StationGrid.Machine.KITCHEN and machine != StationGrid.Machine.GOURMET_KITCHEN and machine != StationGrid.Machine.REFRIGERATOR:
			continue
		var room := _rooms.room_at(c)
		if room == null or rooms_seen.has(room.id):
			continue
		rooms_seen[room.id] = room
	var rooms: Array = rooms_seen.values()
	if rooms.is_empty():
		return null
	return rooms[randi() % rooms.size()]


## Rat infestation: RAT_INFESTATION_COUNT rats spawn in a
## food room (Main spawns them on free floor tiles there;
## fewer when the room has fewer free tiles). They eat meal
## stock like any rat, so this is a genuine emergency.
func _fire_rat_infestation() -> bool:
	var room := _food_room()
	if room == null:
		return false
	var hook: Callable = _hooks.get("spawn_rats", Callable())
	if not hook.is_valid():
		return false
	var spawned: int = int(hook.call(room, RAT_INFESTATION_COUNT))
	if spawned <= 0:
		return false
	event_happened.emit("Rat infestation! %d rats in %s — they will eat the meal stock!" % [spawned, room.label if not room.label.is_empty() else "a food room"])
	return true


## Skilled applicant: Main spawns the candidate in an airlock
## and runs the accept/decline prompt (Events tab); the
## candidate waits there, all skills 3+, asking
## APPLICANT_COST to join. Decline or timeout: they leave.
func _fire_applicant() -> bool:
	var hook: Callable = _hooks.get("applicant_arrive", Callable())
	if not hook.is_valid():
		return false
	return bool(hook.call())


## Self-replicating fuel: a random tank fills to its
## capacity for free — station stock rises by that tank's
## capacity, clamped to total capacity as always.
func _fire_self_replicating_fuel() -> bool:
	if _fuel == null:
		return false
	var tanks := _fuel.tank_anchors()
	if tanks.is_empty() or _fuel.stock() >= _fuel.capacity():
		return false
	var tank: Vector2i = tanks[randi() % tanks.size()]
	var added := _fuel.add_stock(_fuel.tank_capacity_at(tank))
	if added <= 0:
		return false
	event_happened.emit("Self-replicating fuel! A tank filled itself (+%d units)." % added)
	return true


## Self-replicating food: meal stocks refill to cap, free
## (StationFood owns which kinds can refill).
func _fire_self_replicating_food() -> bool:
	if _food == null:
		return false
	var added := _food.replenish_meals()
	if added <= 0:
		return false
	event_happened.emit("Self-replicating food! Meal stocks replenished (+%d meals)." % added)
	return true


## Hull walls: WALL tiles with station floor on one side and open
## space on the other. Breaching one vents the room it belongs to.
func _hull_walls() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in _grid.size.y:
		for x in _grid.size.x:
			var c := Vector2i(x, y)
			if _grid.get_tile(c) != StationGrid.Tile.WALL:
				continue
			var touches_room := false
			var touches_space := false
			for d in DIRS:
				var t := _grid.get_tile(c + d)
				if t == StationGrid.Tile.FLOOR:
					touches_room = true
				elif t == StationGrid.Tile.SPACE:
					touches_space = true
			if touches_room and touches_space:
				out.append(c)
	return out


## A micrometeorite breaks a random exterior wall. The wall stays
## a wall — it is not destroyed — but it leaks air like a breach
## until a staff member repairs it (2cr), and guests in the room
## flee the vacuum once it drops too low.
## Hull walls not already broken (the meteorite gate: a wall
## that is already broken cannot break again).
func _intact_hull_walls() -> Array[Vector2i]:
	var intact: Array[Vector2i] = []
	for w in _hull_walls():
		if not _grid.is_wall_broken(w):
			intact.append(w)
	return intact


func _fire_meteorite() -> bool:
	var intact := _intact_hull_walls()
	if intact.is_empty():
		return false
	var wall: Vector2i = intact[randi() % intact.size()]
	var room_label := "a room"
	for d in DIRS:
		var room := _rooms.room_at(wall + d)
		if room != null:
			room_label = room.label if not room.label.is_empty() else "a room"
			break
	_grid.break_wall(wall)
	event_happened.emit("Micrometeorite strike! A wall broke in %s, air is venting — send staff to repair it!" % room_label)
	return true


## A VIP arrives unannounced, outside the normal reputation mix:
## a one-guest shuttle, all VIP. They still refuse shared rooms,
## so a station with no dedicated room gets a VIP who storms out,
## same as always.
func _fire_vip() -> bool:
	if not _shuttles.dock_shuttle(1, Guest.Archetype.VIP):
		return false
	event_happened.emit("A VIP just arrived unannounced, and they expect the best!")
	return true


## A dining room with at least one guest currently in it.
func _dining_room_with_guests() -> RoomMap.Room:
	for c in _grid.machine_cells():
		# Stand rule: a table under an overlay is not a dining table.
		if _grid.counted_machine_at(c) != StationGrid.Machine.BASIC_TABLE:
			continue
		var room := _rooms.room_at(c)
		if room == null:
			continue
		for guest in _guests:
			if guest.is_alive() and _rooms.room_at(guest._current_cell) == room:
				return room
	return null


## Raiders: a raider ship attaches to a random exterior wall, and
## 1-8 raiders come aboard through it. The count scales with the
## station's population (1 + floor(population / 3), capped at 8),
## so a busy station draws a bigger raid. Half carry laser pistols,
## half laser swords (alternating, so a 1-raider raid is a pistol
## and a 2-raider raid is one of each). Raiders spawn on free
## breathable floor cells in the room the wall belongs to; if the
## room is too small for the whole party, only as many as fit come
## aboard. Needs a hull wall and a raider spawner (Main).
func _fire_raiders() -> bool:
	var walls := _hull_walls()
	if walls.is_empty() or not _start_raider_approach.is_valid():
		return false
	var wall: Vector2i = walls[randi() % walls.size()]
	# The interior floor cell the wall belongs to: the room the
	# raiders enter. A hull wall always has floor on one side.
	var entry := NONE_CELL
	for d in DIRS:
		var n := wall + d
		if _grid.get_tile(n) == StationGrid.Tile.FLOOR:
			entry = n
			break
	if entry == NONE_CELL:
		return false
	var room := _rooms.room_at(entry)
	if room == null:
		return false
	# Population is living guests plus staff on board, plus the
	# trader when one is aboard: a trader is a person raiders
	# target, so they count toward the raid size like anyone else.
	var population := 0
	for g in _guests:
		if g.is_alive():
			population += 1
	for s in _staff:
		if s.is_alive():
			population += 1
	if trader != null and is_instance_valid(trader) and trader.is_alive():
		population += 1
	var count: int = mini(RAIDER_MAX, RAIDER_MIN + population / 3)
	# The ship flies in first and the raiders board when it
	# attaches: Main owns the approach and spawns the raiders on
	# arrival, so they are not in the room before the ship is.
	_start_raider_approach.call(wall, entry, count)
	event_happened.emit("Raider ship approaching the hull!")
	return true


func _fire_bad_food() -> bool:
	var room := _dining_room_with_guests()
	if room == null:
		return false
	var count := 0
	for guest in _guests:
		if not guest.is_alive():
			continue
		if _rooms.room_at(guest._current_cell) != room:
			continue
		guest._add_satisfaction(-BAD_FOOD_PENALTY, Guest.SAT_REASON_BAD_FOOD, "Food poisoning")
		guest.thought = "The food was off!"
		count += 1
	if count == 0:
		return false
	var room_label := room.label if not room.label.is_empty() else "the mess hall"
	event_happened.emit("Food poisoning in %s! %d guest%s feel ill." % [room_label, count, "" if count == 1 else "s"])
	return true
