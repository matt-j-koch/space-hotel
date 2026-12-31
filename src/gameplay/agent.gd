class_name Agent
extends Node2D
## Shared machinery for the two agents that walk the station:
## guests and staff. Both need the same needs, facility search,
## seats, claims, pathfinding, games, doors, and drawing; what
## differs is walkability (guests need air, staff wear EVA suits),
## pricing (guests pay from a wallet, staff charge the station),
## and decision-making (guests decide by need, staff by job).
##
## The State enum and the `state` var deliberately stay in the
## subclasses: Guest and Staff have different states, so Agent
## never references State. Anything that needs a state (is_alive,
## take_damage, _die, _process) lives in the subclasses.
##
## Override points (virtual methods, documented where defined):
## agent_id, _nav_key, _is_nav_walkable, _after_nav_rebuild,
## _seat_is_breathable, _path_color, _arrive, _validate_path,
## _move_speed. Staff overrides _update_doors_for_cell to open
## staff doors too and _move_speed for the suited half speed.
## The shared nav registry below also serves Cat/Rat/Raider, which
## do not extend Agent: one registry, one walkability predicate
## per class (nav_walkable_for), one invalidation rule.

signal status_changed
## Emitted when a jukebox use completes: Main starts (or refreshes)
## a 60s room-wide recreation trickle for the room containing the
## jukebox anchor. The anchor cell is the key, not the room id.
signal jukebox_played(cell: Vector2i)

## Speech-bubble overlay for proximity chats (Matt, 2026-12-22).
## A child CanvasItem at z_index 100, so bubble+glyph render over
## agents and machines; drawn straight (Color.WHITE, no light
## tint, no outcome tint). The host Agent decides the glyph.
class ChatBubble extends Node2D:
	var host = null  # the Agent whose chat this draws; untyped, validity-checked in _draw
	func _draw() -> void:
		if host != null and is_instance_valid(host):
			host._draw_chat_bubble(self)

## Floating feedback pops (Matt, 2026-12-28): plus/minus glyph
## beside a credits/reputation icon, no numbers, rising and
## fading over the agent. Same z band as chat bubbles.
class PopOverlay extends Node2D:
	var host = null
	# BOARDING_POPS_DETACH (Matt, 2026-12-30): entries handed over
	# when the host is about to be freed (a guest boarding), so the
	# pops finish their full POP_DURATION at the airlock instead of
	# vanishing with the guest. Empty while attached to a live host.
	var detached_entries: Array = []
	func _process(delta: float) -> void:
		if detached_entries.is_empty():
			return
		# Real time, same rule as Agent._tick_pops.
		var real_delta: float = delta / maxf(Engine.time_scale, 0.001)
		for i in range(detached_entries.size() - 1, -1, -1):
			var entry: Dictionary = detached_entries[i]
			entry["timer"] = float(entry["timer"]) - real_delta
			entry["age"] = float(entry.get("age", 0.0)) + real_delta
			if float(entry["timer"]) <= 0.0:
				detached_entries.remove_at(i)
		if detached_entries.is_empty():
			queue_free()
		else:
			queue_redraw()
	func _draw() -> void:
		if host != null and is_instance_valid(host):
			host._draw_pops(self)
		elif not detached_entries.is_empty():
			Agent._draw_pop_entries(self, detached_entries)

const POP_DURATION := 1.2  # seconds a floating pop lives, rising and fading (Matt, 2026-12-28)
const POP_RISE := 24.0  # px risen over POP_DURATION
const POP_CAP := 3  # concurrent pops per agent; same kind+sign merges (refreshes) instead of stacking
const POP_PLUS_TEXTURE: Texture2D = preload("res://assets/icons/floating_plus.png")
const POP_MINUS_TEXTURE: Texture2D = preload("res://assets/icons/floating_minus.png")
const POP_CREDITS_TEXTURE: Texture2D = preload("res://assets/icons/credits.png")
const POP_REPUTATION_TEXTURE: Texture2D = preload("res://assets/icons/reputation.png")

const TILE_SIZE := 32  # must match StationView.TILE_SIZE
const SPEED := 128.0  # px/sec, 4 tiles/sec at TILE_SIZE 32; move_toward is per-second, so diagonal steps (sqrt(2) tiles) take sqrt(2) times as long at the same ground speed
const FACING_HYSTERESIS := 1.25  # _update_facing: vertical decides facing only when it exceeds the horizontal component by this factor
const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
const NONE_CELL := Vector2i(-1, -1)
const STANDING_CLAIM_RETRY := 1.0  # seconds between step-aside searches when a stationary agent's tile is claimed by someone else and no neighbouring tile is free yet
const MELEE_REPATH_INTERVAL := 0.25  # seconds between melee approach repaths when the target has moved
const MELEE_APPROACH := 0  # _melee_approach: still closing (or anchoring), no attack yet
const MELEE_IN_RANGE := 1  # _melee_approach: adjacent, caller may attack
const MELEE_UNREACHABLE := 2  # _melee_approach: no claimable adjacent tile reachable, caller ends the bout
const SHOUT_DURATION := 2.0  # seconds a shout (say) bubble stays up; thought is inspector/People only (Matt, 2026-12-21); shouts render as bubble+glyph, no text (Matt, 2026-12-23)
const SHOUT_COOLDOWN := 12.0  # seconds before the same agent may repeat the same shout text, so a rat in the room or a long flee does not spam it
const RAIDERS_SHOUT_CAP := 2  # at most this many agents shout "Raiders!" at once, station-wide, so the crew does not chorus it
const NAME_LABEL_FONT_SIZE := 11  # first-name label under the sprite (Matt, 2026-12-23); world-space like the room labels, so it scales with zoom
const NAME_LABEL_BASELINE_Y := 26.0  # baseline below agent centre: sprite bottom is +16, so the text sits just under the feet
## Darkness effects (Matt, 2026-12-23): fixture brightness at the
## agent's cell (machine glow excluded, same source as the guest
## dark-room malus) slows work, movement and shooting. Curves
## are static so Raider (not an Agent) shares them.
const DARK_WORK_FULL := 0.5  # brightness at/above which work is unpenalised
const DARK_WORK_AT_THRESHOLD := 1.25  # job-time multiplier at the 0.15 dark threshold
const DARK_WORK_AT_ZERO := 1.6  # job-time multiplier in pitch black
const DARK_MOVE_FULL := 0.3  # brightness at/above which movement is unpenalised
const DARK_MOVE_AT_ZERO := 0.7  # speed multiplier in pitch black
const DARK_HIT_AT_THRESHOLD := 0.15  # hit-chance penalty at the 0.15 dark threshold
const DARK_HIT_AT_ZERO := 0.25  # hit-chance penalty in pitch black
static var fixture_brightness_source: Callable  # StationView.fixture_brightness_at, set by Main; invalid means lit (no penalties)

static func dark_work_multiplier_for(brightness: float) -> float:
	if brightness >= DARK_WORK_FULL:
		return 1.0
	if brightness >= StationGrid.DARK_BRIGHTNESS_THRESHOLD:
		var t: float = (DARK_WORK_FULL - brightness) / (DARK_WORK_FULL - StationGrid.DARK_BRIGHTNESS_THRESHOLD)
		return lerpf(1.0, DARK_WORK_AT_THRESHOLD, t)
	var t2: float = clampf(brightness / StationGrid.DARK_BRIGHTNESS_THRESHOLD, 0.0, 1.0)
	return lerpf(DARK_WORK_AT_ZERO, DARK_WORK_AT_THRESHOLD, t2)

static func dark_move_multiplier_for(brightness: float) -> float:
	if brightness >= DARK_MOVE_FULL:
		return 1.0
	var t: float = clampf(brightness / DARK_MOVE_FULL, 0.0, 1.0)
	return lerpf(DARK_MOVE_AT_ZERO, 1.0, t)

static func dark_hit_penalty_for(brightness: float) -> float:
	if brightness >= StationGrid.DARK_BRIGHTNESS_THRESHOLD:
		return 0.0
	var t: float = clampf(brightness / StationGrid.DARK_BRIGHTNESS_THRESHOLD, 0.0, 1.0)
	return lerpf(DARK_HIT_AT_ZERO, DARK_HIT_AT_THRESHOLD, t)

## Fixture brightness at this agent's cell; 1.0 (lit) when no
## source is wired, so tests and headless runs see no penalties.
func fixture_brightness() -> float:
	if not fixture_brightness_source.is_valid():
		return 1.0
	return float(fixture_brightness_source.call(_current_cell))

func dark_hit_penalty() -> float:
	return dark_hit_penalty_for(fixture_brightness())
## Proximity chats (Matt, 2026-12-22): RimWorld-style overlay
## conversations. Nobody stops: an eligible guest/staff member
## rolls every CHAT_ROLL_INTERVAL, and on success chats with the
## nearest eligible partner within CHAT_RANGE_TILES in the same
## room for CHAT_MIN_TIME..CHAT_MAX_TIME, speakers alternating,
## then an outcome glyph shows for CHAT_OUTCOME_TIME. Numbers
## are Skipper's picks, flagged for Matt: 0.22 per 2s roll per
## agent, 15s personal cooldown, 25s same-pair cooldown
## (Matt, 2026-12-30: 60s allowed one chat per short visit and
## stalled faction-feud escalation; 25s lets a pair chat 2-3
## times in a Gambler visit).
const CHAT_ROLL_INTERVAL := 2.0
const CHAT_CHANCE := 0.22
const CHAT_RANGE_TILES := 3  # Chebyshev tiles, same room
const CHAT_CANCEL_TILES := 4  # drift further apart than this mid-chat and it fizzles
const CHAT_MIN_TIME := 3.5
const CHAT_MAX_TIME := 5.5
const CHAT_SPEAKER_SWAP := 1.4  # seconds per speaker turn; initiator speaks first
const CHAT_OUTCOME_TIME := 1.6
const CHAT_PERSONAL_COOLDOWN := 15.0
const CHAT_PAIR_COOLDOWN := 25.0  # CHAT_PAIR_COOLDOWN_25
const CHAT_CANCEL_RETRY := 3.0  # personal hold after a fizzled chat, so passing agents do not re-roll at once
const CHAT_BUBBLE_Z := 100  # over agents and machines (both z 0)
const CHAT_BUBBLE_OFFSET := Vector2(16, -24)  # bubble centre: half a tile right, 24px up (Matt, 2026-12-22 screenshot tweak); flips to -16 near the right screen edge
const CHAT_BUBBLE_TEXTURE: Texture2D = preload("res://assets/icons/speech_bubble.png")
const CHAT_GLYPHS := {
	"neutral": preload("res://assets/icons/chat_neutral.png"),
	"heart": preload("res://assets/icons/chat_heart.png"),
	"angry": preload("res://assets/icons/chat_angry.png"),
	"funny": preload("res://assets/icons/chat_funny.png"),
	"x": preload("res://assets/icons/chat_x.png"),
	"exclamation": preload("res://assets/icons/chat_exclamation.png"),
	"question": preload("res://assets/icons/chat_question.png"),
	"star": preload("res://assets/icons/chat_star.png"),
	"food": preload("res://assets/icons/chat_food.png"),
	"drink": preload("res://assets/icons/chat_drink.png"),
	"game": preload("res://assets/icons/chat_game.png"),
	"money": preload("res://assets/icons/chat_money.png"),
	"cat": preload("res://assets/icons/chat_cat.png"),
	"skull": preload("res://assets/icons/chat_skull.png"),
	"rat": preload("res://assets/icons/speech_rat.png"),
}
## Shout text -> bubble glyph (Matt, 2026-12-23): say() keeps its
## text API for cooldowns/caps, but overhead is bubble+glyph only.
const SHOUT_GLYPHS := {
	"Rat!": "rat",
	"Let's fight!": "angry",
	"Get down!": "exclamation",
	"Thief!": "exclamation",
	"No way!": "x",
	"I'm leaving!": "angry",
	"Raiders!": "exclamation",
	"No air!": "skull",
	"Help! No air!": "skull",
	"Help! Starving!": "skull",
	"Enough!": "angry",
	"Get out!": "angry",
	"Ow! Mousetrap!": "angry",  # glyph only overhead, never words (Matt, 2026-12-27)
}

## Need decay is piecewise, RimWorld-style (Matt, 2026-12-09):
## fast when the need is high, slower when it is low, so a need
## lands softly instead of crashing to zero. Rates are RimWorld's
## exact rates from the game-time columns (NOT ticks): a RimWorld
## day is 24 game hours and ours is too (600s), so 1 game hour is
## 25s here. Hunger: Fed 100-25% at 6.67/hr, Hungry 25-12.5% at
## 3.33/hr, Ravenously 12.5-0% at 1.67/hr. Rest: Rested 100-28%
## at 3.96/hr, Drowsy 28-14% at 2.77/hr, Tired 14-0% at 1.19/hr
## (the tiny Exhausted 1-0% band is folded into Tired). Recreation:
## above 30% at 2.5/hr, 15-30% at 1.75/hr, below 15% at 1.0/hr.
## 100% -> 0% takes 0.94 days (hunger), 1.46 days (rest), 2.15
## days (recreation). With the standard fills (kitchen 35,
## holovision/liquor 35) the rhythm is ~4.6x eat / 1.7x play per
## day; a bed sleep fills rest to full over 6-8 game hours
## (see BED_SLEEP_REFILL_RATE), so sleep is a once-a-night
## purchase, not a 2.7x/day nap. The seek thresholds (35/45/50/65, see
## guest.gd) sit in the top band for every need, so a guest who
## can fill a need always decays at the top rate while seeking;
## the slow bands only matter for a guest who cannot fill.
const HUNGER_DECAY_FED := 0.2667
const HUNGER_DECAY_HUNGRY := 0.1333
const HUNGER_DECAY_RAVENOUS := 0.0667
const REST_DECAY_RESTED := 0.1583
const REST_DECAY_DROWSY := 0.1108
const REST_DECAY_TIRED := 0.0475
const FUN_DECAY_HIGH := 0.10
const FUN_DECAY_MID := 0.07
const FUN_DECAY_LOW := 0.04


static func hunger_decay_rate(value: float) -> float:
	if value > 25.0:
		return HUNGER_DECAY_FED
	if value > 12.5:
		return HUNGER_DECAY_HUNGRY
	return HUNGER_DECAY_RAVENOUS


static func rest_decay_rate(value: float) -> float:
	if value > 28.0:
		return REST_DECAY_RESTED
	if value > 14.0:
		return REST_DECAY_DROWSY
	return REST_DECAY_TIRED


static func fun_decay_rate(value: float) -> float:
	if value > 30.0:
		return FUN_DECAY_HIGH
	if value > 15.0:
		return FUN_DECAY_MID
	return FUN_DECAY_LOW
