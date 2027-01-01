class_name RoomMap
extends RefCounted
## Finds rooms (connected floor regions), remembers how much air each holds,
## and records which doors connect which rooms.
##
## Rules:
##  - A room is a group of FLOOR tiles connected up/down/left/right.
##  - Walls AND doors both separate rooms, open or closed, so rooms stay stable
##    while agents walk through doors. The Atmosphere class moves air through
##    open doors using `door_links`.
##  - A floor tile touching empty space (or the map edge) is a breach tile.
##
## Rooms are rebuilt from scratch after any edit, so their objects are
## replaced. To keep air levels across rebuilds, each room's air is stored
## per-cell before the rebuild and averaged back into the new rooms. That means
## splitting a room divides its air between the halves, merging two rooms
## averages them, and brand-new floor tiles start empty.

signal rooms_changed
## Emitted when a service-hours override or a station/type
## default is edited through the service-hours API below (not
## on the hour ticking over, and not on a room rebuild: those
## already refresh through rooms_changed / the HUD timer).
## The later timetable UI listens to this to redraw its bars.
signal service_hours_changed

class Room extends RefCounted:
	const BREATHABLE_AIR := 0.5

	var id: int
	var cells: Array[Vector2i] = []
	var breach_cells: Array[Vector2i] = []  # floor tiles touching open space
	var air := 0.0  # 0.0 = vacuum, 1.0 = full pressure
	var room_type := ""  # the sheet room type ("Hotel Room", "Dining", "Hall", "Multi-purpose", ...); blank if none. Drives the label and the tier.
	var label := ""  # derived from room_type and quality_tier; blank if none
	var categories: Array[String] = []  # the winning label's categories: one for a pure room, both components for a combo, every category present for a multi-purpose room, empty for greenhouse/utility rooms
	var is_combo := false  # true when room_type is a named combination room type (see COMBOS)
	var served_needs: Array[String] = []  # the needs the winning label serves, pure and combo alike (see PURE_LABELS and COMBOS); empty for greenhouse/utility/multi-purpose rooms. A guest whose purpose demands exactly these needs earns the combo bonus in a combo room (see guest.gd).
	var is_staff_only := false  # true when the room is only reachable through staff doors (see _compute_staff_rooms)
	var is_airlock := false  # true when the room has a door out to vacuum, a door to the station, and no machines (wall lights exempt, Matt 2026-12-15): an airlock is just floor, walls (and possibly windows) and its two doors, so no shuttle docks at a room with a POI in it (see _compute_airlocks)
	var outer_door := Vector2i(-1, -1)  # the exterior door cell, when this room is an airlock
	var is_cargo_dock := false  # true when the room is a cargo dock: like an airlock, but at least CARGO_DOCK_MIN_FLOOR_TILES floor tiles with a bounding box at least 3 wide and 3 tall, and a run of at least CARGO_DOCK_MIN_EXTERIOR_DOORS adjacent exterior doors (see _compute_cargo_docks). Trader ships dock here, never at a standard airlock.
	var outer_doors: Array[Vector2i] = []  # every exterior door cell, when this room is a cargo dock (all of them are held open and sealed while a trader is docked)
	var primary_door := Vector2i(-1, -1)  # the middle door of the longest exterior-door run: the trader ship approaches and anchors here
	var is_eva_airlock := false  # true when the room is an EVA Airlock (EVA step 1, Matt 2026-12-15): a spacesuit rack, an exterior STAFF door (staff door with space on the other side — there is no separate EVA door tile), an interior door/staff door to another room, and at least a 2x2 floor (see _compute_eva_airlocks). Ships never dock here: the exterior door is a staff door, which _compute_airlocks/_compute_cargo_docks already skip, and the rack is a machine, which also disqualifies both
	var eva_outer_door := Vector2i(-1, -1)  # the first exterior staff door cell, when this room is an EVA Airlock (step 2: the door suited staff path through to space)
	var quality_tier := -1  # -1 = untiered (multi-purpose, utility type, or no type at all), else 0 Modest, 1 Comfortable, 2 Top-end, 3 Renowned. Every pure/combo/greenhouse/crew/medbay room is at least Modest (Matt, 2026-12-13: no rooms below Modest). Drives the price multiplier (see QUALITY_TIER_MULTIPLIERS) and the VIP gate.
	var window_count := 0  # WINDOW tiles in the room's walls (see _compute_types): a view of the stars
	var plant_count := 0  # PLANT machines on the room's floor (see _compute_types)
	var is_greenhouse := false  # true when room_type is "Greenhouse" (see _compute_types)
	var service_needs: Array[String] = []  # the guest service bars this room has, from the need-meeting machines present (see SERVICE_MACHINE_NEED): a subset of ["hunger", "rest", "recreation"] in that order. NOT served_needs: the label may serve a need with no bar here (a Diner's kitchen), and a bar may exist for a need the label does not serve (a sabacc in a Hotel Room makes a Resort, but a bed + table + sabacc multi-purpose room still has all three bars). Unnamed and multi-purpose rooms get bars too. Staff-only rooms list their bars here as well; the guest-facing queries exclude them.

	func is_sealed() -> bool:
		return breach_cells.is_empty()

	func is_breathable() -> bool:
		return air >= BREATHABLE_AIR


## A door between two rooms, or between a room and open space (room_b == null).
class DoorLink extends RefCounted:
	var cell: Vector2i
	var room_a: Room
	var room_b: Room
	var is_staff := false  # true when the door tile is a STAFF_DOOR
	var is_vent := false  # true when the tile is a VENT: air flows like an open door, but nobody walks through it, so it is not a door for airlocks or staff rooms


const DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]

## Room quality tiers, from the Google Sheet Rooms tab (Matt,
## 2026-12-08): Modest, Comfortable, Top-end, Renowned. The tier
## is what a room qualifies for by its size and required items
## (see ROOM_TIERS), and it replaces the old 0-100 quality score
## and the Basic/Standard/Comfort/Luxury names. The multiplier is
## what a guest pays for a facility in a room of that tier, times
## the base price (see guest.gd): a bed costs 60/75/90/120cr. The
## multipliers are unchanged from the old tiers. VIPs need a tier
## of 2 or more (Top-end or Renowned), which matches the sheet.
const QUALITY_TIER_NAMES: Array[String] = ["Modest", "Comfortable", "Top-end", "Renowned"]
const QUALITY_TIER_MULTIPLIERS: Array[float] = [1.0, 1.25, 1.5, 2.0]

## Which room type a core machine belongs to. These are the
## agent-usable machines that define a room's category and anchor
## label candidates (see _compute_types). Machines not listed
## here never define a category, so extra chairs, lamps,
## nightstands, dressers, phones, plants, windows and floor
## finishes never break a label on their own (Matt, 2026-12-08).
## Toilets and showers, life support and generators are also not
## here: they are fallback utility kinds (see _fallback_type).
## The spacesuit rack is not here either: it defines no category
## and fills no need, so a rack alone never makes a room a guest
## facility; EVA Airlock labelling keys on the rack plus its
## doors directly (see _compute_eva_airlocks).
## so a bedroom with a shower or life support stays a bedroom,
## and a room with only a shower is a Bathroom.
const CATEGORY_FOR_MACHINE := {
	StationGrid.Machine.BED: "Hotel Room",
	StationGrid.Machine.DOUBLE_BED: "Hotel Room",
	StationGrid.Machine.BASIC_TABLE: "Dining",
	StationGrid.Machine.ELEGANT_TABLE: "Dining",
	StationGrid.Machine.LARGE_TABLE: "Dining",
	StationGrid.Machine.KITCHEN: "Kitchen",
	StationGrid.Machine.GOURMET_KITCHEN: "Kitchen",
	StationGrid.Machine.VENDING: "Kitchen",
	StationGrid.Machine.REFRIGERATOR: "Kitchen",
	StationGrid.Machine.BAR: "Bar",
	StationGrid.Machine.BEER_FRIDGE: "Bar",
	StationGrid.Machine.WINE_RACK: "Bar",
	StationGrid.Machine.LIQUOR_SHELF: "Bar",
	StationGrid.Machine.JUKEBOX: "Bar",
	StationGrid.Machine.HOLO_CHESS: "Casino / Lounge",
	StationGrid.Machine.HOLOVISION: "Casino / Lounge",
	StationGrid.Machine.SABACC: "Casino / Lounge",
	StationGrid.Machine.TELESCOPE: "Observation Deck",
	StationGrid.Machine.CREW_BUNK: "Crew Quarters",
	StationGrid.Machine.REC_CONSOLE: "Crew Quarters",
	StationGrid.Machine.MEDICAL_BED: "Medbay",
	StationGrid.Machine.MEDICAL_VENDING: "Medbay",
	StationGrid.Machine.CRYOPOD: "Medbay",  # CRYOPOD: Medbay category, fills no NEED_FOR_MACHINE need like other medical machines
	StationGrid.Machine.FUEL_TANK: "Fuel Station",
	StationGrid.Machine.LARGE_FUEL_TANK: "Fuel Station",
	StationGrid.Machine.VERY_LARGE_FUEL_TANK: "Fuel Station",
}

## Which guest need a core machine fills (Matt, 2026-12-13).
## Production counts as the need it produces for: kitchen and
## vending machines fill hunger, drink production fills
## recreation. Labelling is need-based: a label is valid only
## when every need filled in the room is one the label serves,
## so bars inside a Renowned Casino (recreation in a recreation
## room) keep the Casino label, while a sabacc dropped into a
## Renowned Hotel (recreation in a rest room) breaks it.
## Machines absent here fill no guest need and never break a
## label: seating, lamps, nightstands, dressers, phones, plants,
## ferns, fountains, windows, floor finishes, toilets and
## showers (hygiene), life support, generators, reactors,
## medical machines (health) and fuel machines. Crew bunks and
## rec consoles fill staff rest/recreation for validity, though
## Crew Quarters labelling keeps its own precedence below.
const NEED_FOR_MACHINE := {
	StationGrid.Machine.BED: "rest",
	StationGrid.Machine.DOUBLE_BED: "rest",
	StationGrid.Machine.BASIC_TABLE: "hunger",
	StationGrid.Machine.ELEGANT_TABLE: "hunger",
	StationGrid.Machine.LARGE_TABLE: "hunger",
	StationGrid.Machine.KITCHEN: "hunger",
	StationGrid.Machine.GOURMET_KITCHEN: "hunger",
	StationGrid.Machine.VENDING: "hunger",
	StationGrid.Machine.REFRIGERATOR: "hunger",
	StationGrid.Machine.BAR: "recreation",
	StationGrid.Machine.BEER_FRIDGE: "recreation",
	StationGrid.Machine.WINE_RACK: "recreation",
	StationGrid.Machine.LIQUOR_SHELF: "recreation",
	StationGrid.Machine.JUKEBOX: "recreation",
	StationGrid.Machine.HOLO_CHESS: "recreation",
	StationGrid.Machine.HOLOVISION: "recreation",
	StationGrid.Machine.SABACC: "recreation",
	StationGrid.Machine.TELESCOPE: "recreation",
	StationGrid.Machine.CREW_BUNK: "rest",
	StationGrid.Machine.REC_CONSOLE: "recreation",
	StationGrid.Machine.FUEL_TANK: "fuel",
	StationGrid.Machine.LARGE_FUEL_TANK: "fuel",
	StationGrid.Machine.VERY_LARGE_FUEL_TANK: "fuel",
}

