## A trader: a visiting merchant who docks at a cargo dock and sells
## blueprints, weapon upgrades, staffbots and cats from their shop
## (see Main._roll_trader_stock). The trader stands in the cargo
## dock while docked, and walks back to its primary outer door
## when the visit ends (dismissed by the player, or the stay timer
## ran out). Clicking them opens their shop: a unique inspector
## (see inspector_ui.gd).
##
## Traders are people, not crew: they have the same three needs as
## a guest (rest, hunger, recreation, same decay, comfort 50),
## start with them full, and wander the station using and paying
## for facilities at guest prices out of their own wallet (60-150cr,
## the Trader-archetype range) whenever a need drops below comfort.
## They have no satisfaction score — nothing they do moves one, and
## nothing about them is scored — so a trader never storms out and
## never leaves angry. A trader whose needs are unmet does not
## leave on the stay timer (see Main._update_trader), but a player
## dismissal still sends them out at once.
##
## Traders are armed: a raider in the trader's room is fought, not
## fled. The trader shoots with the station's current weapon tier
## at a flat 50% hit chance (no Combat skill), from anywhere in
## the room, exactly like staff fighting. Raiders target traders
## too, so a trader can be killed (0 HP is dead, like everyone
## else); a dead trader ends the visit at once. Traders flee
## vacuum like guests (8 HP/s) and seek a medical bed below 90 HP.
class_name Trader
extends Agent

signal boarded(trader: Trader)
signal died(trader: Trader)  # a raider killed this trader (0 HP is dead, like everyone else)
signal paid(amount: int, trader: Trader, category: String)  # a facility payment (beds at check-in, everything else on completion): Main banks it
signal shot_fired(from_pos: Vector2, to_pos: Vector2)  # a laser bolt, drawn by Main like any other shot

const TRADER_ID := 2000  # the id this trader claims tiles and facilities under; fixed across visits (recurring character), and Main's shared agent-id counter skips it, so it never collides
const MAX_HEALTH := 100.0
const WALLET_MIN := 60  # Trader-archetype wallet range, like a guest of that archetype
const WALLET_MAX := 150
const COMFORT := 50.0  # Trader-archetype comfort threshold
const VACUUM_DAMAGE := 8.0  # HP per second in vacuum, like a guest
const HIT_CHANCE := 0.5  # flat hit chance: traders have no Combat skill to scale it
const PRICE_BED := 60  # must match guest.gd: a full night's sleep
const PRICE_DOUBLE_BED := 80  # a double bed sleeps two, so it costs more than a single bed (60)
const PRICE_DINING := 15  # the table itself is free; the meal is what costs (see _price_for_cell)
const PRICE_HOLOVISION := 30
const PRICE_SABACC := 20
const PRICE_HOLO_CHESS := 0  # free: a chess set costs nothing to play
const PRICE_TELESCOPE := 5
const PRICE_JUKEBOX := 10  # a jukebox use: one song, one room of music (Skipper's pick — no price was set in the sheet)
## Drink prices are flat, not tier-scaled: a beer costs 10cr in a
## Basic bar and 10cr in a Luxury one. The bar itself is free to
## sit at; the drink is what costs.
const PRICE_BEER := 10
const PRICE_WINE := 20
const PRICE_LIQUOR := 30
const PRICE_MEDICAL_BED := 25  # base price of a medical bed use, before the room-quality tier
const PRICE_KITCHEN_MEAL := 25
const PRICE_VENDING_MEAL := 10
const PRICE_GOURMET_MEAL := 40  # a gourmet meal costs more and satisfies most, and can only be eaten at an elegant table
const QUALITY_SCORE_BONUS := 8.0  # facility score per quality tier above Basic: traders prefer the best quality, like a guest of their archetype

enum State { IDLE, WANDER, TO_FACILITY, USING, FLEEING, FIGHTING, DEAD, DEPARTING, BOARDED }

var credits := 100  # the trader's own wallet: facility uses are paid out of it at guest prices
var spent := 0  # credits spent on facilities this visit (shown in the inspector)
var weapon_tier := 0  # the station's weapon tier at spawn (Main sets it); the trader shoots with it
var state: int = State.IDLE
var _comfort := COMFORT
var _door_cell := NONE_CELL  # the cargo dock's primary outer door, to walk to when leaving
var _idle_timer := 1.0
var _recheck_timer := 0.0
var _breath_timer := 0.0
var _breath_sig := ""
var _raider_timer := 0.0  # seconds until the next check for a raider in this trader's room
var _shoot_timer := 0.0  # seconds until the next shot while fighting
var _repath_timer := 0.0  # seconds until the next re-path while fighting
var _fight_raider: Raider = null  # the raider being fought, if any
var _decide_on_arrival := false  # set by _step_off_poi(): decide as soon as the step-off walk finishes, instead of pausing like a normal wander
var _shuttles = null  # ShuttleSystem, passed in setup(): where ships are docked (kept for parity with Guest; departures go through Main's start_leaving)
var death_reason := ""  # how this trader died ("Killed by a raider" / "Died in vacuum"), so Main can log it true; "" while alive


# --- Agent overrides -------------------------------------------------------
# Agent (agent.gd) owns the shared machinery; these are the points
# where a trader differs from the base: its id, its air-aware
# walkability, its breathability signature, its air-checked seats,
# and its teal path colour.

## The id this trader claims tiles and facilities under.
func agent_id() -> int:
	return TRADER_ID


## Traders path only through air: no staff doors, no vacuum.
func _nav_key() -> String:
	return "guest"  # trader walkability is identical to guest


func _is_nav_walkable(c: Vector2i) -> bool:
	return _is_trader_walkable(c)


## Refresh the breathability signature after a nav rebuild, so the
## trader re-paths when a room it could enter loses air.
func _after_nav_rebuild() -> void:
	_breath_sig = _breathable_signature()


## A seat is usable only when its room has air to breathe.
func _seat_is_breathable(seat: Vector2i) -> bool:
	return _rooms.is_breathable(seat)


## Traders draw their path in teal; guests draw theirs in blue.
func _path_color() -> Color:
	return Color(0.37, 0.66, 0.56, 0.5)


func setup(station_grid: StationGrid, room_map: RoomMap, reservations: PoiReservations, shuttle_system = null, power_system = null, food_system = null, medical_system = null, tier: int = 0) -> void:
	_grid = station_grid
	_rooms = room_map
	_reservations = reservations
	_shuttles = shuttle_system
	_power = power_system
	_food = food_system
	_medical = medical_system
	weapon_tier = tier
	_grid.tiles_changed.connect(_on_tiles_changed)
	_grid.door_state_changed.connect(_on_tiles_changed)
	_grid.machines_changed.connect(_on_machines_changed)
	_grid.blueprints_changed.connect(_on_blueprints_changed)
	_rooms.rooms_changed.connect(_on_rooms_changed)
	add_to_group("traders")  # raiders check this group for targets; Main finds the trader here too
	_rebuild_nav()


## Place the trader on a cell (world position = tile centre).
## Needs start full, so a trader sells in the cargo dock first
## and only wanders off for a facility once a need has decayed
## below comfort (hunger first, after about 39s).
func spawn_at(cell: Vector2i) -> void:
	_current_cell = cell
	position = _cell_centre(cell)
	reset_physics_interpolation()  # spawn placement: no glide from origin
	_rebuild_nav()  # force this tile traversable, even if it is vacuum
	# The trader stands in the cargo dock selling, so they claim
	# the floor tile they are standing on.
	_claim_tile_only(cell)
	rest = 100.0
	hunger = 100.0
	recreation = 100.0
	health = 100.0
	credits = randi_range(WALLET_MIN, WALLET_MAX)
	spent = 0
	_idle_timer = 1.0
	state = State.IDLE
	thought = "Open for business"
	queue_redraw()
	status_changed.emit()


func is_alive() -> bool:
	return state != State.DEAD and state != State.BOARDED


## What the trader is doing, for the People tab and the inspector.
func activity_text() -> String:
	# THOUGHT_ACTION_MERGED: alert/facility thought wins, else activity.
	match state:
		State.DEPARTING:
			return "Leaving"
		State.BOARDED:
			return "Gone"
		State.DEAD:
			return "Dead"
		State.FIGHTING:
			return thought if not thought.is_empty() else "Fighting a raider"
		State.FLEEING:
			return thought if not thought.is_empty() else "Fleeing"
		State.USING, State.TO_FACILITY:
			return thought if not thought.is_empty() else "Using a facility"
		State.WANDER:
			return thought if not thought.is_empty() else "Wandering"
	return "Selling"

## One-line HUD status: "Mara Voss · Trader: Rest 100 Hunger 100
## Fun 100 | HP 100 Cr 87 | Open for business". No satisfaction:
## traders do not have one.
func status_line() -> String:
	var label := "Trader"
	if not agent_name.is_empty():
		label = agent_name + " · " + label
	return "%s: Rest %d  Hunger %d  Fun %d  |  HP %d  Cr %d  |  %s" % [
		label, int(rest), int(hunger), int(recreation), int(health),
		credits, thought,
	]


