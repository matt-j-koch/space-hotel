class_name Guest
extends Agent
## One visiting guest. No direct control: the guest picks what to do from
## its own needs, using the same rule as the design doc's utility AI.
##
## Needs (0-100, 100 = fully satisfied):
##   rest -> BED, hunger -> BASIC_TABLE, recreation -> HOLOVISION / SABACC / HOLO_CHESS / TELESCOPE
## Every need decays over time. When the most urgent need drops below the
## comfort threshold the guest scores every reachable facility of that
## kind and walks to the best one:
##   score = urgency - path_length_in_tiles * DISTANCE_COST
## Urgency is (100 - need), so a starving guest will walk further than a
## merely peckish one. A facility is only scored if its room is breathable
## and a path exists on the guest's own AStarGrid2D.
##
## Reservations (one guest per POI, one guest per stopping tile):
## every guest shares one PoiReservations object, passed in setup().
## A guest claims a facility *and* its tile before it starts walking,
## claims a wander / flee destination tile before walking there, and
## keeps the claim while it is using the facility or standing idle on
## that tile. It releases the claim when it leaves, finishes, aborts,
## or dies. Scoring skips facilities and tiles claimed by another guest,
## so two guests never set off for the same bed, table, or spot.
## Guests may still walk *through* a claimed tile - only stopping there
## is exclusive - so reservations never make a corridor solid and never
## block pathfinding. Wandering never targets a machine tile, so a
## wanderer cannot squat on a bed or table either.
##
## Pathfinding: one AStarGrid2D per guest (the doc's "one grid per agent
## class", starting with just guests). FLOOR in a breathable room is
## walkable, DOOR is walkable if it leads to a breathable room, everything
## else is solid. The nav grid is rebuilt when tiles / rooms change and
## whenever a room flips breathable / not breathable, which the guest
## detects by polling a small breathability signature.
##
## Vacuum: this guest has no suit, so it never paths into vacuum and it
## flees if the room it is in loses air. While in vacuum it loses health;
## in breathable air it slowly recovers. Health reaching 0 means the
## guest collapses (state DEAD) instead of disappearing, so the cause
## stays visible on screen.
##
## Doors: a guest opens a closed door when it steps onto it and closes
## it again when it leaves, but only if it was the one that opened it.
## That makes the air cost of walking through a door real: Atmosphere
## vents through the open door while the guest crosses.

## Airlock: arrival and departure go through shuttles docked at an
## airlock room, a room with a door out to the vacuum and a regular
## door into the station (see shuttle.gd and RoomMap._compute_airlocks).
## A guest arrives by stepping off a shuttle onto a free floor tile
## in the airlock room and claiming it, then walks in through the
## inner door. When its stay timer runs out (or satisfaction hits 0)
## it walks to the airlock room of a docked shuttle, its own if it
## is still there, waits there (LEAVING), and boards when the shuttle
## departs, emitting `departed` so Main can remove it. The shuttle
## stays until every guest it brought is waiting to board, dead, or
## trapped (trying to leave for 45s without reaching an airlock).

signal departed(guest: Guest)
signal died(guest: Guest)  # QUESTS_FACTION_REP: faction death rep + quest outcome, once at death (Main still prunes/alerts the corpse later)
signal paid(amount: int, guest: Guest, category: String)  # ledger category: dining/entertainment/lodging/medical
signal service_completed(category: String, stolen: bool)  # a completed guest service, paid or not (ledger counters)
signal cat_petted
signal tipped(amount: int, guest: Guest)
signal shot_fired(from_pos: Vector2, to_pos: Vector2)

## Payment and satisfaction. Prices are tiered by room quality
## (see room_map.gd): the base price below times the tier
## multiplier of the room the facility is in. Basic 1.0x, Standard
## 1.25x, Comfort 1.5x, Luxury 2.0x: a bed costs 60/75/90/120cr,
## a holovision set 30/38/45/60cr, sabacc 20/25/30/40cr, holo-chess
## is free, a telescope 5/6/8/10cr. The price is locked when a use
## starts, so a tier change mid-use (mess appearing or being
## cleaned) does not change what the guest pays. The room bonus
## locks at use start the same way (Matt, 2026-12-24) and is
## applied on completion.
## A guest arrives with 60-150cr. A bed is paid at check-in, when
## the sleep starts (Matt, 2026-12-14 — hotels charge upfront, and
## the station cannot wait 6-8 game hours for the money); every
## other use pays when it finishes. An aborted sleep is not
## refunded.
## Satisfaction starts at 50 (neutral), 0-100. It rises when a need
## is filled, falls when a need cannot be filled, when a guest flees
## vacuum, and slowly while a need sits very low. Main turns the
## final score into a departure reason; later it can feed reputation.
const PRICE_BED := 60  # a full night's sleep (6-8 game hours, see agent.gd BED_SLEEP_REFILL_RATE)
const PRICE_DINING := 15
const PRICE_HOLOVISION := 30
const PRICE_SABACC := 20
const PRICE_HOLO_CHESS := 0  # free: a chess set costs nothing to play
const PRICE_TELESCOPE := 5
const PRICE_REC_CONSOLE := 20  # base price of a rec console use, before the room-quality tier; guests never use it (staff-only, filtered in _find_best_facility_with_budget), so this is only the base the staff halving in staff.gd works from — staff pay 10cr at Basic
const PRICE_CRYOPOD := 120  # CRYOPOD flat guest price, not tier-scaled (Matt ratified proposal, 2026-12-27)
const CRYOPOD_USE_TIME := 60.0  # seconds inside the pod; exits health + all needs full
const SATISFACTION_CRYOPOD := 15.0
const PRICE_MEDICAL_BED := 25  # base price of a medical bed use, before the room-quality tier
const PRICE_DOUBLE_BED := 80  # a double bed sleeps two, so it costs more than a single bed (60)
const PRICE_JUKEBOX := 10  # a jukebox use: one song, one room of music (Skipper's pick — no price was set in the sheet)
## Drink prices are flat, not tier-scaled: a beer costs 10cr in a
## Basic bar and 10cr in a Luxury one. The bar itself is free to
## sit at; the drink is what costs.
const PRICE_BEER := 10
const PRICE_WINE := 20
const PRICE_LIQUOR := 30
## A dining table itself is free to sit at: what a guest pays for
## is the meal. A kitchen meal costs more and satisfies more than
## a vending meal, and both are base prices, before the dining room
## quality tier multiplies them (see _meal_price). The old dining
## price (15) is kept as the fallback when no meal is in stock.
## A gourmet meal costs more and satisfies most, and can only be
## eaten at an elegant table.
const PRICE_KITCHEN_MEAL := 25
const PRICE_VENDING_MEAL := 10
const PRICE_GOURMET_MEAL := 40
const QUALITY_SCORE_BONUS := 8.0  # facility score per quality tier above Basic, for traders: Luxury beats Basic by 24 points, about 16 tiles of distance. Backpackers and VIPs choose by price instead (see _find_best_facility).
const PRICE_SCORE_WEIGHT := 0.5  # facility score per credit of price, for backpackers (-) and VIPs (+): a 30cr price gap is worth about 10 tiles of walking, so price decides unless the cheaper / dearer option is much further away
const SATISFACTION_PER_USE := 12.0
## Room bonus for a completed use, by room tier (Matt,
## 2026-12-10/12): a dedicated pure room pays by tier, Modest
## rooms give no bonus, and a combo room pays its own bonus
## only to a guest whose purpose demands exactly the needs the
## combo serves (see _use_room_bonus). The combo bonus is one
## step above the dedicated bonus at Comfortable and Top-end
## (Matt, 2026-12-13): the player is choosing whether to target
## specific combos or have general rooms, so targeted customers
## are worth more. A multi-purpose room costs satisfaction
## instead. Indexed by quality_tier
## (0 Modest, 1 Comfortable, 2 Top-end, 3 Renowned); combos
## have no Renowned tier, so their table stops at Top-end.
const SATISFACTION_DEDICATED_BONUS_BY_TIER: Array[float] = [0.0, 6.0, 9.0, 12.0]
const SATISFACTION_COMBO_BONUS_BY_TIER: Array[float] = [0.0, 9.0, 12.0]
const SATISFACTION_MULTI_PURPOSE_MALUS := 5.0  # satisfaction lost per completed use in a multi-purpose room, thought "No dedicated <category> space"
const SATISFACTION_TREATMENT := 6.0  # satisfaction restored by a completed medical treatment: less than the 10 lost to the flee penalty that hurt the guest, so treatment helps but does not outweigh the injury; the dedicated-room bonus does not apply to treatment
## Satisfaction for a completed meal, before the dedicated-room
## bonus. A kitchen meal satisfies more than a vending meal, which
## is the point of paying a cook: 18 vs 8, against 12 for a bed or
## a sabacc game.
const SATISFACTION_KITCHEN_MEAL := 18.0
const SATISFACTION_VENDING_MEAL := 8.0
const SATISFACTION_GOURMET_MEAL := 25.0  # a gourmet meal satisfies most: better food, eaten at an elegant table
## Satisfaction for a drink, on completion at the bar: liquor
## satisfies most, beer least. Drinks are flat-priced, and their
## satisfaction is flat too (no tier scaling).
const SATISFACTION_BEER := 8.0
const SATISFACTION_WINE := 12.0
const SATISFACTION_LIQUOR := 18.0
## Satisfaction for a completed recreation use, before the
## dedicated-room bonus, per entertainment machine: holovision is
## the premium show, sabacc the mid-table game, holo-chess and the
## telescope the cheap quiet options.
const SATISFACTION_HOLOVISION := 18.0
const SATISFACTION_SABACC := 12.0
const SATISFACTION_HOLO_CHESS := 8.0
const SATISFACTION_TELESCOPE := 8.0
const SATISFACTION_JUKEBOX := 12.0  # a jukebox use satisfies like a sabacc game, and starts the room-wide music (see jukebox_played)
## Satisfaction for a completed hygiene use (a non-need boost, not
## a need refill): a shower is the rarer treat, a toilet a small
## lift. Staff and traders get no satisfaction from washing — for
## them it is flavour only — so these consts live here, not in
## agent.gd.
const SATISFACTION_SHOWER := 5.0
const SATISFACTION_TOILET := 2.0
const SATISFACTION_COFFEE := 4.0
const SATISFACTION_CANDLE := 3.0  # candlelit meal/drink (Matt, 2026-12-30)
const SATISFACTION_NUTS := 2.0  # free nut serving with a drink (Matt, 2026-12-30)
const NUTS_HUNGER_FILL := 5.0
## Windows: recreation regained per second per window in the room
## the guest is standing in, up to WINDOW_FUN_MAX. Small on
## purpose: a facility refills recreation at 25/s, so a view is a
## nice-to-have, not a replacement for a rec room.
## Tipping: only guests who leave satisfied (satisfaction >= 50,
## "Left content") or highly satisfied (>= 75, "Left happy") tip.
## The tip is a percentage of what the guest spent on facilities,
## so it scales with both satisfaction and how much they used: rate
## is 10% at satisfaction 50, rising 0.6% per satisfaction point to
## 40% at satisfaction 100. A guest who spent 65cr tips 6cr at
## satisfaction 50, 16cr at 75, and 26cr at 100. The tip comes out
## of the guest's remaining wallet, so a guest who spent everything
## they had cannot tip, however happy they are.
const TIP_MIN_SATISFACTION := 50.0
const TIP_BASE_RATE := 0.10
const TIP_RATE_PER_SATISFACTION := 0.006
const SATISFACTION_FLEE_PENALTY := 10.0
const SATISFACTION_NO_FACILITY_PENALTY := 5.0
const SATISFACTION_ABORT_PENALTY := 5.0
## Dark-room malus (Matt, 2026-12-18): a flat -5 when a
## guest completes a machine use where fixture brightness
## at the guest's cell is below DARK_BRIGHTNESS_THRESHOLD,
## thought "It's dark in here." Flat, not scaled (Matt:
## scaled is too complex). The threshold is low on purpose
## — fairly dim is acceptable, the station does not need
## blazing lights: a full-intensity fixture reads
## 1 - d/11 at BFS depth d, so it clears 0.15 out to 9
## tiles and only the 10th tile (0.091) or a dimmed /
## switched-off / unpowered fixture falls below. Machine
## emission does not count (see
## StationView.fixture_brightness_at). Sampled once at
## completion, never per frame; beds count on waking
## (sleep completion), not at check-in.
const SATISFACTION_DARK_MALUS := 5.0
const DARK_BRIGHTNESS_THRESHOLD := StationGrid.DARK_BRIGHTNESS_THRESHOLD  # shared with the lighting overlay (station_grid.gd) so malus and red tiles cannot drift
## Satisfaction ledger: every change records its cause, so the
## inspector can show a RimWorld-style +/- list (Matt,
## 2026-12-21). Reasons are constants so a typo cannot silently
## split one cause into two keys; the label passed at the call
## site is the specific, player-facing cause ("Kitchen meal",
## "Dark room") the ledger and recent list are keyed by.
const SAT_REASON_USE := "use"  # completed facility use or game
const SAT_REASON_TREATMENT := "treatment"  # completed medical treatment
const SAT_REASON_FLEE := "flee"
const SAT_REASON_NO_FACILITY := "no facility"
const SAT_REASON_ABORT := "abort"
const SAT_REASON_STAFF := "staff"  # staff using a POI in the same room
const SAT_REASON_NOISE := "noise"  # running utility machine in the room
const SAT_REASON_MOOD := "mood"  # near a happy or an angry guest
const SAT_REASON_LIGHT_SLEEPER := "light sleeper"
const SAT_REASON_SOCIALITE := "socialite"
const SAT_REASON_RAT := "rat"
const SAT_REASON_LOW_NEED := "low need"  # a need sitting below 15
const SAT_REASON_CONVERSATION := "conversation"
const SAT_REASON_BAD_FOOD := "bad food"  # the bad-food event
const SAT_REASON_GREENHOUSE := "greenhouse"  # walking through a greenhouse
const SAT_REASON_PET := "pet"  # petting a cat
const SAT_REASON_PERSONALITY := "personality"  # gunslinger kills, brawler bouts, high-roller sabacc aura
const SAT_REASON_DARK := "dark"  # completed a machine use in a dark room (Matt, 2026-12-18)
const SAT_REASON_HOTEL_REFUND := "hotel refund"
const SAT_REASON_BUDGET := "budget"  # settled for a cheaper service to keep the reserve (Matt, 2026-12-28)
const BUDGET_DOWNGRADE_PENALTY := 2.0  # forced downgrade only
const DISTANCE_COST_DISCOUNTED := 0.5  # VIP/Foodie per tile vs DISTANCE_COST 1.5 (Matt, 2026-12-28)
const SAT_RECENT_CAP := 12  # recent satisfaction entries kept for the inspector; older ones drop off (the per-label totals in _sat_ledger keep everything)  # Renowned Hotel: unavailable-service malus cleared after sleeping (Matt, 2026-12-18)
const PERSONALITY_SATISFACTION := 6.0  # Skipper pick: gunslinger kill / brawler bout / high-roller sabacc use
const HEALER_RATE := 1.0  # HP/s to friendly agents in the healer's room (Skipper pick)
const SLOB_MESS_INTERVAL := 30.0
const THIEF_CATCH_CHANCE := 0.5  # Skipper pick, per stolen use with staff in room
const BRAWLER_DAMAGE := 5.0
const BRAWLER_INTERVAL := 2.0
const FLOOR_SLEEP_RATE_FACTOR := 0.5  # drunk floor sleep vs bed refill rate
const SATISFACTION_ASCETIC_BONUS_BY_TIER: Array[float] = [9.0, 6.0, 0.0, -6.0]
## The greenhouse boost: satisfaction for entering a greenhouse
## room, and how long before the same guest can earn it again.
## Small on purpose, like a good conversation (+2): passing
## through greenery is a lift, not a facility.
const GREENHOUSE_BOOST := 2.0
const GREENHOUSE_COOLDOWN := 30.0
## Satisfaction lost per second while a staff member is using a POI
## in the same room as this guest. Guests do not like sharing a room
## with staff on duty; VIPs feel it 1.5x through _add_satisfaction.
const STAFF_PRESENCE_DRAIN := 0.5
# Traits and interactions (see Trait): how guests affect each other
# when they share a room. Rates are satisfaction per second; the
# ticks run every 0.5s, so each tick applies half the rate.
const MOOD_HAPPY_GAIN := 0.15  # near a happy guest (satisfaction >= 75)
const MOOD_ANGRY_DRAIN := 0.25  # near an angry guest (satisfaction < 25); angry wins over happy
const LIGHT_SLEEPER_DRAIN := 0.5  # while another guest uses a facility in the same room
const RAT_SIGHT_DRAIN := 0.5  # while a rat is in the same room; VIPs take 1.5x via _sensitivity, like every other drain
## Utility noise: a guest sharing a room with a running generator or
## life support loses satisfaction, which is what pushes the player
## to put these machines in a staff room instead of a guest room.
## A generator is loud (0.5/s), a life support is a hum (0.25/s),
## a reactor is three times a generator (1.5/s), and they stack per
## machine. Only running machines count (switched on and receiving
## power); a switched-off unit is quiet.
const UTILITY_GENERATOR_DRAIN := 0.5
const UTILITY_LIFE_SUPPORT_DRAIN := 0.25
const UTILITY_REACTOR_DRAIN := 1.5
## Conversations (reworked Matt, 2026-12-22): proximity chats
## overlay activity (see Agent._tick_chat) — guest-guest and
## guest-staff, nobody stops. A good chat bumps recreation and a
## little satisfaction; a bad one lowers both. Guest-guest odds
## keep the old weighted roll (_chat_good_chance below).
const CONVERSATION_GOOD_REC := 15.0  # recreation gained from a good chat (about 150s of decay)
const CONVERSATION_BAD_REC := -10.0  # recreation lost from a bad chat
const CONVERSATION_GOOD_SAT := 2.0  # satisfaction gained from a good chat
const CONVERSATION_BAD_SAT := -3.0  # satisfaction lost from a bad chat
const PET_REC := 15.0  # recreation gained from petting a cat (same as a good chat)
const PET_SAT := 2.0  # satisfaction gained from petting a cat (same as a good chat)
const PET_COOLDOWN := 30.0  # seconds after petting before this guest pets again
const SOCIALITE_GAIN := 0.2  # while sharing a room with any other guest
const GROUP_SCORE_BONUS := 8.0  # facility score for using a facility in the same room as your pair partner


# Needs start part-full and staggered, so the first guest does not
# immediately sprint for one thing. Decay is per second.
# Comfort threshold (above this on every demand, the guest wanders
# instead) is per archetype now, in ARCHETYPE_PARAMS / _comfort.
const NO_SERVICE_IDLE_MIN := 8.0  # BLOCKED_GUEST_WANDER_IDLE (Matt, 2026-12-31): idle pause between no-service wanders
const NO_SERVICE_IDLE_MAX := 15.0
const STRANDED_AFTER := 3.0  # seconds in LEAVING with no shuttle docked at the waiting door before the guest gives up the airlock tile and retries departure: their shuttle left without them, and holding the tile would stop any new shuttle docking there

const VACUUM_DAMAGE := 8.0  # health per second in vacuum

enum State { IDLE, WANDER, TO_FACILITY, USING, FLEEING, DEAD, DEPARTING, LEAVING, ARRIVING, CONVERSING, PETTING, FIGHTING, FLOOR_SLEEPING }  # CONVERSING retired 2026-12-22 (chats overlay activity, Agent._tick_chat); kept so later state values do not shift

## Guest archetypes, under the hood (the Customers tab). Every
## guest is one of these, with a different comfort threshold,
## satisfaction sensitivity, tip rate, and review weight — but
## NOT a different wallet or stay length any more: those come
## from the purpose (see PURPOSE_PARAMS). A Trader is the guest
## you already had (comfort 45, everything at 1.0x). A
## Backpacker is cheap and easy to please; a VIP is rich,
## demanding, and loud: their satisfaction moves 1.5x, they tip
## 1.5x, and their departure moves reputation 3x as much as
## anyone else's. Main picks VIP or not when a guest arrives,
## weighted by reputation; a non-VIP's archetype is the wallet
## band of its purpose (see setup()).
enum Archetype { BACKPACKER, TRADER, VIP }
## Guest traits: quirks that change real behaviour, not just flavour
## text. A guest carries at most MAX_TRAITS of them (see setup).
## Germophobe and
## Foodie filter facilities, Light Sleeper and Socialite react to
## other guests in the same room (see _tick_room_mates), Impulsive
## ignores the budgeting reserve (see _find_best_facility).
enum Trait { NONE, GERMOPHOBE, LIGHT_SLEEPER, FOODIE, SOCIALITE, IMPULSIVE, SLOB, ASCETIC, GUNSLINGER, DESPERADO, THIEF, HEALER, SPACER, MONK, GAMER, BRAWLER, DRUNK, HIGH_ROLLER }
const TRAIT_NAMES: Array[String] = ["", "Germophobe", "Light Sleeper", "Foodie", "Socialite", "Impulsive", "Slob", "Ascetic", "Gunslinger", "Desperado", "Thief", "Healer", "Spacer", "Monk", "Gamer", "Brawler", "Drunk", "High roller"]
## Independent percentage roll per personality (sheet, Matt
## 2026-12-17): percentages sum past 100, so a guest can carry
## several, capped at MAX_TRAITS (Matt, same day). Existing five
## stay 10% each.
const MAX_TRAITS := 2
## Factions (Matt, 2026-12-30; Factions sheet tab): every guest
## is assigned one of the four guest factions at random in
## setup() — no purpose weighting yet, quests/rep come later.
## SPACE_PIRATES is never rolled for a guest; it exists so
## raiders carry a faction identity for the inspector icon.
## Marker FACTIONS.
enum Faction { OUTER_FLEET, RIM_CONFEDERACY, SYMBER_CORPORATION, TIANKONG_ZHI_REN, SPACE_PIRATES }
const FACTION_NAMES: Array[String] = ["Outer Fleet", "Rim Confederacy", "Symber Corporation", "Tiankong Zhi Ren", "Space Pirates"]
const GUEST_FACTION_COUNT := 4  # the first four; pirates are raiders only
## Personality pools per faction (Factions sheet tab): common
## personalities roll more often for members, uncommon less.
## Skipper proposal implemented (Matt suggested 5-10%): +5
## percentage points for common, -5 for uncommon, floored at
## 1% so an uncommon personality never becomes impossible
## (e.g. Outer Fleet Gunslinger 4->9%, Monk 2->1%; Symber
## Desperado 2->7%, Brawler 5->1%). Unlisted personalities
## roll at their sheet chance. Flagged for Matt to retune.
const FACTION_COMMON_BONUS := 5.0  # percentage points
const FACTION_UNCOMMON_PENALTY := 5.0  # percentage points
const FACTION_CHANCE_FLOOR := 1.0  # percent
const FACTION_COMMON_TRAITS := {
	Faction.OUTER_FLEET: [Trait.GUNSLINGER, Trait.DRUNK, Trait.SOCIALITE],
	Faction.RIM_CONFEDERACY: [Trait.SPACER, Trait.IMPULSIVE, Trait.BRAWLER],
	Faction.SYMBER_CORPORATION: [Trait.DESPERADO, Trait.HIGH_ROLLER, Trait.FOODIE],
	Faction.TIANKONG_ZHI_REN: [Trait.HEALER, Trait.THIEF, Trait.ASCETIC],
}
const FACTION_UNCOMMON_TRAITS := {
	Faction.OUTER_FLEET: [Trait.SLOB, Trait.ASCETIC, Trait.MONK],
	Faction.RIM_CONFEDERACY: [Trait.GERMOPHOBE, Trait.FOODIE, Trait.SOCIALITE],
	Faction.SYMBER_CORPORATION: [Trait.ASCETIC, Trait.HEALER, Trait.BRAWLER],
	Faction.TIANKONG_ZHI_REN: [Trait.GUNSLINGER, Trait.DESPERADO, Trait.HIGH_ROLLER],
}
const TRAIT_CHANCES := {Trait.GERMOPHOBE: 10, Trait.LIGHT_SLEEPER: 10, Trait.FOODIE: 10, Trait.SOCIALITE: 10, Trait.IMPULSIVE: 10, Trait.SLOB: 8, Trait.ASCETIC: 5, Trait.GUNSLINGER: 4, Trait.DESPERADO: 2, Trait.THIEF: 5, Trait.HEALER: 5, Trait.SPACER: 5, Trait.MONK: 2, Trait.GAMER: 5, Trait.BRAWLER: 5, Trait.DRUNK: 8, Trait.HIGH_ROLLER: 3}
## Guest archetypes, now under the hood (the Customers tab): an
## archetype is only a set of weights — comfort, satisfaction
## sensitivity, tip rate, review weight. The wallet and stay
## length come from the guest's purpose (below), and a non-VIP
## guest's archetype is the wallet band: a wallet in the bottom
## half of the purpose's range gets Backpacker weights, the top
## half gets Trader weights (see setup()). A VIP is picked by
## reputation in Main and keeps its own wallet (300-450cr).
const ARCHETYPE_PARAMS := {
	Archetype.BACKPACKER: {
		"name": "Backpacker",
		"comfort": 35.0, "sensitivity": 1.0, "tip_multiplier": 0.7,
		"review_weight": 0.7,
	},
	Archetype.TRADER: {
		"name": "Trader",
		"comfort": 50.0, "sensitivity": 1.0, "tip_multiplier": 1.0,
		"review_weight": 1.0,
	},
	Archetype.VIP: {
		"name": "VIP",
		"comfort": 65.0, "sensitivity": 1.5, "tip_multiplier": 1.5,
		"review_weight": 3.0,
	},
}

## Guest purposes (the Customers tab): what the guest came for.
## A purpose sets the wallet range, the stay length, the arrival
## need range, and the demands — the needs the guest actually
## seeks during the stay. The pure purposes (Diner, Gambler, Lodger) are
## quick stops for one immediate need, not people without other
## needs: they leave before another need matters, and they arrive
## lower (10-30) in that one need so they seek it promptly.
## Rest needs Hotel I, recreation needs Gaming I or Liquor I,
## fuel needs Fuel I (see DEMAND_TIERS and
## Main._available_purposes). A purpose whose demand tier is not
## owned never arrives. Wallet bands (Matt, 2026-12-14): the
## floor covers the cheapest satisfied Modest visit, the top
## covers a Trader-band expected Top-End visit. The Trader
## (generalist) wants
## everything, so it needs all three. The enum value is
## GENERALIST, not TRADER: Archetype.TRADER already exists, and
## the two are different things. New purposes are appended so
## existing enum values do not shift.
enum Purpose { DINER, TRUCKER, OVERNIGHT, LEISURE, GENERALIST, GAMBLER, LODGER, REVELLER }
const PURPOSE_PARAMS := {
	Purpose.DINER: {
		"name": "Diner", "wallet_min": 20, "wallet_max": 60,
		"stay_min": 30.0, "stay_max": 60.0,
		"arrival_min": 10.0, "arrival_max": 30.0,
		"demands": ["hunger"],
	},
	Purpose.TRUCKER: {
		"name": "Trucker", "wallet_min": 40, "wallet_max": 100,
		"stay_min": 45.0, "stay_max": 75.0,
		"arrival_min": 20.0, "arrival_max": 50.0,
		"demands": ["hunger", "fuel"],
	},
	Purpose.OVERNIGHT: {
		"name": "Overnight traveller", "wallet_min": 80, "wallet_max": 220,
		"stay_min": 300.0, "stay_max": 420.0,
		"arrival_min": 20.0, "arrival_max": 50.0,
		"demands": ["hunger", "rest"],
	},
	Purpose.LEISURE: {
		"name": "Leisure guest", "wallet_min": 40, "wallet_max": 150,
		"stay_min": 90.0, "stay_max": 120.0,
		"arrival_min": 20.0, "arrival_max": 50.0,
		"demands": ["hunger", "recreation"],
	},
	Purpose.GENERALIST: {
		"name": "Trader", "wallet_min": 110, "wallet_max": 330,
		"stay_min": 240.0, "stay_max": 360.0,
		"arrival_min": 20.0, "arrival_max": 50.0,
		"demands": ["hunger", "rest", "recreation", "fuel"],
	},
	Purpose.GAMBLER: {
		"name": "Gambler", "wallet_min": 30, "wallet_max": 100,
		"stay_min": 60.0, "stay_max": 90.0,
		"arrival_min": 10.0, "arrival_max": 30.0,
		"demands": ["recreation"],
	},
	Purpose.LODGER: {
		"name": "Lodger", "wallet_min": 70, "wallet_max": 120,
		"stay_min": 180.0, "stay_max": 240.0,
		"arrival_min": 10.0, "arrival_max": 30.0,
		"demands": ["rest"],
	},
	Purpose.REVELLER: {
		"name": "Reveller", "wallet_min": 80, "wallet_max": 200,
		"stay_min": 240.0, "stay_max": 360.0,
		"arrival_min": 20.0, "arrival_max": 50.0,
		"demands": ["rest", "recreation"],
	},
}
## Which tier unlocks each demand. Rest needs Hotel I, recreation
## needs Gaming I or Liquor I (either one), fuel needs Fuel I.
## Hunger has no entry: Dining I is free, so everyone can eat.
## Main asks this when it rolls a purpose (see
## _available_purposes); a demand with no entry is always met.
const DEMAND_TIERS := {
	"rest": ["hotel_1"],
	"recreation": ["gaming_1", "liquor_1"],
	"fuel": ["fuel_1"],
}
## The VIP wallet range, separate from any purpose (see setup()).
const VIP_WALLET_MIN := 300
const VIP_WALLET_MAX := 450

var guest_id := -1
var faction: int = Faction.OUTER_FLEET  # rolled in setup(); one of the four guest factions
var faction_rep_snapshot := 0.0  # QUESTS_FACTION_REP: faction rep at arrival; scales discrete negative satisfaction only
var quest_id := 0  # QUESTS_FACTION_REP: 0 = ordinary guest, otherwise the quest that brought them
var quest_role := ""
var free_service := false  # charity guests: services cost nothing and are never stolen
var quest_rep_suppressed := false  # QUEST_NEIGHBOUR_FIXES: released by an abandoned/failed quest; departure moves no faction rep
var archetype: int = Archetype.TRADER
var purpose: int = Purpose.DINER
var satisfaction := 50.0
var _sat_ledger: Dictionary = {}  # satisfaction label String -> total float moved (amount * sensitivity); subtotals add up to the satisfaction change except where the 0-100 clamp cut a gain or penalty short
var _sat_recent: Array = []  # recent entries, oldest first: {"label": String, "amount": float} post-sensitivity; same-label changes aggregate into one running entry (ambient drains and repeated penalties would flood the list), capped at SAT_RECENT_CAP
var credits := 100
var spent := 0
var state: int = State.IDLE
var _comfort := 50.0  # per-archetype comfort threshold, set in setup()
var _sensitivity := 1.0  # per-archetype satisfaction multiplier
var _unavailable_malus := 0.0  # satisfaction actually lost to SAT_REASON_NO_FACILITY, tracked for the Renowned Hotel refund on sleep completion
var _tip_multiplier := 1.0  # per-archetype tip multiplier
var _review_weight := 1.0  # per-archetype reputation weight on departure

var _breath_sig := ""

var _idle_timer := 1.0
var _recheck_timer := 0.0
var _breath_timer := 0.0
var _stay_timer := 120.0  # seconds until the guest wants to leave, set on arrival
var _time_here := 0.0  # seconds since arrival, for the departure log
var _leave_retry_timer := 0.0  # seconds until a failed departure is retried
var _departure_tip := 0  # tip worked out when boarding starts, paid when the guest leaves
var _no_service_idle_timer := 0.0  # remaining idle pause in the no-service wander/idle cycle; re-decides still run every 2s
var _no_service_wander := false  # this wander ends in the long idle pause, not an immediate re-decide/wander
var _no_service_thought := ""  # blocked/broke thought kept through the wander and idle pause
var _decide_on_arrival := false  # set by _step_off_poi(): decide as soon as the step-off walk finishes, instead of pausing like a normal wander
var _last_penalty_time := -100.0  # _time_here of the last no-facility penalty
var _staff_presence_timer := 0.0  # seconds until the next check for staff using a POI in this guest's room
var _utility_timer := 0.0  # seconds until the next check for a running generator / life support in this guest's room
var _greenhouse_timer := 0.0  # seconds until the next greenhouse check (same 0.5s cadence as the other room ticks)
var _last_room = null  # Room the guest was in at the last greenhouse check; null when in no room (space) or before the first check
var _last_room_cell := NONE_CELL  # cell the guest stood on at the last greenhouse check (guards against room rebuilds: a rebuild makes a new Room object for the same room, so a room change only counts as entering when the cell changed too)
var _greenhouse_cooldown := 0.0  # seconds until this guest can earn the greenhouse boost again
var _room_mates_timer := 0.0  # seconds until the next check for other guests in this guest's room (mood, light sleeper, socialite)
var _rat_timer := 0.0  # seconds until the next check for a rat in this guest's room
var _raider_timer := 0.0  # seconds until the next check for a raider in this guest's room
var _traits: Array[int] = []
var hostile := false  # desperado who fired / thief who refused: staff fight jobs target this guest
var weapon_tier := 0
var _slob_timer := SLOB_MESS_INTERVAL
var _healer_timer := 0.0
var _combat_timer := 0.0
var _combat_target = null
var _combat_melee := false
var _use_stolen := false
var _cryopod_rate := 1.0  # need points/sec so this cryopod use lasts CRYOPOD_USE_TIME
var _use_candle_locked := false  # candle on connected surface at use start
var _use_nuts_locked := false  # nut serving taken at drink start
var _use_room_bonus_locked: Dictionary = {"amount": 0.0, "suffix": "", "label": ""}  # room bonus/malus calculated when the use starts (room as the guest found it), applied on completion alongside the locked price (Matt, 2026-12-24); aborted uses never apply it
var _group_id := 0  # 0 means travelling alone; set by the shuttle for the first pair off it
var _group_partner: Guest = null  # the other half of the pair, if any
var _pet_cat: Cat = null  # the cat this guest is petting, if any
var _pet_timer := 0.0  # seconds spent in the current pet
var _pet_duration := 4.0  # how long this pet lasts (3-5s, rolled at the start)
var _pet_cooldown := 0.0  # seconds until this guest can pet again
var _sleeping_cat_cooldown := 0.0  # seconds until seeing a sleeping cat pays again (once a day)
var _sleeping_cat_timer := 0.0  # 1s scan cadence for the sleeping-cat sighting
var _shuttles = null  # ShuttleSystem, passed in setup(): where shuttles are docked, for departures
var _fixture_brightness: Callable  # StationView.fixture_brightness_at, passed in setup() by Main: fixture-only brightness at a cell for the dark-room malus, sampled at use completion. Invalid (tests / no view) means no malus
var shuttle_id := 0  # the shuttle this guest arrived on; 0 means none (their own shuttle is preferred when leaving)
var _waiting_door := NONE_CELL  # the airlock door this guest is waiting at to board; NONE_CELL when not waiting
var _target_door := NONE_CELL  # the airlock door this guest is walking to
var _depart_wait := 0.0  # seconds spent trying to leave without reaching an airlock; past TRAPPED_AFTER the shuttle leaves without them
var _trying_to_leave := false  # true from the first _start_departing() until they board
var _stranded_timer := 0.0  # seconds spent in LEAVING with no shuttle docked at the waiting door; past STRANDED_AFTER the guest gives up the airlock tile and retries departure


# --- Agent overrides -------------------------------------------------------
# Agent (agent.gd) owns the shared machinery; these are the points
# where a guest differs from the base: its id, its air-aware
# walkability, its breathability signature, its air-checked seats,
# and its blue path colour.

## The id this guest claims tiles and facilities under.
func agent_id() -> int:
	return guest_id


func opinion_eligible() -> bool:
	return is_alive()


func is_brawler() -> bool:
	return has_trait(Trait.BRAWLER)


func is_fighting_raider() -> bool:
	return state == State.FIGHTING and not _combat_melee and _combat_target != null and is_instance_valid(_combat_target) and _combat_target.is_in_group("raiders")


func apply_brawl_reward() -> void:
	if is_brawler():
		_add_satisfaction(PERSONALITY_SATISFACTION, SAT_REASON_PERSONALITY, "Good bout")
		recreation = minf(100.0, recreation + 15.0)
		thought = "Good bout!"
	else:
		_add_satisfaction(-6.0, SAT_REASON_PERSONALITY, "Dragged into a brawl")
		thought = "That hurt..."


func has_trait(personality: int) -> bool:
	return _traits.has(personality)


func trait_names_text() -> String:
	var names: Array[String] = []
	for personality in _traits:
		names.append(TRAIT_NAMES[personality])
	return ", ".join(names)


## This guest's faction display name (inspector Overview).
func faction_name() -> String:
	return FACTION_NAMES[faction]


## Personality roll chance (percent) for this guest's faction:
## sheet chance, +FACTION_COMMON_BONUS points if the personality
## is common for the faction, -FACTION_UNCOMMON_PENALTY if
## uncommon, floored at FACTION_CHANCE_FLOOR. FACTIONS.
func _trait_chance(personality: int) -> float:
	var chance := float(TRAIT_CHANCES[personality])
	var common: Array = FACTION_COMMON_TRAITS.get(faction, [])
	var uncommon: Array = FACTION_UNCOMMON_TRAITS.get(faction, [])
	if common.has(personality):
		chance += FACTION_COMMON_BONUS
	elif uncommon.has(personality):
		chance -= FACTION_UNCOMMON_PENALTY
	return maxf(FACTION_CHANCE_FLOOR, chance)


## Monk pays nothing; a broke Thief steals. Budget for facility
## search: effectively unlimited in both cases.
func _payment_budget() -> int:
	if free_service or has_trait(Trait.MONK):
		return 999999
	if has_trait(Trait.THIEF) and credits <= 0:
		return 999999
	return credits


func _is_stolen_use(price: int) -> bool:
	return not free_service and has_trait(Trait.THIEF) and not has_trait(Trait.MONK) and price > 0 and credits < price


## Guests path only through air: no staff doors, no vacuum.
func _nav_key() -> String:
	return "guest"


func _is_nav_walkable(c: Vector2i) -> bool:
	return _is_guest_walkable(c)


## Refresh the breathability signature after a nav rebuild, so the
## guest re-paths when a room it could enter loses air.
func _after_nav_rebuild() -> void:
	_breath_sig = _breathable_signature()


## A seat is usable only when its room has air to breathe.
func _seat_is_breathable(seat: Vector2i) -> bool:
	return has_trait(Trait.SPACER) or _rooms.is_breathable(seat)


## Guests draw their path in blue; staff draw theirs in yellow.
func _path_color() -> Color:
	return Color(0.6, 0.9, 1.0, 0.5)


func setup(station_grid: StationGrid, room_map: RoomMap, reservations: PoiReservations, id: int, guest_archetype: int = Archetype.TRADER, guest_purpose: int = Purpose.DINER, shuttle_system = null, power_system = null, food_system = null, medical_system = null, fixture_brightness: Callable = Callable(), options: Dictionary = {}) -> void:
	_grid = station_grid
	_rooms = room_map
	_reservations = reservations
	guest_id = id
	archetype = guest_archetype
	purpose = guest_purpose
	_shuttles = shuttle_system
	_power = power_system
	_food = food_system
	_medical = medical_system
	_fixture_brightness = fixture_brightness
	# The wallet comes from the purpose (or the VIP range), and a
	# non-VIP guest's archetype is the wallet band: a wallet in
	# the bottom half of the purpose's range gets Backpacker
	# weights, the top half gets Trader weights. So the wallet is
	# drawn here, in setup, before the weights are set — not in
	# spawn_at, which only places the guest and rolls the stay.
	# Any non-VIP archetype passed in (including -1, "pick
	# normally" from Main) is derived from the wallet band; the
	# archetype is not a free choice any more. A VIP keeps its
	# own wallet and weights.
	# Faction first (Matt, 2026-12-30): it weights the personality
	# rolls below. QUESTS_FACTION_REP: Main rolls it weighted by
	# faction reputation (or forces it for quest guests) and passes
	# the arrival rep snapshot; direct setup (tests) falls back to
	# uniform. Registered with the opinion store so guest pairs
	# start at their factions' relation offset
	# (FACTION_OPINION_OFFSETS in agent.gd); staff/trader carry
	# no faction.
	faction = int(options.get("faction", randi() % GUEST_FACTION_COUNT))
	faction = clampi(faction, 0, GUEST_FACTION_COUNT - 1)
	faction_rep_snapshot = float(options.get("faction_rep", 0.0))
	quest_id = int(options.get("quest_id", 0))
	quest_role = String(options.get("quest_role", ""))
	free_service = bool(options.get("free_service", false))
	register_opinion_faction(guest_id, faction)
	_traits.clear()
	for personality in TRAIT_CHANCES:
		if randf() * 100.0 < _trait_chance(int(personality)):
			_traits.append(int(personality))
	# Cap at MAX_TRAITS: shuffle-keep rather than first-rolled, so
	# no personality is favoured by TRAIT_CHANCES order. The trim
	# only bites on a 3+ roll (~8% of guests), costing each sheet
	# percentage at most about a point.
	if _traits.size() > MAX_TRAITS:
		_traits.shuffle()
		_traits.resize(MAX_TRAITS)
	# Quest guests can arrive with a required personality (the
	# wounded gunslingers of Provide Backup): forced traits are
	# guaranteed, trimming rolled traits to keep the cap.
	var forced_traits: Array = options.get("traits", [])
	for forced in forced_traits:
		var personality: int = int(forced)
		if not _traits.has(personality):
			if _traits.size() >= MAX_TRAITS:
				_traits.remove_at(_traits.size() - 1)
			_traits.append(personality)
	var pparams: Dictionary = PURPOSE_PARAMS[purpose]
	if archetype == Archetype.VIP:
		credits = randi_range(VIP_WALLET_MIN, VIP_WALLET_MAX)
	else:
		credits = randi_range(int(pparams["wallet_min"]), int(pparams["wallet_max"]))
		var midpoint: int = (int(pparams["wallet_min"]) + int(pparams["wallet_max"])) / 2
		archetype = Archetype.BACKPACKER if credits <= midpoint else Archetype.TRADER
	if has_trait(Trait.HIGH_ROLLER) and archetype != Archetype.VIP:
		var midpoint_hr: int = (int(pparams["wallet_min"]) + int(pparams["wallet_max"])) / 2
		credits = maxi(credits, randi_range(midpoint_hr + 1, int(pparams["wallet_max"])))
		archetype = Archetype.TRADER
	# Renowned Casino / Lounge (Matt, 2026-12-18): guest
	# wallets doubled, arrival-time only. The archetype was
	# derived from the undoubled roll above, so doubling does
	# not push everyone into Trader weights; a VIP doubles
	# too (600-900cr). Monk still zeroes after this.
	if _rooms != null and _rooms.has_renowned("Casino / Lounge"):
		credits *= 2
	if has_trait(Trait.MONK):
		credits = 0
	if options.has("wallet"):
		credits = maxi(0, int(options["wallet"]))
	var params: Dictionary = ARCHETYPE_PARAMS[archetype]
	_comfort = params["comfort"]
	_sensitivity = params["sensitivity"]
	_tip_multiplier = params["tip_multiplier"]
	_review_weight = params["review_weight"]
	if has_trait(Trait.MONK):
		_review_weight *= 3.0
	_grid.tiles_changed.connect(_on_tiles_changed)
	_grid.door_state_changed.connect(_on_tiles_changed)
	_grid.machines_changed.connect(_on_machines_changed)
	_grid.blueprints_changed.connect(_on_blueprints_changed)
	_rooms.rooms_changed.connect(_on_rooms_changed)
	add_to_group("guests")  # other guests check this group for mood, noise and company
	_rebuild_nav()


func archetype_name() -> String:
	return String(ARCHETYPE_PARAMS[archetype]["name"])


func purpose_name() -> String:
	return String(PURPOSE_PARAMS[purpose]["name"])


## The guest's visible type label: the purpose, with VIP
## appended when the guest is one ("Overnight traveller · VIP").
## Used by the status line, the People tab, and the departure
## log, so the three always agree.
func type_label() -> String:
	var label := purpose_name()
	if archetype == Archetype.VIP:
		label += " · VIP"
	return label


## The needs this guest actually seeks, from its purpose's
## demands. "fuel" is a demand for the arrival gate only (the
## guest's shuttle needs it); it is not a need bar, so it is
## left out here. Staff always have all three (see staff.gd);
## a guest only has the ones its purpose lists.
## True when this guest's purpose demands the named need
## ("rest" / "hunger" / "recreation"). UI seam: Main puts
## per-need demanded flags on the guest record so the
## inspector and People tab grey out bars for needs the
## guest does not have.
func demands_need(need: String) -> bool:
	return _demands().has(need)


func _demands() -> Array[String]:
	var out: Array[String] = []
	var listed: Array = PURPOSE_PARAMS[purpose]["demands"]
	for demand in listed:
		var d := String(demand)
		if d == "rest" or d == "hunger" or d == "recreation":
			out.append(d)
	return out


## _decide(), the budgeting reserve and the affordability check
## all work down _needs_by_urgency(); a guest only has the
## needs its purpose demands, so the list is filtered here.
## Staff and traders use the base version (all three needs).
func _needs_by_urgency() -> Array:
	var all_needs: Array = super._needs_by_urgency()
	var demands: Array[String] = _demands()
	var out: Array = []
	for need_entry in all_needs:
		var entry: Array = need_entry
		if demands.has(String(entry[0])):
			out.append(entry)
	return out


func review_weight() -> float:
	return _review_weight


## Pair this guest with another (first pair off a shuttle): the two prefer
## facilities in the same room as each other (see GROUP_SCORE_BONUS).
func set_group(group_id: int, partner: Guest) -> void:
	_group_id = group_id
	_group_partner = partner


## Place the guest on a cell (world position = tile centre).
## stay_override is the shuttle's shared stay length, in seconds:
## every guest off one shuttle stays the same length, so the group
## starts leaving together. -1 means roll one from the purpose
## (used when a guest is spawned without a shuttle).
func spawn_at(cell: Vector2i, stay_override: float = -1.0) -> void:
	_current_cell = cell
	position = _cell_centre(cell)
	reset_physics_interpolation()  # spawn placement: no glide from origin
	_rebuild_nav()  # force this tile traversable, even if it is vacuum
	# Arriving guests step off a shuttle into the airlock room, so
	# they claim the floor tile they are standing on. There is no
	# POI to claim any more, just the floor tile.
	_claim_tile_only(cell)
	if stay_override > 0.0:
		_stay_timer = stay_override
	else:
		# Stay length is per purpose now (the Customers tab): a
		# Diner passes through in 30-60s, an Overnight traveller
		# stays 300-420s. A VIP's stay is by type too.
		_stay_timer = randf_range(float(PURPOSE_PARAMS[purpose]["stay_min"]), float(PURPOSE_PARAMS[purpose]["stay_max"]))
	# Arrivals are not identical: each guest shows up with different
	# needs, so the first thing they seek is different too. Only
	# the purpose's demands start low: a Diner arrives hungry,
	# not tired, and the needs it does not have sit at 100 (not
	# a concern) instead of decaying to 0 unnoticed.
	var demands: Array[String] = _demands()
	var pparams: Dictionary = PURPOSE_PARAMS[purpose]
	var arrival_min: float = float(pparams["arrival_min"])
	var arrival_max: float = float(pparams["arrival_max"])
	rest = randf_range(arrival_min, arrival_max) if demands.has("rest") else 100.0
	hunger = randf_range(arrival_min, arrival_max) if demands.has("hunger") else 100.0
	recreation = randf_range(arrival_min, arrival_max) if demands.has("recreation") else 100.0
	# Personalities were rolled independently in setup() (wallet
	# traits must land before archetype derivation).
	hostile = false
	_slob_timer = SLOB_MESS_INTERVAL
	health = 100.0
	satisfaction = 50.0
	# The wallet was drawn in setup() (from the purpose range, or
	# the VIP range); it is not re-rolled here, so the archetype
	# derived from it in setup() stays consistent.
	spent = 0
	_last_penalty_time = -100.0
	_time_here = 0.0
	_idle_timer = 1.0
	# Just stepped off the shuttle: wait in the airlock until the
	# whole manifest has disembarked, then proceed into the station
	# together (see _process, State.ARRIVING). The stay timer is
	# paused while arriving, so the group starts their stay together.
	state = State.ARRIVING
	thought = "Waiting for the others..."
	queue_redraw()
	status_changed.emit()


func stay_seconds_left() -> float:
	return maxf(0.0, _stay_timer)


## QUESTS_FACTION_REP: the quest that brought this guest is over
## (protected long enough / raiders beaten), so they head home.
func force_depart() -> void:
	if state == State.DEAD or state == State.DEPARTING or state == State.LEAVING:
		return
	_stay_timer = 0.0
	_start_departing()


func time_here_seconds() -> float:
	return _time_here


func is_alive() -> bool:
	return state != State.DEAD


# The tile the guest is standing on. Staff, rats and raiders all
# have this accessor; the guest was missing it, so any code that
# called guest.current_cell() (the raider's target search, for
# example) failed at runtime with "Nonexistent function
# 'current_cell' in base 'Node2D (Guest)'".


func status_line() -> String:
	# The name leads: "Mara Voss · Overnight traveller · Germophobe".
	# The label is the purpose now (the guest type), not the
	# archetype, which is under the hood; a VIP still shows, as
	# "Overnight traveller · VIP" (see type_label()). When no name
	# was assigned (tests that build a guest directly), the type
	# leads.
	var label := type_label()
	if not agent_name.is_empty():
		label = agent_name + " · " + label
	if not _traits.is_empty():
		label += " · " + trait_names_text()
	if _group_id > 0:
		label += " · Pair"
	return "%s: Rest %d  Hunger %d  Fun %d  |  HP %d  Sat %d  Cr %d  |  Stay %ds  |  %s" % [
		label, int(rest), int(hunger), int(recreation), int(health),
		int(satisfaction), credits, int(_stay_timer), thought,
	]


## CRYOPOD_GUEST_ONLY (Matt, 2026-12-27): guests may use a
## cryopod for rest or health; staff and the trader use the
## Agent list, which never contains it, so they are prohibited
## however hungry/tired/hurt they are.
func _machines_for_need(need_name: String) -> Array[int]:
	var machines := super._machines_for_need(need_name)
	if need_name == "rest" or need_name == "health":
		machines.append(StationGrid.Machine.CRYOPOD)
	return machines


func _use_refill_rate() -> float:
	if _use_machine == StationGrid.Machine.CRYOPOD:
		return _cryopod_rate
	return super._use_refill_rate()


## Base price of a facility kind, before the room-quality tier.
## Recreation has no single price any more: this returns the
## cheapest paid recreation base price, the sabacc table's, which
## is what the "Can't afford fun" thought shows when no usable
## recreation facility exists at all. (Holo-chess is free, but a
## room with only a holo-chess set is usable and affordable, so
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
		StationGrid.Machine.REC_CONSOLE:
			return PRICE_REC_CONSOLE
		StationGrid.Machine.BAR:
			return PRICE_BEER  # the cheapest drink: the bar is usable from 10cr
		StationGrid.Machine.JUKEBOX:
			return PRICE_JUKEBOX
		StationGrid.Machine.MEDICAL_BED:
			return PRICE_MEDICAL_BED
		StationGrid.Machine.CRYOPOD:
			return PRICE_CRYOPOD
	return 0


## Satisfaction for a completed use of one machine kind, before
## the dedicated-room bonus. Beds and dining use the generic
## per-use gain; each entertainment machine has its own.
func _satisfaction_for_machine(machine: int) -> float:
	match machine:
		StationGrid.Machine.HOLOVISION:
			return SATISFACTION_HOLOVISION
		StationGrid.Machine.SABACC:
			return SATISFACTION_SABACC
		StationGrid.Machine.HOLO_CHESS:
			return SATISFACTION_HOLO_CHESS
		StationGrid.Machine.TELESCOPE:
			return SATISFACTION_TELESCOPE
		StationGrid.Machine.JUKEBOX:
			return SATISFACTION_JUKEBOX
	return SATISFACTION_PER_USE


## Satisfaction for a completed drink of `drink_kind` ("beer" |
## "wine" | "liquor"), at the bar: liquor satisfies most, beer
## least. Flat, like the drink prices.
func _satisfaction_for_drink(drink_kind: String) -> float:
	match drink_kind:
		"liquor":
			return SATISFACTION_LIQUOR
		"wine":
			return SATISFACTION_WINE
	return SATISFACTION_BEER


## Flat price of a drink of `drink_kind`: beer 10, wine 20,
## liquor 30. Drinks are not tier-scaled, so this ignores the room.
func _drink_price(drink_kind: String) -> int:
	match drink_kind:
		"liquor":
			return PRICE_LIQUOR
		"wine":
			return PRICE_WINE
	return PRICE_BEER


## Price of using the facility at `cell`: the base price times the
## quality-tier multiplier of the room it is in. A facility in a
## room with no tier costs the base price. For hunger, the price is
## the cheapest meal currently in stock at that table (a vending
## meal when one is in stock, otherwise a kitchen meal): the dining
## table itself is free, the meal is what costs. When no food
## system is attached (tests) it falls back to the old dining price.
func _price_for_cell(cell: Vector2i, need_name: String) -> int:
	if _grid.get_machine(cell) == StationGrid.Machine.CRYOPOD:
		return PRICE_CRYOPOD  # flat, like drinks: no tier scaling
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


## The best meal this guest can have at the dining table `cell`,
## given `budget` and the meal stock. At an elegant table, a
## gourmet meal is preferred (it satisfies most), but only when one
## is in stock and the guest can afford it out of their budget;
## otherwise a kitchen meal, then a vending meal. At a plain
## dining table, kitchen then vending only: a gourmet meal can
## never be eaten at a plain table. Returns {} when no meal at
## this table is available and affordable. {"kind": "gourmet" |
## "kitchen" | "vending", "price": int}.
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


## The best drink this guest can have at the bar `cell`, given
## `budget` and the drink stock. Liquor is preferred (it satisfies
## most), then wine, then beer — but only when one is in stock and
## the guest can afford it out of their budget. Drinks are flat
## (not tier-scaled), so the price is the drink's own. Returns {}
## when no drink at this bar is available and affordable, so the
## bar is skipped entirely: a bar with no drinks is not recreation
## at all. {"kind": "liquor" | "wine" | "beer", "price": int}.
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
## breathable, not worn, and its service open — a closed
## facility is not available, so it prices nothing and
## reserves nothing; health has no bar and is always open),
## or -1 when no usable facility of this
## kind exists at all. For hunger, a usable facility needs a meal
## in stock: a dining table with no food is not a meal, so when
## both stocks are empty there is nothing to reserve money for.
func _cheapest_usable_price(need_name: String) -> int:
	if need_name == "hunger" and _food != null:
		if _food.kitchen_stock() <= 0 and _food.vending_stock() <= 0 and _food.gourmet_stock() <= 0:
			return -1
	if need_name == "health" and _medical != null and _medical.supplies() <= 0:
		# A cryopod still prices treatment with no supplies.
		var has_cryopod := false
		for c in _grid.machine_cells():
			if _grid.get_machine(c) == StationGrid.Machine.CRYOPOD and _is_machine_usable(c) and not _grid.is_worn(c):
				has_cryopod = true
				break
		if not has_cryopod:
			return -1
	var wants := _machines_for_need(need_name)
	var cheapest := -1
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue  # a multi-tile machine is one POI, priced once
		if not wants.has(_grid.get_machine(c)):
			continue
		# Staff-only machines (crew bunk, rec console) are not guest
		# facilities: a crew bunk prices at 0cr, so counting it here
		# would make the cheapest rest price 0 and hide that the guest
		# cannot afford a real bed.
		if StationGrid.is_staff_only(_grid.get_machine(c)):
			continue
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		if _grid.is_worn(c):
			continue
		# Closed for the night (or in a staff-only room a
		# guest can never enter): not an available facility,
		# so it does not set the cheapest price, the reserve
		# for other needs, or the can't-afford thought.
		if not _rooms.is_guest_service_open_at_cell(c, need_name):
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


## Cheapest price of any usable facility of this kind: what the
## "Can't afford food (19cr, have 8cr)" thought shows, and what
## the broke-guest check uses. A guest who cannot afford even the
## cheapest bed cannot afford any bed. Falls back to the base
## price when no usable facility of this kind exists at all.
func _cheapest_price_for_need(need_name: String) -> int:
	var cheapest := _cheapest_usable_price(need_name)
	return cheapest if cheapest >= 0 else _base_price_for_need(need_name)


## Credits to keep aside for the guest's other needs: the cheapest
## usable facility for each other need that currently needs
## filling. Needs with no usable facility at all cost nothing to
## reserve for. This is the budgeting rule: a guest with 65cr who
## needs sleep and food keeps 15cr aside for the cheapest meal,
## so they can spend at most 50cr on the bed, a Comfort bed, not
## a Luxury one, and still eat afterwards.
func _reserve_for_other_needs(need_name: String) -> int:
	var reserve := 0
	for need_entry in _needs_by_urgency():
		var other: String = need_entry[0]
		var other_urgency: float = need_entry[1]
		if other == need_name:
			continue
		if other_urgency <= 100.0 - _comfort:  # reserve only for needs below comfort
			continue
		var cheapest := _cheapest_usable_price(other)
		if cheapest >= 0:
			reserve += cheapest
	return reserve


func departure_reason() -> String:
	if satisfaction <= 0.0:
		return "Stormed out (satisfaction 0), spent %dcr" % spent
	var label := ""
	if satisfaction >= 75.0:
		label = "Left happy"
	elif satisfaction >= 50.0:
		label = "Left content"
	elif satisfaction >= 25.0:
		label = "Left disappointed"
	else:
		label = "Left angry"
	var urgent: Array = _most_urgent_need()
	var worst_need: String = urgent[0]
	var worst_value := _need_value(worst_need)
	if worst_value < 40.0:
		return "%s: %s still low (%d), spent %dcr" % [
			label, _need_label(worst_need), int(worst_value), spent,
		]
	return "%s, spent %dcr" % [label, spent]


## The tip this guest will leave, in credits. 0 when the guest is
## not satisfied, spent nothing, or has nothing left in their wallet.
## Worked out once, when boarding starts (_start_leaving), so the
## amount in the thought text and in the departure log cannot drift
## apart while the guest waits at the airlock.
func _calculate_tip() -> int:
	if satisfaction < TIP_MIN_SATISFACTION or spent <= 0:
		return 0
	var rate := TIP_BASE_RATE + (satisfaction - TIP_MIN_SATISFACTION) * TIP_RATE_PER_SATISFACTION
	var tip := int(spent * rate * _tip_multiplier)
	return mini(tip, credits)


## The tip worked out for this departure (0 until boarding starts).
func departure_tip() -> int:
	return _departure_tip




func _physics_process(delta: float) -> void:
	_tick_shout(delta)
	_tick_chat(delta)
	_tick_pops(delta)
	if _grid == null or _rooms == null:
		return
	if state == State.DEAD:
		queue_redraw()
		return

	if state != State.IDLE and state != State.WANDER and state != State.PETTING:
		# Left the waiting cycle (facility, fleeing, departing,
		# fighting...): no stale pause on the next blocked decide.
		_no_service_idle_timer = 0.0
		_no_service_wander = false
		_no_service_thought = ""
	_current_cell = Vector2i((position / TILE_SIZE).floor())
	_update_doors_for_cell(_current_cell)
	_tick_air_and_health(delta)
	if state == State.DEAD:
		queue_redraw()
		return
	_tick_needs(delta)
	_tick_breath_check(delta)
	_tick_staff_presence(delta)
	_tick_utility_noise(delta)
	_tick_room_mates(delta)
	_tick_rats(delta)
	_tick_raiders(delta)
	_tick_greenhouse(delta)
	_tick_personalities(delta)
	_tick_mousetrap()
	if state == State.DEAD:
		queue_redraw()
		return
	_tick_sleeping_cat(delta)
	_time_here += delta
	_pet_cooldown = maxf(0.0, _pet_cooldown - delta)
	# Time spent trying to leave without reaching an airlock: past
	# 45 seconds the shuttle leaves without this guest (see
	# ShuttleSystem.TRAPPED_AFTER). It only counts while the guest
	# is actually trying to leave, and resets once they board.
	if _trying_to_leave and state != State.LEAVING:
		_depart_wait += delta

	# The stay timer is soft: it keeps ticking while the guest is
	# walking to or using a facility, but it never interrupts a use.
	# It only starts a departure from IDLE / WANDER, or from _decide()
	# after a use finishes. It is paused while arriving, so guests
	# off one shuttle start their (shared) stay together once they
	# are all in the airlock.
	if state != State.DEPARTING and state != State.LEAVING and state != State.FLEEING and state != State.ARRIVING:
		_stay_timer -= delta
		if _stay_timer <= 0.0 and (state == State.IDLE or state == State.WANDER):
			_start_departing()

	# Satisfaction 0 means leave immediately, unlike the stay timer:
	# this interrupts walking to or using a facility, mid-use, with
	# no payment for the unfinished use — except a bed, which was
	# already paid at check-in and is not refunded (Matt,
	# 2026-12-14). Fleeing vacuum takes
	# priority, so a guest in vacuum flees first and departs once
	# it is back in air, via _decide(). The retry timer stops this
	# spinning every frame if no shuttle is docked: _start_departing()
	# already waits 5 seconds on failure, this gates the retry to 3.
	_leave_retry_timer -= delta
	if satisfaction <= 0.0 and _leave_retry_timer <= 0.0:
		if state != State.DEAD and state != State.DEPARTING and state != State.LEAVING and state != State.FLEEING:
			# A hurt guest gets treatment before storming out: do
			# not interrupt them here. _decide() (via the IDLE
			# recheck, or after the current use finishes) checks
			# health first and sends them to a medical bed if one
			# is available, and departs them if not. Without this,
			# a guest walking to a bed, or lying on one, is yanked
			# off it the moment satisfaction hits 0 from the flee
			# penalty. A guest already in treatment is protected
			# even once their health crosses back above the seek
			# threshold (90) while healing: the use only completes
			# at its fill target (100 for health), so a guest at 90
			# HP is still on the bed and must finish, not leave at
			# 90. _use_need is set to
			# "health" when the bed is claimed, so it covers both
			# the walk there and the use itself.
			var in_treatment := (state == State.TO_FACILITY or state == State.USING) and _use_need == "health"
			if health >= HEALTH_SEEK_THRESHOLD and not in_treatment:
				_leave_retry_timer = 3.0
				thought = "Had enough, leaving!"
				say("I'm leaving!")
				_start_departing()

	# Stranded in the airlock: the guest reached LEAVING, but the
	# shuttle at their door has gone (it left without them, or the
	# airlock was rebuilt). Holding the tile forever would stop any
	# new shuttle docking at this airlock, and the guest would never
	# board. After a short grace period, give the tile up and retry
	# departure from the station instead.
	if state == State.LEAVING and _waiting_door != NONE_CELL:
		if _shuttles != null and not _shuttles.is_docked_at(_waiting_door):
			_stranded_timer += delta
			if _stranded_timer > STRANDED_AFTER:
				_stranded_timer = 0.0
				_abandon_airlock()
		else:
			_stranded_timer = 0.0

	# Standing-tile invariant: a stationary guest holds the
	# claim on the tile under them, or steps aside when another
	# agent already claimed it as a destination (see
	# Agent._ensure_standing_claim). Arriving/boarding guests
	# claim only — stepping aside would break the manifest wait
	# or the boarding spot.
	if state == State.IDLE or state == State.PETTING:
		if _ensure_standing_claim(delta):
			_stop_chat()
			_stop_petting()
			state = State.WANDER
			thought = "Moving aside..."
			status_changed.emit()
	elif state == State.ARRIVING or state == State.LEAVING:
		_ensure_standing_claim(delta, false)
	match state:
		State.IDLE:
			_idle_timer -= delta
			_no_service_idle_timer = maxf(0.0, _no_service_idle_timer - delta)
			_recheck_timer -= delta
			if _recheck_timer <= 0.0:
				_recheck_timer = 2.0
				# Health is not one of the three needs, so it is
				# checked here too: a hurt guest with comfortable
				# needs still re-decides every 2s, so if the first
				# attempt at a medical bed failed (the bed was
				# claimed, briefly unpowered, or its room had just
				# lost air) the guest retries once it frees up,
				# instead of sitting hurt and idle while the bed
				# sits empty.
				if _most_urgent_need()[1] >= 100.0 - _comfort or health < HEALTH_SEEK_THRESHOLD:
					_decide()
			if _idle_timer <= 0.0 and state == State.IDLE:
				if _no_service_idle_timer > 0.0:
					# Still in the no-service pause: the 2s recheck
					# above is what picks up a freed service.
					_idle_timer = _no_service_idle_timer
				elif not _no_service_thought.is_empty():
					# Pause over: decide again — still no service
					# means another wander, a freed one is used.
					_decide()
				# Idle with nothing urgent: pet a cat in this room
				# if one is free, else wander. (Chats overlay
				# activity now; they are not an idle activity.)
				elif not _try_start_petting():
					_start_wander()
		State.WANDER, State.TO_FACILITY, State.FLEEING, State.DEPARTING:
			_move_along_path(delta)
		State.USING:
			_tick_using(delta)
		State.FIGHTING:
			_tick_combat(delta)
		State.FLOOR_SLEEPING:
			_tick_floor_sleep(delta)
		State.ARRIVING:
			# Just stepped off the shuttle: wait in the airlock
			# until the whole manifest has disembarked (or the
			# shuttle gave up on the rest), then proceed into the
			# station together. The stay timer is paused while
			# arriving, so the group starts their stay together.
			if _shuttles == null or _shuttles.is_fully_disembarked(shuttle_id):
				state = State.IDLE
				_idle_timer = 0.5
				thought = "Looking around..."
				status_changed.emit()
		State.PETTING:
			# Petting a cat: stand still until it runs its course.
			# If the cat left, died, or stopped being pet, it
			# fizzles with no outcome. If the stay ran out
			# mid-pet, end it and head for the airlock instead.
			_pet_timer += delta
			var cat = _pet_cat
			if cat == null or not is_instance_valid(cat) or cat.state != Cat.State.PETTING or cat._petter != self:
				_stop_petting()
			elif _pet_timer >= _pet_duration:
				_finish_petting()
			elif _stay_timer <= 0.0:
				_stop_petting()
				_start_departing()
		# LEAVING just waits: there is no timer any more. The guest
		# boards when their shuttle departs (see board_shuttle),
		# which happens once every guest on it is accounted for.

	queue_redraw()


# --- Needs -----------------------------------------------------------------















## A dedicated room that is also clean: the dedicated satisfaction
## bonus (and the score bonus that draws guests to it) only applies
## when no mess sits in the room. A messy private room is still a
## private room for VIP refusal, which uses _is_dedicated_room
## directly, but it earns no bonus until staff clean it.
func _is_dedicated_and_clean(cell: Vector2i, machine: int) -> bool:
	return _is_dedicated_room(cell, machine) and not _room_has_mess(cell)


## True when this guest's purpose demands exactly the needs a
## combo room serves (see RoomMap.COMBOS), so the combo is
## targeting this kind of guest. The comparison uses the raw
## PURPOSE_PARAMS demands, fuel included: a Trucker (hunger +
## fuel) does not match the Diner combo (hunger), and the Trader
## generalist matches no combo. Set equality, so purposes added
## later match by their demand set with no new code here.
func _purpose_matches_combo(room: RoomMap.Room) -> bool:
	var listed: Array = PURPOSE_PARAMS[purpose]["demands"]
	if listed.size() != room.served_needs.size():
		return false
	for demand in listed:
		if not room.served_needs.has(String(demand)):
			return false
	return true


## The room bonus (or malus) for a completed use of `machine`
## for `need` in the room at `cell`, as {"amount": float,
## "suffix": String, "label": String}: suffix for the completion
## thought, label for the satisfaction ledger entry. The bonus keys
## on the need the room's label serves (Matt, 2026-12-13): a
## use filling a served need in a pure room pays by tier
## (Modest nothing); in a combo room it pays the combo bonus
## instead, only to a guest whose purpose exactly matches the
## combo, and a non-matching guest gets no bonus and no malus.
## A use filling a need the label does not serve costs
## SATISFACTION_MULTI_PURPOSE_MALUS with the thought naming the
## missing dedicated space; need-based labelling means that
## now happens in multi-purpose rooms, but the path stays
## general. Mess suspends either bonus, judged when the use
## starts (Matt, 2026-12-24): mess appearing mid-use does not
## revoke a bonus the guest sat down to, and cleaning mid-use
## does not grant one. The
## malus is about dedication, not cleanliness, so mess does
## not change it. Treatment and hygiene earn no room bonus
## and pay no malus.
func _use_room_bonus(cell: Vector2i, machine: int, need: String) -> Dictionary:
	var none := {"amount": 0.0, "suffix": "", "label": ""}
	if need == "health" or need.is_empty() or machine == StationGrid.Machine.CRYOPOD:  # flat +15, no room bonus/malus
		return none
	var room := _rooms.room_at(cell)
	if room == null:
		return none
	if not room.served_needs.has(need):
		var category := RoomMap.category_for_machine(machine)
		if category.is_empty():
			return none
		return {"amount": -SATISFACTION_MULTI_PURPOSE_MALUS,
			"suffix": " (No dedicated %s space)" % category,
			"label": "No dedicated %s space" % category}
	if not _is_dedicated_and_clean(cell, machine):
		return none
	if room.is_combo:
		if room.quality_tier < 0 or not _purpose_matches_combo(room):
			return none
		var combo_amount: float = SATISFACTION_ASCETIC_BONUS_BY_TIER[room.quality_tier] if has_trait(Trait.ASCETIC) else SATISFACTION_COMBO_BONUS_BY_TIER[room.quality_tier]
		return {"amount": combo_amount,
			"suffix": " (private room!)" if combo_amount > 0.0 else "",
			"label": _room_bonus_label(room)}
	if room.quality_tier < 0:
		return none
	var amount: float = SATISFACTION_ASCETIC_BONUS_BY_TIER[room.quality_tier] if has_trait(Trait.ASCETIC) else SATISFACTION_DEDICATED_BONUS_BY_TIER[room.quality_tier]
	return {"amount": amount,
		"suffix": " (private room!)" if amount > 0.0 else "",
		"label": _room_bonus_label(room)}


func _room_has_mess(cell: Vector2i) -> bool:
	var room := _rooms.room_at(cell)
	if room == null:
		return false
	for c in room.cells:
		if _grid.has_mess(c):
			return true
	return false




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


## Ledger label for a room bonus/malus: the room's own label
## ("Comfortable Dining") names tier and type in one go. An
## ascetic's reversed table can make it negative at Renowned,
## so theirs reads as the trait, not a "bonus".
func _room_bonus_label(room: RoomMap.Room) -> String:
	if has_trait(Trait.ASCETIC):
		return "Ascetic in a %s" % room.label
	return "%s room bonus" % room.label


## Ledger label for the current completed use: the specific
## thing used (meal tier, drink, machine), not the coarse
## reason. Renowned Dining's doubling is named so a +36
## kitchen meal explains itself.
func _use_sat_label() -> String:
	if _use_need == "hunger" and not _meal_kind.is_empty():
		var meal_label := "%s meal" % _meal_kind.capitalize()
		if _rooms != null and _rooms.has_renowned("Dining"):
			meal_label += " (Renowned Dining, doubled)"
		return meal_label
	if _use_machine == StationGrid.Machine.CRYOPOD:
		return "Cryopod"
	if _use_need == "health":
		return "Medical treatment"
	if _use_need == "rest":
		match _use_machine:
			StationGrid.Machine.DOUBLE_BED:
				return "Slept in a double bed"
			StationGrid.Machine.CREW_BUNK:
				return "Slept in a crew bunk"
			_:
				return "Slept in a bed"
	if _use_machine == StationGrid.Machine.BAR and not _drink_kind.is_empty():
		return _drink_kind.capitalize()
	match _use_machine:
		StationGrid.Machine.HOLOVISION:
			return "Holovision"
		StationGrid.Machine.SABACC:
			return "Sabacc game"
		StationGrid.Machine.HOLO_CHESS:
			return "Holo-chess game"
		StationGrid.Machine.TELESCOPE:
			return "Telescope"
		StationGrid.Machine.JUKEBOX:
			return "Jukebox"
		StationGrid.Machine.BAR:
			return "Drink at the bar"
	return "Used %s" % _need_label(_use_need)


## All satisfaction changes go through here, so an archetype's
## sensitivity applies to gains and penalties alike. A VIP feels
## everything 1.5x, a backpacker 0.8x, a trader 1.0x. The `reason`
## is required (no default) so a call site cannot silently skip
## the ledger, and the ledger records the amount that actually
## moved the number — amount * sensitivity — not the raw amount.
## `label` is the specific cause the inspector shows; it falls
## back to the reason. `components` optionally splits one change
## into separately-labelled entries ({"label", "amount"} dicts
## summing to `amount`): a meal and its room bonus read as two
## RimWorld thoughts, but satisfaction still moves once.
## QUESTS_FACTION_REP: discrete negative events scale by the
## arrival faction-rep snapshot (1 - rep/200). Ambient drains
## (low need, staff presence, noise, mood, light sleeper, rat)
## deliberately do not: scaling a continuous drain would spiral.
## Positive changes never scale.
func _faction_scaled_amount(amount: float, reason: String) -> float:
	if amount >= 0.0:
		return amount
	if reason in [SAT_REASON_STAFF, SAT_REASON_NOISE, SAT_REASON_MOOD,
			SAT_REASON_LIGHT_SLEEPER, SAT_REASON_RAT, SAT_REASON_LOW_NEED,
			SAT_REASON_SOCIALITE, SAT_REASON_GREENHOUSE]:
		return amount
	return amount * QuestSystem.negative_satisfaction_multiplier(faction_rep_snapshot)


func _add_satisfaction(amount: float, reason: String, label: String = "", components: Array = []) -> void:
	# Scale negative components individually: a meal (+18) in a
	# multi-purpose room (-5) is a positive net change with a
	# discrete negative part, and only that part scales.
	var adjusted_components: Array = []
	var adjusted_amount := amount
	if components.is_empty():
		adjusted_amount = _faction_scaled_amount(amount, reason)
	else:
		adjusted_amount = 0.0
		for component in components:
			var entry: Dictionary = component
			var adjusted := _faction_scaled_amount(float(entry["amount"]), reason)
			adjusted_components.append({"label": String(entry["label"]), "amount": adjusted})
			adjusted_amount += adjusted
	var scaled: float = adjusted_amount * _sensitivity
	var before := satisfaction
	satisfaction = clampf(satisfaction + scaled, 0.0, 100.0)
	# Ledger entries: one per component when the caller split
	# the change (base use + room bonus), else one for the whole
	# change under its label. Satisfaction itself moved once,
	# above, so splitting entries cannot change the total or
	# the clamp behaviour.
	if adjusted_components.is_empty():
		_record_sat_entry(label if not label.is_empty() else reason, scaled)
	else:
		for component in adjusted_components:
			var entry: Dictionary = component
			_record_sat_entry(String(entry["label"]), float(entry["amount"]) * _sensitivity)
	# Renowned Hotel bookkeeping: remember what unavailable
	# services actually cost (post-sensitivity, post-clamp),
	# so completing a sleep can refund exactly that.
	if reason == SAT_REASON_NO_FACILITY and scaled < 0.0:
		_unavailable_malus += before - satisfaction
	# No satisfaction pop (Matt, 2026-12-29): it shared the
	# reputation icon and read as reputation. The reputation
	# pop fires once, at boarding, in _start_leaving.


## Record one ledger entry: per-label total plus the recent
## list. Every source aggregates into a single running entry
## per label wherever it sits in the list, moved to the top
## on each occurrence — ambient ticks interleaving (Happy
## company / Light sleeper disturbed, Matt's screenshot
## 2026-12-23) and repeated discrete penalties (the
## no-facility penalty every 10s, "No private food free" x4,
## 2026-12-24) both used to flood the list with duplicate
## lines when only consecutive same-label entries coalesced.
## One line per cause, ordered by latest occurrence, like a
## RimWorld thoughts list. Zero entries are skipped. Totals
## and net are unaffected: _sat_ledger accumulates every
## amount either way.
func _record_sat_entry(entry_label: String, scaled_amount: float) -> void:
	if is_zero_approx(scaled_amount):
		return
	_sat_ledger[entry_label] = float(_sat_ledger.get(entry_label, 0.0)) + scaled_amount
	for i in _sat_recent.size():
		var existing: Dictionary = _sat_recent[i]
		if String(existing["label"]) == entry_label:
			existing["amount"] = float(existing["amount"]) + scaled_amount
			_sat_recent.remove_at(i)
			_sat_recent.append(existing)
			return
	_sat_recent.append({"label": entry_label, "amount": scaled_amount})
	while _sat_recent.size() > SAT_RECENT_CAP:
		_sat_recent.pop_front()


## Renowned Hotel Room (Matt, 2026-12-18): the accumulated
## unavailable-service malus is cleared after sleeping.
## Called on sleep completion (bed waking and drunk floor
## sleep alike); without a Renowned Hotel the malus stays
## tracked, so a later sleep under the buff still refunds
## it. The refund divides sensitivity back out, because the
## tracked amount is what actually moved.
func _refund_unavailable_malus() -> void:
	if _unavailable_malus <= 0.0:
		return
	if _rooms == null or not _rooms.has_renowned("Hotel Room"):
		return
	var amount := _unavailable_malus
	_unavailable_malus = 0.0
	_add_satisfaction(amount / _sensitivity, SAT_REASON_HOTEL_REFUND, "Renowned Hotel refund")


## Dark-room malus (Matt, 2026-12-18), applied at machine
## use completion — facility use in _tick_using (beds on
## waking, treatment included), hygiene in _finish_hygiene,
## games in finish_game: flat -SATISFACTION_DARK_MALUS
## through _add_satisfaction, so archetype sensitivity
## scales it like every other satisfaction change (a VIP
## feels -7.5). Brightness is fixture-only at the guest's
## own cell, sampled once here; machine emission is
## excluded by the view, so a glowing holovision in a
## black room still counts as dark. Returns the thought
## suffix to append to the completion thought, "" when lit
## (or when no brightness source was injected, the test
## fallback). Staff and the trader never call this: no
## satisfaction to lose. Floor sleep is not a machine use
## and does not call it either.
func _dark_malus_suffix() -> String:
	if not _fixture_brightness.is_valid():
		return ""
	var brightness: float = float(_fixture_brightness.call(_current_cell))
	if brightness >= DARK_BRIGHTNESS_THRESHOLD:
		return ""
	_add_satisfaction(-SATISFACTION_DARK_MALUS, SAT_REASON_DARK, "Dark room")
	return " (It's dark in here.)"


## Fuel (Matt, 2026-12-15): a Trucker's shuttle being fueled
## is part of the visit — +6 satisfaction when the pump fills
## it, -6 when it cannot (no pump, no stock, pump down).
## Main calls this once per trucker shuttle, after the fill
## attempt. Modest on purpose: fuel is one service among the
## visit, not the whole review.
const SATISFACTION_FUELED := 6.0
const SAT_REASON_FUEL := "fuel"

func note_shuttle_fueled(fueled: bool) -> void:
	if purpose != Purpose.TRUCKER:
		return
	_add_satisfaction(SATISFACTION_FUELED if fueled else -SATISFACTION_FUELED, SAT_REASON_FUEL, "Shuttle fueled" if fueled else "No fuel for the shuttle")
	thought = "Shuttle fueled" if fueled else "No fuel for the shuttle!"


func _tick_needs(delta: float) -> void:
	# Only the purpose's demands decay: a Diner does not get
	# tired or bored, an Overnight traveller does not get bored.
	# The needs a guest does not have stay at 100 (see
	# spawn_at), so they never drain satisfaction either.
	var demands: Array[String] = _demands()
	if not demands.has("rest"):
		# Rest never decays for this guest, so decay_rest() never
		# runs to expire a coffee buff; tick its timer here (no
		# debt: rest is pinned at 100 for non-rest purposes).
		tick_coffee_expiry(delta)
	# While using a facility the target need is refilled in _tick_using;
	# the other two keep decaying, so a long sleep still leaves the
	# guest hungry afterwards.
	if state != State.USING:
		if demands.has("rest"):
			decay_rest(delta)
		if demands.has("hunger"):
			hunger = maxf(0.0, hunger - Agent.hunger_decay_rate(hunger) * delta)
		if demands.has("recreation"):
			recreation = maxf(0.0, recreation - Agent.fun_decay_rate(recreation) * delta)
	else:
		if _use_need != "rest" and demands.has("rest"):
			decay_rest(delta)
		if _use_need != "hunger" and demands.has("hunger"):
			hunger = maxf(0.0, hunger - Agent.hunger_decay_rate(hunger) * delta)
		if _use_need != "recreation" and demands.has("recreation"):
			recreation = maxf(0.0, recreation - Agent.fun_decay_rate(recreation) * delta)
	# Windows: a room with a view is entertaining in itself. A guest
	# standing in a room with windows regains a little recreation,
	# +0.5/s per window up to +2.0/s. Small on purpose: a facility
	# refills at 25/s, so windows are a nice-to-have, not a
	# replacement for a rec room.
	var room := _rooms.room_at(_current_cell)
	if room != null and room.window_count > 0:
		var boost := minf(float(room.window_count) * WINDOW_FUN_PER_WINDOW, WINDOW_FUN_MAX)
		recreation = minf(100.0, recreation + boost * delta)
	# A need sitting very low slowly eats satisfaction, so a guest
	# who cannot get food for a long time leaves unhappy even if
	# nothing dramatic happened. Only the demands count: a Diner
	# is not unhappy for being tired, because rest is not what
	# they came for.
	var lowest := 100.0
	var lowest_need := ""
	for d in demands:
		if d == "rest" and coffee_consequences_paused():
			continue
		if _need_value(d) < lowest:
			lowest = _need_value(d)
			lowest_need = d
	if lowest < 15.0:
		_add_satisfaction(-0.25 * delta, SAT_REASON_LOW_NEED, "Critical %s" % _need_label(lowest_need))


# --- Air / health ----------------------------------------------------------

func _cell_is_breathable(c: Vector2i) -> bool:
	if not _grid.in_bounds(c):
		return false
	if has_trait(Trait.SPACER):
		return true
	if _grid.get_tile(c) == StationGrid.Tile.DOOR:
		return _door_leads_to_breathable(c)
	return _rooms.is_breathable(c)


func _door_leads_to_breathable(c: Vector2i) -> bool:
	for d in DIRS:
		if _rooms.is_breathable(c + d):
			return true
	return false


func _tick_air_and_health(delta: float) -> void:
	if has_trait(Trait.SPACER):
		return
	# Vacuum hurts, and the guest flees as soon as the air goes,
	# not only when health is low. Breathable air does NOT heal:
	# the only way to restore health is a medical bed. A guest who
	# fled a breach stays hurt until they are treated, which is
	# what makes the medical bed matter.
	if not _cell_is_breathable(_current_cell):
		health -= VACUUM_DAMAGE * _damage_factor() * delta
		if health <= 0.0:
			health = 0.0
			_die("Died in vacuum")
			return
		if state != State.FLEEING:
			_start_fleeing()


func _die(reason: String) -> void:
	if state == State.DEAD:
		return
	state = State.DEAD
	died.emit(self)
	_path.clear()
	thought = reason
	_stop_chat()  # dying ends any chat
	_stop_petting()  # dying ends any pet; the cat goes back to wandering
	# Release the facility, but hold the tile the body is lying on:
	# the old code released everything, so another guest could claim
	# the same POI and stop on the corpse's tile. Main prunes dead
	# guests every few seconds, which frees the tile again.
	_release_all_claims()
	_claim_current_tile()
	_close_my_doors()
	status_changed.emit()


# --- Reservations ----------------------------------------------------------
# Claim-then-release: claim the new destination first, then free the
# old one. No other guest can decide in between (single-threaded),
# and a failed claim leaves the old claim intact, so the guest is
# never left standing on an unclaimed tile it meant to keep.









# --- Decisions -------------------------------------------------------------

## BLOCKED_GUEST_WANDER_IDLE (Matt, 2026-12-31): a guest with no
## service available (blocked or broke) wanders to a spot, idles
## there 8-15s, then wanders again — continuous wandering read as
## bouncing around. The 2s IDLE recheck still re-decides through
## the pause, so a freed service is picked up promptly; this
## helper is the still-no-service arm of that re-decide: stay put
## while the pause runs. Returns false when the pause is over or
## this tile is no place to wait (airlock rooms, where chats never
## start, or a tile another agent holds), leaving the caller to
## wander as before.
func _wait_no_service_idle() -> bool:
	if _no_service_idle_timer <= 0.0:
		return false
	var room := _rooms.room_at(_current_cell)
	if room == null or room.is_airlock or room.is_eva_airlock or room.is_cargo_dock:
		return false
	if not _claim_current_tile():
		return false
	state = State.IDLE
	_idle_timer = _no_service_idle_timer
	thought = _no_service_thought
	status_changed.emit()
	return true


func _decide() -> void:
	if state == State.DEAD:
		return
	_decide_on_arrival = false  # the step-off decision is being made now, so the flag is consumed
	if not has_trait(Trait.SPACER) and not _cell_is_breathable(_current_cell):
		_start_fleeing()
		return
	# A guest whose stay is over leaves, even if they are hurt:
	# the stay timer is the visit, and treatment does not extend
	# it. Health still outranks storming out (satisfaction 0) --
	# a hurt guest who was already unhappy gets treated instead
	# of leaving angry -- but only while their stay still has
	# time left. If no medical bed is free, affordable, or
	# stocked, fall through to the satisfaction check below.
	# Fleeing stays first: a guest in a non-breathable cell
	# flees, and a bed is only offered in a breathable room, so
	# nobody goes to a bed in a dangerous room.
	if _stay_timer <= 0.0:
		_start_departing()
		return
	if health < HEALTH_SEEK_THRESHOLD:
		if _try_medical_bed():
			status_changed.emit()
			return
	if satisfaction <= 0.0:
		_start_departing()
		return

	# Work down the needs, most urgent first. A need only counts if
	# it is below the comfort threshold, and the list is sorted, so
	# once one need is comfortable the rest are too. If the top need
	# has no free / affordable / reachable facility, try the next
	# need that needs filling instead of idling on the blocked one.
	# Only if every need that needs filling is blocked does the
	# guest give up, get the no-facility penalty once, and wait.
	var needs := _needs_by_urgency()
	var first_need: String = needs[0][0]
	if needs[0][1] < 100.0 - _comfort:
		# Content, nothing urgent: pet a cat in this room
		# instead of wandering, if one is free.
		if _try_start_petting():
			status_changed.emit()
			return
		thought = "Content, wandering"
		_no_service_idle_timer = 0.0
		_no_service_wander = false
		_no_service_thought = ""
		_start_wander()
		return

	for need_entry in needs:
		var need_name: String = need_entry[0]
		var urgency: float = need_entry[1]
		if urgency < 100.0 - _comfort:
			break
		if has_trait(Trait.DRUNK) and need_name == "rest" and not has_trait(Trait.GAMER):
			_start_floor_sleep()
			return
		# Try the best facility, then the next best, and so on. A claim
		# can fail if another guest took it after scoring, so retry with
		# that cell excluded instead of giving up on the need.
		var excluded: Array[Vector2i] = []
		for attempt in 3:
			var best := _find_best_facility(need_name, urgency, excluded)
			if best.is_empty():
				break
			var cell: Vector2i = best["cell"]
			var machine: int = best["machine"]
			# Adjacent-seat machines (sabacc, holo-chess, holovision,
			# dining, telescope, kitchen) claim a shared POI slot plus a specific seat tile; the
			# agent walks to the seat, not onto the POI. On-tile
			# machines claim the POI cell as before.
			var seat: Vector2i = best.get("seat", cell)
			var claimed := false
			if StationGrid.uses_footprint_tile(machine):
				# A bed is used on-tile, but on one footprint tile:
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
				if bool(best.get("budget_downgrade", false)):
					_add_satisfaction(-BUDGET_DOWNGRADE_PENALTY, SAT_REASON_BUDGET, "Settled to stay in budget")
					thought += " (Saving for %s)" % String(best.get("saving_for", "later"))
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
				if is_instance_valid(_group_partner) and _group_partner.is_alive():
					var partner_room := _rooms.room_at(_group_partner._current_cell)
					if partner_room != null and room != null and partner_room.id == room.id:
						thought += " (together)"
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
	if archetype == Archetype.VIP:
		thought = "No private %s free" % _need_label(first_need)
	if _any_worn_facility(first_need):
		thought = "%s needs repair" % _need_label(first_need)
	# Trait blockers, told apart from the other failures: a
	# germophobe only says this when there is an affordable facility
	# that is messy, and a foodie only when there is an affordable
	# dining room below Comfort, so the thought means the trait is
	# the reason, not the price.
	if has_trait(Trait.GERMOPHOBE) and _any_messy_facility(first_need):
		thought = "Too messy in here!"
	if has_trait(Trait.FOODIE) and first_need == "hunger" and _any_low_tier_facility(first_need):
		thought = "Nothing good enough to eat!"
	# No meal in stock: there is a dining table the guest could sit
	# at, but the kitchen and the vending machines have not produced
	# a meal. The table is not the problem, the food is. This comes
	# after the trait thoughts, so a missing meal is reported as
	# missing food, not as mess or a low tier.
	if first_need == "hunger" and _no_meal_in_stock():
		thought = "No food ready!"
	# No medical supplies: there is a medical bed the guest could
	# lie on, but the vending machines have not produced a supply.
	# This comes after the hunger check, so a missing meal is
	# reported as missing food, not as missing supplies.
	if health < HEALTH_SEEK_THRESHOLD and _no_medical_supplies():
		thought = "No medical supplies!"
	if _any_unaffordable_facility(first_need):
		thought = "Can't afford %s (%dcr, have %dcr)" % [
			_need_label(first_need), _cheapest_price_for_need(first_need), credits,
		]
	# Closed: facilities for the first need exist and would
	# be usable, but every one's service is shut right now.
	# This is the root cause, so it overrides the thoughts
	# above (the helpers already skip closed facilities, so
	# unaffordable/messy/no-stock cannot be about a closed
	# room). The guest wanders while waiting like any blocked
	# guest (BLOCKED_GUEST_WANDERS below), and the
	# no-facility penalty below applies as usual (once per
	# 10s): closed is the station failing to provide, and
	# an exhausted guest suffers for it by design. The
	# need-under-15 satisfaction drain also keeps running.
	var first_need_closed := _all_facilities_closed(first_need)
	if first_need_closed:
		thought = _closed_thought(first_need)
	# Broke: if the guest cannot afford any facility that fills a
	# need that needs filling, they wander around instead of
	# standing in one spot retrying the same decision. No
	# no-facility penalty here either: being broke is the guest's
	# problem, not the station failing to provide, and a traveller
	# with no money left just looks around until their stay ends.
	# If wandering finds no free tile in 10 tries, fall through to
	# the idle path below instead.
	if not first_need_closed and not _can_afford_any_needed_facility():
		_release_all_claims()
		# Broke, so nothing to do: pet a cat in this room
		# instead of wandering, if one is free.
		if _try_start_petting():
			status_changed.emit()
			return
		if not thought.begins_with("Can't afford"):
			thought = "Can't afford anything else"
		_no_service_thought = thought
		# Still in the idle pause of the wander/idle cycle: stay
		# put (stepping off a POI/seat first) instead of bouncing.
		if _no_service_idle_timer > 0.0:
			# Stepping off starts its own wander/use; returning here
			# keeps _start_wander below from re-rolling over it.
			if _step_off_poi() or _wait_no_service_idle():
				return
		_start_wander()
		# WANDER_DIVERSION_NOT_BLOCKED: _start_wander may divert to
		# coffee/hygiene (TO_FACILITY, or USING at once when already
		# seated) instead of wandering. That is a successful outcome
		# for a broke guest, not a fallthrough: accepting only WANDER
		# sent them into _penalize_no_facility (-5, contradicting
		# no-penalty-for-broke) and _release_all_claims dropped the
		# coffee/toilet claim just taken (cup consumed, no buff).
		if state == State.WANDER or state == State.TO_FACILITY or state == State.USING:
			if state == State.WANDER:
				_no_service_wander = true
				thought = _no_service_thought
			status_changed.emit()
			return
	_penalize_no_facility(first_need, first_need_closed)
	_release_all_claims()
	# Never idle on a POI this guest is not using: after finishing a
	# use, _decide() failing here is exactly how a guest ended up
	# sitting on a bed it had just used, blocking it for everyone
	# else. Step off it first; only if there is nowhere to step to
	# does the guest claim the tile it is standing on. _step_off_poi
	# decides for itself whether this tile is a POI or a seat for
	# one, so a guest left standing on a dining-table seat steps
	# off it instead of idling there and blocking the next diner.
	if _step_off_poi():
		status_changed.emit()
		return
	# Nothing to do for this need: pet a cat in this room
	# instead of waiting, if one is free.
	if _try_start_petting():
		status_changed.emit()
		return
	# BLOCKED_GUEST_WANDERS (Matt, 2026-12-30): a blocked guest
	# wanders like a broke one instead of idling in place — they
	# drift through the station, chat-eligible, then idle
	# 8-15s re-deciding every 2s (BLOCKED_GUEST_WANDER_IDLE),
	# so a freed service is picked up during the pause. The blocked thought ("No food free" etc.) is
	# preserved over the wander/coffee/hygiene thoughts
	# _start_wander sets, so the reason for waiting stays legible.
	# Wander targets already exclude airlocks, so a fresh guest
	# deciding from the airlock walks inside (the earlier
	# BLOCKED_GUEST_LEAVES_AIRLOCK fix); _leave_airlock_to_wait
	# stays as the fallback when wandering finds no tile.
	var blocked_thought := thought
	_no_service_thought = blocked_thought
	# BLOCKED_GUEST_WANDER_IDLE: still in the idle pause — stay
	# put through the 2s re-decides instead of wandering again.
	if _wait_no_service_idle():
		return
	_start_wander()
	# USING too (WANDER_DIVERSION_NOT_BLOCKED): a blocked guest
	# already seated at a coffee table starts drinking inside
	# _start_wander; overwriting that to IDLE below cancelled the
	# cup with no buff while still holding the claim.
	if state == State.WANDER or state == State.TO_FACILITY or state == State.USING:
		thought = blocked_thought
		if state == State.WANDER:
			_no_service_wander = true
		status_changed.emit()
		return
	if _leave_airlock_to_wait():
		status_changed.emit()
		return
	# Do not stop on a tile another guest holds. This matters when
	# _decide() interrupted the guest mid-walk (target fixture gone,
	# path invalidated): its current tile may be a POI tile another
	# guest is using, and _claim_current_tile() failing is the signal.
	if _claim_current_tile():
		state = State.IDLE
		_idle_timer = 3.0
	else:
		_move_off_occupied_tile()
	status_changed.emit()


## Try to go to a medical bed. Called from _decide() before the
## needs list, because health outranks every need. Returns false
## when no medical bed is free, affordable, or stocked (or the
## guest cannot reach one): the caller then falls through to the
## normal needs instead of waiting. Mirrors the facility-claim
## part of _decide()'s loop, for the one need that is not in
## _needs_by_urgency().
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


## True if the guest can afford at least one facility that fills a
## need that currently needs filling. Used in _decide(): a guest who
## cannot afford anything wanders instead of standing around.
func _can_afford_any_needed_facility() -> bool:
	if free_service or has_trait(Trait.MONK) or (has_trait(Trait.THIEF) and credits <= 0):
		return true
	for need_entry in _needs_by_urgency():
		var need_name: String = need_entry[0]
		var urgency: float = need_entry[1]
		if urgency < 100.0 - _comfort:
			break
		if credits >= _cheapest_price_for_need(need_name):
			return true
	return false


## True when facilities for `need_name` exist that would
## otherwise be usable (on, powered, breathable, not worn,
## not staff-only, not in a staff-only room) but every one
## of them is closed right now. Price, stock, claims and
## reachability are deliberately ignored: this tells the
## closed thought apart from no-facility, worn, no-stock
## and can't-afford. Health has no bar, so it is never
## closed. A facility in a staff-only room counts neither
## way: a guest could never use it, open or shut.
func _all_facilities_closed(need_name: String) -> bool:
	if not RoomMap.SERVICE_NEEDS.has(need_name):
		return false
	var wants := _machines_for_need(need_name)
	var found := false
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue  # a multi-tile machine is one POI
		if not wants.has(_grid.get_machine(c)):
			continue
		if StationGrid.is_staff_only(_grid.get_machine(c)):
			continue
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		if _grid.is_worn(c):
			continue
		var room := _rooms.room_at(c)
		if room == null or room.is_staff_only:
			continue
		found = true
		if _rooms.is_service_open(room, need_name):
			return false
	return found


## The thought for a need whose every facility is closed,
## named for the service bar (Food / Rest / Fun) rather
## than a room type: the closed room might be a Tavern, a
## multi-purpose room or an unnamed one.
func _closed_thought(need_name: String) -> String:
	match need_name:
		"hunger":
			return "Food service closed"
		"rest":
			return "Rest service closed"
		"recreation":
			return "Fun service closed"
	return "Closed"


## True if a facility of this kind exists and is usable and
## affordable, but the room it is in has mess in it. Used only to
## tell the failure reasons apart for a germophobe: "Too messy in
## here!" instead of "No bed free".
func _any_messy_facility(need_name: String) -> bool:
	var wants := _machines_for_need(need_name)
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue  # a multi-tile machine is one POI
		if not wants.has(_grid.get_machine(c)):
			continue
		if StationGrid.is_staff_only(_grid.get_machine(c)):
			continue  # a messy crew bunk is not a guest's problem
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		if _grid.is_worn(c):
			continue
		if not _rooms.is_guest_service_open_at_cell(c, need_name):
			continue  # closed (or staff-only room): mess is not the blocker
		if _price_for_cell(c, need_name) > credits:
			continue
		if _room_has_mess(c):
			return true
	return false


## True if a dining facility exists and is usable and affordable,
## but its room is below Comfort tier. Used only to tell the
## failure reasons apart for a foodie: "Nothing good enough to
## eat!" instead of "No food free".
func _any_low_tier_facility(need_name: String) -> bool:
	var wants := _machines_for_need(need_name)
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue  # a multi-tile machine is one POI
		if not wants.has(_grid.get_machine(c)):
			continue
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		if _grid.is_worn(c):
			continue
		if not _rooms.is_guest_service_open_at_cell(c, need_name):
			continue  # closed (or staff-only room): tier is not the blocker
		if _price_for_cell(c, need_name) > credits:
			continue
		var room := _rooms.room_at(c)
		if room == null or room.quality_tier < 2:
			return true
	return false


## True if a facility of this kind exists and is usable, but it is
## worn out. Used only to tell the failure reasons apart in the
## thought text: "Bed needs repair" instead of "No bed free".
func _any_worn_facility(need_name: String) -> bool:
	var wants := _machines_for_need(need_name)
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue  # a multi-tile machine is one POI
		if not wants.has(_grid.get_machine(c)):
			continue
		if StationGrid.is_staff_only(_grid.get_machine(c)):
			continue  # a worn crew bunk is not a guest's problem
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		var worn_room := _rooms.room_at(c)
		if worn_room == null or worn_room.is_staff_only:
			continue  # a worn bed in a staff room is not a guest's problem either
		if _grid.is_worn(c):
			return true
	return false


## True when a guest is hungry, there is a dining table they could
## sit at (switched on, powered, breathable, not worn), but neither
## the kitchen nor a vending machine has a meal in stock. The table
## is fine; the food is the missing piece.
func _no_meal_in_stock() -> bool:
	if _food == null:
		return false
	if _food.kitchen_stock() > 0 or _food.vending_stock() > 0 or _food.gourmet_stock() > 0:
		return false
	for c in _grid.machine_cells():
		# Stand rule: a 1x1 table under an overlay counts only
		# as that overlay, so it is not a table they could sit at.
		var counted := _grid.counted_machine_at(c)
		if counted != StationGrid.Machine.BASIC_TABLE and counted != StationGrid.Machine.ELEGANT_TABLE and counted != StationGrid.Machine.LARGE_TABLE:
			continue
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		if _grid.is_worn(c):
			continue
		if not _rooms.is_guest_service_open_at_cell(c, "hunger"):
			continue  # a closed table's missing meal is not the blocker; closed is
		return true
	return false


## True when a medical bed exists that this guest could use, but
## the medical stock is empty. Used only to tell the failure reason
## apart: "No medical supplies!" instead of "No treatment free".
func _no_medical_supplies() -> bool:
	if _medical == null:
		return false
	if _medical.supplies() > 0:
		return false
	for c in _grid.machine_cells():
		if _grid.get_machine(c) != StationGrid.Machine.MEDICAL_BED:
			continue
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		if _grid.is_worn(c):
			continue
		return true
	return false


## True if a facility of this kind exists and is usable, but the
## guest cannot afford it. Used only to tell the two failure reasons
## apart in the thought text. Prices are tiered, so this compares
## against the cheapest usable facility, not the flat base price.
func _any_unaffordable_facility(need_name: String) -> bool:
	var wants := _machines_for_need(need_name)
	var cheapest := _cheapest_price_for_need(need_name)
	if credits >= cheapest:
		return false
	for c in _grid.machine_cells():
		if _grid.machine_anchor(c) != c:
			continue  # a multi-tile machine is one POI
		if not wants.has(_grid.get_machine(c)):
			continue
		if StationGrid.is_staff_only(_grid.get_machine(c)):
			continue  # a crew bunk is not a facility the guest could buy
		if not _is_machine_usable(c):
			continue
		if not _rooms.is_breathable(c):
			continue
		if _grid.is_worn(c):
			continue
		if not _rooms.is_guest_service_open_at_cell(c, need_name):
			continue  # closed: the price is not the blocker, the hours are
		return true
	return false


## Satisfaction penalty for a failed decision, at most once per
## 10 seconds, so a guest stuck with no facility does not lose
## all satisfaction in a few seconds.
func _penalize_no_facility(need_name: String, closed: bool) -> void:
	if _time_here - _last_penalty_time < 10.0:
		return
	_last_penalty_time = _time_here
	var label := "No %s free" % _need_label(need_name)
	if closed:
		label = "%s service closed" % _need_label(need_name).capitalize()
	elif archetype == Archetype.VIP:
		label = "No private %s free" % _need_label(need_name)
	_add_satisfaction(-SATISFACTION_NO_FACILITY_PENALTY, SAT_REASON_NO_FACILITY, label)


## Best reachable facility of the kind that fills `need_name`, skipping
## facilities / tiles claimed by another guest and cells in `excluded`.
## Returns {} if none, else {"cell": Vector2i, "machine": int, "path": Array}.
## Budgeting: the search first only considers facilities the guest
## can afford after reserving enough for their other unmet needs
## (see _reserve_for_other_needs). If nothing is affordable within
## that budget, it falls back to the full wallet: when a guest
## cannot cover every need, they still spend on the most urgent one
## instead of using nothing at all. An Impulsive guest skips the
## reserve entirely and spends what they have, like guests did
## before budgeting existed.
## BUDGET_RESERVE (Matt, 2026-12-28): personality splurges ignore
## the reserve — Impulsive always, Foodie for food, Drunk for
## drink, Gamer for holovision. Ascetic gets no double reserve.
func _reserve_ignored(need_name: String) -> bool:
	if has_trait(Trait.IMPULSIVE):
		return true
	if need_name == "hunger" and has_trait(Trait.FOODIE):
		return true
	if need_name == "recreation" and (has_trait(Trait.DRUNK) or has_trait(Trait.GAMER)):
		return true
	return false


func _distance_cost() -> float:
	# ARCHETYPE_DISTANCE_DISCOUNT: VIPs/Foodies cross the station
	# for quality; everyone else pays the standard per-tile cost.
	return DISTANCE_COST_DISCOUNTED if (archetype == Archetype.VIP or has_trait(Trait.FOODIE)) else DISTANCE_COST


func _saving_for_label(need_name: String) -> String:
	for need_entry in _needs_by_urgency():
		var other: String = need_entry[0]
		if other == need_name:
			continue
		if _need_value(other) < _comfort and _cheapest_usable_price(other) > 0:
			match other:
				"rest": return "a bed"
				"hunger": return "a meal"
				"recreation": return "fun"
	return ""


func _find_best_facility(need_name: String, urgency: float, excluded: Array[Vector2i] = []) -> Dictionary:
	var budget := _payment_budget()
	if need_name != "health" and not _reserve_ignored(need_name) and budget == credits:
		budget = credits - _reserve_for_other_needs(need_name)  # Monk/broke-Thief unlimited budget untouched
	var best := _find_best_facility_with_budget(need_name, urgency, excluded, budget)
	if budget < _payment_budget():
		if best.is_empty():
			# Critical current need spends anyway; otherwise the
			# reserve stands and the guest waits/downgrades.
			if _need_value(need_name) < 15.0:
				best = _find_best_facility_with_budget(need_name, urgency, excluded, _payment_budget())
		else:
			var preferred := _find_best_facility_with_budget(need_name, urgency, excluded, _payment_budget())
			if not preferred.is_empty() and int(preferred.get("price", 0)) > int(best.get("price", 0)):
				best["budget_downgrade"] = true
				best["saving_for"] = _saving_for_label(need_name)
	return best






func _find_best_facility_with_budget(need_name: String, urgency: float, excluded: Array[Vector2i], budget: int) -> Dictionary:
	var wants := _machines_for_need(need_name)
	if has_trait(Trait.GAMER) and need_name != "health":
		wants = [StationGrid.Machine.HOLOVISION]
	elif has_trait(Trait.DRUNK) and need_name == "recreation":
		wants = [StationGrid.Machine.BAR]
	var best_score := -10000.0
	var best := {}
	for c in _grid.machine_anchors():
		var machine := _grid.get_machine(c)
		if not wants.has(machine):
			continue
		# Staff-only machines (crew bunk, rec console) are never
		# offered to a guest: they live in staff rooms, and a
		# guest cannot use them. Staff find them through their
		# own facility search.
		if StationGrid.is_staff_only(machine):
			continue
		if excluded.has(c):
			continue
		if not _is_machine_usable(c):
			continue
		if not has_trait(Trait.SPACER) and not _rooms.is_breathable(c):
			continue
		# A worn-out facility is unusable until staff repair it.
		if _grid.is_worn(c):
			continue
		# Service hours (phase 3): a guest only seeks a
		# facility whose room's bar for this need is open at
		# the current hour, and never one in a staff-only
		# room. Health has no bar and is always open. The
		# gate is at seek/claim time only: a guest already
		# walking to a claimed facility when it closes, or
		# already using one, finishes — closing time does
		# not yank anyone out of bed. Staff and the trader
		# have their own facility searches and are not gated.
		if not _rooms.is_guest_service_open_at_cell(c, need_name):
			continue
		# A germophobe will not use a facility in a room with mess
		# in it, however nice the room is otherwise. The dedicated
		# bonus below already requires a clean room, but this is a
		# hard refusal, not a preference: a messy shared room is
		# off the table entirely.
		if has_trait(Trait.GERMOPHOBE) and _room_has_mess(c):
			continue
		# A foodie only eats in Comfort rooms or better. The tier
		# is on the room, so a Basic mess hall is refused even
		# though the food there is the same price as anywhere else.
		# An elegant table is a dining table too, so the same rule
		# applies there — and to a large table, which is a dining
		# table too.
		if has_trait(Trait.FOODIE) and (machine == StationGrid.Machine.BASIC_TABLE or machine == StationGrid.Machine.ELEGANT_TABLE or machine == StationGrid.Machine.LARGE_TABLE):
			var food_room := _rooms.room_at(c)
			if food_room == null or food_room.quality_tier < 2:
				continue
		# A medical bed with no supplies in stock is not a
		# treatment: the bed needs a supply to use, the same way a
		# dining table needs a meal. When no medical system is
		# attached (tests) the bed counts as usable.
		if need_name == "health" and machine != StationGrid.Machine.CRYOPOD and _medical != null and _medical.supplies() <= 0:
			continue  # a cryopod needs no medical supply
		# Affordability is a hard filter, per facility now that
		# prices are tiered by room quality, and against the
		# budget, not the full wallet: a guest never walks to a
		# facility it cannot pay for out of what is left after
		# reserving for their other needs. For hunger, the price
		# is the meal, not the table: the best meal at this table
		# (kitchen preferred, vending as fallback) that is in
		# stock and affordable. No meal in stock, or none
		# affordable, and this table is not a meal at all.
		var price := 0
		var meal_kind := ""
		var drink_kind := ""
		if need_name == "hunger" and machine != StationGrid.Machine.HOLOVISION:
			var meal := _best_meal_for_cell(c, budget)
			if meal.is_empty():
				continue
			price = int(meal["price"])
			meal_kind = String(meal["kind"])
		elif need_name == "recreation" and machine == StationGrid.Machine.BAR:
			# The bar's price is the drink: the best drink in
			# stock the guest can afford (liquor, then wine, then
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
		# A VIP refuses a facility that is not in a dedicated room,
		# full stop. Shared rooms are skipped here, not just scored
		# lower, so a VIP with only shared rooms to choose from gets
		# no facility at all and _decide() falls back or waits.
		if archetype == Archetype.VIP and not _is_dedicated_room(c, machine):
			continue
		# Adjacent-seat machines (sabacc, holo-chess, holovision,
		# dining, telescope, kitchen) are used from a seat tile, not on the POI: the agent
		# paths to the nearest free seat, and the POI claim is a
		# shared slot (up to the machine's capacity), not a
		# single claim. No free seat, no use of this POI. A double
		# bed is used on-tile, but on one half, not the anchor:
		# the nearest free footprint tile is the destination, so
		# two sleepers never share a half.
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
			if _reservations != null and not _reservations.is_tile_free(c, guest_id):
				continue
			path = _path_to(c)
			# Already standing on it counts as a zero-length path.
			if path.is_empty() and c != _current_cell:
				continue
		if _reservations != null and not _reservations.is_facility_free(c, guest_id, StationGrid.facility_capacity(machine)):
			continue
		var score := urgency - float(path.size()) * _distance_cost()
		# A dedicated, clean room is worth walking further for: a
		# private bedroom beats a bed in the mess hall, even if it is
		# a few tiles further away. 10 points is about 6 tiles of
		# distance. A messy dedicated room earns no bonus here.
		if _is_dedicated_and_clean(c, machine):
			score += DEDICATED_SCORE_BONUS
		# Price taste is per archetype, and the price already
		# includes the room-quality tier, so it is the quality
		# signal here too. Backpackers prefer the cheapest
		# facility, VIPs the most expensive, traders the best
		# quality. The weight is 0.5 points per credit, so a
		# backpacker walks past a Luxury bed for a Basic one
		# unless the Basic one is much further away, and a VIP
		# walks the other way for the same reason.
		if has_trait(Trait.ASCETIC):
			score -= 2.0 * float(price)
		elif archetype == Archetype.BACKPACKER:
			score -= PRICE_SCORE_WEIGHT * float(price)
		elif archetype == Archetype.VIP:
			score += PRICE_SCORE_WEIGHT * float(price)
		else:
			var room := _rooms.room_at(c)
			if room != null and room.quality_tier > 0:
				score += QUALITY_SCORE_BONUS * float(room.quality_tier)
		# Travelling as a pair: a facility in the same room as
		# your partner is worth walking further for, about 5 tiles.
		if is_instance_valid(_group_partner) and _group_partner.is_alive():
			var partner_room := _rooms.room_at(_group_partner._current_cell)
			var my_room := _rooms.room_at(c)
			if partner_room != null and my_room != null and partner_room.id == my_room.id:
				score += GROUP_SCORE_BONUS
		if score > best_score:
			best_score = score
			best = {"cell": c, "machine": machine, "path": path, "meal": meal_kind, "drink": drink_kind, "seat": seat, "price": price}
	return best


