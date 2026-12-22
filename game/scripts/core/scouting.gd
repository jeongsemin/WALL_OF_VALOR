extends RefCounted
## Scouting rules: joint-scouting level, death chance, and what a report reveals.
##
## Report levels:
##   0  rumor   — an enemy comes from this direction in 2 days
##   1  scout 1 — enemy exists + size class (small / medium / large)
##   2  scout 2 — + faction and traits
##   3  scout 3 — + exact size and arrival day
##   Lv3 + Lv3 joint scouting also reveals the epic enemy or boss.
const Loc = preload("res://scripts/core/loc.gd")


## Effective level of one or two scouts sent to the same direction.
## Same level together → one level higher (max 3). Different levels → the higher one.
static func combined_level(levels: Array) -> int:
	if levels.size() == 1:
		return int(levels[0])
	var a := int(levels[0])
	var b := int(levels[1])
	if a == b:
		return min(3, a + 1)
	return max(a, b)


## Lv1 + Lv2 together halves the death chance.
static func death_multiplier(levels: Array) -> float:
	if levels.size() == 2 and int(levels[0]) != int(levels[1]):
		return 0.5
	return 1.0


## Lv3 + Lv3 reveals the identity of commanders and epic monsters.
static func reveals_commander(levels: Array) -> bool:
	return levels.size() == 2 and int(levels[0]) == 3 and int(levels[1]) == 3


## Days of preparation left after the report arrives, at best.
static func best_prep_days(balance: Dictionary, level: int) -> int:
	if level <= 0:
		return int(balance.rumor_days)
	var row: Dictionary = balance.scout_levels[str(level)]
	return int(row.range) - int(row.back)


static func size_class(count: int) -> String:
	if count < 50:
		return Loc.t("소규모")
	if count < 100:
		return Loc.t("중규모")
	return Loc.t("대규모")
