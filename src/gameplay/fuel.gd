class_name StationFuel
extends RefCounted
## Fuel stock, the raw-price random walk, and pump geometry
## (fuel build, Matt 2026-12-15). Owned by Main, updated every
## frame like StationFood.
##
## The economy: the trader sells fuel at the current raw price
## (up to TRADER_SUPPLY units per visit, into tank capacity);
## a docked shuttle buys 1 unit at raw + MARGIN through a pump
## standing beside its tail. The margin is set in stone
## (Matt): profit comes from buying when the raw price is low,
## not from markup. A Renowned Fuel Station raises the margin
## to 10cr (built 2026-12-18; read live in sell_price).
##
## The raw price ticks every game hour (25s): a random walk of
## PRICE_STEP, soft-reflecting inside a hidden band. The band
## bounds are NEVER displayed (Matt): players learn what high
## and low look like from the price-history chart, not from a
## tooltip. History is one price per game hour from Day 1 8AM;
## the chart aggregates it into daily candlesticks (OHLC from
## the day's 24 hourly ticks, the current day still forming)
## with the last 24 hourly prices as a line over them.
##
## Pump geometry (settled with Matt): a pump serves a docked
## shuttle when it stands beside the shuttle's tail — 1 tile
## sideways and 2 tiles out from the airlock's exterior door,
## either side. The door cell is D, the outward direction
## (door minus the airlock floor anchor) is `out`, sideways is
## `side`; the two serving cells are D + out*2 + side and
## D + out*2 - side. One pump can serve two airlocks at once
## when it sits on a serving cell for both doors (Matt).
## Placement is validated against the same geometry in
## station_view.gd: a pump blueprint only lands on a serving
## cell of some exterior door, so a pump can never be built
## where it serves nothing. Tanks have no room requirement and
## may stand anywhere, Cargo Dock included.

const PRICE_MIN := 8  # hidden band floor, never displayed
const PRICE_MAX := 24  # hidden band ceiling, never displayed
const PRICE_STEP := 1  # cr per hourly tick, up or down
const PRICE_TICK_SECONDS := 25.0  # one game hour
const MARGIN := 4  # fixed sell margin over raw
const RENOWNED_MARGIN := 10  # margin under a Renowned Fuel Station (Matt, 2026-12-18)
const FILL_SECONDS := 5.0  # seconds a fill takes once a shuttle is docked
const TRADER_SUPPLY := 50  # units a trader offers per visit
const OTHER_SHUTTLE_BUY_CHANCE := 0.5  # non-trucker shuttles; truckers always buy
const TANK_CAPACITY := {
	StationGrid.Machine.FUEL_TANK: 20,
	StationGrid.Machine.LARGE_FUEL_TANK: 50,
	StationGrid.Machine.VERY_LARGE_FUEL_TANK: 100,
}
const HISTORY_DAYS := 10  # daily candles the chart shows (max tracked, Matt 2026-12-15)
const START_DAY := 1
const START_HOUR := 8  # Day 1 starts at 8AM (Main's clock)

var _grid: StationGrid = null
var _power: StationPower = null
var _rooms: RoomMap = null  # for the Renowned Fuel Station margin, read live

var _stock := 0
## Blended cost basis (Matt, 2026-12-16): total cr paid for
## the units currently in storage. Purchases add qty x raw
## price; sales and capacity clamps remove units at the
## current average (basis scales proportionally, so the
## average itself does not move); free fuel (self-replicating
## event) adds units at no cost and dilutes the average.
var _cost_basis := 0.0
var _price := 16
var _tick_timer := PRICE_TICK_SECONDS
var _day := START_DAY
var _hour := START_HOUR
## Hourly price history: one entry per game hour ticked,
## oldest first. Entry: {"day": int, "hour": int, "price": int}.
## The first entry is Day 1 8AM at the starting price, so the
## chart has a forming candle from the first frame.
var _history: Array = []


func setup(grid: StationGrid, power: StationPower, rooms: RoomMap = null) -> void:
	_grid = grid
	_power = power
	_rooms = rooms
	_price = randi_range(12, 20)
	_history = [{"day": _day, "hour": _hour, "price": _price}]


