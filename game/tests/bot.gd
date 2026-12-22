extends RefCounted

const Scouting = preload("res://scripts/core/scouting.gd")
## A simple rule-based player used by the headless tests and the balance simulation.
## It is not clever: it keeps scouts moving, repairs, builds down a fixed list, hires,
## trains, uses every card, holds a festival each year once the town is settled and replaces fallen advisors.

## Build order: [facility id, level] or "expand". Skipped when it cannot be done.
const BUILD_ORDER := [
	["scout_lodge", 1], ["market", 1], ["archery", 1], "expand", ["training_ground", 1],
	"expand", ["armory", 1], ["market", 2], ["barracks", 2], ["training_ground", 2], "expand",
	["plaza", 1], ["infirmary", 1], ["scout_lodge", 2], ["armory", 2], ["housing", 2], ["market", 3],
	["barracks", 3], ["training_ground", 3], ["armory", 3], ["scout_lodge", 3], ["housing", 3],
	["archery", 2], ["plaza", 2], ["infirmary", 2], ["archery", 3], ["plaza", 3], ["infirmary", 3],
]

## Festivals cost gold the early defence needs, so the bot waits until this year.
static var festival_from_year := 8
## Days of troop upkeep the bot keeps in hand after paying for a festival.
static var festival_reserve_days := 180
## Set false to leave the plaza out of the build order (for comparing).
static var build_plaza := true
## The bot stops at this many expansions (the build order has 3), so its balance runs stay comparable.
static var max_expansions := 3
## Set true to have the bot build the outer wall after 3 expansions and rebuild it when it falls
## (the outer slots stay empty: it is only a second wall for the bot).
static var build_outer := false
## Set true to have the bot train elites once the training ground is Lv3.
static var use_elite := false
## The bot builds the stable, hires cavalry and sends them to clashes (the difficulties are tuned with this on).
## Set false to compare with a bot that fights without cavalry.
static var use_cavalry := true
## Set true to have the bot read the scout reports: it scouts in pairs (two scouts of a level report one
## level higher, and level 2 shows the traits), checks known threats first, and once the next attackers'
## traits are known hires the unit that counters them, at the troop cap swapping a batch of the worst-matched unit for it.
static var use_counters := false
## Set to a special facility id (cathedral, mage_tower, alchemy, dragon) to have the bot build it up to Lv3.
## Its cards only come in a pool that holds them: use special_pool() for the run's pool.
static var build_special := ""
## Facility id -> facility id: build the second wherever the build order names the first (for comparing facilities).
static var swaps := {}

## Default pool cards that make room for a school's cards, weakest first, by kind.
const SPECIAL_POOL_DROP := {
	"active": ["trap", "rapid_levy", "emergency_scout", "arrow_rain", "war_cry"],
	"passive": ["watchtower", "regular_tavern", "festival_square", "veteran_scouts", "masons_guild"],
}


## Share of the tax the bot lets troop upkeep take, so the rest pays for buildings.
const HIRE_SHARE := 0.75


static func play_run(s) -> void:
	var guard := 0
	while not s.game_over and not s.victory and guard < 20000:
		guard += 1
		turn(s)
		if not s.is_blocked():
			s.advance_day()


static func turn(s) -> void:
	if not s.pending_pack.is_empty():
		s.choose_pack_card(s.pending_pack[0])
	if not s.pending_peace.is_empty():
		_choose_peace(s)
	while s.hand.size() > int(s.balance.cards.hand_max):
		s.sell_card(s.hand[0])
	# Use every usable card: passives during preparation, actives right before a fight.
	for id in s.hand.duplicate():
		var c: Dictionary = s.cards_by_id[id]
		if c.kind == "passive" or not s.pending_battle.is_empty():
			s.use_card(id)
	if not s.pending_battle.is_empty():
		s.fight()
		return
	# With the outer wall taken, one idle scout goes to the rear for support before the patrols.
	if build_outer and s.outer_state == "fallen" and s.support_check() == "":
		s.request_support()
	if use_cavalry:
		_send_cavalry(s)
	# Keep scouts moving, one per direction in turn.
	if use_counters:
		_scout_for_counters(s)
	else:
		for sc in s.idle_scouts():
			s.send_scouts(["N", "E", "S", "W"][(s.day / 7 + sc.id) % 4], [sc.id])
	var outer_hurt: bool = s.outer_state == "standing" and s.outer_hp < s.outer_max() * 0.95
	if s.wall_hp < s.wall_max() * 0.95 or outer_hurt:
		s.start_repair()
	elif s.wall_scar_pct() >= 0.15 and s.gold >= s.major_repair_cost() + s.daily_upkeep() * 30:
		s.start_major_repair()
	else:
		_build_next(s)
	_hold_festival(s)
	_appoint(s)
	_hire_or_train(s)


## Peaceful-season event: the first option it can pay for while a month's upkeep stays in hand, else the last.
static func _choose_peace(s) -> void:
	var options: Array = s.pending_peace.options
	for i in options.size() - 1:
		if s.peace_option_check(i) == "" and s.gold - s.peace_option_cost(i) >= s.daily_upkeep() * 30:
			s.choose_peace(i)
			return
	s.choose_peace(options.size() - 1)


## Replaces a fallen advisor once a month's upkeep is still left afterwards.
static func _appoint(s) -> void:
	var dead: String = s.dead_staff()
	if dead != "" and s.gold >= s.successor_cost() + s.daily_upkeep() * 30:
		s.appoint_successor(dead)


static func _hold_festival(s) -> void:
	if s.year() < festival_from_year or s.wall_hp < s.wall_max() * 0.95:
		return
	if s.festival_check() == "" and s.gold >= s.festival_cost() + s.daily_upkeep() * festival_reserve_days:
		s.hold_festival()


## With cavalry: join a scouted clash when in time (double loot), else salvage after it.
static func _send_cavalry(s) -> void:
	if s.troops.cavalry <= 0 or not s.cavalry_away.is_empty():
		return
	for mode in ["intervene", "salvage"]:
		if s.cavalry_check(mode) == "":
			s.send_cavalry(mode)
			return


static func _build_order() -> Array:
	var order: Array = BUILD_ORDER.duplicate()
	if not swaps.is_empty():
		order = order.map(func(step): return [swaps.get(step[0], step[0]), step[1]] if step is Array else step)
	if use_cavalry:
		# The stable goes in after the archery range, Lv2 and Lv3 alongside the other military buildings.
		order.insert(order.find(["archery", 1]) + 1, ["stable", 1])
		order.insert(order.find(["training_ground", 2]) + 1, ["stable", 2])
		order.insert(order.find(["training_ground", 3]) + 1, ["stable", 3])
	# Expansions past the 3 in the list (a slot each) come at the end, once the general facilities are done.
	for i in max(0, max_expansions - 3):
		order.append("expand")
	if build_special != "":
		# Lv1 right after the training ground, in the slot the armory would have had (the dragon roost
		# needs 3 expansions: after the third one), Lv2 after market Lv3, Lv3 after armory Lv3.
		var at := order.find(["training_ground", 1]) + 1
		if build_special == "dragon":
			at = third_expansion(order) + 1
		order.insert(at, [build_special, 1])
		order.insert(order.find(["market", 3]) + 1, [build_special, 2])
		order.insert(order.find(["armory", 3]) + 1, [build_special, 3])
	return order


## Index of the third "expand" step in a build order.
static func third_expansion(order: Array) -> int:
	var seen := 0
	for i in order.size():
		if order[i] is String:
			seen += 1
			if seen == 3:
				return i
	return order.size() - 1


## The default pool with the facility's usable cards in place of the weakest default cards of the same kind.
## BOT_POOL=unlock: the default pool with every common/rare unlock card (no facility) in place of default cards of the same kind.
## BOT_POOL=hero: the default pool with 5 hero and 2 legend unlock cards the bot can use well in place of default cards.
const HERO_PICK := ["last_stand", "commander_snipe", "ambush", "war_hero_statue", "wall_extension", "gunpowder_blast", "royal_knights"]


static func unlock_pool(balance: Dictionary, cards: Array, which: String) -> Array:
	var pool: Array = balance.cards.default_pool.duplicate()
	var by_id := {}
	for c in cards:
		by_id[c.id] = c
	var adds: Array = []
	if which == "hero":
		adds = HERO_PICK.duplicate()
	else:
		for c in cards:
			if c.rarity in ["common", "rare"] and c.get("facility") == null and c.effect != null and not c.id in pool:
				adds.append(c.id)
	# The weakest default cards go first (the same order as for the special-facility pools).
	for id in adds:
		var kind: String = by_id[id].kind
		var order: Array = SPECIAL_POOL_DROP[kind].duplicate()
		for out in pool:
			if not out in order:
				order.append(out)
		for out in order:
			if out in pool and not out in adds and by_id[out].kind == kind:
				pool.erase(out)
				break
		pool.append(id)
	return pool