# --- Airlock: departure -------------------------------------------------
# Guests leave on shuttles, not from a dock block. The best airlock
# is the nearest free floor tile in an airlock room with a shuttle
# docked at it, preferring the shuttle the guest arrived on. No
# facility is involved: the guest just stands on a floor tile in
# the airlock room until the shuttle departs.

func _find_best_airlock() -> Dictionary:
	if _shuttles == null:
		return {"error": "no_shuttle"}
	var info: Dictionary = _shuttles.find_boarding_airlock(shuttle_id)
	if info.is_empty():
		return {"error": "no_shuttle"}
	var room: RoomMap.Room = info["room"]
	var best_score := -10000.0
	var best := {}
	for c in room.cells:
		if _grid.get_machine(c) != StationGrid.Machine.NONE:
			continue
		if not _rooms.is_breathable(c):
			continue
		if _reservations != null and not _reservations.is_tile_free(c, guest_id):
			continue
		var path := _path_to(c)
		if path.is_empty() and c != _current_cell:
			continue
		var score := -float(path.size())
		if score > best_score:
			best_score = score
			best = {"cell": c, "path": path, "door_cell": info["door_cell"]}
	if best.is_empty():
		# A shuttle is docked, but its airlock room has no free,
		# breathable, reachable floor tile for this guest: the room
		# is full of other guests waiting to board.
		return {"error": "no_tile"}
	return best


func _start_departing() -> void:
	if state == State.DEAD:
		return
	_stop_chat()  # leaving ends any chat
	_stop_petting()  # leaving ends any pet; the cat goes back to wandering
	_decide_on_arrival = false  # a departure replaces any pending step-off decision
	_trying_to_leave = true
	# Re-entry is allowed when the airlock was removed mid-departure:
	# reset first, then find a new airlock, instead of staying stuck
	# in DEPARTING with no target.
	if state == State.DEPARTING or state == State.LEAVING:
		state = State.IDLE
		_release_all_claims()
		_waiting_door = NONE_CELL
		_target_door = NONE_CELL
		_path.clear()
	if not has_trait(Trait.SPACER) and not _cell_is_breathable(_current_cell):
		_start_fleeing()
		return
	var best := _find_best_airlock()
	if best.has("error"):
		# No shuttle docked, or a shuttle is docked but its airlock
		# room has no free tile: say which, so the thought is true.
		# The first is normal waiting; the second means the room
		# is full of other guests waiting to board.
		if best["error"] == "no_tile":
			_wait_for_airlock("Airlock is full, waiting for a free tile...")
		else:
			_wait_for_airlock("No shuttle docked, waiting...")
		return
	var cell: Vector2i = best["cell"]
	if not _claim_tile_only(cell):
		_wait_for_airlock("Airlock was just taken")
		return
	_target_cell = cell
	_target_door = best["door_cell"]
	_use_need = ""
	_use_machine = StationGrid.Machine.NONE
	thought = "Heading to the airlock..."
	if _current_cell == _target_cell:
		_start_leaving()
	else:
		_path = best["path"]
		_path_index = 0
		state = State.DEPARTING
		status_changed.emit()


## Waiting for a shuttle to dock: release everything, then stop on
## the current tile if it is free, or move aside if another guest holds
## it. The old code ignored _claim_current_tile()'s return value
## and went IDLE on a claimed tile, which is how two guests ended
## up stopped on the same space, including on a POI tile another
## guest was using. _stay_timer is reset to 5 so this retries soon
## instead of spinning every frame.
func _wait_for_airlock(message: String) -> void:
	thought = message
	_stay_timer = 5.0
	_release_all_claims()
	# Do not wait on a POI: a guest whose satisfaction hit 0 while
	# using a bed would otherwise sit on that bed waiting for a shuttle.
	if _grid.get_machine(_current_cell) != StationGrid.Machine.NONE:
		if _step_off_poi():
			status_changed.emit()
			return
	if _claim_current_tile():
		state = State.IDLE
		_idle_timer = 3.0
	else:
		_move_off_occupied_tile()
	status_changed.emit()


## BLOCKED_GUEST_LEAVES_AIRLOCK: when _decide() finds no free
## service while the guest is still in an airlock / EVA airlock /
## cargo dock, walk to the nearest breathable empty floor tile
## outside those rooms and decide again on arrival, instead of
## idling where chats cannot start. Returns false outside those
## rooms or when no such tile is claimable/reachable, leaving the
## caller's idle wait untouched. The blocked thought is kept.
func _leave_airlock_to_wait() -> bool:
	var room := _rooms.room_at(_current_cell)
	if room == null or not (room.is_airlock or room.is_eva_airlock or room.is_cargo_dock):
		return false
	for cell in _nearest_breathable_cells():
		if cell == _current_cell:
			continue
		if _grid.get_machine(cell) != StationGrid.Machine.NONE:
			continue
		var cell_room := _rooms.room_at(cell)
		if cell_room == null or cell_room.is_airlock or cell_room.is_eva_airlock or cell_room.is_cargo_dock:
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
		return true
	return false


## Walk to the nearest breathable tile this guest can actually claim,
## empty floor first, so it does not squat on a POI. Used when the
## guest is standing on a tile another guest holds and must not stop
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


## Step off the POI this guest is standing on, onto an adjacent free
## floor tile with no POI on it, and decide what to do next as soon
## as the step finishes. Returns false when the guest is not on a
## POI, or when there is nowhere to step to. Adjacent tiles are tried
## in random order, so two guests stepping off at once do not all
## step the same way; if no adjacent tile is free, fall back to a
## random wander target, which also never targets a machine tile.
## This is what stops a guest from sitting on a bed or table after
## using it and blocking it for everyone else.
func _step_off_poi() -> bool:
	# Step off when standing on the POI itself (a machine tile,
	# e.g. a bed) or on a seat for the POI just used (a floor tile
	# next to a dining table, game, or telescope). A guest finishing
	# a meal at a dining table stands on the seat, not the table,
	# so the old machine-only check left them sitting on the seat
	# and blocking it for the next diner — which is how agents end
	# up stacked around the dining tables.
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
		# them at coffee at once (USING): they are leaving the POI
		# or legitimately using the seat, which is the point of
		# stepping off, so this counts as a step-off even though no
		# _decide_on_arrival is set — arriving at the toilet starts
		# the use, not a pause (WANDER_DIVERSION_NOT_BLOCKED).
		return true
	return false


## Give up a boarding spot the shuttle has already left: the guest
## is standing in an airlock room in LEAVING, holding a tile, but no
## shuttle is docked at their door any more. Walk out of the airlock
## into the station and retry departure from there, so the tile they
## were holding is free for the next shuttle to dock on. Wandering
## to a random tile could land back in the same airlock, so the
## target is picked from floor tiles outside any airlock room.
func _abandon_airlock() -> void:
	_release_all_claims()
	_waiting_door = NONE_CELL
	_target_door = NONE_CELL
	_trying_to_leave = true  # still trying to leave; the retry is a departure, not a new stay
	if _try_random_wander_tile(false):
		state = State.WANDER
		_decide_on_arrival = true
		thought = "No shuttle here, heading back..."
		status_changed.emit()
		return
	# No tile outside an airlock could be reached: wait where they
	# are and retry shortly, instead of standing on the airlock tile
	# holding it. _wait_for_airlock releases the claim and retries
	# in 5 seconds.
	_wait_for_airlock("No shuttle here, waiting...")


func _start_leaving() -> void:
	state = State.LEAVING
	_path.clear()
	_waiting_door = _target_door
	_trying_to_leave = false
	_depart_wait = 0.0
	_stranded_timer = 0.0
	_departure_tip = _calculate_tip()
	if _departure_tip > 0:
		# Pop at boarding, while still visible at the airlock:
		# _finish_departure frees the guest the same frame.
		pop_feedback("credits", true)
	# Reputation pop (Matt, 2026-12-29): the review this visit
	# leaves behind, sign of (satisfaction - 50) — Main moves
	# reputation by that on departure, weighted by review
	# weight. At boarding for the same reason as the tip pop:
	# departure frees the guest the frame reputation moves.
	# Exactly 50 moves nothing, so no pop.
	if satisfaction != 50.0:
		pop_feedback("reputation", satisfaction > 50.0)
	thought = "Boarding shuttle..."
	if _departure_tip > 0:
		thought += " (tipping %dcr!)" % _departure_tip
	status_changed.emit()


## Board the shuttle: called by the ShuttleSystem when the shuttle
## at this airlock departs. Does nothing if the guest is not
## actually waiting at an airlock.
func board_shuttle() -> void:
	if state != State.LEAVING:
		return
	_finish_departure()


func _finish_departure() -> void:
	# The tip is paid here, on leaving, out of the guest's remaining
	# wallet, and Main adds it to the station credits via `tipped`.
	# Release the waiting tile before signalling, so Main can
	# immediately use the airlock room again.
	if _departure_tip > 0:
		credits -= _departure_tip
		tipped.emit(_departure_tip, self)
	_release_all_claims()
	# Tip/reputation pops may still be mid-flight if the shuttle
	# left within POP_DURATION of _start_leaving: detach them so
	# they finish at the airlock instead of dying with the guest
	# (Matt, 2026-12-30). Main queue_frees us on `departed`.
	detach_pops()
	state = State.IDLE
	thought = "Left the station"
	departed.emit(self)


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
	# the same as for a random tile (breathable, not an airlock,
	# free, reachable), except the tile holds a chair instead of
	# being empty.
	if randf() < 0.33:
		var chairs := _unassociated_chair_cells()
		chairs.shuffle()
		for c in chairs:
			if _grid.get_tile(c) != StationGrid.Tile.FLOOR:
				continue
			if not _rooms.is_breathable(c):
				continue
			var room := _rooms.room_at(c)
			if room != null and room.is_airlock:
				continue
			if c == _current_cell:
				continue
			if _reservations != null and not _reservations.is_tile_free(c, guest_id):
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
	# another agent's claimed stop, never an airlock room —
	# airlocks are for arriving and departing, and a wanderer
	# idling there would hold a tile a departing passenger needs
	# to wait on, or a new shuttle needs to disembark onto.
	if _try_random_wander_tile(false):
		state = State.WANDER
		thought = "Wandering..."
		status_changed.emit()
		return
	state = State.IDLE
	_idle_timer = 2.0


## A raider hit this guest for `amount` HP. Below 90 HP the guest
## seeks a medical bed under the existing health rules (see
## _decide); at 0 HP they die on the spot. Guests lose no
## satisfaction directly from being hurt — only the flee penalty,
## if they flee — so this only touches health.
## Renowned Medbay (Matt, 2026-12-18): staff and guests take
## half damage from all sources — routed through every health
## subtraction (take_damage and vacuum here; starvation in
## staff.gd). Trader and cats are excluded by not having it.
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


func take_hit(damage: float) -> bool:
	take_damage(damage, "Shot dead")
	return state == State.DEAD


func _start_fleeing(cause: String = "vacuum") -> void:
	_stop_chat()  # fleeing ends any chat
	_stop_petting()  # fleeing ends any pet; the cat goes back to wandering
	_decide_on_arrival = false  # fleeing replaces any pending step-off decision
	# Fleeing is the one case where the guest does not wait: it takes
	# the nearest breathable tile it can actually claim, so two guests
	# fleeing the same room do not run to the same spot.
	# A vacuum scare costs satisfaction, once per flee, not per frame:
	# callers only start fleeing when the guest is not already fleeing.
	if state != State.FLEEING:
		_add_satisfaction(-SATISFACTION_FLEE_PENALTY, SAT_REASON_FLEE, "Fled a raider" if cause == "raider" else "Fled vacuum")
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
	# _tick_air_and_health will kill the guest if air never returns.
	# Do not stop on a tile another guest holds: move aside instead.
	thought = "No air anywhere!"
	say("Help! No air!")
	if _claim_current_tile():
		state = State.IDLE
		_idle_timer = 1.0
	else:
		_move_off_occupied_tile()
	status_changed.emit()


## Breathable floor cells, nearest first. Empty floor is tried before
## machine tiles, so fleeing guests do not pile onto a bed by default.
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


# --- Using a facility ------------------------------------------------------

func _start_using() -> void:
	# Never start using a facility this guest no longer holds. The
	# claim is normally held from _decide() until here, but if it
	# was released in between (departure, abort, rebuild), re-decide
	# instead of stopping on another guest's POI.
	if _target_cell == NONE_CELL or _claimed_facility != _target_cell:
		_decide()
		return
	_use_paid = false
	_use_candle_locked = false
	_use_nuts_locked = false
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
			_use_room_bonus_locked = {"amount": 0.0, "suffix": "", "label": ""}
			thought = "Drinking coffee..."
			_show_coffee_cup()
			state = State.USING
			_path.clear()
			status_changed.emit()
			return
		_hygiene_timer = SHOWER_USE_TIME if _use_machine == StationGrid.Machine.SHOWER else TOILET_USE_TIME
		_use_price = 0
		_use_room_bonus_locked = {"amount": 0.0, "suffix": "", "label": ""}  # hygiene earns no room bonus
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
	# does not change what this guest pays. For hunger, the price
	# is the meal, and the meal is taken from the stock now, when
	# the guest sits down to eat: if another guest took the last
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
		_use_candle_locked = _grid.candle_serves_surface(_target_cell)
	elif _use_need == "recreation" and _use_machine == StationGrid.Machine.BAR and not _drink_kind.is_empty() and _food != null:
		# A drink is taken from the stock now, when the guest sits
		# down at the bar: if another guest took the last one while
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
			_drink_kind = ""
			_release_all_claims()
			state = State.IDLE
			_decide()
			return
		_use_price = _drink_price(_drink_kind)
		thought = "Drinking %s..." % _drink_kind
		_show_serving("drink_" + _drink_kind)
		_use_candle_locked = _grid.candle_serves_surface(_target_cell)
		# Nuts are aboard-only: taken with a drink, never a
		# hunger facility/demand/service (Matt, 2026-12-30).
		_use_nuts_locked = _grid.consume_nuts_on_surface(_target_cell)
	elif _use_need == "health" and _use_machine != StationGrid.Machine.CRYOPOD and _medical != null:
		# A medical bed consumes one supply when the guest lies
		# down, the same way a dining table consumes a meal. If
		# another guest took the last one while this one was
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
	# A bed is paid at check-in (Matt, 2026-12-14): the wallet is
	# charged and Main banks it now, at the start of the sleep,
	# not 6-8 game hours later on waking. Satisfaction and the
	# room bonus still land on completion, and an aborted sleep
	# is not refunded. Each occupant of a double bed checks in
	# (and pays) separately. The search already checked the
	# guest can afford the price; if the wallet no longer covers
	# it, re-decide instead of sleeping for free.
	if free_service or has_trait(Trait.MONK):
		_use_price = 0
	if not _thief_catch_check(_use_price):
		_release_all_claims()
		state = State.IDLE
		_start_departing()
		return
	if _use_machine == StationGrid.Machine.BED or _use_machine == StationGrid.Machine.DOUBLE_BED:
		if credits < _use_price and not _use_stolen:
			_release_all_claims()
			state = State.IDLE
			_decide()
			return
		if not _use_stolen:
			credits -= _use_price
			spent += _use_price
			if _use_price > 0:
				pop_feedback("credits", true)
				paid.emit(_use_price, self, _ledger_category())
		_use_paid = true
		thought = "Paid %dcr for a bed" % _use_price
		var room := _rooms.room_at(_target_cell)
		if room != null and room.quality_tier >= 0:
			thought += " (%s)" % RoomMap.QUALITY_TIER_NAMES[room.quality_tier]
	# This use restores a fixed amount of its need, not a full
	# refill: the fill comes from the machine/meal/drink, and the
	# use completes when the need reaches the target.
	# Lock the room bonus now, with the price: the room as the
	# guest found it decides (Matt, 2026-12-24). Applied on
	# completion in _tick_using / finish_game; an aborted use
	# never applies it. Games lock here too, at seating.
	_use_room_bonus_locked = _use_room_bonus(_target_cell, _use_machine, _use_need)
	if _use_need == "rest":
		clear_coffee_buff()  # sleep forgives coffee debt
	_use_fill = _fill_for_use()
	_use_target = minf(100.0, _need_value(_use_need) + _use_fill)
	if _use_machine == StationGrid.Machine.CRYOPOD:
		_cryopod_rate = maxf(0.01, (_use_target - _need_value(_use_need)) / CRYOPOD_USE_TIME)
		thought = "In the cryopod..."
	status_changed.emit()


## A toilet/shower use ran its timer out: the guest gains the
## hygiene satisfaction (a shower more than a toilet), the day
## counter ticks, and the agent steps off and decides. No payment,
## no wear, no mess: a toilet/shower is a bonus, not a facility
## use. Called from _tick_using when _hygiene_timer reaches zero.
func _finish_hygiene() -> void:
	var machine := _use_machine
	if machine == StationGrid.Machine.COFFEE:
		start_coffee_buff()
		_add_satisfaction(SATISFACTION_COFFEE, SAT_REASON_USE, "Coffee")
		thought = "Coffee! Feeling sharp"
		if _coffee_surface != NONE_CELL:
			_leave_mess(false, _coffee_surface, StationGrid.MessKind.COFFEE)
		else:
			_leave_mess(false)
		_coffee_surface = NONE_CELL
	if machine == StationGrid.Machine.SHOWER:
		_add_satisfaction(SATISFACTION_SHOWER, SAT_REASON_USE, "Shower")
		_hygiene_shower_today += 1
		thought = "Feeling fresh"
	else:
		_add_satisfaction(SATISFACTION_TOILET, SAT_REASON_USE, "Toilet")
		_hygiene_toilet_today += 1
		thought = "Ah, that's better"
	thought += _dark_malus_suffix()
	_release_all_claims()
	_use_need = ""
	_use_machine = StationGrid.Machine.NONE
	# Done with the POI: step off it before deciding what to do
	# next, so the toilet / shower is free for the next guest
	# instead of being blocked by this one standing on it.
	if _step_off_poi():
		return
	state = State.IDLE
	_idle_timer = 1.5
	status_changed.emit()
	_decide()