const REFILL_RATE := 25.0  # need points per second while using a facility, except rest and health
const CREW_BUNK_REFILL_RATE := 8.0  # a crew bunk outside a sleep block is a fast staff catnap: +25 rest in ~3.1s. Inside a scheduled sleep block the same bunk is a full night (see _scheduled_sleep): fill to full at BED_SLEEP_REFILL_RATE, like a guest bed (phase 3 step 6, 2026-12-14)
## A guest bed (single or double) is a full night's sleep
## (Matt, 2026-12-13): rest refills to full at 0.45/s. The maths:
## a Lodger arrives at rest 10-30, so filling to 100 restores
## 70-90 points and takes 156-200s = 6.2-8.0 game hours at
## 25s/game-hour; an Overnight traveller arriving at 20-50
## sleeps 111-178s. The machine determines the duration, so
## staff or the trader sleeping in a guest bed also sleep long.
## A crew bunk is context-dependent since staff schedules
## (phase 3 step 6): a catnap outside a sleep block stays the
## fast staff option, but a bunk claimed inside a sleep block
## sleeps at this same bed rate to full (see _scheduled_sleep).
const BED_SLEEP_REFILL_RATE := 0.45
## Need fill per use, in need points (Matt, 2026-12-09): every use
## used to refill its need bar to full, so a vending snack and a
## gourmet meal were equally filling. Now each option restores a
## fixed amount instead — except a guest bed, which fills rest
## to full over a night's sleep (FILL_BED/FILL_DOUBLE_BED are
## 100, so the use target clamps to full). The "standard" option
## for hunger/recreation is set to the per-day rhythm (kitchen
## 35, holovision/liquor 35); cheaper options restore less, so
## the agent comes back sooner, and premium ones restore more.
const FILL_VENDING_MEAL := 20.0
const FILL_KITCHEN_MEAL := 35.0
const FILL_GOURMET_MEAL := 50.0
const FILL_CREW_BUNK := 25.0
const FILL_BED := 100.0  # fill to full: a night's sleep, not a +35 nap
const FILL_DOUBLE_BED := 100.0  # fill to full, like a single bed
const FILL_TELESCOPE := 15.0
const FILL_HOLO_CHESS := 20.0
const FILL_SABACC := 30.0
const FILL_HOLOVISION := 35.0
const FILL_JUKEBOX := 20.0
const FILL_BEER := 15.0
const FILL_WINE := 25.0
const FILL_LIQUOR := 35.0
const FILL_REC_CONSOLE := 25.0
const HEALTH_SEEK_THRESHOLD := 90.0  # below this health, a medical bed outranks every need
const HEALTH_REFILL_RATE := 8.0 / 3.0  # healing is slow: about 2.7 HP/s, unchanged by the long-sleep rework
const DISTANCE_COST := 1.5  # score lost per tile of path
const DEDICATED_SCORE_BONUS := 10.0  # facility score bonus for a dedicated room
const WINDOW_FUN_PER_WINDOW := 0.5
const WINDOW_FUN_MAX := 2.0
## Hygiene: toilets and showers are usable machines granting a
## non-need satisfaction boost, sought when content (see
## _try_hygiene). A 10% chance when wandering, capped per day
## (shower 1/day, toilet 3/day), reset at midnight by Main
## (reset_hygiene_counts). A shower takes 20s, a toilet 8s.
const HYGIENE_CHANCE := 0.10
const SHOWER_USE_TIME := 20.0
const TOILET_USE_TIME := 8.0
const SHOWER_CAP_PER_DAY := 1
const TOILET_CAP_PER_DAY := 3
## Coffee (Matt, 2026-12-26): a free hygiene-style use, 4s, then
## a 60s buff: +15% movement, rest decay deferred as debt that
## lands over ~5s at expiry. Consequences of low rest (guest
## satisfaction drain, staff collapse, work-speed penalty) pause
## while buffed and while the debt lands; satisfaction is never
## retroactively charged. Sleeping before expiry forgives debt.
const COFFEE_USE_TIME := 4.0
const COFFEE_BUFF_TIME := 60.0
const COFFEE_DEBT_LAND_TIME := 5.0
const COFFEE_SPEED_MULT := 1.15
const COFFEE_CHANCE := 0.15
const COFFEE_CHANCE_TIRED := 0.40
const COFFEE_TIRED_REST := 50.0

var rest := 100.0
var hunger := 100.0
var recreation := 100.0
var health := 100.0
var thought := ""  # activity/state line: inspector and People tab only, never drawn overhead (Matt, 2026-12-21)
var shout := ""  # brief speech drawn overhead while _shout_timer runs (say); empty most of the time
var _shout_timer := 0.0  # seconds left on the current shout; 0 = nothing overhead
var _shout_cooldowns := {}  # shout text -> seconds until this agent may repeat it (SHOUT_COOLDOWN)
var _chat_partner = null  # Agent being chatted with, or null; untyped so a freed partner is validity-checked before any typed use
var _chat_initiator := false  # this side rolled the chat and owns finishing it
var _chat_speaker := false  # this side's bubble shows right now (turns alternate)
var _chat_timer := 0.0  # seconds spent in the current chat
var _chat_duration := 0.0  # rolled length of the current chat
var _chat_glyph := "neutral"  # topic glyph shown during the chat
var _chat_outcome_glyph := ""  # outcome glyph shown briefly after; empty = none
var _chat_outcome_timer := 0.0
var _chat_roll_timer := 1.0
var _opinion_brawl_timer := 1.0  # seconds until the next opinion-brawl encounter roll  # seconds until the next initiation roll
var _chat_cooldown := 0.0  # personal seconds until this agent may chat again
var _chat_pair_cooldowns := {}  # partner instance id -> seconds until this pair may chat again
var _pops: Array = []  # floating pops: {kind: String, positive: bool, timer: float}
var _pop_overlay: Node2D = null
var _chat_bubble: Node2D = null  # ChatBubble child, created lazily by _tick_chat
var agent_name := "":  # display name ("Mara Voss"), assigned by Main at spawn; empty in tests. Setter redraws so a name assigned after the first draw (applicant, adopted bot) still labels at once
	set(value):
		agent_name = value
		queue_redraw()

var _grid: StationGrid
var _rooms: RoomMap
var _reservations: PoiReservations
var _astar := AStarGrid2D.new()
# Shared nav (Matt, 2026-12-23; invalidation reworked 2026-12-25):
# one AStarGrid2D per walkability class instead of per agent —
# guest+trader, staff, staff_suited, cat, rat, raider. Entry:
# {astar, built, frame, components, comp_dirty, epoch, key, grid_id}.
# ALL_CLASS_NAV_REFRESH: a cell change refreshes EVERY built class
# incrementally (refresh_shared_nav_cells); it never marks another
# class stale. The old shared epoch did the opposite — a door
# toggle refreshed the toggling agent's class and force-rebuilt
# every other class's whole 40,000-cell grid (plus component
# rescan) on its next path, and an empty machines_changed([]) from
# a machine power toggle triggered the same cascade with zero
# changed cells. The epoch now means only "structural": it bumps
# on a room-partition change (rooms_changed, via Main) or a
# breathability flip, and only the air-reading classes
# (NAV_AIR_KEYS) go stale under it — staff/suited read no rooms or
# air, so they are never epoch-stale. A stale air class full-
# rebuilds once, on its rooms_changed handler or its next
# path/spawn, whichever comes first.
static var _shared_navs := {}  # "grid_id:key" -> entry Dictionary
static var _nav_structural_epochs := {}  # grid instance id -> structural change counter (partition / breathability only)
static var _nav_breath_sigs := {}  # grid instance id -> last breathability signature seen
static var _nav_refresh_marks := {}  # grid instance id -> [frame, signature] of the last applied cell refresh (emission dedup)
const NAV_AIR_KEYS: Array[String] = ["guest", "cat", "rat", "raider"]  # classes whose walkability reads room air (trader shares "guest")
var _nav_entry := {}

var _path: Array[Vector2i] = []
var _path_index := 0
var _path_visible := false  # path polyline drawn only while double-click focused (camera follow, Matt 2026-12-20); Main toggles via set_path_visible
var _facing_right := true  # sprite facing: all agent art faces right, flipped when moving left/down
var _light_tint := Color.WHITE  # darkness tint for the sprite, pushed by Main each frame from the view's brightness at this agent's cell (StationView.light_tint_at); white = fully lit. Sprite only: shout, path and the dead X draw over it undarkened
var _target_cell := NONE_CELL
var _current_cell := NONE_CELL
var _claimed_facility := NONE_CELL
var _claimed_tile := NONE_CELL
var _standing_claim_retry := 0.0  # countdown to the next step-aside search in _ensure_standing_claim; 0 means search now
var _melee_repath_timer := 0.0  # countdown to the next melee approach repath; 0 means repath now
var _melee_target_cell := NONE_CELL  # target cell the current melee approach path was built against
var _use_need := ""
var _use_machine := StationGrid.Machine.NONE
var _use_price := 0  # price locked when the use starts; a bed charges it at check-in, everything else on completion (Matt, 2026-12-14)
var _use_paid := false  # true once this use's price has been charged: beds pay at check-in in _start_using, so completion must not charge again, and an aborted sleep is not refunded
var _use_fill := 0.0  # need points this use restores, set in _start_using from _fill_for_use()
var _use_target := 100.0  # need value at which this use completes: min(100, need at start + _use_fill)
var _scheduled_sleep := false  # staff only (phase 3 step 6): this rest use was claimed inside a Schedule-tab sleep block, so a crew bunk fills to full at the bed rate and the sleeper stays in bed for the whole block (Staff._tick_using). Set at claim time in Staff.try_meet_need, cleared wherever Staff clears _use_need. Guests and the trader never set it, so their bed/bunk maths is unchanged
var _meal_kind := ""  # for hunger: "kitchen" or "vending"; empty for other needs
var _drink_kind := ""  # for the bar: "beer" | "wine" | "liquor"; empty for other needs
var _hygiene_toilet_today := 0  # toilets used today (cap TOILET_CAP_PER_DAY)
var _hygiene_shower_today := 0  # showers used today (cap SHOWER_CAP_PER_DAY)
var _hygiene_timer := 0.0  # seconds left in a toilet/shower use; a hygiene use is timed, not a need refill
var _coffee_timer := 0.0  # seconds of coffee buff left; 0 = not buffed
var _coffee_debt := 0.0  # rest decay deferred while buffed, lands at expiry
var _coffee_landing := 0.0  # seconds left of debt landing after expiry
var _coffee_surface := NONE_CELL  # table/bar anchor the cup sits on, or NONE_CELL for in-hand
var _game_anchor := NONE_CELL  # for a multi-agent game (sabacc / holo-chess): the POI anchor cell of the game this agent is seated at; NONE_CELL when not in a game
var _game_id := 0  # the Main-owned game session this agent is playing in; 0 when not in one (Main assigns it in _update_games)
var _game_started := false  # true once the game session has started (enough players seated); a lone player waiting for a partner does not refill their need
var _seat_cell := NONE_CELL  # for adjacent-seat use (sabacc / holo-chess / holovision): the floor tile this agent sits on; NONE_CELL for on-tile use
var _power = null  # StationPower, passed in setup(): whether a machine is receiving power
var _food = null  # StationFood, passed in setup(): meal stock for the dining table
var _medical = null  # StationMedical, passed in setup(): supply stock for the medical bed
var _doors_opened_by_me := {}  # Vector2i -> true, doors this agent opened


## The unique id this agent claims tiles and facilities under.
## Subclasses return their own id (guest_id / staff_id).
func agent_id() -> int:
	return -1

# --- Agent-agent opinion (Matt, 2026-12-23) -------------------------------
# -20..+20, staff/guests/trader only. Static store keyed by
# agent_id (ids never reused; trader id 2000 is the recurring
# character). No agent references are stored, so nothing can dangle
# when someone departs or dies. Main decays + prunes at midnight.
# Faction baseline (Matt, 2026-12-30): a guest pair's opinion
# starts at their factions' relation offset (sheet Factions tab)
# and _opinions stores only the personal delta on top of it, so
# midnight decay returns a pair toward its baseline, never past
# it. Staff (loyal to the station) and the trader carry no
# faction, so their pairs keep baseline 0. Marker
# FACTION_OPINION_OFFSETS.
const OPINION_MIN := -20
const OPINION_MAX := 20
const OPINION_CHAT_GOOD := 2
const OPINION_CHAT_BAD := -2
const OPINION_CHAT_ODDS_PER_POINT := 0.02
const OPINION_INSULT_CHANCE := 0.3
const OPINION_INSULT_EXTRA := -3
const BRAWL_TRIGGER_CHANCE := 0.25
const BRAWL_PAIR_COOLDOWN := 60.0
# Relation-tier offsets (Skipper proposal, flagged for Matt to
# retune): same faction Very Positive +10 (Friendly, below the
# Close floor), Positive +6 (Friendly threshold), Slightly
# Negative -4 (low Neutral: one bad chat reaches Dislike), Very
# Negative -10 (Dislike: brawler brawl gate open, insult risk;
# non-brawlers need two bad chats, -10 -> -12 -> -14, to cross
# the -13 fight gate, Matt 2026-12-30), Hates -14 (Hostile).
const FACTION_OPINION_VERY_POSITIVE := 10
const FACTION_OPINION_POSITIVE := 6
const FACTION_OPINION_NEUTRAL := 0
const FACTION_OPINION_SLIGHTLY_NEGATIVE := -4
const FACTION_OPINION_VERY_NEGATIVE := -10
const FACTION_OPINION_HATES := -14
# Offset matrix [from_faction][to_faction], faction ids in
# Guest.Faction order (Outer Fleet, Rim Confederacy, Symber
# Corporation, Tiankong Zhi Ren, Space Pirates); relations are
# symmetric on the sheet, diagonal is same-faction Very
# Positive. The Pirates row/column is inert for now: raiders
# are not opinion-eligible, so Hates only bites if a pirate (or
# a factioned trader) ever joins the opinion system.
const FACTION_OPINION_OFFSETS := [
	[10, -10, 6, -4, -14],
	[-10, 10, -4, 6, -14],
	[6, -4, 10, 0, 0],
	[-4, 6, 0, 10, -14],
	[-14, -14, 0, -14, 10],
]
static var _opinions := {}  # "from_id:to_id" -> personal delta int, on top of the faction baseline
static var _opinion_factions := {}  # agent_id -> faction id, guests only (registered in Guest.setup)
static var _opinion_daily := {}  # "kind:from_id:to_id" -> true, cleared at midnight
# Interaction log for the inspector Social tab (Matt, 2026-12-24):
# agent_id -> Array of {other_id, other_name, delta, label}, oldest
# first, capped. Names snapshot at record time (registry below,
# fed by Main's people records and add_opinion_toward); since
# 2026-12-28 the Social tab shows only agents still aboard, so
# the snapshot is stored but no longer displayed for departed.
const OPINION_LOG_CAP := 20
static var _opinion_log := {}
static var _opinion_names := {}  # agent_id -> display name
static var _brawl_cooldown_until := {}  # "low_id:high_id" -> game-time seconds
static var _brawl_outcome_done := {}  # pair key -> game-time seconds of outcome application
static var _game_time := 0.0  # game seconds, advanced by Main each sim tick (speed-aware; wall clock is not)


static func advance_game_time(delta: float) -> void:
	_game_time += delta
static var _tantrum_smashed := {}  # "x,y" -> thrower agent_id


static func _opinion_key(from_id: int, to_id: int) -> String:
	return "%d:%d" % [from_id, to_id]


static func _pair_key(a_id: int, b_id: int) -> String:
	return "%d:%d" % [mini(a_id, b_id), maxi(a_id, b_id)]


## Guests register their faction here at setup so the static
## store can price the baseline without holding agent refs.
static func register_opinion_faction(agent_id_value: int, faction_id: int) -> void:
	if agent_id_value >= 0 and faction_id >= 0 and faction_id < FACTION_OPINION_OFFSETS.size():
		_opinion_factions[agent_id_value] = faction_id


## The faction-relation baseline for a pair: 0 unless both
## sides carry a registered faction (guest-guest today).
static func faction_opinion_offset(from_id: int, to_id: int) -> int:
	if not _opinion_factions.has(from_id) or not _opinion_factions.has(to_id):
		return 0
	var row: Array = FACTION_OPINION_OFFSETS[int(_opinion_factions[from_id])]
	return int(row[int(_opinion_factions[to_id])])


static func opinion_between(from_id: int, to_id: int) -> int:
	if from_id == to_id or from_id < 0 or to_id < 0:
		return 0
	var personal: int = int(_opinions.get(_opinion_key(from_id, to_id), 0))
	return clampi(faction_opinion_offset(from_id, to_id) + personal, OPINION_MIN, OPINION_MAX)


static func register_opinion_names(names: Dictionary) -> void:
	for id_value in names.keys():
		var display_name: String = String(names[id_value])
		if not display_name.is_empty():
			_opinion_names[int(id_value)] = display_name


static func add_opinion_ids(from_id: int, to_id: int, delta: int, label: String = "") -> void:
	if from_id == to_id or from_id < 0 or to_id < 0 or delta == 0:
		return
	var key := _opinion_key(from_id, to_id)
	var offset: int = faction_opinion_offset(from_id, to_id)
	var before: int = clampi(offset + int(_opinions.get(key, 0)), OPINION_MIN, OPINION_MAX)
	var value: int = clampi(before + delta, OPINION_MIN, OPINION_MAX)
	# Store only the personal delta over the faction baseline;
	# back at baseline means no entry, however far from 0 that is.
	var personal: int = value - offset
	if personal == 0:
		_opinions.erase(key)
	else:
		_opinions[key] = personal
	# Log the delta that actually applied (clamping at +-20 can
	# shrink it to nothing; a no-op earns no log line).
	var applied: int = value - before
	if applied != 0 and not label.is_empty():
		var entries: Array = _opinion_log.get(from_id, [])
		entries.append({"other_id": to_id, "other_name": String(_opinion_names.get(to_id, "")), "delta": applied, "label": label})
		while entries.size() > OPINION_LOG_CAP:
			entries.pop_front()
		_opinion_log[from_id] = entries


## Once-per-day gated opinion (passive shared service, healing,
## slob mess, raider bond): returns true when it applied.
const OPINION_DAILY_LABELS := {"shared": "Shared service", "heal": "Healed", "theft": "Witnessed stealing", "slob": "Slob mess", "raid": "Fought raiders together"}


static func add_opinion_daily(kind: String, from_id: int, to_id: int, delta: int) -> bool:
	var key := "%s:%s" % [kind, _opinion_key(from_id, to_id)]
	if _opinion_daily.has(key):
		return false
	_opinion_daily[key] = true
	add_opinion_ids(from_id, to_id, delta, String(OPINION_DAILY_LABELS.get(kind, kind)))
	return true


static func clear_opinion_agent(agent_id_value: int) -> void:
	_opinion_log.erase(agent_id_value)
	_opinion_names.erase(agent_id_value)
	_opinion_factions.erase(agent_id_value)
	for key in _opinions.keys():
		var parts: PackedStringArray = String(key).split(":")
		if parts.size() == 2 and (int(parts[0]) == agent_id_value or int(parts[1]) == agent_id_value):
			_opinions.erase(key)


static func opinion_tier_name(value: int) -> String:
	if value >= 20:
		return "Bonded"
	if value >= 13:
		return "Close"
	if value >= 6:
		return "Friendly"
	if value >= -5:
		return "Neutral"
	if value >= -12:
		return "Dislike"
	return "Hostile"


## Relationship list for the inspector Social tab, as
## [{other_id, name, value, tier}] sorted best first. names: id -> display
## name for agents currently aboard (Main builds it); entries
## whose other side is not aboard are skipped.
static func relationships_for(agent_id_value: int, names: Dictionary) -> Array:
	var rows: Array = []
	for key in _opinions.keys():
		var parts: PackedStringArray = String(key).split(":")
		if parts.size() != 2 or int(parts[0]) != agent_id_value:
			continue
		var other_id := int(parts[1])
		if not names.has(other_id):
			continue
		# Effective opinion (faction baseline + personal delta).
		# Baseline-only pairs have no stored entry and do not
		# list: the Social tab stays interactions, not a roster
		# of every guest aboard.
		var value: int = opinion_between(agent_id_value, other_id)
		if value == 0:
			continue
		rows.append({"other_id": other_id, "name": String(names[other_id]), "value": value, "tier": opinion_tier_name(value)})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["value"]) > int(b["value"]))
	return rows


## Latest interaction per other agent for the Social tab
## (Matt, 2026-12-28): newest first, as [{other_id, name,
## delta, label}], only for agents still aboard (names holds
## the aboard set; departed agents' interactions drop out,
## snapshot name no longer shown). One entry per other agent:
## the first seen walking newest-to-oldest wins.
static func social_log_for(agent_id_value: int, names: Dictionary) -> Array:
	var entries: Array = _opinion_log.get(agent_id_value, [])
	var out: Array = []
	var seen := {}
	for i in range(entries.size() - 1, -1, -1):
		var entry: Dictionary = entries[i]
		var other_id := int(entry.get("other_id", -1))
		if seen.has(other_id) or not names.has(other_id):
			continue
		seen[other_id] = true
		out.append({"other_id": other_id, "name": String(names[other_id]), "delta": int(entry.get("delta", 0)), "label": String(entry.get("label", ""))})
	return out


## Midnight: decay the personal delta 1 toward the faction
## baseline (baseline 0 for staff/trader pairs, as before),
## except close pairs stop at effective +13 so bonded
## friendships do not drift to strangers, whatever their
## baseline. Clear daily gates, prune entries for agents no
## longer aboard. Trader id 2000 is always kept: the recurring
## character's relationships persist between visits.
static func opinion_midnight(aboard_ids: Array) -> void:
	_opinion_daily.clear()
	var keep := {2000: true}
	for id_value in aboard_ids:
		keep[int(id_value)] = true
	for id_value in _opinion_log.keys():
		if not keep.has(int(id_value)):
			_opinion_log.erase(id_value)
	for id_value in _opinion_names.keys():
		if not keep.has(int(id_value)):
			_opinion_names.erase(id_value)
	for id_value in _opinion_factions.keys():
		if not keep.has(int(id_value)):
			_opinion_factions.erase(id_value)
	for key in _opinions.keys():
		var parts: PackedStringArray = String(key).split(":")
		if parts.size() != 2 or not keep.has(int(parts[0])) or not keep.has(int(parts[1])):
			_opinions.erase(key)
			continue
		var personal := int(_opinions[key])
		var effective: int = clampi(faction_opinion_offset(int(parts[0]), int(parts[1])) + personal, OPINION_MIN, OPINION_MAX)
		if effective > 13:
			personal -= 1
		elif effective == 13:
			pass  # close floor: holds even over a negative baseline
		elif personal > 0:
			personal -= 1
		elif personal < 0:
			personal += 1
		if personal == 0:
			_opinions.erase(key)
		else:
			_opinions[key] = personal


## Opinion participation hooks. Bots/cats/rats/raiders never take
## part; subclasses opt in.
func opinion_eligible() -> bool:
	return false


func is_brawler() -> bool:
	return false


func opinion_of(other: Agent) -> int:
	return opinion_between(agent_id(), other.agent_id())


func add_opinion_toward(other: Agent, delta: int, label: String = "") -> void:
	if opinion_eligible() and other.opinion_eligible():
		register_opinion_names({agent_id(): agent_name, other.agent_id(): other.agent_name})
		add_opinion_ids(agent_id(), other.agent_id(), delta, label)


## Brawl gate by pairing (Matt, 2026-12-23): brawler-brawler any
## opinion, brawler vs non-brawler at Dislike or below, non vs non
## at Hostile only. Uses the more negative direction.
func brawl_gate_open(other: Agent) -> bool:
	if is_brawler() and other.is_brawler():
		return true
	var worst: int = mini(opinion_of(other), other.opinion_of(self))
	if is_brawler() or other.is_brawler():
		return worst <= -6
	return worst <= -13


func brawl_stop_health() -> float:
	return 50.0 if is_brawler() else 70.0


static func brawl_pair_ready(a_id: int, b_id: int) -> bool:
	return _game_time >= float(_brawl_cooldown_until.get(_pair_key(a_id, b_id), 0.0))


static func note_brawl_started(a_id: int, b_id: int) -> void:
	_brawl_cooldown_until[_pair_key(a_id, b_id)] = _game_time + BRAWL_PAIR_COOLDOWN


## Apply a finished bout's outcomes to both sides exactly once
## (whichever side's tick notices the end first calls this):
## brawlers gain opinion +2 and their enjoyment reward, non-brawlers
## lose opinion -3 and take the reluctance penalty. Subclasses
## apply their own satisfaction/recreation via apply_brawl_reward.
func finish_brawl_outcome(partner: Agent) -> void:
	var key := _pair_key(agent_id(), partner.agent_id())
	var now := _game_time
	if now - float(_brawl_outcome_done.get(key, -1000000.0)) < BRAWL_PAIR_COOLDOWN:
		return
	_brawl_outcome_done[key] = now
	for side in [self, partner]:
		var other: Agent = partner if side == self else self
		if side.is_brawler():
			add_opinion_ids(side.agent_id(), other.agent_id(), 2, "Good fight")
		else:
			add_opinion_ids(side.agent_id(), other.agent_id(), -3, "Forced fight")
		side.apply_brawl_reward()


func apply_brawl_reward() -> void:
	pass


## Witnesses: guests in the room take -2 satisfaction when a brawl
## starts, any room (Matt, 2026-12-23). Called once by the starter.
func note_brawl_witnesses(partner: Agent) -> void:
	var room := _rooms.room_at(_current_cell)
	if room == null:
		return
	for other in get_tree().get_nodes_in_group("guests"):
		if other == self or other == partner or not other.is_alive():
			continue
		var other_room := _rooms.room_at(other.current_cell())
		if other_room != null and other_room.id == room.id:
			other._add_satisfaction(-2.0, "personality", "Witnessed a brawl")


## Shared-service passive: +1 both ways with everyone else using
## the same facility anchor (same sabacc/large table etc), capped
## +1/day/pair. Shared service only, not same room.
func note_shared_service(anchor: Vector2i) -> void:
	if not opinion_eligible() or anchor == NONE_CELL:
		return
	for group in ["guests", "staff", "traders"]:
		for other in get_tree().get_nodes_in_group(group):
			if other == self or not other.opinion_eligible() or not other.is_alive():
				continue
			if other._target_cell != anchor or other._use_need.is_empty():
				continue
			add_opinion_daily("shared", agent_id(), other.agent_id(), 1)
			add_opinion_daily("shared", other.agent_id(), agent_id(), 1)


## Raider fight alongside: +3 both ways with other opinion agents
## currently fighting raiders in this room, once per day per pair.
func note_raider_bond() -> void:
	if not opinion_eligible():
		return
	var room := _rooms.room_at(_current_cell)
	if room == null:
		return
	for group in ["guests", "staff", "traders"]:
		for other in get_tree().get_nodes_in_group(group):
			if other == self or not other.opinion_eligible() or not other.is_alive():
				continue
			if not other.is_fighting_raider():
				continue
			var other_room := _rooms.room_at(other.current_cell())
			if other_room == null or other_room.id != room.id:
				continue
			add_opinion_daily("raid", agent_id(), other.agent_id(), 3)
			add_opinion_daily("raid", other.agent_id(), agent_id(), 3)


func is_fighting_raider() -> bool:
	return false



## True when this agent can path through cell `c` for navigation.
## Default is the grid's walkability (staff: every floor, door and
## staff door, because staff wear suits), minus working machines:
## agents path around a bed, never through it. A worn
## machine is broken down and can be stepped over, and wall
## lights and small seats never block (see blocks_path). Guests override
## to their air-aware walkability (no staff doors, no vacuum).
func _is_nav_walkable(c: Vector2i) -> bool:
	if not _grid.is_walkable(c):
		return false
	return not _grid.blocks_path(c)


## Hook run at the end of _rebuild_nav. Guests use it to refresh
## their breathability signature; staff have nothing to do here.
func _after_nav_rebuild() -> void:
	pass


## True when the seat tile is usable for this agent. Default is
## always true (staff wear suits). Guests override to check air.
func _seat_is_breathable(seat: Vector2i) -> bool:
	return true


## Colour of the path polyline this agent draws. Guests draw blue,
## staff draw yellow, so the player can tell them apart at a glance.
func _path_color() -> Color:
	return Color(0.6, 0.9, 1.0, 0.5)


## Called when the agent finishes walking its path. Implemented by
## the subclasses: what "arrived" means depends on the state the
## agent was walking in (a guest decides, a staff member works).
func _arrive() -> void:
	pass


## Re-path when the current path runs through a tile that just
## became solid. Implemented by the subclasses: the recovery
## depends on the state (a guest re-decides, a staff member
## abandons the job or goes idle).
func _validate_path() -> void:
	pass


## True when the step into _path[index] is diagonal and one of
## the two orthogonal corner cells has become solid in this
## agent's nav since the path was planned (a wall painted, a
## machine placed, a door closed for a cat/rat). The AStar's
## ONLY_IF_NO_OBSTACLES mode guarantees both corners were
## walkable at planning time; without this re-check in
## _validate_path, a corner that closes mid-route would be cut
## through anyway, because the path cells themselves stay
## walkable. The step into the next path cell starts from
## _current_cell; later steps start from the previous path cell.
func _diagonal_step_blocked(index: int) -> bool:
	if index < 0 or index >= _path.size():
		return false
	var from_cell: Vector2i = _current_cell if index == _path_index else _path[index - 1]
	var to_cell: Vector2i = _path[index]
	var delta: Vector2i = to_cell - from_cell
	if absi(delta.x) != 1 or absi(delta.y) != 1:
		return false
	return _astar.is_point_solid(Vector2i(to_cell.x, from_cell.y)) or _astar.is_point_solid(Vector2i(from_cell.x, to_cell.y))


func current_cell() -> Vector2i:
	return _current_cell


## The tile this agent has claimed as its destination/stopping
## tile (NONE_CELL when none). Main's EVA connectivity guard
## reads it: a member whose claimed tile is inside a pocket is
## heading there, so a sealing build must defer even while
## their current cell is still outside (two-builder trapping
## race, Matt playtest 2026-12-15).
func claimed_tile() -> Vector2i:
	return _claimed_tile


func _cell_centre(c: Vector2i) -> Vector2:
	return (Vector2(c) + Vector2(0.5, 0.5)) * TILE_SIZE


