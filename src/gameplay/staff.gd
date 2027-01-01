class_name Staff
extends Agent
## A staff member: hired help that works the job queue Main builds
## from the grid (repair worn facilities, clean mess). One staff
## member, one job at a time: walk to the job cell, work on it for a
## few seconds, then go idle until Main assigns the next job.
##
## Staff wear light EVA suits, so unlike guests they can walk
## through vacuum and work in depressurised rooms: their pathfinding
## ignores air entirely, and they never flee or take vacuum damage.
## That is a deliberate simplification, it keeps staff from needing
## the whole air / health / fleeing system guests have, and it makes
## them useful exactly where guests cannot go.
##
## Heavy EVA suits (step 2, Matt ratified 2026-12-15) are the rack
## rigs for going OUTSIDE: a job dict marked "eva": true (Main /
## step 3 decides which jobs those are — external classification
## and queue rules are not here) sends an unsuited human to a
## spacesuit rack first: claim the rack and a tile beside it, walk
## there, timed suit-up (SUIT_UP_TIME, suit taken from Main's pool
## at the start), then walk to the job through the external staff
## door and along the border ring / scaffolding (StationGrid
## is_border_ring / is_scaffold) at half speed in the suited
## sprite. Suited nav adds the ring, scaffolding and external
## staff doors to the usual staff walkable set; unsuited, an
## external staff door is solid (the interlock) and space is never
## walkable. When a suited member stands idle with no EVA job for
## EVA_IDLE_GRACE seconds they go and unsuit at any reachable rack
## (EVA-airlock racks preferred, but a rack whose room no longer
## labels EVA still counts — stranding someone over a label would
## be a soft-lock); a critical need, a sleep block or quitting
## skips the grace. De-suiting outranks priority-3-and-below
## non-EVA jobs (Matt, 2026-12-15, DESUIT_PRIORITY): suited
## members batch external work and never unsuit between external
## jobs, but with no external job remaining they come out of the
## rig before ordinary work — priority 4+ may still take them
## suited, and fight/fix preemption may cancel the walk to the
## rack. A critical need mid-EVA-job aborts the job at
## once and sends them in to unsuit and meet it, when the need
## can actually be met; an unmeetable one (low HP, no medbay)
## holds the abort on the EVA_CRITICAL_RECHECK cadence instead
## of blocking EVA forever. Anything less
## (including a sleep block starting) finishes the current job
## first, like every other block transition. If no rack is
## reachable they wait where they are, thought "Stranded — no EVA
## airlock", retrying every STRANDED_RETRY seconds — no silent
## death, and an EVA job can still be assigned to them meanwhile.
## Bots never suit: an "eva" job is refused for bots and for-sale
## stock in assign_job itself. Every suit exit returns or loses
## the suit exactly once through _release_suit (unsuit and indoor
## death return it; outdoor death and leaving still suited lose
## it — proposal-flag, Matt has not ruled).
##
## Staff are hired and fired by Main ([H] hire, [F] fire) and paid
## wages by Main (wages run through sleep and free blocks too: a
## shift pattern is not a pay cut). A staff member Main cannot pay
## quits and walks to an airlock to leave, like a departing guest.
##
## Shifts (phase 3 step 6, 2026-12-14): every human staff member
## has a 24-hour schedule of Sleep / Work / Free blocks, painted
## in the bottom UI's Schedule tab. The station default (Skipper's
## pattern: sleep 0-8, work 8-20, free 20-24) is owned by Main and
## pushed here; a member with no override inherits it LIVE, so
## editing the default re-shifts every inheriting member at once
## and leaves overrides untouched. Painting a member's row sets
## their override; Reset clears it back to live inheritance. New
## hires (and the starter) inherit. Behaviour by block, decided
## at the next idle moment — a job or facility use already under
## way when a block starts finishes first, so nobody drops a
## repair half-done or wakes mid-meal:
## - Sleep: unavailable for every job below priority 5 (see
##   SCHEDULE_TRUMP_PRIORITY: a job at priority 5 FOR THAT
##   MEMBER — a fight at the defaults — wakes them, Matt
##   2026-12-15; stagger night cover still matters for
##   everything else). They seek a crew bunk (staff room
##   first, then a guest bed) and sleep the whole block in
##   it, fill-to-full at the bed rate, staying in bed at
##   full rest until the block ends. A critical need also
##   wakes them early: hunger below CRITICAL_NEED or health
##   below the treatment threshold — they eat / get treated,
##   then go back to bed, exactly as after a priority-5 job
##   that ends mid-block. Recreation never interrupts sleep.
##   With no bed free they stay off duty and retry, they do
##   not take sub-5 jobs instead.
## - Free: meet needs at the per-need Free thresholds below
##   (hunger 65, recreation 75, rest 20; Matt, 2026-12-16),
##   wash, pet cats — and take no jobs, except a fight (any
##   priority: raiders are the one emergency) and any other
##   kind the player set to priority 5 for them. A sub-5 fix
##   still waits for the shift or a bot.
## - Work: jobs first. A critical need (below CRITICAL_NEED, or
##   hurt) may be met at once; a merely uncomfortable need
##   (below comfort) waits WORK_NEED_WAIT seconds for Main to
##   hand over a job first, and is only met if none came. No
##   hygiene/petting on shift: idle on shift means ready.
## Outside a sleep block a crew bunk is still the fast catnap
## (+25 at 8/s); inside one it is a full night (Agent
## _scheduled_sleep). A staffbot has no schedule: always Work.
##
## A staffbot is a Staff with is_bot set: the same agent, but it has
## no needs (never eats, sleeps, or plays), its skills are all 3 and
## never change, it cannot fight or build, it earns no wage, and it
## draws 2 power — without power it shuts down until power returns.
## Bought from a trader, at most 4 (Matt 2026-12-16).

signal job_done(staff: Staff, job: Dictionary)
signal job_failed(staff: Staff, job: Dictionary)
signal left(staff: Staff)
signal died(staff: Staff)  # a raider killed this staff member (0 HP is dead, like everyone else)
## Emitted when a staff member shoots at a rat: Main draws the
## laser bolt in the view. `to` is the rat on a hit, or a wall point
## in a ~30 degree arc around the rat on a miss. Misses have no
## effect beyond the visual.
signal shot_fired(from_pos: Vector2, to_pos: Vector2)
## Emitted when a staff member uses a facility that costs the
## station money (meals and entertainment at staff prices;
## beds and crew bunks free, Matt 2026-12-14). Main deducts it
## from station credits; the station pays for staff needs, the
## staff member has no wallet of their own.
signal paid(amount: int, staff: Staff)
signal cat_petted
## Emitted once when a zero-need consequence starts (starving,
## collapse, tantrum): Main logs it in Events so the player
## hears about it even off-screen. The thought carries it too.
signal need_warning(staff: Staff, text: String)

## Staff needs, same three as guests, same decay, comfort
## threshold 35 (Matt, 2026-12-14; was 65): rest, hunger,
## recreation. A staff member whose needs are all comfortable
## works jobs; one with a need below comfort goes to fill it
## first, and Main does not assign jobs to staff who are on
## their way to eat, sleep, or play.
## Windows: recreation regained per second per window in the room
## the staff member is standing in, up to WINDOW_FUN_MAX. Same as
## guests (see guest.gd): a view is entertaining, but a facility
## refills at 25/s, so windows are a nice-to-have, not a
## replacement for a rec room.
const COMFORT := 35.0  # above this on every need, the staff member works instead (Matt, 2026-12-14)
## Free-block seek thresholds (Matt, 2026-12-16): off duty is
## not merely "not uncomfortable". Hunger is sought below 65 so
## a kitchen meal (+35) refills to 100 and holds the work-speed
## buff; recreation below 75 so a rec console (+25) does the
## same; rest only below 20, so Free time before a Sleep block
## is spent eating and playing, not napping — only a genuinely
## exhausted member catnaps. Strictly below: exactly 65/75/20
## does not seek. Work keeps COMFORT/critical, Sleep is bed
## regardless; guests and the trader are untouched.
const FREE_HUNGER_THRESHOLD := 65.0
const FREE_RECREATION_THRESHOLD := 75.0
const FREE_REST_THRESHOLD := 20.0
## Shift schedule (phase 3 step 6): one state per hour, in
## timetable paint order — a left press cycles Sleep -> Work ->
## Free, and the Schedule tab's right-drag erase paints Work.
enum ScheduleState { SLEEP, WORK, FREE }
const SCHEDULE_LABELS: Array[String] = ["Sleep", "Work", "Free"]
const SCHEDULE_HOURS := 24
## Skipper's station default pattern (flagged for Matt): sleep
## 0-8, work 8-20, free 20-24. Day 1 starts at 8am, so the
## starter and day-1 hires are on shift at once and first sleep
## at midnight. An 8-hour sleep block at the bed rate fills
## rest from ~35 to full in ~144s (5.8 game hours); the sleeper
## then stays in bed at full rest for the rest of the block
## (see _tick_using), so the block, not the fill, sets the
## night's length — Matt's 6-8 hour staff sleep, staggerable.
const DEFAULT_SLEEP_END := 8  # sleep is [0, 8)
const DEFAULT_WORK_END := 20  # work is [8, 20), free is [20, 24)
## A need below this is critical: it may interrupt a work block
## at once (jobs otherwise come first) and wake a sleeper to
## eat. 15 is the guests' low-need satisfaction-drain threshold,
## reused so "critical" means the same thing station-wide.
const CRITICAL_NEED := 15.0
## A scheduled-sleep bed claimed as the fallback while hunger is
## critical or health needs treatment (try_meet_need tried food /
## treatment first and neither could be claimed) is held this
## long before the critical wake/abandon checks re-fire, so the
## member actually walks to the bunk and sleeps instead of
## abandoning and re-claiming it every frame without moving
## (Matt playtest 2026-12-16). After the recheck the wake fires,
## idle retries food/treatment, and falls back again if still
## unmeetable.
const SLEEP_CRITICAL_RECHECK := 10.0
## The EVA twin of SLEEP_CRITICAL_RECHECK (Matt playtest
## 2026-12-16): a critical need aborts an EVA job only when the
## need can actually be met — a claimable medical bed, meal,
## bed or entertainment facility. Low HP with no medbay aboard
## aborted every EVA assignment the frame after Main handed it
## over, forever, while interior jobs (no abort check) worked
## fine: the member never suited up. When nothing critical is
## meetable the abort is suppressed for this long, then
## re-probed, so a medbay built or stocked mid-EVA still pulls
## them in within the recheck window instead of never.
const EVA_CRITICAL_RECHECK := 10.0
## On shift with a need below comfort but not critical, wait
## this long idle for Main to assign a job before going to meet
## the need. Main re-derives and assigns jobs every 2s, so 2.5s
## guarantees at least one assignment pass had its chance: jobs
## first, needs only when there is genuinely no job for them.
const WORK_NEED_WAIT := 2.5
## Facility-score bonus for a crew bunk when seeking scheduled
## sleep, so a bunk beats a guest bed even when both sit in a
## staff room (the staff-rooms-first pass already puts any
## staff-room rest ahead of a public guest bed).
const SCHEDULE_BUNK_BONUS := 20.0
## Priority 5 trumps the schedule (Matt, 2026-12-15): a job
## whose priority FOR THAT MEMBER is 5 — fight at the defaults,
## or any kind the player raised to 5 — is taken in Sleep and
## Free blocks alike, waking a sleeper out of bed and pulling
## a free member out of a facility use (see can_take_job and
## interrupt_for_priority_job). Priority 4 and below respect
## the block, priority 0 never takes the job at all. Bots are
## always Work, so the trump never applies to them.
const SCHEDULE_TRUMP_PRIORITY := 5
## Need work-speed curve (Matt, 2026-12-15): job time scales by
## the LOWEST of rest/hunger/recreation, stacking multiplicatively
## with skill and trait in _work_time. Well-kept crew work faster,
## neglected crew drag: >=80: 0.85x, 65-80: 0.92x, 35-65: 1.0x
## (35 is COMFORT), 15-35: 1.25x, below 15 (CRITICAL_NEED): 1.6x.
## Evaluated when work starts (_start_working sets _work_timer
## from _work_time), like the skill/trait multipliers — a need
## crossing a band mid-job does not retime the job. Movement and
## combat are untouched: hunt/fight never pass through _work_time.
## Bots have no needs and always read 1.0.
const NEED_MULT_WELL := 0.85
const NEED_MULT_GOOD := 0.92
const NEED_MULT_BASE := 1.0
const NEED_MULT_LOW := 1.25
const NEED_MULT_CRITICAL := 1.6
const NEED_BAND_WELL := 80.0
const NEED_BAND_GOOD := 65.0
## Zero-need consequences (Matt, 2026-12-15), staff only:
## - Hunger 0 starves: STARVATION_DPS drains health, 100 HP over
##   600s (one full day) from full; a medical bed heals ~16x
##   faster, so it is a deadline, not a death sentence.
## - Rest 0 collapses them asleep on the floor where they stand,
##   refilling at the bed rate to COLLAPSE_REST_FLOOR (COMFORT)
##   before waking — about 78s vulnerable, claims released.
## - Recreation 0 is a tantrum (Matt, 2026-12-15): TANTRUM_TIME
##   seconds refusing every job — priority-5 fight included,
##   they are not listening — and breaking machines: path to
##   the nearest breakable machine, TANTRUM_SMASH_TIME seconds
##   smashing, break_machine (the raider path: wear to limit,
##   unusable until repaired, repair job re-derived by Main).
##   Any machine with a worn state is fair game, life support
##   and generator included (raider precedent); structural
##   tiles are never targets, and decor/chairs/toilets/showers/
##   fridge/suit rack have no worn state to break. No breakable
##   machine reachable: they wander the room instead. After,
##   recreation is floored at TANTRUM_REC_FLOOR (COMFORT) so it
##   cannot retrigger at once.
const STARVATION_DPS := 100.0 / 600.0  # ~0.167 HP/s
const COLLAPSE_REST_FLOOR := 35.0
const TANTRUM_TIME := 30.0
const TANTRUM_REC_FLOOR := 35.0
const TANTRUM_SMASH_TIME := 2.0  # seconds smashing one machine before it breaks (raiders take 5s; a tantrum is faster and closer to home)
## Preferred meal tier (Matt, 2026-12-15): staff used to eat the
## cheapest meal in stock, which starves the work-speed buff —
## a vending meal (+20) cannot hold the 65+ band, a kitchen meal
## (+35) holds it exactly. The player sets a preferred tier per
## member on the People tab (station template for new hires in
## Main); staff eat that tier when in stock, fall back to cheaper
## tiers, and never eat above it. Default VENDING preserves the
## old cheapest-first economy. Drinks stay cheapest-first.
enum MealTier { VENDING, KITCHEN, GOURMET }
const MEAL_TIER_LABELS: Array[String] = ["Vending", "Kitchen", "Gourmet"]
## Staff prices are half the tiered guest price: beds and crew
## bunks free (Matt, 2026-12-14), meals half of the dining
## price, entertainment half of the game price. The base prices
## must match guest.gd's PRICE_* consts; the tier multiplier
## comes from RoomMap.
const STAFF_PRICE_BED := 0  # every bed kind: single, double, crew bunk
const STAFF_BASE_DINING := 15
const STAFF_BASE_HOLOVISION := 30
const STAFF_BASE_SABACC := 20
const STAFF_BASE_HOLO_CHESS := 0  # free: a chess set costs nothing to play
const STAFF_BASE_TELESCOPE := 5
const STAFF_BASE_REC_CONSOLE := 20  # must match guest.gd's PRICE_REC_CONSOLE; staff pay half the tiered guest price, so 10cr at Basic
const STAFF_BASE_MEDICAL := 25  # must match guest.gd's PRICE_MEDICAL_BED; staff pay half the tiered guest price for treatment, like other facilities
const STAFF_BASE_JUKEBOX := 10  # must match guest.gd's PRICE_JUKEBOX; staff pay half the tiered guest price, so 5cr at Basic
## Drink bases (must match guest.gd's PRICE_BEER / PRICE_WINE /
## PRICE_LIQUOR): staff pay half the flat drink price, so 5/10/15cr.
## Drinks are flat, not tier-scaled, so the halving is on the flat
## price, not the tiered one (see _drink_price).
const STAFF_BASE_BEER := 10
const STAFF_BASE_WINE := 20
const STAFF_BASE_LIQUOR := 30
## Staff pay half the tiered guest price for a meal, like they do
## for other facilities. The guest base prices are in guest.gd
## (kitchen 25, vending 10, gourmet 40); the staff price is half the tiered
## guest price, rounded. Beds are free.
const STAFF_GUEST_KITCHEN_MEAL := 25
const STAFF_GUEST_VENDING_MEAL := 10
const STAFF_GUEST_GOURMET_MEAL := 40

const REPAIR_TIME := 5.0  # seconds to repair a worn facility
const CLEAN_TIME := 3.0  # seconds to clean a messy tile
const COOK_TIME := 5.0  # seconds to cook one kitchen meal
const BARTEND_TIME := 5.0  # seconds to bartend one drink, like cooking
const REFILL_TIME := 5.0  # seconds to refill a coffee machine (Matt, 2026-12-26), free, Cook priority/skill
const BUILD_BASE_TIME := 3.0  # seconds of labour before the cost adds time
const BUILD_TIME_PER_CREDIT := 0.1  # a 1cr floor takes ~3s, a 40cr generator ~7s
## Heavy EVA suit timings (step 2, Skipper's numbers): suiting up
## and unsuiting at a rack each take 3s of standing at the rack,
## like a clean job. A suited member idle this long with no EVA
## job assigned goes to unsuit — Main reassigns every 2s, so 5s
## lets a batch of external jobs keep one member suited between
## tiles instead of suit-up/unsuit per tile, without clomping
## around suited indoors for long. A stranded member retries the
## rack search on the same cadence. Suited speed is half, indoors
## included (128 -> 64 px/s); work speed is unchanged, only
## walking is slow in the rig.
const SUIT_UP_TIME := 3.0
const UNSUIT_TIME := 3.0
const EVA_IDLE_GRACE := 5.0
## De-suiting outranks priority 3 and below (Matt, 2026-12-15):
## a suited member with no EVA job pending unsuits before taking
## any non-EVA job whose priority FOR THEM is at or under this —
## at the defaults (fight 5, fix 4, the rest 3) that means they
## come out of the rig before ordinary work, but a fight or a
## hull fix still takes them suited. Enforced in can_take_job,
## so Main's scans and assign_job agree; see there for the
## stranded exception and the walk-to-the-rack interruption.
const DESUIT_PRIORITY := 3
const STRANDED_RETRY := 5.0
const SUITED_SPEED_FACTOR := 0.5

enum State { IDLE, TO_JOB, WORKING, DEPARTING, LEAVING, TO_FACILITY, USING, WANDER, HUNTING, FIGHTING, DEAD, SHUTDOWN, PETTING, TO_SUIT, SUITING, TO_UNSUIT, UNSUITING, COLLAPSED, TANTRUM, BRAWLING, FLOOR_SLEEPING }  # EVA states appended (step 2) so no existing state value shifts; COLLAPSED/TANTRUM appended last (zero-need consequences, Matt, 2026-12-15): COLLAPSED is asleep on the floor after rest hit 0, TANTRUM is breaking machines and refusing jobs after recreation hit 0
## Staff traits: every staff member has one, so hires are distinct.
## Workaholic works 30% faster, Slacker 30% slower, Friendly does
## not drain guest satisfaction while using a facility in a guest's
## room (see Guest._tick_staff_presence).
enum Trait { WORKAHOLIC, FRIENDLY, SLACKER, SLOB, HEALER, BRAWLER, DRUNK }
const TRAIT_NAMES: Array[String] = ["Workaholic", "Friendly", "Slacker", "Slob", "Healer", "Brawler", "Drunk"]
## Single-trait distribution (sheet, Matt 2026-12-17), sums 100.
const TRAIT_WEIGHTS: Array = [[Trait.WORKAHOLIC, 25], [Trait.FRIENDLY, 25], [Trait.SLACKER, 20], [Trait.SLOB, 15], [Trait.HEALER, 5], [Trait.BRAWLER, 5], [Trait.DRUNK, 5]]
const SLOB_MESS_INTERVAL := 30.0
const HEALER_RATE := 1.0
const BRAWLER_DAMAGE := 5.0
const BRAWLER_INTERVAL := 2.0


static func roll_trait() -> int:
	var roll := randi_range(1, 100)
	var acc := 0
	for entry in TRAIT_WEIGHTS:
		acc += int(entry[1])
		if roll <= acc:
			return int(entry[0])
	return Trait.FRIENDLY
const PET_REC := 15.0  # recreation gained from petting a cat (same as a good guest chat)
const CHAT_GOOD_REC := 8.0  # staff recreation from a good proximity chat (Skipper's pick, 2026-12-22: smaller than a guest's +15, staff chat on shift)
const CHAT_BAD_REC := -5.0  # staff recreation from a bad proximity chat (Skipper's pick)
const PET_COOLDOWN := 30.0  # seconds after petting before this staff member pets again
## Staff skills: every staff member has a level in each of six
## domains, rolled 1-5 at hire. 3 is the current task speed; a 5
## works twice as fast, a 1 takes half as long again. Building,
## repair, cooking, and cleaning speed up the matching job; social
## makes a staff member less annoying to guests (see
## Guest._tick_staff_presence); combat is for the rats and raiders
## to come. Using a skill earns experience: ten completed jobs
## raise it by one, up to 5.
enum Skill { SOCIAL, BUILDING, REPAIR, COOKING, CLEANING, COMBAT }
const SKILL_NAMES := { Skill.SOCIAL: "Soc", Skill.BUILDING: "Bld", Skill.REPAIR: "Rep", Skill.COOKING: "Cook", Skill.CLEANING: "Cln", Skill.COMBAT: "Cmb" }
const SKILL_MIN := 1
const SKILL_MAX := 5
const SKILL_BASE := 3  # skill 3 is the current task speed
const SKILL_STEP := 0.25  # each point away from 3 changes job time by 25%
const SKILL_JOBS_PER_LEVEL := 10  # ten completed jobs raise the skill by one; an integer count, not a float, so ten jobs level up exactly (0.1 added ten times is 0.9999999999999999, not 1.0)

var staff_id := -1
var is_bot := false  # a staffbot: no needs, fixed skills, no wages, needs power
var is_for_sale := false  # true while this staffbot is stock in the trader's cargo dock: it stands in the dock, takes no jobs, draws no power, and does not count toward the 4-bot cap
var state: int = State.IDLE
var _powered := true  # false while shut down for lack of power (bots only)


var _skills := {}  # Skill -> int level, 1-5, rolled at hire
var _skill_xp := {}  # Skill -> int, jobs completed toward the next level (0-9)
var _job := {}  # {"kind": "repair" | "clean" | "cook" | "bartend" | "build" | "fix" | "hunt" | "fight", "cell": Vector2i, "gourmet": bool (cook only), "eva": bool (step 2: needs a heavy suit — Main/step 3 marks external work; assign_job suits up first and refuses bots), "eva_safe_spots": Array[Vector2i] (trapping fix 2026-12-15: Main's connectivity guard stand tiles that stay EVA-connected after a solid external build lands; empty = unrestricted)}, or {} when idle
var _job_priorities := {}  # kind String -> int 0-5, this member's own priorities (0 never does the job, 5 trumps all). Copied by Main at hire from the station default template; the player edits them on the Schedule tab. Humans carry all eight kinds; bots carry the five they can do (no fight/build/hunt).
var _station_schedule := PackedInt32Array()  # the station default shift pattern (24 ScheduleState values), pushed by Main at hire and on every default edit; empty means Skipper's pattern (default_schedule_values), the test fallback
var _schedule_override := PackedInt32Array()  # this member's own pattern (24 values), or empty to inherit the station default LIVE: editing the default re-shifts inheriting members and never touches an override. Painting the Schedule-tab row sets it, Reset clears it
var _work_idle_timer := 0.0  # seconds spent idle on shift with a below-comfort (not critical) need, waiting for Main to assign a job before meeting it (WORK_NEED_WAIT)
var _schedule_state_seen := -1  # last schedule state _process saw; a change resets the idle timers so a block transition never inherits a stale wait
var _last_job: String = ""  # label of the most recently completed job ("repair the bed"), "" when none yet; set only on completion, never on a dropped or abandoned job
var _sleep_critical_fallback := 0.0  # seconds left holding a scheduled-sleep fallback bed despite critical hunger/health (SLEEP_CRITICAL_RECHECK); 0 = wake/abandon checks live
var _eva_critical_hold := 0.0  # seconds left suppressing the EVA critical-abort / suited-idle unsuit because the critical need was probed unmeetable (EVA_CRITICAL_RECHECK); 0 = probe again
var _need_retry_timer := 0.0  # seconds until the next try_meet_need after a failed attempt, so an idle staff member with no facility available does not pathfind every frame
var _pet_cat: Cat = null  # the cat this staff member is petting, if any
var _pet_timer := 0.0  # seconds spent in the current pet
var _pet_duration := 4.0  # how long this pet lasts (3-5s, rolled at the start)
var _pet_cooldown := 0.0  # seconds until this staff member can pet again
var _pet_retry_timer := 0.0  # seconds until the next petting try, so an idle staff member does not scan for cats every frame
var _credits_source: Callable  # Main's _staff_credits, for the affordability check; invalid means free (test fallback)
var _game_check: Callable  # Main's _game_would_start_now, for the no-wait rule; invalid means every table counts as joinable (test fallback)
var _work_timer := 0.0
var _depart_timer := 0.0  # seconds spent standing in the airlock, leaving
var _leave_retry_timer := 0.0  # seconds until a failed departure is retried
var _quitting := false  # true once quit() has been called
var _trait: int = Trait.FRIENDLY
var _hunt_rat: Rat = null  # the rat being hunted, while a hunt job is active
var _fight_raider: Raider = null
var _fight_guest: Guest = null
var _slob_timer := SLOB_MESS_INTERVAL
var _healer_timer := 0.0
var _brawl_target = null
var _brawl_timer := 0.0  # the raider being fought, while a fight job is active
var _suited := false  # wearing a heavy EVA suit from a rack (step 2): half speed, suited sprite, border-ring/scaffold/external-door nav. Set when the suit is taken at suit-up start, cleared exactly once by _release_suit. Humans only: bots never suit
var _suit_api := {}  # Main's suit pool callables {"take","return","lose","free"}, handed over in setup; empty in tests, where taking always succeeds and return/lose are no-ops
var _rack_cell := NONE_CELL  # the spacesuit rack claimed for the current suit-up/unsuit trip, NONE_CELL when not on one; the claim itself rides the usual facility+tile claim (_claimed_facility/_claimed_tile)
var _rack_spot := NONE_CELL  # the tile beside _rack_cell this member stands on to suit/unsuit
var _eva_dest := NONE_CELL  # walk destination while TO_SUIT/TO_UNSUIT (the rack spot), so _validate_path re-paths there and not to the job cell in _target_cell
var _suit_timer := 0.0  # seconds left in a timed suit-up/unsuit at the rack
var _eva_idle_timer := 0.0  # seconds spent idle while suited, toward EVA_IDLE_GRACE; reset by any job assignment/completion and by unsuiting
var _stranded := false  # suited with no rack reachable: waiting at the hull (or wherever they stand) and retrying, thought says so; still IDLE, so Main may assign an EVA job meanwhile
var _stranded_retry := 0.0  # seconds until the next rack search while stranded
var _meal_tier: int = MealTier.VENDING  # preferred meal tier (MealTier), set by Main from the station template at hire, edited per member on the People tab; bots carry it unused (no needs, dash in the UI)
var _tantrum_timer := 0.0  # seconds left in a tantrum (State.TANTRUM)
var _tantrum_target := NONE_CELL  # machine anchor being smashed / walked to in a tantrum, NONE_CELL when wandering
var _smash_timer := 0.0  # seconds left smashing _tantrum_target before it breaks
var _starving := false  # hunger is at 0 and health is draining; the Events warning fires once per starvation episode, cleared when hunger rises above 0
var _shoot_timer := 0.0  # seconds until the next shot while HUNTING or FIGHTING
var _repath_timer := 0.0  # seconds until the hunt re-paths to the rat's current cell
var weapon_tier: int = 0  # 0 = stock laser, 1 = Laser Mk II, 2 = Laser Mk III (bought from a trader, station-wide)

## Hunting: a staff member walks to the rat's room and shoots every
## _weapon_interval() seconds. Hit chance is 50% at Combat 3, +/-10pp
## per point (30% at 1, 70% at 5). The stock laser does 8 damage and
## a rat has 8 HP, so one hit still kills.
## Weapon tiers (bought from a trader, station-wide): tier 0 is the
## stock laser; each upgrade raises damage and shortens the interval.
## Main sets weapon_tier on every staff member (and on new hires)
## when a weapon upgrade is bought.
const WEAPON_TIERS: Array = [
	{"damage": 8.0, "interval": 2.0},
	{"damage": 12.0, "interval": 1.75},
	{"damage": 16.0, "interval": 1.5},
]
const HIT_BASE := 0.5
const HIT_PER_LEVEL := 0.1


# --- Agent overrides -------------------------------------------------------
# Agent (agent.gd) owns the shared machinery; these are the points
# where a staff member differs from the base: its id, its yellow
# path colour, and opening staff doors as well as guest doors.

## The id this staff member claims tiles and facilities under.
func agent_id() -> int:
	return staff_id


## Staff draw their path in yellow; guests draw theirs in blue.
func _path_color() -> Color:
	return Color(0.9, 0.8, 0.5, 0.5)


## Staff open staff doors too, which guests never can. The one
## exception is the interlock (EVA step 2): an external staff door
## (space on the other side) opens only for a suited member, so an
## unsuited member standing on one — however they got there — never
## vents the EVA chamber. Suited, it opens and closes behind them
## like any door: the chamber vents to space while they pass, and
## the main room is unaffected while the interior staff door stays
## shut. A regular airlock DOOR still opens unsuited, as always.
func _update_doors_for_cell(cell: Vector2i) -> void:
	# Close any of my doors I am no longer on, open the door I am
	# standing on. Same rule as guests, so air vents the same way.
	_close_my_doors_except(cell)
	if _grid.is_external_staff_door(cell) and not _suited:
		return
	if (_grid.get_tile(cell) == StationGrid.Tile.DOOR or _grid.get_tile(cell) == StationGrid.Tile.STAFF_DOOR) and not _grid.is_door_open(cell):
		_grid.set_door_open(cell, true)
		_doors_opened_by_me[cell] = true


## Close every door this member opened (death, leaving): a suited
## member killed standing in the EVA doorway must not leave the
## chamber venting forever. Same helper guests and the trader have.
func _close_my_doors() -> void:
	_close_my_doors_except(Vector2i(-999, -999))


## Half speed in the heavy rig, everywhere (EVA step 2).
func _move_speed() -> float:
	# Suited (headlamp) and bots (own lights) ignore darkness.
	if _suited:
		return SPEED * SUITED_SPEED_FACTOR * coffee_speed_multiplier()
	if is_bot:
		return SPEED * coffee_speed_multiplier()
	return super._move_speed()


## Staff nav walkability (EVA step 2): the usual staff set (floor,
## doors, staff doors, minus working machines — air ignored, light
## suit), with the external-staff-door interlock unsuited, plus —
## suited only — the border ring and scaffolding in space. Deep
## space is solid even suited. See _staff_walkable for the
## as-if-suited form the job-spot searches use before suit-up.
func _nav_key() -> String:
	return "staff_suited" if _suited else "staff"


func _is_nav_walkable(c: Vector2i) -> bool:
	# Delegates to the one per-class predicate (which delegates to
	# StationGrid.is_staff_walkable), so the all-class refresh of
	# the staff/suited grids matches this member's own nav exactly.
	return Agent.nav_walkable_for(_nav_key(), _grid, _rooms, c)


## Walkability as if this member's suit state were `suited`: the
## predicate _is_nav_walkable applies now, and the one an "eva"
## job's work-spot search applies before the member has suited up
## (the spot may be a border-ring or scaffold tile they cannot
## stand on yet, but will once suited).
func _staff_walkable(c: Vector2i, suited: bool) -> bool:
	# The predicate itself lives on the grid (EVA step 3) so
	# Main's external-job classification reads the same network
	# this nav paths on; see StationGrid.is_staff_walkable.
	return _grid.is_staff_walkable(c, suited)


## Blueprints are scaffolding suited (EVA step 2): placing,
## removing or completing one flips the solidity of its footprint
## and the ring around it. The all-class refresh covers the 3x3
## around every changed cell for every class (suited ring and
## interlock read neighbours); staff also re-validate the current
## path (a scaffold erased under a suited builder's route
## re-paths or abandons cleanly).
func _on_blueprints_changed(cells: Array) -> void:
	_refresh_nav_cells(cells)
	_validate_path()


## Releasing claims also forgets the rack trip: the rack claim
## rides the usual facility+tile claim, so every path that frees
## claims (abandon, death, quit, completion) must clear the rack
## bookkeeping with it, or a stale _rack_cell would make the
## machines-changed handler chase a rack nobody is using.
func _release_all_claims() -> void:
	super._release_all_claims()
	_rack_cell = NONE_CELL
	_rack_spot = NONE_CELL
	_eva_dest = NONE_CELL


## `suit_api` (EVA step 2) is Main's suit pool as callables
## {"take": try_take_suit, "return": return_suit, "lose":
## lose_suit, "free": free_suit_count}; empty means no pool is
## attached (tests), and taking a suit always succeeds.
func setup(station_grid: StationGrid, room_map: RoomMap, reservations: PoiReservations, id: int, credit_source: Callable = Callable(), power_system = null, food_system = null, medical_system = null, bot: bool = false, game_check: Callable = Callable(), suit_api: Dictionary = {}) -> void:
	_grid = station_grid
	_rooms = room_map
	_reservations = reservations
	staff_id = id
	is_bot = bot
	_credits_source = credit_source
	_game_check = game_check
	_suit_api = suit_api
	_power = power_system
	_food = food_system
	_medical = medical_system
	add_to_group("staff")  # guests check this group to see staff using a POI in their room
	_grid.tiles_changed.connect(_on_tiles_changed)
	_grid.door_state_changed.connect(_on_tiles_changed)
	_grid.machines_changed.connect(_on_machines_changed)
	_grid.blueprints_changed.connect(_on_blueprints_changed)
	_rebuild_nav()


## Place the staff member on a cell (world position = tile centre).
## Staff arrive through an airlock room, like guests, and claim the
## floor tile they are standing on.
func spawn_at(cell: Vector2i) -> void:
	_current_cell = cell
	position = _cell_centre(cell)
	reset_physics_interpolation()  # spawn placement: no glide from origin
	_rebuild_nav()
	_claim_tile_only(cell)
	# Staff arrive with all needs full, so a new hire goes straight
	# to work instead of immediately taking a break: a need only
	# sends them off once it has actually decayed below comfort
	# (65), which takes about 40s for hunger, the fastest decay.
	rest = 100.0
	hunger = 100.0
	recreation = 100.0
	# Every staff member has a skill in each of six domains: a
	# human hire rolls 1-5 at hire (3 is the current task speed, 5
	# is twice as fast, 1 takes half as long again), and skills
	# improve with use (see _gain_skill_xp). A staffbot is fixed
	# at 3 in every skill and never changes, and has no trait.
	if is_bot:
		for skill in [Skill.SOCIAL, Skill.BUILDING, Skill.REPAIR, Skill.COOKING, Skill.CLEANING, Skill.COMBAT]:
			_skills[skill] = SKILL_BASE
			_skill_xp[skill] = 0
	else:
		for skill in [Skill.SOCIAL, Skill.BUILDING, Skill.REPAIR, Skill.COOKING, Skill.CLEANING, Skill.COMBAT]:
			_skills[skill] = randi_range(SKILL_MIN, SKILL_MAX)
			_skill_xp[skill] = 0
		# Every staff member has a work trait, picked at random: it
		# makes hires distinct, and a Slacker is a real (if unlucky)
		# hire, one the player can fire.
		_trait = roll_trait()
	state = State.IDLE
	thought = "Ready to work"


## True when this staff member is Friendly: guests do not lose
## satisfaction from them using a facility in their room.
func is_friendly() -> bool:
	return not is_bot and _trait == Trait.FRIENDLY


## Seconds a job takes: Workaholics are 30% faster, Slackers 30%
## slower, Friendly staff work at the normal pace. Repair is 5s,
## cleaning 3s, and cooking 5s at the normal pace. Building takes
## 3s plus 0.1s per credit of the thing being built (a 1cr floor is
## about 3s, a 40cr generator about 7s), so big fixtures take a
## noticeably longer shift.
func _work_time(kind: String, cell: Vector2i = NONE_CELL) -> float:
	var base := CLEAN_TIME
	if kind == "cook":
		base = COOK_TIME
	elif kind == "bartend":
		base = BARTEND_TIME
	elif kind == "refill":
		base = REFILL_TIME
	elif kind == "repair" or kind == "fix":
		base = REPAIR_TIME
	elif kind == "build":
		var cost := 10
		if _grid != null:
			cost = int(_grid.blueprint_at(cell).get("cost", 10))
		base = BUILD_BASE_TIME + float(cost) * BUILD_TIME_PER_CREDIT
	# Skill: the staff member's level in this job's domain scales
	# the time (skill 3 is the current speed, 5 is twice as fast,
	# 1 takes half as long again). Trait: a Workaholic is 30%
	# faster, a Slacker 30% slower. The two stack.
	var time := base
	var skill := _skill_for_job(kind)
	if skill >= 0:
		time *= skill_time_multiplier(skill)
	# Wall clock (Matt, 2026-12-27): jobs in a room with a clock
	# on its north wall run 5% faster, cap one clock counting.
	# Sampled at work start from the job's cell room; bots too.
	time *= _clock_work_multiplier(cell)
	# A staffbot has no trait: it works at the plain skill-3 pace,
	# no Workaholic speed-up, no Slacker slow-down.
	if is_bot:
		return time
	match _trait:
		Trait.WORKAHOLIC:
			time *= 0.7
		Trait.SLACKER:
			time *= 1.3
	# Need curve, stacking with skill and trait (Matt, 2026-12-15),
	# then darkness (Matt, 2026-12-23): work jobs only — _work_time
	# is never called for sleep/eat/entertainment/fight/hunt, and
	# bots returned above (own lights). Sampled at work start,
	# at the worker's cell.
	var dark := 1.0
	if kind in ["repair", "fix", "clean", "cook", "bartend", "build", "refill"]:
		dark = dark_work_multiplier_for(fixture_brightness())
	return time * need_work_multiplier() * dark


const CLOCK_WORK_MULTIPLIER := 0.95  # wall clock room: jobs 5% faster (Matt, 2026-12-27)


## 0.95 when the job cell's room has a wall clock, else 1.0.
func _clock_work_multiplier(cell: Vector2i) -> float:
	if _grid == null or _rooms == null or cell == NONE_CELL:
		return 1.0
	var room := _rooms.room_at(cell)
	if room == null:
		# Job cell on a wall/machine edge: the worker's room.
		room = _rooms.room_at(_current_cell)
	if room == null:
		return 1.0
	return CLOCK_WORK_MULTIPLIER if _grid.clock_serves_cells(room.cells) else 1.0


## The skill a job kind uses, or -1 when the kind has no skill
## (an unknown kind is worked at the base speed).
func _skill_for_job(kind: String) -> int:
	match kind:
		"build":
			return Skill.BUILDING
		"repair":
			return Skill.REPAIR
		"fix":
			return Skill.REPAIR
		"clean":
			return Skill.CLEANING
		"cook":
			return Skill.COOKING
		"bartend":
			return Skill.COOKING
		"refill":
			return Skill.COOKING  # refilling coffee is a cooking job  # bartending is a cooking job: 5s at the production machine, like cooking a meal
		"hunt":
			return Skill.COMBAT
		"fight":
			return Skill.COMBAT
	return -1


## Skilled applicant event: reroll every skill at 3-5 (the
## sheet's "all skills 3+"), xp reset. Called by Main right
## after spawn, before the applicant joins the crew.
func roll_applicant_skills() -> void:
	for skill in [Skill.SOCIAL, Skill.BUILDING, Skill.REPAIR, Skill.COOKING, Skill.CLEANING, Skill.COMBAT]:
		_skills[skill] = randi_range(3, SKILL_MAX)
		_skill_xp[skill] = 0


## This staff member's level in `skill` (1-5, 3 when unset).
func skill_level(skill: int) -> int:
	return int(_skills.get(skill, SKILL_BASE))


## QUESTS_FACTION_REP: quest applicant rewards guarantee skill
## levels on top of the applicant roll.
func set_skill_level(skill: int, level: int) -> void:
	_skills[skill] = clampi(level, SKILL_MIN, SKILL_MAX)


## Time multiplier for a job in `skill`'s domain: skill 3 is the
## current speed (1.0x time), each point above 3 cuts 25% off the
## job time, each point below adds 25%. So a skill 5 works twice as
## fast as a skill 3, and a skill 1 takes half as long again. The
## same multiplier scales the guest satisfaction drain from a staff
## member using a facility in a guest's room (see
## Guest._tick_staff_presence): a socially skilled staff member is
## less annoying, a socially unskilled one more so.
func skill_time_multiplier(skill: int) -> float:
	return 1.0 + float(SKILL_BASE - skill_level(skill)) * SKILL_STEP


## The lowest of the three needs: the one that sets the
## work-speed band, so one neglected need drags the member.
func lowest_need() -> float:
	if coffee_consequences_paused():
		return minf(hunger, recreation)
	return minf(rest, minf(hunger, recreation))


## Job-time multiplier for a lowest-need value (the curve,
## Matt, 2026-12-15). Static so the band edges live in one
## place; need_work_multiplier is the per-member read.
static func need_multiplier_for(lowest: float) -> float:
	if lowest >= NEED_BAND_WELL:
		return NEED_MULT_WELL
	if lowest >= NEED_BAND_GOOD:
		return NEED_MULT_GOOD
	if lowest >= COMFORT:
		return NEED_MULT_BASE
	if lowest >= CRITICAL_NEED:
		return NEED_MULT_LOW
	return NEED_MULT_CRITICAL


## This member's current need work-speed multiplier: 1.0 for a
## bot (no needs), else the curve at their lowest need. Shown
## in the inspector and status line; applied in _work_time.
func need_work_multiplier() -> float:
	if is_bot:
		return 1.0
	return need_multiplier_for(lowest_need())


## Combined job-time multiplier right now (need curve x darkness
## at the current cell), for the inspector. Bots read 1.0.
func combined_work_multiplier() -> float:
	if is_bot:
		return 1.0
	return need_work_multiplier() * dark_work_multiplier_for(fixture_brightness())


## Preferred meal tier (MealTier): Main copies the station
## template at hire; the People tab cycles it per member.
func meal_tier() -> int:
	return _meal_tier


func set_meal_tier(tier: int) -> void:
	_meal_tier = clampi(tier, MealTier.VENDING, MealTier.GOURMET)


func cycle_meal_tier(dir: int = 1) -> void:
	_meal_tier = (_meal_tier + dir + 3) % 3
	status_changed.emit()


func meal_tier_label() -> String:
	return MEAL_TIER_LABELS[_meal_tier]


## Practice: completing a job earns experience in that job's skill.
## Ten jobs raise the skill by one, up to 5. A staff member who
## builds a lot becomes a better builder. Called from _finish_work;
## on a level-up it replaces the "Job done" thought, so the player
## can see the staff member improving. Experience is counted in
## whole jobs, not a float: 0.1 added ten times is 0.9999999999999999,
## not 1.0, so a float counter would need eleven jobs to level up.
func _gain_skill_xp(skill: int) -> void:
	# A staffbot's skills never change: no experience, no level-ups.
	if is_bot:
		return
	if skill < 0:
		return
	var level := skill_level(skill)
	if level >= SKILL_MAX:
		return
	# Renowned Crew Quarters (Matt, 2026-12-18): staff XP gain
	# doubled — two jobs' worth per completed job (bots gain
	# none either way, handled above).
	var gain := 2 if _rooms != null and _rooms.has_renowned("Crew Quarters") else 1
	var xp: int = int(_skill_xp.get(skill, 0)) + gain
	if xp >= SKILL_JOBS_PER_LEVEL:
		_skills[skill] = level + 1
		_skill_xp[skill] = xp - SKILL_JOBS_PER_LEVEL
		thought = "Getting better at %s!" % String(SKILL_NAMES[skill])
	else:
		_skill_xp[skill] = xp


# --- Shift schedule --------------------------------------------------------

## Skipper's station default pattern: sleep [0, DEFAULT_SLEEP_END),
## work [DEFAULT_SLEEP_END, DEFAULT_WORK_END), free the rest.
## Main owns the live station default (the player edits it in
## the Schedule tab) and pushes it to every member; this is the
## starting pattern and the fallback when Main never pushed one.
static func default_schedule_values() -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(SCHEDULE_HOURS)
	for hour in SCHEDULE_HOURS:
		if hour < DEFAULT_SLEEP_END:
			out[hour] = ScheduleState.SLEEP
		elif hour < DEFAULT_WORK_END:
			out[hour] = ScheduleState.WORK
		else:
			out[hour] = ScheduleState.FREE
	return out