# --- Per-frame ---------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_tick_shout(delta)
	_tick_chat(delta)
	_tick_pops(delta)
	if _grid == null or _rooms == null:
		return
	if state == State.DEAD or state == State.BOARDED:
		queue_redraw()
		return
	_current_cell = Vector2i((position / TILE_SIZE).floor())
	_update_doors_for_cell(_current_cell)
	_tick_air_and_health(delta)
	if state == State.DEAD:
		queue_redraw()
		return
	_tick_needs(delta)
	_tick_breath_check(delta)
	_tick_raiders(delta)
	# Standing-tile invariant (see Agent._ensure_standing_claim):
	# idle steps aside into WANDER; fighting keeps its state and
	# _tick_fighting walks the step-aside path.
	if state == State.IDLE:
		if _ensure_standing_claim(delta):
			state = State.WANDER
			thought = "Moving aside..."
			status_changed.emit()
	elif state == State.FIGHTING:
		_ensure_standing_claim(delta)
	match state:
		State.IDLE:
			_idle_timer -= delta
			_recheck_timer -= delta
			if _recheck_timer <= 0.0:
				_recheck_timer = 2.0
				# Health is not one of the three needs, so it is
				# checked here too: a hurt trader with comfortable
				# needs still re-decides every 2s, so a failed
				# first attempt at a medical bed is retried once
				# it frees up.
				if _most_urgent_need()[1] >= 100.0 - _comfort or health < HEALTH_SEEK_THRESHOLD:
					_decide()
			if _idle_timer <= 0.0 and state == State.IDLE:
				_start_wander()
		State.WANDER, State.TO_FACILITY, State.FLEEING, State.DEPARTING:
			_move_along_path(delta)
		State.USING:
			_tick_using(delta)
		State.FIGHTING:
			_tick_fighting(delta)
	queue_redraw()


# --- Needs -------------------------------------------------------------------

## Needs decay like a guest's (same rates, same comfort), and a
## room with a view entertains a little, like it does for guests.
## There is no satisfaction here: a low need never drains one, so
## a trader with nowhere to eat just wanders until their needs
## are met or the visit ends.
func _tick_needs(delta: float) -> void:
	if state != State.USING:
		decay_rest(delta)
		hunger = maxf(0.0, hunger - Agent.hunger_decay_rate(hunger) * delta)
		recreation = maxf(0.0, recreation - Agent.fun_decay_rate(recreation) * delta)
	else:
		if _use_need != "rest":
			decay_rest(delta)
		if _use_need != "hunger":
			hunger = maxf(0.0, hunger - Agent.hunger_decay_rate(hunger) * delta)
		if _use_need != "recreation":
			recreation = maxf(0.0, recreation - Agent.fun_decay_rate(recreation) * delta)
	var room := _rooms.room_at(_current_cell)
	if room != null and room.window_count > 0:
		var boost := minf(float(room.window_count) * WINDOW_FUN_PER_WINDOW, WINDOW_FUN_MAX)
		recreation = minf(100.0, recreation + boost * delta)


## Returns [need_name, urgency] for the most urgent need.
func _most_urgent_need() -> Array:
	var worst := "rest"
	var worst_urgency := 100.0 - rest
	for need_name in ["hunger", "recreation"]:
		var urgency := 100.0 - _need_value(need_name)
		if urgency > worst_urgency:
			worst_urgency = urgency
			worst = need_name
	return [worst, worst_urgency]


# --- Decisions ---------------------------------------------------------------

func _decide() -> void:
	if state == State.DEAD or state == State.BOARDED:
		return
	_decide_on_arrival = false  # the step-off decision is being made now, so the flag is consumed
	if not _cell_is_breathable(_current_cell):
		_start_fleeing()
		return
	# Health outranks every need: a hurt trader seeks a medical
	# bed first, and only falls through to needs when no bed is
	# free, affordable, or stocked.
	if health < HEALTH_SEEK_THRESHOLD:
		if _try_medical_bed():
			status_changed.emit()
			return
	# Work down the needs, most urgent first. A need only counts if
	# it is below the comfort threshold, and the list is sorted, so
	# once one need is comfortable the rest are too. If the top need
	# has no free / affordable / reachable facility, try the next
	# need that needs filling instead of idling on the blocked one.
	var needs := _needs_by_urgency()
	var first_need: String = needs[0][0]
	if needs[0][1] < 100.0 - _comfort:
		# Content, nothing urgent: wander the station instead of
		# standing in the cargo dock. The shop still works while
		# the trader is out — the inspector is what sells, not
		# the trader's tile.
		thought = "Browsing the station"
		_start_wander()
		return
	for need_entry in needs:
		var need_name: String = need_entry[0]
		var urgency: float = need_entry[1]
		if urgency < 100.0 - _comfort:
			break
		# Try the best facility, then the next best, and so on. A claim
		# can fail if another agent took it after scoring, so retry with
		# that cell excluded instead of giving up on the need.
		var excluded: Array[Vector2i] = []
		for attempt in 3:
			var best := _find_best_facility(need_name, urgency, excluded)
			if best.is_empty():
				break
			var cell: Vector2i = best["cell"]
			var machine: int = best["machine"]
			var seat: Vector2i = best.get("seat", cell)
			var claimed := false
			if StationGrid.uses_footprint_tile(machine):
				# A double bed is used on-tile, but on one half:
				# claim the POI slot (capacity 2) plus the bed tile
				# from _best_bed_tile, not the anchor.
				claimed = _claim_facility_and_seat(cell, seat, machine)
			elif StationGrid.uses_adjacent_seat(machine):
				claimed = _claim_facility_and_seat(cell, seat, machine)
			else:
				claimed = _claim_facility(cell)
			if claimed:
				_target_cell = cell
				_seat_cell = seat if (StationGrid.uses_adjacent_seat(machine) or StationGrid.uses_footprint_tile(machine)) else NONE_CELL
				_use_need = need_name
				_use_machine = machine
				_meal_kind = String(best.get("meal", ""))
				_drink_kind = String(best.get("drink", ""))
				thought = "Going for %s (%s %d)" % [
					_need_label(need_name), need_name, int(_need_value(need_name)),
				]
				if _is_dedicated_and_clean(cell, machine):
					thought += " (private room)"
				var room := _rooms.room_at(cell)
				if room != null and room.quality_tier >= 0:
					var display_price := _price_for_cell(cell, need_name)
					if need_name == "hunger" and not _meal_kind.is_empty():
						display_price = _meal_price(cell, _meal_kind)
					if need_name == "recreation" and not _drink_kind.is_empty():
						display_price = _drink_price(_drink_kind)
					thought += " (%s, %dcr)" % [RoomMap.QUALITY_TIER_NAMES[room.quality_tier], display_price]
				if _current_cell == seat:
					_start_using()
				else:
					_path = best["path"]
					_path_index = 0
					state = State.TO_FACILITY
					status_changed.emit()
				return
			excluded.append(cell)
	thought = "No %s free" % _need_label(first_need)
	# Broke: if the trader cannot afford any facility that fills a
	# need that needs filling, they wander around instead of
	# standing in one spot retrying the same decision. A trader
	# with no money left just looks around until the visit ends.
	if not _can_afford_any_needed_facility():
		_release_all_claims()
		_start_wander()
		# WANDER_DIVERSION_NOT_BLOCKED: coffee/hygiene diversion
		# (TO_FACILITY/USING) is success, not a fallthrough into
		# _release_all_claims dropping the claim just taken.
		if state == State.WANDER or state == State.TO_FACILITY or state == State.USING:
			if state == State.WANDER and not thought.begins_with("Can't afford"):
				thought = "Can't afford anything else"
			status_changed.emit()
			return
	# Nothing to do for this need: step off any POI first, so the
	# trader does not sit on a bed they just used, blocking it.
	# _step_off_poi decides for itself whether this tile is a POI
	# or a seat for one, so a trader left standing on a
	# dining-table seat steps off it instead of idling there.
	_release_all_claims()
	if _step_off_poi():
		status_changed.emit()
		return
	if _claim_current_tile():
		state = State.IDLE
		_idle_timer = 1.5
		status_changed.emit()


## True if the trader can afford at least one facility that fills a
## need that currently needs filling. Used in _decide(): a trader
## who cannot afford anything wanders instead of standing around.
func _can_afford_any_needed_facility() -> bool:
	for need_entry in _needs_by_urgency():
		var need_name: String = need_entry[0]
		var urgency: float = need_entry[1]
		if urgency < 100.0 - _comfort:
			break
		if credits >= _cheapest_price_for_need(need_name):
			return true
	return false


## Go to a medical bed when hurt. Mirrors the guest version: up to
## three attempts, each excluding the last cell that failed to claim.
func _try_medical_bed() -> bool:
	var excluded: Array[Vector2i] = []
	for attempt in 3:
		var best := _find_best_facility("health", 100.0 - health, excluded)
		if best.is_empty():
			return false
		var cell: Vector2i = best["cell"]
		var seat: Vector2i = best.get("seat", cell)
		if _claim_facility_and_seat(cell, seat, int(best["machine"])):
			_seat_cell = seat
			_target_cell = cell
			_use_need = "health"
			_use_machine = best["machine"]
			_meal_kind = ""
			_drink_kind = ""
			thought = "Going for treatment (health %d)" % int(health)
			if _is_dedicated_and_clean(cell, best["machine"]):
				thought += " (private room)"
			var room := _rooms.room_at(cell)
			if room != null and room.quality_tier >= 0:
				thought += " (%s, %dcr)" % [RoomMap.QUALITY_TIER_NAMES[room.quality_tier], _price_for_cell(cell, "health")]
			if _current_cell == seat:
				_start_using()
			else:
				_path = best["path"]
				_path_index = 0
				state = State.TO_FACILITY
				status_changed.emit()
			return true
		excluded.append(cell)
	return false