## Guest service hours (phase 3, steps 1-3, 2026-12-14).
## A room has a service bar only for a need a guest can
## actually meet there, judged by the need-meeting machines
## present (SERVICE_MACHINE_NEED), never by the label:
## dining tables are Food, beds are Rest, and the gaming
## machines plus the bar and jukebox are Fun. Production is
## staff-side and gets no bar: kitchen / gourmet kitchen /
## vending / refrigerator and the drink-production machines
## (beer fridge, wine rack, liquor shelf) are absent here,
## as are the crew bunk and rec console (staff facilities),
## toilets/showers (hygiene), medical machines (health) and
## every utility machine. Health and hygiene are always
## open. A Kitchen, Crew Quarters, Greenhouse, Bathroom,
## Medbay, Fuel Station or utility room therefore has no
## bars unless the player puts a need-meeting machine in it,
## in which case it gets that bar like any unnamed or
## multi-purpose room.
const SERVICE_NEEDS: Array[String] = ["hunger", "rest", "recreation"]
const SERVICE_LABELS := {"hunger": "Food", "rest": "Rest", "recreation": "Fun"}
const SERVICE_MACHINE_NEED := {
	StationGrid.Machine.BASIC_TABLE: "hunger",
	StationGrid.Machine.ELEGANT_TABLE: "hunger",
	StationGrid.Machine.LARGE_TABLE: "hunger",
	StationGrid.Machine.BED: "rest",
	StationGrid.Machine.DOUBLE_BED: "rest",
	StationGrid.Machine.HOLO_CHESS: "recreation",
	StationGrid.Machine.HOLOVISION: "recreation",
	StationGrid.Machine.SABACC: "recreation",
	StationGrid.Machine.TELESCOPE: "recreation",
	StationGrid.Machine.JUKEBOX: "recreation",
	StationGrid.Machine.BAR: "recreation",
}
## Open hours are a 24-bit mask per service: bit h set means
## open during hour h (h:00 to h+1:00). The defaults below
## are [start, end) hour ranges, end exclusive, wrapping
## past midnight when end <= start; [0, 24] is all day and
## start == end (other than that) is never. They are turned
## into masks once in _init; the live, editable copies are
## _station_service_masks / _type_service_masks.
const SERVICE_FULL_MASK := (1 << 24) - 1
## Station defaults, the bottom of the cascade: Food
## 6am-10pm, Rest 2pm-2am, Fun 10am-2am.
const STATION_SERVICE_HOURS := {
	"hunger": [6, 22],
	"rest": [14, 2],
	"recreation": [10, 2],
}
## Per-room-type defaults from the sheet's Rooms Default
## Hours column (read 2026-12-14; the sheet wins). Only the
## needs the sheet lists for a type appear: a bar for a need
## the type has no entry for (a sabacc's Fun bar in a room
## labelled Resort is listed, but a dining table's Food bar
## in that same Resort is not) falls through to the station
## default. Types with no entry at all (Kitchen, Crew
## Quarters, Greenhouse, Bathroom, Medbay, Fuel Station,
## the utility types, Multi-purpose, and unlabelled rooms)
## use the station default for every bar they happen to
## have. The cascade is room override > type default >
## station default (see effective_service_mask).
const TYPE_SERVICE_HOURS := {
	"Hotel Room": {"rest": [16, 4]},
	"Dining": {"hunger": [6, 22]},
	"Observation Deck": {"recreation": [8, 0]},
	"Casino / Lounge": {"recreation": [20, 2]},
	"Bar": {"recreation": [16, 2]},
	"Diner": {"hunger": [0, 24]},
	"Tavern": {"hunger": [11, 22], "recreation": [11, 2]},
	"Club": {"recreation": [18, 4]},
	"Inn": {"hunger": [6, 22], "rest": [14, 2]},
	"Penthouse": {"rest": [14, 2], "recreation": [16, 2]},
	"Resort": {"rest": [14, 2], "recreation": [10, 2]},
	"Hall": {"hunger": [8, 22], "recreation": [8, 0]},
}

## Pure room labels: the category that anchors the candidate and
## the one guest need it serves. No pure type's required
## machines fill a different need (checked 2026-12-13), so a
## correctly built pure room is always need-valid; only a
## player-added cross-need machine breaks it.
const PURE_LABELS := {
	"Hotel Room": {"categories": ["Hotel Room"], "needs": ["rest"]},
	"Dining": {"categories": ["Dining"], "needs": ["hunger"]},
	"Kitchen": {"categories": ["Kitchen"], "needs": ["hunger"]},
	"Bar": {"categories": ["Bar"], "needs": ["recreation"]},
	"Casino / Lounge": {"categories": ["Casino / Lounge"], "needs": ["recreation"]},
	"Observation Deck": {"categories": ["Observation Deck"], "needs": ["recreation"]},
	"Fuel Station": {"categories": ["Fuel Station"], "needs": ["fuel"]},
}

## Function group of each category (Matt, 2026-12-14): Dining,
## Recreation (gaming or bar), Rest, Kitchen and Fuel storage
## are different main functions, and mixing any of them in one
## room always means a combo room — no pure label competes
## (see _compute_types). Bar, Casino / Lounge and Observation
## Deck are all the one Recreation function, so bars inside a
## Renowned Casino and a holovision inside a Renowned Bar keep
## their pure labels: they call for only recreation machines.
## Kitchen and Dining are different functions even though both
## serve hunger: cooking is not eating. Crew Quarters and
## Medbay are absent: they keep their own precedence and never
## reach candidate competition. Fuel Station is the fuel
## storage function (fuel build, Matt 2026-12-15): tanks map
## to it, so a tank room mixed with dining/rest/recreation/
## kitchen is multi-purpose — no combo serves fuel.
const FUNCTION_FOR_CATEGORY := {
	"Hotel Room": "Rest",
	"Dining": "Dining",
	"Kitchen": "Kitchen",
	"Bar": "Recreation",
	"Casino / Lounge": "Recreation",
	"Observation Deck": "Recreation",
	"Fuel Station": "Fuel",
}

## Combination room types (Matt, 2026-12-10): named pairings of
## two categories, dedicated to both components, tiering Modest /
## Comfortable / Top-end only, never Renowned (see ROOM_TIERS).
## "needs" is the set of guest needs the combo serves: a guest
## whose purpose demands exactly that set earns the combo bonus
## in guest.gd, so a combo targets a specific kind of guest.
## Under need-based validity (2026-12-13) a combo can label a
## room whose categories are not exactly its pair, as long as
## every need filled is served and one component category is
## present: dining tables plus a telescope is a Hall, and a
## Diner with a bar added is a Tavern.
const COMBOS := {
	"Diner": {"categories": ["Kitchen", "Dining"], "needs": ["hunger"]},
	"Tavern": {"categories": ["Dining", "Bar"], "needs": ["hunger", "recreation"]},
	"Club": {"categories": ["Bar", "Casino / Lounge"], "needs": ["recreation"]},
	"Inn": {"categories": ["Hotel Room", "Dining"], "needs": ["rest", "hunger"]},
	"Penthouse": {"categories": ["Hotel Room", "Bar"], "needs": ["rest", "recreation"]},
	"Resort": {"categories": ["Hotel Room", "Casino / Lounge"], "needs": ["rest", "recreation"]},
	"Hall": {"categories": ["Dining", "Casino / Lounge"], "needs": ["hunger", "recreation"]},
}

## Deterministic candidate order for labelling ties (see
## _compute_types): highest tier wins, then combo over pure,
## then the candidate covering more of the room's present
## categories, then earliest in this list. The combo order puts
## the entertainment combos (Club, Hall, Resort) ahead of the
## bar combos (Penthouse, Tavern) so a telescope standing in for
## entertainment labels Hall/Resort rather than Tavern/Penthouse
## when nothing else separates them.
const LABEL_ORDER: Array[String] = [
	"Hotel Room", "Dining", "Kitchen", "Bar", "Casino / Lounge",
	"Observation Deck", "Fuel Station", "Diner", "Club", "Hall", "Inn", "Resort",
	"Penthouse", "Tavern",
]

## Room types and their tiers, from the Google Sheet Rooms tab.
## Each pure type has four tiers (Modest, Comfortable, Top-end,
## Renowned); each combo type (see COMBOS) has three, with no
## Renowned. Modest (tier 0) is a floor, not a requirement
## (Matt, 2026-12-13): size components are removed from the
## Modest calculation and there are no rooms below Modest, so
## any room that wins a pure, combo, Greenhouse, Crew
## Quarters or Medbay label is at least Modest by candidacy
## alone. The
## Modest slots below are kept as the sheet mirror only and do
## not gate the tier; Comfortable and above still require
## their size and slots exactly as listed. A tier is a
## Dictionary with:
##  - "min_size": Vector2i, the minimum bounding-box size the
##    room must have. Vector2i(-1, -1) means no size requirement
##    (Modest rooms have none).
##  - "slots": an Array of requirement slots. Every slot must be
##    satisfied. A slot is an Array of alternatives, and an
##    alternative is a Dictionary mapping an item to a count;
##    any one alternative satisfies its slot. An item is either
##    a Machine enum value, "WINDOW" (window tiles in the
##    room's walls), or "FULL_<variant>" (every floor tile in
##    the room has that finish).
const ROOM_TIERS := {
	## "Bed" means a bed of either kind: a double bed satisfies a
	## Bed requirement in the lower tiers, or a room with only a
	## double bed would meet no tier at all.
	"Hotel Room": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BED: 1}, {StationGrid.Machine.DOUBLE_BED: 1}]]},
		{"min_size": Vector2i(3, 4), "slots": [[{StationGrid.Machine.BED: 1}, {StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.NIGHTSTAND: 1}], [{StationGrid.Machine.LAMP: 1}], [{StationGrid.Machine.SHOWER: 1}]]},
		{"min_size": Vector2i(4, 4), "slots": [[{StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.NIGHTSTAND: 2}, {StationGrid.Machine.DRESSER: 1}], [{StationGrid.Machine.LAMP: 1}], [{StationGrid.Machine.SHOWER: 1}], [{StationGrid.Machine.ROOM_PHONE: 1}], [{"WINDOW": 1}]]},
		{"min_size": Vector2i(4, 8), "slots": [[{StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.NIGHTSTAND: 2}], [{StationGrid.Machine.DRESSER: 1}], [{StationGrid.Machine.LAMP: 2}], [{StationGrid.Machine.SHOWER: 1}], [{StationGrid.Machine.ROOM_PHONE: 1}], [{"FULL_CARPETED": 1}], [{"WINDOW": 4}], [{StationGrid.Machine.PLANT: 1}], [{StationGrid.Machine.SOFA: 1}]]},
	],
	"Greenhouse": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.PLANT: 3}]]},
		{"min_size": Vector2i(5, 3), "slots": [[{StationGrid.Machine.PLANT: 3}], [{StationGrid.Machine.FERN: 1}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.PLANT: 6}], [{StationGrid.Machine.FERN: 1}], [{StationGrid.Machine.CHAIR: 2}]]},
		{"min_size": Vector2i(8, 8), "slots": [[{StationGrid.Machine.FOUNTAIN: 1}], [{StationGrid.Machine.FERN: 2}], [{StationGrid.Machine.PLANT: 12}], [{"WINDOW": 8}]]},
	],
	## Candle/nuts tier slots (Matt, 2026-12-30): Dining
	## Top-end 1 candle, Renowned 2; Bar Top-end 1 nut
	## bowl, Renowned 2. Marker CANDLE_NUTS_TIER_SLOTS.
	"Dining": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BASIC_TABLE: 1}]]},
		{"min_size": Vector2i(4, 3), "slots": [[{StationGrid.Machine.LARGE_TABLE: 1}], [{StationGrid.Machine.BOOTH: 2}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.ELEGANT_TABLE: 1}], [{StationGrid.Machine.ELEGANT_CHAIR: 4}], [{"WINDOW": 1}], [{StationGrid.Machine.CANDLE: 1}]]},
		{"min_size": Vector2i(8, 8), "slots": [[{StationGrid.Machine.ELEGANT_TABLE: 2}], [{StationGrid.Machine.ELEGANT_CHAIR: 16}], [{StationGrid.Machine.PLANT: 2}], [{"FULL_CHECKERED": 1}], [{StationGrid.Machine.CANDLE: 2}]]},
	],
	## Observation Deck ladder reworked (Matt, 2026-12-30):
	## Top-end was 36cr in 6 tiles against 24-tile Top-ends
	## elsewhere. Sofas do the gating (20cr, Gaming II, two
	## seats each) at two telescopes per sofa; no plants at
	## any tier, lamps only at Renowned (on sofa segments —
	## a table would mix Dining in and break the pure label).
	"Observation Deck": [
		{"min_size": Vector2i(-1, -1), "slots": [[{"WINDOW": 1}], [{StationGrid.Machine.TELESCOPE: 1}]]},
		{"min_size": Vector2i(3, 3), "slots": [[{"WINDOW": 3}], [{StationGrid.Machine.TELESCOPE: 1}], [{StationGrid.Machine.CHAIR: 2}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{"WINDOW": 6}], [{StationGrid.Machine.TELESCOPE: 4}], [{StationGrid.Machine.SOFA: 2}]]},
		{"min_size": Vector2i(8, 5), "slots": [[{"WINDOW": 10}], [{StationGrid.Machine.TELESCOPE: 8}], [{StationGrid.Machine.SOFA: 4}], [{StationGrid.Machine.LAMP: 2}], [{"FULL_CARPETED": 1}]]},
	],
	"Casino / Lounge": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.HOLO_CHESS: 1}, {StationGrid.Machine.HOLOVISION: 1}]]},
		{"min_size": Vector2i(3, 4), "slots": [[{StationGrid.Machine.HOLOVISION: 1, StationGrid.Machine.SOFA: 1}, {StationGrid.Machine.HOLO_CHESS: 1, StationGrid.Machine.CHAIR: 2}]]},
		{"min_size": Vector2i(4, 6), "slots": [[{StationGrid.Machine.SABACC: 1}], [{StationGrid.Machine.CHAIR: 4}]]},
		{"min_size": Vector2i(12, 7), "slots": [[{StationGrid.Machine.SABACC: 4}], [{StationGrid.Machine.CHAIR: 16}], [{StationGrid.Machine.BAR: 3}], [{StationGrid.Machine.PLANT: 2}], [{StationGrid.Machine.LAMP: 2}], [{"FULL_CASINO": 1}]]},
	],
	"Kitchen": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.VENDING: 1}]]},
		{"min_size": Vector2i(3, 2), "slots": [[{StationGrid.Machine.KITCHEN: 2}]]},  # SHEET_DRIFT_KITCHEN_NUTS_2027_01_01: sheet "2 kitchen", vending no longer qualifies (Matt)
		{"min_size": Vector2i(4, 3), "slots": [[{StationGrid.Machine.KITCHEN: 3, StationGrid.Machine.REFRIGERATOR: 1}, {StationGrid.Machine.GOURMET_KITCHEN: 1, StationGrid.Machine.REFRIGERATOR: 1}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.GOURMET_KITCHEN: 4}], [{StationGrid.Machine.REFRIGERATOR: 2}], [{"FULL_CHECKERED": 1}]]},
	],
	"Bar": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BAR: 1}], [{StationGrid.Machine.BEER_FRIDGE: 1}]]},
		{"min_size": Vector2i(3, 2), "slots": [[{StationGrid.Machine.BAR: 2}], [{StationGrid.Machine.BARSTOOL: 2}], [{StationGrid.Machine.BEER_FRIDGE: 1}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.BAR: 4}], [{StationGrid.Machine.BARSTOOL: 4}], [{StationGrid.Machine.WINE_RACK: 1}], [{"WINDOW": 1}], [{StationGrid.Machine.NUTS: 1}]]},
		{"min_size": Vector2i(8, 7), "slots": [[{StationGrid.Machine.BAR: 7}], [{StationGrid.Machine.BARSTOOL: 7}], [{StationGrid.Machine.JUKEBOX: 1}], [{StationGrid.Machine.HOLOVISION: 1}], [{StationGrid.Machine.WINE_RACK: 1}], [{StationGrid.Machine.BEER_FRIDGE: 2}], [{StationGrid.Machine.LIQUOR_SHELF: 1}], [{StationGrid.Machine.PLANT: 2}], [{StationGrid.Machine.LAMP: 2}], [{"FULL_LAMINATED": 1}], [{StationGrid.Machine.NUTS: 2}]]},
	],
	"Crew Quarters": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.CREW_BUNK: 1}], [{StationGrid.Machine.REC_CONSOLE: 1}], [{StationGrid.Machine.CHAIR: 1}]]},
		{"min_size": Vector2i(4, 3), "slots": [[{StationGrid.Machine.CREW_BUNK: 2}], [{StationGrid.Machine.REC_CONSOLE: 2}], [{StationGrid.Machine.CHAIR: 2}], [{StationGrid.Machine.PLANT: 1}]]},
		{"min_size": Vector2i(5, 4), "slots": [[{StationGrid.Machine.CREW_BUNK: 2}], [{StationGrid.Machine.REC_CONSOLE: 4}], [{StationGrid.Machine.CHAIR: 4}], [{StationGrid.Machine.PLANT: 1}], [{StationGrid.Machine.LAMP: 1}], [{"WINDOW": 1}], [{StationGrid.Machine.COFFEE: 1}]]},
		{"min_size": Vector2i(8, 4), "slots": [[{StationGrid.Machine.CREW_BUNK: 4}], [{StationGrid.Machine.REC_CONSOLE: 4}], [{StationGrid.Machine.CHAIR: 4}], [{StationGrid.Machine.PLANT: 2}], [{StationGrid.Machine.SHOWER: 2}], [{"WINDOW": 2}], [{StationGrid.Machine.COFFEE: 1}]]},
	],
	## Medbay (Matt added to the sheet Rooms tab 2026-12-15;
