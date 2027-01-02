extends Node2D
## Entry point: creates the grid, rooms, atmosphere, view, camera, guests
## and a tiny HUD.
##
## Guests arrive on shuttles that dock at an airlock: a room with a
## door out to the vacuum and a regular door into the station. Shuttles
## arrive automatically on a schedule, and press [G] to call one now.
## A shuttle carries a random number of guests up to the guest cap,
## and stays until they are all ready to leave (see shuttle.gd).
## Guests pick their own facilities from their needs, stay for a few
## minutes, then walk to an airlock and leave on a shuttle; see
## guest.gd for the utility / pathfinding / departure rules. Press
## [T] to toggle the shuttle schedule.

## Midnight: the day rolls over. The midnight summary and the
## toilet/shower cap reset subscribe to this; the argument is the
## new day number (the day that just ended is new_day - 1).
signal midnight_reached(new_day: int)

const FIRST_ARRIVAL := 8.0  # first shuttle comes quickly, if an airlock is ready

## The starting map (Matt, 2026-12-04; back room split for EVA
## step 1, Matt ratified 2026-12-15): a 10x16 layout. The back
## room is divided in two: LEFT is the EVA airlock (spacesuit
## rack R in its top-left cell, an external staff door H in its
## north wall, and a staff door H down into the main room), RIGHT
## is the staff-only utility room (generator P and life support
## O, staff door H down into the main room, open vent V in the
## wall between it and the main room). Below them the big main
## room (staff spawn S, wall light L), and a 1-wide airlock
## corridor under the main room (interior door D, exterior
## door D) — that corridor is still the only room shuttles dock
## at; the EVA chamber's exterior door is a staff door, so no
## ship ever docks there. Legend: '#' wall, '.' floor, 'D' door,
## 'S' floor where the starting staff member stands, ' ' leave
## as space. 'O' is life support, 'P' is a generator, 'H' is a
## staff door, 'V' is a vent that starts open, 'L' is a wall
## light (east side of the main room, Matt 2026-12-14), 'R' is
## floor + spacesuit rack.
## NOTE: the life support lives in the staff-only utility room,
## so the main room has no life support of its own — rooms start
## at 0% air, and the main room gains air through the open vent
## in the wall between the RIGHT utility room and the main room
## (a vent equalises air like an open door, but nobody walks
## through it, so the utility room stays staff-only and its
## staff door can stay shut). The EVA chamber is separate from
## that vent on purpose: opening its external staff door vents
## only the 2x2 chamber, not the utility room or (through the
## vent) the main room — the split back room is what makes the
## starter EVA setup safe without an interlock. The chamber
## itself starts at 0% air and has no life support; staff in
## light suits are vacuum-immune indoors, and opening its
## interior staff door equalises it with the main room.
## Hand-built, the starter costs 293cr (51 walls, 62 floors,
## 2 doors, 3 staff doors, 1 vent, 30cr life support, 40cr
## generator, 10cr wall light, 20cr spacesuit rack); the player
## starts with 150cr.
const STARTER_ORIGIN := Vector2i(95, 92)  # the 10x16 starter sits centred in the 200x200 grid (rows 92-107, centre 99.5), so the camera (which starts at the grid centre) opens on it
const STARTER_MAP: Array[String] = [
	"  ##H#####",
	"  #R.#..P#",
	"  #..#..O#",
	"####H#VH##",
	"#........#",
	"#........#",
	"#...S...L#",
	"#........#",
	"#........#",
	"#........#",
	"####D#####",
	"   #.#    ",
	"   #.#    ",
	"   #.#    ",
	"   #.#    ",
	"   #D#    ",
]

## Staff: hired help that works the job queue. [H] hires one for a
## 50cr fee (no cap, Matt 2026-12-16 — wages are the limit: a crew
## the station cannot pay quits), [F] fires the most recently hired
## one. Each staff member is paid 2cr every 10 seconds; a staff member Main
## cannot pay quits and walks to an airlock to leave. Staff and guest
## ids come from the one shared counter (_allocate_agent_id), so they
## never collide with each other in PoiReservations.
## Staffbots (max 4, Matt 2026-12-16) come only from traders now:
## no needs, skills all 3, cannot fight or build, no wages, draws
## 2 power and shuts down without it. The 4-bot cap is their lever,
## since they earn no wage for wages to limit.
const MAX_STAFFBOTS := 4
const HIRE_COST := 50
const KITCHEN_PREP_COST := 8  # cr per kitchen meal prepared, charged to the station (Matt, 2026-12-15/18); Renowned Greenhouse removes it
const GOURMET_PREP_COST := 12  # cr per gourmet meal prepared, same rule
const STAFFBOT_HIRE_COST := 75
## Cats (max 3) come only from traders now: pets, not crew — no
## wages, no needs, no jobs.
const MAX_CATS := 3
const CAT_HIRE_COST := 25

## Traders: a visiting merchant docks at a free airlock (first
## visit ~2 minutes in, then every ~3 minutes), sells licences,
## weapon upgrades, staffbots and cats from their shop (opened by
## clicking the trader), and leaves when dismissed or after 3
## minutes. They ignore the [E] events toggle and the [T] shuttle
## schedule: they are progression, not a random event.
## Most machines are locked behind licences (see TIER_PRICES):
## the starter kit is dining, vending and chair, plus
## infrastructure (floor/wall/door, life support, generator,
## vent, crew bunk, rec console, wall light, spacesuit rack;
## the window is Basics II since Matt's 2026-12-31 schedule). The bed (Hotel I) and
## holo-chess (Gaming I) leave the kit: the diner start has no
## beds until Hotel I is bought. Weapon upgrades are station-wide
## (tier 0 is the stock laser: 8 damage every 2.0s).
## Licences: seven paths (Extras merged into Basics, Matt
## 2026-12-31; Basics I-V, Dining I-IV, medical I-II, the rest
## I-III), each tier bought only after
## the previous tier of its path is owned. A tier unlocks every
## machine listed for it; a machine with no tier is never gated.
## Prices are the sheet's Tier List (medical path added 2026-12-27).
## Basics I and Dining I are FREE and owned from the start (the
## starter kit). A tier whose machines are not built yet is not
## offered in the shop until its machines exist — buying a tier
## that unlocks nothing would be a scam; the tier lights up
## automatically once its first machine is added to
## TIER_MACHINES. (Fuel was the last such tier; it landed
## 2026-12-15, so every tier now offers.)
const TIER_PATHS: Array[String] = ["basics", "dining", "hotel", "gaming", "fuel", "liquor", "medical"]  # TIER_SCHEDULE_2026_12_31 (Matt): Extras merged into Basics I-V, Dining extended to IV
# Licence prices for the new Basics/Dining tiers are Skipper
# proposals (Matt to ratify), set so each path's total is
# unchanged: Basics II-V sum to the old Basics II+III+Extras
# (340cr), Dining II-IV to the old Dining II+III (230cr).
const TIER_PRICES := {
	"basics_1": 0, "basics_2": 30, "basics_3": 60, "basics_4": 100, "basics_5": 150,
	"dining_1": 0, "dining_2": 60, "dining_3": 70, "dining_4": 100,
	"hotel_1": 60, "hotel_2": 80, "hotel_3": 150,
	"gaming_1": 40, "gaming_2": 80, "gaming_3": 100,
	"fuel_1": 60, "fuel_2": 80, "fuel_3": 120,
	"liquor_1": 80, "liquor_2": 100, "liquor_3": 120,
	"medical_1": 100, "medical_2": 150,  # Skipper picks 2026-12-27 (Matt to ratify): Medical I/II licence prices
}
const TIER_LABELS := {
	"basics_1": "Basics I", "basics_2": "Basics II", "basics_3": "Basics III", "basics_4": "Basics IV", "basics_5": "Basics V",
	"dining_1": "Dining I", "dining_2": "Dining II", "dining_3": "Dining III", "dining_4": "Dining IV",
	"hotel_1": "Hotel I", "hotel_2": "Hotel II", "hotel_3": "Hotel III",
	"gaming_1": "Gaming I", "gaming_2": "Gaming II", "gaming_3": "Gaming III",
	"fuel_1": "Fuel I", "fuel_2": "Fuel II", "fuel_3": "Fuel III",
	"liquor_1": "Liquor I", "liquor_2": "Liquor II", "liquor_3": "Liquor III",
	"medical_1": "Medical I", "medical_2": "Medical II",
}
## Machines each tier unlocks (built machines only). A tier's
## unbuilt items live in the sheet, not here, so a tier with no
## built machines yet has an empty list and is not offered.
## Sheet contents per tier, for reference (Matt's schedule,
## 2026-12-31; tile/decor tools gate through _tool_tier below):
##   Basics I: floor/wall/door/staff door/life support/generator/
##     vent/crew bunk/rec console/wall light/spacesuit rack
##   Basics II: toilet, trashcan, plant, window
##   Basics III: coffee machine, poster, cat bed, cat toy
##   Basics IV: fern, fountain, clock, mousetrap
##   Basics V: reactor, life support Mk II, reinforced window,
##     polished wall
##   Dining I: basic table, vending, chair
##   Dining II: kitchen, large table, booth
##   Dining III: elegant chair, elegant table, candle
##   Dining IV: gourmet kitchen, refrigerator, checkered floor
##   Hotel I: bed
##   Hotel II: shower, nightstand, lamp
##   Hotel III: room phone, dresser, double bed, carpeted floor
##   Gaming I: holo-chess, telescope
##   Gaming II: holovision, sofa
##   Gaming III: sabacc, casino floor
##   Fuel I: pump, fuel tank
##   Fuel II: large fuel tank
##   Fuel III: very large fuel tank, reinforced floor
##   Liquor I: bar, beer fridge, barstool
##   Liquor II: wine rack, bar sign, nut bowl (Matt, 2027-01-01)
##   Liquor III: liquor shelf, jukebox, laminated floor
##   Medical I: medical bed, medical vending
##   Medical II: cryopod
const TIER_MACHINES := {
	"basics_1": [StationGrid.Machine.LIFE_SUPPORT, StationGrid.Machine.GENERATOR, StationGrid.Machine.CREW_BUNK, StationGrid.Machine.REC_CONSOLE, StationGrid.Machine.WALL_LIGHT, StationGrid.Machine.SUIT_RACK],
	"basics_2": [StationGrid.Machine.TOILET, StationGrid.Machine.TRASHCAN, StationGrid.Machine.PLANT],
	"basics_3": [StationGrid.Machine.COFFEE, StationGrid.Machine.CAT_BED, StationGrid.Machine.CAT_TOY],
	"basics_4": [StationGrid.Machine.FERN, StationGrid.Machine.FOUNTAIN, StationGrid.Machine.MOUSETRAP],
	"basics_5": [StationGrid.Machine.REACTOR, StationGrid.Machine.LIFE_SUPPORT_MK_II],
	"dining_1": [StationGrid.Machine.BASIC_TABLE, StationGrid.Machine.VENDING, StationGrid.Machine.CHAIR],
	"dining_2": [StationGrid.Machine.KITCHEN, StationGrid.Machine.LARGE_TABLE, StationGrid.Machine.BOOTH],
	"dining_3": [StationGrid.Machine.ELEGANT_CHAIR, StationGrid.Machine.ELEGANT_TABLE, StationGrid.Machine.CANDLE],
	"dining_4": [StationGrid.Machine.GOURMET_KITCHEN, StationGrid.Machine.REFRIGERATOR],
	"hotel_1": [StationGrid.Machine.BED],
	"hotel_2": [StationGrid.Machine.SHOWER, StationGrid.Machine.NIGHTSTAND, StationGrid.Machine.LAMP],
	"hotel_3": [StationGrid.Machine.DOUBLE_BED, StationGrid.Machine.DRESSER, StationGrid.Machine.ROOM_PHONE],
	"gaming_1": [StationGrid.Machine.HOLO_CHESS, StationGrid.Machine.TELESCOPE],
	"gaming_2": [StationGrid.Machine.HOLOVISION, StationGrid.Machine.SOFA],
	"gaming_3": [StationGrid.Machine.SABACC],
	"fuel_1": [StationGrid.Machine.FUEL_PUMP, StationGrid.Machine.FUEL_TANK],
	"fuel_2": [StationGrid.Machine.LARGE_FUEL_TANK],
	"fuel_3": [StationGrid.Machine.VERY_LARGE_FUEL_TANK],
	"liquor_1": [StationGrid.Machine.BAR, StationGrid.Machine.BEER_FRIDGE, StationGrid.Machine.BARSTOOL],
	"liquor_2": [StationGrid.Machine.WINE_RACK, StationGrid.Machine.NUTS],  # SHEET_DRIFT_KITCHEN_NUTS_2027_01_01: nuts Liquor II (Matt)
	"liquor_3": [StationGrid.Machine.LIQUOR_SHELF, StationGrid.Machine.JUKEBOX],
	"medical_1": [StationGrid.Machine.MEDICAL_BED, StationGrid.Machine.MEDICAL_VENDING],
	"medical_2": [StationGrid.Machine.CRYOPOD],  # CRYOPOD Medical II (Matt, 2026-12-27)
}
## The shop never offers more rows than the trader inspector can
## render (inspector_ui.gd MAX_SHOP_ROWS). Keep the two in step.
const MAX_TRADER_STOCK := 10
const WEAPON_UPGRADE_PRICES: Array = [100, 200]  # index = target tier - 1 (Mk II, Mk III)
const FIRST_TRADER_AT := 120.0  # seconds until the first trader visit
const TRADER_INTERVAL := 600.0  # seconds between visits (10 minutes), +/- TRADER_JITTER
const TRADER_JITTER := 30.0
const TRADER_RETRY := 15.0  # seconds until the next dock attempt when no cargo dock is free
const TRADER_STAY := 180.0  # seconds a trader stays before leaving on their own
const TRADER_DEPART_TIMEOUT := 10.0  # seconds a dismissed trader has to reach the door before Main sends them off anyway
## The game clock: a day is 600s (10 real minutes), 24 game-hours,
## so 25s per hour. Day 1 starts at 8AM, so the first day is 16
## hours long (8AM -> midnight) and the first midnight lands 400s
## after the game starts.
## Fixed simulation tick (Matt, 2026-12-23): decisions, needs,
## jobs and timers run in _physics_process at 20 ticks/sec
## (project.godot physics/common), rendering and input stay
## per-frame, and physics interpolation smooths agent movement
## between ticks. Speed controls scale Engine.time_scale, so a
## tick's delta is speed/20 game-seconds; rates per game-second
## are unchanged at every speed. max_physics_steps_per_frame
## caps catch-up after a hitch (spiral-of-death guard): excess
## time is dropped, the game slows briefly instead of locking.
const SIM_TICKS_PER_SECOND := 20
const GAME_SPEEDS: Array[float] = [1.0, 2.0, 3.0]
const DAY_LENGTH := 600.0
const HOURS_PER_DAY := 24
const SECONDS_PER_HOUR := DAY_LENGTH / HOURS_PER_DAY
const START_HOUR := 8
const WAGE_AMOUNT := 2
const WAGE_INTERVAL := 10.0

## Jukebox: one use fills the room with music for a minute, and
## every guest in that room slowly regains recreation while it
## plays. The trickle is the same rate as one window's (see
## guest.gd's window boost).
const JUKEBOX_TRICKLE := 0.5  # recreation per second per guest in a room with music playing
const JUKEBOX_EFFECT_DURATION := 60.0  # seconds of music after one jukebox use

## Reputation, 0-100, starts at 50. Every departing guest moves it
## toward their own satisfaction: (satisfaction - 50) * 0.05, times
## the guest's review weight (a VIP review counts 3x). It is slow on
## purpose, about 20 guests averaging satisfaction 70 move it from
## 50 to about 70. It scales the arrival interval and the archetype
## mix (see _arrival_interval() and _pick_archetype()).
var _reputation := 50.0

## The game clock: _seconds_into_day runs 0..DAY_LENGTH (midnight
## to midnight); _day counts from 1. Day 1 starts at 8AM
## (200.0s into the day). The clock advances in _process after the
## pause guard, so it freezes with the simulation while paused.
var _day := 1
var _seconds_into_day: float = START_HOUR * SECONDS_PER_HOUR

var _ui: CanvasLayer  # the designed top UI (ui.tscn), loaded in _ready(); null until then
var _bottom_ui: CanvasLayer  # the bottom tabbed UI (bottom_ui.tscn), loaded in _ready(); null until then
var _room_hours_ui: CanvasLayer  # the room service-hours panel (room_hours_ui.tscn), loaded in _ready(); null until then
var _last_hour := -1  # last clock hour the lights/panel transition check ran for; -1 forces the first check
## Service-hours lights (phase 3 step 5): light anchor cell
## -> whether its room had any service open at the last
## check. A light is only switched when that flips (or on
## first sight), so a manual toggle between transitions is
## never fought, and the next transition resets every
## light in the room. Rooms with no service bars never get
## an entry: their lights are manual-only.
var _light_service_open: Dictionary = {}
var _updating_service_lights := false  # reentry guard: switching a light emits machines_changed, which calls back in
var _inspector_uis: Dictionary = {}  # agent key String -> inspector CanvasLayer, one scene instance per open character menu, in open order
var _cam: StationCamera = null  # the camera, stored so the follow can move it
var _follow_target = null  # the agent the camera is locked to, or null; untyped on purpose — guests, staff, raiders, rats and cats share no base class that declares is_alive(), the same duck-typing as Raider._target_agent
## Job priorities: the station default template for new hires, on
## the 0-5 scale (0 never does the job, 5 trumps all other
## work), edited on the Schedule tab's station-default row
## (Matt, 2026-12-14). Each staff member carries their own copy
## (Staff._job_priorities), copied from this template at hire
## (bots at adoption) and edited per member on the Schedule
## tab. Unlike the shift pattern there is NO live inheritance:
## editing the template never touches existing staff, it only
## shapes the next hire. Fight preempts everything (5), fix
## preempts normal jobs (4), the rest are equal and
## nearest-first (3). _assign_jobs reads each member's own
## priorities, so a member set to 0 for a kind never takes
## that kind, and a member's highest-priority kinds are
## offered to them first.
const DEFAULT_JOB_PRIORITIES: Dictionary = {"fight": 5, "fix": 4, "repair": 3, "clean": 3, "cook": 3, "bartend": 3, "build": 3, "hunt": 3}
var _job_priorities: Dictionary = DEFAULT_JOB_PRIORITIES.duplicate()
## Priority kinds per agent type — the single source of truth for
## the inspector and the Schedule tab. Humans do all eight
## kinds; bots cannot fight, build, or hunt (see
## Staff.assign_job), but they do bartend, so bartend is in
## their list too. The labels are the Schedule-tab kind titles.
const JOB_PRIORITY_KINDS_HUMAN: Array = ["fight", "fix", "repair", "clean", "cook", "bartend", "build", "hunt"]
const JOB_PRIORITY_KINDS_BOT: Array = ["fix", "repair", "clean", "cook", "bartend"]
const JOB_PRIORITY_LABELS := {"fight": "Fight", "fix": "Fix", "repair": "Repair", "clean": "Clean", "cook": "Cook", "bartend": "Bartend", "build": "Build", "hunt": "Hunt"}
## Staff shift schedules (phase 3 step 6): the station default
## pattern (24 Staff.ScheduleState values), edited in the
## Schedule tab and pushed to every member. Empty means
## Skipper's pattern (sleep 0-8, work 8-20, free 20-24, see
## Staff.default_schedule_values). Inheritance is LIVE: a
## member with no override follows this pattern as it is
## edited; a member with an override (painted row) is
## unaffected until their Reset clears it. New hires and the
## starter inherit. Bots have no schedule (always Work).
var _staff_schedule_default := PackedInt32Array()
## Meal tier template (Matt, 2026-12-15): the preferred meal
## tier new hires start with (Staff.MealTier), edited above the
## People tab's staff table. Template only, like job priorities:
## editing it never touches existing staff, whose tier is cycled
## per member in the People table's Meal column. Default Vending
## preserves the old cheapest-first staff economy.
var _meal_tier_default: int = Staff.MealTier.VENDING
var _view: StationView
var _rooms: RoomMap
var _atmosphere: Atmosphere
var _power: StationPower
var _food: StationFood
var _medical: StationMedical
var _fuel: StationFuel
var _grid: StationGrid
var _reservations := PoiReservations.new()
var _shuttles: ShuttleSystem
var _guests: Array[Guest] = []
var _staff: Array[Staff] = []
## SHARED_AGENT_ID_COUNTER (audit fix, Matt 2026-12-25): one counter
## for every guest, staff member and staffbot id — starter, hires,
## the skilled applicant and for-sale/adopted bots all allocate here
## (the only two allocation sites are _create_guest and
## _add_staff_member; adoption reuses the id allocated when the bot
## was stocked). The old split ranges (guests from 1, staff from
## 1000) collided in a long session: the 1000th guest shared the
## starter's id, and reservations/opinions key on the bare id. The
## counter skips Trader.TRADER_ID (2000), the recurring trader's
## fixed identity, so no allocation ever lands on it. Nothing reads
## an agent's kind from its id range.
var _next_agent_id := 1
var _used_names := {}  # agent display name -> true, for agents currently aboard; a name is freed when its agent leaves or dies, so it can be rolled again later
var _next_bot_number := 1  # staffbot designations run Unit 1, Unit 2, ...; the counter never repeats, so a designation is never reused
var _rats: Array[Rat] = []
var _cats: Array[Cat] = []
var _trader: Trader = null
var _trader_name := ""  # recurring character (Matt, 2026-12-23): same trader every visit, opinion persists  # the trader currently aboard, or null between visits
var _trader_stock: Array = []  # this visit's shop stock: {"kind": "licence" | "weapon" | "cat" | "staffbot", "tier": String, "machine": int, "price": int, "label": String}
var _trader_fuel_remaining := 0  # fuel units this trader still offers (StationFuel.TRADER_SUPPLY per visit; shown once Fuel I is owned)
var _fuel_sales := {}  # shuttle id -> {"timer": float, "wants": bool, "done": bool}: the per-shuttle fill attempt (see _update_fuel_sales)
var _trader_timer := FIRST_TRADER_AT  # seconds until the next trader visit is attempted
var _trader_stay_timer := 0.0  # seconds the current trader has left before leaving on their own
var _trader_depart_timer := -1.0  # seconds until a dismissed trader is sent off anyway (-1 = not departing)
var _weapon_tier: int = 0  # station-wide laser tier: 0 stock, 1 Mk II, 2 Mk III (see Staff.WEAPON_TIERS)
var _licences_owned := {}  # tier id -> true, for tiers bought from the trader (free tiers are added in _ready)
var _machine_tier := {}  # Machine -> tier id, built from TIER_MACHINES in _ready
var _tool_tier := {}  # Tool -> tier id, for the floor/wall variant tools (not machines, so not in _machine_tier); built in _ready
var _jukebox_effects := {}  # jukebox anchor cell -> expiry time in game seconds (see _game_seconds); a room with an active effect gives every guest in it the jukebox recreation trickle
var _rat_eat_warning_timer := 0.0  # seconds until the rat stock-eating warning may log again; 0 = warn on next meal eaten
const RAT_EAT_WARNING_INTERVAL := 120.0  # Events warning cadence while rats keep eating meal stock: first meal warns at once, then at most once per this long
var _rat_rolled := {}  # shuttle id -> true, so the 10% rat roll happens once per docked shuttle, on its first guest stepping off
var _raiders: Array[Raider] = []  # raiders currently aboard, from the raiders event
var _approaching_raiders: Array = []  # raider ships still flying in: {"wall", "entry", "count", "t", "centre"}; t goes 0->1 over RAIDER_APPROACH_TIME, centre is the ship's current pixel position (the view draws it there); the raiders board when the ship attaches
const RAIDER_APPROACH_TIME := 4.0  # seconds a raider ship takes to fly in from deep space, same as a guest shuttle's approach
const RAIDER_APPROACH_DIST := 8.0  # tiles out from the hull where the approach starts

## Rats: a 10% roll on every successful shuttle dock (not the event
## timer: infestations arrive on shuttle landing). 2-5 rats spawn in
## the airlock room on free floor tiles, not counting toward the
## guest cap. No new infestation while any rat is alive, and the
## roll respects the [E] events toggle.
const RAT_SPAWN_CHANCE := 0.10
const RAT_MIN := 2
const RAT_MAX := 5
const DOOR_REBUILD_COST := 5  # credits to rebuild a door a raider broke down
const WALL_FIX_COST := 2  # credits to repair a wall a meteor broke
const RAIDER_BOUNTY := 20  # credits paid for every dead raider, however it died
const NONE_CELL := Vector2i(-1, -1)  # no cell; matches raider.gd / events.gd
var _jobs: Array = []  # pending jobs: {"kind": "repair" | "clean" | "cook", "cell": Vector2i}
const GAME_WAIT_TIMEOUT := 20.0  # seconds a game waits for enough players to sit down before the waiters give up
var _games := {}  # session id -> {"anchor": Vector2i, "machine": int, "state": "waiting" | "playing", "timer": float, "wait": float}; Main owns the game sessions for sabacc and holo-chess
var _next_game_id := 1  # next game session id; 0 means no session
var _job_refresh_timer := 0.0  # jobs are re-derived from the grid every 2s
var _wage_timer := WAGE_INTERVAL
# The event log (bottom UI, Events tab): append-only, capped, with a
# version counter so the UI only rebuilds the text when it changes.
const LOG_MAX_LINES := 100
var _log_lines: Array[String] = []
var _log_version := 0
# TOP_LEFT_ALERTS (Matt, 2026-12-29): the alert stack under the
# top bar. State alerts are recomputed in get_alerts() and
# auto-clear; death alerts are events with a 20s REAL-time life
# (Matt: shorter than the proposed 60s, real time so game speed
# and pause do not stretch them). A staff quit alert lives
# while the quitter is still aboard walking out, then clears.
const DEATH_ALERT_SECONDS := 20.0
const ALERT_BP_SCAN_MS := 1000  # unreachable-blueprint alert scan throttle, real ms
var _alert_events: Array = []  # {key, severity, text, cell, has_cell, expires_msec}
var _alert_event_seq := 0
var _quit_alert_ids := {}  # instance id -> true, unpaid quitters still aboard
var _alert_bp_scan_msec := -100000  # unreachable-blueprint scan throttle (see get_alerts)
var _alert_bp_count := 0
var _alert_bp_cell := NONE_CELL
var _credits := 150  # starting credits; the starter station already has life support and a generator, so 150cr covers a first bed (25cr) and dining table (20cr) with plenty left for the next fixture
var _total_earned := 0
var _total_tipped := 0
var _total_staff_spent := 0  # what the station has paid for staff meals and entertainment (beds are free)
## Ledger (Matt, 2026-12-18): every credit movement is tagged
## with a category at the source through _ledger_earn /
## _ledger_spend / _ledger_refund_construction — no other code
## touches _credits. Counters tick at their event. Live rows
## (station size, rooms, most expensive room) are computed in
## get_ledger() on refresh, never stored.
var _ledger_earnings := {"dining": 0, "entertainment": 0, "lodging": 0, "medical": 0, "fuel": 0, "tips": 0, "bounty": 0, "quests": 0}
var _ledger_expenses := {"wages": 0, "construction": 0, "trade_unlocks": 0, "food": 0, "fuel": 0, "staff_expenses": 0}
var _ledger_counters := {}  # String -> int, see _ledger_count
var _departed_count := 0
var _satisfaction_total := 0.0
var _hud_timer := 0.0
var _prune_timer := 5.0  # dead guests (corpses) are pruned every few seconds
var _auto_arrivals := true
var _paused := false  # spacebar toggles it; while true the whole simulation is frozen (see _toggle_pause)
var _game_speed := 1.0  # one of GAME_SPEEDS; Engine.time_scale mirrors it (see set_game_speed)
var _menu_open := false  # pause menu overlay open (Matt, 2026-12-16); opening pauses, closing restores _menu_was_paused
var _menu_was_paused := false  # pause state before the menu opened, restored on close
var _arrival_timer := FIRST_ARRIVAL
var _events: StationEvents
var _events_enabled := true
var _quests: QuestSystem  # QUESTS_FACTION_REP: faction rep + quests (quests.gd)
## Solar flare state (events build, Matt 2026-12-16): Main
## owns the minute timer so a flare finishes even if events
## are toggled off mid-flare. Blue also holds the +50 power
## bonus in StationPower. The light override itself lives in
## the view; _update_light_override picks red alert (raiders
## aboard) over flare over the player's stored colours.
var _flare_timer := 0.0
var _flare_color := Color.WHITE
const FLARE_BLUE_COLOR := Color(0.25, 0.45, 1.0)
const FLARE_ORANGE_COLOR := Color(1.0, 0.5, 0.1)
const RED_ALERT_COLOR := Color(1.0, 0.12, 0.12)
## Skilled applicant waiting in an airlock (events build):
## a Staff member with is_for_sale set (no jobs, no wages),
## skills all 3+, asking StationEvents.APPLICANT_COST.
## Accept clears is_for_sale; decline/timeout sends them out.
var _applicant: Staff = null
var _applicant_timer := 0.0
var _applicant_cost := StationEvents.APPLICANT_COST  # 0 for a quest-reward applicant
const APPLICANT_WAIT_SECONDS := 120.0  # how long the applicant waits for an answer
var _starter_staff_cell := Vector2i(-1, -1)  # where the starting staff member stands, from STARTER_MAP ('S')
## Unified spacesuit inventory (EVA step 1, Matt 2026-12-15):
## every BUILT spacesuit rack provides SUITS_PER_RACK heavy EVA
## suits to one station-wide pool — suits are not tied to the
## rack they came from, so a staff member can suit up at one
## EVA airlock and unsuit at another. _suits_in_use counts
## suits currently worn (step 2: staff take one at suit-up and
## return it at unsuit through the suit_api callables Main hands
## each member in setup). _suits_lost counts suits gone for good
## (step 2 proposal-flag, Matt has not ruled: a suited member who
## dies outside, or leaves the station still suited because no
## rack was reachable, takes the suit with them — see lose_suit).
## A blueprint rack provides nothing until a staff member builds
## it, because the count reads built machines from the grid. The
## starter rack counts, so a fresh station has 2 suits.
const SUITS_PER_RACK := 2
var _suits_in_use := 0
var _suits_lost := 0
## EVA guard safe-spot cache (performance fix, Matt
## 2026-12-15): safe stand spots per solid blueprint depend
## only on the grid and the EVA seeds, so they are cached
## across guard contexts keyed by this version, bumped on
## tile/machine/blueprint/room changes in _ready. Door open
## state does not change staff walkability and does not bump.
var _eva_grid_version := 0
var _eva_safe_cache_version := -1
var _eva_safe_cache_seeds: Array[Vector2i] = []
var _eva_safe_cache: Dictionary = {}


## Build the starting map (see STARTER_MAP) onto the empty grid.
## Runs in _ready before RoomMap exists, so no rebuild is triggered
## per tile: the rooms are found once, on RoomMap's first rebuild.
func _build_starter_station() -> void:
	for y in STARTER_MAP.size():
		var row := STARTER_MAP[y]
		for x in row.length():
			var ch := row.substr(x, 1)
			var cell := STARTER_ORIGIN + Vector2i(x, y)
			match ch:
				" ":
					continue
				"#":
					_grid.set_tile(cell, StationGrid.Tile.WALL)
				".":
					_grid.set_tile(cell, StationGrid.Tile.FLOOR)
				"D":
					_grid.set_tile(cell, StationGrid.Tile.DOOR)
				"S":
					_grid.set_tile(cell, StationGrid.Tile.FLOOR)
					_starter_staff_cell = cell
				"O":
					_grid.set_tile(cell, StationGrid.Tile.FLOOR)
					_grid.place_machine(cell, StationGrid.Machine.LIFE_SUPPORT)
				"P":
					_grid.set_tile(cell, StationGrid.Tile.FLOOR)
					_grid.place_machine(cell, StationGrid.Machine.GENERATOR)
				"R":
					# Spacesuit rack in the EVA airlock's top-left
					# cell (EVA step 1, Matt 2026-12-15). It counts
					# toward the suit inventory from the start:
					# total_suit_count() is 2 on a fresh station.
					_grid.set_tile(cell, StationGrid.Tile.FLOOR)
					_grid.place_machine(cell, StationGrid.Machine.SUIT_RACK)
				"L":
					# Wall light on the east side of the main room
					# (Matt, 2026-12-14). Facing is explicit: a
					# player-placed wall light snaps facing toward
					# its mounting wall (wall_light_facing), here
					# the east wall, but that wall cell is built
					# after this one in row order, so the snap
					# cannot see it yet.
					_grid.set_tile(cell, StationGrid.Tile.FLOOR)
					var light_facing: int = StationGrid.Facing.EAST
					_grid.place_machine(cell, StationGrid.Machine.WALL_LIGHT, light_facing)
				"H":
					_grid.set_tile(cell, StationGrid.Tile.STAFF_DOOR)
				"V":
					# Open vent in the wall between the RIGHT utility room
					# and the main room: air flows through it like an
					# open door (so the main room gains air from the
					# life support), but nobody walks through it, so
					# the utility room stays staff-only and the staff
					# door can stay shut.
					_grid.set_tile(cell, StationGrid.Tile.VENT)
					_grid.set_door_open(cell, true)


## --- Spacesuit inventory (EVA steps 1-2) ----------------------------
## Staff hold this through the suit_api callables handed over in
## Staff.setup (take / return / lose / free): try_take_suit() at
## the start of a timed suit-up at a rack, return_suit() when an
## unsuit finishes (or a suited member dies indoors, where the
## suit is recovered), lose_suit() when the suit leaves the pool
## for good. The counts are for job gating ("is a suit free?")
## and the HUD; step 3's external-job assignment reads
## free_suit_count() before marking work for an unsuited member.
## free = total - in_use - lost, clamped at 0: erasing a rack
## while suits are out drops the total below the in-use count,
## free stays 0 (never negative), and each return then brings the
## in-use count down toward the total — a returned suit only
## rejoins the free pool once in_use + lost < total, so the
## excess suits vanish instead of inflating the pool past what
## the surviving racks hold. Building a new rack while suits are
## out raises the total again and the worn suits count against
## it (unified pool); building one after a loss is also how the
## lost capacity comes back. Toggling a rack off does not remove
## its suits: a rack is storage, and the count is of built racks.
## lose_suit() is a step-2 proposal-flag: Matt has not ruled on
## suited death outside (proposal open question 6). Until he does,
## the suit is lost with them — the alternative, the suit
## teleporting back to a rack, makes death outside free of even
## that cost. Flagged in the design doc for his pick.