# --- Facility search ---------------------------------------------------------

## The best facility for `need_name`, like the guest version but
## simpler: no archetype taste beyond the trader's own (best
## quality, +8 per tier above Basic), no traits, no travelling
## pair, no group bonus. The budget is the wallet minus a reserve
## for the trader's other unmet needs — health never reserves, so
## treatment always spends the full wallet — and when the budgeted
## search finds nothing, the full wallet is tried, so a trader
## spends on the most urgent need rather than nothing.
func _find_best_facility(need_name: String, urgency: float, excluded: Array[Vector2i] = []) -> Dictionary:
	var budget := credits
	if need_name != "health":
		budget = credits - _reserve_for_other_needs(need_name)
	var best := _find_best_facility_with_budget(need_name, urgency, excluded, budget)
	if best.is_empty() and budget != credits:
		best = _find_best_facility_with_budget(need_name, urgency, excluded, credits)
	return best


func _find_best_facility_with_budget(need_name: String, urgency: float, excluded: Array[Vector2i], budget: int) -> Dictionary:
	var wants := _machines_for_need(need_name)
	var best_score := -10000.0
	var best := {}
	for c in _grid.machine_anchors():
		var machine := _grid.get_machine(c)
		if not wants.has(machine):
			continue
		# Staff-only machines (crew bunk, rec console) are never
		# offered to a trader: they live in staff rooms, and a
		# trader cannot use them. Staff find them through their
		# own facility search.
		if StationGrid.is_staff_only(machine):
			continue
		if excluded.has(c):
			continue
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		# A worn-out facility is unusable until staff repair it.
		if _grid.is_worn(c):
			continue
		# A medical bed with no supplies in stock is not a
		# treatment: the bed needs a supply to use, the same way a
		# dining table needs a meal. When no medical system is
		# attached (tests) the bed counts as usable.
		if need_name == "health" and _medical != null and _medical.supplies() <= 0:
			continue
		# Affordability is a hard filter, per facility now that
		# prices are tiered by room quality, and against the
		# budget, not the full wallet: a trader never walks to a
		# facility they cannot pay for out of what is left after
		# reserving for their other needs. For hunger, the price
		# is the meal, not the table: the best meal at this table
		# (kitchen preferred, vending as fallback) that is in
		# stock and affordable. No meal in stock, or none
		# affordable, and this table is not a meal at all.
		var price := 0
		var meal_kind := ""
		var drink_kind := ""
		if need_name == "hunger":
			var meal := _best_meal_for_cell(c, budget)
			if meal.is_empty():
				continue
			price = int(meal["price"])
			meal_kind = String(meal["kind"])
		elif need_name == "recreation" and machine == StationGrid.Machine.BAR:
			# The bar's price is the drink: the best drink in
			# stock the trader can afford (liquor, then wine, then
			# beer). No drink in stock, or none affordable, and
			# this bar is not recreation at all.
			var drink := _best_drink_for_cell(c, budget)
			if drink.is_empty():
				continue
			price = int(drink["price"])
			drink_kind = String(drink["kind"])
		else:
			price = _price_for_cell(c, need_name)
			if price > budget:
				continue
		# Adjacent-seat machines (sabacc, holo-chess, holovision,
		# dining, telescope, kitchen) are used from a seat tile, not on the POI: the agent
		# paths to the nearest free seat, and the POI claim is a
		# shared slot (up to the machine's capacity), not a
		# single claim. No free seat, no use of this POI. A double
		# bed is used on-tile, but on one half, not the anchor:
		# the nearest free footprint tile is the destination.
		var seat: Vector2i = c
		var path: Array[Vector2i] = []
		if StationGrid.uses_footprint_tile(machine):
			var bed_info := _best_bed_tile(c, machine)
			if bed_info.is_empty():
				continue
			seat = bed_info["tile"]
			path = bed_info["path"]
		elif StationGrid.uses_adjacent_seat(machine):
			var seat_info := _best_seat(c, machine)
			if seat_info.is_empty():
				continue
			seat = seat_info["seat"]
			path = seat_info["path"]
		else:
			if _reservations != null and not _reservations.is_tile_free(c, TRADER_ID):
				continue
			path = _path_to(c)
			# Already standing on it counts as a zero-length path.
			if path.is_empty() and c != _current_cell:
				continue
		if _reservations != null and not _reservations.is_facility_free(c, TRADER_ID, StationGrid.facility_capacity(machine)):
			continue
		var score := urgency - float(path.size()) * DISTANCE_COST
		# A dedicated, clean room is worth walking further for: a
		# private bedroom beats a bed in the mess hall, even if it is
		# a few tiles further away. 10 points is about 6 tiles of
		# distance. A messy dedicated room earns no bonus here.
		if _is_dedicated_and_clean(c, machine):
			score += DEDICATED_SCORE_BONUS
		# Traders prefer the best quality, like a guest of their
		# archetype: +8 per tier above Basic.
		var room := _rooms.room_at(c)
		if room != null and room.quality_tier > 0:
			score += QUALITY_SCORE_BONUS * float(room.quality_tier)
		if score > best_score:
			best_score = score
			best = {"cell": c, "machine": machine, "path": path, "meal": meal_kind, "drink": drink_kind, "seat": seat}
	return best


# --- Prices ------------------------------------------------------------------

## Base price of a facility kind, before the room-quality tier.
## Recreation has no single price: this returns the cheapest paid
## recreation base price, the sabacc table's, which is what the
## "Can't afford fun" thought would show. (Holo-chess is free, but
## a room with only a holo-chess set is usable and affordable, so
## the fallback never fires for it.)
func _base_price_for_need(need_name: String) -> int:
	match need_name:
		"rest":
			return PRICE_BED
		"hunger":
			return PRICE_DINING
		"recreation":
			return PRICE_SABACC
		"health":
			return PRICE_MEDICAL_BED
	return 0


## Base price of one machine kind, before the room-quality tier.
func _base_price_for_machine(machine: int) -> int:
	match machine:
		StationGrid.Machine.BED:
			return PRICE_BED
		StationGrid.Machine.DOUBLE_BED:
			return PRICE_DOUBLE_BED
		StationGrid.Machine.BASIC_TABLE:
			return PRICE_DINING
		StationGrid.Machine.ELEGANT_TABLE:
			return PRICE_DINING  # the table itself is free; the meal is what costs, like a plain table
		StationGrid.Machine.LARGE_TABLE:
			return PRICE_DINING  # the table itself is free; the meal is what costs, like a plain table
		StationGrid.Machine.HOLOVISION:
			return PRICE_HOLOVISION
		StationGrid.Machine.SABACC:
			return PRICE_SABACC
		StationGrid.Machine.HOLO_CHESS:
			return PRICE_HOLO_CHESS
		StationGrid.Machine.TELESCOPE:
			return PRICE_TELESCOPE
		StationGrid.Machine.BAR:
			return PRICE_BEER  # the cheapest drink: the bar is usable from 10cr
		StationGrid.Machine.JUKEBOX:
			return PRICE_JUKEBOX
		StationGrid.Machine.MEDICAL_BED:
			return PRICE_MEDICAL_BED
	return 0


## Price of using the facility at `cell`: the base price times the
## quality-tier multiplier of the room it is in. A facility in a
## room with no tier costs the base price. For hunger, the price is
## the cheapest meal currently in stock at that table (a vending
## meal when one is in stock, otherwise a kitchen meal): the dining
## table itself is free, the meal is what costs. When no food
## system is attached (tests) it falls back to the old dining price.
func _price_for_cell(cell: Vector2i, need_name: String) -> int:
	var room := _rooms.room_at(cell)
	var mult := 1.0
	if room != null and room.quality_tier >= 0:
		mult = RoomMap.QUALITY_TIER_MULTIPLIERS[room.quality_tier]
	if need_name == "hunger" and _food != null:
		if _food.vending_stock() > 0:
			return roundi(float(PRICE_VENDING_MEAL) * mult)
		if _food.kitchen_stock() > 0:
			return roundi(float(PRICE_KITCHEN_MEAL) * mult)
		# A gourmet meal only counts at an elegant table: it can
		# never be eaten at a plain table, so it is not the
		# cheapest meal there.
		if _grid.get_machine(cell) == StationGrid.Machine.ELEGANT_TABLE and _food.gourmet_stock() > 0:
			return roundi(float(PRICE_GOURMET_MEAL) * mult)
	# Drinks are flat, not tier-scaled: the bar costs the cheapest
	# drink whatever the room tier.
	if _grid.get_machine(cell) == StationGrid.Machine.BAR:
		return PRICE_BEER
	return roundi(float(_base_price_for_machine(_grid.get_machine(cell))) * mult)


## Base price of a meal kind, before the dining room tier.
func _meal_base_price(meal_kind: String) -> int:
	if meal_kind == "kitchen":
		return PRICE_KITCHEN_MEAL
	if meal_kind == "gourmet":
		return PRICE_GOURMET_MEAL
	return PRICE_VENDING_MEAL


## Price of a meal of `meal_kind` at the dining table `cell`: the
## meal base price times the quality-tier multiplier of the room.
func _meal_price(cell: Vector2i, meal_kind: String) -> int:
	var room := _rooms.room_at(cell)
	var mult := 1.0
	if room != null and room.quality_tier >= 0:
		mult = RoomMap.QUALITY_TIER_MULTIPLIERS[room.quality_tier]
	return roundi(float(_meal_base_price(meal_kind)) * mult)


## The best meal this trader can have at the dining table `cell`,
## given `budget` and the meal stock. At an elegant table, a
## gourmet meal is preferred, but only when one is in stock and the
## trader can afford it out of their budget; otherwise a kitchen
## meal, then a vending meal. At a plain dining table, kitchen then
## vending only: a gourmet meal can never be eaten at a plain table.
## Returns {} when no meal at this table is available and affordable.
## {"kind": "gourmet" | "kitchen" | "vending", "price": int}.
func _best_meal_for_cell(cell: Vector2i, budget: int) -> Dictionary:
	if _food == null:
		return {"kind": "vending", "price": _meal_price(cell, "vending")}
	if _grid.get_machine(cell) == StationGrid.Machine.ELEGANT_TABLE and _food.gourmet_stock() > 0:
		var gourmet_price := _meal_price(cell, "gourmet")
		if gourmet_price <= budget:
			return {"kind": "gourmet", "price": gourmet_price}
	if _food.kitchen_stock() > 0:
		var kitchen_price := _meal_price(cell, "kitchen")
		if kitchen_price <= budget:
			return {"kind": "kitchen", "price": kitchen_price}
	if _food.vending_stock() > 0:
		var vending_price := _meal_price(cell, "vending")
		if vending_price <= budget:
			return {"kind": "vending", "price": vending_price}
	return {}


## Flat price of a drink of `drink_kind`: beer 10, wine 20,
## liquor 30. Drinks are not tier-scaled, so this ignores the room.
func _drink_price(drink_kind: String) -> int:
	match drink_kind:
		"liquor":
			return PRICE_LIQUOR
		"wine":
			return PRICE_WINE
	return PRICE_BEER


## The best drink this trader can have at the bar `cell`, given
## `budget` and the drink stock. Liquor is preferred, then wine,
## then beer — but only when one is in stock and the trader can
## afford it out of their budget. Returns {} when no drink at this
## bar is available and affordable, so the bar is skipped entirely.
## {"kind": "liquor" | "wine" | "beer", "price": int}.
func _best_drink_for_cell(cell: Vector2i, budget: int) -> Dictionary:
	if _food == null:
		return {"kind": "beer", "price": _drink_price("beer")}
	if _food.liquor_stock() > 0 and PRICE_LIQUOR <= budget:
		return {"kind": "liquor", "price": PRICE_LIQUOR}
	if _food.wine_stock() > 0 and PRICE_WINE <= budget:
		return {"kind": "wine", "price": PRICE_WINE}
	if _food.beer_stock() > 0 and PRICE_BEER <= budget:
		return {"kind": "beer", "price": PRICE_BEER}
	return {}


## Cheapest price of a usable facility of this kind (on,
## breathable, not worn), or -1 when no usable facility of this
## kind exists at all. For hunger, a usable facility needs a meal
## in stock: a dining table with no food is not a meal, so when
## both stocks are empty there is nothing to reserve money for.
func _cheapest_usable_price(need_name: String) -> int:
	if need_name == "hunger" and _food != null:
		if _food.kitchen_stock() <= 0 and _food.vending_stock() <= 0 and _food.gourmet_stock() <= 0:
			return -1
	if need_name == "health" and _medical != null:
		if _medical.supplies() <= 0:
			return -1
	var wants := _machines_for_need(need_name)
	var cheapest := -1
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue  # a multi-tile machine is one POI, priced once
		if not wants.has(_grid.get_machine(c)):
			continue
		if StationGrid.is_staff_only(_grid.get_machine(c)):
			continue  # a crew bunk prices at 0cr; the trader cannot use it
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		if _grid.is_worn(c):
			continue
		# A bar with no drink in stock is not recreation: the
		# cheapest drink is what the bar costs, and with no drink
		# there is nothing to buy. Other recreation machines are
		# unaffected — only the bar needs stock.
		if _grid.get_machine(c) == StationGrid.Machine.BAR and _food != null:
			if _food.beer_stock() <= 0 and _food.wine_stock() <= 0 and _food.liquor_stock() <= 0:
				continue
		var price := _price_for_cell(c, need_name)
		if cheapest < 0 or price < cheapest:
			cheapest = price
	return cheapest


## Cheapest price of any usable facility of this kind. Falls back
## to the base price when no usable facility of this kind exists
## at all.
func _cheapest_price_for_need(need_name: String) -> int:
	var cheapest := _cheapest_usable_price(need_name)
	return cheapest if cheapest >= 0 else _base_price_for_need(need_name)


## Credits to keep aside for the trader's other needs: the cheapest
## usable facility for each other need that currently needs
## filling. Needs with no usable facility at all cost nothing to
## reserve for. This is the budgeting rule: a trader with 65cr who
## needs sleep and food keeps 15cr aside for the cheapest meal,
## so they can spend at most 50cr on the bed and still eat afterwards.
func _reserve_for_other_needs(need_name: String) -> int:
	var reserve := 0
	for need_entry in _needs_by_urgency():
		var other: String = need_entry[0]
		var other_urgency: float = need_entry[1]
		if other == need_name:
			continue
		if other_urgency < 100.0 - _comfort:
			continue
		var cheapest := _cheapest_usable_price(other)
		if cheapest >= 0:
			reserve += cheapest
	return reserve


func _is_dedicated_and_clean(cell: Vector2i, machine: int) -> bool:
	return _is_dedicated_room(cell, machine) and not _room_has_mess(cell)


func _room_has_mess(cell: Vector2i) -> bool:
	var room := _rooms.room_at(cell)
	if room == null:
		return false
	for c in room.cells:
		if _grid.has_mess(c):
			return true
	return false


# --- Using a facility ------------------------------------------------------

func _start_using() -> void:
	# Never start using a facility this trader no longer holds. The
	# claim is normally held from _decide() until here, but if it
	# was released in between (departure, abort, rebuild), re-decide
	# instead of stopping on another agent's POI.
	if _target_cell == NONE_CELL or _claimed_facility != _target_cell:
		_decide()
		return
	_use_paid = false
	# Hygiene: a toilet or shower use. No need refills, no price;
	# the timer runs the use (see _tick_using). The thought names
	# the fixture, since _need_label("") is empty.
	if _use_need.is_empty():
		if _use_machine == StationGrid.Machine.COFFEE:
			if not _grid.consume_coffee(_target_cell):
				_release_all_claims()
				_use_machine = StationGrid.Machine.NONE
				state = State.IDLE
				status_changed.emit()
				return
			_hygiene_timer = COFFEE_USE_TIME
			_use_price = 0
			thought = "Drinking coffee..."
			_show_coffee_cup()
			state = State.USING
			_path.clear()
			status_changed.emit()
			return
		_hygiene_timer = SHOWER_USE_TIME if _use_machine == StationGrid.Machine.SHOWER else TOILET_USE_TIME
		_use_price = 0
		thought = "Taking a shower..." if _use_machine == StationGrid.Machine.SHOWER else "Using the toilet..."
		state = State.USING
		_path.clear()
		status_changed.emit()
		return
	state = State.USING
	_path.clear()
	thought = "Using %s..." % _need_label(_use_need)
	# A multi-agent game: the agent is seated at this POI's anchor
	# and waits for Main to seat enough players to start the game
	# (see Main._update_games). Main assigns _game_id when the
	# session is created; until then the agent is a waiter, not a
	# player, and _tick_using only refills the need.
	if _use_machine == StationGrid.Machine.SABACC or _use_machine == StationGrid.Machine.HOLO_CHESS:
		_game_anchor = _target_cell
		_game_id = 0
		thought = "Waiting for a game..."
	# Lock the price now, at the tier of the room the facility is
	# in: a tier change mid-use (mess appearing or being cleaned)
	# does not change what this trader pays. For hunger, the price
	# is the meal, and the meal is taken from the stock now, when
	# the trader sits down to eat: if another agent took the last
	# one while this one was walking over, re-decide instead of
	# eating thin air.
	if _use_need == "hunger" and not _meal_kind.is_empty() and _food != null:
		var taken := false
		if _meal_kind == "kitchen":
			taken = _food.take_kitchen_meal()
		elif _meal_kind == "gourmet":
			taken = _food.take_gourmet_meal()
		else:
			taken = _food.take_vending_meal()
		if not taken:
			_meal_kind = ""
			_drink_kind = ""
			_release_all_claims()
			state = State.IDLE
			_decide()
			return
		_use_price = _meal_price(_target_cell, _meal_kind)
		thought = "Eating a %s meal..." % _meal_kind
		_show_serving("meal_" + _meal_kind)
	elif _use_need == "recreation" and _use_machine == StationGrid.Machine.BAR and not _drink_kind.is_empty() and _food != null:
		# A drink is taken from the stock now, when the trader sits
		# down at the bar: if another agent took the last one while
		# this one was walking over, re-decide instead of drinking
		# thin air. The price is the drink's flat price.
		var taken := false
		if _drink_kind == "liquor":
			taken = _food.take_liquor()
		elif _drink_kind == "wine":
			taken = _food.take_wine()
		else:
			taken = _food.take_beer()
		if not taken:
			_meal_kind = ""
			_drink_kind = ""
			_release_all_claims()
			state = State.IDLE
			_decide()
			return
		_use_price = _drink_price(_drink_kind)
		thought = "Drinking %s..." % _drink_kind
		_show_serving("drink_" + _drink_kind)
	elif _use_need == "health" and _medical != null:
		# A medical bed consumes one supply when the trader lies
		# down, the same way a dining table consumes a meal. If
		# another agent took the last one while this one was
		# walking over, re-decide instead of being treated with
		# nothing. When no medical system is attached (tests) the
		# bed is used without a supply.
		if not _medical.take_supply():
			_release_all_claims()
			state = State.IDLE
			_decide()
			return
		_use_price = _price_for_cell(_target_cell, "health")
		thought = "Being treated..."
	else:
		_use_price = _price_for_cell(_target_cell, _use_need)
	# A bed is paid at check-in (Matt, 2026-12-14), at guest
	# prices like every trader facility use: the wallet is
	# charged and Main banks it now, at the start of the sleep,
	# not on waking. An aborted sleep is not refunded. Each
	# occupant of a double bed checks in (and pays) separately.
	# The search already checked the trader can afford the
	# price; if the wallet no longer covers it, re-decide
	# instead of sleeping for free.
	if _use_machine == StationGrid.Machine.BED or _use_machine == StationGrid.Machine.DOUBLE_BED:
		if credits < _use_price:
			_release_all_claims()
			state = State.IDLE
			_decide()
			return
		credits -= _use_price
		spent += _use_price
		_use_paid = true
		if _use_price > 0:
			pop_feedback("credits", true)
		paid.emit(_use_price, self, _ledger_category())
		thought = "Paid %dcr for a bed" % _use_price
		var room := _rooms.room_at(_target_cell)
		if room != null and room.quality_tier >= 0:
			thought += " (%s)" % RoomMap.QUALITY_TIER_NAMES[room.quality_tier]
	# This use restores a fixed amount of its need, not a full
	# refill: the fill comes from the machine/meal/drink, and the
	# use completes when the need reaches the target.
	if _use_need == "rest":
		clear_coffee_buff()  # sleep forgives coffee debt
	_use_fill = _fill_for_use()
	_use_target = minf(100.0, _need_value(_use_need) + _use_fill)
	status_changed.emit()


