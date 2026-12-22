extends SceneTree
## Balance simulation: the simple bot plays many runs on each difficulty.
##   godot --headless --path game -s tests/balance_sim.gd [-- runs [difficulty overrides_json]]
## overrides_json replaces the "overrides" of that preset, for trying numbers, e.g.
##   -- 50 hard '{"battle": {"enemy_unit_power": 13}}'
## With the environment variable BOT_OUTER=1 the bot also builds (and rebuilds) the outer wall.
## BOT_ELITE=1 has it train elites (training ground Lv3), BOT_CAVALRY=0 leaves cavalry out (by default the bot builds the stable, hires cavalry and sends them to clashes).
## BOT_EXPANSIONS=<n> changes how many times it expands (3 by default; each one is a building slot).
## BOT_SPECIAL=<facility id> has it build that special facility, Lv1 right after the training ground
## (its usable cards replace the weakest default cards in the pool).
## BOT_POOL=unlock|hero swaps unlock cards into the default pool (see Bot.unlock_pool).
## BOT_SWAP=armory:infirmary,market:plaza has it build the second facility wherever its build order names the first.
## BOT_COUNTER=1 has it hire to counter the scouted traits of the next attackers.

const DataLoader = preload("res://scripts/core/data_loader.gd")
const RunState = preload("res://scripts/core/run_state.gd")
const Difficulty = preload("res://scripts/core/difficulty.gd")
const Bot = preload("res://tests/bot.gd")


func _init() -> void:
	TranslationServer.set_locale("ko")  # the checks read the Korean source texts
	var runs := 100
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		runs = int(args[0])
	var data := DataLoader.load_all()
	var only := ""
	if OS.get_environment("BOT_OUTER") == "1":
		Bot.build_outer = true
		print("the bot builds the outer wall")
	if OS.get_environment("BOT_ELITE") == "1":
		Bot.use_elite = true
		print("the bot trains elites")
	if OS.get_environment("BOT_CAVALRY") == "0":
		Bot.use_cavalry = false
		print("the bot fights without cavalry")
	if OS.get_environment("BOT_EXPANSIONS") != "":
		Bot.max_expansions = int(OS.get_environment("BOT_EXPANSIONS"))
		print("the bot expands up to %d times" % Bot.max_expansions)
	if OS.get_environment("BOT_SPECIAL") != "":
		Bot.build_special = OS.get_environment("BOT_SPECIAL")
		print("the bot builds %s up to Lv3 (Lv1 right after the training ground), with its cards in the pool" % Bot.build_special)
	if OS.get_environment("BOT_SWAP") != "":
		for pair in OS.get_environment("BOT_SWAP").split(","):
			var ab: PackedStringArray = pair.split(":")
			Bot.swaps[ab[0]] = ab[1]
		print("the bot builds in place of: %s" % str(Bot.swaps))
	if OS.get_environment("BOT_COUNTER") == "1":
		Bot.use_counters = true
		print("the bot hires to counter the scouted traits")
	if args.size() > 2:
		only = args[1]
		data.balance.difficulties[only].overrides = JSON.parse_string(args[2])
		print("trying %s overrides: %s" % [only, args[2]])
	for key in Difficulty.ORDER:
		if only != "" and key != only:
			continue
		var r := simulate(data, key, runs)
		print("%s (%s): wins %d/%d (%.0f%%), average year reached %.1f, earliest defeat year %d" % [
			Difficulty.label(data.balance, key), key, r.wins, runs, 100.0 * r.wins / runs, r.avg_year, r.earliest])
		print("  fame of a clear: average %d, %d-%d · clears with 2,500+: %d · festivals per run %.1f" % [
			r.win_fame_avg, r.win_fame_min, r.win_fame_max, r.fame_2500, r.festivals])
		print("  clash and pincer: clashes %.2f a run (draws %d, winner beaten %d, defeats %d) · pincers %.2f a run (won %d, defeats %d)" % [
			float(r.clashes) / runs, r.clash_draws, r.clash_wins, r.clash_defeats, float(r.pincers) / runs, r.pincer_wins, r.pincer_defeats])
		print("  staff: deaths %.2f a run, injuries %.2f a run, successors %.2f a run" % [
			float(r.staff_deaths) / runs, float(r.staff_injuries) / runs, float(r.successors) / runs])
		print("  bosses: year 15 reached %d, lost %d (%.0f%%) · year 30 reached %d, lost %d (%.0f%%) · battles lost in other years %d" % [
			r.boss_mid, r.boss_mid_lost, 100.0 * r.boss_mid_lost / max(1, r.boss_mid), r.boss_final, r.boss_final_lost, 100.0 * r.boss_final_lost / max(1, r.boss_final), runs - r.wins - r.boss_mid_lost - r.boss_final_lost])
		print("  epic enemies: battles %.2f a run, lost %d · battles without one lost %d (bosses not counted)" % [
			float(r.epic_battles) / runs, r.epic_lost, r.plain_lost])
		if Bot.use_elite or Bot.use_cavalry:
			print("  army at the end: cavalry %.1f of %.1f troops, elites %.1f · elite trainings %.1f a run · cavalry sent to clashes %.2f a run (intervene %.2f), loot %.2f a run" % [
				r.end_cavalry, r.end_troops, r.end_elite, r.elite_trainings, r.cav_sent, r.cav_intervene, r.cav_loot])
		var parts: Array = []
		for e in data.balance.peace_events.events:
			var n := int(r.peace.get("peace_" + e.id, 0))
			var text := "%s %d" % [e.name, n]
			if e.has("options"):
				var picks: Array = []
				for i in e.options.size():
					picks.append(str(int(r.peace.get("peace_%s_%d" % [e.id, i], 0))))
				text += " (%s)" % "/".join(picks)
			parts.append(text)
		var lv: Array = []
		for id in r.levels:
			lv.append("%s %.1f" % [id, r.levels[id]])
		print("  facility levels at the end (average): %s" % ", ".join(lv))
		print("  peaceful-season events: %.1f a run · %s" % [float(r.peace.get("peace_events", 0)) / runs, ", ".join(parts)])
		if Bot.build_special != "":
			print("  %s: built in %d runs (average year %.1f), level at the end %.1f, its cards used %.1f a run, seasons its upkeep went unpaid %.1f a run" % [
				Bot.build_special, int(r.sp_built), r.sp_year / max(1.0, r.sp_built), r.sp_level, r.sp_cards, r.sp_unpaid])
		if Bot.use_counters:
			print("  counters: hires for the next attackers %.1f a run, swaps at the troop cap %.1f a run" % [r.counter_hires, r.counter_swaps])
		if Bot.build_outer:
			print("  outer wall built in %d runs (average year %.1f) · falls per run %.2f · runs with no fall after building %d" % [
				r.outer_built, r.outer_year, r.outer_falls, r.outer_safe])
			print("  support from the rear: %d requests, %d paid · battles with the outer wall standing %d, falls %d (%.1f%% a battle)" % [
				r.support_requests, r.support_received, r.outer_battles, r.outer_fall_total, 100.0 * r.outer_fall_total / max(1, r.outer_battles)])
	quit(0)