## Built spacesuit racks on the station (blueprints excluded).
func suit_rack_count() -> int:
	var n := 0
	for anchor in _grid.machine_anchors():
		# Explicit int: machine_anchors() returns an untyped
		# Array, so `anchor` is Variant and get_machine's int
		# result is what the comparison needs typed.
		var machine: int = _grid.get_machine(anchor)
		if machine == StationGrid.Machine.SUIT_RACK:
			n += 1
	return n


## Total suits the built racks provide.
func total_suit_count() -> int:
	return SUITS_PER_RACK * suit_rack_count()


## Suits currently worn by staff (maintained through
## try_take_suit / return_suit / lose_suit).
func suits_in_use() -> int:
	return _suits_in_use


## Suits gone for good (lose_suit): capacity the racks still
## nominally hold but no suit sits in, until a new rack is built.
func suits_lost() -> int:
	return _suits_lost


## Suits sitting in racks, ready to take. Never negative, even
## when racks were erased while suits were out or suits were lost.
func free_suit_count() -> int:
	return maxi(0, total_suit_count() - _suits_in_use - _suits_lost)


## Take one suit from the pool. Returns false (and takes
## nothing) when no suit is free.
func try_take_suit() -> bool:
	if free_suit_count() <= 0:
		return false
	_suits_in_use += 1
	return true


## Return one worn suit to the pool. A return with nothing out
## is a no-op (the pool never goes negative the other way).
## When racks were erased while suits were out, the excess
## returned suits vanish: free only rises again once the
## in-use count drops below the surviving racks' total.
func return_suit() -> void:
	if _suits_in_use <= 0:
		return
	_suits_in_use -= 1


## A worn suit leaves the pool for good: the wearer died outside,
## or left the station still suited because no rack was reachable
## to unsuit at (EVA step 2, proposal-flag — Matt has not ruled).
## The in-use count drops like a return, but the lost count rises
## with it, so free does not: the suit is not back in a rack, and
## only building another rack restores the capacity. A loss with
## nothing out is a no-op, like a return.
func lose_suit() -> void:
	if _suits_in_use <= 0:
		return
	_suits_in_use -= 1
	_suits_lost += 1


func _ready() -> void:
	# Pause: Main keeps running while the tree is paused, so it can
	# catch the spacebar to unpause. The view is set pausable below,
	# so no building input gets through while paused; the camera is
	# left inheriting, so it keeps working and the player can look
	# around while paused. Guests and staff are set pausable when
	# they are created (_create_guest, _add_staff_member).
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Fixed tick + speed (see SIM_TICKS_PER_SECOND). Set here as
	# well as in project.godot so a stale project file cannot
	# silently revert to 60Hz frame-driven simulation.
	Engine.physics_ticks_per_second = SIM_TICKS_PER_SECOND
	Engine.max_physics_steps_per_frame = 8
	Engine.time_scale = _game_speed
	# Testing window: 1600x900, bigger than Godot's 1152x648 default,
	# so the HUD no longer crowds the station view. This is a fallback
	# for when project.godot is not copied over; the project file
	# sets the same size. The station itself is 6400x6400, so you
	# still pan / zoom with WASD, middle-drag, and the wheel.
	DisplayServer.window_set_size(Vector2i(1600, 900))
	_grid = StationGrid.new(Vector2i(200, 200))
	# The station starts built, not empty: the starter map goes in
	# before RoomMap is created, so it sees the finished layout on
	# its first rebuild (four rooms: EVA airlock, utility,
	# main, and the docking airlock corridor).
	_build_starter_station()
	_rooms = RoomMap.new(_grid)
	# Service hours live in RoomMap; Main owns the clock and
	# pushes the hour in here and on every advance (see
	# _advance_clock), so guests and the arrival gate read
	# the same hour through the RoomMap they already hold.
	_rooms.set_current_hour(_current_hour())
	_rooms.service_hours_changed.connect(_refresh_hud)
	# Lights follow the hours (step 5): an hours edit, a room
	# rebuild, or a machine change (a light placed, a bar
	# machine built/erased — machines_changed does not emit
	# rooms_changed) can each flip a room open/closed.
	_rooms.service_hours_changed.connect(_update_service_lights)
	_rooms.rooms_changed.connect(_update_service_lights)
	_grid.machines_changed.connect(func(_cells: Array) -> void: _update_service_lights())
	# EVA safe-spot cache invalidation (see _eva_grid_version):
	# anything that can change staff walkability or the EVA
	# seeds bumps the version; door open state cannot.
	_grid.tiles_changed.connect(_bump_eva_grid_version)
	_grid.machines_changed.connect(_bump_eva_grid_version)
	_grid.blueprints_changed.connect(_bump_eva_grid_version)
	_rooms.rooms_changed.connect(_bump_eva_grid_version)
	# ALL_CLASS_NAV_REFRESH (audit fix, Matt 2026-12-25): Main is the
	# one always-present nav listener. Every cell change refreshes
	# every built shared nav class incrementally (guest+trader,
	# staff, suited, cat, rat, raider — see
	# Agent.refresh_shared_nav_cells), including classes with nobody
	# aboard and even with no agents aboard at all, so no class grid
	# silently goes stale waiting for its next spawn. Agents keep
	# their own handlers for path validation; the refresh itself is
	# deduped per emission. A room-partition change is structural:
	# it marks the air-reading classes stale for one full rebuild
	# each (their own rooms_changed handlers, or next path/spawn),
	# and never touches the staff grids, which read no rooms.
	_grid.tiles_changed.connect(_on_nav_cells_changed)
	_grid.door_state_changed.connect(_on_nav_cells_changed)
	_grid.machines_changed.connect(_on_nav_cells_changed)
	_grid.blueprints_changed.connect(_on_nav_cells_changed)
	_rooms.rooms_changed.connect(_on_rooms_changed_nav)
	_power = StationPower.new()
	_power.setup(_grid)
	_atmosphere = Atmosphere.new(_grid, _rooms, _power)
	_food = StationFood.new()
	_food.setup(_grid, _power)
	_medical = StationMedical.new()
	_medical.setup(_grid, _power)
	_fuel = StationFuel.new()
	_fuel.setup(_grid, _power, _rooms)
	_shuttles = ShuttleSystem.new()
	_shuttles.setup(_grid, _rooms, _atmosphere, _guests, Callable(self, "_spawn_shuttle_guest"), _reservations, Callable(self, "_pick_purpose"))
	_shuttles.shuttle_event.connect(_on_event)
	_shuttles.shuttle_docked.connect(func() -> void: _ledger_count("shuttles_docked"))
	_events = StationEvents.new()
	_events.setup(_grid, _rooms, _guests, _staff, _shuttles, _power, _food, _fuel, {
		"licence_owned": Callable(self, "_licence_owned_id"),
		"spawn_rats": Callable(self, "_spawn_rats_in_room"),
		"applicant_arrive": Callable(self, "_applicant_arrive"),
		"start_flare": Callable(self, "_start_flare"),
		"kill_agents_in_blast": Callable(self, "_kill_agents_in_blast"),
	})
	_events.set_raider_approach_starter(Callable(self, "_begin_raider_approach"))
	_events.event_happened.connect(_on_event)
	_events.event_fired.connect(_on_ledger_event)
	# QUESTS_FACTION_REP (Matt, 2027-01-01): quests.gd owns rep and
	# quest state; Main supplies the station snapshot and actions.
	_quests = QuestSystem.new()
	_quests.setup({
		"context": Callable(self, "_quest_context"),
		"log": Callable(self, "_log"),
		"count": Callable(self, "_ledger_count"),
		"earn": Callable(self, "_quest_earn"),
		"take_fuel": Callable(self, "_quest_take_fuel"),
		"set_frozen": Callable(_rooms, "set_service_frozen"),
		"spawn_guests": Callable(self, "_quest_spawn_guests"),
		"start_raiders": Callable(self, "_quest_start_raiders"),
		"release_guests": Callable(self, "_quest_release_guests"),
		"cancel_arrivals": Callable(self, "_quest_cancel_arrivals"),
		"applicant_reward": Callable(self, "_quest_applicant_reward"),
	})
	_food.quest_meal_sink = Callable(_quests, "consume_produced_meal")

	# Starfield background (space_background.tscn): its own scene
	# on CanvasLayer -1, behind the station view. It loads here,
	# before the view, so it is also first in tree order. The scene
	# and script live at res://src/world/ — if they ever move,
	# change the path to match.
	var space_scene := load("res://src/world/space_background.tscn") as PackedScene
	add_child(space_scene.instantiate())

	_view = StationView.new()
	add_child(_view)
	# The view runs while paused (PROCESS_MODE_ALWAYS): it only
	# draws and handles input, and its _process only fades laser
	# bolts, so nothing in it advances the simulation. This is
	# what lets tool keys, placement, erase, rotate and the room
	# overlay work while paused — pause-and-plan.
	_view.process_mode = Node.PROCESS_MODE_ALWAYS
	_view.setup(_grid, _rooms, Callable(self, "_try_spend"), Callable(self, "_refund_credits"), _shuttles, _power)
	Agent.fixture_brightness_source = Callable(_view, "fixture_brightness_at")  # darkness effects (Matt, 2026-12-23)
	# Licence locks: most machines start locked until a trader
	# sells their tier licence (see TIER_PRICES). The view
	# refuses locked tools and the Building tab greys them out.
	# Free tiers (price 0) are owned from the start, and the
	# machine -> tier map is built once from TIER_MACHINES.
	for tier_id in TIER_PRICES.keys():
		if int(TIER_PRICES[tier_id]) == 0:
			_licences_owned[tier_id] = true
	for tier_id in TIER_MACHINES.keys():
		for m in TIER_MACHINES[tier_id]:
			_machine_tier[m] = tier_id
	# Floor and wall variant tools are not machines, so they have
	# no entry in _machine_tier; they are gated by tier the same
	# way, through this map. The Tool values live in
	# station_view.gd's Tool enum.
	_tool_tier[StationView.Tool.CHECKERED_FLOOR] = "dining_4"
	_tool_tier[StationView.Tool.CARPETED_FLOOR] = "hotel_3"
	_tool_tier[StationView.Tool.CASINO_FLOOR] = "gaming_3"
	_tool_tier[StationView.Tool.LAMINATED_FLOOR] = "liquor_3"
	_tool_tier[StationView.Tool.REINFORCED_FLOOR] = "fuel_3"
	_tool_tier[StationView.Tool.POLISHED_WALL] = "basics_5"
	_tool_tier[StationView.Tool.WINDOW] = "basics_2"
	_tool_tier[StationView.Tool.POSTER] = "basics_3"
	_tool_tier[StationView.Tool.CLOCK] = "basics_4"
	_tool_tier[StationView.Tool.BARSIGN] = "liquor_2"
	_tool_tier[StationView.Tool.REINFORCED_WINDOW] = "basics_5"
	_push_machine_locks()
	# The view draws approaching raider ships from this list (same
	# Array object, so it sees Main advance them every frame).
	_view.set_approaching_raider_ships(_approaching_raiders)
	_view.build_note.connect(_on_build_note)
	_view.agent_clicked.connect(_on_agent_clicked)
	_view.agent_double_clicked.connect(_on_agent_double_clicked)
	_view.overlay_changed.connect(_on_overlay_changed)

	_cam = StationCamera.new()
	_frame_starter_station()
	add_child(_cam)
	_cam.make_current()
	_cam.camera_moved.connect(_unlock_camera)

	# Designed top UI (ui.tscn: banner, resources, actions). It loads
	# here so Main exists to bind to. The scene and script live at
	# res://src/ui/ — if they ever move, change the path to match
	# (or move them in the editor, which updates the scene's own
	# script reference for you).
	var ui_scene := load("res://src/ui/ui.tscn") as PackedScene
	_ui = ui_scene.instantiate()
	add_child(_ui)
	_ui.bind(self)
	# Bottom tabbed UI (bottom_ui.tscn: Events / People / Building),
	# a separate scene from the top bar, loaded the same way.
	var bottom_scene := load("res://src/ui/bottom_ui.tscn") as PackedScene
	_bottom_ui = bottom_scene.instantiate()
	add_child(_bottom_ui)
	_bottom_ui.bind(self)
	# Room service-hours panel (room_hours_ui.tscn): one
	# instance, hidden until a room is clicked in the ROOMS
	# overlay. Closing it clears the view's room outline.
	var room_hours_scene := load("res://src/ui/room_hours_ui.tscn") as PackedScene
	_room_hours_ui = room_hours_scene.instantiate()
	add_child(_room_hours_ui)
	_room_hours_ui.bind(self)
	_room_hours_ui.panel_closed.connect(func() -> void: _view.set_selected_room_cell(Vector2i(-1, -1)))
	# Character menus (inspector_ui.tscn) are created on demand by
	# select_person(), one scene instance per open inspector.
	_view.tool_changed.connect(func(_t: int) -> void: _refresh_hud())
	_rooms.rooms_changed.connect(_refresh_hud)
	# Initial light state: a room whose services are closed
	# at the starting hour starts dark (first-sight rule in
	# _update_service_lights).
	_last_hour = _current_hour()
	_update_service_lights()
	_atmosphere.air_changed.connect(_refresh_hud)
	_atmosphere.air_changed.connect(_view.request_redraw)
	# The station starts with one staff member already aboard, in
	# the main room: they are here from the start, free, and count
	# toward the 3-staff cap like any hire.
	if _starter_staff_cell != Vector2i(-1, -1):
		_add_staff_member(_starter_staff_cell)
	_refresh_hud()


## Central nav maintenance (see the connections in _ready): refresh
## every shared nav class for the changed cells. An empty payload
## (a machine power toggle) is a no-op inside the refresh.
func _on_nav_cells_changed(cells: Array) -> void:
	Agent.refresh_shared_nav_cells(_grid, _rooms, cells)


## The room partition changed: mark the air-reading nav classes
## stale (one full rebuild each on their handler / next path).
func _on_rooms_changed_nav() -> void:
	Agent.note_shared_nav_structural(_grid, _rooms)


func _physics_process(delta: float) -> void:
	# Paused: the whole simulation is frozen. Guests, staff, and
	# the build view are pausable nodes, so the tree pause stops
	# them; returning here stops everything else Main drives
	# (atmosphere, power, food, medical, shuttles, events, and all
	# the timers). Main itself keeps running (PROCESS_MODE_ALWAYS)
	# so it can catch the spacebar to unpause. The HUD was
	# refreshed when pause was toggled, so the PAUSED line is
	# already showing.
	if _paused:
		return
	# The game clock: 600s per day, 25s per hour, Day 1 starting
	# at 8AM. It advances here, after the pause guard, so it
	# freezes with the simulation while paused (see
	# _advance_clock for the midnight rollover).
	Agent.advance_game_time(delta)
	_advance_clock(delta)
	_atmosphere.update(delta)
	# Corpses are pruned regularly, not only when a new guest spawns:
	# a dead guest holds the tile its body is lying on (see _die),
	# so no live guest can stop on it, and pruning frees that tile
	# again within a few seconds instead of blocking a POI forever.
	_prune_timer -= delta
	if _prune_timer <= 0.0:
		_prune_timer = 5.0
		_prune_dead_guests()
	# Random events: first one 90s in, then every 90-180s.
	if _events_enabled:
		_events.update(delta)
	# Quests run on their own timer, independent of the random
	# events toggle; pause freezes them with the simulation.
	_quests.update(delta)
	# Flare/applicant timers and the light override run even
	# with events toggled off: an effect already started
	# finishes its course (red alert tracks raiders aboard).
	_update_event_effects(delta)
	# Shuttles: docked airlocks stay pressurised, guests trickle
	# off, and a shuttle leaves once its guests are accounted for.
	# Runs after Atmosphere so the pressurisation sticks.
	# Power: recompute generation, demand, and which machines are
	# powered every frame, so toggling a machine or building a
	# generator takes effect at once. Food: vending machines
	# dispense on their timer. Staffbots draw 2 power each, last
	# in the priority order — tell Power how many there are before
	# it recomputes, then shut down (or wake) bots from the result.
	_power.set_staffbot_count(_bot_count())
	_power.update()
	_update_staffbot_power()
	_food.update(delta)
	_rat_eat_warning_timer = maxf(0.0, _rat_eat_warning_timer - delta)
	_medical.update(delta)
	_fuel.update(delta)
	_update_fuel_sales(delta)
	_update_jukebox_effects(delta)
	_shuttles.update(delta)
	# Trader visits: dock the ship on schedule, spawn the trader
	# when it docks, and end the visit on dismissal, timeout, or a
	# vanished airlock (see _update_trader).
	_update_trader(delta)
	# Multi-agent games: seat waiting players into sessions, start
	# games when enough are seated, finish them together.
	_update_games(delta)
	# Raider ships fly in the same way: advance each approaching
	# ship, and when it reaches the hull the raiders board (see
	# _spawn_raiders_at). A ship whose wall is gone (the player
	# rebuilt the hull mid-approach) turns away instead.
	for ship in _approaching_raiders.duplicate():
		var wall: Vector2i = ship["wall"]
		var entry: Vector2i = ship["entry"]
		if _grid.get_tile(wall) != StationGrid.Tile.WALL or _rooms.room_at(entry) == null:
			_approaching_raiders.erase(ship)
			if int(ship.get("quest_id", 0)) > 0:
				_quests.raider_wave_fizzled(int(ship["quest_id"]), int(ship["count"]))
			continue
		ship["t"] = float(ship["t"]) + delta / RAIDER_APPROACH_TIME
		ship["centre"] = _raider_approach_centre(ship)
		if float(ship["t"]) >= 1.0:
			_approaching_raiders.erase(ship)
			_spawn_raiders_at(wall, entry, int(ship["count"]), int(ship.get("quest_id", 0)))
	# Automatic arrivals: a shuttle at a time, only if there is a
	# free airlock and room under the guest cap. The timer resets
	# on every attempt, so a failed attempt (no airlock, station
	# full) retries soon instead of waiting a full interval.
	if _auto_arrivals:
		_arrival_timer -= delta
		if _arrival_timer <= 0.0:
			if _try_shuttle_arrival():
				_arrival_timer = _arrival_interval() + randf_range(-10.0, 10.0)
			else:
				_arrival_timer = 15.0
	# Guest needs change every frame, but the HUD only needs a
	# refresh a few times a second.
	_hud_timer -= delta
	if _hud_timer <= 0.0:
		_hud_timer = 0.25
		_refresh_hud()
	# Wages: every staff member is paid every 10 seconds. A staff
	# member who cannot be paid quits on the spot and walks to an
	# airlock to leave, so a station that over-hires sheds staff
	# instead of going into debt.
	_wage_timer -= delta
	if _wage_timer <= 0.0:
		_wage_timer = WAGE_INTERVAL
		_pay_wages()
	# The job queue is re-derived from the grid every 2 seconds:
	# worn facilities need a repair job, messy tiles need a cleaning
	# job. Re-deriving instead of only reacting to events means a
	# job is never lost because its creation was missed, and a job
	# whose target was removed simply stops being created.
	_job_refresh_timer -= delta
	if _job_refresh_timer <= 0.0:
		_job_refresh_timer = 2.0
		_refresh_jobs()
		_assign_jobs()
		_view.request_redraw()
	# Agent light tints: darken every agent's sprite by the
	# brightness of the cell it stands on, so agents darken
	# with the room like floor and machines do (Matt,
	# 2026-12-14), and wash it toward any live laser bolt's
	# colour near its position. The view caches the
	# brightness map from its last _draw collect, so this is
	# a dict lookup plus one distance-to-segment per live
	# bolt per agent, no extra BFS; each agent redraws only
	# when its tint actually changes.
	_update_agent_light_tints()
	# Camera follow, last: it reads the agents' positions after
	# everything else has moved them this frame.
	_update_camera_follow()


func _advance_clock(delta: float) -> void:
	# The game clock advances once per frame, only while the game
	# runs (_process returns early while paused, so the clock
	# freezes with the simulation). A while loop, not an if: a
	# long frame must never skip a midnight, or a whole day's
	# summary and cap reset would be lost.
	_seconds_into_day += delta
	while _seconds_into_day >= DAY_LENGTH:
		_seconds_into_day -= DAY_LENGTH
		_day += 1
		midnight_reached.emit(_day)
		_reset_hygiene_counts()
		var aboard_ids: Array = []
		for guest in _guests:
			if is_instance_valid(guest):
				aboard_ids.append(guest.agent_id())
		for member in _staff:
			if is_instance_valid(member) and not member.is_bot and not member.is_for_sale:
				aboard_ids.append(member.agent_id())
		Agent.opinion_midnight(aboard_ids)
	_rooms.set_current_hour(_current_hour())
	# Hour boundary: the one clock-driven lights transition
	# check (step 5), plus an immediate panel refresh so the
	# current-hour marker and open/closed text move with the
	# hour instead of on the panel's poll.
	if _current_hour() != _last_hour:
		_last_hour = _current_hour()
		_update_service_lights()
		if _room_hours_ui != null:
			_room_hours_ui.refresh()
		# The Schedule tab's current-hour marker and "now"
		# states move with the hour too (its 0.25s poll would
		# catch up anyway; this makes the boundary exact).
		if _bottom_ui != null:
			_bottom_ui.refresh()


## Service-hours lights (phase 3 step 5, 2026-12-14): all
## lights in a room go off when its last service closes and
## on when its first service opens. Transition-only: each
## light remembers whether its room had any service open at
## the last check (_light_service_open), and is switched
## only when that flips — or on first sight, so a light
## built in a closed room starts off and a room that gains
## its first bar adopts its current state at once. Between
## transitions a manual toggle (click / inspector) stands;
## the next transition resets every light in the room.
## Rooms with no service bars are manual-only and never
## tracked. Called on the hour boundary (_advance_clock),
## on hours edits (service_hours_changed — an edit that
## makes the room open/closed NOW flips it now; one that
## does not change the current state leaves manual toggles
## alone), on room rebuilds, and on machine changes.
func _update_service_lights() -> void:
	if _grid == null or _rooms == null or _updating_service_lights:
		return
	_updating_service_lights = true
	var seen: Dictionary = {}
	var light_cells: Array = []
	light_cells.append_array(_grid.lamp_cells())
	light_cells.append_array(_grid.wall_light_cells())
	for anchor in light_cells:
		var cell: Vector2i = anchor
		var room := _rooms.room_at(cell)
		if room == null or room.service_needs.is_empty():
			_light_service_open.erase(cell)
			continue
		seen[cell] = true
		var open_now := _rooms.any_service_open(room)
		if not _light_service_open.has(cell) or bool(_light_service_open[cell]) != open_now:
			_light_service_open[cell] = open_now
			_set_room_lights(room, open_now)
	# Forget lights that were erased or whose room lost its
	# last bar, so a later light on that cell is first-sight
	# again instead of inheriting a stale state.
	for key in _light_service_open.keys().duplicate():
		if not seen.has(key):
			_light_service_open.erase(key)
	_updating_service_lights = false
	if _view != null:
		_view.request_redraw()


## Switch every light whose anchor sits in `room` on/off.
## set_machine_on is a no-op for a light already in that
## state, so calling this once per light in the room (each
## sees the same flip) is harmless.
func _set_room_lights(room: RoomMap.Room, on: bool) -> void:
	for anchor in _grid.lamp_cells():
		var cell: Vector2i = anchor
		if room.cells.has(cell):
			_grid.set_lamp_on(cell, on)
	for anchor in _grid.wall_light_cells():
		var cell: Vector2i = anchor
		if room.cells.has(cell):
			_grid.set_wall_light_on(cell, on)


## Push the light tint to every agent aboard (guests,
## staff incl. staffbots and for-sale bots, trader, raiders,
## rats, cats): the view's brightness and blended colour at
## the agent's cell, washed toward any live laser bolt's
## colour near the agent's position, as a sprite multiply
## (StationView.agent_tint_at). Called every unpaused frame
## from _process; the ambient part is cell-based like the
## darkness layer itself, so it steps at tile boundaries,
## while the bolt wash is pixel-distance based and fades
## with the bolt. While paused the tints freeze with the
## simulation, like everything else Main drives.
func _update_agent_light_tints() -> void:
	if _view == null:
		return
	for guest in _guests:
		guest.set_light_tint(_view.agent_tint_at(guest.current_cell(), guest.position))
	for member in _staff:
		member.set_light_tint(_view.agent_tint_at(member.current_cell(), member.position))
	for rat in _rats:
		rat.set_light_tint(_view.agent_tint_at(rat.current_cell(), rat.position))
	for cat in _cats:
		cat.set_light_tint(_view.agent_tint_at(cat.current_cell(), cat.position))
	for raider in _raiders:
		raider.set_light_tint(_view.agent_tint_at(raider.current_cell(), raider.position))
	if _trader != null and is_instance_valid(_trader):
		_trader.set_light_tint(_view.agent_tint_at(_trader.current_cell(), _trader.position))


## The overlay left ROOMS: the hours panel only lives in
## the rooms overlay, so it closes (its panel_closed signal
## clears the view outline).
func _on_overlay_changed(mode: int) -> void:
	if mode != StationView.Overlay.ROOMS and _room_hours_ui != null:
		_room_hours_ui.close_panel()


## Monotonic game seconds since the game started, for effect
## expiries. Day 1 starts at 8AM (200s into the day), so this
## starts at 200, not 0 — but it never goes backwards, which is
## all an expiry needs. There is no single _elapsed var in Main;
## the clock is _day + _seconds_into_day (see _advance_clock).
func _game_seconds() -> float:
	return float(_day - 1) * DAY_LENGTH + _seconds_into_day


## A jukebox use finished in the room containing room_cell: the
## room gets (or refreshes) JUKEBOX_EFFECT_DURATION seconds of
## music. Keyed by the jukebox's anchor cell, not the room id:
## rooms are rebuilt from scratch after any edit and their ids
## shift, but the anchor cell is a fixed tile, so a rebuilt room
## keeps the music. Called through the guest's jukebox_played
## signal (see _create_guest). Two jukeboxes in one room are two
## entries and their trickles stack.
func note_jukebox_played(room_cell: Vector2i) -> void:
	var room := _rooms.room_at(room_cell)
	if room == null:
		return
	_jukebox_effects[room_cell] = _game_seconds() + JUKEBOX_EFFECT_DURATION


## Music playing: every living guest in a room with an active
## jukebox effect regains recreation at the trickle rate, and
## expired effects are pruned. Runs every frame from _process.
## A guest whose recreation is not a demand need sits at 100, so
## the minf clamp makes the trickle a no-op for them.
func _update_jukebox_effects(delta: float) -> void:
	if _jukebox_effects.is_empty():
		return
	var now := _game_seconds()
	for anchor in _jukebox_effects.keys().duplicate():
		var anchor_cell: Vector2i = anchor
		var expiry: float = _jukebox_effects[anchor_cell]
		if expiry <= now:
			_jukebox_effects.erase(anchor_cell)
			continue
		var room := _rooms.room_at(anchor_cell)
		if room == null:
			_jukebox_effects.erase(anchor_cell)
			continue
		for guest in _guests:
			if not is_instance_valid(guest) or not guest.is_alive():
				continue
			if not room.cells.has(guest.current_cell()):
				continue
			guest._set_need("recreation", minf(100.0, guest._need_value("recreation") + JUKEBOX_TRICKLE * delta))


## Midnight: every agent's per-day hygiene counts reset (shower
## 1x/day, toilet 3x/day), so a new day is a fresh allowance.
## The agents expose reset_hygiene_counts() (agent.gd); guard it
## so Main still works if that half lands later. Called at the
## midnight emit site in _advance_clock, once per midnight.
func _reset_hygiene_counts() -> void:
	for guest in _guests:
		if is_instance_valid(guest) and guest.has_method("reset_hygiene_counts"):
			guest.reset_hygiene_counts()
	for member in _staff:
		if is_instance_valid(member) and member.has_method("reset_hygiene_counts"):
			member.reset_hygiene_counts()
	if _trader != null and is_instance_valid(_trader) and _trader.has_method("reset_hygiene_counts"):
		_trader.reset_hygiene_counts()


func _current_hour() -> int:
	# 0..23, from the seconds into the day (25s per hour). A 1ms
	# epsilon: float accumulation over thousands of frames can
	# leave _seconds_into_day a hair below an hour boundary
	# (199.9999999 instead of 200.0), which int() would read as
	# the previous hour. The epsilon only corrects float error,
	# never real time (1ms is far smaller than 25s per hour).
	return int((_seconds_into_day + 0.001) / SECONDS_PER_HOUR)


func _hour_label(hour: int) -> String:
	# 12-hour clock: 0 -> 12AM, 1..11 -> 1AM..11AM, 12 -> 12PM,
	# 13..23 -> 1PM..11PM.
	if hour == 0:
		return "12AM"
	if hour < 12:
		return "%dAM" % hour
	if hour == 12:
		return "12PM"
	return "%dPM" % (hour - 12)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_SPACE:
			# Space does nothing while the menu is open: the menu
			# owns pause until it closes and restores the state
			# from before it opened.
			if not _menu_open:
				_toggle_pause()
			return
		# Tab cycles the bottom UI's tabs (forward, or back with
		# Shift). It works while paused too: the UI is process_mode
		# Always. It reaches here because no UI button takes focus
		# (all focus_mode none), so Tab is never swallowed by focus
		# navigation.
		if HotkeyBindings.matches(event, "cycle_tabs"):
			if _bottom_ui != null:
				_bottom_ui.cycle_tab(-1 if event.shift_pressed else 1)
			return
		# Escape closes the inspector, if one is open. It works
		# while paused too, like Tab. Unlocking the camera has
		# priority over closing: Escape first stops the follow,
		# and only a later Escape closes the panel.
		if event.keycode == KEY_ESCAPE:
			# Escape closes the menu first, restoring the pause
			# state from before it opened.
			if _menu_open:
				close_menu()
				return
			if _is_following():
				_unlock_camera()
				return
			# Then the room-hours panel, then the inspector:
			# Escape peels one layer at a time.
			if _room_hours_ui != null and _room_hours_ui.is_open():
				_room_hours_ui.close_panel()
				return
			close_latest_selection()
			return
		# Speed keys work while paused too: changing speed is a
		# setting, and the player may want 3x ready on resume.
		if HotkeyBindings.matches(event, "speed_slower"):
			_step_game_speed(-1)
			return
		if HotkeyBindings.matches(event, "speed_faster"):
			_step_game_speed(1)
			return
		# While paused, Main's own keys mostly do nothing: G/H/F/T/E
		# would half-work (a shuttle would dock but never update,
		# a hire would arrive frozen), so they are ignored until
		# the game is running again. (The view's tool keys and
		# clicks still work — the view is PROCESS_MODE_ALWAYS.)
		if _paused:
			return
		if HotkeyBindings.matches(event, "call_shuttle"):
			_call_shuttle()
		elif HotkeyBindings.matches(event, "hire"):
			_hire_staff()
		elif HotkeyBindings.matches(event, "fire"):
			_fire_staff()
		elif HotkeyBindings.matches(event, "toggle_shuttles"):
			# T is free: WASD pans, R toggles the overlay, G calls a shuttle.
			_auto_arrivals = not _auto_arrivals
			_arrival_timer = FIRST_ARRIVAL if _auto_arrivals else 0.0
			_refresh_hud()
		elif HotkeyBindings.matches(event, "toggle_events"):
			_events_enabled = not _events_enabled
			_refresh_hud()


## Pause / unpause the whole simulation. Spacebar toggles it.
## Pausing sets get_tree().paused, which freezes every pausable
## node — guests, staff, rats and raiders all stop — and Main's
## own _process returns early, so atmosphere, power, food, medical,
## shuttles, events, and all the timers stop too. Main itself is
## PROCESS_MODE_ALWAYS, so it still catches the spacebar to
## unpause, and the camera and the build view keep working so the
## player can look around and plan (pick tools, place blueprints,
## rotate, toggle the overlay) while paused. Blueprints placed
## while paused just wait for staff until the game runs again.
func _toggle_pause() -> void:
	_paused = not _paused
	get_tree().paused = _paused
	_refresh_hud()


## Speed controls (Matt, 2026-12-23): 1x/2x/3x via
## Engine.time_scale. Pause is separate (tree pause), so speed
## survives pausing and the menu. Only GAME_SPEEDS values stick.
func set_game_speed(speed: float) -> void:
	if not GAME_SPEEDS.has(speed):
		return
	_game_speed = speed
	Engine.time_scale = speed
	_refresh_hud()


func _step_game_speed(dir: int) -> void:
	var idx: int = GAME_SPEEDS.find(_game_speed)
	set_game_speed(GAME_SPEEDS[clampi(idx + dir, 0, GAME_SPEEDS.size() - 1)])


## Call a shuttle now: dock one at a free airlock, with a random
## manifest (1-6 guests). There is no guest cap any more: the
## upper limit is the airlock capacity and the shuttle frequency.
## Quiet when no airlock is free, with a short note in the HUD.
func _call_shuttle() -> void:
	_prune_dead_guests()
	# Manual call obeys the same gate as the schedule: with
	# no purpose's services open, nobody is coming, and the
	# player is told why instead of a shuttle docking empty
	# of a reason. Departing guests are unaffected: they
	# board the shuttle already docked for them, and a
	# manifest-0 pickup shuttle still docks (shuttle.gd).
	if _available_purposes().is_empty():
		_log("No services open: no shuttle will dock until a service opens.")
		_refresh_hud()
		return
	if not _shuttles.dock_shuttle(_random_manifest_size()):
		_log("No free airlock yet: build an airlock room (a room with a door to the outside and a door to the station), then press G.")
		_refresh_hud()
		return
	_refresh_hud()


