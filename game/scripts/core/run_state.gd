extends RefCounted
## One run: a lord's 30-year term. Pure game logic with no UI, so tests and the
## headless balance simulation can drive it directly.
const Loc = preload("res://scripts/core/loc.gd")

signal logged(text: String)

const Planner = preload("res://scripts/core/invasion_planner.gd")
const Scouting = preload("res://scripts/core/scouting.gd")
const Battle = preload("res://scripts/core/battle.gd")
const CardPack = preload("res://scripts/core/card_pack.gd")
const Difficulty = preload("res://scripts/core/difficulty.gd")

const DIRS := ["N", "E", "S", "W"]
const DIR_NAMES := {"N": "북쪽", "E": "동쪽", "S": "남쪽", "W": "서쪽"}
const UNIT_NAMES := {"infantry": "보병", "archer": "궁수", "cavalry": "기병"}
const FACTION_NAMES := {"monster": "몬스터", "invader": "침략군"}
const TRAIT_NAMES := {
	"swarm": "물량", "fast": "빠름", "flying": "비행", "heavy": "중장갑", "siege": "공성",
	"undead": "언데드", "magic": "마법", "large": "대형", "ranged": "원거리",
	"commander": "지휘관", "climber": "성벽 오름", "anti_cavalry": "대기병",
}

var balance: Dictionary  # the balance table with the difficulty preset applied
var difficulty: String = Difficulty.DEFAULT
var cards_by_id: Dictionary = {}
var enemies_by_id: Dictionary = {}
var rng := RandomNumberGenerator.new()
var merchant_rng := RandomNumberGenerator.new()  # its own stream, so a merchant visit leaves the rest of the run alone
var merchant: Array = []  # card ids the wandering merchant offers this season (market Lv3)
var peace_rng := RandomNumberGenerator.new()  # its own stream for the peaceful-season events
var talk_rng := RandomNumberGenerator.new()  # picks among lyric and advisor-line variants; never touches the game's outcome
var sung_verses: Array = []  # first-song verses already sung this run (not repeated until all are used)
var pending_peace: Dictionary = {}  # a peaceful-season event waiting for the player's pick
var season_tax_pct := 0.0  # tax change from this season's event (famine, harvest, ...)
var event_residents := 0  # residents who settled through events (migrants)

var day: int = 0  # days since the term began
var gold: float = 0.0
var residents: int = 0
var fame: int = 0
var fame_sources := {}  # source -> fame gained this run (kill, epic, boss, build, expand, festival, ...)
var wall_hp: float = 0.0
var wall_base_max: float = 0.0
var wall_scar: float = 0.0  # max HP lost to lasting damage; only a major repair restores it
var troops := {"infantry": 0, "archer": 0, "cavalry": 0}
var wounded: Array = []  # {infantry, archer, cavalry, back}: soldiers in the infirmary, back on day "back"; they keep their place under the troop cap
var train_level: int = 0
var elite: int = 0  # soldiers trained as elites (training ground Lv3), out of troop_total()
var facilities: Array = []  # {id, level}; one entry per building slot used
var expansions: int = 0
var special_built_year := 0  # year the first special facility was finished (0: none yet)
var special_unpaid := {}  # special facility ids whose upkeep was not paid this season
var festival_year: int = -1  # year of the last festival (one festival a year)
var festival_count: int = 0
var stats := {}  # counters for unlock conditions: invader_wins, flying_wins, scouted_wins, epic_kills, ...
var festival_residents: int = 0  # residents who settled after festivals (순례자의 길)
var outer_state: String = "none"  # none (not built), standing, fallen
var outer_hp: float = 0.0
var outer_safe_since: int = -1  # day the outer wall was built or last rebuilt
var outer_safe_rewarded := false  # the fame for this unbroken stretch was given
var outer_refugees: int = 0  # residents who fled when monsters took the outer wall; back on rebuild
var outer_fall_tax: float = 0.0  # daily tax just before the fall (the rebuild cost is based on it)
var outer_hold_used := false  # 불굴의 요새 holds the outer wall once a run
var outer_built_year: int = 0
var support_trips: Array = []  # {scout, timer, phase}: phase "trip" (to the rear and back) or "injured"
var support_since_fall: int = 0  # support requests since the outer wall last fell
var staff: Array = []  # {id, level, battles, rookie, state ("ok", "injured", "dead", "appointing"), timer}
var cavalry_away: Dictionary = {}  # cavalry sent to a clash: {count, inv, mode, arrive, back, looted}
var year_types: Dictionary = {}  # year -> "war", "normal" or "abundant"
var bard: Dictionary = {}  # this year's visit: {year, type, lines: [{song, text, meaning}], bought: [2, 3]}

var scouts: Array = []  # {id, level, xp, busy}
var missions: Array = []  # {scouts, dir, eff, phase, timer, found, report, lost}
var invasions: Array = []
var pool: Array = []  # card ids in this run's pool
var hand: Array = []  # card ids
var field: Array = []  # {id, enhanced}
var jobs := {"build": {}, "troop": {}}  # {kind, days_left, data}

var pending_battle: Dictionary = {}  # the invasion arriving today
var battle_mods: Dictionary = {}  # active-card effects waiting for the next battle
var loot_mods: Dictionary = {}  # clash loot for the next battle (the captured catapult); not a card
var pending_pack: Array = []  # card ids offered after a battle
var last_report: Array = []  # the chief of staff's battle report, shown with the card pack
var battles_won: int = 0
var unpaid_days: int = 0  # consecutive days the troops went unpaid
var game_over := false
var victory := false
var _event_count := 0
var _next_scout_id := 0


func setup(p_balance: Dictionary, cards: Array, enemies: Array, seed_value: int, pool_ids: Array = [],
		p_difficulty: String = Difficulty.DEFAULT) -> void:
	difficulty = p_difficulty
	balance = Difficulty.apply(p_balance, difficulty)
	for c in cards:
		cards_by_id[c.id] = c
	for e in enemies:
		enemies_by_id[e.id] = e
	rng.seed = seed_value
	merchant_rng.seed = seed_value * 7919 + 13
	peace_rng.seed = seed_value * 104729 + 7
	talk_rng.seed = seed_value * 7919 + 3

	var start: Dictionary = balance.start
	gold = float(start.gold)
	wall_base_max = float(start.wall_max_hp)
	wall_hp = wall_base_max
	for k in troops:
		troops[k] = int(start.troops[k])
	for entry in balance.facilities.rules.start:
		facilities.append({"id": entry.id, "level": int(entry.level)})
	for role in balance.staff.roles:
		if not role.has("facility"):
			staff.append(_new_staff(role.id, false))
	_refresh_residents()
	_sync_scout_count()

	pool = pool_ids.duplicate() if not pool_ids.is_empty() else balance.cards.default_pool.duplicate()
	invasions = Planner.plan(balance, enemies, rng)
	_plan_year_types()
	_log(Loc.t("[b]%s의 성주로 부임했습니다.[/b] 임기는 %d년입니다. 난이도: %s") % [
		Loc.t("요새"), int(balance.term_years), Difficulty.label(balance, difficulty)])
	_bard_visit()


# ---------------------------------------------------------------- calendar

func days_per_year() -> int:
	return int(balance.days_per_season) * int(balance.seasons_per_year)


func add_stat(key: String, amount: int = 1) -> void:
	stats[key] = int(stats.get(key, 0)) + amount


## Everything the unlock conditions look at, in one place.
func unlock_stats() -> Dictionary:
	var out := stats.duplicate()
	out.fame = fame
	out.years = day / days_per_year()
	out.festivals = festival_count
	out.decisive_wins = int(fame_sources.get("decisive", 0)) / max(1, int(balance.fame.decisive))
	out.outer_safe_years = max(int(stats.get("outer_safe_years", 0)), outer_safe_years())
	return out


func add_fame(source: String, amount: int) -> void:
	fame += amount
	fame_sources[source] = int(fame_sources.get(source, 0)) + amount


func year() -> int:
	return day / days_per_year() + 1


func season_index() -> int:
	return (day % days_per_year()) / int(balance.days_per_season)


func day_in_season() -> int:
	return day % int(balance.days_per_season) + 1


func season_name() -> String:
	return [Loc.t("봄"), Loc.t("여름"), Loc.t("가을"), Loc.t("겨울")][season_index()]


## The season's trait (balance.seasons), for today or for day d.
func season_rules(d: int = -1) -> Dictionary:
	if d < 0:
		d = day
	return balance.seasons[(d % days_per_year()) / int(balance.days_per_season)]


func season_mod(key: String, d: int = -1) -> float:
	return float(season_rules(d).effect.get(key, 0.0))


## The season's tax change (autumn); the harvest festival card raises it.
func season_tax_bonus() -> float:
	var pct := season_mod("tax_pct")
	if pct > 0.0:
		pct *= 1.0 + mod("harvest_tax_mult")
	return pct


## The season's troop upkeep change (winter); firewood stores take it away.
func season_upkeep_pct() -> float:
	var pct := season_mod("upkeep_pct")
	if pct > 0.0:
		pct *= max(0.0, 1.0 - mod("winter_upkeep_cut"))
	return pct


## 0 spring .. 3 winter, for day d.
func season_index_at(d: int) -> int:
	return (d % days_per_year()) / int(balance.days_per_season)


## Enemy power change of the season an invasion arrives in, for its faction.
func season_enemy_pct(inv: Dictionary) -> float:
	return season_mod(String(inv.get("faction", "")) + "_power_pct", int(inv.get("day", day)))


## Build days in this season (winter is slower).
func season_days(days: int) -> int:
	return int(ceil(days * (1.0 + season_mod("build_days_pct"))))


func date_text() -> String:
	return Loc.t("%d년 차 %s %d일") % [year(), season_name(), day_in_season()]


# ---------------------------------------------------------------- economy

func field_mod(key: String) -> float:
	var total := 0.0
	for f in field:
		var effect = cards_by_id[f.id].effect
		if effect is Dictionary and effect.has(key):
			total += float(effect[key]) * (float(balance.cards.enhance_mult) if f.enhanced else 1.0)
	return total


## Card field effects plus facility and staff effects.
func mod(key: String) -> float:
	return field_mod(key) + facility_mod(key) + staff_mod(key)


func daily_tax() -> float:
	return residents * float(balance.tax_per_resident_per_day) * (1.0 + mod("tax_pct") + year_tax_bonus() + season_tax_pct + season_tax_bonus())


## An abundant year raises the tax.
func year_tax_bonus() -> float:
	if year_types.get(year(), "") != "abundant":
		return 0.0
	return float(balance.bard.abundant_tax_pct) * (1.0 + mod("abundant_tax_mult"))


## Gold the troops cost per day. With extra_unit, as if 1 more of that unit were hired.
func daily_upkeep(extra_unit: String = "", extra_count: int = 0) -> float:
	var rates: Dictionary = balance.upkeep.per_unit_per_day
	var total := 0.0
	for k in troops:
		total += troops[k] * float(rates[k])
	total += int(cavalry_away.get("count", 0)) * float(rates.cavalry)
	total += elite_count() * float(balance.elite.upkeep_per_day)
	if extra_unit != "":
		total += extra_count * float(rates[extra_unit])
	return total * (1.0 + season_upkeep_pct()) * (1.0 - min(0.9, mod("upkeep_cut")))


func daily_net() -> float:
	return daily_tax() - daily_upkeep()


func _pay_upkeep() -> void:
	var cost := daily_upkeep()
	if gold >= cost:
		gold -= cost
		if unpaid_days > 0:
			_log(Loc.t("병사들의 급료를 다시 지급했습니다."))
		unpaid_days = 0
		return
	gold = 0.0
	if troop_total() == 0:
		return
	unpaid_days += 1
	var u: Dictionary = balance.upkeep
	var grace := int(u.grace_days)
	if unpaid_days <= grace:
		var text := Loc.t("급료를 주지 못했습니다 (%d일째). 사기가 떨어져 공격력 -%d%%.") % [unpaid_days, int(round(morale_penalty() * 100))]
		if unpaid_days == 1:
			_event(Loc.t("[color=#e06c6c][b]국고가 바닥났습니다.[/b][/color] %s %d일이 지나도 급료를 못 주면 탈영이 시작됩니다. 병력을 해산하거나 세금을 늘리세요.") % [text, grace])
		elif unpaid_days == grace:
			_event(Loc.t("[color=#e06c6c]%s 내일부터 탈영이 시작됩니다.[/color]") % text)
		else:
			_log("[color=#e0b36c]%s[/color]" % text)
		return
	var total := troop_total()
	var leaving: int = max(1, ceili(total * float(balance.upkeep.desertion_pct)))
	var left := {"infantry": 0, "archer": 0, "cavalry": 0}
	for i in leaving:
		var biggest := "infantry"
		for k in troops:
			if troops[k] > troops[biggest]:
				biggest = k
		if troops[biggest] == 0:
			break
		troops[biggest] -= 1
		left[biggest] += 1
	var text := Loc.t("급료를 주지 못해 병사 %d명이 탈영했습니다 (보병 %d · 궁수 %d · 기병 %d).") % [
		leaving, left.infantry, left.archer, left.cavalry]
	if unpaid_days == grace + 1:
		_event(Loc.t("[color=#e06c6c][b]탈영이 시작되었습니다.[/b][/color] ") + text)
	else:
		_log("[color=#e0b36c]%s[/color]" % text)


## Attack lost to unpaid wages (0.0 when the troops are paid).
func morale_penalty() -> float:
	var u: Dictionary = balance.upkeep
	return min(float(u.morale_loss_max), unpaid_days * float(u.morale_loss_per_day))


## Sends home a batch of one unit type at once. No refund; it lowers the upkeep right away.
func dismiss(unit: String) -> String:
	if not pending_battle.is_empty():
		return Loc.t("전투 중에는 병력을 해산할 수 없습니다.")
	if troops[unit] <= 0:
		return Loc.t("해산할 %s이(가) 없습니다.") % Loc.t(UNIT_NAMES[unit])
	var n: int = min(int(balance.prep.hire_batch), troops[unit])
	troops[unit] -= n
	elite = min(elite, troop_total())
	_log(Loc.t("%s %d명을 해산했습니다. 하루 유지비 -%.1f.") % [Loc.t(UNIT_NAMES[unit]), n, n * float(balance.upkeep.per_unit_per_day[unit])])
	return ""


func tax_days(n: float) -> float:
	return round(daily_tax() * n)


## Max HP with no lasting damage.
func wall_full() -> float:
	return wall_base_max * (1.0 + mod("wall_max_pct"))


func wall_max() -> float:
	var full := wall_full()
	return max(full * float(balance.wall_scar.min_max_pct), full - wall_scar)


## Share of the full wall lost to lasting damage (0.0 to 1.0).
func wall_scar_pct() -> float:
	return 1.0 - wall_max() / wall_full()


