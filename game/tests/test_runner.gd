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

var data: Dictionary
var failures := 0
var checks := 0


func _init() -> void:
	data = DataLoader.load_all()
	test_data_tables()
	test_default_pool()
	test_invasion_schedule()
	test_scouting_rules()
	test_card_pack()
	test_scout_mission_flow()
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
	check(cards.size() == 68, "68 cards (got %d)" % cards.size())
	check(cards.filter(func(c): return c.facility == null and c.unlock == null).size() == 40, "40 base cards")
	check(cards.filter(func(c): return c.facility != null).size() == 20, "20 fantasy cards")
	check(cards.filter(func(c): return c.unlock != null).size() == 8, "8 unlock cards")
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
	var inv: Dictionary = t.invasions[0]
	var wrong: String = ["N", "E", "S", "W"].filter(func(d): return d != inv.dir)[0]
	t.day = inv.day - 13
	t.send_scouts(wrong, [t.scouts[0].id])
	for i in 11:
		t.advance_day()
	check(inv.known == 0, "rumor only when scouting the wrong direction (known=%d)" % inv.known)


## Plays whole terms with a simple bot to make sure nothing breaks and to print balance numbers.
func test_full_run_simulation() -> void:
	print("full run simulation (simple bot)")
	var years_survived: Array = []
	for seed_value in range(1, 21):
		var s := RunState.new()
		s.setup(data.balance, data.cards, data.enemies, seed_value)
		var guard := 0
		while not s.game_over and not s.victory and guard < 20000:
			guard += 1
			_bot_turn(s)
			if not s.is_blocked():
				s.advance_day()
		check(guard < 20000, "run %d finishes" % seed_value)
		years_survived.append(s.year() if s.game_over else 31)
	var wins := years_survived.filter(func(y): return y > 30).size()
	var total := 0
	for y in years_survived:
		total += y
	print("  bot result over 20 runs: %d wins, average year reached %.1f" % [wins, float(total) / years_survived.size()])
	print("  years reached: ", years_survived)


func _bot_turn(s) -> void:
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
	# Keep scouts moving, one per direction in turn.
	for sc in s.idle_scouts():
		s.send_scouts(["N", "E", "S", "W"][(s.day / 7 + sc.id) % 4], [sc.id])
	if s.wall_hp < s.wall_max() * 0.95:
		s.start_repair()
	elif s.lodge_level < 3:
		s.start_lodge_upgrade()
	if s.troop_total() + 5 <= s.troop_cap():
		s.start_hire(["infantry", "archer", "cavalry"][s.day % 3])
	else:
		s.start_train()