static func simulate(data: Dictionary, key: String, runs: int) -> Dictionary:
	var wins := 0
	var total := 0
	var earliest := 31
	var fames: Array = []
	var festivals := 0
	var outer_built := 0
	var outer_year := 0
	var outer_falls := 0
	var outer_safe := 0
	var support_requests := 0
	var outer_battles := 0
	var outer_fall_total := 0
	var support_received := 0
	var bosses := {"epic_battles": 0, "epic_lost": 0, "plain_lost": 0, "boss_mid": 0, "boss_mid_lost": 0, "boss_final": 0, "boss_final_lost": 0}
	var peace := {}  # stats "peace_*" summed over the runs
	var levels := {}  # facility id -> level summed at the end of the runs
	var army := {"end_cavalry": 0.0, "end_troops": 0.0, "end_elite": 0.0, "elite_trainings": 0.0, "cav_sent": 0.0, "cav_intervene": 0.0, "cav_loot": 0.0, "counter_hires": 0.0, "counter_swaps": 0.0, "sp_built": 0.0, "sp_year": 0.0, "sp_level": 0.0, "sp_cards": 0.0, "sp_unpaid": 0.0}
	var ev := {"staff_deaths": 0, "staff_injuries": 0, "successors": 0, "clashes": 0, "clash_draws": 0, "clash_wins": 0, "clash_defeats": 0, "pincers": 0, "pincer_wins": 0, "pincer_defeats": 0}
	for seed_value in range(1, runs + 1):
		var s := RunState.new()
		var pool: Array = Bot.special_pool(data.balance, data.cards, Bot.build_special) if Bot.build_special != "" else []
		if OS.get_environment("BOT_POOL") != "":
			pool = Bot.unlock_pool(data.balance, data.cards, OS.get_environment("BOT_POOL"))
			if seed_value == 1:
				print("pool (%d): %s" % [pool.size(), ", ".join(pool)])
		s.setup(data.balance, data.cards, data.enemies, seed_value, pool, key)
		Bot.play_run(s)
		var reached: int = 31 if s.victory else s.year()
		if s.victory:
			wins += 1
			fames.append(s.fame)
		else:
			earliest = min(earliest, reached)
		total += reached
		festivals += s.festival_count
		support_requests += int(s.stats.get("support_requests", 0))
		outer_battles += int(s.stats.get("outer_battles", 0))
		outer_fall_total += int(s.stats.get("outer_falls", 0))
		support_received += int(s.stats.get("support_received", 0))
		for inv in s.invasions:
			if inv.event == "pincer" and int(inv.day) <= s.day:
				ev.pincers += 1
			elif inv.event == "clash" and int(inv.clash_day) <= s.day:
				ev.clashes += 1
			if s.game_over and inv.fought and int(inv.day) == s.day and inv.event != "":
				ev[inv.event + "_defeats"] += 1
		ev.successors += int(s.stats.get("staff_appointed", 0))
		for inv in s.invasions:
			if inv.fought and inv.boss == "":
				var has_epic: bool = inv.epic != "" or str(inv.get("pincer", {}).get("epic", "")) != ""
				var lost: bool = s.game_over and int(inv.day) == s.day
				if has_epic:
					bosses.epic_battles += 1
					if lost:
						bosses.epic_lost += 1
				elif lost:
					bosses.plain_lost += 1
			if inv.boss == "" or not inv.fought:
				continue
			var k := "boss_final" if int(inv.year) >= int(s.balance.term_years) else "boss_mid"
			bosses[k] += 1
			if s.game_over and int(inv.day) == s.day:
				bosses[k + "_lost"] += 1
		army.end_cavalry += float(s.troops.cavalry + int(s.cavalry_away.get("count", 0))) / runs
		army.end_troops += float(s.troop_total()) / runs
		army.end_elite += float(s.elite_count()) / runs
		army.elite_trainings += float(s.stats.get("elite_trainings", 0)) / runs
		army.cav_sent += float(s.stats.get("cavalry_sent", 0)) / runs
		army.cav_intervene += float(s.stats.get("cavalry_intervene", 0)) / runs
		army.cav_loot += float(s.stats.get("clash_loot", 0)) / runs
		army.counter_hires += float(s.stats.get("bot_counter_hires", 0)) / runs
		army.counter_swaps += float(s.stats.get("bot_counter_swaps", 0)) / runs
		if Bot.build_special != "":
			var lv: int = s.facility_level(Bot.build_special)
			if s.special_built_year > 0:
				army.sp_built += 1
				army.sp_year += s.special_built_year
			army.sp_level += float(lv) / runs
			army.sp_cards += float(s.stats.get("school_cards_" + Bot.build_special, 0)) / runs
			army.sp_unpaid += float(s.stats.get("special_unpaid_seasons", 0)) / runs
		for f in s.facilities:
			levels[f.id] = float(levels.get(f.id, 0.0)) + float(f.level) / runs
		for k in s.stats:
			if String(k).begins_with("peace_"):
				peace[k] = int(peace.get(k, 0)) + int(s.stats[k])
		for k in ["clash_draws", "clash_wins", "pincer_wins", "staff_deaths", "staff_injuries"]:
			ev[k] += int(s.stats.get(k, 0))
		if int(s.stats.get("outer_built", 0)) > 0:
			outer_built += 1
			outer_year += s.outer_built_year
			outer_falls += int(s.stats.get("outer_falls", 0))
			if int(s.stats.get("outer_falls", 0)) == 0:
				outer_safe += 1
	var fame_sum := 0
	for f in fames:
		fame_sum += f
	return {
		"wins": wins, "avg_year": float(total) / runs, "earliest": earliest,
		"win_fame_avg": fame_sum / max(1, fames.size()),
		"win_fame_min": fames.min() if not fames.is_empty() else 0,
		"win_fame_max": fames.max() if not fames.is_empty() else 0,
		"fame_2500": fames.filter(func(f): return f >= 2500).size(),
		"festivals": float(festivals) / runs,
		"outer_built": outer_built, "outer_year": float(outer_year) / max(1, outer_built),
		"outer_falls": float(outer_falls) / max(1, outer_built), "outer_safe": outer_safe,
		"support_requests": support_requests, "support_received": support_received,
		"outer_battles": outer_battles, "outer_fall_total": outer_fall_total,
		"peace": peace, "levels": levels,
	}.merged(ev).merged(army).merged(bosses)
