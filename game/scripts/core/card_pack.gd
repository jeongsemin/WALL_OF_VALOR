extends RefCounted
## Card pack rules: rarity by year, 3 distinct cards from the run's pool,
## at least one active and one passive, falling back to a lower rarity when the pool has none.
const Loc = preload("res://scripts/core/loc.gd")

const RARITIES := ["common", "rare", "hero", "legend"]


static func rates_for_year(balance: Dictionary, year: int) -> Dictionary:
	for row in balance.cards.rarity_rates:
		if year >= int(row.from) and year <= int(row.to):
			return row
	return balance.cards.rarity_rates[-1]


static func roll_rarity(rates: Dictionary, rng: RandomNumberGenerator) -> String:
	var total := 0.0
	for r in RARITIES:
		total += float(rates[r])
	var x := rng.randf() * total
	for r in RARITIES:
		x -= float(rates[r])
		if x < 0.0:
			return r
	return "common"


## pool: Array of card dictionaries. Returns an Array of card ids.
static func draw(pool: Array, balance: Dictionary, year: int, rng: RandomNumberGenerator) -> Array:
	var size: int = int(balance.cards.pack_size)
	var rates := rates_for_year(balance, year)
	var picked: Array = []
	for i in size:
		var card := _pick_with_fallback(pool, roll_rarity(rates, rng), picked, rates, rng)
		if card.is_empty():
			break
		picked.append(card)

	# Guarantee at least one active and one passive card.
	for kind in ["active", "passive"]:
		if picked.any(func(c): return c.kind == kind):
			continue
		var others := pool.filter(func(c): return c.kind == kind and not c in picked and float(rates[c.rarity]) > 0.0)
		if not others.is_empty() and not picked.is_empty():
			picked[-1] = others[rng.randi_range(0, others.size() - 1)]

	return picked.map(func(c): return c.id)


static func _pick_with_fallback(pool: Array, rarity: String, exclude: Array, rates: Dictionary,
		rng: RandomNumberGenerator) -> Dictionary:
	var idx := RARITIES.find(rarity)
	# Try the rolled rarity, then each lower one, then a higher one this year allows.
	var order: Array = []
	for i in range(idx, -1, -1):
		order.append(RARITIES[i])
	for i in range(idx + 1, RARITIES.size()):
		if float(rates[RARITIES[i]]) > 0.0:
			order.append(RARITIES[i])
	for r in order:
		var candidates := pool.filter(func(c): return c.rarity == r and not c in exclude)
		if not candidates.is_empty():
			return candidates[rng.randi_range(0, candidates.size() - 1)]
	return {}


## Checks a pool of card dictionaries against the pool rules. Returns a list of problems.
static func validate_pool(pool: Array, balance: Dictionary) -> Array:
	var rules: Dictionary = balance.cards.pool_rules
	var problems: Array = []
	if pool.size() != int(rules.size):
		problems.append(Loc.t("카드 풀은 %d장이어야 합니다 (현재 %d장)") % [int(rules.size), pool.size()])
	var actives := pool.filter(func(c): return c.kind == "active").size()
	var passives := pool.filter(func(c): return c.kind == "passive").size()
	var heroes := pool.filter(func(c): return c.rarity == "hero").size()
	var legends := pool.filter(func(c): return c.rarity == "legend").size()
	if actives < int(rules.min_active):
		problems.append(Loc.t("액티브 카드가 %d장 이상 필요합니다") % int(rules.min_active))
	if passives < int(rules.min_passive):
		problems.append(Loc.t("비액티브 카드가 %d장 이상 필요합니다") % int(rules.min_passive))
	if heroes > int(rules.max_hero):
		problems.append(Loc.t("영웅 카드는 %d장까지입니다") % int(rules.max_hero))
	if legends > int(rules.max_legend):
		problems.append(Loc.t("전설 카드는 %d장까지입니다") % int(rules.max_legend))
	return problems


static func _shuffle_ids(arr: Array, rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp
