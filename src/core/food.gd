class_name StationFood
extends RefCounted
## Meal and drink stock: what the kitchen, the vending machines,
## the gourmet kitchen and the bar have produced, waiting to be
## served. Owned by Main, updated every frame.
##
## Three stocks, tracked separately, because they are different
## things to a guest. A kitchen meal costs more and satisfies more
## than a vending meal; a gourmet meal costs the most, satisfies
## the most, and must be eaten at an elegant table. A drink fills
## recreation, not hunger, and is consumed at the bar. A dining
## table serves kitchen or vending meals; a guest picks a kitchen
## meal first when one is in stock and they can afford it,
## otherwise a vending meal. If neither is in stock, nobody can
## eat. Drinks are the bar's equivalent: a guest at the bar picks
## the best drink in stock they can afford.
##
## Kitchen meals come from staff cooking (a "cook" job, created by
## Main when the stock runs low). Gourmet meals come the same way,
## from staff cooking at a gourmet kitchen. A working refrigerator
## raises both meal caps by 10 (FRIDGE_KITCHEN_BONUS /
## FRIDGE_GOURMET_BONUS): the base caps are 5, so one fridge makes
## them 15, two make them 25. A refrigerator is passive storage —
## it never wears — so it only needs to be switched on and
## receiving power. Vending meals come from the vending machines
## themselves: each working machine dispenses one meal every
## VENDING_INTERVAL seconds, and each machine holds
## VENDING_PER_MACHINE (2) meals, so the vending cap is entirely
## per-machine (2 per working vending machine). A vending machine
## that is off, unpowered, or worn out dispenses nothing and holds
## nothing. Drinks come from staff bartending (a "bartend" job,
## created by Main when a drink stock runs low): a beer fridge makes
## beer, a wine rack makes wine, a liquor shelf makes liquor, one
## drink per job into that drink's stock.

const VENDING_INTERVAL := 15.0  # seconds between meals from one vending machine
const VENDING_PER_MACHINE := 2  # vending meals one working vending machine holds; the cap is 2 per machine
const KITCHEN_MAX_STOCK := 5  # kitchen meals the stock holds at most, before any refrigerator
const COOK_THRESHOLD := 3  # Main starts a cook job when kitchen stock drops below this
const GOURMET_MAX_STOCK := 5  # gourmet meals the stock holds at most, before any refrigerator
const GOURMET_THRESHOLD := 3  # Main starts a gourmet cook job when gourmet stock drops below this
const FRIDGE_KITCHEN_BONUS := 10  # kitchen-meal cap added by each working refrigerator
const FRIDGE_GOURMET_BONUS := 10  # gourmet-meal cap added by each working refrigerator
const DRINK_MAX_STOCK := 5  # one drink kind's stock holds at most (beer, wine and liquor are separate stocks)
const DRINK_THRESHOLD := 3  # Main starts a bartend job when a drink stock drops below this

var _grid: StationGrid = null
var _power: StationPower = null

var _kitchen_meals := 0
var _vending_meals := 0
var _gourmet_meals := 0
var _beer := 0
var _wine := 0
var _liquor := 0
var _vending_timer := 0.0
var quest_meal_sink: Callable = Callable()  # QUESTS_FACTION_REP Give Meals: divert produced meals before stock


func setup(grid: StationGrid, power: StationPower) -> void:
	_grid = grid
	_power = power


## Vending machines dispense on a timer. Kitchen meals only arrive
## through staff cooking (Main's cook jobs), so there is nothing to
## tick for them here.
func update(delta: float) -> void:
	if _grid == null:
		return
	_vending_timer -= delta
	if _vending_timer > 0.0:
		return
	_vending_timer = VENDING_INTERVAL
	for c in _grid.machine_cells():
		if _grid.get_machine(c) != StationGrid.Machine.VENDING:
			continue
		if not _grid.is_machine_on(c):
			continue
		if _power != null and not _power.is_powered(c):
			continue
		if _grid.is_worn(c):
			continue
		if _vending_meals >= vending_cap():
			continue
		_vending_meals += 1
		_grid.add_wear(c)


## Meals in stock, by kind.
func kitchen_stock() -> int:
	return _kitchen_meals


func vending_stock() -> int:
	return _vending_meals


func gourmet_stock() -> int:
	return _gourmet_meals


## Drinks in stock, by kind.
func beer_stock() -> int:
	return _beer


func wine_stock() -> int:
	return _wine


func liquor_stock() -> int:
	return _liquor


## Effective caps. The kitchen and gourmet caps grow with working
## refrigerators (each adds 10 on top of the base 5); the vending
## cap is 2 per working vending machine. Working means switched on
## and receiving power; a refrigerator never wears, a vending
## machine must also not be worn. A 2x2 refrigerator is counted
## once, on its anchor cell, not once per footprint tile.
func kitchen_cap() -> int:
	return KITCHEN_MAX_STOCK + FRIDGE_KITCHEN_BONUS * _working_fridge_count()


func gourmet_cap() -> int:
	return GOURMET_MAX_STOCK + FRIDGE_GOURMET_BONUS * _working_fridge_count()


func vending_cap() -> int:
	return VENDING_PER_MACHINE * _working_vending_count()


func _working_fridge_count() -> int:
	if _grid == null:
		return 0
	var n := 0
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue
		if _grid.get_machine(c) != StationGrid.Machine.REFRIGERATOR:
			continue
		if not _grid.is_machine_on(c):
			continue
		if _power != null and not _power.is_powered(c):
			continue
		n += 1
	return n