## A toilet/shower use ran its timer out: the day counter ticks,
## and the trader steps off and decides. No satisfaction for
## traders — washing is flavour only — no payment, no wear, no
## mess. Called from _tick_using when _hygiene_timer reaches zero.
func _finish_hygiene() -> void:
	var machine := _use_machine
	if machine == StationGrid.Machine.COFFEE:
		start_coffee_buff()
		thought = "Coffee! Feeling sharp"
		if _coffee_surface != NONE_CELL:
			_leave_mess(false, _coffee_surface, StationGrid.MessKind.COFFEE)
		else:
			_leave_mess(false)
		_coffee_surface = NONE_CELL
	if machine == StationGrid.Machine.SHOWER:
		_hygiene_shower_today += 1
		thought = "Feeling fresh"
	else:
		_hygiene_toilet_today += 1
		thought = "Ah, that's better"
	_release_all_claims()
	_use_need = ""
	_use_machine = StationGrid.Machine.NONE
	# Done with the POI: step off it before deciding what to do
	# next, so the toilet / shower is free for the next agent
	# instead of being blocked by this one standing on it.
	if _step_off_poi():
		return
	state = State.IDLE
	_idle_timer = 1.5
	status_changed.emit()
	_decide()


func _tick_using(delta: float) -> void:
	# Abort if the room lost air, the fixture was removed, or the
	# trader was moved off the tile by a rebuild.
	if not _cell_is_breathable(_current_cell):
		_release_all_claims()
		_start_fleeing()
		return
	if _use_target_gone():
		thought = "It is gone!"
		_release_all_claims()
		_meal_kind = ""
		_drink_kind = ""
		state = State.IDLE
		_idle_timer = 1.0
		_decide()
		return
	# Hygiene: a timed use, not a need refill. The timer runs down;
	# at zero the use completes (the day counter ticks, and the
	# trader steps off and decides). Aborts above already released
	# the claims without ticking the counter.
	if _use_need.is_empty():
		_hygiene_timer -= delta
		if _hygiene_timer <= 0.0:
			_finish_hygiene()
		return
	# A game only refills the need once it has started (enough
	# players seated): a lone player waiting for a partner gets no
	# free fun — the game requires two agents, so one alone does
	# not play. A game does not complete on its own: the session
	# in Main finishes every seated player together when the timer
	# runs out (see finish_game).
	if _use_machine == StationGrid.Machine.SABACC or _use_machine == StationGrid.Machine.HOLO_CHESS:
		if _game_started:
			var value := _need_value(_use_need) + _use_refill_rate() * delta
			_set_need(_use_need, minf(100.0, value))
		return
	var value := _need_value(_use_need) + _use_refill_rate() * delta
	_set_need(_use_need, minf(100.0, value))
	if _need_value(_use_need) >= _use_target:
		# Payment happens once: a bed already charged at check-in
		# (see _start_using), everything else charges here, on
		# completion, not per second of use. The price was locked
		# when the use started (see _start_using), and the trader
		# spends on nothing else while using it, so the wallet
		# check should always succeed; it is a safety net. Main
		# banks the payment (see _on_trader_paid).
		var price := _use_price
		if _use_paid:
			# The bed was paid at check-in; waking up is not a
			# second payment.
			thought = "Slept well"
		elif credits >= price:
			credits -= price
			spent += price
			if price > 0:
				pop_feedback("credits", true)
			paid.emit(price, self, _ledger_category())
			if _use_need == "hunger" and not _meal_kind.is_empty():
				thought = "Paid %dcr for a %s meal" % [price, _meal_kind]
			else:
				thought = "Paid %dcr for %s" % [price, _need_label(_use_need)]
			var room := _rooms.room_at(_target_cell)
			if room != null and room.quality_tier >= 0:
				thought += " (%s)" % RoomMap.QUALITY_TIER_NAMES[room.quality_tier]
		else:
			thought = "Feeling better"
		# Every completed use wears the facility: after WEAR_LIMIT
		# uses it is worn out and unusable until staff repair it.
		# A meal also leaves mess on a nearby floor tile, which a
		# staff member has to clean before the room earns its
		# dedicated bonus again. A jukebox use starts the room-wide
		# music (Main runs the trickle from the signal).
		note_shared_service(_target_cell)
		_grid.add_wear(_target_cell)
		if _use_machine == StationGrid.Machine.BASIC_TABLE or _use_machine == StationGrid.Machine.ELEGANT_TABLE or _use_machine == StationGrid.Machine.LARGE_TABLE:
			_leave_mess(false, _target_cell, StationGrid.MessKind.PLATE)
		elif _use_machine == StationGrid.Machine.BAR:
			_leave_mess(false, _target_cell, StationGrid.MessKind.DRINK)
		if _use_machine == StationGrid.Machine.JUKEBOX:
			jukebox_played.emit(_target_cell)
		_release_all_claims()
		_meal_kind = ""  # the meal is eaten; a later use picks its own meal, if any
		_drink_kind = ""  # the drink is drunk; a later use picks its own drink, if any
		# Done with the POI: step off it before deciding what to do
		# next, so the bed / table / game is free for the next agent
		# instead of being blocked by this one standing on it. If
		# there is nowhere to step to, fall through to _decide(),
		# which will idle here only as a last resort.
		if _step_off_poi():
			return
		state = State.IDLE
		_idle_timer = 1.5
		status_changed.emit()
		_decide()


## Called by Main when this agent's game session finishes: every
## seated player pays their own locked price together. The need was
## already refilled while playing, so this is payment only. The POI
## is not worn here: Main wears it once per finished game, not once
## per player. The seat is a floor tile with no POI, so there is
## nothing to step off: the agent goes idle here and decides.
func finish_game() -> void:
	if state != State.USING:
		return
	_game_started = false
	var price := _use_price
	if credits >= price:
		credits -= price
		spent += price
		if price > 0:
			pop_feedback("credits", true)
		paid.emit(price, self, _ledger_category())
		thought = "Paid %dcr for a game" % price
	else:
		thought = "Good game"
	_release_all_claims()
	_meal_kind = ""
	_drink_kind = ""
	state = State.IDLE
	_idle_timer = 1.5
	status_changed.emit()
	_decide()


## Called by Main when this agent's game session waited out the
## 20s timeout with too few players: the agent gives up and leaves
## with no penalty. The thought says why; Main passes a different
## reason when the table itself broke mid-game.
func give_up_game(reason: String = "No one to play with") -> void:
	if state != State.USING:
		return
	_game_started = false
	thought = reason
	_release_all_claims()
	_meal_kind = ""
	_drink_kind = ""
	state = State.IDLE
	_idle_timer = 1.0
	status_changed.emit()
	_decide()


# --- Air / health ----------------------------------------------------------

func _cell_is_breathable(c: Vector2i) -> bool:
	if not _grid.in_bounds(c):
		return false
	if _grid.get_tile(c) == StationGrid.Tile.DOOR:
		return _door_leads_to_breathable(c)
	return _rooms.is_breathable(c)


func _door_leads_to_breathable(c: Vector2i) -> bool:
	for d in DIRS:
		if _rooms.is_breathable(c + d):
			return true
	return false


