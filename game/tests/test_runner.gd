extends SceneTree
## Headless tests and a balance smoke simulation.
## Run from the game folder:
##   godot --headless -s tests/test_runner.gd
## Exit code 0 = all tests passed.

const DataLoader = preload("res://scripts/core/data_loader.gd")
const RunState = preload("res://scripts/core/run_state.gd")
const Scouting = preload("res://scripts/core/scouting.gd")
const CardPack = preload("res://scripts/core/card_pack.gd")
const Planner = preload("res://scripts/core/invasion_planner.gd")
const Difficulty = preload("res://scripts/core/difficulty.gd")
const CardPool = preload("res://scripts/core/card_pool.gd")
const Unlocks = preload("res://scripts/core/unlocks.gd")
const BalanceSim = preload("res://tests/balance_sim.gd")
const Battle = preload("res://scripts/core/battle.gd")
const Bot = preload("res://tests/bot.gd")

var data: Dictionary
var failures := 0
var checks := 0


func _init() -> void:
	TranslationServer.set_locale("ko")  # the checks read the Korean source texts
	data = DataLoader.load_all()
	test_data_tables()
	test_default_pool()
	test_card_pool()
	test_unlocks()
	test_invasion_schedule()
	test_scouting_rules()
	test_card_pack()
	test_scout_mission_flow()
	test_facilities()
	test_wall_damage_curve()
	test_wall_scar()
	test_fame()
	test_festival()
	test_outer_wall()
	test_support()
	test_clash()
	test_staff()
	test_bard()
	test_battle_report()
	test_facility_extras()
	test_bot_counters()
	test_scout_tracking()
	test_bot_special()
	test_new_card_effects()
	test_peace_events()
	test_seasons()
	test_royal_guard()
	test_natural_unlock_cards()
	test_support_facilities()
	test_lines()
	test_upkeep()
	test_difficulty_presets()
	test_full_run_simulation()
	print("\n%d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)


func check(cond: bool, what: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("  FAIL: ", what)


func test_data_tables() -> void:
	print("data tables")
	var cards: Array = data.cards
	check(cards.size() == 81, "81 cards (got %d)" % cards.size())
	check(cards.filter(func(c): return c.facility == null).size() == 61, "61 cards that need no special facility")
	check(cards.filter(func(c): return c.facility != null).size() == 20, "20 fantasy cards")
	check(cards.filter(func(c): return c.unlock != null).size() == 56, "56 cards to unlock (all but the 25 starters)")
	var ids := {}
	for c in cards:
		check(not ids.has(c.id), "unique card id " + c.id)
		ids[c.id] = true
		check(c.rarity in CardPack.RARITIES, "valid rarity for " + c.id)
		check(c.kind in ["active", "passive"], "valid kind for " + c.id)
	check(data.enemies.size() == 28, "28 enemies (got %d)" % data.enemies.size())
	check(data.enemies.filter(func(e): return e.faction == "monster").size() == 14, "14 monsters")


func test_default_pool() -> void:
	print("default card pool")
	var by_id := {}
	for c in data.cards:
		by_id[c.id] = c
	var pool: Array = data.balance.cards.default_pool.map(func(id): return by_id[id])
	var problems := CardPack.validate_pool(pool, data.balance)
	check(problems.is_empty(), "default pool follows the rules: %s" % str(problems))
	check(pool.all(func(c): return c.unlock == null), "default pool uses only unlocked cards")


func test_card_pool() -> void:
	print("card pool screen rules")
	var by_id := {}
	for c in data.cards:
		by_id[c.id] = c
	var rec := CardPool.recommended(data.balance)
	check(CardPool.problems(rec, by_id, data.balance).is_empty(), "the recommended pool can be played")
	rec.append("x")
	check(data.balance.cards.default_pool.size() == 25, "recommended() returns a copy")

	var base: Array = CardPool.recommended(data.balance)
	var short := base.slice(1)
	check(not CardPool.problems(short, by_id, data.balance).is_empty(), "24 cards is not a pool")
	var dup := base.slice(1)
	dup.append(dup[0])
	check(CardPool.problems(dup, by_id, data.balance).any(func(p): return p.contains("두 번")), "a card twice is caught")
	var locked := base.slice(1)
	locked.append("iron_wall")
	check(CardPool.problems(locked, by_id, data.balance).any(func(p): return p.contains("해금")), "a locked card is caught")
	check(CardPool.is_unlocked(by_id.iron_wall, ["iron_wall_unlock_id_does_not_matter"]) == false, "unlock list must name the card's unlock")
	check(CardPool.is_unlocked(by_id.iron_wall, [by_id.iron_wall.unlock]), "an unlocked card can be picked")

	var all_open: Array = Unlocks.defs().keys()
	var commons_active: Array = base.filter(func(id): return by_id[id].rarity == "common" and by_id[id].kind == "active")
	var legends := base.duplicate()
	for i in 3:
		legends.erase(commons_active[i])
	legends.append_array(["gunpowder_blast", "royal_knights", "human_pride"])
	check(CardPool.problems(legends, by_id, data.balance, all_open).any(func(p): return p.contains("전설")), "three legends is too many")
	var few_active := base.duplicate()
	for i in 3:
		few_active.erase(commons_active[i])
	few_active.append_array(["anti_air_ballista", "veterans_wisdom", "wall_extension"])
	check(CardPool.problems(few_active, by_id, data.balance, all_open).any(func(p): return p.contains("액티브 카드가")), "fewer than 10 actives is caught")

	var n := CardPool.counts(base, by_id)
	check(n.total == 25 and n.active + n.passive == 25 and n.common + n.rare + n.hero + n.legend == 25, "counts add up")

	var path := "user://test_pool_presets.json"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var empty := CardPool.load_presets(path)
	check(empty.size() == CardPool.PRESET_SLOTS and empty.all(func(x): return x.is_empty()), "no file = 3 empty slots")
	check(CardPool.save_preset(1, base, path), "save a preset")
	var loaded := CardPool.load_presets(path)
	check(loaded[1] == base and loaded[0].is_empty() and loaded[2].is_empty(), "preset round trip keeps the slot")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var s = RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 5, few_active)
	check(s.pool == few_active, "a run uses the pool it was given")


func test_unlocks() -> void:
	print("unlock progress")
	var defs := Unlocks.defs()
	var by_id := {}
	for c in data.cards:
		by_id[c.id] = c
	var starters: Array = data.cards.filter(func(c): return c.unlock == null)
	check(starters.size() == 25, "25 starter cards")
	check(starters.all(func(c): return c.rarity in ["common", "rare"]), "starter cards are common or rare")
	check(CardPool.problems(starters.map(func(c): return c.id), by_id, data.balance).is_empty(), "the starter cards make a valid pool")
	check(data.cards.filter(func(c): return c.rarity in ["hero", "legend"]).all(func(c): return c.unlock != null),
		"every hero and legend card needs an unlock condition")
	for c in data.cards:
		if c.unlock != null:
			check(defs.has(c.unlock), "%s names a known condition" % c.id)
	var used := {}
	for c in data.cards:
		if c.unlock != null:
			used[c.unlock] = true
	check(defs.keys().all(func(id): return used.has(id)), "every condition opens a card")
	for c in data.cards:
		if c.rarity == "legend" and c.unlock != null and not defs[c.unlock].has("waiting"):
			var req: Array = defs[c.unlock].requires
			check(req.any(func(r): return r.has("clear")) and req.any(func(r): return r.get("difficulty", "") == "hard"),
				"legend %s unlocks only at a hard clear" % c.id)

	var s = RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 9)
	check(Unlocks.achieved(s).is_empty(), "a new run has met nothing")
	s.day = 10 * s.days_per_year() - 1
	check(not "survive_10" in Unlocks.achieved(s), "not yet on the last day of year 10")
	s.day += 1
	check(Unlocks.achieved(s) == ["survive_10", "survive_5"], "ten years survived on day 0 of year 11 (five too)")
	s.fame = 2500
	check("fame_2500" in Unlocks.achieved(s), "fame 2,500 counts at exactly 2,500 (hero, normal)")
	s.facilities.append({"id": "cathedral", "level": 2})
	check("build_cathedral" in Unlocks.achieved(s) and "cathedral_lv2" in Unlocks.achieved(s), "building a special facility opens its school's cards")
	s.stats.school_cards_cathedral = 5
	check(not "cathedral_master" in Unlocks.achieved(s), "the master condition needs Lv3")
	s.facilities[-1].level = 3
	check("cathedral_master" in Unlocks.achieved(s), "Lv3 and 5 school cards used")
	s.victory = true
	check(not "hard_clear_cathedral_only" in Unlocks.met(s), "legend conditions need a hard clear")
	check(Unlocks.blocked(s).is_empty(), "normal can unlock common, rare and hero")

	# Easy: common and rare only.
	var e := RunState.new()
	e.setup(data.balance, data.cards, data.enemies, 9, [], "easy")
	e.day = 10 * e.days_per_year()
	e.fame = 4000
	check(Unlocks.achieved(e) == ["survive_10", "survive_5"], "easy unlocks the common and rare cards: %s" % str(Unlocks.achieved(e)))
	check(Unlocks.blocked(e) == ["fame_2500"], "easy blocks the hero card")

	# Hard: legends at a clear with their condition.
	var h := RunState.new()
	h.setup(data.balance, data.cards, data.enemies, 9, [], "hard")
	h.day = 10 * h.days_per_year()
	h.fame = 3000
	check(not "hard_clear_fame3000" in Unlocks.achieved(h), "fame 3,000 on hard is not enough before the clear")
	h.victory = true
	var got_h := Unlocks.achieved(h)
	check("hard_clear_fame3000" in got_h and "hard_clear_no_special" in got_h, "hard clear with 3,000 fame and no special facility: %s" % str(got_h))
	h.facilities.append({"id": "dragon", "level": 3})
	check(not "hard_clear_no_special" in Unlocks.achieved(h) and "hard_clear_dragon_only" in Unlocks.achieved(h), "a special facility changes which legend opens")
	h.facilities.append({"id": "alchemy", "level": 1})
	check(not "hard_clear_dragon_only" in Unlocks.achieved(h), "only_special refuses a second special facility")
	h.troops.cavalry = 30
	check("hard_clear_cavalry30" in Unlocks.achieved(h), "cavalry 30 at the clear")

	# Run stats come from battles.
	var b := RunState.new()
	b.setup(data.balance, data.cards, data.enemies, 41)
	b.troops.infantry = 500
	b.pending_battle = b.invasions[0]
	b.fight()
	check(int(b.unlock_stats().kills) == int(b.invasions[0].count), "kills are counted")
	check(int(b.unlock_stats().decisive_wins) == 1, "decisive wins are counted")

	var easy_label := Difficulty.label(data.balance, "easy")
	var normal_label := Difficulty.label(data.balance, "normal")
	var hard_label := Difficulty.label(data.balance, "hard")
	check(Unlocks.allowed_difficulties(data.balance, "common") == [easy_label, normal_label, hard_label], "common: every difficulty")
	check(Unlocks.allowed_difficulties(data.balance, "hero") == [normal_label, hard_label], "hero: normal and hard")
	check(Unlocks.allowed_difficulties(data.balance, "legend") == [hard_label], "legend: hard only")

	var path := "user://test_progress.json"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	check(Unlocks.load_unlocked(path).is_empty(), "no file = nothing unlocked")
	var have: Array = ["survive_10"]
	var fresh := Unlocks.record(s, have, path)
	check(not fresh.is_empty() and not "survive_10" in fresh, "record returns only new conditions")
	check(have.size() == 1 + fresh.size(), "record adds to the list in place")
	check(Unlocks.record(s, have, path).is_empty(), "nothing new the second time")
	check(Unlocks.load_unlocked(path).size() == have.size(), "the file holds the old and the new conditions")
	var none: Array = []
	var t = RunState.new()
	t.setup(data.balance, data.cards, data.enemies, 9)
	Unlocks.record(t, none, path)
	check(Unlocks.load_unlocked(path).size() == have.size(), "a run with nothing new leaves the file alone")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var pool: Array = CardPool.recommended(data.balance)
	pool.erase("arrow_rain" if "arrow_rain" in pool else pool[0])
	pool.append("veterans_wisdom")
	check(not CardPool.problems(pool, by_id, data.balance).is_empty(), "a locked unlock card is refused")
	var probs := CardPool.problems(pool, by_id, data.balance, ["survive_10"])
	check(not probs.any(func(p): return p.contains("해금")), "once unlocked it can go in the pool: %s" % str(probs))


func test_invasion_schedule() -> void:
	print("invasion schedule")
	for seed_value in [1, 2, 3, 42, 777]:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value
		var inv := Planner.plan(data.balance, data.enemies, rng)
		check(inv.size() == 20, "20 invasions (seed %d, got %d)" % [seed_value, inv.size()])
		var dpy := int(data.balance.days_per_season) * int(data.balance.seasons_per_year)
		for period in data.balance.invasion_periods:
			var n := inv.filter(func(i): return i.year >= int(period.from) and i.year <= int(period.to)).size()
			check(n == int(period.count), "period %d-%d has %d invasions (got %d)" % [period.from, period.to, period.count, n])
		check(inv.filter(func(i): return i.boss != "").size() == 2, "two bosses (year 15 and 30)")
		check(inv.all(func(i): return i.day < 30 * dpy), "all invasions within the term")
		check(inv.filter(func(i): return i.year <= 5).all(func(i): return i.faction == "monster"), "years 1-5 are monsters only")
		var days := inv.map(func(i): return i.day)
		var unique := {}
		for d in days:
			unique[d] = true
		check(unique.size() == days.size(), "no two invasions on the same day")