## Clamp any values into a 24-hour pattern: missing hours are
## Work (the safe default — an unpainted hour never silently
## takes a member off shift), out-of-range states clamp.
static func sanitize_schedule(values: PackedInt32Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(SCHEDULE_HOURS)
	for hour in SCHEDULE_HOURS:
		var value: int = values[hour] if hour < values.size() else ScheduleState.WORK
		out[hour] = clampi(value, ScheduleState.SLEEP, ScheduleState.FREE)
	return out


## Main pushes the station default here at hire and on every
## edit of it. An inheriting member (no override) follows it
## live; a member with an override is unaffected.
func set_station_schedule(values: PackedInt32Array) -> void:
	_station_schedule = sanitize_schedule(values)


## Paint this member's own pattern (the Schedule tab). From
## here the station default no longer moves them, until Reset.
func set_schedule_override(values: PackedInt32Array) -> void:
	_schedule_override = sanitize_schedule(values)


## Reset to the station default: clear the override and go
## back to live inheritance.
func clear_schedule_override() -> void:
	_schedule_override = PackedInt32Array()


func has_schedule_override() -> bool:
	return _schedule_override.size() == SCHEDULE_HOURS


## The pattern in force: the override when set, else the
## station default Main pushed, else Skipper's pattern.
func effective_schedule() -> PackedInt32Array:
	if has_schedule_override():
		return _schedule_override.duplicate()
	if _station_schedule.size() == SCHEDULE_HOURS:
		return _station_schedule.duplicate()
	return default_schedule_values()


func schedule_state_at(hour: int) -> int:
	if is_bot:
		return ScheduleState.WORK  # a staffbot has no schedule: always on shift
	var wrapped: int = ((hour % SCHEDULE_HOURS) + SCHEDULE_HOURS) % SCHEDULE_HOURS
	return effective_schedule()[wrapped]


## The block in force now. The hour comes from the RoomMap
## Main pushes its clock into (the same hour guests read for
## service hours), so no setup() signature changed. With no
## RoomMap attached (tests) there is no clock, and the member
## is simply always on shift, as before schedules existed.
func schedule_state_now() -> int:
	if is_bot or _rooms == null:
		return ScheduleState.WORK
	return schedule_state_at(_rooms.current_hour)


func schedule_state_label_now() -> String:
	return SCHEDULE_LABELS[schedule_state_now()]


## True when this member may take a job of `kind` under their
## schedule: Work takes everything, Free takes a fight (raiders
## are the one emergency), Sleep takes nothing — except that a
## job at priority SCHEDULE_TRUMP_PRIORITY (5) for this member
## trumps the block entirely (Matt, 2026-12-15: off-duty staff
## were not fighting raiders even while being shot). A bot is
## always on shift (its kind limits still apply). Priority 0
## never takes the job, in any block. Enforced in assign_job
## itself, not only in Main's scans, so no caller path can hand
## a sleeper a sub-5 job. A job already under way when a block
## starts is NOT dropped for the block: it finishes, and the
## new block applies at the next idle decision (Main's fight/
## fix preemption may still pull them out of it, gated here).
##
## De-suiting priority (Matt, 2026-12-15) lives here too: a
## suited member refuses a non-EVA job at priority
## DESUIT_PRIORITY (3) or below — they unsuit first (grace,
## then the rack), and Main offers the job again once they are
## out of the rig, so there is no suit/unsuit loop: unsuited,
## the gate is gone and the job is taken at full speed. EVA
## jobs are exempt at any priority (batching: suited work keeps
## them suited), and priority 4+ non-EVA jobs may still be
## taken suited. The one exception is a STRANDED member: no
## rack is reachable, so de-suiting is impossible and refusing
## interior work would strand them for nothing — a job whose
## path leads back inside may unstrand them, as before. This
## gate also stops fight/fix preemption pulling a suited member
## off EVA work for a priority-3 fight/fix: they finish, unsuit,
## then take it.
func can_take_job(kind: String, eva: bool = false) -> bool:
	if is_for_sale or _quitting or state == State.DEAD:
		return false
	# Zero-need consequences: a tantrum refuses every job,
	# priority 5 included — refusing is the point. A collapsed
	# member is asleep on the floor and takes nothing except a
	# priority-5 fight, which wakes them (see
	# can_interrupt_for_priority_job); a priority-5 clean does
	# not wake them, the floor sleep runs its course.
	if state == State.TANTRUM:
		return false
	if state == State.COLLAPSED:
		return kind == "fight" and job_priority(kind) >= SCHEDULE_TRUMP_PRIORITY
	# Bots never suit (EVA step 2): an "eva" job needs a human in
	# a heavy rig, whatever the kind. Main/step 3 may pass the
	# flag here to gate its scans; assign_job enforces it too.
	if eva and is_bot:
		return false
	if _suited and not eva and not _stranded and job_priority(kind) <= DESUIT_PRIORITY:
		return false
	if job_priority(kind) == 0:
		return false  # 0 means never, schedule or no schedule
	if is_bot:
		return kind not in ["hunt", "fight", "build"]
	if job_priority(kind) >= SCHEDULE_TRUMP_PRIORITY:
		return true  # priority 5 trumps Sleep and Free alike
	var block := schedule_state_now()
	if block == ScheduleState.WORK:
		return true
	if block == ScheduleState.FREE and kind == "fight":
		return true
	return false


## Idle includes suited idle and stranded idle (EVA step 2): a
## suited member in the grace window, or stranded outside with no
## rack reachable, can still be handed a job — an EVA job keeps
## them suited (or gives the stranded member useful work), and
## assign_job sorts the rest out. The unsuit trip itself is not
## idle, so Main never assigns over it.
func is_idle() -> bool:
	return state == State.IDLE and not _quitting and _job.is_empty()


## Wearing a heavy EVA suit right now (EVA step 2). Main reads it
## for the People record; step 3 reads it to prefer an already
## suited member for external work.
func is_suited() -> bool:
	return _suited


## Walking to a rack to unsuit (de-suit priority, Matt
## 2026-12-15): the one non-idle state Main's fight/fix
## preemption scans may interrupt — a priority 4+ job (or an
## EVA fix, which keeps them suited anyway) cancels the trip in
## assign_job. UNSUITING at the rack is not interruptible: the
## 3s finishes, then they are idle and assignable unsuited.
## Ordinary assignment never interrupts the trip: a priority 4+
## repair/clean/etc. waits the few seconds, then is taken
## unsuited at full walking speed.
func is_unsuiting_trip() -> bool:
	return state == State.TO_UNSUIT


## Suited with no rack reachable, waiting and retrying (EVA
## step 2). The thought reads "Stranded — no EVA airlock".
func is_eva_stranded() -> bool:
	return _stranded


## Seated at a sabacc or holo-chess table still waiting for enough
## players to start the game (the thought reads "Waiting for a
## game..."). Leaving costs nothing — no payment has been made and
## the need has not refilled while waiting — so a priority 4+ job
## may pull this staff member out (see Main._assign_jobs). A game
## that already started is not a wait: it is left alone, and so is
## a staff member using any other facility.
func is_waiting_for_game() -> bool:
	return state == State.USING and not _game_started and (_use_machine == StationGrid.Machine.SABACC or _use_machine == StationGrid.Machine.HOLO_CHESS)


## True when Main may pull this member out of what they are
## doing for a priority-5 job (Matt, 2026-12-15): off duty
## (Sleep or Free block) and not already on a job — in bed,
## using a facility, walking to one, stepping aside, or
## petting a cat. This is the missing half of the old Free
## fight exception: can_take_job always allowed a free member
## to fight, but Main only offered fights to idle members and
## job-holders, and off-duty staff are almost never idle —
## they are using a facility — so they never fought. Work
## members meeting a need are NOT pulled this way (their
## block already allows the job; the use finishes first, as
## before), and neither are job-holders (Main drops their job
## instead) or suit trips (assign_job interrupts TO_UNSUIT
## itself; SUITING/UNSUITING finish their 3s).
func can_interrupt_for_priority_job(kind: String, eva: bool = false) -> bool:
	if is_bot or is_for_sale or _quitting or state == State.DEAD:
		return false
	if not _job.is_empty():
		return false
	if job_priority(kind) < SCHEDULE_TRUMP_PRIORITY:
		return false
	# Collapsed on the floor: only a priority-5 fight wakes them
	# (can_take_job already refused every other kind there), and
	# it wakes them whatever the schedule block — collapse is not
	# a block, so the WORK early-return below must not shield it.
	if state == State.COLLAPSED:
		return kind == "fight" and can_take_job(kind, eva)
	if schedule_state_now() == ScheduleState.WORK:
		return false
	if not can_take_job(kind, eva):
		return false
	return state in [State.USING, State.TO_FACILITY, State.WANDER, State.PETTING, State.FLOOR_SLEEPING, State.BRAWLING]


## Wake / pull this member out of their off-duty activity so
## Main can hand them a priority-5 job: claims released (bed,
## seat, game session — a started game simply loses this
## player, the session plays on without them), use cleared
## with no payment and no wear for the aborted use (like
## give_up_game), scheduled-sleep flag cleared, standing idle
## for assign_job. When the job ends mid-block the idle
## decision sends them back to bed / back to free time, the
## same return path as a critical-need wake. Returns false
## when can_interrupt_for_priority_job says no.
func interrupt_for_priority_job(kind: String, reason: String, eva: bool = false) -> bool:
	if not can_interrupt_for_priority_job(kind, eva):
		return false
	_stop_petting()
	_release_all_claims()
	_use_need = ""
	_scheduled_sleep = false
	_use_machine = StationGrid.Machine.NONE
	_meal_kind = ""
	_drink_kind = ""
	_game_started = false
	_target_cell = NONE_CELL
	_path.clear()
	state = State.IDLE
	thought = reason
	status_changed.emit()
	return true


## Set whether this staffbot is receiving power. Main calls it
## every frame from the power allocation (hire order: the first
## bot hired gets power first). Losing power shuts the bot down:
## it drops its job on the spot and stands still until power
## returns. A human staff member ignores this entirely.
func set_powered(p: bool) -> void:
	if not is_bot or p == _powered:
		return
	_powered = p
	if not p:
		if not _job.is_empty():
			_abandon_job("Power lost — shut down")
		state = State.SHUTDOWN
		thought = "Shut down — no power"
	else:
		state = State.IDLE
		thought = "Power restored"
	status_changed.emit()


func is_leaving() -> bool:
	return _quitting


## A staff member is alive until a raider kills them. 0 HP is dead,
## like everyone else: rats, guests, staff, raiders.
func is_alive() -> bool:
	return state != State.DEAD


## A raider hit this staff member for `amount` HP. Below 90 HP the
## staff member seeks a medical bed under the existing health rules
## (see _needs_care); at 0 HP they die on the spot.
## Renowned Medbay (Matt, 2026-12-18): staff and guests take
## half damage from all sources — take_damage and starvation
## here, vacuum in guest.gd (staff suits ignore air anyway).
## Trader and cats are excluded by not having it.
func _damage_factor() -> float:
	return 0.5 if _rooms != null and _rooms.has_renowned("Medbay") else 1.0


func take_damage(amount: float, cause: String = "Killed by a raider") -> void:
	if state == State.DEAD:
		return
	health -= amount * _damage_factor()
	if health <= 0.0:
		health = 0.0
		_die(cause)
		return
	status_changed.emit()


func _die(cause: String = "Killed by a raider") -> void:
	# Dead: drop the job, release every claim (so a tile or POI
	# this staff member held does not stay claimed forever), and
	# tell Main, which removes the staff member from its list.
	# A corpse is not kept: unlike a guest, a dead staff member is
	# removed at once, so Main does not need a prune pass for them.
	_stop_chat()  # dying ends any chat
	_stop_petting()  # dying ends any pet; the cat goes back to wandering
	_close_my_doors()  # never leave a door (above all the EVA door) venting behind a corpse
	# The suit, exactly once (EVA step 2): died indoors (on a
	# station tile) and the rig is recovered to the pool; died
	# outside (border ring, scaffolding, deep space) and it is
	# lost with them — proposal-flag, Matt has not ruled; only a
	# new rack restores the capacity (Main.lose_suit).
	_release_suit(_grid.get_tile(_current_cell) == StationGrid.Tile.SPACE)
	_stranded = false
	if not _job.is_empty():
		var job := _job
		_job = {}
		_hunt_rat = null
		_fight_raider = null
		_fight_guest = null
		_target_cell = NONE_CELL
		job_failed.emit(self, job)
	_release_all_claims()
	_scheduled_sleep = false
	state = State.DEAD
	thought = cause
	status_changed.emit()
	died.emit(self)


## Accessors Main uses to match jobs to staff: where the staff
## member is, and what kind of job they are working on ("" when
## idle). Where they are heading is Agent.target_cell().
func current_job_kind() -> String:
	if _job.is_empty():
		return ""
	return String(_job["kind"])


## THOUGHT_ACTION_MERGED (Matt, 2026-12-28): one line, thought
## voice + job object ("Building the vending machine"). Alert
## thoughts override the merged activity.
const ALERT_THOUGHT_PREFIXES := ["Build held", "No air", "Help!", "Starving", "Collapsed", "Tantrum", "Shut down", "Stranded", "Fleeing", "Raiders", "Get down", "No way", "Caught", "That hurt", "Good bout"]


func _is_alert_thought() -> bool:
	for prefix in ALERT_THOUGHT_PREFIXES:
		if thought.begins_with(String(prefix)):
			return true
	return false


func _job_activity_label(job: Dictionary) -> String:
	var label := _job_label(job)
	var eva := label.begins_with("EVA ")
	if eva:
		label = label.substr(4)
	var verbs := {"repair": "Repairing", "fix": "Fixing", "cook": "Cooking", "refill": "Refilling", "bartend": "Bartending", "hunt": "Hunting", "fight": "Fighting", "build": "Building", "clean": "Cleaning"}
	var split := label.find(" ")
	var verb := label if split < 0 else label.substr(0, split)
	var rest := "" if split < 0 else label.substr(split)
	var out := String(verbs.get(verb, verb.capitalize())) + rest
	return out + " (EVA)" if eva else out


func activity_text() -> String:
	if _is_alert_thought():
		return thought
	if state == State.WORKING and not _job.is_empty():
		return _job_activity_label(_job)
	if not thought.is_empty():
		return thought
	if not _job.is_empty():
		return "Going to " + _job_label(_job)
	return "Idle"


func status_line() -> String:
	var job_text := activity_text()
	if _suited and not job_text.contains("(EVA)"):
		job_text += " [suited]"
	# A staffbot has no needs and no trait: show power state
	# instead (OFF while shut down for lack of power). A bot's
	# name is its designation ("Unit 1"), not a human name.
	if is_bot:
		var power_text := "" if _powered else " (OFF)"
		var bot_name := agent_name if not agent_name.is_empty() else "Bot %d" % staff_id
		return "%s: HP %d  |  %s%s  |  Skills: %s" % [
			bot_name, int(health), job_text, power_text, _skills_text(),
		]
	# The name leads: "Mara Voss [Workaholic]: ...". When no name
	# was assigned (tests), the old "Staff %d" label stands.
	var who := agent_name if not agent_name.is_empty() else "Staff %d" % staff_id
	return "%s [%s]: Rest %d  Hunger %d  Fun %d  HP %d  Work x%.2f  |  %s  |  Skills: %s" % [
		who, TRAIT_NAMES[_trait], int(rest), int(hunger), int(recreation), int(health), need_work_multiplier(), job_text, _skills_text(),
	]


## Compact skill display for the status line, e.g.
## "Soc3 Bld4 Rep2 Cook3 Cln5 Cmb1".
func _skills_text() -> String:
	var parts: Array[String] = []
	for skill in [Skill.SOCIAL, Skill.BUILDING, Skill.REPAIR, Skill.COOKING, Skill.CLEANING, Skill.COMBAT]:
		parts.append("%s%d" % [String(SKILL_NAMES[skill]), skill_level(skill)])
	return " ".join(parts)




# --- Needs -------------------------------------------------------------------
## Same three needs as guests, same decay, comfort threshold 35.
## Needs tick every frame, including while working, so a staff
## member who works too long gets hungry and has to eat. When idle
## with a need below its block threshold, they go fill it before Main assigns
## them another job: _process checks needs from IDLE, and Main only
## assigns jobs to idle staff, so a hungry staff member is never
## handed a job in the same moment they decide to eat.

func _tick_needs(delta: float) -> void:
	# A staffbot has no needs: nothing decays, nothing is ever
	# below comfort, so it never goes to eat, sleep, or play.
	if is_bot:
		return
	hunger = maxf(0.0, hunger - Agent.hunger_decay_rate(hunger) * delta)
	decay_rest(delta)
	recreation = maxf(0.0, recreation - Agent.fun_decay_rate(recreation) * delta)
	# Windows: a room with a view is entertaining in itself. A staff
	# member standing in a room with windows regains a little
	# recreation, +0.5/s per window up to +2.0/s.
	var room := _rooms.room_at(_current_cell)
	if room != null and room.window_count > 0:
		var boost := minf(float(room.window_count) * WINDOW_FUN_PER_WINDOW, WINDOW_FUN_MAX)
		recreation = minf(100.0, recreation + boost * delta)
	_tick_zero_needs(delta)


## Zero-need consequences (Matt, 2026-12-15), checked after decay
## every frame. Starvation drains health while hunger sits at 0
## (warning once per episode; eating clears it). Rest at 0
## collapses them where they stand — except in a bed already
## refilling rest (scheduled sleep pins rest at full, so a
## sleeper in bed never collapses; a Sleep block with no bed
## free collapses on the floor, wakes at the floor, and the
## idle decision seeks a bed again) and except while leaving
## (a departing member is already gone in every way that
## matters). Recreation at 0 starts a tantrum, unless they
## are collapsed (collapse wins) or already breaking. A suited
## member can collapse/break in the rig: the suit is kept, and
## waking/break-end returns them to suited idle and the unsuit
## grace. Priority 5: a fight wakes a collapsed member (see
## can_take_job), nothing interrupts a tantrum.
func _tick_zero_needs(delta: float) -> void:
	if hunger <= 0.0:
		if not _starving:
			_starving = true
			thought = "Starving!"
			if not is_bot:
				say("Help! Starving!")
			need_warning.emit(self, "is starving")
			status_changed.emit()
		health -= STARVATION_DPS * _damage_factor() * delta
		if health <= 0.0:
			health = 0.0
			_die("Starved")
			return
	elif _starving:
		_starving = false
	if _quitting or state == State.DEAD or state == State.COLLAPSED:
		return
	if rest <= 0.0 and not coffee_consequences_paused() and state != State.FLOOR_SLEEPING and not (state == State.USING and _use_need == "rest"):
		_start_collapse()
		return
	if recreation <= 0.0 and state != State.TANTRUM and not (state == State.USING and _use_need == "recreation" and _game_started):
		_start_tantrum()


## Drop whatever they were doing for a zero-need consequence:
## job abandoned (Main re-derives it), claims released, use
## cleared unpaid/unworn like an interrupt, pet ended.
func _drop_everything_for_consequence() -> void:
	_stop_petting()
	if not _job.is_empty():
		_abandon_job(thought)
	_release_all_claims()
	_use_need = ""
	_scheduled_sleep = false
	_use_machine = StationGrid.Machine.NONE
	_meal_kind = ""
	_drink_kind = ""
	_game_started = false
	_target_cell = NONE_CELL
	_path.clear()


## Rest hit 0: asleep on the floor where they stand. Rest
## refills at the bed rate in _tick_collapsed to
## COLLAPSE_REST_FLOOR; taking damage does not wake them
## (vulnerable), a priority-5 fight does.
func _start_collapse() -> void:
	thought = "Collapsed — exhausted"
	_drop_everything_for_consequence()
	state = State.COLLAPSED
	thought = "Collapsed — exhausted"
	need_warning.emit(self, "collapsed from exhaustion")
	status_changed.emit()


func _tick_collapsed(delta: float) -> void:
	rest = minf(100.0, rest + Agent.BED_SLEEP_REFILL_RATE * delta)
	if rest >= COLLAPSE_REST_FLOOR:
		state = State.IDLE
		_eva_idle_timer = 0.0
		thought = "Woke up on the floor"
		status_changed.emit()


## Recreation hit 0: 30s tantrum — refusing every job and
## breaking machines (Matt, 2026-12-15) — then recreation
## floored at TANTRUM_REC_FLOOR so it cannot immediately
## retrigger. Hunger/rest keep decaying through it, so
## starvation and collapse can still land.
func _start_tantrum() -> void:
	thought = "Tantrum!"
	say("Enough!")
	_drop_everything_for_consequence()
	state = State.TANTRUM
	_tantrum_timer = TANTRUM_TIME
	_tantrum_target = NONE_CELL
	_smash_timer = 0.0
	thought = "Tantrum — refusing work"
	need_warning.emit(self, "is having a tantrum")
	_tantrum_next_target()
	status_changed.emit()


func _tick_tantrum(delta: float) -> void:
	_tantrum_timer -= delta
	if _tantrum_timer <= 0.0:
		recreation = maxf(recreation, TANTRUM_REC_FLOOR)
		_release_all_claims()
		_target_cell = NONE_CELL
		_tantrum_target = NONE_CELL
		_path.clear()
		state = State.IDLE
		_eva_idle_timer = 0.0
		thought = "Snapped out of it"
		status_changed.emit()
		return
	if _tantrum_target == NONE_CELL:
		# Nothing breakable reachable: wander the room.
		if not _path.is_empty():
			_move_along_path(delta)
		return
	# Target gone or already broken (someone repaired/smashed it,
	# or it was erased): pick the next one.
	if _grid.get_machine(_tantrum_target) == StationGrid.Machine.NONE or _grid.is_worn(_tantrum_target):
		_tantrum_next_target()
		return
	if _adjacent_to_machine(_tantrum_target):
		_smash_timer -= delta
		thought = "Tantrum — smashing the %s!" % _machine_label(_grid.get_machine(_tantrum_target))
		if _smash_timer <= 0.0:
			var label := _machine_label(_grid.get_machine(_tantrum_target))
			if _grid.break_machine(_tantrum_target):
				_tantrum_smashed["%d,%d" % [_tantrum_target.x, _tantrum_target.y]] = agent_id()
				need_warning.emit(self, "broke the %s in a tantrum" % label)
			_tantrum_next_target()
		return
	if not _path.is_empty():
		_move_along_path(delta)
	else:
		_tantrum_next_target()


## True when standing on or beside any tile of the machine at
## anchor `cell` — close enough to smash it.
func _adjacent_to_machine(cell: Vector2i) -> bool:
	for c in _grid.machine_footprint_cells(cell):
		if absi(c.x - _current_cell.x) + absi(c.y - _current_cell.y) <= 1:
			return true
	return false


## Pick the nearest breakable machine: a worn state exists
## (wear_limit_for >= 0 — life support and generator included,
## decor/chairs/rack/toilet/shower/fridge excluded), not already
## worn, with a reachable claimable stand tile beside it.
## Nearest by path length; candidates tried in Manhattan order.
## No target: wander the current room instead.
func _tantrum_next_target() -> void:
	_release_all_claims()
	_target_cell = NONE_CELL
	_tantrum_target = NONE_CELL
	_path.clear()
	var anchors: Array = []
	for anchor_v in _grid.machine_anchors():
		var anchor: Vector2i = anchor_v
		var machine := _grid.get_machine(anchor)
		if _grid.wear_limit_for(machine) < 0:
			continue
		if _grid.is_worn(anchor):
			continue
		anchors.append(anchor)
	anchors.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return absi(a.x - _current_cell.x) + absi(a.y - _current_cell.y) < absi(b.x - _current_cell.x) + absi(b.y - _current_cell.y))
	for anchor in anchors:
		if _adjacent_to_machine(anchor):
			_tantrum_target = anchor
			_smash_timer = TANTRUM_SMASH_TIME
			thought = "Tantrum — smashing the %s!" % _machine_label(_grid.get_machine(anchor))
			return
		for c in _grid.machine_footprint_cells(anchor):
			for d in DIRS:
				var stand: Vector2i = c + d
				if _grid.get_tile(stand) != StationGrid.Tile.FLOOR:
					continue
				if _grid.get_machine(stand) != StationGrid.Machine.NONE:
					continue
				var path := _path_to(stand)
				if path.is_empty():
					continue
				if not _claim_tile_only(stand):
					continue
				_tantrum_target = anchor
				_smash_timer = TANTRUM_SMASH_TIME
				_target_cell = stand
				_path = path
				_path_index = 0
				thought = "Tantrum!"
				return
	_break_wander_target()


## Tantrum with nothing breakable reachable: wander the current
## room. Pick from the room's own cells (the valid set first,
## shuffled so legs vary), empty floor only, reachable and
## claimable; arrival in State.TANTRUM picks the next leg.
## No room (suited outside) or no candidate: stay put and hold
## the current tile until the tantrum timer runs out.
func _break_wander_target() -> void:
	_tantrum_target = NONE_CELL
	_target_cell = NONE_CELL
	_path.clear()
	_path_index = 0
	var room := _rooms.room_at(_current_cell)
	if room != null:
		var cells: Array[Vector2i] = room.cells.duplicate()
		cells.shuffle()
		for cell in cells:
			if cell == _current_cell:
				continue
			if _grid.get_tile(cell) != StationGrid.Tile.FLOOR:
				continue
			if _grid.get_machine(cell) != StationGrid.Machine.NONE:
				continue
			var path := _path_to(cell)
			if path.is_empty():
				continue
			if not _claim_tile_only(cell):
				continue
			_target_cell = cell
			_path = path
			_path_index = 0
			thought = "Tantrum — refusing work"
			return
	_claim_tile_only(_current_cell)
	thought = "Tantrum — refusing work"


## True when any need is below the comfort threshold, or health is
## below the treatment threshold. Health is not one of the three
## needs, so it is checked here too: a hurt staff member with
## comfortable needs still calls try_meet_need() (which checks
## health first), instead of standing idle while a medical bed
## sits empty. Nothing reduces staff health yet, but rats and
## raiders will.
func _needs_care() -> bool:
	# A staffbot has no needs and never seeks treatment: a hurt
	# bot keeps working hurt (it cannot heal — there is no bot
	# repair yet), so it never heads for a medical bed.
	if is_bot:
		return false
	if health < HEALTH_SEEK_THRESHOLD:
		return true
	return _needs_by_urgency()[0][1] >= 100.0 - COMFORT


## The Free-block seek threshold for one need (Matt,
## 2026-12-16): hunger 65, recreation 75, rest 20. Unknown
## needs read COMFORT, though callers only pass the three.
func _free_seek_threshold(need_name: String) -> float:
	match need_name:
		"hunger":
			return FREE_HUNGER_THRESHOLD
		"recreation":
			return FREE_RECREATION_THRESHOLD
		"rest":
			return FREE_REST_THRESHOLD
	return COMFORT


## True when a Free-block member should seek a need (or
## treatment): health below the treatment threshold, or any
## need strictly below its Free threshold. This is the Free
## counterpart of _needs_care (Work comfort); bots never seek.
func _free_needs_care() -> bool:
	if is_bot:
		return false
	if health < HEALTH_SEEK_THRESHOLD:
		return true
	return hunger < FREE_HUNGER_THRESHOLD or recreation < FREE_RECREATION_THRESHOLD or rest < FREE_REST_THRESHOLD