func _working_vending_count() -> int:
	if _grid == null:
		return 0
	var n := 0
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue
		if _grid.get_machine(c) != StationGrid.Machine.VENDING:
			continue
		if not _grid.is_machine_on(c):
			continue
		if _power != null and not _power.is_powered(c):
			continue
		if _grid.is_worn(c):
			continue
		n += 1
	return n


## A staff cook finished a meal: it goes into the kitchen stock,
## up to the effective cap (base 5, +10 per working refrigerator).
## Returns false when the stock is already full.
func add_kitchen_meal() -> bool:
	if quest_meal_sink.is_valid() and bool(quest_meal_sink.call("kitchen")):
		return true
	if _kitchen_meals >= kitchen_cap():
		return false
	_kitchen_meals += 1
	return true


## A staff cook finished a gourmet meal at a gourmet kitchen: it
## goes into the gourmet stock, up to the effective cap (base 5,
## +10 per working refrigerator). Returns false when the stock is
## already full.
func add_gourmet_meal() -> bool:
	if quest_meal_sink.is_valid() and bool(quest_meal_sink.call("gourmet")):
		return true
	if _gourmet_meals >= gourmet_cap():
		return false
	_gourmet_meals += 1
	return true


## A staff bartender finished a drink: it goes into that drink's
## stock, up to the cap. Returns false when the stock is already
## full.
func add_beer() -> bool:
	if _beer >= DRINK_MAX_STOCK:
		return false
	_beer += 1
	return true


func add_wine() -> bool:
	if _wine >= DRINK_MAX_STOCK:
		return false
	_wine += 1
	return true


func add_liquor() -> bool:
	if _liquor >= DRINK_MAX_STOCK:
		return false
	_liquor += 1
	return true


## Self-replicating food event: meal stocks refill to cap,
## free. Only kinds with a source machine on the station
## refill — vending (cap is per working machine), kitchen
## meals when a kitchen or refrigerator stands, gourmet when
## a gourmet kitchen or refrigerator stands — so the event
## never conjures gourmet meals for a station with no way to
## make them. Drinks are not meals and never refill.
## Returns meals added.
func replenish_meals() -> int:
	var added := 0
	if vending_cap() > _vending_meals:
		added += vending_cap() - _vending_meals
		_vending_meals = vending_cap()
	if _has_machine(StationGrid.Machine.KITCHEN) or _has_machine(StationGrid.Machine.REFRIGERATOR):
		if kitchen_cap() > _kitchen_meals:
			added += kitchen_cap() - _kitchen_meals
			_kitchen_meals = kitchen_cap()
	if _has_machine(StationGrid.Machine.GOURMET_KITCHEN) or _has_machine(StationGrid.Machine.REFRIGERATOR):
		if gourmet_cap() > _gourmet_meals:
			added += gourmet_cap() - _gourmet_meals
			_gourmet_meals = gourmet_cap()
	return added


## True when replenish_meals() would add at least one meal:
## the event's gate, so it never fires as a no-op.
func meals_below_cap() -> bool:
	if _vending_meals < vending_cap():
		return true
	if (_has_machine(StationGrid.Machine.KITCHEN) or _has_machine(StationGrid.Machine.REFRIGERATOR)) and _kitchen_meals < kitchen_cap():
		return true
	if (_has_machine(StationGrid.Machine.GOURMET_KITCHEN) or _has_machine(StationGrid.Machine.REFRIGERATOR)) and _gourmet_meals < gourmet_cap():
		return true
	return false


func _has_machine(machine: int) -> bool:
	if _grid == null:
		return false
	for c in _grid.machine_cells():
		if _grid.get_machine(c) == machine:
			return true
	return false


## Take one meal of a kind for a guest sitting down to eat.
## Returns false when none is in stock.
func take_kitchen_meal() -> bool:
	if _kitchen_meals <= 0:
		return false
	_kitchen_meals -= 1
	return true


func take_vending_meal() -> bool:
	if _vending_meals <= 0:
		return false
	_vending_meals -= 1
	return true


func take_gourmet_meal() -> bool:
	if _gourmet_meals <= 0:
		return false
	_gourmet_meals -= 1
	return true


## A rat eats one meal from stock, cheapest first (vending,
## then kitchen, then gourmet — rats eat what is accessible).
## Returns the kind eaten, or "" when no meal stock exists.
## Drink stock is never touched.
func take_cheapest_meal() -> String:
	if take_vending_meal():
		return "vending"
	if take_kitchen_meal():
		return "kitchen"
	if take_gourmet_meal():
		return "gourmet"
	return ""


## Take one drink of a kind for a guest at the bar. Returns false
## when none is in stock.
func take_beer() -> bool:
	if _beer <= 0:
		return false
	_beer -= 1
	return true


func take_wine() -> bool:
	if _wine <= 0:
		return false
	_wine -= 1
	return true


func take_liquor() -> bool:
	if _liquor <= 0:
		return false
	_liquor -= 1
	return true


## One-line HUD status, e.g. "Meals: kitchen 2, gourmet 1,
## vending 1 | Drinks: beer 1, wine 0, liquor 0".
func status_text() -> String:
	return "Meals: kitchen %d, gourmet %d, vending %d | Drinks: beer %d, wine %d, liquor %d" % [_kitchen_meals, _gourmet_meals, _vending_meals, _beer, _wine, _liquor]