func _tick_air_and_health(delta: float) -> void:
	# Vacuum hurts, and the trader flees as soon as the air goes,
	# not only when health is low. Breathable air does NOT heal:
	# the only way to restore health is a medical bed. A trader
	# who fled a breach stays hurt until they are treated, which
	# is what makes the medical bed matter.
	if not _cell_is_breathable(_current_cell):
		health -= VACUUM_DAMAGE * delta
		if health <= 0.0:
			health = 0.0
			_die("Died in vacuum")
			return
		if state != State.FLEEING:
			_start_fleeing()


func _tick_breath_check(delta: float) -> void:
	_breath_timer -= delta
	if _breath_timer > 0.0:
		return
	_breath_timer = 0.5
	# Central stale check (see Guest._tick_breath_check).
	if Agent.shared_nav_breath_stale(_grid, _rooms, "guest"):
		_rebuild_nav(true)
		_validate_path()


func _breathable_signature() -> String:
	var sig := ""
	for room in _rooms.rooms:
		sig += "1" if room.is_breathable() else "0"
	return sig


## A raider hit this trader for `amount` HP. Below 90 HP the trader
## seeks a medical bed under the existing health rules (see
## _decide); at 0 HP they die on the spot. Traders lose no
## satisfaction from being hurt — they have none — so this only
## touches health.
func take_damage(amount: float, cause: String = "Killed by a raider") -> void:
	if state == State.DEAD or state == State.BOARDED:
		return
	health -= amount
	if health <= 0.0:
		health = 0.0
		_die(cause)
		return
	status_changed.emit()


func _die(reason: String) -> void:
	state = State.DEAD
	_path.clear()
	death_reason = reason
	thought = reason
	_fight_raider = null
	# No corpse to hold a tile: Main removes the trader at once
	# (like staff), so release everything instead of claiming the
	# tile the body is lying on.
	_release_all_claims()
	_close_my_doors()
	status_changed.emit()
	died.emit(self)


func _close_my_doors() -> void:
	_close_my_doors_except(Vector2i(-999, -999))


# --- Fleeing ---------------------------------------------------------------

func _start_fleeing(cause: String = "vacuum") -> void:
	_decide_on_arrival = false  # fleeing replaces any pending step-off decision
	# Fleeing is the one case where the trader does not wait: it
	# takes the nearest breathable tile it can actually claim, so
	# two agents fleeing the same room do not run to the same spot.
	# A fight in progress ends: fleeing vacuum outranks fighting.
	_fight_raider = null
	for cell in _nearest_breathable_cells():
		if cell == _current_cell:
			continue
		var path := _path_to(cell)
		if path.is_empty():
			continue
		if not _claim_tile_only(cell):
			continue
		_target_cell = cell
		_path = path
		_path_index = 0
		state = State.FLEEING
		thought = "Fleeing a raider!" if cause == "raider" else "Fleeing vacuum!"
		say("Raiders!" if cause == "raider" else "No air!")
		status_changed.emit()
		return
	# Nowhere breathable to run to. Stay put and take damage;
	# _tick_air_and_health will kill the trader if air never returns.
	# Do not stop on a tile another agent holds: move aside instead.
	thought = "No air anywhere!"
	say("Help! No air!")
	if _claim_current_tile():
		state = State.IDLE
		_idle_timer = 1.0
	else:
		_move_off_occupied_tile()
	status_changed.emit()


## Breathable floor cells, nearest first. Empty floor is tried before
## machine tiles, so fleeing traders do not pile onto a bed by default.
func _nearest_breathable_cells() -> Array[Vector2i]:
	var candidates: Array[Vector2i] = []
	for room in _rooms.rooms:
		if not room.is_breathable():
			continue
		for c in room.cells:
			candidates.append(c)
	candidates.sort_custom(
		func(a: Vector2i, b: Vector2i) -> bool:
			return abs(a.x - _current_cell.x) + abs(a.y - _current_cell.y) < abs(b.x - _current_cell.x) + abs(b.y - _current_cell.y)
	)
	var out: Array[Vector2i] = []
	for c in candidates:
		if _grid.get_machine(c) == StationGrid.Machine.NONE:
			out.append(c)
	for c in candidates:
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			out.append(c)
	return out.slice(0, 12)


# --- Combat ------------------------------------------------------------------
# Traders are armed and willing to defend themselves: a raider in
# the trader's room is fought, not fled. The trader shoots with
# the station's current weapon tier at a flat 50% hit chance (no
# Combat skill), from anywhere in the room, exactly like staff
# fighting — same closest-free-tile chase, same step-off rule,
# same bolt visual. A trader in treatment is not yanked off the
# bed, and a trader already fleeing vacuum flees first.

## Ledger category for the current use, by need — same map
## as Guest._ledger_category (Matt, 2026-12-18).
func _ledger_category() -> String:
	match _use_need:
		"hunger":
			return "dining"
		"recreation":
			return "entertainment"
		"rest":
			return "lodging"
		"health":
			return "medical"
	return ""


func _tick_raiders(delta: float) -> void:
	_raider_timer -= delta
	if _raider_timer > 0.0:
		return
	_raider_timer = 0.5
	if state == State.DEAD or state == State.DEPARTING or state == State.BOARDED or state == State.FLEEING or state == State.FIGHTING:
		return
	# A trader actually in treatment (walking to or using a medical
	# bed) is not yanked off it.
	var in_treatment := (state == State.TO_FACILITY or state == State.USING) and _use_need == "health"
	if in_treatment:
		return
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null:
		return
	for raider in get_tree().get_nodes_in_group("raiders"):
		if not raider.is_alive():
			continue
		var raider_room := _rooms.room_at(raider.current_cell())
		if raider_room == null or raider_room.id != my_room.id:
			continue
		_start_fighting(raider)
		return


func _start_fighting(raider: Raider) -> void:
	# A fight interrupts a facility use (but not treatment — see
	# _tick_raiders): the claim is released, so the POI frees up
	# while the trader fights. The old path is dropped too, or the
	# trader would walk to the facility first and only fight after.
	if state == State.USING or state == State.TO_FACILITY:
		_release_all_claims()
		_use_need = ""
		_use_machine = StationGrid.Machine.NONE
		_meal_kind = ""
		_drink_kind = ""
		_target_cell = NONE_CELL
	_path.clear()
	_fight_raider = raider
	state = State.FIGHTING
	_shoot_timer = 0.0  # shoot at once on arrival, then every interval
	_repath_timer = 0.0
	thought = "Defending the shop!"
	say("Get out!")
	status_changed.emit()


func _tick_fighting(delta: float) -> void:
	# The raider is gone (shot by someone else, died in vacuum, or
	# left): the fight is over, no kill credit. The raider may also
	# have been freed already, so is_instance_valid guards the
	# reference before any method call on it.
	if _fight_raider == null or not is_instance_valid(_fight_raider) or not _fight_raider.is_alive():
		_end_fight(false)
		return
	# The raider is in transit through a door (no room), or the
	# trader is: wait, it will be in a room again in a moment.
	var my_room := _rooms.room_at(_current_cell)
	var raider_room := _rooms.room_at(_fight_raider.current_cell())
	if raider_room == null or my_room == null:
		return
	# The raider moved to another room: walk after it. Re-path at most
	# once a second, so a raider pacing a doorway does not make the
	# trader re-path every frame. The new spot is the closest free
	# tile in the raider's room, not the raider's cell — traders
	# shoot from anywhere in the room, so the shortest walk wins.
	# The trader stays in FIGHTING while walking: _arrive() for
	# FIGHTING just clears the path, and the next tick keeps
	# fighting from the new tile.
	_repath_timer -= delta
	if raider_room != my_room:
		# Already walking there: keep walking. Only re-path when
		# the timer expires, so a raider pacing a doorway does
		# not make the trader re-path every frame.
		if not _path.is_empty():
			_move_along_path(delta)
			return
		if _repath_timer <= 0.0:
			_repath_timer = 1.0
			var dest := _claim_nearest_room_tile(raider_room)
			if dest == NONE_CELL:
				if _path_to(_fight_raider.current_cell()).is_empty():
					_end_fight(false)
				return
			_target_cell = dest
			_path = _path_to(dest)
			_path_index = 0
			thought = "Going to fight the raider!"
			status_changed.emit()
		return
	if not _path.is_empty():
		_move_along_path(delta)
		return
	# Never shoot from the raider's own tile: a laser fired from
	# the tile the raider is standing on has no visible bolt and
	# reads as point-blank. Step off to an adjacent tile first.
	if _current_cell == _fight_raider.current_cell():
		_step_off_raider_tile()
		return
	_shoot_timer -= delta
	if _shoot_timer <= 0.0:
		_shoot_timer = _weapon_interval()
		_shoot()


func _end_fight(killed: bool) -> void:
	# The fight is over: the raider is dead (killed by this trader)
	# or gone another way. Go idle and re-decide: a need may be
	# urgent after the fight.
	_fight_raider = null
	_target_cell = NONE_CELL
	_release_all_claims()
	state = State.IDLE
	if not killed:
		thought = "Job done"
	status_changed.emit()
	_decide()


