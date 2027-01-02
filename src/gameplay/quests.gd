class_name QuestSystem
extends RefCounted
## QUESTS_FACTION_REP (Matt, 2027-01-01): faction reputation and
## the eleven sheet quests. Main owns the agents/station and hands
## this system a context snapshot plus action hooks; this file owns
## reputation, offers, active quest state, deadlines, progress,
## completion/failure and reward choice. Quest alerts are returned
## in Main.get_alerts()'s shape with a quest_id, so the top-left
## alert stack displays them and a click opens the quest window.
## QUEST_NEIGHBOUR_FIXES (Matt, 2027-01-01): shuttle in-flight
## guard + cancel on abandon/fail, offer cadence, no duplicate
## kinds, meetable eligibility, arrival-paused deadlines.

const FACTION_COUNT := 4
const REP_MIN := -100.0
const REP_MAX := 100.0
const DEPARTURE_REP_FACTOR := 0.04
const GUEST_DEATH_REP := -5.0
const DECLINE_REP := -2.0
const NON_REP_REWARD_REP := 2.0
const OFFER_SECONDS := 120.0
const OFFER_INTERVAL_MIN := 180.0
const OFFER_INTERVAL_MAX := 300.0
const OFFER_RETRY_SECONDS := 30.0
const MAX_ACTIVE_QUESTS := 2
const RARITY_WEIGHTS := {"common": 60, "uncommon": 30, "rare": 10}
const FAIL_REP := {"common": -4.0, "uncommon": -6.0, "rare": -10.0}
const CASH_REWARD_RANGES := {
	"common": [60, 90], "uncommon": [125, 175], "rare": [250, 350],
}
const REP_REWARD_RANGES := {
	"common": [5, 7], "uncommon": [8, 12], "rare": [14, 18],
}
const LICENCE_DISCOUNTS := {
	"common": {"percent": 15, "cap": 25},
	"uncommon": {"percent": 25, "cap": 50},
	"rare": {"percent": 40, "cap": 100},
}
## Relation of row faction to column faction, from the Factions
## sheet: 1 positive, 0 neutral, -1 slightly negative, -2 very
## negative. Space Pirates have no reputation track and no quests,
## so they are not in the matrix. Cross-faction completion nudges
## are +25% / 0 / -25% / -50% of the reputation actually granted.
const RELATIONS := [
	[0, -2, 1, -1],   # Outer Fleet
	[-2, 0, -1, 1],   # Rim Confederacy
	[1, -1, 0, 0],    # Symber Corporation
	[-1, 1, 0, 0],    # Tiankong Zhi Ren
]
const CROSS_FACTORS := {1: 0.25, 0: 0.0, -1: -0.25, -2: -0.5}
const QUEST_DEFS := {
	"raider_onslaught": {"title": "Raider Onslaught", "rarity": "rare", "factions": [0]},
	"provide_backup": {"title": "Provide Backup", "rarity": "rare", "factions": [1]},
	"prove_creditworthiness": {"title": "Prove Creditworthiness", "rarity": "rare", "factions": [2]},
	"charity_event": {"title": "Charity Event", "rarity": "rare", "factions": [3]},
	"build_renowned_room": {"title": "Build Renowned Room", "rarity": "uncommon", "factions": [0, 1, 2, 3]},
	"arrest_warrant": {"title": "Arrest Warrant", "rarity": "uncommon", "factions": [0, 1, 2, 3]},
	"protect_person": {"title": "Protect Person of Interest", "rarity": "uncommon", "factions": [0, 1, 2, 3]},
	"service_freeze": {"title": "Service Freeze", "rarity": "common", "factions": [0, 1, 2, 3]},
	"give_meals": {"title": "Give Meals", "rarity": "common", "factions": [0, 1, 2, 3]},
	"give_fuel": {"title": "Give Fuel", "rarity": "common", "factions": [0, 1, 2, 3]},
	"host_dignitary": {"title": "Host Dignitary", "rarity": "common", "factions": [0, 1, 2, 3]},
}
const SERVICE_LABELS := {"hunger": "Food", "rest": "Rest", "recreation": "Fun"}

var _hooks: Dictionary = {}
var _rep: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _offer: Dictionary = {}
var _active: Array = []  # quest dictionaries, state "active" or "reward"
var _next_quest_id := 1
var _offer_timer := OFFER_INTERVAL_MIN
var _licence_discount: Dictionary = {}  # {percent, cap} from a claimed reward


func setup(hooks: Dictionary) -> void:
	_hooks = hooks


# --- Faction reputation ------------------------------------------------

func rep_for(faction: int) -> float:
	if faction < 0 or faction >= FACTION_COUNT:
		return REP_MIN  # Space Pirates: fixed max negative, no track
	return _rep[faction]


func standing_name(faction: int) -> String:
	var rep := rep_for(faction)
	if rep <= -61.0:
		return "Hostile"
	if rep <= -21.0:
		return "Distrusted"
	if rep <= 20.0:
		return "Neutral"
	if rep <= 60.0:
		return "Liked"
	return "Trusted"


## Negative satisfaction events land harder for a faction that
## distrusts the station and softer for one that trusts it:
## 1 - rep/200, so x1.50 at -100 and x0.50 at +100. Effect size
## only (Matt, 2027-01-01): never event chance, prices, tips,
## opinion or satisfaction gains. Guests snapshot rep on arrival.
static func negative_satisfaction_multiplier(rep_snapshot: float) -> float:
	return 1.0 - clampf(rep_snapshot, REP_MIN, REP_MAX) / 200.0


## Arrival mix: loved factions visit more, hated ones thin out but
## never vanish. Total arrival rate stays station reputation's.
func arrival_weight(faction: int) -> float:
	return clampf(1.0 + rep_for(faction) / 100.0, 0.25, 2.0)


func roll_faction() -> int:
	var total := 0.0
	for faction in FACTION_COUNT:
		total += arrival_weight(faction)
	var roll := randf() * total
	for faction in FACTION_COUNT:
		roll -= arrival_weight(faction)
		if roll <= 0.0:
			return faction
	return FACTION_COUNT - 1


func _add_rep(faction: int, amount: float) -> float:
	if faction < 0 or faction >= FACTION_COUNT or is_zero_approx(amount):
		return 0.0
	var before := _rep[faction]
	_rep[faction] = clampf(before + amount, REP_MIN, REP_MAX)
	return _rep[faction] - before


## Completion reputation, with cross-faction nudges scaled from
## the reputation actually granted to the offering faction.
func _grant_completion_rep(faction: int, amount: float) -> void:
	var granted := _add_rep(faction, amount)
	if is_zero_approx(granted):
		return
	for other in FACTION_COUNT:
		if other == faction:
			continue
		var relation: int = int(RELATIONS[faction][other])
		_add_rep(other, granted * float(CROSS_FACTORS[relation]))


func _cross_effect_text(faction: int, amount: float) -> String:
	var parts: Array[String] = ["%s %s" % [Guest.FACTION_NAMES[faction], _signed(amount)]]
	for other in FACTION_COUNT:
		if other == faction:
			continue
		var relation: int = int(RELATIONS[faction][other])
		var nudge := amount * float(CROSS_FACTORS[relation])
		if not is_zero_approx(nudge):
			parts.append("%s %s" % [Guest.FACTION_NAMES[other], _signed(nudge)])
	return ", ".join(parts)


func _signed(amount: float) -> String:
	if amount > 0.0:
		return "+%s" % _trim_number(amount)
	return _trim_number(amount)


func _trim_number(amount: float) -> String:
	if is_equal_approx(amount, roundf(amount)):
		return str(int(roundf(amount)))
	return "%.1f" % amount


## A departing guest moves their faction by satisfaction, scaled
## by review weight like station reputation. Quest guests also
## resolve their quest here (dignitary / charity / POI / backup).
func guest_departed(info: Dictionary) -> void:
	if bool(info.get("quest_rep_suppressed", false)):
		return  # released by an abandoned/failed quest
	var faction: int = int(info.get("faction", -1))
	var amount := (float(info.get("satisfaction", 50.0)) - 50.0) \
		* DEPARTURE_REP_FACTOR * float(info.get("review_weight", 1.0))
	_add_rep(faction, amount)
	_quest_guest_resolved(info, true)


func guest_died(info: Dictionary) -> void:
	_add_rep(int(info.get("faction", -1)), GUEST_DEATH_REP)
	_quest_guest_resolved(info, false)


func faction_rows() -> Array:
	var rows: Array = []
	for faction in FACTION_COUNT:
		var quest_text := ""
		if not _offer.is_empty() and int(_offer["faction"]) == faction:
			quest_text = "Offer: " + String(_offer["title"])
		for quest in _active:
			if int(quest["faction"]) == faction:
				quest_text = String(quest["title"])
		rows.append({
			"faction": faction,
			"name": Guest.FACTION_NAMES[faction],
			"rep": _rep[faction],
			"standing": standing_name(faction),
			"quest": quest_text,
		})
	return rows


# --- Offers --------------------------------------------------------------

func update(delta: float) -> void:
	if not _offer.is_empty():
		_offer["offer_seconds"] = float(_offer["offer_seconds"]) - delta
		if float(_offer["offer_seconds"]) <= 0.0:
			var expired := _offer
			_offer = {}
			_add_rep(int(expired["faction"]), DECLINE_REP)
			_log("Quest offer from %s expired (%s reputation)." % [
				Guest.FACTION_NAMES[int(expired["faction"])], _signed(DECLINE_REP)])
			_count("quests_declined")
			_offer_timer = randf_range(OFFER_INTERVAL_MIN, OFFER_INTERVAL_MAX)
	elif _running_count() < MAX_ACTIVE_QUESTS:
		_offer_timer -= delta
		if _offer_timer <= 0.0:
			if not _roll_offer():
				_offer_timer = OFFER_RETRY_SECONDS
	for quest in _active.duplicate():
		if String(quest["state"]) == "active":
			_update_quest(quest, delta)


func _context() -> Dictionary:
	var hook: Callable = _hooks.get("context", Callable())
	if hook.is_valid():
		var result: Dictionary = hook.call()
		return result
	return {}


func _maturity(context: Dictionary) -> int:
	var day: int = int(context.get("day", 1))
	var reputation: float = float(context.get("reputation", 50.0))
	if day >= 7 or reputation >= 70.0:
		return 2
	if day < 3 or reputation < 40.0:
		return 0
	return 1


## Requirement roll inside the approved range, segmented by
## station maturity: early lower third, established middle,
## advanced upper third.
func _scaled_int(low: int, high: int, maturity: int) -> int:
	var span := high - low
	var segment_low := low + int(round(float(span) * float(maturity) / 3.0))
	var segment_high := low + int(round(float(span) * float(maturity + 1) / 3.0))
	return randi_range(segment_low, maxi(segment_low, segment_high))


## Quests actually running. A completed quest awaiting its
## reward choice is not running: it must not block offers or
## its faction, or banking two rewards opts out of quests.
func _running_count() -> int:
	var count := 0
	for quest in _active:
		if String(quest["state"]) == "active":
			count += 1
	return count


func _faction_busy(faction: int) -> bool:
	if not _offer.is_empty() and int(_offer["faction"]) == faction:
		return true
	for quest in _active:
		if int(quest["faction"]) == faction \
				and String(quest["state"]) == "active":
			return true
	return false


## One running quest per kind across all factions: duplicates
## double-pay one action (Arrest) or starve the second quest
## of diverted progress (Give Meals/Fuel).
func _kind_busy(kind: String) -> bool:
	for quest in _active:
		if String(quest["kind"]) == kind \
				and String(quest["state"]) == "active":
			return true
	return false


