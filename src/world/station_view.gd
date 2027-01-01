class_name StationView
extends Node2D
## Draws the StationGrid and turns mouse/keyboard input into build actions.

signal tool_changed(tool: int)
## Emitted when a build fails for money reasons, so Main can show it
## in the HUD. Successful builds need no signal: Main refreshes the
## HUD a few times a second, so the credit total updates by itself.
signal build_note(text: String)
## Emitted when the player left-clicks with no tool selected:
## Main finds the agent on that cell (if any) and opens the
## inspector, toggles a machine or door there, or closes the
## inspector when the cell is empty.
signal agent_clicked(cell: Vector2i)
signal agent_double_clicked(cell: Vector2i)
## Emitted when [R] cycles the overlay, so Main can close
## the room-hours panel when the view leaves ROOMS (the
## panel only lives in the rooms overlay).
signal overlay_changed(mode: int)

const TILE_SIZE := 32

enum Tool { FLOOR, WALL, DOOR, LIFE_SUPPORT, BED, BASIC_TABLE, STAFF_DOOR, GENERATOR, KITCHEN, VENDING, WINDOW, MEDICAL_BED, MEDICAL_VENDING, VENT, HOLOVISION, SABACC, HOLO_CHESS, TELESCOPE, CHAIR, REACTOR, PLANT, CREW_BUNK, REC_CONSOLE, TOILET, SHOWER, NIGHTSTAND, LAMP, ROOM_PHONE, DRESSER, DOUBLE_BED, GOURMET_KITCHEN, ELEGANT_CHAIR, ELEGANT_TABLE, SOFA, FERN, FOUNTAIN, BAR, BEER_FRIDGE, BARSTOOL, WINE_RACK, LIQUOR_SHELF, JUKEBOX, CHECKERED_FLOOR, CARPETED_FLOOR, CASINO_FLOOR, LAMINATED_FLOOR, REINFORCED_FLOOR, POLISHED_WALL, LARGE_TABLE, BOOTH, REFRIGERATOR, LIFE_SUPPORT_MK_II, WALL_LIGHT, NONE, SUIT_RACK, FUEL_PUMP, FUEL_TANK, LARGE_FUEL_TANK, VERY_LARGE_FUEL_TANK, TRASHCAN, COFFEE, POSTER, BARSIGN, CLOCK, CAT_BED, MOUSETRAP, CAT_TOY, CRYOPOD, CANDLE, NUTS, REINFORCED_WINDOW }  # REINFORCED_WINDOW appended last (Matt, 2026-12-31)  # The generic ENTERTAINMENT tool was retired by the entertainment rework (2026-11-22) and its enum slot removed, so the tools after it shifted down by one; the four new entertainment tools are appended last, then chair, reactor, plant, crew bunk, rec console, the 2026-12-03 items batch (toilet, shower, nightstand, lamp, room phone, dresser, double bed, gourmet kitchen, elegant chair, elegant table, sofa, fern, fountain, bar, beer fridge, barstool, wine rack, liquor shelf, jukebox, then the five floor-variant paints and the polished-wall finish), then the 2026-12-04 Dining II / Basics III batch (large table, booth, refrigerator, life support Mk II). Only the four basic tools have hotkeys (Matt, 2026-12-09): 1 floor, 2 wall, 3 door, 4 staff door; every other machine is a menu button only. The spacesuit rack tool (EVA step 1, Matt 2026-12-15) is appended after NONE so no existing tool value shifts. NONE was appended last at its introduction: no tool selected — the neutral state the game starts in and the one right-click drops back to. It has no fixture, no cost and no footprint. The old Erase and Select tools are gone (erasing is a right-click gesture, inspecting is a left click with no tool).

## Build prices, in credits. Starting credits (150, see main.gd) are
## set so the first fixtures fit: the starter station already has
## life support and a generator, so a bed (25cr) and a dining table
## (20cr) leave plenty for the next fixture. Facilities pay for
## themselves in 1-2 uses (bed 25cr vs 60cr a night, dining 20cr vs
## 15cr a use), so the loop is earn, build, earn more. Erasing
## refunds half of what the thing cost.
const TILE_COST := {
	StationGrid.Tile.FLOOR: 1,
	StationGrid.Tile.WALL: 2,
	StationGrid.Tile.DOOR: 5,
	StationGrid.Tile.STAFF_DOOR: 5,
	StationGrid.Tile.WINDOW: 4,  # a window tile is worth a wall (2cr) plus the glass (2cr); this is only the erase-refund value, the conversion itself charges WINDOW_COST
	StationGrid.Tile.VENT: 4,  # a vent tile is worth a wall (2cr) plus the grille (2cr); erasing a vent keeps the wall and refunds half the grille only (see _erase), the conversion itself charges VENT_COST
}
const MACHINE_COST := {
	StationGrid.Machine.LIFE_SUPPORT: 30,
	StationGrid.Machine.BED: 25,
	StationGrid.Machine.BASIC_TABLE: 20,
	StationGrid.Machine.GENERATOR: 40,
	StationGrid.Machine.KITCHEN: 30,
	StationGrid.Machine.VENDING: 15,
	StationGrid.Machine.MEDICAL_BED: 30,
	StationGrid.Machine.MEDICAL_VENDING: 20,
	StationGrid.Machine.HOLOVISION: 35,
	StationGrid.Machine.SABACC: 30,
	StationGrid.Machine.HOLO_CHESS: 15,
	StationGrid.Machine.TELESCOPE: 10,
	StationGrid.Machine.CHAIR: 5,
	StationGrid.Machine.REACTOR: 150,
	StationGrid.Machine.PLANT: 5,
	StationGrid.Machine.CREW_BUNK: 10,
	StationGrid.Machine.REC_CONSOLE: 15,
	StationGrid.Machine.TOILET: 15,
	StationGrid.Machine.SHOWER: 20,
	StationGrid.Machine.NIGHTSTAND: 10,
	StationGrid.Machine.LAMP: 10,
	StationGrid.Machine.ROOM_PHONE: 15,
	StationGrid.Machine.DRESSER: 20,
	StationGrid.Machine.DOUBLE_BED: 40,
	StationGrid.Machine.GOURMET_KITCHEN: 60,
	StationGrid.Machine.ELEGANT_CHAIR: 40,
	StationGrid.Machine.ELEGANT_TABLE: 75,
	StationGrid.Machine.SOFA: 20,
	StationGrid.Machine.FERN: 15,
	StationGrid.Machine.FOUNTAIN: 40,
	StationGrid.Machine.BAR: 30,
	StationGrid.Machine.BEER_FRIDGE: 20,
	StationGrid.Machine.BARSTOOL: 15,
	StationGrid.Machine.WINE_RACK: 40,
	StationGrid.Machine.LIQUOR_SHELF: 60,
	StationGrid.Machine.JUKEBOX: 40,
	StationGrid.Machine.LARGE_TABLE: 40,
	StationGrid.Machine.BOOTH: 15,
	StationGrid.Machine.REFRIGERATOR: 40,
	StationGrid.Machine.LIFE_SUPPORT_MK_II: 60,
	StationGrid.Machine.WALL_LIGHT: 10,  # a small fixture, like a lamp (Skipper's pick)
	StationGrid.Machine.SUIT_RACK: 20,  # EVA step 1 (Matt 2026-12-15): cheap in Basics I, so the expansion gate is layout thought, not credits; 20cr matches a dining table / beer fridge
	StationGrid.Machine.FUEL_PUMP: 20,  # sheet Tier List Fuel I
	StationGrid.Machine.FUEL_TANK: 40,  # Matt approved 2026-12-15 (sheet build cost blank)
	StationGrid.Machine.LARGE_FUEL_TANK: 80,
	StationGrid.Machine.VERY_LARGE_FUEL_TANK: 120,
	StationGrid.Machine.TRASHCAN: 10,  # Matt, 2026-12-16
	StationGrid.Machine.COFFEE: 15,  # Skipper pick 2026-12-26: like vending/holo-chess/rec console; free to use and refill
	StationGrid.Machine.CAT_BED: 10,  # Basics III (Matt schedule, 2026-12-31)
	StationGrid.Machine.MOUSETRAP: 5,  # Basics IV (Matt schedule, 2026-12-31)
	StationGrid.Machine.CAT_TOY: 5,  # Basics III (Matt schedule, 2026-12-31)
	StationGrid.Machine.CRYOPOD: 150,  # CRYOPOD build cost (Matt ratified proposal, 2026-12-27), Medical II
	StationGrid.Machine.CANDLE: 5,  # tabletop candle, Dining III (Matt, 2026-12-31)
	StationGrid.Machine.NUTS: 5,  # bar-top nut bowl, Liquor II (Matt, 2027-01-01)
}
const POSTER_COST := 5  # DECOR_PRICED (Matt, 2026-12-31): poster Basics III
const BARSIGN_COST := 15  # bar sign Liquor II (Matt, 2026-12-31)
const CLOCK_COST := 15  # wall clock Basics IV (Matt, 2026-12-31)
const WINDOW_COST := 2  # Basics II (Matt, 2026-12-31)
const REINFORCED_WINDOW_COST := 5  # Skipper pick (Matt to ratify): converting a wall/plain window, Basics V  # converting an existing external wall into a window (the wall itself cost 2cr to build)
const VENT_COST := 2  # converting an existing wall into a vent (the wall itself cost 2cr to build)
## A floor variant is a finish on a floor tile that is already
## there: the floor itself cost 1cr to build, and the finish costs
## 1cr on top, so a finished floor totals 2cr. The finish is
## ordered as a blueprint and a staff member builds it, exactly
## like a door is cut into a wall. A polished wall is a finish on
## an existing wall: 3cr, and it never builds the wall itself.
const FLOOR_VARIANT_COST := {
	Tool.CHECKERED_FLOOR: 1,
	Tool.CARPETED_FLOOR: 1,
	Tool.CASINO_FLOOR: 1,
	Tool.LAMINATED_FLOOR: 1,
	Tool.REINFORCED_FLOOR: 1,
}
const POLISHED_WALL_COST := 3
const REFUND_FRACTION := 0.5

## Which fixture each placement tool puts down.
const TOOL_FIXTURE := {
	Tool.LIFE_SUPPORT: StationGrid.Machine.LIFE_SUPPORT,
	Tool.BED: StationGrid.Machine.BED,
	Tool.BASIC_TABLE: StationGrid.Machine.BASIC_TABLE,
	Tool.GENERATOR: StationGrid.Machine.GENERATOR,
	Tool.KITCHEN: StationGrid.Machine.KITCHEN,
	Tool.VENDING: StationGrid.Machine.VENDING,
	Tool.MEDICAL_BED: StationGrid.Machine.MEDICAL_BED,
	Tool.MEDICAL_VENDING: StationGrid.Machine.MEDICAL_VENDING,
	Tool.HOLOVISION: StationGrid.Machine.HOLOVISION,
	Tool.SABACC: StationGrid.Machine.SABACC,
	Tool.HOLO_CHESS: StationGrid.Machine.HOLO_CHESS,
	Tool.TELESCOPE: StationGrid.Machine.TELESCOPE,
	Tool.CHAIR: StationGrid.Machine.CHAIR,
	Tool.REACTOR: StationGrid.Machine.REACTOR,
	Tool.PLANT: StationGrid.Machine.PLANT,
	Tool.CREW_BUNK: StationGrid.Machine.CREW_BUNK,
	Tool.REC_CONSOLE: StationGrid.Machine.REC_CONSOLE,
	Tool.TOILET: StationGrid.Machine.TOILET,
	Tool.SHOWER: StationGrid.Machine.SHOWER,
	Tool.NIGHTSTAND: StationGrid.Machine.NIGHTSTAND,
	Tool.LAMP: StationGrid.Machine.LAMP,
	Tool.ROOM_PHONE: StationGrid.Machine.ROOM_PHONE,
	Tool.DRESSER: StationGrid.Machine.DRESSER,
	Tool.DOUBLE_BED: StationGrid.Machine.DOUBLE_BED,
	Tool.GOURMET_KITCHEN: StationGrid.Machine.GOURMET_KITCHEN,
	Tool.ELEGANT_CHAIR: StationGrid.Machine.ELEGANT_CHAIR,
	Tool.ELEGANT_TABLE: StationGrid.Machine.ELEGANT_TABLE,
	Tool.SOFA: StationGrid.Machine.SOFA,
	Tool.FERN: StationGrid.Machine.FERN,
	Tool.FOUNTAIN: StationGrid.Machine.FOUNTAIN,
	Tool.BAR: StationGrid.Machine.BAR,
	Tool.BEER_FRIDGE: StationGrid.Machine.BEER_FRIDGE,
	Tool.BARSTOOL: StationGrid.Machine.BARSTOOL,
	Tool.WINE_RACK: StationGrid.Machine.WINE_RACK,
	Tool.LIQUOR_SHELF: StationGrid.Machine.LIQUOR_SHELF,
	Tool.JUKEBOX: StationGrid.Machine.JUKEBOX,
	Tool.LARGE_TABLE: StationGrid.Machine.LARGE_TABLE,
	Tool.BOOTH: StationGrid.Machine.BOOTH,
	Tool.REFRIGERATOR: StationGrid.Machine.REFRIGERATOR,
	Tool.LIFE_SUPPORT_MK_II: StationGrid.Machine.LIFE_SUPPORT_MK_II,
	Tool.WALL_LIGHT: StationGrid.Machine.WALL_LIGHT,
	Tool.SUIT_RACK: StationGrid.Machine.SUIT_RACK,
	Tool.FUEL_PUMP: StationGrid.Machine.FUEL_PUMP,
	Tool.FUEL_TANK: StationGrid.Machine.FUEL_TANK,
	Tool.LARGE_FUEL_TANK: StationGrid.Machine.LARGE_FUEL_TANK,
	Tool.VERY_LARGE_FUEL_TANK: StationGrid.Machine.VERY_LARGE_FUEL_TANK,
	Tool.TRASHCAN: StationGrid.Machine.TRASHCAN,
	Tool.COFFEE: StationGrid.Machine.COFFEE,
	Tool.CAT_BED: StationGrid.Machine.CAT_BED,
	Tool.MOUSETRAP: StationGrid.Machine.MOUSETRAP,
	Tool.CAT_TOY: StationGrid.Machine.CAT_TOY,
	Tool.CRYOPOD: StationGrid.Machine.CRYOPOD,
	Tool.CANDLE: StationGrid.Machine.CANDLE,
	Tool.NUTS: StationGrid.Machine.NUTS,
}
## Which floor variant each paint tool applies. The variant tools
## are NOT in TOOL_FIXTURE: they are tile tools, not machines.
const TOOL_FLOOR_VARIANT := {
	Tool.CHECKERED_FLOOR: StationGrid.FloorVariant.CHECKERED,
	Tool.CARPETED_FLOOR: StationGrid.FloorVariant.CARPETED,
	Tool.CASINO_FLOOR: StationGrid.FloorVariant.CASINO,
	Tool.LAMINATED_FLOOR: StationGrid.FloorVariant.LAMINATED,
	Tool.REINFORCED_FLOOR: StationGrid.FloorVariant.REINFORCED,
}
## Placeholder look for each fixture: a colored square with a short label.
const FIXTURE_LOOK := {
	StationGrid.Machine.LIFE_SUPPORT: {"label": "O2", "color": Color("a3be8c")},
	StationGrid.Machine.BED: {"label": "BED", "color": Color("81a1c1")},
	StationGrid.Machine.BASIC_TABLE: {"label": "EAT", "color": Color("d08770")},
	StationGrid.Machine.GENERATOR: {"label": "PWR", "color": Color("ebcb8b")},
	StationGrid.Machine.KITCHEN: {"label": "KIT", "color": Color("e5b567")},
	StationGrid.Machine.VENDING: {"label": "VND", "color": Color("88c0d0")},
	StationGrid.Machine.MEDICAL_BED: {"label": "MED", "color": Color("bf616a")},
	StationGrid.Machine.MEDICAL_VENDING: {"label": "SUP", "color": Color("8fbcbb")},
	StationGrid.Machine.HOLOVISION: {"label": "HOLO", "color": Color("b48ead")},
	StationGrid.Machine.SABACC: {"label": "SAB", "color": Color("d9a441")},
	StationGrid.Machine.HOLO_CHESS: {"label": "CHS", "color": Color("7fb069")},
	StationGrid.Machine.TELESCOPE: {"label": "TEL", "color": Color("b0507a")},
	StationGrid.Machine.CHAIR: {"label": "CHR", "color": Color("c9a86a")},
	StationGrid.Machine.REACTOR: {"label": "RTR", "color": Color("e05d44")},
	StationGrid.Machine.PLANT: {"label": "PLT", "color": Color("6a994e")},
	StationGrid.Machine.CREW_BUNK: {"label": "BNK", "color": Color("9a7fb8")},
	StationGrid.Machine.REC_CONSOLE: {"label": "REC", "color": Color("5fb4a8")},
	StationGrid.Machine.TOILET: {"label": "TOI", "color": Color("a8dadc")},
	StationGrid.Machine.SHOWER: {"label": "SHW", "color": Color("457b9d")},
	StationGrid.Machine.NIGHTSTAND: {"label": "NST", "color": Color("b08968")},
	StationGrid.Machine.LAMP: {"label": "LMP", "color": Color("ffd166")},
	StationGrid.Machine.ROOM_PHONE: {"label": "PHN", "color": Color("6d6875")},
	StationGrid.Machine.DRESSER: {"label": "DRS", "color": Color("9c6644")},
	StationGrid.Machine.DOUBLE_BED: {"label": "DBL", "color": Color("b56576")},
	StationGrid.Machine.GOURMET_KITCHEN: {"label": "GKT", "color": Color("e07a5f")},
	StationGrid.Machine.ELEGANT_CHAIR: {"label": "ECH", "color": Color("c9ada7")},
	StationGrid.Machine.ELEGANT_TABLE: {"label": "ETB", "color": Color("a47148")},
	StationGrid.Machine.SOFA: {"label": "SOF", "color": Color("9d7ea8")},
	StationGrid.Machine.FERN: {"label": "FRN", "color": Color("386641")},
	StationGrid.Machine.FOUNTAIN: {"label": "FTN", "color": Color("48cae4")},
	StationGrid.Machine.BAR: {"label": "BAR", "color": Color("7f4f24")},
	StationGrid.Machine.BEER_FRIDGE: {"label": "BFR", "color": Color("e9c46a")},
	StationGrid.Machine.BARSTOOL: {"label": "BST", "color": Color("c08552")},
	StationGrid.Machine.WINE_RACK: {"label": "WRK", "color": Color("9d0208")},
	StationGrid.Machine.LIQUOR_SHELF: {"label": "LSH", "color": Color("5a189a")},
	StationGrid.Machine.JUKEBOX: {"label": "JUK", "color": Color("ff70a6")},
	StationGrid.Machine.LARGE_TABLE: {"label": "LTB", "color": Color("c08552")},
	StationGrid.Machine.BOOTH: {"label": "BTH", "color": Color("a98467")},
	StationGrid.Machine.REFRIGERATOR: {"label": "FRG", "color": Color("90e0ef")},
	StationGrid.Machine.LIFE_SUPPORT_MK_II: {"label": "LS2", "color": Color("70d6a0")},
	StationGrid.Machine.WALL_LIGHT: {"label": "LGT", "color": Color("ffe066")},
	StationGrid.Machine.SUIT_RACK: {"label": "EVA", "color": Color("f4a261")},  # placeholder look only; suit_rack.png is the real art (Skipper's colour pick)
	StationGrid.Machine.FUEL_PUMP: {"label": "PMP", "color": Color("e76f51")},
	StationGrid.Machine.FUEL_TANK: {"label": "FUEL", "color": Color("bc6c25")},
	StationGrid.Machine.LARGE_FUEL_TANK: {"label": "FUEL", "color": Color("9c6644")},
	StationGrid.Machine.VERY_LARGE_FUEL_TANK: {"label": "FUEL", "color": Color("7f4f24")},
	StationGrid.Machine.TRASHCAN: {"label": "BIN", "color": Color("6c757d")},
	StationGrid.Machine.COFFEE: {"label": "COF", "color": Color("6f4e37")},
	StationGrid.Machine.CAT_BED: {"label": "CAT", "color": Color("c9ada7")},
	StationGrid.Machine.MOUSETRAP: {"label": "TRP", "color": Color("adb5bd")},
	StationGrid.Machine.CAT_TOY: {"label": "TOY", "color": Color("ff8fab")},
	StationGrid.Machine.CRYOPOD: {"label": "CRYO", "color": Color("7fd4c1")},
	StationGrid.Machine.CANDLE: {"label": "CND", "color": Color("ffb703")},
	StationGrid.Machine.NUTS: {"label": "NUT", "color": Color("bc6c25")},
}

## Sprite per machine, when one exists: a single static PNG in
## res://assets/machines/ (32x32, 64x64 for 2x2). Machines with no
## entry here keep the old coloured rect + label, so the game is
## never broken mid-migration. Pixel art: set Filter to Nearest in
## the Import tab. The dining table has no single sprite:
## "dining.png" does not exist — the sheet lists it as
## "basic_table.png", a 128x160 tiling sheet (see
## MACHINE_TILING_TEXTURES); "chess.png" is the holo-chess set's.
## Filenames are from the sheet's Machine Sprites tab (2026-12-07),
## the source of truth for what is in res://assets/machines/.
## Do NOT add a preload for a file that does not exist yet — a
## missing file fails the game load.
const MACHINE_TEXTURES := {
	StationGrid.Machine.HOLO_CHESS: preload("res://assets/machines/chess.png"),
	StationGrid.Machine.KITCHEN: preload("res://assets/machines/kitchen.png"),
	StationGrid.Machine.PLANT: preload("res://assets/machines/plant.png"),
	StationGrid.Machine.SABACC: preload("res://assets/machines/sabacc.png"),
	StationGrid.Machine.TELESCOPE: preload("res://assets/machines/telescope.png"),
	StationGrid.Machine.SHOWER: preload("res://assets/machines/shower.png"),
	StationGrid.Machine.NIGHTSTAND: preload("res://assets/machines/nightstand.png"),
	StationGrid.Machine.ROOM_PHONE: preload("res://assets/machines/phone.png"),
	StationGrid.Machine.FERN: preload("res://assets/machines/fern.png"),
	StationGrid.Machine.FOUNTAIN: preload("res://assets/machines/fountain.png"),
	StationGrid.Machine.BEER_FRIDGE: preload("res://assets/machines/beer_fridge.png"),
	StationGrid.Machine.BARSTOOL: preload("res://assets/machines/barstool.png"),
	StationGrid.Machine.REFRIGERATOR: preload("res://assets/machines/refrigerator.png"),
	StationGrid.Machine.LIFE_SUPPORT_MK_II: preload("res://assets/machines/life_support_ii.png"),
	StationGrid.Machine.SUIT_RACK: preload("res://assets/machines/suit_rack.png"),  # EVA step 1: static 32x32, not animated/rotating/tiling (sheet)
	StationGrid.Machine.FUEL_TANK: preload("res://assets/machines/fuel.png"),  # sheet Machine Sprites: 64x64 static
	StationGrid.Machine.LARGE_FUEL_TANK: preload("res://assets/machines/large_fuel.png"),  # sheet: 128x128 static
	StationGrid.Machine.TRASHCAN: preload("res://assets/machines/trashbin.png"),  # sheet: 32x32 static
	StationGrid.Machine.COFFEE: preload("res://assets/machines/coffee_3.png"),  # full state; _draw_machines picks by cups left
	StationGrid.Machine.CAT_BED: preload("res://assets/machines/cat_bed.png"),
	StationGrid.Machine.MOUSETRAP: preload("res://assets/machines/mousetrap.png"),  # set frame; sprung frame drawn when worn if the strip carries one
	StationGrid.Machine.CAT_TOY: preload("res://assets/machines/cat_toy.png"),
	StationGrid.Machine.NUTS: preload("res://assets/decor/table_nuts.png"),  # full bowl; empty drawn in _draw_tabletop
}
const CLOCK_TEXTURE: Texture2D = preload("res://assets/machines/clock.png")  # wall clock, south-face decor like posters (Matt, 2026-12-27)
const CANDLE_TEXTURE: Texture2D = preload("res://assets/decor/table_candle.png")  # 256x32, 8-frame flame strip (Matt, 2026-12-30)
const CANDLE_FPS := 25.0 / 3.0  # 120ms/frame as authored
const NUTS_EMPTY_TEXTURE: Texture2D = preload("res://assets/decor/table_nuts_empty.png")


## Connected-texture sheets (128x160, 16 masks + interior, the
## same layout as the wall sheets — mask m at column m % 4, row
## m / 4, interior at column 0, row 4), one per tiling machine
## from the sheet: the dining table is "basic_table.png" (not
## "dining.png", which does not exist), the bar, the elegant
## table and the large table are their own sheets. A tiling
## machine is drawn per tile, each tile picking its mask region
## from the sheet by its same-type neighbours (see
## _machine_mask), so a row of dining tables joins into one long
## table and a 2x2 large table reads as one piece. The booth's
## connected sheet (cut earlier) is not used: the sheet lists
## the booth as four rotating files, not a tiling sheet.
## Food/drink serving icons (Matt, 2026-12-26): five variants
## per type in res://assets/food/, one chosen at random per
## consumption, drawn on the table/bar, no rotation.
const SERVING_TEXTURES := {
	"meal_vending": [preload("res://assets/food/meal_vending_1.png"), preload("res://assets/food/meal_vending_2.png"), preload("res://assets/food/meal_vending_3.png"), preload("res://assets/food/meal_vending_4.png"), preload("res://assets/food/meal_vending_5.png")],
	"meal_kitchen": [preload("res://assets/food/meal_kitchen_1.png"), preload("res://assets/food/meal_kitchen_2.png"), preload("res://assets/food/meal_kitchen_3.png"), preload("res://assets/food/meal_kitchen_4.png"), preload("res://assets/food/meal_kitchen_5.png")],
	"meal_gourmet": [preload("res://assets/food/meal_gourmet_1.png"), preload("res://assets/food/meal_gourmet_2.png"), preload("res://assets/food/meal_gourmet_3.png"), preload("res://assets/food/meal_gourmet_4.png"), preload("res://assets/food/meal_gourmet_5.png")],
	"drink_beer": [preload("res://assets/food/drink_beer_1.png"), preload("res://assets/food/drink_beer_2.png"), preload("res://assets/food/drink_beer_3.png"), preload("res://assets/food/drink_beer_4.png"), preload("res://assets/food/drink_beer_5.png")],
	"drink_wine": [preload("res://assets/food/drink_wine_1.png"), preload("res://assets/food/drink_wine_2.png"), preload("res://assets/food/drink_wine_3.png"), preload("res://assets/food/drink_wine_4.png"), preload("res://assets/food/drink_wine_5.png")],
	"coffee": [preload("res://assets/food/mess_coffee.png")],
	"drink_liquor": [preload("res://assets/food/drink_liquor_1.png"), preload("res://assets/food/drink_liquor_2.png"), preload("res://assets/food/drink_liquor_3.png"), preload("res://assets/food/drink_liquor_4.png"), preload("res://assets/food/drink_liquor_5.png")],
}

## Coffee machine states by cups left (Matt, 2026-12-26).
const COFFEE_TEXTURES: Array = [preload("res://assets/machines/coffee_0.png"), preload("res://assets/machines/coffee_1.png"), preload("res://assets/machines/coffee_2.png"), preload("res://assets/machines/coffee_3.png")]
const MESS_TEXTURES := {
	StationGrid.MessKind.FLOOR: preload("res://assets/food/mess_floor.png"),
	StationGrid.MessKind.PLATE: preload("res://assets/food/mess_plate.png"),
	StationGrid.MessKind.DRINK: preload("res://assets/food/mess_drink.png"),
	StationGrid.MessKind.COFFEE: preload("res://assets/food/mess_coffee.png"),
}

const MACHINE_TILING_TEXTURES := {
	StationGrid.Machine.BASIC_TABLE: preload("res://assets/machines/basic_table.png"),
	StationGrid.Machine.BAR: preload("res://assets/machines/bar.png"),
	StationGrid.Machine.ELEGANT_TABLE: preload("res://assets/machines/elegant_table.png"),
	StationGrid.Machine.LARGE_TABLE: preload("res://assets/machines/large_table.png"),
}