## previously an untiered utility fallback). Renowned buff:
## staff and guests take half damage from all sources
## (built 2026-12-18, see RENOWNED_BUFFS).
## MEDBAY_TIERS_CRYOPOD_2027_01_01 (Matt sheet redo): a
## cryopod alone meets Modest, substitutes for the 3 beds
## at Top-end, and is mandatory at Renowned (2 beds).
	"Medbay": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.MEDICAL_BED: 1}, {StationGrid.Machine.CRYOPOD: 1}]]},
		{"min_size": Vector2i(3, 2), "slots": [[{StationGrid.Machine.MEDICAL_BED: 2}], [{StationGrid.Machine.MEDICAL_VENDING: 1}]]},
		{"min_size": Vector2i(5, 3), "slots": [[{StationGrid.Machine.MEDICAL_BED: 3}, {StationGrid.Machine.CRYOPOD: 1}], [{StationGrid.Machine.MEDICAL_VENDING: 2}], [{StationGrid.Machine.CHAIR: 2}]]},
		{"min_size": Vector2i(6, 6), "slots": [[{StationGrid.Machine.CRYOPOD: 1}], [{StationGrid.Machine.MEDICAL_BED: 2}], [{StationGrid.Machine.MEDICAL_VENDING: 3}], [{StationGrid.Machine.CHAIR: 4}], [{StationGrid.Machine.PLANT: 2}], [{StationGrid.Machine.TOILET: 1}], [{StationGrid.Machine.SHOWER: 1}], [{"WINDOW": 4}]]},
	],
	## Fuel Station (fuel build, Matt 2026-12-15; sheet Rooms
	## tab). No room requirement gates fuel infrastructure — the
	## pump has no room and tanks stand anywhere, Cargo Dock
	## included — the label/tiers exist as the Renowned-buff
	## path (margin 10cr, built 2026-12-18). Default Hours 24h on
	## the sheet, but fuel has no guest service bar: arrival
	## gating rides Food and pump selling is not hours-gated.
	"Fuel Station": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.FUEL_TANK: 1}]]},
		{"min_size": Vector2i(4, 4), "slots": [[{StationGrid.Machine.FUEL_TANK: 2}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.LARGE_FUEL_TANK: 1}]]},
		{"min_size": Vector2i(8, 6), "slots": [[{StationGrid.Machine.VERY_LARGE_FUEL_TANK: 1}], [{"FULL_REINFORCED": 1}]]},
	],
	## Combination types (see COMBOS), requirements from the
	## sheet (Matt, 2026-12-11). Modest is the floor (Matt,
	## 2026-12-13): candidacy alone makes a Modest combo, and
	## the Modest slots are sheet mirror only. Comfortable
	## is 3x4 and Top-end 6x4 for every combo. "Bed" means a bed
	## of either kind, as in Hotel Room. The Diner Top-end sheet
	## line "2 kitchen or gourmet kitchen" is read as 2 kitchens
	## or 1 gourmet kitchen, matching the Kitchen tiers' shape.
	"Diner": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BASIC_TABLE: 1}], [{StationGrid.Machine.VENDING: 1}]]},
		{"min_size": Vector2i(3, 4), "slots": [[{StationGrid.Machine.BASIC_TABLE: 1}], [{StationGrid.Machine.CHAIR: 1}], [{StationGrid.Machine.KITCHEN: 1}], [{StationGrid.Machine.COFFEE: 1}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.LARGE_TABLE: 1}], [{StationGrid.Machine.BOOTH: 2}], [{StationGrid.Machine.BASIC_TABLE: 3}], [{StationGrid.Machine.CHAIR: 3}], [{StationGrid.Machine.KITCHEN: 2}, {StationGrid.Machine.GOURMET_KITCHEN: 1}], [{StationGrid.Machine.COFFEE: 1}]]},
	],
	"Tavern": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BASIC_TABLE: 1}], [{StationGrid.Machine.BAR: 1}], [{StationGrid.Machine.BEER_FRIDGE: 1}]]},
		{"min_size": Vector2i(3, 4), "slots": [[{StationGrid.Machine.BASIC_TABLE: 1}], [{StationGrid.Machine.CHAIR: 1}], [{StationGrid.Machine.BAR: 1}], [{StationGrid.Machine.BARSTOOL: 1}], [{StationGrid.Machine.BEER_FRIDGE: 1}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.LARGE_TABLE: 1}], [{StationGrid.Machine.BOOTH: 2}], [{StationGrid.Machine.BAR: 3}], [{StationGrid.Machine.BARSTOOL: 3}], [{StationGrid.Machine.BEER_FRIDGE: 1}], [{StationGrid.Machine.WINE_RACK: 1}], [{StationGrid.Machine.JUKEBOX: 1}]]},
	],
	"Club": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BAR: 1}], [{StationGrid.Machine.BEER_FRIDGE: 1}], [{StationGrid.Machine.HOLO_CHESS: 1}, {StationGrid.Machine.HOLOVISION: 1}]]},
		{"min_size": Vector2i(3, 4), "slots": [[{StationGrid.Machine.BAR: 3}], [{StationGrid.Machine.BARSTOOL: 3}], [{StationGrid.Machine.BEER_FRIDGE: 2}], [{StationGrid.Machine.HOLOVISION: 2}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.BAR: 3}], [{StationGrid.Machine.BARSTOOL: 3}], [{StationGrid.Machine.BEER_FRIDGE: 1}], [{StationGrid.Machine.LIQUOR_SHELF: 1}], [{StationGrid.Machine.SABACC: 1}], [{StationGrid.Machine.CHAIR: 4}]]},
	],
	"Inn": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BED: 1}, {StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.BASIC_TABLE: 1}]]},
		{"min_size": Vector2i(3, 4), "slots": [[{StationGrid.Machine.BED: 1}, {StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.NIGHTSTAND: 1}], [{StationGrid.Machine.BASIC_TABLE: 1}], [{StationGrid.Machine.CHAIR: 1}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.NIGHTSTAND: 2}, {StationGrid.Machine.DRESSER: 1}], [{StationGrid.Machine.BASIC_TABLE: 2}], [{StationGrid.Machine.ELEGANT_CHAIR: 2}], [{"WINDOW": 4}]]},
	],
	"Penthouse": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BED: 1}, {StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.BAR: 1}]]},
		{"min_size": Vector2i(3, 4), "slots": [[{StationGrid.Machine.BED: 1}, {StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.NIGHTSTAND: 1}], [{StationGrid.Machine.BAR: 1}], [{StationGrid.Machine.BARSTOOL: 1}], [{StationGrid.Machine.BEER_FRIDGE: 1}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.NIGHTSTAND: 2}, {StationGrid.Machine.DRESSER: 1}], [{StationGrid.Machine.BAR: 2}], [{StationGrid.Machine.BARSTOOL: 2}], [{"WINDOW": 4}]]},
	],
	"Resort": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BED: 1}, {StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.HOLO_CHESS: 1}, {StationGrid.Machine.HOLOVISION: 1}]]},
		{"min_size": Vector2i(3, 4), "slots": [[{StationGrid.Machine.BED: 1}, {StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.HOLOVISION: 1}], [{StationGrid.Machine.SOFA: 1}], [{StationGrid.Machine.NIGHTSTAND: 1}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.DOUBLE_BED: 1}], [{StationGrid.Machine.HOLOVISION: 1}], [{StationGrid.Machine.SOFA: 1}], [{StationGrid.Machine.NIGHTSTAND: 2}, {StationGrid.Machine.DRESSER: 1}], [{StationGrid.Machine.SHOWER: 1}], [{"WINDOW": 4}]]},
	],
	"Hall": [
		{"min_size": Vector2i(-1, -1), "slots": [[{StationGrid.Machine.BASIC_TABLE: 1}], [{StationGrid.Machine.HOLO_CHESS: 1}, {StationGrid.Machine.HOLOVISION: 1}]]},
		{"min_size": Vector2i(3, 4), "slots": [[{StationGrid.Machine.LARGE_TABLE: 1}], [{StationGrid.Machine.BOOTH: 2}], [{StationGrid.Machine.HOLOVISION: 1}]]},
		{"min_size": Vector2i(6, 4), "slots": [[{StationGrid.Machine.ELEGANT_TABLE: 1}], [{StationGrid.Machine.SABACC: 1}], [{StationGrid.Machine.ELEGANT_CHAIR: 4}], [{"WINDOW": 2}]]},
	],
}
const CARGO_DOCK_MIN_FLOOR_TILES := 9  # a cargo dock needs at least a 3x3 floor: 9 tiles, and a bounding box at least 3 wide and 3 tall, so a 9x1 corridor does not count
const CARGO_DOCK_MIN_EXTERIOR_DOORS := 3  # a cargo dock needs a run of at least 3 adjacent exterior doors along the hull
## EVA Airlock minimum size (Matt ratified 2026-12-15): 2x2,
## superseding the proposal's 2x4 — the starter's left chamber
## labels EVA Airlock at its pictured 2x2 size. Both halves are
## checked: at least 4 floor tiles AND a bounding box at least
## 2 wide and 2 tall, so a 1x4 or 4x1 strip with a rack and the
## right doors does not qualify.
const EVA_AIRLOCK_MIN_FLOOR_TILES := 4
const EVA_AIRLOCK_MIN_BBOX := 2  # bounding box at least this wide AND this tall (2x2)