## True when need `a` is attempted before need `b` in Free
## time: lowest value first, hunger wins ties (food before
## fun before a nap), recreation before rest on a further tie
## so the order is deterministic.
func _free_need_before(a: String, b: String) -> bool:
	var a_value: float = _need_value(a)
	var b_value: float = _need_value(b)
	if a_value != b_value:
		return a_value < b_value
	if a == "hunger":
		return true
	if b == "hunger":
		return false
	return a == "recreation" and b == "rest"


## The three needs in Free-block attempt order: lowest value
## first, hunger winning ties. Entries are [name, urgency]
## like _needs_by_urgency, so try_meet_need's loop is shared.
func _free_needs_by_priority() -> Array:
	var ordered: Array = [
		["hunger", 100.0 - hunger],
		["recreation", 100.0 - recreation],
		["rest", 100.0 - rest],
	]
	for i in range(1, ordered.size()):
		var j: int = i
		while j > 0 and _free_need_before(String(ordered[j][0]), String(ordered[j - 1][0])):
			var tmp: Array = ordered[j]
			ordered[j] = ordered[j - 1]
			ordered[j - 1] = tmp
			j -= 1
	return ordered


## True when a need is critical (below CRITICAL_NEED) or health
## needs treatment: the only needs that interrupt a work block
## at once, and the only ones that wake a sleeper. A merely
## below-comfort need waits for a gap in the jobs on shift, and
## never interrupts sleep at all.
func _critical_needs_care() -> bool:
	if is_bot:
		return false
	if health < HEALTH_SEEK_THRESHOLD:
		return true
	return rest < CRITICAL_NEED or hunger < CRITICAL_NEED or recreation < CRITICAL_NEED


## True when a facility for `need_name` could be claimed right
## now: the same search try_meet_need runs (usable, unworn,
## stocked, affordable, free seat/slot, reachable), staff rooms
## first, but claiming nothing. This is the probe half of
## try_meet_need's claim, so "meetable" here and "claimed"
## there cannot drift apart.
func _facility_claimable(need_name: String, urgency: float) -> bool:
	var excluded: Array[Vector2i] = []
	for staff_only in [true, false]:
		if not _find_best_facility(need_name, urgency, excluded, staff_only).is_empty():
			return true
	return false


## True when at least one critical dimension can actually be
## met right now: treatment for low health, a meal for
## critical hunger, a bed for critical rest, entertainment for
## critical recreation. The EVA abort and the suited-idle
## unsuit consult this (on the EVA_CRITICAL_RECHECK cadence,
## the probe pathfinds) so an unmeetable critical need — low
## HP, no medbay — never permanently blocks EVA work, while a
## meetable one still aborts at once and sends them in.
func _critical_need_meetable() -> bool:
	if is_bot:
		return false
	if health < HEALTH_SEEK_THRESHOLD and _facility_claimable("health", 100.0 - health):
		return true
	for need_name in ["hunger", "rest", "recreation"]:
		var value := _need_value(String(need_name))
		if value < CRITICAL_NEED and _facility_claimable(String(need_name), 100.0 - value):
			return true
	return false














## Base guest price of one machine kind, before the room-quality
## tier. Staff pay half the tiered guest price, so this is the
## guest base the staff price is halved from. Must match the
## PRICE_* consts in guest.gd.
func _staff_base_price_for_machine(machine: int) -> int:
	match machine:
		StationGrid.Machine.BED, StationGrid.Machine.DOUBLE_BED, StationGrid.Machine.CREW_BUNK:
			return STAFF_PRICE_BED
		StationGrid.Machine.HOLOVISION:
			return STAFF_BASE_HOLOVISION
		StationGrid.Machine.SABACC:
			return STAFF_BASE_SABACC
		StationGrid.Machine.HOLO_CHESS:
			return STAFF_BASE_HOLO_CHESS
		StationGrid.Machine.TELESCOPE:
			return STAFF_BASE_TELESCOPE
		StationGrid.Machine.REC_CONSOLE:
			return STAFF_BASE_REC_CONSOLE
		StationGrid.Machine.BAR:
			return STAFF_BASE_BEER  # the cheapest drink: the bar is usable from 5cr for staff
		StationGrid.Machine.JUKEBOX:
			return STAFF_BASE_JUKEBOX
	return 0


func staff_price_for_cell(cell: Vector2i, need_name: String) -> int:
	# Rest is free for staff in every bed kind: single bed,
	# double bed, and crew bunk all cost the station nothing
	# (Matt, 2026-12-14).
	if need_name == "rest":
		return STAFF_PRICE_BED
	if need_name == "hunger":
		# A meal, not the table: the meal this member would eat
		# here under their preferred tier (Matt, 2026-12-15), at
		# staff prices (half the tiered guest meal price). When
		# that meal is unaffordable the price still reads as the
		# cheapest in-stock meal at or below their tier, so the
		# facility search can reject the table on price. When no
		# food system is attached (tests) it falls back to the
		# old dining price.
		if _food != null:
			var meal := _best_meal_for_cell(cell)
			if not meal.is_empty():
				return int(meal["price"])
			for kind in _meal_kinds_cheapest_first():
				if _meal_in_stock(kind, cell):
					return _staff_meal_price(cell, kind)
	# Drinks are flat, not tier-scaled: the bar costs the cheapest
	# drink halved, whatever the room tier.
	if _grid.get_machine(cell) == StationGrid.Machine.BAR:
		return _drink_price("beer")
	var base := 0
	if need_name == "hunger":
		base = STAFF_BASE_DINING
	elif need_name == "health":
		base = STAFF_BASE_MEDICAL
	else:
		# Recreation: the base price depends on which
		# entertainment machine is at this cell.
		base = _staff_base_price_for_machine(_grid.get_machine(cell))
	var room := _rooms.room_at(cell)
	var mult := 1.0
	if room != null and room.quality_tier >= 0:
		mult = RoomMap.QUALITY_TIER_MULTIPLIERS[room.quality_tier]
	var guest_price := roundi(float(base) * mult)
	return roundi(float(guest_price) / 2.0)


## Staff price of a meal of `meal_kind` at the dining table `cell`:
## half the tiered guest meal price, rounded.
func _staff_meal_price(cell: Vector2i, meal_kind: String) -> int:
	var base := STAFF_GUEST_VENDING_MEAL
	if meal_kind == "kitchen":
		base = STAFF_GUEST_KITCHEN_MEAL
	elif meal_kind == "gourmet":
		base = STAFF_GUEST_GOURMET_MEAL
	var room := _rooms.room_at(cell)
	var mult := 1.0
	if room != null and room.quality_tier >= 0:
		mult = RoomMap.QUALITY_TIER_MULTIPLIERS[room.quality_tier]
	var guest_price := roundi(float(base) * mult)
	return roundi(float(guest_price) / 2.0)


## Staff price of a drink of `drink_kind`: half the flat guest
## drink price, rounded (beer 5, wine 10, liquor 15). Drinks are
## flat, not tier-scaled, so this ignores the room.
func _drink_price(drink_kind: String) -> int:
	match drink_kind:
		"liquor":
			return roundi(float(STAFF_BASE_LIQUOR) / 2.0)
		"wine":
			return roundi(float(STAFF_BASE_WINE) / 2.0)
	return roundi(float(STAFF_BASE_BEER) / 2.0)


## Meal kinds at or below this member's preferred tier, in the
## order they would eat them: preferred first, then cheaper
## fallbacks, never above the tier (Matt, 2026-12-15). A gourmet
## meal only counts at an elegant table, so it is filtered by
## _meal_in_stock, not here.
func _meal_kinds_preferred_first() -> Array[String]:
	match _meal_tier:
		MealTier.GOURMET:
			return ["gourmet", "kitchen", "vending"]
		MealTier.KITCHEN:
			return ["kitchen", "vending"]
	return ["vending"]


## The same kinds cheapest first, for pricing a table whose meal
## is currently unaffordable.
func _meal_kinds_cheapest_first() -> Array[String]:
	var kinds := _meal_kinds_preferred_first()
	kinds.reverse()
	return kinds


func _meal_in_stock(kind: String, cell: Vector2i) -> bool:
	if _food == null:
		return false
	match kind:
		"gourmet":
			return _grid.get_machine(cell) == StationGrid.Machine.ELEGANT_TABLE and _food.gourmet_stock() > 0
		"kitchen":
			return _food.kitchen_stock() > 0
	return _food.vending_stock() > 0


## The meal this staff member would have at the dining table
## `cell`, given the station credits, the meal stock, and their
## preferred meal tier (Matt, 2026-12-15): preferred tier when
## in stock and affordable, else the next cheaper tier, never
## above the tier. At the default Vending tier this is the old
## cheapest-first behaviour exactly, except a kitchen/gourmet
## meal is no longer eaten just because vending ran out — the
## tier is a ceiling as well as a preference, so raising it is
## the player's call. Guests are the opposite: they prefer the
## gourmet meal at an elegant table, and their own
## _best_meal_for_cell is unchanged.
## Returns {} when no meal at or below the tier is available and
## affordable. {"kind": "gourmet" | "kitchen" | "vending", "price": int}.
func _best_meal_for_cell(cell: Vector2i) -> Dictionary:
	var budget := _station_credits()
	if _food == null:
		# Test fallback: the preferred kind, gourmet only at an
		# elegant table.
		var kind := "vending"
		if _meal_tier == MealTier.GOURMET and _grid.get_machine(cell) == StationGrid.Machine.ELEGANT_TABLE:
			kind = "gourmet"
		elif _meal_tier >= MealTier.KITCHEN:
			kind = "kitchen"
		return {"kind": kind, "price": _staff_meal_price(cell, kind)}
	for kind in _meal_kinds_preferred_first():
		if _meal_in_stock(kind, cell):
			var price := _staff_meal_price(cell, kind)
			if price <= budget:
				return {"kind": kind, "price": price}
	return {}


## The best drink this staff member can have at the bar `cell`,
## given the station credits and the drink stock. Staff drink the
## cheapest drink in stock (beer, then wine, then liquor), never the
## most expensive one — the same cheap-first rule as meals. Returns
## {} when no drink at this bar is available and affordable, so the
## bar is skipped entirely. {"kind": "liquor" | "wine" | "beer",
## "price": int}.
func _best_drink_for_cell(cell: Vector2i) -> Dictionary:
	var budget := _station_credits()
	if _food == null:
		return {"kind": "beer", "price": _drink_price("beer")}
	if _food.beer_stock() > 0 and _drink_price("beer") <= budget:
		return {"kind": "beer", "price": _drink_price("beer")}
	if _food.wine_stock() > 0 and _drink_price("wine") <= budget:
		return {"kind": "wine", "price": _drink_price("wine")}
	if _food.liquor_stock() > 0 and _drink_price("liquor") <= budget:
		return {"kind": "liquor", "price": _drink_price("liquor")}
	return {}


func _station_credits() -> int:
	if _credits_source.is_valid():
		return int(_credits_source.call())
	return 999999  # no source (tests): assume affordable


## Work down the needs, most urgent first, and go use the best
## facility for the first need that has a free, affordable,
## reachable one. Returns false when nothing can be used, so the
## staff member stays idle and Main can hand them a job instead of
## leaving them standing around hungry with no bed built.
## Staff rooms are a hard preference, not a score bonus: for each
## need, the search first looks only at staff-room facilities, and
## only when no staff-room facility of that kind is free, affordable
## and reachable does it fall back to public rooms. A staff member
## never uses a guest facility while a staff-room one can meet the
## same need, no matter how much further away it is.
##
## `mode` is the schedule context (phase 3 step 6):
## - "free": Free block — hunger below 65, recreation below
##   75, rest below 20 (Matt, 2026-12-16), lowest need first
##   with hunger winning ties.
## - "comfort": on shift after the WORK_NEED_WAIT grace with
##   no job forthcoming — any need at/below COMFORT.
## - "critical": on shift, jobs first — only a need below
##   CRITICAL_NEED (health always counts, in every mode).
## - "sleep": inside a sleep block — rest is always sought
##   (the block is for sleeping, even at full rest the member
##   lies in bed until it ends), hunger only when critical,
##   recreation never. A rest claim made in this mode is a
##   scheduled sleep: full night in a bunk, whole block in bed.
func try_meet_need(mode: String = "comfort") -> bool:
	# A staffbot has no needs to meet.
	if is_bot:
		return false
	# Nobody eats or sleeps in the heavy rig (EVA step 2): a suited
	# member unsuits first (_tick_idle sends them), then meets the
	# need. Enforced here so no caller path can send a suited
	# member to a bed or table.
	if _suited:
		return false
	if state != State.IDLE or _quitting:
		return false
	# Health outranks every need: a hurt staff member goes to a
	# medical bed before sleeping, eating, or playing. If no
	# medical bed is free, affordable, or stocked, fall through to
	# the normal needs instead of waiting.
	if health < HEALTH_SEEK_THRESHOLD:
		if _try_medical_bed():
			return true
	# Sleep mode orders hunger before rest, not by urgency: a
	# sleeper woken by critical hunger with rest even lower
	# would otherwise re-claim the bed, wake at once on the
	# same hunger, and loop without ever eating. Hunger is
	# attempted first; if no meal can be claimed, rest is the
	# fallback and they sleep hungry rather than stand.
	var ordered: Array = _needs_by_urgency()
	if mode == "free":
		ordered = _free_needs_by_priority()
	elif mode == "sleep":
		var sleep_order: Array = []
		for wanted in ["hunger", "rest", "recreation"]:
			for entry in ordered:
				if String(entry[0]) == wanted:
					sleep_order.append(entry)
		ordered = sleep_order
	for need_entry in ordered:
		var need_name: String = need_entry[0]
		var urgency: float = need_entry[1]
		var value := _need_value(need_name)
		var seek := false
		match mode:
			"free":
				seek = value < _free_seek_threshold(need_name)
			"critical":
				seek = value < CRITICAL_NEED
			"sleep":
				# Rest always (sleep the block), hunger only
				# critical (wake to eat), recreation never.
				seek = need_name == "rest" or (need_name == "hunger" and value < CRITICAL_NEED)
			_:
				seek = urgency >= 100.0 - COMFORT
		if not seek:
			continue
		if _trait == Trait.DRUNK and need_name == "rest":
			_scheduled_sleep = mode == "sleep"
			_use_need = "rest"
			_use_machine = StationGrid.Machine.NONE
			_use_price = 0
			_use_target = 100.0
			_release_all_claims()
			_claim_current_tile()
			clear_coffee_buff()
			state = State.FLOOR_SLEEPING
			thought = "Sleeping on the floor..."
			status_changed.emit()
			return true
		var scheduled_sleep: bool = mode == "sleep" and need_name == "rest"
		var excluded: Array[Vector2i] = []
		for staff_only in [true, false]:
			for attempt in 3:
				var best := _find_best_facility(need_name, urgency, excluded, staff_only, scheduled_sleep)
				if best.is_empty():
					break
				var cell: Vector2i = best["cell"]
				var machine: int = best["machine"]
				# Adjacent-seat machines (sabacc, holo-chess, holovision,
				# dining, telescope, kitchen) claim a shared POI slot plus a
				# specific seat tile; the agent walks to the seat,
				# not onto the POI. On-tile machines claim the POI
				# cell as before. A double bed is used on-tile, but
				# on one half: claim the POI slot (capacity 2) plus
				# the bed tile from _best_bed_tile, not the anchor.
				var seat: Vector2i = best.get("seat", cell)
				var claimed := false
				if StationGrid.uses_footprint_tile(machine):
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
					# The claim carries its schedule context: a
					# rest claim inside a sleep block is a full
					# night (Agent._scheduled_sleep), anything
					# else — catnap, meal, game — is not.
					_scheduled_sleep = scheduled_sleep
					_sleep_critical_fallback = SLEEP_CRITICAL_RECHECK if scheduled_sleep and (hunger < CRITICAL_NEED or health < HEALTH_SEEK_THRESHOLD) else 0.0
					_meal_kind = String(best.get("meal", ""))
					_drink_kind = String(best.get("drink", ""))
					thought = "Going for %s (%s %d)" % [
						_need_label(need_name), need_name, int(_need_value(need_name)),
					]
					if scheduled_sleep:
						thought = "Off to bed (sleep shift)"
					if _rooms.is_staff_room(cell):
						thought += " (staff room)"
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


## Try to go to a medical bed, staff rooms first (the hard
## two-pass rule, like other needs), then public rooms as a
## fallback. Called from try_meet_need() before the needs list,
## because health outranks every need. Returns false when no
## medical bed is free, affordable, or stocked: the caller then
## falls through to the normal needs instead of waiting.
func _try_medical_bed() -> bool:
	var excluded: Array[Vector2i] = []
	for staff_only in [true, false]:
		for attempt in 3:
			var best := _find_best_facility("health", 100.0 - health, excluded, staff_only)
			if best.is_empty():
				break
			var cell: Vector2i = best["cell"]
			var seat: Vector2i = best.get("seat", cell)
			if _claim_facility_and_seat(cell, seat, int(best["machine"])):
				_seat_cell = seat
				_target_cell = cell
				_use_need = "health"
				_scheduled_sleep = false  # treatment is never a scheduled sleep
				_use_machine = best["machine"]
				_meal_kind = ""
				_drink_kind = ""
				thought = "Going for treatment (health %d)" % int(health)
				if _rooms.is_staff_room(cell):
					thought += " (staff room)"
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






func _find_best_facility(need_name: String, urgency: float, excluded: Array[Vector2i] = [], staff_only: bool = false, prefer_bunk: bool = false) -> Dictionary:
	var wants := _machines_for_need(need_name)
	if _trait == Trait.DRUNK and need_name == "recreation":
		wants = [StationGrid.Machine.BAR]
	var best_score := -10000.0
	var best := {}
	for c in _grid.machine_anchors():
		var machine := _grid.get_machine(c)
		if not wants.has(machine):
			continue
		if staff_only and not _rooms.is_staff_room(c):
			continue
		if excluded.has(c):
			continue
		if not _is_machine_usable(c):
			continue
		if _grid.is_worn(c):
			continue
		# Staff never wait for a game: a sabacc or holo-chess table
		# is only worth walking to when the game would start the
		# moment they sit down — a partner already seated, one
		# already on their way to the table, or a sabacc game
		# already playing with a free seat. Otherwise
		# the staff member picks another facility for the need, or
		# stays idle for a job, instead of sitting at an empty
		# table for up to 20s while jobs pile up and guests wait.
		# Guests still wait out the timeout: this gate is
		# staff-only. When no game check is attached (tests),
		# every table counts as joinable.
		if machine == StationGrid.Machine.SABACC or machine == StationGrid.Machine.HOLO_CHESS:
			if _game_check.is_valid():
				var would_start: bool = _game_check.call(c, machine)
				if not would_start:
					continue
		# Staff prices are tiered by room quality too: a Luxury
		# dining room costs the station more than a Basic one, so
		# the affordability check is per facility, not per need.
		# For hunger, the price is the meal: the best meal at this
		# table (kitchen preferred, vending as fallback) that is in
		# stock and affordable. No meal in stock, or none
		# affordable, and this table is not a meal at all.
		var meal_kind := ""
		var drink_kind := ""
		if need_name == "hunger":
			var meal := _best_meal_for_cell(c)
			if meal.is_empty():
				continue
			meal_kind = String(meal["kind"])
		elif need_name == "recreation" and machine == StationGrid.Machine.BAR:
			# The bar's price is the drink: the best drink in
			# stock the station can afford (liquor, then wine,
			# then beer). No drink in stock, or none affordable,
			# and this bar is not recreation at all.
			var drink := _best_drink_for_cell(c)
			if drink.is_empty():
				continue
			drink_kind = String(drink["kind"])
		elif need_name == "health":
			# A medical bed with no supplies in stock is not a
			# treatment: the bed needs a supply to use, the same
			# way a dining table needs a meal. When no medical
			# system is attached (tests) the bed counts as usable.
			if _medical != null and _medical.supplies() <= 0:
				continue
			if staff_price_for_cell(c, need_name) > _station_credits():
				continue
		elif staff_price_for_cell(c, need_name) > _station_credits():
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
			if _reservations != null and not _reservations.is_tile_free(c, staff_id):
				continue
			path = _path_to(c)
			if path.is_empty() and c != _current_cell:
				continue
		if _reservations != null and not _reservations.is_facility_free(c, staff_id, StationGrid.facility_capacity(machine)):
			continue
		var score := urgency - float(path.size()) * DISTANCE_COST
		if _is_dedicated_room(c, machine):
			score += DEDICATED_SCORE_BONUS
		# Scheduled sleep prefers the crew bunk: within the
		# staff-room pass a bunk outscores a guest bed the
		# player put in quarters, and the pass order already
		# keeps any staff-room rest ahead of a public bed.
		if prefer_bunk and machine == StationGrid.Machine.CREW_BUNK:
			score += SCHEDULE_BUNK_BONUS
		if score > best_score:
			best_score = score
			best = {"cell": c, "machine": machine, "path": path, "meal": meal_kind, "drink": drink_kind, "seat": seat}
	return best




func _start_using() -> void:
	_use_paid = false
	# Hygiene: a toilet or shower use. No need refills, no price;
	# the timer runs the use (see _tick_using). The thought names
	# the fixture, since _machine_label has no arm for it.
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
	thought = "Using the %s" % _machine_label(_use_machine)
	if _scheduled_sleep:
		thought = "Sleeping (off duty)"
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
	# in: a tier change mid-use does not change what the station pays.
	# For hunger, the price is the meal, and the meal is taken from
	# the stock now, when the staff member sits down to eat: if
	# another guest or staff member took the last one while this one
	# was walking over, go back to idle and re-decide instead of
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
			_use_need = ""
			_scheduled_sleep = false
			_use_machine = StationGrid.Machine.NONE
			state = State.IDLE
			status_changed.emit()
			return
		_use_price = _staff_meal_price(_target_cell, _meal_kind)
		thought = "Eating a %s meal" % _meal_kind
		_show_serving("meal_" + _meal_kind)
	elif _use_need == "recreation" and _use_machine == StationGrid.Machine.BAR and not _drink_kind.is_empty() and _food != null:
		# A drink is taken from the stock now, when the staff
		# member sits down at the bar: if another agent took the
		# last one while this one was walking over, go back to
		# idle and re-decide instead of drinking thin air. The
		# price is the staff price (half the flat drink price).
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
			_use_need = ""
			_scheduled_sleep = false
			_use_machine = StationGrid.Machine.NONE
			state = State.IDLE
			status_changed.emit()
			return
		_use_price = _drink_price(_drink_kind)
		thought = "Drinking %s" % _drink_kind
		_show_serving("drink_" + _drink_kind)
	elif _use_need == "health" and _medical != null:
		# A medical bed consumes one supply when the staff member
		# lies down, the same way a dining table consumes a meal.
		# If another guest or staff member took the last one while
		# this one was walking over, go back to idle and re-decide
		# instead of being treated with nothing. When no medical
		# system is attached (tests) the bed is used without one.
		if not _medical.take_supply():
			_meal_kind = ""
			_drink_kind = ""
			_release_all_claims()
			_use_need = ""
			_scheduled_sleep = false
			_use_machine = StationGrid.Machine.NONE
			state = State.IDLE
			status_changed.emit()
			return
		_use_price = staff_price_for_cell(_target_cell, "health")
		thought = "Being treated..."
	else:
		_use_price = staff_price_for_cell(_target_cell, _use_need)
	# Staff beds are free (Matt, 2026-12-14), so there is no
	# check-in charge here: the bed-paid-at-check-in rule is for
	# guests and the trader. _use_price is 0 for every rest use.
	# This use restores a fixed amount of its need, not a full
	# refill: the fill comes from the machine/meal/drink, and the
	# use completes when the need reaches the target.
	if _use_need == "rest":
		clear_coffee_buff()  # sleep forgives coffee debt
	_use_fill = _fill_for_use()
	_use_target = minf(100.0, _need_value(_use_need) + _use_fill)
	status_changed.emit()


## A toilet/shower use ran its timer out: the day counter ticks,
## and the staff member steps off and goes idle (Main hands them a
## job, or they meet another need, within a couple of seconds). No
## satisfaction for staff — washing is flavour only — no payment,
## no wear, no mess. Called from _tick_using when _hygiene_timer
## reaches zero.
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
	_scheduled_sleep = false
	_use_machine = StationGrid.Machine.NONE
	# Done with the POI: step off it before going idle, so the
	# toilet / shower is free for the next agent instead of being
	# blocked by this one standing on it.
	if _step_off_poi():
		return
	state = State.IDLE
	status_changed.emit()


