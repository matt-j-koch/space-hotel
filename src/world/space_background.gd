extends Node2D
## Starfield background: the space behind the station.
##
## The scene root is a CanvasLayer at layer -1, so this draws
## behind the station view (default canvas layer 0) and the UI
## (layer 10), and it is fixed to the screen, not the camera:
## panning and zooming never move it. The stars drift slowly in
## one uniform direction, which reads as the station moving
## through space.
##
## Parallax: three layers share that one direction, but the near
## layer drifts twice as fast as the mid layer and the far layer
## at less than half speed, and the near stars are bigger and
## brighter. The far layer is the most numerous and the dimmest,
## so depth reads without the sky getting busy.
##
## Comets: every 20-50s one crosses the screen, fast (350-550
## px/s) and in its own random direction — never the stars'
## uniform drift — with a fading tail. One at a time, and it
## keeps flying while paused, like the stars.
##
## Star positions are generated once from a fixed seed, so the
## pattern is the same every run, and stored normalised (0..1)
## and scaled to the current viewport, so the density holds at
## any window size. The background colour matches
## StationView.SPACE_COLOR exactly, so the station's own space
## fill and this scene blend with no visible seam.
##
## It keeps drifting while paused (it inherits Main's
## PROCESS_MODE_ALWAYS, like the view and the camera) — the
## drift is ambient, not part of the simulation.

const DRIFT_DIRECTION := Vector2(-1.0, 0.3)  # uniform drift: left and slightly down
const DRIFT_SPEED := 8.0  # px/s on screen — slow on purpose
const SEED := 20261130
const SPACE_COLOR := Color("0b0e14")  # must match StationView.SPACE_COLOR

# Parallax layers, far to near: how many stars, how fast they
# drift (x DRIFT_SPEED), how big, and how bright. Counts sum to
# 240, the old single-layer total, so the sky stays as dense.
const LAYER_COUNTS := [140, 70, 30]
const LAYER_SPEEDS := [0.4, 1.0, 2.0]
const LAYER_R_MIN := [0.8, 1.0, 1.8]
const LAYER_R_MAX := [1.4, 2.0, 2.8]
const LAYER_A_MIN := [0.30, 0.35, 0.60]
const LAYER_A_MAX := [0.60, 1.0, 1.0]

# Comets: one at a time, a new one 20-50s after the last left
# (the first arrives 6-18s in, so a fresh run shows one soon).
# Speed is 40-70x the star drift, and the tail is 90-160 px.
const COMET_MIN_INTERVAL := 20.0
const COMET_MAX_INTERVAL := 50.0
const COMET_FIRST_MIN := 6.0
const COMET_FIRST_MAX := 18.0
const COMET_SPEED_MIN := 350.0
const COMET_SPEED_MAX := 550.0
const COMET_TAIL_MIN := 90.0
const COMET_TAIL_MAX := 160.0
const COMET_MARGIN := 200.0  # spawn/despawn distance past the viewport edge
const COMET_TAIL_DOTS := 8

var _stars: Array = []  # {"pos": Vector2 (0..1), "r": float, "color": Color, "layer": int}
var _drift_dir := Vector2.LEFT
var _drifts: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
var _comet_rng := RandomNumberGenerator.new()
var _comet_timer := 0.0
var _comet: Dictionary = {}  # empty when none is crossing: {"pos", "dir", "speed", "tail"}


func _ready() -> void:
	_drift_dir = DRIFT_DIRECTION.normalized()
	_comet_rng.randomize()
	_comet_timer = _comet_rng.randf_range(COMET_FIRST_MIN, COMET_FIRST_MAX)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	for layer in LAYER_COUNTS.size():
		var count: int = LAYER_COUNTS[layer]
		var r_min: float = LAYER_R_MIN[layer]
		var r_max: float = LAYER_R_MAX[layer]
		var a_min: float = LAYER_A_MIN[layer]
		var a_max: float = LAYER_A_MAX[layer]
		for _i in count:
			var tint := Color(1, 1, 1)
			var roll := rng.randf()
			if roll < 0.2:
				tint = Color(0.75, 0.85, 1.0)  # pale blue
			elif roll < 0.3:
				tint = Color(1.0, 0.9, 0.75)  # warm white
			tint.a = rng.randf_range(a_min, a_max)
			_stars.append({
				"pos": Vector2(rng.randf(), rng.randf()),
				"r": rng.randf_range(r_min, r_max),
				"color": tint,
				"layer": layer,
			})