func test_scouting_rules() -> void:
	print("scouting rules")
	check(Scouting.combined_level([1, 1]) == 2, "Lv1 + Lv1 = Lv2")
	check(Scouting.combined_level([2, 2]) == 3, "Lv2 + Lv2 = Lv3")
	check(Scouting.combined_level([3, 3]) == 3, "Lv3 + Lv3 = Lv3")
	check(Scouting.combined_level([1, 2]) == 2, "Lv1 + Lv2 = Lv2")
	check(Scouting.death_multiplier([1, 2]) == 0.5, "Lv1 + Lv2 halves death chance")
	check(Scouting.reveals_commander([3, 3]), "Lv3 + Lv3 reveals commanders")
	var b: Dictionary = data.balance
	check(Scouting.best_prep_days(b, 0) == 2, "no scout: 2 days")
	check(Scouting.best_prep_days(b, 1) == 5, "Lv1: 5 days")
	check(Scouting.best_prep_days(b, 2) == 10, "Lv2: 10 days")
	check(Scouting.best_prep_days(b, 3) == 15, "Lv3: 15 days")


func test_card_pack() -> void:
	print("card pack")
	var by_id := {}
	for c in data.cards:
		by_id[c.id] = c
	var pool: Array = data.balance.cards.default_pool.map(func(id): return by_id[id])
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 300:
		var year := 1 + i % 30
		var pack := CardPack.draw(pool, data.balance, year, rng)
		check(pack.size() == 3, "pack has 3 cards")
		var unique := {}
		for id in pack:
			unique[id] = true
		check(unique.size() == 3, "pack cards are distinct")
		var kinds: Array = pack.map(func(id): return by_id[id].kind)
		check("active" in kinds and "passive" in kinds, "pack has an active and a passive card")
		check(pack.all(func(id): return id in data.balance.cards.default_pool), "pack only draws from the pool")
		if year <= 10:
			check(pack.all(func(id): return by_id[id].rarity != "legend"), "no legend cards in years 1-10")


func test_scout_mission_flow() -> void:
	print("scout mission flow")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 11)
	_give_lodge(s)
	var first: Dictionary = s.invasions[0]
	# Send a Lv1 scout so it explores 5 days later; place the enemy 8 days after that.
	s.day = first.day - 13
	var err := s.send_scouts(first.dir, [s.scouts[0].id])
	check(err == "", "scout sent: " + err)
	for i in 10:
		s.advance_day()
	check(s.missions.is_empty(), "mission ends after 10 days")
	var lost := s.scouts.size() < 2
	check(lost or first.known == 1, "Lv1 report reveals level 1 information (known=%d)" % first.known)
	check(first.day - s.day == 3, "report arrives 3 days before the attack")

	# Wrong direction: nothing found, then the rumor 2 days before.
	var t := RunState.new()
	t.setup(data.balance, data.cards, data.enemies, 12)
	_give_lodge(t)
	var inv: Dictionary = t.invasions[0]
	var wrong: String = ["N", "E", "S", "W"].filter(func(d): return d != inv.dir)[0]
	t.day = inv.day - 13
	t.send_scouts(wrong, [t.scouts[0].id])
	for i in 11:
		t.advance_day()
	check(inv.known == 0, "rumor only when scouting the wrong direction (known=%d)" % inv.known)


## Plays whole terms with a simple bot to make sure nothing breaks and to print balance numbers.
func _give_lodge(s) -> void:
	s.facilities.append({"id": "scout_lodge", "level": 1})
	s._sync_scout_count()


## Builds facilities[index] (or a new one) and waits until it is done.
func _build(s, id: String, index: int = -1) -> String:
	s.gold = 1000000.0
	var err: String = s.start_facility(id, index)
	if err == "":
		_finish_build_job(s)
	return err


## Advances until the build job is done, fighting any battle that blocks the way.
func _finish_build_job(s) -> void:
	var guard := 0
	while not s.jobs.build.is_empty() and guard < 1000:
		guard += 1
		if not s.pending_battle.is_empty():
			s.troops.infantry = max(s.troops.infantry, 500)
			s.fight()
		s.pending_pack = []  # a card pack after a battle would block the days
		s.advance_day()


func test_facilities() -> void:
	print("facilities")
	var fac: Dictionary = data.balance.facilities
	check(fac.general.size() == 12, "12 general facilities")
	check(fac.special.size() == 4, "4 special facilities")
	for d in fac.general + fac.special:
		check(d.levels.size() == 3, "3 levels for " + d.id)

	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 21)
	check(s.facilities.size() == 2 and s.facility_level("housing") == 1 and s.facility_level("barracks") == 1,
		"start with housing Lv1 and barracks Lv1")
	check(s.residents == 200, "200 residents at the start (got %d)" % s.residents)
	check(s.troop_cap() == 20 + 4 + 10, "troop cap = base + year + barracks (got %d)" % s.troop_cap())
	check(s.scouts.is_empty() and s.lodge_level() == 0, "no scouts until a lodge is built")
	check(s.start_hire("archer") != "", "archers need a range")
	check(s.start_hire("cavalry") != "", "cavalry needs a stable")

	var tax: float = s.daily_tax()
	check(_build(s, "market") == "", "build a market")
	check(is_equal_approx(s.daily_tax(), tax * (1.15 / 1.05)), "market Lv1 adds 10% tax (on top of the treasurer's 5%)")
	check(_build(s, "market") != "", "a second market is refused")
	var market := s.facilities.find(s.facilities.filter(func(f): return f.id == "market")[0])
	check(_build(s, "market", market) == "" and s.facility_level("market") == 2, "upgrade the market to Lv2")
	check(_build(s, "scout_lodge") == "" and s.scouts.size() == 2, "a lodge brings 2 scouts")
	check(_build(s, "archery") == "" and s.facilities.size() == 5, "five slots used")
	check(s.start_hire("archer") == "", "archers can be hired with a range")
	check(_build(s, "armory").begins_with("건물 자리"), "no sixth building without an expansion")

	s.gold = 1000000.0
	check(s.start_expansion() == "", "expansion starts")
	_finish_build_job(s)
	check(s.expansions == 1 and s.slots() == 6, "an expansion adds a slot")
	check(s.residents == 250, "an expansion adds residents (got %d)" % s.residents)

	# Special facility: cards gated by level, upkeep each season.
	var holy: Dictionary = s.cards_by_id.holy_water
	s.hand = ["holy_water", "saints_blessing"]
	check(s.can_use("holy_water") != "", "fantasy card needs its facility")
	var used := s.inner_count()
	check(_build(s, "cathedral") == "", "build a cathedral")
	check(s.inner_count() == used and s.special_count() == 1, "a special facility has its own place: no building slot used")
	check(s.facility_check("mage_tower", -1, true).begins_with("특수 시설은"), "special facilities are not built on the outer wall")
	var cdef: Dictionary = s.facility_def("cathedral")
	check(is_equal_approx(s.facility_mod("def_pct"), float(cdef.levels[0].effect.def_pct)), "cathedral Lv1 gives its lasting effect (wall damage cut)")
	check(s.pool == data.balance.cards.default_pool, "building a special facility leaves the chosen pool as it was")
	check(s.can_use("holy_water") == "", "common holy card usable at cathedral Lv1")
	check(s.can_use("saints_blessing") != "", "hero holy card needs cathedral Lv2")
	check(_build(s, "mage_tower").begins_with("특수 시설은"), "only one special facility before 3 expansions")
	s.gold = 0.0
	s.day = (s.day / 90 + 1) * 90 - 1
	s.advance_day()
	check(s.special_unpaid.has("cathedral") and s.can_use("holy_water") != "", "unpaid upkeep locks the school's cards")
	check(is_equal_approx(s.facility_mod("def_pct"), 0.0), "unpaid upkeep pauses the special facility's effect")
	var mage := RunState.new()
	mage.setup(data.balance, data.cards, data.enemies, 1)
	var inv0: Dictionary = mage.invasions[0]
	var before: float = float(Battle.resolve(mage, inv0, {}).enemy_power)
	mage.facilities.append({"id": "mage_tower", "level": 3})
	var after: float = float(Battle.resolve(mage, inv0, {}).enemy_power)
	check(is_equal_approx(after, before * (1.0 - float(mage.facility_def("mage_tower").levels[2].effect.enemy_cut_pct))), "mage tower Lv3 cuts the enemy power")
	check(holy.facility == "cathedral", "holy water is a cathedral card")

	# Infirmary heals part of the losses.
	var t := RunState.new()
	t.setup(data.balance, data.cards, data.enemies, 22)
	_build(t, "infirmary")
	t.troops.infantry = 100
	t.pending_battle = t.invasions[0]
	var r: Dictionary = t.fight()
	var lost: int = r.losses.infantry
	var hurt := int(round(lost * 0.3))
	check(t.troops.infantry == 100 - lost and t.wounded_total() == hurt and hurt > 0, "infirmary Lv1: 30%% of the losses go to the infirmary (%d)" % hurt)
	check(t.troop_room() == t.troop_cap() - t.troop_total() - hurt, "the wounded keep their place under the troop cap")
	t.day += 9
	t._progress_wounded()
	check(t.wounded_total() == hurt, "the wounded are still away after 9 days")
	t.day += 1
	t._progress_wounded()
	check(t.wounded_total() == 0 and t.troops.infantry == 100 - lost + hurt, "the wounded come back after 10 days")


func test_wall_damage_curve() -> void:
	print("wall damage curve")
	check(is_equal_approx(Battle.soft_cap(0.5, 0.6, 0.5), 0.5), "below the soft cap nothing changes")
	check(is_equal_approx(Battle.soft_cap(1.0, 0.6, 0.5), 0.8), "above the soft cap the excess is halved")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 31)
	var early: Dictionary = s.invasions[0]
	var late: Dictionary = s.invasions[s.invasions.size() - 2]
	for inv in [early, late]:
		# Same 1:1 power ratio in any year: give exactly the enemy's power in infantry.
		var r0: Dictionary = Battle.resolve(s, inv, {})
		var per_unit: float = r0.my_power / max(1, s.troops.infantry)
		s.troops.infantry = int(round(r0.enemy_power / per_unit))
		var r: Dictionary = Battle.resolve(s, inv, {})
		inv["share"] = r.wall_damage / s.wall_max() * pow(r.ratio, float(s.balance.battle.wall_damage_exponent))
	check(absf(float(early.share) - float(late.share)) < 0.05 or "siege" in early.traits or "siege" in late.traits,
		"the same power ratio costs the same share of the wall early and late")


func test_wall_scar() -> void:
	print("lasting wall damage")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 41)
	var w: Dictionary = s.balance.wall_scar
	s.troops.infantry = 60
	s.pending_battle = s.invasions[0]
	var r: Dictionary = s.fight()
	check(not s.game_over, "the test battle is survived")
	check(is_equal_approx(s.wall_scar, r.wall_damage * float(w.share)), "a share of the damage lasts")
	check(is_equal_approx(s.wall_max(), s.wall_full() - s.wall_scar), "lasting damage lowers the max HP")
	s.gold = 100000.0
	s.day = s.invasions[1].day - 30  # a quiet stretch, so no battle adds new damage meanwhile
	s.start_repair()
	_finish_build_job(s)
	check(is_equal_approx(s.wall_hp, s.wall_max()) and s.wall_max() < s.wall_full(), "ordinary repair stops at the lowered max")
	check(s.start_major_repair() == "", "major repair starts")
	check(s.jobs.build.days_left == int(w.major_repair_days), "major repair takes its days")
	_finish_build_job(s)
	check(s.wall_scar == 0.0 and is_equal_approx(s.wall_hp, s.wall_full()), "major repair restores the full wall")
	s.wall_scar = s.wall_full() * 5.0
	check(s.wall_max() >= s.wall_full() * float(w.min_max_pct) - 0.001, "max HP never drops below the floor")


func test_fame() -> void:
	print("fame")
	var f: Dictionary = data.balance.fame
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 41)
	s.troops.infantry = 500
	s.pending_battle = s.invasions[0]
	var r: Dictionary = s.fight()
	check(float(r.wall_share) <= float(f.decisive_max_wall_share), "a huge army barely scratches the wall")
	check(int(s.fame_sources.get("decisive", 0)) == int(f.decisive), "a decisive win earns its fame")
	check(int(s.fame_sources.kill) == int(r.kills) * int(f.kill), "kills are counted by source")
	var total := 0
	for k in s.fame_sources:
		total += int(s.fame_sources[k])
	check(total == s.fame, "fame by source adds up to fame")

	var t := RunState.new()
	t.setup(data.balance, data.cards, data.enemies, 41)
	t.troops.infantry = 20
	t.pending_battle = t.invasions[0]
	var r2: Dictionary = t.fight()
	check(float(r2.wall_share) > float(f.decisive_max_wall_share) and not t.fame_sources.has("decisive"),
		"an even fight is no decisive win (share %.2f)" % float(r2.wall_share))


func test_festival() -> void:
	print("festival")
	var rules: Dictionary = data.balance.facilities.rules.festival
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 41)
	s.gold = 100000.0
	check(s.hold_festival() != "", "no festival without a plaza")
	s.facilities.append({"id": "plaza", "level": 1})
	var base_cost := s.festival_cost()
	check(is_equal_approx(base_cost, round(s.tax_days(float(rules.cost_tax_days)))), "festival costs its tax days")
	check(s.hold_festival() == "", "a festival is held")
	check(s.fame == int(rules.fame), "a festival gives its fame")
	s.day += int(data.balance.days_per_season)
	check(s.hold_festival() != "", "only one festival a year, even in a new season")
	s.day = s.days_per_year() * 2
	check(s.hold_festival() == "", "a new year allows the next festival")

	s.facilities[-1].level = 3
	s.field.append({"id": "festival_square", "enhanced": false})
	check(is_equal_approx(s.festival_cost(), round(s.tax_days(float(rules.cost_tax_days)) * (1.0 - float(rules.max_cost_cut)))),
		"plaza Lv3 and the card together are capped at the max cost cut")
	check(s.festival_fame() == int(rules.fame) + 20, "plaza Lv3 and the card each add fame")

	s.facilities.append({"id": "cathedral", "level": 1})
	s.field.append({"id": "pilgrims_road", "enhanced": false})
	var before: int = s.residents
	s.day = s.days_per_year() * 3
	check(s.hold_festival() == "", "festival with pilgrims")
	check(s.residents == before + 10, "pilgrims settle after a festival (%d -> %d)" % [before, s.residents])
	s._refresh_residents()
	check(s.residents == before + 10, "settled pilgrims stay when residents are recounted")


func _monster(s) -> Dictionary:
	for inv in s.invasions:
		if inv.faction == "monster" and not inv.fought and inv.event == "" and not "flying" in inv.traits and not "siege" in inv.traits:
			return inv
	return {}


func _invader(s) -> Dictionary:
	for inv in s.invasions:
		if inv.faction == "invader" and not inv.fought and inv.event == "" and not "flying" in inv.traits and not "siege" in inv.traits:
			return inv
	return {}


## Infantry for a power ratio of about `ratio` against inv (a moderate defeat breaks the outer wall
## without also breaking the inner one).
func _infantry_for(s, inv: Dictionary, ratio: float) -> int:
	var b: Dictionary = s.balance.battle
	var enemy: float = inv.count * float(b.enemy_unit_power) + (Battle.epic_power(s, int(inv.count)) if inv.epic != "" else 0.0) \
		+ (Battle.boss_power(s, inv) if inv.boss != "" else 0.0)
	return int(ceil(enemy * ratio / float(b.unit_power.infantry)))


func test_outer_wall() -> void:
	print("outer wall")
	var o: Dictionary = data.balance.facilities.rules.outer_wall
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 51)
	s.gold = 1000000.0
	check(s.outer_check().begins_with("외성은 마을을"), "no outer wall before 3 expansions")
	for i in 3:
		check(s.start_expansion() == "", "expansion %d" % (i + 1))
		_finish_build_job(s)
	check(s.outer_slots() == 0 and s.facility_check("market", -1, true).begins_with("외성 자리"), "no outer slots without an outer wall")
	var fame_before := s.fame
	var cost: float = s.outer_cost().cost
	check(is_equal_approx(cost, s.tax_days(float(o.cost_tax_days))), "the outer wall costs its tax days")
	check(s.start_outer() == "" and s.jobs.build.days_left == int(o.build_days), "the outer wall takes its build days")
	_finish_build_job(s)
	check(s.outer_state == "standing" and is_equal_approx(s.outer_hp, s.outer_max()), "the outer wall stands at full HP")
	check(is_equal_approx(s.outer_max(), 1000.0 * float(o.max_hp_pct)), "outer max HP is a share of the wall's base HP")
	check(s.fame == fame_before + int(o.fame_build), "building the outer wall gives fame")
	check(s.outer_check() != "", "only one outer wall")
	check(s.outer_slots() == 0, "outer slots come with the 4th expansion")
	check(s.start_expansion() == "", "4th expansion")
	_finish_build_job(s)
	check(s.outer_slots() == 4 and s.slots() == 8, "the 4th expansion opens 4 outer slots, the inner stays at 8")
	s.gold = 1000000.0
	check(s.start_facility("market", -1, true) == "", "a market behind the outer wall")
	_finish_build_job(s)
	check(s.facilities[-1].outer and s.outer_count() == 1, "the market sits in an outer slot")
	var tax_with_market := s.daily_tax()

	# A battle hits the outer wall first.
	var inv := _monster(s)
	s.pending_battle = inv
	s.troops.infantry = 60
	var wall_before := s.wall_hp
	var r: Dictionary = s.fight()
	check(is_equal_approx(s.wall_hp, wall_before) and s.outer_hp < s.outer_max(), "the outer wall takes the battle's damage")
	check(is_equal_approx(s.outer_max() - s.outer_hp, float(r.wall_share) * float(o.damage_mult) * s.outer_max()),
		"outer damage = damage share x outer damage multiplier x outer max HP")
	s.pending_pack = []

	# Repair mends both walls.
	s.gold = 1000000.0
	check(s.start_repair() == "", "repair starts with only the outer wall hurt")
	_finish_build_job(s)
	check(is_equal_approx(s.outer_hp, s.outer_max()), "repair restores the outer wall")

	# A monster attack breaks the outer wall.
	s.outer_hp = 1.0
	inv = _monster(s)
	s.troops = {"infantry": _infantry_for(s, inv, 0.8), "archer": 0, "cavalry": 0}
	s.pending_battle = inv
	var residents_before := s.residents
	r = s.fight()
	s.pending_pack = []
	check(s.outer_state == "fallen" and s.outer_hp == 0.0, "the outer wall falls")
	check(int(s.stats.get("outer_falls", 0)) == 1, "the fall is counted")
	check(s.wall_hp < wall_before and s.wall_hp > 0.0, "part of the rest of the damage reaches the inner wall")
	check(is_equal_approx(wall_before - s.wall_hp, r.wall_damage), "the inner wall takes the spilled damage")
	check(s.facilities[-1].damaged and s.facility_level("market") == 0, "the outer market is damaged and stops working")
	check(s.outer_refugees > 0 and s.residents < residents_before, "monsters drive residents away")
	check(s.daily_tax() < tax_with_market, "less tax after the fall")
	check(s.facility_repair_check(s.facilities.size() - 1).begins_with("외성을 먼저"), "outer facilities wait for the rebuild")
	check(s.facility_check("market", -1, true).begins_with("외성 자리"), "no building behind a fallen outer wall")
	var rebuild: Dictionary = s.outer_cost()
	check(rebuild.rebuild and rebuild.days == int(o.rebuild_days), "rebuilding takes its days")
	check(is_equal_approx(float(rebuild.cost), round(s.outer_fall_tax * float(o.rebuild_cost_tax_days))), "rebuild cost uses the tax before the fall")
	s.gold = 1000000.0
	fame_before = s.fame
	check(s.start_outer() == "", "rebuild starts")
	_finish_build_job(s)
	check(s.outer_state == "standing" and s.outer_refugees == 0, "rebuilt; the refugees come back")
	check(s.fame == fame_before + int(o.fame_rebuild), "rebuilding on our own gives fame")
	check(s.facility_repair_check(s.facilities.size() - 1) == "", "the market can be repaired now")
	s.start_facility_repair(s.facilities.size() - 1)
	_finish_build_job(s)
	check(not s.facilities[-1].damaged and s.facility_level("market") == 1, "the market works again")

	# Invaders plunder instead.
	s.outer_hp = 1.0
	s.gold = 1000.0
	inv = _invader(s)
	s.troops = {"infantry": _infantry_for(s, inv, 0.8), "archer": 0, "cavalry": 0}
	s.pending_battle = inv
	s.wall_hp = s.wall_max()
	s.fight()
	s.pending_pack = []
	check(s.outer_state == "fallen" and s.outer_refugees == 0, "invaders take the outer wall without refugees")
	check(s.gold < 1000.0 * (1.0 - float(o.invader_plunder)) + float(inv.count) * 2.0 + 1.0, "invaders plunder the treasury")

	# Ten unbroken years: fame and the hero unlock.
	var t := RunState.new()
	t.setup(data.balance, data.cards, data.enemies, 52)
	t.expansions = 3
	t.gold = 1000000.0
	t.start_outer()
	_finish_build_job(t)
	check(not "outer_wall_safe_10" in Unlocks.met(t), "not yet ten years")
	fame_before = t.fame
	t.day = t.outer_safe_since + 10 * t.days_per_year() - 1
	t.advance_day()
	check(t.fame >= fame_before + int(o.fame_safe), "ten years without a fall gives fame")
	check("outer_wall_safe_10" in Unlocks.met(t), "ten unbroken years meet the hero condition")
	t.victory = true
	t.difficulty = "hard"
	check("hard_clear_outer_safe" in Unlocks.met(t), "a hard clear with the outer wall never taken")
	t.stats.outer_falls = 1
	check(not "hard_clear_outer_safe" in Unlocks.met(t), "a fall breaks the legend condition")
	check("outer_wall_safe_10" in Unlocks.met(t), "the best stretch still counts for the hero condition")

	# Cards and masonry.
	var u := RunState.new()
	u.setup(data.balance, data.cards, data.enemies, 53)
	u.expansions = 3
	u.gold = 1000000.0
	u.start_outer()
	_finish_build_job(u)
	var plain_max := u.outer_max()
	u.field.append({"id": "iron_wall", "enhanced": false})
	check(is_equal_approx(u.outer_max(), plain_max * 1.4), "철벽 adds 40% outer max HP")
	u.field.append({"id": "unyielding_fortress", "enhanced": false})
	u.outer_hp = 1.0
	u.pending_battle = _monster(u)
	u.troops = {"infantry": _infantry_for(u, u.pending_battle, 0.8), "archer": 0, "cavalry": 0}
	u.fight()
	u.pending_pack = []
	check(u.outer_state == "standing" and is_equal_approx(u.outer_hp, u.outer_max() * float(o.hold_hp_pct)), "불굴의 요새 holds the wall at 50%")
	u.outer_hp = 1.0
	u.pending_battle = _monster(u)
	u.troops = {"infantry": _infantry_for(u, u.pending_battle, 0.8), "archer": 0, "cavalry": 0}
	u.wall_hp = u.wall_max()
	u.fight()
	u.pending_pack = []
	check(u.outer_state == "fallen", "불굴의 요새 holds only once a run")
	u.facilities.append({"id": "masonry", "level": 3})
	check(u.outer_cost().days == int(o.rebuild_days) - 5, "masonry Lv3 rebuilds in 15 days")

	# Difficulty: the outer wall can fall on every difficulty; easy takes less damage, hard more.
	var easy := RunState.new()
	easy.setup(data.balance, data.cards, data.enemies, 54, [], "easy")
	check(float(easy.outer_rules().damage_mult) < float(o.damage_mult), "easy: the outer wall takes less damage")
	easy.expansions = 3
	easy.gold = 1000000.0
	easy.start_outer()
	_finish_build_job(easy)
	easy.outer_hp = 1.0
	var e_inv := _monster(easy)
	easy.troops = {"infantry": _infantry_for(easy, e_inv, 0.8), "archer": 0, "cavalry": 0}
	easy.pending_battle = e_inv
	var e_wall := easy.wall_hp
	easy.fight()
	check(easy.outer_state == "fallen" and int(easy.stats.get("outer_falls", 0)) == 1, "easy: the outer wall can still fall")
	check(easy.wall_hp < e_wall, "easy: the overflow hurts the inner wall")
	var hard := RunState.new()
	hard.setup(data.balance, data.cards, data.enemies, 55, [], "hard")
	# Hard's enemies are stronger, so a slightly lower multiplier still makes the outer wall fall more often (30% against 20%).
	check(is_equal_approx(float(hard.outer_rules().damage_mult), 1.4) and is_equal_approx(float(o.damage_mult), 1.45), "hard: its own outer wall multiplier (1.4, normal 1.45)")

	# Unpaid upkeep wears the wall down.
	u.gold = 1000000.0
	u.start_outer()
	_finish_build_job(u)
	u.gold = 0.0
	u.day = (u.day / 90 + 1) * 90 - 1
	var hp := u.outer_hp
	u.advance_day()
	check(u.outer_hp < hp, "unpaid outer upkeep costs outer HP")


## A run whose outer wall has just fallen to monsters, with a scout lodge (2 scouts).
func _fallen_run(seed_value: int) -> RunState:
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, seed_value)
	s.expansions = 3
	_build(s, "scout_lodge")
	s.gold = 1000000.0
	s.start_outer()
	_finish_build_job(s)
	s.outer_hp = 1.0
	var inv := _monster(s)
	s.troops = {"infantry": _infantry_for(s, inv, 0.8), "archer": 0, "cavalry": 0}
	s.wall_hp = s.wall_max()
	s.pending_battle = inv
	s.fight()
	s.pending_pack = []
	return s


func test_support() -> void:
	print("support from the rear")
	var r: Dictionary = data.balance.support
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 61)
	check(s.support_check(false).begins_with("후방 지원은 외성이"), "no support before the outer wall falls")

	# The table: about 87 days of tax on average with no bonus, as the design says.
	var total := 0.0
	var lost := 0
	for i in 20000:
		var res: Dictionary = s._support_result(0)
		total += float(res.row.tax_days)
		if res.row.get("scout", "") == "lost":
			lost += 1
	check(abs(total / 20000.0 - 87.0) < 6.0, "average support about 87 tax days (got %.1f)" % (total / 20000.0))
	check(abs(lost / 20000.0 - 0.058) < 0.01, "about 5.8%% of scouts do not return (got %.3f)" % (lost / 20000.0))
	check(s._support_result(1000).row.tax_days == 360, "a high total gives a year of tax")
	check(s._support_result(-1000).row.get("scout", "") == "lost", "below the range is a failure")

	s = _fallen_run(62)
	check(s.outer_state == "fallen" and s.scouts.size() == 2, "outer wall fallen, 2 scouts at hand")
	check(s.support_roll_bonus() == -int(r.fall_penalty), "each fall takes %d off the roll" % int(r.fall_penalty))
	s.field.append({"id": "diplomatic_envoy", "enhanced": false})
	check(s.support_roll_bonus() == -int(r.fall_penalty) + 15, "외교 사절 adds 15")
	check(s.request_support() == "", "a scout goes to the rear")
	check(s.idle_scouts().size() == 1 and s.support_left() == 2, "the scout is away; 2 requests left")
	var trip: Dictionary = s.support_trips[0]
	var gold_before := s.gold
	var gained := 0.0
	for i in int(r.trip_days):
		gained += s.daily_tax() - s.daily_upkeep()
		s.advance_day()
	check(s.support_trips.size() <= 1 and not s.support_trips.has(trip) or trip.phase == "injured", "the trip ends after its days")
	check(s.gold >= gold_before + gained - 1.0, "support never takes gold")

	# Rows: a lost scout and an injured one.
	var t := _fallen_run(63)
	t.request_support()
	var tr: Dictionary = t.support_trips[0]
	t._apply_support({"roll": -95, "value": -95, "row": r.rows[0]}, tr)
	check(t.scouts.size() == 1 and t.support_trips.is_empty(), "a failed request loses the scout")
	t.request_support()
	tr = t.support_trips[0]
	var g := t.gold
	t._apply_support({"roll": -60, "value": -60, "row": r.rows[1]}, tr)
	check(is_equal_approx(t.gold - g, round(t.outer_fall_tax * 5.0)), "a poor result pays 5 days of the tax before the fall")
	check(tr.phase == "injured" and t.idle_scouts().is_empty(), "the injured scout rests")
	t.advance_day()
	t.advance_day()
	check(t.idle_scouts().size() == 1, "the injured scout is back after 2 days")
	check(t.request_support() == "", "third request")
	check(t.support_left() == 0 and t.support_check(false).begins_with("지원 요청은 한 판에"), "three requests a run")
	t.stats.support_received = 3
	check("support_success_5" in Unlocks.met(t), "three supports received meet the hero condition")

	# Rebuild fame only without support; 자급자족 blocks requests; 후방 총동원령 needs no scout.
	var u := _fallen_run(64)
	u.field.append({"id": "self_reliance", "enhanced": false})
	check(u.support_check().begins_with("자급자족"), "자급자족 blocks support")
	u.field.clear()
	u.hand = ["rear_mobilization"]
	var before := u.gold
	check(u.use_card("rear_mobilization") == "", "후방 총동원령 is used")
	check(int(u.stats.support_requests) == 1 and u.idle_scouts().size() == 2, "it counts as a request without a scout")
	check(u.gold >= before, "it pays out at once")
	var fame := u.fame
	u.gold = 1000000.0
	u.start_outer()
	_finish_build_job(u)
	check(u.fame == fame, "no self-rebuild fame after asking for support")
	u.victory = true
	u.difficulty = "hard"
	check(not "hard_clear_no_support" in Unlocks.met(u), "asking for support breaks 자급자족's condition")
	u.stats.support_requests = 0
	check("hard_clear_no_support" in Unlocks.met(u), "a hard clear after a fall, never asking, meets it")


## A plain invasion from year 16 or later turned into a clash with sides of the given sizes.
func _make_clash(s, monsters: int, invaders: int) -> Dictionary:
	var inv := {}
	for i in s.invasions:
		if i.event == "" and i.boss == "" and int(i.year) >= 16 and i.faction == "monster":
			inv = i
			break
	inv.event = "clash"
	inv.clash_day = int(inv.day) - int(s.double_rules().lead_days)
	inv.sides = [
		{"faction": "monster", "count": monsters, "units": inv.units.duplicate(), "epic": "", "traits": inv.traits.duplicate()},
		{"faction": "invader", "count": invaders, "units": ["conscript"], "epic": "", "traits": []},
	]
	return inv


func _clash_run(seed_value: int, monsters: int, invaders: int) -> Array:
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, seed_value)
	s.balance.peace_events.chance = 0.0  # no plague or revolt taking soldiers on the way
	var inv := _make_clash(s, monsters, invaders)
	# Skip the battles before it.
	for i in s.invasions:
		if int(i.day) < int(inv.day):
			i.fought = true
	s.gold = 1000000.0
	return [s, inv]


func _advance_to(s, d: int) -> void:
	while s.day < d:
		if not s.pending_pack.is_empty():
			s.choose_pack_card(s.pending_pack[0])
		if not s.pending_peace.is_empty():
			s.choose_peace(s.pending_peace.options.size() - 1)
		while s.hand.size() > int(s.balance.cards.hand_max):
			s.sell_card(s.hand[0])
		if not s.pending_battle.is_empty():
			return
		s.advance_day()


func test_clash() -> void:
	print("clash and pincer")
	var de: Dictionary = data.balance.double_events
	# The schedule: from year 16, never a boss, two factions; a clash fights lead_days before the attack.
	var clashes := 0
	var pincers := 0
	var runs := 40
	for seed_value in runs:
		var s := RunState.new()
		s.setup(data.balance, data.cards, data.enemies, 900 + seed_value)
		for inv in s.invasions:
			if inv.event == "":
				continue
			check(int(inv.year) >= int(de.from_year) and inv.boss == "", "double events from year 16, never with a boss")
			if inv.event == "clash":
				clashes += 1
				check(inv.sides[0].faction != inv.sides[1].faction, "a clash is monsters against invaders")
				check(int(inv.clash_day) == int(inv.day) - int(de.lead_days), "the clash is %d days before the attack" % int(de.lead_days))
			else:
				pincers += 1
				check(inv.pincer.faction != inv.faction and inv.pincer.dir != inv.dir, "a pincer comes from another direction")
	var per_run := float(clashes + pincers) / runs
	print("  double events per run %.2f (clash %d, pincer %d)" % [per_run, clashes, pincers])
	check(per_run > 0.8 and per_run < 3.5, "double events are rare: about 2 a run")
	check(clashes > pincers, "clashes are more common than pincers")

	# The stronger side wins and attacks with what is left: 100 vs 50 monsters win with 70.
	var r := _clash_run(31, 100, 50)
	var s: RunState = r[0]
	var inv: Dictionary = r[1]
	inv.known = 3
	check(s.describe_invasion(inv).contains("예상 승자 몬스터"), "scout Lv3 shows the likely winner")
	inv.known = 1
	check(s.describe_invasion(inv).begins_with("충돌"), "scout Lv1 shows a clash")
	_advance_to(s, int(inv.clash_day))
	check(inv.clash_done and inv.faction == "monster" and int(inv.count) == 70 and not inv.fought, "monsters win the clash and come with 70")
	_advance_to(s, int(inv.day))
	check(s.pending_battle == inv, "the winner attacks on the day")

	# Within 10%, both sides fall back and the attack is off.
	r = _clash_run(32, 100, 95)
	s = r[0]
	inv = r[1]
	_advance_to(s, int(inv.day))
	check(inv.fought and inv.get("clash_draw", false) and s.pending_battle.is_empty(), "a close clash ends in a draw: no attack")
	check(int(s.stats.get("clash_flawless", 0)) == 0, "a draw without our cavalry is not flawless")

	# Cavalry: none to send, not scouted, then intervene widens the draw to 20% and doubles the loot.
	r = _clash_run(33, 100, 85)
	s = r[0]
	inv = r[1]
	s.troops.cavalry = 0
	_advance_to(s, int(inv.clash_day) - 4)
	check(s.cavalry_check("intervene") != "", "an unscouted clash: no cavalry")
	inv.known = 1
	check(s.cavalry_check("intervene") == "보낼 기병이 없습니다.", "no cavalry to send")
	s.troops.cavalry = 20
	var gold0 := s.gold
	var fame0 := s.fame
	check(s.send_cavalry("intervene") == "", "cavalry sent to the fight")
	check(s.troops.cavalry == 0 and s.troop_total() >= 20 and s.cavalry_check("salvage") != "", "the cavalry leave the castle (still paid)")
	_advance_to(s, int(inv.clash_day))
	check(inv.get("clash_draw", false) and inv.fought, "our cavalry turns 100 vs 85 into a draw")
	check(int(s.unlock_stats().get("clash_flawless", 0)) == 1, "a draw with our cavalry in it counts as flawless")
	check(s.gold > gold0 and s.fame - fame0 == int(de.fame), "loot: gold and fame +%d" % int(de.fame))
	check(int(s.cavalry_away.count) >= 12 and int(s.cavalry_away.count) <= 16, "intervening loses 20-40%% of the cavalry (%d left)" % int(s.cavalry_away.count))
	check(float(s.loot_mods.get("enemy_dmg", 0.0)) == float(de.catapult_enemy_dmg) and s.battle_mods.is_empty(), "invaders lost: a captured catapult for the next battle (not counted as a card)")
	check(is_equal_approx(float(s._next_battle_mods().get("enemy_dmg", 0.0)), float(de.catapult_enemy_dmg)), "the catapult joins the next battle's effects")
	var back := int(s.cavalry_away.back)
	_advance_to(s, back)
	check(s.cavalry_away.is_empty() and s.troops.cavalry >= 12, "the cavalry come home")

	# Too late to join the fight, but in time to salvage; the winner then attacks while they are away.
	r = _clash_run(34, 50, 100)
	s = r[0]
	inv = r[1]
	inv.known = 2
	s.troops.cavalry = 10
	s.facilities.append({"id": "alchemy", "level": 1})
	_advance_to(s, int(inv.clash_day) - 1)
	check(s.cavalry_check("intervene") != "" and s.cavalry_check("salvage") == "", "too late to intervene, salvage is fine")
	s.send_cavalry("salvage")
	_advance_to(s, int(inv.clash_day) + int(de.cavalry_out_days) - 1)
	check(s.cavalry_away.looted and "firebomb" in s.hand, "salvage loot after the fight: monster parts make a potion card with an alchemy workshop")
	check(int(s.cavalry_away.count) >= 9, "salvage loses 5-10%% of the cavalry")
	_advance_to(s, int(inv.day))
	check(s.pending_battle == inv and s.troops.cavalry == 0, "the winner arrives before the cavalry are back")

	# Pincer: scouted side by side, fought as one battle with both forces; 몬스터 미끼 turns it into a clash.
	var p := RunState.new()
	p.setup(data.balance, data.cards, data.enemies, 35)
	var pin := _make_clash(p, 40, 30)
	pin.erase("sides")
	pin.erase("clash_day")
	pin.event = "pincer"
	pin.count = 40
	var other_dir: String = ["N", "E", "S", "W"].filter(func(d): return d != pin.dir)[0]
	pin.pincer = {"faction": "invader", "count": 30, "units": ["conscript"], "epic": "", "traits": [], "dir": other_dir, "known": -1}
	for i in p.invasions:
		if int(i.day) < int(pin.day):
			i.fought = true
	_give_lodge(p)
	p.gold = 1000000.0
	_advance_to(p, int(pin.day) - 13)
	p.send_scouts(other_dir, [p.scouts[0].id])
	_advance_to(p, int(pin.day) - 3)
	check(p.scouts.size() < 2 or int(pin.pincer.known) == 1, "a scout in the other direction finds the second force")
	check(p.known_threats().has(pin), "the second force shows as a threat")
	var view: Dictionary = p._battle_view(pin)
	check(int(view.count) == 70, "the pincer battle has both forces (70)")
	p.hand.append("monster_bait")
	if int(pin.pincer.known) >= 1:
		check(p.can_use("monster_bait") == "", "몬스터 미끼 works on a scouted pincer")
		p.use_card("monster_bait")
		check(pin.event == "clash" and int(pin.clash_day) == p.day + 1 and pin.sides.size() == 2, "몬스터 미끼 turns the pincer into a clash")
	var q := RunState.new()
	q.setup(data.balance, data.cards, data.enemies, 36)
	q.hand.append("monster_bait")
	check(q.can_use("monster_bait") != "", "몬스터 미끼 needs a scouted pincer")
	var q_inv := _make_clash(q, 40, 30)
	q_inv.erase("sides")
	q_inv.event = "pincer"
	q_inv.pincer = {"faction": "invader", "count": 30, "units": ["conscript"], "epic": "", "traits": [], "dir": other_dir if other_dir != q_inv.dir else "N", "known": -1}
	for i in q.invasions:
		if int(i.day) < int(q_inv.day):
			i.fought = true
	_advance_to(q, int(q_inv.day) - 1)
	q.gold = 1000000.0
	q.troops.infantry = _infantry_for(q, q._battle_view(q_inv), 3.0)
	_advance_to(q, int(q_inv.day))
	check(q.pending_battle == q_inv, "the pincer attacks")
	q.fight()
	check(int(q.stats.get("pincer_wins", 0)) == 1, "a pincer win is counted")


func test_staff() -> void:
	print("staff")
	var r: Dictionary = data.balance.staff
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 61)
	check(s.staff.size() == 4 and s.staff.all(func(m): return m.state == "ok" and int(m.level) == 1), "the four basic advisors start at level 1")
	check(is_equal_approx(s.staff_mod("tax_pct"), 0.05) and is_equal_approx(s.staff_mod("atk_pct"), 0.05), "treasurer +5% tax, knight +5% attack")
	var tax_with := s.daily_tax()
	var treasurer := s.staff_member("treasurer")
	treasurer.state = "dead"
	check(s.daily_tax() < tax_with, "without the treasurer the tax drops")
	check(s.dead_staff() == "treasurer" and s.appoint_check("treasurer") != "" or s.gold >= s.successor_cost(), "appointing costs gold")
	s.gold = 100000.0
	var gold0 := s.gold
	check(s.appoint_successor("treasurer") == "" and s.gold < gold0 and treasurer.state == "appointing", "a successor is on the way")
	for i in int(r.successor_days):
		s.advance_day()
	check(treasurer.state == "ok" and treasurer.rookie and is_equal_approx(s.staff_mod("tax_pct"), 0.025), "the successor works at half strength")

	# Experience: every 5 battles survived, up to level 3 (x1.5, x2); a rookie is full strength from level 2.
	for i in int(r.battles_per_level):
		s._staff_after_battle(0.0, false)
	check(int(treasurer.level) == 2 and not treasurer.rookie and is_equal_approx(s.staff_mod("tax_pct"), 0.075), "level 2: x1.5, no longer a rookie")
	for i in int(r.battles_per_level) * 3:
		s._staff_after_battle(0.0, false)
	check(int(s.staff_member("knight").level) == 3 and is_equal_approx(s.staff_mod("atk_pct"), 0.10), "level 3 at most: x2")

	# Deaths: none under 30% wall damage, 5% and 15% above; 40% when the outer wall falls; engineer twice as likely then.
	var t := RunState.new()
	t.setup(data.balance, data.cards, data.enemies, 62)
	var deaths := 0
	for i in 400:
		t._staff_after_battle(0.2, false)
	check(int(t.stats.get("staff_deaths", 0)) == 0, "no deaths under 30% wall damage")
	var counts := {"mid": 0, "high": 0, "outer": 0}
	var engineer := 0
	var others := 0
	for i in 2000:
		for key in counts:
			var u := RunState.new()
			u.setup(data.balance, data.cards, data.enemies, 5000 + i)
			u._staff_after_battle({"mid": 0.45, "high": 0.8, "outer": 0.2}[key], key == "outer")
			if int(u.stats.get("staff_deaths", 0)) > 0:
				counts[key] += 1
				if key == "outer":
					if u.staff_member("engineer").state == "dead":
						engineer += 1
					elif u.staff_member("knight").state == "dead":
						others += 1
	print("  death rolls in 2000 battles: 30-60%% %d, 60%%+ %d, outer fall %d (engineer %d, knight %d)" % [counts.mid, counts.high, counts.outer, engineer, others])
	check(counts.mid > 60 and counts.mid < 150, "about 5% at 30-60% wall damage")
	check(counts.high > 220 and counts.high < 380, "about 15% at 60%+ wall damage")
	check(counts.outer > 700 and counts.outer < 900, "about 40% when the outer wall falls")
	check(engineer > others * 1.5, "the engineer is twice as likely to die when the outer wall falls")
	var dead_one := RunState.new()
	dead_one.setup(data.balance, data.cards, data.enemies, 63)
	var fame0 := dead_one.fame
	dead_one._staff_casualty(false)
	check(dead_one.staff.filter(func(m): return m.state == "dead").size() == 1 and dead_one.fame - fame0 == int(r.funeral_fame), "a death brings a funeral: fame +%d" % int(r.funeral_fame))

	# Special advisors join with their facility; the high priest turns deaths into injuries; infirmary Lv3 halves them.
	var p := RunState.new()
	p.setup(data.balance, data.cards, data.enemies, 64)
	p._finish_facility({"id": "cathedral", "index": -1, "level": 1})
	check(not p.staff_member("high_priest").is_empty(), "the high priest joins when the cathedral is built")
	p.facilities.append({"id": "infirmary", "level": 3})
	check(p.staff_heal_days() == int(r.injury_days) - 5 - 2, "infirmary Lv3 with the cathedral: %d days" % p.staff_heal_days())
	var injured := 0
	for i in 200:
		for m in p.staff:
			m.state = "ok"
		p._staff_casualty(false)
		if p.staff.any(func(m): return m.state == "injured"):
			injured += 1
			var hurt: Dictionary = p.staff.filter(func(m): return m.state == "injured")[0]
			check(int(hurt.timer) == int(r.injury_days), "an injury starts at %d days" % int(r.injury_days))
	check(injured > 70 and injured < 130, "the high priest saves about half (%d/200)" % injured)
	var a := RunState.new()
	a.setup(data.balance, data.cards, data.enemies, 65)
	a.hand = ["iron_wall"]
	var base_price := a.sell_price("iron_wall")
	a._join_special("alchemy")
	check(a.sell_price("iron_wall") > base_price, "the alchemist raises card prices")

	# Advice: only from advisors who are alive, at most 3 lines.
	var b := RunState.new()
	b.setup(data.balance, data.cards, data.enemies, 66)
	var inv: Dictionary = b.invasions[0]
	check(b.advice(inv, true).size() == 1 and String(b.advice(inv, true)[0]).contains("정체를 모르니"), "no scouting: the chief cannot advise")
	inv.known = 3
	inv.traits = ["flying", "siege", "swarm"]
	b.troops = {"infantry": 30, "archer": 0, "cavalry": 0}
	var lines: Array = b.advice(inv, true)
	check(lines.size() == 3 and String(lines[0]).contains("기사단장"), "flying with no archers: the knight warns first")
	b.staff_member("knight").state = "dead"
	lines = b.advice(inv, true)
	check(lines.all(func(l): return not String(l).contains("기사단장")), "a dead knight gives no advice")
	check(b._defeat_line({"event": "pincer"}).contains("양쪽"), "a pincer defeat has its own line")
	b.staff_member("engineer").state = "dead"
	check(b._defeat_line().contains("기사단장도"), "losing many advisors has its own defeat line")


func test_bard() -> void:
	print("bard")
	var b: Dictionary = data.balance.bard
	# Year types follow the schedule: 2+ invasions war, 1 normal, 0 normal or abundant.
	var abundant := 0
	var empty := 0
	for seed_value in 20:
		var s := RunState.new()
		s.setup(data.balance, data.cards, data.enemies, 700 + seed_value)
		for y in range(1, 31):
			var n: int = s._year_invasions(y).size()
			var t: String = s.year_types[y]
			check((n >= 2) == (t == "war") and (t != "abundant" or n == 0), "year type follows the invasions (year %d: %d, %s)" % [y, n, t])
			if n == 0:
				empty += 1
				if t == "abundant":
					abundant += 1
	print("  abundant years %d of %d empty years" % [abundant, empty])
	check(float(abundant) / empty > 0.2 and float(abundant) / empty < 0.5, "about 35% of quiet years are abundant")

	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 71)
	check(not s.bard.is_empty() and int(s.bard.year) == 1 and s.bard.lines.size() >= 1, "the bard sings on the first spring")
	check(is_equal_approx(s.bard_accuracy(), 0.7), "no mess hall: 70%")
	s.facilities.append({"id": "mess_hall", "level": 2})
	check(is_equal_approx(s.bard_accuracy(), 0.85), "mess hall Lv2: 85%")
	s.facilities[-1].level = 3
	s.field.append({"id": "regular_tavern", "enhanced": false})
	check(is_equal_approx(s.bard_accuracy(), 0.95), "mess hall Lv3 + 단골 주점: capped at 95%")
	s.field.clear()
	s.facilities.pop_back()

	# Wrong songs are one step off: an "abundant" song is never a war year.
	var wrong := {"war": {}, "normal": {}, "abundant": {}}
	for i in 3000:
		for truth in wrong:
			var said: String = s._sing(1, truth)
			wrong[truth][said] = int(wrong[truth].get(said, 0)) + 1
	check(not wrong.war.has("abundant") and not wrong.abundant.has("war"), "abundant is never sung for a war year (or war for an abundant one)")
	var right: float = float(wrong.normal.get("normal", 0)) / 3000.0
	check(right > 0.66 and right < 0.74, "70%% right at mess hall Lv0 (%.2f)" % right)

	# Extra songs: spring only, song 2 before 3, the price falls with fame; 전설의 음유시인 makes them free.
	s.gold = 100000.0
	var c2 := s.song_cost(2)
	check(c2 == s.tax_days(float(b.song_tax_days["2"])) and s.song_cost(3) == s.tax_days(float(b.song_tax_days["3"])), "songs cost 5 and 10 days of tax")
	check(s.song_check(3) != "", "the third song needs the second")
	var gold0 := s.gold
	check(s.buy_song(2) == "" and s.gold == gold0 - c2 and s.bard.lines.size() >= 2, "the second song tells who invades")
	check(s.buy_song(2) != "", "once a year")
	check(s.buy_song(3) == "", "the third song tells when")
	s.fame = 1000
	check(s.song_cost(2) == 0.0 and s.song_cost(3) > 0.0, "fame 1,000: the second song is free")
	s.fame = 2500
	check(s.song_cost(3) == 0.0, "fame 2,500: both are free")
	s.fame = 0
	s.field.append({"id": "legendary_bard", "enhanced": false})
	check(s.song_cost(2) == 0.0 and s.song_cost(3) == 0.0, "전설의 음유시인: all songs free")
	s.field.clear()
	for i in int(s.balance.days_per_season):
		s.day += 1
	check(s.song_check(2) != "", "the bard leaves after spring")

	# Truths: who and when come from the year's invasions; the next spring brings a new song.
	var t := RunState.new()
	t.setup(data.balance, data.cards, data.enemies, 72)
	var y_inv := 0
	for y in range(1, 31):
		if t._year_invasions(y).size() >= 1:
			y_inv = y
			break
	check(t._song_truth(2, y_inv) in ["monster", "invader", "both"] and t._song_truth(3, y_inv) in ["first", "second", "both"], "songs 2 and 3 come from the schedule")
	var quiet := 0
	for y in range(1, 31):
		if t._year_invasions(y).is_empty():
			quiet = y
			break
	if quiet > 0:
		check(t._song_truth(2, quiet) == "none" and t._song_truth(3, quiet) == "none", "a quiet year: no invasion to sing of")
	var boss_year := 15
	var u := RunState.new()
	u.setup(data.balance, data.cards, data.enemies, 73)
	u.gold = 10000000.0
	u.day = (boss_year - 1) * u.days_per_year() - 1
	for inv in u.invasions:
		inv.fought = true
	u.advance_day()
	check(int(u.bard.year) == boss_year and u.bard.lines.any(func(l): return int(l.song) == 0), "a boss year brings the special song")
	if u.year_types.values().has("abundant"):
		for y in u.year_types:
			if u.year_types[y] == "abundant":
				u.day = (int(y) - 1) * u.days_per_year() + 5
				var with_bonus := u.daily_tax()
				u.year_types[y] = "normal"
				check(is_equal_approx(with_bonus, u.daily_tax() * (1.0 + u.mod("tax_pct") + float(b.abundant_tax_pct)) / (1.0 + u.mod("tax_pct"))), "an abundant year: tax +8%")
				break


func _report_inv(traits: Array, known: int) -> Dictionary:
	return {"id": -1, "day": 0, "year": 1, "dir": "north", "faction": "monster", "count": 10, "units": [], "epic": "", "boss": "",
		"traits": traits, "known": known, "fought": true, "event": ""}


func _report_r(share: float, ratio: float) -> Dictionary:
	return {"wall_share": share, "ratio": ratio, "losses": {"infantry": 1, "archer": 0, "cavalry": 0}, "wall_damage": 0.0, "kills": 10}


func _has_line(lines: Array, text: String) -> bool:
	return lines.any(func(l): return text in str(l))


func test_battle_report() -> void:
	print("battle report")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 71)
	for inv in s.invasions:
		inv.known = -1  # nothing scouted ahead unless a test says so
	s.troops = {"infantry": 30, "archer": 0, "cavalry": 0}

	# The result comes first; at most 3 lines.
	var a := s.battle_report(_report_inv([], 2), _report_r(0.2, 2.0), {}, false, false)
	check(str(a[0]).begins_with("완승입니다") and "20%" in str(a[0]), "a decisive win is reported with its wall damage")
	check(str(s.battle_report(_report_inv([], 2), _report_r(0.4, 1.2), {}, false, false)[0]).begins_with("이겼습니다"), "an ordinary win")
	check(str(s.battle_report(_report_inv([], 2), _report_r(0.6, 0.8), {}, false, false)[0]).begins_with("고전 끝에"), "a hard-won battle")
	check(s.battle_report(_report_inv(["flying", "siege"], 0), _report_r(0.6, 0.5), {"wall_share": 0.3}, false, false).size() <= 3, "at most 3 lines")

	# Why it hurt: the matchup that cost the most power, from the advisor who knows it.
	var fly := s.battle_report(_report_inv(["flying"], 2), _report_r(0.4, 1.0), {}, false, false)
	check(_has_line(fly, "하늘을 나는"), "flying enemies against infantry: the knight explains")
	check(not _has_line(s.battle_report(_report_inv(["flying"], 2), _report_r(0.1, 3.0), {}, false, false), "하늘을 나는"), "light damage needs no explanation")
	s.staff_member("knight").state = "dead"
	check(not _has_line(s.battle_report(_report_inv(["flying"], 2), _report_r(0.4, 1.0), {}, false, false), "하늘을 나는"), "no knight, no matchup line")
	s.staff_member("knight").state = "ok"
	check(_has_line(s.battle_report(_report_inv(["siege"], 2), _report_r(0.4, 1.0), {}, false, false), "공병대장"), "siege without cavalry: the engineer explains")
	check(_has_line(s.battle_report(_report_inv([], 0), _report_r(0.4, 1.0), {}, false, false), "정체를 모른 채"), "an unscouted enemy")
	check(_has_line(s.battle_report(_report_inv([], 2), _report_r(0.4, 0.7), {}, false, false), "0.7배"), "outnumbered: the knight gives the ratio")

	# The knight's estimate against what happened.
	var est := s.battle_report(_report_inv([], 3), _report_r(0.2, 2.0), {"wall_share": 0.4}, true, false)
	check(_has_line(est, "약 40%") and _has_line(est, "카드 덕분에"), "the cards beat the estimate")
	check(not _has_line(s.battle_report(_report_inv([], 3), _report_r(0.2, 2.0), {"wall_share": 0.22}, true, false), "기사단장은"), "a close estimate is not mentioned")

	# What next: the wall if it is low, else the next known invasion and its counter.
	check(_has_line(a, "다음 적은 아직 모릅니다"), "no known invasion: send scouts")
	var next: Dictionary = s.invasions[0]
	next.known = 2
	next.traits = ["flying"]
	check(_has_line(s.battle_report(_report_inv([], 2), _report_r(0.2, 2.0), {}, false, false), "궁수을(를) 준비"), "the next enemy's counter")
	s.wall_hp = s.wall_max() * 0.3
	check(_has_line(s.battle_report(_report_inv([], 2), _report_r(0.2, 2.0), {}, false, false), "보수하십시오"), "a low wall comes first")
	s.wall_hp = s.wall_max()

	# A card pack hint: a wall card after a battle that hurt the wall.
	s.pending_pack = ["granary", "shield_wall", "war_cry"]
	var hint := s.battle_report(_report_inv([], 2), _report_r(0.2, 2.0), {}, false, false)
	check(_has_line(hint, "'%s'" % s.cards_by_id["war_cry"].name), "a strong army: the hint is a power card")
	s.troops = {"infantry": 30, "archer": 30, "cavalry": 30}
	var hurt := s.battle_report(_report_inv([], 2), _report_r(0.35, 1.5), {}, false, false)
	check(_has_line(hurt, "'%s'" % s.cards_by_id["shield_wall"].name), "the wall was hurt: the hint is a wall card")
	s.pending_pack = []

	# A real battle: the report is kept for the card pack and cleared once a card is chosen.
	var u := RunState.new()
	u.setup(data.balance, data.cards, data.enemies, 72)
	u.troops.infantry = 60
	u.pending_battle = u.invasions[0]
	u.fight()
	check(not u.game_over and u.last_report.size() >= 1 and u.last_report.size() <= 3, "a won battle leaves a report of 1-3 lines")
	u.choose_pack_card(u.pending_pack[0])
	check(u.last_report.is_empty(), "the report goes with the card pack")


func test_facility_extras() -> void:
	print("wandering merchant, elites, cavalry speed")
	var el: Dictionary = data.balance.elite
	# Wandering merchant: market Lv3 brings a pack's worth of cards each season; one can be bought.
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 81)
	s.day = int(data.balance.days_per_season)  # summer: no bard visit
	s._season_start()
	check(s.merchant.is_empty(), "no merchant without market Lv3")
	s.facilities.append({"id": "market", "level": 3})
	var rng_state := s.rng.state
	s._season_start()
	check(s.merchant.size() == int(data.balance.cards.pack_size) and s.merchant.all(func(id): return id in s.pool), "market Lv3: the merchant brings cards from the pool")
	check(s.rng.state == rng_state, "the merchant draws from its own random stream")
	var id: String = s.merchant[0]
	var price := s.merchant_price(id)
	check(is_equal_approx(price, s.tax_days(float(data.balance.cards.sell_tax_days[s.cards_by_id[id].rarity]) * float(data.balance.merchant.price_mult))), "price: 3x the sell price")
	s.gold = price - 1.0
	check(s.buy_from_merchant(id) != "" and not id in s.hand, "not enough gold")
	s.gold = price + 100.0
	var hand0 := s.hand.size()
	check(s.buy_from_merchant(id) == "" and s.hand.size() == hand0 + 1 and is_equal_approx(s.gold, 100.0), "a card bought")
	check(s.merchant.is_empty() and int(s.stats.get("merchant_buys", 0)) == 1, "one card a visit, then the merchant leaves")
	s._season_start()
	check(not s.merchant.is_empty(), "the merchant comes back next season")
	s.facilities[-1].damaged = true
	s._season_start()
	check(s.merchant.is_empty(), "a damaged market draws no merchant")

	# Elites: training ground Lv3 trains a batch; their share raises power and upkeep.
	var e := RunState.new()
	e.setup(data.balance, data.cards, data.enemies, 82)
	e.troops = {"infantry": 20, "archer": 0, "cavalry": 0}
	e.gold = 100000.0
	check(e.start_elite() != "", "elites need training ground Lv3")
	e.facilities.append({"id": "training_ground", "level": 3})
	var inv: Dictionary = e.invasions[0]
	var power0: float = Battle.resolve(e, inv, {}).my_power
	var upkeep0 := e.daily_upkeep()
	check(e.start_elite() == "" and e.jobs.troop.kind == "elite", "elite training starts")
	check(int(e.jobs.troop.days_left) == ceili(e.train_days() * float(el.days_mult)) and e.elite_days() > e.train_days(), "elite training takes 1.5x the training days (rounded up)")
	check(e.start_train() != "", "it uses the troop track")
	while not e.jobs.troop.is_empty():
		e._progress_jobs()
	check(e.elite == int(el.batch) and is_equal_approx(e.elite_share(), 0.5), "a batch of 10 out of 20 is elite")
	check(is_equal_approx(Battle.resolve(e, inv, {}).my_power, power0 * (1.0 + 0.5 * float(el.power_pct))), "half elite: power +25%")
	check(is_equal_approx(e.daily_upkeep(), upkeep0 + int(el.batch) * float(el.upkeep_per_day)), "elites cost more upkeep")
	e.start_elite()
	while not e.jobs.troop.is_empty():
		e._progress_jobs()
	check(e.elite == 20 and e.elite_check() != "", "no more than the troops")
	e.dismiss("infantry")
	check(e.elite == 15, "dismissed soldiers take their elites")
	e.troops.infantry = 60
	e.elite = 30
	var view: Dictionary = e._battle_view(e.invasions[0])
	var plain := RunState.new()
	plain.setup(data.balance, data.cards, data.enemies, 82)
	plain.facilities = e.facilities.duplicate(true)
	plain.troops = e.troops.duplicate()
	var rp: Dictionary = Battle.resolve(plain, view, {})
	var re: Dictionary = Battle.resolve(e, view, {})
	var frac: float = clamp(0.25 / max(float(re.ratio), 0.1), 0.02, 0.6)
	check(int(re.elite_losses) == int(round(30 * frac * float(el.loss_mult))), "elites lose 0.7x the share ordinary soldiers lose")
	check(int(re.losses.infantry) == int(round(60 * frac * (1.0 - 0.5 * (1.0 - float(el.loss_mult))))) and int(re.losses.infantry) < int(rp.losses.infantry) + 1, "half elite: the army loses fewer soldiers")
	e.pending_battle = e.invasions[0]
	var r: Dictionary = e.fight()
	check(e.elite == 30 - int(r.elite_losses), "the elites lost in battle are gone")

	# Cavalry speed: stable Lv2+ cuts a day off each way to a clash.
	var c := RunState.new()
	c.setup(data.balance, data.cards, data.enemies, 83)
	var de: Dictionary = data.balance.double_events
	check(c.cavalry_out_days() == int(de.cavalry_out_days) and c.cavalry_trip_days() == int(de.cavalry_trip_days), "3 days out, 6 there and back")
	c.facilities.append({"id": "stable", "level": 1})
	check(c.cavalry_out_days() == int(de.cavalry_out_days), "stable Lv1: no faster")
	c.facilities[-1].level = 2
	check(c.cavalry_out_days() == int(de.cavalry_out_days) - 1 and c.cavalry_trip_days() == int(de.cavalry_trip_days) - 2, "stable Lv2: 2 days out, 4 there and back")
	c.facilities[-1].level = 3
	check(c.cavalry_out_days() == int(de.cavalry_out_days) - 1, "stable Lv3 keeps the speed")


func test_upkeep() -> void:
	print("troop upkeep")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 5)
	var rates: Dictionary = s.balance.upkeep.per_unit_per_day
	s.troops = {"infantry": 10, "archer": 10, "cavalry": 10}
	var expected: float = 10 * (float(rates.infantry) + float(rates.archer) + float(rates.cavalry))
	check(is_equal_approx(s.daily_upkeep(), expected), "upkeep adds up per unit")
	check(is_equal_approx(s.daily_upkeep("cavalry", 5), expected + 5 * float(rates.cavalry)), "upkeep preview for a hire")
	var before: float = s.gold
	s.advance_day()
	check(is_equal_approx(s.gold, before + s.daily_tax() - expected), "a day adds tax and pays upkeep")
	check(s.troop_total() == 30 and s.unpaid_days == 0, "paid troops stay")

	var u: Dictionary = s.balance.upkeep
	var grace := int(u.grace_days)
	s.troops = {"infantry": 200, "archer": 0, "cavalry": 0}
	s.gold = 0.0
	s.advance_day()
	check(s.gold == 0.0 and s.unpaid_days == 1, "an empty treasury stays at 0 and counts unpaid days")
	check(s.troop_total() == 200, "no desertion on the first unpaid day")
	check(is_equal_approx(s.morale_penalty(), float(u.morale_loss_per_day)), "morale drops on the first unpaid day")
	for i in grace - 1:
		s.gold = 0.0
		s.advance_day()
	check(s.troop_total() == 200 and s.unpaid_days == grace, "no desertion during the grace days")
	check(s.morale_penalty() <= float(u.morale_loss_max) + 0.0001, "morale loss is capped")
	s.gold = 0.0
	s.advance_day()
	var deserters: int = ceili(200 * float(u.desertion_pct))
	check(s.troop_total() == 200 - deserters, "desertion after the grace days (%d left)" % s.troop_total())

	check(s.dismiss("infantry") == "" and s.troop_total() == 200 - deserters - 5, "dismiss sends 5 home")
	check(s.dismiss("cavalry") != "", "cannot dismiss a unit you do not have")
	s.troops = {"infantry": 0, "archer": 0, "cavalry": 0}
	s.advance_day()
	check(s.unpaid_days == 0 and s.morale_penalty() == 0.0, "morale returns once the upkeep is paid")


func test_difficulty_presets() -> void:
	print("difficulty presets")
	var b: Dictionary = data.balance
	check(Difficulty.ORDER.all(func(k): return b.difficulties.has(k)), "easy, normal and hard presets exist")
	var normal := Difficulty.apply(b, "normal")
	check(normal.battle.enemy_unit_power == b.battle.enemy_unit_power, "normal keeps the base values")
	var easy := Difficulty.apply(b, "easy")
	var hard := Difficulty.apply(b, "hard")
	check(easy.battle.enemy_unit_power < normal.battle.enemy_unit_power, "easy enemies are weaker")
	check(hard.battle.enemy_unit_power > normal.battle.enemy_unit_power, "hard enemies are stronger")
	check(easy.battle.unit_power == normal.battle.unit_power, "a preset keeps the keys it does not list")
	check(b.battle.enemy_unit_power == normal.battle.enemy_unit_power and b.difficulties.easy.overrides.battle.enemy_unit_power == easy.battle.enemy_unit_power,
		"applying a preset leaves the base table unchanged")
	var s := RunState.new()
	s.setup(b, data.cards, data.enemies, 1, [], "hard")
	check(s.difficulty == "hard" and s.gold == float(hard.start.gold), "a run starts with its preset's values")


func test_full_run_simulation() -> void:
	print("full run simulation (simple bot, 10 runs per difficulty)")
	var rates := {}
	for key in Difficulty.ORDER:
		var r := BalanceSim.simulate(data, key, 10)
		rates[key] = r.wins
		print("  %s: %d/10 wins, average year reached %.1f" % [key, r.wins, r.avg_year])
	check(rates.easy >= rates.normal and rates.normal >= rates.hard, "easy >= normal >= hard in wins")
	check(rates.easy > rates.hard, "easy is clearly easier than hard")


func test_bot_counters() -> void:
	print("bot counters (balance option)")
	var sc := Bot.counter_scores(["flying"])
	check(sc.archer > sc.cavalry and sc.cavalry > sc.infantry, "flying: archers first, infantry last")
	sc = Bot.counter_scores(["heavy", "anti_cavalry"])
	check(sc.infantry == 1.0 and sc.archer == 0.5 and sc.cavalry == 0.5, "heavy + anti-cavalry: infantry")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 5)
	var inv: Dictionary = s.invasions[0]
	inv.known = 1
	inv.traits = ["heavy"]
	inv.event = ""
	s.troops.infantry = 20
	check(Bot._counter_pick(s, ["infantry", "archer"]).is_empty(), "heavy is not seen by a Lv1 report: no counter pick")
	inv.traits = ["flying"]
	var pick := Bot._counter_pick(s, ["infantry", "archer"])
	check(pick.get("best", "") == "archer" and pick.get("worst", "") == "infantry", "flying seen at Lv1: hire archers, infantry worst matched")
	inv.known = 2
	inv.traits = ["siege"]
	pick = Bot._counter_pick(s, ["infantry", "archer", "cavalry"])
	check(pick.get("best", "") == "cavalry", "siege with no cavalry: hire cavalry")
	inv.traits = ["swarm"]
	check(Bot._counter_pick(s, ["infantry", "archer"]).is_empty(), "no trait that changes unit power: keep the usual rotation")
	# Paired scouting: two Lv1 scouts go out together (joint Lv2).
	var p := RunState.new()
	p.setup(data.balance, data.cards, data.enemies, 5)
	p.facilities.append({"id": "scout_lodge", "level": 1})
	p._sync_scout_count()
	Bot._scout_for_counters(p)
	check(p.missions.size() == 1 and p.missions[0].scouts.size() == 2 and int(p.missions[0].eff) == 2, "two Lv1 scouts go out as a Lv2 pair")
	# A whole run with the option on finishes.
	Bot.use_counters = true
	var r := RunState.new()
	r.setup(data.balance, data.cards, data.enemies, 3)
	Bot.play_run(r)
	Bot.use_counters = false
	check(r.game_over or r.victory, "a counter-bot run finishes")


func test_scout_tracking() -> void:
	print("scouting: traits seen at Lv1, tracking a known threat")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 11)
	s.facilities.append({"id": "scout_lodge", "level": 1})
	s._sync_scout_count()
	var src := {"traits": ["flying", "heavy", "large"], "count": 40, "faction": "monster"}
	check(s.seen_traits(src, 0).is_empty(), "rumor: no traits")
	check(s.seen_traits(src, 1) == ["flying", "large"], "Lv1: only the traits seen from afar")
	check(s.seen_traits(src, 2) == ["flying", "heavy", "large"], "Lv2: every trait")
	var text: String = s._describe(src, 1, 5, "N", false)
	check(text.contains("눈에 띄는 특성: 비행, 대형") and not text.contains("중장갑"), "a Lv1 report names the visible traits")
	check(not s._describe({"traits": ["heavy"], "count": 40, "faction": "monster"}, 1, 5, "N", false).contains("특성"), "nothing visible: no trait line")
	# Tracking: toward a known threat the trip is halved (rounded up) and finds it however far it is.
	var row: Dictionary = data.balance.scout_levels["1"]
	var mult := float(data.balance.scout_track_mult)
	for inv in s.invasions:
		inv.known = -1
	var inv: Dictionary = s.invasions[0]
	inv.event = ""
	inv.day = s.day + int(row.range) + 10
	var plain: Dictionary = s.scout_trip(inv.dir, 1)
	check(int(plain.out) == int(row.out) and int(plain.back) == int(row.back) and int(plain.track) == -1, "unknown direction: the usual trip")
	inv.known = 0
	var t: Dictionary = s.scout_trip(inv.dir, 1)
	check(int(t.out) == int(ceil(int(row.out) * mult)) and int(t.back) == int(ceil(int(row.back) * mult)) and int(t.track) == int(inv.id), "known direction: tracking, both legs halved")
	check(s.send_scouts(inv.dir, [s.scouts[0].id]) == "", "tracking scouts sent")
	for i in int(t.out):
		s._progress_missions()
	check(s.missions.size() == 1 and int(s.missions[0].found) == int(inv.id), "tracking finds the threat beyond the usual range")
	for i in int(t.back):
		s._progress_missions()
	check(s.missions.is_empty() and (int(inv.known) == 1 or s.scouts.size() == 1), "the report comes back after the short trip (or the scout is lost)")