func _tick_using(delta: float) -> void:
	if _use_target_gone():
		thought = "It is gone!"
		_release_all_claims()
		_use_need = ""
		_scheduled_sleep = false
		_use_machine = StationGrid.Machine.NONE
		_meal_kind = ""
		_drink_kind = ""
		state = State.IDLE
		status_changed.emit()
		return
	# Hygiene: a timed use, not a need refill. The timer runs down;
	# at zero the use completes (the day counter ticks, and the
	# staff member steps off and goes idle). Aborts above already
	# released the claims without ticking the counter.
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
	# Scheduled sleep runs the whole block, not just to full
	# rest: at full rest the sleeper stays in bed (refill beats
	# decay, so rest stays pinned at 100) until the block ends
	# or the schedule is edited out from under them, then wakes
	# even if a late start left rest short of full. The one
	# early wake is a critical need — hunger below CRITICAL_NEED
	# or health needing treatment — after which the idle
	# decision eats/treats and then sends them back to bed.
	# Without this a sleeper who filled up by 3am would step
	# off, decay, and churn on and off the bunk all block.
	var use_done: bool = _need_value(_use_need) >= _use_target
	if _scheduled_sleep:
		if schedule_state_now() != ScheduleState.SLEEP:
			use_done = true
		elif (hunger < CRITICAL_NEED or health < HEALTH_SEEK_THRESHOLD) and _sleep_critical_fallback <= 0.0:
			use_done = true
		else:
			use_done = false
	if use_done:
		# Payment happens once, charged to the station at staff
		# prices on completion: beds and bunks free (Matt,
		# 2026-12-14), meals and entertainment half the tiered
		# guest price (locked when the use started). Main
		# deducts it on the paid signal.
		var price := _use_price
		if price > 0 and not _use_paid:
			paid.emit(price, self)
			thought = "Paid %dcr for %s" % [price, _need_label(_use_need)]
		else:
			thought = "Feeling better"
		note_shared_service(_target_cell)
		_grid.add_wear(_target_cell)
		if _use_machine == StationGrid.Machine.BASIC_TABLE or _use_machine == StationGrid.Machine.ELEGANT_TABLE or _use_machine == StationGrid.Machine.LARGE_TABLE:
			_leave_mess(false, _target_cell, StationGrid.MessKind.PLATE)
		elif _use_machine == StationGrid.Machine.BAR:
			_leave_mess(false, _target_cell, StationGrid.MessKind.DRINK)
		if _use_machine == StationGrid.Machine.JUKEBOX:
			jukebox_played.emit(_target_cell)
		_release_all_claims()
		_use_need = ""
		_scheduled_sleep = false
		_use_machine = StationGrid.Machine.NONE
		_meal_kind = ""  # the meal is eaten; a later use picks its own meal, if any
		_drink_kind = ""  # the drink is drunk; a later use picks its own drink, if any
		# Done with the POI: step off it before going idle, so the
		# bed / table / game is free for the next guest instead of
		# being blocked by a staff member standing on it.
		if _step_off_poi():
			return
		state = State.IDLE
		status_changed.emit()












## Called by Main when this agent's game session finishes: every
## seated player pays their own locked price and the station is
## charged at staff prices. The need was already refilled while
## playing, so this is payment only. The POI is not worn here:
## Main wears it once per finished game, not once per player. The
## seat is a floor tile with no POI, so there is nothing to step
## off: the agent goes idle here and Main hands them a job (or
## they meet another need) within a couple of seconds.
func finish_game() -> void:
	if state != State.USING:
		return
	_game_started = false
	var price := _use_price
	if price > 0:
		paid.emit(price, self)
		thought = "Paid %dcr for a game" % price
	else:
		thought = "Good game"
	_release_all_claims()
	_use_need = ""
	_scheduled_sleep = false
	_use_machine = StationGrid.Machine.NONE
	_meal_kind = ""
	_drink_kind = ""
	state = State.IDLE
	status_changed.emit()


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
	_use_need = ""
	_scheduled_sleep = false
	_use_machine = StationGrid.Machine.NONE
	_meal_kind = ""
	_drink_kind = ""
	state = State.IDLE
	status_changed.emit()




## Step off the POI onto an adjacent free floor tile with no POI on
## it, then go idle on arrival. Unlike the guest version, no
## breathability check: staff wear suits.
func _step_off_poi() -> bool:
	# Step off when standing on the POI itself (a machine tile,
	# e.g. a bed) or on a seat for the POI just used (a floor tile
	# next to a dining table, game, or telescope). A staff member
	# finishing a meal at a dining table stands on the seat, not
	# the table, so the old machine-only check left them sitting
	# on the seat and blocking it for the next diner.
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
		var path := _path_to(cell)
		if path.is_empty():
			continue
		if not _claim_tile_only(cell):
			continue
		_target_cell = cell
		_path = path
		_path_index = 0
		state = State.WANDER
		thought = "Stepping aside..."
		status_changed.emit()
		return true
	return false


# --- Jobs ------------------------------------------------------------------

## Take a job from Main. Returns false if the staff member is busy,
## cannot claim the job cell, or cannot path to it; Main then leaves
## the job in the queue and tries another staff member later.
## This member's priority for a job kind, 0-5. A kind not in their
## list reads as 0 — a bot has no fight/build/hunt entry, and never
## takes those jobs anyway (see assign_job).
func job_priority(kind: String) -> int:
	if kind == "refill":
		kind = "cook"  # coffee refill rides the Cook priority
	return int(_job_priorities.get(kind, 0))


func get_job_priorities() -> Dictionary:
	return _job_priorities.duplicate()


## Skill levels by short name ("Soc", "Bld", ...), in the same
## order as _skills_text, for the People tab's skill columns.
func get_skills() -> Dictionary:
	var out := {}
	for skill in [Skill.SOCIAL, Skill.BUILDING, Skill.REPAIR, Skill.COOKING, Skill.CLEANING, Skill.COMBAT]:
		out[String(SKILL_NAMES[skill])] = skill_level(skill)
	return out


func set_job_priorities(prio: Dictionary) -> void:
	_job_priorities = prio.duplicate()


## Cycle one priority by dir (+1 left-click, -1 right-click),
## wrapping 0-5. Returns the new value.
func cycle_job_priority(kind: String, dir: int = 1) -> int:
	var v: int = (job_priority(kind) + dir + 6) % 6
	_job_priorities[kind] = v
	return v


func assign_job(job: Dictionary) -> bool:
	# De-suit interruption (Matt, 2026-12-15): Main's fight/fix
	# preemption scans may hand a job to a member walking to the
	# rack to unsuit, when the job outranks de-suiting — an EVA
	# job (stays suited, batching) or a non-EVA job at priority
	# 4+. The rack claim drops, they stand idle suited for the
	# assignment below, and the grace restarts from zero when
	# they next stand idle, so the unsuit is deferred, not lost.
	# UNSUITING at the rack never interrupts (see
	# is_unsuiting_trip).
	if state == State.TO_UNSUIT and _suited and _job.is_empty() and not _quitting:
		var trip_eva: bool = bool(job.get("eva", false))
		if trip_eva or job_priority(String(job["kind"])) > DESUIT_PRIORITY:
			_release_all_claims()
			state = State.IDLE
			_eva_idle_timer = 0.0
			thought = "Unsuit deferred"
	if state != State.IDLE or _quitting or not _job.is_empty():
		return false
	# A staffbot cannot fight or build: no hunt, fight, or build
	# jobs. It repairs, cleans, cooks, and fixes breaks like any
	# other staff member.
	if is_bot and String(job["kind"]) in ["hunt", "fight", "build"]:
		return false
	# A staffbot for sale takes no jobs at all: it is stock in the
	# cargo dock, not crew, until the player buys it.
	if is_for_sale:
		return false
	# The schedule gate lives here, in the owning system, not
	# only in Main's assignment scans: Sleep takes no sub-5
	# job, Free a fight or a priority-5 kind, Work and bots
	# everything their kind limits allow, priority 5 trumps
	# the block, priority 0 never (see can_take_job). A job
	# already under way when a block starts still finishes —
	# this only gates taking a new one.
	# The EVA gate lives here too (step 2): a job marked
	# "eva": true needs a human in a heavy suit, so bots and
	# for-sale stock refuse it whatever the kind, and hunt/fight
	# are never EVA jobs in this step (no suited combat yet —
	# step 3 marks build/fix/repair, and clean/cook/bartend ride
	# the same suit-up path if it ever marks those).
	var eva: bool = bool(job.get("eva", false))
	if eva and (is_bot or is_for_sale or String(job["kind"]) in ["hunt", "fight"]):
		return false
	if not can_take_job(String(job["kind"]), eva):
		return false
	# A hunt job targets a rat, not a tile: the rat moves, so the
	# staff member re-paths as it moves. The staff member does not
	# walk to the rat itself — they shoot from anywhere in the
	# same room, so they take the closest free tile in the rat's
	# room (shortest walk) and claim it, which spreads hunters
	# out instead of stacking them on one tile next to the rat.
	if String(job["kind"]) == "hunt":
		# Fetch untyped first: assigning a freed instance straight
		# into a typed variable errors ("Trying to assign invalid
		# previously freed instance") before is_instance_valid can
		# run. A queued hunt can outlive its rat (Matt, 2026-12-19).
		var rat_ref = job.get("rat")
		if rat_ref == null or not is_instance_valid(rat_ref) or not (rat_ref is Rat):
			return false
		var rat: Rat = rat_ref
		if not rat.is_alive():
			return false
		var rat_room := _rooms.room_at(rat.current_cell())
		if rat_room == null:
			return false
		_job = job
		_hunt_rat = rat
		# Already in the rat's room: fight from where we stand,
		# claiming the tile so no one else is sent here. If the
		# tile is already held by someone else, find a free one.
		if _rooms.room_at(_current_cell) == rat_room:
			if _claim_tile_only(_current_cell):
				_target_cell = _current_cell
				_start_hunting()
				return true
		var dest := _claim_nearest_room_tile(rat_room)
		if dest == NONE_CELL:
			_job = {}
			_hunt_rat = null
			return false
		_target_cell = dest
		if _current_cell == dest:
			_start_hunting()
			return true
		_path = _path_to(dest)
		if _path.is_empty():
			_release_all_claims()
			_job = {}
			_hunt_rat = null
			_target_cell = NONE_CELL
			return false
		_path_index = 0
		state = State.TO_JOB
		thought = "Going to hunt the rat"
		_eva_idle_timer = 0.0
		_stranded = false
		status_changed.emit()
		return true
	# A fight job targets a raider, not a tile: the raider moves
	# and fights back, so the staff member re-paths as it moves.
	# The staff member does not walk to the raider itself — they
	# shoot from anywhere in the same room, so they take the
	# closest free tile in the raider's room (shortest walk) and
	# claim it, which spreads fighters out instead of stacking
	# them on one tile next to the raider.
	if String(job["kind"]) == "fight":
		# Untyped fetch, as in the hunt branch above: a queued
		# fight can outlive its target — a hostile guest who dies
		# is corpse-pruned and freed while fight jobs naming them
		# still sit in Main's queue, and assigning that freed
		# guest into a typed variable is the 2026-12-19 crash
		# (staff.gd assign_job). Only a valid, living target is
		# ever stored in the typed variables.
		var raider_ref = job.get("raider")
		var guest_ref = job.get("guest")
		var raider: Raider = null
		var fight_guest: Guest = null
		var target_cell := NONE_CELL
		if raider_ref != null and is_instance_valid(raider_ref) and raider_ref is Raider and raider_ref.is_alive():
			raider = raider_ref
			target_cell = raider.current_cell()
		elif guest_ref != null and is_instance_valid(guest_ref) and guest_ref is Guest and guest_ref.is_alive() and guest_ref.hostile:
			fight_guest = guest_ref
			target_cell = fight_guest.current_cell()
		else:
			return false
		var raider_room := _rooms.room_at(target_cell)
		if raider_room == null:
			return false
		_job = job
		_fight_raider = raider
		_fight_guest = fight_guest
		# Already in the raider's room: fight from where we stand,
		# claiming the tile so no one else is sent here. If the
		# tile is already held by someone else, find a free one.
		if _rooms.room_at(_current_cell) == raider_room:
			if _claim_tile_only(_current_cell):
				_target_cell = _current_cell
				_start_fighting()
				return true
		var dest := _claim_nearest_room_tile(raider_room)
		if dest == NONE_CELL:
			_job = {}
			_fight_raider = null
			_fight_guest = null
			return false
		_target_cell = dest
		if _current_cell == dest:
			_start_fighting()
			return true
		_path = _path_to(dest)
		if _path.is_empty():
			_release_all_claims()
			_job = {}
			_fight_raider = null
			_fight_guest = null
			_target_cell = NONE_CELL
			return false
		_path_index = 0
		state = State.TO_JOB
		thought = "Going to fight the raider!"
		_eva_idle_timer = 0.0
		_stranded = false
		status_changed.emit()
		return true
	var cell: Vector2i = job["cell"]
	# An EVA job for an unsuited member suits up first (step 2):
	# claim a rack, walk there, timed suit-up, then claim the work
	# spot and go — _finish_suiting runs the same _claim_and_go a
	# suited member runs right here. A suited member, and every
	# non-EVA job, goes straight to _claim_and_go; a suited member
	# on an interior job simply works in the rig at half walking
	# speed and unsuits when idle afterwards.
	if eva and not _suited:
		return _assign_eva_job_needing_suit(job, cell)
	return _claim_and_go(job, cell, _suited or eva)


## Claim the work spot for a tile job and set off (or start work
## on the spot). The tail assign_job always had, factored out so
## _finish_suiting can run it after a suit-up with the job already
## held: on failure every claim is released and _job is cleared,
## and the caller decides what that means (assign_job: refuse,
## job stays queued; after suit-up: abandon, job_failed emitted,
## member stays suited for the grace window). `suited_spots`
## searches work spots with suited walkability — border-ring and
## scaffold tiles count — whether or not the member is suited yet.
func _claim_and_go(job: Dictionary, cell: Vector2i, suited_spots: bool) -> bool:
	# Repair and cooking both work on a machine, but from an
	# adjacent tile, never on the machine itself: a repair stands
	# next to the broken fixture, a cook stands on the best free
	# seat beside the kitchen (a chair next to it, if there is
	# one). The facility is claimed too, so no one else is sent
	# to repair (or use) the same machine meanwhile. Cleaning is
	# just a floor tile, so it claims the tile only. Bartending is
	# the same shape as cooking: the bartender stands on the best
	# free seat beside the production machine (beer fridge, wine
	# rack or liquor shelf). The machine at the cell decides the
	# seats — a gourmet kitchen is 1x3, a liquor shelf 1x4 — so
	# this reads it off the grid instead of assuming a
	# single-tile kitchen.
	if job["kind"] == "repair":
		var machine := _grid.get_machine(cell)
		var spot := _find_repair_spot(cell, machine, suited_spots)
		if spot == NONE_CELL:
			return false
		if not _claim_facility_and_tile(cell, spot, machine):
			_release_all_claims()
			return false
	elif job["kind"] == "refill":
		var refill_machine := StationGrid.Machine.COFFEE
		if _grid.has_nuts(cell):
			if _grid.nuts_uses(cell) > 0:
				return false
			refill_machine = StationGrid.Machine.NUTS
		elif not _grid.has_coffee(cell) or _grid.coffee_broken(cell) or _grid.coffee_uses(cell) > 0:
			return false
		var refill_seat := _best_seat(cell, refill_machine)
		if refill_seat.is_empty():
			return false
		if not _claim_facility_and_tile(cell, refill_seat["seat"], refill_machine):
			_release_all_claims()
			return false
	elif job["kind"] == "cook" or job["kind"] == "bartend":
		var prod_machine := _grid.get_machine(cell)
		var seat_info := _best_seat(cell, prod_machine)
		if seat_info.is_empty():
			return false
		var work_seat: Vector2i = seat_info["seat"]
		if not _claim_facility_and_tile(cell, work_seat, prod_machine):
			return false
	elif job["kind"] == "build":
		# Build from next door: the site itself may be space, or
		# about to become a wall, so the staff member stands on
		# an adjacent floor tile and works from there. The claimed
		# tile is the work spot; _target_cell stays the build
		# site, so Main can match the job to the blueprint.
		var safe_spots: Array = job.get("eva_safe_spots", [])
		if _find_build_spot(cell, suited_spots, safe_spots) == NONE_CELL:
			return false
	elif job["kind"] == "fix":
		# A broken door or wall is fixed from an adjacent floor
		# tile, like a build — never standing on the break itself.
		if _find_repair_spot(cell, StationGrid.Machine.NONE, suited_spots) == NONE_CELL:
			return false
	elif job["kind"] == "clean" and _grid.has_surface_mess(cell):
		# Surface mess (Matt, 2026-12-26): clean from beside the
		# table/bar footprint, like a repair — the surface itself
		# is solid and cannot be stood on.
		if _find_repair_spot(cell, _grid.get_machine(cell), suited_spots) == NONE_CELL:
			return false
	else:
		if not _claim_tile_only(cell):
			return false
	_job = job
	_target_cell = cell
	# The destination is the work spot, not the job cell: every
	# branch above claims the tile the staff member works from
	# (the adjacent spot for repair/cook/build/fix, the mess tile
	# itself for clean).
	var dest := _claimed_tile
	_eva_idle_timer = 0.0
	_stranded = false
	if _current_cell == dest:
		_start_working()
		return true
	_path = _path_to(dest)
	if _path.is_empty():
		_release_all_claims()
		_job = {}
		_target_cell = NONE_CELL
		return false
	_path_index = 0
	state = State.TO_JOB
	thought = "Going to " + _job_label(job)
	status_changed.emit()
	return true


## Find a tile next to the build site to stand on, and claim it.
## Any walkable tile counts — floor, or a door. A door matters:
## the first floor beyond a new door has no floor next to it, only
## the doorway itself, so if doors did not count the staff could
## never build past a door and expanding the station was
## impossible. Diagonals count too: a wall corner often has floor
## only on the diagonal (the orthogonal neighbours are the wall
## itself and space), so without them a corner could never be
## built. Orthogonal neighbours sort first (Manhattan distance 1
## beats 2), so a diagonal is only used when no straight-on spot
## is free. Tries the nearest neighbours first. Returns NONE_CELL
## when no neighbour is a tile the staff member can stand on and
## claim (for instance, a blueprint in the middle of empty space,
## with no station next to it): the job stays queued and Main
## retries it later, once the player builds a floor beside it.
## Suited (EVA step 2, `suited` true): border-ring and scaffold
## tiles count as standable, and an external staff door counts —
## that is where an external builder stands. Unsuited, the
## interlock makes an external staff door solid here too, so an
## unmarked external blueprint with only ring spots refuses
## cleanly until step 3 marks it "eva". Trapping fix
## (2026-12-15): when Main's connectivity guard supplies
## `safe_spots` (stand tiles still EVA-connected after a solid
## external build lands), only those tiles are candidates — the
## nearest-spot rule alone sealed a builder inside his own 2x2
## room. Candidates are also skipped when no path reaches them,
## so a claimed-but-unreachable spot never fails the whole job
## while a reachable safe tile exists.
func _find_build_spot(cell: Vector2i, suited: bool, safe_spots: Array = []) -> Vector2i:
	var candidates: Array = []
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
			Vector2i.UP + Vector2i.RIGHT, Vector2i.UP + Vector2i.LEFT,
			Vector2i.DOWN + Vector2i.RIGHT, Vector2i.DOWN + Vector2i.LEFT]:
		var n: Vector2i = cell + d
		if not safe_spots.is_empty() and not safe_spots.has(n):
			continue
		if not _work_spot_ok(n, suited, false):
			continue
		candidates.append(n)
	candidates.sort_custom(func(a, b):
		# abs() returns Variant in Godot 4, so the sums have no set
		# type and := cannot infer them: declare int explicitly.
		var da: int = abs(a.x - _current_cell.x) + abs(a.y - _current_cell.y)
		var db: int = abs(b.x - _current_cell.x) + abs(b.y - _current_cell.y)
		return da < db)
	for n in candidates:
		var spot: Vector2i = n
		if spot != _current_cell and _path_to(spot).is_empty():
			continue
		if _claim_tile_only(spot):
			return spot
	return NONE_CELL


## Find a tile to stand on while repairing (or fixing) the machine
## at `anchor`, and claim it. Any walkable tile next to any
## footprint tile counts — a 2x1 bed is repaired from beside
## either of its tiles — but never a tile holding a machine:
## standing on the bed's foot to repair the bed is still standing
## on the bed. Doors count as standable (the same reason as
## _find_build_spot: the only floor past a doorway may be through
## it), and a blueprint tile does not (it is about to be built) —
## except scaffolding suited (EVA step 2): a suited member
## repairing an external machine or fixing an external wall/door
## may stand on the ring or on a scaffold tile beside it, because
## out there the scaffold is the floor. Orthogonal neighbours sort
## first, like _find_build_spot, so a diagonal is only used when
## no straight-on spot is free. Returns NONE_CELL when no
## neighbour can be stood on and claimed: the job stays queued and
## Main retries it later.
func _find_repair_spot(anchor: Vector2i, machine: int, suited: bool) -> Vector2i:
	var candidates: Array = []
	for offset in StationGrid.machine_footprint(machine, _grid.machine_facing(anchor)):
		var base: Vector2i = anchor + offset
		for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
				Vector2i.UP + Vector2i.RIGHT, Vector2i.UP + Vector2i.LEFT,
				Vector2i.DOWN + Vector2i.RIGHT, Vector2i.DOWN + Vector2i.LEFT]:
			var n: Vector2i = base + d
			if not _work_spot_ok(n, suited, true):
				continue
			if not candidates.has(n):
				candidates.append(n)
	candidates.sort_custom(func(a, b):
		# abs() returns Variant in Godot 4, so the sums have no set
		# type and := cannot infer them: declare int explicitly.
		var da: int = abs(a.x - _current_cell.x) + abs(a.y - _current_cell.y)
		var db: int = abs(b.x - _current_cell.x) + abs(b.y - _current_cell.y)
		return da < db)
	for n in candidates:
		if _claim_tile_only(n):
			return n
	return NONE_CELL


## Can this member stand on `n` to work, as if their suit state
## were `suited`? The shared candidate rule for build/repair/fix
## spots: in bounds, walkable for that suit state (suited adds
## ring/scaffold/external door, unsuited the interlock applies),
## and never on a machine. Repair rules additionally refuse a
## blueprint tile — it is about to be built — except scaffolding
## suited, which is standable precisely because it is a ghost in
## space. Build spots keep the old rule: a floor ghost indoors is
## standable while building next door.
func _work_spot_ok(n: Vector2i, suited: bool, repair_rules: bool) -> bool:
	if not _grid.in_bounds(n):
		return false
	if not _staff_walkable(n, suited):
		return false
	if _grid.get_machine(n) != StationGrid.Machine.NONE:
		return false
	if repair_rules and _grid.has_blueprint(n) and not (suited and _grid.is_scaffold(n)):
		return false
	return true


## Job label, EVA jobs prefixed so the thought, status line and
## People tab all read as external work at a glance.
func _job_label(job: Dictionary) -> String:
	var label := _job_label_inner(job)
	return "EVA " + label if bool(job.get("eva", false)) else label


func _job_label_inner(job: Dictionary) -> String:
	if job["kind"] == "repair":
		if _grid != null and _grid.has_coffee(job["cell"]) and _grid.coffee_broken(job["cell"]):
			return "repair the coffee machine"
		return "repair the %s" % _machine_label(_grid.get_machine(job["cell"]))
	if job["kind"] == "fix":
		if _grid.is_door_broken(job["cell"]):
			return "fix the door"
		return "fix the wall"
	if job["kind"] == "cook":
		if bool(job.get("gourmet", false)):
			return "cook a gourmet meal in the gourmet kitchen"
		return "cook a meal in the kitchen"
	if job["kind"] == "refill":
		if _grid != null and _grid.has_nuts(job["cell"]):
			return "refill the nut bowl"
		return "refill the coffee machine"
	if job["kind"] == "bartend":
		return "bartend a drink at the %s" % _machine_label(_grid.get_machine(job["cell"]))
	if job["kind"] == "hunt":
		return "hunt the rat"
	if job["kind"] == "fight":
		return "fight the raider"
	if job["kind"] == "build":
		var bp: Dictionary = _grid.blueprint_at(job["cell"])
		if int(bp.get("machine", 0)) != StationGrid.Machine.NONE:
			return "build the %s" % _machine_label(int(bp["machine"]))
		return "build the %s" % String(StationGrid.Tile.keys()[int(bp.get("tile", 0))]).capitalize()
	if _grid != null and _grid.has_surface_mess(job["cell"]):
		return "clean the %s" % _machine_label(_grid.get_machine(job["cell"]))
	return "clean the floor"