## Per-facing sprites: Machine -> Array[Texture2D] of four, indexed
## by Facing (0=N, 1=E, 2=S, 3=W). For a machine with four distinct
## sprites — the tilted 2x1 art, where NORTH is not the mirror of
## SOUTH — each entry is its own file, named <machine>_<dir>.png
## (e.g. bed_n.png, bed_e.png, bed_s.png, bed_w.png). These are the
## sheet's "Y*" rotating rows (2026-12-07): the rotation is split
## across multiple images. A machine with no entry here falls back
## to its single MACHINE_TEXTURES sprite, which _draw_machine_texture
## rotates as before. The liquor shelf's files are named
## liquor_rack_<dir>.png, not liquor_shelf_<dir>.png.
## NOTE (2026-12-07): the sheet lists the E/W files as the tall
## size and the N/S files as the wide size (bed_e 32x64, bed_n
## 64x32), which is the reverse of the code's convention (E/W are
## horizontal, N/S vertical). The entries below are wired by
## filename in N/E/S/W order, as Matt named them; if a sprite draws
## rotated or squashed in Godot, the mapping — not the mechanism —
## needs the fix, and _draw_machine_texture already rotates a
## mismatched sprite to fit its rect as a safety net.
## Per-facing sprites, indexed by facing [N, E, S, W]. Most lists
## are NOT in filename order: the sheet lists the E/W files as the
## tall size and the N/S files as the wide size (bed_e 32x64,
## bed_n 64x32), reversed from the code's convention (E/W are
## horizontal, N/S vertical). So index 0 (N, tall) takes the _e
## file, index 1 (E, wide) takes the _n file, index 2 (S, tall)
## takes the _w file, and index 3 (W, wide) takes the _s file.
## Wired this way, a long asset picks the sprite that matches its
## footprint (Matt, 2026-12-08: "the long assets are picking the
## wrong sprite for their given rotation"). The exceptions are the
## wine rack and the liquor shelf: those two were already right
## in [n, e, s, w] order, so their lists stay in filename order.
## The _draw_machine_texture rotation safety net stays as a fallback.
const MACHINE_FACING_TEXTURES := {
	StationGrid.Machine.BED: [preload("res://assets/machines/bed_e.png"), preload("res://assets/machines/bed_n.png"), preload("res://assets/machines/bed_w.png"), preload("res://assets/machines/bed_s.png")],
	StationGrid.Machine.BOOTH: [preload("res://assets/machines/booth_e.png"), preload("res://assets/machines/booth_n.png"), preload("res://assets/machines/booth_w.png"), preload("res://assets/machines/booth_s.png")],
	StationGrid.Machine.CREW_BUNK: [preload("res://assets/machines/crew_bunk_e.png"), preload("res://assets/machines/crew_bunk_n.png"), preload("res://assets/machines/crew_bunk_w.png"), preload("res://assets/machines/crew_bunk_s.png")],
	StationGrid.Machine.DRESSER: [preload("res://assets/machines/dresser_e.png"), preload("res://assets/machines/dresser_n.png"), preload("res://assets/machines/dresser_w.png"), preload("res://assets/machines/dresser_s.png")],
	StationGrid.Machine.GOURMET_KITCHEN: [preload("res://assets/machines/gourmet_kitchen_e.png"), preload("res://assets/machines/gourmet_kitchen_n.png"), preload("res://assets/machines/gourmet_kitchen_w.png"), preload("res://assets/machines/gourmet_kitchen_s.png")],
	StationGrid.Machine.HOLOVISION: [preload("res://assets/machines/holovision_e.png"), preload("res://assets/machines/holovision_n.png"), preload("res://assets/machines/holovision_w.png"), preload("res://assets/machines/holovision_s.png")],
	StationGrid.Machine.LIQUOR_SHELF: [preload("res://assets/machines/liquor_rack_n.png"), preload("res://assets/machines/liquor_rack_e.png"), preload("res://assets/machines/liquor_rack_s.png"), preload("res://assets/machines/liquor_rack_w.png")],
	StationGrid.Machine.MEDICAL_BED: [preload("res://assets/machines/medical_bed_e.png"), preload("res://assets/machines/medical_bed_n.png"), preload("res://assets/machines/medical_bed_w.png"), preload("res://assets/machines/medical_bed_s.png")],
	StationGrid.Machine.SOFA: [preload("res://assets/machines/sofa_e.png"), preload("res://assets/machines/sofa_n.png"), preload("res://assets/machines/sofa_w.png"), preload("res://assets/machines/sofa_s.png")],
	StationGrid.Machine.WINE_RACK: [preload("res://assets/machines/wine_n.png"), preload("res://assets/machines/wine_e.png"), preload("res://assets/machines/wine_s.png"), preload("res://assets/machines/wine_w.png")],
	# Very large fuel tank (sheet: rotating Y*, split files;
	# e/w files 128x256 tall, n/s 256x128 wide — the swapped
	# mapping like the bed: index N takes _e, E takes _n).
	StationGrid.Machine.VERY_LARGE_FUEL_TANK: [preload("res://assets/machines/very_large_fuel_e.png"), preload("res://assets/machines/very_large_fuel_n.png"), preload("res://assets/machines/very_large_fuel_w.png"), preload("res://assets/machines/very_large_fuel_s.png")],
}

## State sprites: Machine -> {"on": Texture2D, "off": Texture2D}.
## For a machine whose sprite depends on whether it is switched on
## (the lamp: lamp_on.png / lamp_off.png, the sheet's "Y*"
## animated rows). _draw_machine_art picks by is_machine_on. A
## machine with no entry here has no on/off sprite.
const MACHINE_STATE_TEXTURES := {
	StationGrid.Machine.LAMP: {"on": preload("res://assets/machines/lamp_on.png"), "off": preload("res://assets/machines/lamp_off.png")},
}

## Strip sprites: Machine -> {"texture" | "textures", "directions",
## "frames", "fps"}. A strip is ONE PNG holding cells in a single
## horizontal row when it has only one axis, or a 2D grid when it
## has both: a rotation-only strip (directions > 1, frames == 1)
## lays its direction cells left to right in N/E/S/W order; an
## animation-only strip (directions == 1, frames > 1) lays its
## animation frames left to right; a strip with both is a grid
## with rows = directions and columns = animation frames. The cell
## size is the texture size divided by (frames, directions) for a
## grid, and by the single axis count for a one-row strip. A strip
## takes priority over the per-facing files, the state sprites and
## the single sprite: when a machine has a strip entry,
## _draw_machine_art draws the strip frame and never looks at the
## other tables. A strip with frames == 1 never animates (fps is
## ignored); a strip with directions == 1 ignores the facing. Strip
## frames are never rotated: a 4-direction strip already has one
## cell per facing, so the frame's aspect already matches.
## A strip entry may carry "textures": {"on": ..., "off": ...}
## instead of a single "texture" (the wall light: wall_light_on.png
## and wall_light_off.png are each a 4-direction strip, and the on
## or off file is picked by is_machine_on). An animated strip may
## instead carry "off_texture": a single static 32x32 sprite drawn
## whole (never sliced into frames) while the machine is switched
## off (generator, life support, vending, medical vending — Matt,
## 2026-12-16). The off sprite keys on the effective on state
## (Matt, 2026-12-16): switched off, unpowered, or worn all draw
## it, for the lamp and wall light too.
## Life support Mk II has no off sprite and is unchanged.
## All fps values are Skipper's pick (6.0) — the sheet has no fps
## column — tweak to taste. The SS13 extracts from 2026-12-07
## (chair_strip.png, reactor_engine_strip.png and their _rows
## transposes, liquor_shelf_boozeomat.png) are superseded by Matt's
## own sprites in the sheet and are NOT referenced here: the chair
## is Matt's chair.png (4 directions), the reactor is Matt's
## reactor.png (8 animation frames, not 4 directions), and the
## liquor shelf is Matt's liquor_rack_<dir>.png set.
const MACHINE_STRIP_TEXTURES := {
	StationGrid.Machine.CHAIR: {"texture": preload("res://assets/machines/chair.png"), "directions": 4, "frames": 1, "fps": 0.0},
	StationGrid.Machine.TOILET: {"texture": preload("res://assets/machines/toilet.png"), "directions": 4, "frames": 1, "fps": 0.0},
	StationGrid.Machine.VENDING: {"texture": preload("res://assets/machines/vending.png"), "off_texture": preload("res://assets/machines/vending_off.png"), "directions": 1, "frames": 4, "fps": 6.0},
	StationGrid.Machine.REC_CONSOLE: {"texture": preload("res://assets/machines/rec_console.png"), "directions": 4, "frames": 1, "fps": 0.0},
	StationGrid.Machine.ELEGANT_CHAIR: {"texture": preload("res://assets/machines/elegant_chair.png"), "directions": 4, "frames": 1, "fps": 0.0},
	StationGrid.Machine.DOUBLE_BED: {"texture": preload("res://assets/machines/double_bed.png"), "directions": 4, "frames": 1, "fps": 0.0},
	StationGrid.Machine.GENERATOR: {"texture": preload("res://assets/machines/generator.png"), "off_texture": preload("res://assets/machines/generator_off.png"), "directions": 1, "frames": 3, "fps": 6.0},
	StationGrid.Machine.JUKEBOX: {"texture": preload("res://assets/machines/jukebox.png"), "directions": 1, "frames": 7, "fps": 6.0},
	StationGrid.Machine.LIFE_SUPPORT: {"texture": preload("res://assets/machines/life_support.png"), "off_texture": preload("res://assets/machines/life_support_off.png"), "directions": 1, "frames": 7, "fps": 6.0},
	StationGrid.Machine.MEDICAL_VENDING: {"texture": preload("res://assets/machines/medical_supplies.png"), "off_texture": preload("res://assets/machines/medical_supplies_off.png"), "directions": 1, "frames": 2, "fps": 6.0},
	StationGrid.Machine.REACTOR: {"texture": preload("res://assets/machines/reactor.png"), "directions": 1, "frames": 8, "fps": 6.0},
	StationGrid.Machine.WALL_LIGHT: {"textures": {"on": preload("res://assets/machines/wall_light_on.png"), "off": preload("res://assets/machines/wall_light_off.png")}, "directions": 4, "frames": 1, "fps": 0.0},
	StationGrid.Machine.FUEL_PUMP: {"texture": preload("res://assets/machines/fuel_pump.png"), "directions": 4, "frames": 1, "fps": 0.0},  # sheet: 128x32 rotating strip, 4 direction cells
	StationGrid.Machine.CRYOPOD: {"texture": preload("res://assets/machines/cryopod_empty.png"), "off_texture": preload("res://assets/machines/cryopod_off.png"), "directions": 1, "frames": 8, "fps": 6.25},  # CRYOPOD empty idle strip 768x64; occupied strip swapped in _draw_machine_art
	StationGrid.Machine.CANDLE: {"texture": CANDLE_TEXTURE, "directions": 1, "frames": 8, "fps": CANDLE_FPS},  # tabletop candle strip; placed candles drawn in _draw_tabletop, strip entry serves icon/blueprint
}
const CRYOPOD_OCCUPIED_TEXTURE: Texture2D = preload("res://assets/machines/cryopod_occupied.png")  # 768x64, same 8-frame animation, head silhouette


## WALL_LIGHT_FACE_OFFSETS (Matt tuning, 2026-12-27): per-facing
## sprite offset in px, indexed N/E/S/W, shifting the fixture
## from its floor cell into the slanted wall's face band. The
## light source cell and occlusion are unchanged; machines draw
## above walls, so the offset sprite sits on the face. North
## wall: up into the big south face. East/west: sideways into
## the narrow side face. South wall: no offset — its face
## points away and the south sprite already hugs the bottom
## edge of its cell, so it sits flush on the wall's top edge
## in the room (Matt, 2026-12-27: +12 floated it over the
## wall's dark top). Tune these four numbers to the art.
const WALL_LIGHT_FACE_OFFSETS := [Vector2(0, -20), Vector2(12, 0), Vector2(0, 0), Vector2(-12, 0)]


const TILE_COLORS := {
	StationGrid.Tile.FLOOR: Color("3b4252"),
	StationGrid.Tile.WALL: Color("d8dee9"),
	StationGrid.Tile.DOOR: Color("ebcb8b"),
	StationGrid.Tile.STAFF_DOOR: Color("d08770"),
	StationGrid.Tile.WINDOW: Color("88c0d0"),
	StationGrid.Tile.VENT: Color("5e6b7a"),  # a dark grille in the wall
}
const SPACE_COLOR := Color("0b0e14")  # the shared space colour: the starfield background paints this same value behind the station; the view itself no longer fills space with it

## The floor texture: a 32x32 PNG in res://assets/structures/,
## drawn over the flat floor colour on every floor tile, so any
## transparent part of the art still shows the floor colour
## beneath. Stretched to the tile rect, so any square art works.
## Pixel art: set Filter to Nearest in the Import tab, as with the
## machine sprites.
const GROUND_TILE_TEXTURE: Texture2D = preload("res://assets/structures/ground_tile.png")
## Sprite per floor variant, when one exists: a 32x32 PNG in
## res://assets/structures/, drawn over the floor instead of the
## ground tile texture. All five variants have art. Pixel art: set
## Filter to Nearest in the Import tab, as with the machine sprites.
const FLOOR_VARIANT_TEXTURES := {
	StationGrid.FloorVariant.CHECKERED: preload("res://assets/structures/checkered_floor.png"),
	StationGrid.FloorVariant.CARPETED: preload("res://assets/structures/carpeted_floor.png"),
	StationGrid.FloorVariant.CASINO: preload("res://assets/structures/casino_floor.png"),
	StationGrid.FloorVariant.LAMINATED: preload("res://assets/structures/laminated_floor.png"),
	StationGrid.FloorVariant.REINFORCED: preload("res://assets/structures/reinforced_floor.png"),
}
## Connected wall textures: full-tile 47-state sheets (256x192,
## 8 cols x 6 rows of 32px) in res://assets/structures/, one per
## wall finish — wall.png for a plain wall, plated_wall.png for a
## polished one. Index = position in WALL47_MASKS (canonical
## 47-tile autotile list, goon bit order N=1 S=2 E=4 W=8
## NE=16 SE=32 SW=64 NW=128; a diagonal counts only when both
## adjacent cardinals connect). Slanted pseudo-3/4 art is not
## quadrant-separable, so walls draw one full tile per cell
## (Matt, 2026-12-27); tiling machines/floors keep quadrant
## compositing. Current wall art is Goonstation reference art
## (CC BY-NC-SA) — placeholder only, not shippable commercially;
## see assets/structures/WALL_ART_NOTES.md. Pixel art: set
## Filter to Nearest in the Import tab.
const WALL47_MASKS: Array[int] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 21, 23, 29, 31, 38, 39, 46, 47, 55, 63, 74, 75, 78, 79, 95, 110, 111, 127, 137, 139, 141, 143, 157, 159, 175, 191, 203, 207, 223, 239, 255]
const WALL_TEXTURE: Texture2D = preload("res://assets/structures/wall.png")
const PLATED_WALL_TEXTURE: Texture2D = preload("res://assets/structures/plated_wall.png")
## The window's own sprite (window.png, 32x32, from the sheet's
## Structure Sprites tab, res://assets/structures/). Drawn over the
## wall texture, the same way a vent draws over the wall.
## window.png is now the 256x192 47-state sheet in WALL47_MASKS
## order (Matt, 2026-12-27), drawn full-tile like a wall so
## windows connect texture-wise to walls and doors.
const WINDOW_TEXTURE: Texture2D = preload("res://assets/structures/window.png")
const REINFORCED_WINDOW_TEXTURE: Texture2D = preload("res://assets/structures/reinforced_window.png")  # Basics V (Matt, 2026-12-31), same 47-state sheet shape
## Wall decor (Matt, 2026-12-27): 23 posters (32x32) and 4 bar
## signs (64x32, animated strips when wider than 64px — frame
## count derived from width, like the vent) in assets/decor/.
## South face of a wall only. Priced and licence-gated since
## 2026-12-31 (poster 5cr Basics III, bar sign 15cr Liquor II);
## selecting the tool picks a random
## variant, rotate walks them in order.
const POSTER_TEXTURES: Array = [preload("res://assets/decor/poster1.png"), preload("res://assets/decor/poster2.png"), preload("res://assets/decor/poster3.png"), preload("res://assets/decor/poster4.png"), preload("res://assets/decor/poster5.png"), preload("res://assets/decor/poster6.png"), preload("res://assets/decor/poster7.png"), preload("res://assets/decor/poster8.png"), preload("res://assets/decor/poster9.png"), preload("res://assets/decor/poster10.png"), preload("res://assets/decor/poster11.png"), preload("res://assets/decor/poster12.png"), preload("res://assets/decor/poster13.png"), preload("res://assets/decor/poster14.png"), preload("res://assets/decor/poster15.png"), preload("res://assets/decor/poster16.png"), preload("res://assets/decor/poster17.png"), preload("res://assets/decor/poster18.png"), preload("res://assets/decor/poster19.png"), preload("res://assets/decor/poster20.png"), preload("res://assets/decor/poster21.png"), preload("res://assets/decor/poster22.png"), preload("res://assets/decor/poster23.png")]
const BARSIGN_TEXTURES: Array = [preload("res://assets/decor/barsign1.png"), preload("res://assets/decor/barsign2.png"), preload("res://assets/decor/barsign3.png"), preload("res://assets/decor/barsign4.png")]
const BARSIGN_FPS := 6.0
## Door sprites: one 32x32 PNG per door type and state, in
## res://assets/structures/. A closed door draws its closed
## sprite; an open door draws the floor underneath and then its
## open sprite over it, so the doorway reads as a walkable
## threshold and the floor shows through wherever the open
## sprite is transparent. Staff doors have their own sprites, so
## they read apart from guest doors without an S marker.
## Pixel art: set Filter to Nearest in the Import tab.
const DOOR_CLOSED_TEXTURE: Texture2D = preload("res://assets/structures/door_closed.png")
const DOOR_OPEN_TEXTURE: Texture2D = preload("res://assets/structures/door_open.png")
const STAFF_DOOR_CLOSED_TEXTURE: Texture2D = preload("res://assets/structures/staff_door_closed.png")
const STAFF_DOOR_OPEN_TEXTURE: Texture2D = preload("res://assets/structures/staff_door_open.png")
const VENT_CLOSED_TEXTURE: Texture2D = preload("res://assets/structures/vent_closed.png")
## The open vent is an animated strip, not a single frame (Matt,
## 2026-12-08): vent_open.png is a horizontal strip of 32x32
## frames of air flowing, at the same 6fps as the other animated
## strips. The frame count is derived from the texture width
## (_vent_open_frames), not hardcoded, so a longer strip (Matt's
## 12-frame 384x32, 2026-12-27) animates in full with no code
## change. The closed vent is still a single static 32x32. There
## is no rotation for vents: the strip is animation, not
## directions.
const VENT_OPEN_TEXTURE: Texture2D = preload("res://assets/structures/vent_open.png")
const VENT_OPEN_FPS := 6.0
## The wall-breach overlay (Matt, 2026-12-16): broken_wall.png
## is a 128x32 animated strip, four 32x32 frames, drawn over a
## broken wall tile in place of the old red X marker, at the
## same 6fps and per-cell starting-frame offset as the open
## vent. No rotation. Pixel art: set Filter to Nearest in the
## Import tab.
const BROKEN_WALL_TEXTURE: Texture2D = preload("res://assets/structures/broken_wall.png")
const BROKEN_WALL_FRAMES := 4
const BROKEN_WALL_FPS := 6.0

## BUILD_MENU_ICON (Matt, 2026-12-27): the sprite shown on a
## tool's building-menu card, cropped from the same art the
## station draws — no separate icon set to keep in sync.
## Machines resolve through the same tables _draw_machine_art
## uses, in the same priority: strip cell at the machine's
## default facing, per-facing wide sprite, on-state, tiling
## isolated-tile cell, single sprite. Tile tools use their
## structure sprite; a wall uses the horizontal-run cell
## (mask E|W) of its 47-state sheet; a tiling floor variant
## (carpeted/casino sheets) uses its isolated-tile cell, the
## single-sprite variants their whole sprite. Returns null
## only for NONE / unknown tools, and the card then shows
## text alone.
static func tool_menu_icon(tool: int) -> Texture2D:
	match tool:
		Tool.FLOOR:
			return GROUND_TILE_TEXTURE
		Tool.WALL:
			return _atlas_cell(WALL_TEXTURE, WALL47_MASKS.find(12))
		Tool.POLISHED_WALL:
			return _atlas_cell(PLATED_WALL_TEXTURE, WALL47_MASKS.find(12))
		Tool.DOOR:
			return DOOR_CLOSED_TEXTURE
		Tool.STAFF_DOOR:
			return STAFF_DOOR_CLOSED_TEXTURE
		Tool.WINDOW:
			return _atlas_cell(WINDOW_TEXTURE, WALL47_MASKS.find(12))
		Tool.REINFORCED_WINDOW:
			return _atlas_cell(REINFORCED_WINDOW_TEXTURE, WALL47_MASKS.find(12))
		Tool.POSTER:
			return POSTER_TEXTURES[0]
		Tool.BARSIGN:
			return _atlas_region(BARSIGN_TEXTURES[0], Rect2(0, 0, 64, TILE_SIZE))
		Tool.CLOCK:
			return _atlas_region(CLOCK_TEXTURE, Rect2(0, 0, TILE_SIZE, TILE_SIZE))
		Tool.VENT:
			return VENT_CLOSED_TEXTURE
	if TOOL_FLOOR_VARIANT.has(tool):
		var variant: int = TOOL_FLOOR_VARIANT[tool]
		var variant_tex: Texture2D = FLOOR_VARIANT_TEXTURES.get(variant)
		if variant_tex != null and _floor_variant_is_tiling(variant):
			# A 128x160 connected sheet, not a sprite: the
			# isolated-tile cell (mask 0), as one painted tile
			# draws alone. Returning the sheet whole put the
			# full sheet on the card (Matt, 2026-12-27).
			return _atlas_region(variant_tex, Rect2(0, 0, TILE_SIZE, TILE_SIZE))
		return variant_tex
	if not TOOL_FIXTURE.has(tool):
		return null
	var machine: int = TOOL_FIXTURE[tool]
	if MACHINE_STRIP_TEXTURES.has(machine):
		var strip: Dictionary = MACHINE_STRIP_TEXTURES[machine]
		var tex: Texture2D = strip.get("texture")
		if tex == null:
			var variants: Dictionary = strip.get("textures", {})
			tex = variants.get("on")
		if tex == null:
			return null
		return _atlas_region(tex, _strip_icon_region(strip, tex, StationGrid.default_facing(machine)))
	if MACHINE_FACING_TEXTURES.has(machine):
		var facings: Array = MACHINE_FACING_TEXTURES[machine]
		return facings[1]  # the wide (E) sprite reads best on a card
	if MACHINE_STATE_TEXTURES.has(machine):
		var states: Dictionary = MACHINE_STATE_TEXTURES[machine]
		return states.get("on")
	if MACHINE_TILING_TEXTURES.has(machine):
		# Isolated-tile cell (mask 0, col 0 row 0) of the
		# 128x160 sheet: one table/bar tile as it draws alone,
		# edge trim and all. The interior cell (0, 4) is the
		# joined middle of a run and read as a plain slab.
		return _atlas_region(MACHINE_TILING_TEXTURES[machine], Rect2(0, 0, TILE_SIZE, TILE_SIZE))
	return MACHINE_TEXTURES.get(machine)


## The one strip cell a building-menu card shows: the same cell
## maths as _strip_frame_rect, so the icon is the sprite as it
## draws in game. A one-axis strip lays its cells in a single
## horizontal row — direction cells for a rotation strip
## (chair, rec console, double bed: cell width is the texture
## width over directions, full height), animation frames for
## an animated strip — and only a both-axes strip is a grid.
## Dividing width by frames and height by directions
## unconditionally (the first cut) sliced a direction strip
## into a full-width top sliver: the chair's sliver was
## transparent, the rec console and double bed showed the
## whole sheet squeezed (Matt, 2026-12-27). The column is the
## machine's default facing, the orientation a fresh placement
## draws; animated strips show frame 0.
static func _strip_icon_region(strip: Dictionary, tex: Texture2D, facing: int) -> Rect2:
	var directions: int = maxi(1, int(strip.get("directions", 1)))
	var frames: int = maxi(1, int(strip.get("frames", 1)))
	var size := tex.get_size()
	if directions > 1 and frames > 1:
		var grid_w := size.x / float(frames)
		var grid_h := size.y / float(directions)
		return Rect2(Vector2(0, facing * grid_h), Vector2(grid_w, grid_h))
	if directions > 1:
		var cell_w := size.x / float(directions)
		return Rect2(Vector2(facing * cell_w, 0), Vector2(cell_w, size.y))
	var frame_w := size.x / float(frames)
	return Rect2(Vector2.ZERO, Vector2(frame_w, size.y))


static func _atlas_region(tex: Texture2D, region: Rect2) -> Texture2D:
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = region
	return atlas


## One 32px cell of a 256x192 wall47 sheet by mask index.
static func _atlas_cell(tex: Texture2D, index: int) -> Texture2D:
	if index < 0:
		return tex
	return _atlas_region(tex, Rect2((index % 8) * TILE_SIZE, (index / 8) * TILE_SIZE, TILE_SIZE, TILE_SIZE))
## A polished wall's base colour: the flat colour drawn beneath
## the plated texture, so any transparent part of the art still
## shows a brighter wall — the same pattern as the floor, where
## the colour sits under the ground tile texture.
const POLISHED_WALL_COLOR := Color("eef2f8")
const PRESSURIZED_TINT := Color(0.25, 0.75, 0.9, 0.28)
const VACUUM_TINT := Color(0.9, 0.25, 0.25, 0.32)
## Areas overlay (Matt, 2026-12-15): guest areas green,
## staff areas blue. Alphas match the air tints so the
## floor and machines stay readable under the wash.
const GUEST_AREA_TINT := Color(0.25, 0.85, 0.35, 0.30)
const STAFF_AREA_TINT := Color(0.25, 0.45, 0.95, 0.34)
## Quality overlay (Matt, 2026-12-18): one tint per room
## tier, indexed by quality_tier (0 Modest bronze,
## 1 Comfortable green, 2 Top-end blue, 3 Renowned gold);
## untiered rooms (multi-purpose, utility, unnamed) get
## the neutral grey. Combo tiers index the same table.
const QUALITY_TIER_TINTS: Array[Color] = [
	Color(0.55, 0.45, 0.30, 0.34),
	Color(0.30, 0.80, 0.40, 0.32),
	Color(0.35, 0.55, 0.95, 0.36),
	Color(0.95, 0.75, 0.20, 0.40),
]
const QUALITY_UNTIERED_TINT := Color(0.55, 0.55, 0.60, 0.22)
## Lighting overlay (Matt, 2026-12-18): floor tiles whose
## fixture brightness is below the dark-malus threshold
## (StationGrid.DARK_BRIGHTNESS_THRESHOLD, shared with
## guest.gd) tint red; lit floor gets only a faint neutral
## wash so the overlay reads as on without hiding the
## station. Machine glow does not count, exactly as in
## the malus (fixture_brightness_at).
const LIGHTING_DARK_TINT := Color(0.90, 0.15, 0.15, 0.45)
const LIGHTING_LIT_TINT := Color(1.0, 1.0, 1.0, 0.06)
const BREACH_COLOR := Color(1.0, 0.85, 0.2, 0.9)
const MACHINE_ON_COLOR := Color("a3be8c")
## Off mask (Matt, 2026-12-16): same intensity as the worn mask.
## A worn machine is unpowered, so it draws darkened(0.55) =
## 0.45 grey; the off colour matches that exactly.
const MACHINE_OFF_COLOR := Color(0.45, 0.45, 0.45)
## Darkness (phase 3 step 5, 2026-12-14): the station is
## dark where no light reaches, SS13-overlay style — a
## near-black blue rect over floor and machines whose alpha
## is DARKNESS_ALPHA on an unlit tile, cut toward zero by
## the brightest light reaching the tile (see
## _draw_darkness). 0.55 keeps unlit machines readable as
## silhouettes without making a closed room look open;
## Matt to tune. The light glow itself is unchanged (alpha
## 0.6 * brightness, range 10 — his 2026-12-07 tuning).
const DARKNESS_ALPHA := 0.55
const DARKNESS_COLOR := Color(0.02, 0.03, 0.08)

## Shader-smoothed BFS lighting (Matt, 2026-12-14): the tile
## brightness/colour collect is encoded into a lightmap texture
## (one texel per tile, RGB = blended light colour, A =
## brightness; wall/closed-door/vent texels pre-filled with
## the borrowed-neighbour value the tile darkness used,
## window and space texels carrying the light that passes
## the glass) and two overlay
## passes sample it with bilinear filtering — glow under the
## machines, darkness over them — so gradients are smooth per
## pixel instead of stepping every 32px. A mask texture (R =
## station tile, G = glow-eligible floor/open-door tile) keeps
## space undarkened and walls unglowed; the mask is sampled
## nearest-neighbour, not bilinear (Matt playtest 2026-12-14):
## bilinear interpolated G 1->0 across the half-tile band along
## every wall, dimming the glow before it reached the wall.
## Nearest keeps floor glow full strength to the wall edge.
## R goes nearest with it — floor and wall are both R=1, so
## interior darkness is unaffected; only the hull edge hardens,
## which suits a station hull. Updates are
## incremental: each light's tile contributions are cached and
## only lights in range of a changed cell recompute (see
## _flush_lighting). USE_SHADER_LIGHTING is the A/B toggle:
## set it false and the old tile-stepped glow/darkness rects
## and cell-stepped agent tint return, for playtest comparison.
const USE_SHADER_LIGHTING := true
## Glow alpha at full brightness, the shader pass's copy of
## Matt's 0.6 tuning (the tile-stepped _draw_lights keeps its
## own literal; sim_service_lights checks they agree).
const GLOW_ALPHA := 0.6
## How far brightness is pushed through smoothstep before the
## glow/darkness/agent-tint maths: bilinear filtering smears
## half a tile across a wall into a dark room, and shaping
## tightens the gradient so the smear does not read as a leak.
## 0 = raw bilinear, 1 = full smoothstep (mid-tones darken,
## light radius reads smaller). Skipper pick; Matt to tune.
const LIGHTMAP_SMOOTHING := 0.5
## The lightmap shader, inline so there is no extra file to
## copy or preload path to get wrong. TEXTURE is the lightmap
## (the layer draws it as one station-sized rect); mode 0 is
## the glow pass, mode 1 the darkness pass.
const LIGHTMAP_SHADER_CODE := """
shader_type canvas_item;
uniform sampler2D mask_texture : filter_nearest, repeat_disable;
uniform float mode = 0.0;
uniform float glow_alpha = 0.6;
uniform float darkness_alpha_max = 0.55;
uniform vec4 darkness_color : source_color = vec4(0.02, 0.03, 0.08, 1.0);
uniform float smoothing = 0.5;
void fragment() {
	vec4 lightmap = texture(TEXTURE, UV);
	vec4 mask = texture(mask_texture, UV);
	float b = clamp(lightmap.a, 0.0, 1.0);
	b = mix(b, smoothstep(0.0, 1.0, b), smoothing);
	if (mode < 0.5) {
		COLOR = vec4(lightmap.rgb, glow_alpha * b * mask.g);
	} else {
		COLOR = vec4(darkness_color.rgb, darkness_alpha_max * (1.0 - b) * mask.r);
	}
}
"""