## One automatic shuttle arrival attempt. Returns true only if a
## shuttle actually docked. Quiet on failure: no free airlock just
## means retrying in 15 seconds, with a short note in the HUD.
func _try_shuttle_arrival() -> bool:
	_prune_dead_guests()
	# Empty pool (every service closed, or none built yet):
	# no shuttle docks and the timer simply cycles on its
	# 15s retry until a service opens. Quiet in the log;
	# the arrival status line says why. dock_shuttle guards
	# the same case for the event shuttles.
	if _available_purposes().is_empty():
		_refresh_hud()
		return false
	if not _shuttles.dock_shuttle(_random_manifest_size()):
		# Quiet: the auto-retry runs every 15s, so a note here
		# would spam the log. The arrival label in the top bar
		# already shows the schedule is waiting.
		_refresh_hud()
		return false
	_refresh_hud()
	return true


## A shuttle's manifest: a random number of guests, 1 up to the
## per-shuttle cap (6). The airlock's free floor tiles cap it
## further in dock_shuttle, so every guest on the manifest can
## actually arrive.
func _random_manifest_size() -> int:
	return randi_range(1, ShuttleSystem.MAX_MANIFEST)


## -- Traders ---------------------------------------------------------------
## A trader visit, from dock to departure. The schedule (first at
## 120s, then every 180s +/- 30s) and the prices live in the consts
## above. Traders ignore the [E] events toggle and the [T] shuttle
## schedule: they are progression, not a random event.

## Trader visits, called every frame from _process: count down to
## the next visit while no trader is aboard, dock the trader's ship
## when the timer runs out, spawn the trader when the ship docks,
## and end the visit when the stay runs out, the trader boards
## their ship, or the ship disappears (the airlock was rebuilt).
func _update_trader(delta: float) -> void:
	if _trader == null:
		var docked := _shuttles.docked_trader()
		if not docked.is_empty():
			# The ship docked: the trader steps off into the airlock.
			_spawn_trader(docked)
			return
		if _shuttles.approaching_trader():
			return
		_trader_timer -= delta
		if _trader_timer <= 0.0:
			if _shuttles.dock_trader():
				# The ship is on its way; the trader spawns when it
				# docks (above). The next visit is scheduled when
				# this one ends.
				_trader_timer = 0.0
			else:
				# No free airlock: retry soon, like the arrival
				# timer does, instead of waiting a full interval.
				_trader_timer = TRADER_RETRY
		return
	# A trader is aboard.
	var docked := _shuttles.docked_trader()
	if docked.is_empty():
		# The ship is gone (the player rebuilt the cargo dock while
		# the trader was here): end the visit at once.
		_end_trader_visit()
		return
	if not _trader.is_alive():
		# Killed by a raider: the died signal ends the visit, but
		# this is the safety net if it ever misses.
		_end_trader_visit()
		return
	if _trader_depart_timer >= 0.0:
		# Dismissed and walking out: the backstop sends them off
		# if they cannot reach the door in time.
		_trader_depart_timer -= delta
		if _trader_depart_timer <= 0.0:
			_end_trader_visit()
		return
	_trader_stay_timer -= delta
	if _trader_stay_timer <= 0.0:
		# Stayed long enough: walk out the same way a dismissal does —
		# unless their needs are unmet and a facility exists that
		# could fill them. A trader with somewhere to eat, sleep or
		# play stays until their needs are met; the timer holds at 0
		# and is re-checked every frame, so the visit ends as soon
		# as they are comfortable (or no facility can help them).
		if _trader_needs_unmet():
			_trader_stay_timer = 0.0
		else:
			_start_trader_leaving()


## True when the trader's needs hold the visit open: a need below
## comfort (or health below 90) AND a usable, affordable facility
## exists that could fill it. No facility, or none affordable, and
## the visit ends on the timer instead — a trader never waits
## forever for a bed that does not exist.
func _trader_needs_unmet() -> bool:
	if _trader == null or not is_instance_valid(_trader):
		return false
	# A facility use in progress holds the visit open, like a
	# guest's soft stay timer: the stay expiring mid-sleep must
	# not yank the trader out of bed at the comfort crossing,
	# unpaid. Every use is finite (a bed sleep is ~175s, a game
	# session times out), so this cannot deadlock the visit; a
	# player dismissal still interrupts via _trader_depart_timer.
	if _trader.state == Trader.State.USING or _trader.state == Trader.State.TO_FACILITY:
		return true
	if _trader.health < Agent.HEALTH_SEEK_THRESHOLD:
		return _trader_can_meet_need("health")
	var needs := _trader._needs_by_urgency()
	if float(needs[0][1]) < 100.0 - Trader.COMFORT:
		return false
	for need_entry in needs:
		var need_name: String = need_entry[0]
		var urgency: float = need_entry[1]
		if urgency < 100.0 - Trader.COMFORT:
			break
		if _trader_can_meet_need(need_name):
			return true
	return false


## True when a usable, affordable facility exists for `need_name`:
## on, in a breathable room, not worn, with stock when the need is
## hunger or health, and priced within the trader's wallet. Uses
## the cheapest usable price, not the base price, so a station
## with a dining table but no food production does not hold a
## trader who can never eat.
func _trader_can_meet_need(need_name: String) -> bool:
	var cheapest := _trader._cheapest_usable_price(need_name)
	return cheapest >= 0 and _trader.credits >= cheapest


## Spawn the trader into the cargo dock their ship docked at: a free
## floor tile of that room (no machine, breathable, unclaimed —
## the same scan a guest uses to step off a shuttle). If the room
## is full, the trader waits aboard and the spawn is retried next
## frame — a full dock frees up as agents leave it. The stay
## timer starts when the trader actually arrives, not when the
## ship docks. The cats and staffbots in this visit's stock are
## spawned into the dock with them (see _spawn_sale_goods).
func _spawn_trader(docked: Dictionary) -> void:
	var room := _shuttles.room_for_shuttle_id(int(docked["id"]))
	if room == null:
		return
	for c in room.cells:
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		if not _rooms.is_breathable(c):
			continue
		if not _reservations.is_tile_free(c, -1):
			continue
		var trader := Trader.new()
		add_child(trader)
		trader.process_mode = Node.PROCESS_MODE_PAUSABLE  # frozen while the game is paused
		trader.setup(_grid, _rooms, _reservations, _shuttles, _power, _food, _medical, _weapon_tier)
		if _trader_name.is_empty():
			_trader_name = _unique_name(false)
		trader.agent_name = _trader_name
		trader.spawn_at(c)
		trader.boarded.connect(_on_trader_boarded)
		trader.died.connect(_on_trader_died)
		_ledger_count("visits_traders")
		trader.paid.connect(_on_trader_paid)
		trader.shot_fired.connect(_on_trader_shot)
		if trader.has_signal("jukebox_played"):
			trader.jukebox_played.connect(note_jukebox_played)
		_trader = trader
		_events.trader = trader  # raid size counts the trader while they are aboard
		_roll_trader_stock()
		_spawn_sale_goods()
		_trader_stay_timer = TRADER_STAY
		_trader_depart_timer = -1.0
		_log("A trader docked (%s)." % _trader_stock_summary())
		_refresh_hud()
		return


## Put this visit's cats and staffbots in the cargo dock with the
## trader: one real agent per stock entry, standing in the dock.
## They do not leave the dock unless purchased, and they leave on
## the shuttle with the trader when the visit ends (see
## _remove_sale_goods). An entry whose agent could not be placed
## — the dock is full — is dropped from the stock, so the shop
## never sells an animal or bot that is not standing there. The
## entry keeps a reference to its agent, so buying adopts that
## exact agent instead of spawning a new one.
func _spawn_sale_goods() -> void:
	if _trader == null or not is_instance_valid(_trader):
		return
	var room := _rooms.room_at(_trader.current_cell())
	if room == null:
		return
	var failed: Array[int] = []
	for i in range(_trader_stock.size()):
		var entry: Dictionary = _trader_stock[i]
		var kind := String(entry.get("kind", ""))
		if kind != "cat" and kind != "staffbot":
			continue
		var cell := Vector2i(-1, -1)
		for c in room.cells:
			if _grid.get_machine(c) != StationGrid.Machine.NONE:
				continue
			if not _rooms.is_breathable(c):
				continue
			if not _reservations.is_tile_free(c, -1):
				continue
			cell = c
			break
		if cell == Vector2i(-1, -1):
			failed.append(i)
			continue
		if kind == "cat":
			entry["agent"] = _add_cat(cell, true)
		else:
			entry["agent"] = _add_staff_member(cell, true, true)
	for i in range(failed.size() - 1, -1, -1):
		_trader_stock.remove_at(failed[i])


## Take the unsold cats and staffbots away when the visit ends:
## they leave on the shuttle with the trader. A for-sale cat was
## never named and never joined the crew, so there is no name to
## free and no log line; a for-sale bot holds its dock tile claim,
## so it is released before the node is freed.
func _remove_sale_goods() -> void:
	for i in range(_trader_stock.size() - 1, -1, -1):
		var entry: Dictionary = _trader_stock[i]
		var agent = entry.get("agent", null)
		if agent == null or not is_instance_valid(agent):
			continue
		if agent is Cat:
			_cats.erase(agent)
			agent.queue_free()
		elif agent is Staff:
			agent.release_all_claims()
			_staff.erase(agent)
			agent.queue_free()


## Adopt a for-sale cat: it stops being stock and joins the crew.
## The name and the log line happen here, at adoption, not at
## spawn — a cat standing in the dock for sale was never crew.
func _adopt_cat(cat: Cat) -> void:
	cat.is_for_sale = false
	cat.agent_name = _unique_cat_name()
	_log("%s the cat joined the crew" % cat.agent_name)


## Adopt a for-sale staffbot: it stops being stock and joins the
## crew. The designation and the log line happen here, at adoption.
## The bot is powered from now on (for-sale bots draw no power)
## and paid no wage, like any bot.
func _adopt_staffbot(bot: Staff) -> void:
	bot.is_for_sale = false
	# Adoption is the bot's hire moment: it inherits the bot
	# subset of the station default priority template as it
	# stands now, whatever the template said while it was
	# stock in the dock.
	bot.set_job_priorities(_default_job_priorities(true))
	bot.agent_name = "Unit %d" % _next_bot_number
	_next_bot_number += 1
	bot.weapon_tier = _weapon_tier
	_log("%s joined the crew" % bot.agent_name)


## Cats aboard that are crew, not stock: the 3-cat cap counts crew
## only, so a cat for sale in the dock does not use a crew slot.
func _crew_cat_count() -> int:
	var n := 0
	for cat in _cats:
		if not cat.is_for_sale:
			n += 1
	return n


## Staffbots aboard that are crew, not stock: the 4-bot cap counts
## crew only.
func _crew_bot_count() -> int:
	var n := 0
	for member in _staff:
		if member.is_bot and not member.is_for_sale:
			n += 1
	return n


## Roll this visit's shop stock: the next unowned tier licence
## of each path (see _next_tier_for_path), the next weapon upgrade
## (if any tier is left to buy), and 0-2 cats and 0-2 staffbots —
## each capped by the room left under its hire cap, so the shop
## never offers more than the station can take. The shelf is a
## clean list in that order (licences, weapon, cats, staffbots),
## not shuffled: the licences are the progression, so they are
## always visible, and the trim below only ever drops a cat or
## staffbot from the end. Cats and staffbots sell at the standard
## hire prices: availability is the scarcity, not a discount.
func _roll_trader_stock() -> void:
	_trader_fuel_remaining = StationFuel.TRADER_SUPPLY
	var stock: Array = []
	for path in TIER_PATHS:
		var tier_id := _next_tier_for_path(path)
		if tier_id.is_empty():
			continue
		stock.append({"kind": "licence", "tier": tier_id, "price": int(TIER_PRICES[tier_id]), "label": String(TIER_LABELS.get(tier_id, "Licence"))})
	if _weapon_tier < Staff.WEAPON_TIERS.size() - 1:
		var tier: int = _weapon_tier + 1
		stock.append({"kind": "weapon", "tier": tier, "price": int(WEAPON_UPGRADE_PRICES[tier - 1]), "label": "Laser Mk %s" % ["II", "III"][tier - 1]})
	var cat_room := MAX_CATS - _crew_cat_count()
	for i in mini(randi_range(0, 2), cat_room):
		stock.append({"kind": "cat", "price": CAT_HIRE_COST, "label": "Cat"})
	var bot_room := MAX_STAFFBOTS - _crew_bot_count()
	for i in mini(randi_range(0, 2), bot_room):
		stock.append({"kind": "staffbot", "price": STAFFBOT_HIRE_COST, "label": "Staffbot"})
	# The inspector renders at most MAX_TRADER_STOCK rows, and the
	# licences must never be the ones cut: drop from the end.
	while stock.size() > MAX_TRADER_STOCK:
		stock.remove_at(stock.size() - 1)
	_trader_stock = stock


## The next unowned tier of a path: the lowest tier number not
## yet owned. It is only offered when it unlocks at least one
## built machine — a tier with no built machines yet waits for
## the items step, and the tier after it waits for this one.
func _next_tier_for_path(path: String) -> String:
	var n := 1
	while TIER_PRICES.has("%s_%d" % [path, n]):
		var tier_id: String = "%s_%d" % [path, n]
		n += 1
		if _licences_owned.has(tier_id):
			continue
		var machines: Array = TIER_MACHINES.get(tier_id, [])
		if machines.is_empty():
			return ""
		return tier_id
	return ""


## True when a tier's prerequisite is owned: tier I has none,
## each later tier needs the previous tier of its path.
func _tier_prerequisite_owned(tier_id: String) -> bool:
	var parts: PackedStringArray = tier_id.split("_")
	if parts.size() != 2:
		return false
	var n := int(parts[1])
	if n <= 1:
		return true
	return _licences_owned.has("%s_%d" % [parts[0], n - 1])


## One line for the log when a trader docks: what they brought.
## Empty stock (everything owned or capped) reads as such — the
## visit still happens, and the shop says so.
func _trader_stock_summary() -> String:
	if _trader_stock.is_empty():
		return "nothing to sell this time"
	var labels: Array[String] = []
	for entry in _trader_stock:
		labels.append(String(entry["label"]))
	return "selling " + ", ".join(labels)


## Buy one stock entry from the trader's shop (called by the
## trader inspector). The key must match the trader aboard and
## the index must be in stock, so a stale inspector cannot buy
## from a later visit. Each kind re-checks its own conditions
## (ownership, cap, credits, the cat or bot still standing in
## the dock for sale) before any credits move. A cat or staffbot
## is adopted, not spawned: the agent in the cargo dock joins
## the crew (see _adopt_cat / _adopt_staffbot).
## Renowned Bar (Matt, 2026-12-18): everything the trader
## sells is halved, rounding up — licences, weapon tiers,
## cats, staffbots and fuel alike. Applied live at display
## and at purchase, never baked into the rolled stock, so
## gaining or losing the buff mid-visit reprices the shop.
func _trader_price(price: int) -> int:
	return ceili(price / 2.0) if _rooms.has_renowned("Bar") else price


## QUESTS_FACTION_REP licence discount: applied after the
## Renowned Bar halving, licences only, consumed on purchase.
func _licence_price(price: int) -> int:
	var trader_price := _trader_price(price)
	return trader_price - _quests.licence_discount_amount(trader_price)


func buy_trader_item(trader_key: String, index: int) -> void:
	if _trader == null or not is_instance_valid(_trader):
		return
	if trader_key != "trader_%d" % _trader.get_instance_id():
		return
	if index < 0 or index >= _trader_stock.size():
		return
	var entry: Dictionary = _trader_stock[index]
	var kind := String(entry.get("kind", ""))
	var price := _licence_price(int(entry.get("price", 0))) if kind == "licence" \
		else _trader_price(int(entry.get("price", 0)))
	if _credits < price:
		_log("Need %dcr for the %s (have %dcr)." % [price, String(entry["label"]), _credits])
		_refresh_hud()
		return
	match kind:
		"licence":
			var tier_id := String(entry.get("tier", ""))
			if _licences_owned.has(tier_id):
				return
			if not _tier_prerequisite_owned(tier_id):
				return
			_quests.consume_licence_discount(_trader_price(int(entry.get("price", 0))))
			_ledger_spend("trade_unlocks", price)
			_licences_owned[tier_id] = true
			_trader_stock.remove_at(index)
			_push_machine_locks()
			_log("Bought the %s (%dcr)." % [String(entry["label"]), price])
		"weapon":
			var tier: int = entry["tier"]
			if tier != _weapon_tier + 1:
				return
			_ledger_spend("trade_unlocks", price)
			_weapon_tier = tier
			for member in _staff:
				member.weapon_tier = _weapon_tier
			if _trader != null and is_instance_valid(_trader):
				_trader.weapon_tier = _weapon_tier  # the trader shoots with the new tier too
			for guest in _guests:
				guest.weapon_tier = _weapon_tier
			_trader_stock.remove_at(index)
			_log("Bought the %s (%dcr)." % [String(entry["label"]), price])
		"cat":
			# Buying adopts the cat standing in the cargo dock: no
			# new spawn, no airlock tile needed. The cap counts
			# crew cats only, and the agent must still be alive
			# and for sale — a raider may have killed it while
			# the shop was open (see _on_cat_died).
			# Untyped fetch: a freed agent cannot be assigned
			# into a typed variable to be checked (2026-12-19).
			var cat_ref = entry.get("agent", null)
			if cat_ref == null or not is_instance_valid(cat_ref) or not (cat_ref is Cat):
				return
			var cat: Cat = cat_ref
			if not cat.is_alive() or not cat.is_for_sale:
				return
			if _crew_cat_count() >= MAX_CATS:
				return
			_ledger_spend("trade_unlocks", price)
			_trader_stock.remove_at(index)
			_adopt_cat(cat)
		"staffbot":
			# Same adoption rule as a cat: the bot in the dock
			# joins the crew. A raider may have killed it first
			# (see _on_staff_died).
			var bot_ref = entry.get("agent", null)
			if bot_ref == null or not is_instance_valid(bot_ref) or not (bot_ref is Staff):
				return
			var bot: Staff = bot_ref
			if not bot.is_alive() or not bot.is_for_sale:
				return
			if _crew_bot_count() >= MAX_STAFFBOTS:
				return
			_ledger_spend("trade_unlocks", price)
			_trader_stock.remove_at(index)
			_ledger_count("bots_purchased")
			_adopt_staffbot(bot)
		_:
			return
	_refresh_hud()


## The shop as the inspector draws it: a copy of the stock
## with live Renowned-Bar prices, so display and purchase
## can never disagree. Indices match _trader_stock.
func _trader_stock_display() -> Array:
	var out: Array = []
	for entry in _trader_stock:
		var shown: Dictionary = (entry as Dictionary).duplicate()
		shown["price"] = _licence_price(int(shown.get("price", 0))) \
			if String(shown.get("kind", "")) == "licence" \
			else _trader_price(int(shown.get("price", 0)))
		out.append(shown)
	return out


## The shop's "send them on their way" button. The key must match
## the trader aboard, so a stale inspector cannot dismiss a later
## visit's trader.
func dismiss_trader(trader_key: String) -> void:
	if _trader == null or not is_instance_valid(_trader):
		return
	if trader_key != "trader_%d" % _trader.get_instance_id():
		return
	_start_trader_leaving()


## Walk the trader to the primary outer door of the cargo dock
## their ship is docked at. The ship leaves when they board it (see
## _on_trader_boarded); the backstop in _update_trader sends them
## off if they cannot reach the door in time.
func _start_trader_leaving() -> void:
	if _trader == null or not is_instance_valid(_trader):
		return
	if _trader_depart_timer >= 0.0:
		return  # already leaving
	var docked := _shuttles.docked_trader()
	if docked.is_empty():
		_end_trader_visit()
		return
	_trader.start_leaving(docked["door_cell"])
	if _trader == null:
		# They boarded at once (no route to the door): the visit
		# already ended in _on_trader_boarded, so there is no
		# backstop to arm and nothing left to log here.
		return
	_trader_depart_timer = TRADER_DEPART_TIMEOUT
	_log("The trader is leaving.")
	_refresh_hud()


## The trader reached the outer door and boarded their ship: end
## the visit (the ship leaves with them).
func _on_trader_boarded(trader: Trader) -> void:
	if trader != _trader:
		return
	_end_trader_visit()


## The trader died: end the visit at once. The unsold cats and
## staffbots leave on the ship with them (see _end_trader_visit),
## and the next visit is scheduled as usual. The log says how they
## died: a trader lost to vacuum is not "killed by a raider".
func _on_trader_died(trader: Trader) -> void:
	if trader != _trader:
		return
	if trader.death_reason == "Killed by a raider":
		_log("The trader was killed by a raider!")
	elif trader.death_reason == "Died in vacuum":
		_log("The trader died in vacuum!")
	elif trader.death_reason == "Killed in an explosion":
		_log("The trader died in an explosion!")
	else:
		_log("The trader died!")
	# Red death alert like staff/guests (Matt, 2026-12-29):
	# named where the trader has a name, 20s real time.
	var trader_label: String = trader.agent_name if not trader.agent_name.is_empty() else _trader_name
	_push_death_alert(("%s died" % trader_label) if not trader_label.is_empty() else "The trader died", trader.current_cell())
	_release_name(_trader_name)
	_trader_name = ""
	Agent.clear_opinion_agent(Trader.TRADER_ID)
	_end_trader_visit()


## The trader paid for a facility use: bank it like a guest's
## payment, as earned income.
func _on_trader_paid(amount: int, _trader_agent: Trader, category: String) -> void:
	_ledger_earn(category, amount)
	_refresh_hud()


## The trader shot at a raider: draw the laser bolt in the view,
## exactly like a staff shot, but green (Matt, 2026-12-08). The bolt
## is a visual only (the damage was already applied).
func _on_guest_shot(from_pos: Vector2, to_pos: Vector2) -> void:
	if _view != null:
		_view.add_laser_bolt(from_pos, to_pos, StationView.BOLT_COLOR_TRADER)


func _on_trader_shot(from_pos: Vector2, to_pos: Vector2) -> void:
	if _view != null:
		_view.add_laser_bolt(from_pos, to_pos, StationView.BOLT_COLOR_TRADER)


## End a trader visit: take the unsold cats and staffbots away
## (they leave on the shuttle), free the trader's name, drop the
## node and the stock, send the ship away if it is still docked,
## and schedule the next visit. The shop inspector closes itself
## on the next refresh because get_person returns {} for the gone
## trader. The ship's own departure line ("The trader's ship
## departed.") covers the log, so nothing is logged here.
func _end_trader_visit() -> void:
	_remove_sale_goods()
	if _trader != null and is_instance_valid(_trader):
		_trader.queue_free()  # name kept: recurring trader returns
	_trader = null
	_events.trader = null  # raid size stops counting the trader
	_trader_stock.clear()
	_trader_depart_timer = -1.0
	_trader_stay_timer = 0.0
	if not _shuttles.docked_trader().is_empty():
		_shuttles.depart_trader()
	_trader_timer = TRADER_INTERVAL + randf_range(-TRADER_JITTER, TRADER_JITTER)
	_refresh_hud()


## Push the licence locks to the view: every gated machine maps
## to whether its tier is owned. The view refuses locked tools and
## the Building tab greys them out.
func _push_machine_locks() -> void:
	var locks := {}
	for m in _machine_tier.keys():
		locks[m] = _licences_owned.has(_machine_tier[m])
	var tool_locks := {}
	for t in _tool_tier.keys():
		tool_locks[t] = _licences_owned.has(_tool_tier[t])
	if _view != null:
		_view.set_machine_locks(locks)
		_view.set_tool_locks(tool_locks)


## A machine is unlocked when it has no tier, or its tier licence
## was bought. The view and the Building tab ask this through the
## tool wrappers below.
func is_machine_unlocked(machine: int) -> bool:
	if not _machine_tier.has(machine):
		return true
	return _licences_owned.has(_machine_tier[machine])


## True when the tool builds a machine whose tier licence is not
## yet owned, or paints a floor/wall variant whose tier is not
## yet owned. Non-machine tools (floor, wall, door, erase) are
## never locked.
func is_tool_locked(tool: int) -> bool:
	if _tool_tier.has(tool):
		return not _licences_owned.has(_tool_tier[tool])
	var fixture: int = StationView.TOOL_FIXTURE.get(tool, StationGrid.Machine.NONE)
	if fixture == StationGrid.Machine.NONE:
		return false
	return not is_machine_unlocked(fixture)


## The tier id that gates a tool's machine (or floor/wall
## variant), or "" when the tool is not locked (for the Building
## tab's tooltip).
func get_tier_for_tool(tool: int) -> String:
	if _tool_tier.has(tool):
		var tier_id: String = String(_tool_tier[tool])
		if _licences_owned.has(tier_id):
			return ""
		return tier_id
	if not is_tool_locked(tool):
		return ""
	var fixture: int = StationView.TOOL_FIXTURE.get(tool, StationGrid.Machine.NONE)
	return String(_machine_tier.get(fixture, ""))


## The tier label that gates a tool's machine, or "" when the tool
## is not locked (for the Building tab's tooltip).
func get_tier_label_for_tool(tool: int) -> String:
	var tier_id := get_tier_for_tool(tool)
	if tier_id.is_empty():
		return ""
	return String(TIER_LABELS.get(tier_id, "Licence"))


## The licence price of a locked tool's tier, or 0 when the tool
## is not locked (for the Building tab's tooltip).
func get_licence_price_for_tool(tool: int) -> int:
	var tier_id := get_tier_for_tool(tool)
	if tier_id.is_empty():
		return 0
	return int(TIER_PRICES.get(tier_id, 0))


## Spawn one guest off a docked shuttle, for the ShuttleSystem's
## batch disembark: a free floor tile in the shuttle's airlock room,
## or null when the room is full and the guest should wait aboard.
## Archetype -1 means pick normally by reputation. The guest gets
## the shuttle's shared stay length, so everyone off one shuttle
## stays the same time and starts leaving together.
func _spawn_shuttle_guest(shuttle_id: int, archetype: int, purpose: int = -1) -> Guest:
	var room := _shuttles.room_for_shuttle_id(shuttle_id)
	if room == null:
		return null
	for c in room.cells:
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		if not _rooms.is_breathable(c):
			continue
		if not _reservations.is_tile_free(c, -1):
			continue
		var spec := _shuttles.quest_spec_for_shuttle(shuttle_id)
		var options := {}
		if not spec.is_empty():
			options = {
				"faction": int(spec["faction"]),
				"quest_id": int(spec["quest_id"]),
				"quest_role": String(spec["role"]),
				"free_service": bool(spec.get("free_service", false)),
				"traits": spec.get("traits", []),
			}
			if int(spec.get("wallet", -1)) >= 0:
				options["wallet"] = int(spec["wallet"])
		var guest := _create_guest(c, archetype, _shuttles.shuttle_stay(shuttle_id), purpose, options)
		guest.shuttle_id = shuttle_id
		if not spec.is_empty():
			if float(spec.get("health", 100.0)) < 0.0:
				guest.health = randf_range(30.0, 60.0)  # wounded gunslingers
			_quests.quest_guest_spawned(int(spec["quest_id"]), guest.guest_id)
		# Rats arrive with the shuttle: roll once per docked shuttle,
		# on its first guest stepping off.
		_maybe_spawn_rats(shuttle_id, room)
		return guest
	return null


## Roll for a rat infestation on a docked shuttle. Once per shuttle
## (tracked by id), only when no rat is alive, and only when events
## are on. A 10% roll; on a hit, 2-5 rats spawn in the airlock room
## on free floor tiles, not counting toward the guest cap.
func _maybe_spawn_rats(shuttle_id: int, room: RoomMap.Room) -> void:
	if _rat_rolled.has(shuttle_id):
		return
	_rat_rolled[shuttle_id] = true
	if not _rats.is_empty():
		return
	if not _events_enabled:
		return
	if randf() >= RAT_SPAWN_CHANCE:
		return
	var count := randi_range(RAT_MIN, RAT_MAX)
	var spawned := 0
	for c in room.cells:
		if spawned >= count:
			break
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		if not _rooms.is_breathable(c):
			continue
		# Rats do not claim tiles, so two rats (or a rat and a guest)
		# may share a tile; only one rat per tile keeps the spawn
		# from stacking them all on the same spot.
		var occupied := false
		for rat in _rats:
			if rat.current_cell() == c:
				occupied = true
				break
		if occupied:
			continue
		_create_rat(c)
		spawned += 1
	if spawned > 0:
		_on_event("Rats aboard! %d rat%s came in with the shuttle." % [spawned, "" if spawned == 1 else "s"])


func _create_rat(cell: Vector2i) -> Rat:
	var rat := Rat.new()
	add_child(rat)
	rat.process_mode = Node.PROCESS_MODE_PAUSABLE  # frozen while the game is paused
	rat.setup(_grid, _rooms, _food)
	rat.spawn_at(cell)
	rat.died.connect(_on_rat_died)
	rat.meal_eaten.connect(_on_rat_meal_eaten)
	_rats.append(rat)
	return rat


## Create a cat on a cell and wire it up. The hiring fee and the
## cap are the caller's job.
func _add_cat(cell: Vector2i, is_for_sale: bool = false) -> Cat:
	var cat := Cat.new()
	add_child(cat)
	cat.process_mode = Node.PROCESS_MODE_PAUSABLE  # frozen while the game is paused
	cat.setup(_grid, _rooms)
	cat.is_for_sale = is_for_sale
	if is_for_sale:
		# Stock, not crew: no name and no log line yet — both
		# happen at adoption (see _adopt_cat), when the cat joins
		# the crew for real.
		cat.agent_name = ""
	else:
		cat.agent_name = _unique_cat_name()
	cat.spawn_at(cell)
	cat.died.connect(_on_cat_died)
	_cats.append(cat)
	if not is_for_sale:
		_log("%s the cat joined the crew" % cat.agent_name)
	return cat


## A rat ate a meal from stock: warn in Events, throttled so a
## roomful of rats eating every 15s does not flood the log —
## the first meal warns at once, repeats at most once per
## RAT_EAT_WARNING_INTERVAL while the eating continues.
func _on_rat_meal_eaten(_rat: Rat) -> void:
	if _rat_eat_warning_timer > 0.0:
		return
	_rat_eat_warning_timer = RAT_EAT_WARNING_INTERVAL
	_log("Rats are eating meal stock!")


func _on_rat_died(rat: Rat) -> void:
	_ledger_count("rats_killed")
	_rats.erase(rat)
	rat.queue_free()
	# A pending hunt for this rat is now pointless: drop it so no
	# staff member is sent after a dead rat.
	for i in range(_jobs.size() - 1, -1, -1):
		var job: Dictionary = _jobs[i]
		if String(job.get("kind", "")) == "hunt" and job.get("rat") == rat:
			_jobs.remove_at(i)
	if _rats.is_empty():
		_on_event("The rats are gone.")
	_refresh_hud()


func _on_cat_died(cat: Cat) -> void:
	_cats.erase(cat)
	cat.queue_free()
	_release_name(cat.agent_name)
	if cat.is_for_sale:
		# A cat for sale was never named and never joined the crew:
		# drop its stock entry instead of logging a crew death.
		_remove_stock_entry_for(cat)
		_refresh_hud()
		return
	_log("%s the cat died." % cat.agent_name)
	# Red death alert like staff/guests (Matt, 2026-12-29);
	# for-sale cats returned above and never alert.
	_push_death_alert("%s the cat died" % cat.agent_name, cat.current_cell())
	_refresh_hud()


## Drop the shop stock entry holding `agent` (a cat or staffbot
## that died while for sale): the shop cannot sell a dead animal.
func _remove_stock_entry_for(agent) -> void:
	for i in range(_trader_stock.size() - 1, -1, -1):
		var entry: Dictionary = _trader_stock[i]
		if entry.get("agent", null) == agent:
			_trader_stock.remove_at(i)
			return


## Spawn one raider at a cell, with the given weapon. Called by
## the raiders event (via the spawner Callable) and returns the
## raider, or null if it could not be created. Main owns the
## raiders: it keeps the list, draws their HUD lines, and removes
## them when they die or leave.
## A raider ship starts its approach to a hull wall: it flies in
## from RAIDER_APPROACH_DIST tiles out over RAIDER_APPROACH_TIME
## seconds, and the raiders board only when it attaches. Called by
## the raiders event (via the approach starter), which picked the
## wall, the interior entry cell, and the count.
func _begin_raider_approach(wall: Vector2i, entry: Vector2i, count: int, quest_id: int = 0) -> void:
	var ship := {
		"wall": wall,
		"entry": entry,
		"count": count,
		"quest_id": quest_id,
		"t": 0.0,
		"centre": Vector2.ZERO,
	}
	ship["centre"] = _raider_approach_centre(ship)
	_approaching_raiders.append(ship)


## The approaching raider ship's current pixel centre: the wall
## tile's centre, pushed out into space by the remaining approach
## distance (RAIDER_APPROACH_DIST tiles at t=0, at the wall at t=1).
func _raider_approach_centre(ship: Dictionary) -> Vector2:
	var wall: Vector2i = ship["wall"]
	var entry: Vector2i = ship["entry"]
	var out := wall - entry
	var wall_centre := (Vector2(wall) + Vector2(0.5, 0.5)) * StationView.TILE_SIZE
	var dist := RAIDER_APPROACH_DIST * (1.0 - clampf(float(ship["t"]), 0.0, 1.0))
	return wall_centre + Vector2(out) * dist * StationView.TILE_SIZE


## The raider ship has attached: spawn its raiders on free
## breathable floor cells in the wall's room, alternating pistols
## and swords. If the room has no free cell, nobody boards and the
## raid fizzles (the event already fired, so no retry).
func _spawn_raiders_at(wall: Vector2i, entry: Vector2i, count: int, quest_id: int = 0) -> void:
	var room := _rooms.room_at(entry)
	if room == null:
		if quest_id > 0:
			_quests.raider_wave_fizzled(quest_id, count)
		return
	var spawned := 0
	for c in room.cells:
		if spawned >= count:
			break
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		if not _rooms.is_breathable(c):
			continue
		var weapon := Raider.Weapon.PISTOL if spawned % 2 == 0 else Raider.Weapon.SWORD
		var raider := _create_raider(c, weapon, wall, entry, quest_id)
		if raider == null:
			continue
		spawned += 1
	if quest_id > 0 and spawned == 0:
		_quests.raider_wave_fizzled(quest_id, count)
	elif quest_id > 0 and spawned < count:
		_quests.raider_spawn_shortfall(quest_id, count - spawned)
	if spawned > 0:
		_on_event("Raiders boarding! %d raider%s attached to the hull." % [spawned, "" if spawned == 1 else "s"])


func _create_raider(cell: Vector2i, weapon: int, wall: Vector2i = NONE_CELL, entry: Vector2i = NONE_CELL, quest_id: int = 0) -> Raider:
	var raider := Raider.new()
	add_child(raider)
	raider.process_mode = Node.PROCESS_MODE_PAUSABLE  # frozen while the game is paused
	raider.quest_id = quest_id
	raider.setup(_grid, _rooms, Callable(_view, "fixture_brightness_at") if _view != null else Callable())
	raider.agent_name = _unique_name(true)
	raider.spawn_at(cell, weapon, wall, entry)
	raider.died.connect(_on_raider_died)
	raider.left.connect(_on_raider_left)
	raider.shot_fired.connect(_on_raider_shot)
	_raiders.append(raider)
	return raider


func _on_raider_died(raider: Raider) -> void:
	if raider.quest_id > 0:
		_quests.raider_resolved(raider.quest_id)
	_raiders.erase(raider)
	_release_name(raider.agent_name)
	raider.queue_free()
	# Bounty: every dead raider pays, however it died (shot by
	# staff or killed by vacuum) — it counts as earned income.
	_ledger_earn("bounty", RAIDER_BOUNTY)
	_ledger_count("raiders_killed")
	# A pending fight for this raider is now pointless: drop it so
	# no staff member is sent after a dead raider.
	for i in range(_jobs.size() - 1, -1, -1):
		var job: Dictionary = _jobs[i]
		if String(job.get("kind", "")) == "fight" and job.get("raider") == raider:
			_jobs.remove_at(i)
	var who := raider.agent_name if not raider.agent_name.is_empty() else "The raider"
	if _raiders.is_empty():
		_on_event("The raiders are gone. Bounty: +20cr.")
	else:
		_on_event("%s is dead. Bounty: +20cr." % who)
	_refresh_hud()


func _on_raider_left(raider: Raider) -> void:
	# A raider whose 120s are up, or who found no living agent:
	# same cleanup as a death, minus the kill. A pending fight for
	# it is dropped too.
	if raider.quest_id > 0:
		_quests.raider_resolved(raider.quest_id)
	_raiders.erase(raider)
	_release_name(raider.agent_name)
	raider.queue_free()
	for i in range(_jobs.size() - 1, -1, -1):
		var job: Dictionary = _jobs[i]
		if String(job.get("kind", "")) == "fight" and job.get("raider") == raider:
			_jobs.remove_at(i)
	if _raiders.is_empty():
		_on_event("The raiders left.")
	_refresh_hud()


## A raider shot at a guest or staff member: draw the laser bolt in
## the view, exactly like a staff shot, in raider red (Matt,
## 2026-12-08). The bolt is a visual only (the damage was already
## applied).
func _on_raider_shot(from_pos: Vector2, to_pos: Vector2) -> void:
	if _view != null:
		_view.add_laser_bolt(from_pos, to_pos, StationView.BOLT_COLOR_RAIDER)


## A staff member was killed by a raider (0 HP is dead). Remove
## them from the list at once (no corpse to prune, unlike guests)
## and note it, so the player sees the loss.
func _on_staff_died(member: Staff) -> void:
	if not _staff.has(member):
		return
	_quests.staff_gone(member.staff_id)
	if member == _applicant:
		_applicant = null
		_release_name(member.agent_name)
	if member.is_for_sale:
		# A staffbot for sale was never named and never joined the
		# crew: drop its stock entry instead of logging a crew death.
		_remove_stock_entry_for(member)
		_staff.erase(member)
		member.release_all_claims()
		member.queue_free()
		_refresh_hud()
		return
	_ledger_count("staff_killed")
	if member.thought == "Starved":
		_log("%s starved to death!" % _staff_label(member))
	elif member.thought == "Killed in an explosion":
		_log("%s died in an explosion!" % _staff_label(member))
	else:
		_log("%s was killed by a raider!" % _staff_label(member))
	_push_death_alert("%s died" % _staff_label(member), member.current_cell())
	_staff.erase(member)
	_release_name(member.agent_name)
	member.release_all_claims()
	member.queue_free()
	_refresh_hud()


## Drop queued fight jobs naming this guest, like the rat and
## raider death handlers drop theirs: once the guest is freed, a
## queued job holding the reference is a crash waiting for the
## next assignment scan (Matt, 2026-12-19). The stale-combat
## sweep in _refresh_jobs is the backstop; this keeps the queue
## clean the moment the guest goes.
func _drop_guest_fight_jobs(guest: Guest) -> void:
	for i in range(_jobs.size() - 1, -1, -1):
		var job: Dictionary = _jobs[i]
		if String(job.get("kind", "")) == "fight" and job.get("guest") == guest:
			_jobs.remove_at(i)


func _prune_dead_guests() -> void:
	for g in _guests.duplicate():
		if not g.is_alive():
			_push_death_alert("%s died" % g.agent_name, g.current_cell())
			_ledger_count("guests_killed")
			_release_name(g.agent_name)
			g.release_all_claims()
			_drop_guest_fight_jobs(g)
			_guests.erase(g)
			g.queue_free()
	# Claim audit: release any tile or facility claim held by an id
	# that is no longer a living guest or staff member. Every
	# release path is supposed to free its own claims, but if any
	# path ever misses one the tile stays claimed forever - which is
	# how an airlock can end up with no free tile even though it
	# looks empty, so no shuttle can ever dock there. This frees
	# leaked claims within a few seconds instead of blocking the
	# station for good. Only ids outside the current guest and
	# staff lists are released, so a living agent's reservation is
	# never touched.
	var valid_ids: Array = []
	for g in _guests:
		valid_ids.append(g.guest_id)
	for member in _staff:
		valid_ids.append(member.staff_id)
	# The trader claims tiles and facilities under TRADER_ID: keep
	# their claims while they are alive, and let the audit free
	# them once they are gone (death releases claims too, this is
	# the backstop).
	if _trader != null and is_instance_valid(_trader) and _trader.is_alive():
		valid_ids.append(Trader.TRADER_ID)
	_reservations.release_stale(valid_ids)


## Allocate the next shared agent id (see _next_agent_id). Ids are
## never reused, and Trader.TRADER_ID is skipped so the recurring
## trader's fixed id can never be handed to a guest or staff member.
func _allocate_agent_id() -> int:
	if _next_agent_id == Trader.TRADER_ID:
		_next_agent_id += 1
	var id := _next_agent_id
	_next_agent_id += 1
	return id


func _create_guest(cell: Vector2i, archetype: int = -1, stay_override: float = -1.0, purpose: int = -1, options: Dictionary = {}) -> Guest:
	var guest := Guest.new()
	add_child(guest)
	guest.process_mode = Node.PROCESS_MODE_PAUSABLE  # frozen while the game is paused
	# _pick_purpose() is -1 when no service is open. That is
	# unreachable in play (the shuttle picked its purpose
	# before docking, while a service was open), but a -1
	# purpose would crash Guest.setup on PURPOSE_PARAMS[-1],
	# so fall back to Diner rather than crash.
	var guest_purpose := purpose
	if guest_purpose < 0:
		guest_purpose = _pick_purpose()
	if guest_purpose < 0:
		guest_purpose = Guest.Purpose.DINER
	# The view's fixture-only brightness query rides along for
	# the dark-room satisfaction malus (Matt, 2026-12-18),
	# sampled by the guest at use completion.
	# QUESTS_FACTION_REP: faction is rolled here, weighted by
	# faction reputation, unless a quest forced it; the arrival
	# rep snapshot rides along for negative-satisfaction scaling.
	if not options.has("faction"):
		options["faction"] = _quests.roll_faction()
	options["faction_rep"] = _quests.rep_for(int(options["faction"]))
	guest.setup(_grid, _rooms, _reservations, _allocate_agent_id(), _pick_archetype() if archetype < 0 else archetype, guest_purpose, _shuttles, _power, _food, _medical, Callable(_view, "fixture_brightness_at") if _view != null else Callable(), options)
	guest.weapon_tier = _weapon_tier
	guest.agent_name = _unique_name(false)
	guest.spawn_at(cell, stay_override)
	guest.status_changed.connect(_refresh_hud)
	guest.departed.connect(_on_guest_departed)
	guest.died.connect(_on_guest_died_quest)
	guest.paid.connect(_on_guest_paid)
	guest.service_completed.connect(_on_guest_service_completed)
	guest.cat_petted.connect(_on_cat_petted)
	guest.tipped.connect(_on_guest_tipped)
	guest.shot_fired.connect(_on_guest_shot)
	# The jukebox signal is added by the agents half of this
	# batch; guard it so Main still works if that half lands
	# later (or if a guest never plays a jukebox).
	if guest.has_signal("jukebox_played"):
		guest.jukebox_played.connect(note_jukebox_played)
	_guests.append(guest)
	if guest.archetype == Guest.Archetype.VIP:
		_ledger_count("visits_vips")
	match guest_purpose:
		Guest.Purpose.DINER:
			_ledger_count("visits_diners")
		Guest.Purpose.TRUCKER:
			_ledger_count("visits_truckers")
		Guest.Purpose.GAMBLER:
			_ledger_count("visits_gamblers")
		Guest.Purpose.LEISURE:
			_ledger_count("visits_leisure")
		Guest.Purpose.LODGER:
			_ledger_count("visits_lodgers")
		Guest.Purpose.REVELLER:
			_ledger_count("visits_revellers")
		Guest.Purpose.OVERNIGHT:
			_ledger_count("visits_overnight")
		Guest.Purpose.GENERALIST:
			_ledger_count("visits_traders")
	return guest


## An event just fired: log its message, so it stays in the Events
## tab instead of vanishing after a few seconds.
func _on_event(text: String) -> void:
	_log(text)
	_refresh_hud()


## Licence check for the events system (price shock gate).
func _licence_owned_id(tier_id: String) -> bool:
	return _licences_owned.has(tier_id)


# --- Quests / faction reputation (QUESTS_FACTION_REP) ------------------
# quests.gd owns the state; these are Main's snapshot and actions.

var _quest_context_cache: Dictionary = {}
var _quest_context_at := -100.0

func _quest_context() -> Dictionary:
	var now := _game_seconds()
	if now - _quest_context_at < 0.5 and not _quest_context_cache.is_empty():
		return _quest_context_cache
	_quest_context_at = now
	var population := 0
	for guest in _guests:
		if guest.is_alive():
			population += 1
	var staff_candidates: Array = []
	for member in _staff:
		if member.is_alive() and not member.is_for_sale:
			population += 1
			if not member.is_bot and not member.is_leaving():
				staff_candidates.append({"id": member.staff_id, "name": _staff_label(member)})
	if _trader != null and is_instance_valid(_trader) and _trader.is_alive():
		population += 1
	var freeze_services: Array = []
	for need in RoomMap.SERVICE_NEEDS:
		if _rooms.is_service_frozen(need):
			continue
		for room in _rooms.rooms:
			if not room.is_staff_only and _rooms.has_service_bar(room, need):
				freeze_services.append(need)
				break
	# QUEST_NEIGHBOUR_FIXES: a Renowned room is only offered
	# when every requirement slot has an alternative whose
	# licences are all owned, so the room is buildable now.
	var renowned_candidates: Array = []
	var finish_tiers := {
		"WINDOW": "basics_2", "FULL_CARPETED": "hotel_3",
		"FULL_CHECKERED": "dining_4", "FULL_CASINO": "gaming_3",
		"FULL_LAMINATED": "liquor_3", "FULL_REINFORCED": "fuel_3",
	}
	for room_type in RoomMap.ROOM_TIERS:
		var tiers: Array = RoomMap.ROOM_TIERS[room_type]
		if tiers.size() < 4 or _rooms.has_renowned(room_type):
			continue
		var buildable := true
		for slot in tiers[3]["slots"]:
			var slot_ok := false
			for alternative in slot:
				var alt_ok := true
				for item in alternative:
					if item is String:
						var tier_id: String = String(finish_tiers.get(String(item), ""))
						if not tier_id.is_empty() and not _licence_owned_id(tier_id):
							alt_ok = false
					else:
						var machine_tier: String = String(_machine_tier.get(int(item), ""))
						if not machine_tier.is_empty() and not _licence_owned_id(machine_tier):
							alt_ok = false
				if alt_ok:
					slot_ok = true
					break
			if not slot_ok:
				buildable = false
				break
		if buildable:
			renowned_candidates.append(room_type)
	var has_kitchen := false
	var working_kitchen := false
	var has_cook := false
	for member in _staff:
		if member.is_alive() and not member.is_for_sale \
				and not member.is_leaving() and member.job_priority("cook") > 0:
			has_cook = true
			break
	for c in _grid.machine_cells():
		var machine: int = _grid.get_machine(c)
		if machine == StationGrid.Machine.KITCHEN \
				or machine == StationGrid.Machine.GOURMET_KITCHEN:
			has_kitchen = true
			if has_cook and _grid.is_machine_on(c) \
					and _power.is_powered(c) and not _grid.is_worn(c):
				working_kitchen = true
	var quest_raiders_alive := {}
	for raider in _raiders:
		if raider.quest_id > 0:
			quest_raiders_alive[raider.quest_id] = int(quest_raiders_alive.get(raider.quest_id, 0)) + 1
	var quest_raiders_approaching := {}
	for ship in _approaching_raiders:
		var qid: int = int(ship.get("quest_id", 0))
		if qid > 0:
			quest_raiders_approaching[qid] = int(quest_raiders_approaching.get(qid, 0)) + int(ship["count"])
	_quest_context_cache = {
		"day": _day,
		"reputation": _reputation,
		"credits": _credits,
		"population": population,
		"free_airlock": _shuttles.free_airlock_count() > 0,
		"any_service_open": _rooms.any_guest_service_open("hunger") \
			or _rooms.any_guest_service_open("rest") \
			or _rooms.any_guest_service_open("recreation"),
		"hunger_open": _rooms.any_guest_service_open("hunger"),
		"recreation_open": _rooms.any_guest_service_open("recreation"),
		"max_airlock_tiles": _shuttles.largest_airlock_capacity(),
		"quest_shuttles_in_flight": _shuttles.quest_in_flight_map(),
		"hull_available": not _quest_hull_walls().is_empty(),
		"staff_candidates": staff_candidates,
		"freeze_services": freeze_services,
		"renowned_candidates": renowned_candidates,
		"renowned_types": _rooms.renowned_types(),
		"has_kitchen": has_kitchen,
		"working_kitchen": working_kitchen,
		"fuel_licence": _licence_owned_id("fuel_1"),
		"fuel_capacity": _fuel.capacity(),
		"quest_raiders_alive": quest_raiders_alive,
		"quest_raiders_approaching": quest_raiders_approaching,
	}
	return _quest_context_cache


func _quest_earn(amount: int) -> void:
	_ledger_earn("quests", amount)
	_refresh_hud()


func _quest_take_fuel(wanted: int) -> int:
	var taken := 0
	while taken < wanted and _fuel.take_unit():
		taken += 1
	return taken


func _quest_spawn_guests(spec: Dictionary) -> bool:
	return _shuttles.dock_shuttle(int(spec["count"]), int(spec["archetype"]),
		int(spec["purpose"]), spec)


func _quest_release_guests(quest_id: int) -> void:
	for guest in _guests:
		if guest.quest_id == quest_id and guest.is_alive():
			guest.force_depart()


## QUEST_NEIGHBOUR_FIXES: abandon/fail stops quest arrivals.
## Inbound shuttles/raider ships turn away; aboard quest
## guests leave without free service or reputation movement;
## aboard quest raiders stay hostile but untracked.
func _quest_cancel_arrivals(quest_id: int) -> void:
	_shuttles.cancel_quest_shuttles(quest_id)
	for ship in _approaching_raiders.duplicate():
		if int(ship.get("quest_id", 0)) == quest_id:
			_approaching_raiders.erase(ship)
	for raider in _raiders:
		if raider.quest_id == quest_id:
			raider.quest_id = 0
	for guest in _guests:
		if guest.quest_id == quest_id and guest.is_alive():
			guest.quest_id = 0
			guest.free_service = false
			guest.quest_rep_suppressed = true
			guest.force_depart()


func _quest_hull_walls() -> Array:
	var out: Array = []
	for y in _grid.size.y:
		for x in _grid.size.x:
			var c := Vector2i(x, y)
			if _grid.get_tile(c) != StationGrid.Tile.WALL:
				continue
			var touches_room := false
			var touches_space := false
			for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var t: int = _grid.get_tile(c + d)
				if t == StationGrid.Tile.FLOOR:
					touches_room = true
				elif t == StationGrid.Tile.SPACE:
					touches_space = true
			if touches_room and touches_space:
				out.append(c)
	return out


func _quest_start_raiders(count: int, quest_id: int) -> bool:
	var walls := _quest_hull_walls()
	if walls.is_empty():
		return false
	var wall: Vector2i = walls[randi() % walls.size()]
	var entry := NONE_CELL
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		if _grid.get_tile(wall + d) == StationGrid.Tile.FLOOR:
			entry = wall + d
			break
	if entry == NONE_CELL or _rooms.room_at(entry) == null:
		return false
	_begin_raider_approach(wall, entry, count, quest_id)
	_log("Raider ship approaching the hull!")
	return true


## Skilled applicant reward: same waiting-applicant slot as the
## event, but no hire fee and guaranteed skill levels by rarity.
func _quest_applicant_reward(rarity: String) -> bool:
	if _applicant != null:
		return false
	var cell := _find_airlock_cell()
	if cell == Vector2i(-1, -1):
		return false
	var member := _add_staff_member(cell, false, true)
	member.agent_name = _unique_name(false)
	member.roll_applicant_skills()
	var skills := [Staff.Skill.SOCIAL, Staff.Skill.BUILDING, Staff.Skill.REPAIR,
		Staff.Skill.COOKING, Staff.Skill.CLEANING, Staff.Skill.COMBAT]
	skills.shuffle()
	match rarity:
		"common":
			member.set_skill_level(int(skills[0]), 4)
		"uncommon":
			member.set_skill_level(int(skills[0]), randi_range(4, 5))
		"rare":
			member.set_skill_level(int(skills[0]), randi_range(4, 5))
			member.set_skill_level(int(skills[1]), randi_range(4, 5))
	member.thought = "Applying for work"
	_applicant = member
	_applicant_timer = APPLICANT_WAIT_SECONDS
	_applicant_cost = 0
	_log("Quest applicant: %s offers to join the crew for free. Answer on the Events tab." % member.agent_name)
	_refresh_hud()
	return true


## UI seam for the quest window (ui.gd alert click).
func get_quest_window(quest_id: int) -> Dictionary:
	return _quests.window_payload(quest_id)


func accept_quest(quest_id: int) -> void:
	if _quests.accept_quest(quest_id):
		_refresh_hud()


func decline_quest(quest_id: int) -> void:
	if _quests.decline_quest(quest_id):
		_refresh_hud()


func abandon_quest(quest_id: int) -> void:
	if _quests.abandon_quest(quest_id):
		_refresh_hud()


func claim_quest_reward(quest_id: int, choice: String) -> bool:
	var claimed := _quests.claim_reward(quest_id, choice)
	_refresh_hud()
	return claimed


func get_faction_rows() -> Array:
	return _quests.faction_rows()


## Solar flare start (events hook): blue holds +50 power
## capacity, both hold their light colour, for one minute.
## A second flare replaces the first (colour, timer, bonus).
func _start_flare(blue: bool) -> void:
	_flare_timer = StationEvents.FLARE_SECONDS
	_flare_color = FLARE_BLUE_COLOR if blue else FLARE_ORANGE_COLOR
	_power.set_bonus(StationEvents.BLUE_FLARE_POWER if blue else 0)
	_update_light_override()


## Per-frame event effects: flare countdown, applicant
## timeout, and the light override pick. Red alert (raiders
## aboard) outranks a flare; with neither, the override
## clears and the player's stored light colours show again
## exactly as set — they were never written.
func _update_event_effects(delta: float) -> void:
	if _flare_timer > 0.0:
		_flare_timer -= delta
		if _flare_timer <= 0.0:
			_flare_timer = 0.0
			_power.set_bonus(0)
			_log("The solar flare passes.")
	if _applicant != null:
		if not is_instance_valid(_applicant) or not _applicant.is_alive():
			_applicant = null
		else:
			_applicant_timer -= delta
			if _applicant_timer <= 0.0:
				_dismiss_applicant("got tired of waiting and left")
	_update_light_override()


func _update_light_override() -> void:
	if _view == null:
		return
	if not _raiders.is_empty():
		_view.set_light_override(RED_ALERT_COLOR, true)
	elif _flare_timer > 0.0:
		_view.set_light_override(_flare_color, true)
	else:
		_view.set_light_override(Color.WHITE, false)


## EXPLOSION_KILLS_AGENTS (Matt, 2026-12-31): every agent
## standing on a tile an explosion removes dies — guests, staff
## (bots, for-sale stock and the applicant included), trader,
## cats, rats and raiders alike; Main owns all the lists, so
## Events calls this hook with the blast cells. Death goes
## through each kind's own damage path, so alerts, ledger
## counts, claim release and the raider bounty all run as for
## any other death. Lists are snapshotted: death handlers erase
## from them while this iterates.
func _kill_agents_in_blast(cells: Array) -> int:
	var blast: Dictionary = {}
	for c in cells:
		blast[c] = true
	var killed := 0
	for guest in _guests.duplicate():
		if is_instance_valid(guest) and guest.is_alive() and blast.has(guest.current_cell()):
			guest.take_damage(10000.0, "Killed in an explosion")
			killed += 1
	for member in _staff.duplicate():
		if is_instance_valid(member) and member.is_alive() and blast.has(member.current_cell()):
			member.take_damage(10000.0, "Killed in an explosion")
			killed += 1
	if _trader != null and is_instance_valid(_trader) and _trader.is_alive() and blast.has(_trader.current_cell()):
		_trader.take_damage(10000.0, "Killed in an explosion")
		killed += 1
	for cat in _cats.duplicate():
		if is_instance_valid(cat) and cat.is_alive() and blast.has(cat.current_cell()):
			cat.take_hit(10000.0)
			killed += 1
	for rat in _rats.duplicate():
		if is_instance_valid(rat) and rat.is_alive() and blast.has(rat.current_cell()):
			rat.take_hit(10000.0)
			killed += 1
	for raider in _raiders.duplicate():
		if is_instance_valid(raider) and raider.is_alive() and blast.has(raider.current_cell()):
			raider.take_hit(10000.0)
			killed += 1
	return killed


## Rat infestation event hook: spawn up to `count` rats on
## free breathable floor tiles in `room` (one per tile, like
## the shuttle rats). Returns how many actually spawned.
func _spawn_rats_in_room(room: RoomMap.Room, count: int) -> int:
	var cells: Array[Vector2i] = []
	for c in room.cells:
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		if not _rooms.is_breathable(c):
			continue
		var occupied := false
		for rat in _rats:
			if rat.current_cell() == c:
				occupied = true
				break
		if not occupied:
			cells.append(c)
	cells.shuffle()
	var spawned := 0
	for c in cells:
		if spawned >= count:
			break
		_create_rat(c)
		spawned += 1
	return spawned


## Skilled applicant event hook: the candidate steps into a
## free airlock and waits APPLICANT_WAIT_SECONDS for an
## answer. False when one is already waiting or no airlock
## cell is free, so the event pick renormalises elsewhere.
func _applicant_arrive() -> bool:
	if _applicant != null:
		return false
	var cell := _find_airlock_cell()
	if cell == Vector2i(-1, -1):
		return false
	var member := _add_staff_member(cell, false, true)
	member.agent_name = _unique_name(false)
	member.roll_applicant_skills()
	member.thought = "Applying for work"
	_applicant = member
	_applicant_timer = APPLICANT_WAIT_SECONDS
	_applicant_cost = StationEvents.APPLICANT_COST
	_log("Skilled applicant: %s (all skills 3+) offers to join the crew for %dcr. Answer on the Events tab." % [member.agent_name, StationEvents.APPLICANT_COST])
	_refresh_hud()
	return true


## Send the waiting applicant away (decline or timeout):
## they walk to an airlock and leave like any quitter.
func _dismiss_applicant(reason: String) -> void:
	if _applicant == null:
		return
	var member := _applicant
	_applicant = null
	member.is_for_sale = false
	_log("%s %s." % [member.agent_name, reason])
	member.quit()
	_refresh_hud()


## Events-tab seam: the waiting applicant, or {} when none.
func get_applicant() -> Dictionary:
	if _applicant == null or not is_instance_valid(_applicant):
		return {}
	return {
		"name": _applicant.agent_name,
		"skills": _applicant._skills_text(),
		"cost": _applicant_cost,
		"seconds_left": int(ceilf(maxf(0.0, _applicant_timer))),
		"affordable": _credits >= _applicant_cost,
	}


## Accept the applicant: pay APPLICANT_COST, they join the
## crew at once (schedule/priorities/meal tier were set at
## spawn like any hire). Insufficient credits: no accept,
## they keep waiting until the timeout.
func accept_applicant() -> void:
	if _applicant == null:
		return
	if _credits < _applicant_cost:
		_log("Need %dcr to hire %s (have %dcr)." % [_applicant_cost, _applicant.agent_name, _credits])
		_refresh_hud()
		return
	_ledger_spend("wages", _applicant_cost)
	_ledger_count("staff_hired")
	var member := _applicant
	_applicant = null
	member.is_for_sale = false
	member.thought = "Ready to work"
	_log("%s joined the crew" % member.agent_name)
	_refresh_hud()


func decline_applicant() -> void:
	_dismiss_applicant("was turned away and left")


# --- Staff -------------------------------------------------------------------

## Hire one staff member for a 50cr fee. Staff arrive through an
## airlock room, like guests, but they wear EVA suits, so they do
## not need a shuttle docked there, or air in the room.
func _hire_staff() -> void:
	if _credits < HIRE_COST:
		_log("Need %dcr to hire staff (have %dcr)." % [HIRE_COST, _credits])
		_refresh_hud()
		return
	var cell := _find_airlock_cell()
	if cell == Vector2i(-1, -1):
		_log("No airlock to hire staff: build an airlock room (a room with a door to the outside and a door to the station), then press H.")
		_refresh_hud()
		return
	_ledger_spend("wages", HIRE_COST)
	_ledger_count("staff_hired")
	_add_staff_member(cell)
	_refresh_hud()


## Create a staff member on a cell and wire them up. The hiring fee
## is the caller's job: the starting staff member is free, and a
## hire has already paid by this point. Humans are uncapped (Matt
## 2026-12-16); the staffbot cap is checked on the trader buy path.
func _add_staff_member(cell: Vector2i, is_bot: bool = false, is_for_sale: bool = false) -> Staff:
	var member := Staff.new()
	add_child(member)
	member.process_mode = Node.PROCESS_MODE_PAUSABLE  # frozen while the game is paused
	member.is_for_sale = is_for_sale
	# The suit API (EVA step 2): Main owns the unified suit pool,
	# staff take/return/lose through these callables and read the
	# free count before walking to a rack for nothing. A stale
	# staff.gd without the parameter fails this call loudly; a
	# stale main.gd without it leaves suits uncounted (staff suit
	# up anyway) — either mismatch is recognisable, not silent.
	member.setup(_grid, _rooms, _reservations, _allocate_agent_id(), Callable(self, "_staff_credits"), _power, _food, _medical, is_bot, Callable(self, "_game_would_start_now"), {
		"take": Callable(self, "try_take_suit"),
		"return": Callable(self, "return_suit"),
		"lose": Callable(self, "lose_suit"),
		"free": Callable(self, "free_suit_count"),
		"build_may_land": Callable(self, "_eva_build_may_land"),
	})
	# A new hire starts on a copy of the station default
	# template; the player edits their own copy on the Schedule
	# tab. A for-sale bot gets a copy for display, but adoption
	# re-copies the then-current template (see _adopt_staffbot),
	# so the template in force when it is bought is the one
	# that counts.
	member.set_job_priorities(_default_job_priorities(is_bot))
	# Meal tier from the station template (Matt, 2026-12-15);
	# bots carry it unused. A stale staff.gd without
	# set_meal_tier fails here loudly, like the suit API.
	member.set_meal_tier(_meal_tier_default)
	# A new hire (and the starter) inherits the station shift
	# pattern live: no override until the player paints their
	# Schedule-tab row. Bots ignore it (always Work).
	member.set_station_schedule(get_staff_schedule_default())
	# A new hire gets the station's current laser tier: weapon
	# upgrades are station-wide, so a hire after a purchase does
	# not start on the stock laser.
	member.weapon_tier = _weapon_tier
	# A human hire gets a random name; a staffbot gets a
	# designation, not a human name ("Unit 1", "Unit 2", ...).
	# A bot for sale gets neither yet — both happen at adoption
	# (see _adopt_staffbot), when it joins the crew for real.
	if is_for_sale:
		member.agent_name = ""
	elif is_bot:
		member.agent_name = "Unit %d" % _next_bot_number
		_next_bot_number += 1
	else:
		member.agent_name = _unique_name(false)
	member.spawn_at(cell)
	member.status_changed.connect(_refresh_hud)
	member.job_done.connect(_on_staff_job_done)
	member.job_failed.connect(_on_staff_job_failed)
	member.shot_fired.connect(_on_staff_shot)
	member.paid.connect(_on_staff_paid)
	member.cat_petted.connect(_on_cat_petted)
	member.left.connect(_on_staff_left)
	member.died.connect(_on_staff_died)
	member.need_warning.connect(_on_staff_need_warning)
	if member.has_signal("jukebox_played"):
		member.jukebox_played.connect(note_jukebox_played)
	_staff.append(member)
	if not is_for_sale:
		_log("%s joined the crew" % member.agent_name)
	return member


## How many human staff (not staffbots) are aboard.
func _human_staff_count() -> int:
	var n := 0
	for member in _staff:
		if not member.is_bot:
			n += 1
	return n


## How many staffbots are aboard: the 4-bot cap counts crew bots.
## For-sale bots in the cargo dock do not count: they draw no power, do no jobs,
## and are stock, not crew (see _crew_bot_count).
func _bot_count() -> int:
	var n := 0
	for member in _staff:
		if member.is_bot and not member.is_for_sale:
			n += 1
	return n


## A display name no agent aboard is using: a random full name for
## a guest or staff member, a random nickname + last name for a
## raider. The name is marked used at once, so the next roll cannot
## return it. The pool (41 first x 40 last) is far larger than the
## crew, so the re-roll loop never runs out.
func _unique_name(is_raider: bool) -> String:
	var n := ""
	if is_raider:
		n = AgentNames.random_raider_name(_used_names)
	else:
		n = AgentNames.random_full_name(_used_names)
	_used_names[n] = true
	return n


## A cat's nickname, unique among agents currently aboard: a bare
## nickname from the same list raiders pull theirs from.
func _unique_cat_name() -> String:
	var n := AgentNames.random_cat_name(_used_names)
	_used_names[n] = true
	return n


## Free a display name when its agent leaves or dies, so a later
## agent can roll it again. Erasing a name that was never tracked
## (a bot designation) is a no-op.
func _release_name(n: String) -> void:
	_used_names.erase(n)


## Display label for a staff member in a log line: the name when
## one was assigned, "Staff %d" / "Bot %d" otherwise.
func _staff_label(member: Staff) -> String:
	if not member.agent_name.is_empty():
		return member.agent_name
	return ("Bot %d" % member.staff_id) if member.is_bot else ("Staff %d" % member.staff_id)


## Power the staffbots in hire order: the first bot hired gets
## power first, and a bot past the powered count shuts down until
## power returns. set_powered is a no-op when nothing changed, so
## calling this every frame is cheap.
func _update_staffbot_power() -> void:
	var powered := _power.powered_staffbot_count()
	var i := 0
	for member in _staff:
		if not member.is_bot:
			continue
		# For-sale bots are stock, not crew: they draw no power
		# and never shut down, so they are skipped entirely —
		# counting them would steal a powered slot from a crew bot.
		if member.is_for_sale:
			continue
		member.set_powered(i < powered)
		i += 1


## Fire the most recently hired staff member who has not already
## started leaving. They walk to an airlock and leave; they are still
## paid until they are gone.
func _fire_staff() -> void:
	for i in range(_staff.size() - 1, -1, -1):
		# For-sale bots are stock, not crew: F never fires one.
		if _staff[i].is_for_sale:
			continue
		if not _staff[i].is_leaving():
			_ledger_count("staff_fired")
			_quests.staff_fired(_staff[i].staff_id)
			_staff[i].quit()
			_refresh_hud()
			return
	_log("No staff to fire.")
	_refresh_hud()


## Fire one specific staff member by their get_people() key
## ("staff_<instance id>"), so the People tab can fire any
## member in any order instead of only the most recent hire.
## For-sale bots are stock, not crew, and members already
## walking out are skipped, like _fire_staff.
func _fire_staff_by_key(key: String) -> void:
	for member in _staff:
		if "staff_%d" % member.get_instance_id() == key:
			if not member.is_for_sale and not member.is_leaving():
				_ledger_count("staff_fired")
				_quests.staff_fired(member.staff_id)
				member.quit()
				_refresh_hud()
				return
			break
	_log("No staff to fire.")
	_refresh_hud()