func _machine_label(machine: int) -> String:
	match machine:
		StationGrid.Machine.BED:
			return "bed"
		StationGrid.Machine.CREW_BUNK:
			return "crew bunk"
		StationGrid.Machine.BASIC_TABLE:
			return "table"
		StationGrid.Machine.HOLOVISION:
			return "holovision set"
		StationGrid.Machine.SABACC:
			return "sabacc table"
		StationGrid.Machine.HOLO_CHESS:
			return "holo-chess set"
		StationGrid.Machine.TELESCOPE:
			return "telescope"
		StationGrid.Machine.REC_CONSOLE:
			return "rec console"
		StationGrid.Machine.CHAIR:
			return "chair"
		StationGrid.Machine.KITCHEN:
			return "kitchen"
		StationGrid.Machine.GOURMET_KITCHEN:
			return "gourmet kitchen"
		StationGrid.Machine.BEER_FRIDGE:
			return "beer fridge"
		StationGrid.Machine.WINE_RACK:
			return "wine rack"
		StationGrid.Machine.LIQUOR_SHELF:
			return "liquor shelf"
		StationGrid.Machine.BAR:
			return "bar"
		StationGrid.Machine.JUKEBOX:
			return "jukebox"
		StationGrid.Machine.DOUBLE_BED:
			return "double bed"
		StationGrid.Machine.ELEGANT_TABLE:
			return "elegant table"
		StationGrid.Machine.LARGE_TABLE:
			return "large table"
		StationGrid.Machine.TOILET:
			return "toilet"
		StationGrid.Machine.SHOWER:
			return "shower"
		StationGrid.Machine.VENDING:
			return "vending machine"
		StationGrid.Machine.GENERATOR:
			return "generator"
		StationGrid.Machine.FUEL_PUMP:
			return "fuel pump"
		StationGrid.Machine.COFFEE:
			return "coffee machine"
		StationGrid.Machine.CANDLE:
			return "candle"
		StationGrid.Machine.NUTS:
			return "nut bowl"
		StationGrid.Machine.FUEL_TANK:
			return "fuel tank"
		StationGrid.Machine.LARGE_FUEL_TANK:
			return "large fuel tank"
		StationGrid.Machine.VERY_LARGE_FUEL_TANK:
			return "very large fuel tank"
	return "fixture"


func _start_working() -> void:
	state = State.WORKING
	_work_timer = _work_time(String(_job["kind"]), _target_cell)
	thought = _job_activity_label(_job) + "..."
	status_changed.emit()

func _finish_work() -> void:
	var job := _job
	var build_held := false
	# Record before the effect runs: a build job's blueprint is
	# gone by the end, and _job_label reads it to name the build.
	if not job.is_empty():
		_last_job = _job_label(job)
	var cell: Vector2i = job["cell"]
	if job["kind"] == "repair":
		_grid.repair(cell)
		var smashed_key := "%d,%d" % [cell.x, cell.y]
		if _tantrum_smashed.has(smashed_key):
			var thrower_id := int(_tantrum_smashed[smashed_key])
			_tantrum_smashed.erase(smashed_key)
			if opinion_eligible():
				add_opinion_ids(agent_id(), thrower_id, -2, "Repaired tantrum damage")
	elif job["kind"] == "fix":
		# A door or wall repair: rebuild the door (5cr) or repair
		# the wall (2cr). The cost is charged by Main from the job
		# dict — but only when the repair actually happened. If the
		# break was already gone (the tile was erased while the
		# staff member worked), zero the cost so Main charges
		# nothing for work that did not happen.
		var fixed := false
		if _grid.is_door_broken(cell):
			fixed = _grid.rebuild_door(cell)
		elif _grid.is_wall_broken(cell):
			fixed = _grid.repair_wall(cell)
		if not fixed:
			job["cost"] = 0
	elif job["kind"] == "cook":
		# A cooked meal goes into the kitchen stock, for a guest or
		# a staff member to eat at a dining table. A gourmet meal
		# (a cook job at a gourmet kitchen, "gourmet": true in the
		# job dict) goes into the gourmet stock instead, for an
		# elegant table. Cooking wears the kitchen, like any other
		# facility use, so after three meals it needs repair. If
		# the stock is already full the meal is not cooked (the job
		# should not have been created, but the check is a safety net).
		# meal_prepared tells Main a meal actually entered stock
		# (add_* returns false at cap), so the prep cost is only
		# charged for a meal that exists (see Main._on_staff_job_done).
		job["meal_prepared"] = false
		if _food != null:
			if bool(job.get("gourmet", false)):
				job["meal_prepared"] = _food.add_gourmet_meal()
			else:
				job["meal_prepared"] = _food.add_kitchen_meal()
		_grid.add_wear(cell)
	elif job["kind"] == "bartend":
		# A finished drink goes into that drink's stock, for a
		# guest or a staff member to have at the bar. The machine
		# at the cell decides which drink: beer fridge, wine rack
		# or liquor shelf. Bartending wears the production machine,
		# like cooking wears the kitchen. If the stock is already
		# full the drink is not made (the job should not have been
		# created, but the check is a safety net).
		if _food != null:
			var prod := _grid.get_machine(cell)
			if prod == StationGrid.Machine.BEER_FRIDGE:
				_food.add_beer()
			elif prod == StationGrid.Machine.WINE_RACK:
				_food.add_wine()
			elif prod == StationGrid.Machine.LIQUOR_SHELF:
				_food.add_liquor()
		_grid.add_wear(cell)
	elif job["kind"] == "refill":
		# Free refill to 3 cups; the wear roll happens here, in
		# refill_coffee, on refill only (Matt, 2026-12-26). A
		# break means a repair job next, then another refill.
		# Revalidate at completion: the machine may have been
		# erased, broken or refilled while this member worked.
		# Marker: REFILL_FINISHES_IN_FINISH_WORK.
		if _grid.has_nuts(cell):
			_grid.refill_nuts(cell)
		elif _grid.has_coffee(cell) and not _grid.coffee_broken(cell) and _grid.coffee_uses(cell) <= 0:
			_grid.refill_coffee(cell)
	elif job["kind"] == "build":
		# Completion-moment revalidation (Matt's two-builder
		# playtest 2026-12-15): Main's guard at assignment
		# cannot see a second builder who walks into the
		# pocket afterwards, so before the tile lands Main
		# re-checks live positions/claims through the suit_api
		# "build_may_land" callable. A held build does not
		# land: the blueprint stays, the job ends, and Main
		# defers reassignment until the pocket is clear — the
		# member inside paths out through the scaffold gap.
		# No callable attached (tests) means land as before.
		var may_land_fn: Callable = _suit_api.get("build_may_land", Callable())
		if may_land_fn.is_valid() and not bool(may_land_fn.call(cell, self)):
			build_held = true
		else:
			# The blueprint becomes the real thing. If it was
			# removed while the staff member was working (the
			# player erased it), complete_blueprint returns
			# false and nothing is built; the job just ends.
			_grid.complete_blueprint(cell)
	elif job["kind"] == "clean":
		_grid.remove_mess(cell)
	# Any other kind finishing here does nothing: the old bare
	# else removed mess for every unhandled kind, which is how
	# a refill job silently cleaned instead of refilling.
	_job = {}
	_target_cell = NONE_CELL
	_release_all_claims()
	state = State.IDLE
	# Suited and now idle: the unsuit grace runs from here, so a
	# batch of external jobs assigned within EVA_IDLE_GRACE keeps
	# this member suited between tiles (EVA step 2).
	_eva_idle_timer = 0.0
	thought = "Build held — would trap crew" if build_held else "Job done"
	# Practice: completing the job earns experience in its skill
	# (ten jobs raise it by one). On a level-up the thought is
	# replaced, so the player can see the staff member improving.
	# A held build completed nothing, so it earns nothing.
	if not build_held:
		_gain_skill_xp(_skill_for_job(String(job["kind"])))
	status_changed.emit()
	job_done.emit(self, job)


# --- Heavy EVA suits (step 2) ------------------------------------------------
## The suit-up / unsuit state machine. States: TO_SUIT (walking to
## a claimed rack for an "eva" job), SUITING (timed, suit already
## taken), TO_UNSUIT (walking to a claimed rack to give the suit
## back), UNSUITING (timed, suit returned at the end). Stranded is
## not a state: it is IDLE + _stranded, so Main can still assign
## work. The suit itself is Main's pool, reached through _suit_api;
## _suited is this member's half of the bargain and _release_suit
## is the only way out of it, so return/lose happens exactly once
## on every exit path (unsuit, critical abort, fire/quit, death,
## leaving). Claim audit: the rack + rack-spot ride the usual
## facility+tile claim, so _release_all_claims (which also clears
## the rack bookkeeping) frees them on abandon/death/quit; the
## work spot is claimed only after suit-up, never held at the same
## time as the rack, so the one-facility-one-tile claim model
## never has to hold two destinations at once. The job dict and
## _target_cell are held through suit-up, which is what stops Main
## deriving a duplicate job meanwhile (_job_assigned matches on
## target + kind).

## Suits free in Main's pool, or -1 when no pool is attached
## (tests), meaning "do not gate on it".
func _suit_free_count() -> int:
	var free_fn: Callable = _suit_api.get("free", Callable())
	if free_fn.is_valid():
		return int(free_fn.call())
	return -1


## Take a suit from Main's pool. No pool attached: always succeeds.
func _try_take_suit() -> bool:
	var take_fn: Callable = _suit_api.get("take", Callable())
	if take_fn.is_valid():
		return bool(take_fn.call())
	return true


## Flip the suited flag and switch nav to the other walkable set.
## The suited/unsuited grids are both maintained incrementally by
## the all-class refresh whether or not anyone is suited, so this
## normally just rebinds to the already-exact grid; only the
## first suit-up of a session full-builds the suited grid.
func _set_suited(value: bool) -> void:
	if _suited == value:
		return
	_suited = value
	_rebuild_nav()
	queue_redraw()


## Give the suit up, exactly once: return it to Main's pool, or
## lose it for good when `lost` (died outside, left still suited).
## No-op when not suited, so every exit path can call it safely.
func _release_suit(lost: bool) -> void:
	if not _suited:
		return
	var fn: Callable = _suit_api.get("lose" if lost else "return", Callable())
	if fn.is_valid():
		fn.call()
	_set_suited(false)


## Claim a spacesuit rack and a tile beside it to stand on, for
## suit-up or unsuit, and return {"rack", "spot", "path"} — or {}
## when no rack is reachable and claimable. Racks in EVA Airlock
## rooms are preferred (the starter chamber is where suiting up
## belongs), then nearest by path; but ANY rack counts, for both
## directions (step-2 decision): suit-up at an interior rack and
## walk suited to the external door, unsuit at a rack whose room
## no longer labels EVA. Requiring the label for unsuit would
## strand a suited member over a labelling change, and requiring
## it for suit-up would forbid a rack the player placed elsewhere
## for a reason. One member per rack at a time: the rack is
## claimed as a facility with capacity 1, the spot as its tile.
## The spot is any of the eight neighbours standable in the
## member's current suit state with no machine on it, on a station
## tile — never a ring/scaffold space tile, or unsuiting would
## leave the member standing unsuited in space, possibly outside
## an interlocked door they can no longer pass. Doorway spots sort
## last (suiting up in a doorway blocks it and vents the chamber).
## The path is computed in that same state (unsuited to suit up, suited to
## unsuit), so an unsuit path may come in through the external
## door and a suit-up path never tries to.
func _claim_rack_spot() -> Dictionary:
	for opt in _rack_options(true):
		var rack: Vector2i = opt[3]
		var spot: Vector2i = opt[4]
		var path: Array[Vector2i] = opt[5]
		if _claim_facility_and_tile(rack, spot, StationGrid.Machine.SUIT_RACK):
			_rack_cell = rack
			_rack_spot = spot
			_eva_dest = spot
			return {"rack": rack, "spot": spot, "path": path}
	return {}


## Is any rack reachable at all, ignoring who has claimed it?
## The suited idle tick asks on entering the grace window: a
## suited member with no rack reachable is stranded NOW, and
## says so at once instead of reading "Suited — awaiting EVA
## work" for the whole grace before the unsuit attempt fails
## (Matt's two-builder playtest 2026-12-15). A rack merely
## claimed by a colleague does not count as stranded.
func _rack_reachable() -> bool:
	return not _rack_options(false).is_empty()


## Rack stand-spot candidates, best first (see _claim_rack_spot
## for the ranking). `claimable_only` also requires the rack
## and spot to be unclaimed; the stranded peek passes false.
func _rack_options(claimable_only: bool) -> Array:
	var options: Array = []
	for anchor_v in _grid.machine_anchors():
		var rack: Vector2i = anchor_v
		if _grid.get_machine(rack) != StationGrid.Machine.SUIT_RACK:
			continue
		if claimable_only and _reservations != null and not _reservations.is_facility_free(rack, staff_id, 1):
			continue
		var room := _rooms.room_at(rack)
		var eva_rank := 0 if (room != null and room.is_eva_airlock) else 1
		for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
				Vector2i.UP + Vector2i.RIGHT, Vector2i.UP + Vector2i.LEFT,
				Vector2i.DOWN + Vector2i.RIGHT, Vector2i.DOWN + Vector2i.LEFT]:
			var spot: Vector2i = rack + d
			if not _grid.in_bounds(spot):
				continue
			if _grid.get_tile(spot) == StationGrid.Tile.SPACE:
				continue
			if _grid.get_machine(spot) != StationGrid.Machine.NONE:
				continue
			if not _staff_walkable(spot, _suited):
				continue
			if claimable_only and _reservations != null and not _reservations.is_tile_free(spot, staff_id):
				continue
			var path := _path_to(spot)
			if path.is_empty() and spot != _current_cell:
				continue
			var door_rank := 1 if (_grid.get_tile(spot) == StationGrid.Tile.DOOR or _grid.get_tile(spot) == StationGrid.Tile.STAFF_DOOR) else 0
			options.append([eva_rank, door_rank, path.size(), rack, spot, path])
	options.sort_custom(func(a, b):
		if int(a[0]) != int(b[0]):
			return int(a[0]) < int(b[0])
		if int(a[1]) != int(b[1]):
			return int(a[1]) < int(b[1])
		return int(a[2]) < int(b[2]))
	return options


## Is there a suited work spot for this job at all (build/fix/
## repair)? The pure form of the spot searches, checked before
## suit-up so nobody suits up for a job with nowhere to stand:
## the job stays queued and Main retries it, exactly as an
## unclaimable interior job does. Other kinds validate after
## suit-up through _claim_and_go (a seat search needs suited nav).
func _has_eva_work_spot(job: Dictionary, cell: Vector2i) -> bool:
	var kind := String(job["kind"])
	if kind != "build" and kind != "fix" and kind != "repair":
		return true
	var bases: Array[Vector2i] = [cell]
	if kind == "repair":
		var machine := _grid.get_machine(cell)
		if machine == StationGrid.Machine.NONE:
			return false
		bases = []
		for offset in StationGrid.machine_footprint(machine, _grid.machine_facing(cell)):
			bases.append(cell + offset)
	for base in bases:
		for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
				Vector2i.UP + Vector2i.RIGHT, Vector2i.UP + Vector2i.LEFT,
				Vector2i.DOWN + Vector2i.RIGHT, Vector2i.DOWN + Vector2i.LEFT]:
			var n: Vector2i = base + d
			# Trapping fix: a guarded solid build counts only
			# its safe stand tiles, so nobody suits up for a
			# spot Main would never let them claim.
			var safe_spots: Array = job.get("eva_safe_spots", [])
			if kind == "build" and not safe_spots.is_empty() \
					and not safe_spots.has(n):
				continue
			if not _work_spot_ok(n, true, kind != "build"):
				continue
			if _reservations != null and not _reservations.is_tile_free(n, staff_id):
				continue
			return true
	return false


## Take an "eva" job while unsuited: claim a rack and go suit up.
## Refuses (job stays queued) when no suit is free, when there is
## nowhere suited to stand for the job, or when no rack is
## reachable/claimable — Main retries on its next pass, and the
## member stays available for interior work meanwhile.
func _assign_eva_job_needing_suit(job: Dictionary, cell: Vector2i) -> bool:
	if _suit_free_count() == 0:
		return false
	if not _has_eva_work_spot(job, cell):
		return false
	var rack_info := _claim_rack_spot()
	if rack_info.is_empty():
		return false
	_job = job
	_target_cell = cell
	_eva_idle_timer = 0.0
	_stranded = false
	thought = "Going to suit up — " + _job_label(job)
	if _current_cell == _rack_spot:
		_start_suiting()
	else:
		_path = rack_info["path"]
		_path_index = 0
		state = State.TO_SUIT
		status_changed.emit()
	return true


## At the rack: take the suit, then the timed suit-up. The suit is
## taken at the START (step-2 rule): if the pool emptied while
## walking here — another member took the last suit — the job is
## abandoned cleanly (job_failed, claims released, still unsuited
## and idle) instead of suiting up in a suit that does not exist.
## From the take, the member counts as suited: sprite, half speed
## and suited nav all apply through the 3s at the rack.
func _start_suiting() -> void:
	if not _try_take_suit():
		var job := _job
		_job = {}
		_target_cell = NONE_CELL
		_release_all_claims()
		state = State.IDLE
		thought = "No suit free"
		status_changed.emit()
		if not job.is_empty():
			job_failed.emit(self, job)
		return
	_set_suited(true)
	state = State.SUITING
	_suit_timer = SUIT_UP_TIME
	thought = "Suiting up..."
	status_changed.emit()


## Suit-up finished: drop the rack claim and go do the job, through
## the same claim-and-go a suited member runs in assign_job. If the
## work spot or path has gone in the meantime, the job is abandoned
## (job_failed) and the member stays suited for the grace window —
## Main will likely hand them the next external job, and if not
## they unsuit when the grace runs out. A job abandoned or quit
## during suit-up leaves nothing to go to: stand suited and idle,
## and the idle tick (grace, or quitting) sorts out the unsuit.
func _finish_suiting() -> void:
	_release_all_claims()
	if _job.is_empty():
		state = State.IDLE
		_eva_idle_timer = 0.0
		thought = "Suited up"
		status_changed.emit()
		return
	var job := _job
	var cell := _target_cell
	if String(job["kind"]) == "build" and not _grid.has_blueprint(cell):
		_abandon_job("Blueprint removed")
		return
	if not _claim_and_go(job, cell, true):
		_job = job
		_target_cell = cell
		_abandon_job("Can't reach it")


## Start the unsuit trip: claim any reachable rack (EVA-airlock
## racks preferred) and walk there suited. Returns false and
## enters the stranded wait when no rack is reachable/claimable.
func _start_unsuit() -> bool:
	if not _suited:
		return true
	var rack_info := _claim_rack_spot()
	if rack_info.is_empty():
		_enter_stranded()
		return false
	_stranded = false
	thought = "Going to unsuit"
	if _current_cell == _rack_spot:
		_start_unsuiting()
	else:
		_path = rack_info["path"]
		_path_index = 0
		state = State.TO_UNSUIT
		status_changed.emit()
	return true


## At the rack: the timed unsuit. Still suited (sprite, speed,
## nav) until it finishes.
func _start_unsuiting() -> void:
	state = State.UNSUITING
	_suit_timer = UNSUIT_TIME
	thought = "Unsuiting..."
	status_changed.emit()


## Unsuit finished: the suit goes back to Main's pool (exactly
## once, through _release_suit), the rack claim drops, and the
## member stands idle unsuited — needs, sleep and departure are
## the idle tick's business from here. Also the landing when the
## rack is erased mid-unsuit: the suit still returns to the pool
## (vanishing only if the surviving racks are over-drawn, per the
## inventory arithmetic), rather than stranding the member in a
## suit they were already taking off.
func _finish_unsuiting() -> void:
	_release_suit(false)
	_release_all_claims()
	state = State.IDLE
	_eva_idle_timer = 0.0
	_eva_critical_hold = 0.0  # next suit-up re-probes critical needs fresh
	_stranded = false
	thought = "Suit off — leaving" if _quitting else "Suit off"
	status_changed.emit()


## No rack reachable: wait, say so, retry. The member stays IDLE
## (assignable — an EVA job is still useful work, and a job whose
## path leads back inside may unstrand them), needs go unmet
## meanwhile (staff needs do not kill), and nothing silently dies.
## If the tile under them stopped being standable suited (the
## scaffold was erased), step to a standable neighbour first, so
## they wait at the hull and not in deep space.
func _enter_stranded() -> void:
	_stranded = true
	_stranded_retry = STRANDED_RETRY
	state = State.IDLE
	thought = "Stranded — no EVA airlock"
	status_changed.emit()
	if _staff_walkable(_current_cell, true):
		return
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
			Vector2i.UP + Vector2i.RIGHT, Vector2i.UP + Vector2i.LEFT,
			Vector2i.DOWN + Vector2i.RIGHT, Vector2i.DOWN + Vector2i.LEFT]:
		var n: Vector2i = _current_cell + d
		if not _staff_walkable(n, true):
			continue
		if _grid.get_machine(n) != StationGrid.Machine.NONE:
			continue
		if _reservations != null and not _reservations.is_tile_free(n, staff_id):
			continue
		var path := _path_to(n)
		if path.is_empty():
			continue
		if _claim_tile_only(n):
			_target_cell = n
			_path = path
			_path_index = 0
			state = State.WANDER
			thought = "Stranded — no EVA airlock"
			status_changed.emit()
			return


## A meetable critical need (below CRITICAL_NEED, or hurt with
## treatment claimable) while on an EVA job aborts it at once
## (step-2 rule): drop the job, come in, unsuit, meet the need.
## The _process gate probes meetability first; unmeetable holds
## on EVA_CRITICAL_RECHECK. Anything less critical — below comfort,
## a sleep block starting — finishes the current job first, like
## every other block transition, and unsuits from idle.
func _abort_eva_for_critical() -> void:
	_abandon_job("Critical need — EVA aborted")
	if _suited:
		_start_unsuit()


## No hygiene in the rig either: washing waits for unsuit, like
## every other need. (The idle tick already routes suited members
## away from the free-time branch; this is the owning-system gate.)
func _try_hygiene() -> bool:
	if _suited:
		return false
	return super._try_hygiene()


## No coffee in the rig, and bots/for-sale stock never drink it.
func _try_coffee() -> bool:
	if _suited or is_bot or is_for_sale:
		return false
	return super._try_coffee()


## Hunting: the staff member is in the rat's room and shoots every
## _weapon_interval() seconds until the rat is dead, leaves, or is
## killed another way. A kill is one Combat XP (ten kills level
## Combat up, like ten jobs level any other skill).
func _start_hunting() -> void:
	_eva_idle_timer = 0.0
	_stranded = false
	state = State.HUNTING
	_shoot_timer = 0.0  # shoot at once on arrival, then every interval
	_repath_timer = 0.0
	thought = "Hunting the rat!"
	status_changed.emit()