func troop_cap() -> int:
	var cap: Dictionary = balance.troop_cap
	var from_expansions := 0
	for i in expansions:
		from_expansions += int(balance.facilities.rules.expansions[i].troop_cap)
	return int(cap.base) + int(cap.per_year) * year() + int(mod("troop_cap")) + from_expansions


func wounded_total() -> int:
	var n := 0
	for w in wounded:
		n += int(w.infantry) + int(w.archer) + int(w.cavalry)
	return n


## Places left under the troop cap: the wounded in the infirmary keep theirs.
func troop_room() -> int:
	return troop_cap() - troop_total() - wounded_total()


## Infirmary and cathedral together: {wounded_pct_plus, days_minus} or zeros.
func _care_bonus() -> Dictionary:
	if mod("staff_care") > 0.0 and facility_level("cathedral") > 0:
		return balance.facilities.rules.infirmary_cathedral
	return {"wounded_pct_plus": 0.0, "days_minus": 0}


## Share of battle losses that go to the infirmary instead of dying.
func wounded_pct() -> float:
	if mod("wounded_pct") <= 0.0:
		return 0.0
	return min(0.9, mod("wounded_pct") + float(_care_bonus().wounded_pct_plus))


func wound_days() -> int:
	return max(1, int(mod("wound_days")) - int(_care_bonus().days_minus))


## Days an injured advisor needs in the infirmary (no infirmary: no recovery).
func staff_heal_days() -> int:
	return max(1, int(staff_rules().injury_days) - int(mod("staff_injury_days_minus")) - int(_care_bonus().days_minus))


func _progress_wounded() -> void:
	var back := 0
	for w in wounded.duplicate():
		if day >= int(w.back):
			for k in troops:
				troops[k] += int(w[k])
				back += int(w[k])
			wounded.erase(w)
	if back > 0:
		_log(Loc.t("부상병 %d명이 의무소에서 회복해 복귀했습니다.") % back)


## Every soldier on the payroll, cavalry away at a clash included.
func troop_total() -> int:
	return troops.infantry + troops.archer + troops.cavalry + int(cavalry_away.get("count", 0))


# ---------------------------------------------------------------- time

## True when the player must act (battle, card pack, full hand) before time can pass.
func is_blocked() -> bool:
	return game_over or victory or not pending_battle.is_empty() or not pending_pack.is_empty() or not pending_peace.is_empty() \
		or hand.size() > int(balance.cards.hand_max)


func advance_day() -> bool:
	if is_blocked():
		return false
	day += 1
	gold += daily_tax()
	_pay_upkeep()
	if day % int(balance.days_per_season) == 0:
		_season_start()
	_check_outer_safe()
	_progress_jobs()
	_progress_missions()
	_progress_support()
	_progress_staff()
	_progress_wounded()
	_check_rumors()
	_progress_clashes()
	elite = min(elite, troop_total())  # deserters and cavalry lost at a clash take their share of elites
	for inv in invasions:
		if not inv.fought and inv.day == day:
			pending_battle = inv
			_event(Loc.t("[color=#e06c6c][b]%s에서 적이 쳐들어왔습니다![/b][/color] 액티브 카드를 쓰고 전투를 시작하세요.") % Loc.t(DIR_NAMES[inv.dir]))
			_chief_says(advice(inv, true))
			break
	if day >= int(balance.term_years) * days_per_year() and pending_battle.is_empty():
		victory = true
		_event(Loc.t("[b]30년 임기를 무사히 마쳤습니다. 승리![/b]"))
	return true


## Advances until something happens (report, rumor, job done, battle) or max_days pass.
func advance_until_event(max_days: int = 30) -> int:
	var start := _event_count
	var n := 0
	while n < max_days and _event_count == start and advance_day():
		n += 1
	return n


## Skips to the start of the next season unless something happens first.
func skip_season() -> int:
	var start := _event_count
	var target := (day / int(balance.days_per_season) + 1) * int(balance.days_per_season)
	var n := 0
	while day < target and _event_count == start and advance_day():
		n += 1
	return n


# ---------------------------------------------------------------- scouting

func lodge_level() -> int:
	return facility_level("scout_lodge")


func lodge_row() -> Dictionary:
	return {"scouts": int(facility_mod("scouts")), "level_cap": int(facility_mod("scout_level_cap"))}


func _sync_scout_count() -> void:
	while scouts.size() < int(lodge_row().scouts):
		scouts.append({"id": _next_scout_id, "level": 1, "xp": 0, "busy": false})
		_next_scout_id += 1


func idle_scouts() -> Array:
	return scouts.filter(func(s): return not s.busy)


func send_scouts(dir: String, scout_ids: Array) -> String:
	if scout_ids.is_empty() or scout_ids.size() > 2:
		return Loc.t("정찰병은 한 방향에 1~2명 보낼 수 있습니다.")
	var team: Array = []
	for sid in scout_ids:
		var s := _scout(sid)
		if s.is_empty() or s.busy:
			return Loc.t("보낼 수 있는 정찰병이 아닙니다.")
		team.append(s)
	var levels := team.map(func(s): return s.level)
	var eff := Scouting.combined_level(levels)
	var t := scout_trip(dir, eff)
	for s in team:
		s.busy = true
	missions.append({
		"scouts": scout_ids.duplicate(), "levels": levels, "dir": dir, "eff": eff,
		"phase": "out", "timer": int(t.out), "back": int(t.back), "track": int(t.track),
		"found": -1, "report_level": 0, "lost": false,
	})
	var who := Loc.t("정찰병 %d명(합동 Lv%d)") % [team.size(), eff] if team.size() == 2 else Loc.t("Lv%d 정찰병") % eff
	var how := Loc.t("추적 정찰로 ") if int(t.track) >= 0 else ""
	_log(Loc.t("%s을 %s%s으로 보냈습니다. 돌아오기까지 %d일.") % [who, how, Loc.t(DIR_NAMES[dir]), int(t.out) + int(t.back)])
	return ""


## The nearest threat known to come from this direction (a rumor or a report), or -1.
func tracked_threat(dir: String) -> int:
	var best := {}
	for inv in known_threats():
		if inv.day <= day:
			continue
		var here: bool = inv.dir == dir and inv.known >= 0
		if not here and inv.get("event", "") == "pincer" and inv.pincer.dir == dir and int(inv.pincer.known) >= 0:
			here = true
		if here and (best.is_empty() or inv.day < best.day):
			best = inv
	return int(best.id) if not best.is_empty() else -1


## Days out and back for scouts of this level sent this way. Toward a known threat they track it:
## both legs x scout_track_mult (rounded up).
func scout_trip(dir: String, eff: int) -> Dictionary:
	var row: Dictionary = balance.scout_levels[str(eff)]
	var track := tracked_threat(dir)
	if track < 0:
		return {"out": int(row.out), "back": int(row.back), "track": -1}
	var mult := float(balance.get("scout_track_mult", 1.0))
	return {"out": int(ceil(int(row.out) * mult)), "back": int(ceil(int(row.back) * mult)), "track": track}


## What a report of this level shows of the traits: all from Lv2, at Lv1 only the ones seen from afar.
func seen_traits(src: Dictionary, known: int) -> Array:
	if known >= 2:
		return src.traits.duplicate()
	if known == 1:
		var visible: Array = balance.get("scout_visible_traits", [])
		return src.traits.filter(func(x): return x in visible)
	return []


func _scout(sid: int) -> Dictionary:
	for s in scouts:
		if s.id == sid:
			return s
	return {}


func _progress_missions() -> void:
	for m in missions.duplicate():
		m.timer -= 1
		if m.phase == "out" and m.timer <= 0:
			_explore(m)
		elif m.phase == "back" and m.timer <= 0:
			_return_mission(m)


func _explore(m: Dictionary) -> void:
	var row: Dictionary = balance.scout_levels[str(m.eff)]
	var reach := int(row.range) + int(mod("scout_range_plus"))
	var target := {}
	var side := "main"
	var tracked: int = int(m.get("track", -1))
	if tracked >= 0 and not invasions[tracked].fought and int(invasions[tracked].day) > day:
		# Tracking scouts find the threat they were sent after, however far it still is.
		target = invasions[tracked]
		side = "main" if target.dir == m.dir else "pincer"
	for inv in invasions:
		if inv.fought or not target.is_empty():
			continue
		var here := "main" if inv.dir == m.dir else ""
		if here == "" and inv.get("event", "") == "pincer" and inv.pincer.dir == m.dir:
			here = "pincer"
		if here == "":
			continue
		var eta: int = inv.day - day
		if eta > 0 and eta <= reach and (target.is_empty() or inv.day < target.day):
			target = inv
			side = here
	m.phase = "back"
	m.timer = int(m.get("back", row.back))
	if target.is_empty():
		return
	m.found = target.id
	m.side = side
	m.report_level = m.eff
	var death: float = float(row.death) * Scouting.death_multiplier(m.levels) * (1.0 - mod("scout_death_reduce"))
	if rng.randf() < death:
		if m.scouts.size() == 1:
			m.lost = true
		else:
			var dead_index := rng.randi_range(0, 1)
			var dead_id: int = m.scouts[dead_index]
			m.scouts.remove_at(dead_index)
			m.levels.remove_at(dead_index)
			scouts = scouts.filter(func(s): return s.id != dead_id)
			m.report_level = int(m.levels[0])
			m["dead_partner"] = true
	if mod("scout_instant_report") > 0.0 and not m.lost:
		_deliver_report(m)
		m["delivered"] = true


func _return_mission(m: Dictionary) -> void:
	missions.erase(m)
	if m.lost:
		scouts = scouts.filter(func(s): return not s.id in m.scouts)
		_event(Loc.t("[color=#e06c6c]%s으로 간 정찰병이 돌아오지 않았습니다.[/color]") % Loc.t(DIR_NAMES[m.dir]))
		return
	for sid in m.scouts:
		var s := _scout(sid)
		if s.is_empty():
			continue
		s.busy = false
		if m.found >= 0:
			s.xp += 1
			_level_up(s)
	if m.get("dead_partner", false):
		_log(Loc.t("[color=#e06c6c]합동 정찰 중 정찰병 1명이 전사했습니다.[/color]"))
	if m.found < 0:
		_event(Loc.t("정찰병 귀환: %s은 이상 없습니다.") % Loc.t(DIR_NAMES[m.dir]))
	elif not m.get("delivered", false):
		_deliver_report(m)
	else:
		_event(Loc.t("정찰병이 %s에서 돌아왔습니다.") % Loc.t(DIR_NAMES[m.dir]))


func _level_up(s: Dictionary) -> void:
	var cap := int(lodge_row().level_cap)
	var thresholds: Array = balance.scout_xp_for_level
	var lv := 1
	for i in thresholds.size():
		if s.xp >= int(thresholds[i]):
			lv = i + 1
	lv = min(lv, cap)
	if lv > s.level:
		s.level = lv
		_log(Loc.t("정찰병이 Lv%d로 성장했습니다.") % lv)


func _deliver_report(m: Dictionary) -> void:
	var inv: Dictionary = invasions[m.found]
	var lv: int = m.report_level
	if m.get("side", "main") == "pincer":
		inv.pincer.known = max(int(inv.pincer.known), lv)
		_event(Loc.t("[b]정찰 보고 (%s):[/b] %s") % [Loc.t(DIR_NAMES[inv.pincer.dir]), describe_pincer(inv)])
		_chief_says(advice(inv, false))
		return
	if Scouting.reveals_commander(m.levels):
		inv["commander_known"] = true
	inv.known = max(inv.known, lv)
	_event(Loc.t("[b]정찰 보고 (%s):[/b] %s") % [Loc.t(DIR_NAMES[inv.dir]), describe_invasion(inv)])
	_chief_says(advice(inv, false))


func _check_rumors() -> void:
	for inv in invasions:
		if not inv.fought and inv.known < 0 and inv.day - day == int(balance.rumor_days):
			inv.known = 0
			_event(Loc.t("[color=#e0b36c]피난민 소문: %s에서 적이 온다고 합니다. %d일 뒤입니다.[/color]") % [Loc.t(DIR_NAMES[inv.dir]), int(balance.rumor_days)])
		if not inv.fought and inv.get("event", "") == "pincer" and int(inv.pincer.known) < 0 and inv.day - day == int(balance.rumor_days):
			inv.pincer.known = 0
			_event(Loc.t("[color=#e0b36c]피난민 소문: %s에서도 적이 온다고 합니다. %d일 뒤입니다.[/color]") % [Loc.t(DIR_NAMES[inv.pincer.dir]), int(balance.rumor_days)])


func describe_invasion(inv: Dictionary) -> String:
	if inv.get("event", "") == "clash" and not inv.get("clash_done", false) and inv.known >= 1:
		return _describe_clash(inv)
	var text := _describe(inv, inv.known, inv.day - day, inv.dir, inv.get("commander_known", false))
	if inv.get("event", "") == "clash" and inv.known >= 1:
		text = Loc.t("충돌의 승자 · ") + text
	if inv.get("event", "") == "pincer" and inv.known >= 1 and int(inv.pincer.known) >= 1:
		text = Loc.t("협공 (%s에서도 옴) · ") % Loc.t(DIR_NAMES[inv.pincer.dir]) + text
	return text


## The other half of a pincer, from its own direction.
func describe_pincer(inv: Dictionary) -> String:
	var p: Dictionary = inv.pincer
	var text := _describe(p, int(p.known), inv.day - day, p.dir, false)
	if inv.known >= 1 and int(p.known) >= 1:
		text = Loc.t("협공 (%s에서도 옴) · ") % Loc.t(DIR_NAMES[inv.dir]) + text
	return text


func _describe(src: Dictionary, known: int, eta: int, dir: String, commander_known: bool) -> String:
	if known < 0:
		return Loc.t("정보 없음")
	var parts: Array = []
	if known == 0:
		return Loc.t("%s에서 적 접근 중 (%d일 뒤)") % [Loc.t(DIR_NAMES[dir]), eta]
	parts.append(Scouting.size_class(src.count))
	if known == 1:
		var seen: Array = seen_traits(src, known).map(func(x): return Loc.t(TRAIT_NAMES.get(x, x)))
		if not seen.is_empty():
			parts.append(Loc.t("눈에 띄는 특성: ") + ", ".join(seen))
	if known >= 2:
		var t: Array = src.traits.map(func(x): return Loc.t(TRAIT_NAMES.get(x, x)))
		parts.append(Loc.t(FACTION_NAMES[src.faction]))
		parts.append(Loc.t("특성: ") + ", ".join(t))
	if known >= 3:
		parts.append(Loc.t("약 %d명") % src.count)
		parts.append(Loc.t("%d일 뒤 도착") % eta)
	else:
		parts.append(Loc.t("도착 시기 불명확"))
	if commander_known:
		var names: Array = []
		for key in ["epic", "boss"]:
			if src.get(key, "") != "":
				names.append(enemies_by_id[src[key]].name)
		parts.append(Loc.t("지휘관: ") + (", ".join(names) if not names.is_empty() else Loc.t("없음")))
	return " · ".join(parts)


## Scout Lv1: there is a fight. Lv2: both sides roughly. Lv3: their strength and the likely winner.
func _describe_clash(inv: Dictionary) -> String:
	var a: Dictionary = inv.sides[0]
	var b: Dictionary = inv.sides[1]
	if inv.known == 1:
		return Loc.t("충돌: 성 밖에서 두 세력이 서로 싸우려 합니다 · 도착 시기 불명확")
	if inv.known == 2:
		return Loc.t("충돌: %s(%s) vs %s(%s) · 도착 시기 불명확") % [Loc.t(FACTION_NAMES[a.faction]), Scouting.size_class(a.count),
			Loc.t(FACTION_NAMES[b.faction]), Scouting.size_class(b.count)]
	var out := clash_outcome(inv, false)
	var guess := Loc.t("공멸 예상 (침공 취소)") if out.draw else Loc.t("예상 승자 %s (약 %d명 남음)") % [Loc.t(FACTION_NAMES[out.winner.faction]), out.count]
	return Loc.t("충돌: %s 약 %d명 (전력 %d) vs %s 약 %d명 (전력 %d) · %s · 충돌 %d일 뒤, 공격 %d일 뒤") % [
		Loc.t(FACTION_NAMES[a.faction]), a.count, side_power(a), Loc.t(FACTION_NAMES[b.faction]), b.count, side_power(b),
		guess, inv.clash_day - day, inv.day - day]


func known_threats() -> Array:
	return invasions.filter(func(inv): return not inv.fought and inv.day >= day and (inv.known >= 0 \
		or (inv.get("event", "") == "pincer" and int(inv.pincer.known) >= 0)))


# ---------------------------------------------------------------- preparation

func start_repair() -> String:
	if not jobs.build.is_empty():
		return Loc.t("건설 작업이 이미 진행 중입니다.")
	var dmg_pct := 1.0 - wall_hp / wall_max()
	var outer_pct := 1.0 - outer_hp / outer_max() if outer_state == "standing" else 0.0
	if dmg_pct <= 0.0 and outer_pct <= 0.0:
		return Loc.t("성벽이 멀쩡합니다.")
	# One job mends both walls: it takes as long as the worse one and costs for both.
	var p: Dictionary = balance.prep
	var days := int(ceil(max(dmg_pct, outer_pct) * 100.0 / float(p.repair_pct_per_day)))
	days = clamp(days - int(mod("repair_days_minus")), 1, int(p.repair_max_days))
	var tenths: float = ceil(dmg_pct * 10.0) + ceil(outer_pct * 10.0)
	var cost := tax_days(tenths * float(p.repair_cost_tax_days_per_10pct)) * (1.0 - mod("repair_cost_cut"))
	cost = round(cost)
	if gold < cost:
		return Loc.t("골드가 부족합니다 (%d 필요).") % cost
	gold -= cost
	jobs.build = {"kind": "repair", "days_left": days}
	_log(Loc.t("성벽 보수 시작: %d일, %d골드.") % [days, cost])
	return ""


func major_repair_cost() -> float:
	var w: Dictionary = balance.wall_scar
	var cost := tax_days(ceil(wall_scar_pct() * 10.0) * float(w.major_repair_cost_tax_days_per_10pct))
	return round(cost * (1.0 - mod("repair_cost_cut")))


## Restores the max HP lost to lasting damage.
func start_major_repair() -> String:
	if not jobs.build.is_empty():
		return Loc.t("건설 작업이 이미 진행 중입니다.")
	if wall_scar_pct() <= 0.0:
		return Loc.t("성벽에 남은 손상이 없습니다.")
	var cost := major_repair_cost()
	if gold < cost:
		return Loc.t("골드가 부족합니다 (%d 필요).") % cost
	gold -= cost
	add_stat("major_repairs")
	var days := int(balance.wall_scar.major_repair_days)
	jobs.build = {"kind": "major_repair", "days_left": days}
	_log(Loc.t("성벽 대보수 시작: 최대 HP %d%% 복구, %d일, %d골드.") % [int(round(wall_scar_pct() * 100)), days, cost])
	return ""


func start_hire(unit: String) -> String:
	if not jobs.troop.is_empty():
		return Loc.t("병력 준비가 이미 진행 중입니다.")
	if unit == "archer" and mod("hire_archer") <= 0.0:
		return Loc.t("궁수를 고용하려면 사격장이 필요합니다.")
	if unit == "cavalry" and mod("hire_cavalry") <= 0.0:
		return Loc.t("기병을 고용하려면 마구간이 필요합니다.")
	var p: Dictionary = balance.prep
	var n := int(p.hire_batch)
	if n > troop_room():
		return Loc.t("병력 상한(%d)을 넘습니다.") % troop_cap() + (Loc.t(" (의무소의 부상병 %d명 포함)") % wounded_total() if wounded_total() > 0 else "")
	var cost := float(p.hire_cost_per_unit[unit]) * n
	if gold < cost:
		return Loc.t("골드가 부족합니다 (%d 필요).") % cost
	gold -= cost
	var days: int = max(1, int(p.hire_days) - int(mod("troop_days_minus")) - int(mod("hire_days_minus")))
	jobs.troop = {"kind": "hire", "days_left": days, "unit": unit, "count": n}
	_log(Loc.t("%s %d명 고용 시작: %d일, %d골드.") % [Loc.t(UNIT_NAMES[unit]), n, days, cost])
	return ""


func start_train() -> String:
	if not jobs.troop.is_empty():
		return Loc.t("병력 준비가 이미 진행 중입니다.")
	var p: Dictionary = balance.prep
	if train_level >= int(p.train_max_level):
		return Loc.t("훈련이 최고 단계입니다.")
	var cost := tax_days(float(p.train_cost_tax_days))
	if gold < cost:
		return Loc.t("골드가 부족합니다 (%d 필요).") % cost
	gold -= cost
	var days := train_days()
	jobs.troop = {"kind": "train", "days_left": days}
	_log(Loc.t("병력 훈련 시작: %d일, %d골드.") % [days, cost])
	return ""


## Elites (training ground Lv3): a share of the troops that fights harder and costs more.
func elite_count() -> int:
	return min(elite, troop_total())


func elite_share() -> float:
	return float(elite_count()) / max(1, troop_total())


## Ordinary training days (after the training ground and cards), and elites take days_mult times that.
func train_days() -> int:
	var p: Dictionary = balance.prep
	return max(1, int(p.train_days) - int(mod("troop_days_minus")) - int(mod("train_days_minus")))


func elite_days() -> int:
	return ceili(train_days() * float(balance.elite.days_mult))


func elite_check() -> String:
	if mod("elite") <= 0:
		return Loc.t("훈련소 Lv3이 필요합니다.")
	if not jobs.troop.is_empty():
		return Loc.t("병력 준비가 이미 진행 중입니다.")
	if elite_count() >= troop_total():
		return Loc.t("정예병으로 키울 병사가 없습니다.")
	var cost := tax_days(float(balance.elite.cost_tax_days))
	if gold < cost:
		return Loc.t("골드가 부족합니다 (%d 필요).") % cost
	return ""


func start_elite() -> String:
	var why := elite_check()
	if why != "":
		return why
	var cost := tax_days(float(balance.elite.cost_tax_days))
	gold -= cost
	var days := elite_days()
	jobs.troop = {"kind": "elite", "days_left": days}
	_log(Loc.t("정예병 훈련 시작: 병사 %d명, %d일, %d골드.") % [min(int(balance.elite.batch), troop_total() - elite), days, cost])
	return ""


func _progress_jobs() -> void:
	for track in ["build", "troop"]:
		var job: Dictionary = jobs[track]
		if job.is_empty():
			continue
		job.days_left -= 1
		if job.days_left > 0:
			continue
		jobs[track] = {}
		match job.kind:
			"repair":
				wall_hp = wall_max()
				if outer_state == "standing":
					outer_hp = outer_max()
				_event(Loc.t("성벽 보수가 끝났습니다."))
			"major_repair":
				var before := wall_max()
				wall_scar = 0.0
				wall_hp += wall_max() - before
				_event(Loc.t("성벽 대보수가 끝났습니다. 최대 HP %d.") % int(wall_max()))
			"facility":
				_finish_facility(job)
			"expand":
				_finish_expansion()
			"outer":
				_finish_outer()
			"facility_repair":
				facilities[int(job.index)].damaged = false
				_refresh_residents()
				if facilities[int(job.index)].id == "scout_lodge":
					_sync_scout_count()
				_event(Loc.t("%s 수리가 끝났습니다.") % facility_def(facilities[int(job.index)].id).name)
			"hire":
				troops[job.unit] += int(job.count)
				_event(Loc.t("%s %d명이 합류했습니다.") % [Loc.t(UNIT_NAMES[job.unit]), int(job.count)])
			"elite":
				var n: int = min(int(balance.elite.batch), troop_total() - elite)
				elite += n
				add_stat("elite_trainings")
				_event(Loc.t("정예병 훈련 완료: 정예병 %d명 (병력의 %d%%, 전력 +%d%%).") % [elite, int(round(elite_share() * 100)), int(round(elite_share() * float(balance.elite.power_pct) * 100))])
			"train":
				train_level += 1
				_event(Loc.t("훈련 완료: 병력 공격력 +%d%%.") % int(train_level * float(balance.prep.train_atk_per_level) * 100))


# ---------------------------------------------------------------- facilities

func facility_def(id: String) -> Dictionary:
	for group in ["general", "special"]:
		for d in balance.facilities[group]:
			if d.id == id:
				return d
	push_error("Unknown facility: %s" % id)
	return {}


func is_special(id: String) -> bool:
	return balance.facilities.special.any(func(d): return d.id == id)


func facility_level(id: String) -> int:
	var lv := 0
	for f in facilities:
		if f.id == id and not f.get("damaged", false):
			lv = max(lv, int(f.level))
	return lv


## Sum of an effect over the facilities, each at its current level. A special facility whose upkeep
## went unpaid this season gives nothing.
func facility_mod(key: String) -> float:
	var total := 0.0
	for f in facilities:
		if f.get("damaged", false) or special_unpaid.has(f.id):
			continue
		var effect: Dictionary = facility_def(f.id).levels[int(f.level) - 1].get("effect", {})
		total += float(effect.get(key, 0.0))
	return total


func slots() -> int:
	var rules: Dictionary = balance.facilities.rules
	return min(int(rules.max_inner_slots), int(rules.base_slots) + expansions)


## Building slots behind the outer wall: none until it is built and the town has grown past 3 expansions.
func outer_slots() -> int:
	if outer_state == "none" or expansions == 0:
		return 0
	return int(balance.facilities.rules.expansions[expansions - 1].get("outer_slots", 0))


## General facilities in the inner castle. Special facilities have their own places (special_cap), not slots.
func inner_count() -> int:
	return facilities.filter(func(f): return not f.get("outer", false) and not is_special(f.id)).size()


func outer_count() -> int:
	return facilities.filter(func(f): return f.get("outer", false)).size()


func special_cap() -> int:
	var rules: Dictionary = balance.facilities.rules
	if expansions == 0:
		return int(rules.base_special_cap)
	return int(rules.expansions[expansions - 1].special_cap)


func special_count() -> int:
	return facilities.filter(func(f): return is_special(f.id)).size()


func max_expansions() -> int:
	return balance.facilities.rules.expansions.size()


func _refresh_residents() -> void:
	var rules: Dictionary = balance.facilities.rules
	var total := int(rules.base_residents) + int(facility_mod("residents")) + festival_residents + event_residents
	for i in expansions:
		total += int(rules.expansions[i].residents)
	residents = max(0, total - outer_refugees)


## Days and gold to build (index -1) or upgrade facilities[index] of type id.
func facility_cost(id: String, index: int = -1) -> Dictionary:
	var next := 1 if index < 0 else int(facilities[index].level) + 1
	if next > 3:
		return {}
	if is_special(id):
		var row: Dictionary = facility_def(id).levels[next - 1]
		return {"level": next, "days": season_days(int(row.days)), "cost": tax_days(float(row.cost_tax_days))}
	var rules: Dictionary = balance.facilities.rules
	return {"level": next, "days": season_days(int(rules.general_build_days)),
		"cost": tax_days(float(rules.general_cost_tax_days[next - 1]))}


## Why facilities[index] (or a new id when index is -1) cannot be built now; "" if it can.
func facility_check(id: String, index: int = -1, outer: bool = false) -> String:
	if not jobs.build.is_empty():
		return Loc.t("건설 작업이 이미 진행 중입니다.")
	var d := facility_def(id)
	if index >= 0 and facilities[index].get("damaged", false):
		return Loc.t("%s이(가) 파손되었습니다. 먼저 수리하세요.") % d.name
	if index < 0:
		if facility_level(id) > 0 and not d.get("multiple", false):
			return Loc.t("%s은(는) 이미 있습니다. 업그레이드하세요.") % d.name
		if is_special(id):
			if special_count() >= special_cap():
				return Loc.t("특수 시설은 지금 %d개까지 지을 수 있습니다.") % special_cap()
			if expansions < int(d.needs_expansions):
				return Loc.t("%s은(는) 마을을 %d번 확장한 뒤 지을 수 있습니다.") % [d.name, int(d.needs_expansions)]
			if outer:
				return Loc.t("특수 시설은 전용 자리에 지으므로 외성에 지을 수 없습니다.")
		if is_special(id):
			pass  # its own place: the special cap above is the limit
		elif outer:
			if outer_state == "none":
				return Loc.t("외성 자리가 없습니다. 외성을 먼저 지으세요.")
			if outer_state == "fallen":
				return Loc.t("외성 자리가 없습니다. 함락된 외성을 먼저 재건하세요.")
			if outer_count() >= outer_slots():
				return Loc.t("외성 자리가 없습니다 (%d/%d). 마을을 확장하세요.") % [outer_count(), outer_slots()]
		elif inner_count() >= slots():
			return Loc.t("건물 자리가 없습니다 (%d/%d). 마을을 확장하세요.") % [inner_count(), slots()]
	elif int(facilities[index].level) >= 3:
		return Loc.t("%s이(가) 최고 레벨입니다.") % d.name
	var c := facility_cost(id, index)
	if gold < float(c.cost):
		return Loc.t("골드가 부족합니다 (%d 필요).") % c.cost
	return ""