func _process(delta: float) -> void:
	delta /= Engine.time_scale  # backdrop drifts in real time, not game speed
	for layer in LAYER_COUNTS.size():
		var speed: float = LAYER_SPEEDS[layer]
		_drifts[layer] = _drifts[layer] + _drift_dir * DRIFT_SPEED * speed * delta
	_update_comet(delta)
	queue_redraw()


func _update_comet(delta: float) -> void:
	if _comet.is_empty():
		_comet_timer -= delta
		if _comet_timer <= 0.0:
			_spawn_comet()
		return
	var pos: Vector2 = _comet["pos"]
	var heading: Vector2 = _comet["dir"]
	var speed: float = _comet["speed"]
	pos += heading * speed * delta
	_comet["pos"] = pos
	# Despawn once the head is past the far edge by the margin
	# plus the tail, so the whole tail has left the screen too.
	var vp := get_viewport_rect().size
	var tail: float = _comet["tail"]
	if pos.x < -COMET_MARGIN - tail or pos.x > vp.x + COMET_MARGIN + tail or pos.y < -COMET_MARGIN - tail or pos.y > vp.y + COMET_MARGIN + tail:
		_comet = {}
		_comet_timer = _comet_rng.randf_range(COMET_MIN_INTERVAL, COMET_MAX_INTERVAL)


func _spawn_comet() -> void:
	var vp := get_viewport_rect().size
	# Entry on a random edge, aimed at a random point inside the
	# viewport: the direction is random every time and never the
	# stars' uniform drift, and the comet always crosses the
	# screen instead of clipping a corner or leaving at once.
	var edge := _comet_rng.randi_range(0, 3)
	var entry := Vector2.ZERO
	if edge == 0:  # left
		entry = Vector2(-COMET_MARGIN, _comet_rng.randf_range(0.0, vp.y))
	elif edge == 1:  # right
		entry = Vector2(vp.x + COMET_MARGIN, _comet_rng.randf_range(0.0, vp.y))
	elif edge == 2:  # top
		entry = Vector2(_comet_rng.randf_range(0.0, vp.x), -COMET_MARGIN)
	else:  # bottom
		entry = Vector2(_comet_rng.randf_range(0.0, vp.x), vp.y + COMET_MARGIN)
	var target := Vector2(_comet_rng.randf_range(0.0, vp.x), _comet_rng.randf_range(0.0, vp.y))
	_comet = {
		"pos": entry,
		"dir": (target - entry).normalized(),
		"speed": _comet_rng.randf_range(COMET_SPEED_MIN, COMET_SPEED_MAX),
		"tail": _comet_rng.randf_range(COMET_TAIL_MIN, COMET_TAIL_MAX),
	}


func _draw() -> void:
	var vp := get_viewport_rect().size
	# A small margin over the viewport so no edge of the window
	# ever shows the engine clear colour behind this layer.
	draw_rect(Rect2(Vector2(-4, -4), vp + Vector2(8, 8)), SPACE_COLOR)
	for star in _stars:
		var spos: Vector2 = star["pos"]
		var sr: float = star["r"]
		var scol: Color = star["color"]
		var layer: int = star["layer"]
		var d: Vector2 = _drifts[layer]
		var p := Vector2(
			fposmod(spos.x * vp.x + d.x, vp.x),
			fposmod(spos.y * vp.y + d.y, vp.y))
		draw_circle(p, sr, scol)
	_draw_comet()


func _draw_comet() -> void:
	if _comet.is_empty():
		return
	var pos: Vector2 = _comet["pos"]
	var heading: Vector2 = _comet["dir"]
	var tail: float = _comet["tail"]
	# Tail: fading dots shrinking back along the flight path, so
	# the comet reads as moving even in a still screenshot.
	var tail_color := Color(0.75, 0.85, 1.0)
	for i in COMET_TAIL_DOTS:
		var t := float(i + 1) / float(COMET_TAIL_DOTS)
		var c := tail_color
		c.a = 0.7 * (1.0 - t)
		draw_circle(pos - heading * tail * t, lerpf(2.2, 0.4, t), c)
	# Head: a bright core with a soft halo.
	draw_circle(pos, 4.5, Color(0.75, 0.85, 1.0, 0.25))
	draw_circle(pos, 2.2, Color(1.0, 1.0, 1.0))