var grid: StationGrid
var rooms: RoomMap
var tool: int = Tool.NONE
## Which overlay view is shown. The room labels and the air
## tint used to be one view toggled by R; they are now separate
## views and R cycles through them (Matt, 2026-12-08; areas
## added 2026-12-15; quality and lighting 2026-12-18):
## rooms -> air -> areas -> quality -> lighting -> off ->
## rooms. There is no combined view. Default is ROOMS, the
## labels being the primary view.
enum Overlay { OFF, ROOMS, AIR, AREAS, QUALITY, LIGHTING }
var overlay_mode: int = Overlay.ROOMS
## Lighting-overlay cache: floor cells split dark/lit,
## rebuilt only when tiles, doors, machines or the lightmap
## change (the dirty flag), never per redraw — a redraw
## just paints these two lists. See
## _rebuild_lighting_overlay_cache.
var _lighting_dark_cells: Array[Vector2i] = []
var _lighting_lit_cells: Array[Vector2i] = []
var _lighting_overlay_dirty := true
## The room the hours panel is open on, by cell (rooms are
## rebuilt on every edit, cells are stable), outlined in
## the ROOMS overlay. (-1,-1) = no panel open. Main sets it.
var _selected_room_cell := Vector2i(-1, -1)
## Facing of the current placement tool (0=N, 1=E, 2=S, 3=W,
## clockwise from north). EAST is the default: a rotatable fixture
## — any multi-tile machine whose base size is not square: bed,
## medical bed, holovision, crew bunk, wine rack, sofa, dresser,
## gourmet kitchen, liquor shelf, elegant table — extends right
## from the anchor. [X] cycles it; changing tool resets it to the
## tool's default facing.
var _tool_facing: int = StationGrid.Facing.EAST
var _poster_variant := 0  # index into POSTER_TEXTURES; randomised on tool select, rotate steps it
var _barsign_variant := 0  # index into BARSIGN_TEXTURES, same rule
## Licence locks, pushed by Main (see _push_machine_locks):
## Machine -> bool (true = unlocked). A machine absent from the
## dict was never gated and is always unlocked.
var _machine_locks := {}
var _tool_locks := {}  # Tool -> bool, for non-machine gated tools (wall clock decor, floor/wall variants)

## Economy hooks, set by Main in setup(). Main owns the credits;
## the view only asks to spend or refund, and never holds a balance.
## If they are not set, building is free (safe fallback for tests).
var _spend: Callable
var _give_refund: Callable

var _painting := false
var _erasing := false  # true while right mouse button is held
var _last_cell := Vector2i.ZERO
var _last_mouse_pos := Vector2.ZERO  # for sampling the erase drag path (see _pick_cell)
var _hover := Vector2i(-1, -1)
var _picked_wall_light := false  # last _pick_cell resolved to a wall light (rendered sprite), not a machine sharing its cell
var _shuttles: ShuttleSystem  # docked shuttles, drawn in the space outside their airlock door
var _approaching_raiders: Array = []  # Main's approaching raider ships (same Array object, so the view sees them advance); each has a "centre" pixel position to draw at
var _power: StationPower = null  # power system, for greying out machines that are off or unpowered
var _laser_bolts: Array = []  # active laser bolts: {"from": Vector2, "to": Vector2, "ttl": float, "color": Color}; a bolt is a visual only, it does no damage
## Incremental lightmap state (see USE_SHADER_LIGHTING).
## _light_cache: anchor -> {on, powered, worn, colour,
## intensity, lit} per light source (fixture or emissive
## machine), lit being its cached light_tiles/emission_tiles
## contributions (empty while off/unpowered/worn). _cell_lights is
## the reverse index, cell -> anchors whose lit covers it, so
## recompositing a cell touches only the lights reaching it.
## _own_* are the composited per-cell values (brightness MAX,
## colour blended by contribution); _texel_* are what the
## lightmap texture holds — own values, with wall/closed-
## door/vent cells borrowing their brightest neighbour —
## and what agent tint
## bilinear-samples. _dirty_cells collects tile/door changes
## between flushes; _light_set_dirty asks for a full light-set
## rescan after machine changes. _layers are the child draw
## layers (glow, machines, darkness, top) sandwiching the
## machine draw, because a shader cannot apply to part of one
## canvas item's _draw.
var _light_override_active := false  # event light override (solar flare / red alert, Matt 2026-12-16)
var _light_override_color := Color.WHITE  # hue substituted for every light fixture while active; stored per-light colours are never written, so clearing restores them exactly
var _light_cache: Dictionary = {}
var _cell_lights: Dictionary = {}
var _own_brightness := PackedFloat32Array()
var _own_colour := PackedColorArray()
var _texel_brightness := PackedFloat32Array()
var _texel_colour := PackedColorArray()
var _dirty_cells: Dictionary = {}
var _light_set_dirty := true
var _lightmap_image: Image
var _mask_image: Image
var _lightmap_texture: ImageTexture
var _mask_texture: ImageTexture
var _glow_material: ShaderMaterial
var _darkness_material: ShaderMaterial
var _layers: Array[Node2D] = []
## Animation clock (seconds since the view started): strip frames
## are picked from it, so it advances on every _process call — not
## only while laser bolts are alive (see _process).
var _anim_time := 0.0
## Last drawn global animation tick per active fps (fps -> tick),
## so _process only redraws when the shared tick advances instead
## of every frame. All machines change frame simultaneously on
## the tick; only their starting frame is offset per anchor cell
## (see _anim_offset) (Matt, 2026-12-14).
var _last_strip_ticks := {}
## Cached animated cells: [cell, frames, fps] for every placed
## animated machine anchor, open vent, broken wall and animated
## blueprint, so
## the per-frame frame check iterates only what can change.
## Rebuilt lazily when _anim_cells_dirty is set by the grid
## signal handlers (tiles/machines/doors/blueprints).
var _anim_cells: Array = []
var _anim_cells_dirty := true
var _off_sprite_states := {}  # anchor -> effective-on bool for off_texture machines; polled for power flips (power has no signal)

## Laser bolt colours, one per shooter (Matt, 2026-12-08):
## staff fire blue, the trader fires green, raiders fire red.
## These are the glow colours; the white-hot core is the same
## for all three. The shades are Skipper's picks.
const BOLT_COLOR_STAFF := Color(0.3, 0.6, 1.0)
const BOLT_COLOR_TRADER := Color(0.3, 1.0, 0.4)
const BOLT_COLOR_RAIDER := Color(1.0, 0.3, 0.3)

## A laser bolt lasts BOLT_LIFETIME seconds: long enough to see,
## short enough that a volley does not linger on screen.
const BOLT_LIFETIME := 0.15

## Laser lighting (Matt, 2026-12-14): a bolt is a solid line
## from source to endpoint, and it lights what it passes. The
## floor effect is a line glow — layered translucent lines in
## the bolt colour, widest and faintest first, under the
## white-hot core — rather than an entry in the darkness
## layer's brightness map: a bolt lives 0.15s, so folding it
## into _collect_lights would mean a full redraw collect per
## bolt frame for a wash the glow already draws. Widths are
## pixels (a tile is 32): the widest wash spans three tiles,
## so the beam visibly lights the floor beside it even in a
## lit room, and each layer's alpha is multiplied by the
## bolt's fade. Strengthened 2026-12-19 (Matt: the lighting
## effect was too weak): widths 64/40/24/12/5 ->
## 96/64/40/20/8 and alphas 0.05/0.08/0.12/0.20/0.40 ->
## 0.10/0.16/0.24/0.36/0.55, roughly double per layer. The
## stacked layers composite to ~0.84 alpha on the beam
## itself (was ~0.63) before the unchanged 2px white-hot
## core draws over them, so the core stays readable while
## the colour wash is obvious in lit and dark rooms alike.
## Skipper tuning picks; Matt to tune.
const BOLT_GLOW_WIDTHS := [96.0, 64.0, 40.0, 20.0, 8.0]
const BOLT_GLOW_ALPHAS := [0.10, 0.16, 0.24, 0.36, 0.55]
const BOLT_CORE_WIDTH := 2.0
## Agents near a live bolt take its colour (Matt, 2026-12-14:
## "make sure it affects agents"). Within BOLT_LIGHT_RADIUS
## pixels of the beam segment (72px = 2.25 tiles, beyond the
## widest glow layer's 48px half-width, so an agent at the
## wash's edge is still lit) the agent tint lerps from its
## ambient light tint toward the bolt colour, strength
## BOLT_LIGHT_STRENGTH at the beam itself — the shooter and
## target at the endpoints get the strongest tint, as
## intended — falling off with the square of the remaining
## radius fraction and scaled by the bolt's fade, so the
## tint dies with the bolt. Strengthened 2026-12-19 with the
## glow: radius 48 -> 72, strength 0.85 -> 0.95. 0.95
## rather than 1.0 keeps a sliver of the ambient tint (and
## the sprite's own shading) in even a point-blank wash.
## Skipper tuning picks.
const BOLT_LIGHT_RADIUS := 72.0
const BOLT_LIGHT_STRENGTH := 0.95


## One child draw layer of the view. The parent draws the
## base tiles; layers draw after it in tree order — glow
## (shader), machines/blueprints/mess, darkness (shader),
## then overlay/shuttles/lasers/preview — which is the old
## monolithic _draw order split across canvas items so the
## two shader passes can sandwich the machine draw. Agents
## are Main's nodes added after the view, so they still draw
## over every layer. Layers take no input; the parent does.
enum LayerMode { GLOW, MACHINES, DARKNESS, TOP }
class DrawLayer:
	extends Node2D
	var view: StationView
	var mode: int
	func _draw() -> void:
		if view != null:
			view._draw_layer(self, mode)


func setup(station_grid: StationGrid, room_map: RoomMap, spend: Callable, give_refund: Callable, shuttle_system: ShuttleSystem = null, power_system: StationPower = null) -> void:
	grid = station_grid
	rooms = room_map
	_spend = spend
	_give_refund = give_refund
	_shuttles = shuttle_system
	_power = power_system
	_create_lighting_layers()
	grid.tiles_changed.connect(_on_tiles_changed)
	grid.door_state_changed.connect(_on_door_state_changed)
	grid.machines_changed.connect(_on_machines_changed)
	grid.mess_changed.connect(request_redraw)
	grid.blueprints_changed.connect(_on_blueprints_changed)
	rooms.rooms_changed.connect(request_redraw)
	_rebuild_lighting_full()
	request_redraw()


## Redraw the view and every draw layer. Main calls this
## instead of queue_redraw, which would only redraw the
## parent's base tiles and leave the layers stale.
func request_redraw() -> void:
	queue_redraw()
	for layer in _layers:
		layer.queue_redraw()


## Tile edits (painted/erased/broken walls and doors) can
## reroute light: mark the cells dirty for the incremental
## flush, which recomputes only lights in range of them.
func _on_tiles_changed(cells: Array) -> void:
	_mark_lighting_dirty(cells)
	_lighting_overlay_dirty = true
	_anim_cells_dirty = true
	request_redraw()


## A door opening or closing lets light spill or stops it
## (open doors pass light): same incremental path as a tile
## edit. Doors toggle constantly as agents walk, which is
## exactly why the flush is incremental and coalesced.
func _on_door_state_changed(cells: Array) -> void:
	_mark_lighting_dirty(cells)
	_lighting_overlay_dirty = true
	_anim_cells_dirty = true
	request_redraw()


## Machine changes can add/remove a light or flip one on/off
## (payload [] for a power toggle, footprint otherwise):
## rescan the light set at the next flush.
func _on_machines_changed(_cells: Array) -> void:
	_light_set_dirty = true
	_lighting_overlay_dirty = true
	_anim_cells_dirty = true
	request_redraw()


## Blueprint changes can add or remove an animated ghost: the
## animated-cell cache rescans at the next frame check.
func _on_blueprints_changed(_cells: Array) -> void:
	_anim_cells_dirty = true
	request_redraw()


## Main hands over its approaching raider ships after setup. The
## view stores the same Array object, so it sees Main advance each
## ship's "centre" every frame and draws the ship there.
func set_approaching_raider_ships(ships: Array) -> void:
	_approaching_raiders = ships


## Event light override (solar flares, red alert): while
## active, every light fixture emits the override hue instead
## of its stored colour — intensity and on/off untouched,
## emissive machine glow untouched, and the stored per-light
## colours are never written, so clearing the override
## restores the player's colours exactly (Matt 2026-12-16).
## Main owns priority (red alert over flare) and timing; the
## view only renders the current override. The cached light
## state compares _source_colour, so flipping the override
## recomputes fixture colours at the next flush on its own.
func set_light_override(color: Color, active: bool) -> void:
	if _light_override_active == active and (not active or _light_override_color == color):
		return
	_light_override_active = active
	_light_override_color = color
	request_redraw()


func light_override_active() -> bool:
	return _light_override_active


## Effective colour of a light fixture: the override hue
## while an event override runs, else its stored colour.
func effective_light_color(anchor: Vector2i) -> Color:
	if _light_override_active:
		return _light_override_color
	return grid.light_color(anchor)


## Main points this at the room-hours panel's room (or
## (-1,-1) when the panel closes); the ROOMS overlay
## outlines that room so the panel's subject is visible.
func set_selected_room_cell(cell: Vector2i) -> void:
	_selected_room_cell = cell
	request_redraw()


## Per-cell starting-frame offset in [0, frames): a deterministic
## integer hash of the anchor cell, so a machine's offset is
## stable across redraws and rebuilds (same cell, same offset,
## forever) while neighbouring machines start on unrelated
## frames. Without this every identical machine showed the same
## frame at the same moment (Matt, 2026-12-14). The hash is
## explicit arithmetic, not hash(), so the Python sim mirrors it
## exactly.
func _anim_offset(cell: Vector2i, frames: int) -> int:
	var h: int = (cell.x * 374761393 + cell.y * 668265263) & 0xffffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0xffffffff
	h = h ^ (h >> 16)
	return (h & 0xffff) % frames


## The animation frame for a strip at `cell` right now: the
## shared global tick plus the cell's starting-frame offset,
## (floor(time * fps) + offset(cell)) mod frames. Every machine
## advances on the same tick boundaries; only the frame each one
## starts on differs (Matt, 2026-12-14).
func _anim_frame(cell: Vector2i, frames: int, fps: float) -> int:
	if frames <= 1 or fps <= 0.0:
		return 0
	return (int(_anim_time * fps) + _anim_offset(cell, frames)) % frames


## Rescan the animated cells: placed machine anchors whose strip
## has frames > 1, open vents, broken walls, and animated
## blueprints (ghosts
## animate with the starting-frame offset their anchor cell will
## have once built). Runs only after a grid signal marked the
## cache dirty, never per frame. The cache now only records
## which fps values are active, for the global-tick redraw check.
## Effective on state for sprite selection: switched on AND
## powered AND not worn. Anything else draws the off sprite
## where one exists (Matt, 2026-12-16).
func _machine_effectively_on(anchor: Vector2i) -> bool:
	if not grid.is_machine_on(anchor) or grid.is_worn(anchor):
		return false
	return _power == null or _power.is_powered(anchor)


## Power allocation has no signal, so poll the effective-on
## state of off-sprite machines once a frame (one pass over
## machine anchors, strip lookup only): a flip dirties the
## anim cache and redraws, so losing power swaps in the off
## sprite and regaining it rejoins the animation cache.
func _poll_off_sprite_power() -> void:
	if grid == null:
		return
	var seen := {}
	for anchor_v in grid.machine_anchors():
		var anchor: Vector2i = anchor_v
		var machine := grid.get_machine(anchor)
		if not MACHINE_STRIP_TEXTURES.has(machine):
			continue
		var strip: Dictionary = MACHINE_STRIP_TEXTURES[machine]
		if not strip.has("off_texture"):
			continue
		var effective := _machine_effectively_on(anchor)
		seen[anchor] = effective
		if bool(_off_sprite_states.get(anchor, effective)) != effective:
			_anim_cells_dirty = true
			request_redraw()
	_off_sprite_states = seen


func _rebuild_anim_cells() -> void:
	_anim_cells.clear()
	_anim_cells_dirty = false
	if grid == null:
		return
	for anchor_v in grid.machine_anchors():
		var anchor: Vector2i = anchor_v
		var machine := grid.get_machine(anchor)
		if MACHINE_STRIP_TEXTURES.has(machine):
			var strip: Dictionary = MACHINE_STRIP_TEXTURES[machine]
			var frames: int = int(strip["frames"])
			# A machine drawing its static off sprite (switched
			# off, unpowered, or worn) does not animate, so it
			# stays out of the cache; toggling/repair emits
			# machines_changed and power flips are polled in
			# _process, both marking the cache dirty, so it
			# rejoins when effectively on again.
			if frames > 1 and not (strip.has("off_texture") and not _machine_effectively_on(anchor)):
				_anim_cells.append([anchor, frames, float(strip["fps"])])
	for c_v in grid.candle_cells():
		var candle_cell: Vector2i = c_v
		_anim_cells.append([candle_cell, maxi(1, int(CANDLE_TEXTURE.get_width()) / TILE_SIZE), CANDLE_FPS])
	for c in grid.non_space_cells():
		if grid.get_tile(c) == StationGrid.Tile.VENT and grid.is_door_open(c):
			_anim_cells.append([c, _vent_open_frames(), VENT_OPEN_FPS])
		elif grid.get_tile(c) == StationGrid.Tile.WALL and grid.is_wall_broken(c):
			_anim_cells.append([c, BROKEN_WALL_FRAMES, BROKEN_WALL_FPS])
	for anchor_v in grid.decor_anchors():
		var anchor2: Vector2i = anchor_v
		var entry2: Dictionary = grid.decor_at(anchor2)
		if int(entry2.get("kind", 0)) == StationGrid.Decor.BARSIGN:
			var tex3: Texture2D = BARSIGN_TEXTURES[int(entry2.get("variant", 0)) % BARSIGN_TEXTURES.size()]
			var frames2 := maxi(1, int(tex3.get_width()) / 64)
			if frames2 > 1:
				_anim_cells.append([anchor2, frames2, BARSIGN_FPS])
	for c_v in grid.blueprint_cells():
		var c: Vector2i = c_v
		var bp: Dictionary = grid.blueprint_at(c)
		var machine: int = int(bp["machine"])
		if MACHINE_STRIP_TEXTURES.has(machine):
			var strip: Dictionary = MACHINE_STRIP_TEXTURES[machine]
			var frames: int = int(strip["frames"])
			if frames > 1:
				_anim_cells.append([c, frames, float(strip["fps"])])


## The shared animation tick for each active fps right now
## (fps -> floor(time * fps)). Frame changes are simultaneous
## for every machine on that fps; per-cell offsets only pick
## which frame each machine shows. The placement preview's fps
## rides along when the tool's machine is animated, so the ghost
## keeps animating even with nothing placed yet.
func _strip_ticks_now() -> Dictionary:
	if _anim_cells_dirty:
		_rebuild_anim_cells()
	var out := {}
	for entry_v in _anim_cells:
		var entry: Array = entry_v
		var fps: float = float(entry[2])
		out[fps] = int(_anim_time * fps)
	if tool == Tool.BARSIGN:
		out[BARSIGN_FPS] = int(_anim_time * BARSIGN_FPS)
	if TOOL_FIXTURE.has(tool) and grid != null and grid.in_bounds(_hover):
		var machine: int = TOOL_FIXTURE[tool]
		if MACHINE_STRIP_TEXTURES.has(machine):
			var strip: Dictionary = MACHINE_STRIP_TEXTURES[machine]
			var frames: int = int(strip["frames"])
			if frames > 1:
				var fps: float = float(strip["fps"])
				out[fps] = int(_anim_time * fps)
	return out


## True when the shared animation tick has advanced since the
## last check, and records the new ticks: _process redraws only
## on true, so animated strips cost one redraw per tick (6/s)
## instead of one per rendered frame.
func _strip_frame_changed() -> bool:
	var now := _strip_ticks_now()
	if now != _last_strip_ticks:
		_last_strip_ticks = now
		return true
	return false


func _process(delta: float) -> void:
	# The animation clock advances on EVERY frame, even when no
	# laser bolt is alive: strip frames are picked from it, so if
	# it only advanced inside the bolt branch below, an animated
	# strip would freeze whenever the player is not being shot at.
	_anim_time += delta
	# Lighting poll: power allocation has no signal, and the
	# inspector's colour/intensity setters emit none either, so
	# once a frame the flush compares each cached light's
	# on/powered/colour/intensity state and recomputes only
	# the ones that changed. Clean frames cost one comparison
	# per light and no redraw.
	if _flush_lighting():
		_lighting_overlay_dirty = true
		request_redraw()
	_poll_off_sprite_power()
	# Only redraw when a displayed strip frame actually changed:
	# redrawing every frame would rebuild the whole station view
	# 60 times a second for nothing. With no strips — or no
	# animated strip — this is a no-op.
	if _strip_frame_changed():
		request_redraw()
	# Laser bolts fade fast: tick them down and redraw while any
	# are alive, so a bolt appears and vanishes on its own. When
	# no bolt is active this is a no-op (no redraw).
	if _laser_bolts.is_empty():
		return
	for i in range(_laser_bolts.size() - 1, -1, -1):
		_laser_bolts[i]["ttl"] = float(_laser_bolts[i]["ttl"]) - delta / Engine.time_scale
		if float(_laser_bolts[i]["ttl"]) <= 0.0:
			_laser_bolts.remove_at(i)
	request_redraw()


## Draw a laser bolt from `from_pos` to `to_pos` for BOLT_LIFETIME
## seconds, in `color` (the glow; the core is white for all). Called
## by Main when someone shoots: a staff member at a rat (`to_pos`
## is the rat on a hit, or a wall point in a ~30 degree arc around
## the rat on a miss), the trader at a raider, or a raider at a
## guest or staff member. The bolt is a visual only. Defaults to
## raider red, the original colour.
func add_laser_bolt(from_pos: Vector2, to_pos: Vector2, color: Color = BOLT_COLOR_RAIDER) -> void:
	_laser_bolts.append({"from": from_pos, "to": to_pos, "ttl": BOLT_LIFETIME, "color": color})
	request_redraw()


## Cost of the currently selected tool, 0 for erase (it refunds) and
## for toggles, which are free. Used by Main for the HUD price list.
func tool_cost(tool_id: int = -1) -> int:
	# The UI menu prices any tool (tool_cost_for), not just the
	# current one; the default keeps the old callers working.
	var t: int = tool if tool_id < 0 else tool_id
	match t:
		Tool.FLOOR, Tool.WALL, Tool.DOOR, Tool.STAFF_DOOR:
			return TILE_COST[tool_tile(t)]
		Tool.WINDOW:
			return WINDOW_COST
		Tool.REINFORCED_WINDOW:
			return REINFORCED_WINDOW_COST
		Tool.POSTER:
			return POSTER_COST
		Tool.BARSIGN:
			return BARSIGN_COST
		Tool.VENT:
			return VENT_COST
		Tool.CHECKERED_FLOOR, Tool.CARPETED_FLOOR, Tool.CASINO_FLOOR, Tool.LAMINATED_FLOOR, Tool.REINFORCED_FLOOR:
			return FLOOR_VARIANT_COST[t]
		Tool.POLISHED_WALL:
			return POLISHED_WALL_COST
		Tool.CLOCK:
			return CLOCK_COST
		Tool.LIFE_SUPPORT, Tool.BED, Tool.BASIC_TABLE, Tool.GENERATOR, Tool.KITCHEN, Tool.VENDING, Tool.MEDICAL_BED, Tool.MEDICAL_VENDING, Tool.HOLOVISION, Tool.SABACC, Tool.HOLO_CHESS, Tool.TELESCOPE, Tool.CHAIR, Tool.REACTOR, Tool.PLANT, Tool.CREW_BUNK, Tool.REC_CONSOLE, Tool.TOILET, Tool.SHOWER, Tool.NIGHTSTAND, Tool.LAMP, Tool.ROOM_PHONE, Tool.DRESSER, Tool.DOUBLE_BED, Tool.GOURMET_KITCHEN, Tool.ELEGANT_CHAIR, Tool.ELEGANT_TABLE, Tool.SOFA, Tool.FERN, Tool.FOUNTAIN, Tool.BAR, Tool.BEER_FRIDGE, Tool.BARSTOOL, Tool.WINE_RACK, Tool.LIQUOR_SHELF, Tool.JUKEBOX, Tool.LARGE_TABLE, Tool.BOOTH, Tool.REFRIGERATOR, Tool.LIFE_SUPPORT_MK_II, Tool.WALL_LIGHT, Tool.SUIT_RACK, Tool.FUEL_PUMP, Tool.FUEL_TANK, Tool.LARGE_FUEL_TANK, Tool.VERY_LARGE_FUEL_TANK, Tool.TRASHCAN, Tool.COFFEE, Tool.CAT_BED, Tool.MOUSETRAP, Tool.CAT_TOY, Tool.CRYOPOD, Tool.CANDLE, Tool.NUTS:
			return MACHINE_COST[TOOL_FIXTURE[t]]
	return 0


func tool_tile(tool_id: int) -> int:
	match tool_id:
		Tool.FLOOR:
			return StationGrid.Tile.FLOOR
		Tool.WALL:
			return StationGrid.Tile.WALL
		Tool.DOOR:
			return StationGrid.Tile.DOOR
		Tool.STAFF_DOOR:
			return StationGrid.Tile.STAFF_DOOR
		Tool.WINDOW, Tool.REINFORCED_WINDOW:
			return StationGrid.Tile.WINDOW
		Tool.VENT:
			return StationGrid.Tile.VENT
	return StationGrid.Tile.SPACE


func set_tool(new_tool: int) -> void:
	if _is_tool_locked(new_tool):
		# A machine whose tier licence is not yet owned: the tool
		# cannot be picked at all — hotkey or Building tab, both
		# come through here. The note tells the player where to
		# get it.
		build_note.emit("Locked — buy the licence from a trader.")
		return
	tool = new_tool
	# Reset the facing to the tool's default: EAST for a wide or
	# square fixture, SOUTH for a tall one (see
	# StationGrid.default_facing). A non-machine tool has no
	# fixture and just resets to EAST.
	_tool_facing = StationGrid.Facing.EAST
	# Decor: a random variant when the tool is first selected
	# (Matt, 2026-12-27); rotate then walks them in order.
	if new_tool == Tool.POSTER:
		_poster_variant = randi() % POSTER_TEXTURES.size()
	elif new_tool == Tool.BARSIGN:
		_barsign_variant = randi() % BARSIGN_TEXTURES.size()
	if TOOL_FIXTURE.has(new_tool):
		_tool_facing = StationGrid.default_facing(TOOL_FIXTURE[new_tool])
	tool_changed.emit(tool)
	request_redraw()


## Licence locks, pushed by Main (see _push_machine_locks): a
## gated machine maps to whether its tier is owned. A machine
## absent from the dict was never gated and is always unlocked.
func set_machine_locks(locks: Dictionary) -> void:
	_machine_locks = locks.duplicate()
	request_redraw()


func set_tool_locks(locks: Dictionary) -> void:
	_tool_locks = locks.duplicate()
	request_redraw()


func _is_tool_locked(tool_id: int) -> bool:
	if _tool_locks.has(tool_id):
		return not bool(_tool_locks[tool_id])
	if not TOOL_FIXTURE.has(tool_id):
		return false
	var fixture: int = TOOL_FIXTURE[tool_id]
	if not _machine_locks.has(fixture):
		return false
	return not bool(_machine_locks[fixture])


func tool_name() -> String:
	if tool == Tool.NONE:
		return "No tool"
	var n := String(Tool.keys()[tool]).capitalize()
	if tool == Tool.POSTER:
		n += " %d/%d" % [_poster_variant + 1, POSTER_TEXTURES.size()]
	elif tool == Tool.BARSIGN:
		n += " %d/%d" % [_barsign_variant + 1, BARSIGN_TEXTURES.size()]
	if TOOL_FIXTURE.has(tool) and StationGrid.is_rotatable(TOOL_FIXTURE[tool]):
		var facing_name := "vertical" if _tool_facing == StationGrid.Facing.NORTH or _tool_facing == StationGrid.Facing.SOUTH else "horizontal"
		n += " (%s)" % facing_name
	return n