func _eligible_kinds(faction: int, context: Dictionary) -> Array:
	var kinds: Array = []
	for kind in QUEST_DEFS:
		var def: Dictionary = QUEST_DEFS[kind]
		var factions: Array = def["factions"]
		if not factions.has(faction):
			continue
		if _kind_eligible(String(kind), context):
			kinds.append(String(kind))
	return kinds


## Quest guests are Leisure purpose: they demand hunger and
## recreation, so both services must be open or they eat
## no-facility penalties through no player fault.
func _leisure_services_open(context: Dictionary) -> bool:
	return bool(context.get("hunger_open", false)) \
		and bool(context.get("recreation_open", false))


func _kind_eligible(kind: String, context: Dictionary) -> bool:
	if _kind_busy(kind):
		return false
	match kind:
		"raider_onslaught":
			return bool(context.get("hull_available", false)) \
				and int(context.get("population", 0)) >= 6 \
				and _maturity(context) >= 1
		"provide_backup":
			# Gunslingers arrive on one shuttle that then holds
			# its airlock, so the whole party must fit one
			# airlock or the rest can never dock.
			return bool(context.get("hull_available", false)) \
				and bool(context.get("free_airlock", false)) \
				and int(context.get("population", 0)) >= 4 \
				and int(context.get("max_airlock_tiles", 0)) >= 3 \
				and _leisure_services_open(context)
		"prove_creditworthiness":
			# Not already holding the target: no free reward
			# for a balance the station already has.
			return int(context.get("credits", 0)) \
				< [500, 1000, 2000][_maturity(context)]
		"charity_event", "protect_person", "host_dignitary":
			return bool(context.get("free_airlock", false)) \
				and _leisure_services_open(context)
		"build_renowned_room":
			var candidates: Array = context.get("renowned_candidates", [])
			return not candidates.is_empty()
		"arrest_warrant":
			var staff: Array = context.get("staff_candidates", [])
			return staff.size() >= 3
		"service_freeze":
			var services: Array = context.get("freeze_services", [])
			return not services.is_empty()
		"give_meals":
			# A kitchen that is on, powered, unworn, with a
			# cook assigned: a merely-existing kitchen may
			# never produce a meal.
			return bool(context.get("working_kitchen", false))
		"give_fuel":
			# Capacity must hold the smallest target, or the
			# quest needs a trader refill inside its deadline.
			return bool(context.get("fuel_licence", false)) \
				and int(context.get("fuel_capacity", 0)) >= 20
	return false


func _roll_offer() -> bool:
	var context := _context()
	# Faction first, weighted slightly toward factions that like
	# the station: they ask more often.
	var factions: Array = []
	var weights: Array = []
	var total := 0.0
	for faction in FACTION_COUNT:
		if _faction_busy(faction):
			continue
		if _eligible_kinds(faction, context).is_empty():
			continue
		var weight := clampf(1.0 + _rep[faction] / 200.0, 0.5, 1.5)
		factions.append(faction)
		weights.append(weight)
		total += weight
	if factions.is_empty():
		return false
	var roll := randf() * total
	var faction: int = int(factions[0])
	for i in factions.size():
		roll -= float(weights[i])
		if roll <= 0.0:
			faction = int(factions[i])
			break
	# Then quest by rarity (Common 60 / Uncommon 30 / Rare 10,
	# renormalised over what this faction can actually ask).
	var kinds := _eligible_kinds(faction, context)
	var by_rarity := {"common": [], "uncommon": [], "rare": []}
	for kind in kinds:
		var rarity: String = String(QUEST_DEFS[kind]["rarity"])
		(by_rarity[rarity] as Array).append(kind)
	var rarity_total := 0
	for rarity in by_rarity:
		if not (by_rarity[rarity] as Array).is_empty():
			rarity_total += int(RARITY_WEIGHTS[rarity])
	var rarity_roll := randi_range(1, rarity_total)
	var chosen_rarity := "common"
	for rarity in ["common", "uncommon", "rare"]:
		if (by_rarity[rarity] as Array).is_empty():
			continue
		rarity_roll -= int(RARITY_WEIGHTS[rarity])
		if rarity_roll <= 0:
			chosen_rarity = rarity
			break
	var pool: Array = by_rarity[chosen_rarity]
	var kind: String = String(pool[randi() % pool.size()])
	_offer = _make_quest(kind, faction, context)
	_log("Quest offer — %s: %s. Click the alert to review it." % [
		Guest.FACTION_NAMES[faction], String(_offer["title"])])
	return true


func _make_quest(kind: String, faction: int, context: Dictionary) -> Dictionary:
	var def: Dictionary = QUEST_DEFS[kind]
	var rarity: String = String(def["rarity"])
	var maturity := _maturity(context)
	var cash_range: Array = CASH_REWARD_RANGES[rarity]
	var rep_range: Array = REP_REWARD_RANGES[rarity]
	var quest := {
		"id": _next_quest_id,
		"kind": kind,
		"title": String(def["title"]),
		"rarity": rarity,
		"faction": faction,
		"state": "offer",
		"offer_seconds": OFFER_SECONDS,
		"deadline": 600.0,
		"target": 1,
		"progress": 0,
		"objective": "",
		"phase": "waiting",
		"timer": 0.0,
		"retry_timer": 0.0,
		"spawned": 0,
		"resolved": 0,
		"satisfaction_total": 0.0,
		"guest_ids": [],
		"params": {},
		"cash": _scaled_int(int(cash_range[0]), int(cash_range[1]), maturity),
		"rep_reward": randi_range(int(rep_range[0]), int(rep_range[1])),
	}
	_next_quest_id += 1
	var params: Dictionary = quest["params"]
	match kind:
		"raider_onslaught":
			quest["target"] = _scaled_int(10, 15, maturity)
			quest["objective"] = "Weather a raider onslaught of %d raiders in three waves. The first wave arrives about a minute after you accept." % int(quest["target"])
			params["waves_left"] = 3
			params["raiders_left"] = int(quest["target"])
		"provide_backup":
			params["gunslingers"] = mini(_scaled_int(3, 5, maturity),
				maxi(3, int(context.get("max_airlock_tiles", 3))))
			params["raiders"] = _scaled_int(4, 8, maturity)
			quest["target"] = int(params["raiders"])
			quest["objective"] = "Shelter %d wounded gunslingers. Raiders (%d) will follow shortly after; at least half the gunslingers must survive." % [int(params["gunslingers"]), int(params["raiders"])]
		"prove_creditworthiness":
			quest["target"] = [500, 1000, 2000][maturity]
			quest["objective"] = "Hold %dcr when the deadline arrives. You may spend and re-earn meanwhile; only the balance at the deadline counts." % int(quest["target"])
		"charity_event":
			quest["target"] = _scaled_int(8, 12, maturity)
			quest["deadline"] = 1200.0
			quest["objective"] = "Host %d non-paying charity guests. They use services free; the event succeeds if they leave with average satisfaction at least 50." % int(quest["target"])
		"build_renowned_room":
			var candidates: Array = context.get("renowned_candidates", [])
			params["room_type"] = String(candidates[randi() % candidates.size()])
			quest["deadline"] = 1200.0
			quest["objective"] = "Build a Renowned %s room." % String(params["room_type"])
		"arrest_warrant":
			var staff: Array = context.get("staff_candidates", [])
			var target: Dictionary = staff[randi() % staff.size()]
			params["staff_id"] = int(target["id"])
			params["staff_name"] = String(target["name"])
			quest["deadline"] = 250.0  # 10 game-hours
			quest["objective"] = "Fire %s under an arrest warrant. If they die, quit or leave first, the warrant fails." % String(params["staff_name"])
		"protect_person":
			params["hours"] = _scaled_int(5, 10, maturity)
			quest["target"] = int(params["hours"]) * 25
			# Deadline is the protection time aboard; it does
			# not run while the POI is still travelling in.
			quest["deadline"] = float(quest["target"])
			quest["objective"] = "Receive a person of interest and keep them alive aboard for %d game-hours. If they die or storm out, the quest fails." % int(params["hours"])
		"service_freeze":
			var services: Array = context.get("freeze_services", [])
			params["need"] = String(services[randi() % services.size()])
			params["hours"] = _scaled_int(5, 10, maturity)
			quest["target"] = int(params["hours"]) * 25
			quest["deadline"] = float(quest["target"])
			quest["objective"] = "All rooms providing %s service shut down for %d game-hours. The freeze overrides service hours and cannot be reopened early." % [String(SERVICE_LABELS[String(params["need"])]), int(params["hours"])]
		"give_meals":
			quest["target"] = _scaled_int(10, 30, maturity)
			quest["objective"] = "Donate %d produced meals. Kitchen and gourmet meals are diverted as they are cooked; vending meals do not count." % int(quest["target"])
		"give_fuel":
			quest["target"] = mini(_scaled_int(20, 60, maturity),
				int(context.get("fuel_capacity", 20)))
			quest["objective"] = "Donate %d fuel from tank stock. Fuel is transferred as it becomes available." % int(quest["target"])
		"host_dignitary":
			quest["target"] = 70
			quest["deadline"] = 360.0  # from arrival, not accept
			quest["objective"] = "Host a visiting dignitary (a VIP of this faction). They must depart with satisfaction at least 70."
	return quest


# --- Accept / decline / abandon / claim ---------------------------------

func accept_quest(quest_id: int) -> bool:
	if _offer.is_empty() or int(_offer["id"]) != quest_id:
		return false
	if _running_count() >= MAX_ACTIVE_QUESTS:
		return false
	var quest := _offer
	_offer = {}
	quest["state"] = "active"
	quest["phase"] = "starting"
	quest["timer"] = 0.0
	quest["retry_timer"] = 0.0
	_active.append(quest)
	# Next offer rolls 3-5 game-minutes after accepting, not
	# on the next tick.
	_offer_timer = randf_range(OFFER_INTERVAL_MIN, OFFER_INTERVAL_MAX)
	_log("Quest accepted — %s (%s)." % [String(quest["title"]), Guest.FACTION_NAMES[int(quest["faction"])]])
	_start_quest(quest)
	return true


func decline_quest(quest_id: int) -> bool:
	if _offer.is_empty() or int(_offer["id"]) != quest_id:
		return false
	var faction: int = int(_offer["faction"])
	_offer = {}
	_add_rep(faction, DECLINE_REP)
	_log("Quest declined (%s %s reputation)." % [Guest.FACTION_NAMES[faction], _signed(DECLINE_REP)])
	_count("quests_declined")
	_offer_timer = randf_range(OFFER_INTERVAL_MIN, OFFER_INTERVAL_MAX)
	return true


func abandon_quest(quest_id: int) -> bool:
	var quest := _find_active(quest_id)
	if quest.is_empty() or String(quest["state"]) != "active":
		return false
	_fail_quest(quest, "abandoned")
	return true


