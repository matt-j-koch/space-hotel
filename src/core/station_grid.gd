class_name StationGrid
extends RefCounted
## Pure data model for the station. No drawing, no input.
## Other systems (rooms, atmosphere, pathfinding) read from here and listen
## to the signals to know when to update.

## Emitted after a tile itself changes (painted, erased, broken or
## repaired wall/door). Payload: Array of Vector2i. Rooms may have
## changed, so RoomMap rebuilds on this; every shared nav class
## refreshes incrementally around these cells (see
## Agent.refresh_shared_nav_cells), and the deferred rooms_changed
## then marks the air-reading classes for one full rebuild.
signal tiles_changed(cells: Array)
## Emitted when a door, staff door or vent opens or closes. Payload:
## Array of Vector2i. The tile itself does not change — a door is
## still a door — so rooms cannot have changed and RoomMap does not
## listen; every shared nav class refreshes incrementally around
## the cell (a closed door/vent is solid for cats and rats; guests,
## staff and raiders path through doors regardless) and the view
## redraws the door marker. Split out of tiles_changed because agents open
## and close doors constantly while walking, and a door toggle used
## to trigger a full room rebuild and a full nav rebuild in every
## agent (see the performance fix, 2026-12-01).
signal door_state_changed(cells: Array)
## Emitted when a machine is placed, removed, or powered on/off, or
## when one wears out or is repaired (its solidity changes: a worn
## machine is step-overable, a repaired one is solid again).
## Payload: the machine's footprint cells, or [] when nothing's
## solidity changed (a power toggle — the nav refresh treats an
## empty payload as a no-op). Every shared nav class refreshes
## incrementally around these cells; RoomMap recomputes docks,
## airlocks and staff flags (cheap, no flood fill).
signal machines_changed(cells: Array)
## Emitted when mess appears or is cleaned up. Room quality depends
## on cleanliness, so RoomMap recomputes on this.
signal mess_changed
## Emitted when a construction blueprint is placed, removed, or
## completed. Payload: the blueprint's footprint cells. Blueprints
## do not change tiles or machines, so RoomMap does not rebuild on
## this; the view redraws to show the ghost, and every shared nav
## class refreshes incrementally around the footprint (EVA step 2:
## a blueprint on a
## space tile is scaffolding suited staff can stand on, and it
## extends the border ring — see is_scaffold / is_border_ring).
signal blueprints_changed(cells: Array)

enum Tile { SPACE, FLOOR, WALL, DOOR, STAFF_DOOR, WINDOW, VENT }  # SPACE = 0 so a fresh grid is empty; STAFF_DOOR appended last so existing values do not shift; WINDOW appended after it for the same reason. A WINDOW is a wall with glass in it: solid and airtight like a wall, but it lets a room see the stars. A VENT is a wall with a grille in it: solid like a wall (nobody walks through it), but air flows through it like an open door.
## Things placed on floor tiles. ("Machine" is a loose name: it covers every
## fixture, including furniture like beds. Only LIFE_SUPPORT has a power state.)
enum Machine { NONE, LIFE_SUPPORT, BED, BASIC_TABLE, KITCHEN, VENDING, GENERATOR, MEDICAL_BED, MEDICAL_VENDING, HOLOVISION, SABACC, HOLO_CHESS, TELESCOPE, CHAIR, REACTOR, PLANT, CREW_BUNK, REC_CONSOLE, TOILET, SHOWER, NIGHTSTAND, LAMP, ROOM_PHONE, DRESSER, DOUBLE_BED, GOURMET_KITCHEN, ELEGANT_CHAIR, ELEGANT_TABLE, SOFA, FERN, FOUNTAIN, BAR, BEER_FRIDGE, BARSTOOL, WINE_RACK, LIQUOR_SHELF, JUKEBOX, LARGE_TABLE, BOOTH, REFRIGERATOR, LIFE_SUPPORT_MK_II, WALL_LIGHT, SUIT_RACK, FUEL_PUMP, FUEL_TANK, LARGE_FUEL_TANK, VERY_LARGE_FUEL_TANK, TRASHCAN, COFFEE, CAT_BED, MOUSETRAP, CAT_TOY, CRYOPOD, CANDLE, NUTS }  # The generic ENTERTAINMENT box was retired by the entertainment rework (2026-11-22) and its enum slot removed, so KITCHEN and the machines after it shifted down by one; no code uses raw int Machine values. The four new entertainment machines are appended last so their values do not shift. A holovision set is a 2x1 screen, a sabacc table is 2x2, a holo-chess set is a single tile, and a telescope must sit near a window. The chair (2026-11-23) is appended after them: it is not a facility, it marks where an adjacent use happens. The reactor (2026-11-24) is appended after it: a 2x2 power block producing 40, five times a generator's 8. The potted plant (2026-11-29) is appended after it: 1x1 decor, not a facility, counts as a window for room quality; three or more in a room with no guest facility make a greenhouse. The crew bunk (2026-12-03) is a 2x1 staff-only bed, rotatable like a bed, and the rec console (2026-12-03) is a 1x1 staff-only solo recreation machine, used from an adjacent seat like a telescope. Both are appended last so their values do not shift. The 2026-12-03 items batch (toilet, shower, nightstand, lamp, room phone, dresser, double bed, gourmet kitchen, elegant chair/table, sofa, fern, fountain, bar, beer fridge, barstool, wine rack, liquor shelf, jukebox) is appended after them, same rule: new values go last so nothing shifts. The 2026-12-04 Dining II / Basics III batch (large table, booth, refrigerator, life support Mk II) is appended after them, same rule. The wall light (2026-12-07) is appended after them, same rule: a 1x1 fixture mounted on an adjacent wall, emitting light that is blocked by walls, closed doors and vents (an open door lets it spill through, Matt 2026-12-14; windows let it through too, Matt 2026-12-15); its colour and intensity are stored per light. The spacesuit rack (EVA step 1, Matt ratified 2026-12-15) is appended after it, same rule: a 1x1 rack holding heavy EVA suits (Main owns the unified suit inventory, 2 suits per built rack); it fills no guest need and is not a facility.
## Power a machine draws while switched on, in units. A generator
## produces GENERATOR_OUTPUT instead, a reactor REACTOR_OUTPUT.
## Beds and bunks draw nothing: a bed is furniture, not a
## machine, so it is always powered (like a sabacc table). The
## medical bed is the exception: it draws 1, because treatment
## needs power.
## See power.gd, which owns the station-wide power balance.
const GENERATOR_OUTPUT := 8
const REACTOR_OUTPUT := 40
const NONE_CELL := Vector2i(-1, -1)  # no cell: returned by blueprint_anchor_for when there is no blueprint here
const POWER_USE := {
	Machine.LIFE_SUPPORT: 3,  # a table draws no power (Matt, 2026-12-08)
	Machine.KITCHEN: 2,
	Machine.VENDING: 1,
	Machine.MEDICAL_BED: 1,
	Machine.MEDICAL_VENDING: 1,
	Machine.HOLOVISION: 1,
	Machine.HOLO_CHESS: 1,
	Machine.TELESCOPE: 0,
	Machine.CHAIR: 0,
	Machine.REACTOR: 0,
	Machine.PLANT: 0,
	Machine.REC_CONSOLE: 1,
	Machine.TOILET: 0,
	Machine.SHOWER: 0,
	Machine.NIGHTSTAND: 0,
	Machine.LAMP: 1,
	Machine.ROOM_PHONE: 0,
	Machine.DRESSER: 0,
	Machine.GOURMET_KITCHEN: 2,
	Machine.ELEGANT_CHAIR: 0,  # a table draws no power (Matt, 2026-12-08)
	Machine.SOFA: 0,
	Machine.FERN: 0,
	Machine.FOUNTAIN: 1,  # a table draws no power (Matt, 2026-12-08)
	Machine.BEER_FRIDGE: 1,
	Machine.BARSTOOL: 0,
	Machine.WINE_RACK: 1,
	Machine.LIQUOR_SHELF: 1,
	Machine.JUKEBOX: 1,  # a table draws no power (Matt, 2026-12-08)
	Machine.BOOTH: 0,
	Machine.REFRIGERATOR: 1,
	Machine.LIFE_SUPPORT_MK_II: 4,  # LIFE_SUPPORT_MK_II_TRIPLE (Matt, 2026-12-31): triple output on 4 power, vs three Mk I at 9
	Machine.WALL_LIGHT: 1,  # a light is a small load, like a lamp (Skipper's pick)
	Machine.SUIT_RACK: 0,  # a rack is furniture/storage: suits need no power (EVA step 1)
	Machine.FUEL_PUMP: 1,  # the pump draws 1 power while filling (fuel build, Matt 2026-12-15)
	Machine.FUEL_TANK: 0,  # passive storage, like a refrigerator
	Machine.LARGE_FUEL_TANK: 0,
	Machine.VERY_LARGE_FUEL_TANK: 0,
	Machine.TRASHCAN: 0,  # a bin draws no power (Matt, 2026-12-16)
	Machine.COFFEE: 1,  # countertop coffee machine on a table/bar tile (Matt, 2026-12-26)
	Machine.CAT_BED: 0,  # floor pet items draw no power (Matt, 2026-12-27)
	Machine.MOUSETRAP: 0,
	Machine.CAT_TOY: 0,
	Machine.CRYOPOD: 3,  # CRYOPOD (Matt, 2026-12-27): premium guest-only medical/rest pod, Medical II
	Machine.CANDLE: 0,  # tabletop candle overlay, no power (Matt, 2026-12-30)
	Machine.NUTS: 0,  # bar-top nut bowl overlay, no power (Matt, 2026-12-30)
}


## True when this machine is a guest facility (a priced POI a guest
## or staff member uses: bed, dining table, the four entertainment
## machines, medical bed). Life support, generators, kitchens, and
## A guest facility is a machine guests use to fill a need
## (rest, food, recreation, healing). Chairs, lamps, plants and
## vending machines (food or medical) are infrastructure or
## supply, not guest facilities. Room type and dedication are
## decided by RoomMap (CATEGORY_FOR_MACHINE), not by this list.
static func is_guest_facility(machine: int) -> bool:
	return machine == Machine.BED or machine == Machine.BASIC_TABLE or machine == Machine.MEDICAL_BED or machine == Machine.HOLOVISION or machine == Machine.SABACC or machine == Machine.HOLO_CHESS or machine == Machine.TELESCOPE or machine == Machine.DOUBLE_BED or machine == Machine.ELEGANT_TABLE or machine == Machine.BAR or machine == Machine.JUKEBOX or machine == Machine.LARGE_TABLE or machine == Machine.CRYOPOD

## True when `machine` is staff-only: only staff can place it
## (station_view.gd) and only staff can use it (guest.gd and
## trader.gd skip it in their facility search). The crew bunk
## and rec console are the staff-only machines: they live in
## staff rooms, guests never see them, and staff prefer them
## because the staff facility search looks in staff rooms first.
## The spacesuit rack is deliberately NOT staff-only here
## (EVA step 1, Matt 2026-12-15): placement must not be gated
## to staff rooms, because an EVA airlock may be public-adjacent
## (interior regular door, exterior staff door). Guests and
## traders still never use it: it fills no need, so no
## _machines_for_need list contains it and it is not a guest
## facility. Do not add it here without splitting the
## placement gate from the use gate first.
static func is_staff_only(machine: int) -> bool:
	return machine == Machine.CREW_BUNK or machine == Machine.REC_CONSOLE


## True when this machine is a fuel storage tank (any size).
## Tanks are passive storage: no power, no wear, capacity is
## StationFuel's table. They may stand anywhere, including
## inside a Cargo Dock (Matt, 2026-12-15 — room_map.gd exempts
## them from the cargo-dock machine ban, like wall lights).
static func is_fuel_tank(machine: int) -> bool:
	return machine == Machine.FUEL_TANK or machine == Machine.LARGE_FUEL_TANK or machine == Machine.VERY_LARGE_FUEL_TANK


## True when this machine is a table/bar surface a coffee machine
## can sit on (Matt, 2026-12-26). The coffee machine is an overlay
## on one surface tile; the table/bar stays the machine of that
## tile for footprint/nav, but room identity follows the stand
## rule below (is_stand_surface / counted_machine_at).
static func is_coffee_surface(machine: int) -> bool:
	return machine == Machine.BASIC_TABLE or machine == Machine.LARGE_TABLE or machine == Machine.ELEGANT_TABLE or machine == Machine.BAR