# --- Input ---------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if grid == null:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		# Only the four basic tools have hotkeys (Matt,
		# 2026-12-09): floor, wall, door, staff door by
		# default 1-4, rebindable in Menu > Hotkeys (Matt,
		# 2026-12-23). Every other machine is picked from
		# the Building menu only.
		if HotkeyBindings.matches(event, "tool_floor"):
			set_tool(Tool.FLOOR)
		elif HotkeyBindings.matches(event, "tool_wall"):
			set_tool(Tool.WALL)
		elif HotkeyBindings.matches(event, "tool_door"):
			set_tool(Tool.DOOR)
		elif HotkeyBindings.matches(event, "tool_staff_door"):
			set_tool(Tool.STAFF_DOOR)
		elif HotkeyBindings.matches(event, "overlay"):
			# Cycle the overlay views: rooms -> air ->
			# areas -> quality -> lighting -> off ->
			# rooms. No note: the view itself shows
			# which one is on.
			overlay_mode = (overlay_mode + 1) % 6
			overlay_changed.emit(overlay_mode)
			request_redraw()
		elif HotkeyBindings.matches(event, "rotate"):
			# Rotate the placement 90° clockwise (N -> E -> S
			# -> W -> N). Only the rotatable fixtures (any
			# multi-tile machine whose base size is not
			# square) have a footprint that changes (sabacc,
			# reactor, double bed, fern and fountain are
			# square, everything else is 1x1), but the facing
			# cycles for any machine tool — a 1x1 machine with
			# per-facing art (a chair) shows its direction in
			# the preview — and resets when the tool changes.
			if tool == Tool.POSTER or tool == Tool.BARSIGN:
				# Rotate walks decor variants in order (the
				# facing never changes: south face only).
				if tool == Tool.POSTER:
					_poster_variant = (_poster_variant + 1) % POSTER_TEXTURES.size()
					build_note.emit("Poster %d/%d" % [_poster_variant + 1, POSTER_TEXTURES.size()])
				else:
					_barsign_variant = (_barsign_variant + 1) % BARSIGN_TEXTURES.size()
					build_note.emit("Bar sign %d/%d" % [_barsign_variant + 1, BARSIGN_TEXTURES.size()])
			elif tool == Tool.WALL_LIGHT and grid != null:
				# Rotate cycles only walls the hovered cell can
				# mount on; with none, plain cycle (placement
				# stays invalid until a wall is adjacent).
				var valid := grid.wall_light_valid_facings(_hover)
				if valid.is_empty():
					_tool_facing = (_tool_facing + 1) % 4
				else:
					var current := grid.wall_light_facing(_hover, _tool_facing)
					_tool_facing = valid[(valid.find(current) + 1) % valid.size()]
			else:
				_tool_facing = (_tool_facing + 1) % 4
			if TOOL_FIXTURE.has(tool):
				var what := String(Tool.keys()[tool]).capitalize()
				var facing_names := ["north", "east", "south", "west"]
				build_note.emit("%s: facing %s" % [what, facing_names[_tool_facing]])
			tool_changed.emit(tool)
			request_redraw()

	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				_last_mouse_pos = get_local_mouse_position()
				# With no tool, the click picks what is rendered
				# under the cursor (a wall light's offset sprite
				# resolves to its floor cell); with a tool, the
				# raw cell is the placement target.
				_last_cell = _pick_cell(_last_mouse_pos) if tool == Tool.NONE else _mouse_cell()
				# Right-click drops a selected tool; with no tool
				# it erases instead (click or drag, as before).
				if event.button_index == MOUSE_BUTTON_RIGHT:
					if tool != Tool.NONE:
						set_tool(Tool.NONE)
						_painting = false
						_erasing = false
						return
					_erasing = true
					_painting = true
					_apply(_last_cell, true)
					return
				# Left click from here on.
				_erasing = false
				if tool == Tool.NONE:
					# No tool: an agent opens the inspector, a
					# machine or door toggles, empty space closes
					# it. Main owns the agent check (the view
					# cannot see agents), so the click goes there.
					# A double-click is the second press of the
					# pair (the first press already fired
					# agent_clicked, so the inspector is open by
					# the time Main sees this): it locks the
					# camera to the agent instead of repeating
					# the single-click action.
					if event.double_click:
						agent_double_clicked.emit(_last_cell)
					else:
						agent_clicked.emit(_last_cell)
					return
				_painting = true
				_apply(_last_cell, true)
			else:
				_painting = false

	elif event is InputEventMouseMotion:
		var cell := _mouse_cell()
		if cell != _hover:
			_hover = cell
			request_redraw()
		if _painting and _erasing:
			# Erase drag: sample the cursor path every 8px and
			# pick each sample, so dragging across a wall
			# light's rendered sprite erases the light, not the
			# wall under the sprite, and fast drags skip
			# nothing.
			var pos := get_local_mouse_position()
			var steps := maxi(1, int(ceil(_last_mouse_pos.distance_to(pos) / 8.0)))
			for i in range(1, steps + 1):
				var picked := _pick_cell(_last_mouse_pos.lerp(pos, float(i) / steps))
				if picked != _last_cell:
					_apply(picked, false)
					_last_cell = picked
			_last_mouse_pos = pos
		elif _painting and cell != _last_cell:
			# Fill in cells skipped by fast mouse movement.
			for c in _cells_between(_last_cell, cell):
				_apply(c, false)
			_last_cell = cell


func _mouse_cell() -> Vector2i:
	return Vector2i((get_local_mouse_position() / TILE_SIZE).floor())


