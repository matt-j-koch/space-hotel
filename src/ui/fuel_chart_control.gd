class_name FuelChartControl
extends Control
## Fuel raw-price history chart (Matt, 2026-12-15), following
## the timetable_control pattern: a custom-draw Control fed
## plain data, no game rules.
##
## One panel, shared price axis, two layers:
##  - Back: up to 10 daily candlesticks (open/high/low/close
##    from the day's 24 hourly ticks; the current day's candle
##    is still forming). Green close >= open, red otherwise,
##    wick high-low.
##  - Front: the last 24 hourly prices as a thin line, aligned
##    to the right edge over the forming candle — the intraday
##    shape the candle hides. Older days stay candle-only.
## Current price gets a marker tag on the right axis. There
## are NO min/max labels and no band bounds anywhere (Matt):
## the axis shows price levels from the data itself, and
## players infer high/low from where candles actually go.
##
## Data shape (StationFuel.chart_data):
##   {"candles": [{"day","open","high","low","close"}, ...],
##    "hourly": [price, ...], "price": int,
##    "stock": int, "capacity": int}

const CHART_W := 420.0
const CHART_H := 190.0
const AXIS_W := 52.0  # right gutter for price labels + marker
const PAD := 8.0
const UP_COLOR := Color(0.30, 0.80, 0.42)
const DOWN_COLOR := Color(0.88, 0.32, 0.30)
const LINE_COLOR := Color(0.95, 0.85, 0.45)
const GRID_COLOR := Color(1, 1, 1, 0.10)
const TEXT_COLOR := Color(1, 1, 1, 0.70)
const BG_COLOR := Color(0.05, 0.06, 0.09, 0.92)

var _candles: Array = []
var _hourly: Array = []
var _price := 0
var _stock := 0
var _capacity := 0


func _init() -> void:
	custom_minimum_size = Vector2(CHART_W, CHART_H)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE


## Feed chart data (StationFuel.chart_data). Silent redraw.
func set_data(data: Dictionary) -> void:
	_candles = data.get("candles", [])
	_hourly = data.get("hourly", [])
	_price = int(data.get("price", 0))
	_stock = int(data.get("stock", 0))
	_capacity = int(data.get("capacity", 0))
	queue_redraw()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var plot := Rect2(PAD, PAD + 16.0, size.x - AXIS_W - PAD * 2.0, size.y - PAD * 2.0 - 30.0)
	draw_rect(Rect2(Vector2.ZERO, size), BG_COLOR)
	draw_string(font, Vector2(PAD, PAD + 11.0),
		"Fuel price history — stock %d / %d" % [_stock, _capacity],
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, TEXT_COLOR)
	if _candles.is_empty() and _hourly.is_empty():
		draw_string(font, plot.position + Vector2(4, 20), "No price history yet",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 12, TEXT_COLOR)
		return
	# Price range from the data only, padded — never the
	# hidden band bounds.
	var lo := _price
	var hi := _price
	for candle in _candles:
		lo = mini(lo, int(candle["low"]))
		hi = maxi(hi, int(candle["high"]))
	for price in _hourly:
		lo = mini(lo, int(price))
		hi = maxi(hi, int(price))
	if hi - lo < 4:
		hi += 2
		lo -= 2
	var y_for := func(price: float) -> float:
		return plot.position.y + plot.size.y * (1.0 - (price - float(lo)) / float(hi - lo))
	# Gridlines + axis labels at data-range quarters.
	for i in range(5):
		var price := lo + int(round(float(hi - lo) * float(i) / 4.0))
		var y: float = y_for.call(float(price))
		draw_line(Vector2(plot.position.x, y), Vector2(plot.position.x + plot.size.x, y), GRID_COLOR, 1.0)
		draw_string(font, Vector2(plot.position.x + plot.size.x + 6.0, y + 4.0),
			"%dcr" % price, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, TEXT_COLOR)
	# Daily candles across the plot, oldest left.
	var n := maxi(1, _candles.size())
	var slot := plot.size.x / float(n)
	var body_w := clampf(slot * 0.55, 4.0, 34.0)
	for i in _candles.size():
		var candle: Dictionary = _candles[i]
		var cx := plot.position.x + slot * (float(i) + 0.5)
		var open_p := float(candle["open"])
		var close_p := float(candle["close"])
		var color := UP_COLOR if close_p >= open_p else DOWN_COLOR
		draw_line(Vector2(cx, y_for.call(float(candle["high"]))),
			Vector2(cx, y_for.call(float(candle["low"]))), color, 1.5)
		var top: float = y_for.call(maxf(open_p, close_p))
		var bottom: float = y_for.call(minf(open_p, close_p))
		draw_rect(Rect2(cx - body_w * 0.5, top, body_w, maxf(2.0, bottom - top)), color)
		var day_text := "Day %d" % int(candle["day"])
		var ts := font.get_string_size(day_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10)
		draw_string(font, Vector2(cx - ts.x * 0.5, plot.position.y + plot.size.y + 14.0),
			day_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, TEXT_COLOR)
	# Hourly line, last 24h aligned to the right edge.
	if _hourly.size() >= 2:
		var points := PackedVector2Array()
		var span := plot.size.x / float(n)  # one day wide
		for i in _hourly.size():
			var t := float(i) / float(_hourly.size() - 1)
			var x := plot.position.x + plot.size.x - span + span * t
			points.append(Vector2(x, y_for.call(float(_hourly[i]))))
		draw_polyline(points, LINE_COLOR, 1.5, true)
	# Current price marker tag on the right axis.
	var marker_y: float = y_for.call(float(_price))
	var tag := Rect2(plot.position.x + plot.size.x + 2.0, marker_y - 9.0, AXIS_W - 4.0, 18.0)
	draw_rect(tag, UP_COLOR)
	draw_string(font, tag.position + Vector2(5.0, 13.0), "%dcr" % _price,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.05, 0.10, 0.06))