## Candle surface (Matt, 2026-12-30): a table or bar segment.
## The buff spreads over the connected same-type surface, so a
## candle on one bar segment can warm a drink served from the
## next, while a 1x1 stand counts only as the candle.
static func is_candle_surface(machine: int) -> bool:
	return is_coffee_surface(machine)


## Nut bowl surface (Matt, 2026-12-30): bar segments only.
static func is_nuts_surface(machine: int) -> bool:
	return machine == Machine.BAR


## True when this machine is a 1x1 table/bar segment (Matt,
## 2026-12-30, generalising the coffee stand): a 1x1 table or
## bar occupied by anything else counts only as that thing.
## The overlay fully occupies the only segment, so no seat
## beside it is usable and the surface serves no meals/drinks:
## room categories, filled needs, service bars and tier slots
## read the overlay, never the table/bar under it (room_map
## _machine_counts via counted_machine_at). A multi-tile
## table (large/elegant) keeps counting as Dining with an
## overlay on one segment: seats remain on the others.
## Marker: SURFACE_OVERLAY_STAND_COUNTS_ONLY_OVERLAY.
static func is_stand_surface(machine: int) -> bool:
	return machine == Machine.BASIC_TABLE or machine == Machine.BAR


## True when this machine is a furniture segment a lamp can
## sit on (Matt, 2026-12-30: lamps need a sub-surface like
## the coffee maker). Wider than the coffee surfaces: a
## lamp on a nightstand/dresser is the hotel-room case, and
## a lamp on a sofa/chair segment is what lets a Renowned
## Observation Deck (no table — a table would mix Dining
## in and break the pure label) or Crew Quarters carry
## their tier lamp. One overlay per segment: a segment
## holding coffee cannot also hold a lamp, and a lamp on a
## seat segment displaces that seat (agent.gd).
## Marker: LAMP_ON_SURFACE.
static func is_lamp_surface(machine: int) -> bool:
	return is_coffee_surface(machine) or machine == Machine.NIGHTSTAND \
			or machine == Machine.DRESSER or is_chair(machine)

## True when this machine is a chair: a seat marker, not a
## facility. Any chair type pins a seat for an adjacent-use
## machine; the elegant chair, sofa and barstool are the same
## mechanism with a different look (and a different tier).
static func is_chair(machine: int) -> bool:
	return machine == Machine.CHAIR or machine == Machine.ELEGANT_CHAIR or machine == Machine.SOFA or machine == Machine.BARSTOOL or machine == Machine.BOOTH

## True when `machine` emits light: the wall light (mounted on a
## wall) and the lamp (on a furniture segment, is_lamp_surface).
## Both share the same light model — colour and intensity stored
## per light, glow through floor only, RGB + intensity in the
## inspector — so the wall-light code is written against this,
## not against WALL_LIGHT alone. Both are overlays: neither is
## the machine of its tile (wall light shares a floor cell, lamp
## shares a furniture segment), so placement, power and counts
## read them apart from the tile's machine.
static func is_light_machine(machine: int) -> bool:
	return machine == Machine.WALL_LIGHT or machine == Machine.LAMP

## True when `machine` glows faintly while running (Matt,
## 2026-12-14): vending and medical vending screens and
## holovision sets emit white, life support turquoise like
## its screen, life support Mk II lime like its buttons, the
## generator a warm fire-orange. Emission is machine glow,
## not room lighting: fixed colour per type (emission_color),
## no inspector controls, no extra power draw, and the
## service-hours lights-follow does not switch it — only the
## machine's own on/powered/worn state does (emission_tiles).
static func is_emissive_machine(machine: int) -> bool:
	return machine == Machine.VENDING or machine == Machine.MEDICAL_VENDING or machine == Machine.HOLOVISION or machine == Machine.LIFE_SUPPORT or machine == Machine.LIFE_SUPPORT_MK_II or machine == Machine.GENERATOR

## Fixed emission colour per emissive machine type (Skipper
## picks from Matt's sprite descriptions, 2026-12-14).
## Color.TRANSPARENT for a machine that does not emit.
static func emission_color(machine: int) -> Color:
	match machine:
		Machine.VENDING, Machine.MEDICAL_VENDING, Machine.HOLOVISION:
			return EMISSION_COLOR_WHITE
		Machine.LIFE_SUPPORT:
			return EMISSION_COLOR_TURQUOISE
		Machine.LIFE_SUPPORT_MK_II:
			return EMISSION_COLOR_LIME
		Machine.GENERATOR:
			return EMISSION_COLOR_FIRE
	return Color.TRANSPARENT


## Base size of a machine, in tiles (width, height), before
## rotation. Single-tile machines are (1, 1). A facing of NORTH or
## SOUTH makes the long axis vertical, so a (2, 1) bed facing SOUTH
## is (1, 2) and a (1, 3) gourmet kitchen facing SOUTH is (3, 1).
static func machine_size(machine: int) -> Vector2i:
	match machine:
		Machine.SABACC, Machine.REACTOR, Machine.DOUBLE_BED, Machine.FERN, Machine.LARGE_TABLE, Machine.REFRIGERATOR, Machine.LIFE_SUPPORT_MK_II, Machine.FUEL_TANK:
			return Vector2i(2, 2)
		Machine.CRYOPOD:
			return Vector2i(3, 2)  # 96x64 sprite, rotatable
		Machine.FOUNTAIN:
			return Vector2i(3, 3)
		Machine.LARGE_FUEL_TANK:
			return Vector2i(4, 4)
		Machine.VERY_LARGE_FUEL_TANK:
			return Vector2i(4, 8)  # sheet size 4x8; long axis 8, short 4 (facing picks orientation)
		Machine.BED, Machine.MEDICAL_BED, Machine.HOLOVISION, Machine.CREW_BUNK:
			return Vector2i(2, 1)
		Machine.WINE_RACK, Machine.SOFA, Machine.DRESSER, Machine.BOOTH:
			return Vector2i(1, 2)
		Machine.GOURMET_KITCHEN:
			return Vector2i(1, 3)
		Machine.LIQUOR_SHELF:
			return Vector2i(1, 4)
		Machine.ELEGANT_TABLE:
			return Vector2i(2, 4)
	return Vector2i(1, 1)


## Facing of a placed machine, clockwise from north: NORTH=0,
## EAST=1, SOUTH=2, WEST=3. A rotatable machine's facing picks its
## footprint shape — EAST/WEST are horizontal (long axis wide),
## NORTH/SOUTH are vertical (long axis tall) — and, once a machine
## has per-facing art, which of its four sprites to draw. EAST and
## WEST occupy the same cells (and NORTH and SOUTH the same cells);
## only the sprite differs between them, because the tilted art for
## NORTH is not the mirror of SOUTH. The anchor stays the top-left
## cell and the footprint always extends right and down from it,
## exactly like the old vertical bool, so seat and nav logic that
## assumes that is unaffected.
enum Facing { NORTH, EAST, SOUTH, WEST }


## True when [X] rotation changes this machine: any multi-tile
## machine whose base size is not square. Square machines (2x2,
## 3x3) rotate into themselves, so rotation is a no-op for them.
## (Replaces is_two_by_one, which only knew the 2x1 machines.)
static func is_rotatable(machine: int) -> bool:
	var size := machine_size(machine)
	return size.x != size.y


## Default facing for a machine, preserving the old vertical=false
## footprint: EAST for wide or square machines (their base is
## horizontal), SOUTH for tall machines (their base is vertical).
static func default_facing(machine: int) -> int:
	var size := machine_size(machine)
	return Facing.EAST if size.x >= size.y else Facing.SOUTH


## Footprints, as offsets from the anchor cell (the tile the
## player clicks). Built from machine_size: the footprint is the
## (long, short) block for EAST/WEST and the (short, long) block
## for NORTH/SOUTH, where long is the longer base axis. Square
## machines (sabacc, reactor, double bed, fern, fountain) rotate
## into themselves, so rotation is a no-op for them; everything
## else is a single tile.
static func machine_footprint(machine: int, facing: int = Facing.EAST) -> Array[Vector2i]:
	var size := machine_size(machine)
	var long_ := maxi(size.x, size.y)
	var short_ := mini(size.x, size.y)
	var w := long_ if facing == Facing.EAST or facing == Facing.WEST else short_
	var h := short_ if facing == Facing.EAST or facing == Facing.WEST else long_
	var out: Array[Vector2i] = []
	for y in range(h):
		for x in range(w):
			out.append(Vector2i(x, y))
	return out

## How many agents can use one of these at once (seats on the POI).
static func facility_capacity(machine: int) -> int:
	match machine:
		Machine.SABACC:
			return 4
		Machine.HOLO_CHESS:
			return 2
		Machine.DOUBLE_BED:
			return 2  # sleeps two, one on each half of the 2x2 bed
		Machine.ELEGANT_TABLE:
			return 2  # a pair dines together at the big table
		Machine.LARGE_TABLE:
			return 2  # a pair dines together at the big table
	return 1

## True when agents use this machine from an adjacent seat tile
## instead of standing on the POI tile: the entertainment machines,
## the dining tables, the rec console, the bar and the jukebox, and
## the production machines (staff cook / bartend from beside them).
## Only beds, medical beds, crew bunks, toilets and showers are
## still used on their own tile — a chair never changes where a bed
## is used from.
## True when agents use this machine standing on one of its own
## footprint tiles (beds, crew bunk, medical bed): the destination
## is the nearest reachable footprint tile, not necessarily the
## anchor — a bunk against a wall with a console beside its anchor
## tile has an unreachable anchor but a reachable other half
## (Matt playtest 2026-12-15, "no bed free" with a bunk present).
static func uses_footprint_tile(machine: int) -> bool:
	return machine == Machine.BED or machine == Machine.CREW_BUNK or machine == Machine.DOUBLE_BED or machine == Machine.MEDICAL_BED or machine == Machine.CRYOPOD


static func uses_adjacent_seat(machine: int) -> bool:
	return machine == Machine.COFFEE or machine == Machine.NUTS or machine == Machine.SABACC or machine == Machine.HOLO_CHESS or machine == Machine.HOLOVISION or machine == Machine.BASIC_TABLE or machine == Machine.TELESCOPE or machine == Machine.KITCHEN or machine == Machine.REC_CONSOLE or machine == Machine.ELEGANT_TABLE or machine == Machine.GOURMET_KITCHEN or machine == Machine.BAR or machine == Machine.JUKEBOX or machine == Machine.BEER_FRIDGE or machine == Machine.WINE_RACK or machine == Machine.LIQUOR_SHELF or machine == Machine.LARGE_TABLE

## Minimum seated players for a game to start (multi-agent
## machines only; everything else is 1).
static func min_players(machine: int) -> int:
	match machine:
		Machine.SABACC, Machine.HOLO_CHESS:
			return 2
	return 1

## Length of one game in seconds (multi-agent machines only).
static func game_length(machine: int) -> float:
	match machine:
		Machine.SABACC:
			return 15.0
		Machine.HOLO_CHESS:
			return 10.0
	return 0.0

## The recreation machines, for facility searches.
## The rec console is staff-only: guests and traders never use it
## (see is_staff_only, filtered in their facility search), staff do.
## The bar and the jukebox are recreation too: a drink fills
## recreation at the bar, and the jukebox plays room-wide music.
static func recreation_machines() -> Array[int]:
	return [Machine.HOLOVISION, Machine.SABACC, Machine.HOLO_CHESS, Machine.TELESCOPE, Machine.REC_CONSOLE, Machine.BAR, Machine.JUKEBOX]

var size: Vector2i

var _tiles: PackedByteArray
var _non_space_cells: Array[Vector2i] = []  # every cell that is not space, in build order; the view draws from this instead of scanning the whole grid
var _door_open := {}    # Vector2i -> bool; only contains cells that are doors
var _broken_doors := {}  # Vector2i -> true; a door a raider broke down, stuck open until rebuilt
var _broken_walls := {}  # Vector2i -> true; a wall a meteor broke, leaking air until repaired
var _machines := {}     # Vector2i -> Machine; machines sit on FLOOR tiles. Every footprint tile of a multi-tile machine carries the machine.
var _machine_on := {}   # Vector2i -> bool; keyed by the machine's anchor cell
var _light_color := {}  # Vector2i -> Color; a light's glow colour, keyed by anchor. Default warm white.
var _light_intensity := {}  # Vector2i -> float 0..1; a light's glow strength, keyed by anchor. Default 1.0.
var _machine_anchor := {}  # Vector2i -> Vector2i anchor cell; every footprint tile of a multi-tile machine maps to its anchor, single-tile machines anchor to themselves
var _machine_facing := {}  # Vector2i -> Facing; keyed by the machine's anchor cell. A machine placed before facings existed has no entry and reads as its default facing.
var _wall_lights := {}  # Vector2i floor cell -> {"facing": int, "on": bool, "color": Color, "intensity": float}; WALL_LIGHT_SHARED_TILE overlay (Matt, 2026-12-27): a wall light mounts on the facing wall and does not occupy its floor tile, so another machine can share the cell (like coffee/decor overlays)
var _blueprint_footprint := {}  # Vector2i -> Vector2i anchor cell; the non-anchor footprint tiles of a pending multi-tile blueprint, so nothing else can be ordered on them while the order waits