func claim_reward(quest_id: int, choice: String) -> bool:
	var quest := _find_active(quest_id)
	if quest.is_empty() or String(quest["state"]) != "reward":
		return false
	var faction: int = int(quest["faction"])
	match choice:
		"cash":
			_call_hook("earn", [int(quest["cash"])])
			_grant_completion_rep(faction, NON_REP_REWARD_REP)
			_log("Quest reward claimed: %dcr (+%s %s reputation)." % [
				int(quest["cash"]), _trim_number(NON_REP_REWARD_REP), Guest.FACTION_NAMES[faction]])
		"reputation":
			_grant_completion_rep(faction, float(quest["rep_reward"]))
			_log("Quest reward claimed: %s reputation." % _cross_effect_text(faction, float(quest["rep_reward"])))
		"applicant":
			if not bool(_call_hook("applicant_reward", [String(quest["rarity"])])):
				_log("No airlock/applicant slot is free for the quest applicant; choose another reward.")
				return false
			_grant_completion_rep(faction, NON_REP_REWARD_REP)
			_log("Quest reward claimed: skilled applicant (+%s %s reputation)." % [
				_trim_number(NON_REP_REWARD_REP), Guest.FACTION_NAMES[faction]])
		"discount":
			var discount: Dictionary = LICENCE_DISCOUNTS[String(quest["rarity"])]
			_licence_discount = discount.duplicate()
			_grant_completion_rep(faction, NON_REP_REWARD_REP)
			_log("Quest reward claimed: %d%% off your next licence (max %dcr saved, +%s %s reputation)." % [
				int(discount["percent"]), int(discount["cap"]),
				_trim_number(NON_REP_REWARD_REP), Guest.FACTION_NAMES[faction]])
		_:
			return false
	_active.erase(quest)
	_count("quests_completed")
	return true


func licence_discount_amount(price: int) -> int:
	if _licence_discount.is_empty() or price <= 0:
		return 0
	var amount := int(floor(float(price) * float(_licence_discount["percent"]) / 100.0))
	return mini(amount, int(_licence_discount["cap"]))


func consume_licence_discount(price: int) -> int:
	var amount := licence_discount_amount(price)
	if amount > 0:
		_licence_discount = {}
	return amount


func licence_discount_text() -> String:
	if _licence_discount.is_empty():
		return ""
	return "%d%% off next licence (max %dcr)" % [
		int(_licence_discount["percent"]), int(_licence_discount["cap"])]


func _find_active(quest_id: int) -> Dictionary:
	for quest in _active:
		if int(quest["id"]) == quest_id:
			return quest
	return {}


func _start_quest(quest: Dictionary) -> void:
	match String(quest["kind"]):
		"raider_onslaught":
			quest["phase"] = "warning"
			quest["timer"] = 60.0
		"provide_backup", "charity_event", "protect_person", "host_dignitary":
			quest["phase"] = "arrival"
			quest["retry_timer"] = 0.0
			_try_spawn_quest_guests(quest)
		"service_freeze":
			var params: Dictionary = quest["params"]
			_call_hook("set_frozen", [String(params["need"]), true])
			quest["phase"] = "frozen"
			quest["timer"] = float(quest["target"])
		_:
			quest["phase"] = "running"


func _complete_quest(quest: Dictionary) -> void:
	if String(quest["state"]) != "active":
		return
	_cleanup_quest(quest)
	quest["state"] = "reward"
	quest["phase"] = "reward"
	_log("Quest complete — %s. Click the alert to choose a reward." % String(quest["title"]))


func _fail_quest(quest: Dictionary, reason: String) -> void:
	if String(quest["state"]) != "active":
		return
	_cleanup_quest(quest, true)
	_active.erase(quest)
	var faction: int = int(quest["faction"])
	var malus: float = float(FAIL_REP[String(quest["rarity"])])
	_add_rep(faction, malus)
	_log("Quest failed — %s (%s; %s %s reputation)." % [
		String(quest["title"]), reason, Guest.FACTION_NAMES[faction], _signed(malus)])
	_count("quests_failed")


func _cleanup_quest(quest: Dictionary, cancelled: bool = false) -> void:
	if String(quest["kind"]) == "service_freeze" and String(quest["phase"]) == "frozen":
		var params: Dictionary = quest["params"]
		_call_hook("set_frozen", [String(params["need"]), false])
	if cancelled:
		# Abandon/fail stops arrivals: inbound quest shuttles
		# and raider ships turn away, aboard quest guests are
		# released without moving reputation, aboard quest
		# raiders stay but are no longer tracked.
		_call_hook("cancel_arrivals", [int(quest["id"])])
	elif String(quest["kind"]) in ["provide_backup", "protect_person"]:
		_call_hook("release_guests", [int(quest["id"])])


# --- Per-quest updates ----------------------------------------------------

func _update_quest(quest: Dictionary, delta: float) -> void:
	var kind: String = String(quest["kind"])
	# Arrival-phase deadlines do not run: a held airlock is
	# normal station traffic, not the player's failure. The
	# deadline starts (or resets) when the guests step off.
	# Charity runs from its first guest; later waves are the
	# player's pacing problem.
	var awaiting_arrival := String(quest["phase"]) == "arrival" \
		and not (kind == "charity_event" and int(quest["spawned"]) > 0)
	if not awaiting_arrival:
		quest["deadline"] = float(quest["deadline"]) - delta
	var context := _context()
	match kind:
		"give_fuel":
			var remaining: int = int(quest["target"]) - int(quest["progress"])
			if remaining > 0:
				var taken: int = int(_call_hook("take_fuel", [remaining]))
				quest["progress"] = int(quest["progress"]) + taken
			if int(quest["progress"]) >= int(quest["target"]):
				_complete_quest(quest)
				return
		"build_renowned_room":
			var params: Dictionary = quest["params"]
			var renowned: Array = context.get("renowned_types", [])
			quest["progress"] = 1 if renowned.has(String(params["room_type"])) else 0
			if int(quest["progress"]) >= 1:
				_complete_quest(quest)
				return
		"service_freeze":
			quest["timer"] = float(quest["timer"]) - delta
			quest["progress"] = int(quest["target"]) - int(ceil(maxf(0.0, float(quest["timer"]))))
			if float(quest["timer"]) <= 0.0:
				_complete_quest(quest)
				return
		"raider_onslaught":
			if _update_onslaught(quest, delta, context):
				return
		"provide_backup":
			if _update_backup(quest, delta, context):
				return
		"charity_event", "protect_person", "host_dignitary":
			if _update_guest_quest(quest, delta):
				return
		"prove_creditworthiness":
			quest["progress"] = int(context.get("credits", 0))
	if float(quest["deadline"]) <= 0.0:
		if kind == "prove_creditworthiness" \
				and int(context.get("credits", 0)) >= int(quest["target"]):
			_complete_quest(quest)
		else:
			_fail_quest(quest, "deadline passed")