func start_facility(id: String, index: int = -1, outer: bool = false) -> String:
	var why := facility_check(id, index, outer)
	if why != "":
		return why
	var c := facility_cost(id, index)
	gold -= float(c.cost)
	jobs.build = {"kind": "facility", "days_left": int(c.days), "id": id, "index": index, "level": int(c.level), "outer": outer}
	_log(Loc.t("%s Lv%d %s 시작: %d일, %d골드.") % [facility_def(id).name, c.level,
		(Loc.t("외성에 건설") if outer else Loc.t("건설")) if index < 0 else Loc.t("업그레이드"), c.days, c.cost])
	return ""


func _finish_facility(job: Dictionary) -> void:
	var id: String = job.id
	if int(job.index) < 0:
		facilities.append({"id": id, "level": 1, "outer": bool(job.get("outer", false))})
		add_fame("build", int(balance.facilities.rules.build_fame))
	else:
		facilities[int(job.index)].level = int(job.level)
	var d := facility_def(id)
	_refresh_residents()
	if id == "scout_lodge":
		_sync_scout_count()
	if is_special(id) and int(job.level) == 1:
		if special_built_year == 0:
			special_built_year = year()
		_join_special(id)
		var in_pool := pool.filter(func(cid): return cards_by_id[cid].facility == id).size()
		_event(Loc.t("[b]%s 완공.[/b] 풀에 넣은 %s 카드 %d장을 쓸 수 있습니다. 계절마다 유지비 세금 %d일치.") % [
			d.name, d.school, in_pool, int(d.upkeep_tax_days_per_season)])
		return
	var text: String = d.levels[int(job.level) - 1].get("text", "")
	_event(Loc.t("[b]%s Lv%d 완공.[/b] %s") % [d.name, int(job.level), text])


func start_expansion() -> String:
	if not jobs.build.is_empty():
		return Loc.t("건설 작업이 이미 진행 중입니다.")
	if expansions >= max_expansions():
		return Loc.t("마을을 최대(%d번)까지 확장했습니다.") % max_expansions()
	var row: Dictionary = balance.facilities.rules.expansions[expansions]
	var cost := tax_days(float(row.cost_tax_days))
	if gold < cost:
		return Loc.t("골드가 부족합니다 (%d 필요).") % cost
	gold -= cost
	var days := season_days(int(row.days))
	jobs.build = {"kind": "expand", "days_left": days}
	_log(Loc.t("마을 %d차 확장 시작: %d일, %d골드.") % [expansions + 1, days, cost])
	return ""


func expansion_cost() -> float:
	if expansions >= max_expansions():
		return -1.0
	return tax_days(float(balance.facilities.rules.expansions[expansions].cost_tax_days))


func _finish_expansion() -> void:
	var row: Dictionary = balance.facilities.rules.expansions[expansions]
	expansions += 1
	add_fame("expand", int(balance.facilities.rules.build_fame))
	_refresh_residents()
	var where := Loc.t("건물 자리 %d") % slots()
	if row.has("outer_slots"):
		where = Loc.t("외성 자리 %d") % outer_slots() if outer_state != "none" else Loc.t("외성이 없어 건물 자리는 늘지 않음")
	_event(Loc.t("[b]마을 %d차 확장 완료.[/b] %s, 주민 +%d, 병력 상한 +%d, 특수 시설 %d개까지.") % [
		expansions, where, int(row.residents), int(row.troop_cap), special_cap()])
	if expansions == int(outer_rules().needs_expansions) and outer_state == "none":
		_log(Loc.t("이제 외성을 지을 수 있습니다."))


# ---------------------------------------------------------------- outer wall

func outer_rules() -> Dictionary:
	return balance.facilities.rules.outer_wall


func outer_max() -> float:
	return wall_base_max * float(outer_rules().max_hp_pct) * (1.0 + mod("outer_wall_max_pct"))


## Whole years the outer wall has stood since it was built or last rebuilt (0 when it is not standing).
func outer_safe_years() -> int:
	if outer_state != "standing":
		return 0
	return (day - outer_safe_since) / days_per_year()


## Days and gold to build the outer wall, or to rebuild it after a fall.
func outer_cost() -> Dictionary:
	var o := outer_rules()
	if outer_state == "fallen":
		var days: int = max(1, int(o.rebuild_days) - int(mod("outer_rebuild_days_minus")))
		return {"days": days, "cost": round(outer_fall_tax * float(o.rebuild_cost_tax_days)), "rebuild": true}
	return {"days": int(o.build_days), "cost": tax_days(float(o.cost_tax_days)), "rebuild": false}


## Why the outer wall cannot be built or rebuilt now; "" if it can.
func outer_check() -> String:
	if outer_state == "standing":
		return Loc.t("외성이 이미 있습니다.")
	if not jobs.build.is_empty():
		return Loc.t("건설 작업이 이미 진행 중입니다.")
	var need := int(outer_rules().needs_expansions)
	if outer_state == "none" and expansions < need:
		return Loc.t("외성은 마을을 %d번 확장한 뒤 지을 수 있습니다 (지금 %d번).") % [need, expansions]
	var c := outer_cost()
	if gold < float(c.cost):
		return Loc.t("골드가 부족합니다 (%d 필요).") % c.cost
	return ""


func start_outer() -> String:
	var why := outer_check()
	if why != "":
		return why
	var c := outer_cost()
	gold -= float(c.cost)
	jobs.build = {"kind": "outer", "days_left": int(c.days), "rebuild": c.rebuild}
	_log(Loc.t("외성 %s 시작: %d일, %d골드.") % [Loc.t("재건") if c.rebuild else Loc.t("건설"), c.days, c.cost])
	return ""


func _finish_outer() -> void:
	var o := outer_rules()
	var rebuilt := outer_state == "fallen"
	outer_state = "standing"
	outer_hp = outer_max()
	outer_safe_since = day
	outer_safe_rewarded = false
	if rebuilt:
		var back := outer_refugees
		outer_refugees = 0
		_refresh_residents()
		add_stat("outer_rebuilds")
		var how := Loc.t("후방 지원을 받아 재건했습니다.")
		if support_since_fall == 0:
			add_fame("outer_rebuild", int(o.fame_rebuild))
			how = Loc.t("지원 요청 없이 스스로 재건해 명성 +%d.") % int(o.fame_rebuild)
		var damaged := facilities.filter(func(f): return f.get("damaged", false)).size()
		_event(Loc.t("[b]외성 재건 완료.[/b] %s%s%s") % [how,
			Loc.t(" 피난민 %d명이 돌아왔습니다.") % back if back > 0 else "",
			Loc.t(" 파손된 시설 %d곳은 하나씩 수리해야 합니다.") % damaged if damaged > 0 else ""])
		return
	add_stat("outer_built")
	outer_built_year = year()
	add_fame("outer", int(o.fame_build))
	_event(Loc.t("[b]외성 완공.[/b] 외성 HP %d, 명성 +%d. 외성이 서 있는 동안 전투 피해를 먼저 받습니다. 계절마다 유지비 세금 %d일치, 외성 자리 %d.") % [
		int(outer_max()), int(o.fame_build), int(o.upkeep_tax_days_per_season), outer_slots()])


func _check_outer_safe() -> void:
	if outer_state != "standing":
		return
	var years := outer_safe_years()
	if years > int(stats.get("outer_safe_years", 0)):
		stats.outer_safe_years = years
	var o := outer_rules()
	if not outer_safe_rewarded and years >= int(o.safe_years):
		outer_safe_rewarded = true
		add_fame("outer_safe", int(o.fame_safe))
		_event(Loc.t("[b]외성 무함락 %d년.[/b] 명성 +%d.") % [int(o.safe_years), int(o.fame_safe)])


func facility_repair_cost() -> Dictionary:
	var o := outer_rules()
	return {"days": int(o.facility_repair_days), "cost": tax_days(float(o.facility_repair_cost_tax_days))}


func facility_repair_check(index: int) -> String:
	if index < 0 or index >= facilities.size() or not facilities[index].get("damaged", false):
		return Loc.t("수리할 시설이 아닙니다.")
	if facilities[index].get("outer", false) and outer_state != "standing":
		return Loc.t("외성을 먼저 재건해야 수리할 수 있습니다.")
	if not jobs.build.is_empty():
		return Loc.t("건설 작업이 이미 진행 중입니다.")
	var c := facility_repair_cost()
	if gold < float(c.cost):
		return Loc.t("골드가 부족합니다 (%d 필요).") % c.cost
	return ""


func start_facility_repair(index: int) -> String:
	var why := facility_repair_check(index)
	if why != "":
		return why
	var c := facility_repair_cost()
	gold -= float(c.cost)
	jobs.build = {"kind": "facility_repair", "days_left": int(c.days), "index": index}
	_log(Loc.t("%s 수리 시작: %d일, %d골드.") % [facility_def(facilities[index].id).name, c.days, c.cost])
	return ""


## While the outer wall stands, the battle's damage share hits it first. Returns the damage
## that reaches the inner wall.
func _hit_outer(inv: Dictionary, share: float) -> float:
	var o := outer_rules()
	var omax := outer_max()
	var mult := float(o.get("damage_mult", 1.0))
	var dmg := share * mult * omax
	add_stat("outer_battles")
	if dmg < outer_hp:
		outer_hp -= dmg
		_log(Loc.t("외성이 피해 %d를 막았습니다 (외성 %d / %d).") % [int(dmg), int(outer_hp), int(omax)])
		return 0.0
	if field_mod("outer_hold_once") > 0.0 and not outer_hold_used:
		outer_hold_used = true
		outer_hp = omax * float(o.hold_hp_pct)
		_event(Loc.t("[color=#e0b36c][b]불굴의 요새![/b][/color] 무너지던 외성이 HP %d%%로 버텼습니다 (한 판에 한 번).") % int(float(o.hold_hp_pct) * 100))
		return 0.0
	var left: float = share - outer_hp / (omax * mult)
	outer_hp = 0.0
	_outer_fall(inv)
	return max(0.0, left) * wall_max() * float(o.spill_to_inner)


func _outer_fall(inv: Dictionary) -> void:
	var o := outer_rules()
	outer_fall_tax = daily_tax()
	outer_state = "fallen"
	support_since_fall = 0
	add_stat("outer_falls")
	var broken: Array = []
	for f in facilities:
		if f.get("outer", false) and not f.get("damaged", false):
			f["damaged"] = true
			broken.append("%s Lv%d" % [facility_def(f.id).name, int(f.level)])
	_refresh_residents()
	var harm := ""
	if inv.faction == "monster":
		outer_refugees = int(round(residents * float(o.monster_refugees)))
		_refresh_residents()
		harm = Loc.t("몬스터를 피해 주민 %d명이 피난을 떠났습니다 (외성을 재건하면 돌아옵니다).") % outer_refugees
	else:
		var taken: float = round(gold * float(o.invader_plunder))
		gold -= taken
		harm = Loc.t("침략군이 국고에서 %d골드를 약탈했습니다.") % taken
	var c := outer_cost()
	_event(Loc.t("[color=#e06c6c][b]외성이 함락되었습니다.[/b][/color] 남은 병력이 내성으로 후퇴했습니다. %s%s 재건: %d일, %d골드.%s") % [
		harm, Loc.t(" 파손된 시설: ") + ", ".join(broken) + "." if not broken.is_empty() else "", int(c.days), int(c.cost),
		Loc.t(" 정찰병을 후방으로 보내 지원을 요청할 수 있습니다 (%d번 남음).") % support_left() if support_left() > 0 else ""])


# ---------------------------------------------------------------- support from the rear

func support_rules() -> Dictionary:
	return balance.support


func support_left() -> int:
	return int(support_rules().max_requests) - int(stats.get("support_requests", 0))


## Added to every support roll: -fall_penalty for each time the outer wall fell, plus cards.
func support_roll_bonus() -> int:
	return -int(support_rules().fall_penalty) * int(stats.get("outer_falls", 0)) + int(mod("support_roll_plus"))


## Why support cannot be requested now; "" if it can. need_scout is false for the card that needs no scout.
func support_check(need_scout: bool = true) -> String:
	if mod("no_support") > 0.0:
		return Loc.t("자급자족이 필드에 있어 지원을 요청할 수 없습니다.")
	if outer_state != "fallen":
		return Loc.t("후방 지원은 외성이 함락된 동안에만 요청할 수 있습니다.")
	if support_left() <= 0:
		return Loc.t("지원 요청은 한 판에 %d번까지입니다.") % int(support_rules().max_requests)
	if not pending_battle.is_empty():
		return Loc.t("전투 중에는 지원을 요청할 수 없습니다.")
	if need_scout:
		if scouts.is_empty():
			return Loc.t("후방으로 보낼 정찰병이 없습니다.")
		if idle_scouts().is_empty():
			return Loc.t("쉬고 있는 정찰병이 없습니다.")
	return ""


func request_support() -> String:
	var why := support_check()
	if why != "":
		return why
	var scout: Dictionary = idle_scouts()[0]
	scout.busy = true
	_begin_request()
	var days := int(support_rules().trip_days)
	support_trips.append({"scout": scout.id, "timer": days, "phase": "trip"})
	_log(Loc.t("Lv%d 정찰병을 후방으로 보내 지원을 요청했습니다. 돌아오기까지 %d일 (남은 요청 %d번, 난수 보정 %+d).") % [
		int(scout.level), days, support_left(), support_roll_bonus()])
	return ""


func _begin_request() -> void:
	add_stat("support_requests")
	support_since_fall += 1


func _progress_support() -> void:
	for t in support_trips.duplicate():
		t.timer -= 1
		if t.timer > 0:
			continue
		if t.phase == "trip":
			_apply_support(_support_result(0), t)
		else:
			support_trips.erase(t)
			var s := _scout(int(t.scout))
			if not s.is_empty():
				s.busy = false
			_log(Loc.t("다친 정찰병이 회복했습니다."))


## Rolls a support request: the roll, the total with the bonus and the matching row.
func _support_result(extra: int) -> Dictionary:
	var r := support_rules()
	var roll := rng.randi_range(int(r.roll_min), int(r.roll_max))
	var value := roll + support_roll_bonus() + extra
	var row: Dictionary = r.rows[0]
	if value >= int(r.roll_min):
		for candidate in r.rows:
			if value <= int(candidate.max):
				row = candidate
				break
	return {"roll": roll, "value": value, "row": row}


## Pays out a support result. trip is the scout's trip ({} for the card that needs no scout).
func _apply_support(res: Dictionary, trip: Dictionary) -> void:
	var row: Dictionary = res.row
	var amount: float = round(outer_fall_tax * float(row.tax_days))
	gold += amount
	if amount > 0.0:
		add_stat("support_received")
	var scout_text := ""
	if not trip.is_empty():
		var s := _scout(int(trip.scout))
		match String(row.get("scout", "")):
			"lost":
				support_trips.erase(trip)
				scouts = scouts.filter(func(x): return x.id != int(trip.scout))
				scout_text = Loc.t(" 정찰병은 돌아오지 않았습니다.")
				var cap := staff_member("scout_captain")
				if not cap.is_empty() and cap.state == "ok" and rng.randf() < float(staff_role("scout_captain").support_lost_missing) * staff_death_mult():
					cap.state = "dead"
					add_stat("staff_deaths")
					scout_text += Loc.t(" [color=#e06c6c]함께 갔던 정찰대장도 실종되었습니다.[/color]")
			"injured":
				trip.phase = "injured"
				trip.timer = int(support_rules().injured_days)
				scout_text = Loc.t(" 정찰병이 다쳐서 %d일 뒤에 다시 나갈 수 있습니다.") % int(support_rules().injured_days)
			_:
				support_trips.erase(trip)
				if not s.is_empty():
					s.busy = false
	var got := Loc.t("%s: %d골드 (함락 전 세금 %d일치).") % [row.text, amount, int(row.tax_days)] if amount > 0.0 else Loc.t("지원을 받지 못했습니다.")
	_event(Loc.t("[b]후방 지원[/b] — 난수 %d%s = %d. %s%s") % [int(res.roll),
		" %+d" % (int(res.value) - int(res.roll)) if int(res.value) != int(res.roll) else "", int(res.value), got, scout_text])


func festival_cost() -> float:
	var rules: Dictionary = balance.facilities.rules.festival
	var cut: float = min(mod("festival_cost_cut"), float(rules.max_cost_cut))
	return round(tax_days(float(rules.cost_tax_days)) * (1.0 - cut))


func festival_fame() -> int:
	return int(balance.facilities.rules.festival.fame) + int(mod("festival_fame"))


## Why a festival cannot be held now, or "" when it can.
func festival_check() -> String:
	if facility_mod("festival") <= 0.0:
		return Loc.t("축제를 열려면 광장이 필요합니다.")
	if festival_year == year():
		return Loc.t("축제는 한 해에 한 번 열 수 있습니다 (%d년 차에 다시).") % (year() + 1)
	if not pending_battle.is_empty():
		return Loc.t("전투 중에는 축제를 열 수 없습니다.")
	if gold < festival_cost():
		return Loc.t("골드가 부족합니다 (%d 필요).") % festival_cost()
	return ""


func hold_festival() -> String:
	var why := festival_check()
	if why != "":
		return why
	var cost := festival_cost()
	gold -= cost
	festival_year = year()
	festival_count += 1
	var gained := festival_fame()
	add_fame("festival", gained)
	var settled := int(mod("festival_residents"))
	var extra := ""
	if settled > 0:
		festival_residents += settled
		_refresh_residents()
		extra = Loc.t(" 축제를 보러 온 순례자 %d명이 마을에 정착했습니다.") % settled
	_log(Loc.t("축제를 열었습니다. %d골드, 명성 +%d.%s") % [cost, gained, extra])
	return ""


func _season_start() -> void:
	season_tax_pct = 0.0
	_log(Loc.t("[b]%s[/b]이 왔습니다. %s") % [season_name(), season_rules().text])
	if season_index() == 0:
		_bard_visit()
	_merchant_visit()
	if scouts.size() < int(lodge_row().scouts):
		# Lost scouts are replaced by level 1 recruits at the start of each season.
		_sync_scout_count()
		_log(Loc.t("새 정찰병이 합류했습니다 (Lv1)."))
	if outer_state == "standing":
		var o := outer_rules()
		var upkeep := tax_days(float(o.upkeep_tax_days_per_season))
		if gold >= upkeep:
			gold -= upkeep
			_log(Loc.t("외성 유지비 %d골드를 냈습니다.") % upkeep)
		else:
			var lost := outer_max() * float(o.unpaid_hp_loss)
			outer_hp = max(1.0, outer_hp - lost)
			_event(Loc.t("[color=#e0b36c]외성 유지비 %d골드를 내지 못해 외성이 허물어졌습니다 (HP -%d).[/color]") % [upkeep, int(lost)])
	special_unpaid = {}
	for f in facilities:
		if not is_special(f.id):
			continue
		var d := facility_def(f.id)
		var cost := tax_days(float(d.upkeep_tax_days_per_season))
		if gold >= cost:
			gold -= cost
			_log(Loc.t("%s 유지비 %d골드를 냈습니다.") % [d.name, cost])
		else:
			special_unpaid[f.id] = true
			add_stat("special_unpaid_seasons")
			_event(Loc.t("[color=#e0b36c]%s 유지비 %d골드를 내지 못했습니다. 이번 계절에는 %s 카드를 쓸 수 없습니다.[/color]") % [d.name, cost, d.school])
	_peace_event()


# ---------------------------------------------------------------- peaceful-season events

## True when no invasion is planned between today and the end of this season.
func season_is_peaceful() -> bool:
	var end := (day / int(balance.days_per_season) + 1) * int(balance.days_per_season)
	for inv in invasions:
		if not inv.fought and inv.day >= day and inv.day < end:
			return false
	return true


## At the start of a season with no invasion: maybe one event (its own random stream).
func _peace_event() -> void:
	var rules: Dictionary = balance.peace_events
	if year() < int(rules.from_year) or not season_is_peaceful():
		return
	if peace_rng.randf() >= float(rules.chance):
		return
	var year_w: Dictionary = rules.year_weight.get(year_types.get(year(), "normal"), {})
	var picks: Array = []
	var total := 0.0
	for e in rules.events:
		if troop_total() < int(e.get("min_troops", 0)):
			continue
		var w := float(e.weight) * float(year_w.get(e.kind, 1.0))
		picks.append([e, w])
		total += w
	var roll := peace_rng.randf() * total
	var ev: Dictionary = picks[-1][0]
	for p in picks:
		roll -= p[1]
		if roll < 0.0:
			ev = p[0]
			break
	add_stat("peace_events")
	add_stat("peace_" + String(ev.id))
	var color := "#8fd18f" if ev.kind == "good" else "#e0b36c"
	if ev.has("options"):
		pending_peace = ev
		_event(Loc.t("[color=%s][b]%s[/b][/color] — %s 어떻게 할지 고르세요.") % [color, ev.name, ev.text])
		return
	var said := _apply_peace(ev.effect)
	_event("[color=%s][b]%s[/b][/color] — %s %s%s" % [color, ev.name, ev.text, ev.result, said])


## Why an option of the waiting event cannot be picked ("" when it can).
func peace_option_check(index: int) -> String:
	if pending_peace.is_empty() or index < 0 or index >= pending_peace.options.size():
		return Loc.t("고를 사건이 없습니다.")
	var o: Dictionary = pending_peace.options[index]
	var cost := peace_option_cost(index)
	if cost > 0.0 and gold < cost:
		return Loc.t("골드가 부족합니다 (%d 필요).") % cost
	if o.has("needs_cavalry") and troops.cavalry < int(o.needs_cavalry):
		return Loc.t("성에 기병이 %d명 이상 있어야 합니다.") % int(o.needs_cavalry)
	if o.has("hire") and int(o.hire.count) > troop_room():
		return Loc.t("병력 상한(%d)을 넘습니다.") % troop_cap()
	return ""


## Gold an option of the waiting event costs up front.
func peace_option_cost(index: int) -> float:
	var o: Dictionary = pending_peace.options[index]
	var cost := tax_days(float(o.get("cost_tax_days", 0.0)) * (1.0 - min(0.9, mod("event_cost_cut"))))
	if o.has("hire"):
		cost += round(float(balance.prep.hire_cost_per_unit[o.hire.unit]) * int(o.hire.count) * float(o.hire.cost_mult))
	return cost


func choose_peace(index: int) -> String:
	var why := peace_option_check(index)
	if why != "":
		return why
	var ev := pending_peace
	var o: Dictionary = ev.options[index]
	gold -= peace_option_cost(index)
	pending_peace = {}
	add_stat("peace_%s_%d" % [ev.id, index])
	var said := _apply_peace(o)
	_log("%s: [b]%s[/b] — %s%s" % [ev.name, o.label, o.result, said])
	return ""


## Applies an event's effect or a picked option; returns extra detail for the log.
func _apply_peace(e: Dictionary) -> String:
	var said := ""
	if e.has("gold_tax_days"):
		var amount := tax_days(float(e.gold_tax_days))
		if amount < 0.0:
			amount = -min(gold, -amount)
		gold += amount
		said += Loc.t(" (골드 %+d)") % amount
	if e.has("fame"):
		add_fame("event", int(e.fame))
		said += Loc.t(" (명성 +%d)") % int(e.fame)
	if e.has("season_tax_pct"):
		season_tax_pct += float(e.season_tax_pct)
	if e.has("troop_loss_pct"):
		var pct := float(e.troop_loss_pct)
		if e.get("heal", false):
			pct *= max(0.0, 1.0 - min(0.9, mod("heal_losses_pct") + wounded_pct()))
		var n: int = max(1, int(round(troop_total() * pct))) if pct > 0.0 else 0
		var lost := _lose_troops(n)
		said += Loc.t(" (병사 -%d)") % lost
	if e.has("cavalry_loss_pct"):
		var n := int(round(troops.cavalry * float(e.cavalry_loss_pct)))
		troops.cavalry -= n
		said += Loc.t(" (기병 -%d)") % n
	if e.has("wall_dmg_pct"):
		var dmg := wall_max() * float(e.wall_dmg_pct)
		wall_hp = max(1.0, wall_hp - dmg)
		said += Loc.t(" (성벽 -%d)") % int(dmg)
	if e.has("residents"):
		event_residents += int(e.residents) + int(mod("migrant_residents_plus"))
		_refresh_residents()
	if e.has("hire"):
		troops[e.hire.unit] += int(e.hire.count)
	elite = min(elite, troop_total())
	return said


## Takes n soldiers away, from the biggest unit first; returns how many left.
func _lose_troops(n: int) -> int:
	var lost := 0
	for i in n:
		var biggest := "infantry"
		for k in troops:
			if troops[k] > troops[biggest]:
				biggest = k
		if troops[biggest] == 0:
			break
		troops[biggest] -= 1
		lost += 1
	return lost


# ---------------------------------------------------------------- wandering merchant

## Market Lv3: each season a merchant brings a pack's worth of cards; one can be bought that season.
func _merchant_visit() -> void:
	merchant = []
	if mod("merchant") <= 0:
		return
	var pool_cards: Array = pool.map(func(id): return cards_by_id[id])
	merchant = CardPack.draw(pool_cards, balance, year(), merchant_rng)
	if not merchant.is_empty():
		_event(Loc.t("떠돌이 상인이 찾아왔습니다: %s. 이번 계절에 1장을 살 수 있습니다.") % ", ".join(merchant.map(func(id): return cards_by_id[id].name)))


func merchant_price(card_id: String) -> float:
	return tax_days(float(balance.cards.sell_tax_days[cards_by_id[card_id].rarity]) * float(balance.merchant.price_mult))


func merchant_check(card_id: String) -> String:
	if not card_id in merchant:
		return Loc.t("상인이 그 카드를 갖고 있지 않습니다.")
	var price := merchant_price(card_id)
	if gold < price:
		return Loc.t("골드가 부족합니다 (%d 필요).") % price
	return ""


func buy_from_merchant(card_id: String) -> String:
	var why := merchant_check(card_id)
	if why != "":
		return why
	var price := merchant_price(card_id)
	gold -= price
	merchant = []
	hand.append(card_id)
	add_stat("merchant_buys")
	_log(Loc.t("떠돌이 상인에게서 [b]%s[/b]을(를) 샀습니다 (-%d골드). 상인이 떠났습니다.") % [cards_by_id[card_id].name, price])
	if hand.size() > int(balance.cards.hand_max):
		_log(Loc.t("[color=#e0b36c]손에 든 카드가 %d장을 넘습니다. 1장을 판매하세요.[/color]") % int(balance.cards.hand_max))
	return ""


# ---------------------------------------------------------------- bard

const YEAR_NAMES := {"war": "전쟁의 해", "normal": "평범한 해", "abundant": "풍요의 해"}
const FACTION_SONG_NAMES := {"monster": "몬스터", "invader": "침략군", "both": "몬스터와 침략군 양쪽", "none": "침공 없음"}
const TIMING_NAMES := {"first": "상반기 (봄·여름)", "second": "하반기 (가을·겨울)", "both": "상반기와 하반기 모두", "none": "침공 없음"}


func bard_rules() -> Dictionary:
	return balance.bard


func _plan_year_types() -> void:
	var b := bard_rules()
	for y in range(1, int(balance.term_years) + 1):
		var n := _year_invasions(y).size()
		if n >= int(b.war_min_invasions):
			year_types[y] = "war"
		elif n == 1 or rng.randf() >= float(b.abundant_chance):
			year_types[y] = "normal"
		else:
			year_types[y] = "abundant"


func _year_invasions(y: int) -> Array:
	return invasions.filter(func(inv): return int(inv.year) == y)


func bard_accuracy() -> float:
	var b := bard_rules()
	var base := float(b.accuracy_by_tavern[facility_level("mess_hall")])
	return min(float(b.max_accuracy), base + mod("bard_accuracy_plus"))


func bard_tier() -> Dictionary:
	var tier: Dictionary = bard_rules().tiers[0]
	for t in bard_rules().tiers:
		if fame >= int(t.min_fame):
			tier = t
	return tier


## The truth for one song: the year type (1), who invades (2) or when (3).
func _song_truth(song: int, y: int) -> String:
	if song == 1:
		return year_types.get(y, "normal")
	var list := _year_invasions(y)
	if list.is_empty():
		return "none"
	if song == 2:
		var factions := {}
		for inv in list:
			factions[inv.faction] = true
			for sd in inv.get("sides", []):
				factions[sd.faction] = true
			if inv.has("pincer"):
				factions[inv.pincer.faction] = true
		return "both" if factions.size() > 1 else factions.keys()[0]
	var halves := {}
	for inv in list:
		halves["first" if (int(inv.day) % days_per_year()) / int(balance.days_per_season) < 2 else "second"] = true
	return "both" if halves.size() > 1 else halves.keys()[0]


## What the bard sings: the truth, or with (1 - accuracy) a neighbouring answer.
## A wrong year type is one step off (war <-> normal <-> abundant), so "abundant" is never a war year.
func _sing(song: int, truth: String) -> String:
	if rng.randf() < bard_accuracy():
		return truth
	if song == 1:
		if truth == "normal":
			return "war" if rng.randf() < 0.5 else "abundant"
		return "normal"
	var options: Array = (["monster", "invader", "both", "none"] if song == 2 else ["first", "second", "both", "none"]).filter(func(o): return o != truth)
	return options[rng.randi_range(0, options.size() - 1)]


func _bard_visit() -> void:
	var y := year()
	var lyr: Dictionary = bard_rules().lyrics
	var said := _sing(1, _song_truth(1, y))
	var verses: Array = (lyr[said] as Array).filter(func(v): return not v in sung_verses)
	if verses.is_empty():
		verses = lyr[said]
	rng.randi_range(0, 1)  # the draw the old two-verse pick made, so the game's random stream stays exactly the same
	var text: String = verses[talk_rng.randi_range(0, verses.size() - 1)]
	sung_verses.append(text)
	var list := _year_invasions(y)
	if said != "abundant" and not list.is_empty() and rng.randf() < float(bard_rules().hint_chance):
		var dir: String = list[0].dir
		if rng.randf() >= bard_accuracy():
			var others: Array = DIRS.filter(func(d): return d != dir)
			dir = others[rng.randi_range(0, others.size() - 1)]
		text += ". " + _pick(lyr.hint) % Loc.t(DIR_NAMES[dir])
	bard = {"year": y, "type": said, "lines": [{"song": 1, "text": text, "meaning": Loc.t(YEAR_NAMES[said])}], "bought": []}
	var tier := bard_tier()
	_event(Loc.t("[color=#c9a0dc][b]%s의 노래[/b][/color] (%d년 차 봄, 정확도 %d%%): \"%s\" — %s") % [
		tier.name, y, int(round(bard_accuracy() * 100)), text, Loc.t(YEAR_NAMES[said])])
	for inv in list:
		if inv.boss != "":
			var line: String = _pick(lyr.boss.get(inv.boss, ""))
			bard.lines.append({"song": 0, "text": line, "meaning": Loc.t("보스가 오는 해")})
			_event(Loc.t("[color=#c9a0dc][b]음유시인의 특별한 노래:[/b][/color] \"%s\" — 올해는 보스가 옵니다.") % line)


func song_cost(song: int) -> float:
	var free := int(bard_tier().free_songs)
	if mod("bard_free") > 0.0 or song - 1 <= free:
		return 0.0
	return tax_days(float(bard_rules().song_tax_days[str(song)]))


func song_check(song: int) -> String:
	if bard.is_empty() or int(bard.year) != year() or season_index() != 0:
		return Loc.t("음유시인은 봄에만 머뭅니다.")
	if song in bard.bought:
		return Loc.t("올해는 이미 들은 노래입니다.")
	if song == 3 and not 2 in bard.bought:
		return Loc.t("두 번째 곡을 먼저 들어야 합니다.")
	if gold < song_cost(song):
		return Loc.t("골드가 부족합니다 (%d 필요).") % song_cost(song)
	return ""


func buy_song(song: int) -> String:
	var why := song_check(song)
	if why != "":
		return why
	var cost := song_cost(song)
	gold -= cost
	bard.bought.append(song)
	var said := _sing(song, _song_truth(song, year()))
	var lyr: Dictionary = bard_rules().lyrics
	var text: String = _pick(lyr["faction" if song == 2 else "timing"][said])
	var meaning: String = Loc.t("침공하는 쪽: ") + Loc.t(FACTION_SONG_NAMES[said]) if song == 2 else Loc.t("침공 시기: ") + Loc.t(TIMING_NAMES[said])
	bard.lines.append({"song": song, "text": text, "meaning": meaning})
	add_stat("bard_songs")
	_event(Loc.t("[color=#c9a0dc][b]%s 곡[/b][/color]%s: \"%s\" — %s") % [
		Loc.t("두 번째") if song == 2 else Loc.t("세 번째"), Loc.t(" (%d골드)") % cost if cost > 0.0 else Loc.t(" (무료)"), text, meaning])
	return ""


# ---------------------------------------------------------------- clash and pincer

func double_rules() -> Dictionary:
	return balance.double_events


func side_power(sd: Dictionary) -> float:
	var b: Dictionary = balance.battle
	return float(sd.count) * float(b.enemy_unit_power) + (Battle.epic_power(self, int(sd.count)) if sd.get("epic", "") != "" else 0.0)


## Who wins the clash and with how many. intervened: our cavalry joined the fight.
func clash_outcome(inv: Dictionary, intervened: bool) -> Dictionary:
	var de := double_rules()
	var a: Dictionary = inv.sides[0]
	var b: Dictionary = inv.sides[1]
	var w: Dictionary = a if side_power(a) >= side_power(b) else b
	var l: Dictionary = b if w == a else a
	var wp := side_power(w)
	var lp := side_power(l)
	var within := float(de.intervene_draw_within) if intervened else float(de.draw_within)
	var left := wp - lp * float(de.winner_left_mult)
	if intervened:
		left *= 1.0 - float(de.intervene.winner_extra_cut)
	var frac: float = clamp(left / max(wp, 1.0), 0.0, 1.0)
	return {"winner": w, "loser": l, "draw": (wp - lp) / max(wp, 1.0) <= within,
		"frac": frac, "count": max(1, int(round(float(w.count) * frac)))}


## The scouted clash the cavalry can still ride to.
func clash_target() -> Dictionary:
	for inv in invasions:
		if inv.get("event", "") == "clash" and inv.known >= 1 and inv.day > day and not inv.get("cavalry_sent", false) \
				and not inv.get("clash_draw", false):
			return inv
	return {}


## mode: "intervene" (join the fight: heavy losses, double loot, the winner weaker) or "salvage" (after it).
## Days for the cavalry to reach a clash; the stable (Lv2+) makes them faster.
func cavalry_out_days() -> int:
	return max(1, int(double_rules().cavalry_out_days) - int(mod("cavalry_days_minus")))


func cavalry_trip_days() -> int:
	return max(2, int(double_rules().cavalry_trip_days) - 2 * int(mod("cavalry_days_minus")))


func cavalry_check(mode: String) -> String:
	if not pending_battle.is_empty():
		return Loc.t("전투 중에는 기병을 보낼 수 없습니다.")
	if not cavalry_away.is_empty():
		return Loc.t("기병이 이미 나가 있습니다.")
	var inv := clash_target()
	if inv.is_empty():
		return Loc.t("정찰로 알아낸 충돌이 없습니다.")
	if troops.cavalry <= 0:
		return Loc.t("보낼 기병이 없습니다.")
	var arrive := day + cavalry_out_days()
	if mode == "intervene" and (inv.get("clash_done", false) or arrive > int(inv.clash_day)):
		return Loc.t("혼전에 닿기에는 늦었습니다. 전장 수습은 아직 할 수 있습니다.") if arrive <= int(inv.day) else Loc.t("혼전에 닿기에는 늦었습니다.")
	if mode == "salvage" and arrive > int(inv.day):
		return Loc.t("기병이 전장에 닿기 전에 승자가 성에 도착합니다.")
	return ""


func send_cavalry(mode: String) -> String:
	var why := cavalry_check(mode)
	if why != "":
		return why
	var de := double_rules()
	var inv := clash_target()
	inv.cavalry_sent = true
	cavalry_away = {"count": troops.cavalry, "inv": inv.id, "mode": mode, "looted": false,
		"arrive": day + cavalry_out_days(), "back": day + cavalry_trip_days()}
	troops.cavalry = 0
	add_stat("cavalry_sent")
	if mode == "intervene":
		add_stat("cavalry_intervene")
	_log(Loc.t("기병 %d명을 %s으로 보냈습니다 (%s). 돌아오기까지 %d일 — 그동안 성에는 기병이 없습니다.") % [
		cavalry_away.count, Loc.t(DIR_NAMES[inv.dir]), Loc.t("혼전 개입") if mode == "intervene" else Loc.t("전장 수습"), cavalry_trip_days()])
	return ""


func _progress_clashes() -> void:
	for inv in invasions:
		if inv.get("event", "") == "clash" and not inv.get("clash_done", false) and day >= int(inv.clash_day):
			_resolve_clash(inv)
	if cavalry_away.is_empty():
		return
	var inv: Dictionary = invasions[int(cavalry_away.inv)]
	if cavalry_away.mode == "salvage" and not cavalry_away.looted and day >= int(cavalry_away.arrive) and inv.get("clash_done", false):
		_clash_loot(inv, "salvage")
	if day >= int(cavalry_away.back):
		troops.cavalry += int(cavalry_away.count)
		_event(Loc.t("기병 %d명이 돌아왔습니다.") % int(cavalry_away.count))
		cavalry_away = {}


func _resolve_clash(inv: Dictionary) -> void:
	inv.clash_done = true
	var intervened: bool = not cavalry_away.is_empty() and int(cavalry_away.inv) == int(inv.id) \
		and cavalry_away.mode == "intervene" and day >= int(cavalry_away.arrive)
	var out := clash_outcome(inv, intervened)
	var w: Dictionary = out.winner
	var l: Dictionary = out.loser
	inv.clash_loser = l.faction
	add_stat("clashes")
	var where: String = Loc.t(DIR_NAMES[inv.dir])
	if out.draw:
		inv.fought = true
		inv.clash_draw = true
		add_stat("clash_draws")
		_event(Loc.t("[color=#e0b36c][b]충돌:[/b][/color] %s에서 %s와 %s가 싸우다 함께 무너져 물러났습니다. 이번 침공은 취소되었습니다.") % [
			where, Loc.t(FACTION_NAMES[w.faction]), Loc.t(FACTION_NAMES[l.faction])])
		if intervened:
			add_stat("clash_flawless")
	else:
		var before: int = w.count
		inv.faction = w.faction
		inv.count = out.count
		inv.units = w.units.duplicate()
		inv.epic = w.epic
		inv.traits = w.traits.duplicate()
		var text := Loc.t("[color=#e0b36c][b]충돌:[/b][/color] %s에서 %s가 %s를 꺾었지만 병력이 줄었습니다 (약 %d명 → %d명). %d일 뒤 성을 공격합니다.") % [
			where, Loc.t(FACTION_NAMES[w.faction]), Loc.t(FACTION_NAMES[l.faction]), before, inv.count, inv.day - day]
		if inv.known >= 1:
			_event(text)
		else:
			_log(Loc.t("성 밖 어딘가에서 큰 싸움이 있었다는 소문이 돕니다."))
	if intervened:
		_clash_loot(inv, "intervene")


## Loot for the cavalry: gold, a special prize by the losing side, sometimes a card, and fame.
func _clash_loot(inv: Dictionary, mode: String) -> void:
	var de := double_rules()
	var m: Dictionary = de[mode]
	var mult := float(m.loot_mult)
	cavalry_away.looted = true
	add_stat("clash_loot")
	var lost := int(round(float(cavalry_away.count) * rng.randf_range(float(m.loss[0]), float(m.loss[1]))))
	cavalry_away.count = max(0, int(cavalry_away.count) - lost)
	var loser: String = inv.clash_loser
	var r: Array = de.loot_tax_days[loser]
	var g := tax_days(rng.randf_range(float(r[0]), float(r[1]))) * mult
	gold += g
	var parts: Array = [Loc.t("%d골드") % g]
	if loser == "monster" and facility_level("alchemy") > 0:
		var potion := "strength_potion" if facility_level("alchemy") >= 2 else "firebomb"
		hand.append(potion)
		parts.append(Loc.t("몬스터 소재로 만든 [b]%s[/b] 카드") % cards_by_id[potion].name)
	elif loser == "invader":
		loot_mods["enemy_dmg"] = float(loot_mods.get("enemy_dmg", 0.0)) + float(de.catapult_enemy_dmg)
		parts.append(Loc.t("노획한 투석기 (다음 전투 적 전력 -%d%%)") % int(float(de.catapult_enemy_dmg) * 100))
	if rng.randf() < float(de.card_chance) * mult:
		var rare: Array = pool.filter(func(id): return cards_by_id[id].rarity != "common")
		CardPack._shuffle_ids(rare, rng)
		if not rare.is_empty():
			pending_pack = rare.slice(0, min(3, rare.size()))
			parts.append(Loc.t("희귀 이상 카드 1장 (고르세요)"))
	add_fame("loot", int(de.fame))
	parts.append(Loc.t("명성 +%d") % int(de.fame))
	add_stat("clash_loot")
	_event(Loc.t("[color=#e0b36c][b]전리품 (%s):[/b][/color] %s. 기병 %d명을 잃었습니다.") % [
		Loc.t("혼전 개입") if mode == "intervene" else Loc.t("전장 수습"), ", ".join(parts), lost])


## The scouted pincer 몬스터 미끼 can still turn into a clash.
func bait_target() -> Dictionary:
	for inv in invasions:
		if inv.get("event", "") == "pincer" and not inv.fought and inv.day - day >= 2 \
				and (inv.known >= 1 or int(inv.pincer.known) >= 1):
			return inv
	return {}


func _pincer_to_clash(inv: Dictionary) -> void:
	var p: Dictionary = inv.pincer
	var other := {"faction": p.faction, "count": p.count, "units": p.units, "epic": p.epic, "traits": p.traits}
	inv.sides = [Planner.side_of(inv), other]
	inv.known = max(1, max(inv.known, int(p.known)))
	inv.erase("pincer")
	inv.event = "clash"
	inv.clash_day = max(day + 1, int(inv.day) - int(double_rules().lead_days))
	_event(Loc.t("몬스터 미끼에 끌려 두 세력이 %s에서 맞붙게 되었습니다. 충돌은 %d일 뒤입니다.") % [Loc.t(DIR_NAMES[inv.dir]), int(inv.clash_day) - day])


## A pincer is fought as one battle with both forces.
func _battle_view(inv: Dictionary) -> Dictionary:
	if inv.get("event", "") != "pincer":
		return inv
	var p: Dictionary = inv.pincer
	var v := inv.duplicate(true)
	v.count = int(inv.count) + int(p.count)
	v.epic_count = int(inv.count)  # each side's epic weighs against its own army
	for t in p.traits:
		if not t in v.traits:
			v.traits.append(t)
	v.extra_power = Battle.epic_power(self, int(p.count)) if p.epic != "" else 0.0
	return v


# ---------------------------------------------------------------- staff

func staff_rules() -> Dictionary:
	return balance.staff


func staff_role(id: String) -> Dictionary:
	for role in staff_rules().roles:
		if role.id == id:
			return role
	return {}


func staff_member(id: String) -> Dictionary:
	for m in staff:
		if m.id == id:
			return m
	return {}


func _new_staff(id: String, rookie: bool) -> Dictionary:
	return {"id": id, "level": 1, "battles": 0, "rookie": rookie, "state": "ok", "timer": 0}


## How strong one advisor's effect is now (0 while injured, dead or not yet appointed).
func staff_mult(m: Dictionary) -> float:
	if m.state != "ok":
		return 0.0
	var r := staff_rules()
	var mult := float(r.level_mult[int(m.level) - 1])
	if m.rookie:
		mult *= float(r.successor_mult)
	return mult