func test_bot_special() -> void:
	print("bot special facilities (balance option)")
	for fac in ["cathedral", "mage_tower", "alchemy", "dragon"]:
		var pool: Array = Bot.special_pool(data.balance, data.cards, fac)
		var school: Array = data.cards.filter(func(c): return c.get("facility") == fac and c.effect != null).map(func(c): return c.id)
		check(pool.size() == data.balance.cards.default_pool.size() and school.all(func(id): return id in pool), "%s: its usable cards replace default cards, pool size kept" % fac)
		var kinds := {"active": 0, "passive": 0}
		for id in pool:
			var c: Dictionary = data.cards.filter(func(x): return x.id == id)[0]
			kinds[c.kind] += 1
		check(kinds.active >= 10 and kinds.passive >= 10, "%s pool keeps 10 actives and 10 passives" % fac)
	Bot.build_special = "dragon"
	var order: Array = Bot._build_order()
	var third := Bot.third_expansion(order)
	check(order[third] == "expand" and order[third + 1] == ["dragon", 1] and order.slice(0, third).filter(func(x): return x is String).size() == 2, "dragon roost Lv1 right after the third expansion")
	Bot.build_special = "cathedral"
	order = Bot._build_order()
	check(order.find(["cathedral", 1]) == order.find(["training_ground", 1]) + 1 and order.find(["cathedral", 3]) > order.find(["cathedral", 2]), "cathedral Lv1 right after the training ground, then Lv2 and Lv3")
	Bot.max_expansions = 4
	check(Bot._build_order()[-1] == "expand", "a 4th expansion goes at the end")
	Bot.max_expansions = 3
	var r := RunState.new()
	r.setup(data.balance, data.cards, data.enemies, 3, Bot.special_pool(data.balance, data.cards, "cathedral"))
	Bot.play_run(r)
	Bot.build_special = ""
	check(r.special_built_year > 0 and r.facility_level("cathedral") >= 1, "the bot builds the cathedral in a run")


func _peace(s: RunState, id: String) -> Dictionary:
	for e in s.balance.peace_events.events:
		if e.id == id:
			return e
	return {}


func test_peace_events() -> void:
	print("peaceful-season events: when they come, options, effects")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 3)
	s.troops = {"infantry": 30, "archer": 10, "cavalry": 10}
	# Peaceful: no invasion between today and the end of the season.
	var inv: Dictionary = s.invasions[0]
	s.day = (inv.day / 90) * 90
	check(not s.season_is_peaceful(), "a season with an invasion is not peaceful")
	s.day = (inv.day / 90 + 1) * 90
	var later := s.invasions.any(func(i): return i.day >= s.day and i.day < s.day + 90)
	check(s.season_is_peaceful() == not later, "season_is_peaceful looks at this season only")
	# Year 1 never rolls; later a peaceful season rolls about chance of the time.
	s.day = 0
	s.balance.peace_events.chance = 1.0
	s._peace_event()
	check(s.pending_peace.is_empty() and int(s.stats.get("peace_events", 0)) == 0, "no event in year 1")
	var rolled := 0
	var tries := 0
	for d in range(360, 360 * 30, 90):
		s.day = d
		s.pending_peace = {}
		s.season_tax_pct = 0.0
		if not s.season_is_peaceful():
			continue
		tries += 1
		var before := int(s.stats.get("peace_events", 0))
		s._peace_event()
		rolled += int(s.stats.get("peace_events", 0)) - before
	check(tries > 0 and rolled == tries, "chance 1.0: every peaceful season has an event (%d/%d)" % [rolled, tries])
	s.balance.peace_events.chance = 0.4
	s.pending_peace = {}
	s.season_tax_pct = 0.0
	s.day = 360
	# Famine: an event with options blocks time until a pick; the first option costs gold.
	s.pending_peace = _peace(s, "famine")
	check(s.is_blocked() and not s.advance_day(), "a waiting event stops time")
	s.gold = 0.0
	check(s.peace_option_check(0) != "", "relief needs gold")
	check(s.peace_option_check(1) == "", "the last option is always possible")
	var tax := s.daily_tax()
	check(s.choose_peace(1) == "" and s.pending_peace.is_empty(), "famine: endure")
	check(is_equal_approx(s.daily_tax(), tax * (1.0 + s.mod("tax_pct") - 0.25 + s.year_tax_bonus()) / (1.0 + s.mod("tax_pct") + s.year_tax_bonus())), "famine: tax -25% this season")
	s.day = 449
	s.advance_day()
	check(is_equal_approx(s.season_tax_pct, 0.0) or not s.pending_peace.is_empty(), "the season change ends the tax change")
	s.pending_peace = _peace(s, "famine")
	s.gold = 10000.0
	var fame := s.fame
	var cost := s.peace_option_cost(0)
	check(s.choose_peace(0) == "" and is_equal_approx(s.gold, 10000.0 - cost) and s.fame == fame + 10, "famine: relief costs 15 tax days, fame +10")
	# Revolt: put down by force costs 5% of the troops.
	s.pending_peace = _peace(s, "revolt")
	var total := s.troop_total()
	s.choose_peace(1)
	check(s.troop_total() == total - int(round(total * 0.05)), "revolt: suppression loses 5% of the troops")
	# Bandits: cavalry needed for the first option.
	s.pending_peace = _peace(s, "bandits")
	s.troops.cavalry = 0
	check(s.peace_option_check(0) != "", "bandits: no cavalry, no chase")
	s.troops.cavalry = 10
	var gold := s.gold
	check(s.choose_peace(0) == "" and s.troops.cavalry == 9 and is_equal_approx(s.gold, gold + s.tax_days(10)), "bandits: cavalry win back 10 tax days, lose 10%")
	s.pending_peace = _peace(s, "bandits")
	s.gold = 3.0
	s.choose_peace(1)
	check(is_equal_approx(s.gold, 0.0), "bandits: the loss never goes below 0 gold")
	# Migrants: residents stay.
	s.gold = 10000.0
	var residents := s.residents
	s.pending_peace = _peace(s, "migrants")
	s.choose_peace(0)
	check(s.residents == residents + 10, "migrants: residents +10")
	s._refresh_residents()
	check(s.residents == residents + 10, "migrants stay after a recount")
	# Mercenaries: troops right away, within the troop cap.
	s.pending_peace = _peace(s, "mercenaries")
	var inf: int = s.troops.infantry
	s.choose_peace(0)
	check(s.troops.infantry == inf + 5, "mercenaries join at once")
	s.pending_peace = _peace(s, "mercenaries")
	s.troops.infantry += s.troop_cap()
	check(s.peace_option_check(0) != "", "mercenaries respect the troop cap")
	s.troops.infantry = 30
	s.pending_peace = {}
	# Plague: the infirmary cuts the loss.
	total = s.troop_total()
	s._apply_peace(_peace(s, "plague").effect)
	var plain := total - s.troop_total()
	s.troops = {"infantry": 30, "archer": 10, "cavalry": 10}
	s.facilities.append({"id": "infirmary", "level": 3})
	s._apply_peace(_peace(s, "plague").effect)
	check(plain == int(round(total * 0.08)) and total - s.troop_total() < plain, "plague: 8%%, less with an infirmary (%d → %d)" % [plain, total - s.troop_total()])
	# Storm and patron.
	s.wall_hp = s.wall_max()
	s._apply_peace(_peace(s, "storm").effect)
	check(is_equal_approx(s.wall_hp, s.wall_max() * 0.9), "storm: wall -10%")
	gold = s.gold
	s._apply_peace(_peace(s, "patron").effect)
	check(is_equal_approx(s.gold, gold + s.tax_days(10)), "patron: 10 tax days")
	# The bot answers events and keeps playing.
	var b := RunState.new()
	b.setup(data.balance, data.cards, data.enemies, 11)
	b.balance.peace_events.chance = 1.0
	Bot.play_run(b)
	check(int(b.stats.get("peace_events", 0)) > 0 and b.pending_peace.is_empty(), "the bot answers peaceful-season events (%d)" % int(b.stats.get("peace_events", 0)))


func test_seasons() -> void:
	print("seasons: spring monsters, summer invaders, autumn tax, winter cold")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 5)
	s.troops = {"infantry": 30, "archer": 10, "cavalry": 0}
	var names: Array = s.balance.seasons.map(func(x): return x.name)
	check(names == ["봄", "여름", "가을", "겨울"], "four seasons in order")
	var spring := 360
	var summer := 450
	var autumn := 540
	var winter := 630
	s.day = spring
	var tax := s.daily_tax()
	var upkeep := s.daily_upkeep()
	var build: int = s.facility_cost("market").days
	s.day = autumn
	check(is_equal_approx(s.daily_tax(), tax * (1.0 + s.mod("tax_pct") + 0.15) / (1.0 + s.mod("tax_pct"))), "autumn: tax +15%")
	s.day = winter
	check(is_equal_approx(s.daily_upkeep(), upkeep * 1.15), "winter: upkeep +15%")
	check(s.facility_cost("market").days == int(ceil(build * 1.5)), "winter: building takes 50%% longer (%d → %d)" % [build, s.facility_cost("market").days])
	s.gold = 100000.0
	s.start_expansion()
	check(int(s.jobs.build.days_left) == int(ceil(float(s.balance.facilities.rules.expansions[0].days) * 1.5)), "winter: expanding takes 50% longer")
	# Enemy power follows the season of the battle day, by faction.
	var inv: Dictionary = s.invasions[0].duplicate(true)
	inv.traits = []
	inv.epic = ""
	inv.boss = ""
	inv.faction = "monster"
	var powers := {}
	for d in [spring, summer, autumn, winter]:
		inv.day = d
		powers[d] = float(Battle.resolve(s, inv, {}).enemy_power)
	var base: float = powers[autumn]
	check(is_equal_approx(powers[spring], base * 1.1) and is_equal_approx(powers[summer], base) and is_equal_approx(powers[winter], base * 0.8), "monsters: spring +10%, winter -20%")
	inv.faction = "invader"
	for d in [spring, summer, autumn, winter]:
		inv.day = d
		powers[d] = float(Battle.resolve(s, inv, {}).enemy_power)
	check(is_equal_approx(powers[summer], base * 1.1) and is_equal_approx(powers[spring], base) and is_equal_approx(powers[winter], base * 0.9), "invaders: summer +10%, winter -10%")


func test_royal_guard() -> void:
	print("royal guard: advisors die half as often")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 21)
	s.stats.staff_deaths = 1
	check(not "staff_deaths_2" in Unlocks.achieved(s), "one advisor lost: not yet")
	s.stats.staff_deaths = 2
	check("staff_deaths_2" in Unlocks.achieved(s), "two advisors lost in a run unlock the royal guard")
	check(is_equal_approx(s.staff_death_mult(), 1.0), "no card: full chance")
	s.field = [{"id": "royal_guard", "enhanced": false}]
	check(is_equal_approx(s.staff_death_mult(), 0.5), "royal guard: half the chance")
	s.field = [{"id": "royal_guard", "enhanced": true}]
	check(is_equal_approx(s.staff_death_mult(), 0.25), "enhanced: a quarter")
	# Many battles at a 50% casualty chance: about half as many deaths with the card.
	s.balance.staff.death_chance = [{"below_share": 99.0, "chance": 0.5}]
	var deaths := {}
	for guard in [false, true]:
		s.field = [{"id": "royal_guard", "enhanced": false}] if guard else []
		s.stats.staff_deaths = 0
		for i in 2000:
			for m in s.staff:
				m.state = "ok"
			s._staff_after_battle(0.1, false)
		deaths[guard] = int(s.stats.get("staff_deaths", 0)) + int(s.stats.get("staff_injuries", 0))
	var ratio: float = float(deaths[true]) / max(1.0, float(deaths[false]))
	check(ratio > 0.4 and ratio < 0.6, "casualties with the guard: %d vs %d without (%.2f)" % [deaths[true], deaths[false], ratio])


func test_natural_unlock_cards() -> void:
	print("natural unlock cards: a pool without the starters, seasons and events")
	var by_id := {}
	for c in data.cards:
		by_id[c.id] = c
	# The common and rare cards that open while playing are enough for a pool of their own.
	var natural: Array = data.cards.filter(func(c): return c.unlock != null and c.rarity in ["common", "rare"])
	var act: Array = natural.filter(func(c): return c.kind == "active").map(func(c): return c.id)
	var pas: Array = natural.filter(func(c): return c.kind == "passive").map(func(c): return c.id)
	check(act.size() >= 10 and pas.size() >= 10 and natural.size() >= 25, "natural unlocks: %d active, %d passive" % [act.size(), pas.size()])
	var pool: Array = (act + pas).slice(0, 25)
	var opened: Array = natural.map(func(c): return c.unlock)
	check(CardPool.problems(pool, by_id, data.balance, opened).is_empty(), "a pool of natural unlocks only is valid: %s" % str(CardPool.problems(pool, by_id, data.balance, opened)))

	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 31)
	s.troops = {"infantry": 30, "archer": 10, "cavalry": 10}
	var autumn := 540
	var winter := 630
	# Firewood stores: no winter upkeep rise.
	s.day = winter
	var up := s.daily_upkeep()
	s.field = [{"id": "firewood_store", "enhanced": false}]
	check(is_equal_approx(s.daily_upkeep(), up / 1.15), "firewood stores: winter upkeep back to normal")
	# Harvest festival: the autumn bonus doubles.
	s.field = []
	s.day = autumn
	var bonus := s.season_tax_bonus()
	s.field = [{"id": "harvest_festival", "enhanced": false}]
	check(is_equal_approx(s.season_tax_bonus(), bonus * 2.0), "harvest festival: autumn tax +15% → +30%")
	s.day = winter
	check(is_equal_approx(s.season_tax_bonus(), 0.0), "harvest festival does nothing outside autumn")
	# Relief granary: event costs halved. Settlers' quarter: more migrants stay.
	s.field = []
	s.pending_peace = _peace(s, "famine")
	var cost := s.peace_option_cost(0)
	s.field = [{"id": "relief_granary", "enhanced": false}, {"id": "settlers_quarter", "enhanced": false}]
	check(is_equal_approx(s.peace_option_cost(0), s.tax_days(7.5)) and s.peace_option_cost(0) < cost, "relief granary: famine relief costs half")
	s.gold = 10000.0
	var residents := s.residents
	s.pending_peace = _peace(s, "migrants")
	s.choose_peace(0)
	check(s.residents == residents + 20, "settlers' quarter: migrants +10 more")
	# Hunters' lodge against monsters only; night watch against all.
	s.field = []
	var inv: Dictionary = s.invasions[0].duplicate(true)
	inv.traits = []
	inv.epic = ""
	inv.boss = ""
	inv.day = autumn
	inv.faction = "monster"
	var mine: float = Battle.resolve(s, inv, {}).my_power
	var theirs: float = Battle.resolve(s, inv, {}).enemy_power
	s.field = [{"id": "hunters_lodge", "enhanced": false}, {"id": "night_watch", "enhanced": false}]
	check(is_equal_approx(Battle.resolve(s, inv, {}).my_power, mine * 1.1), "hunters' lodge: +10% against monsters")
	check(is_equal_approx(Battle.resolve(s, inv, {}).enemy_power, theirs * 0.95), "night watch: enemy -5%")
	inv.faction = "invader"
	check(is_equal_approx(Battle.resolve(s, inv, {}).my_power, mine), "hunters' lodge does not help against invaders")
	s.field = []
	# Snow ambush: twice as strong in winter.
	var mods := {"enemy_dmg_winter": 0.15}
	check(is_equal_approx(Battle.resolve(s, inv, mods).enemy_power, theirs * 0.85), "snow ambush: -15% in autumn")
	inv.day = winter
	var winter_power: float = Battle.resolve(s, inv, {}).enemy_power
	check(is_equal_approx(Battle.resolve(s, inv, mods).enemy_power, winter_power * 0.7), "snow ambush: -30% in winter")
	# Special levy: gold now, less tax this season.
	s.day = autumn
	s.hand = ["special_levy"]
	var gold := s.gold
	var gain := s.tax_days(30)
	check(s.use_card("special_levy") == "" and is_equal_approx(s.gold, gold + gain) and is_equal_approx(s.season_tax_pct, -0.1), "special levy: 30 tax days, -10% tax this season")
	# Field hospital: 30% of this battle's losses come back.
	var b := RunState.new()
	b.setup(data.balance, data.cards, data.enemies, 31)
	b.troops = {"infantry": 40, "archer": 0, "cavalry": 0}
	var bi: Dictionary = b.invasions[0]
	b.day = int(bi.day)
	b.pending_battle = bi
	var est: Dictionary = Battle.resolve(b, bi, {"heal_now": 0.3})
	b.battle_mods = {"heal_now": 0.3}
	b.fight()
	var lost: int = est.losses.infantry
	check(b.troops.infantry == 40 - lost + int(round(lost * 0.3)), "field hospital: %d lost, %d back" % [lost, int(round(lost * 0.3))])
	# The conditions read run stats.
	var u := RunState.new()
	u.setup(data.balance, data.cards, data.enemies, 31)
	for pair in [["monster_wins", 8, "monster_wins_8"], ["wins_winter", 3, "winter_wins_3"], ["wins_summer", 3, "summer_wins_3"],
			["peace_famine_0", 3, "relief_3"], ["peace_migrants_0", 3, "migrants_3"], ["peace_bandits_0", 3, "bandits_3"],
			["peace_mercenaries_0", 3, "mercenaries_3"], ["peace_plague", 2, "plague_2"], ["peace_events", 10, "peace_events_10"],
			["scouted_wins", 5, "scouted_wins_5"]]:
		u.stats[pair[0]] = int(pair[1]) - 1
		check(not pair[2] in Unlocks.achieved(u), "%s: not yet" % pair[2])
		u.stats[pair[0]] = int(pair[1])
		check(pair[2] in Unlocks.achieved(u), "%s: met" % pair[2])
	# A won battle counts its season and faction.
	check(int(b.stats.get("monster_wins", 0)) + int(b.stats.get("invader_wins", 0)) == 1, "a win counts for its faction")
	var season_key: String = "wins_" + ["spring", "summer", "autumn", "winter"][b.season_index_at(int(bi.day))]
	check(int(b.stats.get(season_key, 0)) == 1, "a win counts for its season (%s)" % season_key)


func test_lines() -> void:
	print("lyrics and advisor lines: variants, blanks, no effect on the game")
	var lines: Dictionary = data.balance.chief_lines
	var args := {"pincer": ["동쪽", "서쪽"], "estimate": [1.5, 30], "cause_outnumbered": [0.7], "est_better_cards": [40, 20],
		"est_better": [40, 20], "est_worse": [20, 40], "defeat_staff": ["기사단장", "공병대장"]}
	for key in lines:
		var vs: Array = lines[key]
		check(vs.size() >= 2, "chief line %s has variants (%d)" % [key, vs.size()])
		for v in vs:
			var text: String = String(v) % args[key] if args.has(key) else String(v)
			check(not (text.contains("%s") or text.contains("%d") or text.contains("%.1f")), "chief line %s fills every blank: %s" % [key, text])
	var lyr: Dictionary = data.balance.bard.lyrics
	for y in ["war", "normal", "abundant"]:
		check((lyr[y] as Array).size() >= 8, "8 verses for a %s year" % y)
	for v in lyr.hint:
		check(String(v).count("%s") == 1, "a hint verse has one place for the direction")
	for k in ["faction", "timing"]:
		for s in lyr[k]:
			check((lyr[k][s] as Array).size() >= 3, "%s song '%s' has 3 verses" % [k, s])
	# No verse repeats until the year type's verses run out.
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 71)
	for i in 30:
		s.day = i * s.days_per_year()
		s._bard_visit()
	var by_type := {}
	for v in s.sung_verses:
		for y in ["war", "normal", "abundant"]:
			if v in lyr[y]:
				by_type[y] = by_type.get(y, []) + [v]
	for y in by_type:
		var first: Array = by_type[y].slice(0, min(8, by_type[y].size()))
		var uniq := {}
		for v in first:
			uniq[v] = true
		check(uniq.size() == first.size(), "%s verses: no repeat among the first %d" % [y, first.size()])
	# Lines vary, and picking them never moves the game's random stream.
	var b := RunState.new()
	b.setup(data.balance, data.cards, data.enemies, 72)
	var state := b.rng.state
	var seen := {}
	for i in 20:
		seen[b.chief_line("defeat")] = true
	check(seen.size() >= 2 and b.rng.state == state, "advisor lines vary without touching the game's dice (%d kinds)" % seen.size())


func test_support_facilities() -> void:
	print("support facilities: mess hall upkeep, masonry lasting damage")
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 41)
	s.troops = {"infantry": 40, "archer": 20, "cavalry": 0}
	s.day = 360  # spring: no season upkeep change
	var up := s.daily_upkeep()
	s.facilities.append({"id": "mess_hall", "level": 3})
	check(is_equal_approx(s.daily_upkeep(), up * 0.85), "mess hall Lv3: upkeep -15%")
	s.facilities[-1].level = 1
	check(is_equal_approx(s.daily_upkeep(), up * 0.95), "mess hall Lv1: upkeep -5% (no longer empty)")
	# Masonry: less lasting damage from the same battle.
	var scars := []
	for lv in [0, 3]:
		var b := RunState.new()
		b.setup(data.balance, data.cards, data.enemies, 41)
		b.troops = {"infantry": 30, "archer": 0, "cavalry": 0}
		if lv > 0:
			b.facilities.append({"id": "masonry", "level": lv})
		var inv: Dictionary = b.invasions[0]
		b.day = int(inv.day)
		b.pending_battle = inv
		b.fight()
		scars.append(b.wall_scar)
	# Infirmary: an injured advisor heals only there; the cathedral adds to it.
	var c := RunState.new()
	c.setup(data.balance, data.cards, data.enemies, 42)
	var m: Dictionary = c.staff[0]
	m.state = "injured"
	m.timer = int(c.staff_rules().injury_days)
	for i in 30:
		c._progress_staff()
	check(m.state == "injured", "no infirmary: an injured advisor does not recover")
	c.facilities.append({"id": "infirmary", "level": 1})
	for i in 9:
		c._progress_staff()
	check(m.state == "injured", "infirmary Lv1: still injured after 9 days")
	c._progress_staff()
	check(m.state == "ok", "infirmary Lv1: back after 10 days")
	var lv1 := c.wounded_pct()
	c.facilities.append({"id": "cathedral", "level": 1})
	check(is_equal_approx(c.wounded_pct(), lv1 + 0.1) and c.wound_days() == 8 and c.staff_heal_days() == 8, "infirmary with the cathedral: more wounded saved, sooner back")
	check(scars[0] > 0.0 and is_equal_approx(scars[1], scars[0] * 0.5), "masonry Lv3: lasting damage halved (%.1f → %.1f)" % [scars[0], scars[1]])


func test_new_card_effects() -> void:
	print("card effects: watchtower, anti-air ballista, golden age, transmutation, healing stock, dragon egg, elder dragon")
	for c in data.cards:
		check(c.effect != null, "%s has an effect" % c.name)
	var s := RunState.new()
	s.setup(data.balance, data.cards, data.enemies, 2)
	s.troops = {"infantry": 20, "archer": 20, "cavalry": 0}
	var inv: Dictionary = s.invasions[0].duplicate(true)
	inv.traits = []
	inv.epic = ""
	inv.boss = ""
	var base: float = float(Battle.resolve(s, inv, {}).my_power)
	s.field = [{"id": "watchtower", "enhanced": false}]
	# 20 infantry and 20 archers of the same unit power: archers +15% is +7.5% in all.
	check(is_equal_approx(float(Battle.resolve(s, inv, {}).my_power), base * 1.075), "watchtower: archers +15%")
	s.field = [{"id": "elder_dragon_guard", "enhanced": false}]
	check(is_equal_approx(float(Battle.resolve(s, inv, {}).my_power), base * 1.3), "elder dragon: our power +30% in every battle")
	s.field = [{"id": "anti_air_ballista", "enhanced": false}]
	check(is_equal_approx(float(Battle.resolve(s, inv, {}).my_power), base), "anti-air ballista: nothing against ground enemies")
	inv.traits = ["flying"]
	var fly_base: float
	s.field = []
	fly_base = float(Battle.resolve(s, inv, {}).my_power)
	s.field = [{"id": "anti_air_ballista", "enhanced": false}]
	check(is_equal_approx(float(Battle.resolve(s, inv, {}).my_power), fly_base * 1.3), "anti-air ballista: +30% against flyers")
	# Dragon egg: hatches after 5 battles (4 with the dragon tamer), then the whelp adds 10%.
	s.field = [{"id": "dragon_egg", "enhanced": false}]
	check(s.whelp_power() == 0.0 and s.hatch_battles("dragon_egg") == 5, "the egg has not hatched")
	for i in 5:
		s._count_egg_battles()
	check(is_equal_approx(s.whelp_power(), 0.1), "after 5 battles the whelp fights (+10%)")
	# Golden age: the abundant tax bonus x1.5, bounty x2 in a war year.
	s.field = []
	s.year_types[s.year()] = "abundant"
	var bonus := s.year_tax_bonus()
	s.field = [{"id": "golden_age", "enhanced": false}]
	check(is_equal_approx(s.year_tax_bonus(), bonus * 1.5), "golden age: abundant tax bonus +50%")
	# Transmutation: sells the most valuable other card for 3x its price.
	s.facilities.append({"id": "alchemy", "level": 2})
	s.hand = ["transmutation"]
	check(s.can_use("transmutation") != "", "transmutation needs another card in hand")
	s.hand = ["transmutation", "arrow_rain", "shield_wall"]
	var price := s.sell_price("shield_wall")
	var gold_before := s.gold
	check(s.use_card("transmutation") == "", "transmutation used")
	check(s.hand == ["arrow_rain"] and is_equal_approx(s.gold - gold_before, round(price * 3.0)), "transmutation sold the rare card for 3x")
	# The player picks which card to sell; the valuable one stays in hand.
	s.hand = ["transmutation", "arrow_rain", "shield_wall"]
	check(s.use_card("transmutation", "transmutation") != "" and s.hand.size() == 3, "transmutation cannot sell itself")
	check(s.use_card("transmutation", "dragon_egg") != "" and s.hand.size() == 3, "transmutation target must be in hand")
	price = s.sell_price("arrow_rain")
	gold_before = s.gold
	check(s.use_card("transmutation", "arrow_rain") == "", "transmutation with a chosen card")
	check(s.hand == ["shield_wall"] and is_equal_approx(s.gold - gold_before, round(price * 3.0)), "transmutation sold the chosen card for 3x")
	# Healing stock: 30% of the losses come back, like the infirmary.
	s.field = [{"id": "healing_stock", "enhanced": false}]
	check(is_equal_approx(s.mod("heal_losses_pct"), 0.3), "healing stock: 30% of the losses recover")
	check(int(s.cards_by_id.philosophers_stone.effect.tax_pct * 100) == 25, "philosopher's stone: tax +25%")