func _pay_wages() -> void:
	for member in _staff.duplicate():
		# A staffbot earns no wage: skip it entirely. Neither
		# does stock or a waiting applicant (is_for_sale).
		if member.is_bot or member.is_for_sale:
			continue
		if _credits >= WAGE_AMOUNT:
			_ledger_spend("wages", WAGE_AMOUNT)
		elif not member.is_leaving():
			# Only log and quit once: a staff member already
			# walking to the airlock is not charged again, and does
			# not spam the log on every wage tick while leaving.
			_log("%s quit (unpaid wages)" % _staff_label(member))
			_quit_alert_ids[member.get_instance_id()] = true
			member.quit()
	_refresh_hud()


## Re-derive the pending job queue from the grid: every worn
## facility needs a repair job, every messy tile needs a cleaning
## job. Jobs already pending, or already being worked by a staff
## member, are not duplicated.
## Multi-agent games (sabacc, holo-chess), owned by Main.
## An agent that sits down at a game table waits in USING with a
## game anchor set and game id 0; _update_games seats them in a
## session for that table. A session is WAITING until enough
## players are seated (the machine's min), then PLAYING for the
## game's length, then every seated player finishes together
## (each pays their own locked price and gains satisfaction, and
## the machine wears once — holo-chess does, sabacc is
## furniture and never wears). A waiting session that does not fill
## within GAME_WAIT_TIMEOUT dissolves and its players give up
## with no penalty — except staff, who never wait with no partner
## coming: a staff member in a session that is still waiting leaves
## at once unless a partner is already on their way to the table
## (and they do not walk to an empty table in the first place; see
## _game_would_start_now). A sabacc session that already started is open
## to late joiners: a newcomer takes a free seat and plays out
## the remaining time, which is not extended for them. A
## holo-chess session stays closed: a latecomer gets a new
## waiting session for the same table. A session with no players
## is erased. An agent that aborts, dies, or leaves drops out by
## clearing its game id, so it is never finished or given up twice.
func _update_games(delta: float) -> void:
	# Seat agents that are waiting for a game (USING, at a game
	# anchor, no session yet) into a session for their table, or
	# start a new one. Sabacc is open: an agent may join a game
	# already in progress when it has a free seat, and the game's
	# remaining time is not extended for them. Holo-chess stays
	# closed: a latecomer gets a new waiting session for the
	# same table.
	for agent in _game_agents():
		if agent.game_id() != 0:
			continue
		var anchor: Vector2i = agent.game_anchor()
		if anchor == NONE_CELL:
			continue
		var machine: int = agent.using_machine()
		var session_id := -1
		# Sabacc late join: a game in progress with a free seat
		# takes the newcomer. The timer is not touched.
		if machine == StationGrid.Machine.SABACC:
			for id in _games.keys():
				var session: Dictionary = _games[id]
				if session["anchor"] == anchor and String(session["state"]) == "playing":
					if _session_players(id).size() < StationGrid.facility_capacity(machine):
						session_id = id
						break
		if session_id < 0:
			for id in _games.keys():
				var session: Dictionary = _games[id]
				if session["anchor"] == anchor and String(session["state"]) == "waiting":
					session_id = id
					break
		if session_id < 0:
			session_id = _next_game_id
			_next_game_id += 1
			_games[session_id] = {
				"anchor": anchor,
				"machine": machine,
				"state": "waiting",
				"timer": 0.0,
				"wait": GAME_WAIT_TIMEOUT,
			}
		agent.set_game_id(session_id)
		# A sabacc late joiner missed the start: set their thought
		# now, since the session will not call game_started() again.
		if session_id >= 0:
			var joined: Dictionary = _games[session_id]
			if String(joined["state"]) == "playing":
				agent.game_started()
	# Advance each session.
	for id in _games.keys().duplicate():
		var session: Dictionary = _games[id]
		var anchor: Vector2i = session["anchor"]
		var machine: int = session["machine"]
		var players := _session_players(id)
		if players.is_empty():
			_games.erase(id)
			continue
		# The table is gone or worn out mid-game (a raider smashed
		# it): dissolve the session and let the players re-decide.
		# A gone table also aborts the players' own use checks, so
		# this only matters for a worn one.
		if _grid.get_machine(anchor) != machine or _grid.is_worn(anchor):
			for player in players:
				player.give_up_game("The game is broken!")
			_games.erase(id)
			continue
		if String(session["state"]) == "waiting":
			if players.size() >= StationGrid.min_players(machine):
				session["state"] = "playing"
				session["timer"] = StationGrid.game_length(machine)
				for player in players:
					player.game_started()
			else:
				# Staff never wait for a game with no partner coming:
				# a staff member seated in a session that is still
				# waiting leaves at once — unless a partner is already
				# on their way to this table, in which case they stay
				# and the game starts when the partner sits down. The
				# gate in Staff._find_best_facility keeps them from
				# walking to an empty table in the first place; this
				# is the safety net for the race where the partner
				# left, fled, or timed out while they walked over.
				# Guests (and the trader) keep waiting out the
				# 20s timeout as before.
				for player in players:
					if player is Staff and players.size() + _game_incoming_count(anchor, machine) < StationGrid.min_players(machine):
						player.give_up_game("No game starting — back to work")
				session["wait"] = float(session["wait"]) - delta
				if float(session["wait"]) <= 0.0:
					for player in players:
						player.give_up_game()
					_games.erase(id)
		else:
			session["timer"] = float(session["timer"]) - delta
			if float(session["timer"]) <= 0.0:
				# One wear per finished game, not per player.
				_grid.add_wear(anchor)
				for player in players:
					player.finish_game()
				_games.erase(id)


## Every agent currently seated at a game table (USING, with a
## game anchor): guests and staff, so a staff dealer can fill a
## sabacc table alongside guests.
func _game_agents() -> Array:
	var out: Array = []
	for g in _guests:
		if g.state == Guest.State.USING and g.game_anchor() != NONE_CELL:
			out.append(g)
	for s in _staff:
		if s.state == Staff.State.USING and s.game_anchor() != NONE_CELL:
			out.append(s)
	# The trader plays too: a trader seated at a sabacc or
	# holo-chess table fills a seat like any other agent.
	if _trader != null and is_instance_valid(_trader):
		if _trader.state == Trader.State.USING and _trader.game_anchor() != NONE_CELL:
			out.append(_trader)
	return out


## The agents currently in game session `id` (USING, with this
## session id).
func _session_players(id: int) -> Array:
	var out: Array = []
	for agent in _game_agents():
		if agent.game_id() == id:
			out.append(agent)
	return out


## Would a staff member sitting down at this table start playing
## soon? Yes when a sabacc game is already playing with a free
## seat (late join), or when the players already seated plus the
## agents already on their way to this table are one short of the
## minimum — the staff member completes the game, either at once
## or when the partner now walking over sits down. A partner on
## their way counts: staff walk to a table with one coming. Staff
## ask this before walking to a game table at all (see
## Staff._find_best_facility): they never wait for a game with no
## partner coming.
func _game_would_start_now(anchor: Vector2i, machine: int) -> bool:
	var incoming := _game_incoming_count(anchor, machine)
	for id in _games.keys():
		var session: Dictionary = _games[id]
		if session["anchor"] != anchor:
			continue
		var players := _session_players(id)
		if players.size() >= StationGrid.facility_capacity(machine):
			continue
		if String(session["state"]) == "playing":
			if machine == StationGrid.Machine.SABACC:
				return true
			continue
		if players.size() + incoming >= StationGrid.min_players(machine) - 1:
			return true
	# No session at this table yet: a partner already on their way
	# is enough — sitting down with them on the way makes the game.
	if incoming >= StationGrid.min_players(machine) - 1:
		return true
	return false


## Agents currently walking to this game table (TO_FACILITY, same
## machine, same anchor): a partner on their way counts toward
## starting a game, so staff walk to a table with one coming — and
## a staff member already seated stays put while one is coming
## (see _update_games).
func _game_incoming_count(anchor: Vector2i, machine: int) -> int:
	var count := 0
	for g in _guests:
		if g.state == Guest.State.TO_FACILITY and g.using_machine() == machine and g.target_cell() == anchor:
			count += 1
	for s in _staff:
		if s.state == Staff.State.TO_FACILITY and s.using_machine() == machine and s.target_cell() == anchor:
			count += 1
	if _trader != null and is_instance_valid(_trader):
		if _trader.state == Trader.State.TO_FACILITY and _trader.using_machine() == machine and _trader.target_cell() == anchor:
			count += 1
	return count


## --- EVA step 3: external job classification (Matt ratified
## 2026-12-15) -------------------------------------------------
## Classification follows reachability, not tile type (Matt's
## edge cases): a build/fix/repair job is "interior" when an
## unsuited builder can stand on a work spot on the interior
## network, else "eva" when a suited builder can stand on a
## work spot on the network connected to an EVA Airlock's
## exterior, else "unreachable". So a deleted interior floor
## (hole surrounded by floor) rebuilds unsuited, new hull on
## space is EVA work, a machine on an exterior platform is
## interior only when the platform connects unsuited through
## the station, and courtyard blueprints in an O-shaped station
## are unreachable until an EVA door faces them. Interior is
## always preferred (hull repair from inside when possible).
## _refresh_jobs re-classifies the queued jobs every pass and
## marks "eva": true / "unreachable": true on the job dict;
## Staff.assign_job (step 2) handles marked jobs end-to-end.

## The two movement networks as cell -> true dictionaries, plus
## the EVA seed cells (for the connectivity guard, which must
## seed from the airlocks alone, not from a suited builder).
## Interior seeds: the floor of every docking airlock, cargo
## dock and EVA Airlock room, and every unsuited human's current
## cell — a builder already standing in a sealed annex makes it
## interior, an isolated exterior platform stays out. With no
## seed at all (no airlock of any kind, nobody inside) every
## unsuited-walkable cell counts as interior, the pre-EVA
## behaviour, so a station with no doors left does not flip
## all its work to EVA. EVA seeds: each EVA Airlock's exterior
## staff door and the space beside it, and every suited human's
## current cell (a stranded suited builder is EVA access in
## person, so their queue stays assignable while the airlock
## is gone). BFS is 4-direction, like staff nav; it only ever
## visits walkable cells, so it is bounded by the station, not
## the 200x200 grid.
func _eva_networks() -> Dictionary:
	var interior_seeds: Array[Vector2i] = []
	for room in _rooms.airlock_rooms():
		interior_seeds.append_array(room.cells)
	for room in _rooms.cargo_dock_rooms():
		interior_seeds.append_array(room.cells)
	for room in _rooms.eva_airlock_rooms():
		interior_seeds.append_array(room.cells)
	var eva_seeds: Array[Vector2i] = []
	for room in _rooms.eva_airlock_rooms():
		var door: Vector2i = room.eva_outer_door
		if door == NONE_CELL:
			continue
		eva_seeds.append(door)
		for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var n: Vector2i = door + d
			if _grid.in_bounds(n) and _grid.get_tile(n) == StationGrid.Tile.SPACE:
				eva_seeds.append(n)
	var suited_seeds: Array[Vector2i] = []
	for member in _staff:
		if member.is_bot or member.is_leaving():
			continue
		if member.is_suited():
			suited_seeds.append(member.current_cell())
		else:
			interior_seeds.append(member.current_cell())
	var interior: Dictionary
	if interior_seeds.is_empty():
		# No seed: fall back to every unsuited-walkable cell the
		# grid knows about through its rooms. Room floors cover
		# the station; door tiles between them are added by the
		# BFS below once any floor is seeded.
		var room_seeds: Array[Vector2i] = []
		for room in _rooms.rooms:
			room_seeds.append_array(room.cells)
		interior = _network_bfs(room_seeds, false, NONE_CELL)
	else:
		interior = _network_bfs(interior_seeds, false, NONE_CELL)
	var eva_all_seeds: Array[Vector2i] = []
	eva_all_seeds.append_array(eva_seeds)
	eva_all_seeds.append_array(suited_seeds)
	return {"interior": interior, "eva": _network_bfs(eva_all_seeds, true, NONE_CELL),
			"eva_seeds": eva_seeds}


## Breadth-first flood of the staff-walkable network for one
## suit state, from `seeds`. `blocked` is one extra cell treated
## as solid (the connectivity guard's hypothetical built tile);
## NONE_CELL blocks nothing. `blocked_cells` optionally blocks
## a whole set the same way (the guard's all-remaining-solid-
## blueprints hypothetical). Seeds that are not walkable for
## the suit state (a suited member standing on a machine tile
## mid-step, say) seed nothing.
func _network_bfs(seeds: Array[Vector2i], suited: bool, blocked: Vector2i, blocked_cells: Dictionary = {}) -> Dictionary:
	var seen := {}
	# Walkability memo for this flood: is_staff_walkable reads
	# eight neighbours for a space tile (border ring), and an
	# unmemoised flood re-ran it for every edge into the cell.
	var walkable: Dictionary = {}
	var queue: Array[Vector2i] = []
	for s in seeds:
		if s == blocked or blocked_cells.has(s) or seen.has(s):
			continue
		if not walkable.has(s):
			walkable[s] = _grid.in_bounds(s) \
					and _grid.is_staff_walkable(s, suited)
		if not bool(walkable[s]):
			continue
		seen[s] = true
		queue.append(s)
	var head := 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var n: Vector2i = c + d
			if n == blocked or blocked_cells.has(n) or seen.has(n):
				continue
			if not walkable.has(n):
				walkable[n] = _grid.in_bounds(n) \
						and _grid.is_staff_walkable(n, suited)
			if not bool(walkable[n]):
				continue
			seen[n] = true
			queue.append(n)
	return seen


## The pure work-spot candidates for a build/fix/repair job as
## if the builder's suit state were `suited`: the same rule
## Staff._work_spot_ok applies (in bounds, staff-walkable for
## that suit state, never on a machine, repair/fix refuse a
## blueprint tile except scaffolding suited), over the same
## bases Staff searches (the blueprint/break cell, or every
## footprint tile for a worn machine), minus claiming and
## distance order. Classification and the guard read spots
## through here so Main never promises a spot Staff refuses.
func _job_work_spots(kind: String, cell: Vector2i, suited: bool) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var bases: Array[Vector2i] = [cell]
	if kind == "repair":
		var machine: int = _grid.get_machine(cell)
		if machine == StationGrid.Machine.NONE:
			return out
		bases = []
		for offset in StationGrid.machine_footprint(machine, _grid.machine_facing(cell)):
			bases.append(cell + offset)
	for base in bases:
		for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
				Vector2i.UP + Vector2i.RIGHT, Vector2i.UP + Vector2i.LEFT,
				Vector2i.DOWN + Vector2i.RIGHT, Vector2i.DOWN + Vector2i.LEFT]:
			var n: Vector2i = base + d
			if out.has(n):
				continue
			if not _grid.in_bounds(n):
				continue
			if not _grid.is_staff_walkable(n, suited):
				continue
			if _grid.get_machine(n) != StationGrid.Machine.NONE:
				continue
			if kind != "build" and _grid.has_blueprint(n) and not (suited and _grid.is_scaffold(n)):
				continue
			out.append(n)
	return out


## Classify one build/fix/repair job by reachability (see the
## step-3 header): "interior", "eva" or "unreachable".
func _classify_job(kind: String, cell: Vector2i, networks: Dictionary) -> String:
	var interior: Dictionary = networks["interior"]
	for spot in _job_work_spots(kind, cell, false):
		if interior.has(spot):
			return "interior"
	var eva: Dictionary = networks["eva"]
	for spot in _job_work_spots(kind, cell, true):
		if eva.has(spot):
			return "eva"
	return "unreachable"


## True when completing the blueprint at `cell` would leave a
## solid tile/machine where scaffolding or floor is walkable
## now — the only builds that can disconnect anything. A floor
## or door blueprint completes walkable, a finish variant
## changes no tile, and a chair/wall-light-class machine never
## blocks path (StationGrid.blocks_path's exemptions).
func _blueprint_builds_solid(cell: Vector2i) -> bool:
	var bp: Dictionary = _grid.blueprint_at(cell)
	if bp.is_empty():
		return false
	var machine: int = int(bp.get("machine", StationGrid.Machine.NONE))
	if machine != StationGrid.Machine.NONE:
		# A lamp overlays a furniture segment and adds no
		# solidity of its own (Matt, 2026-12-30).
		return machine != StationGrid.Machine.WALL_LIGHT \
				and machine != StationGrid.Machine.LAMP \
				and machine != StationGrid.Machine.CANDLE \
				and machine != StationGrid.Machine.NUTS \
				and machine != StationGrid.Machine.CHAIR \
				and machine != StationGrid.Machine.ELEGANT_CHAIR \
				and machine != StationGrid.Machine.BARSTOOL
	var tile: int = int(bp.get("tile", StationGrid.Tile.SPACE))
	return tile == StationGrid.Tile.WALL or tile == StationGrid.Tile.WINDOW \
			or tile == StationGrid.Tile.VENT


## --- EVA guard context (performance fix, Matt 2026-12-15) -----
## The guard used to run three or four whole-network BFS floods
## PER solid external blueprint PER call, and it is called from
## get_warnings (bottom UI poll, every 0.25s, once per EVA
## blueprint) and from _assign_jobs (every 2s, once per idle
## member per pass per deferred job). With 50 pending wall
## blueprints that is 600 BFS/s from warnings alone, each over
## the whole suited network — the pending-construction lag.
##
## A context is built ONCE per assignment pass / completion /
## warning-cache miss and answers every guard query from one
## DFS: blocking one cell disconnects exactly the cells that
## cell dominates in the flow graph rooted at a virtual root
## joined to every EVA seed. In an undirected DFS tree, cell V
## dominates cell X (X != V, both in the seed component) iff V
## is an ancestor of X and the child C of V on the path to X
## has low[C] >= disc[V] (no back edge from C's subtree to a
## proper ancestor of V). That is the standard articulation
## characterisation; sim_eva.py proves the query against brute
## -force blocked-cell BFS on random graphs and mirrors the
## counts. Safe stand spots per blueprint depend only on the
## grid and the EVA seeds, so they are cached across contexts
## keyed by _eva_grid_version (bumped by tile/machine/blueprint
## /room changes; door open state does not change staff
## walkability, so it does not bump). Member positions and
## claims are still read live in the guard itself, so the
## two-builder race fix keeps its exact semantics.
const EVA_ROOT_CELL := Vector2i(-2, -2)  # virtual DFS root joining every EVA seed; never a real cell


## Safe-spot cache invalidation, connected in _ready to tile /
## machine / blueprint / room changes. The default argument
## lets the no-argument rooms_changed signal share it.
func _bump_eva_grid_version(_cells: Array = []) -> void:
	_eva_grid_version += 1


## Build the guard context for one pass: DFS articulation data
## over the suited seed component (the "before" network), the
## all-remaining-solid-blueprints hypothetical, safe stand
## spots per solid blueprint, and (when asked) which solid
## builds would disconnect a remaining EVA blueprint.
## `seed_override` is the stranded-queue fallback (no EVA
## Airlock: seed from the builder's own cell); safe spots are
## not cached then, because the seed moves with the builder.
func _eva_guard_context(networks: Dictionary, need_blueprint_inside: bool = true, seed_override: Array[Vector2i] = []) -> Dictionary:
	var seeds: Array[Vector2i] = []
	if not seed_override.is_empty():
		seeds.append_array(seed_override)
	else:
		for s in networks["eva_seeds"]:
			var seed: Vector2i = s
			seeds.append(seed)
	var walkable: Dictionary = {}
	var disc: Dictionary = {EVA_ROOT_CELL: 0}
	var low: Dictionary = {EVA_ROOT_CELL: 0}
	var parent: Dictionary = {EVA_ROOT_CELL: EVA_ROOT_CELL}
	var depth: Dictionary = {EVA_ROOT_CELL: 0}
	var tin: Dictionary = {EVA_ROOT_CELL: 0}
	var tout: Dictionary = {}
	var seed_set: Dictionary = {}
	for seed in seeds:
		seed_set[seed] = true
	var timer := 1
	var clock := 1
	# Iterative DFS from the virtual root. Frames are
	# [cell, neighbours, next_index]; neighbours are generated
	# once per node through the walkable cache, so the border
	# -ring test runs once per cell per context, not once per
	# edge per BFS as before.
	var root_neighbours: Array[Vector2i] = []
	for seed in seeds:
		if root_neighbours.has(seed):
			continue
		if not walkable.has(seed):
			walkable[seed] = _grid.in_bounds(seed) \
					and _grid.is_staff_walkable(seed, true)
		if bool(walkable[seed]):
			root_neighbours.append(seed)
	var stack: Array = [[EVA_ROOT_CELL, root_neighbours, 0]]
	while not stack.is_empty():
		var frame: Array = stack[stack.size() - 1]
		var cell: Vector2i = frame[0]
		var neighbours: Array = frame[1]
		var index: int = int(frame[2])
		if index < neighbours.size():
			frame[2] = index + 1
			var n: Vector2i = neighbours[index]
			if n == parent[cell]:
				continue
			if disc.has(n):
				low[cell] = mini(int(low[cell]), int(disc[n]))
				continue
			disc[n] = timer
			low[n] = timer
			timer += 1
			parent[n] = cell
			depth[n] = int(depth[cell]) + 1
			tin[n] = clock
			clock += 1
			var n_neighbours: Array[Vector2i] = []
			for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var m: Vector2i = n + d
				if not walkable.has(m):
					walkable[m] = _grid.in_bounds(m) \
							and _grid.is_staff_walkable(m, true)
				if bool(walkable[m]):
					n_neighbours.append(m)
			if seed_set.has(n):
				# The virtual-root edge is undirected: a seed
				# reached through the hull still has its root
				# edge as a back edge, which is what stops one
				# airlock's door dominating cells that another
				# airlock reaches.
				n_neighbours.append(EVA_ROOT_CELL)
			stack.append([n, n_neighbours, 0])
		else:
			tout[cell] = clock
			clock += 1
			stack.pop_back()
			var p: Vector2i = parent[cell]
			if p != cell:
				low[p] = mini(int(low[p]), int(low[cell]))
	var before: Dictionary = {}
	for c in disc.keys():
		var cell: Vector2i = c
		if cell != EVA_ROOT_CELL:
			before[cell] = true
	# Binary lifting table for child-on-path queries.
	var parent_copy: Dictionary = parent.duplicate()
	var up: Array[Dictionary] = [parent_copy]
	var level := 1
	while (1 << level) <= disc.size():
		var prev: Dictionary = up[level - 1]
		var table: Dictionary = {}
		for c in disc.keys():
			var cell: Vector2i = c
			var mid: Vector2i = prev.get(cell, EVA_ROOT_CELL)
			table[cell] = prev.get(mid, EVA_ROOT_CELL)
		up.append(table)
		level += 1
	# Blueprint classification, suited work spots, solid set:
	# computed once per context, not once per guard call (the
	# old guard re-classified every other blueprint every time).
	var blueprint_cells: Array[Vector2i] = []
	var bp_class: Dictionary = {}
	var bp_spots: Dictionary = {}
	var solid_cells: Dictionary = {}
	for bp_v in _grid.blueprint_cells():
		var bp_cell: Vector2i = bp_v
		blueprint_cells.append(bp_cell)
		bp_class[bp_cell] = _classify_job("build", bp_cell, networks)
		bp_spots[bp_cell] = _job_work_spots("build", bp_cell, true)
		if _blueprint_builds_solid(bp_cell):
			solid_cells[bp_cell] = true
	# All-remaining-solid hypothetical: one BFS per context
	# (the old guard ran it per blueprint per call).
	var after_all: Dictionary = {}
	var queue: Array[Vector2i] = []
	for seed in seeds:
		if solid_cells.has(seed) or after_all.has(seed):
			continue
		if not walkable.has(seed):
			walkable[seed] = _grid.in_bounds(seed) \
					and _grid.is_staff_walkable(seed, true)
		if not bool(walkable[seed]):
			continue
		after_all[seed] = true
		queue.append(seed)
	var head := 0
	while head < queue.size():
		var c: Vector2i = queue[head]
		head += 1
		for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var n: Vector2i = c + d
			if solid_cells.has(n) or after_all.has(n):
				continue
			if not walkable.has(n):
				walkable[n] = _grid.in_bounds(n) \
						and _grid.is_staff_walkable(n, true)
			if not bool(walkable[n]):
				continue
			after_all[n] = true
			queue.append(n)
	var context: Dictionary = {
		"seeds": seeds, "before": before, "disc": disc,
		"low": low, "depth": depth, "tin": tin, "tout": tout,
		"up": up, "after_all": after_all,
		"blueprint_cells": blueprint_cells, "bp_class": bp_class,
		"bp_spots": bp_spots, "solid_cells": solid_cells,
		"safe_spots": {}, "blueprint_inside": {},
	}
	# Safe stand spots per solid blueprint: work spots still
	# EVA-connected after this tile lands, preferring spots
	# that stay connected after EVERY remaining solid blueprint
	# lands (lasting spots — corner-wall work claims outside
	# spots whenever they exist, Matt's two-builder playtest).
	# Cached across contexts when seeded from the airlocks:
	# grid + seeds are the whole input.
	var cache_valid: bool = seed_override.is_empty() \
			and _eva_safe_cache_version == _eva_grid_version \
			and _eva_safe_cache_seeds == seeds
	var safe_spots: Dictionary = {}
	if cache_valid:
		safe_spots = _eva_safe_cache
	else:
		for bp_cell in blueprint_cells:
			if not solid_cells.has(bp_cell):
				continue
			var spots: Array = bp_spots[bp_cell]
			var safe: Array[Vector2i] = []
			for s in spots:
				var spot: Vector2i = s
				if _eva_after_has(context, bp_cell, spot):
					safe.append(spot)
			var lasting: Array[Vector2i] = []
			for spot in safe:
				if after_all.has(spot):
					lasting.append(spot)
			safe_spots[bp_cell] = lasting if not lasting.is_empty() else safe
		if seed_override.is_empty():
			_eva_safe_cache = safe_spots
			_eva_safe_cache_seeds = seeds.duplicate()
			_eva_safe_cache_version = _eva_grid_version
	context["safe_spots"] = safe_spots
	if need_blueprint_inside:
		var inside: Dictionary = {}
		for bp_cell in blueprint_cells:
			if not solid_cells.has(bp_cell):
				continue
			var blocked := false
			for other in blueprint_cells:
				if other == bp_cell or String(bp_class[other]) != "eva":
					continue
				var reachable := false
				var spots: Array = bp_spots[other]
				for s in spots:
					var spot: Vector2i = s
					if _eva_after_has(context, bp_cell, spot):
						reachable = true
						break
				if not reachable:
					blocked = true
					break
			inside[bp_cell] = blocked
		context["blueprint_inside"] = inside
	return context


## True when `cell` is still connected to an EVA seed after
## `blocked` becomes solid — the articulation query described
## in the context header, replacing one blocked-cell BFS.
func _eva_after_has(context: Dictionary, blocked: Vector2i, cell: Vector2i) -> bool:
	if cell == blocked:
		return false
	var before: Dictionary = context["before"]
	if not before.has(cell):
		return false
	if not before.has(blocked):
		return true
	var tin: Dictionary = context["tin"]
	var tout: Dictionary = context["tout"]
	if int(tin[blocked]) > int(tin[cell]) \
			or int(tout[cell]) > int(tout[blocked]):
		return true  # blocked is not an ancestor of cell
	var depth: Dictionary = context["depth"]
	var up: Array = context["up"]
	var child: Vector2i = cell
	var lift: int = int(depth[cell]) - int(depth[blocked]) - 1
	var bit := 0
	while lift > 0:
		if lift & 1:
			var table: Dictionary = up[bit]
			child = table.get(child, EVA_ROOT_CELL)
		lift >>= 1
		bit += 1
	var low: Dictionary = context["low"]
	var disc: Dictionary = context["disc"]
	return int(low[child]) < int(disc[blocked])


## Safe stand spots for one solid blueprint, from the cache
## when the grid has not changed (the get_warnings path: the
## bottom UI polls every 0.25s, and this used to be three
## whole-network BFS floods per blueprint per poll).
func _eva_safe_spots(cell: Vector2i, networks: Dictionary) -> Array:
	var seeds: Array[Vector2i] = []
	for s in networks["eva_seeds"]:
		var seed: Vector2i = s
		seeds.append(seed)
	if _eva_safe_cache_version == _eva_grid_version \
			and _eva_safe_cache_seeds == seeds:
		var cached: Array = _eva_safe_cache.get(cell, [])
		return cached
	var context: Dictionary = _eva_guard_context(networks, false)
	var safe_by_cell: Dictionary = context["safe_spots"]
	var out: Array = safe_by_cell.get(cell, [])
	return out


## The connectivity guard (proposal layer 3, reworked for Matt's
## 2026-12-15 trapping playtests; context/caching performance
## fix the same day): decide whether the external build at
## `cell` may be assigned to `member` now, and if so which
## stand tiles are SAFE — still connected to EVA access after
## the tile lands. Returns {"deferred": bool, "reason": String,
## "safe_spots": Array[Vector2i]}; an empty safe_spots with
## deferred false means unrestricted (the build completes
## walkable, or there is no EVA Airlock seed to preserve a
## route to and no builder present — the warning scan).
##
## Semantics are the trapping fixes', unchanged: safe spots
## travel on the job dict ("eva_safe_spots") and Staff claims
## only those, so a builder inside a pocket paths out through
## the scaffold gap and builds the last wall from outside;
## lasting spots are preferred; a suited builder cut off from
## every safe spot defers; another living staff member (suited
## or not, bot or human, current cell AND claimed destination)
## who would be cut off defers; a remaining EVA blueprint that
## would lose its last reachable work spot defers. `member`
## may be null (the warning scan): then no builder filter and
## every suited member counts as "another". With no EVA
## Airlock seed but a builder present, the context seeds from
## where they stand, so a stranded-queue build still cannot
## seal a colleague in.
func _eva_build_guard(cell: Vector2i, member: Staff, networks: Dictionary, context: Dictionary = {}) -> Dictionary:
	var unrestricted: Array[Vector2i] = []
	if not _blueprint_builds_solid(cell):
		return {"deferred": false, "reason": "", "safe_spots": unrestricted}
	var eva_seeds: Array = networks["eva_seeds"]
	if eva_seeds.is_empty() and member == null:
		return {"deferred": false, "reason": "", "safe_spots": unrestricted}
	if context.is_empty():
		var override: Array[Vector2i] = []
		if eva_seeds.is_empty():
			override.append(member.current_cell())
		context = _eva_guard_context(networks, true, override)
	var safe_by_cell: Dictionary = context["safe_spots"]
	var safe_spots: Array[Vector2i] = []
	var stored: Array = safe_by_cell.get(cell, [])
	for s in stored:
		var spot: Vector2i = s
		safe_spots.append(spot)
	if safe_spots.is_empty():
		return {"deferred": true, "reason": "no_safe_spot",
				"safe_spots": safe_spots}
	var before: Dictionary = context["before"]
	if member != null and member.is_suited() \
			and not before.has(member.current_cell()):
		# Safe spots are in the seed component; a suited builder
		# outside it cannot reach any of them (the old reach BFS
		# from the builder found exactly this, at flood cost).
		var none: Array[Vector2i] = []
		return {"deferred": true, "reason": "builder_cut_off",
				"safe_spots": none}
	for other_member in _staff:
		if other_member == member or not other_member.is_alive():
			continue
		for other_cell in [other_member.current_cell(),
				other_member.claimed_tile()]:
			if other_cell == NONE_CELL:
				continue
			if before.has(other_cell) \
					and not _eva_after_has(context, cell, other_cell):
				return {"deferred": true, "reason": "member_inside",
						"safe_spots": safe_spots}
	var inside: Dictionary = context["blueprint_inside"]
	if bool(inside.get(cell, false)):
		return {"deferred": true, "reason": "blueprint_inside",
				"safe_spots": safe_spots}
	return {"deferred": false, "reason": "", "safe_spots": safe_spots}


## Completion-moment revalidation (Matt's two-builder playtest
## 2026-12-15): Staff asks through the suit_api
## "build_may_land" callable in _finish_work, immediately
## before complete_blueprint, whether this solid build may
## land NOW. The assignment-time guard cannot see a second
## builder who walks into the pocket after the sealing job is
## assigned, so the before/after check re-runs against live
## positions and claims at the moment the tile would land —
## now one context DFS plus articulation queries instead of
## four BFS floods. A held build simply does not land: the
## blueprint stays, the job ends, Main's next assignment pass
## defers it until the pocket is clear. Non-solid builds
## (floor, door, chair-class) always land.
func _eva_build_may_land(cell: Vector2i, member: Staff) -> bool:
	if not _blueprint_builds_solid(cell):
		return true
	var networks: Dictionary = _eva_networks()
	var override: Array[Vector2i] = []
	if (networks["eva_seeds"] as Array).is_empty():
		override.append(member.current_cell())
	var context: Dictionary = _eva_guard_context(networks, false, override)
	var before: Dictionary = context["before"]
	# Nobody living may be cut off BY this build: builder and
	# every other staff member, current cell and claimed
	# destination alike. A member already disconnected before
	# the build (interior work in a courtyard the EVA network
	# cannot reach) is not made worse by the tile landing.
	for other_member in _staff:
		if not other_member.is_alive():
			continue
		for other_cell in [other_member.current_cell(),
				other_member.claimed_tile()]:
			if other_cell == NONE_CELL:
				continue
			if before.has(other_cell) \
					and not _eva_after_has(context, cell, other_cell):
				return false
	# Nor may a remaining EVA blueprint lose its last reachable
	# work spot to this build.
	var bp_class: Dictionary = context["bp_class"]
	var bp_spots: Dictionary = context["bp_spots"]
	var blueprint_cells: Array = context["blueprint_cells"]
	for other_v in blueprint_cells:
		var other_cell: Vector2i = other_v
		if other_cell == cell or String(bp_class[other_cell]) != "eva":
			continue
		var was_reachable := false
		var still_reachable := false
		var spots: Array = bp_spots[other_cell]
		for s in spots:
			var spot: Vector2i = s
			if before.has(spot):
				was_reachable = true
			if _eva_after_has(context, cell, spot):
				still_reachable = true
		if was_reachable and not still_reachable:
			return false
	return true


