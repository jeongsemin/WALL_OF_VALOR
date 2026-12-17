extends RefCounted
## Builds the invasion schedule for one 30-year term.
## Each period has a fixed number of invasions; which season they land in is random.

const DIRS := ["N", "E", "S", "W"]


static func plan(balance: Dictionary, enemies: Array, rng: RandomNumberGenerator) -> Array:
	var dps: int = int(balance.days_per_season)
	var spy: int = int(balance.seasons_per_year)
	var invasions: Array = []
	for period in balance.invasion_periods:
		var slots: Array = []  # [year, season]
		for y in range(int(period.from), int(period.to) + 1):
			for s in spy:
				slots.append([y, s])
		_shuffle(slots, rng)

		var picked: Array = []
		if period.has("boss_year"):
			var boss_year := int(period.boss_year)
			# The boss arrives in the last season of its year.
			var boss_slot := [boss_year, spy - 1]
			picked.append(boss_slot)
			slots = slots.filter(func(sl): return not (sl[0] == boss_slot[0] and sl[1] == boss_slot[1]))
		for sl in slots:
			if picked.size() >= int(period.count):
				break
			picked.append(sl)

		for sl in picked:
			var year: int = sl[0]
			var season: int = sl[1]
			var offset := rng.randi_range(10, dps - 1)
			var day := (year - 1) * dps * spy + season * dps + offset
			day = max(day, int(balance.first_invasion_min_day))
			var is_boss: bool = period.has("boss_year") and year == int(period.boss_year) and season == spy - 1
			invasions.append(_make_invasion(balance, enemies, rng, day, year, period.factions, is_boss))

	invasions.sort_custom(func(a, b): return a.day < b.day)
	for i in invasions.size():
		invasions[i].id = i
	return invasions


static func _make_invasion(balance: Dictionary, enemies: Array, rng: RandomNumberGenerator,
		day: int, year: int, factions: Array, is_boss: bool) -> Dictionary:
	var faction: String = factions[rng.randi_range(0, factions.size() - 1)]
	var normals := _available(enemies, faction, year, ["normal", "siege"])
	var units: Array = []
	_shuffle(normals, rng)
	for e in normals.slice(0, min(2, normals.size())):
		units.append(e.id)

	var epic := ""
	var epics := _available(enemies, faction, year, ["epic"])
	if not epics.is_empty() and rng.randf() < float(balance.epic_chance):
		epic = epics[rng.randi_range(0, epics.size() - 1)].id

	var boss := ""
	if is_boss:
		var bosses := _available(enemies, faction, year, ["boss"])
		if not bosses.is_empty():
			boss = bosses[rng.randi_range(0, bosses.size() - 1)].id

	var traits: Array = []
	for e in enemies:
		if e.id in units or e.id == epic or e.id == boss:
			for t in e.traits:
				if not t in traits:
					traits.append(t)

	return {
		"id": -1,
		"day": day,
		"year": year,
		"dir": DIRS[rng.randi_range(0, DIRS.size() - 1)],
		"faction": faction,
		"count": int(round(float(balance.enemy_size.base) + float(balance.enemy_size.per_year) * year)),
		"units": units,
		"epic": epic,
		"boss": boss,
		"traits": traits,
		"known": -1,  # -1 unknown, 0 rumor, 1-3 scout report level
		"fought": false,
	}


static func _available(enemies: Array, faction: String, year: int, tiers: Array) -> Array:
	return enemies.filter(func(e): return e.faction == faction and e.tier in tiers and int(e.from_year) <= year)


static func _shuffle(arr: Array, rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp
