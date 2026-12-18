extends RefCounted
## Unlock progress kept between runs: which unlock conditions were met, saved on this computer.
## A condition counts the moment it is met, even if the run is lost later, except for legend
## cards, which unlock only at a clear. Each difficulty unlocks only some rarities
## (balance.json "unlocks"). The card can go in the pool from the next run.

const PATH := "user://progress.json"

## Conditions the prototype can check. The others need systems that do not exist yet.
const TRACKED := ["survive_10", "survive_30", "fame_2500", "fame_4000"]
const WAITING := {
	"outer_wall_safe_10": "외성이 생기면 달성할 수 있습니다",
	"outer_wall_safe_30": "외성이 생기면 달성할 수 있습니다",
	"clash_flawless": "충돌 이벤트가 생기면 달성할 수 있습니다",
	"clear_without_support": "후방 지원이 생기면 달성할 수 있습니다",
}


const RARITY_ORDER := ["common", "rare", "hero", "legend"]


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
	var out: Array = []
	# Ten full years have passed once day 0 of year 11 comes, whatever happens that day.
	if int(state.day) >= 10 * int(state.days_per_year()):
		out.append("survive_10")
	if state.victory:
		out.append("survive_30")
	if state.fame >= 2500:
		out.append("fame_2500")
	if state.fame >= 4000:
		out.append("fame_4000")
	# Legend cards unlock only when the run is cleared with their condition met.
	return out.filter(func(cond): return state.victory or _rarity(state, cond) != "legend")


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