## Queue-order rank for an external build job: floor blueprints
## ahead of wall/door/machine blueprints regardless of paint
## order (proposal layer 2, floors before walls). Interior
## builds and other kinds rank 0 and keep the old priority /
## nearest-first order untouched.
func _eva_build_rank(job: Dictionary) -> int:
	if String(job.get("kind", "")) != "build" or not bool(job.get("eva", false)):
		return 0
	var cell: Vector2i = job["cell"]
	var bp: Dictionary = _grid.blueprint_at(cell)
	if int(bp.get("machine", StationGrid.Machine.NONE)) == StationGrid.Machine.NONE \
			and int(bp.get("tile", StationGrid.Tile.SPACE)) == StationGrid.Tile.FLOOR:
		return 0
	return 1


## Drop queued hunt/fight jobs whose target is gone: freed, dead,
## or (for a hostile guest) no longer hostile. Rat and raider jobs
## are dropped in their death handlers, but a hostile guest had no
## such cleanup — they die, the corpse prune frees them, and the
## queued fight jobs naming them crashed assign_job on a freed
## instance (Matt, 2026-12-19). This sweep at the top of every
## refresh is the backstop for every combat target, so a stale
## job can never reach _assign_jobs (where it would also preempt
## a staff member off real work before assign_job refused it).
## Targets are fetched untyped: a freed instance cannot be
## assigned into a typed variable to check it.
func _prune_stale_combat_jobs() -> void:
	for i in range(_jobs.size() - 1, -1, -1):
		var job: Dictionary = _jobs[i]
		var kind := String(job.get("kind", ""))
		if kind == "hunt":
			var rat_ref = job.get("rat")
			if rat_ref == null or not is_instance_valid(rat_ref) or not rat_ref.is_alive():
				_jobs.remove_at(i)
		elif kind == "fight":
			var raider_ref = job.get("raider")
			var guest_ref = job.get("guest")
			var raider_live: bool = raider_ref != null and is_instance_valid(raider_ref) and raider_ref.is_alive()
			var guest_live: bool = guest_ref != null and is_instance_valid(guest_ref) and guest_ref.is_alive() and guest_ref.hostile
			if not raider_live and not guest_live:
				_jobs.remove_at(i)


func _refresh_jobs() -> void:
	_prune_stale_combat_jobs()
	# Construction: every blueprint is a build job, until a staff
	# member completes it. If there is no staff at all the jobs
	# just wait in the queue; the HUD says so.
	for c in _grid.blueprint_cells():
		if not _job_exists("build", c) and not _job_assigned("build", c):
			_jobs.append({"kind": "build", "cell": c})
	for c in _grid.worn_cells():
		if not _job_exists("repair", c) and not _job_assigned("repair", c):
			_jobs.append({"kind": "repair", "cell": c})
	# Broken doors and walls are staff repair jobs now, not a click:
	# a raider-broken door costs 5cr to rebuild, a meteor-broken
	# wall 2cr to repair. The job carries its cost, charged when
	# the repair finishes. Only create the job when the station can
	# afford it; _refresh_jobs runs every 2s, so the job appears
	# once the credits are there.
	for c in _grid.broken_door_cells():
		if not _job_exists("fix", c) and not _job_assigned("fix", c):
			if _credits >= DOOR_REBUILD_COST:
				_jobs.append({"kind": "fix", "cell": c, "cost": DOOR_REBUILD_COST})
	for c in _grid.broken_wall_cells():
		if not _job_exists("fix", c) and not _job_assigned("fix", c):
			if _credits >= WALL_FIX_COST:
				_jobs.append({"kind": "fix", "cell": c, "cost": WALL_FIX_COST})
	for c in _grid.mess_cells():
		if not _job_exists("clean", c) and not _job_assigned("clean", c):
			_jobs.append({"kind": "clean", "cell": c})
	# Cooking: when a meal stock runs low and there is a kitchen
	# switched on, powered, and not worn out, a staff member goes
	# there and cooks one meal. One cook job per kitchen, so more
	# kitchens cook in parallel and the stock refills faster
	# instead of one meal per cook. Only as many cook jobs as the
	# stock has room for (the effective cap: 5, +10 per working
	# refrigerator), so a meal is never cooked into a full stock
	# and thrown away; _refresh_jobs runs every 2s, so a new one
	# appears soon after the last meal is cooked or eaten.
	# Gourmet kitchens cook the same way, into the gourmet stock:
	# a gourmet cook job is a "cook" job with "gourmet": true, so
	# staff know to call add_gourmet_meal() instead of
	# add_kitchen_meal(). The two stocks are capped independently:
	# cooks in flight are counted per stock, so a kitchen cook
	# does not block a gourmet cook and vice versa.
	var cooks_in_flight := 0
	var gourmet_cooks_in_flight := 0
	for job in _jobs:
		if job["kind"] == "cook":
			if bool(job.get("gourmet", false)):
				gourmet_cooks_in_flight += 1
			else:
				cooks_in_flight += 1
	for member in _staff:
		if member.is_leaving() or member.is_idle():
			continue
		if member.current_job_kind() == "cook":
			if _grid.get_machine(member.target_cell()) == StationGrid.Machine.GOURMET_KITCHEN:
				gourmet_cooks_in_flight += 1
			else:
				cooks_in_flight += 1
	# QUESTS_FACTION_REP Give Meals: while a donation is wanted,
	# cooks keep producing past the stock threshold/cap — the
	# meal diverts into the quest instead of stock (food.gd sink).
	var meal_donations_wanted := _quests.meal_donations_wanted()
	if _food.kitchen_stock() < StationFood.COOK_THRESHOLD or meal_donations_wanted > cooks_in_flight:
		for c in _grid.machine_cells():
			if _grid.get_machine(c) != StationGrid.Machine.KITCHEN:
				continue
			if not _grid.is_machine_on(c):
				continue
			if not _power.is_powered(c):
				continue
			if _grid.is_worn(c):
				continue
			if not _job_exists("cook", c) and not _job_assigned("cook", c):
				if meal_donations_wanted <= cooks_in_flight \
						and _food.kitchen_stock() + cooks_in_flight >= _food.kitchen_cap():
					break
				_jobs.append({"kind": "cook", "cell": c, "gourmet": false})
				cooks_in_flight += 1
	if _food.gourmet_stock() < StationFood.GOURMET_THRESHOLD or meal_donations_wanted > gourmet_cooks_in_flight:
		for c in _grid.machine_cells():
			if _grid.get_machine(c) != StationGrid.Machine.GOURMET_KITCHEN:
				continue
			if not _grid.is_machine_on(c):
				continue
			if not _power.is_powered(c):
				continue
			if _grid.is_worn(c):
				continue
			if not _job_exists("cook", c) and not _job_assigned("cook", c):
				if meal_donations_wanted <= gourmet_cooks_in_flight \
						and _food.gourmet_stock() + gourmet_cooks_in_flight >= _food.gourmet_cap():
					break
				_jobs.append({"kind": "cook", "cell": c, "gourmet": true})
				gourmet_cooks_in_flight += 1
	# Bartending: when a drink stock runs low and there is a
	# production machine switched on, powered, and not worn out, a
	# staff member goes there and makes one drink. One bartend job
	# per production machine (beer fridge, wine rack, liquor
	# shelf), so more machines refill their drink in parallel.
	# Only as many bartend jobs per drink as that drink's stock
	# has room for (cap 5), so a drink is never made into a full
	# stock and thrown away. The job's cell is the production
	# machine's anchor; staff work out which drink to make from
	# the machine at that cell. The three drink stocks are capped
	# independently, like the two meal stocks above.
	var beer_in_flight := 0
	var wine_in_flight := 0
	var liquor_in_flight := 0
	for job in _jobs:
		if job["kind"] == "bartend":
			var jcell: Vector2i = job["cell"]
			match _grid.get_machine(jcell):
				StationGrid.Machine.BEER_FRIDGE:
					beer_in_flight += 1
				StationGrid.Machine.WINE_RACK:
					wine_in_flight += 1
				StationGrid.Machine.LIQUOR_SHELF:
					liquor_in_flight += 1
	for member in _staff:
		if member.is_leaving() or member.is_idle():
			continue
		if member.current_job_kind() == "bartend":
			match _grid.get_machine(member.target_cell()):
				StationGrid.Machine.BEER_FRIDGE:
					beer_in_flight += 1
				StationGrid.Machine.WINE_RACK:
					wine_in_flight += 1
				StationGrid.Machine.LIQUOR_SHELF:
					liquor_in_flight += 1
	for c in _grid.machine_cells():
		var machine: int = _grid.get_machine(c)
		if machine != StationGrid.Machine.BEER_FRIDGE and machine != StationGrid.Machine.WINE_RACK and machine != StationGrid.Machine.LIQUOR_SHELF:
			continue
		if not _grid.is_machine_on(c):
			continue
		if not _power.is_powered(c):
			continue
		if _grid.is_worn(c):
			continue
		if not _job_exists("bartend", c) and not _job_assigned("bartend", c):
			var drink_stock := 0
			var drink_in_flight := 0
			match machine:
				StationGrid.Machine.BEER_FRIDGE:
					drink_stock = _food.beer_stock()
					drink_in_flight = beer_in_flight
				StationGrid.Machine.WINE_RACK:
					drink_stock = _food.wine_stock()
					drink_in_flight = wine_in_flight
				StationGrid.Machine.LIQUOR_SHELF:
					drink_stock = _food.liquor_stock()
					drink_in_flight = liquor_in_flight
			if drink_stock >= StationFood.DRINK_THRESHOLD:
				continue
			if drink_stock + drink_in_flight >= StationFood.DRINK_MAX_STOCK:
				continue
			_jobs.append({"kind": "bartend", "cell": c})
			match machine:
				StationGrid.Machine.BEER_FRIDGE:
					beer_in_flight += 1
				StationGrid.Machine.WINE_RACK:
					wine_in_flight += 1
				StationGrid.Machine.LIQUOR_SHELF:
					liquor_in_flight += 1
	# Coffee refill (Matt, 2026-12-26): an empty, unbroken coffee
	# machine gets one refill job (Cook priority in staff.gd).
	for c in _grid.coffee_cells():
		if _grid.coffee_uses(c) > 0 or _grid.coffee_broken(c):
			continue
		if not _job_exists("refill", c) and not _job_assigned("refill", c):
			_jobs.append({"kind": "refill", "cell": c})
	# Nut bowl refill (Matt, 2026-12-30): same refill job kind,
	# free; staff dispatch on the overlay at the cell.
	for c in _grid.nuts_cells():
		if _grid.nuts_uses(c) > 0:
			continue
		if not _job_exists("refill", c) and not _job_assigned("refill", c):
			_jobs.append({"kind": "refill", "cell": c})
	# Hunting: combat is not 1-on-1 — several staff may hunt the
	# same rat, so each rat gets one hunt job per staff member (up
	# to the staff count), not one hunt job total. A hunt is keyed
	# by the rat, not the cell (the rat moves); each hunter
	# re-paths to the rat's current cell as it moves.
	for rat in _rats:
		if not rat.is_alive():
			continue
		# One hunt job per human staff member: staffbots cannot
		# fight, so they do not get hunt jobs.
		var want := _human_staff_count()
		var have := _hunt_job_count(rat)
		while have < want:
			_jobs.append({"kind": "hunt", "cell": rat.current_cell(), "rat": rat})
			have += 1
	# Fighting: same — several staff may fight the same raider, so
	# each raider gets one fight job per staff member. All hands on
	# deck: a fight outranks every other job (see _assign_jobs),
	# so staff drop rat hunts and other work to fight raiders first.
	for raider in _raiders:
		if not raider.is_alive():
			continue
		# One fight job per human staff member: staffbots cannot
		# fight, so they do not get fight jobs.
		var want := _human_staff_count()
		var have := _fight_job_count(raider)
		while have < want:
			_jobs.append({"kind": "fight", "cell": raider.current_cell(), "raider": raider})
			have += 1
	for guest in _guests:
		if not guest.is_alive() or not guest.hostile:
			continue
		var want_g := _human_staff_count()
		var have_g := 0
		for job in _jobs:
			if String(job.get("kind", "")) == "fight" and job.get("guest") == guest:
				have_g += 1
		for member in _staff:
			if member.fighting_guest() == guest:
				have_g += 1
		while have_g < want_g:
			_jobs.append({"kind": "fight", "cell": guest.current_cell(), "guest": guest})
			have_g += 1
	# EVA step 3: (re)classify every queued build/fix/repair job
	# by reachability. Re-derived each pass like the jobs
	# themselves, so a job flips interior <-> EVA <-> unreachable
	# as doors, platforms and EVA Airlocks come and go, instead
	# of keeping the mark it was created with. Assigned jobs are
	# not in the queue and are never re-marked mid-work.
	var networks := _eva_networks()
	for job in _jobs:
		var kind := String(job.get("kind", ""))
		if kind != "build" and kind != "fix" and kind != "repair":
			continue
		var cell: Vector2i = job["cell"]
		var cls := _classify_job(kind, cell, networks)
		job["eva"] = cls == "eva"
		job["unreachable"] = cls == "unreachable"


## How many hunt jobs (pending in the queue plus assigned to a
## staff member) already target this rat. Combat is not 1-on-1:
## _refresh_jobs tops each rat up to one hunt job per staff member,
## so several staff can shoot at the same rat.
func _hunt_job_count(rat: Rat) -> int:
	var n := 0
	for job in _jobs:
		if String(job.get("kind", "")) == "hunt" and job.get("rat") == rat:
			n += 1
	for member in _staff:
		if member.hunting_rat() == rat:
			n += 1
	return n


## How many fight jobs already target this raider (pending plus
## assigned). _refresh_jobs tops each raider up to one fight job
## per staff member, so several staff can shoot at the same raider.
func _fight_job_count(raider: Raider) -> int:
	var n := 0
	for job in _jobs:
		if String(job.get("kind", "")) == "fight" and job.get("raider") == raider:
			n += 1
	for member in _staff:
		if member.fighting_raider() == raider:
			n += 1
	return n


func _job_exists(kind: String, cell: Vector2i) -> bool:
	for job in _jobs:
		if job["kind"] == kind and job["cell"] == cell:
			return true
	return false


func _job_assigned(kind: String, cell: Vector2i) -> bool:
	for member in _staff:
		if member.is_leaving():
			continue
		# A staff member's current job is not in _jobs any more, so
		# check it through the member's own state instead.
		if not member.is_idle() and _staff_job_matches(member, kind, cell):
			return true
	return false


func _staff_job_matches(member: Staff, kind: String, cell: Vector2i) -> bool:
	# Staff does not expose its job dictionary directly; infer it
	# from where it is heading or working, via its target cell.
	return member.target_cell() == cell and member.current_job_kind() == kind


## The priority kinds for an agent type, in display order.
func job_priority_kinds(is_bot: bool) -> Array:
	return JOB_PRIORITY_KINDS_BOT if is_bot else JOB_PRIORITY_KINDS_HUMAN


func job_priority_label(kind: String) -> String:
	return String(JOB_PRIORITY_LABELS.get(kind, kind))


## The default priorities for a new hire of this type: a copy of
## the station template, filtered to the kinds they can do.
func _default_job_priorities(is_bot: bool) -> Dictionary:
	var out := {}
	for kind in job_priority_kinds(is_bot):
		out[kind] = int(_job_priorities.get(kind, 3))
	return out


## A staff member seated at a game table still waiting for
## players — the cheapest preemption there is, since leaving a
## waiting game costs nothing (no payment, no penalty; the seat
## claim is released by give_up_game, so the table is free for
## the next player). Bots never wait for games (no needs), and a
## for-sale bot is stock, not crew; a staff member already leaving
## is never taken. A fight never takes a bot, even a waiting one.
## Only a member whose own priority for the kind is 4+ is pulled
## out — the rule is the member's priority, not the kind's.
## Since staff never wait for a game any more (see
## _game_would_start_now), this now fires only for the race window
## where a staff member sat down a frame before _update_games
## gives them up — it stays as the backstop.
func _waiting_game_taker(kind: String) -> Staff:
	for member in _staff:
		if member.is_for_sale or member.is_leaving():
			continue
		if kind == "fight" and member.is_bot:
			continue
		# The schedule gates preemption too: a free member
		# waiting for a game is pulled only for a fight or a
		# priority-5 kind, a sleeping member (playing into
		# their block) only for a priority-5 kind (the trump,
		# Matt 2026-12-15) — can_take_job carries both lines.
		if not member.can_take_job(kind):
			continue
		if member.is_waiting_for_game() and member.job_priority(kind) >= 4:
			return member
	return null


## Hand pending jobs to staff. Priority, all hands on deck: a fight
## job (raiders aboard) outranks every other job, and a hunt job
## (rats) ranks below all other work. Within a tier, nearest first.
## A fight job preempts: a staff member on any non-fight job drops
## it to fight (the dropped job is re-derived by _refresh_jobs, so
## nothing is lost). A job whose cell cannot be claimed or pathed to
## stays in the queue and is retried on the next refresh.
func _assign_jobs() -> void:
	# Every scan below also respects the shift schedule
	# (Staff.can_take_job, phase 3 step 6): Work and bots take
	# anything their kind limits allow, Free takes a fight,
	# Sleep takes nothing — except a job at priority 5 for
	# that member, which trumps the block (Matt, 2026-12-15).
	# assign_job enforces the same gate, so these checks keep
	# the scans from picking a taker who would refuse. The
	# trump scans run LAST in each section: an idle or working
	# member takes the job before anyone is woken out of bed
	# or pulled out of a facility use for it.
	# Fights first, with preemption: an idle staff member takes the
	# fight; if none is idle, a staff member waiting for a game is
	# pulled out of it (leaving costs nothing), then a staff member
	# on any other job drops it (a rat hunt first — fighting raiders
	# certainly outranks fighting rats — then any other job).
	for i in range(_jobs.size() - 1, -1, -1):
		var fjob: Dictionary = _jobs[i]
		if String(fjob.get("kind", "")) != "fight":
			continue
		var taker: Staff = null
		for member in _staff:
			# A staffbot cannot fight: never the taker for a fight.
			# A member set to 0 for fighting never takes a fight.
			# Free staff DO take a fight (the one emergency), and
			# at the default fight priority 5 sleeping staff do
			# too — priority 5 trumps the schedule (Matt,
			# 2026-12-15). A suited member whose fight priority
			# is 3 or below is refused by can_take_job (de-suiting
			# outranks it, Matt 2026-12-15): they unsuit first,
			# then fight unsuited.
			if member.is_idle() and not member.is_bot and member.job_priority("fight") > 0 and member.can_take_job("fight"):
				taker = member
				break
		# No one idle: a member walking to the rack to unsuit is
		# interrupted when the fight outranks de-suiting (their
		# fight priority 4+; can_take_job enforces the same line
		# in assign_job, which cancels the rack trip).
		if taker == null:
			for member in _staff:
				if member.is_unsuiting_trip() and member.job_priority("fight") > Staff.DESUIT_PRIORITY and member.can_take_job("fight"):
					taker = member
					break
		# No one idle: a staff member waiting for a game is the
		# next cheapest taker, but only one whose own fight
		# priority is 4+ — the rule is the member's priority,
		# not the kind's.
		if taker == null:
			taker = _waiting_game_taker("fight")
		if taker == null:
			for member in _staff:
				if member.is_bot or member.is_leaving() or member.current_job_kind() == "fight" or member.job_priority("fight") == 0 or not member.can_take_job("fight"):
					continue
				if member.hunting_rat() != null:
					taker = member
					break
			if taker == null:
				for member in _staff:
					# Only staff with an actual job can be preempted:
					# a staff member meeting a need (no job, just
					# TO_FACILITY/USING) is left alone — drop_job is
					# a no-op for them and assign_job would fail
					# while they are not idle. The one exception is
					# a staff member waiting for a game, already
					# handled by the scan above. A staffbot is never
					# preempted into a fight: it cannot fight.
					if member.is_bot or member.is_leaving() or member.current_job_kind() == "fight" or member.current_job_kind() == "" or member.job_priority("fight") == 0 or not member.can_take_job("fight"):
						continue
					taker = member
					break
		# Still no one: wake / pull an off-duty member whose
		# fight priority is 5 (priority 5 trumps the schedule,
		# Matt 2026-12-15). This is the scan that was missing:
		# off-duty staff are almost never idle — in bed, using
		# a facility, petting a cat — so the idle scan above
		# never reached them and they did not fight even while
		# being shot. Last resort only: idle and working
		# members above take the fight first.
		if taker == null:
			for member in _staff:
				if member.can_interrupt_for_priority_job("fight"):
					taker = member
					break
		if taker == null:
			continue
		if taker.is_waiting_for_game():
			taker.give_up_game("Raiders! All hands on deck!")
		elif not taker.is_idle() and taker.current_job_kind() != "":
			taker.drop_job("Raiders! All hands on deck!")
		elif not taker.is_idle():
			taker.interrupt_for_priority_job("fight", "Raiders! All hands on deck!")
		taker.say("Raiders!")  # overhead shout, capped station-wide in Agent.say so the crew does not chorus it (Matt, 2026-12-21)
		if taker.assign_job(fjob):
			_jobs.remove_at(i)
	# Repairs next, above normal jobs but below fights: a venting
	# door or wall is urgent, so a staff member waiting for a game
	# is pulled out of it, else a staff member on ordinary work
	# drops it to fix one — but never a staff member already
	# fighting raiders, or already fixing another break.
	for i in range(_jobs.size() - 1, -1, -1):
		var xjob: Dictionary = _jobs[i]
		if String(xjob.get("kind", "")) != "fix":
			continue
		# Unreachable (step 3): nobody can stand beside the break
		# on either network. The job stays queued and the
		# blocked-repair warning shows; preempting someone for it
		# would only drop their current job for nothing.
		if bool(xjob.get("unreachable", false)):
			continue
		var x_eva: bool = bool(xjob.get("eva", false))
		var taker: Staff = null
		# Suit preference (step 3): an EVA fix prefers an
		# already-suited member, an interior fix an unsuited one
		# (bots included — they never EVA), so nobody suits up
		# while a suited member idles and nobody works a hull
		# breach in the rig while an unsuited member idles. The
		# second pass takes anyone eligible: an unsuited member
		# suits up for an EVA fix only when a suit is free.
		for pass_no in 2:
			if taker != null:
				break
			for member in _staff:
				# A staffbot for sale is stock, not crew: it takes no
				# jobs, so it must not be picked as the taker — the
				# single-taker scan below would stop at it and the
				# job would never be assigned while it stands idle
				# in the dock. A member set to 0 for fixing never
				# takes a fix.
				if pass_no == 0 and member.is_suited() != x_eva:
					continue
				if x_eva and not member.is_suited() and free_suit_count() <= 0:
					continue
				if member.is_idle() and not member.is_for_sale and member.job_priority("fix") > 0 and member.can_take_job("fix", x_eva):
					taker = member
					break
		# No one idle: a member walking to the rack to unsuit is
		# interrupted when the fix outranks de-suiting — an EVA
		# fix always (stays suited, batching), an interior fix
		# only at their fix priority 4+ (Matt, 2026-12-15;
		# can_take_job enforces the same line in assign_job,
		# which cancels the rack trip).
		if taker == null:
			for member in _staff:
				if member.is_unsuiting_trip() and (x_eva or member.job_priority("fix") > Staff.DESUIT_PRIORITY) and member.can_take_job("fix", x_eva):
					taker = member
					break
		# Still no one: a staff member waiting for a game is the
		# next cheapest taker, but only one whose own fix
		# priority is 4+ — the rule is the member's priority,
		# not the kind's. A waiting member is unsuited indoors,
		# so an EVA fix still needs a free suit for them.
		if taker == null:
			taker = _waiting_game_taker("fix")
			if taker != null and x_eva and (taker.is_bot or free_suit_count() <= 0):
				taker = null
		if taker == null:
			for member in _staff:
				# Only staff with a normal job can be preempted:
				# a staff member fighting raiders or already
				# fixing a break is left alone, and a staff
				# member meeting a need (no job) cannot be
				# preempted either. The one exception is a staff
				# member waiting for a game, already handled by
				# the scan above. An EVA fix never preempts a bot
				# (can_take_job with the flag) and never preempts
				# an unsuited member into a suit-up with no suit
				# free — their current job would drop for nothing.
				if x_eva and not member.is_suited() and free_suit_count() <= 0:
					continue
				if member.is_for_sale or member.is_leaving() or member.current_job_kind() == "fight" or member.current_job_kind() == "fix" or member.current_job_kind() == "" or member.job_priority("fix") == 0 or not member.can_take_job("fix", x_eva):
					continue
				taker = member
				break
		# Still no one: wake / pull an off-duty member whose
		# fix priority is 5 (priority 5 trumps the schedule,
		# Matt 2026-12-15; at the default fix 4 nobody is
		# woken for a break). An EVA fix still needs a free
		# suit for an unsuited sleeper.
		if taker == null:
			for member in _staff:
				if x_eva and not member.is_suited() and free_suit_count() <= 0:
					continue
				if member.can_interrupt_for_priority_job("fix", x_eva):
					taker = member
					break
		if taker == null:
			continue
		if taker.is_waiting_for_game():
			taker.give_up_game("A door or wall needs fixing!")
		elif not taker.is_idle() and taker.current_job_kind() != "":
			taker.drop_job("A door or wall needs fixing!")
		elif not taker.is_idle():
			taker.interrupt_for_priority_job("fix", "A door or wall needs fixing!", x_eva)
		if taker.assign_job(xjob):
			_jobs.remove_at(i)
	# Everything else, highest priority first, then nearest: a
	# member takes the pending job they rank highest, and a kind
	# they set to 0 is never offered to them at all. All jobs are
	# tried, so one job that could never be assigned does not
	# block the staff member from ever taking any other job. A
	# rat hunt is prioritised the same as any other non-fight job
	# — nearest first, not last: fighting raiders outranks
	# everything (see the fight loop above), but among the rest a
	# hunt is just another job.
	# Suit preference (EVA step 3) is two passes over the idle
	# members: pass 0 offers suited members only EVA jobs and
	# unsuited members (bots included) only non-EVA jobs, so a
	# suited builder finishing external work picks up the next
	# external job inside the grace window instead of an
	# unsuited member suiting up for it, and interior work goes
	# to unsuited members first. Pass 1 offers anyone anything
	# eligible — an unsuited member may suit up, and a suited
	# member may work indoors in the rig ONLY at priority 4+
	# (de-suiting outranks priority 3 and below, Matt
	# 2026-12-15: can_take_job refuses, the grace runs out, they
	# unsuit, and the job is offered again unsuited — external
	# work remaining always wins pass 0 first, so batching is
	# preserved and nobody unsuits between external jobs).
	var guard_networks: Dictionary = {}
	var guard_context: Dictionary = {}
	for pass_no in 2:
		for member in _staff:
			if _jobs.is_empty():
				return
			if not member.is_idle() or member.is_for_sale:
				continue
			var order: Array[int] = []
			for j in _jobs.size():
				order.append(j)
			order.sort_custom(func(a: int, b: int) -> bool:
				var pa: int = member.job_priority(String(_jobs[a].get("kind", "")))
				var pb: int = member.job_priority(String(_jobs[b].get("kind", "")))
				if pa != pb:
					return pa > pb
				# Floors before walls (step 3): external floor
				# blueprints ahead of external wall/door/machine
				# blueprints, regardless of paint order or
				# distance. Interior jobs all rank 0, so their
				# order is unchanged.
				var ra: int = _eva_build_rank(_jobs[a])
				var rb: int = _eva_build_rank(_jobs[b])
				if ra != rb:
					return ra < rb
				var ca: Vector2i = _jobs[a]["cell"]
				var cb: Vector2i = _jobs[b]["cell"]
				# abs() returns Variant in Godot 4, so the sums have
				# no set type and := cannot infer them: declare int.
				var da: int = abs(ca.x - member.current_cell().x) + abs(ca.y - member.current_cell().y)
				var db: int = abs(cb.x - member.current_cell().x) + abs(cb.y - member.current_cell().y)
				return da < db)
			for j in order:
				var job: Dictionary = _jobs[j]
				if member.job_priority(String(job.get("kind", ""))) == 0:
					continue
				var job_eva: bool = bool(job.get("eva", false))
				if pass_no == 0 and member.is_suited() != job_eva:
					continue
				# Unreachable (step 3): stays queued, warning
				# shows, nobody is sent to try.
				if bool(job.get("unreachable", false)):
					continue
				# Schedule + EVA gate per job, not per member: a
				# free member in this loop may take a leftover
				# fight or a priority-5 kind; an idle sleeper
				# takes a priority-5 kind (the trump); a bot
				# never takes an EVA job.
				if not member.can_take_job(String(job.get("kind", "")), job_eva):
					continue
				# An EVA job for an unsuited member needs a free
				# suit (assign_job enforces it too; gating here
				# keeps the member available for other work in
				# the same pass instead of a refused suit-up).
				if job_eva and not member.is_suited() and free_suit_count() <= 0:
					continue
				# Connectivity guard (step 3, trapping fix
				# 2026-12-15): defer an external build that would
				# cut off remaining blueprints or another suited
				# member, or that has no safe stand tile; the job
				# stays queued and the member tries the next job,
				# so a deferred wall never blocks the floors. An
				# allowed solid build carries its safe stand tiles
				# on the job — Staff claims only those, so the
				# builder repositions outside the pocket instead
				# of sealing himself in or going home to unsuit.
				job.erase("eva_safe_spots")
				if job_eva and String(job.get("kind", "")) == "build":
					if guard_networks.is_empty():
						guard_networks = _eva_networks()
					var job_cell: Vector2i = job["cell"]
					# One guard context per assignment pass, shared
					# by every member/pass/job below (performance
					# fix 2026-12-15: the guard used to flood the
					# suited network several times per call).
					if guard_context.is_empty() \
							and _blueprint_builds_solid(job_cell) \
							and not (guard_networks["eva_seeds"] as Array).is_empty():
						guard_context = _eva_guard_context(guard_networks)
					var guard: Dictionary = _eva_build_guard(
							job_cell, member, guard_networks, guard_context)
					if bool(guard["deferred"]):
						continue
					job["eva_safe_spots"] = guard["safe_spots"]
				if member.assign_job(job):
					_jobs.remove_at(j)
					break
	# Priority-5 trump pass (Matt, 2026-12-15): jobs still
	# queued after the idle passes may wake / pull an off-duty
	# member who ranks that kind 5 — a clean set to 5 wakes a
	# sleeper, at the defaults nothing here fires (fight is
	# handled above, fix is 4, the rest 3). Idle members had
	# first claim above, so nobody is woken for a job someone
	# on shift could have taken. Every gate the idle passes
	# apply is checked BEFORE the interrupt, so a deferred or
	# unreachable job never wakes anyone; only a failed
	# assign_job (claim/path) can leave a woken member idle,
	# and their block decision then sends them back to bed /
	# free time while the job retries next pass.
	for member in _staff:
		if _jobs.is_empty():
			return
		if member.is_idle() or member.is_for_sale:
			continue
		var order: Array[int] = []
		for j in _jobs.size():
			if member.job_priority(String(_jobs[j].get("kind", ""))) >= Staff.SCHEDULE_TRUMP_PRIORITY:
				order.append(j)
		if order.is_empty():
			continue
		order.sort_custom(func(a: int, b: int) -> bool:
			var ra: int = _eva_build_rank(_jobs[a])
			var rb: int = _eva_build_rank(_jobs[b])
			if ra != rb:
				return ra < rb
			var ca: Vector2i = _jobs[a]["cell"]
			var cb: Vector2i = _jobs[b]["cell"]
			var da: int = abs(ca.x - member.current_cell().x) + abs(ca.y - member.current_cell().y)
			var db: int = abs(cb.x - member.current_cell().x) + abs(cb.y - member.current_cell().y)
			return da < db)
		var interrupted := false
		for j in order:
			var job: Dictionary = _jobs[j]
			var kind := String(job.get("kind", ""))
			var job_eva: bool = bool(job.get("eva", false))
			if bool(job.get("unreachable", false)):
				continue
			if not interrupted and not member.can_interrupt_for_priority_job(kind, job_eva):
				continue
			if job_eva and not member.is_suited() and free_suit_count() <= 0:
				continue
			job.erase("eva_safe_spots")
			if job_eva and kind == "build":
				if guard_networks.is_empty():
					guard_networks = _eva_networks()
				var job_cell: Vector2i = job["cell"]
				if guard_context.is_empty() \
						and _blueprint_builds_solid(job_cell) \
						and not (guard_networks["eva_seeds"] as Array).is_empty():
					guard_context = _eva_guard_context(guard_networks)
				var guard: Dictionary = _eva_build_guard(
						job_cell, member, guard_networks, guard_context)
				if bool(guard["deferred"]):
					continue
				job["eva_safe_spots"] = guard["safe_spots"]
			if not interrupted:
				if not member.interrupt_for_priority_job(kind, "Priority job — all hands on deck!", job_eva):
					continue
				interrupted = true
			if member.assign_job(job):
				_jobs.remove_at(j)
				break


