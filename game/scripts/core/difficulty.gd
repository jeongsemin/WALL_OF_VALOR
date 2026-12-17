extends RefCounted
## Difficulty presets (초급 / 중급 / 고급).
## Each preset in balance.json "difficulties" lists only the values it changes;
## apply() returns a copy of the balance table with those values merged in.

const ORDER := ["easy", "normal", "hard"]
const DEFAULT := "normal"


static func label(balance: Dictionary, key: String) -> String:
	return String(balance.difficulties[key].label)


static func summary(balance: Dictionary, key: String) -> String:
	return String(balance.difficulties[key].summary)


static func apply(balance: Dictionary, key: String) -> Dictionary:
	var result: Dictionary = balance.duplicate(true)
	if not balance.has("difficulties") or not balance.difficulties.has(key):
		push_error("Unknown difficulty: %s" % key)
		return result
	_merge(result, balance.difficulties[key].get("overrides", {}))
	return result


static func _merge(target: Dictionary, changes: Dictionary) -> void:
	for k in changes:
		if changes[k] is Dictionary and target.get(k) is Dictionary:
			_merge(target[k], changes[k])
		else:
			target[k] = changes[k]