## Wear and mess, the two things staff exist to fix. Wear counts
## completed uses of a mechanical/electronic machine (kitchens,
## vending, medical, entertainment electronics): at its limit the
## machine is worn out and
## unusable until a staff member repairs it. Mess is left on a floor
## tile after a meal. Wear is keyed by the machine's ANCHOR cell, so
## a multi-tile machine wears as one machine; mess is keyed by cell
## and lives here, next to the machines, so the view can draw them
## and Main can scan for jobs from them.
const WEAR_LIMIT := 3  # uses before a facility needs maintenance (default; see WEAR_LIMITS)
## Uses before a facility needs maintenance, by machine. A vending
## machine lasts longer between repairs (5 meals dispensed) than a
## kitchen (3 uses), because it is a simple dispenser and the
## player should not be repairing it constantly. Life support,
## generators and reactors do not wear from normal use (nothing
## ever calls add_wear on them), but they have a limit of 1 so a
## raider can break them: break_machine sets their wear to the
## limit, which makes is_worn true and a staff repair (which erases
## wear) fixes them, exactly like any other broken machine. A chair
## has no limit at all: it never wears (a seat is part of the item's
## use, and the item already wears from that use), and a raider
## cannot smash what has no worn state to set.
const WEAR_LIMITS := {
	Machine.KITCHEN: 3,
	Machine.VENDING: 5,
	Machine.MEDICAL_BED: 3,
	Machine.MEDICAL_VENDING: 5,
	Machine.LIFE_SUPPORT: 1,
	Machine.GENERATOR: 1,
	Machine.REACTOR: 1,
	Machine.HOLOVISION: 3,
	Machine.HOLO_CHESS: 5,
	Machine.TELESCOPE: 5,
	Machine.REC_CONSOLE: 5,
	Machine.GOURMET_KITCHEN: 3,
	Machine.BEER_FRIDGE: 5,
	Machine.WINE_RACK: 5,
	Machine.LIQUOR_SHELF: 5,
	Machine.JUKEBOX: 3,
	Machine.LIFE_SUPPORT_MK_II: 1,
	Machine.FUEL_PUMP: 5,  # five shuttle fills between repairs, like a vending machine dispensing
	Machine.TRASHCAN: 10,  # ten prevented messes fill it; wear increments only on a prevented mess, never on use, and repair is taking out the trash (Matt, 2026-12-16)
	Machine.COFFEE: 5,  # wear rolls on refill only, never on use (Matt, 2026-12-26); curve in add_wear
	Machine.MOUSETRAP: 1,  # sprung = worn/broken; a staff repair job resets it (Matt, 2026-12-27)
	Machine.CRYOPOD: 5,  # CRYOPOD wear limit 5 (Matt ratified proposal, 2026-12-27)
}
## Furniture never wears (Matt, 2026-12-16): dining/large/elegant
## tables, bed, double bed, crew bunk, bar and sabacc have no
## entry — a table does not break after three meals, and dining
## already has mess/cleaning as its upkeep loop. Raiders and
## tantrums cannot smash furniture either, like chairs/decor.
## The trashcan is the one furniture exception: it has a worn
## state (full) so staff empty it, and raiders can smash it.
## Toilets and showers never wear (Matt: "No repairs for toilets
## or showers yet"), and neither does decor (nightstand, lamp, room
## phone, dresser, sofa, fern, fountain) or any chair (chair,
## elegant chair, sofa, barstool, booth): they have no entry here,
## so wear_limit_for returns -1 for them. A refrigerator is passive
## storage, so it never wears either. The spacesuit rack never
## wears either (EVA step 1 decision): suit use is staff work, not
## a guest facility cycle, and a worn rack silently stranding
## suited staff outside would be a soft-lock; with no entry it
## also cannot be smashed by a raider (break_machine returns
## false), like a chair.


## Uses before this machine needs maintenance, or -1 when it never wears.
func wear_limit_for(machine: int) -> int:
	return int(WEAR_LIMITS.get(machine, -1))
var _wear := {}  # Vector2i -> int uses since last repair
var _broken := {}  # Vector2i -> true; machines that failed their rising-chance wear roll (or were smashed). Separate from _wear: the count keeps rising until a roll fails, so worn is this flag, not count >= limit (Matt, 2026-12-26)
var _coffee := {}  # Vector2i -> {"uses": int, "refills": int, "broken": bool, "on": bool}; coffee machines overlaying a table/bar tile (Matt, 2026-12-26). uses = cups left (0..3), refills = refills since repair (wear roll input)
var _candles := {}  # Vector2i -> true; candle overlays on table/bar segments (Matt, 2026-12-30)
var _nuts := {}  # Vector2i -> {"uses": int}; nut bowls on bar segments, 5 servings (Matt, 2026-12-30)
var _lamps := {}  # Vector2i -> {"on": bool}; lamps overlaying a furniture segment (LAMP_ON_SURFACE, Matt, 2026-12-30), colour/intensity in _light_color/_light_intensity keyed by the segment cell
## Mess kinds (Matt, 2026-12-26): floor mess on a floor tile, or
## surface mess (plate/drink) on a table/bar anchor, which blocks
## that surface's reuse until cleaned.
enum MessKind { FLOOR, PLATE, DRINK, COFFEE }
## Wall decor (Matt, 2026-12-27): posters (1 wall tile) and bar
## signs (2 wall tiles) mounted on the SOUTH face of a wall run
## only — the one face the slanted wall art shows a room. An
## overlay on wall tiles, like coffee on a table: the tile stays
## WALL, so walkability, air and room detection are untouched,
## and decor is category-neutral (no room label reads it).
## Keyed by anchor (left tile for a sign); _decor_cells maps
## every covered tile back to its anchor for erase/overlap.
enum Decor { NONE, POSTER, BARSIGN, CLOCK }
var _decor := {}  # Vector2i anchor -> {"kind": Decor, "variant": int, "width": int}
var _decor_cells := {}  # Vector2i covered tile -> Vector2i anchor
var _mess := {}  # Vector2i -> {"kind": MessKind, "display": Vector2i}; floor mess keyed by its tile, surface mess by the machine anchor
var _servings := []  # Array of {"agent_id": int, "kind": String, "variant": int, "anchor": Vector2i, "display": Vector2i, "seat": Vector2i}; food/drink icons on surfaces while consumed
var _blueprints := {}  # Vector2i -> {"tile": int, "machine": int, "cost": int}; a thing the player ordered that staff have not built yet. The tile and machine do not change until a staff member completes it, so a blueprint never blocks walking, air, or room detection.


## Floor and wall variants: a painted finish on a plain floor or
## wall tile. The tile itself stays FLOOR / WALL (so every
## walkability, air and room check is untouched); only the look
## changes. A variant is a retexture, nothing more: it has no
## effect on gameplay. Painting a plain floor over a variant
## clears it; erasing the tile clears it too.
enum FloorVariant { NONE, CHECKERED, CARPETED, CASINO, LAMINATED, REINFORCED }
enum WallVariant { NONE, POLISHED, REINFORCED_WINDOW }  # REINFORCED_WINDOW rides Tile.WINDOW (Matt, 2026-12-31)
var _floor_variant := {}  # Vector2i -> FloorVariant; only set when not NONE
var _wall_variant := {}  # Vector2i -> WallVariant; only set when not NONE


func set_floor_variant(c: Vector2i, variant: int) -> void:
	if variant == FloorVariant.NONE:
		_floor_variant.erase(c)
	else:
		_floor_variant[c] = variant


func get_floor_variant(c: Vector2i) -> int:
	return int(_floor_variant.get(c, FloorVariant.NONE))


func set_wall_variant(c: Vector2i, variant: int) -> void:
	if variant == WallVariant.NONE:
		_wall_variant.erase(c)
	else:
		_wall_variant[c] = variant


func get_wall_variant(c: Vector2i) -> int:
	return int(_wall_variant.get(c, WallVariant.NONE))


func _init(grid_size := Vector2i(200, 200)) -> void:
	size = grid_size
	_tiles = PackedByteArray()
	_tiles.resize(size.x * size.y)  # zero-filled


func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < size.x and c.y < size.y


func get_tile(c: Vector2i) -> int:
	if not in_bounds(c):
		return Tile.SPACE
	return _tiles[c.y * size.x + c.x]


## Every cell that is not space. The view draws the station from
## this instead of scanning the whole grid: on a 200x200 grid a
## full scan is 40,000 cells per redraw, and the station is a few
## dozen. It is maintained here because set_tile is the only place
## tile types change — it early-returns when the tile is unchanged,
## so a cell is added exactly once and erased exactly when it
## becomes space again.
func non_space_cells() -> Array[Vector2i]:
	return _non_space_cells


## Returns true if the tile actually changed.
func set_tile(c: Vector2i, tile: int) -> bool:
	if not in_bounds(c) or get_tile(c) == tile:
		return false
	var old_tile := get_tile(c)
	_tiles[c.y * size.x + c.x] = tile
	if tile == Tile.SPACE:
		_non_space_cells.erase(c)
	elif not _non_space_cells.has(c):
		_non_space_cells.append(c)
	if tile == Tile.DOOR or tile == Tile.STAFF_DOOR or tile == Tile.VENT:
		_door_open[c] = false  # new doors and vents start closed
	else:
		_door_open.erase(c)
	# A tile change removes whatever was broken there: a broken
	# door or wall that is erased (or rebuilt) is gone, and a new
	# door or wall is born whole. Without this, erasing a broken
	# wall leaves a phantom breach and a fix job for a tile that
	# is no longer broken, and erasing a broken door makes the
	# replacement door born broken.
	_broken_doors.erase(c)
	_broken_walls.erase(c)
	# A tile change clears its finish: a variant only lives on its
	# own tile kind, so painting a wall over a checkered floor (or
	# erasing either) drops the finish with the tile. The one
	# exception is WALL <-> VENT: a vent is a grille cut into the
	# wall and draws the wall texture underneath, so converting a
	# polished wall to a vent (or rebuilding a vent as a wall)
	# keeps the finish (Matt, 2026-12-16).
	_floor_variant.erase(c)
	if not ((old_tile == Tile.WALL and tile == Tile.VENT) or (old_tile == Tile.VENT and tile == Tile.WALL)):
		_wall_variant.erase(c)
	# Machines only live on floor; changing the tile destroys them.
	# A multi-tile machine goes as a whole, whichever tile is changed.
	if tile != Tile.FLOOR and _machines.has(c):
		remove_machine(c)
	if tile != Tile.FLOOR:
		_wall_lights.erase(c)
	# Erasing/converting a mounting wall takes its wall light
	# (and decor below) with it: the fixture renders on that
	# wall tile, so it cannot float on a door/window/space.
	if old_tile == Tile.WALL and tile != Tile.WALL:
		for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var n: Vector2i = c + dir
			if _wall_lights.has(n) and wall_light_wall_cell(n) == c:
				_wall_lights.erase(n)
	# Mess only lives on floor.
	if tile != Tile.FLOOR:
		_mess.erase(c)
	# Decor only lives on a wall: converting or erasing either
	# tile of a sign takes the whole sign down with it.
	if tile != Tile.WALL and _decor_cells.has(c):
		_remove_decor(_decor_cells[c])
	tiles_changed.emit([c])
	return true


# --- Doors ---------------------------------------------------------------

func is_door_open(c: Vector2i) -> bool:
	# A vent has a real open/closed state in _door_open, like a
	# door: open, air flows through it; closed, it seals. The
	# Atmosphere uses this to move air through vents. Guests and
	# staff never path through a vent (it is not walkable), and
	# their door-opening code only runs for DOOR / STAFF_DOOR
	# tiles, so this is air-only. A broken door is stuck open: it
	# reads as open here, so it never seals air and agents walk
	# through it, until the player rebuilds it.
	if _broken_doors.has(c):
		return true
	return _door_open.get(c, false)


func set_door_open(c: Vector2i, open: bool) -> void:
	if get_tile(c) != Tile.DOOR and get_tile(c) != Tile.STAFF_DOOR and get_tile(c) != Tile.VENT:
		return
	# A broken door is stuck open: it cannot be closed (by a guest
	# or staff member walking through, or by the player clicking),
	# only rebuilt. Refuse the close; opening it is already true.
	if _broken_doors.has(c) and not open:
		return
	if is_door_open(c) == open:
		return
	_door_open[c] = open
	door_state_changed.emit([c])


## A door a raider broke down: stuck open until the player rebuilds
## it for 5cr (see rebuild_door). While broken it never seals air
## and no one can close it; it is still a DOOR tile, so agents walk
## through it and the room layout is unchanged.
func is_door_broken(c: Vector2i) -> bool:
	return _broken_doors.has(c)


func break_door(c: Vector2i) -> bool:
	if get_tile(c) != Tile.DOOR and get_tile(c) != Tile.STAFF_DOOR:
		return false
	if _broken_doors.has(c):
		return false
	_broken_doors[c] = true
	_door_open[c] = true
	tiles_changed.emit([c])
	return true


## Rebuild a broken door: it becomes a normal closed door again.
## Returns false when the door was not broken. The 5cr charge is
## the caller's job (Main), not the grid's.
func rebuild_door(c: Vector2i) -> bool:
	if not _broken_doors.has(c):
		return false
	_broken_doors.erase(c)
	_door_open[c] = false
	tiles_changed.emit([c])
	return true


## All doors that are currently broken and need a repair job.
func broken_door_cells() -> Array:
	return _broken_doors.keys()


## A broken wall is still a WALL tile — it is not destroyed, so the
## room layout is unchanged and nothing can walk through it — but
## it leaks air like a breach (see RoomMap: a floor tile next to a
## broken wall is a breach tile) until a staff member repairs it
## for 2cr. A meteor breaks a wall instead of destroying it.
func is_wall_broken(c: Vector2i) -> bool:
	return _broken_walls.has(c)


func break_wall(c: Vector2i) -> bool:
	if get_tile(c) != Tile.WALL:
		return false
	if _broken_walls.has(c):
		return false
	_broken_walls[c] = true
	tiles_changed.emit([c])
	return true


## Repair a broken wall: it becomes a normal wall again, sealing
## the leak. Returns false when the wall was not broken. The 2cr
## charge is the caller's job (Main), not the grid's.
func repair_wall(c: Vector2i) -> bool:
	if not _broken_walls.has(c):
		return false
	_broken_walls.erase(c)
	tiles_changed.emit([c])
	return true


## All walls that are currently broken and need a repair job.
func broken_wall_cells() -> Array:
	return _broken_walls.keys()


## True when a broken door or wall at `cell` has an adjacent
## tile free to stand on unsuited (in bounds, walkable, no
## machine). This is the pure form of Staff._find_repair_spot for
## a fix job — a door or wall has no footprint, so the candidates
## are the cell's own 8 neighbours — minus the claiming. EVA
## step 3 superseded it for the HUD warning: Main.get_warnings
## now classifies the break by reachability on both networks,
## so a break fixable from outside no longer warns; this stays
## as the unsuited-adjacency query. A blueprint on
## the spot does not count as blocking it: the blueprint resolves
## on its own, and if it becomes a machine the warning appears
## then. A claim by another agent does not block it either: the
## spot frees when that job finishes, so only a machine makes a
## break permanently unreachable.
func has_fix_spot(cell: Vector2i) -> bool:
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT,
			Vector2i.UP + Vector2i.RIGHT, Vector2i.UP + Vector2i.LEFT,
			Vector2i.DOWN + Vector2i.RIGHT, Vector2i.DOWN + Vector2i.LEFT]:
		var n: Vector2i = cell + d
		if not in_bounds(n):
			continue
		if not is_walkable(n):
			continue
		if get_machine(n) != Machine.NONE:
			continue
		return true
	return false


func toggle_door(c: Vector2i) -> void:
	set_door_open(c, not is_door_open(c))


# --- Machines ------------------------------------------------------------

func get_machine(c: Vector2i) -> int:
	return _machines.get(c, Machine.NONE)


## The anchor cell of the machine on `c`: for a multi-tile machine
## every footprint tile maps to the anchor (the tile the player
## clicked); a single-tile machine anchors to itself; a cell with
## no machine returns itself.
func machine_anchor(c: Vector2i) -> Vector2i:
	return _machine_anchor.get(c, c)


## The facing of the machine at `anchor` (0=N, 1=E, 2=S, 3=W).
## Stored when the machine is placed; a machine with no stored
## facing (placed before facings existed, or a square machine whose
## facing never mattered) reads as its default facing, so old
## stations keep their orientation.
func machine_facing(anchor: Vector2i) -> int:
	if _wall_lights.has(anchor) and not _machines.has(anchor):
		return wall_light_facing_at(anchor)
	return int(_machine_facing.get(anchor, default_facing(get_machine(anchor))))


## True when the rotatable fixture at `anchor` stands with its long
## axis vertical (facing NORTH or SOUTH). Derived from the stored
## facing, not the footprint. Square machines are never vertical.
func machine_is_vertical(anchor: Vector2i) -> bool:
	var machine := get_machine(anchor)
	if not is_rotatable(machine):
		return false
	var facing := machine_facing(anchor)
	return facing == Facing.NORTH or facing == Facing.SOUTH


## Place a machine on floor. A multi-tile machine occupies every
## footprint tile from the anchor; placement fails (and places
## nothing) when ANY footprint tile is not free floor, already has
## a machine, or has a blueprint. The machine starts switched on.
func place_machine(c: Vector2i, machine: int, facing: int = Facing.EAST) -> bool:
	if machine == Machine.COFFEE:
		return place_coffee(c)
	if machine == Machine.LAMP:
		return place_lamp(c)
	if machine == Machine.CANDLE:
		return place_candle(c)
	if machine == Machine.NUTS:
		return place_nuts(c)
	if machine == Machine.WALL_LIGHT:
		return place_wall_light(c, facing)
	for offset in machine_footprint(machine, facing):
		var cell: Vector2i = c + offset
		if not in_bounds(cell) or get_tile(cell) != Tile.FLOOR or _machines.has(cell) or has_blueprint(cell):
			return false
	for offset in machine_footprint(machine, facing):
		var cell: Vector2i = c + offset
		_machines[cell] = machine
		_machine_anchor[cell] = c
	_machine_facing[c] = facing
	_machine_on[c] = true  # new machines start powered; keyed by anchor
	if is_light_machine(machine):
		_light_color[c] = Color(1.0, 0.9, 0.7)  # warm white default
		_light_intensity[c] = 1.0
	machines_changed.emit(machine_footprint_cells(c))
	return true


## Remove the whole machine on `c`: erasing any tile of a
## multi-tile machine removes every footprint tile (one refund, at
## the machine's cost, is the caller's job). Returns false when
## there is no machine here.
func remove_machine(c: Vector2i) -> bool:
	if not _machines.has(c):
		return false
	var anchor := machine_anchor(c)
	var cells := machine_footprint_cells(anchor)
	for offset in machine_footprint(_machines[anchor], machine_facing(anchor)):
		var cell: Vector2i = anchor + offset
		_machines.erase(cell)
		_machine_anchor.erase(cell)
	_machine_facing.erase(anchor)
	_machine_on.erase(anchor)
	_light_color.erase(anchor)
	_light_intensity.erase(anchor)
	_wear.erase(anchor)
	_broken.erase(anchor)
	for cell in cells:
		_coffee.erase(cell)
		_candles.erase(cell)
		_nuts.erase(cell)
		if _lamps.has(cell):
			_lamps.erase(cell)
			_light_color.erase(cell)
			_light_intensity.erase(cell)
	if _mess.has(anchor):
		_mess.erase(anchor)
		mess_changed.emit()
	clear_servings_at(anchor)
	machines_changed.emit(cells)
	return true


func is_machine_on(c: Vector2i) -> bool:
	if _machines.has(c):
		return _machine_on.get(machine_anchor(c), false)
	return wall_light_on(c)


func toggle_machine(c: Vector2i) -> void:
	if not _machines.has(c) and _wall_lights.has(c):
		toggle_wall_light(c)
		return
	if _lamps.has(c):
		toggle_lamp(c)
		return
	if _coffee.has(c):
		_coffee[c]["on"] = not bool(_coffee[c].get("on", true))
		machines_changed.emit([])
		return
	if _machines.has(c):
		var anchor := machine_anchor(c)
		_machine_on[anchor] = not bool(_machine_on.get(anchor, false))
		# A power toggle changes nothing's solidity (a switched-off
		# machine is still solid), so the payload is empty.
		machines_changed.emit([])


## Set a machine's on state outright (the service-hours
## lights step switches a room's lights at open/close
## transitions; a toggle cannot say "on" without knowing
## the current state). No-op when already in that state, so
## a transition that touches every light in a room emits
## once per light that actually flips.
func set_machine_on(c: Vector2i, on: bool) -> void:
	if not _machines.has(c):
		return
	var anchor := machine_anchor(c)
	if is_machine_on(anchor) == on:
		return
	_machine_on[anchor] = on
	machines_changed.emit([])


## Light colour and intensity, per light (keyed by anchor).
## A light that was never given a colour reads as warm white at
## full intensity. Setters clamp into range and are no-ops for a
## cell with no light machine, so a stale inspector cannot write one.
const LIGHT_DEFAULT_COLOR := Color(1.0, 0.9, 0.7)
const LIGHT_DEFAULT_INTENSITY := 1.0
const LIGHT_RANGE := 10  # Manhattan tiles a light reaches (Matt, 2026-12-07: twice the old 5)
## Fixture brightness below this counts as dark (Matt,
## 2026-12-18): the guest dark-room satisfaction malus
## (guest.gd) and the lighting overlay's red tiles
## (station_view.gd) share this one constant so the two
## can never drift apart. Low on purpose — fairly dim is
## acceptable: a full-intensity fixture reads 1 - d/11 at
## BFS depth d, clearing 0.15 out to 9 tiles.
const DARK_BRIGHTNESS_THRESHOLD := 0.15
## Machine emission tuning (Matt, 2026-12-14: all faint).
## Range is Manhattan tiles from any footprint cell; peak
## brightness on the machine's own tiles. 0.35 lifts the
## darkness around a machine without lighting a room — a
## wall light at full intensity is 1.0 over range 10.
## Colours are Skipper picks from the sprites: screen white,
## life-support screen turquoise, Mk II button lime,
## generator fire orange. Matt to tune.
const EMISSION_RANGE := 3
const EMISSION_INTENSITY := 0.35
const EMISSION_COLOR_WHITE := Color(1.0, 1.0, 1.0)
const EMISSION_COLOR_TURQUOISE := Color(0.1, 0.9, 0.85)
const EMISSION_COLOR_LIME := Color(0.45, 1.0, 0.15)
const EMISSION_COLOR_FIRE := Color(1.0, 0.55, 0.15)
## Bar-sign neon (Matt, 2026-12-27): a placed sign is a light
## source in its variant's lettering colour, sampled from the
## sprites — 1 Maltese Falcon violet-blue, 2 JUICE orange,
## 3 Le Café Silencieux pale lavender-white (white lettering;
## the lavender pick keeps it distinct from a plain fixture),
## 4 Neon Flamingo pink (dominant over the flamingo green).
## Brighter and longer-ranged than machine emission (0.35/3)
## so the colour pools on the floor in front of the sign, well
## under a wall light (1.0/10). Free decor for now: no power
## draw, no toggle, always on while placed. Like machine
## emission it is glow, not room lighting — fixture_brightness_at
## excludes it, so it never clears the dark-room malus alone.
## Matt to tune.
const BARSIGN_LIGHT_RANGE := 6
const BARSIGN_LIGHT_INTENSITY := 0.55
const BARSIGN_LIGHT_COLORS: Array[Color] = [
	Color("583aaf"),  # 1 Maltese Falcon lettering
	Color("ff9933"),  # 2 JUICE lettering
	Color("b5aecf"),  # 3 Le Café Silencieux lavender-white
	Color("e10597"),  # 4 Neon Flamingo pink
]

func light_color(c: Vector2i) -> Color:
	if _lamps.has(c):
		return _light_color.get(c, LIGHT_DEFAULT_COLOR)
	if _wall_lights.has(c):
		return wall_light_color(c)
	return _light_color.get(machine_anchor(c), LIGHT_DEFAULT_COLOR)

func light_intensity(c: Vector2i) -> float:
	if _lamps.has(c):
		return float(_light_intensity.get(c, LIGHT_DEFAULT_INTENSITY))
	if _wall_lights.has(c):
		return wall_light_intensity(c)
	return float(_light_intensity.get(machine_anchor(c), LIGHT_DEFAULT_INTENSITY))

func set_light_color(c: Vector2i, color: Color) -> void:
	if not _lamps.has(c) and _wall_lights.has(c):
		set_wall_light_color(c, color)
		return
	if not _lamps.has(c):
		return
	_light_color[c] = Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0))

func set_light_intensity(c: Vector2i, value: float) -> void:
	if not _lamps.has(c) and _wall_lights.has(c):
		set_wall_light_intensity(c, value)
		return
	if not _lamps.has(c):
		return
	_light_intensity[c] = clampf(value, 0.0, 1.0)


## True when light travels through tile `c`: floor, window
## and space tiles, and open door / staff-door tiles.
## Walls, closed doors and vents block — a vent grille is
## not a doorway. Windows pass light (Matt, 2026-12-15):
## normally space is past a window so it changes little,
## but an EVA-suited agent outside the window is lit by
## the room, and an interior window lights the room
## beyond it. Space passes too, so brightness keeps
## decaying by distance into the border ring outside the
## hull instead of stopping at the glass; the view's
## mask keeps space itself undarkened and unglowed, so
## the only visible effect out there is the agent tint.
## The same rule serves fixtures (light_tiles) and
## emissive machines (emission_tiles).
func light_passes(c: Vector2i) -> bool:
	var t := get_tile(c)
	return t == Tile.FLOOR or t == Tile.WINDOW or t == Tile.SPACE \
		or ((t == Tile.DOOR or t == Tile.STAFF_DOOR) and is_door_open(c))


## The tiles one light illuminates, as a Dictionary of
## Vector2i -> float (tile -> brightness 0..1, fading with
## distance). Breadth-first through the tiles light_passes
## accepts — floor, windows, space and OPEN door /
## staff-door tiles — out to LIGHT_RANGE Manhattan steps:
## walls, closed doors and vents block light, so a light
## stays in its room until a door opens and lets it spill
## into the next (Matt, 2026-12-14), while a window lets
## it out through the glass (Matt, 2026-12-15). The
## light's own tile is brightness 1.0 times its intensity, and
## each step out loses 1/(LIGHT_RANGE+1), so the farthest tile
## (distance LIGHT_RANGE) still glows faintly instead of hitting
## zero. Returns empty when the cell holds no light machine, or the
## light is switched off.
func light_tiles(c: Vector2i) -> Dictionary:
	var out := {}
	var anchor := c
	if not _lamps.has(c) and _wall_lights.has(c):
		return wall_light_tiles(c)
	if not _lamps.has(c):
		return out
	if not lamp_on(c):
		return out
	var intensity := light_intensity(c)
	if intensity <= 0.0:
		return out
	var seen := {anchor: 0}
	var frontier: Array[Vector2i] = [anchor]
	var depth := 0
	while not frontier.is_empty() and depth <= LIGHT_RANGE:
		var next_frontier: Array[Vector2i] = []
		for cell in frontier:
			var d: int = seen[cell]
			out[cell] = intensity * (1.0 - float(d) / float(LIGHT_RANGE + 1))
			if d >= LIGHT_RANGE:
				continue
			for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n: Vector2i = cell + dir
				if seen.has(n):
					continue
				if not in_bounds(n):
					continue
				if not light_passes(n):
					continue
				seen[n] = d + 1
				next_frontier.append(n)
		frontier = next_frontier
		depth += 1
	return out


## The tiles one emissive machine glows on, same shape as
## light_tiles (tile -> brightness) so the view's lightmap
## cache treats both as light sources. Every footprint cell
## is a source at depth 0 — a 2x2 Mk II glows from its whole
## body — and brightness is composited as a MAX over sources,
## so footprint cells never stack past EMISSION_INTENSITY.
## Breadth-first through the tiles light_passes accepts
## (floor, windows, space, open doors) out to
## EMISSION_RANGE, fading like light_tiles. Returns
## empty for a non-emissive machine, a switched-off machine,
## or a worn one (broken machines do not glow). Powered is
## the caller's check, same split as light fixtures: the
## view holds the power system, the grid does not.
func emission_tiles(c: Vector2i) -> Dictionary:
	var out := {}
	var anchor := machine_anchor(c)
	if not is_emissive_machine(get_machine(anchor)):
		return out
	if not is_machine_on(anchor):
		return out
	if is_worn(anchor):
		return out
	var seen := {}
	var frontier: Array[Vector2i] = []
	for cell in machine_footprint_cells(anchor):
		seen[cell] = 0
		frontier.append(cell)
	var depth := 0
	while not frontier.is_empty() and depth <= EMISSION_RANGE:
		var next_frontier: Array[Vector2i] = []
		for cell in frontier:
			var d: int = seen[cell]
			out[cell] = EMISSION_INTENSITY * (1.0 - float(d) / float(EMISSION_RANGE + 1))
			if d >= EMISSION_RANGE:
				continue
			for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n: Vector2i = cell + dir
				if seen.has(n):
					continue
				if not in_bounds(n):
					continue
				if not light_passes(n):
					continue
				seen[n] = d + 1
				next_frontier.append(n)
		frontier = next_frontier
		depth += 1
	return out


## True when a wall light could be placed on `cell`: the cell is
## free floor and at least one cardinal neighbour is a wall to
## mount on. The facing the light takes is the direction of that
## wall — the tool facing when that side has a wall, else the
## first adjacent wall in N/E/S/W order — so the sprite always
## shows it mounted on a real wall.
func wall_light_valid_facings(cell: Vector2i) -> Array[int]:
	# WALL_LIGHT_AUTO_FACING: facings whose neighbour is a wall,
	# in N/E/S/W order. Placement auto-detects from this list and
	# rotate cycles within it, so a light never faces thin air.
	var dirs := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
	var out: Array[int] = []
	for i in range(4):
		# Decor reserves its wall tile: a light rendering on
		# that tile would overlap the poster/sign (Matt).
		# A wall with a pending conversion (window/door/vent order)
		# is not a mount either: the light would be destroyed when
		# the conversion lands (PAID_WALL_ATTACHMENT_GUARD).
		if get_tile(cell + dirs[i]) == Tile.WALL and not _decor_cells.has(cell + dirs[i]) and not has_blueprint(cell + dirs[i]):
			out.append(i)
	return out

func wall_light_has_wall(cell: Vector2i) -> bool:
	return not wall_light_valid_facings(cell).is_empty()

func wall_light_facing(cell: Vector2i, tool_facing: int) -> int:
	var valid := wall_light_valid_facings(cell)
	# The tool facing first: the player may have rotated it (X)
	# onto the wall they want; else first valid wall N/E/S/W.
	if valid.has(tool_facing):
		return tool_facing
	if not valid.is_empty():
		return valid[0]
	return tool_facing