## The rect a wall light's sprite actually renders in: its
## floor cell shifted by WALL_LIGHT_FACE_OFFSETS into the wall
## face. _draw_machine_art applies the same offset, so picking
## and drawing share one geometry (WALL_LIGHT_PICK_RECT).
func _wall_light_render_rect(anchor: Vector2i, facing: int) -> Rect2:
	var rect := Rect2(Vector2(anchor) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
	if facing >= 0 and facing < 4:
		rect.position += WALL_LIGHT_FACE_OFFSETS[facing]
	return rect


## Resolve a cursor position to the cell a no-tool click acts
## on (toggle/inspector/erase). A wall light renders offset
## into the wall face, so a click on the rendered sprite — up
## to 20px into the wall tile — must act on the light's floor
## cell, not the wall under the sprite (Matt, 2026-12-27).
## Sprite-only (Matt, same day): the floor cell never hits
## the light — that click belongs to a machine sharing the
## cell, or the room. Placed lights and wall-light blueprint ghosts
## (drawn offset the same way) both resolve. When rects
## overlap — corner lights, or a sprite over a neighbour's
## cell — the nearest rendered centre wins. Everything else
## picks its raw cell: posters/bar signs render exactly on
## their wall tiles, so decor erase already maps 1:1 and
## needs no offset resolution.
func picked_wall_light() -> bool:
	return _picked_wall_light


func _pick_cell(pos: Vector2) -> Vector2i:
	var cell := Vector2i((pos / TILE_SIZE).floor())
	_picked_wall_light = false
	if grid == null:
		return cell
	var best := cell
	var best_dist := INF
	var seen: Array[Vector2i] = []
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var c := cell + Vector2i(dx, dy)
			var anchor := Vector2i(-1, -1)
			var facing := -1
			if grid.has_wall_light(c):
				anchor = c
				facing = grid.wall_light_facing_at(c)
			else:
				var bp_anchor := grid.blueprint_anchor_for(c)
				if bp_anchor.x >= 0:
					var bp := grid.blueprint_at(bp_anchor)
					if int(bp.get("machine", StationGrid.Machine.NONE)) == StationGrid.Machine.WALL_LIGHT:
						anchor = bp_anchor
						facing = int(bp.get("facing", StationGrid.default_facing(StationGrid.Machine.WALL_LIGHT)))
			if anchor.x < 0 or seen.has(anchor):
				continue
			seen.append(anchor)
			var rect := _wall_light_render_rect(anchor, facing)
			# Sprite-only pick (WALL_LIGHT_SPRITE_ONLY_PICK):
			# only the rendered rect hits, never the floor cell.
			if rect.has_point(pos):
				var dist := pos.distance_squared_to(rect.get_center())
				if dist < best_dist:
					best_dist = dist
					best = anchor
					_picked_wall_light = true
	return best


## Cells on a straight line from a (exclusive) to b (inclusive).
func _cells_between(a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var steps := maxi(absi(b.x - a.x), absi(b.y - a.y))
	for i in range(1, steps + 1):
		var t := float(i) / steps
		out.append(Vector2i(Vector2(a).lerp(Vector2(b), t).round()))
	return out


## `is_press` is true only on the initial click, not while dragging.
func _apply(cell: Vector2i, is_press: bool) -> void:
	if _erasing:
		_erase(cell)
		return

	match tool:
		Tool.FLOOR, Tool.WALL:
			_paint_tile(cell, tool_tile(tool))
		Tool.DOOR, Tool.STAFF_DOOR:
			# Doors can only be cut into walls.
			if grid.get_tile(cell) == StationGrid.Tile.WALL:
				_paint_tile(cell, tool_tile(tool))
		Tool.WINDOW:
			_place_window(cell)
		Tool.REINFORCED_WINDOW:
			_place_reinforced_window(cell)
		Tool.VENT:
			_place_vent(cell)
		Tool.CHECKERED_FLOOR, Tool.CARPETED_FLOOR, Tool.CASINO_FLOOR, Tool.LAMINATED_FLOOR, Tool.REINFORCED_FLOOR:
			# A finish needs a floor to go on, like a door needs
			# a wall. The function itself guards too.
			if grid.get_tile(cell) == StationGrid.Tile.FLOOR:
				var variant: int = TOOL_FLOOR_VARIANT[tool]
				_paint_floor_variant(cell, variant)
		Tool.POLISHED_WALL:
			_paint_polished_wall(cell)
		Tool.POSTER:
			# Paid decor: charge only when the placement will land.
			if grid.can_place_decor(cell, 1) and _try_spend(POSTER_COST, "Poster"):
				grid.place_decor(cell, StationGrid.Decor.POSTER, _poster_variant, 1)
		Tool.BARSIGN:
			if grid.can_place_decor(cell, 2) and _try_spend(BARSIGN_COST, "Bar sign"):
				grid.place_decor(cell, StationGrid.Decor.BARSIGN, _barsign_variant, 2)
		Tool.CLOCK:
			if grid.can_place_decor(cell, 1) and _try_spend(CLOCK_COST, "Wall clock"):
				grid.place_decor(cell, StationGrid.Decor.CLOCK, 0, 1)
		Tool.LIFE_SUPPORT, Tool.BED, Tool.BASIC_TABLE, Tool.GENERATOR, Tool.KITCHEN, Tool.VENDING, Tool.MEDICAL_BED, Tool.MEDICAL_VENDING, Tool.HOLOVISION, Tool.SABACC, Tool.HOLO_CHESS, Tool.TELESCOPE, Tool.CHAIR, Tool.REACTOR, Tool.PLANT, Tool.CREW_BUNK, Tool.REC_CONSOLE, Tool.TOILET, Tool.SHOWER, Tool.NIGHTSTAND, Tool.LAMP, Tool.ROOM_PHONE, Tool.DRESSER, Tool.DOUBLE_BED, Tool.GOURMET_KITCHEN, Tool.ELEGANT_CHAIR, Tool.ELEGANT_TABLE, Tool.SOFA, Tool.FERN, Tool.FOUNTAIN, Tool.BAR, Tool.BEER_FRIDGE, Tool.BARSTOOL, Tool.WINE_RACK, Tool.LIQUOR_SHELF, Tool.JUKEBOX, Tool.LARGE_TABLE, Tool.BOOTH, Tool.REFRIGERATOR, Tool.LIFE_SUPPORT_MK_II, Tool.WALL_LIGHT, Tool.SUIT_RACK, Tool.FUEL_PUMP, Tool.FUEL_TANK, Tool.LARGE_FUEL_TANK, Tool.VERY_LARGE_FUEL_TANK, Tool.TRASHCAN, Tool.COFFEE, Tool.CAT_BED, Tool.MOUSETRAP, Tool.CAT_TOY, Tool.CRYOPOD, Tool.CANDLE, Tool.NUTS:
			_place_machine(cell, TOOL_FIXTURE[tool])


## Charge for a build, or say why not. Returns false when the player
## cannot afford it; the caller then does nothing, so a failed drag
## simply stops painting instead of placing a free tile.
func _try_spend(cost: int, what: String) -> bool:
	if cost <= 0:
		return true
	if not _spend.is_valid():
		return true
	if _spend.call(cost):
		return true
	build_note.emit("Not enough credits for %s (%dcr)" % [what, cost])
	return false


## PAID_WALL_ATTACHMENT_AUTO_ERASE (Matt, 2026-12-31): converting
## a wall (window/reinforced/door/vent, or painting floor over it)
## auto-erases paid decor, a mounted wall light and the polished
## finish at half refund instead of blocking the conversion. The
## caller charges for the conversion first, so an unaffordable
## click destroys nothing, then calls this before ordering the
## blueprint: the attachments come down at order time, not when
## staff finish, so set_tile can never destroy them silently.
## A vent keeps the polished finish (include_polished=false),
## matching set_tile. A still-pending wall-light order mounting
## on the wall is cancelled for a full refund instead: nothing
## was built yet, the same rule as erasing a blueprint. Returns
## the total credits handed back, for the build note.
func _auto_erase_wall_attachments(cell: Vector2i, include_polished: bool = true) -> int:
	var refunded := 0
	if grid.has_decor(cell):
		var decor_anchor := grid.decor_anchor_for(cell)
		var decor_kind := int(grid.decor_at(decor_anchor).get("kind", StationGrid.Decor.NONE))
		if decor_kind == StationGrid.Decor.CLOCK:
			refunded += _refund_amount(CLOCK_COST)
		elif decor_kind == StationGrid.Decor.POSTER:
			refunded += _refund_amount(POSTER_COST)
		elif decor_kind == StationGrid.Decor.BARSIGN:
			refunded += _refund_amount(BARSIGN_COST)
		grid.remove_decor(cell)  # either tile takes the whole sign
	for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var n: Vector2i = cell + dir
		if grid.has_wall_light(n) and grid.wall_light_wall_cell(n) == cell:
			refunded += _refund_amount(MACHINE_COST[StationGrid.Machine.WALL_LIGHT])
			grid.remove_wall_light(n)
		if grid.has_blueprint(n):
			var bp_anchor := grid.blueprint_anchor_for(n)
			if bp_anchor == n:
				var bp: Dictionary = grid.blueprint_at(bp_anchor)
				var dirs := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
				var facing := int(bp.get("facing", StationGrid.Facing.EAST))
				var mount_cell: Vector2i = n + dirs[facing] if facing >= 0 and facing < 4 else n
				if int(bp.get("machine", StationGrid.Machine.NONE)) == StationGrid.Machine.WALL_LIGHT and facing >= 0 and facing < 4 and mount_cell == cell:
					var bp_cost := int(bp.get("cost", 0))
					if bp_cost > 0 and _give_refund.is_valid():
						_give_refund.call(bp_cost)
					refunded += bp_cost
					grid.remove_blueprint(bp_anchor)
	if include_polished and grid.get_wall_variant(cell) == StationGrid.WallVariant.POLISHED:
		refunded += _refund_amount(POLISHED_WALL_COST)
		grid.set_wall_variant(cell, StationGrid.WallVariant.NONE)
	return refunded


func _refund_amount(cost: int) -> int:
	var amount := int(cost * REFUND_FRACTION)
	if amount > 0 and _give_refund.is_valid():
		_give_refund.call(amount)
	return amount


## PAINT_OVER_OVERLAY_HALF_REFUND (Matt, 2027-01-01): painting
## a wall over a machine removes the whole footprint, so every
## built surface overlay on any footprint segment (coffee, lamp,
## candle, nuts) is refunded half before remove_machine erases
## them. A still-pending overlay order on another segment is
## cancelled for a full refund instead: nothing was built yet,
## the same rule as erasing a blueprint. Returns credits back.
func _refund_surface_overlays_on_machine(cell: Vector2i) -> int:
	var refunded := 0
	for segment in grid.machine_footprint_cells(cell):
		var overlay := grid.surface_overlay_machine(segment)
		if overlay != StationGrid.Machine.NONE:
			refunded += _refund_amount(MACHINE_COST[overlay])
		if grid.has_blueprint(segment):
			var bp_anchor := grid.blueprint_anchor_for(segment)
			if bp_anchor == segment:
				var bp: Dictionary = grid.blueprint_at(bp_anchor)
				var bp_machine := int(bp.get("machine", StationGrid.Machine.NONE))
				if bp_machine == StationGrid.Machine.COFFEE or bp_machine == StationGrid.Machine.LAMP or bp_machine == StationGrid.Machine.CANDLE or bp_machine == StationGrid.Machine.NUTS:
					var bp_cost := int(bp.get("cost", 0))
					if bp_cost > 0 and _give_refund.is_valid():
						_give_refund.call(bp_cost)
					refunded += bp_cost
					grid.remove_blueprint(bp_anchor)
	return refunded


## Paint one tile, charging its price first. No charge when the tile
## is already that type, out of bounds, or unaffordable. Painting a
## wall over a floor tile that holds a machine destroys the machine,
## so refund half of it and half of any surface overlays on its
## footprint first instead of silently losing them. The
## tile does not appear at once: it is ordered as a blueprint, and
## a staff member builds it (see station_grid.gd). So the player
## pays for the materials now, and the work happens when a staff
## member gets to it.
func _paint_tile(cell: Vector2i, tile: int) -> void:
	if not grid.in_bounds(cell):
		return
	# Painting plain FLOOR over a variant floor clears the finish:
	# the finish is paint, and plain floor is the unpainted tile.
	# Clearing it is free (the paint is already spent).
	if tile == StationGrid.Tile.FLOOR and grid.get_tile(cell) == StationGrid.Tile.FLOOR and grid.get_floor_variant(cell) != StationGrid.FloorVariant.NONE:
		grid.set_floor_variant(cell, StationGrid.FloorVariant.NONE)
		request_redraw()
		return
	if grid.get_tile(cell) == tile:
		return
	if grid.has_blueprint(cell):
		return
	var what := String(StationGrid.Tile.keys()[tile]).capitalize()
	if not _try_spend(TILE_COST[tile], what):
		return
	var attachment_refund := 0
	if grid.get_tile(cell) == StationGrid.Tile.WALL and tile != StationGrid.Tile.WALL:
		attachment_refund = _auto_erase_wall_attachments(cell)
	var overlay_refund := 0
	if tile != StationGrid.Tile.FLOOR and grid.get_machine(cell) != StationGrid.Machine.NONE:
		overlay_refund = _refund_surface_overlays_on_machine(cell)
		_refund_amount(MACHINE_COST[grid.get_machine(cell)])
		grid.remove_machine(cell)
	if tile != StationGrid.Tile.FLOOR and grid.has_wall_light(cell):
		_refund_amount(MACHINE_COST[StationGrid.Machine.WALL_LIGHT])
		grid.remove_wall_light(cell)
	if grid.place_blueprint(cell, tile, StationGrid.Machine.NONE, TILE_COST[tile]):
		if attachment_refund > 0:
			build_note.emit("%s ordered — paid wall attachments auto-erased (%dcr back); a staff member will build it" % [what, attachment_refund])
		elif overlay_refund > 0:
			build_note.emit("%s ordered — surface overlays auto-erased (%dcr back); a staff member will build it" % [what, overlay_refund])
		else:
			build_note.emit("%s ordered — a staff member will build it" % what)


## Order a floor variant (a finish) on a tile. It requires a plain
## floor already there — it never builds the floor itself, exactly
## like a door requires a wall and then replaces it. The finish is
## ordered as a blueprint (1cr, the floor's own 1cr was paid when
## it was built), and a staff member builds it: the variant appears
## when the build finishes, not at once. Painting a different
## finish over a floor that already has one replaces it; painting
## the same finish again does nothing. It does not work on space,
## walls or doors: build the floor first, then finish it.
func _paint_floor_variant(cell: Vector2i, variant: int) -> void:
	if not grid.in_bounds(cell):
		return
	if grid.get_tile(cell) != StationGrid.Tile.FLOOR:
		build_note.emit("Variant floors are a finish on an existing floor — build the floor first")
		return
	if grid.has_blueprint(cell):
		return
	if grid.get_floor_variant(cell) == variant:
		return
	var what := String(Tool.keys()[tool]).capitalize()
	var cost: int = FLOOR_VARIANT_COST[tool]
	if not _try_spend(cost, what):
		return
	if grid.place_blueprint(cell, StationGrid.Tile.FLOOR, StationGrid.Machine.NONE, cost, StationGrid.Facing.EAST, variant):
		build_note.emit("%s ordered — a staff member will build it" % what)


## Order a polished finish on an existing wall: 3cr, as a blueprint
## a staff member builds, like a floor finish. It does not work on
## space — build the wall with the wall tool first.
func _paint_polished_wall(cell: Vector2i) -> void:
	if not grid.in_bounds(cell):
		return
	if grid.get_tile(cell) != StationGrid.Tile.WALL:
		build_note.emit("Polished walls are a finish on an existing wall — build the wall first")
		return
	if grid.has_blueprint(cell):
		return
	if grid.get_wall_variant(cell) == StationGrid.WallVariant.POLISHED:
		return
	if not _try_spend(POLISHED_WALL_COST, "Polished wall"):
		return
	if grid.place_blueprint(cell, StationGrid.Tile.WALL, StationGrid.Machine.NONE, POLISHED_WALL_COST, StationGrid.Facing.EAST, StationGrid.FloorVariant.NONE, StationGrid.WallVariant.POLISHED):
		build_note.emit("Polished wall ordered — a staff member will build it")


## Place one machine, charging its price first. Fails harmlessly on
## occupied or non-floor tiles, so dragging is safe, and charges
## nothing in that case. Like a tile, a machine is ordered as a
## blueprint and built by staff; it does not appear at once. A
## multi-tile machine (sabacc 2x2, holovision 2x1) needs every
## footprint tile free, and the blueprint is recorded on the anchor
## cell. A telescope needs a window to look through (see
## _telescope_has_window), and a staff-only machine (crew bunk,
## rec console) needs a staff room, or the click says why and
## charges nothing.
func _place_machine(cell: Vector2i, machine: int) -> void:
	if not grid.in_bounds(cell):
		return
	if machine == StationGrid.Machine.COFFEE:
		# Countertop: only on a table/bar tile, occupying that
		# surface segment (Matt, 2026-12-26).
		if not StationGrid.is_coffee_surface(grid.get_machine(cell)):
			build_note.emit("A coffee machine goes on a table or bar")
			return
		if grid.has_surface_overlay(cell) or grid.has_blueprint(cell):
			return
		if not _try_spend(MACHINE_COST[machine], "Coffee machine"):
			return
		if grid.place_blueprint(cell, StationGrid.Tile.FLOOR, machine, MACHINE_COST[machine], StationGrid.Facing.EAST):
			build_note.emit("Coffee machine ordered — a staff member will build it")
		return
	if machine == StationGrid.Machine.LAMP:
		# On a furniture segment, like coffee on a table
		# (Matt, 2026-12-30): table/bar/nightstand/dresser/
		# seat segment, one overlay per segment.
		if not StationGrid.is_lamp_surface(grid.get_machine(cell)):
			build_note.emit("A lamp goes on a table, bar, nightstand, dresser or seat")
			return
		if grid.has_surface_overlay(cell) or grid.has_blueprint(cell):
			return
		if not _try_spend(MACHINE_COST[machine], "Lamp"):
			return
		if grid.place_blueprint(cell, StationGrid.Tile.FLOOR, machine, MACHINE_COST[machine], StationGrid.Facing.EAST):
			build_note.emit("Lamp ordered — a staff member will build it")
		return
	if machine == StationGrid.Machine.CANDLE or machine == StationGrid.Machine.NUTS:
		# Tabletop overlay (Matt, 2026-12-30): candle on a
		# table/bar segment, nuts on a bar segment, one
		# overlay per segment, blueprint order like coffee.
		var candle := machine == StationGrid.Machine.CANDLE
		var surface_ok: bool = StationGrid.is_candle_surface(grid.get_machine(cell)) if candle else StationGrid.is_nuts_surface(grid.get_machine(cell))
		if not surface_ok:
			build_note.emit("A candle goes on a table or bar" if candle else "A nut bowl goes on a bar")
			return
		if grid.has_surface_overlay(cell) or grid.has_blueprint(cell):
			return
		var label := "Candle" if candle else "Nut bowl"
		if not _try_spend(MACHINE_COST[machine], label):
			return
		if grid.place_blueprint(cell, StationGrid.Tile.FLOOR, machine, MACHINE_COST[machine], StationGrid.Facing.EAST):
			build_note.emit("%s ordered — a staff member will build it" % label)
		return
	if machine == StationGrid.Machine.WALL_LIGHT:
		# Shared tile: a machine on the cell is fine; another
		# light or a pending order is not.
		if grid.get_tile(cell) != StationGrid.Tile.FLOOR or grid.has_wall_light(cell) or grid.has_blueprint(cell):
			return
	else:
		for c in _tool_footprint_for_machine(cell, machine):
			if not grid.in_bounds(c):
				return
			if grid.get_tile(c) != StationGrid.Tile.FLOOR:
				return
			if grid.get_machine(c) != StationGrid.Machine.NONE:
				return
			if grid.has_blueprint(c):
				return
	if machine == StationGrid.Machine.TELESCOPE and not _telescope_has_window(cell):
		build_note.emit("A telescope needs a window nearby (next to one, or one tile away with clear floor between)")
		return
	if machine == StationGrid.Machine.FUEL_PUMP and not _pump_spot_valid(cell):
		build_note.emit("A fuel pump goes beside a shuttle's tail: 1 tile sideways and 2 tiles out from an airlock door (build the platform floor there first)")
		return
	var facing: int = _tool_facing
	if machine == StationGrid.Machine.WALL_LIGHT:
		# A wall light mounts on a wall: it needs an adjacent wall
		# tile, and its facing is the direction of that wall (the
		# tool facing when that side has a wall, else the first
		# adjacent wall), so the sprite always shows it mounted on
		# a real wall.
		if not grid.wall_light_has_wall(cell):
			build_note.emit("A wall light needs a wall next to it (decor reserves its wall tile)")
			return
		facing = grid.wall_light_facing(cell, _tool_facing)
	var what := String(StationGrid.Machine.keys()[machine]).capitalize()
	if StationGrid.is_staff_only(machine) and not rooms.is_staff_room(cell):
		build_note.emit("A %s can only be placed in a staff room" % what)
		return
	if not _try_spend(MACHINE_COST[machine], what):
		return
	if grid.place_blueprint(cell, StationGrid.Tile.FLOOR, machine, MACHINE_COST[machine], facing):
		build_note.emit("%s ordered — a staff member will build it" % what)


## A telescope needs a window to look through: one adjacent
## (Manhattan distance 1) or one tile away (Manhattan distance 2,
## cardinal) with the tile in between clear floor (no wall, machine
## or door). A diagonal window two away has no single tile in
## between, so it does not count.
func _telescope_has_window(cell: Vector2i) -> bool:
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var n1: Vector2i = cell + d
		if grid.get_tile(n1) == StationGrid.Tile.WINDOW:
			return true
		var n2: Vector2i = cell + d * 2
		if grid.get_tile(n2) == StationGrid.Tile.WINDOW and grid.get_tile(n1) == StationGrid.Tile.FLOOR and grid.get_machine(n1) == StationGrid.Machine.NONE:
			return true
	return false


## True when `cell` is a fuel-pump serving cell for some
## exterior door (fuel build, Matt 2026-12-15): 1 tile
## sideways and 2 tiles out from a regular door that has
## floor on one side (the airlock) and space on the other —
## the two cells beside a docked shuttle's tail (see
## StationFuel.pump_spots_for_door). The door need not be a
## qualifying airlock yet: the platform and pump can be built
## before the airlock room is finished, as long as the door
## geometry is there. Staff doors do not count: guest shuttles
## dock at regular doors.
func _pump_spot_valid(cell: Vector2i) -> bool:
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		# The door is 2 tiles from the pump along -d... walk the
		# four orientations: door = cell - out*2 - side and
		# cell - out*2 + side for each outward direction.
		var out: Vector2i = d
		var side := Vector2i(-out.y, out.x)
		for sgn in [1, -1]:
			var door: Vector2i = cell - out * 2 - side * sgn
			if grid.get_tile(door) != StationGrid.Tile.DOOR:
				continue
			var anchor: Vector2i = door - out
			if grid.get_tile(anchor) != StationGrid.Tile.FLOOR:
				continue
			var beyond: int = grid.get_tile(door + out)
			if beyond != StationGrid.Tile.SPACE and beyond != StationGrid.Tile.FLOOR:
				continue  # a wall/door beyond: not an exterior door
			if StationFuel.pump_serves_door(cell, door, anchor):
				return true
	return false


## The footprint of one machine at `anchor`, as absolute cells.
## Used by _place_machine so the placement check and the preview
## agree; _tool_footprint wraps this for the current tool. The
## footprint follows the tool's facing (_tool_facing), so the
## preview, the validity check and the placement all agree on
## where a rotated item goes.
func _tool_footprint_for_machine(anchor: Vector2i, machine: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for offset in StationGrid.machine_footprint(machine, _tool_facing):
		out.append(anchor + offset)
	return out


## Convert an existing external wall into a window, charging the
## glass (WINDOW_COST) on top of the wall that is already there.
## A window needs a view: the wall must have space on one side and
## a floor (a room) on the other. An interior wall, or a wall with
## no room behind it, is not a window, so the click does nothing
## but say why. Dragging across walls converts each one in turn.
func _place_window(cell: Vector2i) -> void:
	if not grid.in_bounds(cell):
		return
	if grid.get_tile(cell) != StationGrid.Tile.WALL:
		return
	var has_space := false
	var has_floor := false
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var n: Vector2i = cell + d
		if not grid.in_bounds(n):
			continue
		var t := grid.get_tile(n)
		if t == StationGrid.Tile.SPACE:
			has_space = true
		elif t == StationGrid.Tile.FLOOR:
			has_floor = true
	if not has_space or not has_floor:
		build_note.emit("Windows go in external walls (space on one side, a room on the other)")
		return
	if grid.has_blueprint(cell):
		return
	if not _try_spend(WINDOW_COST, "Window"):
		return
	var attachment_refund := _auto_erase_wall_attachments(cell)
	if grid.place_blueprint(cell, StationGrid.Tile.WINDOW, StationGrid.Machine.NONE, WINDOW_COST):
		if attachment_refund > 0:
			build_note.emit("Window ordered — paid wall attachments auto-erased (%dcr back); a staff member will build it" % attachment_refund)
		else:
			build_note.emit("Window ordered — a staff member will build it")


## Convert an external wall or a plain window into a reinforced
## window (Basics V, Matt 2026-12-31): same external-wall rule
## as a plain window, blueprint-built, drawn from the reinforced
## 47-state sheet via the wall variant. Erasing peels it back
## to a plain window first.
func _place_reinforced_window(cell: Vector2i) -> void:
	if not grid.in_bounds(cell):
		return
	var t := grid.get_tile(cell)
	if t != StationGrid.Tile.WALL and t != StationGrid.Tile.WINDOW:
		return
	if grid.get_wall_variant(cell) == StationGrid.WallVariant.REINFORCED_WINDOW:
		return
	var has_space := false
	var has_floor := false
	for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		var n: Vector2i = cell + d
		if not grid.in_bounds(n):
			continue
		var nt := grid.get_tile(n)
		if nt == StationGrid.Tile.SPACE:
			has_space = true
		elif nt == StationGrid.Tile.FLOOR:
			has_floor = true
	if not has_space or not has_floor:
		build_note.emit("Reinforced windows go in external walls (space on one side, a room on the other)")
		return
	if grid.has_blueprint(cell):
		return
	if not _try_spend(REINFORCED_WINDOW_COST, "Reinforced window"):
		return
	var attachment_refund := _auto_erase_wall_attachments(cell)
	if grid.place_blueprint(cell, StationGrid.Tile.WINDOW, StationGrid.Machine.NONE, REINFORCED_WINDOW_COST, StationGrid.Facing.EAST, StationGrid.FloorVariant.NONE, StationGrid.WallVariant.REINFORCED_WINDOW):
		if attachment_refund > 0:
			build_note.emit("Reinforced window ordered — paid wall attachments auto-erased (%dcr back); a staff member will build it" % attachment_refund)
		else:
			build_note.emit("Reinforced window ordered — a staff member will build it")


## Convert an existing wall into a vent, charging the grille
## (VENT_COST) on top of the wall that is already there. Unlike a
## window, a vent goes in any wall: its point is to let air flow
## between two rooms, so an interior wall is the usual case. A vent
## in an exterior wall vents the room to space, like an open door
## onto space, so the build note says so. Dragging across walls
## converts each one in turn.
func _place_vent(cell: Vector2i) -> void:
	if not grid.in_bounds(cell):
		return
	if grid.get_tile(cell) != StationGrid.Tile.WALL:
		return
	if grid.has_blueprint(cell):
		return
	if not _try_spend(VENT_COST, "Vent"):
		return
	var attachment_refund := _auto_erase_wall_attachments(cell, false)
	if grid.place_blueprint(cell, StationGrid.Tile.VENT, StationGrid.Machine.NONE, VENT_COST):
		var vents_space := false
		for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var n: Vector2i = cell + d
			if grid.in_bounds(n) and grid.get_tile(n) == StationGrid.Tile.SPACE:
				vents_space = true
				break
		if vents_space and attachment_refund > 0:
			build_note.emit("Vent ordered — paid wall attachments auto-erased (%dcr back); note: this vents the room to space" % attachment_refund)
		elif vents_space:
			build_note.emit("Vent ordered — note: this vents the room to space")
		elif attachment_refund > 0:
			build_note.emit("Vent ordered — paid wall attachments auto-erased (%dcr back); a staff member will build it" % attachment_refund)
		else:
			build_note.emit("Vent ordered — a staff member will build it")


## Toggles a door's open/closed state or a machine's power. Returns true if
## the cell held one, so the click shouldn't also paint. Any machine
## can be toggled: switching one off stops it drawing power (and
## stops it working), which is how the player sheds load when power
## runs short.
## Toggle a machine, door or vent on a cell. Public because Main
## calls it from the inspector path: a left click with no tool
## selected toggles here only when no agent is on the cell.
func try_toggle(cell: Vector2i) -> bool:
	if _picked_wall_light and grid.has_wall_light(cell):
		grid.toggle_wall_light(cell)
		return true
	if grid.has_lamp(cell):
		grid.toggle_lamp(cell)
		return true
	if grid.get_machine(cell) != StationGrid.Machine.NONE:
		grid.toggle_machine(cell)
		return true
	if grid.get_tile(cell) == StationGrid.Tile.DOOR or grid.get_tile(cell) == StationGrid.Tile.STAFF_DOOR or grid.get_tile(cell) == StationGrid.Tile.VENT:
		# A broken door cannot be toggled: it is a staff repair
		# job now, not a click. Clicking it just says so.
		if grid.is_door_broken(cell):
			build_note.emit("That door is broken — a staff member will repair it")
			return true
		grid.toggle_door(cell)
		return true
	return false


## Erase removes a machine first; erasing again removes the tile underneath.
## Both refund half of what the thing cost, so rebuilding elsewhere is
## cheap but not free. Erasing a floor tile refunds 0 (1cr halved),
## which is fine: floor is the cheap part. Erasing a blueprint
## cancels the order and refunds the full cost instead: nothing was
## built, so nothing was consumed.
##
## Two tiles erase back to what is underneath instead of to space
## (Matt, 2026-12-16): a vent is a grille cut into a wall, so
## erasing it leaves the wall standing — finish included, since
## set_tile preserves the wall variant across VENT -> WALL — and
## refunds half the grille conversion only (VENT_COST halved, 1cr),
## not the wall the player keeps. A door (staff doors too) erases
## to floor, refunding half the door's 5cr (2cr); open and broken
## doors alike, since set_tile clears the open/broken state.
## Erasing the retained wall or floor afterwards is a second,
## separate erase, exactly like machine-then-tile.
func _erase(cell: Vector2i) -> void:
	if not grid.in_bounds(cell):
		return
	# Rendered-sprite erase peels the light before a machine
	# or order sharing its cell. Floor-cell erase never hits
	# the light (sprite-only): it peels machine/order/tile,
	# and stops at a bare light rather than destroying it
	# silently with the floor under it.
	if _picked_wall_light and grid.has_wall_light(cell):
		_refund_amount(MACHINE_COST[StationGrid.Machine.WALL_LIGHT])
		grid.remove_wall_light(cell)
		return
	if grid.has_blueprint(cell):
		if not _picked_wall_light and int(grid.blueprint_at(grid.blueprint_anchor_for(cell)).get("machine", StationGrid.Machine.NONE)) == StationGrid.Machine.WALL_LIGHT:
			return  # ghost is sprite-only too: floor erase leaves the order
		# Erasing any tile of a pending multi-tile order cancels
		# the whole order, through its anchor, and refunds the
		# full cost.
		var anchor := grid.blueprint_anchor_for(cell)
		var cost := int(grid.blueprint_at(anchor).get("cost", 0))
		if cost > 0 and _give_refund.is_valid():
			_give_refund.call(cost)
		grid.remove_blueprint(anchor)
		return
	if grid.has_decor(cell):
		var decor_anchor := grid.decor_anchor_for(cell)
		var decor_kind := int(grid.decor_at(decor_anchor).get("kind", StationGrid.Decor.NONE))
		if decor_kind == StationGrid.Decor.CLOCK:
			_refund_amount(CLOCK_COST)
		elif decor_kind == StationGrid.Decor.POSTER:
			_refund_amount(POSTER_COST)
		elif decor_kind == StationGrid.Decor.BARSIGN:
			_refund_amount(BARSIGN_COST)
		grid.remove_decor(cell)  # decor peels before the wall under it
	elif grid.has_lamp(cell):
		_refund_amount(MACHINE_COST[StationGrid.Machine.LAMP])
		grid.remove_lamp(cell)
	elif grid.has_coffee(cell):
		_refund_amount(MACHINE_COST[StationGrid.Machine.COFFEE])
		grid.remove_coffee(cell)
	elif grid.has_candle(cell):
		_refund_amount(MACHINE_COST[StationGrid.Machine.CANDLE])
		grid.remove_candle(cell)
	elif grid.has_nuts(cell):
		_refund_amount(MACHINE_COST[StationGrid.Machine.NUTS])
		grid.remove_nuts(cell)
	elif grid.get_machine(cell) != StationGrid.Machine.NONE:
		_refund_amount(MACHINE_COST[grid.get_machine(cell)])
		grid.remove_machine(cell)
	elif grid.has_wall_light(cell):
		return  # bare light: sprite-erase it first, floor stays
	else:
		var tile := grid.get_tile(cell)
		if tile == StationGrid.Tile.WALL and grid.wall_light_renders_on(cell):
			build_note.emit("Erase the wall light first (click its sprite) — it refunds half")
			return
		if tile == StationGrid.Tile.WALL and grid.get_wall_variant(cell) == StationGrid.WallVariant.POLISHED:
			_refund_amount(POLISHED_WALL_COST)  # peel the finish before the wall
			grid.set_wall_variant(cell, StationGrid.WallVariant.NONE)
		elif tile == StationGrid.Tile.WINDOW and grid.get_wall_variant(cell) == StationGrid.WallVariant.REINFORCED_WINDOW:
			_refund_amount(REINFORCED_WINDOW_COST)  # peel to a plain window
			grid.set_wall_variant(cell, StationGrid.WallVariant.NONE)
		elif tile == StationGrid.Tile.VENT:
			_refund_amount(VENT_COST)
			grid.set_tile(cell, StationGrid.Tile.WALL)
		elif tile == StationGrid.Tile.DOOR or tile == StationGrid.Tile.STAFF_DOOR:
			_refund_amount(TILE_COST[tile])
			grid.set_tile(cell, StationGrid.Tile.FLOOR)
		elif tile != StationGrid.Tile.SPACE:
			_refund_amount(TILE_COST[tile])
			grid.set_tile(cell, StationGrid.Tile.SPACE)


# --- Drawing -------------------------------------------------------------

## A tile that is part of the wall run for rendering: WALL, VENT,
## WINDOW, DOOR and STAFF_DOOR (Matt, 2026-12-27: walls and
## windows connect texture-wise, and both connect to doors).
## The mask only picks each tile's own sheet state — a door
## still draws its door sprite, a window its window state — so
## the run reads continuous through all of them with no seam.
func _is_wall_like(t: int) -> bool:
	return t == StationGrid.Tile.WALL or t == StationGrid.Tile.VENT or t == StationGrid.Tile.WINDOW or t == StationGrid.Tile.DOOR or t == StationGrid.Tile.STAFF_DOOR


## Full-tile 47-state mask for a wall cell, in goon bit order
## (N=1 S=2 E=4 W=8 NE=16 SE=32 SW=64 NW=128): one bit per
## wall-like neighbour (WALL or VENT, any finish — a plain wall
## and a polished wall join with no seam). Diagonals are
## canonicalised away unless both adjacent cardinals connect,
## which is what reduces 256 neighbour combinations to the 47
## states in WALL47_MASKS. `extra` names cells that count as
## wall-like without being placed yet (wall blueprints, the
## placement preview cell), so ghosts connect to each other and
## to placed walls exactly as the finished run will. Out of
## bounds reads SPACE, so a wall at the grid edge never connects
## outward. Computed from the live grid at draw time, so placing
## or erasing a wall changes its neighbours' masks for free on
## the next redraw.
func _wall47_mask(c: Vector2i, extra: Array = []) -> int:
	var dirs := [Vector2i(0, -1), Vector2i(0, 1), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(1, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(-1, -1)]
	var bits := [1, 2, 4, 8, 16, 32, 64, 128]
	var mask := 0
	for i in 8:
		var n: Vector2i = c + dirs[i]
		if _is_wall_like(grid.get_tile(n)) or extra.has(n):
			mask |= bits[i]
	# Canonicalise: drop a diagonal bit unless both cardinals
	# beside it connect (NE needs N+E, SE needs S+E, and so on).
	if (mask & 16) != 0 and (mask & 5) != 5:
		mask &= ~16
	if (mask & 32) != 0 and (mask & 6) != 6:
		mask &= ~32
	if (mask & 64) != 0 and (mask & 10) != 10:
		mask &= ~64
	if (mask & 128) != 0 and (mask & 9) != 9:
		mask &= ~128
	return mask


## Draw one connected-texture tile (tiling machine, tiling
## floor) by compositing its four quadrants from the sheet, the
## same stitch the bitmask cutter used to build the sheet -- plus
## the diagonal the sheet cannot encode. Per corner: neither
## cardinal edge -> mask 0 quadrant; vertical only -> mask 5
## (N+S); horizontal only -> mask 10 (E+W); both edges with the
## diagonal present -> the interior cell (0,4), filled; both
## edges with the diagonal missing -> mask 15 (Cross), whose
## quadrant carries the concave internal-corner border. That
## last case is the internal corner: a T junction's stem-side
## corners, an L of tables, a carpet notch. `mask` is the
## cardinal mask (N=1, E=2, S=4, W=8); `diagonals` is the corner
## mask (NW=1, NE=2, SW=4, SE=8). No new art: every quadrant
## already exists in the 128x160 sheet.
func _draw_connected_texture(canvas: CanvasItem, sheet: Texture2D, r: Rect2, modulate: Color, mask: int, diagonals: int) -> void:
	var half := TILE_SIZE / 2
	# [quadrant offset, vertical bit, horizontal bit, diagonal bit]
	var corners := [
		[Vector2i(0, 0), 1, 8, 1],
		[Vector2i(1, 0), 1, 2, 2],
		[Vector2i(0, 1), 4, 8, 4],
		[Vector2i(1, 1), 4, 2, 8],
	]
	for corner in corners:
		var offset: Vector2i = corner[0]
		var v: bool = (mask & int(corner[1])) != 0
		var h: bool = (mask & int(corner[2])) != 0
		var diag: bool = (diagonals & int(corner[3])) != 0
		var cell: Vector2i
		if v and h:
			cell = Vector2i(0, 4) if diag else Vector2i(3, 3)
		elif v:
			cell = Vector2i(1, 1)
		elif h:
			cell = Vector2i(2, 2)
		else:
			cell = Vector2i(0, 0)
		var src := Rect2(Vector2(cell * TILE_SIZE + offset * half), Vector2(half, half))
		var dst := Rect2(r.position + Vector2(offset) * (r.size / 2.0), r.size / 2.0)
		canvas.draw_texture_rect_region(sheet, dst, src, modulate)


## Draw one wall cell's full-tile 47-state texture: the mask
## picks one whole 32x32 cell from the sheet (index in
## WALL47_MASKS, 8 per row). One draw per wall tile instead of
## the four quadrant draws slanted art cannot survive. Drawn
## over the flat wall colour, so any transparent part of the
## art still shows the colour beneath. `modulate`/`extra` serve
## the blueprint ghost and placement preview, which must pick
## the same state the placed wall will.
func _draw_wall_texture(sheet: Texture2D, c: Vector2i, r: Rect2, modulate: Color = Color.WHITE, extra: Array = [], canvas: CanvasItem = null) -> void:
	var index := WALL47_MASKS.find(_wall47_mask(c, extra))
	var cell := Vector2i(index % 8, index / 8)
	var src := Rect2(Vector2(cell * TILE_SIZE), Vector2(TILE_SIZE, TILE_SIZE))
	(canvas if canvas != null else self).draw_texture_rect_region(sheet, r, src, modulate)


## Connected-texture mask for one tile of a tiling machine: one
## bit per cardinal neighbour that holds the SAME machine type
## (N=1, E=2, S=4, W=8, the cutter's bit order). Same type, not
## same instance: two 1x1 dining tables side by side join into
## one long table, and the four tiles of a 2x2 large table are
## the same machine, so each tile reads its two same-machine
## neighbours and picks a corner mask. A tiling machine never
## connects to a different machine, even an adjacent one — a
## dining table ends at a bar. Out of bounds reads no machine,
## so a table at the grid edge never connects outward. Computed
## from the live grid at draw time, like the wall mask, so it is
## always correct and there is nothing to keep in sync.
func _machine_mask(c: Vector2i, machine: int) -> int:
	var mask := 0
	if grid.get_machine(c + Vector2i(0, -1)) == machine:
		mask |= 1
	if grid.get_machine(c + Vector2i(1, 0)) == machine:
		mask |= 2
	if grid.get_machine(c + Vector2i(0, 1)) == machine:
		mask |= 4
	if grid.get_machine(c + Vector2i(-1, 0)) == machine:
		mask |= 8
	return mask


## Diagonal same-machine neighbours of a tiling machine tile,
## one bit per corner (NW=1, NE=2, SW=4, SE=8), for the
## internal-corner quadrant pick in _draw_connected_texture.
func _machine_diagonal_mask(c: Vector2i, machine: int) -> int:
	var mask := 0
	if grid.get_machine(c + Vector2i(-1, -1)) == machine:
		mask |= 1
	if grid.get_machine(c + Vector2i(1, -1)) == machine:
		mask |= 2
	if grid.get_machine(c + Vector2i(-1, 1)) == machine:
		mask |= 4
	if grid.get_machine(c + Vector2i(1, 1)) == machine:
		mask |= 8
	return mask


## Draw one tile of a tiling machine, composited by quadrant so
## internal corners get their border (see
## _draw_connected_texture). `modulate` dims the tile when the
## machine is off or unpowered, the same as the other art paths.
func _draw_tiling_machine_texture(canvas: CanvasItem, sheet: Texture2D, c: Vector2i, machine: int, r: Rect2, modulate: Color) -> void:
	_draw_connected_texture(canvas, sheet, r, modulate, _machine_mask(c, machine), _machine_diagonal_mask(c, machine))


## Connected-texture mask for one tile of a tiling floor variant:
## one bit per cardinal neighbour that holds the SAME floor variant
## (N=1, E=2, S=4, W=8). A carpeted floor joins another carpeted
## floor, never a casino floor or a plain floor. Computed from the
## live grid at draw time, like the wall and machine masks.
func _floor_variant_mask(c: Vector2i, variant: int) -> int:
	var mask := 0
	if grid.get_floor_variant(c + Vector2i(0, -1)) == variant:
		mask |= 1
	if grid.get_floor_variant(c + Vector2i(1, 0)) == variant:
		mask |= 2
	if grid.get_floor_variant(c + Vector2i(0, 1)) == variant:
		mask |= 4
	if grid.get_floor_variant(c + Vector2i(-1, 0)) == variant:
		mask |= 8
	return mask


## Diagonal same-variant neighbours of a tiling floor tile, one
## bit per corner (NW=1, NE=2, SW=4, SE=8), for the
## internal-corner quadrant pick in _draw_connected_texture.
func _floor_variant_diagonal_mask(c: Vector2i, variant: int) -> int:
	var mask := 0
	if grid.get_floor_variant(c + Vector2i(-1, -1)) == variant:
		mask |= 1
	if grid.get_floor_variant(c + Vector2i(1, -1)) == variant:
		mask |= 2
	if grid.get_floor_variant(c + Vector2i(-1, 1)) == variant:
		mask |= 4
	if grid.get_floor_variant(c + Vector2i(1, 1)) == variant:
		mask |= 8
	return mask


## Draw one tile of a tiling floor variant, composited by
## quadrant so internal corners get their border (see
## _draw_connected_texture). The tiling variants are carpeted
## and casino (128x160 sheets); checkered, laminated and
## reinforced are single 32x32 sprites and never come through
## here.
func _draw_floor_variant_texture(sheet: Texture2D, c: Vector2i, variant: int, r: Rect2) -> void:
	_draw_connected_texture(self, sheet, r, Color.WHITE, _floor_variant_mask(c, variant), _floor_variant_diagonal_mask(c, variant))


## True when a floor variant is a connected (tiling) sheet rather
## than a single sprite: carpeted and casino are 128x160 sheets
## from the Structure Sprites tab. Checkered is a single 32x32
## sprite, NOT a tiling sheet (Matt, 2026-12-08), and laminated
## and reinforced are single 32x32 sprites too.
static func _floor_variant_is_tiling(variant: int) -> bool:
	return variant == StationGrid.FloorVariant.CARPETED or variant == StationGrid.FloorVariant.CASINO


## The mask for one tile of a tiling machine that is only a
## blueprint or a placement preview: like _machine_mask, but the
## footprint cells being drawn count as the same machine too, so
## a 2x2 large table ghost reads as one connected piece (its four
## tiles join each other) instead of four isolated tiles, and two
## adjacent blueprints of the same table join. Placed machines of
## the same type count as well.
func _ghost_tiling_mask(c: Vector2i, machine: int, footprint: Array[Vector2i]) -> int:
	var mask := 0
	var dirs := [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]
	var bits := [1, 2, 4, 8]
	for i in 4:
		var n: Vector2i = c + dirs[i]
		if grid.get_machine(n) == machine or footprint.has(n):
			mask |= bits[i]
	return mask


## Diagonal same-machine neighbours of a ghost tile (placed, or
## in the footprint being drawn), one bit per corner (NW=1,
## NE=2, SW=4, SE=8), for the internal-corner quadrant pick in
## _draw_connected_texture.
func _ghost_tiling_diagonal_mask(c: Vector2i, machine: int, footprint: Array[Vector2i]) -> int:
	var mask := 0
	var dirs := [Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(1, 1)]
	var bits := [1, 2, 4, 8]
	for i in 4:
		var n: Vector2i = c + dirs[i]
		if grid.get_machine(n) == machine or footprint.has(n):
			mask |= bits[i]
	return mask


## Draw one tile of a tiling machine's blueprint ghost or placement
## preview: the sheet region for its ghost mask, or the interior
## cell when the mask is 15 and all four diagonals are the same
## machine too. `modulate` is the faded ghost colour (0.35 alpha,
## like other ghosts). Without this, a tiling blueprint drew
## nothing at all — _draw_machine_art has no tiling path, so the
## ghost was invisible until the table was built.
func _draw_tiling_ghost_texture(canvas: CanvasItem, sheet: Texture2D, c: Vector2i, machine: int, footprint: Array[Vector2i], r: Rect2, modulate: Color) -> void:
	_draw_connected_texture(canvas, sheet, r, modulate, _ghost_tiling_mask(c, machine, footprint), _ghost_tiling_diagonal_mask(c, machine, footprint))


func _draw() -> void:
	if grid == null:
		return

	# Blank space draws nothing at all: the starfield behind shows
	# through, so what you see is the stars and the station. (The
	# space fill that used to paint the whole world SPACE_COLOR is
	# gone; the background scene paints that colour instead.)
	# The station's own cells, not the whole grid: drawing from
	# grid.non_space_cells() keeps _draw cheap on a 200x200 grid,
	# where a full scan is 40,000 cells on every redraw — and the
	# view redraws on every hover-cell change, so zoomed out it
	# was redrawing at mouse-move rate.
	var cells: Array[Vector2i] = grid.non_space_cells()
	for c in cells:
		var t := grid.get_tile(c)
		if t == StationGrid.Tile.SPACE:
			continue
		var r := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		var base_color: Color = TILE_COLORS[t]
		# A polished wall's base is a brighter wall colour, drawn
		# beneath its plated texture (see below) so the finish
		# still reads if the art has any transparent part.
		if t == StationGrid.Tile.WALL and grid.get_wall_variant(c) == StationGrid.WallVariant.POLISHED:
			base_color = POLISHED_WALL_COLOR
		# A vent sits in a wall run: its under-layer is the wall
		# colour, not the flat grille colour, so the vent sprite's
		# transparent parts show the wall underneath -- the
		# polished colour when the wall it was cut into was
		# polished (the finish survives WALL -> VENT in set_tile,
		# Matt 2026-12-16).
		if t == StationGrid.Tile.VENT:
			base_color = POLISHED_WALL_COLOR if grid.get_wall_variant(c) == StationGrid.WallVariant.POLISHED else TILE_COLORS[StationGrid.Tile.WALL]
		if t == StationGrid.Tile.WINDOW:
			base_color = SPACE_COLOR  # glass alpha reads as space behind it
		draw_rect(r, base_color)
		if t == StationGrid.Tile.FLOOR:
			# A floor variant is a retexture: the variant sprite
			# replaces the ground tile, it is not an overlay. The
			# tiling variants (checkered, carpeted, casino) are
			# 128x160 connected sheets, so they draw their mask
			# region, not the whole sheet squashed into one tile
			# (Matt, 2026-12-08: casino + carpeted were not tiling).
			# Laminated and reinforced are single 32x32 sprites.
			var variant := grid.get_floor_variant(c)
			if variant != StationGrid.FloorVariant.NONE:
				var texture: Texture2D = FLOOR_VARIANT_TEXTURES[variant]
				if _floor_variant_is_tiling(variant):
					_draw_floor_variant_texture(texture, c, variant, r)
				else:
					draw_texture_rect(texture, r, false)
			else:
				draw_texture_rect(GROUND_TILE_TEXTURE, r, false)
		if t == StationGrid.Tile.WALL:
			# A wall's connected texture: the plain sheet for a
			# plain wall, the plated sheet for a polished one.
			# The flat colour above stays underneath it.
			var sheet: Texture2D = PLATED_WALL_TEXTURE if grid.get_wall_variant(c) == StationGrid.WallVariant.POLISHED else WALL_TEXTURE
			_draw_wall_texture(sheet, c, r)
		elif t == StationGrid.Tile.VENT:
			# The wall texture first — the vent is a hole in the
			# wall run, and its sprite's empty space is meant to
			# show the wall underneath: the plated sheet when the
			# wall it was cut into was polished, the plain sheet
			# otherwise. The vent sprite itself is drawn over it
			# below, with the doors.
			var vent_sheet: Texture2D = PLATED_WALL_TEXTURE if grid.get_wall_variant(c) == StationGrid.WallVariant.POLISHED else WALL_TEXTURE
			_draw_wall_texture(vent_sheet, c, r)
		if t == StationGrid.Tile.DOOR or t == StationGrid.Tile.STAFF_DOOR:
			_draw_door(c, r, t)
		elif t == StationGrid.Tile.WALL and grid.is_wall_broken(c):
			_draw_broken_wall(c, r)
		elif t == StationGrid.Tile.WINDOW:
			var win_sheet: Texture2D = REINFORCED_WINDOW_TEXTURE if grid.get_wall_variant(c) == StationGrid.WallVariant.REINFORCED_WINDOW else WINDOW_TEXTURE
			_draw_wall_texture(win_sheet, c, r)
		elif t == StationGrid.Tile.VENT:
			_draw_vent_marker(r, grid.is_door_open(c), c)

	_draw_decor(self)

	# Light glow on the floor, then machines, then darkness
	# over both (phase 3 step 5): an unlit tile is dark, a
	# lit tile cuts through by its brightness. Agents are
	# separate nodes drawn after the view, so the darkness
	# rect cannot cover them; instead Main tints each agent's
	# sprite by this same brightness (agent_tint_at, pushed
	# per frame — Matt, 2026-12-14), while thought
	# text, paths and the dead X stay readable. The overlay
	# labels/air tint draw after the darkness for the same
	# reason. Shuttles and raider ships sit in space outside
	# the hull and are never darkened; lasers and the
	# placement preview draw last, on top of everything.
	if USE_SHADER_LIGHTING:
		# Base tiles only: glow, machines, darkness and the
		# top layer draw in the child layers, in that order.
		# Flush first so the lightmap texture the shader
		# passes sample is current for this frame.
		_flush_lighting()
		return
	# A/B fallback (USE_SHADER_LIGHTING false): the old
	# monolithic tile-stepped sequence, drawn into the
	# parent canvas with the layers hidden.
	var lights := _collect_lights()
	_draw_lights(lights)
	_draw_machines(self)
	_draw_wall_lights(self)
	_draw_coffee_machines(self)
	_draw_lamps(self)
	_draw_tabletop(self)
	_draw_blueprints(self)
	_draw_mess(self)
	_draw_darkness(lights)

	if overlay_mode != Overlay.OFF and rooms != null:
		_draw_room_overlay(self)
	_draw_selected_room(self)

	_draw_shuttles(self)

	_draw_raider_ships(self)

	_draw_laser_bolts(self)

	_draw_placement_preview(self)


## The tiles a placement would occupy if the current tool were used
## at `anchor`. A machine tool returns that machine's footprint
## (a sabacc table is 2x2, a holovision set 2x1, with `anchor` as
## the top-left / left tile); every other tool is one tile. This is
## the one place the footprint is defined, so the preview, the
## validity check and the placement all agree on where the item
## goes. The footprint follows the item's facing (_tool_facing,
## cycled with [X]).
func _tool_footprint(anchor: Vector2i) -> Array[Vector2i]:
	# Walls are one tile; their faded sheet-state preview is
	# drawn in _draw_placement_preview, not here — this is a
	# pure query (also called from _tool_can_place).
	if tool == Tool.BARSIGN:
		return [anchor, anchor + Vector2i(1, 0)]
	if TOOL_FIXTURE.has(tool):
		var machine: int = TOOL_FIXTURE[tool]
		return _tool_footprint_for_machine(anchor, machine)
	return [anchor]


## Whether the current tool could place at `anchor` right now. This
## mirrors the placement checks in _paint_tile / _place_machine /
## _place_window / _place_vent, but with no side effects (no
## spending, no blueprint, no note): it is only the preview asking
## "would this click do anything?". Affordability is not checked
## here — a placement the player cannot afford still shows green
## (the click will say so), because the preview is about where the
## item goes, not the wallet.
func _tool_can_place(anchor: Vector2i) -> bool:
	# Belt and braces with set_tool: a locked tool cannot be
	# picked, but if one ever is (a direct call), the placement
	# preview goes red and nothing is placed.
	if _is_tool_locked(tool):
		return false
	match tool:
		Tool.FLOOR, Tool.WALL:
			var tile := tool_tile(tool)
			if not grid.in_bounds(anchor):
				return false
			if grid.get_tile(anchor) == tile:
				return false
			return not grid.has_blueprint(anchor)
		Tool.DOOR, Tool.STAFF_DOOR:
			if not grid.in_bounds(anchor):
				return false
			if grid.get_tile(anchor) != StationGrid.Tile.WALL:
				return false
			return not grid.has_blueprint(anchor)
		Tool.WINDOW:
			if not grid.in_bounds(anchor):
				return false
			if grid.get_tile(anchor) != StationGrid.Tile.WALL:
				return false
			if grid.has_blueprint(anchor):
				return false
			var has_space := false
			var has_floor := false
			for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n: Vector2i = anchor + d
				if not grid.in_bounds(n):
					continue
				var t := grid.get_tile(n)
				if t == StationGrid.Tile.SPACE:
					has_space = true
				elif t == StationGrid.Tile.FLOOR:
					has_floor = true
			return has_space and has_floor
		Tool.REINFORCED_WINDOW:
			if not grid.in_bounds(anchor):
				return false
			var rt := grid.get_tile(anchor)
			if rt != StationGrid.Tile.WALL and rt != StationGrid.Tile.WINDOW:
				return false
			if grid.get_wall_variant(anchor) == StationGrid.WallVariant.REINFORCED_WINDOW:
				return false
			if grid.has_blueprint(anchor):
				return false
			var r_space := false
			var r_floor := false
			for d in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n: Vector2i = anchor + d
				if not grid.in_bounds(n):
					continue
				var nt := grid.get_tile(n)
				if nt == StationGrid.Tile.SPACE:
					r_space = true
				elif nt == StationGrid.Tile.FLOOR:
					r_floor = true
			return r_space and r_floor
		Tool.VENT:
			if not grid.in_bounds(anchor):
				return false
			if grid.get_tile(anchor) != StationGrid.Tile.WALL:
				return false
			return not grid.has_blueprint(anchor)
		Tool.CHECKERED_FLOOR, Tool.CARPETED_FLOOR, Tool.CASINO_FLOOR, Tool.LAMINATED_FLOOR, Tool.REINFORCED_FLOOR:
			# A finish needs a floor already there (never space,
			# never a wall or a door), and never over a pending
			# blueprint or the same finish.
			if not grid.in_bounds(anchor):
				return false
			if grid.get_tile(anchor) != StationGrid.Tile.FLOOR:
				return false
			if grid.has_blueprint(anchor):
				return false
			var variant: int = TOOL_FLOOR_VARIANT[tool]
			return grid.get_floor_variant(anchor) != variant
		Tool.POLISHED_WALL:
			# A finish on an existing wall only: never on space,
			# and never over a pending blueprint.
			if not grid.in_bounds(anchor):
				return false
			if grid.get_tile(anchor) != StationGrid.Tile.WALL:
				return false
			if grid.has_blueprint(anchor):
				return false
			return grid.get_wall_variant(anchor) != StationGrid.WallVariant.POLISHED
		Tool.POSTER:
			return grid.can_place_decor(anchor, 1)
		Tool.BARSIGN:
			return grid.can_place_decor(anchor, 2)
		Tool.CLOCK:
			return grid.can_place_decor(anchor, 1)
		Tool.COFFEE:
			return grid.in_bounds(anchor) and StationGrid.is_coffee_surface(grid.get_machine(anchor)) and not grid.has_surface_overlay(anchor) and not grid.has_blueprint(anchor)
		Tool.LAMP:
			return grid.in_bounds(anchor) and StationGrid.is_lamp_surface(grid.get_machine(anchor)) and not grid.has_surface_overlay(anchor) and not grid.has_blueprint(anchor)
		Tool.CANDLE:
			return grid.in_bounds(anchor) and StationGrid.is_candle_surface(grid.get_machine(anchor)) and not grid.has_surface_overlay(anchor) and not grid.has_blueprint(anchor)
		Tool.NUTS:
			return grid.in_bounds(anchor) and StationGrid.is_nuts_surface(grid.get_machine(anchor)) and not grid.has_surface_overlay(anchor) and not grid.has_blueprint(anchor)
		Tool.WALL_LIGHT:
			return grid.in_bounds(anchor) and grid.get_tile(anchor) == StationGrid.Tile.FLOOR and not grid.has_wall_light(anchor) and not grid.has_blueprint(anchor) and grid.wall_light_has_wall(anchor)
		Tool.LIFE_SUPPORT, Tool.BED, Tool.BASIC_TABLE, Tool.GENERATOR, Tool.KITCHEN, Tool.VENDING, Tool.MEDICAL_BED, Tool.MEDICAL_VENDING, Tool.HOLOVISION, Tool.SABACC, Tool.HOLO_CHESS, Tool.TELESCOPE, Tool.CHAIR, Tool.REACTOR, Tool.PLANT, Tool.CREW_BUNK, Tool.REC_CONSOLE, Tool.TOILET, Tool.SHOWER, Tool.NIGHTSTAND, Tool.ROOM_PHONE, Tool.DRESSER, Tool.DOUBLE_BED, Tool.GOURMET_KITCHEN, Tool.ELEGANT_CHAIR, Tool.ELEGANT_TABLE, Tool.SOFA, Tool.FERN, Tool.FOUNTAIN, Tool.BAR, Tool.BEER_FRIDGE, Tool.BARSTOOL, Tool.WINE_RACK, Tool.LIQUOR_SHELF, Tool.JUKEBOX, Tool.LARGE_TABLE, Tool.BOOTH, Tool.REFRIGERATOR, Tool.LIFE_SUPPORT_MK_II, Tool.SUIT_RACK, Tool.FUEL_PUMP, Tool.FUEL_TANK, Tool.LARGE_FUEL_TANK, Tool.VERY_LARGE_FUEL_TANK, Tool.TRASHCAN, Tool.CAT_BED, Tool.MOUSETRAP, Tool.CAT_TOY, Tool.CRYOPOD, Tool.CANDLE, Tool.NUTS:
			# A machine goes on free floor. Multi-tile fixtures
			# check every footprint tile, so a sabacc table
			# overlapping a wall or a machine shows red.
			for c in _tool_footprint(anchor):
				if not grid.in_bounds(c):
					return false
				if grid.get_tile(c) != StationGrid.Tile.FLOOR:
					return false
				if grid.get_machine(c) != StationGrid.Machine.NONE:
					return false
				if grid.has_blueprint(c):
					return false
			# A telescope also needs a window to look through, or
			# the preview shows red before the click.
			if tool == Tool.TELESCOPE and not _telescope_has_window(anchor):
				return false
			if tool == Tool.FUEL_PUMP and not _pump_spot_valid(anchor):
				return false
			# A staff-only machine also needs a staff room, or the
			# preview shows red before the click.
			var machine: int = TOOL_FIXTURE[tool]
			if StationGrid.is_staff_only(machine) and not rooms.is_staff_room(anchor):
				return false
			return true
	return false


## The placement preview: a translucent fill and outline over every
## tile the current tool would occupy at the hovered cell, so the
## player sees where the item will actually land before clicking.
## Green when the placement is legal, red when it is not (wrong
## tile, occupied, or a missing requirement). For the erase tool
## the preview is the single hovered tile in white, as before. A
## multi-tile footprint shows all of its tiles at once, so a 2x2
## sabacc table reads as a 2x2 block and a 2x1 holovision set as a
## 2-wide bar before the click.
func _draw_placement_preview(canvas: CanvasItem) -> void:
	if not grid.in_bounds(_hover):
		return
	# No tool selected: nothing to place, so no preview.
	if tool == Tool.NONE:
		return
	var ok := _tool_can_place(_hover)
	var fill := Color(0.3, 0.9, 0.4, 0.25) if ok else Color(0.9, 0.3, 0.3, 0.25)
	var edge := Color(0.3, 0.9, 0.4, 0.9) if ok else Color(0.9, 0.3, 0.3, 0.9)
	for c in _tool_footprint(_hover):
		var r := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		canvas.draw_rect(r, fill)
		canvas.draw_rect(r, edge, false, 2.0)
	# A faint sprite over the footprint, when the tool's machine
	# has art: the preview then shows the item itself, in the
	# orientation it will be placed in, instead of only a coloured
	# block. That is what makes a 1x1 machine's orientation
	# readable — a 1x1 footprint is always a square, so the
	# coloured rect alone never shows which way it faces. The
	# sprite is faded like a blueprint ghost, so the green/red
	# validity tint still reads through it. Machines with no art
	# keep the coloured rect only.
	if tool == Tool.POSTER or tool == Tool.BARSIGN or tool == Tool.CLOCK:
		var decor_kind := StationGrid.Decor.CLOCK if tool == Tool.CLOCK else (StationGrid.Decor.POSTER if tool == Tool.POSTER else StationGrid.Decor.BARSIGN)
		var decor_variant := 0 if tool == Tool.CLOCK else (_poster_variant if tool == Tool.POSTER else _barsign_variant)
		_draw_decor_sprite(canvas, _hover, decor_kind, decor_variant, Color(1, 1, 1, 0.35))
	elif tool == Tool.WINDOW or tool == Tool.REINFORCED_WINDOW:
		var wr2 := Rect2(Vector2(_hover) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		var extra2: Array[Vector2i] = [_hover]
		var preview_sheet: Texture2D = REINFORCED_WINDOW_TEXTURE if tool == Tool.REINFORCED_WINDOW else WINDOW_TEXTURE
		_draw_wall_texture(preview_sheet, _hover, wr2, Color(1, 1, 1, 0.35), extra2, canvas)
	elif tool == Tool.WALL or tool == Tool.POLISHED_WALL:
		# A wall preview: the sheet state this cell will take,
		# faded under the validity tint, connecting to the placed
		# run around it.
		var sheet: Texture2D = PLATED_WALL_TEXTURE if tool == Tool.POLISHED_WALL else WALL_TEXTURE
		var wr := Rect2(Vector2(_hover) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		var extra: Array[Vector2i] = [_hover]
		_draw_wall_texture(sheet, _hover, wr, Color(1, 1, 1, 0.35), extra, canvas)
	elif TOOL_FIXTURE.has(tool):
		var machine: int = TOOL_FIXTURE[tool]
		if MACHINE_TILING_TEXTURES.has(machine):
			# A tiling preview: each footprint tile's mask region
			# from the sheet, faded — _draw_machine_art has no
			# tiling path, so without this the preview would be
			# only the green/red validity tint.
			var sheet: Texture2D = MACHINE_TILING_TEXTURES[machine]
			var cells := _tool_footprint(_hover)
			for cell in cells:
				var r := Rect2(Vector2(cell) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
				_draw_tiling_ghost_texture(canvas, sheet, cell, machine, cells, r, Color(1, 1, 1, 0.35))
		elif _machine_has_art(machine):
			var preview_facing: int = _tool_facing
			if machine == StationGrid.Machine.WALL_LIGHT:
				preview_facing = grid.wall_light_facing(_hover, _tool_facing)
			_draw_machine_art(canvas, machine, preview_facing, _rect_spanning(_tool_footprint(_hover)), Color(1, 1, 1, 0.35), true, _hover)


## Draw one door cell. A closed door shows its closed sprite; an
## open door — and a broken door, which is stuck open — shows the
## floor underneath and then its open sprite over it, so the
## doorway reads as a walkable threshold and the floor shows
## through wherever the open sprite is transparent. The grid
## stores no floor under a door (a door replaces a wall), so the
## view draws the ground tile itself; the open floor is the plain
## ground tile, not a floor variant — a door cell carries no
## variant. A broken door keeps its red X so the player sees it
## needs a staff repair (the broken_wall.png overlay is for wall
## breaches only). Staff doors have their own sprites, so
## they read apart from guest doors without an S marker. The
## sprites are drawn the same in both directions
## (orientation-neutral, like the floor textures); if the door art
## is a hinged door that needs an orientation, it can be inferred
## from the neighbouring walls, as the wall mask is.
func _draw_door(c: Vector2i, r: Rect2, t: int) -> void:
	var is_staff := t == StationGrid.Tile.STAFF_DOOR
	if grid.is_door_broken(c) or grid.is_door_open(c):
		draw_rect(r, TILE_COLORS[StationGrid.Tile.FLOOR])
		draw_texture_rect(GROUND_TILE_TEXTURE, r, false)
		var open_tex: Texture2D = STAFF_DOOR_OPEN_TEXTURE if is_staff else DOOR_OPEN_TEXTURE
		draw_texture_rect(open_tex, r, false)
		if grid.is_door_broken(c):
			_draw_broken_door_marker(r)
		return
	var closed_tex: Texture2D = STAFF_DOOR_CLOSED_TEXTURE if is_staff else DOOR_CLOSED_TEXTURE
	draw_texture_rect(closed_tex, r, false)


## A broken wall (a meteor cracked it) draws the animated
## broken_wall.png breach overlay over the wall texture, in
## place of the old red X (Matt, 2026-12-16). The frame comes
## from the shared animation tick plus the cell's starting-frame
## offset, like the open vent, so two breaches show different
## frames but advance simultaneously.
func _draw_broken_wall(cell: Vector2i, r: Rect2) -> void:
	var frame := _anim_frame(cell, BROKEN_WALL_FRAMES, BROKEN_WALL_FPS)
	var src := Rect2(Vector2(frame * TILE_SIZE, 0), Vector2(TILE_SIZE, TILE_SIZE))
	draw_texture_rect_region(BROKEN_WALL_TEXTURE, r, src)


## A broken door keeps the red X marker: the breach overlay is
## wall art, and a door stuck open needs its own read.
func _draw_broken_door_marker(r: Rect2) -> void:
	var font := ThemeDB.fallback_font
	draw_string(font, r.position + Vector2(11, 22), "X", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color("bf616a"))


## Wall decor over the wall run (Matt, 2026-12-27): posters
## 32x32 on one wall tile, bar signs 64x32 across two, both on
## the south face. Drawn after the tiles, before machines.
func _draw_decor(canvas: CanvasItem) -> void:
	for anchor_v in grid.decor_anchors():
		var anchor: Vector2i = anchor_v
		var entry: Dictionary = grid.decor_at(anchor)
		_draw_decor_sprite(canvas, anchor, int(entry.get("kind", 0)), int(entry.get("variant", 0)), Color.WHITE)


func _draw_decor_sprite(canvas: CanvasItem, anchor: Vector2i, kind: int, variant: int, modulate: Color) -> void:
	var origin := Vector2(anchor) * TILE_SIZE
	if kind == StationGrid.Decor.POSTER:
		var tex: Texture2D = POSTER_TEXTURES[variant % POSTER_TEXTURES.size()]
		canvas.draw_texture_rect(tex, Rect2(origin, Vector2(TILE_SIZE, TILE_SIZE)), false, modulate)
	elif kind == StationGrid.Decor.CLOCK:
		canvas.draw_texture_rect_region(CLOCK_TEXTURE, Rect2(origin, Vector2(TILE_SIZE, TILE_SIZE)), Rect2(0, 0, TILE_SIZE, TILE_SIZE), modulate)
	elif kind == StationGrid.Decor.BARSIGN:
		var tex2: Texture2D = BARSIGN_TEXTURES[variant % BARSIGN_TEXTURES.size()]
		var frames := maxi(1, int(tex2.get_width()) / 64)
		var frame := _anim_frame(anchor, frames, BARSIGN_FPS)
		var src := Rect2(Vector2(frame * 64, 0), Vector2(64, TILE_SIZE))
		canvas.draw_texture_rect_region(tex2, Rect2(origin, Vector2(64, TILE_SIZE)), src, modulate)


func _draw_vent_marker(r: Rect2, open: bool, cell: Vector2i) -> void:
	# The vent's own sprites (vent_closed/open.png, from the sheet's
	# Structure Sprites tab, res://assets/structures/): closed is the
	# sealed grille (one static 32x32), open is air flowing through
	# as an animated strip, so the state reads at a glance
	# like a door's open/closed slab. The old slat-line marker is
	# gone. The open frame comes from the animation clock, so an
	# open vent visibly flows.
	if not open:
		draw_texture_rect(VENT_CLOSED_TEXTURE, r, false)
		return
	var frame := _vent_open_frame(cell)
	var src := Rect2(Vector2(frame * TILE_SIZE, 0), Vector2(TILE_SIZE, TILE_SIZE))
	draw_texture_rect_region(VENT_OPEN_TEXTURE, r, src)


## Frames in the open-vent strip, derived from the texture width
## (VENT_FRAMES_FROM_TEXTURE): one 32px frame per TILE_SIZE of
## width, at least one, so swapping in a longer or shorter strip
## needs no code change.
func _vent_open_frames() -> int:
	return maxi(1, int(VENT_OPEN_TEXTURE.get_width()) / TILE_SIZE)


## The open vent's animation frame right now, from the same
## shared tick and per-cell starting-frame offset as the machine
## strips (6fps, wrapping over however many frames the strip
## carries), so two open vents show different frames but advance
## simultaneously.
func _vent_open_frame(cell: Vector2i) -> int:
	return _anim_frame(cell, _vent_open_frames(), VENT_OPEN_FPS)


## Build the four draw layers and the two shader materials.
## Called once from setup, before the first full lightmap
## rebuild creates the textures the materials sample.
func _create_lighting_layers() -> void:
	var shader := Shader.new()
	shader.code = LIGHTMAP_SHADER_CODE
	_glow_material = ShaderMaterial.new()
	_glow_material.shader = shader
	_glow_material.set_shader_parameter("mode", 0.0)
	_glow_material.set_shader_parameter("glow_alpha", GLOW_ALPHA)
	_glow_material.set_shader_parameter("smoothing", LIGHTMAP_SMOOTHING)
	_darkness_material = ShaderMaterial.new()
	_darkness_material.shader = shader
	_darkness_material.set_shader_parameter("mode", 1.0)
	_darkness_material.set_shader_parameter("darkness_alpha_max", DARKNESS_ALPHA)
	_darkness_material.set_shader_parameter("darkness_color", DARKNESS_COLOR)
	_darkness_material.set_shader_parameter("smoothing", LIGHTMAP_SMOOTHING)
	for mode in [LayerMode.GLOW, LayerMode.MACHINES, LayerMode.DARKNESS, LayerMode.TOP]:
		var layer := DrawLayer.new()
		layer.view = self
		layer.mode = mode
		layer.visible = USE_SHADER_LIGHTING
		if mode == LayerMode.GLOW:
			layer.material = _glow_material
			layer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		elif mode == LayerMode.DARKNESS:
			layer.material = _darkness_material
			layer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		add_child(layer)
		_layers.append(layer)


## Draw one child layer. Glow and darkness are one
## station-sized rect of the lightmap texture through the
## shader (bilinear filtering on the layer smooths the
## per-tile texels into per-pixel gradients); machines and
## the top layer are the old _draw sections, drawn into the
## layer's canvas instead of the parent's.
func _draw_layer(canvas: CanvasItem, mode: int) -> void:
	if grid == null:
		return
	match mode:
		LayerMode.GLOW, LayerMode.DARKNESS:
			_flush_lighting()
			if _lightmap_texture != null:
				var rect := Rect2(Vector2.ZERO, Vector2(grid.size) * TILE_SIZE)
				canvas.draw_texture_rect(_lightmap_texture, rect, false)
		LayerMode.MACHINES:
			_draw_machines(canvas)
			_draw_wall_lights(canvas)
			_draw_coffee_machines(canvas)
			_draw_lamps(canvas)
			_draw_tabletop(canvas)
			_draw_blueprints(canvas)
			_draw_mess(canvas)
		LayerMode.TOP:
			if overlay_mode != Overlay.OFF and rooms != null:
				_draw_room_overlay(canvas)
			_draw_selected_room(canvas)
			_draw_shuttles(canvas)
			_draw_raider_ships(canvas)
			_draw_laser_bolts(canvas)
			_draw_placement_preview(canvas)


## Brightness after the anti-smear shaping the shader
## applies (see LIGHTMAP_SMOOTHING), mirrored on CPU so
## agent tint matches the floor under the agent.
static func shaped_brightness(brightness: float) -> float:
	var b := clampf(brightness, 0.0, 1.0)
	return lerpf(b, smoothstep(0.0, 1.0, b), LIGHTMAP_SMOOTHING)


func _mark_lighting_dirty(cells: Array) -> void:
	for cell in cells:
		var c: Vector2i = cell
		_dirty_cells[c] = true


## Full lightmap rebuild: station load / first build only.
## Every later change goes through the incremental flush.
func _rebuild_lighting_full() -> void:
	if grid == null:
		return
	var count := grid.size.x * grid.size.y
	_own_brightness.resize(count)
	_own_colour.resize(count)
	_texel_brightness.resize(count)
	_texel_colour.resize(count)
	_light_cache.clear()
	_cell_lights.clear()
	_dirty_cells.clear()
	_lightmap_image = Image.create(grid.size.x, grid.size.y, false, Image.FORMAT_RGBA8)
	_mask_image = Image.create(grid.size.x, grid.size.y, false, Image.FORMAT_RGBA8)
	var affected: Dictionary = {}
	_sync_light_set(affected)
	_light_set_dirty = false
	var all_cells: Dictionary = {}
	for y in grid.size.y:
		for x in grid.size.x:
			all_cells[Vector2i(x, y)] = true
	_composite_cells(all_cells)
	_upload_lightmap()


## Incremental lightmap update, coalesced: however many door
## toggles, tile edits and machine changes landed since the
## last flush, each affected light recomputes once and each
## affected cell recomposites once. Returns true when texels
## changed (the caller redraws). A light can only be
## rerouted by a changed cell within LIGHT_RANGE Manhattan
## steps of its anchor — its BFS never reaches farther — so
## door traffic in one wing never recomputes lights in
## another. On/powered/colour/intensity changes are caught
## by comparing cached state (power and the inspector
## setters emit no signal).
func _flush_lighting() -> bool:
	if grid == null:
		return false
	if _texel_brightness.is_empty():
		_rebuild_lighting_full()
		return true
	var affected: Dictionary = {}
	# Light-set sync first: a removed light must leave the
	# cache before dirty-cell recomputes can name it.
	if _light_set_dirty:
		_sync_light_set(affected)
		_light_set_dirty = false
	if not _dirty_cells.is_empty():
		var anchors_to_recompute: Dictionary = {}
		for cell in _dirty_cells:
			var c: Vector2i = cell
			affected[c] = true
			for anchor in _light_cache:
				var a: Vector2i = anchor
				# WALL_LIGHT_DIRTY_GATE_SOURCE_CELL: a wall
				# light's cache key is its cell + WALL_SOURCE_
				# OFFSET, so the range gate must measure from
				# _source_cell(a) — measuring from the key put
				# every wall light ~1000 tiles away and door
				# toggles / tile edits never recomputed one,
				# so wall light never spilled through a door
				# opening (Matt, 2026-12-30).
				var a_cell := _source_cell(a)
				if absi(a_cell.x - c.x) + absi(a_cell.y - c.y) <= StationGrid.LIGHT_RANGE:
					anchors_to_recompute[a] = true
		_dirty_cells.clear()
		for anchor in anchors_to_recompute:
			var a: Vector2i = anchor
			_recompute_light(a, affected)
	_sync_light_states(affected)
	if affected.is_empty():
		return false
	_composite_cells(affected)
	_upload_lightmap()
	return true


## Rescan which light sources exist: light fixtures and
## emissive machines (Matt, 2026-12-14 — vending/holovision
## white, life support turquoise, Mk II lime, generator fire
## orange, all faint). Added sources compute, removed
## sources withdraw their contributions, survivors fall
## through to the state comparison.
func _sync_light_set(affected: Dictionary) -> void:
	var present: Dictionary = {}
	for anchor in grid.machine_anchors():
		var a: Vector2i = anchor
		if _is_light_source(a):
			present[a] = true
	# Bar signs are decor, not machines: their anchors join
	# the same source set (a sign anchor is a wall tile, so it
	# can never collide with a machine anchor on floor).
	for anchor in grid.decor_anchors():
		var a: Vector2i = anchor
		if _is_light_source(a):
			present[a] = true
	for anchor in grid.wall_light_cells():
		var a: Vector2i = anchor
		present[a + WALL_SOURCE_OFFSET] = true
	for anchor in grid.lamp_cells():
		var a: Vector2i = anchor
		present[a + LAMP_SOURCE_OFFSET] = true
	for anchor in grid.candle_cells():
		var a: Vector2i = anchor
		present[a + CANDLE_SOURCE_OFFSET] = true
	for anchor in _light_cache.keys():
		var a: Vector2i = anchor
		if not present.has(a):
			_remove_light(a, affected)
	for anchor in present:
		var a: Vector2i = anchor
		if not _light_cache.has(a) or _light_state_changed(a):
			_recompute_light(a, affected)


## Poll cached lights for on/powered/colour/intensity drift.
func _sync_light_states(affected: Dictionary) -> void:
	for anchor in _light_cache.keys():
		var a: Vector2i = anchor
		if _light_state_changed(a):
			_recompute_light(a, affected)


## A light source is a light fixture (wall light, lamp —
## player-set colour/intensity), an emissive machine
## (fixed faint colour, StationGrid.emission_color), or a
## bar sign (neon in its variant's lettering colour,
## StationGrid.barsign_light_color, Matt 2026-12-27). All
## feed the same cache/composite; only the colour, intensity
## and tile walk differ. Service-hours lights-follow never
## switches emissives or signs: emissives follow the
## machine's own on/powered/worn state, like the glow off a
## screen, and a sign is free decor with no power or toggle —
## always on while placed. The event light override likewise
## recolours fixtures only; neon keeps its lettering colour.
const WALL_SOURCE_OFFSET := Vector2i(1000, 0)  # cache key apart from a lamp/emissive sharing the cell
const LAMP_SOURCE_OFFSET := Vector2i(2000, 0)  # cache key apart from the surface machine (and any wall light) sharing the segment cell
const CANDLE_SOURCE_OFFSET := Vector2i(3000, 0)  # candle warm glow, apart from surface/lamp/wall keys; glow only, never fixture brightness


func _is_candle_source(anchor: Vector2i) -> bool:
	return anchor.x >= CANDLE_SOURCE_OFFSET.x


func _is_lamp_source(anchor: Vector2i) -> bool:
	return anchor.x >= LAMP_SOURCE_OFFSET.x and not _is_candle_source(anchor)


func _is_wall_source(anchor: Vector2i) -> bool:
	return anchor.x >= WALL_SOURCE_OFFSET.x and not _is_lamp_source(anchor) and not _is_candle_source(anchor)


func _source_cell(anchor: Vector2i) -> Vector2i:
	if _is_candle_source(anchor):
		return anchor - CANDLE_SOURCE_OFFSET
	if _is_lamp_source(anchor):
		return anchor - LAMP_SOURCE_OFFSET
	return anchor - WALL_SOURCE_OFFSET if _is_wall_source(anchor) else anchor


func _is_light_source(anchor: Vector2i) -> bool:
	if _is_candle_source(anchor):
		return grid.has_candle(_source_cell(anchor))
	if _is_lamp_source(anchor):
		return grid.has_lamp(_source_cell(anchor))
	if _is_wall_source(anchor):
		return grid.has_wall_light(_source_cell(anchor))
	var machine := grid.get_machine(anchor)
	return StationGrid.is_emissive_machine(machine) or grid.is_barsign(anchor)


func _source_colour(anchor: Vector2i) -> Color:
	if _is_candle_source(anchor):
		return StationGrid.CANDLE_LIGHT_COLOR
	if _is_lamp_source(anchor):
		return effective_light_color(_source_cell(anchor))
	if _is_wall_source(anchor):
		return effective_light_color(_source_cell(anchor))
	if grid.is_barsign(anchor):
		return grid.barsign_light_color(anchor)
	var machine := grid.get_machine(anchor)
	if StationGrid.is_emissive_machine(machine):
		return StationGrid.emission_color(machine)
	return effective_light_color(anchor)


func _source_intensity(anchor: Vector2i) -> float:
	if _is_candle_source(anchor):
		return StationGrid.CANDLE_LIGHT_INTENSITY
	if _is_lamp_source(anchor):
		return grid.light_intensity(_source_cell(anchor))
	if _is_wall_source(anchor):
		return grid.wall_light_intensity(_source_cell(anchor))
	if grid.is_barsign(anchor):
		return StationGrid.BARSIGN_LIGHT_INTENSITY
	if StationGrid.is_emissive_machine(grid.get_machine(anchor)):
		return StationGrid.EMISSION_INTENSITY
	return grid.light_intensity(anchor)


## On/powered/worn for any source kind: a bar sign has none
## of the three (no switch, no power draw, never wears), so
## it reads on/powered/whole for as long as it is placed.
func _source_on(anchor: Vector2i) -> bool:
	if _is_candle_source(anchor):
		return true
	if _is_lamp_source(anchor):
		return grid.lamp_on(_source_cell(anchor))
	if _is_wall_source(anchor):
		return grid.wall_light_on(_source_cell(anchor))
	return grid.is_barsign(anchor) or grid.is_machine_on(anchor)


func _source_powered(anchor: Vector2i) -> bool:
	if _is_candle_source(anchor):
		return true
	if _is_lamp_source(anchor):
		return _power == null or _power.is_lamp_powered(_source_cell(anchor))
	if _is_wall_source(anchor):
		return _power == null or _power.is_wall_light_powered(_source_cell(anchor))
	return grid.is_barsign(anchor) or _power == null or _power.is_powered(anchor)


func _source_worn(anchor: Vector2i) -> bool:
	return not _is_wall_source(anchor) and not _is_lamp_source(anchor) and not _is_candle_source(anchor) and not grid.is_barsign(anchor) and grid.is_worn(anchor)


func _light_state_changed(anchor: Vector2i) -> bool:
	var entry: Dictionary = _light_cache[anchor]
	if bool(entry["on"]) != _source_on(anchor):
		return true
	if bool(entry["powered"]) != _source_powered(anchor):
		return true
	if bool(entry["worn"]) != _source_worn(anchor):
		return true
	var colour: Color = entry["colour"]
	if colour != _source_colour(anchor):
		return true
	return float(entry["intensity"]) != _source_intensity(anchor)


## Recompute one light's cached contributions: withdraw the
## old lit cells from the reverse index, run its BFS (empty
## while off or unpowered), index the new cells. Old and new
## cells join `affected` for recompositing.
func _recompute_light(anchor: Vector2i, affected: Dictionary) -> void:
	if not _is_light_source(anchor):
		if _light_cache.has(anchor):
			_remove_light(anchor, affected)
		return
	if _light_cache.has(anchor):
		var old_entry: Dictionary = _light_cache[anchor]
		var old_lit: Dictionary = old_entry["lit"]
		for cell in old_lit:
			var c: Vector2i = cell
			affected[c] = true
			_unindex_light_cell(anchor, c)
	var on := _source_on(anchor)
	var powered := _source_powered(anchor)
	var lit: Dictionary = {}
	# Worn emits nothing: a worn generator still reads powered
	# (producers are powered while on), so gate worn explicitly
	# to match the off sprite it now draws.
	if on and powered and not _source_worn(anchor):
		if _is_candle_source(anchor):
			lit = grid.candle_light_tiles(_source_cell(anchor))
		elif _is_lamp_source(anchor):
			lit = grid.light_tiles(_source_cell(anchor))
		elif _is_wall_source(anchor):
			lit = grid.wall_light_tiles(_source_cell(anchor))
		elif grid.is_barsign(anchor):
			lit = grid.barsign_light_tiles(anchor)
		elif StationGrid.is_emissive_machine(grid.get_machine(anchor)):
			lit = grid.emission_tiles(anchor)
		else:
			lit = grid.light_tiles(anchor)
	for cell in lit:
		var c: Vector2i = cell
		affected[c] = true
		var anchors: Array = _cell_lights.get(c, [])
		anchors.append(anchor)
		_cell_lights[c] = anchors
	_light_cache[anchor] = {
		"on": on,
		"powered": powered,
		"worn": _source_worn(anchor),
		"colour": _source_colour(anchor),
		"intensity": _source_intensity(anchor),
		"lit": lit,
	}


func _remove_light(anchor: Vector2i, affected: Dictionary) -> void:
	var entry: Dictionary = _light_cache[anchor]
	var lit: Dictionary = entry["lit"]
	for cell in lit:
		var c: Vector2i = cell
		affected[c] = true
		_unindex_light_cell(anchor, c)
	_light_cache.erase(anchor)


func _unindex_light_cell(anchor: Vector2i, cell: Vector2i) -> void:
	var anchors: Array = _cell_lights.get(cell, [])
	anchors.erase(anchor)
	if anchors.is_empty():
		_cell_lights.erase(cell)
	else:
		_cell_lights[cell] = anchors


## Recomposite the affected cells (plus their neighbours,
## whose borrowed texels read these cells) into the texel
## arrays and the lightmap/mask images. Own value first:
## brightness is the MAX contribution, colour is blended
## weighted by contribution — the _collect_lights maths,
## per cell, over only the lights the reverse index names.
## Texel value: own for floor and for any cell light
## reaches directly (an open door, a window, space
## outside the glass — Matt, 2026-12-15: light passes
## windows, so a suited agent out there samples a lit
## texel; the mask still keeps space undarkened and
## unglowed), brightest neighbour's own value for
## walls/closed doors/vents.
func _composite_cells(affected: Dictionary) -> void:
	var cells: Dictionary = {}
	for cell in affected:
		var c: Vector2i = cell
		if not grid.in_bounds(c):
			continue
		cells[c] = true
		for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			var n: Vector2i = c + dir
			if grid.in_bounds(n):
				cells[n] = true
	for cell in cells:
		var c: Vector2i = cell
		var best := 0.0
		var colour_sum := Color(0.0, 0.0, 0.0, 0.0)
		var weight := 0.0
		var anchors: Array = _cell_lights.get(c, [])
		for anchor in anchors:
			var a: Vector2i = anchor
			var entry: Dictionary = _light_cache[a]
			var lit: Dictionary = entry["lit"]
			var b: float = float(lit.get(c, 0.0))
			if b <= 0.0:
				continue
			best = maxf(best, b)
			var colour: Color = entry["colour"]
			colour_sum = Color(
				colour_sum.r + colour.r * b,
				colour_sum.g + colour.g * b,
				colour_sum.b + colour.b * b, 1.0)
			weight += b
		var idx := c.y * grid.size.x + c.x
		_own_brightness[idx] = best
		if weight > 0.0:
			_own_colour[idx] = Color(
				colour_sum.r / weight, colour_sum.g / weight,
				colour_sum.b / weight, 1.0)
		else:
			_own_colour[idx] = StationGrid.LIGHT_DEFAULT_COLOR
	for cell in cells:
		var c: Vector2i = cell
		var idx := c.y * grid.size.x + c.x
		var t := grid.get_tile(c)
		var b := _own_brightness[idx]
		var colour := _own_colour[idx]
		if b <= 0.0 and t != StationGrid.Tile.FLOOR \
				and t != StationGrid.Tile.SPACE:
			for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var n: Vector2i = c + dir
				if not grid.in_bounds(n):
					continue
				var n_idx := n.y * grid.size.x + n.x
				if _own_brightness[n_idx] > b:
					b = _own_brightness[n_idx]
					colour = _own_colour[n_idx]
		_texel_brightness[idx] = b
		_texel_colour[idx] = colour
		_lightmap_image.set_pixel(c.x, c.y, Color(colour.r, colour.g, colour.b, b))
		var station := 0.0 if t == StationGrid.Tile.SPACE else 1.0
		var glow := 0.0
		if t == StationGrid.Tile.FLOOR:
			glow = 1.0
		elif (t == StationGrid.Tile.DOOR or t == StationGrid.Tile.STAFF_DOOR) and grid.is_door_open(c):
			glow = 1.0
		_mask_image.set_pixel(c.x, c.y, Color(station, glow, 0.0, 1.0))


## Push the images to the GPU. Whole-texture re-upload
## (200x200 RGBA = 160KB per texture) on flush frames only;
## clean frames upload nothing.
func _upload_lightmap() -> void:
	if _lightmap_texture == null:
		_lightmap_texture = ImageTexture.create_from_image(_lightmap_image)
		_mask_texture = ImageTexture.create_from_image(_mask_image)
		_glow_material.set_shader_parameter("mask_texture", _mask_texture)
		_darkness_material.set_shader_parameter("mask_texture", _mask_texture)
	else:
		_lightmap_texture.update(_lightmap_image)
		_mask_texture.update(_mask_image)


## A/B fallback collect (USE_SHADER_LIGHTING false): every
## switched-on, powered light's reach, collected once
## per _draw for both the glow and the darkness (each
## light_tiles call is a breadth-first walk, so collecting
## twice would double that cost on every hover redraw).
## Returns {"glows": [{color, lit}], "brightness": cell ->
## brightest light reaching it, "colour": cell -> blended
## light colour reaching it}. Brightness is the MAX over
## lights, not a sum: two dim lights do not make a tile
## brighter than either, and the darkness alpha stays in
## [0, DARKNESS_ALPHA] by construction. Colour is the
## opposite: every light contributes colour * its
## brightness at the tile, divided by the summed
## brightness, so overlapping coloured lights blend
## (Matt, 2026-12-14) while the floor darkness/glow,
## which read only brightness and the per-light glows,
## are unchanged.
func _collect_lights() -> Dictionary:
	var glows: Array = []
	var brightness: Dictionary = {}
	var colour_sum: Dictionary = {}
	var weight_sum: Dictionary = {}
	var collect_anchors: Array = grid.machine_anchors() + grid.decor_anchors()
	for wc in grid.wall_light_cells():
		collect_anchors.append(wc + WALL_SOURCE_OFFSET)
	for lc in grid.lamp_cells():
		collect_anchors.append(lc + LAMP_SOURCE_OFFSET)
	for cc in grid.candle_cells():
		collect_anchors.append(cc + CANDLE_SOURCE_OFFSET)
	for anchor in collect_anchors:
		if not _is_light_source(anchor):
			continue
		if not _source_on(anchor):
			continue
		if not _source_powered(anchor):
			continue
		if _source_worn(anchor):
			continue
		var lit: Dictionary
		if _is_candle_source(anchor):
			lit = grid.candle_light_tiles(_source_cell(anchor))
		elif _is_lamp_source(anchor):
			lit = grid.light_tiles(_source_cell(anchor))
		elif _is_wall_source(anchor):
			lit = grid.wall_light_tiles(_source_cell(anchor))
		elif grid.is_barsign(anchor):
			lit = grid.barsign_light_tiles(anchor)
		elif StationGrid.is_emissive_machine(grid.get_machine(anchor)):
			lit = grid.emission_tiles(anchor)
		else:
			lit = grid.light_tiles(anchor)
		if lit.is_empty():
			continue
		var colour: Color = _source_colour(anchor)
		glows.append({"color": colour, "lit": lit})
		for cell in lit:
			var b: float = float(lit[cell])
			if b > float(brightness.get(cell, 0.0)):
				brightness[cell] = b
			if b > 0.0:
				var sum: Color = colour_sum.get(cell, Color(0.0, 0.0, 0.0, 0.0))
				colour_sum[cell] = Color(
					sum.r + colour.r * b,
					sum.g + colour.g * b,
					sum.b + colour.b * b, 1.0)
				weight_sum[cell] = float(weight_sum.get(cell, 0.0)) + b
	var blended: Dictionary = {}
	for cell in colour_sum:
		var weight: float = float(weight_sum[cell])
		if weight <= 0.0:
			continue
		var sum: Color = colour_sum[cell]
		blended[cell] = Color(sum.r / weight, sum.g / weight, sum.b / weight, 1.0)
	return {"glows": glows, "brightness": brightness, "colour": blended}


## The glow of every wall light that is switched on and powered:
## a warm translucent tint on each tile the light reaches, fading
## with distance, in the light's own RGB. The lit tiles come from
## grid.light_tiles (breadth-first through floor, windows, space
## and open doors, blocked by walls, closed doors and vents);
## glow is drawn only on floor and open-door tiles, matching the
## shader mask's G channel — light through a window tints the
## agent outside it but paints no glow on the glass or on space.
## Drawn after the floor, before the machines and the
## darkness, so fixtures read on top of the light and the
## darkness then cuts by the same brightness.
## The alpha cap is 0.6 at full intensity on the light's own
## tile (Matt, 2026-12-07: dialled back from 0.84 — the 3x value
## was too hot), falling off with the per-tile brightness
## light_tiles already computed.
func _draw_lights(lights: Dictionary) -> void:
	var glows: Array = lights["glows"]
	for entry in glows:
		var glow_entry: Dictionary = entry
		var color: Color = glow_entry["color"]
		var lit: Dictionary = glow_entry["lit"]
		for cell in lit:
			var brightness: float = float(lit[cell])
			if brightness <= 0.0:
				continue
			var c: Vector2i = cell
			var t := grid.get_tile(c)
			if t != StationGrid.Tile.FLOOR and not ((t == StationGrid.Tile.DOOR \
					or t == StationGrid.Tile.STAFF_DOOR) and grid.is_door_open(c)):
				continue
			var r := Rect2(Vector2(cell) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
			var glow := Color(color.r, color.g, color.b, 0.6 * brightness)
			draw_rect(r, glow)


## Darkness alpha for a tile at `brightness` (0 = no light
## reaches it, 1 = a full-intensity light's own tile):
## DARKNESS_ALPHA unlit, falling linearly to 0 fully lit.
static func darkness_alpha(brightness: float) -> float:
	return DARKNESS_ALPHA * (1.0 - clampf(brightness, 0.0, 1.0))


## Sprite tint for an agent standing in light of the given
## brightness and blended colour: agents darken with the
## room and take the light's colour (Matt, 2026-12-14).
## The unlit end is the darkness layer's effect as a
## multiply — white lerped toward DARKNESS_COLOR by
## DARKNESS_ALPHA, matching the floor under the agent.
## The lit end is the blended light colour NORMALISED
## against the default warm white (each channel divided
## by the default's, clamped to 1), so a default light at
## full brightness tints exactly white as before this
## change, while a pure red light washes the agent red
## and a pure blue one blue. Between the ends the tint
## lerps by clamped brightness; with a white/default
## colour that lerp is identical to the old
## WHITE.lerp(DARKNESS_COLOR, darkness_alpha(brightness))
## at every brightness, so the existing look does not
## shift under default lights.
static func light_tint(brightness: float, colour: Color = Color.WHITE) -> Color:
	var base: Color = StationGrid.LIGHT_DEFAULT_COLOR
	var lit := Color(
		clampf(colour.r / base.r, 0.0, 1.0),
		clampf(colour.g / base.g, 0.0, 1.0),
		clampf(colour.b / base.b, 0.0, 1.0), 1.0)
	var unlit: Color = Color.WHITE.lerp(DARKNESS_COLOR, DARKNESS_ALPHA)
	return unlit.lerp(lit, clampf(brightness, 0.0, 1.0))


## Modulate for a light fixture's own sprite (wall light
## and lamp, Matt 2026-12-14): the configured colour
## NORMALISED against the default warm white, exactly
## light_tint at full brightness, so a default light's
## sprite draws untinted as before while a deep red
## light's fixture reads red instead of plain yellow.
## Applied only while the light is on and powered (see
## _draw_machines): off keeps the grey off-sprite and
## unpowered keeps the darkened sprite, neither carrying
## the colour of light it is not emitting. Blueprint
## ghosts and the placement preview stay untinted — a
## light being placed has no configured colour yet, and
## the default normalises to white anyway.
static func light_sprite_tint(colour: Color) -> Color:
	return light_tint(1.0, colour)


## Brightest light reaching `cell`: the cell's lightmap
## texel, where wall/closed-door/vent cells already carry
## their brightest neighbour's borrowed value and window/
## space cells carry the light passing the glass (see
## _composite_cells), so an agent in a lit room's doorway
## — or suited outside its window — is lit, not full-dark.
func brightness_at(cell: Vector2i) -> float:
	_flush_lighting()
	if grid == null or not grid.in_bounds(cell):
		return 0.0
	return _texel_brightness[cell.y * grid.size.x + cell.x]


## Brightest FIXTURE light (wall light / lamp) reaching
## `cell`, machine emission and bar-sign neon excluded
## (a sign anchor is a wall tile with no machine, so the
## is_light_machine filter drops it; Matt, 2026-12-18:
## the dark-room satisfaction malus keys on room lighting,
## and an emissive machine's own glow — peak
## EMISSION_INTENSITY 0.35, 0.2625 on the adjacent seat —
## must not clear the guest's 0.15 threshold by itself or
## a holovision/vending/medical bed in a pitch-black room
## would count as lit). Same cached contributions the
## lightmap composites, filtered to light fixtures through
## the _cell_lights reverse index, so off / unpowered /
## worn fixtures contribute nothing (their cached lit is
## empty) and a dimmed fixture counts at its dimmed level.
## Sampled on guest use completion only, never per frame:
## one reverse-index lookup over the few sources reaching
## the cell. No borrowed-neighbour texel: the guest stands
## on a floor seat/footprint cell light reaches directly.
func fixture_brightness_at(cell: Vector2i) -> float:
	_flush_lighting()
	return _fixture_brightness_cached(cell)


## fixture_brightness_at without the flush, for callers
## that flush once and then query many cells (the lighting
## overlay cache rebuild).
func _fixture_brightness_cached(cell: Vector2i) -> float:
	if grid == null or not grid.in_bounds(cell):
		return 0.0
	var best := 0.0
	var anchors: Array = _cell_lights.get(cell, [])
	for anchor in anchors:
		var a: Vector2i = anchor
		if not _is_wall_source(a) and not _is_lamp_source(a):
			continue
		var entry: Dictionary = _light_cache[a]
		var lit: Dictionary = entry["lit"]
		best = maxf(best, float(lit.get(cell, 0.0)))
	return best


## Blended colour of the light reaching `cell`: the texel
## colour, borrowed-neighbour included. The default warm
## white where no light reaches (the tint's brightness
## factor makes it moot there).
func light_colour_at(cell: Vector2i) -> Color:
	_flush_lighting()
	if grid == null or not grid.in_bounds(cell):
		return Color.WHITE
	return _texel_colour[cell.y * grid.size.x + cell.x]


## The light tint for an agent standing on `cell`: the
## darkness multiply, coloured by the blended light
## reaching the cell. Cell-stepped; agent_tint_at is the
## smooth per-pixel version Main actually pushes.
func light_tint_at(cell: Vector2i) -> Color:
	return light_tint(brightness_at(cell), light_colour_at(cell))


## Bilinear sample of the lightmap texels at pixel position
## `pos` (texel centres sit at cell centres), returning
## {"brightness": float, "colour": Color}. This is the CPU
## mirror of the shader's texture filtering, so an agent
## crossing a gradient brightens smoothly instead of
## stepping at tile boundaries. Coordinates clamp at the
## grid edge.
func sample_light(pos: Vector2) -> Dictionary:
	_flush_lighting()
	if grid == null or _texel_brightness.is_empty():
		return {"brightness": 0.0, "colour": Color.WHITE}
	var cell_pos := pos / TILE_SIZE - Vector2(0.5, 0.5)
	var base := Vector2i(int(floor(cell_pos.x)), int(floor(cell_pos.y)))
	var frac := cell_pos - Vector2(base)
	var brightness := 0.0
	var colour := Color(0.0, 0.0, 0.0, 0.0)
	for dy in 2:
		for dx in 2:
			var c := Vector2i(
				clampi(base.x + dx, 0, grid.size.x - 1),
				clampi(base.y + dy, 0, grid.size.y - 1))
			var w := (frac.x if dx == 1 else 1.0 - frac.x) \
				* (frac.y if dy == 1 else 1.0 - frac.y)
			var idx := c.y * grid.size.x + c.x
			brightness += w * _texel_brightness[idx]
			colour += _texel_colour[idx] * w
	return {"brightness": brightness, "colour": Color(colour.r, colour.g, colour.b, 1.0)}


## How strongly a bolt at `distance` pixels from an agent,
## faded to `fade` of its life, tints that agent: full
## BOLT_LIGHT_STRENGTH on the beam, zero at
## BOLT_LIGHT_RADIUS, quadratic between (gentle at the edge,
## so an agent crossing the radius boundary does not pop),
## scaled by the fade so the tint dies with the bolt.
static func bolt_light_strength(distance: float, fade: float) -> float:
	if distance >= BOLT_LIGHT_RADIUS:
		return 0.0
	var falloff := 1.0 - distance / BOLT_LIGHT_RADIUS
	return BOLT_LIGHT_STRENGTH * clampf(fade, 0.0, 1.0) * falloff * falloff


## The tint for an agent on `cell` at pixel position `pos`:
## its ambient light tint (bilinear-sampled at `pos` under
## shader lighting, cell-stepped in the A/B fallback),
## washed toward the colour of any
## live laser bolt whose beam passes near it (Matt,
## 2026-12-14). The bolt colour is normalised exactly as
## coloured room light is — light_tint(1.0, colour) is the
## colour divided by the default warm white, clamped — so a
## red bolt in a warm-lit room reads the same red a red lamp
## would give. Several bolts blend: their colours average
## weighted by strength, and the combined strength saturates
## (1 - product of (1 - strength)) rather than summing past
## 1, so a crossfire washes harder than one bolt but never
## blows out. No second BFS: bolts are few and live 0.15s,
## so this is one distance-to-segment per live bolt.
func agent_tint_at(cell: Vector2i, pos: Vector2) -> Color:
	var ambient: Color
	if USE_SHADER_LIGHTING:
		var sampled := sample_light(pos)
		var sampled_colour: Color = sampled["colour"]
		ambient = light_tint(
			shaped_brightness(float(sampled["brightness"])), sampled_colour)
	else:
		ambient = light_tint_at(cell)
	if _laser_bolts.is_empty():
		return ambient
	var weight := 0.0
	var colour_sum := Color(0.0, 0.0, 0.0, 0.0)
	var remaining := 1.0
	for bolt in _laser_bolts:
		var entry: Dictionary = bolt
		var fade := clampf(float(entry["ttl"]) / BOLT_LIFETIME, 0.0, 1.0)
		if fade <= 0.0:
			continue
		var from_pos: Vector2 = entry["from"]
		var to_pos: Vector2 = entry["to"]
		var closest := Geometry2D.get_closest_point_to_segment(pos, from_pos, to_pos)
		var strength := bolt_light_strength(pos.distance_to(closest), fade)
		if strength <= 0.0:
			continue
		var bolt_colour: Color = entry["color"]
		var target := light_tint(1.0, bolt_colour)
		colour_sum = Color(
			colour_sum.r + target.r * strength,
			colour_sum.g + target.g * strength,
			colour_sum.b + target.b * strength, 1.0)
		weight += strength
		remaining *= 1.0 - strength
	if weight <= 0.0:
		return ambient
	var blended := Color(
		colour_sum.r / weight, colour_sum.g / weight, colour_sum.b / weight, 1.0)
	return ambient.lerp(blended, 1.0 - remaining)


## The darkness layer (phase 3 step 5): every non-space
## tile is darkened by darkness_alpha() of the brightest
## light reaching it, drawn over floor and machines so a
## closed, unlit room reads dark and a lit room cuts
## through. Space is never darkened (the starfield is
## already dark, and shuttles draw after this). Light
## reaches floor, window, space and open-door tiles
## (grid.light_tiles), so a wall, closed door or vent
## tile borrows the brightest of its four
## neighbours — the hull ring around a lit room is lit,
## around a dark room it is dark, instead of every wall
## sitting at full darkness alpha.
func _draw_darkness(lights: Dictionary) -> void:
	var brightness: Dictionary = lights["brightness"]
	for c in grid.non_space_cells():
		if grid.get_tile(c) == StationGrid.Tile.SPACE:
			continue
		var b: float = float(brightness.get(c, 0.0))
		if b <= 0.0 and grid.get_tile(c) != StationGrid.Tile.FLOOR:
			for dir in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				b = maxf(b, float(brightness.get(c + dir, 0.0)))
		var alpha := darkness_alpha(b)
		if alpha <= 0.001:
			continue
		var r := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		draw_rect(r, Color(DARKNESS_COLOR.r, DARKNESS_COLOR.g, DARKNESS_COLOR.b, alpha))


## Outline the room the hours panel is open on (ROOMS
## overlay only), one border per cell so an L-shaped room
## outlines as itself, not as its bounding box.
func _draw_selected_room(canvas: CanvasItem) -> void:
	if overlay_mode != Overlay.ROOMS or rooms == null:
		return
	if _selected_room_cell == Vector2i(-1, -1):
		return
	var room := rooms.room_at(_selected_room_cell)
	if room == null:
		return
	for c in room.cells:
		var r := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		canvas.draw_rect(r, Color(1.0, 0.85, 0.2, 0.9), false, 2.0)


func _draw_machines(canvas: CanvasItem) -> void:
	var font := ThemeDB.fallback_font
	for c in grid.machine_cells():
		var fixture := grid.get_machine(c)
		var look: Dictionary = FIXTURE_LOOK[fixture]
		var anchor := grid.machine_anchor(c)
		# Explicit bool: `c` comes from machine_cells(), which
		# returns an untyped Array, so `c` is a Variant and
		# `anchor == c` has no type for `:=` to infer (parse error).
		var is_anchor: bool = anchor == c
		# Dimming, as a modulate colour: off = grey, on but
		# unpowered = darkened. Same values as the old rects.
		# A light that is on and powered instead carries its
		# configured colour normalised against the default
		# warm white (light_sprite_tint), so the fixture
		# matches the light it emits; off/unpowered lights
		# emit nothing and keep the plain grey/darkened
		# sprite. Inspector colour edits already request a
		# redraw (Main.set_light_color), so this updates live.
		var modulate := Color.WHITE
		if not grid.is_machine_on(c):
			modulate = MACHINE_OFF_COLOR
		elif _power != null and not _power.is_powered(c):
			modulate = Color.WHITE.darkened(0.55)
		elif StationGrid.is_light_machine(fixture):
			modulate = light_sprite_tint(effective_light_color(anchor))
		var has_art := _machine_has_art(fixture)
		if MACHINE_TILING_TEXTURES.has(fixture):
			# A tiling machine is drawn per tile, not once at the
			# anchor: each tile picks its own mask region from the
			# sheet by its same-type neighbours, so a row of
			# dining tables joins and a 2x2 table reads as one
			# piece. The flat colour is drawn underneath in
			# _draw(), so any transparent part of the art still
			# shows the floor colour beneath.
			var sheet: Texture2D = MACHINE_TILING_TEXTURES[fixture]
			var r := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
			_draw_tiling_machine_texture(canvas, sheet, c, fixture, r, modulate)
		elif has_art and is_anchor:
			# Draw once, spanning the whole footprint, so a 2x2
			# table is not stamped four times. The rect is the
			# full footprint: no inset, the art draws at the size
			# it was made (a wall light's edge meets its wall
			# exactly, because the art has the fixture right on
			# the edge of the 32x32).
			# Off sprite on effective off (Matt, 2026-12-16):
			# switched off, unpowered, or worn all pass
			# is_on false, so _strip_texture picks off_texture
			# and state textures pick their off file; the red
			# border + "!" below still mark worn as broken.
			_draw_machine_art(canvas, fixture, grid.machine_facing(anchor), _machine_footprint_rect(anchor, fixture), modulate, _machine_effectively_on(anchor), anchor)
		elif not has_art:
			var r := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE)).grow(-4)
			var color: Color = look["color"]
			if not grid.is_machine_on(c):
				color = MACHINE_OFF_COLOR
			elif _power != null and not _power.is_powered(c):
				color = color.darkened(0.55)
			elif StationGrid.is_light_machine(fixture):
				# No-art fallback for a lit light: same
				# normalised colour tint as the sprite path.
				color = color * light_sprite_tint(effective_light_color(anchor))
			canvas.draw_rect(r, color)
			# The label goes on the anchor tile only, and only
			# while there is no sprite to read instead.
			if is_anchor:
				canvas.draw_string(font, r.position + Vector2(2, 15), look["label"], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.BLACK)
		# A worn-out facility is unusable until staff repair it: red
		# border and a "!" so it reads as broken, not just switched off.
		# Unchanged — it draws over a sprite exactly as over a rect.
		if grid.is_worn(c):
			var r2 := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE)).grow(-4)
			canvas.draw_rect(r2, Color("bf616a"), false, 2.0)
			if is_anchor:
				canvas.draw_string(font, r2.position + Vector2(22, 15), "!", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("bf616a"))


## Wall lights overlay their floor cell (shared tile, Matt
## 2026-12-27): drawn after machines so the fixture reads on
## the wall face over any machine sharing the cell.
func _draw_wall_lights(canvas: CanvasItem) -> void:
	for c in grid.wall_light_cells():
		var cell: Vector2i = c
		var on: bool = grid.wall_light_on(cell) and (_power == null or _power.is_wall_light_powered(cell))
		var modulate := Color.WHITE
		if not grid.wall_light_on(cell):
			modulate = MACHINE_OFF_COLOR
		elif _power != null and not _power.is_wall_light_powered(cell):
			modulate = Color.WHITE.darkened(0.55)
		else:
			modulate = light_sprite_tint(effective_light_color(cell))
		var r := Rect2(Vector2(cell) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		_draw_machine_art(canvas, StationGrid.Machine.WALL_LIGHT, grid.wall_light_facing_at(cell), r, modulate, on, cell)


## Coffee machines overlay their table/bar tile (Matt,
## 2026-12-26): sprite by cups left, grey when off, darkened
## unpowered, red border + "!" when broken.
func _draw_coffee_machines(canvas: CanvasItem) -> void:
	var font := ThemeDB.fallback_font
	for c in grid.coffee_cells():
		var cell: Vector2i = c
		var modulate := Color.WHITE
		if not grid.coffee_on(cell):
			modulate = MACHINE_OFF_COLOR
		elif _power != null and not _power.is_coffee_powered(cell):
			modulate = Color.WHITE.darkened(0.55)
		var tex: Texture2D = COFFEE_TEXTURES[clampi(grid.coffee_uses(cell), 0, 3)]
		var r := Rect2(Vector2(cell) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		canvas.draw_texture_rect(tex, r, false, modulate)
		if grid.coffee_broken(cell):
			var r2 := r.grow(-4)
			canvas.draw_rect(r2, Color("bf616a"), false, 2.0)
			canvas.draw_string(font, r2.position + Vector2(22, 15), "!", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("bf616a"))


## Lamps overlay their furniture segment (Matt, 2026-12-30):
## drawn after machines/coffee so the lamp reads on top of
## the surface; on/off sprite, grey off, darkened unpowered,
## colour-tinted while lit, like a wall light.
func _draw_lamps(canvas: CanvasItem) -> void:
	for c in grid.lamp_cells():
		var cell: Vector2i = c
		var on: bool = grid.lamp_on(cell) and (_power == null or _power.is_lamp_powered(cell))
		var modulate := Color.WHITE
		if not grid.lamp_on(cell):
			modulate = MACHINE_OFF_COLOR
		elif _power != null and not _power.is_lamp_powered(cell):
			modulate = Color.WHITE.darkened(0.55)
		else:
			modulate = light_sprite_tint(effective_light_color(cell))
		var r := Rect2(Vector2(cell) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		_draw_machine_art(canvas, StationGrid.Machine.LAMP, StationGrid.Facing.EAST, r, modulate, on, cell)


## Tabletop overlays (Matt, 2026-12-30): animated candle
## strip (frames from texture width) and nut bowl full/empty
## by servings left, drawn over the surface segment.
func _draw_tabletop(canvas: CanvasItem) -> void:
	for c in grid.candle_cells():
		var cell: Vector2i = c
		var frames := maxi(1, int(CANDLE_TEXTURE.get_width()) / TILE_SIZE)
		var frame := _anim_frame(cell, frames, CANDLE_FPS)
		var r := Rect2(Vector2(cell) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		canvas.draw_texture_rect_region(CANDLE_TEXTURE, r, Rect2(frame * TILE_SIZE, 0, TILE_SIZE, TILE_SIZE))
	for c in grid.nuts_cells():
		var cell2: Vector2i = c
		var tex: Texture2D = MACHINE_TEXTURES[StationGrid.Machine.NUTS] if grid.nuts_uses(cell2) > 0 else NUTS_EMPTY_TEXTURE
		var r2 := Rect2(Vector2(cell2) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
		canvas.draw_texture_rect(tex, r2, false)


## The rect spanning one machine's whole footprint, at full size.
## No inset: the art is drawn exactly as the artist made it, and
## if an inset is needed it is already in the sprite (Matt,
## 2026-12-07: "Don't shrink any of the art"). Built from
## StationGrid.machine_footprint() so the facing is honoured.
func _machine_footprint_rect(anchor: Vector2i, fixture: int) -> Rect2:
	var min_off := Vector2i.ZERO
	var max_off := Vector2i.ZERO
	for offset in StationGrid.machine_footprint(fixture, grid.machine_facing(anchor)):
		min_off = Vector2i(mini(min_off.x, offset.x), mini(min_off.y, offset.y))
		max_off = Vector2i(maxi(max_off.x, offset.x), maxi(max_off.y, offset.y))
	var top_left := Vector2(anchor + min_off) * TILE_SIZE
	var size := Vector2(max_off - min_off + Vector2i.ONE) * TILE_SIZE
	return Rect2(top_left, size)


## The rect spanning a set of absolute cells, at full size (no
## inset, for the same reason as _machine_footprint_rect). Used by
## the blueprint ghost and the placement preview, whose footprint
## cells come from the grid already resolved to absolute cells.
func _rect_spanning(cells: Array[Vector2i]) -> Rect2:
	var min_cell: Vector2i = cells[0]
	var max_cell: Vector2i = cells[0]
	for cell in cells:
		min_cell = Vector2i(mini(min_cell.x, cell.x), mini(min_cell.y, cell.y))
		max_cell = Vector2i(maxi(max_cell.x, cell.x), maxi(max_cell.y, cell.y))
	var top_left := Vector2(min_cell) * TILE_SIZE
	var size := Vector2(max_cell - min_cell + Vector2i.ONE) * TILE_SIZE
	return Rect2(top_left, size)


## The sprite for a machine in a facing: its per-facing sprite when
## one exists (MACHINE_FACING_TEXTURES), else its on/off sprite when
## one exists (MACHINE_STATE_TEXTURES, picked by `is_on`), else its
## single sprite from MACHINE_TEXTURES (which _draw_machine_texture
## rotates to fit). Returns null when the machine has no art at all.
func _machine_texture(machine: int, facing: int, is_on: bool) -> Texture2D:
	if MACHINE_FACING_TEXTURES.has(machine):
		var set: Array = MACHINE_FACING_TEXTURES[machine]
		if facing >= 0 and facing < set.size():
			var tex: Texture2D = set[facing]
			if tex != null:
				return tex
	if MACHINE_STATE_TEXTURES.has(machine):
		var states: Dictionary = MACHINE_STATE_TEXTURES[machine]
		var state_tex: Texture2D = states["on"] if is_on else states["off"]
		if state_tex != null:
			return state_tex
	return MACHINE_TEXTURES.get(machine)


## The strip texture for a machine: the static "off_texture" while
## switched off when the entry carries one, else a single
## "texture", or the "on"/"off" file from a "textures" dict (the
## wall light), picked by `is_on`. Returns null when the entry
## has no usable texture.
func _strip_texture(strip: Dictionary, is_on: bool) -> Texture2D:
	if not is_on and strip.has("off_texture"):
		var off_tex: Texture2D = strip["off_texture"]
		return off_tex
	if strip.has("textures"):
		var pair: Dictionary = strip["textures"]
		var tex: Texture2D = pair["on"] if is_on else pair["off"]
		return tex
	return strip.get("texture")


## The strip frame for a machine in a facing: the source Rect2
## inside the strip. A strip with only one axis lays its cells in
## a single horizontal row: a rotation-only strip (directions > 1,
## frames == 1) puts its direction cells left to right in N/E/S/W
## order, so the column is the facing; an animation-only strip
## (directions == 1, frames > 1) puts its animation frames left
## to right, so the column is the frame from the shared tick
## plus the anchor cell's starting-frame offset (_anim_frame),
## which keeps identical machines on different frames while
## they advance simultaneously. A strip
## with both axes is a grid: rows are directions, columns are
## animation frames. Cell size is the texture size divided by the
## axis counts (one-row strips divide only the axis they have).
func _strip_frame_rect(strip: Dictionary, facing: int, texture: Texture2D, cell: Vector2i) -> Rect2:
	var directions: int = int(strip["directions"])
	var frames: int = int(strip["frames"])
	var fps: float = float(strip["fps"])
	var size := texture.get_size()
	var col := 0
	var row := 0
	var cell_w: float
	var cell_h: float
	if directions > 1 and frames > 1:
		cell_w = size.x / frames
		cell_h = size.y / directions
		col = _anim_frame(cell, frames, fps)
		row = facing if directions == 4 else 0
	elif directions > 1:
		cell_w = size.x / directions
		cell_h = size.y
		col = facing if directions == 4 else 0
	else:
		cell_w = size.x / frames
		cell_h = size.y
		col = _anim_frame(cell, frames, fps) if frames > 1 else 0
	return Rect2(Vector2(col * cell_w, row * cell_h), Vector2(cell_w, cell_h))


## True when a machine has any art at all: a strip entry, its
## per-facing sprite, its on/off sprite, or its single sprite.
## The call sites use this to decide between drawing art and
## drawing the coloured rect + label fallback.
func _machine_has_art(machine: int) -> bool:
	if MACHINE_TILING_TEXTURES.has(machine):
		return true
	if MACHINE_STRIP_TEXTURES.has(machine):
		var strip: Dictionary = MACHINE_STRIP_TEXTURES[machine]
		if _strip_texture(strip, true) != null or _strip_texture(strip, false) != null:
			return true
	return _machine_texture(machine, 0, true) != null or _machine_texture(machine, 0, false) != null


## Draw one machine's art into `rect`, whichever art path it has:
## a strip frame first (MACHINE_STRIP_TEXTURES), else its
## per-facing sprite, else its on/off sprite, else its single
## sprite. A strip frame is drawn with draw_texture_rect_region
## and never rotated (see the table comment); a single sprite goes
## through _draw_machine_texture, which rotates it 90 degrees when
## its long axis does not match the rect. The transform is reset by
## _draw_machine_texture before returning, so the worn border and
## "!" drawn after it are never rotated. `is_on` is the machine's
## switched-on state (true for previews and blueprints, which show
## the lit/on version). `cell` is the anchor (hover cell for the
## preview, blueprint cell for a ghost): it picks the animation
## phase, so a ghost already animates at the phase the built
## machine will keep.
## True when a guest is currently using the cryopod at anchor
## `cell`: picks the occupied silhouette strip over empty idle.
func _cryopod_occupied(cell: Vector2i) -> bool:
	if grid == null or grid.get_machine(cell) != StationGrid.Machine.CRYOPOD:
		return false
	for node in get_tree().get_nodes_in_group("guests"):
		var guest := node as Guest
		if guest != null and guest.is_alive() and guest.state == Guest.State.USING and guest._use_machine == StationGrid.Machine.CRYOPOD and guest._target_cell == cell:
			return true
	return false


func _draw_machine_art(canvas: CanvasItem, machine: int, facing: int, rect: Rect2, modulate: Color, is_on: bool, cell: Vector2i) -> void:
	if machine == StationGrid.Machine.MOUSETRAP:
		# Set/sprung strip when the art carries both frames
		# (frame 0 set, frame 1 sprung); a single-frame sprite
		# draws whole and the worn border marks it sprung.
		var trap_tex: Texture2D = MACHINE_TEXTURES[machine]
		if trap_tex.get_width() >= TILE_SIZE * 2:
			var trap_frame := 1 if grid != null and grid.is_worn(cell) else 0
			canvas.draw_texture_rect_region(trap_tex, rect, Rect2(trap_frame * TILE_SIZE, 0, TILE_SIZE, TILE_SIZE), modulate)
		else:
			canvas.draw_texture_rect(trap_tex, rect, false, modulate)
		return
	if machine == StationGrid.Machine.WALL_LIGHT and facing >= 0 and facing < 4:
		# Seat the fixture on the wall face (placed, ghost and
		# preview all pass through here, so they agree).
		rect.position += WALL_LIGHT_FACE_OFFSETS[facing]
	if machine == StationGrid.Machine.CRYOPOD and is_on and _cryopod_occupied(cell):
		# CRYOPOD_OCCUPIED: same animation, silhouette strip.
		var frame := _anim_frame(cell, 8, 6.25)
		canvas.draw_texture_rect_region(CRYOPOD_OCCUPIED_TEXTURE, rect, Rect2(frame * 96, 0, 96, 64), modulate)
		return
	if MACHINE_STRIP_TEXTURES.has(machine):
		var strip: Dictionary = MACHINE_STRIP_TEXTURES[machine]
		var strip_texture: Texture2D = _strip_texture(strip, is_on)
		if strip_texture != null:
			if not is_on and strip.has("off_texture"):
				# Static off sprite: drawn whole, never sliced
				# into the on strip's animation frames. The
				# worn border and "!" still draw over it in
				# _draw_machines, as over any sprite.
				canvas.draw_texture_rect(strip_texture, rect, false, modulate)
			else:
				canvas.draw_texture_rect_region(strip_texture, rect, _strip_frame_rect(strip, facing, strip_texture, cell), modulate)
			return
	var texture: Texture2D = _machine_texture(machine, facing, is_on)
	if texture == null:
		return
	_draw_machine_texture(canvas, texture, rect, modulate)


## Draw a machine texture into `rect`, rotating it 90 degrees around
## the rect centre when the texture's long axis does not match the
## rect's: the bed and medical bed art is vertical (32x64), so a
## horizontal bed rotates it, and the holovision art is horizontal
## (64x32), so a vertical holovision rotates it. Square textures
## (1x1, 2x2) never rotate. A per-facing sprite is already drawn in
## its facing's orientation (its NORTH file is vertical, its EAST
## file horizontal), so its aspect already matches and it is never
## rotated here. The transform is reset before returning, so the
## worn border and "!" drawn after it are never rotated.
func _draw_machine_texture(canvas: CanvasItem, texture: Texture2D, rect: Rect2, modulate: Color) -> void:
	var tex_tall := texture.get_size().y > texture.get_size().x
	var rect_tall := rect.size.y > rect.size.x
	if tex_tall == rect_tall:
		canvas.draw_texture_rect(texture, rect, false, modulate)
		return
	var center := rect.get_center()
	canvas.draw_set_transform(center, PI * 0.5, Vector2.ONE)
	canvas.draw_texture_rect(texture, Rect2(Vector2(-rect.size.y, -rect.size.x) * 0.5, Vector2(rect.size.y, rect.size.x)), false, modulate)
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Blueprints: a ghost of what staff will build. A tile blueprint
## draws as a translucent tile with a pale outline; a machine
## blueprint draws its fixture colour faded with the label. The
## ghost never blocks walking or air — it is only a plan. A
## multi-tile machine's ghost spans its whole footprint, so a 2x2
## sabacc table reads as a 2x2 block before it is built, with the
## label on the anchor tile only.
func _draw_blueprints(canvas: CanvasItem) -> void:
	var font := ThemeDB.fallback_font
	# Wall blueprint cells count as wall-like for each other's
	# 47-state mask, so a queued wall run ghosts as the connected
	# run it will become, not as isolated pillars.
	var wall_bp_cells: Array[Vector2i] = []
	for bc in grid.blueprint_cells():
		var bbp: Dictionary = grid.blueprint_at(bc)
		if int(bbp["machine"]) == StationGrid.Machine.NONE and int(bbp["tile"]) == StationGrid.Tile.WALL:
			wall_bp_cells.append(bc)
	for c in grid.blueprint_cells():
		var bp: Dictionary = grid.blueprint_at(c)
		var machine := int(bp["machine"])
		if machine != StationGrid.Machine.NONE:
			var look: Dictionary = FIXTURE_LOOK[machine]
			var facing: int = int(bp.get("facing", StationGrid.default_facing(machine)))
			if MACHINE_TILING_TEXTURES.has(machine):
				# A tiling ghost: each footprint tile's mask region
				# from the sheet, faded. Without this the ghost drew
				# nothing — _draw_machine_art has no tiling path —
				# so a basic table blueprint was invisible until it
				# was built.
				var sheet: Texture2D = MACHINE_TILING_TEXTURES[machine]
				var cells := grid.blueprint_footprint_cells(c)
				for cell in cells:
					var r := Rect2(Vector2(cell) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
					_draw_tiling_ghost_texture(canvas, sheet, cell, machine, cells, r, Color(1, 1, 1, 0.35))
			elif _machine_has_art(machine):
				# Ghost of the sprite, faded like the old ghost
				# rect. The label is skipped: it would sit on top
				# of the faded sprite.
				_draw_machine_art(canvas, machine, facing, _rect_spanning(grid.blueprint_footprint_cells(c)), Color(1, 1, 1, 0.35), true, c)
			else:
				var color: Color = look["color"]
				color.a = 0.35
				# The ghost follows the orientation the blueprint was
				# ordered with (from the grid), not the tool's current
				# orientation — rotating after ordering must not redraw
				# an already-ordered vertical set as horizontal.
				for cell in grid.blueprint_footprint_cells(c):
					var r := Rect2(Vector2(cell) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE)).grow(-4)
					canvas.draw_rect(r, color)
					canvas.draw_rect(r, Color(1, 1, 1, 0.7), false, 1.0)
				var ar := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE)).grow(-4)
				canvas.draw_string(font, ar.position + Vector2(2, 15), look["label"], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.7))
		else:
			var r := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE)).grow(-4)
			var variant: int = int(bp.get("variant", StationGrid.FloorVariant.NONE))
			var wall_variant: int = int(bp.get("wall_variant", StationGrid.WallVariant.NONE))
			if variant != StationGrid.FloorVariant.NONE:
				# A finish ghost: the variant texture, faded, over
				# the floor that is already there.
				var texture: Texture2D = FLOOR_VARIANT_TEXTURES.get(variant)
				if texture != null:
					_draw_machine_texture(canvas, texture, r, Color(1, 1, 1, 0.35))
				else:
					var vc := Color("8a6d3b")
					vc.a = 0.35
					canvas.draw_rect(r, vc)
				canvas.draw_rect(r, Color(1, 1, 1, 0.7), false, 1.0)
			elif wall_variant != StationGrid.WallVariant.NONE:
				# A finish ghost: the plated sheet for a polished
				# wall, the reinforced sheet for a reinforced
				# window, faded over the tile already there.
				var wr := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
				var ghost_sheet: Texture2D = REINFORCED_WINDOW_TEXTURE if wall_variant == StationGrid.WallVariant.REINFORCED_WINDOW else PLATED_WALL_TEXTURE
				_draw_wall_texture(ghost_sheet, c, wr, Color(1, 1, 1, 0.35), wall_bp_cells, canvas)
				canvas.draw_rect(r, Color(1, 1, 1, 0.7), false, 1.0)
			elif int(bp["tile"]) == StationGrid.Tile.WALL:
				# A wall ghost: the plain sheet's state for this
				# cell, faded, connecting to placed walls and to
				# neighbouring wall blueprints.
				var wr2 := Rect2(Vector2(c) * TILE_SIZE, Vector2(TILE_SIZE, TILE_SIZE))
				_draw_wall_texture(WALL_TEXTURE, c, wr2, Color(1, 1, 1, 0.35), wall_bp_cells, canvas)
				canvas.draw_rect(r, Color(1, 1, 1, 0.7), false, 1.0)
			else:
				var color: Color = TILE_COLORS[int(bp["tile"])]
				color.a = 0.35
				canvas.draw_rect(r, color)
				canvas.draw_rect(r, Color(1, 1, 1, 0.7), false, 1.0)


## Mess left after a meal: a brown splat on the floor tile. It does
## not block walking, but while any mess sits in a room the dedicated
## bonus for uses in that room is suspended, so cleaning matters.
func _draw_mess(canvas: CanvasItem) -> void:
	for c in grid.mess_cells():
		var cell: Vector2i = c
		var tex: Texture2D = MESS_TEXTURES.get(grid.mess_kind(cell))
		if tex == null:
			continue
		var display := grid.mess_display_cell(cell)
		var center := (Vector2(display) + Vector2(0.5, 0.5)) * TILE_SIZE
		canvas.draw_texture(tex, center - tex.get_size() * 0.5)
	# Serving icons on tables/bars while agents consume (Matt,
	# 2026-12-26), nudged toward the consumer's seat so two
	# diners sharing a surface tile do not exactly overlap.
	for serving in grid.servings():
		var variants: Array = SERVING_TEXTURES.get(String(serving["kind"]), [])
		if variants.is_empty():
			continue
		var tex2: Texture2D = variants[clampi(int(serving["variant"]) - 1, 0, variants.size() - 1)]
		var display2: Vector2i = serving["display"]
		var seat: Vector2i = serving["seat"]
		var center2 := (Vector2(display2) + Vector2(0.5, 0.5)) * TILE_SIZE
		center2 += Vector2(seat - display2).normalized() * 6.0
		canvas.draw_texture(tex2, center2 - tex2.get_size() * 0.5)


## Docked shuttles, drawn in the space outside their airlock door
## so the player can see at a glance which airlocks have a shuttle.
## The anchor cell is a floor tile of the airlock room next to the
## door, so door - anchor points from the room out into space: that
## is the direction the shuttle extends. A VIP shuttle (the VIP
## event docks a one-guest VIP shuttle) is drawn gold, so a VIP
## arrival reads at a glance.
func _draw_shuttles(canvas: CanvasItem) -> void:
	if _shuttles == null:
		return
	for shuttle in _shuttles.docked_shuttles():
		var door: Vector2i = shuttle["door_cell"]
		var anchor: Vector2i = shuttle["anchor_cell"]
		var out := door - anchor
		if out == Vector2i.ZERO:
			continue
		var is_vip: bool = int(shuttle["archetype"]) == Guest.Archetype.VIP
		var centre := (Vector2(door) + Vector2(0.5, 0.5)) * TILE_SIZE
		_draw_shuttle(canvas, centre, out, is_vip, false, bool(shuttle.get("is_trader", false)))
	# Shuttles still flying in: drawn at their current approach
	# centre (the ShuttleSystem advances it), so they visibly
	# approach instead of appearing at the airlock.
	for shuttle in _shuttles.approaching_shuttles():
		var door: Vector2i = shuttle["door_cell"]
		var anchor: Vector2i = shuttle["anchor_cell"]
		var out := door - anchor
		if out == Vector2i.ZERO:
			continue
		var is_vip: bool = int(shuttle["archetype"]) == Guest.Archetype.VIP
		var centre: Vector2 = shuttle["centre"]
		_draw_shuttle(canvas, centre, out, is_vip, false, bool(shuttle.get("is_trader", false)))


## Laser bolts: a solid line from the shooter to the target
## (Matt, 2026-12-14), lit by its own glow — layered
## translucent lines in the bolt colour, widest and faintest
## first (BOLT_GLOW_WIDTHS/ALPHAS), with a round cap at each
## end of every layer so the wash pools around the shooter
## and the target instead of stopping square, then the
## white-hot core over the top, all fading out over the
## bolt's lifetime. A hit ends on the target; a miss ends on
## a wall in a ~30 degree arc around it. The bolt is a
## visual only, it does no damage; agents near the beam are
## tinted by it in agent_tint_at.
func _draw_laser_bolts(canvas: CanvasItem) -> void:
	for bolt in _laser_bolts:
		var entry: Dictionary = bolt
		var alpha := clampf(float(entry["ttl"]) / BOLT_LIFETIME, 0.0, 1.0)
		var from_pos: Vector2 = entry["from"]
		var to_pos: Vector2 = entry["to"]
		var bolt_colour: Color = entry["color"]
		for i in BOLT_GLOW_WIDTHS.size():
			var width := float(BOLT_GLOW_WIDTHS[i])
			var glow := Color(
				bolt_colour.r, bolt_colour.g, bolt_colour.b,
				alpha * float(BOLT_GLOW_ALPHAS[i]))
			canvas.draw_line(from_pos, to_pos, glow, width, true)
			canvas.draw_circle(from_pos, width * 0.5, glow)
			canvas.draw_circle(to_pos, width * 0.5, glow)
		canvas.draw_line(from_pos, to_pos, Color(1.0, 0.9, 0.9, alpha), BOLT_CORE_WIDTH, true)


## Raider ships: one black ship per raid, attached to the hull wall
## the raiders came through. Every raider from the same raid shares
## one wall (ship_wall), so dedupe by wall and draw one ship per
## wall. The ship is drawn like a guest shuttle — same shape, nose
## at the wall, body two tiles out into space — but near-black with
## red windows and a red engine glow, so it reads as hostile at a
## glance. When the last raider of a raid dies or leaves, its wall
## disappears from the group and the ship goes with it.
func _draw_raider_ships(canvas: CanvasItem) -> void:
	var seen := {}
	for raider in get_tree().get_nodes_in_group("raiders"):
		var wall: Vector2i = raider.ship_wall()
		var entry: Vector2i = raider.ship_entry()
		if wall == Vector2i(-1, -1) or entry == Vector2i(-1, -1):
			continue
		if seen.has(wall):
			continue
		seen[wall] = true
		var out := wall - entry
		if out == Vector2i.ZERO:
			continue
		var centre := (Vector2(wall) + Vector2(0.5, 0.5)) * TILE_SIZE
		_draw_shuttle(canvas, centre, out, false, true)
	# Raider ships still flying in: drawn at their current approach
	# centre (Main advances it), so they visibly approach the hull
	# instead of appearing there.
	for ship in _approaching_raiders:
		var wall: Vector2i = ship["wall"]
		var entry: Vector2i = ship["entry"]
		var out := wall - entry
		if out == Vector2i.ZERO:
			continue
		var centre: Vector2 = ship["centre"]
		_draw_shuttle(canvas, centre, out, false, true)


## One shuttle, nose-first at its centre: the nose tip is just
## ahead of the centre, the body runs two tiles out into space,
## with lit windows along it and an engine glow at the tail.
## `centre` is the door/wall tile's centre for a docked or attached
## ship, or the ship's current approach centre while it is flying
## in. `out` is the direction from the station into space. A
## trader's ship is three doors wide (half-width 48px, three
## tiles): it berths across the whole run of exterior doors of a
## cargo dock, centred on the primary (middle) door, with three
## columns of windows and three engine glows to match.
func _draw_shuttle(canvas: CanvasItem, centre: Vector2, out: Vector2i, is_vip: bool, is_raider: bool = false, is_trader: bool = false) -> void:
	var f := Vector2(out)  # outward, from the door into space
	var s := Vector2(-f.y, f.x)  # sideways, along the hull
	var hull: Color
	if is_raider:
		hull = Color("151515")
	elif is_trader:
		hull = Color("58a06c")  # green: a merchant's ship, not a passenger shuttle
	elif is_vip:
		hull = Color("d9a441")
	else:
		hull = Color("cdd6e4")
	var dark := Color("2e3440")
	var window_col := Color("e5534b") if is_raider else Color("ffd479")
	var engine_col := Color("c0392b") if is_raider else Color("d08770")
	var half_width := 48.0 if is_trader else 11.0
	var nose_tip := centre + f * 6.0
	var nose_l := centre + s * half_width + f * 22.0
	var nose_r := centre - s * half_width + f * 22.0
	var tail_l := centre + s * half_width + f * 62.0
	var tail_r := centre - s * half_width + f * 62.0
	canvas.draw_colored_polygon(PackedVector2Array([nose_tip, nose_l, tail_l, tail_r, nose_r]), hull)
	canvas.draw_line(nose_tip, nose_l, dark, 2.0)
	canvas.draw_line(nose_l, tail_l, dark, 2.0)
	canvas.draw_line(tail_l, tail_r, dark, 2.0)
	canvas.draw_line(tail_r, nose_r, dark, 2.0)
	canvas.draw_line(nose_r, nose_tip, dark, 2.0)
	for i in range(3):
		if is_trader:
			for soff in [-32.0, 0.0, 32.0]:
				canvas.draw_circle(centre + f * (32.0 + i * 12.0) + s * soff, 2.5, window_col)
		else:
			canvas.draw_circle(centre + f * (32.0 + i * 12.0), 2.5, window_col)
	if is_trader:
		for soff in [-32.0, 0.0, 32.0]:
			canvas.draw_circle(centre + f * 66.0 + s * soff, 4.0, engine_col)
	else:
		canvas.draw_circle(centre + f * 66.0, 4.0, engine_col)


## True when the room is venting through an open door onto space.
## Room.is_sealed() only checks breach cells, so a room with an
## open or broken exterior door reads as sealed. A door sealed by
## a docked shuttle does not count: the shuttle holds the air in.
func _room_vents_through_door(room) -> bool:
	for link in rooms.door_links:
		if link.room_a != room or link.room_b != null:
			continue
		if not grid.is_door_open(link.cell):
			continue
		if _shuttles != null and _shuttles.is_docked_at(link.cell):
			continue
		return true
	return false


## Debug overlay, split into separate views (Matt, 2026-12-08;
## areas added 2026-12-15; quality and lighting 2026-12-18):
## room labels, air tint, staff/guest areas, room quality
## tiers, and dark-tile lighting. _draw() calls this when
## the mode is not OFF; it draws one view, never a
## combination.
func _draw_room_overlay(canvas: CanvasItem) -> void:
	if overlay_mode == Overlay.AIR:
		_draw_air_overlay(canvas)
	if overlay_mode == Overlay.ROOMS:
		_draw_room_labels(canvas)
	if overlay_mode == Overlay.AREAS:
		_draw_areas_overlay(canvas)
	if overlay_mode == Overlay.QUALITY:
		_draw_quality_overlay(canvas)
	if overlay_mode == Overlay.LIGHTING:
		_draw_lighting_overlay(canvas)


## Air view: tint fades from red (vacuum) to blue (full air).
## Yellow boxes mark floor tiles where air leaks out. Each room is
## labelled with its air % (and LEAK when unsealed), centred on it.
func _draw_air_overlay(canvas: CanvasItem) -> void:
	var tile_vec := Vector2(TILE_SIZE, TILE_SIZE)

	for room in rooms.rooms:
		var tint := VACUUM_TINT.lerp(PRESSURIZED_TINT, room.air)
		var sum := Vector2.ZERO
		for c in room.cells:
			canvas.draw_rect(Rect2(Vector2(c) * TILE_SIZE, tile_vec), tint)
			sum += Vector2(c)

		for c in room.breach_cells:
			canvas.draw_rect(Rect2(Vector2(c) * TILE_SIZE, tile_vec).grow(-4), BREACH_COLOR, false, 2.0)

		var center := (sum / room.cells.size() + Vector2(0.5, 0.5)) * TILE_SIZE
		var air_stats := "%d%% air%s" % [
			int(round(room.air * 100.0)),
			"" if room.is_sealed() and not _room_vents_through_door(room) else " LEAK",
		]
		_draw_centered_text(canvas, air_stats, center, 12)


## Areas view (Matt, 2026-12-15): guest areas green, staff
## areas blue. A staff area is a staff-only room (RoomMap's
## is_staff_only: unreachable from an airlock room without
## crossing a staff door); every other room is a guest area.
## Space is not a room, so it stays untinted. Each room is
## labelled "Staff" or "Guest" over the tint (Matt,
## 2026-12-15) — not its room name, and no tile-count line;
## this view answers only whose area it is.
func _draw_areas_overlay(canvas: CanvasItem) -> void:
	var tile_vec := Vector2(TILE_SIZE, TILE_SIZE)

	for room in rooms.rooms:
		var tint := STAFF_AREA_TINT if room.is_staff_only else GUEST_AREA_TINT
		for c in room.cells:
			canvas.draw_rect(Rect2(Vector2(c) * TILE_SIZE, tile_vec), tint)

	_draw_area_labels(canvas)


## Areas-view labels: "Staff" or "Guest" centred on each room,
## same centre computation as the room labels.
func _draw_area_labels(canvas: CanvasItem) -> void:
	for room in rooms.rooms:
		var sum := Vector2.ZERO
		for c in room.cells:
			sum += Vector2(c)

		var center := (sum / room.cells.size() + Vector2(0.5, 0.5)) * TILE_SIZE
		_draw_centered_text(canvas, "Staff" if room.is_staff_only else "Guest", center, 14)


## Room-label view: each room's name (when it has one) and its size
## (id and tile count), centred on the room. No air % here — that
## belongs to the air view.
func _draw_room_labels(canvas: CanvasItem) -> void:
	for room in rooms.rooms:
		var sum := Vector2.ZERO
		for c in room.cells:
			sum += Vector2(c)

		var center := (sum / room.cells.size() + Vector2(0.5, 0.5)) * TILE_SIZE
		var stats := "#%d: %d tiles" % [room.id, room.cells.size()]
		if room.label.is_empty():
			_draw_centered_text(canvas, stats, center, 12)
		else:
			_draw_centered_text(canvas, room.label, center - Vector2(0, 8), 14)
			_draw_centered_text(canvas, stats, center + Vector2(0, 8), 11)


## Quality view (Matt, 2026-12-18): each room tinted by
## its quality tier — Modest bronze, Comfortable green,
## Top-end blue, Renowned gold; multi-purpose, utility
## and unnamed rooms (quality_tier -1) neutral grey.
## Combo rooms tint by their combo tier, same table.
## Labelled with tier + room type ("Comfortable Hall"),
## or the plain label when untiered ("Multi-purpose",
## "Airlock"); unnamed rooms get no label. Walls stay
## untinted, like the air and areas views.
func _draw_quality_overlay(canvas: CanvasItem) -> void:
	var tile_vec := Vector2(TILE_SIZE, TILE_SIZE)

	for room in rooms.rooms:
		var tint := QUALITY_UNTIERED_TINT
		if room.quality_tier >= 0:
			tint = QUALITY_TIER_TINTS[room.quality_tier]
		for c in room.cells:
			canvas.draw_rect(Rect2(Vector2(c) * TILE_SIZE, tile_vec), tint)

		var text := room.label
		if room.quality_tier >= 0 and not room.room_type.is_empty():
			text = RoomMap.QUALITY_TIER_NAMES[room.quality_tier] + " " + room.room_type
		if text.is_empty():
			continue
		var sum := Vector2.ZERO
		for c in room.cells:
			sum += Vector2(c)
		var center := (sum / room.cells.size() + Vector2(0.5, 0.5)) * TILE_SIZE
		_draw_centered_text(canvas, text, center, 14)


## Lighting view (Matt, 2026-12-18): floor tiles below
## the dark-malus fixture-brightness threshold tint red,
## lit floor a faint neutral wash. Floor only: walls,
## windows, vents and doors never hold a guest completing
## a use, and fixture light does not land on wall tiles,
## so tinting them would paint every wall red. Space is
## never tinted. Paints the cached dark/lit split; the
## split rebuilds only when something that can move it
## changed (see _rebuild_lighting_overlay_cache).
func _draw_lighting_overlay(canvas: CanvasItem) -> void:
	_rebuild_lighting_overlay_cache()
	var tile_vec := Vector2(TILE_SIZE, TILE_SIZE)
	for c in _lighting_lit_cells:
		canvas.draw_rect(Rect2(Vector2(c) * TILE_SIZE, tile_vec), LIGHTING_LIT_TINT)
	for c in _lighting_dark_cells:
		canvas.draw_rect(Rect2(Vector2(c) * TILE_SIZE, tile_vec), LIGHTING_DARK_TINT)


## Split the station's floor cells dark/lit for the
## lighting overlay. Runs only when the dirty flag is set
## (tile/door/machine change, or a lightmap flush that
## moved texels — power and intensity drift included),
## and iterates grid.non_space_cells() — the maintained
## station-tile list, never the whole 200x200 grid — with
## one flush for the whole pass. Fixture brightness only,
## machine glow excluded, threshold shared with the guest
## malus, so a red tile is exactly a tile where a
## completed use would take the malus.
func _rebuild_lighting_overlay_cache() -> void:
	if _flush_lighting():
		_lighting_overlay_dirty = true
	if not _lighting_overlay_dirty:
		return
	_lighting_overlay_dirty = false
	_lighting_dark_cells.clear()
	_lighting_lit_cells.clear()
	if grid == null:
		return
	for c in grid.non_space_cells():
		if grid.get_tile(c) != StationGrid.Tile.FLOOR:
			continue
		if _fixture_brightness_cached(c) < StationGrid.DARK_BRIGHTNESS_THRESHOLD:
			_lighting_dark_cells.append(c)
		else:
			_lighting_lit_cells.append(c)


func _draw_centered_text(canvas: CanvasItem, text: String, center: Vector2, font_size: int) -> void:
	var font := ThemeDB.fallback_font
	var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var pos := center + Vector2(-ts.x * 0.5, ts.y * 0.3)
	canvas.draw_string(font, pos + Vector2(1, 1), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.BLACK)
	canvas.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)