func _path_to(target: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if _grid == null or not _grid.in_bounds(target):
		return out
	var entry := _ensure_shared_nav()
	if not bool(entry.get("built", false)) or shared_nav_entry_stale(entry):
		_rebuild_nav(true)
	if not _component_reachable(target):
		return out
	# Machines are solid for routing, but the destination may be
	# one — a bed to lie on, a chair to sit on. Open a machine
	# destination just for this path, then close it again, so the
	# route itself never crosses another machine. Any other solid
	# tile (a wall, a vacuum tile for a guest) stays unreachable.
	var target_was_solid := false
	if _astar.is_point_solid(target):
		if _grid.get_machine(target) == StationGrid.Machine.NONE:
			return out
		target_was_solid = true
		_astar.set_point_solid(target, false)
	# The agent's own tile is always traversable (the nav rebuild
	# forces it), but open it here too so a path can start even
	# when the tile under the agent just became solid.
	var current_was_solid := _astar.is_point_solid(_current_cell)
	_astar.set_point_solid(_current_cell, false)
	# get_id_path returns cell coordinates as Vector2 values.
	var raw := _astar.get_id_path(_current_cell, target)
	if target_was_solid:
		_astar.set_point_solid(target, true)
	if current_was_solid:
		_astar.set_point_solid(_current_cell, true)
	if raw.is_empty():
		return out
	for p in raw:
		out.append(Vector2i(p))
	if not out.is_empty() and out[0] == _current_cell:
		out.remove_at(0)
	return out


## Walking speed in px/sec. Everyone walks at SPEED; staff
## override it to half while suited (EVA step 2: the heavy rig is
## slow everywhere, indoors included, so nobody clomps around the
## station suited instead of unsuiting).
func _move_speed() -> float:
	# Darkness slows indoor movement (Matt, 2026-12-23); staff
	# override exempts suited/bot. Pathfinding ignores light.
	return SPEED * dark_move_multiplier_for(fixture_brightness()) * coffee_speed_multiplier()


func _move_along_path(delta: float) -> void:
	if _path.is_empty() or _path_index >= _path.size():
		_arrive()
		return
	var target_pos := _cell_centre(_path[_path_index])
	_update_facing(target_pos - position)
	position = position.move_toward(target_pos, _move_speed() * delta)
	if position.distance_to(target_pos) < 1.0:
		_path_index += 1
		if _path_index >= _path.size():
			_arrive()


## Melee approach for brawler bouts (Matt, 2026-12-17: two
## brawlers must not chase each other endlessly). The old ticks
## pathed onto the partner's own tile and kept walking that path
## even once adjacent, so a mutual pair crossed through each
## other to swapped tiles, repathed, and crossed back forever
## without ever attacking. Here: adjacent means stop and attack
## (MELEE_IN_RANGE); the destination is a claimed tile BESIDE
## the target, never the target's tile; and in a mutual bout
## the higher agent_id anchors in place while the lower one
## closes, so the pair cannot orbit. A partner who is not
## targeting me (idle, wandering) is approached the same way,
## repathing at most every MELEE_REPATH_INTERVAL when they move.
## Returns MELEE_UNREACHABLE when no adjacent tile is claimable
## and reachable, so the caller ends the bout instead of
## chasing a partner it can never reach.
func _melee_approach(target, partner_targeting_me: bool, delta: float) -> int:
	var target_cell: Vector2i = target.current_cell()
	var dist: int = abs(target_cell.x - _current_cell.x) + abs(target_cell.y - _current_cell.y)
	if dist <= 1:
		_path.clear()
		_path_index = 0
		_claim_current_tile()
		return MELEE_IN_RANGE
	if partner_targeting_me and agent_id() > int(target.agent_id()):
		# Anchor: my partner is closing on me; holding still is
		# what lets them arrive.
		_path.clear()
		_path_index = 0
		_claim_current_tile()
		return MELEE_APPROACH
	_melee_repath_timer -= delta
	var dest_invalid: bool = _claimed_tile == NONE_CELL or abs(_claimed_tile.x - target_cell.x) + abs(_claimed_tile.y - target_cell.y) != 1
	if (_path.is_empty() or dest_invalid or _melee_target_cell != target_cell) and _melee_repath_timer <= 0.0:
		_melee_repath_timer = MELEE_REPATH_INTERVAL
		_melee_target_cell = target_cell
		var best_cell := NONE_CELL
		var best_path: Array[Vector2i] = []
		for d in DIRS:
			var cell: Vector2i = target_cell + d
			if not _grid.in_bounds(cell):
				continue
			if _grid.get_machine(cell) != StationGrid.Machine.NONE:
				continue
			if not _is_nav_walkable(cell):
				continue
			if not _seat_is_breathable(cell):
				continue
			if _reservations != null and not _reservations.is_tile_free(cell, agent_id()):
				continue
			var path := _path_to(cell)
			if path.is_empty():
				continue
			if best_cell == NONE_CELL or path.size() < best_path.size():
				best_cell = cell
				best_path = path
		if best_cell == NONE_CELL:
			if _path.is_empty():
				return MELEE_UNREACHABLE
		elif _claim_tile_only(best_cell):
			_target_cell = best_cell
			_path = best_path
			_path_index = 0
		elif _path.is_empty():
			return MELEE_UNREACHABLE
	_move_along_path(delta)
	return MELEE_APPROACH


func _nav_key() -> String:
	return "agent"


## The shared nav entry for a class on a grid, created unbuilt on
## first sight. Cat/Rat/Raider call this (and the statics below)
## directly: they share this registry instead of keeping a private
## copy per species, which is what let a class with nobody aboard
## go silently stale.
static func shared_nav_entry(grid: StationGrid, key: String) -> Dictionary:
	var entry_key := str(grid.get_instance_id()) + ":" + key
	if not _shared_navs.has(entry_key):
		_shared_navs[entry_key] = {"astar": AStarGrid2D.new(), "built": false, "frame": -1, "components": PackedInt32Array(), "comp_dirty": true, "epoch": -1, "key": key, "grid_id": grid.get_instance_id()}
	return _shared_navs[entry_key]


func _ensure_shared_nav() -> Dictionary:
	if _grid == null:
		return _nav_entry
	_nav_entry = shared_nav_entry(_grid, _nav_key())
	_astar = _nav_entry["astar"]
	return _nav_entry


## True when a built entry no longer matches the station and must
## full-rebuild before use: an air-reading class built before the
## last structural change (room partition or breathability flip).
## Staff/suited entries are never stale this way — incremental
## refresh keeps them exact, and they read no rooms or air.
static func shared_nav_entry_stale(entry: Dictionary) -> bool:
	if not bool(entry.get("built", false)):
		return false
	if not NAV_AIR_KEYS.has(String(entry.get("key", ""))):
		return false
	return int(entry.get("epoch", -1)) != int(_nav_structural_epochs.get(int(entry.get("grid_id", 0)), 0))


## The breathability signature: one character per room, in room
## order. A flip means whole rooms changed walkability for the
## air-reading classes at once — structural, not incremental.
static func nav_breathable_signature(rooms: RoomMap) -> String:
	var sig := ""
	if rooms == null:
		return sig
	for room in rooms.rooms:
		sig += "1" if room.is_breathable() else "0"
	return sig


## Fold a breathability flip into the structural epoch, once per
## flip no matter who notices first (a refresh, a rebuild, or an
## agent's breath poll): every air-reading entry built before the
## flip is stale from here and full-rebuilds on next use, while
## entries rebuilt after it record the new epoch. This is also
## what stops a refresh or spawn from silently absorbing a flip
## into a per-agent signature and leaving the shared grid wrong.
static func _sync_nav_breath(grid: StationGrid, rooms: RoomMap) -> void:
	if grid == null or rooms == null:
		return
	var gid := grid.get_instance_id()
	var sig := nav_breathable_signature(rooms)
	if String(_nav_breath_sigs.get(gid, "")) != sig:
		_nav_breath_sigs[gid] = sig
		_nav_structural_epochs[gid] = int(_nav_structural_epochs.get(gid, 0)) + 1


## A room-partition change (rooms_changed): structural for the
## air-reading classes. Main calls this once per emission, before
## any agent handler, so classes with nobody aboard are marked
## stale too; present classes rebuild in their own handler.
static func note_shared_nav_structural(grid: StationGrid, rooms: RoomMap) -> void:
	if grid == null:
		return
	var gid := grid.get_instance_id()
	_nav_structural_epochs[gid] = int(_nav_structural_epochs.get(gid, 0)) + 1
	if rooms != null:
		_nav_breath_sigs[gid] = nav_breathable_signature(rooms)


## Breath-poll seam for the air-reading species: true when this
## class's shared grid is stale (or unbuilt) and the caller should
## full-rebuild it. Syncs the epoch first, so the first poller
## after a flip marks every air class stale and the rest simply
## find their own entry stale — no per-species epoch ping-pong.
static func shared_nav_breath_stale(grid: StationGrid, rooms: RoomMap, key: String) -> bool:
	if grid == null:
		return false
	_sync_nav_breath(grid, rooms)
	var entry := shared_nav_entry(grid, key)
	return not bool(entry.get("built", false)) or shared_nav_entry_stale(entry)


## True when a door/vent cell leads to a breathable room: any
## orthogonal neighbour is breathable floor.
static func _nav_leads_to_breathable(rooms: RoomMap, c: Vector2i) -> bool:
	if rooms == null:
		return false
	for d in DIRS:
		if rooms.is_breathable(c + d):
			return true
	return false


## The one walkability predicate per nav class — the exact rules
## the subclasses' _is_nav_walkable / _is_*_walkable delegate to,
## so the incremental refresh of a class with nobody aboard uses
## the same definition as that class's own full rebuild.
## - guest (and trader, identical): floor/doors through air only;
##   staff doors and vents solid, working machines solid, a door
##   walkable when it leads to a breathable room. Door open state
##   is not read: guests open doors as they walk.
## - staff / staff_suited: StationGrid.is_staff_walkable (air
##   ignored; external-staff-door interlock unsuited; suited adds
##   the border ring and scaffolding, deep space solid).
## - cat / rat (identical): any open door, staff door or vent
##   leading to air; closed ones block (they cannot open doors);
##   breathable floor, working machines solid.
## - raider: like a guest, except a closed door is walkable when
##   it leads to air (it breaks the door down on arrival) and a
##   vent is never walkable.
## - agent (base fallback): the grid's walkability minus working
##   machines.
static func nav_walkable_for(key: String, grid: StationGrid, rooms: RoomMap, c: Vector2i) -> bool:
	if grid == null or not grid.in_bounds(c):
		return false
	var t := grid.get_tile(c)
	match key:
		"staff":
			return grid.is_staff_walkable(c, false)
		"staff_suited":
			return grid.is_staff_walkable(c, true)
		"guest":
			if not grid.is_walkable(c):
				return false
			if grid.blocks_path(c):
				return false
			if t == StationGrid.Tile.STAFF_DOOR:
				return false
			if t == StationGrid.Tile.DOOR:
				return _nav_leads_to_breathable(rooms, c)
			return rooms != null and rooms.is_breathable(c)
		"cat", "rat":
			if t == StationGrid.Tile.DOOR or t == StationGrid.Tile.STAFF_DOOR or t == StationGrid.Tile.VENT:
				if not grid.is_door_open(c):
					return false
				return _nav_leads_to_breathable(rooms, c)
			if t == StationGrid.Tile.FLOOR:
				if grid.blocks_path(c):
					return false
				return rooms != null and rooms.is_breathable(c)
			return false
		"raider":
			if t == StationGrid.Tile.DOOR or t == StationGrid.Tile.STAFF_DOOR:
				return _nav_leads_to_breathable(rooms, c)
			if t == StationGrid.Tile.FLOOR:
				if grid.blocks_path(c):
					return false
				return rooms != null and rooms.is_breathable(c)
			return false
	return grid.is_walkable(c) and not grid.blocks_path(c)


## Region-level reachability: connected-component labels over the
## shared nav, rebuilt lazily only after nav changes (dirty flag).
## Exact pre-check: only rejects when both endpoints are walkable
## and in different components; solid endpoints (machine target,
## vacuum current tile) fall through to A* as before.
func _component_reachable(target: Vector2i) -> bool:
	if _nav_entry.is_empty() or not bool(_nav_entry.get("built", false)):
		return true
	if _astar.is_point_solid(_current_cell) or _astar.is_point_solid(target):
		return true
	if bool(_nav_entry["comp_dirty"]):
		_rebuild_components()
	var comps: PackedInt32Array = _nav_entry["components"]
	if comps.size() != _grid.size.x * _grid.size.y:
		return true
	return comps[_current_cell.y * _grid.size.x + _current_cell.x] == comps[target.y * _grid.size.x + target.x]


func _rebuild_components() -> void:
	var w := _grid.size.x
	var h := _grid.size.y
	var comps := PackedInt32Array()
	comps.resize(w * h)
	comps.fill(-1)
	var label := 0
	for y in h:
		for x in w:
			var start := Vector2i(x, y)
			if comps[y * w + x] != -1 or _astar.is_point_solid(start):
				continue
			var stack: Array[Vector2i] = [start]
			comps[y * w + x] = label
			while not stack.is_empty():
				var c: Vector2i = stack.pop_back()
				for d in DIRS:
					var n: Vector2i = c + d
					if not _grid.in_bounds(n):
						continue
					if comps[n.y * w + n.x] != -1 or _astar.is_point_solid(n):
						continue
					comps[n.y * w + n.x] = label
					stack.append(n)
			label += 1
	_nav_entry["components"] = comps
	_nav_entry["comp_dirty"] = false


## Full-rebuild one class grid when it is unbuilt, stale, or
## forced in a new frame; otherwise return it as-is (the dedup
## that lets every agent of a class call this on spawn and on
## rooms_changed while only the first pays). Cat/Rat/Raider call
## this directly with their key.
static func rebuild_shared_nav(grid: StationGrid, rooms: RoomMap, key: String, force: bool = false) -> Dictionary:
	var entry := shared_nav_entry(grid, key)
	if NAV_AIR_KEYS.has(key):
		_sync_nav_breath(grid, rooms)
	var frame := Engine.get_process_frames()
	if bool(entry["built"]) and not shared_nav_entry_stale(entry) and (int(entry["frame"]) == frame or not force):
		return entry
	entry["frame"] = frame
	var astar: AStarGrid2D = entry["astar"]
	astar.region = Rect2i(Vector2i.ZERO, grid.size)
	astar.cell_size = Vector2(TILE_SIZE, TILE_SIZE)
	# Diagonal movement (Matt, 2026-12-20): ONLY_IF_NO_OBSTACLES
	# allows a diagonal step only when BOTH orthogonal neighbours
	# of the corner are walkable in this class's nav, so a diagonal
	# never expands the reachable set (an orthogonal two-step
	# through either neighbour always exists) — it only shortcuts.
	# That is what keeps the barriers intact: a staff door is solid
	# in a guest's nav, so no guest diagonal can slip past its
	# corner; a wall, machine or deep-space tile on either side of
	# the corner blocks the diagonal the same way, so suited staff
	# cannot cut from the border ring onto the hull or into deep
	# space. _diagonal_step_blocked re-checks the corner when the
	# grid changes mid-route.
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.update()
	for y in grid.size.y:
		for x in grid.size.x:
			var c := Vector2i(x, y)
			astar.set_point_solid(c, not nav_walkable_for(key, grid, rooms, c))
	# No per-agent own-tile forcing on a shared grid: _path_to
	# opens the current tile temporarily for each query.
	entry["built"] = true
	entry["epoch"] = int(_nav_structural_epochs.get(grid.get_instance_id(), 0))
	entry["comp_dirty"] = true
	return entry


func _rebuild_nav(force: bool = false) -> void:
	if _grid == null:
		return
	_nav_entry = rebuild_shared_nav(_grid, _rooms, _nav_key(), force)
	_astar = _nav_entry["astar"]
	_after_nav_rebuild()


func _on_tiles_changed(cells: Array) -> void:
	_refresh_nav_cells(cells)
	_validate_path()


## Blueprints are scaffolding for suited staff; for the other
## classes they change no walkability, but the handler still
## refreshes every class (the suited grid stays exact even with
## no staff aboard to hear the signal). Staff override this to
## also re-validate their path.
func _on_blueprints_changed(cells: Array) -> void:
	_refresh_nav_cells(cells)


## Refresh every built nav class for the changed cells — a door
## that opened or closed, a tile painted, a machine placed or
## worn out, a blueprint ordered. ALL_CLASS_NAV_REFRESH: the
## refresh is incremental for all classes at once (the 3x3 around
## each changed cell, because suited ring/interlock and door-to-
## air walkability read neighbouring tiles), so no class is left
## stale to full-rebuild on its next path. Zero changed cells (a
## machine power toggle's machines_changed([])) is a no-op: no
## epoch bump, no component dirtying, no work. Component labels
## are dirtied only when a class's solidity actually changed — a
## door toggle changes nothing in the guest/staff grids (they
## open doors), so their components stay valid; it flips the
## cat/rat door cell, dirtying only those. Stale air classes
## (structural change pending) are skipped: incrementally
## patching a grid that is about to full-rebuild would be waste,
## and their next path/spawn rebuilds them exact.
## Dedup: Main and every agent hear the same emission; the first
## caller applies it and the rest return. The signature carries
## the solidity-relevant state of the expanded cells, not just
## the cell list, so a door toggled twice in one frame (same
## cells, different state) is applied twice, not deduped away.
static func refresh_shared_nav_cells(grid: StationGrid, rooms: RoomMap, cells: Array) -> void:
	if grid == null or cells.is_empty():
		return
	var expanded: Array[Vector2i] = []
	var seen := {}
	for c in cells:
		var cell: Vector2i = c
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var n := cell + Vector2i(dx, dy)
				if seen.has(n) or not grid.in_bounds(n):
					continue
				seen[n] = true
				expanded.append(n)
	if expanded.is_empty():
		return
	var signature_parts: Array = [cells]
	for cell in expanded:
		signature_parts.append([cell, grid.get_tile(cell), grid.is_door_open(cell), grid.blocks_path(cell), grid.has_blueprint(cell)])
	var gid := grid.get_instance_id()
	var frame := Engine.get_process_frames()
	var signature := hash(signature_parts)
	var mark: Array = _nav_refresh_marks.get(gid, [])
	if mark.size() == 2 and int(mark[0]) == frame and int(mark[1]) == signature:
		return
	_nav_refresh_marks[gid] = [frame, signature]
	# A breathability flip since the last sync is structural:
	# stale air classes skip the patch below and full-rebuild on
	# next use; staff classes patch as usual.
	_sync_nav_breath(grid, rooms)
	for entry_value in _shared_navs.values():
		var entry: Dictionary = entry_value
		if int(entry.get("grid_id", 0)) != gid or not bool(entry.get("built", false)):
			continue
		if shared_nav_entry_stale(entry):
			continue
		var key := String(entry.get("key", ""))
		var astar: AStarGrid2D = entry["astar"]
		var changed := false
		for cell in expanded:
			var solid := not nav_walkable_for(key, grid, rooms, cell)
			if astar.is_point_solid(cell) != solid:
				astar.set_point_solid(cell, solid)
				changed = true
		if changed:
			entry["comp_dirty"] = true


## This agent's handler seam: refresh all classes (deduped), or
## build this class first if it has never been built. Deliberately
## no _after_nav_rebuild here: an incremental refresh must not
## absorb a breathability flip into the agent's signature — the
## flip is structural (see _sync_nav_breath) and the breath poll /
## next path full-rebuilds the class.
func _refresh_nav_cells(cells: Array) -> void:
	if _grid == null or cells.is_empty():
		return
	var entry := _ensure_shared_nav()
	if not bool(entry["built"]):
		_rebuild_nav(true)
		return
	refresh_shared_nav_cells(_grid, _rooms, cells)


func _need_value(need_name: String) -> float:
	match need_name:
		"rest":
			return rest
		"hunger":
			return hunger
		"recreation":
			return recreation
		"health":
			return health
	return 0.0


func _set_need(need_name: String, value: float) -> void:
	match need_name:
		"rest":
			rest = value
		"hunger":
			hunger = value
		"recreation":
			recreation = value
		"health":
			health = value


## The machines that fill a need. Recreation has seven now (the
## entertainment rework, 2026-11-22, plus the staff-only rec
## console, 2026-12-03, plus the bar and the jukebox, 2026-12-03):
## a guest picks among them by archetype taste, the same way it
## always picked one box. Rest has three: the bed, the staff-only
## crew bunk, and the double bed (sleeps two, one on each half).
## Hunger has two tables: the plain dining table and the elegant
## table (gourmet meals only at the elegant table). Guests and
## traders skip staff-only machines in their facility search
## (is_staff_only), staff do not.
func _machines_for_need(need_name: String) -> Array[int]:
	match need_name:
		"rest":
			return [StationGrid.Machine.BED, StationGrid.Machine.CREW_BUNK, StationGrid.Machine.DOUBLE_BED]
		"hunger":
			return [StationGrid.Machine.BASIC_TABLE, StationGrid.Machine.ELEGANT_TABLE, StationGrid.Machine.LARGE_TABLE]
		"recreation":
			return StationGrid.recreation_machines()
		"health":
			return [StationGrid.Machine.MEDICAL_BED]
	return []


func _need_label(need_name: String) -> String:
	match need_name:
		"rest":
			return "rest"
		"hunger":
			return "food"
		"recreation":
			return "fun"
		"health":
			return "treatment"
	return need_name


## _decide() works down this list, so a blocked top need does not
## stop the guest from filling a different need that also needs it.
func _needs_by_urgency() -> Array:
	var needs: Array = [
		["rest", 100.0 - rest],
		["hunger", 100.0 - hunger],
		["recreation", 100.0 - recreation],
	]
	needs.sort_custom(func(a, b): return a[1] > b[1])
	return needs


func _refill_rate_for_need(need_name: String) -> float:
	# Rest is machine-dependent (guest bed vs crew bunk), so
	# _use_refill_rate() handles it before falling through here;
	# this rest branch is only a fallback and keeps the old fast
	# rate. Healing refills at HEALTH_REFILL_RATE; everything
	# else at the normal rate.
	if need_name == "rest":
		return CREW_BUNK_REFILL_RATE
	if need_name == "health":
		return HEALTH_REFILL_RATE
	return REFILL_RATE


## Need points this use restores (see FILL_*). Meals and drinks
## are picked by kind, not by machine: a dining table serves any
## meal, a bar any drink. Beds and entertainment machines fill by
## machine; a guest bed fills rest to full (FILL_BED is 100).
## Health always refills to full: a treatment is not a
## partial fill, so it returns 100 and the target is 100.
func _fill_for_use() -> float:
	if _use_need == "health":
		return 100.0
	if _use_need == "hunger" and not _meal_kind.is_empty():
		match _meal_kind:
			"gourmet":
				return FILL_GOURMET_MEAL
			"kitchen":
				return FILL_KITCHEN_MEAL
		return FILL_VENDING_MEAL
	if _use_need == "recreation" and _use_machine == StationGrid.Machine.BAR and not _drink_kind.is_empty():
		match _drink_kind:
			"liquor":
				return FILL_LIQUOR
			"wine":
				return FILL_WINE
		return FILL_BEER
	match _use_machine:
		StationGrid.Machine.CREW_BUNK:
			# Scheduled sleep in a bunk is a full night, not a
			# catnap: fill to full like a guest bed. The catnap
			# (+25) is only for rest sought outside a sleep
			# block (free time, or a critical need on shift).
			return FILL_BED if _scheduled_sleep else FILL_CREW_BUNK
		StationGrid.Machine.BED:
			return FILL_BED
		StationGrid.Machine.DOUBLE_BED:
			return FILL_DOUBLE_BED
		StationGrid.Machine.TELESCOPE:
			return FILL_TELESCOPE
		StationGrid.Machine.HOLO_CHESS:
			return FILL_HOLO_CHESS
		StationGrid.Machine.SABACC:
			return FILL_SABACC
		StationGrid.Machine.HOLOVISION:
			return FILL_HOLOVISION
		StationGrid.Machine.JUKEBOX:
			return FILL_JUKEBOX
		StationGrid.Machine.REC_CONSOLE:
			return FILL_REC_CONSOLE
	return 100.0


## Refill rate for the current use, in need points per second.
## A guest bed sleeps long (BED_SLEEP_REFILL_RATE) and a crew
## bunk naps fast (CREW_BUNK_REFILL_RATE): the machine, not the
## agent, determines sleep duration. A multi-agent game spreads
## its fill over the game length, so the bar rises steadily
## through the session instead of filling in the first second
## and sitting full: sabacc 30 over 15s and holo-chess 20 over
## 10s both work out to 2/s. Every other use refills at the
## normal rate and completes at _use_target.
func _use_refill_rate() -> float:
	if _use_machine == StationGrid.Machine.BED or _use_machine == StationGrid.Machine.DOUBLE_BED:
		return BED_SLEEP_REFILL_RATE
	if _use_machine == StationGrid.Machine.CREW_BUNK:
		# Scheduled sleep: the bunk sleeps at the bed rate
		# (0.45/s to full, a 6-8 game-hour night); a catnap
		# outside the sleep block stays fast (8/s, +25).
		return BED_SLEEP_REFILL_RATE if _scheduled_sleep else CREW_BUNK_REFILL_RATE
	if _use_machine == StationGrid.Machine.SABACC or _use_machine == StationGrid.Machine.HOLO_CHESS:
		var length := StationGrid.game_length(_use_machine)
		if length > 0.0:
			return _use_fill / length
	return _refill_rate_for_need(_use_need)


## A facility is usable when it is switched on AND receiving power.
## An unpowered machine behaves as if switched off: guests skip it.
## When no power system is attached (tests), every switched-on
## machine counts as usable.
func _is_machine_usable(c: Vector2i) -> bool:
	# Surface mess blocks the whole table/bar until cleaned
	# (Matt, 2026-12-26).
	if _grid.has_surface_mess(c):
		return false
	if not _grid.is_machine_on(c):
		return false
	if _power != null and not _power.is_powered(c):
		return false
	return true


## True if the room at `cell` is dedicated to `machine`: the
## need the machine fills (see RoomMap.NEED_FOR_MACHINE) is one
## the room's label serves, so a bar inside a Renowned Casino
## and a telescope inside a Hall are dedicated, while a
## multi-purpose room is dedicated to nothing. A machine that
## fills no need (a chair, a lamp, life support) is never a
## dedication. Medical machines are the exception: they fill
## no guest need, but a medical bed in a Medbay is dedicated
## at any Medbay tier (tiered room type since 2026-12-15;
## room_type is "Medbay" at every tier, the tier lives in
## quality_tier), as it was when dedication keyed on
## category. This matches
## the need-based room labels in room_map.gd.
func _is_dedicated_room(cell: Vector2i, machine: int) -> bool:
	var room := _rooms.room_at(cell)
	if room == null or room.room_type == "Multi-purpose":
		return false
	if machine == StationGrid.Machine.MEDICAL_BED or machine == StationGrid.Machine.MEDICAL_VENDING or machine == StationGrid.Machine.CRYOPOD:
		return room.room_type == "Medbay"
	var need := RoomMap.need_for_machine(machine)
	return not need.is_empty() and room.served_needs.has(need)


## The seat tiles around a multi-tile machine: the 4-directional
## neighbours of every footprint cell, deduped, excluding the
## footprint itself. Used for the big new machines (elegant table,
## gourmet kitchen, wine rack, liquor shelf), whose seats are the
## whole perimeter, not a hardcoded list. Rotation is honoured
## through the footprint (see StationGrid.machine_footprint): a
## horizontal 2-wide/4-tall elegant table gets seats above and
## below both columns and left and right of all four rows; a
## vertical one gets the transposed perimeter.
func _perimeter_seats(anchor: Vector2i, machine: int) -> Array[Vector2i]:
	var footprint := StationGrid.machine_footprint(machine, _grid.machine_facing(anchor))
	var in_footprint := {}
	for offset in footprint:
		in_footprint[anchor + offset] = true
	var out: Array[Vector2i] = []
	var seen := {}
	for offset in footprint:
		var base: Vector2i = anchor + offset
		for d in DIRS:
			var n: Vector2i = base + d
			if in_footprint.has(n):
				continue
			if seen.has(n):
				continue
			seen[n] = true
			out.append(n)
	return out


## Seat tiles for a machine at `anchor`: the floor tiles an agent
## sits on to use it, instead of standing on the POI. Sabacc has
## the 8 edge-adjacent tiles around the 2x2 block (capacity 4);
## holo-chess has the 4 tiles around its single tile (capacity 2);
## holovision has the 4 long-side tiles (capacity 1): above and
## below either of its two tiles when horizontal, left and right
## when vertical. The orientation is the stored facing (see
## StationGrid.machine_facing), so the seat rule always matches
## how the set was built.
## Dining tables, telescopes, kitchens, bars, jukeboxes, beer
## fridges and rec consoles are used from any of the 4 tiles
## around their single tile. (The rec console arm was missing
## until 2026-12-15: uses_adjacent_seat claimed a seat, this
## function returned none, _best_seat always failed, and staff
## never used a console. Every adjacent-seat machine needs an
## arm here — sim_staff_items.py now checks the two lists
## against each other.) The big machines (elegant table, large table, gourmet
## kitchen, wine rack, liquor shelf) are used from their whole
## perimeter (see _perimeter_seats). On-tile machines (beds, double
## beds, medical beds, toilets, showers) return no seats.
func _default_seats_for_facility(anchor: Vector2i, machine: int) -> Array[Vector2i]:
	var seats: Array[Vector2i] = []
	match machine:
		StationGrid.Machine.SABACC:
			seats = [
				anchor + Vector2i(0, -1), anchor + Vector2i(1, -1),
				anchor + Vector2i(0, 2), anchor + Vector2i(1, 2),
				anchor + Vector2i(-1, 0), anchor + Vector2i(-1, 1),
				anchor + Vector2i(2, 0), anchor + Vector2i(2, 1),
			]
		StationGrid.Machine.HOLO_CHESS:
			seats = [
				anchor + Vector2i(0, -1), anchor + Vector2i(0, 1),
				anchor + Vector2i(-1, 0), anchor + Vector2i(1, 0),
			]
		StationGrid.Machine.HOLOVISION:
			if _grid.machine_is_vertical(anchor):
				seats = [
					anchor + Vector2i(-1, 0), anchor + Vector2i(-1, 1),
					anchor + Vector2i(1, 0), anchor + Vector2i(1, 1),
				]
			else:
				seats = [
					anchor + Vector2i(0, -1), anchor + Vector2i(1, -1),
					anchor + Vector2i(0, 1), anchor + Vector2i(1, 1),
				]
		StationGrid.Machine.COFFEE, StationGrid.Machine.NUTS, StationGrid.Machine.BASIC_TABLE, StationGrid.Machine.TELESCOPE, StationGrid.Machine.KITCHEN, StationGrid.Machine.BAR, StationGrid.Machine.JUKEBOX, StationGrid.Machine.BEER_FRIDGE, StationGrid.Machine.REC_CONSOLE:
			seats = [
				anchor + Vector2i(0, -1), anchor + Vector2i(0, 1),
				anchor + Vector2i(-1, 0), anchor + Vector2i(1, 0),
			]
		StationGrid.Machine.ELEGANT_TABLE, StationGrid.Machine.LARGE_TABLE, StationGrid.Machine.GOURMET_KITCHEN, StationGrid.Machine.WINE_RACK, StationGrid.Machine.LIQUOR_SHELF:
			seats = _perimeter_seats(anchor, machine)
	return seats


## The seat tiles for a machine at `anchor`, after chairs. A chair
## placed on a seat tile decides where the use happens: when any
## seat has a chair, only the chaired seats are used — a chair
## above a telescope means it is always used from that tile, two
## chairs around a holo-chess board are the two seats. A chair on
## a tile that is not a seat for this machine (the short end of a
## holovision set, say) is ignored — the side rules still win.
## Chairs never wear, so a chair always decides the seats while
## it stands there. With no chairs, every default seat is used,
## exactly as before.
func _seats_for_facility(anchor: Vector2i, machine: int) -> Array[Vector2i]:
	var seats := _default_seats_for_facility(anchor, machine)
	# A surface overlay occupies its segment: seats beside that
	# tile are displaced for dining/bar use (coffee Matt
	# 2026-12-26, lamp 2026-12-30, any overlay since the stand
	# generalisation 2026-12-30). On a 1x1 table/bar every seat
	# is beside the only segment, so the stand has no seats at
	# all and can never be chosen as a dining/bar facility.
	if StationGrid.is_coffee_surface(machine):
		var kept: Array[Vector2i] = []
		for seat in seats:
			var displaced := false
			for d in DIRS:
				var n: Vector2i = seat + d
				if _grid.has_surface_overlay(n) and _grid.machine_anchor(n) == anchor:
					displaced = true
			if not displaced:
				kept.append(seat)
		seats = kept
	# An overlay on a chair/sofa segment occupies that seat: it
	# neither pins nor serves as a seat (lamp Matt 2026-12-30,
	# generalised to any overlay the same day).
	var unoccupied: Array[Vector2i] = []
	for seat in seats:
		if not _grid.has_surface_overlay(seat):
			unoccupied.append(seat)
	seats = unoccupied
	var chaired: Array[Vector2i] = []
	for seat in seats:
		if StationGrid.is_chair(_grid.get_machine(seat)):
			chaired.append(seat)
	if not chaired.is_empty():
		return chaired
	return seats


## Every chair that is not a seat for any adjacent-use machine:
## the free chairs agents may wander to and sit on for a while.
## A chair next to a bed is unassociated (beds have no seats);
## a chair next to a dining table, telescope, kitchen, game, bar
## or jukebox is a seat for that machine, not a wander destination.
## Any chair type counts (plain, elegant, sofa, barstool): a
## barstool next to a bar and an elegant chair next to an elegant
## table pin seats exactly like a plain chair.
func _unassociated_chair_cells() -> Array[Vector2i]:
	var associated := {}
	for a in _grid.machine_anchors():
		var anchor: Vector2i = a
		var machine: int = _grid.get_machine(anchor)
		if not StationGrid.uses_adjacent_seat(machine):
			continue
		for seat in _default_seats_for_facility(anchor, machine):
			if StationGrid.is_chair(_grid.get_machine(seat)):
				associated[seat] = true
	var out: Array[Vector2i] = []
	for c in _grid.machine_cells():
		var cell: Vector2i = c
		if not StationGrid.is_chair(_grid.get_machine(cell)):
			continue
		if _grid.has_surface_overlay(cell):
			continue  # an overlay occupies that seat segment
		if not associated.has(cell):
			out.append(cell)
	return out


## The nearest free, reachable seat for a machine at `anchor`,
## or {} when every seat is taken, unbreathable, or unreachable.
## The returned dict is {"seat": Vector2i, "path": Array[Vector2i]}.
func _best_seat(anchor: Vector2i, machine: int) -> Dictionary:
	var best := {}
	var best_len := 1000000
	for seat in _seats_for_facility(anchor, machine):
		if _grid.get_tile(seat) != StationGrid.Tile.FLOOR:
			continue
		# A seat tile may hold a chair — that is the point of the
		# chair — but no other machine: a seat on a bed or table
		# is not a seat at all. Any chair type counts (plain,
		# elegant, sofa, barstool).
		var seat_machine := _grid.get_machine(seat)
		if seat_machine != StationGrid.Machine.NONE and not StationGrid.is_chair(seat_machine):
			continue
		if not _seat_is_breathable(seat):
			continue
		if _reservations != null and not _reservations.is_tile_free(seat, agent_id()):
			continue
		var path := _path_to(seat)
		if path.is_empty() and seat != _current_cell:
			continue
		if path.size() < best_len:
			best_len = path.size()
			best = {"seat": seat, "path": path}
	return best


## The nearest free footprint tile of the double bed at `anchor`,
## or {} when every half is taken or unreachable. A double bed
## sleeps two, one on each half: the POI claim is shared (capacity
## 2), but each sleeper stands on their own half, claimed as a
## tile, so the second guest never ends up on the first guest's
## half. The reservation check does the skipping: a half the first
## sleeper occupies is not free, so it is never picked. Returns
## {"tile": Vector2i, "path": Array[Vector2i]}.
func _best_bed_tile(anchor: Vector2i, machine: int = StationGrid.Machine.DOUBLE_BED) -> Dictionary:
	var best := {}
	var best_len := 1000000
	# CRYOPOD_USE_POINT (Matt, 2026-12-28): the pod's use tile is
	# its bottom-middle footprint tile, not nearest/anchor.
	var offsets := StationGrid.machine_footprint(machine, _grid.machine_facing(anchor))
	if machine == StationGrid.Machine.CRYOPOD:
		var max_y := 0
		var max_x := 0
		for o in offsets:
			max_y = maxi(max_y, o.y)
			max_x = maxi(max_x, o.x)
		offsets = [Vector2i(max_x / 2, max_y)]
	for offset in offsets:
		var tile: Vector2i = anchor + offset
		if _reservations != null and not _reservations.is_tile_free(tile, agent_id()):
			continue
		var path := _path_to(tile)
		if path.is_empty() and tile != _current_cell:
			continue
		if path.size() < best_len:
			best_len = path.size()
			best = {"tile": tile, "path": path}
	return best


## Coffee buff state (Matt, 2026-12-26).
## True when the facility being headed to / used is gone. Coffee
## is an overlay, so its tile's machine is the table/bar under it.
func _use_target_gone() -> bool:
	if _use_machine == StationGrid.Machine.COFFEE:
		return not _grid.has_coffee(_target_cell)
	return _grid.get_machine(_target_cell) != _use_machine


func coffee_buffed() -> bool:
	return _coffee_timer > 0.0


## Low-rest consequences pause while buffed and while debt lands.
func coffee_consequences_paused() -> bool:
	return _coffee_timer > 0.0 or _coffee_landing > 0.0


func coffee_speed_multiplier() -> float:
	return COFFEE_SPEED_MULT if _coffee_timer > 0.0 else 1.0


func start_coffee_buff() -> void:
	_coffee_timer = COFFEE_BUFF_TIME
	_coffee_debt = 0.0
	_coffee_landing = 0.0


## Sleep forgives the debt (and ends the buff).
func clear_coffee_buff() -> void:
	_coffee_timer = 0.0
	_coffee_debt = 0.0
	_coffee_landing = 0.0


## Coffee expiry for an agent whose rest never decays (a guest
## whose purpose does not demand rest): decay_rest() is never
## called for them, so the buff timer ticks here instead. No
## debt accrues — their rest stays pinned at 100 — so expiry is
## clean, with no landing phase. Marker: tick_coffee_expiry.
func tick_coffee_expiry(delta: float) -> void:
	if _coffee_timer > 0.0:
		_coffee_timer = maxf(0.0, _coffee_timer - delta)


## Rest decay for one tick, coffee-aware: while buffed the decay
## that would have happened accrues as debt (piecewise rate at
## the would-be rest value, capped at current rest); at expiry
## the debt lands evenly over COFFEE_DEBT_LAND_TIME. Called by
## subclasses instead of decaying rest directly. When rest is
## being refilled by sleep the caller does not call this, and
## starting sleep clears the buff (clear_coffee_buff).
func decay_rest(delta: float) -> void:
	if _coffee_timer > 0.0:
		_coffee_timer -= delta
		var would_be: float = maxf(0.0, rest - _coffee_debt)
		_coffee_debt = minf(rest, _coffee_debt + rest_decay_rate(would_be) * delta)
		if _coffee_timer <= 0.0:
			_coffee_timer = 0.0
			_coffee_landing = COFFEE_DEBT_LAND_TIME if _coffee_debt > 0.0 else 0.0
		return
	if _coffee_landing > 0.0:
		var step: float = minf(_coffee_debt, _coffee_debt * delta / _coffee_landing)
		rest = maxf(0.0, rest - step)
		_coffee_debt -= step
		_coffee_landing -= delta
		if _coffee_landing <= 0.0 or _coffee_debt <= 0.001:
			if _coffee_debt > 0.0:
				rest = maxf(0.0, rest - _coffee_debt)
			_coffee_debt = 0.0
			_coffee_landing = 0.0
		return
	rest = maxf(0.0, rest - rest_decay_rate(rest) * delta)


func reset_hygiene_counts() -> void:
	_hygiene_toilet_today = 0
	_hygiene_shower_today = 0


## Hygiene: toilets and showers are usable machines granting a
## non-need satisfaction boost, sought when content (see
## _start_wander in the subclasses). A 10% chance when wandering,
## capped per day (shower 1/day, toilet 3/day). Showers are the
## rarer treat, so a shower is preferred when both are available
## and under cap; when the preferred kind has no usable machine,
## fall back to the other kind when it is under cap.
## Returns true when the agent is now heading to (or already on)
## a toilet/shower: the POI + tile are claimed, _target_cell /
## _use_machine / _use_need are set, and _path is the walk there.
## The caller sets the state (TO_FACILITY, or USING when already
## there) — agent.gd does not know the subclass State enum.
func _try_hygiene() -> bool:
	if randf() >= HYGIENE_CHANCE:
		return false
	if _hygiene_shower_today >= SHOWER_CAP_PER_DAY and _hygiene_toilet_today >= TOILET_CAP_PER_DAY:
		return false
	var kinds: Array[int] = []
	if _hygiene_shower_today < SHOWER_CAP_PER_DAY:
		kinds.append(StationGrid.Machine.SHOWER)
	if _hygiene_toilet_today < TOILET_CAP_PER_DAY:
		kinds.append(StationGrid.Machine.TOILET)
	for machine in kinds:
		var cell := _find_hygiene_machine(machine)
		if cell == NONE_CELL:
			continue
		if not _claim_facility(cell):
			continue
		_target_cell = cell
		_use_machine = machine
		_use_need = ""
		_scheduled_sleep = false  # a hygiene use is never a scheduled sleep
		_meal_kind = ""
		_drink_kind = ""
		_path = _path_to(cell)
		_path_index = 0
		return true
	return false


## The nearest usable toilet/shower of `machine` kind (on, powered,
## not worn, breathable for this agent, free tile, reachable), or
## NONE_CELL when none is usable. Toilets and showers never wear,
## so the worn check is a safety net, not a rule.
## Coffee: like hygiene, sought while wandering (more eagerly
## when tired), never while already buffed or landing debt (no
## refresh). Claims the coffee machine tile and an adjacent seat;
## seats beside a free table/bar surface are preferred so the cup
## can sit on it, otherwise the cup is in hand (consume anywhere).
func _try_coffee() -> bool:
	if coffee_consequences_paused():
		return false
	var chance: float = COFFEE_CHANCE_TIRED if rest < COFFEE_TIRED_REST else COFFEE_CHANCE
	if randf() >= chance:
		return false
	var best_cell := NONE_CELL
	var best_seat := NONE_CELL
	var best_path: Array[Vector2i] = []
	var best_score := 1000000
	for c in _grid.coffee_cells():
		var cell: Vector2i = c
		if _grid.coffee_uses(cell) <= 0 or _grid.coffee_broken(cell) or not _grid.coffee_on(cell):
			continue
		if _power != null and not _power.is_coffee_powered(cell):
			continue
		if _grid.has_surface_mess(cell):
			continue
		if _reservations != null and not _reservations.is_facility_free(cell, agent_id()):
			continue
		for seat in _seats_for_facility(cell, StationGrid.Machine.COFFEE):
			if _grid.get_tile(seat) != StationGrid.Tile.FLOOR:
				continue
			var seat_machine := _grid.get_machine(seat)
			if seat_machine != StationGrid.Machine.NONE and not StationGrid.is_chair(seat_machine):
				continue
			if not _seat_is_breathable(seat):
				continue
			if _reservations != null and not _reservations.is_tile_free(seat, agent_id()):
				continue
			var path := _path_to(seat)
			if path.is_empty() and seat != _current_cell:
				continue
			# Prefer a seat beside a free table/bar surface.
			var score: int = path.size() * 2
			if _coffee_surface_beside(seat, cell) == NONE_CELL:
				score += 100
			if score < best_score:
				best_score = score
				best_cell = cell
				best_seat = seat
				best_path = path
	if best_cell == NONE_CELL:
		return false
	if not _claim_facility_and_seat(best_cell, best_seat, StationGrid.Machine.COFFEE):
		return false
	_target_cell = best_cell
	_seat_cell = best_seat
	_use_machine = StationGrid.Machine.COFFEE
	_use_need = ""
	_scheduled_sleep = false
	_meal_kind = ""
	_drink_kind = ""
	_coffee_surface = _coffee_surface_beside(best_seat, best_cell)
	_path = best_path
	_path_index = 0
	return true


## A free table/bar surface anchor beside `seat` (not the coffee
## machine's own tile, which it occupies), or NONE_CELL.
func _coffee_surface_beside(seat: Vector2i, coffee_cell: Vector2i) -> Vector2i:
	for d in DIRS:
		var n: Vector2i = seat + d
		if n == coffee_cell:
			continue
		if StationGrid.is_coffee_surface(_grid.get_machine(n)) and not _grid.has_surface_mess(n) and not _grid.has_surface_overlay(n):
			return _grid.machine_anchor(n)
	return NONE_CELL


## Show the coffee cup: on the preferred surface tile nearest the
## seat, else in hand (displayed on the agent's tile).
func _show_coffee_cup() -> void:
	if _grid == null:
		return
	if _coffee_surface != NONE_CELL:
		var display := _coffee_surface
		var best_dist := 999999
		for c in _grid.machine_footprint_cells(_coffee_surface):
			if _grid.has_surface_overlay(c):
				continue
			var dist: int = abs(c.x - _current_cell.x) + abs(c.y - _current_cell.y)
			if dist < best_dist:
				best_dist = dist
				display = c
		_grid.add_serving(agent_id(), "coffee", 1, _coffee_surface, display, _current_cell)
	else:
		_grid.add_serving(agent_id(), "coffee", 1, _target_cell, _current_cell, _current_cell)


func _find_hygiene_machine(machine: int) -> Vector2i:
	var best := NONE_CELL
	var best_len := 1000000
	for c in _grid.machine_anchors():
		if _grid.get_machine(c) != machine:
			continue
		if not _is_machine_usable(c):
			continue
		if _grid.is_worn(c):
			continue
		if not _seat_is_breathable(c):
			continue
		if _reservations != null and not _reservations.is_tile_free(c, agent_id()):
			continue
		var path := _path_to(c)
		if path.is_empty() and c != _current_cell:
			continue
		if path.size() < best_len:
			best_len = path.size()
			best = c
	return best


func _claim_tile_only(cell: Vector2i) -> bool:
	if _reservations == null:
		_claimed_tile = cell
		return true
	if cell == _claimed_tile and _reservations.tile_holder(cell) == agent_id():
		return true
	if not _reservations.try_claim_tile(cell, agent_id()):
		return false
	var old_tile := _claimed_tile
	var old_facility := _claimed_facility
	_claimed_tile = cell
	if old_tile != NONE_CELL and old_tile != cell:
		_reservations.release_tile(old_tile, agent_id())
	if old_facility != NONE_CELL and old_facility != cell:
		_reservations.release_facility(old_facility, agent_id())
		_claimed_facility = NONE_CELL
	return true


func _claim_facility(cell: Vector2i) -> bool:
	if _reservations == null:
		_claimed_facility = cell
		_claimed_tile = cell
		return true
	if cell == _claimed_facility and _reservations.is_facility_free(cell, agent_id()):
		return _claim_tile_only(cell)
	if not _reservations.try_claim_facility_and_tile(cell, agent_id()):
		return false
	var old_tile := _claimed_tile
	var old_facility := _claimed_facility
	_claimed_facility = cell
	_claimed_tile = cell
	if old_tile != NONE_CELL and old_tile != cell:
		_reservations.release_tile(old_tile, agent_id())
	if old_facility != NONE_CELL and old_facility != cell:
		_reservations.release_facility(old_facility, agent_id())
	return true


## Claim a POI slot on a multi-agent facility and its seat tile
## together (sabacc, holo-chess, holovision: the agent sits on an
## adjacent seat, not on the POI). The POI slot is shared up to the
## machine's capacity; the seat tile is exclusive. If either claim
## fails, nothing new is held. Re-claiming the same POI and seat
## is a no-op.
func _claim_facility_and_seat(cell: Vector2i, seat: Vector2i, machine: int) -> bool:
	if _reservations == null:
		_claimed_facility = cell
		_claimed_tile = seat
		return true
	if cell == _claimed_facility and seat == _claimed_tile and _reservations.tile_holder(seat) == agent_id() and _reservations.is_facility_free(cell, agent_id(), StationGrid.facility_capacity(machine)):
		return true
	if not _reservations.try_claim_facility_and_seat(cell, seat, agent_id(), StationGrid.facility_capacity(machine)):
		return false
	var old_tile := _claimed_tile
	var old_facility := _claimed_facility
	_claimed_facility = cell
	_claimed_tile = seat
	if old_tile != NONE_CELL and old_tile != seat:
		_reservations.release_tile(old_tile, agent_id())
	if old_facility != NONE_CELL and old_facility != cell:
		_reservations.release_facility(old_facility, agent_id())
	return true


## Claim a POI slot and a separate stand tile together (repair and
## cook jobs: the agent works from an adjacent tile, not on the
## POI). Same claim shape as _claim_facility_and_seat — the POI
## slot is shared up to the machine's capacity, the tile is
## exclusive — just named for the job, not a seat.
func _claim_facility_and_tile(cell: Vector2i, tile: Vector2i, machine: int) -> bool:
	return _claim_facility_and_seat(cell, tile, machine)


func _release_all_claims() -> void:
	if _reservations != null:
		if _claimed_facility != NONE_CELL:
			_reservations.release_facility(_claimed_facility, agent_id())
		if _claimed_tile != NONE_CELL:
			_reservations.release_tile(_claimed_tile, agent_id())
		_reservations.release_all(agent_id())
	_claimed_facility = NONE_CELL
	_claimed_tile = NONE_CELL
	# Leaving a game drops the agent out of its session: Main
	# erases a session with no players, so a departing or dying
	# player never holds a game open.
	_game_anchor = NONE_CELL
	_game_id = 0
	_seat_cell = NONE_CELL
	if _grid != null:
		_grid.remove_serving(agent_id())  # serving icon ends with the use



## Claim the tile this agent is standing on.
func _claim_current_tile() -> bool:
	return _claim_tile_only(_current_cell)


## Standing-tile invariant (Matt, 2026-12-16: staff and guests
## ended up standing on the same tile). Destination claims were
## already exclusive, but many stationary paths released every
## claim and then stood still — staff idle after a job or use,
## a collapsed or shut-down member, a guest chatting or petting
## after a release, a trader fighting from a seat — so another
## agent could claim that tile as its destination and arrive on
## top of them. Subclasses call this every frame in stationary
## states: it (re)takes the current tile's claim, and when
## another agent already holds it, claims a neighbouring tile
## and sets _path to step aside. Returns true only when a
## step-aside walk was set up; the caller picks the walking
## state (WANDER, or TO_JOB for a hunter/fighter, or stays in
## TANTRUM/FIGHTING where those ticks walk the path).
##
## Passing through a tile en route stays allowed: moving states
## never call this. Using/working agents are not stationary
## callers and stand on their claimed seat/work tile; if a
## facility claim somehow does not cover the current tile (a
## chat interrupting the walk to it), claiming the current
## tile releases that abandoned destination claim.
## `may_step_aside` is false for agents that cannot move
## (collapsed, shut down, arriving, boarding): they claim the
## tile if free and otherwise stay, retrying next frame.
## `same_room_only` keeps stock/applicant staff inside the
## dock/airlock they are waiting in. When no neighbouring tile
## is free the search retries every STANDING_CLAIM_RETRY
## seconds instead of pathfinding every frame.
func _ensure_standing_claim(delta: float, may_step_aside: bool = true, same_room_only: bool = false) -> bool:
	if _grid == null or _current_cell == NONE_CELL:
		return false
	if _claimed_tile == _current_cell and (_reservations == null or _reservations.tile_holder(_current_cell) == agent_id()):
		_standing_claim_retry = 0.0
		return false
	if _claim_current_tile():
		_standing_claim_retry = 0.0
		return false
	if not may_step_aside:
		return false
	_standing_claim_retry -= delta
	if _standing_claim_retry > 0.0:
		return false
	_standing_claim_retry = STANDING_CLAIM_RETRY
	var my_room: RoomMap.Room = _rooms.room_at(_current_cell) if _rooms != null else null
	if same_room_only and my_room == null:
		return false
	var candidates: Array = []
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
			Vector2i.UP + Vector2i.RIGHT, Vector2i.UP + Vector2i.LEFT,
			Vector2i.DOWN + Vector2i.RIGHT, Vector2i.DOWN + Vector2i.LEFT]:
		var cell: Vector2i = _current_cell + d
		if not _grid.in_bounds(cell):
			continue
		if _grid.get_machine(cell) != StationGrid.Machine.NONE:
			continue
		if not _is_nav_walkable(cell):
			continue
		if not _seat_is_breathable(cell):
			continue
		if _reservations != null and not _reservations.is_tile_free(cell, agent_id()):
			continue
		var cell_room: RoomMap.Room = _rooms.room_at(cell) if _rooms != null else null
		var same_room: bool = my_room != null and cell_room != null and cell_room.id == my_room.id
		if same_room_only and not same_room:
			continue
		var path := _path_to(cell)
		if path.is_empty():
			continue
		# Prefer staying in the room, then plain floor over a
		# doorway/ring tile, then orthogonal over diagonal, then
		# the shortest walk. Scores are ints: abs()/path sizes
		# from Variant sources would not infer.
		var score: int = path.size()
		if not same_room:
			score += 10
		if _grid.get_tile(cell) != StationGrid.Tile.FLOOR:
			score += 5
		if d.x != 0 and d.y != 0:
			score += 2
		candidates.append({"cell": cell, "path": path, "score": score})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["score"]) < int(b["score"]))
	for entry_v in candidates:
		var entry: Dictionary = entry_v
		var cell: Vector2i = entry["cell"]
		if not _claim_tile_only(cell):
			continue
		_target_cell = cell
		_use_need = ""
		_use_machine = StationGrid.Machine.NONE
		_seat_cell = NONE_CELL
		_path = entry["path"]
		_path_index = 0
		_standing_claim_retry = 0.0
		return true
	return false