var rooms: Array[Room] = []
var door_links: Array[DoorLink] = []

var _grid: StationGrid
var _room_id_at := PackedInt32Array()   # per cell, -1 = not part of any room
var _cell_air := PackedFloat32Array()   # per cell, air carried across rebuilds
var _dirty := false

## Service hours state, owned here because RoomMap knows the
## rooms and their machines; Main owns the clock and pushes
## the hour in (set_current_hour, from Main._advance_clock),
## so guests, the view and the later timetable UI all read
## hours through the RoomMap they already hold and no setup()
## signature anywhere had to change. current_hour starts at
## 8 (day 1 starts at 8am) and Main overwrites it in _ready
## and on every clock advance, so it is never stale in play.
var current_hour := 8
var _station_service_masks: Dictionary = {}  # need -> 24-bit mask; live copy of STATION_SERVICE_HOURS
var _type_service_masks: Dictionary = {}  # room_type -> {need -> mask}; live copy of TYPE_SERVICE_HOURS
## Per-cell service overrides, the same pattern as _cell_air:
## rooms are rebuilt from scratch after any edit, so an
## override is stored on the room's cells (three entries per
## cell, one per SERVICE_NEEDS index; -1 = no override, else
## a 24-bit mask, where 0 is a real override meaning never
## open). Setting an override writes it to every cell of the
## room; clearing writes -1 to every cell. On a rebuild the
## room's override is resolved from its cells by majority
## (see service_override_mask) WITHOUT rewriting the cells,
## so merging two rooms and splitting them again restores
## each part's own override. Overrides on cells that stop
## being room floor are pruned at the end of rebuild(), so
## erased-then-repainted floor does not resurrect one.
var _cell_service_override := PackedInt32Array()
## QUESTS_FACTION_REP Service Freeze: needs forced closed
## station-wide by an active quest, above every hours cascade
## level. Player hours are untouched and resume when it lifts.
var _frozen_services := {}  # need -> true


func _init(grid: StationGrid) -> void:
	_grid = grid
	var n := grid.size.x * grid.size.y
	_room_id_at.resize(n)
	_cell_air.resize(n)
	_cell_service_override.resize(n * SERVICE_NEEDS.size())
	_cell_service_override.fill(-1)
	for need in SERVICE_NEEDS:
		var station_range: Array = STATION_SERVICE_HOURS[need]
		_station_service_masks[need] = service_hours_mask(int(station_range[0]), int(station_range[1]))
	for room_type in TYPE_SERVICE_HOURS.keys():
		var ranges: Dictionary = TYPE_SERVICE_HOURS[room_type]
		var per_need: Dictionary = {}
		for need in ranges.keys():
			var type_range: Array = ranges[need]
			per_need[String(need)] = service_hours_mask(int(type_range[0]), int(type_range[1]))
		_type_service_masks[String(room_type)] = per_need
	grid.tiles_changed.connect(_on_tiles_changed)
	grid.machines_changed.connect(_on_machines_changed)
	grid.mess_changed.connect(_on_mess_changed)
	rebuild()


# --- Queries -------------------------------------------------------------

## Returns the Room at this cell, or null if the cell is not room floor.
func room_at(c: Vector2i) -> Room:
	if not _grid.in_bounds(c):
		return null
	var id := _room_id_at[_idx(c)]
	return null if id < 0 else rooms[id]


func is_breathable(c: Vector2i) -> bool:
	var r := room_at(c)
	return r != null and r.is_breathable()


## True when the cell is in a staff-only room: a room only
## reachable from an airlock through staff doors.
func is_staff_room(c: Vector2i) -> bool:
	var r := room_at(c)
	return r != null and r.is_staff_only


## Every room that qualifies as an airlock: a door out to vacuum
## plus a regular door into the station. Shuttles dock at these
## rooms, one shuttle per airlock at a time.
func airlock_rooms() -> Array[Room]:
	var out: Array[Room] = []
	for room in rooms:
		if room.is_airlock:
			out.append(room)
	return out


## Every room that qualifies as a cargo dock: a 3x3-or-bigger floor
## with a run of at least 3 adjacent exterior doors. Trader ships
## dock at these rooms, one trader at a time.
func cargo_dock_rooms() -> Array[Room]:
	var out: Array[Room] = []
	for room in rooms:
		if room.is_cargo_dock:
			out.append(room)
	return out


## Every room that qualifies as an EVA Airlock (see
## _compute_eva_airlocks). Step 2's suited-staff pathing reads
## this plus each room's eva_outer_door; nothing docks here.
func eva_airlock_rooms() -> Array[Room]:
	var out: Array[Room] = []
	for room in rooms:
		if room.is_eva_airlock:
			out.append(room)
	return out


func low_air_count() -> int:
	var n := 0
	for r in rooms:
		if not r.is_breathable():
			n += 1
	return n

# --- Service hours -------------------------------------------------------
# The interface the later steps build on: the timetable UI
# reads room_service_needs() for the bars to draw,
# effective_service_mask() + service_hours_source() for each
# bar's state, and writes with set_service_override() /
# clear_service_override() (and the station/type default
# setters). The lights step reads is_service_open() per bar.
# Guests read is_guest_service_open_at_cell(); Main's arrival
# gate reads any_guest_service_open().

## Main pushes the clock hour here (see current_hour).
func set_current_hour(hour: int) -> void:
	current_hour = ((hour % 24) + 24) % 24


## The service need a machine gives its room a bar for, or ""
## when the machine is production, staff-only, hygiene,
## health or utility (see SERVICE_MACHINE_NEED).
static func service_need_for_machine(machine: int) -> String:
	return String(SERVICE_MACHINE_NEED.get(machine, ""))


## A 24-bit open-hours mask from a [start, end) range: end
## exclusive, wrapping past midnight when end <= start.
## [0, 24] (any range spanning 24+ hours) is all day;
## start == end otherwise is never open.
static func service_hours_mask(start_hour: int, end_hour: int) -> int:
	if end_hour - start_hour >= 24:
		return SERVICE_FULL_MASK
	var start := ((start_hour % 24) + 24) % 24
	var end := ((end_hour % 24) + 24) % 24
	if start == end:
		return 0
	var mask := 0
	for hour in 24:
		var open: bool = (hour >= start and hour < end) if start < end else (hour >= start or hour < end)
		if open:
			mask |= 1 << hour
	return mask


## True when `mask` has `hour` open. A negative mask (no
## override / no type entry) is never open.
static func service_mask_open_at(mask: int, hour: int) -> bool:
	if mask < 0:
		return false
	var h := ((hour % 24) + 24) % 24
	return (mask & (1 << h)) != 0


## The bars a room has, in SERVICE_NEEDS order: the needs a
## guest can meet there (see Room.service_needs). A copy, so
## the UI cannot edit the room's list.
func room_service_needs(room: Room) -> Array[String]:
	if room == null:
		return []
	var out: Array[String] = room.service_needs.duplicate()
	return out


## True when the room has a bar for `need` at all.
func has_service_bar(room: Room, need: String) -> bool:
	return room != null and room.service_needs.has(need)


## The station default mask for `need`, or -1 for a need
## with no bar anywhere (health, hygiene, fuel, ...).
func station_service_mask(need: String) -> int:
	return int(_station_service_masks.get(need, -1))


## The type default mask for `room_type` + `need`, or -1
## when the sheet lists no hours for that pair.
func type_service_mask(room_type: String, need: String) -> int:
	var per_need: Dictionary = _type_service_masks.get(room_type, {})
	return int(per_need.get(need, -1))


## Edit a station default (the timetable UI's station row).
## Rooms without an override or a type entry follow at once.
func set_station_service_mask(need: String, mask: int) -> bool:
	if not SERVICE_NEEDS.has(need):
		return false
	_station_service_masks[need] = mask & SERVICE_FULL_MASK
	service_hours_changed.emit()
	return true


## Edit (or add) a type default. Any room_type string is
## accepted, so a future type can gain hours before it has
## a sheet row here.
func set_type_service_mask(room_type: String, need: String, mask: int) -> bool:
	if room_type.is_empty() or not SERVICE_NEEDS.has(need):
		return false
	var per_need: Dictionary = _type_service_masks.get(room_type, {})
	per_need[need] = mask & SERVICE_FULL_MASK
	_type_service_masks[room_type] = per_need
	service_hours_changed.emit()
	return true


## Remove a type default, so that pair falls through to the
## station default again.
func clear_type_service_mask(room_type: String, need: String) -> bool:
	if not _type_service_masks.has(room_type):
		return false
	var per_need: Dictionary = _type_service_masks[room_type]
	if not per_need.has(need):
		return false
	per_need.erase(need)
	if per_need.is_empty():
		_type_service_masks.erase(room_type)
	else:
		_type_service_masks[room_type] = per_need
	service_hours_changed.emit()
	return true


## The sheet/station starting mask for `need` (the
## STATION_SERVICE_HOURS const), or -1 for a need with no
## bar. The defaults panel's station Reset restores this.
func default_station_service_mask(need: String) -> int:
	if not STATION_SERVICE_HOURS.has(need):
		return -1
	var station_range: Array = STATION_SERVICE_HOURS[need]
	return service_hours_mask(int(station_range[0]), int(station_range[1]))


## The sheet starting mask for `room_type` + `need` (the
## TYPE_SERVICE_HOURS const), or -1 when the sheet lists no
## hours for that pair.
func default_type_service_mask(room_type: String, need: String) -> int:
	var ranges: Dictionary = TYPE_SERVICE_HOURS.get(room_type, {})
	if not ranges.has(need):
		return -1
	var type_range: Array = ranges[need]
	return service_hours_mask(int(type_range[0]), int(type_range[1]))


## Reset a station default to its starting mask.
func reset_station_service_mask(need: String) -> bool:
	var mask := default_station_service_mask(need)
	if mask < 0:
		return false
	return set_station_service_mask(need, mask)


## Reset a type default: back to the sheet mask when the
## sheet lists one, else cleared so the pair falls through
## to the station default again.
func reset_type_service_mask(room_type: String, need: String) -> bool:
	var mask := default_type_service_mask(room_type, need)
	if mask >= 0:
		return set_type_service_mask(room_type, need, mask)
	return clear_type_service_mask(room_type, need)


## Every room type that has (or had, on the sheet) type
## defaults, sheet order first, then any type the player
## added hours for. The defaults panel's type selector.
func type_service_types() -> Array[String]:
	var out: Array[String] = []
	for room_type in TYPE_SERVICE_HOURS.keys():
		out.append(String(room_type))
	for room_type in _type_service_masks.keys():
		var name := String(room_type)
		if not out.has(name):
			out.append(name)
	return out


## The room's own override mask for `need`, resolved from
## its cells, or -1 when no cell carries one. Majority
## rule, deterministic: the mask carried by the most cells
## of the room wins (cells with no override abstain, so a
## room merged from an overridden part and a plain part
## keeps the override); a tie goes to the tied mask whose
## earliest cell in reading order (smallest y, then x)
## comes first. The cells are not rewritten, so splitting
## a merged room restores each part's own override.
func service_override_mask(room: Room, need: String) -> int:
	if room == null:
		return -1
	var need_index := SERVICE_NEEDS.find(need)
	if need_index < 0:
		return -1
	var counts: Dictionary = {}  # mask -> cells carrying it
	var earliest: Dictionary = {}  # mask -> its earliest cell, reading order
	for c in room.cells:
		var mask := _cell_service_override[_idx(c) * SERVICE_NEEDS.size() + need_index]
		if mask < 0:
			continue
		counts[mask] = int(counts.get(mask, 0)) + 1
		if not earliest.has(mask):
			earliest[mask] = c
		else:
			var first: Vector2i = earliest[mask]
			if c.y < first.y or (c.y == first.y and c.x < first.x):
				earliest[mask] = c
	var best_mask := -1
	var best_count := 0
	var best_first := Vector2i(0, 0)
	for mask_key in counts.keys():
		var mask: int = mask_key
		var count: int = counts[mask_key]
		var first: Vector2i = earliest[mask_key]
		var better := false
		if count != best_count:
			better = count > best_count
		elif best_mask >= 0:
			better = first.y < best_first.y or (first.y == best_first.y and first.x < best_first.x)
		if better:
			best_mask = mask
			best_count = count
			best_first = first
	return best_mask