func staff_mod(key: String) -> float:
	var total := 0.0
	for m in staff:
		var e: Dictionary = staff_role(m.id).effect
		if e.has(key):
			total += float(e[key]) * staff_mult(m)
	return total


func _join_special(facility: String) -> void:
	for role in staff_rules().roles:
		if role.get("facility", "") == facility and staff_member(role.id).is_empty():
			staff.append(_new_staff(role.id, false))
			_log(Loc.t("[b]%s[/b]이(가) 참모로 합류했습니다: %s.") % [role.name, role.effect_text])


func _progress_staff() -> void:
	for m in staff:
		if m.state == "injured" and mod("staff_care") <= 0.0:
			continue  # only the infirmary treats an injured advisor
		if m.state == "injured" or m.state == "appointing":
			m.timer -= 1
			if m.timer <= 0 or (m.state == "injured" and int(staff_rules().injury_days) - m.timer >= staff_heal_days()):
				var was: String = m.state
				m.state = "ok"
				_event(Loc.t("%s이(가) %s.") % [staff_role(m.id).name, Loc.t("회복해 업무에 복귀했습니다") if was == "injured" else Loc.t("후임으로 부임했습니다")])


## One roll a battle: the wall damage share sets the chance, the outer wall falling sets 40%.
func _staff_after_battle(share: float, outer_fell: bool) -> void:
	var r := staff_rules()
	var chance := 0.0
	for row in r.death_chance:
		if share < float(row.below_share):
			chance = float(row.chance)
			break
	if outer_fell:
		chance = max(chance, float(r.outer_fall_chance))
	chance *= staff_death_mult()
	if chance > 0.0 and rng.randf() < chance:
		_staff_casualty(outer_fell)
	for m in staff:
		if m.state == "dead" or m.state == "appointing":
			continue
		m.battles += 1
		if m.battles % int(r.battles_per_level) == 0 and int(m.level) < r.level_mult.size():
			m.level += 1
			m.rookie = false
			_log(Loc.t("%s의 경험이 쌓였습니다 (%d단계): 효과 %s배.") % [staff_role(m.id).name, m.level, str(r.level_mult[m.level - 1])])


## The royal guard card cuts the chance that an advisor dies (at most 90%).
func staff_death_mult() -> float:
	return 1.0 - min(0.9, mod("staff_death_cut"))


func _staff_casualty(outer_fell: bool) -> void:
	var r := staff_rules()
	var pool_w: Array = []
	var total := 0.0
	for m in staff:
		if m.state == "dead" or m.state == "appointing":
			continue
		var role := staff_role(m.id)
		var w := float(role.risk)
		if outer_fell:
			w *= float(role.get("outer_fall_risk_mult", 1.0))
		if role.has("facility") and facilities.any(func(f): return f.id == role.facility and f.get("damaged", false)):
			w *= float(r.damaged_facility_risk_mult)
		pool_w.append([m, w])
		total += w
	if pool_w.is_empty():
		return
	var x := rng.randf() * total
	var victim: Dictionary = pool_w[-1][0]
	for pair in pool_w:
		x -= float(pair[1])
		if x < 0.0:
			victim = pair[0]
			break
	var name: String = staff_role(victim.id).name
	if rng.randf() < mod("staff_injury_instead"):
		victim.state = "injured"
		victim.timer = int(r.injury_days)
		add_stat("staff_injuries")
		_event(Loc.t("[color=#e0b36c]%s이(가) 중상을 입었습니다.[/color] 대사제의 기도로 목숨은 건졌습니다. ") % name + (
			Loc.t("의무소에서 %d일 동안 치료받는 동안 효과가 멈춥니다.") % staff_heal_days() if mod("staff_care") > 0.0
			else Loc.t("의무소가 없어 치료할 수 없습니다. 의무소를 지을 때까지 효과가 멈춥니다.")))
		return
	victim.state = "dead"
	add_stat("staff_deaths")
	add_fame("funeral", int(r.funeral_fame))
	_event(Loc.t("[color=#e06c6c][b]%s이(가) 전사했습니다.[/b][/color] 장례를 치렀습니다 (명성 +%d). 후임을 임명할 때까지 %s 효과와 조언이 사라집니다.") % [
		name, int(r.funeral_fame), staff_role(victim.id).effect_text])


func successor_cost() -> float:
	return tax_days(float(staff_rules().successor_tax_days))


func appoint_check(id: String) -> String:
	var m := staff_member(id)
	if m.is_empty() or m.state != "dead":
		return Loc.t("후임이 필요한 참모가 아닙니다.")
	if not pending_battle.is_empty():
		return Loc.t("전투 중에는 임명할 수 없습니다.")
	if gold < successor_cost():
		return Loc.t("골드가 부족합니다 (%d 필요).") % successor_cost()
	return ""


func appoint_successor(id: String) -> String:
	var why := appoint_check(id)
	if why != "":
		return why
	var r := staff_rules()
	gold -= successor_cost()
	add_stat("staff_appointed")
	var m := staff_member(id)
	var fresh := _new_staff(id, true)
	for k in fresh:
		m[k] = fresh[k]
	m.state = "appointing"
	m.timer = int(r.successor_days)
	_log(Loc.t("%s의 후임을 부릅니다: %d일 뒤 부임, 첫 단계가 오를 때까지 효과 절반.") % [staff_role(id).name, int(r.successor_days)])
	return ""


## The first dead advisor (the one the appoint button names).
func dead_staff() -> String:
	for m in staff:
		if m.state == "dead":
			return m.id
	return ""


## Can this advisor speak? A rookie sometimes misses things.
func _speaks(id: String) -> bool:
	var m := staff_member(id)
	if m.is_empty() or m.state != "ok":
		return false
	return not m.rookie or rng.randf() >= float(staff_rules().rookie_miss_chance)


## The chief of staff's briefing: up to 3 lines, most important first, from what is known.
func advice(inv: Dictionary, battle: bool) -> Array:
	var lines: Array = []
	var known: int = inv.known
	var traits: Array = seen_traits(inv, known)
	if inv.get("event", "") == "pincer":
		for t in seen_traits(inv.pincer, int(inv.pincer.known)):
			if not t in traits:
				traits.append(t)
	if known < 2 and battle and traits.is_empty():
		lines.append(chief_line("unknown"))
	var total: int = max(1, troops.infantry + troops.archer + troops.cavalry)
	if inv.get("event", "") == "pincer" and known >= 1 and int(inv.pincer.known) >= 1 and _speaks("scout_captain"):
		lines.append(chief_line("pincer", [Loc.t(DIR_NAMES[inv.dir]), Loc.t(DIR_NAMES[inv.pincer.dir])]))
	if inv.get("event", "") == "clash" and not inv.get("clash_done", false) and known >= 1 and _speaks("scout_captain"):
		lines.append(chief_line("clash"))
	if "flying" in traits and troops.archer < total * 0.3 and _speaks("knight"):
		lines.append(chief_line("flying"))
	if "siege" in traits and troops.cavalry == 0 and _speaks("engineer"):
		lines.append(chief_line("siege"))
	if "heavy" in traits and troops.archer > total * 0.5 and _speaks("knight"):
		lines.append(chief_line("heavy"))
	if "anti_cavalry" in traits and troops.cavalry > 0 and _speaks("knight"):
		lines.append(chief_line("anti_cavalry"))
	if "swarm" in traits and _speaks("scout_captain"):
		lines.append(chief_line("swarm"))
	if known >= 3 and _speaks("knight"):
		var est := Battle.resolve(self, _battle_view(inv), _next_battle_mods())
		lines.append(chief_line("estimate", [float(est.ratio), int(round(float(est.wall_share) * 100))]))
	if wall_hp < wall_max() * 0.5 and _speaks("engineer"):
		lines.append(chief_line("wall_low"))
	return lines.slice(0, 3)


## One variant of a lyric or line: a String is used as it is, an Array gives one at random (talk_rng).
func _pick(v) -> String:
	if v is Array:
		return String(v[talk_rng.randi_range(0, v.size() - 1)]) if not v.is_empty() else ""
	return String(v)


## An advisor line from balance.chief_lines, with its blanks filled in order.
func chief_line(key: String, args: Array = []) -> String:
	var text := _pick(balance.chief_lines[key])
	return text % args if not args.is_empty() else text


func _chief_says(lines: Array) -> void:
	for line in lines:
		_log(Loc.t("[color=#9fc5e8]참모장:[/color] \"%s\"") % line)


# ---------------------------------------------------------------- battle report

const COUNTER_HINTS := {
	"flying": "궁수", "siege": "기병", "heavy": "보병과 기병", "anti_cavalry": "보병과 궁수", "swarm": "투석기나 화염병",
}
const REPORT_NEEDS := {
	"wall": ["wall_heal_pct", "wall_reduce", "def_pct", "wall_max_pct", "outer_wall_max_pct", "repair_days_minus"],
	"power": ["atk_pct", "atk_buff", "temp_troops", "enemy_dmg", "enemy_dmg_auto", "enemy_dmg_winter", "enemy_cut_pct", "vs_monster_pct", "troop_cap", "archer_power_pct", "cavalry_power_pct"],
	"scout": ["reveal_next", "scout_instant_report", "scout_death_reduce", "scout_range_plus"],
	"gold": ["tax_pct", "bounty_pct", "gold_tax_days", "harvest_tax_mult", "winter_upkeep_cut"],
}
const NEED_REASONS := {
	"wall": "성벽을 지키는 데", "power": "전력을 올리는 데", "scout": "적을 미리 아는 데", "gold": "살림에",
}


## The chief of staff's report after a won battle: the result first, then at most two of
## (why it hurt, the estimate vs what happened, what to prepare next, a card pack hint), most important first.
## est: the knight's estimate (empty when the enemy was not scouted to level 3).
func battle_report(inv: Dictionary, r: Dictionary, est: Dictionary, used_cards: bool, outer_fell: bool) -> Array:
	var share: float = r.wall_share
	var pct := int(round(share * 100))
	var lost: int = r.losses.infantry + r.losses.archer + r.losses.cavalry
	var verdict := Loc.t("완승입니다") if share <= float(balance.fame.decisive_max_wall_share) \
		else (Loc.t("고전 끝에 이겼습니다") if share >= 0.5 else Loc.t("이겼습니다"))
	var lines: Array = [Loc.t("%s. 성벽 피해는 최대 HP의 %d%%, 병력 손실은 %d명입니다.") % [verdict, pct, lost]]
	if outer_fell:
		lines[0] += Loc.t(" 외성이 피해를 받아내다 무너졌습니다.")
	elif outer_state == "standing":
		lines[0] += Loc.t(" 피해는 외성이 받아냈습니다.")

	var more: Array = []
	var cause := _report_cause(inv, r)
	if cause != "" and share > 0.15:
		more.append(cause)
	if not est.is_empty() and absf(float(est.wall_share) - share) >= 0.05 and _speaks("knight"):
		var e := int(round(float(est.wall_share) * 100))
		if share < float(est.wall_share):
			more.append(chief_line("est_better_cards" if used_cards else "est_better", [e, pct]))
		else:
			more.append(chief_line("est_worse", [e, pct]))
	var next := _report_next()
	if next != "":
		more.append(next)
	var hint := _report_pack_hint(inv, r)
	if hint != "":
		more.append(hint)
	return lines + more.slice(0, 2)


## Why the battle hurt: the matchup that cost the most power, or being outnumbered.
func _report_cause(inv: Dictionary, r: Dictionary) -> String:
	var traits: Array = inv.traits.duplicate()
	var pincer: Dictionary = inv.get("pincer", {})
	for t in pincer.get("traits", []):
		if not t in traits:
			traits.append(t)
	var up: Dictionary = balance.battle.unit_power
	var raw: float = troops.infantry * float(up.infantry) + troops.archer * float(up.archer) + troops.cavalry * float(up.cavalry)
	var worst := ""
	var worst_cost := 0.0
	var costs := {}
	if "flying" in traits:
		costs["flying"] = troops.infantry * float(up.infantry) * 0.5
	if "heavy" in traits:
		costs["heavy"] = troops.archer * float(up.archer) * 0.5
	if "anti_cavalry" in traits:
		costs["anti_cavalry"] = troops.cavalry * float(up.cavalry) * 0.5
	for k in costs:
		if costs[k] > worst_cost:
			worst = k
			worst_cost = costs[k]
	# Counted against the army before its losses: losses were already taken off troops.
	var before: float = raw + r.losses.infantry * float(up.infantry) + r.losses.archer * float(up.archer) + r.losses.cavalry * float(up.cavalry)
	if worst != "" and worst_cost >= before * 0.1 and _speaks("knight"):
		match worst:
			"flying":
				return chief_line("cause_flying")
			"heavy":
				return chief_line("cause_heavy")
			"anti_cavalry":
				return chief_line("cause_anti_cavalry")
	if "siege" in traits and troops.cavalry == 0 and _speaks("engineer"):
		return chief_line("cause_siege")
	if int(inv.get("known", 0)) < 2:
		return chief_line("cause_unscouted")
	if float(r.ratio) < 1.0 and _speaks("knight"):
		return chief_line("cause_outnumbered", [float(r.ratio)])
	return ""


## What to prepare next: the wall if it is low, else the next known invasion.
func _report_next() -> String:
	if wall_hp < wall_max() * 0.5 and _speaks("engineer"):
		return chief_line("next_wall")
	var next := {}
	for inv in invasions:
		if not inv.fought and inv.day > day and int(inv.get("known", 0)) >= 1 and (next.is_empty() or inv.day < next.day):
			next = inv
	if next.is_empty():
		return chief_line("next_unknown")
	var text := Loc.t("다음 적은 %d일 뒤 %s에서 옵니다") % [int(next.day) - day, Loc.t(DIR_NAMES[next.dir])]
	var hints: Array = []
	for t in seen_traits(next, int(next.known)):
		if COUNTER_HINTS.has(t) and not Loc.t(COUNTER_HINTS[t]) in hints:
			hints.append(Loc.t(COUNTER_HINTS[t]))
	if hints.is_empty():
		return text + "."
	return text + Loc.t(". %s을(를) 준비하십시오.") % ", ".join(hints)


## A card in the pack that fits what the castle needs most now.
func _report_pack_hint(inv: Dictionary, r: Dictionary) -> String:
	if pending_pack.is_empty():
		return ""
	var needs: Array = []
	if wall_hp < wall_max() * 0.5 or float(r.wall_share) >= 0.3:
		needs.append("wall")
	if float(r.ratio) < 1.2:
		needs.append("power")
	if int(inv.get("known", 0)) < 2:
		needs.append("scout")
	needs += ["power", "wall", "gold"]
	for need in needs:
		for id in pending_pack:
			var effect = cards_by_id[id].effect
			if effect == null:
				continue
			for key in REPORT_NEEDS[need]:
				if (effect as Dictionary).has(key):
					return Loc.t("카드팩에서는 '%s'이(가) %s 쓸모 있어 보입니다.") % [cards_by_id[id].name, Loc.t(NEED_REASONS[need])]
	return ""


