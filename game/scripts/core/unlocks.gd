extends RefCounted
## Unlock progress kept between runs, and the unlock conditions in res://data/unlocks.json.
## The 25 starter cards are open from the first run. Every other card names a condition:
## common and rare cards open naturally while playing (build a special facility, win battles),
## hero and legend cards need a harder condition, and legend conditions are checked at a clear.
## Each difficulty unlocks only some rarities (balance.json "unlocks"). A condition counts the
## moment it is met, even if the run is lost later; the card can go in the pool from the next run.

const Loc = preload("res://scripts/core/loc.gd")
const PATH := "user://progress.json"
const DATA_PATH := "res://data/unlocks.json"
const SPECIALS := ["cathedral", "mage_tower", "alchemy", "dragon"]

static var _defs := {}
static var _defs_lang := ""


## Condition id -> {id, text, requires | waiting}.
static func defs() -> Dictionary:
	if _defs.is_empty() or _defs_lang != Loc.language():
		_defs = {}
		_defs_lang = Loc.language()
		var data = Loc.data(JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH)))
		for d in data.conditions:
			_defs[d.id] = d
	return _defs


static func text(cond) -> String:
	return String(defs()[cond].text) if defs().has(cond) else String(cond)


## Conditions the prototype can check; the others wait for a system that does not exist yet.
static func tracked() -> Array:
	return defs().keys().filter(func(id): return not defs()[id].has("waiting"))


static func waiting_text(cond) -> String:
	return String(defs()[cond].get("waiting", "")) if defs().has(cond) else ""


## Conditions this run has met and may unlock on its difficulty.
static func achieved(state) -> Array:
	return met(state).filter(func(cond): return allowed(state.balance, _rarity(state, cond)))


## Conditions this run has met that its difficulty cannot unlock.
static func blocked(state) -> Array:
	return met(state).filter(func(cond): return not allowed(state.balance, _rarity(state, cond)))


## Whether a card of this rarity can be unlocked under this (difficulty-merged) balance.
static func allowed(balance: Dictionary, rarity: String) -> bool:
	return rarity in balance.unlocks.rarities


## Labels of the difficulties on which a card of this rarity can be unlocked.
static func allowed_difficulties(balance: Dictionary, rarity: String) -> Array:
	var out: Array = []
	for key in balance.difficulties:
		var d: Dictionary = balance.difficulties[key]
		var rarities: Array = d.overrides.get("unlocks", {}).get("rarities", balance.unlocks.rarities)
		if rarity in rarities:
			out.append(d.label)
	return out


static func _rarity(state, cond: String) -> String:
	for c in state.cards_by_id.values():
		if c.unlock == cond:
			return c.rarity
	return "legend"


## Conditions this run has met so far, whatever its difficulty.
static func met(state) -> Array:
	var st: Dictionary = state.unlock_stats()
	return tracked().filter(func(id): return _check(state, st, defs()[id].requires))


static func _check(state, st: Dictionary, requires: Array) -> bool:
	for r in requires:
		if r.has("stat"):
			var v := int(st.get(r.stat, 0))
			if r.has("min") and v < int(r.min):
				return false
			if r.has("max") and v > int(r.max):
				return false
		elif r.has("facility"):
			if state.facility_level(r.facility) < int(r.min_level):
				return false
		elif r.has("school_cards"):
			if int(st.get("school_cards_" + String(r.school_cards), 0)) < int(r.min):
				return false
		elif r.has("troops"):
			if int(state.troops[r.troops]) < int(r.min):
				return false
		elif r.has("clear"):
			if not state.victory:
				return false
		elif r.has("difficulty"):
			if state.difficulty != r.difficulty:
				return false
		elif r.has("no_special"):
			if SPECIALS.any(func(id): return state.facility_level(id) > 0):
				return false
		elif r.has("only_special"):
			if SPECIALS.any(func(id): return id != r.only_special and state.facility_level(id) > 0):
				return false
		else:
			push_error("Unknown unlock requirement: %s" % str(r))
			return false
	return true


static func load_unlocked(path: String = PATH) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if data is Dictionary and data.get("unlocked") is Array:
		return data.unlocked.map(func(x): return String(x))
	return []


static func save_unlocked(ids: Array, path: String = PATH) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("Cannot write %s" % path)
		return false
	f.store_string(JSON.stringify({"unlocked": ids}, "  "))
	return true


## Adds what the run met to `unlocked` (changed in place), saves if anything is new,
## and returns the new condition ids.
static func record(state, unlocked: Array, path: String = PATH) -> Array:
	var fresh: Array = achieved(state).filter(func(id): return not id in unlocked)
	if fresh.is_empty():
		return fresh
	unlocked.append_array(fresh)
	save_unlocked(unlocked, path)
	return fresh