func _tick_using(delta: float) -> void:
	# Abort if the room lost air, the fixture was removed, or the
	# guest was moved off the tile by a rebuild.
	if not has_trait(Trait.SPACER) and not _cell_is_breathable(_current_cell):
		_release_all_claims()
		_start_fleeing()
		return
	if _use_target_gone():
		thought = "It is gone!"
		# A hygiene use is a bonus, not a need: losing the toilet
		# or shower mid-use costs no satisfaction, it just ends.
		if not _use_need.is_empty():
			_add_satisfaction(-SATISFACTION_ABORT_PENALTY, SAT_REASON_ABORT, "Facility gone mid-use")
		_release_all_claims()
		_meal_kind = ""
		_drink_kind = ""
		state = State.IDLE
		_idle_timer = 1.0
		_decide()
		return
	# A VIP refuses a facility that is not in a dedicated room, even
	# mid-use: if another fixture was built into the room while they
	# were using it, the room stopped being dedicated, so they stop.
	# Hygiene is not a facility use, so a VIP washing is never
	# refused for the room not being dedicated.
	if archetype == Archetype.VIP and not _use_need.is_empty() and not _is_dedicated_room(_target_cell, _use_machine):
		thought = "Not private anymore!"
		_add_satisfaction(-SATISFACTION_ABORT_PENALTY, SAT_REASON_ABORT, "Room no longer private")
		_release_all_claims()
		_meal_kind = ""
		_drink_kind = ""
		state = State.IDLE
		_idle_timer = 1.0
		_decide()
		return
	# Hygiene: a timed use, not a need refill. The timer runs down;
	# at zero the use completes (satisfaction, the day counter
	# ticks, and the agent steps off and decides). Aborts above
	# already released the claims without granting anything or
	# ticking the counter.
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
	if has_trait(Trait.GAMER) and _use_machine == StationGrid.Machine.HOLOVISION:
		for demand in _demands():
			_set_need(demand, minf(100.0, _need_value(demand) + _use_refill_rate() * delta))
	if _need_value(_use_need) >= _use_target:
		# Payment happens once: a bed already charged at check-in
		# (see _start_using), everything else charges here, on
		# completion, not per second of use. The price was locked
		# when the use started, and the guest spends on nothing
		# else while using it, so the wallet check should always
		# succeed; it is a safety net. A guest who paid at
		# check-in may no longer hold the price in their wallet,
		# so satisfaction keys on _use_paid, not on credits.
		var price := _use_price
		if _use_paid or _use_stolen or credits >= price:
			if not _use_paid and not _use_stolen:
				credits -= price
				spent += price
			# Satisfaction for a completed use: +12, plus the
			# room bonus locked at use start (see
			# _use_room_bonus_locked): a dedicated pure room pays
			# by tier, a combo room pays only a guest it targets,
			# a multi-purpose room costs 5, and mess at seating
			# suspends either bonus. For a meal, the base gain
			# is the meal's own satisfaction, not the generic
			# +12: a kitchen meal satisfies more than a vending
			# meal, which is the point of paying for a cook. For
			# treatment, the gain is +6 and no room bonus or
			# malus applies: treatment helps, but it does not
			# outweigh the injury (the flee that hurt the guest
			# cost 10), so a treated guest is still worse off
			# than before the incident.
			var gain := SATISFACTION_PER_USE
			if _use_machine == StationGrid.Machine.CRYOPOD:
				gain = SATISFACTION_CRYOPOD
				health = 100.0
				rest = 100.0
				hunger = 100.0
				recreation = 100.0
			elif _use_need == "hunger" and not _meal_kind.is_empty():
				if _meal_kind == "gourmet":
					gain = SATISFACTION_GOURMET_MEAL
				elif _meal_kind == "kitchen":
					gain = SATISFACTION_KITCHEN_MEAL
				else:
					gain = SATISFACTION_VENDING_MEAL
			elif _use_need == "health":
				gain = SATISFACTION_TREATMENT
			elif _use_need == "recreation":
				# A drink's satisfaction, not the bar's generic
				# one: liquor satisfies most, beer least.
				if _use_machine == StationGrid.Machine.BAR and not _drink_kind.is_empty():
					gain = _satisfaction_for_drink(_drink_kind)
				else:
					gain = _satisfaction_for_machine(_use_machine)
			# Renowned Dining (Matt, 2026-12-18): meals provide
			# double satisfaction — the meal's own gain doubles;
			# the room bonus is a separate term and does not.
			# Drinks are recreation, not meals, and never double.
			if _use_need == "hunger" and not _meal_kind.is_empty() and _rooms != null and _rooms.has_renowned("Dining"):
				gain *= 2.0
			var room_bonus: Dictionary = _use_room_bonus_locked  # locked at use start, not resampled
			var components: Array = [{"label": _use_sat_label(), "amount": gain}]
			if not is_zero_approx(float(room_bonus["amount"])):
				components.append({"label": String(room_bonus["label"]), "amount": float(room_bonus["amount"])})
			gain += float(room_bonus["amount"])
			if _use_candle_locked:
				gain += SATISFACTION_CANDLE
				components.append({"label": "Candlelit", "amount": SATISFACTION_CANDLE})
			if _use_nuts_locked:
				gain += SATISFACTION_NUTS
				components.append({"label": "Free nuts", "amount": SATISFACTION_NUTS})
				hunger = minf(100.0, hunger + NUTS_HUNGER_FILL)
			_add_satisfaction(gain, SAT_REASON_TREATMENT if _use_need == "health" else SAT_REASON_USE, "", components)
			if _use_stolen:
				thought = "Got away with it"
			elif _use_paid:
				# The bed was paid at check-in; waking up is not a
				# second payment. The room-bonus suffix still
				# appends below.
				thought = "Slept well"
			else:
				if price > 0:
					pop_feedback("credits", true)
					paid.emit(price, self, _ledger_category())
				elif _use_need == "hunger" and not _meal_kind.is_empty():
					thought = "Paid %dcr for a %s meal" % [price, _meal_kind]
				else:
					thought = "Paid %dcr for %s" % [price, _need_label(_use_need)]
			thought += String(room_bonus["suffix"])
			if not _use_paid:
				var room := _rooms.room_at(_target_cell)
				if room != null and room.quality_tier >= 0:
					thought += " (%s)" % RoomMap.QUALITY_TIER_NAMES[room.quality_tier]
		else:
			thought = "Feeling better"
		# Dark-room malus (Matt, 2026-12-18): flat -5 sampled
		# at completion, bed waking and treatment included,
		# whether or not the payment branch above ran.
		thought += _dark_malus_suffix()
		# Renowned Hotel: waking from a completed sleep clears
		# the tracked unavailable-service malus.
		if _use_need == "rest":
			_refund_unavailable_malus()
		note_shared_service(_target_cell)
		if _use_need == "hunger" or _use_need == "recreation":
			_note_served_by_staff()
		service_completed.emit(_ledger_category(), _use_stolen)
		# Every completed use wears the facility: after WEAR_LIMIT
		# uses it is worn out and unusable until staff repair it.
		# A meal also leaves mess on a nearby floor tile, which a
		# staff member has to clean before the room earns its
		# dedicated bonus again. A jukebox use starts the room-wide
		# music (Main runs the trickle from the signal).
		_grid.add_wear(_target_cell)
		if has_trait(Trait.GAMER) and _use_machine == StationGrid.Machine.HOLOVISION:
			for demand in _demands():
				_set_need(demand, 100.0)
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
		# next, so the bed / table / game is free for the next guest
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
## seated player pays their own locked price and gains
## satisfaction together. The need was already refilled while
## playing, so this is payment + satisfaction only. The POI is not
## worn here: Main wears it once per finished game, not once per
## player. The seat is a floor tile with no POI, so there is
## nothing to step off: the agent goes idle here and decides.
func finish_game() -> void:
	if state != State.USING:
		return
	_game_started = false
	var price := 0 if (free_service or has_trait(Trait.MONK)) else _use_price
	var machine := _use_machine
	var anchor := _target_cell
	if not _thief_catch_check(price):
		_release_all_claims()
		state = State.IDLE
		_start_departing()
		return
	if _use_paid or _use_stolen or credits >= price:
		if not _use_paid and not _use_stolen:
			credits -= price
			spent += price
		var gain := _satisfaction_for_machine(machine)
		var room_bonus: Dictionary = _use_room_bonus_locked  # locked at seating, not resampled
		var components: Array = [{"label": _use_sat_label(), "amount": gain}]
		if not is_zero_approx(float(room_bonus["amount"])):
			components.append({"label": String(room_bonus["label"]), "amount": float(room_bonus["amount"])})
		gain += float(room_bonus["amount"])
		if machine == StationGrid.Machine.SABACC:
			var my_room := _rooms.room_at(anchor)
			for other in get_tree().get_nodes_in_group("guests"):
				if other != self and other.is_alive() and other.has_trait(Trait.HIGH_ROLLER):
					var other_room := _rooms.room_at(other.current_cell())
					if my_room != null and other_room != null and other_room.id == my_room.id:
						gain += PERSONALITY_SATISFACTION
						components.append({"label": "High roller at the table", "amount": PERSONALITY_SATISFACTION})
						break
		_add_satisfaction(gain, SAT_REASON_USE, "", components)
		if price > 0 and not _use_stolen and not _use_paid:
			pop_feedback("credits", true)
			paid.emit(price, self, "entertainment")
		thought = "Paid %dcr for a game" % price
		thought += String(room_bonus["suffix"])
	else:
		thought = "Good game"
	thought += _dark_malus_suffix()
	note_shared_service(anchor)
	service_completed.emit("entertainment", _use_stolen)
	_release_all_claims()
	_meal_kind = ""
	_drink_kind = ""
	state = State.IDLE
	_idle_timer = 1.5
	status_changed.emit()
	_decide()


## Called by Main when this agent's game session waited out the
## 20s timeout with too few players: the agent gives up and leaves
## with NO satisfaction penalty (there was no game to lose, only
## a wait). The thought says why; Main passes a different reason
## when the table itself broke mid-game.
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


# --- Movement --------------------------------------------------------------



func _arrive() -> void:
	_path.clear()
	match state:
		State.TO_FACILITY:
			_start_using()
		State.DEPARTING:
			# The shuttle may have left while this guest was
			# walking to the airlock: only board when one is still
			# docked at the target door, otherwise find another.
			if _shuttles != null and _shuttles.is_docked_at(_target_door):
				_start_leaving()
			else:
				_start_departing()
		State.WANDER:
			# Pause before the next decision; the IDLE timer handles it.
			# The wander tile stays claimed while the guest stands here.
			state = State.IDLE
			if _no_service_wander:
				# BLOCKED_GUEST_WANDER_IDLE: the long pause. The
				# 2s IDLE recheck re-decides through it, so a
				# freed service is still picked up promptly.
				_no_service_wander = false
				_no_service_idle_timer = randf_range(NO_SERVICE_IDLE_MIN, NO_SERVICE_IDLE_MAX)
				_idle_timer = _no_service_idle_timer
				thought = _no_service_thought
			else:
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




# --- Pathfinding -----------------------------------------------------------





func _is_guest_walkable(c: Vector2i) -> bool:
	# The one "guest" predicate lives in Agent.nav_walkable_for, so
	# the all-class incremental refresh and this class's full
	# rebuild can never disagree: air only, no staff doors or
	# vents, working machines solid, doors walkable when they lead
	# to a breathable room.
	return Agent.nav_walkable_for("guest", _grid, _rooms, c)


func _breathable_signature() -> String:
	var sig := ""
	for room in _rooms.rooms:
		sig += "1" if room.is_breathable() else "0"
	return sig


## Guests lose satisfaction while a staff member is using a POI in
## the same room as them. Checked every 0.5s, not every frame: the
## staff list is tiny, but there is no reason to ask the tree for it
## 60 times a second. Same room is the proxy for "seeing" them,
## rooms are small and there is no line-of-sight system. Staff in a
## staff-only room can never be in a guest's room, so the drain only
## ever happens when staff use a public room's facilities, which is
## exactly why staff prefer staff rooms.
func _tick_staff_presence(delta: float) -> void:
	_staff_presence_timer -= delta
	if _staff_presence_timer > 0.0:
		return
	_staff_presence_timer = 0.5
	if state == State.DEAD or state == State.DEPARTING or state == State.LEAVING:
		return
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null:
		return
	for staff_member in get_tree().get_nodes_in_group("staff"):
		if staff_member.state != Staff.State.USING:
			continue
		# A friendly staff member does not bother the guests: they
		# chat, or at least do not stand out, so no satisfaction
		# drain from them.
		if staff_member.is_friendly():
			continue
		# A staff member dealing a game (sabacc or holo-chess) is
		# part of the entertainment, not an intrusion: no drain,
		# even when they are using the table in a guest's room.
		var staff_machine: int = staff_member.using_machine()
		if staff_machine == StationGrid.Machine.SABACC or staff_machine == StationGrid.Machine.HOLO_CHESS:
			continue
		var staff_room := _rooms.room_at(staff_member.current_cell())
		if staff_room != null and staff_room.id == my_room.id:
			# Social skill: a socially skilled staff member is less
			# annoying to guests (skill 5 halves the drain, skill 1
			# raises it half as much again), the same multiplier
			# that scales job times. A Friendly staff member never
			# drains at all (checked above).
			var social_mult: float = staff_member.skill_time_multiplier(Staff.Skill.SOCIAL)
			_add_satisfaction(-STAFF_PRESENCE_DRAIN * 0.5 * social_mult, SAT_REASON_STAFF, "Staff in the room")
			if state == State.IDLE or state == State.USING:
				thought = "Staff in here..."
			return


## Utility noise: a guest sharing a room with a running generator
## or life support loses satisfaction. This is the push to put
## these machines in a staff room instead of a guest room: a
## generator is loud, a life support hums, and they stack per
## machine. Only running machines count (switched on and receiving
## power). Staff are not affected: they work in utility rooms, and
## the point is for the machines to live with them, not the guests.
func _tick_utility_noise(delta: float) -> void:
	_utility_timer -= delta
	if _utility_timer > 0.0:
		return
	_utility_timer = 0.5
	if state == State.DEAD or state == State.DEPARTING or state == State.LEAVING:
		return
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null:
		return
	var drain := 0.0
	var has_generator := false
	var has_life_support := false
	var has_reactor := false
	for c in my_room.cells:
		var m := _grid.get_machine(c)
		if m == StationGrid.Machine.GENERATOR and _is_machine_usable(c):
			drain += UTILITY_GENERATOR_DRAIN
			has_generator = true
		elif m == StationGrid.Machine.REACTOR and _is_machine_usable(c):
			drain += UTILITY_REACTOR_DRAIN
			has_reactor = true
		elif m == StationGrid.Machine.LIFE_SUPPORT and _is_machine_usable(c):
			drain += UTILITY_LIFE_SUPPORT_DRAIN
			has_life_support = true
	if drain <= 0.0:
		return
	_add_satisfaction(-drain * 0.5, SAT_REASON_NOISE, "Reactor noise" if has_reactor else ("Generator noise" if has_generator else "Life support noise"))
	if state == State.IDLE or state == State.USING:
		if has_reactor:
			thought = "That reactor is deafening!"
		elif has_generator:
			thought = "So noisy in here..."
		elif has_life_support:
			thought = "This room hums..."


func _tick_breath_check(delta: float) -> void:
	_breath_timer -= delta
	if _breath_timer > 0.0:
		return
	_breath_timer = 0.5
	# Central stale check: the first poller after a breathability
	# flip marks every air class stale; each rebuilds its own once.
	if Agent.shared_nav_breath_stale(_grid, _rooms, "guest"):
		_rebuild_nav(true)
		_validate_path()


## Other guests in the same room: mood spread, and the two traits
## that react to company. Checked every 0.5s, like staff presence.
## Mood spread is small and slow, but it makes a room feel social:
## one angry guest (satisfaction < 25) poisons the room, a happy
## one (satisfaction >= 75) lifts it, and angry wins when both are
## present. A light sleeper loses satisfaction while another guest
## uses a facility in the same room; a socialite gains it just from
## sharing a room with anyone. Trait reactions are more specific
## than the mood, so they win the thought text when both apply.
func _tick_room_mates(delta: float) -> void:
	_room_mates_timer -= delta
	if _room_mates_timer > 0.0:
		return
	_room_mates_timer = 0.5
	if state == State.DEAD or state == State.DEPARTING or state == State.LEAVING:
		return
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null:
		return
	var any_present := false
	var any_using := false
	var any_happy := false
	var any_angry := false
	for other in get_tree().get_nodes_in_group("guests"):
		if other == self:
			continue
		if other.state == State.DEAD or other.state == State.DEPARTING or other.state == State.LEAVING:
			continue
		var other_room := _rooms.room_at(other._current_cell)
		if other_room == null or other_room.id != my_room.id:
			continue
		any_present = true
		if other.state == State.USING:
			any_using = true
		if other.satisfaction >= 75.0:
			any_happy = true
		if other.satisfaction < 25.0:
			any_angry = true
	if not any_present:
		return
	if any_angry:
		_add_satisfaction(-MOOD_ANGRY_DRAIN * 0.5, SAT_REASON_MOOD, "Tense room")
		if state == State.IDLE or state == State.USING:
			thought = "This room is tense..."
	elif any_happy:
		_add_satisfaction(MOOD_HAPPY_GAIN * 0.5, SAT_REASON_MOOD, "Happy company")
		if state == State.IDLE or state == State.USING:
			thought = "Lovely atmosphere here!"
	if has_trait(Trait.LIGHT_SLEEPER) and any_using:
		_add_satisfaction(-LIGHT_SLEEPER_DRAIN * 0.5, SAT_REASON_LIGHT_SLEEPER, "Light sleeper disturbed")
		if state == State.IDLE or state == State.USING:
			thought = "Too noisy in here..."
	elif has_trait(Trait.SOCIALITE):
		_add_satisfaction(SOCIALITE_GAIN * 0.5, SAT_REASON_SOCIALITE, "Great company")
		if state == State.IDLE or state == State.USING:
			thought = "Great company!"


## A rat in the same room costs satisfaction: -0.5/s, VIPs 1.5x
## via _sensitivity (like every other drain). Checked every 0.5s,
## not every frame. Same room is the proxy for "seeing" the rat,
## rooms are small and there is no line-of-sight system. Guests do
## NOT flee rats: a rat is a nuisance, not a danger.
func _tick_rats(delta: float) -> void:
	_rat_timer -= delta
	if _rat_timer > 0.0:
		return
	_rat_timer = 0.5
	if state == State.DEAD or state == State.DEPARTING or state == State.LEAVING:
		return
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null:
		return
	for rat in get_tree().get_nodes_in_group("rats"):
		if not rat.is_alive():
			continue
		var rat_room := _rooms.room_at(rat.current_cell())
		if rat_room == null or rat_room.id != my_room.id:
			continue
		_add_satisfaction(-RAT_SIGHT_DRAIN * 0.5, SAT_REASON_RAT, "Rat in the room")
		if state == State.IDLE or state == State.USING:
			thought = "There's a rat in here!"
			say("Rat!")
		return


## A raider in the same room: unarmed guests run from raiders the
## same way they flee a vacuum (existing _start_fleeing, -10
## satisfaction once per flee). Checked every 0.5s like the rat
## sight check. Guests already fleeing, departing, or leaving are
## not interrupted; a hurt guest is not yanked off a medical bed
## either (the same protection as the satisfaction-0 interrupt).
## The greenhouse boost: a guest who walks into a greenhouse
## room gets a small satisfaction lift. Entry-based, not a
## trickle: the boost is for pathing through, so standing in the
## room earns nothing more, and the cooldown stops a guest
## farming it by pacing a doorway. Staff have no satisfaction,
## so this is guests only. A fleeing guest is panicking, not
## admiring the greenery.
func _tick_greenhouse(delta: float) -> void:
	_greenhouse_timer -= delta
	_greenhouse_cooldown = maxf(0.0, _greenhouse_cooldown - delta)
	if _greenhouse_timer > 0.0:
		return
	_greenhouse_timer = 0.5
	if state == State.DEAD or state == State.DEPARTING or state == State.LEAVING or state == State.FLEEING:
		return
	var room := _rooms.room_at(_current_cell)
	var entered: bool = room != null and room != _last_room and _current_cell != _last_room_cell
	_last_room = room
	_last_room_cell = _current_cell
	if not entered:
		return
	if room.is_greenhouse and _greenhouse_cooldown <= 0.0:
		_add_satisfaction(GREENHOUSE_BOOST, SAT_REASON_GREENHOUSE, "Lovely greenhouse")
		thought = "Lovely greenhouse!"
		_greenhouse_cooldown = GREENHOUSE_COOLDOWN



# --- Personalities (2026-12-17) -------------------------------------------
func _tick_personalities(delta: float) -> void:
	if state == State.DEAD or state == State.DEPARTING or state == State.LEAVING or state == State.ARRIVING:
		return
	if has_trait(Trait.SLOB):
		_slob_timer -= delta
		if _slob_timer <= 0.0:
			_slob_timer = SLOB_MESS_INTERVAL
			if _rooms.room_at(_current_cell) != null:
				_leave_mess(true)
	if has_trait(Trait.HEALER):
		_healer_timer -= delta
		if _healer_timer <= 0.0:
			_healer_timer = 0.5
			_heal_room_mates(HEALER_RATE * 0.5)
	if state == State.IDLE or state == State.WANDER:
		_try_personality_combat(delta)


func _heal_room_mates(amount: float) -> void:
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null:
		return
	for group_name in ["guests", "staff", "traders"]:
		for other in get_tree().get_nodes_in_group(group_name):
			if other == self or not is_instance_valid(other) or not other.is_alive():
				continue
			if other is Guest and other.has_trait(Trait.DESPERADO):
				continue
			if other is Staff and other.is_bot:
				continue
			var other_room := _rooms.room_at(other.current_cell())
			if other_room == null or other_room.id != my_room.id:
				continue
			var before: float = other.health
			other.health = minf(100.0, other.health + amount)
			if other.health > before:
				add_opinion_daily("heal", other.agent_id(), agent_id(), 2)


func _start_floor_sleep() -> void:
	clear_coffee_buff()
	_release_all_claims()
	_claim_current_tile()
	_use_need = "rest"
	_use_machine = StationGrid.Machine.NONE
	_use_price = 0
	_use_target = 100.0
	state = State.FLOOR_SLEEPING
	thought = "Sleeping on the floor..."
	status_changed.emit()


func _tick_floor_sleep(delta: float) -> void:
	rest = minf(100.0, rest + Agent.BED_SLEEP_REFILL_RATE * FLOOR_SLEEP_RATE_FACTOR * delta)
	if rest >= 100.0:
		_refund_unavailable_malus()  # a completed sleep, bed or floor (Renowned Hotel)
	if rest >= 100.0 or _stay_timer <= 0.0:
		state = State.IDLE
		_idle_timer = 1.0
		thought = "Slept on the floor"
		status_changed.emit()
		_decide()


func _try_personality_combat(delta) -> void:
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null or my_room.is_airlock:
		return
	# Opinion brawls (Matt, 2026-12-23): encounter roll every 2s,
	# 25% trigger, gates by pairing (see Agent.brawl_gate_open),
	# 60s pair cooldown, health above each side's stop threshold.
	_opinion_brawl_timer -= delta
	if _opinion_brawl_timer <= 0.0:
		_opinion_brawl_timer = 2.0
		if health > brawl_stop_health() and randf() < BRAWL_TRIGGER_CHANCE:
			var candidates: Array = []
			for group in ["guests", "staff"]:
				for other in get_tree().get_nodes_in_group(group):
					if other == self or not other.opinion_eligible() or not other.is_alive():
						continue
					if other.health <= other.brawl_stop_health():
						continue
					if other is Guest and other.state != State.IDLE and other.state != State.WANDER and other.state != State.FIGHTING:
						continue
					if other is Staff and other.state != Staff.State.IDLE and not (other.state == Staff.State.BRAWLING and other._brawl_target == self):
						continue
					if not brawl_gate_open(other) or not brawl_pair_ready(agent_id(), other.agent_id()):
						continue
					var r := _rooms.room_at(other.current_cell())
					if r != null and r.id == my_room.id:
						candidates.append(other)
			if not candidates.is_empty():
				candidates.shuffle()
				_start_combat(candidates[0], true)
				return
	if has_trait(Trait.GUNSLINGER) or has_trait(Trait.DESPERADO):
		for raider in get_tree().get_nodes_in_group("raiders"):
			if has_trait(Trait.DESPERADO):
				break
			if raider.is_alive():
				var rr := _rooms.room_at(raider.current_cell())
				if rr != null and rr.id == my_room.id:
					_start_combat(raider, false)
					return
		for rat in get_tree().get_nodes_in_group("rats"):
			if rat.is_alive():
				var rr2 := _rooms.room_at(rat.current_cell())
				if rr2 != null and rr2.id == my_room.id:
					_start_combat(rat, false)
					return
	if has_trait(Trait.DESPERADO):
		for other in get_tree().get_nodes_in_group("guests"):
			if other == self or not other.is_alive():
				continue
			if not other.has_trait(Trait.GUNSLINGER) and not other.has_trait(Trait.DESPERADO):
				continue
			var r3 := _rooms.room_at(other.current_cell())
			if r3 != null and r3.id == my_room.id:
				_start_combat(other, false)
				return