## The absolute footprint cells of the machine anchored at `c`
## (the anchor plus its reserved tiles). The nav-solidity signals
## carry these cells, so agents refresh just the footprint when a
## machine is placed, removed, worn out or repaired.
func machine_footprint_cells(c: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var anchor := machine_anchor(c)
	if not _machines.has(anchor):
		return out
	for offset in machine_footprint(_machines[anchor], machine_facing(anchor)):
		out.append(anchor + offset)
	return out


## All cells that currently hold a machine (every footprint tile of
## a multi-tile machine). Use machine_anchors() when one cell per
## machine is wanted.
func machine_cells() -> Array:
	return _machines.keys()


## One cell per machine: the anchor of each machine.
func machine_anchors() -> Array:
	var out: Array = []
	for c in _machines.keys():
		if machine_anchor(c) == c:
			out.append(c)
	return out


# --- Blueprints (construction) -------------------------------------------

## Order a new tile or machine: record the intent and its cost, but
## change nothing yet. A staff member completes it later (see
## complete_blueprint). Returns false when the cell is out of bounds
## or already has a blueprint; the view validates the placement
## itself (right tile type, affordable) before calling this. A
## multi-tile machine blueprint also reserves its non-anchor
## footprint tiles, so nothing else can be ordered on them while
## the order waits. A finish blueprint (floor or wall variant) is
## the same mechanism with a variant instead of a tile or machine:
## the variant is applied to the tile that is already there when a
## staff member builds it, exactly like a door replaces the wall it
## was cut into.
func place_blueprint(c: Vector2i, tile: int, machine: int, cost: int, facing: int = Facing.EAST, variant := FloorVariant.NONE, wall_variant := WallVariant.NONE) -> bool:
	if not in_bounds(c) or has_blueprint(c):
		return false
	_blueprints[c] = {"tile": tile, "machine": machine, "cost": cost, "facing": facing, "variant": variant, "wall_variant": wall_variant}
	for offset in machine_footprint(machine, facing):
		var cell: Vector2i = c + offset
		if cell != c:
			_blueprint_footprint[cell] = c
	blueprints_changed.emit(blueprint_footprint_cells(c))
	return true


## True when `c` has a blueprint, or is a footprint tile of a
## pending multi-tile blueprint.
func has_blueprint(c: Vector2i) -> bool:
	return _blueprints.has(c) or _blueprint_footprint.has(c)


## The anchor cell of the blueprint covering `c` (itself when `c`
## holds the blueprint, the anchor when `c` is a footprint tile of
## a pending multi-tile blueprint), or NONE_CELL when there is no
## blueprint here. Erasing any tile of a pending multi-tile order
## cancels the whole order through this.
func blueprint_anchor_for(c: Vector2i) -> Vector2i:
	if _blueprints.has(c):
		return c
	var anchor: Vector2i = _blueprint_footprint.get(c, NONE_CELL)
	return anchor


## The blueprint at `c`, or {} when there is none.
func blueprint_at(c: Vector2i) -> Dictionary:
	return _blueprints.get(c, {})


## All cells that currently hold a blueprint.
func blueprint_cells() -> Array:
	return _blueprints.keys()


## The absolute footprint cells of the blueprint at `c` (the anchor
## plus its reserved tiles), honouring the orientation it was
## ordered with. The view draws the blueprint ghost from this, not
## from the current tool orientation — a vertical holovision ordered
## earlier stays vertical in the ghost even if the player rotated
## back since.
func blueprint_footprint_cells(c: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not _blueprints.has(c):
		return out
	var machine: int = int(_blueprints[c]["machine"])
	var facing: int = int(_blueprints[c].get("facing", default_facing(machine)))
	for offset in machine_footprint(machine, facing):
		out.append(c + offset)
	return out


## Cancel a blueprint without building it. Returns false when there
## is none. The view refunds the full cost on erase; the grid only
## drops the record. A multi-tile blueprint's reserved footprint
## tiles are released with it.
func remove_blueprint(c: Vector2i) -> bool:
	if not _blueprints.has(c):
		return false
	var cells := blueprint_footprint_cells(c)
	var machine: int = int(_blueprints[c]["machine"])
	var facing: int = int(_blueprints[c].get("facing", default_facing(machine)))
	_blueprints.erase(c)
	for offset in machine_footprint(machine, facing):
		_blueprint_footprint.erase(c + offset)
	blueprints_changed.emit(cells)
	return true


## Build the blueprint at `c`: apply the tile and/or machine, then
## drop the record. A machine blueprint only places the machine
## (the floor is already there); a tile blueprint sets the tile,
## which destroys any machine on it, exactly like set_tile. Returns
## false when there is no blueprint, or when the machine could not
## be placed (its floor was removed after the order was placed).
func complete_blueprint(c: Vector2i) -> bool:
	if not _blueprints.has(c):
		return false
	var bp: Dictionary = _blueprints[c]
	var cells := blueprint_footprint_cells(c)
	_blueprints.erase(c)
	var machine: int = bp["machine"]
	var facing: int = int(bp.get("facing", default_facing(machine)))
	for offset in machine_footprint(machine, facing):
		_blueprint_footprint.erase(c + offset)
	# Emitted before the tile/machine lands below: staff nav
	# refreshes once for the ghost going away and again for the
	# built thing (tiles_changed / machines_changed), so a suited
	# builder standing on the scaffolding is never left on a cell
	# the nav thinks is deep space.
	blueprints_changed.emit(cells)
	# A finish blueprint applies its variant to the tile that is
	# already there (a floor or a wall), and replaces whatever
	# finish was there. If the base tile is gone (the player erased
	# the floor or wall while the order was waiting), there is
	# nothing to finish, so it completes as a no-op and returns
	# false, like a machine whose floor was removed.
	var variant: int = int(bp.get("variant", FloorVariant.NONE))
	if variant != FloorVariant.NONE:
		if get_tile(c) != Tile.FLOOR:
			return false
		set_floor_variant(c, variant)
		return true
	var wall_variant: int = int(bp.get("wall_variant", WallVariant.NONE))
	if wall_variant == WallVariant.REINFORCED_WINDOW:
		# Converts an external wall or a plain window; if either
		# went away while the order waited, no-op like a finish.
		if get_tile(c) != Tile.WALL and get_tile(c) != Tile.WINDOW:
			return false
		set_tile(c, Tile.WINDOW)  # clears any old variant first
		set_wall_variant(c, wall_variant)
		return true
	if wall_variant != WallVariant.NONE:
		if get_tile(c) != Tile.WALL:
			return false
		set_wall_variant(c, wall_variant)
		return true
	if machine == Machine.COFFEE:
		return place_coffee(c)
	if machine == Machine.CANDLE:
		return place_candle(c)
	if machine == Machine.NUTS:
		return place_nuts(c)
	if machine == Machine.LAMP:
		# Surface may have been erased (or given coffee)
		# while the order waited; then it completes as a
		# no-op, like a wall light whose wall went away.
		return place_lamp(c)
	if machine == Machine.WALL_LIGHT:
		# Mounting wall may have been erased/decorated while
		# the order waited; then it completes as a no-op.
		if not wall_light_valid_facings(c).has(facing):
			return false
		return place_wall_light(c, facing)
	if machine != Machine.NONE:
		return place_machine(c, machine, facing)
	return set_tile(c, int(bp["tile"]))


# --- Wear and mess ---------------------------------------------------------

## One completed use of a guest facility. Returns true when this use
## wore the facility out (wear just reached its limit). Only
## mechanical/electronic machines wear (kitchens, vending, medical,
## entertainment electronics, drink fridges, fuel pump); furniture
## never wears, so add_wear on it returns false via the -1 limit. A kitchen wears per cook job,
## a vending machine per meal dispensed. Wear is keyed by the
## machine's anchor cell, so a multi-tile machine wears as one
## machine and one completed game wears it once, not once per player.
## Rising-chance wear (Matt, 2026-12-26): each completed use of a
## wearing machine rolls to break with probability
## (uses_since_repair - 1) / (2 * limit), capped at 1. The first
## use after a repair is always safe; a limit-3 machine then runs
## 17%, 33%, 50%... (expected life ~3.8 uses) and a limit-5
## machine 10%, 20%, 30%... (expected ~4.7), close to the old
## deterministic limits with real variance. Returns true when
## this use broke the machine. Exceptions: the trashcan's count
## is fill, deterministic at 10 prevented messes; life support /
## generator / reactor (limit 1) never wear from use, only from
## being smashed (break_machine); coffee never wears from use,
## only from refill (refill_coffee). Furniture never wears, so
## add_wear on it returns false via the -1 limit. Wear is keyed
## by anchor, so a multi-tile machine wears as one.
const WEAR_CHANCE_CAP := 1.0


static func wear_break_chance(uses_since_repair: int, limit: int) -> float:
	if limit <= 0 or uses_since_repair <= 1:
		return 0.0
	return minf(float(uses_since_repair - 1) / float(2 * limit), WEAR_CHANCE_CAP)


func add_wear(c: Vector2i) -> bool:
	var anchor := machine_anchor(c)
	var m := get_machine(anchor)
	var limit := wear_limit_for(m)
	if limit < 0 or m == Machine.COFFEE:
		return false
	if limit == 1:
		return false  # break-only machines never wear from use
	var was_worn := is_worn(anchor)
	_wear[anchor] = wear_of(anchor) + 1
	if m == Machine.TRASHCAN:
		if wear_of(anchor) >= limit and not was_worn:
			machines_changed.emit(machine_footprint_cells(anchor))
		return is_worn(anchor)
	if not was_worn and randf() < wear_break_chance(wear_of(anchor), limit):
		_broken[anchor] = true
		machines_changed.emit(machine_footprint_cells(anchor))
		return true
	return was_worn


## A raider smashed this machine: mark it broken, so is_worn is
## true and it is unusable until a staff member repairs it
## (repair clears the flag and the use count). Works for every
## machine with a wear limit, including life support and
## generators, whose limit is 1: they never wear from normal
## use, only from being broken. A coffee machine on the smashed
## tile breaks too. Returns false when there is no breakable
## machine here. Smashing any tile of a multi-tile machine
## breaks the whole machine.
func break_machine(c: Vector2i) -> bool:
	var broke := false
	if _coffee.has(c) and not bool(_coffee[c].get("broken", false)):
		_coffee[c]["broken"] = true
		broke = true
	var anchor := machine_anchor(c)
	var m := get_machine(anchor)
	var limit := wear_limit_for(m)
	if limit >= 0 and m != Machine.NONE:
		_broken[anchor] = true
		broke = true
		machines_changed.emit(machine_footprint_cells(anchor))
	elif broke:
		machines_changed.emit([c])
	return broke


func wear_of(c: Vector2i) -> int:
	return int(_wear.get(machine_anchor(c), 0))


## True when the machine at `c` is worn out / broken / full: a
## failed wear roll or a smash (_broken), or a trashcan filled
## to its limit. The use count alone no longer means worn.
func is_worn(c: Vector2i) -> bool:
	var anchor := machine_anchor(c)
	if _broken.has(anchor):
		return true
	if get_machine(anchor) == Machine.TRASHCAN:
		return wear_of(anchor) >= wear_limit_for(Machine.TRASHCAN)
	return false


## True for the passable floor pet items (Matt, 2026-12-27):
## cat bed, mousetrap and cat toy never block pathing, and a
## wander target may land on them.
static func is_floor_item(machine: int) -> bool:
	return machine == Machine.CAT_BED or machine == Machine.MOUSETRAP or machine == Machine.CAT_TOY


## Anchors of every placed machine of one type.
func machine_anchors_of_type(machine: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in machine_anchors():
		var cell: Vector2i = c
		if get_machine(cell) == machine:
			out.append(cell)
	return out


## True when the mousetrap at `c` is set (placed, not sprung).
func mousetrap_armed(c: Vector2i) -> bool:
	return get_machine(c) == Machine.MOUSETRAP and not is_worn(c)


## Spring the mousetrap at `c`: worn/broken until a staff repair
## job resets it. Returns false when no armed trap is there, so
## the second rat over a sprung trap is safe.
func spring_mousetrap(c: Vector2i) -> bool:
	if not mousetrap_armed(c):
		return false
	_broken[machine_anchor(c)] = true
	machines_changed.emit([machine_anchor(c)])
	return true


## True when a wall clock hangs on the south face of a wall
## bordering any of `cells` (a room's floor cells): the clock's
## anchor is the wall tile, the room is the floor south of it.
## One clock is enough — the job-speed bonus never stacks.
func clock_serves_cells(cells: Array) -> bool:
	var cell_set := {}
	for c in cells:
		cell_set[c] = true
	for anchor_v in _decor.keys():
		var anchor: Vector2i = anchor_v
		if int(_decor[anchor].get("kind", Decor.NONE)) != Decor.CLOCK:
			continue
		if cell_set.has(anchor + Vector2i(0, 1)):
			return true
	return false


## True when cell `c` blocks pathfinding: it holds a machine that
## is not worn out. A worn machine is broken down — agents step
## over and through it — so only working machines are solid.
## Exceptions never block (Matt, 2026-12-14): a wall light is
## wall-mounted, so the floor under it is free, and small seats
## (chair, elegant chair, barstool) can be stepped around/over.
## Big furniture stays solid: sofa and booth still block, even
## though is_chair counts them as seats for pinning. A seated
## agent's chair tile is routable by passers-by; tile reservations
## still stop two agents claiming the same stopping tile.
func blocks_path(c: Vector2i) -> bool:
	var machine := get_machine(c)
	if machine == Machine.NONE or machine == Machine.WALL_LIGHT \
			or machine == Machine.CHAIR \
			or machine == Machine.ELEGANT_CHAIR \
			or machine == Machine.BARSTOOL \
			or machine == Machine.CAT_BED \
			or machine == Machine.MOUSETRAP \
			or machine == Machine.CAT_TOY:
		return false
	return not is_worn(c)


## A staff repair resets the wear. Returns false if there was
## nothing to repair. Repairing any tile of a multi-tile machine
## repairs the whole machine. A broken coffee machine on the
## cell repairs first (its own job targets that cell; the table
## under it is furniture and never worn).
func repair(c: Vector2i) -> bool:
	if _coffee.has(c) and bool(_coffee[c].get("broken", false)):
		_coffee[c]["broken"] = false
		_coffee[c]["refills"] = 0
		machines_changed.emit([c])
		return true
	if not is_worn(c):
		return false
	var cells := machine_footprint_cells(c)
	_wear.erase(machine_anchor(c))
	_broken.erase(machine_anchor(c))
	machines_changed.emit(cells)
	return true


## All facilities that are currently worn out and need a repair
## job, plus broken coffee machines (keyed by their surface tile).
func worn_cells() -> Array:
	var out: Array = []
	for c in _broken.keys():
		out.append(c)
	for c in _wear.keys():
		if get_machine(c) == Machine.TRASHCAN and is_worn(c) and not out.has(c):
			out.append(c)
	for c in _coffee.keys():
		if bool(_coffee[c].get("broken", false)) and not out.has(c):
			out.append(c)
	return out



# --- Wall lights (shared-tile overlay, Matt, 2026-12-27) -------------
## A wall light does not occupy its floor tile: it mounts on
## the facing wall and renders offset into that wall tile, so
## another machine (any footprint covering the cell) can share
## the cell, and the light can be ordered onto a machine's
## cell. One light per cell. The facing wall tile is reserved
## against decor, and decor reserves it against lights.
## Nav/claims read the coexisting machine only; the light is
## passable and claims nothing. Power/inspector/service-hours
## read this overlay apart from the machine (power.gd keys it
## separately, like coffee).

func has_wall_light(c: Vector2i) -> bool:
	return _wall_lights.has(c)


func wall_light_cells() -> Array:
	return _wall_lights.keys()


func wall_light_facing_at(c: Vector2i) -> int:
	return int(_wall_lights.get(c, {}).get("facing", Facing.EAST))


func wall_light_wall_cell(c: Vector2i) -> Vector2i:
	var dirs := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
	return c + dirs[wall_light_facing_at(c)]


## True when a placed wall light renders on wall tile `c`
## (its facing neighbour), from any side.
func wall_light_renders_on(c: Vector2i) -> bool:
	for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var n: Vector2i = c + dir
		if _wall_lights.has(n) and wall_light_wall_cell(n) == c:
			return true
	return false


## PAID_WALL_ATTACHMENT_GUARD (Matt, 2026-12-31): true when a
## paid attachment lives on wall tile `c` — decor (poster/clock/
## bar sign, either tile of a sign), a wall light rendering on
## it, or (unless excluded) a polished finish. Converting the
## wall (window/door/vent/floor) destroys all three in set_tile
## with no refund, so the view blocks the conversion instead:
## erase the attachment first for its half refund. A vent keeps
## the polished finish, so vent conversion passes
## include_polished=false.
func has_paid_wall_attachment(c: Vector2i, include_polished: bool = true) -> bool:
	if _decor_cells.has(c):
		return true
	if wall_light_renders_on(c):
		return true
	return include_polished and get_wall_variant(c) == WallVariant.POLISHED


func wall_light_on(c: Vector2i) -> bool:
	return bool(_wall_lights.get(c, {}).get("on", false))


func wall_light_color(c: Vector2i) -> Color:
	return _wall_lights.get(c, {}).get("color", LIGHT_DEFAULT_COLOR)


func wall_light_intensity(c: Vector2i) -> float:
	return float(_wall_lights.get(c, {}).get("intensity", LIGHT_DEFAULT_INTENSITY))


func place_wall_light(c: Vector2i, facing: int) -> bool:
	if not in_bounds(c) or get_tile(c) != Tile.FLOOR or _wall_lights.has(c):
		return false
	var dirs := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
	if facing < 0 or facing > 3 or _decor_cells.has(c + dirs[facing]):
		return false
	_wall_lights[c] = {"facing": facing, "on": true, "color": LIGHT_DEFAULT_COLOR, "intensity": LIGHT_DEFAULT_INTENSITY}
	machines_changed.emit([c])
	return true


func remove_wall_light(c: Vector2i) -> bool:
	if not _wall_lights.has(c):
		return false
	_wall_lights.erase(c)
	machines_changed.emit([c])
	return true


func toggle_wall_light(c: Vector2i) -> void:
	if _wall_lights.has(c):
		_wall_lights[c]["on"] = not wall_light_on(c)
		machines_changed.emit([])


func set_wall_light_on(c: Vector2i, on: bool) -> void:
	if _wall_lights.has(c) and wall_light_on(c) != on:
		_wall_lights[c]["on"] = on
		machines_changed.emit([])


func set_wall_light_color(c: Vector2i, color: Color) -> void:
	if _wall_lights.has(c):
		_wall_lights[c]["color"] = Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0))


func set_wall_light_intensity(c: Vector2i, value: float) -> void:
	if _wall_lights.has(c):
		_wall_lights[c]["intensity"] = clampf(value, 0.0, 1.0)


## Light tiles for the wall-light overlay at `c`, apart from
## any lamp/machine sharing the cell.
func wall_light_tiles(c: Vector2i) -> Dictionary:
	var out := {}
	if not _wall_lights.has(c) or not wall_light_on(c):
		return out
	var intensity := wall_light_intensity(c)
	if intensity <= 0.0:
		return out
	var seen := {c: 0}
	var frontier: Array[Vector2i] = [c]
	var depth := 0
	while not frontier.is_empty() and depth <= LIGHT_RANGE:
		var next_frontier: Array[Vector2i] = []
		for cell in frontier:
			var d: int = seen[cell]
			out[cell] = intensity * (1.0 - float(d) / float(LIGHT_RANGE + 1))
			if d >= LIGHT_RANGE:
				continue
			for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n: Vector2i = cell + dir
				if seen.has(n) or not in_bounds(n) or not light_passes(n):
					continue
				seen[n] = d + 1
				next_frontier.append(n)
		frontier = next_frontier
		depth += 1
	return out

# --- Surface overlays (Matt, 2026-12-30) ----------------------------
## Things that sit ON a furniture segment, occupying it: today
## the coffee machine (table/bar) and the lamp (any furniture
## segment, is_lamp_surface). One overlay per segment, enforced
## by every place_* below. This registry is the single place a
## future overlay kind (candle, nuts, ...) registers: add its
## arm here and the stand rule, seat displacement and room
## counts follow with no further wiring.
## Marker: SURFACE_OVERLAY_STAND_COUNTS_ONLY_OVERLAY.

## The overlay machine occupying segment `c`, or Machine.NONE.
func surface_overlay_machine(c: Vector2i) -> int:
	if _coffee.has(c):
		return Machine.COFFEE
	if _lamps.has(c):
		return Machine.LAMP
	if _candles.has(c):
		return Machine.CANDLE
	if _nuts.has(c):
		return Machine.NUTS
	return Machine.NONE


func has_surface_overlay(c: Vector2i) -> bool:
	return surface_overlay_machine(c) != Machine.NONE


## The machine room identity counts at `c`: a 1x1 table/bar
## occupied by an overlay counts only as that overlay (the
## stand rule, is_stand_surface); every other tile counts as
## its own machine, with any overlay on a multi-tile surface
## or seat counted separately by the caller (room_map
## _machine_counts). Footprint/nav/solidity still read
## get_machine: the table under a lamp is still solid.
func counted_machine_at(c: Vector2i) -> int:
	var overlay := surface_overlay_machine(c)
	if overlay != Machine.NONE and is_stand_surface(get_machine(c)):
		return overlay
	return get_machine(c)


# --- Coffee machines (Matt, 2026-12-26) -------------------------------
## A coffee machine sits ON a table/bar tile, occupying that
## surface segment. It is an overlay, not the tile's machine:
## on a 1x1 table/bar the stand counts only as coffee (above);
## on a large/elegant table the table keeps its Dining identity
## and remaining seats. Coffee itself is category-neutral
## (absent from RoomMap's category/need maps, like hygiene),
## so it never breaks a room label. 3 cups per fill, free use
## and refill; wear rolls on refill only. Sprite state
## coffee_<uses>.png shows cups left.
const COFFEE_USES_PER_FILL := 3


func has_coffee(c: Vector2i) -> bool:
	return _coffee.has(c)


func coffee_cells() -> Array:
	return _coffee.keys()


func coffee_uses(c: Vector2i) -> int:
	if not _coffee.has(c):
		return 0
	return int(_coffee[c].get("uses", 0))


func coffee_on(c: Vector2i) -> bool:
	if not _coffee.has(c):
		return false
	return bool(_coffee[c].get("on", true))


func coffee_broken(c: Vector2i) -> bool:
	if not _coffee.has(c):
		return false
	return bool(_coffee[c].get("broken", false))


## Place a coffee machine on a table/bar tile. Fails when the tile
## holds no surface, already has coffee, or has a blueprint.
func place_coffee(c: Vector2i) -> bool:
	if not in_bounds(c) or has_surface_overlay(c) or has_blueprint(c):
		return false
	if not is_coffee_surface(get_machine(c)):
		return false
	_coffee[c] = {"uses": COFFEE_USES_PER_FILL, "refills": 0, "broken": false, "on": true}
	machines_changed.emit([c])
	return true


func remove_coffee(c: Vector2i) -> bool:
	if not _coffee.has(c):
		return false
	_coffee.erase(c)
	machines_changed.emit([c])
	return true


# --- Lamps (Matt, 2026-12-30) ---------------------------------------
## A lamp sits ON a furniture segment (is_lamp_surface),
## occupying that segment like a coffee machine on a table:
## on a 1x1 table/bar the stand counts only as the lamp
## (counted_machine_at), on any other segment the surface
## keeps its category and tier count and the lamp counts
## separately (room_map _machine_counts); a seat segment
## under a lamp is displaced. One overlay per segment.
## Marker: LAMP_ON_SURFACE.

func has_lamp(c: Vector2i) -> bool:
	return _lamps.has(c)


func lamp_cells() -> Array:
	return _lamps.keys()


func lamp_on(c: Vector2i) -> bool:
	if not _lamps.has(c):
		return false
	return bool(_lamps[c].get("on", true))


## Place a lamp on a furniture segment. Fails when the tile
## holds no lamp surface, already has an overlay (coffee or
## lamp), or has a blueprint.
func place_lamp(c: Vector2i) -> bool:
	if not in_bounds(c) or has_surface_overlay(c) or has_blueprint(c):
		return false
	if not is_lamp_surface(get_machine(c)):
		return false
	_lamps[c] = {"on": true}
	_light_color[c] = LIGHT_DEFAULT_COLOR
	_light_intensity[c] = LIGHT_DEFAULT_INTENSITY
	machines_changed.emit([c])
	return true


func remove_lamp(c: Vector2i) -> bool:
	if not _lamps.has(c):
		return false
	_lamps.erase(c)
	_light_color.erase(c)
	_light_intensity.erase(c)
	machines_changed.emit([c])
	return true


func toggle_lamp(c: Vector2i) -> void:
	if not _lamps.has(c):
		return
	_lamps[c]["on"] = not lamp_on(c)
	machines_changed.emit([])


## Set a lamp's on state outright (service-hours lights
## follow, main.gd). No-op when already in that state.
func set_lamp_on(c: Vector2i, on: bool) -> void:
	if not _lamps.has(c) or lamp_on(c) == on:
		return
	_lamps[c]["on"] = on
	machines_changed.emit([])


## Take one cup. Returns false when empty, broken or switched off.
func consume_coffee(c: Vector2i) -> bool:
	if not _coffee.has(c) or coffee_broken(c) or not coffee_on(c):
		return false
	if coffee_uses(c) <= 0:
		return false
	_coffee[c]["uses"] = coffee_uses(c) - 1
	machines_changed.emit([])
	return true


## Refill to full cups and roll wear (limit-5 curve, first refill
## after repair safe). Returns true when this refill broke it:
## then it needs repair, and another refill after that.
func refill_coffee(c: Vector2i) -> bool:
	if not _coffee.has(c) or coffee_broken(c):
		return false
	_coffee[c]["uses"] = COFFEE_USES_PER_FILL
	_coffee[c]["refills"] = int(_coffee[c].get("refills", 0)) + 1
	var broke: bool = randf() < wear_break_chance(int(_coffee[c]["refills"]), wear_limit_for(Machine.COFFEE))
	if broke:
		_coffee[c]["broken"] = true
	machines_changed.emit([c] if broke else [])
	return broke


# --- Candles and nut bowls (Matt, 2026-12-30) -----------------------
## Tabletop overlays. One overlay per segment; category-neutral
## (absent from RoomMap category/need/service maps), so neither
## breaks a room label and nuts never opens hunger arrivals or a
## Food service bar. The buff spreads across the connected
## same-type surface (orthogonal adjacency), one buff per
## connected surface however many candles/bowls it carries.
## Marker: TABLETOP_CANDLE_NUTS.

const NUTS_SERVINGS_PER_FILL := 5
const CANDLE_LIGHT_RANGE := 3
const CANDLE_LIGHT_INTENSITY := 0.45
const CANDLE_LIGHT_COLOR := Color(1.0, 0.62, 0.28)


func has_candle(c: Vector2i) -> bool:
	return _candles.has(c)


func candle_cells() -> Array:
	return _candles.keys()


func place_candle(c: Vector2i) -> bool:
	if not in_bounds(c) or has_surface_overlay(c) or has_blueprint(c):
		return false
	if not is_candle_surface(get_machine(c)):
		return false
	_candles[c] = true
	machines_changed.emit([c])
	return true


func remove_candle(c: Vector2i) -> bool:
	if not _candles.has(c):
		return false
	_candles.erase(c)
	machines_changed.emit([c])
	return true


func has_nuts(c: Vector2i) -> bool:
	return _nuts.has(c)


func nuts_cells() -> Array:
	return _nuts.keys()


func nuts_uses(c: Vector2i) -> int:
	if not _nuts.has(c):
		return 0
	return int(_nuts[c].get("uses", 0))


func place_nuts(c: Vector2i) -> bool:
	if not in_bounds(c) or has_surface_overlay(c) or has_blueprint(c):
		return false
	if not is_nuts_surface(get_machine(c)):
		return false
	_nuts[c] = {"uses": NUTS_SERVINGS_PER_FILL}
	machines_changed.emit([c])
	return true


func remove_nuts(c: Vector2i) -> bool:
	if not _nuts.has(c):
		return false
	_nuts.erase(c)
	machines_changed.emit([c])
	return true


func refill_nuts(c: Vector2i) -> bool:
	if not _nuts.has(c) or nuts_uses(c) > 0:
		return false
	_nuts[c]["uses"] = NUTS_SERVINGS_PER_FILL
	machines_changed.emit([])
	return true


## Cells of the connected same-type surface containing `c`
## (orthogonal adjacency; a multi-tile table's footprint is one
## piece, adjacent basic tables/bar segments join). Empty when
## `c` holds no table/bar surface.
func connected_surface_cells(c: Vector2i) -> Array[Vector2i]:
	var machine := get_machine(c)
	var out: Array[Vector2i] = []
	if not is_coffee_surface(machine):
		return out
	var seen := {c: true}
	var frontier: Array[Vector2i] = [c]
	while not frontier.is_empty():
		var cell: Vector2i = frontier.pop_back()
		out.append(cell)
		for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var n: Vector2i = cell + d
			if seen.has(n) or not in_bounds(n) or get_machine(n) != machine:
				continue
			seen[n] = true
			frontier.append(n)
	return out


## True when any segment of the connected surface at `c`
## carries a candle: the one-buff-per-surface test.
func candle_serves_surface(c: Vector2i) -> bool:
	for cell in connected_surface_cells(c):
		if _candles.has(cell):
			return true
	return false


## Take one nut serving from any bowl on the connected bar
## surface at `c`. One serving per drink however many bowls.
func consume_nuts_on_surface(c: Vector2i) -> bool:
	for cell in connected_surface_cells(c):
		if _nuts.has(cell) and nuts_uses(cell) > 0:
			_nuts[cell]["uses"] = nuts_uses(cell) - 1
			machines_changed.emit([])
			return true
	return false


## Warm candle glow tiles (tile -> brightness), same shape as
## barsign_light_tiles: a small BFS from the candle segment
## through light-passing tiles. Glow only — station_view keeps
## it out of fixture brightness, so it never clears the
## dark-room malus by itself.
func candle_light_tiles(c: Vector2i) -> Dictionary:
	var out := {}
	if not _candles.has(c):
		return out
	var seen := {c: 0}
	var frontier: Array[Vector2i] = [c]
	while not frontier.is_empty():
		var next_frontier: Array[Vector2i] = []
		for cell in frontier:
			var d: int = seen[cell]
			out[cell] = CANDLE_LIGHT_INTENSITY * (1.0 - float(d) / float(CANDLE_LIGHT_RANGE + 1))
			if d >= CANDLE_LIGHT_RANGE:
				continue
			for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n: Vector2i = cell + dir
				if seen.has(n) or not in_bounds(n) or not light_passes(n):
					continue
				seen[n] = d + 1
				next_frontier.append(n)
		frontier = next_frontier
	return out


# --- Wall decor (Matt, 2026-12-27) -----------------------------------
## South face only: every covered tile must be a WALL with FLOOR
## immediately south of it, so the sprite hangs on the face the
## room south of the wall actually sees. A poster covers one
## tile, a bar sign two (anchor = left tile). Free and instant
## for now (placement testing); no blueprint, no licence.

func decor_anchor_for(c: Vector2i) -> Vector2i:
	return _decor_cells.get(c, Vector2i(-1, -1))


func has_decor(c: Vector2i) -> bool:
	return _decor_cells.has(c)


func decor_at(anchor: Vector2i) -> Dictionary:
	return _decor.get(anchor, {})


func decor_anchors() -> Array:
	return _decor.keys()


## True when the decor anchored at `anchor` is a bar sign
## (the neon light source; posters emit nothing).
func is_barsign(anchor: Vector2i) -> bool:
	return int(_decor.get(anchor, {}).get("kind", Decor.NONE)) == Decor.BARSIGN


## Neon colour of the bar sign anchored at `anchor`, by its
## variant (BARSIGN_LIGHT_COLORS). TRANSPARENT when the anchor
## holds no sign.
func barsign_light_color(anchor: Vector2i) -> Color:
	if not is_barsign(anchor):
		return Color.TRANSPARENT
	var variant: int = int(_decor[anchor].get("variant", 0))
	return BARSIGN_LIGHT_COLORS[variant % BARSIGN_LIGHT_COLORS.size()]


## The tiles one bar sign's neon reaches, same shape as
## light_tiles / emission_tiles (tile -> brightness) so the
## view's lightmap cache treats it as a light source. The
## sign hangs on the wall's south face, so the BFS seeds on
## the floor cells immediately south of both covered tiles
## at depth 0 — seeding the wall tiles themselves would leak
## straight through the wall into the room behind. From the
## seeds it walks light_passes tiles (floor, windows, space,
## open doors) out to BARSIGN_LIGHT_RANGE, fading like the
## other sources; it can still spill around a corner or
## through an open door legitimately. The wall tiles borrow
## the south floor's texel in the composite, so the sign's
## own wall glows its colour. Returns empty when the anchor
## holds no sign.
func barsign_light_tiles(anchor: Vector2i) -> Dictionary:
	var out := {}
	if not is_barsign(anchor):
		return out
	var width: int = int(_decor[anchor].get("width", 2))
	var seen := {}
	var frontier: Array[Vector2i] = []
	for i in width:
		var seed := anchor + Vector2i(i, 1)
		if in_bounds(seed) and light_passes(seed) and not seen.has(seed):
			seen[seed] = 0
			frontier.append(seed)
	var depth := 0
	while not frontier.is_empty() and depth <= BARSIGN_LIGHT_RANGE:
		var next_frontier: Array[Vector2i] = []
		for cell in frontier:
			var d: int = seen[cell]
			out[cell] = BARSIGN_LIGHT_INTENSITY * (1.0 - float(d) / float(BARSIGN_LIGHT_RANGE + 1))
			if d >= BARSIGN_LIGHT_RANGE:
				continue
			for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n: Vector2i = cell + dir
				if seen.has(n):
					continue
				if not in_bounds(n):
					continue
				if not light_passes(n):
					continue
				seen[n] = d + 1
				next_frontier.append(n)
		frontier = next_frontier
		depth += 1
	return out


## True when decor of `width` tiles could mount at `anchor`:
## all covered tiles are walls with floor to their south, free
## of other decor and blueprints.
func can_place_decor(anchor: Vector2i, width: int) -> bool:
	for i in width:
		var c := anchor + Vector2i(i, 0)
		if not in_bounds(c) or get_tile(c) != Tile.WALL:
			return false
		if get_tile(c + Vector2i(0, 1)) != Tile.FLOOR:
			return false
		if _decor_cells.has(c) or has_blueprint(c):
			return false
		if wall_light_renders_on(c):
			return false
	return true


func place_decor(anchor: Vector2i, kind: int, variant: int, width: int) -> bool:
	if not can_place_decor(anchor, width):
		return false
	_decor[anchor] = {"kind": kind, "variant": variant, "width": width}
	var cells: Array = []
	for i in width:
		var c := anchor + Vector2i(i, 0)
		_decor_cells[c] = anchor
		cells.append(c)
	machines_changed.emit(cells)
	return true


func _remove_decor(anchor: Vector2i) -> void:
	if not _decor.has(anchor):
		return
	var width: int = int(_decor[anchor].get("width", 1))
	for i in width:
		_decor_cells.erase(anchor + Vector2i(i, 0))
	_decor.erase(anchor)


## Remove the decor covering `c` (either tile of a sign).
func remove_decor(c: Vector2i) -> bool:
	if not _decor_cells.has(c):
		return false
	var anchor: Vector2i = _decor_cells[c]
	var width: int = int(_decor.get(anchor, {}).get("width", 1))
	_remove_decor(anchor)
	var cells: Array = []
	for i in width:
		cells.append(anchor + Vector2i(i, 0))
	machines_changed.emit(cells)
	return true


func add_mess(c: Vector2i, kind: int = MessKind.FLOOR, display: Vector2i = Vector2i(-9999, -9999)) -> void:
	if kind == MessKind.FLOOR:
		if get_tile(c) == Tile.FLOOR and get_machine(c) == Machine.NONE:
			_mess[c] = {"kind": kind, "display": c}
			mess_changed.emit()
	else:
		var anchor := machine_anchor(c)
		if _machines.has(anchor) and not _mess.has(anchor):
			_mess[anchor] = {"kind": kind, "display": display if display != Vector2i(-9999, -9999) else anchor}
			mess_changed.emit()


func has_mess(c: Vector2i) -> bool:
	return _mess.has(c)


func mess_kind(c: Vector2i) -> int:
	var entry: Dictionary = _mess.get(c, {})
	return int(entry.get("kind", -1))


func mess_display_cell(c: Vector2i) -> Vector2i:
	var entry: Dictionary = _mess.get(c, {})
	var display: Vector2i = entry.get("display", c)
	return display


## Surface mess blocks reuse of the whole table/bar (Matt,
## 2026-12-26): every seat of that machine, until cleaned.
func has_surface_mess(c: Vector2i) -> bool:
	var anchor := machine_anchor(c)
	return _mess.has(anchor) and mess_kind(anchor) != MessKind.FLOOR


## Food/drink serving icons (Matt, 2026-12-26): one per consuming
## agent, on the surface tile nearest their seat, cleared when
## the use ends. Redraw rides mess_changed.
func add_serving(agent_id_value: int, kind: String, variant: int, anchor: Vector2i, display: Vector2i, seat: Vector2i) -> void:
	remove_serving(agent_id_value)
	_servings.append({"agent_id": agent_id_value, "kind": kind, "variant": variant, "anchor": anchor, "display": display, "seat": seat})
	mess_changed.emit()


func remove_serving(agent_id_value: int) -> void:
	for i in range(_servings.size() - 1, -1, -1):
		if int(_servings[i]["agent_id"]) == agent_id_value:
			_servings.remove_at(i)
			mess_changed.emit()


func clear_servings_at(anchor: Vector2i) -> void:
	for i in range(_servings.size() - 1, -1, -1):
		if _servings[i]["anchor"] == anchor:
			_servings.remove_at(i)
			mess_changed.emit()


func servings() -> Array:
	return _servings


func remove_mess(c: Vector2i) -> bool:
	if not _mess.has(c):
		return false
	_mess.erase(c)
	mess_changed.emit()
	return true


## All mess cells that currently need a cleaning job (floor tiles and surface anchors).
func mess_cells() -> Array:
	return _mess.keys()


# --- Queries for later systems -------------------------------------------

## Can an agent stand here? (Zone and suit rules will layer on top of this.)
## A staff door is walkable as a tile: guests are kept out by their
## own pathfinding (_is_guest_walkable), not by this.
func is_walkable(c: Vector2i) -> bool:
	var t := get_tile(c)
	return t == Tile.FLOOR or t == Tile.DOOR or t == Tile.STAFF_DOOR


## Does this tile stop air? (Closed doors and walls, and windows:
## a window is a wall with glass in it, so it seals like a wall.
## A closed vent seals like a closed door; an open vent does not.)
func seals_air(c: Vector2i) -> bool:
	var t := get_tile(c)
	return t == Tile.WALL or t == Tile.WINDOW or ((t == Tile.DOOR or t == Tile.STAFF_DOOR or t == Tile.VENT) and not is_door_open(c))


# --- EVA space queries (step 2, Matt ratified 2026-12-15) -------------------
## Pure grid predicates for suited-staff pathing (Staff layers the
## suit rule on top) and for step 3's external-job classification.
## They read tiles and blueprints only — no rooms, no air — so the
## border ring is a property of the hull shape, not of labelling.

## True when `c` is a space tile a suited staff member can stand
## on because it borders the station: any of the eight neighbouring
## cells is station structure (a non-space tile) or a blueprint
## (scaffolding counts as structure, so the ring steps out around
## an ordered platform). Eight neighbours, not four: with
## orthogonal adjacency only, the ring is disconnected at every
## convex corner — the space tiles above and beside a corner wall
## touch only diagonally through the corner tile, which would not
## be in the ring, so nobody could ever walk around a corner of
## the hull. The corner tile itself borders the wall diagonally,
## so it is in the ring and the ring is one connected loop around
## each hull component. A courtyard's ring is its own component,
## separate from the outer ring, exactly as the proposal's
## O-shaped-station case needs. Deep space (no structure or
## blueprint within one tile) is never border ring: suited staff
## hug the hull, they do not drift.
func is_border_ring(c: Vector2i) -> bool:
	if get_tile(c) != Tile.SPACE:
		return false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var n := c + Vector2i(dx, dy)
			if not in_bounds(n):
				continue
			if get_tile(n) != Tile.SPACE or has_blueprint(n):
				return true
	return false


## True when `c` is scaffolding: a blueprint ordered on a space
## tile (a floor or wall ghost out in space). Suited staff can
## stand on and traverse scaffolding, which is what stops the
## external build queue soft-locking when a wall is ordered before
## the floors beyond it (proposal, build-queue layer 1). A
## blueprint on a floor or wall tile is NOT scaffolding: it needs
## no special rule, because a blueprint never blocks walking — a
## machine or wall ghost on a platform sits on floor that is
## already walkable suited and unsuited alike (the builder still
## stands beside the site to build it, never on it), and a door
## ghost in an interior wall stays solid because the wall tile is.
## Step 3's classification must not assume scaffolding traversal
## anywhere but space tiles.
func is_scaffold(c: Vector2i) -> bool:
	return get_tile(c) == Tile.SPACE and has_blueprint(c)


## True when `c` is a staff door with open space orthogonally
## beside it: the EVA door (Matt: no separate EVA door tile, the
## external staff door is the door). Only suited staff may pass
## one — unsuited staff treat it as solid (the safety interlock),
## and guests already treat every staff door as solid. Orthogonal
## space is the test, matching RoomMap's exterior-door links: a
## staff door between two rooms, or beside a wall or floor tile,
## is an interior door and unsuited staff pass it as before. A
## regular DOOR with space beside it is not this: unsuited staff
## still walk out of a docking airlock to leave, as they always
## have.
func is_external_staff_door(c: Vector2i) -> bool:
	if get_tile(c) != Tile.STAFF_DOOR:
		return false
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var n: Vector2i = c + d
		if in_bounds(n) and get_tile(n) == Tile.SPACE:
			return true
	return false


## Staff walkability as if the member's suit state were `suited`
## (EVA steps 2-3): the usual staff set (floor, doors, staff
## doors, minus working machines — air ignored, light suit),
## with the external-staff-door interlock unsuited, plus —
## suited only — the border ring and scaffolding in space. Deep
## space is solid even suited. This is the one definition both
## Staff nav (Staff._staff_walkable delegates here) and Main's
## external-job classification read, so the network Main thinks
## a builder can stand on is the network the builder paths on.
func is_staff_walkable(c: Vector2i, suited: bool) -> bool:
	if is_external_staff_door(c):
		return suited
	if is_walkable(c):
		return not blocks_path(c)
	if suited and get_tile(c) == Tile.SPACE:
		return is_border_ring(c) or is_scaffold(c)
	return false