## The mask actually in force for `need` in `room`: the
## room override if one is set, else the room type's
## default if the sheet lists one for that need, else the
## station default. -1 only for a null room or a need with
## no bar anywhere. A need the room has no bar for still
## resolves through the cascade (so the UI can preview what
## adding the machine would give, and an override set
## before the machine exists applies when it is built);
## is_service_open() is the query that requires the bar.
func effective_service_mask(room: Room, need: String) -> int:
	if room == null or not SERVICE_NEEDS.has(need):
		return -1
	var override := service_override_mask(room, need)
	if override >= 0:
		return override
	var type_mask := type_service_mask(room.room_type, need)
	if type_mask >= 0:
		return type_mask
	return station_service_mask(need)


## Which cascade level effective_service_mask() came from:
## "override", "type" or "station" ("" for a null room or a
## need with no bar anywhere). The timetable UI shows this
## so the player can tell a room they set from a default.
func service_hours_source(room: Room, need: String) -> String:
	if room == null or not SERVICE_NEEDS.has(need):
		return ""
	if service_override_mask(room, need) >= 0:
		return "override"
	if type_service_mask(room.room_type, need) >= 0:
		return "type"
	return "station"


## True when `need`'s service is open in `room` at `hour`
## (-1 means the current hour): the room must have the bar
## and the effective mask must have the hour open. Staff-
## only rooms answer by their mask like any room; the
## guest-facing queries below are the ones that exclude
## them, because a guest can never use a staff room.
func set_service_frozen(need: String, frozen: bool) -> void:
	if not SERVICE_NEEDS.has(need):
		return
	if frozen:
		_frozen_services[need] = true
	else:
		_frozen_services.erase(need)
	service_hours_changed.emit()


func is_service_frozen(need: String) -> bool:
	return bool(_frozen_services.get(need, false))


func is_service_open(room: Room, need: String, hour: int = -1) -> bool:
	if is_service_frozen(need):
		return false
	if not has_service_bar(room, need):
		return false
	return service_mask_open_at(effective_service_mask(room, need), current_hour if hour < 0 else hour)


## True when ANY of the room's bars is open at `hour` (-1 =
## current). False for a room with no bars: the lights step
## reads this to decide whether the room's lights follow
## the hours at all, and a bar-less room is manual-only.
func any_service_open(room: Room, hour: int = -1) -> bool:
	if room == null:
		return false
	for need in room.service_needs:
		if is_service_open(room, need, hour):
			return true
	return false


## True when a guest may seek `need` at `cell` right now
## (or at `hour`): health and hygiene have no bar and are
## always open; a bar need requires a non-staff-only room
## with that bar open. This is the aboard-guest seek gate
## in guest.gd's facility search and price helpers.
func is_guest_service_open_at_cell(cell: Vector2i, need: String, hour: int = -1) -> bool:
	if not SERVICE_NEEDS.has(need):
		return true
	var room := room_at(cell)
	if room == null or room.is_staff_only:
		return false
	# CRYOPOD_NO_REST_ARRIVALS (Matt, 2026-12-28): primarily a
	# medical machine — no Rest bar, so it never opens rest-demand
	# arrivals or drives room lights. A guest already aboard
	# seeking rest (or health) may still choose it, always open
	# like treatment; hunger/fun alone never seek it.
	if _grid != null and _grid.get_machine(cell) == StationGrid.Machine.CRYOPOD and (need == "health" or (need == "rest" and not is_service_frozen("rest"))):
		return true
	return is_service_open(room, need, hour)


## True when `need` is served somewhere a guest could use
## it right now (or at `hour`): at least one non-staff-only
## room has that bar open. Bar presence implies a
## need-meeting machine is built there; stock, wear, power
## and air are deliberately not part of this test — the
## arrival gate is about hours, and a station that builds
## its only dining table in a vacuum has a different
## problem. This is Main's arrival gate.
func any_guest_service_open(need: String, hour: int = -1) -> bool:
	for room in rooms:
		if room.is_staff_only:
			continue
		if is_service_open(room, need, hour):
			return true
	return false


## Set the room's override for `need`: written to every
## cell of the room, so it survives rebuilds and follows
## the floor through merges and splits (see
## service_override_mask). Mask 0 is a real override (never
## open), distinct from clearing. Allowed for any bar need
## whether or not the room has that bar yet.
func set_service_override(room: Room, need: String, mask: int) -> bool:
	if room == null:
		return false
	var need_index := SERVICE_NEEDS.find(need)
	if need_index < 0:
		return false
	for c in room.cells:
		_cell_service_override[_idx(c) * SERVICE_NEEDS.size() + need_index] = mask & SERVICE_FULL_MASK
	service_hours_changed.emit()
	return true


## Clear the room's override for `need`, back to the type /
## station default: -1 written to every cell of the room.
func clear_service_override(room: Room, need: String) -> bool:
	if room == null:
		return false
	var need_index := SERVICE_NEEDS.find(need)
	if need_index < 0:
		return false
	for c in room.cells:
		_cell_service_override[_idx(c) * SERVICE_NEEDS.size() + need_index] = -1
	service_hours_changed.emit()
	return true


## Drop overrides stored on cells that are no longer room
## floor, so erased floor loses its override and repainting
## the tile later does not resurrect it. Runs at the end of
## rebuild(), when _room_id_at is final. Cells still in a
## room keep theirs untouched, which is what carries an
## override through a merge or split.
func _prune_service_overrides() -> void:
	for i in _room_id_at.size():
		if _room_id_at[i] >= 0:
			continue
		for need_index in SERVICE_NEEDS.size():
			_cell_service_override[i * SERVICE_NEEDS.size() + need_index] = -1



# --- Rebuilding ----------------------------------------------------------

func _on_tiles_changed(_cells: Array) -> void:
	# Batch many edits (e.g. a mouse drag) into one rebuild per frame.
	if not _dirty:
		_dirty = true
		rebuild.call_deferred()


func rebuild() -> void:
	_dirty = false
	_store_air()
	rooms.clear()
	door_links.clear()
	_room_id_at.fill(-1)

	for y in _grid.size.y:
		for x in _grid.size.x:
			var c := Vector2i(x, y)
			if _grid.get_tile(c) == StationGrid.Tile.FLOOR and _room_id_at[_idx(c)] == -1:
				rooms.append(_flood_fill(c, rooms.size()))

	_build_door_links()
	_compute_cargo_docks()
	_compute_airlocks()
	_compute_eva_airlocks()
	_compute_staff_rooms()
	_compute_types()
	_relabel()
	_prune_service_overrides()
	rooms_changed.emit()


## Save each old room's air onto its cells. Cells that were not in a room
## become 0, so removed floor loses its air.
func _store_air() -> void:
	_cell_air.fill(0.0)
	for r in rooms:
		for c in r.cells:
			_cell_air[_idx(c)] = r.air


func _flood_fill(start: Vector2i, id: int) -> Room:
	var room := Room.new()
	room.id = id

	var stack: Array[Vector2i] = [start]
	_room_id_at[_idx(start)] = id

	while not stack.is_empty():
		var c: Vector2i = stack.pop_back()
		room.cells.append(c)

		var touches_space := false
		for d in DIRS:
			var n: Vector2i = c + d
			var t := _grid.get_tile(n)  # out-of-bounds reads as SPACE
			if t == StationGrid.Tile.SPACE or _grid.is_wall_broken(n):
				# A broken wall is a hole in the hull: the floor
				# next to it is a breach tile and air leaks out,
				# exactly as if the wall were gone. The wall
				# itself stays a WALL tile, so the room layout
				# and movement are unchanged.
				touches_space = true
			elif t == StationGrid.Tile.FLOOR and _room_id_at[_idx(n)] == -1:
				_room_id_at[_idx(n)] = id
				stack.append(n)

		if touches_space:
			room.breach_cells.append(c)

	# Seed air from whatever these cells held before the rebuild.
	var total := 0.0
	for c in room.cells:
		total += _cell_air[_idx(c)]
	room.air = total / room.cells.size()
	return room


func _build_door_links() -> void:
	for y in _grid.size.y:
		for x in _grid.size.x:
			var c := Vector2i(x, y)
			var t := _grid.get_tile(c)
			if t != StationGrid.Tile.DOOR and t != StationGrid.Tile.STAFF_DOOR and t != StationGrid.Tile.VENT:
				continue

			var adjacent: Array[Room] = []
			var touches_space := false
			for d in DIRS:
				var n: Vector2i = c + d
				var r := room_at(n)
				if r != null:
					if not adjacent.has(r):
						adjacent.append(r)
				elif _grid.get_tile(n) == StationGrid.Tile.SPACE:
					touches_space = true

			var link := DoorLink.new()
			link.cell = c
			link.is_staff = t == StationGrid.Tile.STAFF_DOOR
			link.is_vent = t == StationGrid.Tile.VENT
			if adjacent.size() >= 2:
				link.room_a = adjacent[0]
				link.room_b = adjacent[1]
			elif adjacent.size() == 1 and touches_space:
				link.room_a = adjacent[0]
				link.room_b = null  # opens onto space
			else:
				continue
			door_links.append(link)


## True when `room` holds a machine that disqualifies it as an
## airlock or cargo dock. Wall lights are exempt (Matt,
## 2026-12-15: wall lights allowed in all types of airlock): a
## passable fixture on the wall is not a POI, so an airlock can
## be lit without stopping being one. Every other machine —
## lamp included — still disqualifies. An EVA Airlock never had
## a machine ban (the rack is required), so wall lights were
## always allowed there; this helper covers the other two.
func _room_has_disqualifying_machine(room: Room, allow_fuel_tanks: bool = false) -> bool:
	for c in room.cells:
		var machine := _grid.get_machine(c)
		if machine == StationGrid.Machine.NONE:
			continue
		if machine == StationGrid.Machine.WALL_LIGHT:
			continue
		# Fuel tanks in a Cargo Dock (Matt, 2026-12-15): storage
		# by the trader's berth is the point of the dock. Guest
		# airlocks get no such exemption — a tank there still
		# disqualifies, like any other machine.
		if allow_fuel_tanks and StationGrid.is_fuel_tank(machine):
			continue
		return true
	return false


## A cargo dock is exactly like an airlock — a door out to the
## vacuum, a regular door into the station, and no machines
## (wall lights exempt, see _room_has_disqualifying_machine)
## — but bigger: at least CARGO_DOCK_MIN_FLOOR_TILES floor tiles
## with a bounding box at least 3 wide and 3 tall, and a run of at
## least CARGO_DOCK_MIN_EXTERIOR_DOORS adjacent exterior doors
## along the hull, so a trader's wide ship has somewhere to berth.
## The doors are sorted row-major (y, then x) and scanned for the
## longest run of Manhattan-adjacent doors; the middle door of
## that run is the primary door the ship approaches and anchors at.
## Runs before _compute_airlocks, because a room that qualifies as
## a cargo dock is a cargo dock, not an airlock — guest shuttles
## never dock there, and a cargo dock is never also an airlock.
func _compute_cargo_docks() -> void:
	for room in rooms:
		room.is_cargo_dock = false
		room.outer_doors.clear()
		room.primary_door = Vector2i(-1, -1)
		var has_inside := false
		var exterior: Array[Vector2i] = []
		for link in door_links:
			if link.is_staff or link.is_vent:
				continue
			if link.room_b == null and link.room_a == room:
				exterior.append(link.cell)
			elif link.room_b != null and (link.room_a == room or link.room_b == room):
				has_inside = true
		if not has_inside or exterior.size() < CARGO_DOCK_MIN_EXTERIOR_DOORS:
			continue
		# Floor size: at least 9 tiles, and the bounding box at
		# least 3 wide and 3 tall, so a 9x1 corridor fails.
		if room.cells.size() < CARGO_DOCK_MIN_FLOOR_TILES:
			continue
		var min_x := room.cells[0].x
		var max_x := min_x
		var min_y := room.cells[0].y
		var max_y := min_y
		for c in room.cells:
			min_x = mini(min_x, c.x)
			max_x = maxi(max_x, c.x)
			min_y = mini(min_y, c.y)
			max_y = maxi(max_y, c.y)
		if max_x - min_x + 1 < 3 or max_y - min_y + 1 < 3:
			continue
		# Longest run of adjacent exterior doors (row-major order).
		exterior.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
		var best_start := 0
		var best_len := 1
		var run_start := 0
		for i in range(1, exterior.size()):
			var prev: Vector2i = exterior[i - 1]
			var cur: Vector2i = exterior[i]
			if absi(cur.x - prev.x) + absi(cur.y - prev.y) == 1:
				if i - run_start + 1 > best_len:
					best_start = run_start
					best_len = i - run_start + 1
			else:
				run_start = i
		if best_len < CARGO_DOCK_MIN_EXTERIOR_DOORS:
			continue
		# No machines, like an airlock: a cargo dock is just
		# floor (wall lights exempt, Matt 2026-12-15).
		if _room_has_disqualifying_machine(room, true):
			continue
		room.is_cargo_dock = true
		room.outer_doors = exterior
		room.primary_door = exterior[best_start + best_len / 2]


## An airlock is a room with a door out to the vacuum and a regular
## door into the station. The exterior door must be a regular door:
## guests cannot use staff doors, so a room whose only outside door
## is a staff door is not an airlock, and a room with an outside
## door but no way into the station is just a cupboard with a view.
## The first exterior door is the one a shuttle docks at. A cargo
## dock is never an airlock (see _compute_cargo_docks).
func _compute_airlocks() -> void:
	for room in rooms:
		room.is_airlock = false
		room.outer_door = Vector2i(-1, -1)
		if room.is_cargo_dock:
			continue
		var has_outside := false
		var has_inside := false
		for link in door_links:
			# A vent is not a door: a vent onto space does not make
			# a room an airlock (no shuttle can dock at it, and no
			# guest can walk through it), and a vent between rooms
			# is not a way into the station.
			if link.is_staff or link.is_vent:
				continue
			if link.room_b == null and link.room_a == room:
				if not has_outside:
					room.outer_door = link.cell
				has_outside = true
			elif link.room_b != null and (link.room_a == room or link.room_b == room):
				has_inside = true
		# An airlock has no POIs: just floor, walls (and possibly
		# windows), a door into the rest of the station, and an
		# external door. Any machine in the room — a bed, a dining
		# table, life support, a generator — means it is not an
		# airlock, so no shuttle docks there. Build a facility in
		# the airlock and it stops being one. Wall lights are the
		# one exemption (Matt, 2026-12-15): a lit airlock is
		# still an airlock.
		room.is_airlock = has_outside and has_inside \
			and not _room_has_disqualifying_machine(room)


## An EVA Airlock (EVA step 1, Matt ratified 2026-12-15) is a
## room with all of: a spacesuit rack on its floor, an exterior
## STAFF door (a staff door with space on the other side — Matt
## ruled there is no new EVA door tile, the external staff door
## is the EVA door), an interior connection (a regular door or
## staff door to another room), and at least a 2x2 floor (Matt:
## minimum size is 2x2, superseding the proposal's 2x4; the
## starter's left chamber qualifies at its pictured size). A
## vent is neither connection: nobody walks through it. The
## label wins over Mechanical/utility and every other label
## (see _compute_types), and there is no tier. Ships never dock
## here, twice over: _compute_airlocks and _compute_cargo_docks
## skip staff doors, and the rack is a machine in the room,
## which disqualifies both on its own. Staff-only-ness is the
## usual rule (_compute_staff_rooms): an EVA room reached only
## through staff doors is staff-only (the starter); one with
## an interior regular door is public. Both label plain
## "EVA Airlock" — the areas overlay shows staff/guest.
func _compute_eva_airlocks() -> void:
	for room in rooms:
		room.is_eva_airlock = false
		room.eva_outer_door = Vector2i(-1, -1)
		if room.cells.size() < EVA_AIRLOCK_MIN_FLOOR_TILES:
			continue
		var min_x := room.cells[0].x
		var max_x := min_x
		var min_y := room.cells[0].y
		var max_y := min_y
		var has_rack := false
		for c in room.cells:
			min_x = mini(min_x, c.x)
			max_x = maxi(max_x, c.x)
			min_y = mini(min_y, c.y)
			max_y = maxi(max_y, c.y)
			if _grid.get_machine(c) == StationGrid.Machine.SUIT_RACK:
				has_rack = true
		if not has_rack:
			continue
		if max_x - min_x + 1 < EVA_AIRLOCK_MIN_BBOX or max_y - min_y + 1 < EVA_AIRLOCK_MIN_BBOX:
			continue
		var has_outside := false
		var has_inside := false
		for link in door_links:
			if link.is_vent:
				continue
			if link.is_staff and link.room_b == null and link.room_a == room:
				if not has_outside:
					room.eva_outer_door = link.cell
				has_outside = true
			elif link.room_b != null and (link.room_a == room or link.room_b == room):
				has_inside = true
		room.is_eva_airlock = has_outside and has_inside
		if not room.is_eva_airlock:
			room.eva_outer_door = Vector2i(-1, -1)


## A room is staff-only when it cannot be reached from a room with
## an airlock without crossing a staff door. Walk the room graph from
## every airlock room over regular doors only; a room that is never
## reached, and that has at least one staff door, is staff-only. A
## room with both a regular and a staff door is public, and with no
## airlock anywhere, no room is staff-only.
func _compute_staff_rooms() -> void:
	for room in rooms:
		room.is_staff_only = false
	var airlock_rooms_list: Array[Room] = []
	for room in rooms:
		if (room.is_airlock or room.is_cargo_dock) and not airlock_rooms_list.has(room):
			airlock_rooms_list.append(room)
	if airlock_rooms_list.is_empty():
		return
	var reached := {}
	var stack: Array[Room] = airlock_rooms_list.duplicate()
	for room in stack:
		reached[room] = true
	while not stack.is_empty():
		var room: Room = stack.pop_back()
		for link in door_links:
			# Walk over regular doors only: a vent does not let
			# guests through, so a room reached only by a vent is
			# not reachable from an airlock and stays staff-only.
			if link.is_staff or link.is_vent:
				continue
			var other: Room = null
			if link.room_a == room:
				other = link.room_b
			elif link.room_b == room:
				other = link.room_a
			if other != null and not reached.has(other):
				reached[other] = true
				stack.append(other)
	for room in rooms:
		if reached.has(room):
			continue
		for link in door_links:
			if link.is_staff and (link.room_a == room or link.room_b == room):
				room.is_staff_only = true
				break


func _on_machines_changed(_cells: Array) -> void:
	# Fixtures changed but the room layout didn't, so just relabel.
	# But an airlock has no machines, so a machine placed in (or
	# removed from) an airlock room changes whether it is one —
	# and staff rooms are reached from airlocks, so recompute
	# those too. (A full rebuild is not needed: the rooms and door
	# links are unchanged, only the airlock and staff flags.)
	# A cargo dock has no machines either, for the same reason.
	# rooms_changed is NOT emitted here: the partition did not
	# change, only flags and labels, and guests and the trader
	# rebuild their whole nav on rooms_changed — emitting it for
	# every machine toggle, wear-out and repair was most of the
	# old door-toggle cost in another coat. The view redraws from
	# machines_changed directly, and Main reads the flags live.
	_compute_cargo_docks()
	_compute_airlocks()
	_compute_eva_airlocks()
	_compute_staff_rooms()
	_compute_types()
	_relabel()


func _on_mess_changed() -> void:
	# Mess no longer affects the room type or tier: the sheet's
	# tiers are size and required items only, so there is nothing
	# to recompute when a room gets messy or is cleaned. The view
	# redraws from mess_changed directly.
	pass