## Pick a random plain-wander destination from the valid set:
## breathable room cells with no machine, outside airlocks (and
## outside the cargo dock when `exclude_cargo_dock`), not the
## current tile, not claimed by another agent. Claims the tile
## and sets _target_cell/_path; the caller sets its walking
## state and thought. Returns false when no candidate is
## reachable/claimable.
##
## Sampling the whole 200x200 grid instead (the old guest/trader
## code, 10 tries) almost never lands on station floor, so
## plain wandering effectively never happened — only the chair
## branch, which enumerates real chairs, ever moved anyone
## (Matt playtest, 2026-12-16). Cats and rats already pick from
## rooms for exactly this reason. Candidates are collected from
## room cells (all floor by construction), shuffled, and at
## most 10 are path-checked, so cost is bounded by station size
## once per wander pick, not per frame.
func _try_random_wander_tile(exclude_cargo_dock: bool) -> bool:
	if _grid == null or _rooms == null:
		return false
	var candidates: Array[Vector2i] = []
	for room in _rooms.rooms:
		if room.is_airlock or (exclude_cargo_dock and room.is_cargo_dock):
			continue
		if not room.is_breathable():
			continue
		for c in room.cells:
			if c == _current_cell:
				continue
			if _grid.get_machine(c) != StationGrid.Machine.NONE:
				continue
			if _reservations != null and not _reservations.is_tile_free(c, agent_id()):
				continue
			candidates.append(c)
	candidates.shuffle()
	var tries: int = mini(10, candidates.size())
	for i in tries:
		var c: Vector2i = candidates[i]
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
		return true
	return false