static func special_pool(balance: Dictionary, cards: Array, facility: String) -> Array:
	var pool: Array = balance.cards.default_pool.duplicate()
	var drops := {"active": SPECIAL_POOL_DROP.active.duplicate(), "passive": SPECIAL_POOL_DROP.passive.duplicate()}
	for c in cards:
		if c.get("facility") != facility or c.effect == null:
			continue
		var out: String = drops[c.kind].pop_front()
		pool.erase(out)
		pool.append(c.id)
	return pool


static func _build_next(s) -> void:
	var reserve: float = s.daily_upkeep() * 30
	if build_outer and s.outer_state != "standing" and s.expansions >= int(s.outer_rules().needs_expansions):
		var why: String = s.outer_check()
		if why == "" and s.gold >= float(s.outer_cost().cost) + reserve:
			s.start_outer()
			return
		if s.outer_state == "fallen":
			return  # save up for the rebuild first
	for step in _build_order():
		if step is String:
			if s.expansions >= min(s.max_expansions(), max_expansions):
				continue
			if s.gold >= s.expansion_cost() + reserve:
				s.start_expansion()
			return
		var id: String = step[0]
		var level: int = step[1]
		if id == "plaza" and not build_plaza:
			continue
		if s.facility_level(id) >= level:
			continue
		var index := -1
		for i in s.facilities.size():
			if s.facilities[i].id == id:
				index = i
		if level > 1 and index < 0:
			continue
		var why: String = s.facility_check(id, index)
		if why.begins_with("건물 자리"):
			continue  # no room for this one; try the next step
		if why == "" and s.gold >= float(s.facility_cost(id, index).cost) + reserve:
			s.start_facility(id, index)
		return


static func _hire_or_train(s) -> void:
	# Hire only if the treasury can pay the upkeep until the end of the term, plus a month's reserve.
	var units: Array = ["infantry"]
	if s.mod("hire_archer") > 0:
		units.append("archer")
	if use_cavalry and s.mod("hire_cavalry") > 0:
		units.append("cavalry")
	var unit: String = units[s.day % units.size()]
	var batch := int(s.balance.prep.hire_batch)
	var counter := {}
	if use_counters:
		counter = _counter_pick(s, units)
		if not counter.is_empty():
			unit = counter.best
	var upkeep_after: float = s.daily_upkeep(unit, batch)
	var cost: float = float(s.balance.prep.hire_cost_per_unit[unit]) * batch
	var days_left: int = int(s.balance.term_years) * s.days_per_year() - s.day
	var deficit: float = max(0.0, upkeep_after - s.daily_tax())
	var budget_ok: bool = upkeep_after <= s.daily_tax() * HIRE_SHARE or s.gold >= cost + deficit * days_left + upkeep_after * 30 + 3000
	if batch <= s.troop_room() and budget_ok and s.gold >= cost + upkeep_after * 30:
		if s.start_hire(unit) == "" and not counter.is_empty():
			s.add_stat("bot_counter_hires")
	elif not counter.is_empty() and _counter_swap(s, counter, batch, cost):
		pass
	elif use_elite and s.train_level >= int(s.balance.prep.train_max_level) and _elite_ok(s, days_left):
		s.start_elite()
	else:
		s.start_train()


## Elites once ordinary training is maxed, with the same upkeep budget rule as hiring.
static func _elite_ok(s, days_left: int) -> bool:
	if s.elite_check() != "":
		return false
	var el: Dictionary = s.balance.elite
	var n: int = min(int(el.batch), s.troop_total() - s.elite_count())
	var upkeep_after: float = s.daily_upkeep() + n * float(el.upkeep_per_day)
	var cost: float = s.tax_days(float(el.cost_tax_days))
	var deficit: float = max(0.0, upkeep_after - s.daily_tax())
	var budget_ok: bool = upkeep_after <= s.daily_tax() * HIRE_SHARE or s.gold >= cost + deficit * days_left + upkeep_after * 30 + 3000
	return budget_ok and s.gold >= cost + upkeep_after * 30


## How much one soldier of each unit is worth against these traits, relative to normal (mirrors battle.gd).
static func counter_scores(traits: Array) -> Dictionary:
	var inf := 0.5 if "flying" in traits else 1.0
	var arc := 1.0
	if "heavy" in traits:
		arc *= 0.5
	if "flying" in traits:
		arc *= 1.5
	var cav := 0.5 if "anti_cavalry" in traits else 1.0
	return {"infantry": inf, "archer": arc, "cavalry": cav}