## Room type and tier, from the Google Sheet Rooms tab (Matt,
## 2026-12-08; combos 2026-12-10; need-based validity
## 2026-12-13). A label (pure type or combo) is a candidate only
## when its served needs cover every need the room's core
## machines fill (NEED_FOR_MACHINE) and at least one of its own
## categories is present to anchor it; a combo candidate also
## needs at least two categories present, so a lone bar is a Bar
## and a lone kitchen is a Kitchen, never a combo. The winner
## is the highest tier in ROOM_TIERS the room meets for that
## label, floored at Modest (Matt, 2026-12-13: no rooms below
## Modest — candidacy itself meets Modest, and Comfortable and
## above still require their size and slots; ties at the floor
## resolve by the usual tie-breaks, so combo identity wins
## there). Ties go to the combo over the pure type, then to
## the candidate covering more of the room's present
## categories, then to LABEL_ORDER. No valid candidate (a room
## filling all three needs, say) is multi-purpose, untiered,
## and pays the malus. Function mixing (Matt, 2026-12-14,
## generalizing the 2026-12-13 Kitchen guard): Dining,
## Recreation (gaming or bar), Rest, Kitchen and Fuel storage
## are different main functions (FUNCTION_FOR_CATEGORY), and
## a room mixing any of them is always a combo room — no pure
## label competes, whatever tier it would meet. Cooking is
## not eating, so tables plus vending machines are a Diner
## even when Dining alone would tier higher, and a vending
## machine in a Renowned Dining room makes it a Diner too.
## Bar, Casino / Lounge and Observation Deck are the one
## Recreation function, so Casino/Bar keep plain need-validity.
## Greenhouse is a candidate only when no core
## machine fills a need. Crew Quarters, Medbay and the fallback
## utility types keep their earlier precedence. The tier drives
## the price multiplier through quality_tier. window_count and
## plant_count are still computed here: the window count feeds
## the passive recreation boost in guest.gd, staff.gd and
## trader.gd, and both counts feed the tier checks.
func _compute_types() -> void:
	for room in rooms:
		room.room_type = ""
		room.quality_tier = -1
		room.is_greenhouse = false
		room.categories.clear()
		room.is_combo = false
		room.served_needs.clear()
		room.service_needs.clear()
		# Windows in the room's walls: a WINDOW tile adjacent to
		# any cell of the room, counted once per window tile even
		# when it touches two cells of the same room. Computed
		# for every room, because the passive recreation boost
		# (guests enjoying the view) applies to any room with
		# windows, and windows are tier requirements too.
		var windows := {}
		for c in room.cells:
			for d in DIRS:
				var n: Vector2i = c + d
				if _grid.get_tile(n) == StationGrid.Tile.WINDOW:
					windows[n] = true
		room.window_count = windows.size()
		# Potted plants on the room's floor. Plants are 1x1, so
		# one cell with a plant is one plant.
		var plants := 0
		for c in room.cells:
			if _grid.get_machine(c) == StationGrid.Machine.PLANT:
				plants += 1
		room.plant_count = plants
		var counts := _machine_counts(room)
		# Service bars, from the need-meeting machines present
		# (see SERVICE_MACHINE_NEED), in SERVICE_NEEDS order.
		# Computed for every room before the label branches:
		# unnamed, multi-purpose, crew and utility rooms all
		# answer honestly, and the label never adds or removes
		# a bar.
		for need in SERVICE_NEEDS:
			for m in counts.keys():
				if service_need_for_machine(int(m)) == need:
					room.service_needs.append(need)
					break
		var bbox := _room_bbox(room)
		var finishes := _finish_counts(room)
		# Categories present from core machines, and the guest
		# needs those machines fill (see NEED_FOR_MACHINE).
		var categories := {}
		var filled_needs := {}
		for m in counts.keys():
			if CATEGORY_FOR_MACHINE.has(m):
				categories[CATEGORY_FOR_MACHINE[m]] = true
			if NEED_FOR_MACHINE.has(m):
				filled_needs[NEED_FOR_MACHINE[m]] = true
		var present_categories: Array[String] = []
		for category_name in categories.keys():
			present_categories.append(String(category_name))
		present_categories.sort()
		if room.is_eva_airlock:
			# EVA Airlock wins over Mechanical/utility and every
			# other label (proposal labelling, ratified by Matt
			# 2026-12-15): it is the room's function, whatever
			# else stands in it. No tier, no categories, no
			# served needs — a rack fills no guest need, so the
			# room earns no dedication/combo bonus and (with no
			# need-meeting machine present) no service bar. The
			# service bars above were still computed from the
			# machines present, so a dining table the player
			# puts in an EVA airlock honestly gets its Food bar.
			room.room_type = "EVA Airlock"
			room.quality_tier = -1
		elif categories.has("Crew Quarters"):
			# Crew Quarters keeps its earlier precedence: alone
			# it tiers as Crew Quarters, mixed with any other
			# category it is multi-purpose. A coffee stand
			# (1x1 table/bar fully occupied by coffee, required
			# by the top two tiers) never reaches categories:
			# _machine_counts counts it only as COFFEE (Matt,
			# 2026-12-27). Its served needs are the staff
			# needs, so bunk and rec console dedication
			# (agent.gd) keeps working.
			if categories.size() == 1:
				room.room_type = "Crew Quarters"
				# Modest floor (Matt, 2026-12-13): a bunk-only
				# crew room is Modest Crew Quarters, never below.
				room.quality_tier = maxi(0, _best_tier("Crew Quarters", bbox, counts, room.window_count, finishes, room.cells.size()))
				room.categories.append("Crew Quarters")
				room.served_needs.append("rest")
				room.served_needs.append("recreation")
			else:
				room.room_type = "Multi-purpose"
				room.categories = present_categories
		elif categories.has("Medbay"):
			# Medbay likewise (tiered since Matt added it to the
			# sheet Rooms tab 2026-12-15): medical category alone
			# tiers as Medbay, mixed with any other category it
			# is multi-purpose. Medical machines fill no guest
			# need and Medbay has no function group, so mixing
			# is judged by category presence here, exactly like
			# Crew Quarters; neutral machines (chairs, plants,
			# toilet, shower — the Renowned requirements) never
			# break it. It serves health, so a medical bed there
			# is dedicated (agent.gd) even though treatment earns
			# no bonus. Default Hours '-' on the sheet: no guest
			# service bar, health always available.
			if categories.size() == 1:
				room.room_type = "Medbay"
				# Modest floor (Matt, 2026-12-13): a lone
				# medical bed is a Modest Medbay, never below.
				room.quality_tier = maxi(0, _best_tier("Medbay", bbox, counts, room.window_count, finishes, room.cells.size()))
				room.categories.append("Medbay")
				room.served_needs.append("health")
			else:
				room.room_type = "Multi-purpose"
				room.categories = present_categories
		elif filled_needs.is_empty():
			# No core machine fills a need: a greenhouse is
			# plants and nothing need-filling, then the fallback
			# utility types. A plant anchors Greenhouse candidacy
			# and the Modest floor (Matt, 2026-12-13: no rooms
			# below Modest) makes even one plant a Modest
			# Greenhouse; Comfortable and above still require
			# their size and slots.
			if room.plant_count >= 1:
				room.room_type = "Greenhouse"
				room.quality_tier = maxi(0, _best_tier("Greenhouse", bbox, counts, room.window_count, finishes, room.cells.size()))
			else:
				room.room_type = _fallback_type(counts)
				if room.room_type == "Multi-purpose":
					room.categories = present_categories
		else:
			# Candidate competition under need-based validity:
			# a label must serve every filled need and be
			# anchored by one of its own categories present; a
			# combo also needs at least two categories present,
			# so a single-category room keeps its pure label.
			# Every candidate's tier is floored at Modest (Matt,
			# 2026-12-13: no rooms below Modest), so ties at the
			# floor go to the combo. Highest tier wins; ties go
			# to the combo, then to more present categories
			# covered, then to LABEL_ORDER. Function mixing
			# (Matt, 2026-12-14): Dining, Recreation (gaming
			# or bar), Rest, Kitchen and Fuel storage are
			# different main functions, and mixing any of them
			# always means a combo room, so when core machines
			# from 2+ function groups are present no pure label
			# competes at all. Without this, 3 tables, 3 chairs
			# and 3 vending machines label the starter room
			# Comfortable Dining instead of Modest Diner, since
			# Comfortable Dining outbids Modest Diner — cooking
			# is a different function than eating. Bar, Casino
			# / Lounge and Observation Deck are the one
			# Recreation function, so Casino/Bar keep plain
			# need-validity and their Renowned lists (which
			# call for each other's machines) keep their labels.
			var function_groups := {}
			for category_name in categories.keys():
				if FUNCTION_FOR_CATEGORY.has(String(category_name)):
					function_groups[FUNCTION_FOR_CATEGORY[String(category_name)]] = true
			var functions_mixed: bool = function_groups.size() >= 2
			var best_label := ""
			var best_tier := -2
			var best_is_combo := false
			var best_coverage := -1
			var best_order := LABEL_ORDER.size()
			for order in LABEL_ORDER.size():
				var label_name: String = LABEL_ORDER[order]
				var label_is_combo: bool = COMBOS.has(label_name)
				if label_is_combo and categories.size() < 2:
					continue
				# Mixed functions (Matt, 2026-12-14): no pure
				# label competes in a room mixing Dining,
				# Recreation, Rest, Kitchen or Fuel storage.
				if functions_mixed and not label_is_combo:
					continue
				var label_data: Dictionary = COMBOS[label_name] if label_is_combo else PURE_LABELS[label_name]
				var label_categories: Array = label_data["categories"]
				var label_needs: Array = label_data["needs"]
				var valid := true
				for need_name in filled_needs.keys():
					if not label_needs.has(String(need_name)):
						valid = false
						break
				if not valid:
					continue
				var coverage := 0
				for component in label_categories:
					if categories.has(String(component)):
						coverage += 1
				if coverage == 0:
					continue
				# Modest floor (Matt, 2026-12-13): candidacy
				# itself meets Modest; only Comfortable and
				# above are gated by size and slots.
				var tier := maxi(0, _best_tier(label_name, bbox, counts, room.window_count, finishes, room.cells.size()))
				var better := false
				if tier != best_tier:
					better = tier > best_tier
				elif label_is_combo != best_is_combo:
					better = label_is_combo
				elif coverage != best_coverage:
					better = coverage > best_coverage
				else:
					better = order < best_order
				if better:
					best_label = label_name
					best_tier = tier
					best_is_combo = label_is_combo
					best_coverage = coverage
					best_order = order
			if best_label.is_empty():
				room.room_type = "Multi-purpose"
				room.categories = present_categories
			else:
				room.room_type = best_label
				room.quality_tier = best_tier
				room.is_combo = best_is_combo
				var winning_data: Dictionary = COMBOS[best_label] if best_is_combo else PURE_LABELS[best_label]
				var winning_categories: Array = winning_data["categories"]
				for component in winning_categories:
					room.categories.append(String(component))
				var winning_needs: Array = winning_data["needs"]
				for need_name in winning_needs:
					room.served_needs.append(String(need_name))
		room.is_greenhouse = room.room_type == "Greenhouse"


## The room type a machine belongs to, or "" when the machine
## never defines a category (chairs, lamps, plants, life support,
## and the rest). Used for the malus thought in guest.gd, which
## names the missing dedicated space.
static func category_for_machine(machine: int) -> String:
	return String(CATEGORY_FOR_MACHINE.get(machine, ""))


## The guest need a machine fills, or "" when it fills none
## (see NEED_FOR_MACHINE). Used by _is_dedicated_room in
## agent.gd: a machine is dedicated when its need is one the
## room's label serves, so the label and the dedicated-room
## bonus always agree.
static func need_for_machine(machine: int) -> String:
	return String(NEED_FOR_MACHINE.get(machine, ""))


## Highest tier index (0-3) of `room_type` whose size and slot
## requirements the room meets, or -1 when it meets none. The
## -1 is not a label tier: callers floor it at Modest (Matt,
## 2026-12-13: no rooms below Modest), so only the Comfortable
## and above results here actually gate anything. Checks tiers
## from Renowned down so the first hit is the highest. A tier
## needs its minimum bounding-box size (unless min_size is
## (-1, -1), which is Modest: no size check) and every one of
## its requirement slots.
func _best_tier(room_type: String, bbox: Vector2i, counts: Dictionary, window_count: int, finishes: Dictionary, floor_tiles: int) -> int:
	var tiers: Array = ROOM_TIERS[room_type]
	for i in range(tiers.size() - 1, -1, -1):
		var tier: Dictionary = tiers[i]
		var min_size: Vector2i = tier["min_size"]
		if min_size.x >= 0:
			# Orientation is not strict (Matt, 2026-12-09): the
			# bounding box meets the minimum in either rotation,
			# so a 5x3 room qualifies for a 3x4 requirement.
			var fits: bool = (bbox.x >= min_size.x and bbox.y >= min_size.y) or (bbox.x >= min_size.y and bbox.y >= min_size.x)
			if not fits:
				continue
		if _tier_slots_met(tier["slots"], counts, window_count, finishes, floor_tiles):
			return i
	return -1


## True when every requirement slot in `slots` is satisfied. A
## slot is satisfied when any one of its alternatives is fully
## present: every (item, count) in the alternative.
func _tier_slots_met(slots: Array, counts: Dictionary, window_count: int, finishes: Dictionary, floor_tiles: int) -> bool:
	for slot in slots:
		var slot_ok := false
		for alt in slot:
			if _alternative_met(alt, counts, window_count, finishes, floor_tiles):
				slot_ok = true
				break
		if not slot_ok:
			return false
	return true


## True when the room has at least the listed count of every item
## in `alt`. A Machine value counts machines of that kind;
## "WINDOW" counts window tiles in the room's walls; "FULL_<variant>"
## needs every floor tile in the room to have that finish.
func _alternative_met(alt: Dictionary, counts: Dictionary, window_count: int, finishes: Dictionary, floor_tiles: int) -> bool:
	for item in alt.keys():
		var need := int(alt[item])
		if item is String:
			match String(item):
				"WINDOW":
					if window_count < need:
						return false
				"FULL_CARPETED":
					if int(finishes.get(StationGrid.FloorVariant.CARPETED, 0)) != floor_tiles:
						return false
				"FULL_CHECKERED":
					if int(finishes.get(StationGrid.FloorVariant.CHECKERED, 0)) != floor_tiles:
						return false
				"FULL_CASINO":
					if int(finishes.get(StationGrid.FloorVariant.CASINO, 0)) != floor_tiles:
						return false
				"FULL_LAMINATED":
					if int(finishes.get(StationGrid.FloorVariant.LAMINATED, 0)) != floor_tiles:
						return false
				"FULL_REINFORCED":
					if int(finishes.get(StationGrid.FloorVariant.REINFORCED, 0)) != floor_tiles:
						return false
				_:
					return false
		else:
			if int(counts.get(int(item), 0)) < need:
				return false
	return true


## Machines in the room by anchor: a multi-tile machine counts
## once, or a sabacc table would count as four. Shared by the
## tier checks in _compute_types and the inspector's next-tier
## list, so both count the same way.
func _machine_counts(room: Room) -> Dictionary:
	var counts := {}
	for c in room.cells:
		var m := _grid.get_machine(c)
		if m == StationGrid.Machine.NONE:
			continue
		if _grid.machine_anchor(c) != c:
			continue
		# SURFACE_OVERLAY_STAND_COUNTS_ONLY_OVERLAY (Matt,
		# 2026-12-30, generalising COFFEE_STAND_COUNTS_ONLY_COFFEE
		# 2026-12-27): a 1x1 table/bar occupied by anything
		# else — coffee, a lamp, any future surface overlay —
		# counts only as that thing. Seats beside it are all
		# displaced, it serves no meals or drinks, so the
		# surface itself is skipped here and the overlay is
		# counted below. Categories, filled needs, service
		# bars (and their light schedule) and tier slots all
		# derive from these counts, so the stand mixes no
		# function, opens no Food/Fun bar, and fills no
		# Dining/Bar slot anywhere: a lamp on a basic table
		# in an Observation Deck no longer mixes Dining in.
		# An overlay on a large/elegant table keeps counting
		# as Dining: seats remain on the other segments.
		if StationGrid.is_stand_surface(m) and _grid.has_surface_overlay(c):
			continue
		counts[m] = int(counts.get(m, 0)) + 1
	# Surface overlays (coffee, lamp, future kinds) sit on a
	# furniture segment, so they are not in the anchor scan
	# above; count them here through the grid registry so
	# tier slots naming one see it. Category-neutral: absent
	# from CATEGORY/NEED maps, never breaks a label.
	# Wall lights overlay a floor cell another machine may
	# share; count them here (tier slots naming a wall light
	# still see it, categories never read it).
	for c in room.cells:
		if _grid.has_wall_light(c):
			counts[StationGrid.Machine.WALL_LIGHT] = int(counts.get(StationGrid.Machine.WALL_LIGHT, 0)) + 1
	for c in room.cells:
		var overlay := _grid.surface_overlay_machine(c)
		if overlay != StationGrid.Machine.NONE:
			counts[overlay] = int(counts.get(overlay, 0)) + 1
	return counts


## Bounding-box dimensions of the room's cells, for the tier
## size checks.
func _room_bbox(room: Room) -> Vector2i:
	var min_x := room.cells[0].x
	var max_x := min_x
	var min_y := room.cells[0].y
	var max_y := min_y
	for c in room.cells:
		min_x = mini(min_x, c.x)
		max_x = maxi(max_x, c.x)
		min_y = mini(min_y, c.y)
		max_y = maxi(max_y, c.y)
	return Vector2i(max_x - min_x + 1, max_y - min_y + 1)