## Free every claim this guest holds. Main calls this before freeing
## a dead guest; _die() already calls it too, so calling twice is safe.
func release_all_claims() -> void:
	_release_all_claims()


func _update_doors_for_cell(cell: Vector2i) -> void:
	# Close the door we just left, open the door we just entered.
	# _current_cell is updated in _process before this runs, so track
	# the previous cell in a static-like member via the door set:
	# simpler and robust: close any of my doors I am no longer on,
	# open the door I am standing on.
	_close_my_doors_except(cell)
	if _grid.get_tile(cell) == StationGrid.Tile.DOOR and not _grid.is_door_open(cell):
		_grid.set_door_open(cell, true)
		_doors_opened_by_me[cell] = true


func _close_my_doors_except(keep: Vector2i) -> void:
	var to_close: Array[Vector2i] = []
	for c in _doors_opened_by_me.keys():
		if c != keep:
			to_close.append(c)
	for c in to_close:
		_doors_opened_by_me.erase(c)
		if (_grid.get_tile(c) == StationGrid.Tile.DOOR or _grid.get_tile(c) == StationGrid.Tile.STAFF_DOOR) and _grid.is_door_open(c):
			_grid.set_door_open(c, false)


## Trashcan mess prevention (Matt, 2026-12-16; chance raised
## 1/3 -> 1/2 on 2026-12-24): a mess that
## would spawn in a room with a working trashcan is prevented
## with this probability. Multiple cans never stack — one roll
## per mess however many cans the room holds; the prevented mess
## fills ONE can (the first working one found), and at its wear
## limit (10) that can is full until staff empty it.
const TRASHCAN_PREVENT_CHANCE := 1.0 / 2.0