func _on_staff_job_done(_staff_member: Staff, _job: Dictionary) -> void:
	# A finished door/wall repair is charged here: the job carries
	# its cost (5cr door, 2cr wall), set when the job was created.
	# The staff member zeroes the cost when the repair itself
	# failed (the break was already gone), so nothing is charged
	# for work that did not happen. Credits never go negative.
	match String(_job.get("kind", "")):
		"clean":
			_ledger_count("messes_cleaned")
		"repair":
			_ledger_count("machines_repaired")
		"cook":
			# Meal-prep cost (Matt, 2026-12-15, built with the
			# Renowned buffs 2026-12-18): kitchen 8cr / gourmet
			# 12cr charged to the station when a meal actually
			# enters stock; a Renowned Greenhouse makes kitchen
			# meals free to prepare. Ledger Food row via
			# record_food_prep_cost (clamps at the balance).
			if bool(_job.get("meal_prepared", false)) and not _rooms.has_renowned("Greenhouse"):
				record_food_prep_cost(GOURMET_PREP_COST if bool(_job.get("gourmet", false)) else KITCHEN_PREP_COST)
	if String(_job.get("kind", "")) == "fix":
		var cost := int(_job.get("cost", 0))
		if cost > 0:
			_ledger_spend("construction", cost, true)
	_refresh_hud()


## A staff member shot at a rat: draw the laser bolt in the view,
## in staff blue (Matt, 2026-12-08). The bolt is a visual only
## (the hit or miss was already decided).
func _on_staff_shot(from_pos: Vector2, to_pos: Vector2) -> void:
	if _view != null:
		_view.add_laser_bolt(from_pos, to_pos, StationView.BOLT_COLOR_STAFF)


func _on_staff_job_failed(_staff_member: Staff, _job: Dictionary) -> void:
	# Nothing to re-queue here: _refresh_jobs re-derives the job
	# from the grid on its next pass, if the target still needs work.
	_refresh_hud()


## Zero-need consequence warning (Matt, 2026-12-15): staff emit
## need_warning once when starvation/collapse/tantrum
## starts; log it in Events so it is heard off-screen.
func _on_staff_need_warning(member: Staff, text: String) -> void:
	_log("%s %s!" % [_staff_label(member), text])
	_refresh_hud()


func _on_staff_left(member: Staff) -> void:
	if not _staff.has(member):
		return
	_quests.staff_gone(member.staff_id)
	if member == _applicant:
		_applicant = null
	_log("%s left" % _staff_label(member))
	_staff.erase(member)
	_release_name(member.agent_name)
	member.release_all_claims()
	member.queue_free()
	_refresh_hud()


## Seconds between arrivals, before the +/-10s jitter. A good
## reputation brings guests faster: 55s at reputation 0, about 38s
## at 50 (close to the old flat 35s), 20s at 100. A Renowned
## Observation Deck halves the base interval (Matt, 2026-12-18);
## the jitter and the 15s no-free-airlock retry are unchanged.
func _arrival_interval() -> float:
	var base := 55.0 - _reputation * 0.35
	return base * 0.5 if _rooms.has_renowned("Observation Deck") else base


## The service need a purpose demand rides on for the
## arrival gate: hunger, rest and recreation are their own
## bars, and fuel rides Food (a Trucker still needs to eat,
## and fuel has no bar of its own), so a Trucker or Trader
## only arrives while Food is open somewhere.
func _demand_service_need(demand: String) -> String:
	return "hunger" if demand == "fuel" else demand


## The guest purposes the station can currently serve, for
## demand gating (the Customers tab) and service hours
## (phase 3): a purpose is available only when every demand
## tier it needs is owned AND every demand is currently
## served by an open service somewhere on the station.
## Rest needs Hotel I, recreation needs Gaming I or Liquor
## I (either one), fuel needs Fuel I; hunger needs nothing
## (Dining I is free). A demand with no entry in
## DEMAND_TIERS is always met on tiers. Served means at
## least one non-staff-only room has that need's bar open
## at the current hour (RoomMap.any_guest_service_open;
## fuel rides Food, see _demand_service_need) — so a fresh
## station with no dining table built, or a station whose
## only restaurant is closed for the night, serves nobody
## and this list is EMPTY. That is the closed-station
## state: no shuttle docks (see _try_shuttle_arrival,
## _call_shuttle and ShuttleSystem.dock_shuttle) and the
## arrival timer cycles until a service opens. Staff
## always have all three demand types (their bunk and
## console are Basics I, free from the start), so this
## gate is for guests only.
func _available_purposes() -> Array[int]:
	var out: Array[int] = []
	for purpose in Guest.PURPOSE_PARAMS.keys():
		var p: int = purpose
		var params: Dictionary = Guest.PURPOSE_PARAMS[p]
		var ok := true
		for demand in (params["demands"] as Array):
			var tiers: Array = Guest.DEMAND_TIERS.get(String(demand), [])
			if not tiers.is_empty():
				var met := false
				for tier_id in tiers:
					if _licences_owned.has(String(tier_id)):
						met = true
						break
				if not met:
					ok = false
					break
			if not _rooms.any_guest_service_open(_demand_service_need(String(demand))):
				ok = false
				break
		if ok:
			out.append(p)
	return out


## Pick a guest purpose, uniformly from the available ones,
## or -1 when none is available (no service open for any
## purpose the station is licensed for). No weights are
## specified in the design, so every purpose the station
## can serve right now is equally likely; a fresh station
## with a dining table open only serves Diners, and the
## mix diversifies as licences are bought and services
## open. Callers must handle -1: dock_shuttle refuses to
## dock on it, so a shuttle never docks and then fails.
func _pick_purpose() -> int:
	var available: Array[int] = _available_purposes()
	if available.is_empty():
		return -1
	return available[randi() % available.size()]


## Pick a guest archetype, weighted by reputation. Only the VIP
## is picked here now: a non-VIP guest's archetype is the wallet
## band of its purpose (see Guest.setup()), so this returns VIP
## or -1 ("standard"). The VIP slice of the roll is unchanged
## from the old mix (backpacker 50 - rep*0.3, trader 40, VIP
## max(5, (rep-50)*0.8)): VIPs get commoner as reputation rises,
## but are never fully gated out — even at reputation 0 there is
## a rare VIP, about 5% of arrivals, so a new station can still
## see one early. At reputation 50 the mix is about 6% VIP;
## at 100 it is 40% VIP.
func _pick_archetype() -> int:
	var backpacker_weight := 50.0 - _reputation * 0.3
	var trader_weight := 40.0
	var vip_weight := maxf(5.0, (_reputation - 50.0) * 0.8)
	var roll := randf() * (backpacker_weight + trader_weight + vip_weight)
	if roll >= backpacker_weight + trader_weight:
		return Guest.Archetype.VIP
	return -1


## Fuel sales (Matt, 2026-12-15): a docked guest shuttle buys
## 1 unit at raw + fixed margin after a FILL_SECONDS fill,
## through a working pump beside its tail (StationFuel
## geometry). Trucker shuttles always buy; every other shuttle
## rolls OTHER_SHUTTLE_BUY_CHANCE once when it docks. The
## trader's ship never buys (it sells fuel). Selling is not
## service-hours gated: the pump is infrastructure, and fuel
## arrival gating already rides Food. A trucker shuttle that
## cannot be fueled (no pump in place, pump off/unpowered/worn,
## no stock) costs its truckers satisfaction once; a fueled
## one gains it (Guest.note_shuttle_fueled). One attempt per
## shuttle: the fill either happens at the timer or it does
## not — building a pump mid-stay does not retro-fill.
func _update_fuel_sales(delta: float) -> void:
	var docked_ids := {}
	for shuttle in _shuttles.docked_shuttles():
		if bool(shuttle.get("is_trader", false)):
			continue
		var sid: int = shuttle["id"]
		docked_ids[sid] = true
		if not _fuel_sales.has(sid):
			var wants: bool = int(shuttle["purpose"]) == Guest.Purpose.TRUCKER or randf() < StationFuel.OTHER_SHUTTLE_BUY_CHANCE
			_fuel_sales[sid] = {"timer": StationFuel.FILL_SECONDS, "wants": wants, "done": false}
		var sale: Dictionary = _fuel_sales[sid]
		if bool(sale["done"]) or not bool(sale["wants"]):
			continue
		sale["timer"] = float(sale["timer"]) - delta
		if float(sale["timer"]) > 0.0:
			continue
		sale["done"] = true
		var door: Vector2i = shuttle["door_cell"]
		var anchor: Vector2i = shuttle["anchor_cell"]
		var pump := _fuel.serving_pump(door, anchor)
		var fueled := false
		if pump != Vector2i(-1, -1) and _fuel.take_unit():
			fueled = true
			var price := _fuel.sell_price()
			_ledger_earn("fuel", price)
			_grid.add_wear(pump)
			_log("Sold 1 fuel to a docked shuttle (%dcr)." % price)
		if int(shuttle["purpose"]) == Guest.Purpose.TRUCKER:
			for guest in shuttle["guests"]:
				if is_instance_valid(guest):
					guest.note_shuttle_fueled(fueled)
			if not fueled:
				_log("A trucker shuttle could not be fueled (no working pump beside it, or no fuel in stock).")
		_refresh_hud()
	for sid in _fuel_sales.keys():
		if not docked_ids.has(sid):
			_fuel_sales.erase(sid)


## Buy fuel from the trader (called by the trader inspector's
## fuel controls). Quantity clamps to what the trader still
## offers this visit, free tank capacity, and what the station
## can afford at the current raw price; the clamped amount is
## what actually moves. Fuel is offered once Fuel I is owned
## (before that there is nowhere to put it).
func buy_fuel(trader_key: String, units: int) -> void:
	if _trader == null or not is_instance_valid(_trader):
		return
	if trader_key != "trader_%d" % _trader.get_instance_id():
		return
	if not _licences_owned.has("fuel_1"):
		return
	_fuel.clamp_stock()
	# The trader's fuel price: raw, halved under a Renowned
	# Bar like everything else they sell. Blended cost basis
	# records what was actually paid per unit.
	var price := _trader_price(_fuel.raw_price())
	var affordable := _credits / price if price > 0 else 0
	var amount := mini(mini(units, _trader_fuel_remaining), mini(_fuel.capacity() - _fuel.stock(), affordable))
	if amount <= 0:
		_log("No fuel bought (trader has %d, tank space %d, raw price %dcr, have %dcr)." % [_trader_fuel_remaining, _fuel.capacity() - _fuel.stock(), price, _credits])
		_refresh_hud()
		return
	var added := _fuel.add_stock(amount, price)
	_ledger_spend("fuel", added * price)
	_trader_fuel_remaining -= added
	_log("Bought %d fuel at %dcr (%dcr)." % [added, price, added * price])
	_refresh_hud()


## Fuel UI seam: stock/capacity/prices and the chart data.
## The raw price is shown where the buying decision happens
## (trader shop, chart). The pump has no inspector (Matt,
## 2026-12-16); clicking it just toggles it.
func get_fuel_stock() -> int:
	return _fuel.stock()
func get_fuel_capacity() -> int:
	return _fuel.capacity()
func get_fuel_raw_price() -> int:
	return _fuel.raw_price()
func get_fuel_sell_price() -> int:
	return _fuel.sell_price()
func get_fuel_chart() -> Dictionary:
	return _fuel.chart_data()
func trader_fuel_offer() -> Dictionary:
	return {
		"offered": _licences_owned.has("fuel_1"),
		"remaining": _trader_fuel_remaining,
		"raw_price": _trader_price(_fuel.raw_price()),
		"stock": _fuel.stock(),
		"capacity": _fuel.capacity(),
		"avg_cost": _fuel.average_cost(),
		"credits": _credits,
	}


func _on_guest_paid(amount: int, _guest: Guest, category: String) -> void:
	_ledger_earn(category, amount)
	_refresh_hud()


func _on_guest_tipped(amount: int, _guest: Guest) -> void:
	_ledger_earn("tips", amount)
	_total_tipped += amount
	_refresh_hud()


## What a staff member asks before deciding to use a facility: the
## station's current credits. Staff meals and entertainment are
## charged to the station at half price, so a staff member only
## heads for a facility the station can afford.
func _staff_credits() -> int:
	return _credits



# --- Ledger ---------------------------------------------------
#
# Totals Matt asked for (2026-12-18), categorised at the
# source. Earnings: guest/trader facility payments by need
# (dining/entertainment/lodging/medical), fuel sales, tips,
# raider bounty (20cr per dead raider, however it died).
# Expenses: wages including hiring fees and the applicant;
# construction NET of erase refunds; trade unlocks (licences,
# weapon tiers, cats and staffbots bought from the trader);
# food = food-preparation cost only (kitchen 8cr / gourmet
# 12cr per meal prepared, free under a Renowned Greenhouse);
# fuel bought from the trader; staff expenses (staff meals /
# entertainment charged to the station).

func _ledger_earn(category: String, amount: int) -> void:
	if amount <= 0:
		return
	_credits += amount
	_ledger_earnings[category] = int(_ledger_earnings.get(category, 0)) + amount
	# Top-bar "earned" excludes tips, as it always has.
	if category != "tips":
		_total_earned += amount


## Spend, tagged. Returns what actually moved: with
## clamp_zero the spend stops at the balance (staff use, fix
## jobs); otherwise the caller has already checked the price.
func _ledger_spend(category: String, amount: int, clamp_zero: bool = false) -> int:
	if amount <= 0:
		return 0
	var actual := mini(amount, _credits) if clamp_zero else amount
	_credits -= actual
	_ledger_expenses[category] = int(_ledger_expenses.get(category, 0)) + actual
	return actual


## Erase refunds net against construction (Matt, 2026-12-18):
## refunded blueprints and machines are subtracted, so the
## construction row can fall as well as rise.
func _ledger_refund_construction(amount: int) -> void:
	if amount <= 0:
		return
	_credits += amount
	_ledger_expenses["construction"] = int(_ledger_expenses["construction"]) - amount


func _ledger_count(key: String, n: int = 1) -> void:
	_ledger_counters[key] = int(_ledger_counters.get(key, 0)) + n


## Food-preparation cost: charged from _on_staff_job_done
## when a cooked meal enters stock, unless a Renowned
## Greenhouse makes preparation free. Staff meals are staff
## expenses, never food (Matt).
func record_food_prep_cost(amount: int) -> int:
	return _ledger_spend("food", amount, true)


func _on_ledger_event(event_name: String) -> void:
	_ledger_count("event_" + event_name)


func _on_guest_service_completed(category: String, stolen: bool) -> void:
	# Meals served = completed dining uses; entertainment
	# given = completed recreation uses (drinks and games
	# included); overnight stays = completed bed sleeps.
	# Free (Monk) and stolen uses count: the service happened.
	match category:
		"dining":
			_ledger_count("meals_served")
		"entertainment":
			_ledger_count("entertainment_given")
		"lodging":
			_ledger_count("overnight_stays")
	if stolen:
		_ledger_count("services_stolen")


func _on_cat_petted() -> void:
	_ledger_count("cats_pet")


## Most expensive room, live: build cost of the contents
## (machines at their anchor) plus floor tiles and finishes,
## plus the bordering wall/door/window/vent tiles (a shared
## wall counts toward both rooms it borders). Blueprints do
## not count: they are not built yet.
func _most_expensive_room() -> String:
	var best_value := -1
	var best_label := "—"
	for room in _rooms.rooms:
		var value := 0
		var cell_set := {}
		for c in room.cells:
			cell_set[c] = true
			value += int(StationView.TILE_COST[StationGrid.Tile.FLOOR])
			if _grid.get_floor_variant(c) != StationGrid.FloorVariant.NONE:
				value += 1  # floor finish, FLOOR_VARIANT_COST is 1 for every finish
		for anchor_v in _grid.machine_anchors():
			var anchor: Vector2i = anchor_v
			if cell_set.has(anchor):
				value += int(StationView.MACHINE_COST.get(_grid.get_machine(anchor), 0))
		for anchor_v in _grid.wall_light_cells():
			var anchor: Vector2i = anchor_v
			if cell_set.has(anchor):
				value += int(StationView.MACHINE_COST.get(StationGrid.Machine.WALL_LIGHT, 0))
		var border := {}
		for c in room.cells:
			for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n: Vector2i = c + dir
				if cell_set.has(n) or border.has(n) or not _grid.in_bounds(n):
					continue
				var tile := _grid.get_tile(n)
				if tile == StationGrid.Tile.SPACE or tile == StationGrid.Tile.FLOOR:
					continue
				border[n] = true
				value += int(StationView.TILE_COST.get(tile, 0))
				if _grid.get_wall_variant(n) == StationGrid.WallVariant.POLISHED:
					value += StationView.POLISHED_WALL_COST
		if value > best_value:
			best_value = value
			best_label = room.label if not room.label.is_empty() else "Unnamed room"
	if best_value < 0:
		return "—"
	return "%s — %dcr" % [best_label, best_value]


## Ledger rows for the panel: flat key -> formatted value.
## Live rows computed here; totals sum their categories.
func get_ledger() -> Dictionary:
	var out := {}
	out["station_size"] = "%d m²" % _grid.non_space_cells().size()
	out["room_count"] = str(_rooms.rooms.size())
	var renowned := 0
	for room in _rooms.rooms:
		if room.quality_tier == 3:
			renowned += 1
	out["renowned_rooms"] = str(renowned)
	out["most_expensive_room"] = _most_expensive_room()
	var earn_total := 0
	for key in _ledger_earnings.keys():
		earn_total += int(_ledger_earnings[key])
		out["earn_" + String(key)] = "%dcr" % int(_ledger_earnings[key])
	out["earn_total"] = "%dcr" % earn_total
	var expense_total := 0
	for key in _ledger_expenses.keys():
		expense_total += int(_ledger_expenses[key])
		out["expense_" + String(key)] = "%dcr" % int(_ledger_expenses[key])
	out["expense_total"] = "%dcr" % expense_total
	for key in _ledger_counters.keys():
		out[String(key)] = str(int(_ledger_counters[key]))
	for row in _quests.faction_rows():
		var rep: float = float(row["rep"])
		var text := "%s%d %s" % ["+" if rep > 0.0 else "", int(round(rep)), String(row["standing"])]
		if not String(row["quest"]).is_empty():
			text += " — " + String(row["quest"])
		out["faction_%d" % int(row["faction"])] = text
	var discount_text := _quests.licence_discount_text()
	out["licence_discount"] = discount_text if not discount_text.is_empty() else "—"
	return out


## UI seam: read-only getters for ui.gd. The UI never touches the
## underscore variables directly; these are the boundary.
func get_credits() -> int:
	return _credits
func get_total_earned() -> int:
	return _total_earned
func get_total_tipped() -> int:
	return _total_tipped
func get_reputation() -> int:
	return int(_reputation)
func get_avg_satisfaction() -> String:
	if _departed_count == 0:
		return "--"
	return str(int(_satisfaction_total / _departed_count))
func get_time_string() -> String:
	return "Day %d: %s" % [_day, _hour_label(_current_hour())]
func get_power_status() -> String:
	return _power.status_text()
func get_food_status() -> String:
	return _food.status_text()
func get_medical_status() -> String:
	return _medical.status_text()
## Split values for the grouped top bar (2026-12-14): the UI shows
## bold values under small labels, so it needs numbers, not the
## one-line status strings above (kept for any other caller).
func get_power_used() -> int:
	return _power.total_used()
func get_power_generated() -> int:
	return _power.total_generated()
func get_power_deficit() -> int:
	return _power.deficit()
func get_store_counts() -> Dictionary:
	return {
		"kitchen": _food.kitchen_stock(),
		"gourmet": _food.gourmet_stock(),
		"vending": _food.vending_stock(),
		"beer": _food.beer_stock(),
		"wine": _food.wine_stock(),
		"liquor": _food.liquor_stock(),
		"medical": _medical.supplies(),
		"fuel": _fuel.stock(),
		"fuel_capacity": _fuel.capacity(),
		"fuel_sell_price": _fuel.sell_price(),
		"fuel_avg_cost": _fuel.average_cost(),
		"suits_free": free_suit_count(),
		"suits_total": total_suit_count(),
	}
## Stores-tab Chart button (bottom UI) delegates to the top
## UI's fuel chart panel.
func toggle_fuel_chart() -> void:
	if _ui != null:
		_ui.toggle_fuel_chart()


func get_tool_name() -> String:
	return _view.tool_name()
func get_tool_cost() -> int:
	return _view.tool_cost()
func tool_cost_for(tool: int) -> int:
	return _view.tool_cost(tool)
func get_arrival_status() -> String:
	return _arrival_status_line()
## Service-hours seam for the later timetable UI: the
## RoomMap owns the bars, masks and overrides, and the
## current hour is Main's clock. Additive only; the view
## already holds the same RoomMap from setup().
func get_room_map() -> RoomMap:
	return _rooms
func get_current_hour() -> int:
	return _current_hour()
func get_overlay_mode() -> int:
	return _view.overlay_mode if _view != null else StationView.Overlay.OFF
func get_guest_count() -> int:
	return _guests.size()
func get_staff_count() -> int:
	return _staff.size()
func get_human_staff_count() -> int:
	return _human_staff_count()
func get_bot_count() -> int:
	return _bot_count()
func get_raider_count() -> int:
	return _raiders.size()
func get_rat_count() -> int:
	return _rats.size()
## Crew cats only, like the bot count: a for-sale cat in the
## dock is trader stock, not part of the agent list.
func get_cat_count() -> int:
	return _crew_cat_count()
func get_max_staffbots() -> int:
	return MAX_STAFFBOTS
func get_max_cats() -> int:
	return MAX_CATS
func get_jobs_pending() -> int:
	return _jobs.size()
func get_blueprint_count() -> int:
	return _grid.blueprint_cells().size()
func is_paused() -> bool:
	return _paused
func get_game_speed() -> float:
	return _game_speed
func get_events_enabled() -> bool:
	return _events_enabled

## Bottom UI seam: the event log, the warnings, and the people list.
## The log is append-only with a version counter, so the Events tab
## only rebuilds its text when a line was actually added.
func _log(text: String) -> void:
	_log_lines.append(text)
	while _log_lines.size() > LOG_MAX_LINES:
		_log_lines.remove_at(0)
	_log_version += 1


func get_log_lines() -> Array[String]:
	return _log_lines


func get_log_version() -> int:
	return _log_version


func get_warnings() -> String:
	# The persistent warnings for the Events tab: blueprints with
	# no staff to build them, blueprints no builder can reach on
	# either network (EVA step 3), and broken walls/doors no
	# staff member can ever reach. The broken lines are the same,
	# word for word, as the old HUD showed (the blocked-repair
	# sim mirrors them); what changed in step 3 is the test — a
	# break fixable from outside by a suited member no longer
	# warns, only a break unreachable from both sides does.
	# Persistent lines, recomputed on read: one line with a
	# count, never a per-frame log spam. A connectivity-deferred
	# external build is classified "eva", not unreachable, so it
	# never warns — floors building first clears it silently.
	var lines: Array[String] = []
	if _grid.blueprint_cells().size() > 0 and _human_staff_count() == 0:
		lines.append("No staff to build — hire with H, or the blueprints will wait")
	var networks := _eva_networks()
	var unreachable_blueprints := 0
	var trapping_blueprints := 0
	for c in _grid.blueprint_cells():
		var cell: Vector2i = c
		var cls := _classify_job("build", cell, networks)
		if cls == "unreachable":
			unreachable_blueprints += 1
		elif cls == "eva" and _blueprint_builds_solid(cell):
			# Trapping fix (2026-12-15): a solid external build
			# with no stand tile that stays EVA-connected after
			# it lands is deferred forever until the player
			# changes the layout — warn, unlike the silent
			# floors-first / member-inside deferrals. Safe spots
			# come from the grid-version cache: this poll runs
			# every 0.25s and used to flood the suited network
			# three times per blueprint per poll (performance
			# fix 2026-12-15).
			if _eva_safe_spots(cell, networks).is_empty():
				trapping_blueprints += 1
	if unreachable_blueprints == 1:
		lines.append("Blueprint unreachable — no EVA access (build an EVA Airlock facing it, or open an interior route)")
	elif unreachable_blueprints > 1:
		lines.append("%d blueprints unreachable — no EVA access (build an EVA Airlock facing them, or open an interior route)" % unreachable_blueprints)
	if trapping_blueprints == 1:
		lines.append("Blueprint would trap its builder — no safe EVA stand tile (leave a gap or door, or clear a stand tile outside it)")
	elif trapping_blueprints > 1:
		lines.append("%d blueprints would trap their builder — no safe EVA stand tile (leave a gap or door, or clear a stand tile outside them)" % trapping_blueprints)
	var blocked_walls := 0
	var blocked_doors := 0
	for c in _grid.broken_wall_cells():
		var cell: Vector2i = c
		if _classify_job("fix", cell, networks) == "unreachable":
			blocked_walls += 1
	for c in _grid.broken_door_cells():
		var cell: Vector2i = c
		if _classify_job("fix", cell, networks) == "unreachable":
			blocked_doors += 1
	if blocked_walls > 0:
		lines.append("Broken wall%s can't be reached — clear the machine beside it" % ("s" if blocked_walls > 1 else ""))
	if blocked_doors > 0:
		lines.append("Broken door%s can't be reached — clear the machine beside it" % ("s" if blocked_doors > 1 else ""))
	# No cargo-dock line here (Matt, 2026-12-29): that warning
	# lives in the top-left alert stack now, with its explanation
	# on hover — duplicating it in Events was noise.
	return "\n".join(lines)


## TOP_LEFT_ALERTS (Matt, 2026-12-29): one dictionary per alert
## row for the top-left stack, red first, then amber, then
## green. Keys are stable per instance so the UI can dismiss
## one instance and let a recurrence (key absent in between)
## show again. "cell"/"has_cell" drive left-click camera
## centring; alerts with nothing to show (no cargo dock, power,
## wages) carry has_cell false. State alerts auto-clear when
## the state resolves; death events expire after
## DEATH_ALERT_SECONDS of real time. Explicitly NOT alerts
## (Matt): suffocating, starving/collapsed, build-held,
## no-staff-to-build — those stay in Events/warnings only.
func _push_death_alert(text: String, cell: Vector2i) -> void:
	_alert_event_seq += 1
	_alert_events.append({
		"key": "death_%d" % _alert_event_seq,
		"severity": 0,
		"text": text,
		"cell": cell,
		"has_cell": cell != NONE_CELL,
		"expires_msec": Time.get_ticks_msec() + int(DEATH_ALERT_SECONDS * 1000.0),
	})


func _alert(key: String, severity: int, text: String,
		cell: Vector2i = NONE_CELL, tooltip: String = "") -> Dictionary:
	return {"key": key, "severity": severity, "text": text,
		"cell": cell, "has_cell": cell != NONE_CELL,
		"tooltip": tooltip}


func _countdown_text(seconds: float) -> String:
	var total: int = maxi(0, int(ceilf(seconds)))
	return "%d:%02d" % [total / 60, total % 60]


func get_alerts() -> Array:
	var out: Array = []
	# Red: raiders approaching (and aboard — same alert, worse
	# text; the key change means a dismissed approach warning
	# reappears when they board), then death events.
	if not _approaching_raiders.is_empty():
		var ship: Dictionary = _approaching_raiders[0]
		var wall: Vector2i = ship["wall"]
		out.append(_alert("raiders_approaching", 0,
			"Raiders approaching", wall))
	elif not _raiders.is_empty():
		out.append(_alert("raiders_aboard", 0, "Raiders aboard",
			_raiders[0].current_cell()))
	var now_msec := Time.get_ticks_msec()
	for i in range(_alert_events.size() - 1, -1, -1):
		if now_msec >= int(_alert_events[i]["expires_msec"]):
			_alert_events.remove_at(i)
	for event in _alert_events:
		out.append(_alert(String(event["key"]), 0,
			String(event["text"]),
			event["cell"] if bool(event["has_cell"]) else NONE_CELL))
	# Amber.
	if _rooms.cargo_dock_rooms().is_empty():
		out.append(_alert("no_cargo_dock", 1, "No cargo dock",
			NONE_CELL,
			"Traders can't visit until you build a dock (3x3 room, 3 exterior doors)"))
	var breaches: Array = []
	breaches.append_array(_grid.broken_wall_cells())
	breaches.append_array(_grid.broken_door_cells())
	if not breaches.is_empty():
		var breach_cell: Vector2i = breaches[0]
		out.append(_alert("hull_breach", 1,
			"Hull breach" if breaches.size() == 1
				else "Hull breaches (%d)" % breaches.size(),
			breach_cell))
	for member in _staff:
		if is_instance_valid(member) and not member.is_bot \
				and member.state == Staff.State.TANTRUM:
			out.append(_alert("tantrum_%d" % member.get_instance_id(), 1,
				"%s is in a tantrum" % _staff_label(member),
				member.current_cell()))
	if get_power_deficit() > 0:
		out.append(_alert("power_shortage", 1, "Power shortage"))
	var wage_bill := 0
	for member in _staff:
		if not member.is_bot and not member.is_for_sale:
			wage_bill += WAGE_AMOUNT
	if wage_bill > 0 and _credits < wage_bill:
		out.append(_alert("wages_uncovered", 1,
			"Credits won't cover wages"))
	# ALERTS_TRADER_RATS_FIX (2026-12-30): only a rat actually
	# in a food room is eating; rats aboard elsewhere (sealed
	# away from any vending/kitchen/fridge) raise nothing.
	# Click centres on that rat, not merely the first rat.
	var eating_rat: Rat = null
	for rat in _rats:
		if is_instance_valid(rat) and rat.in_food_room():
			eating_rat = rat
			break
	if eating_rat != null:
		var counts := get_store_counts()
		var meal_stock: int = int(counts["kitchen"]) \
			+ int(counts["gourmet"]) + int(counts["vending"])
		if meal_stock > 0:
			out.append(_alert("rats_eating", 1,
				"Rats eating food stores", eating_rat.current_cell()))
	# Unreachable blueprints only (build-held/trapping stays
	# Events-only, Matt). The classification scan is throttled
	# to 1/s real time: get_warnings already runs it at 4/s for
	# the Events tab, and a second 4/s scan buys nothing.
	if now_msec - _alert_bp_scan_msec >= ALERT_BP_SCAN_MS:
		_alert_bp_scan_msec = now_msec
		_alert_bp_count = 0
		_alert_bp_cell = NONE_CELL
		var blueprint_cells := _grid.blueprint_cells()
		if not blueprint_cells.is_empty():
			var networks := _eva_networks()
			for c in blueprint_cells:
				var cell: Vector2i = c
				if _classify_job("build", cell, networks) == "unreachable":
					if _alert_bp_count == 0:
						_alert_bp_cell = cell
					_alert_bp_count += 1
	if _alert_bp_count > 0:
		out.append(_alert("blueprint_unreachable", 1,
			"Blueprint unreachable" if _alert_bp_count == 1
				else "%d blueprints unreachable" % _alert_bp_count,
			_alert_bp_cell))
	# Staff quit (unpaid): while the quitter is still aboard.
	var aboard_ids := {}
	for member in _staff:
		aboard_ids[member.get_instance_id()] = member
	for id in _quit_alert_ids.keys():
		if not aboard_ids.has(id):
			_quit_alert_ids.erase(id)
	for member in _staff:
		if _quit_alert_ids.has(member.get_instance_id()):
			out.append(_alert("quit_%d" % member.get_instance_id(), 1,
				"%s quit" % _staff_label(member),
				member.current_cell()))
	# Green: expiring opportunities, with countdowns.
	if _trader != null and is_instance_valid(_trader) \
			and _trader_depart_timer < 0.0:
		# ALERTS_TRADER_RATS_FIX (2026-12-30): the stay timer
		# holds at 0 while needs are unmet / a use is in
		# progress (a bed sleep is ~175s), so "(0:00)" would
		# read as shop-closing for minutes. At 0 the trader
		# is staying until comfortable — say so.
		var trader_text := "Trader docked (staying)"
		if _trader_stay_timer > 0.0:
			trader_text = "Trader docked (%s)" % _countdown_text(_trader_stay_timer)
		out.append(_alert("trader_docked", 2, trader_text,
			_trader.current_cell(),
			"Left-click: open trader shop\nRight-click: dismiss"))
	if _applicant != null and is_instance_valid(_applicant):
		out.append(_alert("applicant_waiting", 2,
			"Applicant waiting (%s)" % _countdown_text(_applicant_timer),
			_applicant.current_cell()))
	# QUESTS_FACTION_REP: quest offers/active/reward alerts join
	# the same green stack; clicking opens the quest window.
	out.append_array(_quests.alerts())
	return out


## Left-click on an alert row: centre the camera on its cell
## (in the visible band between the bars, like the opening
## framing). Centring ends any camera follow, as a manual pan
## would.
func center_camera_on_cell(cell: Vector2i) -> void:
	if _cam == null or cell == NONE_CELL:
		return
	_unlock_camera()
	var centre := (Vector2(cell) + Vector2(0.5, 0.5)) \
		* StationView.TILE_SIZE
	_cam.position = centre + Vector2(0,
		(BOTTOM_PANEL_H - TOP_BAR_H) * 0.5 / _cam.zoom.x)