## The hourly price tick. Main calls this every unpaused frame;
## the timer freezes with the simulation while paused, like
## the clock it mirrors.
func update(delta: float) -> void:
	_tick_timer -= delta
	while _tick_timer <= 0.0:
		_tick_timer += PRICE_TICK_SECONDS
		_tick_price()


## One hourly step of the random walk: +/- PRICE_STEP, soft-
## reflecting at the hidden band edges (a step that would leave
## the band steps back inward instead), so the price trends
## and mean-reverts without ever announcing its bounds.
func _tick_price() -> void:
	var step := PRICE_STEP if randf() < 0.5 else -PRICE_STEP
	_price = reflected_price(_price, step)
	_hour += 1
	if _hour >= 24:
		_hour = 0
		_day += 1
	_history.append({"day": _day, "hour": _hour, "price": _price})
	# Keep a little over the chart window: HISTORY_DAYS daily
	# candles plus the last 24 hourly prices; older pruned.
	while _history.size() > (HISTORY_DAYS + 1) * 24:
		_history.remove_at(0)


## The walk's reflection rule, pure so the sim can mirror it:
## next = price + step, mirrored back inside [PRICE_MIN,
## PRICE_MAX] when it would leave the band.
static func reflected_price(price: int, step: int) -> int:
	var next := price + step
	if next > PRICE_MAX:
		next = PRICE_MAX - (next - PRICE_MAX)
	elif next < PRICE_MIN:
		next = PRICE_MIN + (PRICE_MIN - next)
	return clampi(next, PRICE_MIN, PRICE_MAX)


## Current raw price (trader buy price, chart marker).
func raw_price() -> int:
	return _price


## Current sell price to a shuttle: raw + fixed margin,
## shown in the top bar and trader shop. A Renowned Fuel
## Station raises the margin to RENOWNED_MARGIN, read live
## so losing the room drops it at once.
func sell_price() -> int:
	var margin := RENOWNED_MARGIN if _rooms != null and _rooms.has_renowned("Fuel Station") else MARGIN
	return _price + margin


## Price shock event: the raw price moves `amount` cr in a
## random direction, clamped inside the hidden band (bounds
## still never displayed). The current history entry's price
## moves with it, so the chart candle/line shows the shock at
## once instead of waiting for the next hourly tick. Returns
## the signed move actually applied (smaller at a band edge).
func apply_price_shock(amount: int) -> int:
	var direction := 1 if randf() < 0.5 else -1
	var old := _price
	_price = clampi(_price + direction * amount, PRICE_MIN, PRICE_MAX)
	if not _history.is_empty():
		_history[_history.size() - 1]["price"] = _price
	return _price - old


## Anchor cells of every built fuel tank (any size), for the
## self-replicating fuel event's random pick.
func tank_anchors() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if _grid == null:
		return out
	for c in _grid.machine_cells():
		var cell: Vector2i = c
		if _grid.machine_anchor(cell) != cell:
			continue
		if StationGrid.is_fuel_tank(_grid.get_machine(cell)):
			out.append(cell)
	return out


## Capacity of the one tank anchored at `anchor` (0 if none).
func tank_capacity_at(anchor: Vector2i) -> int:
	if _grid == null:
		return 0
	return int(TANK_CAPACITY.get(_grid.get_machine(anchor), 0))


## Units in stock / total tank capacity. Capacity is the sum
## over built tanks, counted once per anchor. A tank is
## passive storage: off, unpowered or (never) worn, it still
## holds fuel — erasing it is what loses capacity, and stock
## above the new capacity is clamped away on the next read
## through stock() callers (see clamp_stock).
func stock() -> int:
	return _stock


func capacity() -> int:
	if _grid == null:
		return 0
	var total := 0
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue
		total += int(TANK_CAPACITY.get(_grid.get_machine(c), 0))
	return total


## Blended average cost per stored unit, rounded to the
## nearest whole cr (Matt). -1 when storage is empty: there
## is no average to show, and the UI reads a dash.
func average_cost() -> int:
	if _stock <= 0:
		return -1
	return int(roundf(_cost_basis / float(_stock)))