## The first working (not full/worn, not switched off by a
## click toggle) trashcan in the room
## containing `cell`, or NONE_CELL. Room-scoped: a can in the
## next room does nothing for this mess.
func _working_trashcan_in_room(cell: Vector2i) -> Vector2i:
	var room := _rooms.room_at(cell)
	if room == null:
		return NONE_CELL
	for c in room.cells:
		if _grid.get_machine(c) == StationGrid.Machine.TRASHCAN and not _grid.is_worn(c) and _grid.is_machine_on(c):
			return c
	return NONE_CELL


## Serving icon (Matt, 2026-12-26): while consuming, one of the
## five sprites for that food/drink type sits on the surface tile
## nearest the agent's seat, chosen at random, no rotation.
## Cleared by _release_all_claims when the use ends any way.
func _show_serving(kind: String) -> void:
	if _grid == null or _target_cell == NONE_CELL:
		return
	var display := _target_cell
	var best_dist := 999999
	for c in _grid.machine_footprint_cells(_target_cell):
		var d: int = abs(c.x - _current_cell.x) + abs(c.y - _current_cell.y)
		if d < best_dist:
			best_dist = d
			display = c
	_grid.add_serving(agent_id(), kind, randi_range(1, 5), _target_cell, display, _current_cell)


## Mess surface split (Matt, 2026-12-26): a completed meal/drink
## leaves its mess on the surface (plate/drink sprite, blocks
## that table/bar until cleaned) half the time, on a random
## adjacent floor tile (mess_floor) the other half. Slob mess has
## no surface and is always floor. Before the mess lands, the
## room's trashcan gets its one prevention roll (1-in-2, see
## TRASHCAN_PREVENT_CHANCE) whichever surface was rolled.
const SURFACE_MESS_CHANCE := 0.5


func _leave_mess(from_slob: bool = false, surface_cell: Vector2i = NONE_CELL, surface_kind: int = StationGrid.MessKind.PLATE) -> void:
	var on_surface: bool = not from_slob and surface_cell != NONE_CELL and randf() < SURFACE_MESS_CHANCE
	if on_surface:
		var can := _working_trashcan_in_room(surface_cell)
		if can != NONE_CELL and randf() < TRASHCAN_PREVENT_CHANCE:
			_grid.add_wear(can)
			return
		var display := surface_cell
		var best_dist := 999999
		for c in _grid.machine_footprint_cells(surface_cell):
			var d: int = abs(c.x - _current_cell.x) + abs(c.y - _current_cell.y)
			if d < best_dist:
				best_dist = d
				display = c
		_grid.add_mess(surface_cell, surface_kind, display)
		return
	var dirs: Array[Vector2i] = DIRS.duplicate()
	dirs.shuffle()
	for d in dirs:
		var c := _current_cell + d
		if not _grid.in_bounds(c):
			continue
		if _grid.get_tile(c) != StationGrid.Tile.FLOOR:
			continue
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		var can := _working_trashcan_in_room(c)
		if can != NONE_CELL and randf() < TRASHCAN_PREVENT_CHANCE:
			_grid.add_wear(can)
			return
		_grid.add_mess(c)
		if from_slob:
			_note_slob_mess(c)
		return


func _update_facing(step: Vector2) -> void:
	# All agent art faces right. Moving right or up keeps it;
	# moving left or down flips it. Standing still keeps the
	# last facing. With diagonal movement (2026-12-20) the
	# dominant axis decides, with hysteresis: the horizontal
	# sign decides unless the vertical component is clearly
	# dominant (more than FACING_HYSTERESIS times the
	# horizontal), so a pure diagonal faces its horizontal
	# direction and a near-vertical step with a small sideways
	# residual does not flicker the sprite. The step vector's
	# component ratio is constant along a straight segment, so
	# facing cannot change mid-segment either way.
	if step == Vector2.ZERO:
		return
	if absf(step.y) > absf(step.x) * FACING_HYSTERESIS:
		_facing_right = step.y < 0.0
	elif step.x != 0.0:
		_facing_right = step.x > 0.0


## Main pushes the darkness tint for the cell this agent
## stands on, every frame; redraw only when it actually
## changes (crossing a tile boundary, a light toggling), so
## a standing agent in steady light costs nothing.
func set_light_tint(tint: Color) -> void:
	if tint != _light_tint:
		_light_tint = tint
		queue_redraw()


func _draw_agent_sprite(texture: Texture2D) -> void:
	# 32x32 art, centred on the agent, drawn in _draw so the
	# dead X and the shout still draw over it.
	# Flipped with a -1 x-scale around the agent's centre when
	# facing left; the transform is reset before returning, so
	# nothing drawn after it is flipped. The sprite's only tint
	# is the light tint, so the agent darkens and colours with
	# the room light (Matt, 2026-12-14); state/task colours
	# were dumped the same day — they read badly under the
	# lighting.
	var rect := Rect2(Vector2(-16, -16), Vector2(32, 32))
	if not _facing_right:
		draw_set_transform(Vector2.ZERO, 0.0, Vector2(-1, 1))
	draw_texture_rect(texture, rect, false, _light_tint)
	if not _facing_right:
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Text for the under-sprite name label: first name only
## (Matt, 2026-12-23). Staff overrides for bots, whose
## designation ("Unit 1") is meaningless truncated.
func _name_label_text() -> String:
	if agent_name.is_empty():
		return ""
	return agent_name.split(" ")[0]


## First-name label centred under the sprite (Matt,
## 2026-12-23), RimWorld-style. White with a black outline so
## it reads on lit floor and dark space alike; deliberately
## NOT light-tinted — like the dead X and chat bubbles, it is
## UI over the world, not part of the lit scene. World-space
## text, so it scales with camera zoom like the room labels.
## Called from guest/staff/trader _draw after the body; cats,
## rats and raiders never call it.
func _draw_name_label() -> void:
	var text := _name_label_text()
	if text.is_empty():
		return
	var font := ThemeDB.fallback_font
	var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_LABEL_FONT_SIZE).x
	var pos := Vector2(-width * 0.5, NAME_LABEL_BASELINE_Y)
	draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_LABEL_FONT_SIZE, 4, Color.BLACK)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, NAME_LABEL_FONT_SIZE, Color.WHITE)


## Main sets this on the double-click focused (camera-followed)
## agent only; every other agent's path stays hidden (Matt,
## 2026-12-20). Redraws on change so the line appears/vanishes
## with the focus, not on the next movement tick.
func set_path_visible(visible: bool) -> void:
	if visible != _path_visible:
		_path_visible = visible
		queue_redraw()


## Overhead speech (Matt, 2026-12-21; bubble form 2026-12-23):
## a brief shout — something they would actually say out loud
## ("Thief!", "Let's fight!", "No air!") — rendered as a speech
## bubble with a glyph (SHOUT_GLYPHS), never bare text, so it
## shares one visual system with chat bubbles. The thought
## activity line lives in the inspector and People tab instead.
## A repeat of the same text is held off by SHOUT_COOLDOWN, and
## "Raiders!" is capped station-wide so the whole crew does not
## chorus it. A new shout replaces the current one at once.
func say(text: String) -> void:
	if float(_shout_cooldowns.get(text, 0.0)) > 0.0:
		return
	if text == "Raiders!":
		var shouting := 0
		for group in ["guests", "staff", "traders"]:
			for other in get_tree().get_nodes_in_group(group):
				if other != self and other.is_shouting("Raiders!"):
					shouting += 1
		if shouting >= RAIDERS_SHOUT_CAP:
			return
	shout = text
	_shout_timer = SHOUT_DURATION
	_shout_cooldowns[text] = SHOUT_COOLDOWN
	_ensure_chat_bubble()  # trader never chats, so the bubble may not exist yet
	_redraw_chat_bubble()


func is_shouting(text: String) -> bool:
	return shout == text and _shout_timer > 0.0


## Called first thing from each subclass _process, dead or not,
## so a shout always expires on time and never sticks to a corpse.
func _tick_shout(delta: float) -> void:
	if _shout_timer > 0.0:
		_shout_timer -= delta
		if _shout_timer <= 0.0:
			shout = ""
			_redraw_chat_bubble()
	for text in _shout_cooldowns.keys():
		var left: float = float(_shout_cooldowns[text]) - delta
		if left <= 0.0:
			_shout_cooldowns.erase(text)
		else:
			_shout_cooldowns[text] = left



# --- Proximity chats -------------------------------------------------------
# Overlay conversations (Matt, 2026-12-22): guest-guest,
# staff-staff and guest-staff, during activity/use/work, nobody
# stops. Agent owns pairing, timing, cooldowns and the bubble;
# subclasses own eligibility, mood, topic hints and outcomes via
# the hooks below. Trader inherits the defaults: never eligible.

func _chat_kind() -> String:
	return ""


func _chat_eligible() -> bool:
	return false


func _chat_mood() -> float:
	return recreation


func _chat_initiative_multiplier() -> float:
	return 1.0


func _chat_outcome_bonus() -> float:
	return 0.0


## Foodie personality hook (guests only): chatting in a room with
## a basic table is +0.1 good-chat chance, whichever kind the
## partner is. PERSONALITY_CHAT_DISPATCH (2026-12-30): this used
## to live only in Guest's guest-guest override, so a Foodie
## chatting with staff/trader got nothing.
func _chat_foodie() -> bool:
	return false


func _chat_funny_chance() -> float:
	return 0.15


func _chat_topic_hint() -> String:
	return ""


func _apply_chat_outcome(_good: bool, _glyph: String) -> void:
	pass


## True when seated/standing beside a table/bar surface whose
## connected surface carries a candle (Matt, 2026-12-30):
## +10% good-chat chance, once however many candles.
func _near_candle() -> bool:
	if _grid == null:
		return false
	for d in DIRS:
		var n: Vector2i = _current_cell + d
		if StationGrid.is_candle_surface(_grid.get_machine(n)) and _grid.candle_serves_surface(n):
			return true
	return false


## Generic good-chat chance: mood first (both happy best, anyone
## angry worst), subclass trait bonuses, room tier helps, mess
## hurts. Guest overrides with the exact old guest-guest formula
## when the partner is also a guest.
func _chat_good_chance(partner: Agent) -> float:
	var chance := 0.6
	var happy_me: bool = _chat_mood() >= 75.0
	var happy_them: bool = partner._chat_mood() >= 75.0
	var angry_me: bool = _chat_mood() < 25.0
	var angry_them: bool = partner._chat_mood() < 25.0
	if happy_me and happy_them:
		chance = 0.85
	elif happy_me or happy_them:
		chance = 0.7
	elif angry_me and angry_them:
		chance = 0.1
	elif angry_me or angry_them:
		chance = 0.25
	chance += _chat_outcome_bonus() + partner._chat_outcome_bonus()
	if _near_candle() or partner._near_candle():
		chance += 0.10  # candlelit table (Matt, 2026-12-30)
	chance += float(opinion_of(partner) + partner.opinion_of(self)) * 0.5 * OPINION_CHAT_ODDS_PER_POINT
	var room := _rooms.room_at(_current_cell)
	if room != null:
		if room.quality_tier > 0:
			chance += 0.05 * float(room.quality_tier)
		# Foodie over a meal (PERSONALITY_CHAT_DISPATCH): counted
		# identity, so a lamp/coffee stand is not a basic table.
		if _chat_foodie() or partner._chat_foodie():
			for c in room.cells:
				if _grid.counted_machine_at(c) == StationGrid.Machine.BASIC_TABLE:
					chance += 0.1
					break
		for c in room.cells:
			if _grid.has_mess(c):
				chance -= 0.1
				break
	return clampf(chance, 0.05, 0.95)


## Called from guest/staff _process (not trader). Ticks cooldowns
## and the outcome glyph, runs/cancels/finishes the active chat,
## and rolls for a new one. Cheap: the partner scan runs at most
## once per CHAT_ROLL_INTERVAL per agent and only on a passed
## chance roll, over the guests+staff groups.
func _tick_chat(delta: float) -> void:
	if _grid == null or _rooms == null:
		return
	_ensure_chat_bubble()
	_chat_cooldown = maxf(0.0, _chat_cooldown - delta)
	for key in _chat_pair_cooldowns.keys():
		var left: float = float(_chat_pair_cooldowns[key]) - delta
		if left <= 0.0:
			_chat_pair_cooldowns.erase(key)
		else:
			_chat_pair_cooldowns[key] = left
	if _chat_outcome_timer > 0.0:
		_chat_outcome_timer -= delta
		if _chat_outcome_timer <= 0.0:
			_chat_outcome_glyph = ""
			_redraw_chat_bubble()
	if _chat_partner != null:
		var partner = _chat_partner
		if not is_instance_valid(partner) or partner._chat_partner != self:
			_chat_partner = null
			_chat_speaker = false
			_redraw_chat_bubble()
			return
		if not _chat_initiator:
			return  # initiator owns timer/cancel/finish; both ticking would double-count
		_chat_timer += delta
		partner._chat_timer = _chat_timer
		if not _chat_eligible() or not partner._chat_eligible() or not _chat_still_close(partner):
			_cancel_chat()
			return
		var turn := int(_chat_timer / CHAT_SPEAKER_SWAP) % 2
		var i_speak: bool = (turn == 0) == _chat_initiator
		if i_speak != _chat_speaker:
			_chat_speaker = i_speak
			partner._chat_speaker = not i_speak
			_redraw_chat_bubble()
			partner._redraw_chat_bubble()
		if _chat_initiator and _chat_timer >= _chat_duration:
			_finish_chat()
		return
	if _chat_outcome_timer > 0.0 or _chat_cooldown > 0.0 or not _chat_eligible():
		return
	_chat_roll_timer -= delta
	if _chat_roll_timer > 0.0:
		return
	_chat_roll_timer = CHAT_ROLL_INTERVAL
	if randf() >= CHAT_CHANCE * _chat_initiative_multiplier():
		return
	_try_start_chat()