func get_people(include_social: bool = false) -> Array:
	# Social data (relationships/social_log) is opt-in: building it
	# for every agent scans every opinion key per agent, and the
	# bottom UI polls this every 0.25s without reading either
	# field (audit 2026-12-25). Poll records carry empty arrays,
	# same shape as bots/raiders; get_person() fills Social data
	# for the one inspected agent only.
	# Every agent aboard, as plain dictionaries the bottom UI's
	# People tab draws rows from. Keys are stable while the agent
	# is aboard (instance id), so the UI can keep one row per agent
	# and update it in place. Fields a kind does not have are -1
	# (numbers) or "" (text). "trait" is the personality
	# ("Germophobe" / "Workaholic" / "" — bots, raiders and rats
	# have none; a guest with no trait gets ""). "faction" /
	# "faction_id" (Matt, 2026-12-30): the guest faction name and
	# Guest.Faction value; raiders are Space Pirates; staff
	# (loyal to the station), trader, bots, rats and cats carry
	# "" / -1. "sat_ledger" is
	# the guest's satisfaction ledger (label -> total moved) and
	# "sat_recent" its recent entries (oldest first, capped in
	# guest.gd); {} / [] for other kinds. "last_job" is the label of a staff
	# member's most recently completed job, "" for other kinds
	# and for staff who have finished none yet. "job" for a cat is
	# its current activity ("Wandering", "Hunting a rat",
	# "Being pet"). "stock" is the trader's shop stock, present only
	# on the trader record (see _roll_trader_stock).
	var out: Array = []
	var opinion_names := {}
	for guest in _guests:
		if is_instance_valid(guest):
			opinion_names[guest.agent_id()] = guest.agent_name
	for member in _staff:
		if is_instance_valid(member) and not member.is_bot and not member.is_for_sale:
			opinion_names[member.agent_id()] = member.agent_name
	if _trader != null and is_instance_valid(_trader):
		opinion_names[_trader.agent_id()] = _trader.agent_name
	Agent.register_opinion_names(opinion_names)
	for guest in _guests:
		if not is_instance_valid(guest):
			continue
		var detail := guest.type_label()
		out.append({
			"key": "guest_%d" % guest.get_instance_id(),
			"kind": "guest",
			"name": guest.agent_name if not guest.agent_name.is_empty() else "Guest %d" % guest.guest_id,
			"detail": detail,
			"trait": guest.trait_names_text(),
			"faction": guest.faction_name(),
			"faction_id": guest.faction,
			"hp": int(guest.health),
			"max_hp": 100,
			"sat": int(guest.satisfaction),
			"sat_ledger": guest._sat_ledger,
			"sat_recent": guest._sat_recent,
			"rest": int(guest.rest),
			"hunger": int(guest.hunger),
			"rec": int(guest.recreation),
			# Per-need demanded flags (guest records only; other
			# kinds demand all three and the UI defaults true):
			# non-demanded bars render grey, not green.
			"rest_demanded": guest.demands_need("rest"),
			"hunger_demanded": guest.demands_need("hunger"),
			"rec_demanded": guest.demands_need("recreation"),
			"wallet": int(guest.credits),
			"spent": int(guest.spent),
			"stay": int(guest._stay_timer),
			"job": "",
			"last_job": "",
			"thought": guest.thought,
			"agent_id": guest.agent_id(),
			"relationships": Agent.relationships_for(guest.agent_id(), opinion_names) if include_social else [],
			"social_log": Agent.social_log_for(guest.agent_id(), opinion_names) if include_social else [],
			"powered": true,
		})
	for member in _staff:
		if not is_instance_valid(member):
			continue
		var job_text: String = "idle" if member._job.is_empty() else member._job_label(member._job)
		if not member._use_need.is_empty():
			job_text = "using the %s" % member._machine_label(member._use_machine)
		out.append({
			"key": "staff_%d" % member.get_instance_id(),
			"kind": "bot" if member.is_bot else "staff",
			"name": member.agent_name if not member.agent_name.is_empty() else _staff_label(member),
			"detail": ("Applicant — %dcr" % StationEvents.APPLICANT_COST) if member == _applicant else ("For sale" if member.is_for_sale else member._skills_text()),
			"trait": "" if member.is_bot else Staff.TRAIT_NAMES[member._trait],
			"faction": "",
			"faction_id": -1,
			"hp": int(member.health),
			"max_hp": 100,
			"sat": -1,
			"sat_ledger": {},
			"sat_recent": [],
			"rest": int(member.rest),
			"hunger": int(member.hunger),
			"rec": int(member.recreation),
			"wallet": -1,
			"spent": -1,
			"stay": -1,
			"job": job_text,
			"last_job": member._last_job,
			"thought": member.activity_text(),
			"agent_id": member.agent_id(),
			"relationships": Agent.relationships_for(member.agent_id(), opinion_names) if include_social and not member.is_bot and not member.is_for_sale else [],
			"social_log": Agent.social_log_for(member.agent_id(), opinion_names) if include_social and not member.is_bot and not member.is_for_sale else [],
			"powered": member._powered,
			"priorities": member.get_job_priorities(),
			"skills": member.get_skills(),
			# Per-row fire button: for-sale bots are stock, not
			# crew, so they get no button; a member already
			# walking out gets a disabled one.
			"for_sale": member.is_for_sale,
			"leaving": member.is_leaving(),
			# EVA step 2: wearing a heavy suit right now (the
			# People tab does not draw it yet; the thought and
			# status line carry it, and step 3 reads it here).
			"suited": member.is_suited(),
			# Meal tier policy + need work-speed multiplier
			# (Matt, 2026-12-15): the People Meal button cycles
			# the tier (bots show a dash), the inspector shows
			# the multiplier. A stale bottom_ui/inspector
			# ignores both fields.
			"meal_tier": member.meal_tier(),
			"meal_tier_label": member.meal_tier_label(),
			"work_mult": member.combined_work_multiplier(),
		})
	for i in _raiders.size():
		var raider: Raider = _raiders[i]
		out.append({
			"key": "raider_%d" % raider.get_instance_id(),
			"kind": "raider",
			"name": raider.agent_name if not raider.agent_name.is_empty() else "Raider",
			"detail": "Pistol" if raider.weapon == Raider.Weapon.PISTOL else "Sword",
			"trait": "",
			"faction": Guest.FACTION_NAMES[Guest.Faction.SPACE_PIRATES],
			"faction_id": Guest.Faction.SPACE_PIRATES,
			"hp": int(raider.health),
			"max_hp": int(Raider.MAX_HEALTH),
			"sat": -1,
			"sat_ledger": {},
			"sat_recent": [],
			"rest": -1,
			"hunger": -1,
			"rec": -1,
			"wallet": -1,
			"spent": -1,
			"stay": -1,
			"job": "",
			"last_job": "",
			"thought": "",
			"agent_id": -1,
			"relationships": [],
			"social_log": [],
			"powered": true,
		})
	for i in _rats.size():
		var rat: Rat = _rats[i]
		out.append({
			"key": "rat_%d" % rat.get_instance_id(),
			"kind": "rat",
			"name": "Rat %d" % (i + 1),
			"detail": "",
			"trait": "",
			"faction": "",
			"faction_id": -1,
			"hp": int(rat.health),
			"max_hp": int(Rat.MAX_HEALTH),
			"sat": -1,
			"sat_ledger": {},
			"sat_recent": [],
			"rest": -1,
			"hunger": -1,
			"rec": -1,
			"wallet": -1,
			"spent": -1,
			"stay": -1,
			"job": "",
			"last_job": "",
			"thought": "",
			"agent_id": -1,
			"relationships": [],
			"social_log": [],
			"powered": true,
		})
	for cat in _cats:
		out.append({
			"key": "cat_%d" % cat.get_instance_id(),
			"kind": "cat",
			"name": cat.agent_name if not cat.agent_name.is_empty() else "Cat",
			"detail": "For sale" if cat.is_for_sale else "",
			"trait": "",
			"faction": "",
			"faction_id": -1,
			"hp": int(cat.health),
			"max_hp": int(Cat.MAX_HEALTH),
			"sat": -1,
			"sat_ledger": {},
			"sat_recent": [],
			"rest": -1,
			"hunger": -1,
			"rec": -1,
			"wallet": -1,
			"spent": -1,
			"stay": -1,
			"job": "",
			"last_job": "",
			"thought": cat.activity_text(),
			"agent_id": -1,
			"relationships": [],
			"social_log": [],
			"powered": true,
			# For-sale cats show " · For sale" in the name (the old
			# detail column is gone); a cat already owned shows none.
			"for_sale": cat.is_for_sale,
		})
	if _trader != null and is_instance_valid(_trader):
		# The trader: "stay" is the seconds left before they leave
		# on their own, "job" is their activity ("Selling" /
		# "Leaving"), and "stock" is the shop the inspector draws.
		# Needs, wallet, HP and thought are real now: the trader
		# uses facilities like a guest, so the People tab and the
		# inspector show them the same way.
		out.append({
			"key": "trader_%d" % _trader.get_instance_id(),
			"kind": "trader",
			"name": _trader.agent_name if not _trader.agent_name.is_empty() else "Trader",
			"detail": "Trader",
			"trait": "",
			"faction": "",
			"faction_id": -1,
			"hp": int(_trader.health),
			"max_hp": 100,
			"sat": -1,
			"sat_ledger": {},
			"sat_recent": [],
			"rest": int(_trader.rest),
			"hunger": int(_trader.hunger),
			"rec": int(_trader.recreation),
			"wallet": int(_trader.credits),
			"spent": int(_trader.spent),
			"stay": int(_trader_stay_timer),
			"job": "",
			"last_job": "",
			"thought": _trader.activity_text(),
			"agent_id": _trader.agent_id(),
			"relationships": Agent.relationships_for(_trader.agent_id(), opinion_names) if include_social else [],
			"social_log": Agent.social_log_for(_trader.agent_id(), opinion_names) if include_social else [],
			"powered": true,
			"stock": _trader_stock_display(),
			"fuel_offer": trader_fuel_offer(),
			"fuel_chart": get_fuel_chart(),
		})
	return out

## UI seam: button forwards. Tool selection works while paused —
## the view is PROCESS_MODE_ALWAYS, so picking a tool (or a
## Building-tab button) while paused just changes the tool.
## Inspector seam: which agent the character menu shows. The key is
## a get_people() key ("guest_12"), so the UI reads the record the
## same way the People rows do, and a stale key (the agent left or
## died) clears itself the next time it is read.
## Inspector seam: one character menu per open inspector. Main
## owns the open set (_inspector_uis, agent key -> scene instance,
## in open order); each inspector instance reads its own agent's
## get_people() record, and closes itself when that agent has
## left or died. Later inspectors cascade down-left from the
## first, so they do not stack exactly on top of each other.
func is_selected(key: String) -> bool:
	return _inspector_uis.has(key)
func select_person(key: String) -> void:
	if _inspector_uis.has(key):
		# One window per actor: raise the open one to the front
		# instead of opening a second, and treat it as the most
		# recent (so Escape closes it). The panel keeps its place
		# on screen — only its draw order changes.
		var open_inst: CanvasLayer = _inspector_uis[key]
		_inspector_uis.erase(key)
		_inspector_uis[key] = open_inst
		move_child(open_inst, get_child_count() - 1)
		return
	var scene := load("res://src/ui/inspector_ui.tscn") as PackedScene
	var inst: CanvasLayer = scene.instantiate()
	add_child(inst)
	inst.bind(self, key, _inspector_uis.size())
	_inspector_uis[key] = inst
## Trader alert left-click (Matt, 2026-12-29): open (or raise)
## the trader's inspector with the Shop tab showing — the third
## tab is Shop for the trader kind (inspector_ui _apply_tabs).
func open_trader_inspector() -> void:
	if _trader == null or not is_instance_valid(_trader):
		return
	var key := "trader_%d" % _trader.get_instance_id()
	select_person(key)
	var inst: CanvasLayer = _inspector_uis.get(key)
	if inst != null and inst.has_method("show_tab"):
		inst.show_tab("third")
func deselect_person(key: String) -> void:
	if not _inspector_uis.has(key):
		return
	var inst: CanvasLayer = _inspector_uis[key]
	_inspector_uis.erase(key)
	inst.queue_free()
func close_latest_selection() -> void:
	if _inspector_uis.is_empty():
		return
	var keys: Array = _inspector_uis.keys()
	deselect_person(String(keys[keys.size() - 1]))
func get_person(key: String) -> Dictionary:
	for p in get_people():
		var d: Dictionary = p
		if String(d["key"]) == key:
			# Social data for this agent only: one scan of the
			# opinion keys, not one per agent aboard.
			var kind := String(d["kind"])
			if (kind == "guest" or kind == "staff" or kind == "trader") and not bool(d.get("for_sale", false)):
				var opinion_names := {}
				for guest in _guests:
					if is_instance_valid(guest):
						opinion_names[guest.agent_id()] = guest.agent_name
				for member in _staff:
					if is_instance_valid(member) and not member.is_bot and not member.is_for_sale:
						opinion_names[member.agent_id()] = member.agent_name
				if _trader != null and is_instance_valid(_trader):
					opinion_names[_trader.agent_id()] = _trader.agent_name
				var aid := int(d["agent_id"])
				d["relationships"] = Agent.relationships_for(aid, opinion_names)
				d["social_log"] = Agent.social_log_for(aid, opinion_names)
			return d
	return {}


## Light inspector seam: the inspector key for a light is
## "light:x,y" (its anchor cell), and the record is the same
## shape as get_person's (kind, name, colour, intensity, on), so
## the inspector can show it. Empty when there is no light
## machine on that cell (erased since the inspector opened).
## Covers the wall light and the lamp, which share the light
## model; the name comes from the machine, so the inspector
## header reads "Wall Light" or "Lamp" as appropriate.
func _light_key(anchor: Vector2i) -> String:
	return "light:%d,%d" % [anchor.x, anchor.y]

func select_light(anchor: Vector2i, wall: bool = false) -> void:
	select_person(("walllight:%d,%d" % [anchor.x, anchor.y]) if wall else _light_key(anchor))

func get_light(anchor: Vector2i, wall: bool = false) -> Dictionary:
	if wall:
		if not _grid.has_wall_light(anchor):
			return {}
		return {"kind": "light", "name": "Wall Light", "color": _grid.wall_light_color(anchor), "intensity": _grid.wall_light_intensity(anchor), "on": _grid.wall_light_on(anchor)}
	if not _grid.has_lamp(anchor):
		return {}
	return {
		"kind": "light",
		"name": "Lamp",
		"color": _grid.light_color(anchor),
		"intensity": _grid.light_intensity(anchor),
		"on": _grid.lamp_on(anchor),
	}

func set_light_color(anchor: Vector2i, color: Color, wall: bool = false) -> void:
	if wall:
		_grid.set_wall_light_color(anchor, color)
	else:
		_grid.set_light_color(anchor, color)
	_view.request_redraw()

func set_light_intensity(anchor: Vector2i, value: float, wall: bool = false) -> void:
	if wall:
		_grid.set_wall_light_intensity(anchor, value)
	else:
		_grid.set_light_intensity(anchor, value)
	_view.request_redraw()

func toggle_light(anchor: Vector2i, wall: bool = false) -> void:
	if wall:
		_grid.toggle_wall_light(anchor)
	elif _grid.has_lamp(anchor):
		_grid.toggle_lamp(anchor)
	_view.request_redraw()


## Fuel tank inspector seam: key "fuel:x,y" (anchor cell),
## like lights. A tank shows stock against station capacity
## and blended cost. The pump has no inspector (Matt,
## 2026-12-16). Empty when the machine is gone.
func _fuel_key(anchor: Vector2i) -> String:
	return "fuel:%d,%d" % [anchor.x, anchor.y]

func select_fuel_machine(anchor: Vector2i) -> void:
	select_person(_fuel_key(anchor))

func get_fuel_machine(anchor: Vector2i) -> Dictionary:
	var machine: int = _grid.get_machine(anchor)
	if not StationGrid.is_fuel_tank(machine):
		return {}
	return {
		"kind": "fuel",
		"name": String(StationGrid.Machine.keys()[machine]).capitalize(),
		# Namespaced: bare "stock" is the trader shop Array in the
		# person record, and _refresh_shop reads every inspector
		# kind — an int here crashed it (2026-12-16).
		"fuel_stock": _fuel.stock(),
		"fuel_capacity": _fuel.capacity(),
		"fuel_avg_cost": _fuel.average_cost(),
	}


## Camera follow: double-clicking an agent locks the camera to
## them (see _on_agent_double_clicked). The lock ends when the
## player moves the camera by hand (StationCamera.camera_moved),
## clicks something other than the agent or the agent's inspector
## window (see _on_agent_clicked), or hits Escape — and where an
## action is both a close and an unlock, the unlock wins: Escape
## and empty-space clicks stop the follow first and leave the
## inspector open. Closing the inspector by its X, or toggling it
## from its People row, does NOT unlock: those are inspector
## actions, and the lock is independent of the panel.
## Opening framing (Matt, 2026-12-23): centre the starter station
## in the visible area between the top bar (112px) and the bottom
## panel (280px), not the full canvas, and zoom so the whole
## 10x16 starter fits that area with a margin. Small browser
## windows zoom out instead of clipping the station under the UI.
const TOP_BAR_H := 112.0
const BOTTOM_PANEL_H := 280.0
func _frame_starter_station() -> void:
	var view_size := get_viewport_rect().size
	var visible_h: float = maxf(view_size.y - TOP_BAR_H - BOTTOM_PANEL_H, 120.0)
	var starter_px := Vector2(10, 16) * StationView.TILE_SIZE
	var fit: float = minf(view_size.x * 0.9 / starter_px.x, visible_h * 0.92 / starter_px.y)
	var z: float = clampf(fit, _cam.min_zoom, 1.0)
	_cam.zoom = Vector2(z, z)
	var centre := (Vector2(STARTER_ORIGIN) + Vector2(5, 8)) * StationView.TILE_SIZE
	# Visible centre sits above canvas centre by half the UI
	# imbalance; shift the camera down by that much (in world px)
	# so the station lands in the middle of what the player sees.
	_cam.position = centre + Vector2(0, (BOTTOM_PANEL_H - TOP_BAR_H) * 0.5 / z)
func _is_following() -> bool:
	return _follow_target != null and is_instance_valid(_follow_target)
## Single writer for the follow lock: the followed agent is the
## only one whose path polyline shows (Matt, 2026-12-20), so
## every lock/unlock/switch goes through here and the old
## target's line hides as the new one's appears. A freed old
## target needs no hiding.
func _set_follow_target(agent) -> void:
	if _follow_target != null and is_instance_valid(_follow_target):
		_follow_target.set_path_visible(false)
	_follow_target = agent
	if _follow_target != null:
		_follow_target.set_path_visible(true)
func _unlock_camera() -> void:
	# The camera stays where it is; the player takes over from there.
	_set_follow_target(null)
func _update_camera_follow() -> void:
	if _follow_target == null:
		return
	if not is_instance_valid(_follow_target) or not _follow_target.is_alive():
		# The agent died or left (its node is freed, or it is no
		# longer alive): the lock clears itself. A dead guest's
		# corpse is still a node until pruned, so aliveness is
		# checked too, not just validity.
		_set_follow_target(null)
		return
	_cam.position = _follow_target.global_position
## A left click with no tool selected: an agent opens the
## inspector, a machine or door toggles, a room's floor in
## the ROOMS overlay opens the service-hours panel, empty
## space closes the panel and the most recently opened
## inspector — unless the camera is locked:
## clicking the followed agent keeps the lock (and raises its
## inspector), clicking anything else unlocks first, and on empty
## space the unlock has priority over the close, so the click
## unlocks the camera and leaves the inspector open.
func _on_agent_clicked(cell: Vector2i) -> void:
	var agent = _agent_at(cell)
	if agent != null:
		if agent != _follow_target:
			_unlock_camera()
		select_person(_agent_key_at(cell))
		return
	if _view.try_toggle(cell):
		_unlock_camera()
		# A light also opens its inspector (RGB + intensity),
		# alongside the click that toggled it on or off — wall
		# light and lamp alike.
		if _view.picked_wall_light():
			select_light(cell, true)
		elif _grid.has_lamp(cell):
			select_light(cell)
		elif StationGrid.is_fuel_tank(_grid.get_machine(cell)):
			# Tanks open their inspector; the pump has none
			# (Matt, 2026-12-16) — the toggle above is all.
			select_fuel_machine(_grid.machine_anchor(cell))
		return
	# Room service hours (step 4): in the ROOMS overlay, a
	# click that reaches a room's floor — no agent, no
	# machine or door to toggle — opens the hours panel on
	# that room instead of closing the inspector. Building
	# tools never reach here (the view only emits
	# agent_clicked with no tool selected), and outside the
	# ROOMS overlay the click keeps its old meaning. While
	# following, the unlock still wins and the panel does
	# not open, matching the empty-space rule below.
	if _view.overlay_mode == StationView.Overlay.ROOMS and _rooms.room_at(cell) != null:
		if _is_following():
			_unlock_camera()
			return
		_room_hours_ui.open_room(cell)
		_view.set_selected_room_cell(cell)
		return
	if _is_following():
		_unlock_camera()
		return
	if _room_hours_ui != null:
		_room_hours_ui.close_panel()
	close_latest_selection()
## A double-click with no tool selected: lock the camera to the
## agent on the cell, and open its inspector (or pull it to the
## top if it is already open). The first press of the pair already
## fired _on_agent_clicked, so the inspector is open by the time
## this runs — the select here is the raise. A double-click on a
## machine, a door, or empty space does nothing: the first press
## already toggled or closed, and toggling twice would undo it.
func _on_agent_double_clicked(cell: Vector2i) -> void:
	var agent = _agent_at(cell)
	if agent == null:
		return
	select_person(_agent_key_at(cell))
	_set_follow_target(agent)
## First living agent on a cell, guests first, then staff, raiders,
## rats, cats. Two agents can share a cell while passing through,
## so the order is the tiebreak — the inspector shows the first
## match. Untyped: the five kinds share no base class, so the
## caller gets a Variant and _agent_key_at below resolves the key.
func _agent_at(cell: Vector2i):
	for guest in _guests:
		if not is_instance_valid(guest):
			continue
		if guest.is_alive() and guest.current_cell() == cell:
			return guest
	for member in _staff:
		if not is_instance_valid(member):
			continue
		if member.is_alive() and member.current_cell() == cell:
			return member
	for raider in _raiders:
		if not is_instance_valid(raider):
			continue
		if raider.is_alive() and raider.current_cell() == cell:
			return raider
	for rat in _rats:
		if not is_instance_valid(rat):
			continue
		if rat.is_alive() and rat.current_cell() == cell:
			return rat
	for cat in _cats:
		if not is_instance_valid(cat):
			continue
		if cat.is_alive() and cat.current_cell() == cell:
			return cat
	if _trader != null and is_instance_valid(_trader):
		if _trader.is_alive() and _trader.current_cell() == cell:
			return _trader
	return null
func _agent_key_at(cell: Vector2i) -> String:
	var agent = _agent_at(cell)
	if agent == null:
		return ""
	if agent in _guests:
		return "guest_%d" % agent.get_instance_id()
	if agent in _staff:
		return "staff_%d" % agent.get_instance_id()
	if agent in _raiders:
		return "raider_%d" % agent.get_instance_id()
	if agent in _rats:
		return "rat_%d" % agent.get_instance_id()
	if agent in _cats:
		return "cat_%d" % agent.get_instance_id()
	if agent == _trader:
		return "trader_%d" % agent.get_instance_id()
	return ""
func select_tool(tool: int) -> void:
	_view.set_tool(tool)
func hire_staff() -> void:
	if _paused:
		return
	_hire_staff()
func fire_staff() -> void:
	if _paused:
		return
	_fire_staff()
func fire_staff_by_key(key: String) -> void:
	if _paused:
		return
	_fire_staff_by_key(key)
## Cycle one staff member's priority for a job kind (left-click
## +1, right-click -1), wrapping 0-5. Called from the Schedule tab.
## Unlike hiring and firing, this works while paused: it only
## edits a setting, it does not spawn, remove, or move anyone,
## and it only affects job assignment once the game is running
## again — the same as setting work priorities while paused in
## RimWorld.
func cycle_job_priority(key: String, kind: String, dir: int = 1) -> void:
	for member in _staff:
		if "staff_%d" % member.get_instance_id() == key:
			member.cycle_job_priority(kind, dir)
			return
## The station default priority template, for the Schedule
## tab's station-default row: all eight kinds, a copy.
func get_default_job_priorities() -> Dictionary:
	return _job_priorities.duplicate()
## Cycle one kind in the default template (left-click +1,
## right-click -1), wrapping 0-5. Template only: existing
## staff keep their own values — unlike the shift pattern,
## priorities do not inherit live; the next hire (or adopted
## bot) copies the edited template. Works while paused, like
## cycle_job_priority.
func cycle_default_job_priority(kind: String, dir: int = 1) -> void:
	if kind not in JOB_PRIORITY_KINDS_HUMAN:
		return
	_job_priorities[kind] = (int(_job_priorities.get(kind, 3)) + dir + 6) % 6
	_refresh_hud()
## Back to the starting template (fight 5, fix 4, rest 3).
## Template only, like cycle_default_job_priority.
func reset_default_job_priorities() -> void:
	_job_priorities = DEFAULT_JOB_PRIORITIES.duplicate()
	_refresh_hud()
## Meal tier seam (Matt, 2026-12-15): the People tab reads the
## template label for its "New hires eat:" control and cycles
## per-member tiers by get_people() key. Template only, like
## priorities; both work while paused (settings, not spawns).
func get_default_meal_tier() -> int:
	return _meal_tier_default
func get_default_meal_tier_label() -> String:
	return Staff.MEAL_TIER_LABELS[_meal_tier_default]
func cycle_default_meal_tier() -> void:
	_meal_tier_default = (_meal_tier_default + 1) % 3
	_refresh_hud()
func cycle_meal_tier(key: String) -> void:
	for member in _staff:
		if "staff_%d" % member.get_instance_id() == key:
			if not member.is_bot and not member.is_for_sale:
				member.cycle_meal_tier(1)
				_refresh_hud()
			return
## Schedule seam (phase 3 step 6): the Schedule tab reads the
## station default and one row per crew member, and paints
## back through the setters. Like cycle_job_priority, these
## work while paused — they edit a setting, and behaviour
## follows at the next idle decision once running.
## The station default in force: the player's edited pattern,
## or Skipper's (sleep 0-8, work 8-20, free 20-24) until edited.
func get_staff_schedule_default() -> PackedInt32Array:
	if _staff_schedule_default.size() == Staff.SCHEDULE_HOURS:
		return _staff_schedule_default.duplicate()
	return Staff.default_schedule_values()
## Edit the station default: pushed to every member at once,
## so inheriting members re-shift live and overrides are
## untouched. The bottom UI re-reads on the refresh.
func set_staff_schedule_default(values: PackedInt32Array) -> void:
	_staff_schedule_default = Staff.sanitize_schedule(values)
	for member in _staff:
		member.set_station_schedule(_staff_schedule_default)
	_refresh_hud()
## Back to Skipper's starting pattern.
func reset_staff_schedule_default() -> void:
	set_staff_schedule_default(Staff.default_schedule_values())
## One row per crew member for the Schedule tab, in crew
## order: humans with their effective pattern (override or
## inherited default), bots as always-Work with no override.
## For-sale bots are stock, not crew, and get no row; a member
## walking out keeps their row until they actually leave, and
## a dead member is already out of _staff.
func get_staff_schedule_rows() -> Array:
	var out: Array = []
	for member in _staff:
		if not is_instance_valid(member) or member.is_for_sale:
			continue
		# A bot's row reads all-Work: it has no pattern of its
		# own, whatever default was pushed to it.
		var values: PackedInt32Array = member.effective_schedule()
		if member.is_bot:
			values = PackedInt32Array()
			values.resize(Staff.SCHEDULE_HOURS)
			values.fill(Staff.ScheduleState.WORK)
		out.append({
			"key": "staff_%d" % member.get_instance_id(),
			"name": member.agent_name if not member.agent_name.is_empty() else _staff_label(member),
			"is_bot": member.is_bot,
			"leaving": member.is_leaving(),
			"values": values,
			"has_override": member.has_schedule_override(),
			"state_now": member.schedule_state_now(),
			"state_label": member.schedule_state_label_now(),
			"priorities": member.get_job_priorities(),
		})
	return out
## Paint one member's own pattern (their override). Bots have
## no schedule and refuse; an unknown key is a no-op.
func set_staff_schedule(key: String, values: PackedInt32Array) -> void:
	for member in _staff:
		if "staff_%d" % member.get_instance_id() == key:
			if not member.is_bot and not member.is_for_sale:
				member.set_schedule_override(values)
				_refresh_hud()
			return
## Reset one member to the station default (live inheritance).
func reset_staff_schedule(key: String) -> void:
	for member in _staff:
		if "staff_%d" % member.get_instance_id() == key:
			if not member.is_bot and not member.is_for_sale:
				member.clear_schedule_override()
				_refresh_hud()
			return
func call_shuttle_now() -> void:
	if _paused:
		return
	_call_shuttle()
func toggle_pause() -> void:
	# Same rule as the spacebar: while the menu is open it
	# owns pause, so the speed control's click-to-resume
	# cannot unpause behind it.
	if _menu_open:
		return
	_toggle_pause()
## Pause menu (Matt, 2026-12-16): opening pauses the game,
## closing restores whatever pause state the player had before
## opening, so spacebar pause is never tangled by the menu.
## The overlay itself is built and owned by the top UI.
func open_menu() -> void:
	if _menu_open:
		return
	_menu_open = true
	_menu_was_paused = _paused
	_paused = true
	get_tree().paused = true
	if _ui != null:
		_ui.show_menu()
	_refresh_hud()
func close_menu() -> void:
	if not _menu_open:
		return
	_menu_open = false
	_paused = _menu_was_paused
	get_tree().paused = _paused
	if _ui != null:
		_ui.hide_menu()
	_refresh_hud()
func quit_game() -> void:
	get_tree().quit()
func toggle_auto_arrivals() -> void:
	if _paused:
		return
	_auto_arrivals = not _auto_arrivals
	_arrival_timer = FIRST_ARRIVAL if _auto_arrivals else 0.0
	_refresh_hud()
## Works while paused (Matt, 2026-12-18): top UI stays
## interactable paused, and this only flips a setting —
## the event timer itself stays frozen with the sim.
func toggle_events() -> void:
	_events_enabled = not _events_enabled
	_refresh_hud()


## A staff member used a facility that costs the station money:
## the station pays the staff price (meals and entertainment at
## half the tiered guest price on completion; beds and bunks
## free, Matt 2026-12-14).
## Clamped at 0 in case the player spent the credits on building
## mid-use.
func _on_staff_paid(amount: int, _staff: Staff) -> void:
	_total_staff_spent += _ledger_spend("staff_expenses", amount, true)
	_refresh_hud()


## Economy, owned by Main. StationView calls these when the player
## builds or erases. _try_spend returns false when the player cannot
## afford it, and the view then places nothing.
func _try_spend(amount: int) -> bool:
	if amount <= 0:
		return true
	if _credits < amount:
		return false
	_ledger_spend("construction", amount)
	_refresh_hud()
	return true


func _refund_credits(amount: int) -> void:
	if amount > 0:
		_ledger_refund_construction(amount)
		_refresh_hud()


func _on_build_note(text: String) -> void:
	_log(text)
	_refresh_hud()


## QUESTS_FACTION_REP: death rep (-5 to the guest's faction) and
## quest outcome at the moment of death; corpse pruning, death
## alert and ledger kill count stay in _prune_dead_guests.
func _on_guest_died_quest(guest: Guest) -> void:
	_quests.guest_died({
		"faction": guest.faction,
		"satisfaction": guest.satisfaction,
		"review_weight": guest.review_weight(),
		"quest_id": guest.quest_id,
		"guest_id": guest.guest_id,
	})


func _on_guest_departed(guest: Guest) -> void:
	if not _guests.has(guest):
		return
	_departed_count += 1
	_satisfaction_total += guest.satisfaction
	# Reputation moves toward the departing guest's satisfaction,
	# weighted by how much that guest's review counts: a VIP review
	# moves it 3x as much as a trader's or backpacker's. A happy VIP
	# at satisfaction 86 moves it about +5, an angry VIP at 10 moves
	# it about -6, a happy trader at 86 moves it about +2.
	var old_reputation := _reputation
	_reputation = clampf(_reputation + (guest.satisfaction - 50.0) * 0.05 * guest.review_weight(), 0.0, 100.0)
	_quests.guest_departed({
		"faction": guest.faction,
		"satisfaction": guest.satisfaction,
		"review_weight": guest.review_weight(),
		"quest_id": guest.quest_id,
		"guest_id": guest.guest_id,
		"quest_rep_suppressed": guest.quest_rep_suppressed,
	})
	var rep_delta := int(round(_reputation - old_reputation))
	var rep_sign := "+" if rep_delta >= 0 else ""
	var who := guest.agent_name if not guest.agent_name.is_empty() else "Guest %d" % guest.guest_id
	var line := "%s [%s] %s after %ds (Sat %d)" % [
		who, guest.type_label(), guest.departure_reason(),
		int(guest.time_here_seconds()), int(guest.satisfaction),
	]
	if guest.departure_tip() > 0:
		line += ", tipped %dcr" % guest.departure_tip()
	line += ", Rep %d (%s%d)" % [int(_reputation), rep_sign, rep_delta]
	_log(line)
	_drop_guest_fight_jobs(guest)
	_guests.erase(guest)
	_release_name(guest.agent_name)
	guest.release_all_claims()
	guest.queue_free()
	_refresh_hud()


## First free floor tile in any airlock room, for hiring staff.
## Staff wear suits, so the tile does not need air, and no shuttle
## needs to be docked. A machine tile does not count.
func _find_airlock_cell() -> Vector2i:
	for room in _rooms.airlock_rooms():
		for c in room.cells:
			if _grid.get_machine(c) != StationGrid.Machine.NONE:
				continue
			if not _reservations.is_tile_free(c, -1):
				continue
			return c
	return Vector2i(-1, -1)


func _refresh_hud() -> void:
	# The designed UI owns every label now (top bar + bottom tabs),
	# so refreshing the HUD just means refreshing it. All the old
	# call sites stay: they now update the UI immediately instead
	# of waiting for its 0.25s timer.
	if _ui != null:
		_ui.refresh()
	if _bottom_ui != null:
		_bottom_ui.refresh()
	# keys() is a snapshot, so an inspector closing itself mid
	# refresh (its agent left or died) is safe here.
	for key in _inspector_uis.keys():
		var inst: CanvasLayer = _inspector_uis[key]
		inst.refresh()


func _arrival_status_line() -> String:
	if not _auto_arrivals:
		return "Shuttle schedule: OFF\n"
	if _available_purposes().is_empty():
		return "Shuttle schedule: ON - no services open, no arrivals\n"
	return "Shuttle schedule: ON - next shuttle in %ds\n" % int(maxf(0.0, _arrival_timer))