func _start_combat(target, melee: bool) -> void:
	_release_all_claims()
	_stop_chat()
	_stop_petting()
	_combat_target = target
	_combat_melee = melee
	_combat_timer = 0.0
	_melee_repath_timer = 0.0
	_melee_target_cell = NONE_CELL
	_path.clear()
	state = State.FIGHTING
	thought = "Brawling!" if melee else "Drawing a pistol!"
	say("Let's fight!" if melee else "Get down!")
	if melee:
		note_brawl_started(agent_id(), target.agent_id())
		note_brawl_witnesses(target)
	elif target.is_in_group("raiders"):
		note_raider_bond()
	status_changed.emit()


func _end_combat() -> void:
	_combat_target = null
	state = State.IDLE
	_idle_timer = 1.0
	status_changed.emit()


func _tick_combat(delta: float) -> void:
	var target = _combat_target
	if target == null or not is_instance_valid(target) or not target.is_alive():
		_end_combat()
		return
	if _combat_melee and (health <= brawl_stop_health() or target.health <= target.brawl_stop_health()):
		finish_brawl_outcome(target)
		_end_combat()
		return
	var my_room := _rooms.room_at(_current_cell)
	var target_room := _rooms.room_at(target.current_cell())
	if my_room == null or target_room == null or my_room.id != target_room.id:
		_end_combat()
		return
	if _combat_melee:
		# Bout ends if the partner stops being available: a guest
		# partner who starts a use or departs, a staff partner who
		# takes a job — chasing them is the endless loop Matt
		# flagged, so the bout only continues against an idle,
		# wandering, or mutually brawling partner.
		if target is Guest and target.state != State.IDLE and target.state != State.WANDER and target.state != State.FIGHTING:
			_end_combat()
			return
		if target is Staff and target.state != Staff.State.IDLE and target.state != Staff.State.BRAWLING:
			_end_combat()
			return
		var partner_targeting_me: bool = (target is Guest and target.state == State.FIGHTING and target._combat_target == self) or (target is Staff and target.state == Staff.State.BRAWLING and target._brawl_target == self)
		var approach: int = _melee_approach(target, partner_targeting_me, delta)
		if approach == MELEE_UNREACHABLE:
			_end_combat()
			return
		if approach == MELEE_APPROACH:
			return
	elif not _path.is_empty():
		_move_along_path(delta)
		return
	_combat_timer -= delta
	if _combat_timer > 0.0:
		return
	if _combat_melee:
		_combat_timer = BRAWLER_INTERVAL
		target.take_damage(BRAWLER_DAMAGE, "Beaten to death")
		return
	_combat_timer = float(Staff.WEAPON_TIERS[clampi(weapon_tier, 0, Staff.WEAPON_TIERS.size() - 1)]["interval"])
	if has_trait(Trait.DESPERADO):
		hostile = true
	var hit := randf() < clampf(0.5 - dark_hit_penalty(), 0.05, 0.95)
	shot_fired.emit(position, target.position if hit else target.position + Vector2(24, -12))
	if not hit:
		thought = "Missed!"
		return
	var killed := false
	if target.has_method("take_hit"):
		killed = target.take_hit(float(Staff.WEAPON_TIERS[clampi(weapon_tier, 0, Staff.WEAPON_TIERS.size() - 1)]["damage"]))
	else:
		target.take_damage(float(Staff.WEAPON_TIERS[clampi(weapon_tier, 0, Staff.WEAPON_TIERS.size() - 1)]["damage"]), "Shot dead")
		killed = not target.is_alive()
	if killed and has_trait(Trait.GUNSLINGER):
		_add_satisfaction(PERSONALITY_SATISFACTION, SAT_REASON_PERSONALITY, "Got the kill")
		thought = "Got it!"
		_end_combat()


## Ledger category for the current use, by need (Matt,
## 2026-12-18): meals are Dining, drinks/games/machines are
## Entertainment, beds Lodging, treatment Medical Treatment.
func _ledger_category() -> String:
	if _use_machine == StationGrid.Machine.CRYOPOD:
		return "medical"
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


## Thief catch roll at use start. Returns false when caught and
## refusing (hostile, use aborted by caller).
func _thief_catch_check(price: int) -> bool:
	_use_stolen = _is_stolen_use(price)
	if not _use_stolen:
		return true
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null:
		return true
	var witness = null  # the staff member who catches the thief; they shout it
	for member in get_tree().get_nodes_in_group("staff"):
		if member.is_bot or not member.is_alive():
			continue
		var r := _rooms.room_at(member.current_cell())
		if r != null and r.id == my_room.id:
			# Witnessed stealing: -4 toward the thief (once per
			# day per pair; caught adds -2 more below, total -6).
			add_opinion_daily("theft", member.agent_id(), agent_id(), -4)
			if witness == null:
				witness = member
	if witness == null or randf() >= THIEF_CATCH_CHANCE:
		return true
	witness.say("Thief!")
	add_opinion_ids(witness.agent_id(), agent_id(), -2, "Caught stealing")
	if credits >= price * 2:
		credits -= price * 2
		spent += price * 2
		if price > 0:
			pop_feedback("credits", true)
		paid.emit(price * 2, self, _ledger_category())
		_use_stolen = false
		_use_paid = true
		thought = "Caught! Paid double"
		return true
	hostile = true
	thought = "Caught stealing — refusing to pay!"
	say("No way!")
	return false

func _tick_raiders(delta: float) -> void:
	_raider_timer -= delta
	if _raider_timer > 0.0:
		return
	_raider_timer = 0.5
	if state == State.DEAD or state == State.DEPARTING or state == State.LEAVING or state == State.FLEEING:
		return
	# A guest actually in treatment (walking to or using a medical
	# bed) is not yanked off it. But a hurt guest who is idle,
	# wandering, or has no bed to go to still flees like anyone
	# else: health never regenerates on its own, so standing still
	# in a room with a raider is death.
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
		if has_trait(Trait.GUNSLINGER):
			_start_combat(raider, false)
		elif has_trait(Trait.DESPERADO):
			pass  # raiders ignore desperados; they ignore raiders
		else:
			_start_fleeing("raider")
		return


# --- Conversations ---------------------------------------------------------
# Proximity-chat hooks for Agent._tick_chat (Matt, 2026-12-22).
# Chats overlay whatever the guest is doing; eligibility excludes
# sleeping, treatment, hygiene, fighting, fleeing, arriving and
# leaving. Eating, drinking and games are prime chat time.

func _chat_kind() -> String:
	return "guest"


func _chat_eligible() -> bool:
	if hostile:
		return false
	match state:
		State.IDLE, State.WANDER, State.TO_FACILITY:
			return true
		State.USING:
			return _use_need == "hunger" or _use_need == "recreation"
		_:
			return false


func _chat_mood() -> float:
	return satisfaction


func _chat_initiative_multiplier() -> float:
	return 1.8 if has_trait(Trait.SOCIALITE) else 1.0


func _chat_outcome_bonus() -> float:
	var bonus := 0.0
	if has_trait(Trait.SOCIALITE):
		bonus += 0.1
	if has_trait(Trait.IMPULSIVE):
		bonus -= 0.1
	if has_trait(Trait.BRAWLER):
		bonus -= 0.1
	if has_trait(Trait.DRUNK):
		bonus += 0.05
	return bonus


func _chat_foodie() -> bool:
	return has_trait(Trait.FOODIE)


func _chat_funny_chance() -> float:
	return 0.35 if has_trait(Trait.SOCIALITE) else 0.15


## Topic from what this guest is doing / is like. Agent combines
## both sides' hints with room context (cat, danger, Renowned).
func _chat_topic_hint() -> String:
	if not _drink_kind.is_empty() or _use_machine == StationGrid.Machine.BAR:
		return "drink"
	if _use_need == "hunger" or has_trait(Trait.FOODIE):
		return "food"
	if _use_machine in [StationGrid.Machine.SABACC, StationGrid.Machine.HOLO_CHESS, StationGrid.Machine.HOLOVISION, StationGrid.Machine.JUKEBOX] or has_trait(Trait.GAMER):
		return "game"
	if has_trait(Trait.HIGH_ROLLER):
		return "money"
	if has_trait(Trait.DRUNK):
		return "drink"
	if thought.begins_with("No ") or thought.begins_with("Can't afford") or thought.contains("closed") or thought.contains("needs repair"):
		return "question"
	if satisfaction >= 85.0:
		return "star"
	return ""


## Guest outcome, unchanged values: good recreation +15 /
## satisfaction +2, bad -10 / -3, whoever the partner was.
## Thought only when idle/wandering, so a chat never overwrites
## the activity line of a guest mid-use.
func _apply_chat_outcome(good: bool, _glyph: String) -> void:
	if good:
		_apply_conversation_effect(CONVERSATION_GOOD_REC, CONVERSATION_GOOD_SAT)
	else:
		_apply_conversation_effect(CONVERSATION_BAD_REC, CONVERSATION_BAD_SAT)
	if state == State.IDLE or state == State.WANDER:
		thought = "Great chat!" if good else "Awkward silence..."
		status_changed.emit()


## Apply a chat outcome: recreation moves (clamped 0-100),
## satisfaction through _add_satisfaction, so archetype
## sensitivity applies.
func _apply_conversation_effect(rec_change: float, sat_change: float) -> void:
	var rec := _need_value("recreation")
	_set_need("recreation", clampf(rec + rec_change, 0.0, 100.0))
	_add_satisfaction(sat_change, SAT_REASON_CONVERSATION, "Great chat" if sat_change >= 0.0 else "Awkward silence")


## Mousetrap (Matt, 2026-12-27): stepping on a set trap springs
## it, 5 HP and -3 satisfaction, glyph bubble only — no shout
## words overhead. Staff/trader/cats never trigger it (only
## guests and rats check). Checked every tick on the guest's
## cell, so walking over it mid-path counts.
func _tick_mousetrap() -> void:
	if state == State.DEAD:
		return
	if _grid.spring_mousetrap(_current_cell):
		_add_satisfaction(-3.0, SAT_REASON_PERSONALITY, "Stepped on a mousetrap")
		say("Ow! Mousetrap!")
		take_damage(5.0, "Killed by a mousetrap")


## Seeing a cat asleep in its bed: +1 satisfaction, once per
## guest per day (600s), same room. 1s scan, cats are few.
func _tick_sleeping_cat(delta: float) -> void:
	_sleeping_cat_cooldown = maxf(0.0, _sleeping_cat_cooldown - delta)
	_sleeping_cat_timer -= delta
	if _sleeping_cat_timer > 0.0 or _sleeping_cat_cooldown > 0.0:
		return
	_sleeping_cat_timer = 1.0
	var my_room := _rooms.room_at(_current_cell)
	if my_room == null:
		return
	for cat in get_tree().get_nodes_in_group("cats"):
		if not cat.is_alive() or not cat.is_sleeping():
			continue
		var cat_room := _rooms.room_at(cat.current_cell())
		if cat_room == null or cat_room.id != my_room.id:
			continue
		_add_satisfaction(1.0, SAT_REASON_PET, "Sleeping cat")
		_sleeping_cat_cooldown = 600.0
		return


# --- Petting ---------------------------------------------------------------
#
# Petting a cat works the same way conversations do: an idle guest
# in a room with a free cat stops and pets it for a few seconds.
# The reward is the same as a good chat (recreation +15,
# satisfaction +2), and the cooldown is the same 30s, so petting
# does not spam. Only a wandering cat can be petted — a hunting
# cat is busy, a fleeing cat is panicking — and only one guest
# pets a cat at a time.

## Try to start petting a cat in this room. Called from the IDLE
## branch of _process when the idle timer runs out, and from
## _decide() when the guest cannot do anything else: petting is
## something to do when there is nothing else to do. Returns true
## when a pet started. No petting in an airlock (guests there are
## passing through to board), and the guest may not be standing on
## a facility tile, or the pet would block that POI for everyone
## else.
func _try_start_petting() -> bool:
	if _pet_cooldown > 0.0:
		return false
	if _grid.get_machine(_current_cell) != StationGrid.Machine.NONE and not StationGrid.is_floor_item(_grid.get_machine(_current_cell)):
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
## it was still being pet by this guest) and so does this guest.
## Idempotent, so it is safe to call from _start_departing,
## _start_fleeing, _die, and the PETTING branch alike.
func _stop_petting() -> void:
	var cat = _pet_cat
	_pet_cat = null
	if cat != null and is_instance_valid(cat) and cat._petter == self:
		cat.stop_being_pet(self)
	if state == State.PETTING:
		state = State.IDLE
		_idle_timer = 1.0
		status_changed.emit()


## A pet ran its course: recreation and satisfaction land, the
## guest goes on cooldown so pets do not spam, then the pet ends.
func _finish_petting() -> void:
	var cat = _pet_cat
	if cat == null or not is_instance_valid(cat):
		_stop_petting()
		return
	var rec := _need_value("recreation")
	_set_need("recreation", clampf(rec + PET_REC, 0.0, 100.0))
	if cat.carrying_toy():
		# Playing with the cat's toy (Matt, 2026-12-27): +3
		# instead of the pet's +2, and the cat drops the toy.
		_add_satisfaction(3.0, SAT_REASON_PET, "Played with the cat")
		thought = "Played with the cat!"
		cat.drop_toy_near(_current_cell)
	else:
		_add_satisfaction(PET_SAT, SAT_REASON_PET, "Petted a cat")
		thought = "Petted a cat!"
	_chat_outcome_glyph = "cat"  # cat bubble over the petter (Matt, 2026-12-22)
	_chat_outcome_timer = CHAT_OUTCOME_TIME
	_redraw_chat_bubble()
	_pet_cooldown = PET_COOLDOWN
	cat_petted.emit()
	_stop_petting()


## Good-chat odds. Guest-guest keeps the pre-rework weighted
## roll: mood first (both happy is best, anyone angry is
## worst), then same archetype, travelling together, the
## personality bonuses, VIP/Backpacker snobbery, room tier,
## mess, Foodie over a meal. Guest-staff uses Agent's generic
## mood/trait/room roll. PERSONALITY_CHAT_DISPATCH
## (2026-12-30): personality bonuses come from
## _chat_outcome_bonus() on both sides — the old inline
## Socialite/Impulsive lines silently dropped the Brawler
## (-0.1) and Drunk (+0.05) bonuses in guest-guest chats,
## the most common pairing.
func _chat_good_chance(partner: Agent) -> float:
	if not (partner is Guest):
		return super._chat_good_chance(partner)
	var other_guest: Guest = partner
	var chance := 0.6
	var happy_me: bool = satisfaction >= 75.0
	var happy_them: bool = other_guest.satisfaction >= 75.0
	var angry_me: bool = satisfaction < 25.0
	var angry_them: bool = other_guest.satisfaction < 25.0
	if happy_me and happy_them:
		chance = 0.85
	elif happy_me or happy_them:
		chance = 0.7
	elif angry_me and angry_them:
		chance = 0.1
	elif angry_me or angry_them:
		chance = 0.25
	if archetype == other_guest.archetype:
		chance += 0.1
	if is_instance_valid(_group_partner) and _group_partner == partner:
		chance += 0.15
	chance += _chat_outcome_bonus() + other_guest._chat_outcome_bonus()
	if (archetype == Archetype.VIP and other_guest.archetype == Archetype.BACKPACKER) or (archetype == Archetype.BACKPACKER and other_guest.archetype == Archetype.VIP):
		chance -= 0.15
	var room := _rooms.room_at(_current_cell)
	if room != null:
		if room.quality_tier > 0:
			chance += 0.05 * float(room.quality_tier)
		if _room_has_mess(_current_cell):
			chance -= 0.1
		if (has_trait(Trait.FOODIE) or other_guest.has_trait(Trait.FOODIE)) and _room_has_machine(room, StationGrid.Machine.BASIC_TABLE):
			chance += 0.1
	if _near_candle() or partner._near_candle():
		chance += 0.10  # candlelit table (Matt, 2026-12-30)
	chance += float(opinion_of(partner) + partner.opinion_of(self)) * 0.5 * OPINION_CHAT_ODDS_PER_POINT
	return clampf(chance, 0.05, 0.95)


## Does `room` hold a machine of kind `machine`? Used for the
## Foodie conversation bonus (chatting over a meal in a dining
## room), the same cell-by-cell scan _is_dedicated_room uses.
func _room_has_machine(room, machine: int) -> bool:
	for c in room.cells:
		# Stand rule: counted identity, so a lamp/coffee stand
		# is not a basic table for the Foodie chat bonus.
		if _grid.counted_machine_at(c) == machine:
			return true
	return false


## If the current path now crosses a solid tile (a wall was built on
## it, or its room lost air), re-path to the same target or re-decide.
func _validate_path() -> void:
	# NAV_PATH_REVALIDATE_MACHINES_COMBAT (2026-12-29): FIGHTING
	# included — a melee approach path (Agent._melee_approach owns
	# it, destination the claimed tile beside the partner in
	# _target_cell) must not walk through a machine that completed
	# or was repaired on the route.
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
			# would re-path every guest walking to a bed.
			if not corner_blocked and i == _path.size() - 1 and _grid.get_machine(_path[i]) != StationGrid.Machine.NONE:
				continue
			var target := _target_cell
			var path := _path_to(target)
			if path.is_empty():
				if state == State.FIGHTING:
					# Drop the stale approach and let the next
					# combat tick re-choose beside the partner
					# (or end the bout MELEE_UNREACHABLE); a ranged
					# fighter just shoots from where they stand.
					# Never _decide() mid-fight.
					_path.clear()
					_path_index = 0
					_melee_repath_timer = 0.0
					_melee_target_cell = NONE_CELL
				elif state == State.DEPARTING:
					_start_departing()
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
	# guests depends on that room's air — the incremental refresh
	# at tiles_changed time still saw the old rooms. This fires
	# only from RoomMap.rebuild(), i.e. on structural changes;
	# machine toggles, wear, repair and mess only relabel rooms
	# and no longer emit rooms_changed, so this is not the old
	# hot path in another coat.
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
	# fixture checks below, whose early returns (DEPARTING/LEAVING)
	# would skip it; a fixture-gone _decide() after this simply
	# replaces whatever path validation left.
	_validate_path()
	# A fixture the guest was heading for or using may be gone.
	if state == State.DEPARTING or state == State.LEAVING:
		# A machine was built on the tile this guest is waiting
		# on (or walking to): step off and find another spot.
		if _target_cell != NONE_CELL and _grid.get_machine(_target_cell) != StationGrid.Machine.NONE:
			_release_all_claims()
			_start_departing()
		return
	if state == State.TO_FACILITY and _target_cell != NONE_CELL:
		if _use_target_gone():
			_decide()
	elif state == State.USING:
		_tick_using(0.0)


# --- Doors -----------------------------------------------------------------





func _close_my_doors() -> void:
	_close_my_doors_except(Vector2i(-999, -999))


# --- Drawing ---------------------------------------------------------------

func _draw() -> void:
	if _grid == null:
		return
	_draw_path()
	# CRYOPOD_HIDDEN_GUEST (Matt, 2026-12-28): sealed in the pod,
	# only the occupied silhouette shows — no body, no name label.
	if state == State.USING and _use_machine == StationGrid.Machine.CRYOPOD:
		return
	_draw_body()
	_draw_name_label()
	# No need bars or thought text above guests (Matt,
	# 2026-12-14 / 2026-12-21): needs and the thought line read
	# in the inspector and People tab. Only a brief shout
	# (Agent.say) is drawn overhead.




## Sprite per archetype, in res://assets/agents/: the VIP is the
## "high" guest, the trader the "mid", the backpacker the "low".
## All 32x32, facing right; _draw_agent_sprite (Agent) flips them
## when the guest moves left or down.
const GUEST_TEXTURES := {
	Archetype.BACKPACKER: preload("res://assets/agents/guest_low.png"),
	Archetype.TRADER: preload("res://assets/agents/guest_mid.png"),
	Archetype.VIP: preload("res://assets/agents/guest_high.png"),
}


func _draw_body() -> void:
	# The sprite shows the archetype, tinted only by the room
	# light; no state colours (Matt, 2026-12-14). The archetype
	# letter is gone — the sprite is the read.
	var texture: Texture2D = GUEST_TEXTURES[archetype]
	_draw_agent_sprite(texture)
	if state == State.DEAD:
		var font := ThemeDB.fallback_font
		draw_string(font, Vector2(-4, 4), "X", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)






## Guest served (meal/drink/game completed): +1 toward the nearest
## human staff member in the room. Stock is anonymous, so the
## actual cook/bartender is not identifiable; nearest staff present
## is the approximation (flagged for Matt).
func _note_served_by_staff() -> void:
	var room := _rooms.room_at(_current_cell)
	if room == null:
		return
	var best = null
	var best_dist := 999
	for member in get_tree().get_nodes_in_group("staff"):
		if member.is_bot or member.is_for_sale or not member.is_alive():
			continue
		var r := _rooms.room_at(member.current_cell())
		if r == null or r.id != room.id:
			continue
		var dist: int = maxi(absi(_current_cell.x - member.current_cell().x), absi(_current_cell.y - member.current_cell().y))
		if dist < best_dist:
			best_dist = dist
			best = member
	if best != null:
		add_opinion_toward(best, 1, "Good service")