func _chat_still_close(partner: Agent) -> bool:
	var my_room := _rooms.room_at(_current_cell)
	var their_room := _rooms.room_at(partner._current_cell)
	if my_room == null or their_room == null or my_room.id != their_room.id:
		return false
	return maxi(absi(_current_cell.x - partner._current_cell.x), absi(_current_cell.y - partner._current_cell.y)) <= CHAT_CANCEL_TILES


func _try_start_chat() -> void:
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null or my_room.is_airlock or my_room.is_eva_airlock:
		return
	# Cargo dock chats only with the trader (their shop floor);
	# guest/staff pairs still do not chat in the dock.
	var dock_chat_ok: bool = _chat_kind() == "trader"
	var candidates: Array = []
	for group in ["guests", "staff", "traders"]:
		for other in get_tree().get_nodes_in_group(group):
			if other == self or other._chat_partner != null:
				continue
			if other._chat_kind().is_empty() or not other._chat_eligible():
				continue
			if other._chat_cooldown > 0.0 or other._chat_outcome_timer > 0.0:
				continue
			if float(_chat_pair_cooldowns.get(other.get_instance_id(), 0.0)) > 0.0:
				continue
			if float(other._chat_pair_cooldowns.get(get_instance_id(), 0.0)) > 0.0:
				continue
			var dist := maxi(absi(_current_cell.x - other._current_cell.x), absi(_current_cell.y - other._current_cell.y))
			if dist > CHAT_RANGE_TILES:
				continue
			var other_room := _rooms.room_at(other._current_cell)
			if other_room == null or other_room.id != my_room.id:
				continue
			if my_room.is_cargo_dock and not dock_chat_ok and other._chat_kind() != "trader":
				continue
			candidates.append([dist, other])
	if candidates.is_empty():
		return
	candidates.shuffle()
	candidates.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
	var partner: Agent = candidates[0][1]
	var duration := randf_range(CHAT_MIN_TIME, CHAT_MAX_TIME)
	var glyph := _chat_topic(partner, my_room)
	_chat_partner = partner
	_chat_initiator = true
	_chat_speaker = true
	_chat_timer = 0.0
	_chat_duration = duration
	_chat_glyph = glyph
	partner._chat_partner = self
	partner._chat_initiator = false
	partner._chat_speaker = false
	partner._chat_timer = 0.0
	partner._chat_duration = duration
	partner._chat_glyph = glyph
	_redraw_chat_bubble()
	partner._redraw_chat_bubble()


## Topic glyph by context, highest priority first: danger
## (rat/raider/low air/low health), cat in room, then each
## side's own hint (food/drink/game/money/star/question/
## exclamation from what they are doing), else neutral. A
## context topic shows most of the time, not always, so a
## dining room is not wall-to-wall food glyphs.
func _chat_topic(partner: Agent, room) -> String:
	var hints: Array[String] = []
	if room.air < 0.5 or health < 50.0 or partner.health < 50.0:
		hints.append("skull")
	for group in ["rats", "raiders"]:
		for other in get_tree().get_nodes_in_group(group):
			if other.is_alive():
				var other_room := _rooms.room_at(other.current_cell())
				if other_room != null and other_room.id == room.id:
					hints.append("skull")
	for cat in get_tree().get_nodes_in_group("cats"):
		if cat.is_alive():
			var cat_room := _rooms.room_at(cat.current_cell())
			if cat_room != null and cat_room.id == room.id:
				hints.append("cat")
				break
	if room.quality_tier >= 3:
		hints.append("star")
	for c in room.cells:
		if _grid.has_mess(c):
			hints.append("exclamation")
			break
	var mine := _chat_topic_hint()
	if not mine.is_empty():
		hints.append(mine)
	var theirs := partner._chat_topic_hint()
	if not theirs.is_empty():
		hints.append(theirs)
	for glyph in ["skull", "cat", "food", "drink", "game", "money", "star", "question", "exclamation"]:
		if hints.has(glyph):
			return glyph if randf() < 0.75 else "neutral"
	return "neutral"


func _finish_chat() -> void:
	var partner = _chat_partner
	if partner == null or not is_instance_valid(partner):
		_chat_partner = null
		return
	var good := randf() < _chat_good_chance(partner)
	var glyph := "heart"
	if good:
		var room := _rooms.room_at(_current_cell)
		if _chat_glyph == "star" or (room != null and room.quality_tier >= 3 and randf() < 0.5):
			glyph = "star"
		elif randf() < maxf(_chat_funny_chance(), partner._chat_funny_chance()):
			glyph = "funny"
	else:
		# A refusal reads as an X: cross-kind chats (staff brushed
		# a guest off, or vice versa) and question-topic chats.
		if _chat_glyph == "question" or (_chat_kind() != partner._chat_kind() and randf() < 0.4):
			glyph = "x"
		else:
			glyph = "angry"
	_apply_chat_outcome(good, glyph)
	partner._apply_chat_outcome(good, glyph)
	var opinion_delta: int = OPINION_CHAT_GOOD if good else OPINION_CHAT_BAD
	var chat_label := "Good chat" if good else "Bad chat"
	add_opinion_toward(partner, opinion_delta, chat_label)
	partner.add_opinion_toward(self, opinion_delta, chat_label)
	if not good and mini(opinion_of(partner), partner.opinion_of(self)) <= -6 and randf() < OPINION_INSULT_CHANCE:
		# Insult escalation: a bad chat at Dislike or below can
		# turn personal. Extra opinion hit both ways, angry glyph.
		add_opinion_toward(partner, OPINION_INSULT_EXTRA, "Insult")
		partner.add_opinion_toward(self, OPINION_INSULT_EXTRA, "Insult")
		glyph = "angry"
		say("Enough!")
	for agent in [self, partner]:
		agent._chat_outcome_glyph = glyph
		agent._chat_outcome_timer = CHAT_OUTCOME_TIME
		agent._chat_cooldown = CHAT_PERSONAL_COOLDOWN
		agent._chat_speaker = false
	_chat_pair_cooldowns[partner.get_instance_id()] = CHAT_PAIR_COOLDOWN
	partner._chat_pair_cooldowns[get_instance_id()] = CHAT_PAIR_COOLDOWN
	_chat_partner = null
	partner._chat_partner = null
	_redraw_chat_bubble()
	partner._redraw_chat_bubble()


## End the active chat with no outcome (partner died/left, state
## became ineligible, drifted apart). Both sides get a short
## retry hold so the same pair does not instantly re-roll.
func _cancel_chat() -> void:
	var partner = _chat_partner
	_chat_partner = null
	_chat_speaker = false
	_chat_cooldown = maxf(_chat_cooldown, CHAT_CANCEL_RETRY)
	if partner != null and is_instance_valid(partner) and partner._chat_partner == self:
		partner._chat_partner = null
		partner._chat_speaker = false
		partner._chat_cooldown = maxf(partner._chat_cooldown, CHAT_CANCEL_RETRY)
		partner._redraw_chat_bubble()
	_redraw_chat_bubble()


## Death/departure hook: end any chat and clear the outcome
## glyph, so nothing draws over a corpse or a boarder.
func _stop_chat() -> void:
	_cancel_chat()
	_chat_outcome_glyph = ""
	_chat_outcome_timer = 0.0
	_redraw_chat_bubble()


## Queue a floating plus/minus pop (Matt, 2026-12-28): kind is
## "credits" or "reputation", no numbers. Same kind+sign
## already showing merges by refreshing its timer (age kept, so
## height does not snap back); cap POP_CAP, oldest dropped.
## Marker FLOATING_POPS.
func pop_feedback(kind: String, positive: bool) -> void:
	for pop in _pops:
		var entry: Dictionary = pop
		if String(entry["kind"]) == kind and bool(entry["positive"]) == positive:
			entry["timer"] = POP_DURATION
			_redraw_pops()
			return
	_pops.append({"kind": kind, "positive": positive, "timer": POP_DURATION, "age": 0.0})
	while _pops.size() > POP_CAP:
		_pops.pop_front()
	if _pop_overlay == null and is_inside_tree():
		var overlay := PopOverlay.new()
		overlay.host = self
		overlay.z_index = CHAT_BUBBLE_Z + 1
		add_child(overlay)
		_pop_overlay = overlay
	_redraw_pops()


func _tick_pops(delta: float) -> void:
	if _pops.is_empty():
		return
	# Real time, not game time: speed controls scale delta, pops
	# should live POP_DURATION real seconds at 1x/2x/3x alike.
	var real_delta: float = delta / maxf(Engine.time_scale, 0.001)
	for i in range(_pops.size() - 1, -1, -1):
		var entry: Dictionary = _pops[i]
		entry["timer"] = float(entry["timer"]) - real_delta
		entry["age"] = float(entry.get("age", 0.0)) + real_delta
		if float(entry["timer"]) <= 0.0:
			_pops.remove_at(i)
	_redraw_pops()


func _redraw_pops() -> void:
	if _pop_overlay != null and is_instance_valid(_pop_overlay):
		_pop_overlay.queue_redraw()


## Hand live pops to the overlay and reparent it beside this
## agent, so they outlive the agent being freed (guest boarding:
## tip + reputation pops fired at _start_leaving were cut short
## whenever the shuttle departed within POP_DURATION — Matt,
## 2026-12-30). Remaining timer/age carry over untouched, so a
## pop's total visible life is still exactly POP_DURATION real
## seconds, part attached, part detached at the boarding spot.
## Marker BOARDING_POPS_DETACH.
func detach_pops() -> void:
	if _pops.is_empty() or _pop_overlay == null or not is_instance_valid(_pop_overlay):
		return
	var parent_node := get_parent()
	var overlay := _pop_overlay as PopOverlay
	if parent_node == null or overlay == null:
		return
	overlay.detached_entries = _pops
	overlay.host = null
	_pops = []
	_pop_overlay = null
	remove_child(overlay)
	parent_node.add_child(overlay)
	overlay.position = position
	overlay.reset_physics_interpolation()
	overlay.queue_redraw()


## Icon + plus/minus side by side above the head, rising
## POP_RISE px and fading over the last third. Concurrent pops
## fan out horizontally so credits and reputation read apart.
func _draw_pops(canvas: CanvasItem) -> void:
	_draw_pop_entries(canvas, _pops)


## Shared by the attached overlay (host's _pops) and a detached
## overlay finishing a departed guest's pops (BOARDING_POPS_DETACH).
static func _draw_pop_entries(canvas: CanvasItem, entries: Array) -> void:
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var t: float = 1.0 - float(entry["timer"]) / POP_DURATION
		var alpha: float = 1.0 if t < 0.66 else 1.0 - (t - 0.66) / 0.34
		# Height from age (capped), not timer: a merged pop keeps
		# rising instead of snapping back to its start height.
		var rise_t: float = minf(float(entry.get("age", 0.0)) / POP_DURATION, 1.0)
		var centre := Vector2((float(i) - float(entries.size() - 1) / 2.0) * 36.0, -36.0 - POP_RISE * rise_t)
		var tint := Color(1.0, 1.0, 1.0, alpha)
		var icon: Texture2D = POP_CREDITS_TEXTURE if String(entry["kind"]) == "credits" else POP_REPUTATION_TEXTURE
		canvas.draw_texture_rect(icon, Rect2(centre + Vector2(-16, -8), Vector2(16, 16)), false, tint)
		var sign_texture: Texture2D = POP_PLUS_TEXTURE if bool(entry["positive"]) else POP_MINUS_TEXTURE
		canvas.draw_texture_rect(sign_texture, Rect2(centre + Vector2(0, -8), Vector2(16, 16)), false, tint)


func _ensure_chat_bubble() -> void:
	if _chat_bubble == null and is_inside_tree():
		var bubble := ChatBubble.new()
		bubble.host = self
		bubble.z_index = CHAT_BUBBLE_Z
		add_child(bubble)
		_chat_bubble = bubble


func _redraw_chat_bubble() -> void:
	if _chat_bubble != null and is_instance_valid(_chat_bubble):
		_chat_bubble.queue_redraw()


## Drawn by the ChatBubble child (z_index 100): bubble + glyph,
## centre half a tile right and 24px up from the agent, flipped
## to the left near the right screen edge. Straight render:
## Color.WHITE, no light tint, no outcome tint. A shout bubble
## takes precedence over a chat bubble while it runs.
func _draw_chat_bubble(canvas: CanvasItem) -> void:
	var glyph := ""
	if _shout_timer > 0.0:
		glyph = String(SHOUT_GLYPHS.get(shout, "exclamation"))
	elif _chat_outcome_timer > 0.0 and not _chat_outcome_glyph.is_empty():
		glyph = _chat_outcome_glyph
	elif _chat_partner != null and _chat_speaker:
		glyph = _chat_glyph
	if glyph.is_empty():
		return
	var offset := CHAT_BUBBLE_OFFSET
	var screen_pos: Vector2 = get_global_transform_with_canvas() * Vector2.ZERO
	var scale_x: float = get_global_transform_with_canvas().x.length()
	if screen_pos.x + (offset.x + 16.0) * scale_x > get_viewport_rect().size.x:
		offset.x = -offset.x
	var rect := Rect2(offset - Vector2(16, 16), Vector2(32, 32))
	canvas.draw_texture_rect(CHAT_BUBBLE_TEXTURE, rect, false, Color.WHITE)
	var glyph_texture: Texture2D = CHAT_GLYPHS[glyph]
	canvas.draw_texture_rect(glyph_texture, rect, false, Color.WHITE)



func _draw_path() -> void:
	if not _path_visible or _path.is_empty() or _path_index >= _path.size():
		return
	var pts := PackedVector2Array([Vector2.ZERO])
	for i in range(_path_index, _path.size()):
		pts.append(_cell_centre(_path[i]) - position)
	draw_polyline(pts, _path_color(), 2.0)


## The POI anchor of the game this agent is seated at, or
## NONE_CELL when not in a game. Main uses this to group players
## into sessions.
func game_anchor() -> Vector2i:
	return _game_anchor


## The Main-owned session id of this agent's game, or 0 when not
## in one.
func game_id() -> int:
	return _game_id


## Main assigns the session id when it seats this agent in a game.
func set_game_id(id: int) -> void:
	_game_id = id
	if id == 0:
		_game_started = false


## Called by Main when this agent's game starts (enough players
## seated): the wait is over and the game is on.
func game_started() -> void:
	_game_started = true
	if _use_machine == StationGrid.Machine.SABACC:
		thought = "Playing sabacc..."
	elif _use_machine == StationGrid.Machine.HOLO_CHESS:
		thought = "Playing holo-chess..."
	status_changed.emit()


## The machine this guest is currently using, or NONE. Main uses
## it to record which machine a game session is for.
func using_machine() -> int:
	return _use_machine


## The cell this agent is heading to (the machine anchor for a
## facility use, a job or build target for staff): Main uses it to
## count agents already on their way to a game table.
func target_cell() -> Vector2i:
	return _target_cell


## Slob mess landed: opinion agents in the room lose -1 toward
## the slob, once per day per pair (a mess every 30s would
## otherwise crater a relationship in one shift).
func _note_slob_mess(cell: Vector2i) -> void:
	var room := _rooms.room_at(cell)
	if room == null:
		return
	for group in ["guests", "staff", "traders"]:
		for other in get_tree().get_nodes_in_group(group):
			if other == self or not other.opinion_eligible() or not other.is_alive():
				continue
			var other_room := _rooms.room_at(other.current_cell())
			if other_room != null and other_room.id == room.id:
				add_opinion_daily("slob", other.agent_id(), agent_id(), -1)