func _update_onslaught(quest: Dictionary, delta: float, context: Dictionary) -> bool:
	var params: Dictionary = quest["params"]
	var phase: String = String(quest["phase"])
	if phase == "warning":
		quest["timer"] = float(quest["timer"]) - delta
		if float(quest["timer"]) <= 0.0:
			quest["phase"] = "waves"
			quest["timer"] = 0.0
		return false
	if phase == "waves":
		quest["timer"] = float(quest["timer"]) - delta
		if int(params["waves_left"]) > 0 and float(quest["timer"]) <= 0.0:
			var waves_left: int = int(params["waves_left"])
			var raiders_left: int = int(params["raiders_left"])
			var count := int(ceil(float(raiders_left) / float(waves_left)))
			if bool(_call_hook("start_raiders", [count, int(quest["id"])])):
				params["waves_left"] = waves_left - 1
				params["raiders_left"] = raiders_left - count
				quest["spawned"] = int(quest["spawned"]) + count
				quest["timer"] = 45.0
			else:
				quest["timer"] = 10.0
		quest["progress"] = int(quest["resolved"])
		if int(params["waves_left"]) <= 0 \
				and int(quest["resolved"]) >= int(quest["spawned"]) \
				and _quest_raiders_outstanding(quest, context) <= 0:
			_complete_quest(quest)
			return true
	return false


func _update_backup(quest: Dictionary, delta: float, context: Dictionary) -> bool:
	var phase: String = String(quest["phase"])
	if phase == "arrival":
		quest["retry_timer"] = float(quest["retry_timer"]) - delta
		var params: Dictionary = quest["params"]
		if quest["guest_ids"].size() < int(params["gunslingers"]) \
				and float(quest["retry_timer"]) <= 0.0:
			_try_spawn_quest_guests(quest)
		return false
	if phase == "waiting_raiders":
		quest["timer"] = float(quest["timer"]) - delta
		if float(quest["timer"]) <= 0.0:
			var params: Dictionary = quest["params"]
			if bool(_call_hook("start_raiders", [int(params["raiders"]), int(quest["id"])])):
				quest["phase"] = "fighting"
				quest["spawned"] = int(params["raiders"])
			else:
				quest["timer"] = 10.0
		return false
	if phase == "fighting":
		quest["progress"] = int(quest["resolved"])
		if int(quest["resolved"]) >= int(quest["spawned"]) \
				and _quest_raiders_outstanding(quest, context) <= 0:
			var params: Dictionary = quest["params"]
			var survivors: int = int(params.get("gunslingers_alive", 0)) \
				+ int(params.get("gunslingers_departed", 0))
			if survivors * 2 >= int(params["gunslingers"]):
				_complete_quest(quest)
			else:
				_fail_quest(quest, "too few gunslingers survived")
			return true
	return false


func _update_guest_quest(quest: Dictionary, delta: float) -> bool:
	var kind: String = String(quest["kind"])
	if String(quest["phase"]) == "arrival":
		quest["retry_timer"] = float(quest["retry_timer"]) - delta
		if float(quest["retry_timer"]) <= 0.0:
			_try_spawn_quest_guests(quest)
	if kind == "protect_person" and String(quest["phase"]) == "aboard":
		quest["timer"] = float(quest["timer"]) - delta
		quest["progress"] = int(quest["target"]) - int(ceil(maxf(0.0, float(quest["timer"]))))
		if float(quest["timer"]) <= 0.0:
			_complete_quest(quest)
			return true
	return false


func _quest_raiders_outstanding(quest: Dictionary, context: Dictionary) -> int:
	var alive: Dictionary = context.get("quest_raiders_alive", {})
	var approaching: Dictionary = context.get("quest_raiders_approaching", {})
	return int(alive.get(int(quest["id"]), 0)) + int(approaching.get(int(quest["id"]), 0))


## Main calls this when a quest-tagged raider dies or leaves.
func raider_resolved(quest_id: int) -> void:
	var quest := _find_active(quest_id)
	if not quest.is_empty():
		quest["resolved"] = int(quest["resolved"]) + 1


## A wave boarded fewer raiders than requested (small entry
## room): the missing raiders never existed, so shrink the quest.
func raider_spawn_shortfall(quest_id: int, missing: int) -> void:
	var quest := _find_active(quest_id)
	if quest.is_empty() or missing <= 0:
		return
	quest["spawned"] = maxi(0, int(quest["spawned"]) - missing)
	quest["target"] = maxi(1, int(quest["target"]) - missing)


## A whole wave fizzled (nobody could board): send it again.
func raider_wave_fizzled(quest_id: int, count: int) -> void:
	var quest := _find_active(quest_id)
	if quest.is_empty():
		return
	if String(quest["kind"]) == "raider_onslaught":
		var params: Dictionary = quest["params"]
		params["waves_left"] = int(params["waves_left"]) + 1
		params["raiders_left"] = int(params["raiders_left"]) + count
		quest["spawned"] = maxi(0, int(quest["spawned"]) - count)
		quest["timer"] = 10.0
	elif String(quest["kind"]) == "provide_backup":
		quest["phase"] = "waiting_raiders"
		quest["timer"] = 10.0
		quest["spawned"] = 0


