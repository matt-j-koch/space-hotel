class_name StationMedical
extends RefCounted
## Medical supplies: what the medical vending machines have
## produced, waiting to be used at a medical bed. Owned by Main,
## updated every frame.
##
## A medical bed consumes one supply when a guest or staff member
## sits down to use it, the same way a dining table consumes a meal
## when someone sits down to eat. Supplies come from the medical
## vending machines themselves: each working machine dispenses one
## supply every SUPPLY_INTERVAL seconds, up to SUPPLY_MAX_STOCK in
## the stock, and each dispense wears it a little until it needs
## repair. A medical vending machine that is off, unpowered, or
## worn out dispenses nothing. There is no staff-cooked supply:
## the vending machine is the only source, so if it is broken or
## unpowered, nobody can be treated.

const SUPPLY_INTERVAL := 15.0  # seconds between supplies from one medical vending machine
const SUPPLY_MAX_STOCK := 3  # medical supplies the stock holds at most

var _grid: StationGrid = null
var _power: StationPower = null

var _supplies := 0
var _supply_timer := 0.0


func setup(grid: StationGrid, power: StationPower) -> void:
	_grid = grid
	_power = power


## Medical vending machines dispense on a timer.
func update(delta: float) -> void:
	if _grid == null:
		return
	_supply_timer -= delta
	if _supply_timer > 0.0:
		return
	_supply_timer = SUPPLY_INTERVAL
	for c in _grid.machine_cells():
		if _grid.get_machine(c) != StationGrid.Machine.MEDICAL_VENDING:
			continue
		if not _grid.is_machine_on(c):
			continue
		if _power != null and not _power.is_powered(c):
			continue
		if _grid.is_worn(c):
			continue
		if _supplies >= SUPPLY_MAX_STOCK:
			continue
		_supplies += 1
		_grid.add_wear(c)


## Medical supplies in stock.
func supplies() -> int:
	return _supplies


## Take one supply for a guest or staff member sitting down at a
## medical bed. Returns false when none is in stock.
func take_supply() -> bool:
	if _supplies <= 0:
		return false
	_supplies -= 1
	return true


## One-line HUD status, e.g. "Medical supplies: 2".
func status_text() -> String:
	return "Medical supplies: %d" % _supplies