## Drop stock that no longer fits (a tank was erased). Main
## calls this before sales/buys so the numbers never lie.
## Lost units leave at the current average: the basis scales
## with the stock, so clamping never moves the average.
func clamp_stock() -> void:
	var cap := capacity()
	if _stock > cap:
		_cost_basis *= float(cap) / float(_stock) if _stock > 0 else 0.0
		_stock = cap


## Add fuel, clamped to capacity. Returns units added.
## `unit_cost` is what each added unit was bought for (the
## trader raw price); free fuel passes 0 and dilutes the
## blended average.
func add_stock(units: int, unit_cost: int = 0) -> int:
	clamp_stock()
	var added := mini(units, capacity() - _stock)
	if added <= 0:
		return 0
	_stock += added
	_cost_basis += float(added * unit_cost)
	return added


## Take 1 unit for a shuttle fill. False when out of stock.
## The unit leaves at the current average cost, so a sale
## never moves the blended average of what remains.
func take_unit() -> bool:
	clamp_stock()
	if _stock <= 0:
		return false
	_cost_basis *= float(_stock - 1) / float(_stock)
	_stock -= 1
	if _stock == 0:
		_cost_basis = 0.0
	return true


## The two cells a pump can serve `door` from: 1 sideways,
## 2 out, either side (see the geometry note at the top).
## `anchor` is a floor cell of the airlock room next to the
## door, so door - anchor points out into space.
static func pump_spots_for_door(door: Vector2i, anchor: Vector2i) -> Array[Vector2i]:
	var out := door - anchor
	if out == Vector2i.ZERO:
		return []
	var side := Vector2i(-out.y, out.x)
	return [door + out * 2 + side, door + out * 2 - side]


## True when a pump on `pump_cell` serves a shuttle docked at
## `door` (anchor as above).
static func pump_serves_door(pump_cell: Vector2i, door: Vector2i, anchor: Vector2i) -> bool:
	return pump_spots_for_door(door, anchor).has(pump_cell)


## A working pump serving this door, or (-1,-1): built, on,
## powered, not worn, standing on a serving cell. One pump
## serving two airlocks answers for both doors.
func serving_pump(door: Vector2i, anchor: Vector2i) -> Vector2i:
	if _grid == null:
		return Vector2i(-1, -1)
	for spot in pump_spots_for_door(door, anchor):
		if _grid.get_machine(spot) != StationGrid.Machine.FUEL_PUMP:
			continue
		if not _grid.is_machine_on(spot):
			continue
		if _power != null and not _power.is_powered(spot):
			continue
		if _grid.is_worn(spot):
			continue
		return spot
	return Vector2i(-1, -1)


## Daily candlesticks for the chart, oldest first, at most
## HISTORY_DAYS: {"day", "open", "high", "low", "close"} from
## each day's hourly ticks. The current day's candle is still
## forming — its close is the latest tick.
func daily_candles() -> Array:
	var by_day := {}
	var days: Array[int] = []
	for entry in _history:
		var d: int = entry["day"]
		var price: int = entry["price"]
		if not by_day.has(d):
			by_day[d] = {"day": d, "open": price, "high": price, "low": price, "close": price}
			days.append(d)
		var candle: Dictionary = by_day[d]
		candle["high"] = maxi(int(candle["high"]), price)
		candle["low"] = mini(int(candle["low"]), price)
		candle["close"] = price
	var out: Array = []
	for d in days:
		out.append(by_day[d])
	while out.size() > HISTORY_DAYS:
		out.remove_at(0)
	return out


## The last 24 hourly prices, oldest first: the chart's front
## line, aligned to the right edge over the forming candle.
func hourly_prices() -> Array[int]:
	var out: Array[int] = []
	var start := maxi(0, _history.size() - 24)
	for i in range(start, _history.size()):
		out.append(int(_history[i]["price"]))
	return out


## Everything the chart control needs in one read.
func chart_data() -> Dictionary:
	return {
		"candles": daily_candles(),
		"hourly": hourly_prices(),
		"price": _price,
		"stock": _stock,
		"capacity": capacity(),
		"avg_cost": average_cost(),
	}
