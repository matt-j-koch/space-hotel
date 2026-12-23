class_name AgentNames
extends RefCounted
## Name lists for agents: first names, last names, and raider
## nicknames. Guests and staff get a random first + last name;
## raiders get a random nickname + last name, the nickname in
## quotes ("Razor" Kade). Cats get a bare nickname ("Razor").
## Staffbots do not use these lists: a bot gets a designation
## ("Unit 1", "Unit 2", ...) from Main instead.
##
## The lists are plain constants, not resources: names are data,
## but they are small, fixed, and only ever read — a .tres file
## would add indirection for no benefit. Add to the lists freely;
## the generators pick uniformly. Main keeps names unique among
## agents currently aboard (see Main._unique_name), so a bigger
## list just means fewer re-rolls. The lists are kept disjoint on
## purpose: no first name is also a last name, and no nickname is
## also a last name, so nobody is ever "Voss Voss" or "Rook Rook".

const FIRST_NAMES: Array[String] = [
	"Mara", "Jax", "Kira", "Dax", "Lena", "Rhys", "Nadia", "Cole",
	"Ines", "Theo", "Vera", "Milo", "Sable", "Orin", "Petra", "Juno",
	"Felix", "Ada", "Cassian", "Wren", "Idris", "Noa", "Ezra", "Talia",
	"Bram", "Yuki", "Sasha", "Emil", "Farah", "Gideon", "Luna", "Ash",
	"Dante", "Iris", "Hugo", "Selene", "Marco", "Anya", "Silas", "Freya",
	"David", "Anna"
]
const LAST_NAMES: Array[String] = [
	"Voss", "Kade", "Okafor", "Reyes", "Novak", "Sato", "Lindqvist", "Marsh",
	"Osei", "Petrova", "Quill", "Rook", "Solano", "Thorne", "Vance", "Whitfield",
	"Yarrow", "Zhao", "Ashford", "Barros", "Cross", "Delacroix", "Ember", "Frost",
	"Graves", "Hale", "Ivers", "Jara", "Kessler", "Locke", "Mercer", "Nash",
	"Oduya", "Pike", "Quinn", "Roth", "Silva", "Tanaka", "Vale", "Ward",
]
const NICKNAMES: Array[String] = [
	"Razor", "Brick", "Ghost", "Vex", "Lucky", "Spider", "Bull", "Wraith",
	"Jinx", "Tank", "Fang", "Mags", "Zero", "Ace", "Roach", "Dice",
	"Havoc", "Slim", "Blaze", "Patch", "Snitch", "Torque", "Viper", "Wolf",
	"Zed", "Crash", "Nova", "Flint", "Hex", "Moose", "Darth"
]
const MAX_REROLLS := 50  # tries before accepting a duplicate name (the pool is far larger than the crew, so this never happens in practice)


## A random first name.
static func random_first_name() -> String:
	return FIRST_NAMES[randi_range(0, FIRST_NAMES.size() - 1)]


## A random last name.
static func random_last_name() -> String:
	return LAST_NAMES[randi_range(0, LAST_NAMES.size() - 1)]


## A random raider nickname (no quotes here; the caller adds them).
static func random_nickname() -> String:
	return NICKNAMES[randi_range(0, NICKNAMES.size() - 1)]


## A random "First Last" name, not in `exclude` (a Dictionary used
## as a set of names already in use). Re-rolls up to MAX_REROLLS
## times, then accepts a duplicate rather than looping forever.
static func random_full_name(exclude: Dictionary = {}) -> String:
	for _i in MAX_REROLLS:
		var n := "%s %s" % [random_first_name(), random_last_name()]
		if not exclude.has(n):
			return n
	return "%s %s" % [random_first_name(), random_last_name()]


## A random raider name: the nickname in quotes, then the last
## name, e.g. "Razor" Kade. Same exclusion rule as random_full_name.
static func random_raider_name(exclude: Dictionary = {}) -> String:
	for _i in MAX_REROLLS:
		var n := "\"%s\" %s" % [random_nickname(), random_last_name()]
		if not exclude.has(n):
			return n
	return "\"%s\" %s" % [random_nickname(), random_last_name()]


## A random cat name: a bare nickname, e.g. Razor. Same exclusion
## rule as the other generators.
static func random_cat_name(exclude: Dictionary = {}) -> String:
	for _i in MAX_REROLLS:
		var n := random_nickname()
		if not exclude.has(n):
			return n
	return random_nickname()