# ---------------------------------------------------------------- cards

func can_use(card_id: String) -> String:
	var c: Dictionary = cards_by_id[card_id]
	if c.facility != null:
		var lv := facility_level(c.facility)
		var fname: String = facility_def(c.facility).name
		if lv == 0:
			return Loc.t("%s이(가) 필요합니다.") % fname
		if special_unpaid.has(c.facility):
			return Loc.t("%s 유지비를 내지 못해 이번 계절에는 쓸 수 없습니다.") % fname
		if not c.rarity in balance.facilities.special_rarity_by_level[lv - 1]:
			return Loc.t("%s 레벨이 더 높아야 합니다.") % fname
	if c.effect == null:
		return Loc.t("시제품에서 아직 구현되지 않은 카드입니다.")
	if c.effect.has("support_now"):
		var why := support_check(false)
		if why != "":
			return why
	if c.effect.has("transmute_mult") and transmute_target(card_id) == "":
		return Loc.t("판매할 다른 카드가 손에 없습니다.")
	if c.effect.has("pincer_to_clash") and bait_target().is_empty():
		return Loc.t("정찰로 알아낸 협공이 없습니다 (공격 2일 전까지 쓸 수 있습니다).")
	if c.kind == "passive":
		if not pending_battle.is_empty():
			return Loc.t("비액티브 카드는 준비 단계에서만 쓸 수 있습니다.")
		var in_field := field.any(func(f): return f.id == card_id)
		if not in_field and field.size() >= int(balance.cards.field_max):
			return Loc.t("필드가 가득 찼습니다. 필드 효과를 하나 없애세요.")
	return ""


## sell_target: for transmutation, the hand card to sell. The UI always
## passes the player's pick; empty falls back to the most valuable (bots).
func use_card(card_id: String, sell_target := "") -> String:
	if not card_id in hand:
		return Loc.t("손에 없는 카드입니다.")
	var why := can_use(card_id)
	if why != "":
		return why
	var c: Dictionary = cards_by_id[card_id]
	if c.effect.has("transmute_mult") and sell_target != "":
		if sell_target == card_id or not sell_target in hand:
			return Loc.t("판매할 카드는 손에 있는 다른 카드여야 합니다.")
	hand.erase(card_id)
	if c.facility != null:
		add_stat("school_cards_" + String(c.facility))
	if c.kind == "passive":
		_add_to_field(card_id)
		return ""
	var e: Dictionary = c.effect
	for key in e:
		match key:
			"wall_heal_pct":
				wall_hp = min(wall_max(), wall_hp + wall_max() * float(e[key]))
			"gold_tax_days":
				gold += tax_days(float(e[key]))
			"season_tax_pct":
				season_tax_pct += float(e[key])
			"reveal_next":
				_reveal_next(int(e[key]))
			"support_now":
				_log(Loc.t("카드 사용: [b]%s[/b] — %s") % [c.name, c.text])
				_begin_request()
				_apply_support(_support_result(int(e[key])), {})
				return ""
			"pincer_to_clash":
				_log(Loc.t("카드 사용: [b]%s[/b] — %s") % [c.name, c.text])
				_pincer_to_clash(bait_target())
				return ""
			"transmute_mult":
				var target := sell_target if sell_target != "" else transmute_target(card_id)
				var price: float = round(sell_price(target) * float(e[key]))
				hand.erase(target)
				gold += price
				_log(Loc.t("카드 사용: [b]%s[/b] — %s을(를) %d골드에 판매했습니다.") % [c.name, cards_by_id[target].name, price])
				return ""
			_:
				var amount := float(e[key])
				if c.facility == "mage_tower":
					amount *= 1.0 + mod("arcane_active_pct")
				battle_mods[key] = float(battle_mods.get(key, 0.0)) + amount
	_log(Loc.t("카드 사용: [b]%s[/b] — %s") % [c.name, c.text])
	return ""


## Battles until a dragon egg in the field hatches (the dragon tamer shortens it).
func hatch_battles(card_id: String) -> int:
	return max(1, int(cards_by_id[card_id].effect.hatch_battles) - int(mod("egg_hatch_minus")))


## Power share of the hatched whelps in the field (x1.5 when the card is enhanced).
func whelp_power() -> float:
	var total := 0.0
	for f in field:
		var e = cards_by_id[f.id].effect
		if e is Dictionary and e.has("hatch_battles") and int(f.get("battles", 0)) >= hatch_battles(f.id):
			total += float(e.whelp_power_pct) * (float(balance.cards.enhance_mult) if f.enhanced else 1.0)
	return total


func _count_egg_battles() -> void:
	for f in field:
		var e = cards_by_id[f.id].effect
		if not (e is Dictionary and e.has("hatch_battles")):
			continue
		f["battles"] = int(f.get("battles", 0)) + 1
		if int(f.battles) == hatch_battles(f.id):
			_event(Loc.t("[b]용의 알이 부화했습니다.[/b] 새끼 용이 다음 전투부터 함께 싸웁니다."))


## The card transmutation sells: the most valuable other card in hand.
func transmute_target(except_id: String) -> String:
	var best := ""
	for id in hand:
		if id != except_id and (best == "" or sell_price(id) > sell_price(best)):
			best = id
	return best


func _add_to_field(card_id: String) -> void:
	var c: Dictionary = cards_by_id[card_id]
	var before := wall_max()
	for f in field:
		if f.id == card_id:
			if not f.enhanced:
				f.enhanced = true
				_log(Loc.t("필드 효과 강화: [b]%s[/b] (1.5배)") % c.name)
			_rescale_wall(before)
			return
	field.append({"id": card_id, "enhanced": false})
	_rescale_wall(before)
	_log(Loc.t("필드 효과 추가: [b]%s[/b] — %s") % [c.name, c.text])


func _rescale_wall(before: float) -> void:
	wall_hp += max(0.0, wall_max() - before)


func remove_field(index: int) -> void:
	if index < 0 or index >= field.size():
		return
	var removed: Dictionary = field[index]
	field.remove_at(index)
	wall_hp = min(wall_hp, wall_max())
	_log(Loc.t("필드 효과 제거: %s") % cards_by_id[removed.id].name)


func sell_price(card_id: String) -> float:
	return round(tax_days(float(balance.cards.sell_tax_days[cards_by_id[card_id].rarity])) * (1.0 + mod("sell_pct")))


func sell_card(card_id: String) -> void:
	if not card_id in hand:
		return
	var c: Dictionary = cards_by_id[card_id]
	var price := sell_price(card_id)
	hand.erase(card_id)
	gold += price
	_log(Loc.t("카드 판매: %s (+%d골드)") % [c.name, price])


func choose_pack_card(card_id: String) -> void:
	if not card_id in pending_pack:
		return
	pending_pack = []
	last_report = []
	hand.append(card_id)
	_log(Loc.t("카드 획득: [b]%s[/b]") % cards_by_id[card_id].name)
	if hand.size() > int(balance.cards.hand_max):
		_log(Loc.t("[color=#e0b36c]손에 든 카드가 %d장을 넘습니다. 1장을 판매하세요.[/color]") % int(balance.cards.hand_max))


func _reveal_next(level: int) -> void:
	var next := {}
	for inv in invasions:
		if not inv.fought and inv.day > day and (next.is_empty() or inv.day < next.day):
			next = inv
	if next.is_empty():
		_log(Loc.t("다가오는 적이 없습니다."))
		return
	next.known = max(next.known, level)
	_event(Loc.t("[b]긴급 정찰 (%s):[/b] %s") % [Loc.t(DIR_NAMES[next.dir]), describe_invasion(next)])


# ---------------------------------------------------------------- battle

## This battle's card effects with the clash loot added (the loot is not a card, so the report does not credit cards for it).
func _next_battle_mods() -> Dictionary:
	var m := battle_mods.duplicate()
	for k in loot_mods:
		m[k] = float(m.get(k, 0.0)) + float(loot_mods[k])
	return m


func fight() -> Dictionary:
	if pending_battle.is_empty():
		return {}
	var inv := pending_battle
	var view := _battle_view(inv)
	# The knight's estimate from the briefing: the same battle without this battle's cards.
	var est: Dictionary = Battle.resolve(self, view, loot_mods) if int(inv.get("known", 0)) >= 3 else {}
	var used_cards := not battle_mods.is_empty()
	var r := Battle.resolve(self, view, _next_battle_mods())
	loot_mods = {}
	var heal: float = min(1.0, mod("heal_losses_pct") + float(battle_mods.get("heal_now", 0.0)))
	inv.fought = true
	pending_battle = {}
	battle_mods = {}
	var outer_fell := false
	if outer_state == "standing":
		r.wall_damage = _hit_outer(inv, float(r.wall_share))
		outer_fell = outer_state == "fallen"

	wall_hp -= r.wall_damage
	var healed := 0
	var hurt := {"infantry": 0, "archer": 0, "cavalry": 0, "back": day + wound_days()}
	var hurt_n := 0
	for k in r.losses:
		var back := int(round(int(r.losses[k]) * heal))
		var to_infirmary := int(round((int(r.losses[k]) - back) * wounded_pct()))
		troops[k] = max(0, troops[k] - int(r.losses[k]) + back)
		healed += back
		hurt[k] = to_infirmary
		hurt_n += to_infirmary
	if hurt_n > 0:
		wounded.append(hurt)
		add_stat("wounded", hurt_n)
	var f: Dictionary = balance.fame
	var bounty: float = r.kills * float(balance.battle.bounty_gold_per_kill) * (1.0 + mod("bounty_pct"))
	if year_types.get(year(), "") == "war":
		bounty *= 1.0 + mod("war_bounty_mult")
	gold += bounty
	_count_egg_battles()
	add_fame("kill", r.kills * int(f.kill))
	if inv.epic != "":
		add_fame("epic", int(f.epic))
	if inv.boss != "":
		add_fame("boss", int(f.boss))
	var pincer: Dictionary = inv.get("pincer", {})
	if pincer.get("epic", "") != "":
		add_fame("epic", int(f.epic))

	var names: Array = inv.units.map(func(id): return enemies_by_id[id].name)
	for key in ["epic", "boss"]:
		if inv[key] != "":
			names.append(enemies_by_id[inv[key]].name)
	if not pincer.is_empty():
		names.append(Loc.t("협공: ") + Loc.t(FACTION_NAMES[pincer.faction]))
		for id in pincer.units:
			names.append(enemies_by_id[id].name)
		if pincer.epic != "":
			names.append(enemies_by_id[pincer.epic].name)
	var lost: int = r.losses.infantry + r.losses.archer + r.losses.cavalry
	_log(Loc.t("[b]전투 결과[/b] (%s, %s): 아군 전력 %d vs 적 %d · 성벽 피해 %d · 병력 손실 %d · 현상금 +%d") % [
		Loc.t(FACTION_NAMES[inv.faction]), ", ".join(names), r.my_power, r.enemy_power, r.wall_damage, lost, bounty])
	if healed > 0:
		_log(Loc.t("부상병 %d명이 회복했습니다.") % healed)
	if hurt_n > 0:
		_log(Loc.t("부상병 %d명이 의무소로 옮겨졌습니다. %d일 뒤 복귀합니다.") % [hurt_n, wound_days()])
	if elite > 0:
		elite = clampi(elite - int(r.get("elite_losses", 0)), 0, troop_total())

	if wall_hp <= 0.0:
		wall_hp = 0.0
		game_over = true
		_event(Loc.t("[color=#e06c6c][b]성벽이 무너졌습니다.[/b][/color] 참모장: \"성주님… %s\"") % _defeat_line(inv))
		return r

	var full := wall_full()
	var scar_before := wall_scar
	wall_scar = min(wall_scar + r.wall_damage * float(balance.wall_scar.share) * (1.0 - min(0.9, mod("scar_cut"))), full * (1.0 - float(balance.wall_scar.min_max_pct)))
	wall_hp = min(wall_hp, wall_max())
	if wall_scar > scar_before:
		_log(Loc.t("성벽에 오래 남는 손상: 최대 HP -%d (보수로는 복구되지 않음, 대보수 필요).") % int(wall_scar - scar_before))

	battles_won += 1
	_staff_after_battle(float(r.wall_share), outer_fell)
	add_stat("kills", int(r.kills))
	if inv.epic != "":
		add_stat("epic_kills")
	if pincer.get("epic", "") != "":
		add_stat("epic_kills")
	if inv.get("event", "") != "":
		add_stat(inv.event + "_wins")
	if inv.faction == "invader":
		add_stat("invader_wins")
	else:
		add_stat("monster_wins")
	add_stat("wins_" + ["spring", "summer", "autumn", "winter"][season_index()])
	if "flying" in inv.traits:
		add_stat("flying_wins")
	if int(inv.get("known", -1)) >= 1:
		add_stat("scouted_wins")
	if wall_hp <= wall_max() * 0.1:
		add_stat("near_death_wins")
	var decisive: bool = float(r.wall_share) <= float(f.decisive_max_wall_share)
	if decisive and inv.faction == "invader":
		add_stat("invader_decisive_wins")
	# A decisive win (the wall barely scratched) is what a well-scouted, well-prepared defence earns.
	if decisive:
		add_fame("decisive", int(f.decisive))
		_log(Loc.t("[color=#e0b36c][b]완승![/b][/color] 성벽 피해를 최대 HP의 %d%%로 막아 명성 +%d.") % [
			int(round(float(r.wall_share) * 100)), int(f.decisive)])
	var pool_cards: Array = pool.map(func(id): return cards_by_id[id])
	pending_pack = CardPack.draw(pool_cards, balance, year(), rng)
	last_report = battle_report(inv, r, est, used_cards, outer_fell)
	_log(Loc.t("[b]전투 보고[/b]"))
	_chief_says(last_report)
	_event(Loc.t("카드팩이 도착했습니다. 3장 중 1장을 고르세요."))
	return r


func _defeat_line(inv: Dictionary = {}) -> String:
	if inv.get("event", "") == "pincer":
		return chief_line("defeat_pincer")
	var lost: Array = staff.filter(func(m): return m.state == "dead").map(func(m): return staff_role(m.id).name)
	if lost.size() >= 2:
		return chief_line("defeat_staff", [lost[0], lost[1]])
	if year() <= 10:
		return chief_line("defeat_early")
	if year() >= 21:
		return chief_line("defeat_late")
	return chief_line("defeat")


# ---------------------------------------------------------------- log

func _log(text: String) -> void:
	logged.emit("[%s] %s" % [date_text(), text])


func _event(text: String) -> void:
	_event_count += 1
	_log(text)