## The closest free floor tile in `room`, claimed before walking to
## it, so two agents fighting the same raider never land on the
## same tile. Never a machine tile: the fighting tile is empty
## floor, so the trader does not end up standing on a bed in the
## middle of a fight.
func _claim_nearest_room_tile(room: RoomMap.Room) -> Vector2i:
	var candidates: Array[Vector2i] = []
	for c in room.cells:
		if _grid.get_tile(c) != StationGrid.Tile.FLOOR:
			continue
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		candidates.append(c)
	candidates.sort_custom(func(a, b):
		# abs() returns Variant in Godot 4, so the sums have no set
		# type and := cannot infer them: declare int explicitly.
		var da: int = abs(a.x - _current_cell.x) + abs(a.y - _current_cell.y)
		var db: int = abs(b.x - _current_cell.x) + abs(b.y - _current_cell.y)
		return da < db)
	for cell in candidates:
		var path := _path_to(cell)
		if path.is_empty() and cell != _current_cell:
			continue
		if _claim_tile_only(cell):
			return cell
	return NONE_CELL


func _step_off_raider_tile() -> void:
	# Step onto an adjacent floor tile in the same room, so the
	# trader is not standing on the raider when they shoot. The
	# step-off tile is claimed before walking to it, so two agents
	# stepping off the same target never land on the same tile.
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		# d comes from an untyped array literal, so d is Variant and
		# `var n := _current_cell + d` cannot infer a type (Godot
		# parse error). Declare Vector2i explicitly.
		var n: Vector2i = _current_cell + d
		if not _grid.in_bounds(n):
			continue
		if _grid.get_tile(n) != StationGrid.Tile.FLOOR:
			continue
		# Never step onto a machine to shoot from it.
		if _grid.get_machine(n) != StationGrid.Machine.NONE:
			continue
		if _rooms.room_at(n) != _rooms.room_at(_current_cell):
			continue
		var path := _path_to(n)
		if path.is_empty():
			continue
		if not _claim_tile_only(n):
			continue
		_path = path
		_path_index = 0
		thought = "Stepping back to shoot"
		status_changed.emit()
		return


## The laser's damage and interval at this trader's weapon tier.
## Tier 0 is the stock laser (8 damage, 2.0s), so the old
## SHOOT_INTERVAL / LASER_DAMAGE values are the tier-0 entries.
## The tiers live on Staff (one station-wide table); the trader
## reads them, and Main updates the trader's tier when the player
## buys an upgrade mid-visit.
func _weapon_damage() -> float:
	return float(Staff.WEAPON_TIERS[clampi(weapon_tier, 0, Staff.WEAPON_TIERS.size() - 1)]["damage"])


func _weapon_interval() -> float:
	return float(Staff.WEAPON_TIERS[clampi(weapon_tier, 0, Staff.WEAPON_TIERS.size() - 1)]["interval"])


func _shoot() -> void:
	# Hit chance: a flat 50% — traders have no Combat skill to
	# scale it. A laser pistol does 8 damage at tier 0: a raider
	# has 24 HP, so three hits kill it (two at Mk III). A miss
	# does nothing but the bolt still flies, so the player sees it.
	if _fight_raider == null or not is_instance_valid(_fight_raider) or not _fight_raider.is_alive():
		return
	var target_pos := _fight_raider.position
	var hit := randf() < clampf(HIT_CHANCE - dark_hit_penalty(), 0.05, 0.95)
	var bolt_to := target_pos if hit else _miss_endpoint(target_pos)
	shot_fired.emit(position, bolt_to)
	if not hit:
		thought = "Missed!"
		status_changed.emit()
		return
	var killed := _fight_raider.take_hit(_weapon_damage())
	if killed:
		thought = "Got the raider!"
		status_changed.emit()
		_end_fight(true)
	else:
		thought = "Hit it!"
		status_changed.emit()


func _miss_endpoint(target_pos: Vector2) -> Vector2:
	# A miss flies past the target and hits a wall in a ~30 degree
	# arc centred on the target: rotate the direction to the target
	# by a random angle in [-15, +15] degrees, then walk the ray
	# until it leaves a floor tile. The bolt stops at the first
	# wall (or the grid edge), so the miss visibly hits something.
	# Misses have no effect beyond the visual.
	var to_target: Vector2 = target_pos - position
	if to_target.length() < 1.0:
		return target_pos
	var dir := to_target.normalized().rotated(randf_range(-deg_to_rad(15.0), deg_to_rad(15.0)))
	var step := float(TILE_SIZE) * 0.25
	var max_dist := float(TILE_SIZE) * 12.0
	var p := position
	var travelled := 0.0
	while travelled < max_dist:
		p += dir * step
		travelled += step
		var c := Vector2i(p / TILE_SIZE)
		if not _grid.in_bounds(c):
			return p
		if _grid.get_tile(c) == StationGrid.Tile.WALL:
			return _cell_centre(c)
	return p


# --- Leaving ---------------------------------------------------------------

## Start walking out: to the cargo dock's primary outer door, then
## aboard the ship. Called by Main when the player dismisses the
## trader, or the stay timer runs out (or the trader's needs gate
## lets the visit end). A fight or a facility use is interrupted
## first — the trader does not finish a game on the way out. If
## there is no route (the door is unreachable), board at once
## instead of standing here forever — Main's departure backstop
## would catch it anyway, but this is the honest answer for a
## trader already on the door.
func start_leaving(door_cell: Vector2i) -> void:
	if state == State.BOARDED or state == State.DEAD:
		return
	_fight_raider = null
	if state == State.USING or state == State.TO_FACILITY:
		_release_all_claims()
		_use_need = ""
		_use_machine = StationGrid.Machine.NONE
		_meal_kind = ""
		_drink_kind = ""
		_target_cell = NONE_CELL
	_door_cell = door_cell
	state = State.DEPARTING
	thought = "Heading out..."
	var path := _path_to(door_cell)
	if path.is_empty():
		_board()
		return
	_path = path
	_path_index = 0
	status_changed.emit()


func _board() -> void:
	state = State.BOARDED
	_path.clear()
	_release_all_claims()
	boarded.emit(self)


# --- Movement --------------------------------------------------------------

func _arrive() -> void:
	_path.clear()
	match state:
		State.TO_FACILITY:
			_start_using()
		State.DEPARTING:
			_board()
		State.WANDER:
			# Pause before the next decision; the IDLE timer handles it.
			# The wander tile stays claimed while the trader stands here.
			state = State.IDLE
			_idle_timer = 1.5 + randf() * 1.5
			thought = "Looking around..."
			status_changed.emit()
			# A step-off walk is not a wander: decide right away,
			# instead of pausing on the tile just stepped onto.
			if _decide_on_arrival:
				_decide_on_arrival = false
				_decide()
		State.FLEEING:
			# Back in air: re-decide right away, a need may be urgent.
			# Keep the flee tile claimed until the next claim replaces it.
			state = State.IDLE
			_idle_timer = 0.5
			thought = "Safe... for now"
			status_changed.emit()
			_decide()
		State.FIGHTING:
			# Walked to the fight: the next _tick_fighting shoots
			# from here. Nothing to do on arrival itself.
			pass


func _validate_path() -> void:
	# NAV_PATH_REVALIDATE_MACHINES_COMBAT (2026-12-29): FIGHTING
	# included — the trader walks in-state to the claimed tile in
	# the raider's room (_target_cell), and that walk must not go
	# through a machine that completed or was repaired on route.
	if state != State.TO_FACILITY and state != State.WANDER and state != State.FLEEING and state != State.DEPARTING and state != State.FIGHTING:
		return
	if _path.is_empty():
		return
	for i in range(_path_index, _path.size()):
		# A diagonal step whose corner closed mid-route is as
		# invalid as a solid path cell (see Agent._diagonal_step_blocked).
		var corner_blocked := _diagonal_step_blocked(i)
		if corner_blocked or _astar.is_point_solid(_path[i]):
			# The destination may be a machine tile (a bed, a
			# chair): machines are solid for routing, not for
			# ending a walk, so a solid final tile is not a
			# reason to re-path. Without this, every door toggle
			# would re-path every trader walking to a bed.
			if not corner_blocked and i == _path.size() - 1 and _grid.get_machine(_path[i]) != StationGrid.Machine.NONE:
				continue
			var target := _target_cell
			if state == State.DEPARTING:
				target = _door_cell
			var path := _path_to(target)
			if path.is_empty():
				if state == State.FIGHTING:
					# Drop the stale walk and let the next fight
					# tick re-path into the raider's room at once
					# (or end the fight if unreachable). Never
					# _decide() mid-fight.
					_path.clear()
					_path_index = 0
					_repath_timer = 0.0
				elif state == State.DEPARTING:
					# The way out closed: board at once rather
					# than wait for Main's backstop.
					_board()
				else:
					_decide()
			else:
				_path = path
				_path_index = 0
			return


func _on_rooms_changed() -> void:
	# The room partition itself changed (rooms merged or split),
	# so rebuild the nav with the new rooms: a floor tile the
	# player just painted joins a room, and its walkability for
	# the trader depends on that room's air — the incremental
	# refresh at tiles_changed time still saw the old rooms. This
	# fires only from RoomMap.rebuild(), i.e. on structural
	# changes; machine toggles, wear, repair and mess only relabel
	# rooms and no longer emit rooms_changed, so this is not the
	# old hot path in another coat.
	_rebuild_nav(true)
	_validate_path()