func _tick_hunting(delta: float) -> void:
	# The rat is gone (shot by someone else, died in vacuum, or
	# left on a shuttle): the hunt is over, no kill credit. The rat
	# may also have been freed already, so is_instance_valid guards
	# the reference before any method call on it.
	if _hunt_rat == null or not is_instance_valid(_hunt_rat) or not _hunt_rat.is_alive():
		_end_hunt(false)
		return
	# The rat is in transit through a door or vent (no room), or
	# the staff member is: wait, it will be in a room again in a
	# moment. Re-pathing to a vent tile would fail (staff cannot
	# walk through a vent), so do not chase it there.
	var my_room := _rooms.room_at(_current_cell)
	var rat_room := _rooms.room_at(_hunt_rat.current_cell())
	if rat_room == null or my_room == null:
		return
	# The rat moved to another room: walk after it. Re-path at most
	# once a second, so a rat pacing a doorway does not make the
	# staff member re-path every frame. The new spot is the closest
	# free tile in the rat's room, not the rat's cell — staff shoot
	# from anywhere in the room, so the shortest walk wins and
	# staff spread out. When no tile in the room is free, wait and
	# retry; when the rat is unreachable entirely, abandon the job
	# as before.
	_repath_timer -= delta
	if rat_room != my_room:
		if _repath_timer <= 0.0:
			_repath_timer = 1.0
			var dest := _claim_nearest_room_tile(rat_room)
			if dest == NONE_CELL:
				if _path_to(_hunt_rat.current_cell()).is_empty():
					_abandon_job("Can't reach the rat")
				return
			_target_cell = dest
			_path = _path_to(dest)
			_path_index = 0
			state = State.TO_JOB
			thought = "Going to hunt the rat"
			status_changed.emit()
		return
	# Never shoot from the rat's own tile: a laser fired from the
	# tile the rat is standing on has no visible bolt and reads as
	# point-blank. Step off to an adjacent tile first; if there is
	# nowhere to step (a 1-tile room), just wait — the rat will
	# wander off the tile on its own.
	if _current_cell == _hunt_rat.current_cell():
		_step_off_rat_tile()
		return
	_shoot_timer -= delta
	if _shoot_timer <= 0.0:
		_shoot_timer = _weapon_interval()
		_shoot()


## Find the closest free tile in `room` to this staff member and
## claim it. "Closest" is by Manhattan distance from the staff
## member's current cell, which minimises the walk: the staff
## member does not need to be near the target at all, since they
## shoot from anywhere in the same room, so the shortest walk wins
## and staff spread out instead of stacking on one tile next to
## the target. A tile counts only when it is floor, reachable, and
## claimable. Returns NONE_CELL when no tile in the room is free
## and reachable. The claim replaces the old stopping tile.
func _claim_nearest_room_tile(room: RoomMap.Room) -> Vector2i:
	var candidates: Array[Vector2i] = []
	for c in room.cells:
		if _grid.get_tile(c) != StationGrid.Tile.FLOOR:
			continue
		# Never stand on a machine to shoot: the fighting tile is
		# empty floor, so the staff member does not end up
		# standing on a bed in the middle of a fight.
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


func _step_off_rat_tile() -> void:
	# Step onto an adjacent floor tile in the same room, so the
	# staff member is not standing on the rat when they shoot.
	# Arriving there re-enters HUNTING (the job is still a hunt),
	# now from a different tile. If there is nowhere to step, do
	# nothing: the rat will wander off the tile on its own. The
	# step-off tile is claimed before walking to it, so two staff
	# stepping off the same target never land on the same tile:
	# a tile another agent holds is skipped, like any other
	# claimed stopping tile.
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		# d comes from an untyped array literal, so d is Variant and
		# `var n := _current_cell + d` cannot infer a type (Godot
		# parse error). Declare Vector2i explicitly, like
		# _find_build_spot does for the same loop shape.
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
		state = State.TO_JOB
		thought = "Stepping back to shoot"
		status_changed.emit()
		return


## Fighting: the staff member is in the raider's room and shoots
## every _weapon_interval() seconds until the raider is dead, leaves,
## or is killed another way. A raider has 24 HP and the stock laser
## does 8 damage, so three hits kill it (two at Mk III). A kill is
## one Combat XP (ten kills level Combat up, like ten jobs level
## any other skill).
## This mirrors _tick_hunting exactly, with the raider in place of
## the rat: the same shot, hit chance, bolt, and step-off rule.
func _start_fighting() -> void:
	_eva_idle_timer = 0.0
	_stranded = false
	state = State.FIGHTING
	_shoot_timer = 0.0  # shoot at once on arrival, then every interval
	_repath_timer = 0.0
	thought = "Fighting the raider!"
	status_changed.emit()


func _fight_target():
	return _fight_raider if _fight_raider != null else _fight_guest


func _tick_fighting(delta: float) -> void:
	# The raider is gone (shot by someone else, died in vacuum, or
	# left): the fight is over, no kill credit. The raider may also
	# have been freed already, so is_instance_valid guards the
	# reference before any method call on it.
	var ft = _fight_target()
	if ft == null or not is_instance_valid(ft) or not ft.is_alive():
		_end_fight(false)
		return
	# The raider is in transit through a door (no room), or the
	# staff member is: wait, it will be in a room again in a
	# moment. Re-pathing to a vent tile would fail (staff cannot
	# walk through a vent), so do not chase it there.
	note_raider_bond()
	var my_room := _rooms.room_at(_current_cell)
	var raider_room := _rooms.room_at(ft.current_cell())
	if raider_room == null or my_room == null:
		return
	# The raider moved to another room: walk after it. Re-path at most
	# once a second, so a raider pacing a doorway does not make the
	# staff member re-path every frame. The new spot is the closest
	# free tile in the raider's room, not the raider's cell — staff
	# shoot from anywhere in the room, so the shortest walk wins
	# and staff spread out. When no tile in the room is free, wait
	# and retry; when the raider is unreachable entirely, abandon
	# the job as before.
	_repath_timer -= delta
	if raider_room != my_room:
		if _repath_timer <= 0.0:
			_repath_timer = 1.0
			var dest := _claim_nearest_room_tile(raider_room)
			if dest == NONE_CELL:
				if _path_to(ft.current_cell()).is_empty():
					_abandon_job("Can't reach the raider")
				return
			_target_cell = dest
			_path = _path_to(dest)
			_path_index = 0
			state = State.TO_JOB
			thought = "Going to fight the raider!"
			status_changed.emit()
		return
	# Never shoot from the raider's own tile, exactly like the rat
	# rule: a laser fired from the tile the raider is standing on
	# has no visible bolt and reads as point-blank. Step off to an
	# adjacent tile first.
	if _current_cell == ft.current_cell():
		_step_off_rat_tile()
		return
	_shoot_timer -= delta
	if _shoot_timer <= 0.0:
		_shoot_timer = _weapon_interval()
		_shoot()


func _end_fight(killed: bool) -> void:
	# The fight is over: the raider is dead (killed by this staff
	# member, who already got the XP in _shoot) or gone another
	# way. Clear the job and go idle; Main re-queues a fight for
	# any raider still alive on its next rescan.
	var job := _job
	if not job.is_empty():
		_last_job = _job_label(job)
	_job = {}
	_fight_raider = null
	_fight_guest = null
	_target_cell = NONE_CELL
	_release_all_claims()
	state = State.IDLE
	if not killed:
		thought = "Job done"
	status_changed.emit()
	job_done.emit(self, job)


## The laser's damage and interval at this staff member's weapon
## tier. Tier 0 is the stock laser (8 damage, 2.0s), so the old
## SHOOT_INTERVAL / LASER_DAMAGE values are the tier-0 entries.
func _weapon_damage() -> float:
	return float(WEAPON_TIERS[clampi(weapon_tier, 0, WEAPON_TIERS.size() - 1)]["damage"])


func _weapon_interval() -> float:
	return float(WEAPON_TIERS[clampi(weapon_tier, 0, WEAPON_TIERS.size() - 1)]["interval"])


func _shoot() -> void:
	# Hit chance: 50% at Combat 3, +/-10pp per point (30% at 1,
	# 70% at 5). A laser pistol does 8 damage: a rat has 8 HP, so
	# one hit kills it; a raider has 24 HP, so three hits kill it.
	# A miss does nothing but the bolt still flies, so the player
	# sees it. The target is whichever combat job is active — a
	# raider on a fight, a rat on a hunt — branched explicitly so
	# each stays its own typed class (a Node2D has no take_hit).
	var is_fight := _fight_raider != null or _fight_guest != null
	var target_pos := Vector2.ZERO
	var target_alive := false
	if _fight_raider != null:
		target_pos = _fight_raider.position
		target_alive = _fight_raider.is_alive()
	elif _fight_guest != null:
		target_pos = _fight_guest.position
		target_alive = _fight_guest.is_alive()
	elif _hunt_rat != null:
		target_pos = _hunt_rat.position
		target_alive = _hunt_rat.is_alive()
	if not target_alive:
		return
	var chance := HIT_BASE + float(skill_level(Skill.COMBAT) - SKILL_BASE) * HIT_PER_LEVEL - dark_hit_penalty()
	var hit := randf() < clampf(chance, 0.05, 0.95)
	var bolt_to := target_pos if hit else _miss_endpoint(target_pos)
	shot_fired.emit(position, bolt_to)
	if not hit:
		thought = "Missed!"
		status_changed.emit()
		return
	var killed := false
	if _fight_raider != null:
		killed = _fight_raider.take_hit(_weapon_damage())
	elif _fight_guest != null:
		killed = _fight_guest.take_hit(_weapon_damage())
	else:
		killed = _hunt_rat.take_hit(_weapon_damage())
	if killed:
		if is_fight:
			thought = "Got them!"
			_gain_skill_xp(Skill.COMBAT)
			_end_fight(true)
		else:
			thought = "Got the rat!"
			_gain_skill_xp(Skill.COMBAT)
			_end_hunt(true)
	else:
		thought = "Hit it!"
	status_changed.emit()


func _miss_endpoint(target_pos: Vector2) -> Vector2:
	# A miss flies past the target and hits a wall in a ~30 degree
	# arc centred on the target: rotate the direction to the target
	# by a random angle in [-15, +15] degrees, then walk the ray
	# until it leaves a floor tile. The bolt stops at the first
	# wall (or the grid edge), so the miss visibly hits something.
	# Misses have no effect beyond the visual. The target position
	# is passed in (rat or raider) so this stays typeless.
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


func _end_hunt(killed: bool) -> void:
	# The hunt is over: the rat is dead (killed by this staff
	# member, who already got the XP in _shoot) or gone another
	# way. Clear the job and go idle; Main re-queues a hunt for
	# any rat still alive on its next rescan.
	var job := _job
	if not job.is_empty():
		_last_job = _job_label(job)
	_job = {}
	_hunt_rat = null
	_target_cell = NONE_CELL
	_release_all_claims()
	state = State.IDLE
	if not killed:
		thought = "Job done"
	status_changed.emit()
	job_done.emit(self, job)


## The rat this staff member is hunting, or null when not on a
## hunt job. Main uses it to avoid queuing a second hunt for the
## same rat, and to find a hunter to preempt when raiders arrive.
## (This accessor was missing — Main called member.hunting_rat()
## in _hunt_job_assigned and in the fight preemption, and both
## failed at runtime with "Nonexistent function 'hunting_rat'
## in base 'Node2D (Staff)'". fighting_raider() existed; this
## is its mirror.)
func hunting_rat() -> Rat:
	if _job.is_empty() or String(_job["kind"]) != "hunt":
		return null
	return _hunt_rat if is_instance_valid(_hunt_rat) else null


## The raider this staff member is fighting, or null when not on a
## fight job. Main uses it to avoid queuing a second fight for the
## same raider.
func fighting_guest() -> Guest:
	if _job.is_empty() or String(_job["kind"]) != "fight":
		return null
	return _fight_guest if is_instance_valid(_fight_guest) else null


func fighting_raider() -> Raider:
	if _job.is_empty() or String(_job["kind"]) != "fight":
		return null
	return _fight_raider if is_instance_valid(_fight_raider) else null


## Drop the current job (for Main's fight preemption: when raiders
## are aboard, a staff member on any other job abandons it to
## fight). The job is re-derived by Main on its next rescan, so
## nothing is lost.
func drop_job(reason: String) -> void:
	_abandon_job(reason)


## Give up on the current job without doing it: the target was
## removed, or it can no longer be reached. Main re-queues it from
## the grid state on its next rescan, if it is still needed.
func _abandon_job(reason: String) -> void:
	if _job.is_empty():
		return
	var job := _job
	_job = {}
	_hunt_rat = null
	_fight_raider = null
	_fight_guest = null
	_target_cell = NONE_CELL
	# Releasing claims also drops any rack claim (suit-up trip
	# abandoned, fight preemption mid-suit-up) and clears the rack
	# bookkeeping. The suit itself is kept: a suited member whose
	# job was dropped stands suited idle and the grace runs from
	# here, so preemption into an interior fight/fix works suited
	# and an EVA re-assignment needs no second suit-up.
	_release_all_claims()
	state = State.IDLE
	_eva_idle_timer = 0.0
	_stranded = false
	thought = reason
	status_changed.emit()
	job_failed.emit(self, job)


# --- Quitting / leaving -----------------------------------------------------

## Start leaving: abandon any job and walk to an airlock, like a
## departing guest. Main removes the staff member when `left` fires.
## Suited (EVA step 2): unsuit before departing when a rack is
## reachable — the suit belongs to the station. Mid-suit-up, the
## suit-up finishes and the idle tick sends them to unsuit;
## mid-unsuit, it simply continues. With no rack reachable they
## wait stranded and retry, and the stranded retry also tries
## departing suited (suit lost) when an airlock is reachable, so a
## fired member is never trapped aboard by a missing rack.
func quit() -> void:
	if _quitting:
		return
	_stop_chat()  # quitting/fired ends any chat
	_quitting = true
	var was_state := state
	if not _job.is_empty():
		var job := _job
		_job = {}
		_hunt_rat = null
		_fight_raider = null
		_fight_guest = null
		_target_cell = NONE_CELL
		job_failed.emit(self, job)
	if was_state == State.SUITING or was_state == State.TO_UNSUIT or was_state == State.UNSUITING:
		# Already at (or walking to) a rack with the suit in hand:
		# let the timed step finish. _finish_suiting finds no job
		# and stands suited idle, and the quitting idle tick then
		# unsuits before departing. Claims stay held meanwhile.
		_scheduled_sleep = false
		return
	# Always release, not only when there was a job: a staff member
	# quitting while using a facility, or while idle on a tile they
	# claimed, would otherwise keep holding that claim while they
	# wait for a free airlock tile - and if the tile they hold is in
	# an airlock room, it stays blocked for docking until they
	# finally get out, which may never happen.
	_release_all_claims()
	_scheduled_sleep = false  # fired mid-sleep: the night ends here
	_use_need = ""
	_use_machine = StationGrid.Machine.NONE
	if _suited:
		state = State.IDLE
		_start_unsuit()  # or the stranded wait, retrying unsuit/departure
		return
	_start_departing()



# --- Conversations ---------------------------------------------------------
# Proximity-chat hooks for Agent._tick_chat (Matt, 2026-12-22).
# Humans only: bots and for-sale stock never chat. Chats overlay
# work and facility use; excluded are sleep/treatment/hygiene,
# fighting/hunting/brawling, tantrum, collapse, floor sleep,
# EVA/suited, departing and shutdown.

func opinion_eligible() -> bool:
	return not is_bot and not is_for_sale and is_alive()


func is_brawler() -> bool:
	return _trait == Trait.BRAWLER


func is_fighting_raider() -> bool:
	return state == State.FIGHTING and _fight_raider != null and is_instance_valid(_fight_raider)


func apply_brawl_reward() -> void:
	if is_brawler():
		recreation = minf(100.0, recreation + 15.0)
		thought = "Good bout!"
	else:
		recreation = maxf(0.0, recreation - 3.0)
		thought = "That hurt..."


func _chat_kind() -> String:
	return "staff"


func _chat_eligible() -> bool:
	if is_bot or is_for_sale or _quitting or _suited:
		return false
	if not _job.is_empty() and bool(_job.get("eva", false)):
		return false
	match state:
		State.IDLE, State.WANDER, State.TO_JOB, State.WORKING, State.TO_FACILITY:
			return true
		State.USING:
			return _use_need == "hunger" or _use_need == "recreation"
		_:
			return false


func _chat_mood() -> float:
	return (rest + hunger + recreation) / 3.0


func _chat_initiative_multiplier() -> float:
	return 1.8 if _trait == Trait.FRIENDLY else 1.0


func _chat_outcome_bonus() -> float:
	match _trait:
		Trait.FRIENDLY:
			return 0.1
		Trait.BRAWLER:
			return -0.1
		Trait.DRUNK:
			return 0.05
		Trait.SLACKER:
			return 0.05
		Trait.WORKAHOLIC:
			return -0.05
		_:
			return 0.0


func _chat_funny_chance() -> float:
	return 0.35 if _trait == Trait.FRIENDLY else 0.15


func _chat_topic_hint() -> String:
	if not _drink_kind.is_empty() or _use_machine == StationGrid.Machine.BAR or _trait == Trait.DRUNK:
		return "drink"
	if _use_need == "hunger":
		return "food"
	if _use_machine in [StationGrid.Machine.SABACC, StationGrid.Machine.HOLO_CHESS, StationGrid.Machine.HOLOVISION, StationGrid.Machine.JUKEBOX, StationGrid.Machine.REC_CONSOLE]:
		return "game"
	if state == State.WORKING or state == State.TO_JOB:
		return "money"  # shop talk / wages grumbling on shift
	if thought.contains("No ") or thought.contains("waiting"):
		return "question"
	return ""


## Staff outcome: recreation only (no satisfaction), smaller
## than a guest's. Thought only when idle/wandering, so a chat
## never overwrites the job/activity line mid-work.
func _apply_chat_outcome(good: bool, _glyph: String) -> void:
	var rec := _need_value("recreation")
	_set_need("recreation", clampf(rec + (CHAT_GOOD_REC if good else CHAT_BAD_REC), 0.0, 100.0))
	if state == State.IDLE or state == State.WANDER:
		thought = "Great chat!" if good else "Awkward silence..."
		status_changed.emit()


# --- Petting ---------------------------------------------------------------
#
# Petting a cat is still a stopped activity, unlike chats: an
# idle staff member in a room with a free cat stops and pets it for
# a few seconds. The reward is recreation only (staff have no
# satisfaction), +15 like a good chat, and the cooldown is the same
# 30s, so petting does not spam. Only a wandering cat can be petted
# — a hunting cat is busy, a fleeing cat is panicking — and only
# one staff member pets a cat at a time. Bots never pet: they have
# no recreation to gain.

## Try to start petting a cat in this room. Called from the IDLE
## branch of _process when there is no job and no need to fill.
## Returns true when a pet started. No petting in an airlock, and
## the staff member may not be standing on a facility tile, or the
## pet would block that POI for everyone else.
func _try_start_petting() -> bool:
	if is_bot or _suited:
		return false
	if _pet_cooldown > 0.0:
		return false
	if _grid.get_machine(_current_cell) != StationGrid.Machine.NONE:
		return false
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null or my_room.is_airlock:
		return false
	for cat in get_tree().get_nodes_in_group("cats"):
		if not cat.is_alive():
			continue
		if cat.state != Cat.State.WANDER:
			continue
		var cat_room := _rooms.room_at(cat.current_cell())
		if cat_room == null or cat_room.id != my_room.id:
			continue
		_start_petting(cat)
		return true
	return false


## Start petting `cat`: both stand still for a few seconds, then
## the outcome lands (see _finish_petting). The duration is rolled
## once here and passed to the cat, so both end together.
func _start_petting(cat: Cat) -> void:
	var duration := randf_range(3.0, 5.0)
	_pet_cat = cat
	_pet_timer = 0.0
	_pet_duration = duration
	state = State.PETTING
	thought = "Petting the cat..."
	status_changed.emit()
	cat.start_being_pet(self, duration)


## End a pet with no outcome: the cat goes back to wandering (if
## it was still being pet by this staff member) and so does this
## staff member. Idempotent, so it is safe to call from
## _start_departing, _die, and the PETTING branch alike.
func _stop_petting() -> void:
	var cat = _pet_cat
	_pet_cat = null
	if cat != null and is_instance_valid(cat) and cat._petter == self:
		cat.stop_being_pet(self)
	if state == State.PETTING:
		state = State.IDLE
		status_changed.emit()


## A pet ran its course: recreation lands, the staff member goes
## on cooldown so pets do not spam, then the pet ends.
func _finish_petting() -> void:
	var cat = _pet_cat
	if cat == null or not is_instance_valid(cat):
		_stop_petting()
		return
	var rec := _need_value("recreation")
	_set_need("recreation", clampf(rec + PET_REC, 0.0, 100.0))
	thought = "Petted a cat!"
	_chat_outcome_glyph = "cat"  # cat bubble over the petter (Matt, 2026-12-22)
	_chat_outcome_timer = CHAT_OUTCOME_TIME
	_redraw_chat_bubble()
	_pet_cooldown = PET_COOLDOWN
	cat_petted.emit()
	_stop_petting()


func _start_departing() -> void:
	_stop_chat()  # leaving ends any chat
	_stop_petting()  # leaving ends any pet; the cat goes back to wandering
	_quitting = true
	var best := _find_best_airlock()
	if best.is_empty():
		_leave_retry_timer = 3.0
		thought = "No airlock free, waiting..."
		state = State.IDLE
		status_changed.emit()
		return
	var cell: Vector2i = best["cell"]
	if _claim_tile_only(cell):
		_target_cell = cell
		thought = "Leaving..."
		if _current_cell == _target_cell:
			_start_leaving()
		else:
			_path = best["path"]
			_path_index = 0
			state = State.DEPARTING
			status_changed.emit()
	else:
		_leave_retry_timer = 3.0
		thought = "No airlock free, waiting..."
		state = State.IDLE
		status_changed.emit()


func _start_leaving() -> void:
	state = State.LEAVING
	_depart_timer = 2.0
	thought = "Heading out the airlock..."
	status_changed.emit()


func _finish_leaving() -> void:
	_close_my_doors()
	# Leaving still suited (no rack was reachable to unsuit at):
	# the suit leaves with them and is lost to the pool, exactly
	# once — proposal-flag like outdoor death (Main.lose_suit).
	_release_suit(true)
	_release_all_claims()
	left.emit(self)


## Nearest free floor tile in any airlock room, scored by distance
## only. No breathability check, and no shuttle needed: staff wear
## suits, so they can walk out through an airlock on their own.
func _find_best_airlock() -> Dictionary:
	var best_score := -10000.0
	var best := {}
	for room in _rooms.airlock_rooms():
		for c in room.cells:
			if _grid.get_machine(c) != StationGrid.Machine.NONE:
				continue
			if _reservations != null and not _reservations.is_tile_free(c, staff_id):
				continue
			var path := _path_to(c)
			if path.is_empty() and c != _current_cell:
				continue
			var score := -float(path.size())
			if score > best_score:
				best_score = score
				best = {"cell": c, "path": path}
	return best


# --- Per-frame ---------------------------------------------------------------

