class_name PoiReservations
extends RefCounted
## Shared by every guest. One claim per POI and one claim per stopping tile.
##
## A POI is a facility tile: one BED, BASIC_TABLE or entertainment cell.
## A stopping tile is any tile a guest is heading for, using, or standing
## on while idle. Guests may still *walk through* a tile another guest
## claimed - only stopping there is exclusive - so this does not touch
## AStar solidity at all. That keeps pathfinding simple and avoids
## guests blocking corridors for each other.
##
## Most POIs take one agent, but a multi-agent POI (sabacc table,
## holo-chess set) takes several: `_facility` maps a POI cell to the
## ARRAY of agent ids holding it, up to the machine's capacity.
## A seat tile is still one claim per tile, as before.
##
## Claims are held from the moment a guest decides on a destination
## until it leaves, finishes, aborts, or dies. Every claim is keyed by
## the guest's integer id, so a guest can re-claim its own tile and can
## never free another guest's claim by accident. All operations are
## synchronous and single-threaded, so check-then-claim in one call
## cannot race with another guest's decision in between.

const NONE := Vector2i(-1, -1)

var _facility := {}  # Vector2i -> Array[int] of agent ids holding this POI
var _tile := {}  # Vector2i -> int guest id


## Claim a POI for `guest_id`. `capacity` is 1 for every machine
## except sabacc (4) and holo-chess (2): a POI with a free slot
## takes another agent, a full one refuses. Re-claiming a POI the
## agent already holds is a no-op.
func try_claim_facility(cell: Vector2i, guest_id: int, capacity := 1) -> bool:
	var holders: Array = _facility.get(cell, [])
	if holders.has(guest_id):
		return true
	if holders.size() >= capacity:
		return false
	holders.append(guest_id)
	_facility[cell] = holders
	return true


func try_claim_tile(cell: Vector2i, guest_id: int) -> bool:
	if _tile.has(cell) and _tile[cell] != guest_id:
		return false
	_tile[cell] = guest_id
	return true


## Claim a facility tile and its stopping tile together. If the tile
## claim fails, the facility claim is rolled back, so the guest never
## holds half a reservation.
func try_claim_facility_and_tile(cell: Vector2i, guest_id: int) -> bool:
	if not try_claim_facility(cell, guest_id):
		return false
	if not try_claim_tile(cell, guest_id):
		# Roll back only this agent's slot: erasing the whole
		# entry would free every other holder of a shared POI.
		release_facility(cell, guest_id)
		return false
	return true


## Claim a multi-agent POI and a separate seat tile together (an
## agent using a sabacc table or holo-chess set sits on an adjacent
## seat, not on the POI). If the seat claim fails, the POI slot is
## released again, so the agent never holds half a reservation.
func try_claim_facility_and_seat(cell: Vector2i, seat: Vector2i, guest_id: int, capacity: int) -> bool:
	var already_held: bool = (_facility.get(cell, []) as Array).has(guest_id)
	if not try_claim_facility(cell, guest_id, capacity):
		return false
	if not try_claim_tile(seat, guest_id):
		# Only roll back a slot this call just took: an agent
		# moving to a different seat at a table it already holds
		# keeps its slot when the new seat is taken.
		if not already_held:
			release_facility(cell, guest_id)
		return false
	return true


func is_facility_free(cell: Vector2i, guest_id: int, capacity := 1) -> bool:
	var holders: Array = _facility.get(cell, [])
	return holders.has(guest_id) or holders.size() < capacity


## How many agents currently hold this POI.
func facility_holder_count(cell: Vector2i) -> int:
	return (_facility.get(cell, []) as Array).size()


func is_tile_free(cell: Vector2i, guest_id: int) -> bool:
	return not _tile.has(cell) or _tile[cell] == guest_id


## The agent id holding this stopping tile, or -1 when nobody
## does. Agent's standing-claim guard verifies its local claim
## against this, so a claim lost to a stale-claim sweep (or any
## other path) is re-taken instead of trusted from memory.
func tile_holder(cell: Vector2i) -> int:
	return int(_tile.get(cell, -1))


func release_facility(cell: Vector2i, guest_id: int) -> void:
	var holders: Array = _facility.get(cell, [])
	holders.erase(guest_id)
	if holders.is_empty():
		_facility.erase(cell)
	else:
		_facility[cell] = holders


func release_tile(cell: Vector2i, guest_id: int) -> void:
	if _tile.get(cell, -1) == guest_id:
		_tile.erase(cell)


## Free everything one guest holds. Safe to call twice, and safe to
## call for a guest that holds nothing.
func release_all(guest_id: int) -> void:
	for cell in _facility.keys():
		var holders: Array = _facility[cell]
		holders.erase(guest_id)
		if holders.is_empty():
			_facility.erase(cell)
	for cell in _tile.keys():
		if _tile[cell] == guest_id:
			_tile.erase(cell)


## Release every claim held by an id that is no longer a living
## agent (not in `valid_ids`). Claims should always be released when
## a guest departs, dies, or a staff member leaves, and the claim
## functions release the old claim when a new one is taken, but if
## any path ever misses a release the tile stays claimed forever and
## no one can ever stop there again - which is how an airlock can
## end up with no free tile even though it looks empty, so no
## shuttle can ever dock there. Main runs this every few seconds
## with the current guest and staff ids, so a leaked claim frees
## itself instead of blocking the station for good. Returns how many
## claims were released.
func release_stale(valid_ids: Array) -> int:
	var released := 0
	for cell in _facility.keys():
		var holders: Array = _facility[cell]
		for holder in holders.duplicate():
			if not valid_ids.has(holder):
				holders.erase(holder)
				released += 1
		if holders.is_empty():
			_facility.erase(cell)
	for cell in _tile.keys():
		if not valid_ids.has(_tile[cell]):
			_tile.erase(cell)
			released += 1
	return released