func _on_machines_changed(cells: Array) -> void:
	# The nav solidity of these cells changed (a machine placed,
	# removed, worn out or repaired): refresh just the footprint,
	# the same way a tile change does.
	_refresh_nav_cells(cells)
	# NAV_PATH_REVALIDATE_MACHINES_COMBAT (2026-12-29): re-validate
	# the in-flight path too, like cat/rat/raider always did — a
	# blueprint completing (or a worn machine repaired) on a tile
	# routed THROUGH otherwise gets walked through. Before the
	# fixture checks below, whose DEPARTING early return would
	# skip it; a fixture-gone _decide() after this simply replaces
	# whatever path validation left.
	_validate_path()
	# A fixture the trader was heading for or using may be gone.
	if state == State.DEPARTING:
		# A machine was built on the tile this trader is walking
		# to: re-path to the door from where they stand.
		if _target_cell != NONE_CELL and _grid.get_machine(_target_cell) != StationGrid.Machine.NONE:
			_release_all_claims()
			start_leaving(_door_cell)
		return
	if state == State.TO_FACILITY and _target_cell != NONE_CELL:
		if _use_target_gone():
			_decide()
	elif state == State.USING:
		_tick_using(0.0)


# --- Wandering ---------------------------------------------------------------

## Walk to the nearest breathable tile this trader can actually claim,
## empty floor first, so it does not squat on a POI. Used when the
## trader is standing on a tile another agent holds and must not stop
## there. Falls back to a random wander target, and only as a last
## resort stays put, when no tile anywhere is claimable.
func _move_off_occupied_tile() -> void:
	for cell in _nearest_breathable_cells():
		if cell == _current_cell:
			continue
		var path := _path_to(cell)
		if path.is_empty():
			continue
		if not _claim_tile_only(cell):
			continue
		_target_cell = cell
		_use_need = ""
		_use_machine = StationGrid.Machine.NONE
		_path = path
		_path_index = 0
		state = State.WANDER
		thought = "Moving aside..."
		status_changed.emit()
		return
	_start_wander()
	if state == State.IDLE:
		thought = "No free tile!"
		_idle_timer = 1.0
		status_changed.emit()


## Step off the POI this trader is standing on, onto an adjacent free
## floor tile with no POI on it, and decide what to do next as soon
## as the step finishes. Returns false when the trader is not on a
## POI, or when there is nowhere to step to. Adjacent tiles are tried
## in random order, so two agents stepping off at once do not all
## step the same way; if no adjacent tile is free, fall back to a
## random wander target, which also never targets a machine tile.
func _step_off_poi() -> bool:
	# Step off when standing on the POI itself (a machine tile,
	# e.g. a bed) or on a seat for the POI just used (a floor tile
	# next to a dining table, game, or telescope). A trader finishing
	# a meal at a dining table stands on the seat, not the table,
	# so the old machine-only check left them sitting on the seat
	# and blocking it for the next diner.
	var on_poi := _grid.get_machine(_current_cell) != StationGrid.Machine.NONE
	var on_seat := false
	if _target_cell != NONE_CELL:
		var poi_machine: int = _grid.get_machine(_target_cell)
		if StationGrid.uses_adjacent_seat(poi_machine):
			on_seat = _current_cell in _seats_for_facility(_target_cell, poi_machine)
	if not on_poi and not on_seat:
		return false
	var dirs: Array[Vector2i] = DIRS.duplicate()
	dirs.shuffle()
	for d in dirs:
		var cell: Vector2i = _current_cell + d
		if _grid.get_tile(cell) != StationGrid.Tile.FLOOR:
			continue
		if _grid.get_machine(cell) != StationGrid.Machine.NONE:
			continue
		if not _rooms.is_breathable(cell):
			continue
		var path := _path_to(cell)
		if path.is_empty():
			continue
		if not _claim_tile_only(cell):
			continue
		_target_cell = cell
		_use_need = ""
		_use_machine = StationGrid.Machine.NONE
		_path = path
		_path_index = 0
		state = State.WANDER
		_decide_on_arrival = true
		thought = "Stepping aside..."
		status_changed.emit()
		return true
	_start_wander()
	if state == State.WANDER:
		_decide_on_arrival = true
		thought = "Stepping aside..."
		status_changed.emit()
		return true
	if state == State.TO_FACILITY or state == State.USING:
		# _start_wander sent the agent to wash (hygiene) or seated
		# them at coffee at once (USING): leaving the POI or
		# legitimately using the seat counts as a step-off
		# (WANDER_DIVERSION_NOT_BLOCKED).
		return true
	return false


func _start_wander() -> void:
	# Hygiene first: a content agent sometimes goes to wash
	# instead of sitting or wandering (see _try_hygiene in
	# agent.gd). The 10% roll and the per-day caps live there;
	# when it succeeds the agent is already claimed and pathed
	# to a toilet or shower, so set the state and go.
	if _try_coffee():
		if _current_cell == _seat_cell:
			_start_using()
		else:
			state = State.TO_FACILITY
		status_changed.emit()
		return
	if _try_hygiene():
		if _current_cell == _target_cell:
			_start_using()
		else:
			state = State.TO_FACILITY
		status_changed.emit()
		return
	# Unassociated chairs are places to sit a while: about a third
	# of wanders go to one instead of a random floor tile. A chair
	# next to a facility is not a wander destination — it is a seat
	# for that facility, and someone may need it. The checks are
	# the same as for a random tile (breathable, not an airlock or
	# cargo dock, free, reachable), except the tile holds a chair
	# instead of being empty.
	if randf() < 0.33:
		var chairs := _unassociated_chair_cells()
		chairs.shuffle()
		for c in chairs:
			if _grid.get_tile(c) != StationGrid.Tile.FLOOR:
				continue
			if not _rooms.is_breathable(c):
				continue
			var room := _rooms.room_at(c)
			if room != null and (room.is_airlock or room.is_cargo_dock):
				continue
			if c == _current_cell:
				continue
			if _reservations != null and not _reservations.is_tile_free(c, TRADER_ID):
				continue
			var path := _path_to(c)
			if path.is_empty():
				continue
			if not _claim_tile_only(c):
				continue
			_target_cell = c
			_use_need = ""
			_use_machine = StationGrid.Machine.NONE
			_path = path
			_path_index = 0
			state = State.WANDER
			thought = "Going to sit a while"
			status_changed.emit()
			return
	# Random breathable floor tile from the valid set (see
	# Agent._try_random_wander_tile): never a machine tile, never
	# another agent's claimed stop, never an airlock or cargo
	# dock room — airlocks are for arriving and departing, and a
	# wanderer idling in the cargo dock would hold a tile the
	# trader's own goods stand on.
	if _try_random_wander_tile(true):
		state = State.WANDER
		thought = "Wandering..."
		status_changed.emit()
		return
	state = State.IDLE
	_idle_timer = 2.0


# --- Pathfinding -----------------------------------------------------------

## A trader paths like a guest: through regular doors that lead
## to a breathable room, never through a staff door or a vent, and
## never through a working machine. The cargo dock is pressurised
## while the ship is docked, so the walk out is always through air.
func _is_trader_walkable(c: Vector2i) -> bool:
	# Identical to guest walkability: the one "guest" predicate in
	# Agent.nav_walkable_for (air only, no staff doors or vents,
	# working machines solid, doors walkable when they lead to a
	# breathable room), shared with the all-class nav refresh.
	return Agent.nav_walkable_for("guest", _grid, _rooms, c)


# --- Drawing ---------------------------------------------------------------

func _draw() -> void:
	if _grid == null:
		return
	_draw_path()
	_draw_body()
	_draw_name_label()
	# Thought is inspector/People only (Matt, 2026-12-21);
	# only a brief shout (Agent.say) draws overhead.


## Agent sprite in res://assets/agents/: 32x32, facing right;
## _draw_agent_sprite (Agent) flips it when the trader moves
## left or down.
const TRADER_TEXTURE: Texture2D = preload("res://assets/agents/trader.png")


func _draw_body() -> void:
	# The sprite is the read now, tinted only by the room light;
	# no state colours (Matt, 2026-12-14). A dead trader keeps
	# the X over the sprite.
	_draw_agent_sprite(TRADER_TEXTURE)
	if state == State.DEAD:
		var font := ThemeDB.fallback_font
		draw_string(font, Vector2(-4, 4), "X", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)




# --- Opinion + chats (Matt, 2026-12-23) ----------------------------------
# The trader is a recurring character: same name, opinion persists
# across visits (Main keeps the name; Agent store keyed by id 2000).
# Trader chats like staff (recreation outcome), including in the
# cargo dock. Never a brawl starter/target in v1 (armed, no
# BRAWLING state).

func opinion_eligible() -> bool:
	return is_alive()


func is_fighting_raider() -> bool:
	return state == State.FIGHTING and _fight_raider != null and is_instance_valid(_fight_raider)


func _chat_kind() -> String:
	return "trader"


func _chat_eligible() -> bool:
	match state:
		State.IDLE, State.WANDER, State.TO_FACILITY:
			return true
		State.USING:
			return _use_need == "hunger" or _use_need == "recreation"
		_:
			return false


func _chat_mood() -> float:
	return (rest + hunger + recreation) / 3.0


func _chat_topic_hint() -> String:
	return "money"


func _apply_chat_outcome(good: bool, _glyph: String) -> void:
	recreation = clampf(recreation + (8.0 if good else -5.0), 0.0, 100.0)
	if state == State.IDLE or state == State.WANDER:
		thought = "Great chat!" if good else "Awkward silence..."
		status_changed.emit()
