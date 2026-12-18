extends RefCounted
## Unlock progress kept between runs: which unlock conditions were met, saved on this computer.
## A condition counts the moment it is met, even if the run is lost later; the card can go in
## the pool from the next run.

const PATH := "user://progress.json"

## Conditions the prototype can check. The others need systems that do not exist yet.
const TRACKED := ["survive_10", "survive_30", "fame_2500", "fame_4000"]
const WAITING := {
	"outer_wall_safe_10": "외성이 생기면 달성할 수 있습니다",
	"outer_wall_safe_30": "외성이 생기면 달성할 수 있습니다",
	"clash_flawless": "충돌 이벤트가 생기면 달성할 수 있습니다",
	"clear_without_support": "후방 지원이 생기면 달성할 수 있습니다",
}


## Conditions this run has met so far.
static func achieved(state) -> Array:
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
	return out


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