## Floor finish coverage: how many floor cells have each
## finish, for "full X floor" requirements.
func _finish_counts(room: Room) -> Dictionary:
	var finishes := {}
	for c in room.cells:
		var v := _grid.get_floor_variant(c)
		finishes[v] = int(finishes.get(v, 0)) + 1
	return finishes


## Display names for the machines tier requirements can name,
## for the inspector's next-tier list. Only machines that
## appear in ROOM_TIERS need an entry; anything else falls
## back to a title-cased enum name in _requirement_item_text.
const TIER_ITEM_NAMES := {
	StationGrid.Machine.BED: "Bed",
	StationGrid.Machine.DOUBLE_BED: "Double bed",
	StationGrid.Machine.NIGHTSTAND: "Nightstand",
	StationGrid.Machine.LAMP: "Lamp",
	StationGrid.Machine.SHOWER: "Shower",
	StationGrid.Machine.ROOM_PHONE: "Room phone",
	StationGrid.Machine.DRESSER: "Dresser",
	StationGrid.Machine.PLANT: "Plant",
	StationGrid.Machine.FERN: "Fern",
	StationGrid.Machine.CHAIR: "Chair",
	StationGrid.Machine.FOUNTAIN: "Fountain",
	StationGrid.Machine.SOFA: "Sofa",
	StationGrid.Machine.BASIC_TABLE: "Basic table",
	StationGrid.Machine.LARGE_TABLE: "Large table",
	StationGrid.Machine.BOOTH: "Booth",
	StationGrid.Machine.ELEGANT_TABLE: "Elegant table",
	StationGrid.Machine.ELEGANT_CHAIR: "Elegant chair",
	StationGrid.Machine.TELESCOPE: "Telescope",
	StationGrid.Machine.HOLO_CHESS: "Holo-chess",
	StationGrid.Machine.HOLOVISION: "Holovision",
	StationGrid.Machine.SABACC: "Sabacc table",
	StationGrid.Machine.BAR: "Bar",
	StationGrid.Machine.BARSTOOL: "Barstool",
	StationGrid.Machine.BEER_FRIDGE: "Beer fridge",
	StationGrid.Machine.WINE_RACK: "Wine rack",
	StationGrid.Machine.LIQUOR_SHELF: "Liquor shelf",
	StationGrid.Machine.JUKEBOX: "Jukebox",
	StationGrid.Machine.VENDING: "Vending machine",
	StationGrid.Machine.KITCHEN: "Kitchen",
	StationGrid.Machine.GOURMET_KITCHEN: "Gourmet kitchen",
	StationGrid.Machine.REFRIGERATOR: "Refrigerator",
	StationGrid.Machine.CREW_BUNK: "Crew bunk",
	StationGrid.Machine.REC_CONSOLE: "Rec console",
	StationGrid.Machine.MEDICAL_BED: "Medical bed",
	StationGrid.Machine.MEDICAL_VENDING: "Medical vending",
	StationGrid.Machine.TOILET: "Toilet",
	StationGrid.Machine.FUEL_TANK: "Fuel tank",
	StationGrid.Machine.LARGE_FUEL_TANK: "Large fuel tank",
	StationGrid.Machine.VERY_LARGE_FUEL_TANK: "Very large fuel tank",
	StationGrid.Machine.COFFEE: "Coffee machine",
	StationGrid.Machine.CRYOPOD: "Cryopod",
	StationGrid.Machine.CANDLE: "Candle",
	StationGrid.Machine.NUTS: "Nut bowl",
}


## What the room needs for its next tier, for the room
## inspector (Matt, 2026-12-16): {"tier_name": String,
## "lines": [{"text": String, "met": bool}, ...]}, or an
## empty Dictionary when there is no next tier to show —
## Renowned and Top-end combo rooms are at their ceiling,
## and multi-purpose/utility/unnamed rooms have no tier
## ladder. Evaluation reuses _alternative_met and the same
## counts/bbox/finishes the tier checks use, so a line reads
## met exactly when the tier logic counts it met. One line
## per requirement slot, alternatives joined with "or" on
## that line; the size requirement leads when the next tier
## has a minimum size.
func next_tier_requirements(room: Room) -> Dictionary:
	if room == null or room.quality_tier < 0:
		return {}
	if not ROOM_TIERS.has(room.room_type):
		return {}
	var tiers: Array = ROOM_TIERS[room.room_type]
	var next_tier := room.quality_tier + 1
	if next_tier >= tiers.size():
		return {}
	var tier: Dictionary = tiers[next_tier]
	var counts := _machine_counts(room)
	var finishes := _finish_counts(room)
	var floor_tiles := room.cells.size()
	var lines: Array = []
	var min_size: Vector2i = tier["min_size"]
	if min_size.x >= 0:
		var bbox := _room_bbox(room)
		# Orientation is not strict, same as _best_tier.
		var fits: bool = (bbox.x >= min_size.x and bbox.y >= min_size.y) or (bbox.x >= min_size.y and bbox.y >= min_size.x)
		lines.append({
			"text": "Size %d×%d (now %d×%d)" % [min_size.x, min_size.y, bbox.x, bbox.y],
			"met": fits,
		})
	var slots: Array = tier["slots"]
	for slot in slots:
		var alt_texts: Array[String] = []
		var slot_met := false
		for alt in slot:
			var alternative: Dictionary = alt
			if _alternative_met(alternative, counts, room.window_count, finishes, floor_tiles):
				slot_met = true
			var item_texts: Array[String] = []
			for item in alternative.keys():
				item_texts.append(_requirement_item_text(item, int(alternative[item]), counts, room.window_count, finishes, floor_tiles))
			alt_texts.append(" + ".join(PackedStringArray(item_texts)))
		lines.append({"text": " or ".join(PackedStringArray(alt_texts)), "met": slot_met})
	return {"tier_name": QUALITY_TIER_NAMES[next_tier], "lines": lines}


## Renowned buffs (sheet Rooms tab, Buff column; station-wide
## once any Renowned room of the type exists, read live, so
## losing Renowned drops the effect at once; duplicates do not
## stack). Effects built 2026-12-18 at Matt's ratified rulings;
## each effect site queries has_renowned() below. Keyed by
## room_type; combos have no Renowned tier and no buff. Dining
## wording is Matt's 2026-12-18 pick (double satisfaction, not
## the sheet's older "meal prices are doubled" — sheet drift,
## flagged, sheet not edited unprompted).
const RENOWNED_BUFFS := {
	"Hotel Room": "missing services satisfaction malus is cleared after sleeping",
	"Greenhouse": "kitchen meals are free to prepare",
	"Dining": "meals provide double satisfaction",
	"Observation Deck": "shuttle cooldown is halved",
	"Casino / Lounge": "guest wallets are doubled",
	"Kitchen": "meals can no longer be bad",
	"Bar": "trader prices are halved",
	"Fuel Station": "fuel margin is 10cr (normally 4cr)",
	"Crew Quarters": "staff XP gain is doubled",
	"Medbay": "staff and guests take half damage from all sources",
}


## Inspector line for a Renowned room, in place of the
## next-tier section (Matt, 2026-12-16): "Renowned
## Greenhouse: kitchen meals are free to prepare." Empty
## for any room that is not Renowned.
## True when any room of this type is currently Renowned
## (tier 3): the station-wide buff switch every effect site
## reads live (Matt, 2026-12-15/18). Rooms number in the
## dozens, so a plain scan at effect time is cheap and can
## never go stale the way a cached set could.
func has_renowned(room_type: String) -> bool:
	for room in rooms:
		if room.room_type == room_type and room.quality_tier == 3:
			return true
	return false


## QUESTS_FACTION_REP: every room type currently Renowned.
func renowned_types() -> Array:
	var out: Array = []
	for room in rooms:
		if room.quality_tier == 3 and not out.has(room.room_type):
			out.append(room.room_type)
	return out


func renowned_buff_text(room: Room) -> String:
	if room == null or room.quality_tier != 3:
		return ""
	if not RENOWNED_BUFFS.has(room.room_type):
		return ""
	return "Renowned %s: %s." % [room.room_type, String(RENOWNED_BUFFS[room.room_type])]


## One requirement item as inspector text with progress:
## "2× Nightstand (1/2)", "Window (0/1)", "Full carpeted
## floor (12/20 tiles)".
func _requirement_item_text(item: Variant, need: int, counts: Dictionary, window_count: int, finishes: Dictionary, floor_tiles: int) -> String:
	if item is String:
		match String(item):
			"WINDOW":
				return "%d× Window (%d/%d)" % [need, window_count, need] if need > 1 else "Window (%d/%d)" % [window_count, need]
			"FULL_CARPETED", "FULL_CHECKERED", "FULL_CASINO", "FULL_LAMINATED", "FULL_REINFORCED":
				var finish_name := String(item).trim_prefix("FULL_").to_lower()
				var variant: int = {
					"FULL_CARPETED": StationGrid.FloorVariant.CARPETED,
					"FULL_CHECKERED": StationGrid.FloorVariant.CHECKERED,
					"FULL_CASINO": StationGrid.FloorVariant.CASINO,
					"FULL_LAMINATED": StationGrid.FloorVariant.LAMINATED,
					"FULL_REINFORCED": StationGrid.FloorVariant.REINFORCED,
				}[String(item)]
				return "Full %s floor (%d/%d tiles)" % [finish_name, int(finishes.get(variant, 0)), floor_tiles]
			_:
				return String(item)
	var machine := int(item)
	var have := int(counts.get(machine, 0))
	var display_name := String(TIER_ITEM_NAMES.get(machine, "Machine %d" % machine))
	if need > 1:
		return "%d× %s (%d/%d)" % [need, display_name, have, need]
	return "%s (%d/%d)" % [display_name, have, need]


## The utility type for a room with no primary category and no
## greenhouse: Mechanical (a generator/reactor AND life support),
## Life Support, Generator Room, or Bathroom. These have
## no tier (Matt, 2026-12-08). More than one utility kind means
## multi-purpose, except a generator plus life support, which is
## Mechanical. Returns "" when the room has no utility machine.
func _fallback_type(counts: Dictionary) -> String:
	var has_gen := int(counts.get(StationGrid.Machine.GENERATOR, 0)) > 0 or int(counts.get(StationGrid.Machine.REACTOR, 0)) > 0
	var has_ls := int(counts.get(StationGrid.Machine.LIFE_SUPPORT, 0)) > 0 or int(counts.get(StationGrid.Machine.LIFE_SUPPORT_MK_II, 0)) > 0
	var has_bath := int(counts.get(StationGrid.Machine.TOILET, 0)) > 0 or int(counts.get(StationGrid.Machine.SHOWER, 0)) > 0
	var kinds := 0
	if has_gen:
		kinds += 1
	if has_ls:
		kinds += 1
	if has_bath:
		kinds += 1
	if kinds == 0:
		return ""
	if has_gen and has_ls and kinds == 2:
		return "Mechanical"
	if kinds > 1:
		return "Multi-purpose"
	if has_gen:
		return "Generator Room"
	if has_ls:
		return "Life Support"
	return "Bathroom"


## Names each room from its type and tier (see _compute_types):
## a tiered type is "Tier Type" ("Comfortable Hotel Room",
## "Modest Hall" — every such room is at least Modest, Matt
## 2026-12-13), a utility type is just its name (no tier), and
## a room no label validly covers is "Multi-purpose". Dedication
## in agent.gd keys on the same served needs, so the label and
## the bonus always agree about whether a room is dedicated.
func _relabel() -> void:
	for room in rooms:
		var label := ""
		if room.room_type == "Multi-purpose":
			label = "Multi-purpose"
		elif room.room_type != "":
			if room.quality_tier >= 0:
				label = QUALITY_TIER_NAMES[room.quality_tier] + " " + room.room_type
			else:
				label = room.room_type
		# An airlock is a function, not a fixture: its label wins
		# over whatever else is in the room, so the player can see
		# at a glance where shuttles dock.
		if room.is_airlock:
			label = "Airlock"
		# Same for a cargo dock: its label wins, so the player can
		# see at a glance where trader ships dock.
		if room.is_cargo_dock:
			label = "Cargo Dock"
		# An EVA Airlock is untiered, so its label is the plain
		# type name. Staff-only rooms carry no "Staff:" prefix
		# (removed Matt, 2026-12-15): the areas overlay (R)
		# tints staff areas blue and guest areas green, which
		# is now the staff/guest read. is_staff_only itself is
		# unchanged — only the display prefix is gone, so an
		# unnamed staff-only room labels empty like any other
		# unnamed room.
		room.label = label


func _idx(c: Vector2i) -> int:
	return c.y * _grid.size.x + c.x
