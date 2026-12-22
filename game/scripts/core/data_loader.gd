extends RefCounted
## Reads the JSON tables in res://data. Balance values live there, not in code,
## so numbers from the design document can be tuned without touching scripts.

const Loc = preload("res://scripts/core/loc.gd")


static func load_json(path: String) -> Variant:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("Cannot read %s" % path)
		return null
	var data = JSON.parse_string(text)
	if data == null:
		push_error("Invalid JSON in %s" % path)
	return data


## The texts in the data come translated into the current language (Loc).
static func load_all() -> Dictionary:
	var balance: Dictionary = Loc.data(load_json("res://data/balance.json"))
	balance.facilities = Loc.data(load_json("res://data/facilities.json"))
	return {
		"balance": balance,
		"cards": Loc.data(load_json("res://data/cards.json").cards),
		"enemies": Loc.data(load_json("res://data/enemies.json").enemies),
	}