## The idle decision, by schedule block (phase 3 step 6).
## Transitions land here: a job or facility use under way when
## a block starts finishes first (those states never consult
## the schedule), and the new block applies the moment the
## member next stands idle. The retry timer stops a failed
## need search pathfinding every frame.
func _tick_idle(delta: float) -> void:
	# Suited idle (EVA step 2): no needs, hygiene or petting in the
	# rig — the choices are another EVA job (Main assigns from idle
	# every 2s, so the grace batches external work), unsuiting, or
	# the stranded wait. Non-EVA jobs at priority 3 or below are
	# refused while suited (DESUIT_PRIORITY, Matt 2026-12-15), so
	# the grace expiring here IS the de-suit-before-ordinary-work
	# path: unsuit, then Main offers the job unsuited. A meetable
	# critical need, a sleep block and quitting skip the grace
	# and unsuit at once; otherwise the grace runs and then they go and
	# unsuit. Stranded retries the rack search
	# on its cadence; a quitting stranded member also tries
	# departing suited when an airlock is reachable (suit lost),
	# so a missing rack never traps a fired member aboard.
	if _suited:
		if _stranded:
			thought = "Stranded — no EVA airlock"
			_stranded_retry -= delta
			if _stranded_retry <= 0.0:
				if not _start_unsuit():
					_stranded_retry = STRANDED_RETRY
					if _quitting and not _find_best_airlock().is_empty():
						_stranded = false
						_start_departing()
			return
		if _quitting or schedule_state_now() == ScheduleState.SLEEP:
			_start_unsuit()
			return
		# A critical need skips the grace only when it can be
		# met (same probe and recheck hold as the EVA abort):
		# low HP with no medbay otherwise unsuits between every
		# external job and re-suits for the next, breaking the
		# batching the grace exists for. Unmeetable: stay suited
		# through the grace, Main may hand over more EVA work.
		if _critical_needs_care() and _eva_critical_hold <= 0.0:
			if _critical_need_meetable():
				_start_unsuit()
				return
			_eva_critical_hold = EVA_CRITICAL_RECHECK
		# Entering suited idle with no rack reachable is
		# stranded now, not after the grace: say so at once
		# (the retry cadence in the stranded branch above
		# still unsuits them the moment a rack is reachable,
		# and Main can still assign them EVA work meanwhile).
		if _eva_idle_timer == 0.0 and not _rack_reachable():
			_enter_stranded()
			return
		_eva_idle_timer += delta
		thought = "Suited — awaiting EVA work"
		if _eva_idle_timer >= EVA_IDLE_GRACE:
			_start_unsuit()
		return
	# Waiting for an airlock to leave through.
	if _quitting:
		_leave_retry_timer -= delta
		if _leave_retry_timer <= 0.0:
			_start_departing()
		return
	var block := schedule_state_now()
	if block == ScheduleState.SLEEP:
		# Off duty entirely: seek the bed (or a critical meal /
		# treatment first). No bed free means standing off duty
		# and retrying — never taking a sub-5 job instead, and
		# never washing or petting cats in the small hours. A
		# priority-5 job is Main's to hand over: from idle here,
		# or by waking them out of the bed (the trump).
		_need_retry_timer -= delta
		if _need_retry_timer <= 0.0:
			if try_meet_need("sleep"):
				_need_retry_timer = 0.0
			else:
				_need_retry_timer = 2.0
				thought = "Off duty — no bed free"
		return
	if block == ScheduleState.WORK:
		# Jobs first: Main assigns from idle every 2s. A
		# critical need is met at once; a below-comfort need
		# waits WORK_NEED_WAIT for a job to arrive, and is met
		# only if none did. Comfortable on shift: stand ready —
		# no hygiene, no cat-petting, so idle means assignable.
		# (A bot lands here too and simply stands ready.)
		if _critical_needs_care():
			_work_idle_timer = 0.0
			_need_retry_timer -= delta
			if _need_retry_timer <= 0.0 and not try_meet_need("critical"):
				_need_retry_timer = 2.0
		elif _needs_care():
			_work_idle_timer += delta
			if _work_idle_timer >= WORK_NEED_WAIT:
				_need_retry_timer -= delta
				if _need_retry_timer <= 0.0 and not try_meet_need("comfort"):
					_need_retry_timer = 2.0
			else:
				thought = "On shift"
		else:
			_work_idle_timer = 0.0
		return
	# Free: needs below their Free thresholds (hunger 65,
	# recreation 75, rest 20) before anything else; Main hands
	# over no jobs in this block except a fight or a priority-5
	# kind, from idle here or by interrupting the use (the trump).
	if _free_needs_care():
		_need_retry_timer -= delta
		if _need_retry_timer <= 0.0 and not try_meet_need("free"):
			_need_retry_timer = 2.0
	else:
		if _try_start_brawl(delta):
			return
		# Nothing to do: wash up sometimes, then pet a cat in
		# this room, if one is free.
		_pet_retry_timer -= delta
		if _pet_retry_timer <= 0.0:
			_pet_retry_timer = 2.0
			if _try_coffee():
				if _current_cell == _seat_cell:
					_start_using()
				else:
					state = State.TO_FACILITY
				status_changed.emit()
			elif _try_hygiene():
				if _current_cell == _target_cell:
					_start_using()
				else:
					state = State.TO_FACILITY
				status_changed.emit()
			else:
				_try_start_petting()



func _tick_personalities(delta: float) -> void:
	if is_bot or is_for_sale or state == State.DEAD or state == State.DEPARTING or state == State.LEAVING:
		return
	if _trait == Trait.SLOB and not _suited:
		_slob_timer -= delta
		if _slob_timer <= 0.0:
			_slob_timer = SLOB_MESS_INTERVAL
			if _rooms.room_at(_current_cell) != null:
				_leave_mess(true)
	if _trait == Trait.HEALER:
		_healer_timer -= delta
		if _healer_timer <= 0.0:
			_healer_timer = 0.5
			var my_room := _rooms.room_at(_current_cell)
			if my_room != null:
				for group_name in ["guests", "staff", "traders"]:
					for other in get_tree().get_nodes_in_group(group_name):
						if other == self or not is_instance_valid(other) or not other.is_alive():
							continue
						if other is Guest and other.has_trait(Guest.Trait.DESPERADO):
							continue
						if other is Staff and other.is_bot:
							continue
						var other_room := _rooms.room_at(other.current_cell())
						if other_room != null and other_room.id == my_room.id:
							var before: float = other.health
							other.health = minf(100.0, other.health + HEALER_RATE * 0.5)
							if other.health > before:
								add_opinion_daily("heal", other.agent_id(), agent_id(), 2)


func _tick_floor_sleep(delta: float) -> void:
	rest = minf(100.0, rest + Agent.BED_SLEEP_REFILL_RATE * 0.5 * delta)
	var done := rest >= 100.0
	if _scheduled_sleep:
		done = schedule_state_now() != ScheduleState.SLEEP or ((hunger < CRITICAL_NEED or health < HEALTH_SEEK_THRESHOLD) and _sleep_critical_fallback <= 0.0)
	if done:
		_scheduled_sleep = false
		_use_need = ""
		state = State.IDLE
		thought = "Slept on the floor"
		status_changed.emit()


func _try_start_brawl(delta: float) -> bool:
	# Opinion brawls (Matt, 2026-12-23): Free-block idle only for
	# staff (existing bout scope), encounter roll every 2s, 25%
	# trigger, gates by pairing, 60s pair cooldown.
	if is_bot or is_for_sale or state != State.IDLE or health <= brawl_stop_health():
		return false
	_opinion_brawl_timer -= delta
	if _opinion_brawl_timer > 0.0:
		return false
	_opinion_brawl_timer = 2.0
	if randf() >= BRAWL_TRIGGER_CHANCE:
		return false
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null or my_room.is_airlock:
		return false
	var candidates: Array = []
	for group in ["staff", "guests"]:
		for other in get_tree().get_nodes_in_group(group):
			if other == self or not other.opinion_eligible() or not other.is_alive():
				continue
			if other.health <= other.brawl_stop_health():
				continue
			if other is Staff and other.state != State.IDLE and not (other.state == State.BRAWLING and other._brawl_target == self):
				continue
			if other is Guest and other.state != Guest.State.IDLE and other.state != Guest.State.WANDER and other.state != Guest.State.FIGHTING:
				continue
			if not brawl_gate_open(other) or not brawl_pair_ready(agent_id(), other.agent_id()):
				continue
			var r := _rooms.room_at(other.current_cell())
			if r != null and r.id == my_room.id:
				candidates.append(other)
	if candidates.is_empty():
		return false
	candidates.shuffle()
	_brawl_target = candidates[0]
	_brawl_timer = 0.0
	_melee_repath_timer = 0.0
	_melee_target_cell = NONE_CELL
	_path.clear()
	state = State.BRAWLING
	thought = "Brawling!"
	say("Let's fight!")
	note_brawl_started(agent_id(), _brawl_target.agent_id())
	note_brawl_witnesses(_brawl_target)
	status_changed.emit()
	return true


func _end_brawl(reward: bool) -> void:
	var target = _brawl_target
	_brawl_target = null
	_path.clear()
	if reward and target != null and is_instance_valid(target):
		finish_brawl_outcome(target)
	state = State.IDLE
	status_changed.emit()


func _tick_brawling(delta: float) -> void:
	var target = _brawl_target
	if target == null or not is_instance_valid(target) or not target.is_alive():
		_end_brawl(false)
		return
	if health <= brawl_stop_health() or target.health <= target.brawl_stop_health():
		_end_brawl(true)
		return
	# Same guards as the guest bout tick: partner must still be
	# in this room and available (idle, wandering, or mutually
	# brawling), or the bout ends instead of chasing them across
	# the station (Matt, 2026-12-17).
	var my_room := _rooms.room_at(_current_cell)
	var target_room := _rooms.room_at(target.current_cell())
	if my_room == null or target_room == null or my_room.id != target_room.id:
		_end_brawl(false)
		return
	if target is Guest and target.state != Guest.State.IDLE and target.state != Guest.State.WANDER and target.state != Guest.State.FIGHTING:
		_end_brawl(false)
		return
	if target is Staff and target.state != State.IDLE and target.state != State.BRAWLING:
		_end_brawl(false)
		return
	var partner_targeting_me: bool = (target is Guest and target.state == Guest.State.FIGHTING and target._combat_target == self) or (target is Staff and target.state == State.BRAWLING and target._brawl_target == self)
	var approach: int = _melee_approach(target, partner_targeting_me, delta)
	if approach == MELEE_UNREACHABLE:
		_end_brawl(false)
		return
	if approach == MELEE_APPROACH:
		return
	_brawl_timer -= delta
	if _brawl_timer <= 0.0:
		_brawl_timer = BRAWLER_INTERVAL
		target.take_damage(BRAWLER_DAMAGE, "Beaten to death")


func _physics_process(delta: float) -> void:
	_tick_shout(delta)
	_tick_chat(delta)
	_tick_pops(delta)
	if _grid == null or state == State.DEAD:
		return
	var cell := Vector2i(position / TILE_SIZE)
	if cell != _current_cell and _grid.in_bounds(cell):
		_current_cell = cell
		_update_doors_for_cell(cell)
	_tick_needs(delta)
	_tick_personalities(delta)
	if state == State.DEAD:
		return  # starved this frame; _die already released everything
	_pet_cooldown = maxf(0.0, _pet_cooldown - delta)
	_sleep_critical_fallback = maxf(0.0, _sleep_critical_fallback - delta)
	_eva_critical_hold = maxf(0.0, _eva_critical_hold - delta)
	# A schedule-block change resets the idle timers, so the
	# new block's decision starts clean instead of inheriting
	# a stale need-retry or work-wait from the old block. The
	# work-wait also resets whenever the member is not idle:
	# it only ever measures one continuous idle stretch.
	var block_now := schedule_state_now()
	if block_now != _schedule_state_seen:
		_schedule_state_seen = block_now
		_work_idle_timer = 0.0
		_need_retry_timer = 0.0
	if state != State.IDLE:
		_work_idle_timer = 0.0
	# Walking to a scheduled-sleep bed when the block ends (or
	# a critical need lands) abandons the claim instead of
	# arriving and sleeping into the next block: the sleep
	# use itself wakes at block end (see _tick_using), and
	# the walk there is held to the same rule. The idle
	# decision below then acts on the new block at once.
	if state == State.TO_FACILITY and _scheduled_sleep and (block_now != ScheduleState.SLEEP or ((hunger < CRITICAL_NEED or health < HEALTH_SEEK_THRESHOLD) and _sleep_critical_fallback <= 0.0)):
		_release_all_claims()
		_use_need = ""
		_scheduled_sleep = false
		_use_machine = StationGrid.Machine.NONE
		_meal_kind = ""
		_drink_kind = ""
		_target_cell = NONE_CELL
		state = State.IDLE
		thought = "Sleep shift over" if block_now != ScheduleState.SLEEP else "Woken by a critical need"
		status_changed.emit()
	# A build job whose blueprint was erased (the player cancelled
	# the order) is abandoned, whether the staff member is still
	# walking there or already working on it. Main re-queues the
	# job from the grid on its next rescan only if a blueprint is
	# still there, which it is not, so the job simply ends.
	if not _job.is_empty() and String(_job["kind"]) == "build" and (state == State.TO_JOB or state == State.WORKING):
		if not _grid.has_blueprint(_target_cell):
			_abandon_job("Blueprint removed")
	# Critical need on an EVA job aborts it at once (EVA step 2):
	# come in, unsuit, meet the need — but only when the need
	# can actually be met (Matt playtest 2026-12-16: low HP, no
	# medbay, every EVA assignment aborted the next frame and
	# the member never suited up, while interior jobs, which
	# have no abort check, interrupted fine). An unmeetable
	# critical need holds the abort for EVA_CRITICAL_RECHECK,
	# then re-probes, so treatment built or stocked mid-EVA
	# still pulls them in. Checked every frame in the suit-up
	# and job states; a merely below-comfort need or a sleep
	# block starting does NOT abort — the job finishes first
	# and the idle tick unsuits, like every block transition. A
	# critical need on an interior job (suited or not) keeps the
	# old rule too: finish the job, then meet it.
	if not _job.is_empty() and bool(_job.get("eva", false)) and (state == State.TO_SUIT or state == State.SUITING or state == State.TO_JOB or state == State.WORKING) and _critical_needs_care() and _eva_critical_hold <= 0.0:
		if _critical_need_meetable():
			_abort_eva_for_critical()
		else:
			_eva_critical_hold = EVA_CRITICAL_RECHECK
	# Standing-tile invariant (see Agent._ensure_standing_claim):
	# idle/petting step aside into WANDER (stock/applicant staff
	# only within their dock/airlock room), hunters/fighters
	# step aside through TO_JOB so arrival re-enters the fight,
	# a tantrum walks the path in-state, and collapsed/shut-down/
	# boarding members claim only — they cannot move.
	if state == State.IDLE or state == State.PETTING:
		if _ensure_standing_claim(delta, true, is_for_sale):
			_stop_petting()
			state = State.WANDER
			thought = "Moving aside..."
			status_changed.emit()
	elif state == State.HUNTING or state == State.FIGHTING:
		if _ensure_standing_claim(delta):
			state = State.TO_JOB
			thought = "Moving aside..."
			status_changed.emit()
	elif state == State.TANTRUM:
		_ensure_standing_claim(delta)
	elif state == State.COLLAPSED or state == State.SHUTDOWN or state == State.LEAVING:
		_ensure_standing_claim(delta, false)
	match state:
		State.IDLE:
			_tick_idle(delta)
		State.TO_JOB, State.DEPARTING, State.TO_FACILITY, State.WANDER, State.TO_SUIT, State.TO_UNSUIT:
			_move_along_path(delta)
		State.SUITING:
			_suit_timer -= delta
			if _suit_timer <= 0.0:
				_finish_suiting()
		State.UNSUITING:
			_suit_timer -= delta
			if _suit_timer <= 0.0:
				_finish_unsuiting()
		State.COLLAPSED:
			_tick_collapsed(delta)
		State.TANTRUM:
			_tick_tantrum(delta)
		State.WORKING:
			_work_timer -= delta
			if _work_timer <= 0.0:
				_finish_work()
		State.HUNTING:
			_tick_hunting(delta)
		State.FIGHTING:
			_tick_fighting(delta)
		State.USING:
			_tick_using(delta)
		State.BRAWLING:
			_tick_brawling(delta)
		State.FLOOR_SLEEPING:
			_tick_floor_sleep(delta)
		State.PETTING:
			# Petting a cat: stand still until it runs its course.
			# If the cat left, died, or stopped being pet, it
			# fizzles with no outcome.
			_pet_timer += delta
			var cat = _pet_cat
			if cat == null or not is_instance_valid(cat) or cat.state != Cat.State.PETTING or cat._petter != self:
				_stop_petting()
			elif _pet_timer >= _pet_duration:
				_finish_petting()
		State.LEAVING:
			_depart_timer -= delta
			if _depart_timer <= 0.0:
				_finish_leaving()
		State.SHUTDOWN:
			# Shut down for lack of power: stand still and wait.
			# Power returns through set_powered, which wakes the
			# bot back to IDLE (a fired bot then resumes leaving).
			pass
	queue_redraw()




func _arrive() -> void:
	_path.clear()
	match state:
		State.TO_JOB:
			if not _job.is_empty() and String(_job["kind"]) == "hunt":
				_start_hunting()
			elif not _job.is_empty() and String(_job["kind"]) == "fight":
				_start_fighting()
			else:
				_start_working()
		State.TO_FACILITY:
			_start_using()
		State.TANTRUM:
			if _tantrum_target == NONE_CELL:
				_break_wander_target()
		State.TO_SUIT:
			_start_suiting()
		State.TO_UNSUIT:
			_start_unsuiting()
		State.WANDER:
			state = State.IDLE
			# Stepping off a POI lands idle; the thought names
			# the block in force, and _tick_idle decides next.
			match schedule_state_now():
				ScheduleState.SLEEP:
					thought = "Off duty (sleep shift)"
				ScheduleState.FREE:
					thought = "Off duty (free time)"
				_:
					thought = "Ready to work"
			status_changed.emit()
		State.DEPARTING:
			_start_leaving()


# --- Claims ------------------------------------------------------------------











# --- Pathfinding ---------------------------------------------------------------
## Staff pathfinding ignores air: every FLOOR, DOOR and STAFF_DOOR
## tile is walkable, because staff wear suits. Rebuilt when tiles
## change.





func _validate_path() -> void:
	# NAV_PATH_REVALIDATE_MACHINES_COMBAT (2026-12-29): combat
	# states included — HUNTING/FIGHTING (in-state step-off paths;
	# the cross-room walk itself is TO_JOB) and BRAWLING (melee
	# approach path owned by Agent._melee_approach) must not walk
	# through a machine that completed or was repaired on route.
	if state != State.TO_JOB and state != State.DEPARTING and state != State.TO_FACILITY and state != State.WANDER and state != State.TO_SUIT and state != State.TO_UNSUIT and state != State.TANTRUM and state != State.HUNTING and state != State.FIGHTING and state != State.BRAWLING:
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
			# reason to re-path.
			if not corner_blocked and i == _path.size() - 1 and _grid.get_machine(_path[i]) != StationGrid.Machine.NONE:
				continue
			# Rack trips re-path to the rack spot, not the job
			# cell: _target_cell holds the job through suit-up.
			var target := _eva_dest if (state == State.TO_SUIT or state == State.TO_UNSUIT) else _target_cell
			var path := _path_to(target)
			if path.is_empty() and _current_cell != target:
				if state == State.TO_SUIT:
					_abandon_job("Can't reach the suit rack")
				elif state == State.TO_UNSUIT:
					_release_all_claims()
					_enter_stranded()
				elif state == State.DEPARTING:
					_start_departing()
				elif state == State.TO_FACILITY:
					_release_all_claims()
					_use_need = ""
					_scheduled_sleep = false
					_use_machine = StationGrid.Machine.NONE
					_target_cell = NONE_CELL
					state = State.IDLE
					thought = "Can't reach it"
					status_changed.emit()
				elif state == State.WANDER:
					_release_all_claims()
					_target_cell = NONE_CELL
					state = State.IDLE
					status_changed.emit()
				elif state == State.TANTRUM:
					# Target cut off: drop it; the tantrum tick
					# picks another machine or wanders.
					_release_all_claims()
					_target_cell = NONE_CELL
					_tantrum_target = NONE_CELL
					_path.clear()
				elif state == State.BRAWLING:
					# Drop the stale melee approach and let the next
					# brawl tick re-choose beside the partner (or end
					# the bout MELEE_UNREACHABLE). No job to abandon.
					_path.clear()
					_path_index = 0
					_melee_repath_timer = 0.0
					_melee_target_cell = NONE_CELL
				else:
					# TO_JOB, and HUNTING/FIGHTING whose hunt/fight job
					# is unreachable now: abandon (Main re-queues).
					# Clear the stale path first — _abandon_job does
					# not, and it must never be walked.
					_path.clear()
					_path_index = 0
					_abandon_job("Can't reach it")
			else:
				_path = path
				_path_index = 0
			return




func _on_machines_changed(cells: Array) -> void:
	# The nav solidity of these cells changed (a machine placed,
	# removed, worn out or repaired): refresh just the footprint,
	# the same way a tile change does.
	_refresh_nav_cells(cells)
	# NAV_PATH_REVALIDATE_MACHINES_COMBAT (2026-12-29): re-validate
	# the in-flight path too, like cat/rat/raider always did — a
	# blueprint completing (or a worn machine repaired) on a tile
	# routed THROUGH otherwise gets walked through. Before the
	# rack/fixture checks below, whose early returns would skip
	# it; an abandon/idle transition after this replaces whatever
	# path validation left.
	_validate_path()
	# The rack this member is suiting/unsuiting at was erased (EVA
	# step 2). Before the suit is taken, the job is abandoned
	# cleanly; with the suit taken, suit-up is effectively done and
	# they proceed to the job; walking to unsuit, pick another rack
	# or wait stranded; mid-unsuit, the suit returns to the pool
	# anyway. Never a soft-lock on a missing rack.
	if _rack_cell != NONE_CELL and _grid.get_machine(_rack_cell) != StationGrid.Machine.SUIT_RACK:
		if state == State.TO_SUIT:
			_abandon_job("Suit rack gone")
			return
		if state == State.SUITING:
			_finish_suiting()
			return
		if state == State.TO_UNSUIT:
			_release_all_claims()
			_start_unsuit()
			return
		if state == State.UNSUITING:
			_finish_unsuiting()
			return
	# A fixture the staff member was heading for or working on may
	# be gone, or a machine was built on the tile they are leaving from.
	if state == State.DEPARTING or state == State.LEAVING:
		# A machine was built on the tile this staff member is
		# leaving from: step off and find another spot.
		if _target_cell != NONE_CELL and _grid.get_machine(_target_cell) != StationGrid.Machine.NONE:
			_release_all_claims()
			_start_departing()
		return
	if state == State.TO_JOB or state == State.WORKING:
		if not _job.is_empty() and _job["kind"] == "repair":
			# Only abandon when the machine is actually gone. The
			# old check listed BED, BASIC_TABLE, and ENTERTAINMENT, so
			# a repair on a KITCHEN, VENDING, MEDICAL_BED, or
			# MEDICAL_VENDING was abandoned the moment ANY machine
			# changed anywhere, then re-created and re-assigned,
			# and the staff member looped instead of finishing
			# the repair.
			if _grid.get_machine(_job["cell"]) == StationGrid.Machine.NONE:
				_abandon_job("It is gone!")
		elif not _job.is_empty() and _job["kind"] == "cook":
			# A kitchen that was erased while a staff member was
			# walking to it or cooking in it: abandon, or they
			# would produce a meal from a kitchen that no longer
			# exists.
			if _grid.get_machine(_job["cell"]) != StationGrid.Machine.KITCHEN:
				_abandon_job("It is gone!")
	if state == State.TO_FACILITY or state == State.USING:
		# A fixture the staff member was heading for or using may
		# be gone. This is not a job, so there is no job_failed to
		# emit: just release and go idle, and Main will re-decide.
		if _use_target_gone():
			_release_all_claims()
			_use_need = ""
			_scheduled_sleep = false
			_use_machine = StationGrid.Machine.NONE
			_target_cell = NONE_CELL
			state = State.IDLE
			thought = "It is gone!"
			status_changed.emit()


# --- Doors -------------------------------------------------------------------





# --- Drawing -------------------------------------------------------------------

func _draw() -> void:
	_draw_path()
	_draw_body()
	_draw_name_label()
	# Thought is inspector/People only (Matt, 2026-12-21);
	# only a brief shout (Agent.say) draws overhead.




## Agent sprites in res://assets/agents/, both 32x32 and facing
## right; _draw_agent_sprite (Agent) flips them when the staff
## member moves left or down.
const STAFF_TEXTURE: Texture2D = preload("res://assets/agents/staff.png")
const STAFFBOT_TEXTURE: Texture2D = preload("res://assets/agents/staffbot.png")
const STAFF_EVA_TEXTURE: Texture2D = preload("res://assets/agents/staff_eva.png")  # EVA step 2: the heavy rig, same 32x32 facing-right shape; the PNG must exist in res://assets/agents/ or the preload fails the load, like every agent sprite


func _draw_body() -> void:
	# The sprite is the read now (bot, suited human, or human),
	# tinted only by the room light; no state colours (Matt,
	# 2026-12-14). The suited sprite shows from suit-up start to
	# unsuit finish, matching _suited.
	var texture: Texture2D = STAFFBOT_TEXTURE if is_bot else (STAFF_EVA_TEXTURE if _suited else STAFF_TEXTURE)
	_draw_agent_sprite(texture)


## Bots label with their full designation ("Unit 1") — first
## word alone ("Unit") says nothing. A for-sale bot has no
## name yet, so it labels nothing until adoption.
func _name_label_text() -> String:
	if is_bot:
		return agent_name
	return super._name_label_text()