func _try_spawn_quest_guests(quest: Dictionary) -> void:
	# One quest shuttle in flight per quest: retrying while
	# one approaches/docks used to send duplicates that
	# overshot the target or arrived after abandoning.
	var in_flight: Dictionary = _context().get("quest_shuttles_in_flight", {})
	if int(in_flight.get(int(quest["id"]), 0)) > 0:
		quest["retry_timer"] = 5.0
		return
	var kind: String = String(quest["kind"])
	var spec := {
		"quest_id": int(quest["id"]),
		"faction": int(quest["faction"]),
		"role": kind,
		"count": 1,
		"archetype": -1,
		"purpose": -1,
		"stay": -1.0,
		"wallet": -1,
		"free_service": false,
		"exact_fit": kind in ["provide_backup", "protect_person", "host_dignitary"],
		"health": 100.0,
		"traits": [],
	}
	match kind:
		"provide_backup":
			var params: Dictionary = quest["params"]
			spec["count"] = maxi(1, int(params["gunslingers"]) - quest["guest_ids"].size())
			spec["purpose"] = Guest.Purpose.LEISURE
			spec["stay"] = 900.0
			spec["wallet"] = 60
			spec["health"] = -1.0  # Main rolls 30-60 per gunslinger
			spec["traits"] = [Guest.Trait.GUNSLINGER]
		"charity_event":
			var remaining: int = int(quest["target"]) - int(quest["spawned"])
			if remaining <= 0:
				quest["phase"] = "aboard"
				return
			spec["count"] = mini(6, remaining)
			spec["purpose"] = Guest.Purpose.LEISURE
			spec["stay"] = randf_range(90.0, 150.0)
			spec["wallet"] = 0
			spec["free_service"] = true
		"protect_person":
			spec["purpose"] = Guest.Purpose.LEISURE
			spec["stay"] = float(quest["target"]) + 300.0
		"host_dignitary":
			spec["archetype"] = Guest.Archetype.VIP
			spec["purpose"] = Guest.Purpose.LEISURE
			spec["stay"] = 240.0
	if bool(_call_hook("spawn_guests", [spec])):
		quest["retry_timer"] = 15.0
	else:
		quest["retry_timer"] = 10.0


## Main reports each quest guest as they step off the shuttle.
func quest_guest_spawned(quest_id: int, guest_id: int) -> void:
	var quest := _find_active(quest_id)
	if quest.is_empty():
		return
	var ids: Array = quest["guest_ids"]
	if not ids.has(guest_id):
		ids.append(guest_id)
	match String(quest["kind"]):
		"provide_backup":
			var params: Dictionary = quest["params"]
			params["gunslingers_alive"] = int(params.get("gunslingers_alive", 0)) + 1
			if ids.size() >= int(params["gunslingers"]):
				quest["phase"] = "waiting_raiders"
				quest["timer"] = randf_range(60.0, 90.0)
				quest["deadline"] = 600.0
		"charity_event":
			quest["spawned"] = int(quest["spawned"]) + 1
			quest["phase"] = "arrival" if int(quest["spawned"]) < int(quest["target"]) else "aboard"
			quest["retry_timer"] = 5.0
		"protect_person":
			quest["phase"] = "aboard"
			quest["timer"] = float(quest["target"])
			quest["deadline"] = float(quest["target"]) + 30.0
		"host_dignitary":
			quest["phase"] = "aboard"
			quest["deadline"] = 360.0


func _quest_guest_resolved(info: Dictionary, departed: bool) -> void:
	var quest_id: int = int(info.get("quest_id", 0))
	if quest_id <= 0:
		return
	var quest := _find_active(quest_id)
	if quest.is_empty() or String(quest["state"]) != "active":
		return
	var satisfaction: float = float(info.get("satisfaction", 0.0)) if departed else 0.0
	match String(quest["kind"]):
		"host_dignitary":
			if departed and satisfaction >= float(quest["target"]):
				_complete_quest(quest)
			else:
				_fail_quest(quest, "the dignitary left dissatisfied" if departed else "the dignitary died")
		"protect_person":
			if String(quest["phase"]) == "aboard":
				_fail_quest(quest, "the person of interest left early" if departed else "the person of interest died")
		"charity_event":
			quest["resolved"] = int(quest["resolved"]) + 1
			quest["satisfaction_total"] = float(quest["satisfaction_total"]) + satisfaction
			quest["progress"] = int(quest["resolved"])
			if int(quest["resolved"]) >= int(quest["target"]):
				var average := float(quest["satisfaction_total"]) / float(quest["target"])
				if average >= 50.0:
					_complete_quest(quest)
				else:
					_fail_quest(quest, "charity guests left unhappy (average satisfaction %d)" % int(round(average)))
		"provide_backup":
			var params: Dictionary = quest["params"]
			params["gunslingers_alive"] = maxi(0, int(params.get("gunslingers_alive", 0)) - 1)
			if departed:
				params["gunslingers_departed"] = int(params.get("gunslingers_departed", 0)) + 1
			else:
				params["gunslingers_dead"] = int(params.get("gunslingers_dead", 0)) + 1
			# Fail early only when survival is already impossible:
			# even if every not-yet-dead gunslinger lives, fewer
			# than half would remain.
			var possible_survivors: int = int(params["gunslingers"]) \
				- int(params.get("gunslingers_dead", 0))
			if possible_survivors * 2 < int(params["gunslingers"]):
				_fail_quest(quest, "too few gunslingers survived")


## Arrest warrant: Main reports the firing order, and separately
## any staff departure/death so a target lost another way fails.
func staff_fired(staff_id: int) -> void:
	for quest in _active.duplicate():
		if String(quest["kind"]) != "arrest_warrant":
			continue
		var params: Dictionary = quest["params"]
		if int(params.get("staff_id", -1)) == staff_id:
			quest["progress"] = 1
			_complete_quest(quest)


func staff_gone(staff_id: int) -> void:
	for quest in _active.duplicate():
		if String(quest["kind"]) != "arrest_warrant":
			continue
		var params: Dictionary = quest["params"]
		if int(params.get("staff_id", -1)) == staff_id \
				and String(quest["state"]) == "active":
			_fail_quest(quest, "the named staffer left or died first")