## The nearest threat whose traits the scouts have found (identity known): the unit to hire for it,
## the worst-matched unit, and how many days are left. Empty when nothing calls for a change.
static func _counter_pick(s, units: Array) -> Dictionary:
	var next := {}
	for inv in s.known_threats():
		if next.is_empty() or int(inv.day) < int(next.day):
			next = inv
	if next.is_empty():
		return {}
	var traits: Array = s.seen_traits(next, int(next.known))
	if next.get("event", "") == "pincer":
		for t in s.seen_traits(next.pincer, int(next.pincer.known)):
			if not t in traits:
				traits.append(t)
	if traits.is_empty():
		return {}
	var days_left: int = int(next.day) - s.day
	# Siege: one batch of cavalry keeps the wall damage down, whatever else is best.
	if "siege" in traits and s.troops.cavalry == 0 and "cavalry" in units:
		return {"best": "cavalry", "worst": _worst(s, counter_scores(traits)), "gain": 1.0, "days": days_left}
	var sc := counter_scores(traits)
	var best := ""
	for u in units:
		if best == "" or float(sc[u]) > float(sc[best]):
			best = u
	var worst := _worst(s, sc)
	var gain: float = float(sc[best]) - (float(sc[worst]) if worst != "" else 1.0)
	if gain <= 0.0 or float(sc[best]) == 1.0 and (worst == "" or float(sc[worst]) == 1.0):
		return {}
	return {"best": best, "worst": worst, "gain": gain, "days": days_left}


static func _worst(s, sc: Dictionary) -> String:
	var worst := ""
	for u in ["infantry", "archer", "cavalry"]:
		if s.troops[u] >= int(s.balance.prep.hire_batch) and (worst == "" or float(sc[u]) < float(sc[worst])):
			worst = u
	return worst


## At the troop cap: send home a batch of the worst-matched unit and hire the counter, if it arrives in time.
static func _counter_swap(s, counter: Dictionary, batch: int, cost: float) -> bool:
	var worst: String = counter.worst
	if worst == "" or worst == counter.best or float(counter.gain) < 0.5:
		return false
	if batch <= s.troop_room():
		return false  # not at the cap: the budget, not room, is what stopped the hire
	var hire_days: int = max(1, int(s.balance.prep.hire_days) - int(s.mod("troop_days_minus")) - int(s.mod("hire_days_minus")))
	if int(counter.days) <= hire_days or not s.jobs.troop.is_empty():
		return false
	if s.gold < cost + s.daily_upkeep() * 30:
		return false
	if s.dismiss(worst) != "":
		return false
	if s.start_hire(counter.best) == "":
		s.add_stat("bot_counter_swaps")
		return true
	return false


## Counter mode scouting: pairs of same-level scouts (one level higher) where that raises the level,
## sent first to track a known threat whose traits are not fully known yet when the report would come back in time,
## else round the directions no mission is covering.
static func _scout_for_counters(s) -> void:
	var idle: Array = s.idle_scouts()
	idle.sort_custom(func(a, b): return int(a.level) > int(b.level))
	var dirs := ["N", "E", "S", "W"]
	var covered: Array = s.missions.map(func(m): return m.dir)
	while not idle.is_empty():
		var a: Dictionary = idle.pop_front()
		var team := [a.id]
		var levels := [int(a.level)]
		for i in idle.size():
			if int(idle[i].level) == int(a.level) and int(a.level) < 3:
				team.append(idle[i].id)
				levels.append(int(idle[i].level))
				idle.remove_at(i)
				break
		var eff: int = Scouting.combined_level(levels)
		var row: Dictionary = s.balance.scout_levels[str(eff)]
		var reach: int = int(row.range) + int(s.mod("scout_range_plus"))
		var dir := ""
		var soonest := 999999
		for inv in s.known_threats():
			var eta: int = int(inv.day) - s.day
			if eta >= soonest:
				continue
			var d := ""
			if int(inv.known) < min(eff, 2):
				d = inv.dir
			elif inv.get("event", "") == "pincer" and int(inv.pincer.known) < min(eff, 2):
				d = inv.pincer.dir
			if d == "" or d in covered:
				continue
			# Toward a known threat the scouts track it (shorter trip, any distance); the report must still come in time.
			var trip: Dictionary = s.scout_trip(d, eff)
			if int(trip.track) == int(inv.id):
				if eta <= int(trip.out) + int(trip.back):
					continue
			elif eta <= int(row.out) + int(row.back) or eta > int(row.out) + reach:
				continue
			dir = d
			soonest = eta
		if dir == "":
			for k in 4:
				var d: String = dirs[(s.day / 7 + int(a.id) + k) % 4]
				if not d in covered:
					dir = d
					break
		if dir == "":
			dir = dirs[(s.day / 7 + int(a.id)) % 4]
		if s.send_scouts(dir, team) == "":
			covered.append(dir)
