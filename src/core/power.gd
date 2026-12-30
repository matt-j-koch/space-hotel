class_name StationPower
extends RefCounted
## Station-wide power: generators produce it, machines consume it
## while switched on. Owned by Main, updated every frame.
##
## Power is a single pool, not per-room wiring: total generation
## against total demand. When demand exceeds supply, machines lose
## power in priority order - life support first, then everything
## else in the order it was built (oldest first) - and an unpowered
## machine behaves as if switched off: guests skip it, and life
## support stops adding air. A machine that is switched off draws
## nothing, so the player can shed load by toggling things off.
## Generators produce power and never consume it. Staffbots draw 2
## power each, last in the priority order after every machine: a
## staffbot that does not fit in what is left shuts down until
## power returns (see powered_staffbot_count).

const STAFFBOT_POWER := 2  # power drawn by one staffbot

var _grid: StationGrid = null

var _generated := 0  # total power produced by generators that are on
var _used := 0  # total power drawn by powered machines
var _powered := {}  # Vector2i -> true; machines currently receiving power
var _wall_light_powered := {}  # Vector2i -> true; wall-light overlay (shared tile) receiving power, keyed apart from any machine on the cell
var _coffee_powered := {}  # Vector2i -> true; coffee machines (overlay on a table/bar tile) receiving power, keyed apart from the surface machine
var _lamp_powered := {}  # Vector2i -> true; lamps (overlay on a furniture segment, Matt, 2026-12-30) receiving power, keyed apart from the surface machine
var _staffbot_count := 0  # staffbots aboard, set by Main before update()
var _powered_staffbots := 0  # staffbots currently receiving power
var _bonus := 0  # temporary extra capacity (blue solar flare event, +50 for 60s); Main owns the timer


func setup(grid: StationGrid) -> void:
	_grid = grid
	update()


## Recompute generation, demand, and which machines are powered.
## Cheap (one pass over the machine cells), so Main calls it every
## frame; machines change rarely, but toggling is a player action
## and the powered set must follow it at once.
func update() -> void:
	if _grid == null:
		return
	_generated = 0
	_used = 0
	_powered.clear()
	_coffee_powered.clear()
	_lamp_powered.clear()
	_wall_light_powered.clear()
	# Life support first: air is life-or-death, so it never loses
	# power to a bed or a vending machine. Everything else is
	# powered in the order it was built (machine_cells is insertion
	# order), oldest first, so the player's earliest fixtures stay
	# on and the newest go dark first. A machine that does not fit
	# in the remaining power is skipped, not powered, and a smaller
	# one later in the order can still take what is left.
	var life_support: Array = []
	var others: Array = []
	for c in _grid.machine_cells():
		# A multi-tile machine is one machine: count it once, on
		# its anchor cell, or a holovision set would draw twice.
		if _grid.machine_anchor(c) != c:
			continue
		if not _grid.is_machine_on(c):
			continue
		# A broken (worn) machine is unusable: a smashed generator
		# produces no power, and a smashed life support draws none
		# (it is off until a staff member repairs it). Skipped
		# here, so it neither generates nor consumes.
		if _grid.is_worn(c):
			continue
		var m := _grid.get_machine(c)
		if m == StationGrid.Machine.GENERATOR:
			_generated += StationGrid.GENERATOR_OUTPUT
		elif m == StationGrid.Machine.REACTOR:
			_generated += StationGrid.REACTOR_OUTPUT
		elif m == StationGrid.Machine.LIFE_SUPPORT or m == StationGrid.Machine.LIFE_SUPPORT_MK_II:
			life_support.append(c)
		else:
			others.append(c)
	_generated += _bonus
	var ordered: Array = life_support + others
	# Coffee machines draw 1 each, after ordinary machines in
	# placement order; broken or switched-off ones draw nothing.
	var coffee_ordered: Array = []
	for c in _grid.coffee_cells():
		if _grid.coffee_on(c) and not _grid.coffee_broken(c):
			coffee_ordered.append(c)
	var remaining := _generated
	for c in ordered:
		var m := _grid.get_machine(c)
		var cost: int = StationGrid.POWER_USE.get(m, 0)
		if cost <= remaining:
			_powered[c] = true
			remaining -= cost
			_used += cost
	# Wall lights draw 1 each, after ordinary machines in
	# placement order (shared-tile overlay, Matt 2026-12-27).
	for c in _grid.wall_light_cells():
		if _grid.wall_light_on(c) and 1 <= remaining:
			_wall_light_powered[c] = true
			remaining -= 1
			_used += 1
	for c in coffee_ordered:
		if 1 <= remaining:
			_coffee_powered[c] = true
			remaining -= 1
			_used += 1
	# Lamps draw 1 each, after coffee in placement order
	# (furniture-segment overlay, Matt, 2026-12-30).
	for c in _grid.lamp_cells():
		if _grid.lamp_on(c) and 1 <= remaining:
			_lamp_powered[c] = true
			remaining -= 1
			_used += 1
	# Staffbots draw last, after every machine: life support and
	# fixtures keep their power first, and a staffbot that does not
	# fit in what is left shuts down. Main reads
	# powered_staffbot_count() and powers bots in hire order, so
	# the first bot hired is the last to shut down.
	_powered_staffbots = mini(_staffbot_count, remaining / STAFFBOT_POWER)
	_used += _powered_staffbots * STAFFBOT_POWER


## Temporary extra generation capacity (blue solar flare).
## Main sets it when the flare starts and clears it when the
## minute ends; update() folds it into _generated, so the HUD
## total and deficit() both read the boosted capacity.
func set_bonus(amount: int) -> void:
	_bonus = maxi(0, amount)


func bonus() -> int:
	return _bonus


## How many staffbots are aboard. Main sets this before update()
## every frame, so the allocation always follows the current crew.
func set_staffbot_count(n: int) -> void:
	_staffbot_count = maxi(0, n)


## How many staffbots are currently receiving power (2 each, after
## every machine). Main powers bots in hire order up to this count;
## the rest are shut down.
func powered_staffbot_count() -> int:
	return _powered_staffbots


## True when the machine at this cell is switched on and receiving
## power. Generators and reactors are powered when they are on
## (they produce). A machine with no power is unusable, exactly as
## if switched off.
## True when the coffee machine on `cell` is on and powered.
func is_wall_light_powered(cell: Vector2i) -> bool:
	if _grid == null:
		return true
	return _grid.wall_light_on(cell) and _wall_light_powered.has(cell)


func is_coffee_powered(cell: Vector2i) -> bool:
	if _grid == null:
		return true
	return _grid.coffee_on(cell) and _coffee_powered.has(cell)


func is_lamp_powered(cell: Vector2i) -> bool:
	if _grid == null:
		return true
	return _grid.lamp_on(cell) and _lamp_powered.has(cell)


func is_powered(cell: Vector2i) -> bool:
	if _grid == null:
		return true
	if not _grid.is_machine_on(cell):
		return false
	if _grid.get_machine(cell) == StationGrid.Machine.GENERATOR or _grid.get_machine(cell) == StationGrid.Machine.REACTOR:
		return true
	# A multi-tile machine is powered as one machine, on its anchor.
	return _powered.has(_grid.machine_anchor(cell))


## Total power produced by generators that are on.
func total_generated() -> int:
	return _generated


## Total power drawn by machines currently receiving power.
func total_used() -> int:
	return _used


## Power shortfall, or 0 when supply covers demand.
func deficit() -> int:
	var demand := 0
	if _grid != null:
		for c in _grid.machine_cells():
			# Count each multi-tile machine once, on its anchor.
			if _grid.machine_anchor(c) != c:
				continue
			# A broken (worn) machine draws nothing, like update():
			# counting it here would show a shortfall that is not real.
			if _grid.is_worn(c):
				continue
			if _grid.is_machine_on(c) and _grid.get_machine(c) != StationGrid.Machine.GENERATOR and _grid.get_machine(c) != StationGrid.Machine.REACTOR:
				demand += int(StationGrid.POWER_USE.get(_grid.get_machine(c), 0))
	# Staffbots draw whether or not they are powered: an unpowered
	# bot is a shortfall, like an unpowered machine.
		for c in _grid.wall_light_cells():
			if _grid.wall_light_on(c):
				demand += 1
		for c in _grid.coffee_cells():
			if _grid.coffee_on(c) and not _grid.coffee_broken(c):
				demand += 1
		for c in _grid.lamp_cells():
			if _grid.lamp_on(c):
				demand += 1
	demand += _staffbot_count * STAFFBOT_POWER
	return maxi(0, demand - _generated)


## One-line HUD status, e.g. "Power: 7/10" or "Power: 12/10 (short 2!)".
func status_text() -> String:
	var d := deficit()
	if d > 0:
		return "Power: %d/%d (short %d!)" % [_used, _generated, d]
	return "Power: %d/%d" % [_used, _generated]
