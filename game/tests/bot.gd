extends RefCounted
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
	if not use_cavalry:
		return BUILD_ORDER
	# The stable goes in after the archery range, Lv2 and Lv3 alongside the other military buildings.
	var order: Array = BUILD_ORDER.duplicate()
	order.insert(order.find(["archery", 1]) + 1, ["stable", 1])
	order.insert(order.find(["training_ground", 2]) + 1, ["stable", 2])
	order.insert(order.find(["training_ground", 3]) + 1, ["stable", 3])
	return order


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
	var upkeep_after: float = s.daily_upkeep(unit, batch)
	var cost: float = float(s.balance.prep.hire_cost_per_unit[unit]) * batch
	var days_left: int = int(s.balance.term_years) * s.days_per_year() - s.day
	var deficit: float = max(0.0, upkeep_after - s.daily_tax())
	var budget_ok: bool = upkeep_after <= s.daily_tax() * HIRE_SHARE or s.gold >= cost + deficit * days_left + upkeep_after * 30 + 3000
	if s.troop_total() + batch <= s.troop_cap() and budget_ok and s.gold >= cost + upkeep_after * 30:
		s.start_hire(unit)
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
