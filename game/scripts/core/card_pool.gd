extends RefCounted
## Card pool chosen before a run: the rules check, the recommended pool and the 3 saved presets.

const CardPack = preload("res://scripts/core/card_pack.gd")

const PRESET_PATH := "user://pool_presets.json"
const PRESET_SLOTS := 3

const UNLOCK_TEXT := {
	"survive_10": "10년 생존",
	"survive_30": "30년 생존 (클리어)",
	"outer_wall_safe_10": "외성 무함락 10년",
	"outer_wall_safe_30": "외성 무함락 30년",
	"fame_2500": "한 판에서 명성 2,500",
	"fame_4000": "명성 4,000 이상으로 클리어",
	"clash_flawless": "충돌 이벤트를 무피해로 승리",
	"clear_without_support": "지원 없이 클리어",
}


## A card can go in the pool once it is unlocked. `unlocked` lists the unlock condition ids
## met so far (unlocks.gd keeps them between runs).
static func is_unlocked(card: Dictionary, unlocked: Array = []) -> bool:
	return card.unlock == null or card.unlock in unlocked


static func recommended(balance: Dictionary) -> Array:
	return balance.cards.default_pool.duplicate()


## Everything wrong with a pool, as sentences for the screen. Empty = the pool can be played.
static func problems(ids: Array, cards_by_id: Dictionary, balance: Dictionary, unlocked: Array = []) -> Array:
	var out: Array = []
	var seen := {}
	for id in ids:
		if seen.has(id):
			out.append("같은 카드가 두 번 들어 있습니다: %s" % id)
		seen[id] = true
		if not cards_by_id.has(id):
			out.append("없는 카드입니다: %s" % id)
		elif not is_unlocked(cards_by_id[id], unlocked):
			out.append("해금되지 않은 카드입니다: %s" % cards_by_id[id].name)
	if not out.is_empty():
		return out
	return CardPack.validate_pool(ids.map(func(id): return cards_by_id[id]), balance)


## Counts the screen shows next to the rules.
static func counts(ids: Array, cards_by_id: Dictionary) -> Dictionary:
	var c := {"total": ids.size(), "active": 0, "passive": 0, "common": 0, "rare": 0, "hero": 0, "legend": 0, "fantasy": 0}
	for id in ids:
		var card: Dictionary = cards_by_id[id]
		c[card.kind] += 1
		c[card.rarity] += 1
		if card.facility != null:
			c.fantasy += 1
	return c


## Saved presets: PRESET_SLOTS lists of card ids (an empty list = empty slot).
static func load_presets(path: String = PRESET_PATH) -> Array:
	var slots: Array = []
	for i in PRESET_SLOTS:
		slots.append([])
	if not FileAccess.file_exists(path):
		return slots
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if data is Dictionary and data.get("slots") is Array:
		for i in min(PRESET_SLOTS, data.slots.size()):
			if data.slots[i] is Array:
				slots[i] = data.slots[i].map(func(x): return String(x))
	return slots


static func save_preset(slot: int, ids: Array, path: String = PRESET_PATH) -> bool:
	var slots := load_presets(path)
	slots[slot] = ids.duplicate()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("Cannot write %s" % path)
		return false
	f.store_string(JSON.stringify({"slots": slots}, "  "))
	return true