## Give Meals: StationFood asks before a cooked meal enters stock.
## Returning true diverts it into the donation instead.
func consume_produced_meal(_kind: String) -> bool:
	for quest in _active:
		if String(quest["kind"]) == "give_meals" \
				and String(quest["state"]) == "active" \
				and int(quest["progress"]) < int(quest["target"]):
			quest["progress"] = int(quest["progress"]) + 1
			if int(quest["progress"]) >= int(quest["target"]):
				_complete_quest(quest)
			return true
	return false


func meal_donations_wanted() -> int:
	var wanted := 0
	for quest in _active:
		if String(quest["kind"]) == "give_meals" and String(quest["state"]) == "active":
			wanted += maxi(0, int(quest["target"]) - int(quest["progress"]))
	return wanted


# --- Alerts and window payload -------------------------------------------

func _countdown(seconds: float) -> String:
	var total := int(ceil(maxf(0.0, seconds)))
	return "%d:%02d" % [total / 60, total % 60]


func _progress_text(quest: Dictionary) -> String:
	match String(quest["kind"]):
		"give_meals", "give_fuel", "charity_event":
			return "%d/%d" % [int(quest["progress"]), int(quest["target"])]
		"raider_onslaught", "provide_backup":
			return "%d/%d raiders" % [int(quest["resolved"]), int(quest["target"])]
		"prove_creditworthiness":
			return "%d/%dcr" % [int(quest["progress"]), int(quest["target"])]
		"service_freeze", "protect_person":
			return "%s left" % _countdown(float(quest["timer"]))
		"build_renowned_room", "arrest_warrant", "host_dignitary":
			return "in progress"
	return ""


func alerts() -> Array:
	var out: Array = []
	if not _offer.is_empty():
		out.append({
			"key": "quest_offer_%d" % int(_offer["id"]),
			"severity": 2,
			"text": "Quest offer — %s (%s)" % [
				Guest.FACTION_NAMES[int(_offer["faction"])],
				_countdown(float(_offer["offer_seconds"]))],
			"cell": Vector2i(-1, -1),
			"has_cell": false,
			"tooltip": "%s\nLeft-click: review quest" % String(_offer["title"]),
			"quest_id": int(_offer["id"]),
		})
	for quest in _active:
		if String(quest["state"]) == "reward":
			out.append({
				"key": "quest_reward_%d" % int(quest["id"]),
				"severity": 2,
				"text": "Quest complete — %s" % String(quest["title"]),
				"cell": Vector2i(-1, -1),
				"has_cell": false,
				"tooltip": "Left-click: choose a reward",
				"quest_id": int(quest["id"]),
			})
		else:
			out.append({
				"key": "quest_active_%d" % int(quest["id"]),
				"severity": 2,
				"text": "%s %s (%s)" % [
					String(quest["title"]), _progress_text(quest),
					_countdown(float(quest["deadline"]))],
				"cell": Vector2i(-1, -1),
				"has_cell": false,
				"tooltip": "Left-click: quest details",
				"quest_id": int(quest["id"]),
			})
	return out


func _applicant_reward_text(rarity: String) -> String:
	match rarity:
		"common":
			return "Skilled applicant (one skill at 4, no hire fee)"
		"uncommon":
			return "Skilled applicant (one skill at 4-5, no hire fee)"
		"rare":
			return "Skilled applicant (two skills at 4-5, no hire fee)"
	return "Skilled applicant"


func window_payload(quest_id: int) -> Dictionary:
	var quest: Dictionary = {}
	if not _offer.is_empty() and int(_offer["id"]) == quest_id:
		quest = _offer
	else:
		quest = _find_active(quest_id)
	if quest.is_empty():
		return {}
	var faction: int = int(quest["faction"])
	var rarity: String = String(quest["rarity"])
	var discount: Dictionary = LICENCE_DISCOUNTS[rarity]
	var state: String = String(quest["state"])
	var time_text := ""
	if state == "offer":
		time_text = "Offer expires in %s. Time to complete: %s after accepting." % [
			_countdown(float(quest["offer_seconds"])), _countdown(float(quest["deadline"]))]
	elif state == "active":
		time_text = "Time remaining: %s. Progress: %s." % [
			_countdown(float(quest["deadline"])), _progress_text(quest)]
	else:
		time_text = "Complete. Choose one reward."
	return {
		"id": quest_id,
		"state": state,
		"faction": faction,
		"faction_name": Guest.FACTION_NAMES[faction],
		"standing": standing_name(faction),
		"rep": _rep[faction],
		"title": String(quest["title"]),
		"rarity": rarity.capitalize(),
		"objective": String(quest["objective"]),
		"time_text": time_text,
		"rep_effects": "Reputation reward: %s.\nCash/applicant/discount reward: %s.\nDecline or let the offer expire: %s %s.\nFail or abandon: %s %s." % [
			_cross_effect_text(faction, float(quest["rep_reward"])),
			_cross_effect_text(faction, NON_REP_REWARD_REP),
			Guest.FACTION_NAMES[faction], _signed(DECLINE_REP),
			Guest.FACTION_NAMES[faction], _signed(float(FAIL_REP[rarity]))],
		"cash": int(quest["cash"]),
		"rep_reward": int(quest["rep_reward"]),
		"applicant_text": _applicant_reward_text(rarity),
		"discount_text": "%d%% off next licence (max %dcr saved)" % [
			int(discount["percent"]), int(discount["cap"])],
		"decline_tooltip": "Decline: %s %s reputation" % [
			_signed(DECLINE_REP), Guest.FACTION_NAMES[faction]],
		"abandon_tooltip": "Abandon counts as failure: %s %s reputation" % [
			_signed(float(FAIL_REP[rarity])), Guest.FACTION_NAMES[faction]],
	}


# --- Hooks -----------------------------------------------------------------

func _call_hook(name: String, args: Array = []):
	var hook: Callable = _hooks.get(name, Callable())
	if hook.is_valid():
		return hook.callv(args)
	return null


func _log(text: String) -> void:
	_call_hook("log", [text])


func _count(key: String) -> void:
	_call_hook("count", [key])
