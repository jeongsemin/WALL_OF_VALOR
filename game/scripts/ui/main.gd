extends Control
## Prototype screen. Plain Godot controls built in code: status on the left, log and cards
## in the middle, actions on the right. Art and the real battlefield come later.
const Loc = preload("res://scripts/core/loc.gd")

const DataLoader = preload("res://scripts/core/data_loader.gd")
const RunState = preload("res://scripts/core/run_state.gd")
const Scouting = preload("res://scripts/core/scouting.gd")
const Difficulty = preload("res://scripts/core/difficulty.gd")
const CardPool = preload("res://scripts/core/card_pool.gd")
const PoolScreen = preload("res://scripts/ui/pool_screen.gd")
const Unlocks = preload("res://scripts/core/unlocks.gd")

const RARITY_NAMES := {"common": "일반", "rare": "희귀", "hero": "영웅", "legend": "전설"}
const RARITY_COLORS := {
	"common": Color("b8b8b8"), "rare": Color("6ca6e0"), "hero": Color("b07ce0"), "legend": Color("e0b36c"),
}
const FACILITY_NAMES := {"cathedral": "성당", "mage_tower": "마법사의 탑", "alchemy": "연금술 공방", "dragon": "용 사육장"}

var data: Dictionary
var state

var status_label: RichTextLabel
var scouts_label: RichTextLabel
var threats_label: RichTextLabel
var staff_label: RichTextLabel
var bard_label: RichTextLabel
var log_label: RichTextLabel
var pack_box: HBoxContainer
var peace_panel: VBoxContainer
var peace_label: RichTextLabel
var peace_box: HBoxContainer
## The transmutation card waiting for the player to pick the card to sell.
var transmute_from := ""
var pack_panel: VBoxContainer
var report_label: RichTextLabel
var merchant_panel: VBoxContainer
var merchant_box: HBoxContainer
var hand_box: HBoxContainer
var field_box: HBoxContainer
var message_label: Label
var dir_select: OptionButton
var difficulty_select: OptionButton
var facility_select: OptionButton
var facility_options: Array = []  # {id, index} for each item of facility_select
var facilities_label: RichTextLabel
var buttons := {}
var chosen_pool: Array = []  # card ids the next run uses; set on the pool screen
var pool_screen
var unlocked: Array = []  # unlock conditions met in any run so far, saved in Unlocks.PATH
var unlock_path: String = Unlocks.PATH
var blocked_told: Array = []  # conditions met this run that the difficulty did not unlock, already told


func _ready() -> void:
	if not Loc.carry.has("pool"):
		Loc.apply_saved()  # the first start; a language change keeps the language it just set
	data = DataLoader.load_all()
	_build_ui()
	chosen_pool = CardPool.recommended(data.balance)
	if Loc.carry.has("pool"):
		chosen_pool = Loc.carry.pool
		difficulty_select.select(int(Loc.carry.difficulty))
	Loc.carry = {}
	unlocked = Unlocks.load_unlocked(unlock_path)
	pool_screen = PoolScreen.new()
	add_child(pool_screen)
	pool_screen.setup(data.balance, data.cards, chosen_pool, unlocked)
	pool_screen.start_requested.connect(_on_pool_chosen)
	pool_screen.language_requested.connect(set_language)
	new_run()
	open_pool_screen(false)


## A new language rebuilds the screen with the data texts in that language and starts over on the
## pool screen, keeping the cards picked there and the difficulty. A run in progress is dropped.
func set_language(code: String) -> void:
	Loc.set_language(code)
	Loc.carry = {"pool": pool_screen.selected.duplicate(), "difficulty": difficulty_select.selected}
	get_tree().reload_current_scene()


## The pool screen covers the whole window. Before the first run there is nothing to go back to.
func open_pool_screen(can_cancel: bool = true) -> void:
	pool_screen.open(chosen_pool, can_cancel)


func _on_pool_chosen(ids: Array) -> void:
	chosen_pool = ids
	new_run()


func new_run(seed_value: int = -1) -> void:
	state = RunState.new()
	blocked_told = []
	state.logged.connect(_on_logged)
	log_label.clear()
	if seed_value < 0:
		seed_value = randi()
	state.setup(data.balance, data.cards, data.enemies, seed_value, chosen_pool, selected_difficulty())
	if pool_screen != null:
		pool_screen.visible = false
	_set_message("")
	refresh()


func selected_difficulty() -> String:
	return Difficulty.ORDER[max(difficulty_select.selected, 0)]


# ---------------------------------------------------------------- layout

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color("1e2126")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	margin.add_child(row)

	# Left: status
	var left := _column(row, 360)
	var title := Label.new()
	title.text = Loc.t("WALL OF VALOR · 시제품")
	title.add_theme_font_size_override("font_size", 22)
	left.add_child(title)
	status_label = _rich(left, false)
	_heading(left, Loc.t("정찰병"))
	scouts_label = _rich(left, false)
	_heading(left, Loc.t("참모"))
	staff_label = _rich(left, false)
	_heading(left, Loc.t("음유시인"))
	bard_label = _rich(left, false)
	_heading(left, Loc.t("시설"))
	facilities_label = _rich(left, false)
	_heading(left, Loc.t("알려진 위협"))
	threats_label = _rich(left, true)

	# Middle: log, card pack, hand, field
	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.add_theme_constant_override("separation", 8)
	row.add_child(mid)
	_heading(mid, Loc.t("기록"))
	log_label = _rich(mid, true)
	log_label.scroll_following = true

	peace_panel = VBoxContainer.new()
	mid.add_child(peace_panel)
	_heading(peace_panel, Loc.t("평화로운 계절의 사건 · 하나를 고르세요"))
	peace_label = _rich(peace_panel, false)
	peace_box = HBoxContainer.new()
	peace_panel.add_child(peace_box)

	pack_panel = VBoxContainer.new()
	mid.add_child(pack_panel)
	_heading(pack_panel, Loc.t("참모장의 전투 보고"))
	report_label = _rich(pack_panel, false)
	_heading(pack_panel, Loc.t("카드팩 · 1장을 고르세요"))
	pack_box = HBoxContainer.new()
	pack_panel.add_child(pack_box)

	merchant_panel = VBoxContainer.new()
	mid.add_child(merchant_panel)
	_heading(merchant_panel, Loc.t("떠돌이 상인 · 이번 계절에 1장 구매"))
	merchant_box = HBoxContainer.new()
	merchant_panel.add_child(merchant_box)

	_heading(mid, Loc.t("손패 (최대 5장) · 클릭해서 사용"))
	hand_box = HBoxContainer.new()
	hand_box.custom_minimum_size.y = 150
	mid.add_child(hand_box)
	_heading(mid, Loc.t("필드 효과 (최대 8개)"))
	field_box = HBoxContainer.new()
	field_box.custom_minimum_size.y = 40
	mid.add_child(field_box)
	message_label = Label.new()
	message_label.add_theme_color_override("font_color", Color("e0b36c"))
	mid.add_child(message_label)

	# Right: actions
	var right := _column(row, 300)
	_heading(right, Loc.t("시간"))
	_button(right, "day", Loc.t("하루 진행"), func(): _act(func(): state.advance_day()))
	_button(right, "event", Loc.t("다음 사건까지 진행"), func(): _act(func(): state.advance_until_event(90)))
	_button(right, "season", Loc.t("다음 계절까지 건너뛰기"), func(): _act(func(): state.skip_season()))

	_heading(right, Loc.t("정찰"))
	dir_select = OptionButton.new()
	for d in RunState.DIRS:
		dir_select.add_item(Loc.t(RunState.DIR_NAMES[d]))
	right.add_child(dir_select)
	_button(right, "scout1", Loc.t("정찰병 1명 보내기"), func(): _send_scouts(1))
	_button(right, "scout2", Loc.t("정찰병 2명 합동 정찰"), func(): _send_scouts(2))
	_button(right, "support", Loc.t("후방 지원 요청"), func(): _act(func(): return state.request_support()))
	var song_row := HBoxContainer.new()
	right.add_child(song_row)
	for song in [2, 3]:
		var sb := _button(song_row, "song%d" % song, "", func(): _act(func(): return state.buy_song(song)))
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var clash_row := HBoxContainer.new()
	right.add_child(clash_row)
	for mode in ["intervene", "salvage"]:
		var cb := _button(clash_row, "cav_" + mode, Loc.t("기병 혼전 개입") if mode == "intervene" else Loc.t("기병 전장 수습"),
			func(): _act(func(): return state.send_cavalry(mode)))
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_heading(right, Loc.t("준비 (건설 / 병력 동시 진행)"))
	_button(right, "repair", Loc.t("성벽 보수"), func(): _act(func(): return state.start_repair()))
	_button(right, "major_repair", Loc.t("성벽 대보수"), func(): _act(func(): return state.start_major_repair()))
	_button(right, "infantry", Loc.t("보병 5명 고용"), func(): _act(func(): return state.start_hire("infantry")))
	_button(right, "archer", Loc.t("궁수 5명 고용"), func(): _act(func(): return state.start_hire("archer")))
	_button(right, "cavalry", Loc.t("기병 5명 고용"), func(): _act(func(): return state.start_hire("cavalry")))
	_button(right, "train", Loc.t("병력 훈련"), func(): _act(func(): return state.start_train()))
	_button(right, "elite", Loc.t("정예병 훈련"), func(): _act(func(): return state.start_elite()))
	var dismiss_row := HBoxContainer.new()
	right.add_child(dismiss_row)
	for unit in ["infantry", "archer", "cavalry"]:
		var b := _button(dismiss_row, "dismiss_" + unit, "%s -5" % Loc.t(RunState.UNIT_NAMES[unit]), func(): _act(func(): return state.dismiss(unit)))
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.tooltip_text = Loc.t("%s 5명 해산 (돌려받는 돈 없음, 유지비 즉시 감소)") % Loc.t(RunState.UNIT_NAMES[unit])

	_heading(right, Loc.t("시설 (건설 줄)"))
	facility_select = OptionButton.new()
	facility_select.fit_to_longest_item = false
	facility_select.custom_minimum_size.x = 280
	right.add_child(facility_select)
	_button(right, "build", Loc.t("건설 / 업그레이드"), func(): _build_selected())
	_button(right, "expand", Loc.t("마을 확장"), func(): _act(func(): return state.start_expansion()))
	_button(right, "outer", Loc.t("외성 건설"), func(): _act(func(): return state.start_outer()))
	_button(right, "festival", Loc.t("축제 열기"), func(): _act(func(): return state.hold_festival()))
	_button(right, "appoint", Loc.t("후임 임명"), func(): _act(func(): return state.appoint_successor(state.dead_staff())))

	_heading(right, Loc.t("전투"))
	_button(right, "fight", Loc.t("전투 시작"), func(): _act(func(): state.fight()))

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(spacer)
	_heading(right, Loc.t("새 게임 난이도"))
	difficulty_select = OptionButton.new()
	for key in Difficulty.ORDER:
		difficulty_select.add_item(Difficulty.label(data.balance, key))
		difficulty_select.set_item_tooltip(difficulty_select.item_count - 1, Difficulty.summary(data.balance, key))
	difficulty_select.select(Difficulty.ORDER.find(Difficulty.DEFAULT))
	right.add_child(difficulty_select)
	_button(right, "new", Loc.t("새 게임 (카드 풀 고르기)"), func(): open_pool_screen())


func _column(parent: Control, width: int) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.custom_minimum_size.x = width
	col.add_theme_constant_override("separation", 8)
	parent.add_child(col)
	return col


func _heading(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", Color("8a919c"))
	parent.add_child(l)


func _rich(parent: Control, expand: bool) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = not expand
	r.scroll_active = expand
	if expand:
		r.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(r)
	return r


func _button(parent: Control, key: String, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	parent.add_child(b)
	buttons[key] = b
	return b


# ---------------------------------------------------------------- actions

## Runs an action; a returned non-empty String is shown as a message.
func _act(action: Callable) -> void:
	var result = action.call()
	_set_message(result if result is String else "")
	refresh()


func _start_transmute(card_id: String) -> void:
	transmute_from = card_id
	_set_message(Loc.t("연금 변환: 판매할 카드를 손에서 고르세요."))
	refresh()


func _cancel_transmute() -> void:
	transmute_from = ""
	_set_message(Loc.t("연금 변환을 취소했습니다."))
	refresh()


func _transmute(target: String) -> void:
	var from := transmute_from
	transmute_from = ""
	_act(func(): return state.use_card(from, target))


func _send_scouts(n: int) -> void:
	var idle: Array = state.idle_scouts()
	if idle.size() < n:
		_set_message(Loc.t("쉬고 있는 정찰병이 %d명 필요합니다.") % n)
		return
	idle.sort_custom(func(a, b): return a.level > b.level)
	var ids: Array = idle.slice(0, n).map(func(s): return s.id)
	_act(func(): return state.send_scouts(RunState.DIRS[dir_select.selected], ids))


func _build_selected() -> void:
	if facility_select.selected < 0 or facility_select.selected >= facility_options.size():
		_set_message(Loc.t("지을 시설을 고르세요."))
		return
	var o: Dictionary = facility_options[facility_select.selected]
	if o.repair:
		_act(func(): return state.start_facility_repair(o.index))
	else:
		_act(func(): return state.start_facility(o.id, o.index, o.outer))


## Saves any unlock condition the run has just met and tells the player which card it opens.
func _check_unlocks() -> void:
	for cond in Unlocks.blocked(state):
		if cond in unlocked or cond in blocked_told:
			continue
		blocked_told.append(cond)
		for c in data.cards:
			if c.unlock == cond:
				_on_logged("[%s] " % state.date_text() + Loc.t("%s 달성 — 하지만 %s에서는 '%s'(%s) 카드가 해금되지 않습니다. %s에서 달성하세요.") % [
					Unlocks.text(cond), Difficulty.label(state.balance, state.difficulty), c.name, Loc.t(RARITY_NAMES[c.rarity]),
					"·".join(Unlocks.allowed_difficulties(data.balance, c.rarity))])
	for cond in Unlocks.record(state, unlocked, unlock_path):
		for c in data.cards:
			if c.unlock == cond:
				_on_logged("[%s] " % state.date_text() + Loc.t("[color=#e0b36c][b]해금![/b][/color] %s 달성 — '%s' 카드를 다음 판부터 카드 풀에 넣을 수 있습니다.") % [
					Unlocks.text(cond), c.name])


func _on_logged(text: String) -> void:
	log_label.append_text(text + "\n")


func _set_message(text: String) -> void:
	message_label.text = text


# ---------------------------------------------------------------- refresh

func refresh() -> void:
	_check_unlocks()
	_refresh_status()
	_refresh_scouts()
	_refresh_threats()
	_refresh_staff()
	_refresh_bard()
	_refresh_facilities()
	_refresh_cards()
	_refresh_buttons()


func _refresh_status() -> void:
	var s = state
	var wall_pct: float = 100.0 * s.wall_hp / s.wall_max()
	var lines: Array = [
		Loc.t("[b]%s[/b] · 난이도 %s") % [s.date_text(), Difficulty.label(s.balance, s.difficulty)],
		"[color=#8a919c]%s: %s[/color]" % [s.season_name(), s.season_rules().text],
		Loc.t("골드 %d  (하루: 세금 +%.1f · 유지비 -%.1f = %s%.1f)") % [
			s.gold, s.daily_tax(), s.daily_upkeep(), "+" if s.daily_net() >= 0 else "", s.daily_net()],
		Loc.t("명성 %d · 승리한 전투 %d (완승 %d)") % [s.fame, s.battles_won,
			int(s.fame_sources.get("decisive", 0)) / max(1, int(s.balance.fame.decisive))],
		(Loc.t("성벽 %d / %d  (%d%%)") % [s.wall_hp, s.wall_max(), wall_pct]) + (
			Loc.t("  [color=#e0b36c]손상 -%d%%[/color]") % int(round(s.wall_scar_pct() * 100)) if s.wall_scar > 0 else ""),
		_outer_text(),
		Loc.t("병력 %d / %d — 보병 %d · 궁수 %d · 기병 %d") % [s.troop_total(), s.troop_cap(), s.troops.infantry, s.troops.archer, s.troops.cavalry] + (
			Loc.t("  [color=#e0b36c](충돌에 나간 기병 %d명, %d일 뒤 귀환)[/color]") % [int(s.cavalry_away.count), int(s.cavalry_away.back) - s.day]
			if not s.cavalry_away.is_empty() else "") + (
			Loc.t("  [color=#8fc98f](의무소 부상병 %d명)[/color]") % s.wounded_total() if s.wounded_total() > 0 else ""),
		Loc.t("훈련 단계 %d (공격력 +%d%%)") % [s.train_level, int(s.train_level * float(s.balance.prep.train_atk_per_level) * 100)] + (
			Loc.t(" · 정예병 %d명 (전력 +%d%%)") % [s.elite_count(), int(round(s.elite_share() * float(s.balance.elite.power_pct) * 100))]
			if s.elite_count() > 0 else ""),
		Loc.t("건설: %s") % _job_text(s.jobs.build),
		Loc.t("병력 준비: %s") % _job_text(s.jobs.troop),
	]
	if s.unpaid_days > 0:
		var grace := int(s.balance.upkeep.grace_days)
		var when: String = Loc.t("탈영 중") if s.unpaid_days > grace else Loc.t("%d일 뒤 탈영 시작") % (grace - s.unpaid_days + 1)
		lines.append(Loc.t("[color=#e06c6c]급료 미지급 %d일째 — 사기 저하 공격력 -%d%%, %s[/color]") % [
			s.unpaid_days, int(round(s.morale_penalty() * 100)), when])
	elif s.daily_net() < 0:
		lines.append(Loc.t("[color=#e0b36c]적자: 골드 %d로 약 %d일 버팁니다[/color]") % [s.gold, int(s.gold / -s.daily_net())])
	if s.game_over:
		lines.append(Loc.t("[color=#e06c6c][b]패배 — 새 게임을 시작하세요[/b][/color]"))
	elif s.victory:
		lines.append(Loc.t("[color=#8fd18f][b]임기 완료 — 승리![/b][/color]"))
	status_label.text = "\n".join(lines)


func _outer_text() -> String:
	var s = state
	match s.outer_state:
		"standing":
			return Loc.t("외성 %d / %d  (%d%%) · 무함락 %d년") % [s.outer_hp, s.outer_max(), 100.0 * s.outer_hp / s.outer_max(), s.outer_safe_years()]
		"fallen":
			return Loc.t("[color=#e06c6c]외성 함락됨 — 재건해야 외성 자리를 다시 씁니다[/color]") + (
				Loc.t(" (피난민 %d명)") % s.outer_refugees if s.outer_refugees > 0 else "")
	return Loc.t("외성 없음 (마을 %d회 확장 후 건설 가능)") % int(s.outer_rules().needs_expansions)


func _job_text(job: Dictionary) -> String:
	if job.is_empty():
		return Loc.t("없음")
	var names := {"repair": Loc.t("성벽 보수"), "hire": Loc.t("고용"), "train": Loc.t("훈련"), "expand": Loc.t("마을 확장")}
	var what: String = names.get(job.kind, "")
	if job.kind == "facility":
		what = "%s Lv%d" % [state.facility_def(job.id).name, job.level]
	elif job.kind == "outer":
		what = Loc.t("외성 재건") if job.rebuild else Loc.t("외성 건설")
	elif job.kind == "facility_repair":
		what = Loc.t("%s 수리") % state.facility_def(state.facilities[job.index].id).name
	return Loc.t("%s (%d일 남음)") % [what, job.days_left]


func _refresh_scouts() -> void:
	var s = state
	if s.lodge_level() == 0:
		scouts_label.text = Loc.t("정찰 막사가 없습니다. 시설에서 정찰 막사를 지으세요.")
		return
	var lines: Array = [Loc.t("정찰 막사 Lv%d · 레벨 상한 %d") % [s.lodge_level(), int(s.lodge_row().level_cap)]]
	for sc in s.scouts:
		var where := Loc.t("대기")
		for m in s.missions:
			if sc.id in m.scouts:
				where = Loc.t("%s %s (%d일)") % [Loc.t(RunState.DIR_NAMES[m.dir]), Loc.t("탐색 중") if m.phase == "out" else Loc.t("귀환 중"), m.timer]
		for t in s.support_trips:
			if t.scout == sc.id:
				where = (Loc.t("후방 지원 요청 중 (%d일)") if t.phase == "trip" else Loc.t("부상 회복 중 (%d일)")) % t.timer
		lines.append(Loc.t("· Lv%d 정찰병 (경험 %d) — %s") % [sc.level, sc.xp, where])
	if s.scouts.is_empty():
		lines.append(Loc.t("· 정찰병 없음 (다음 계절에 충원)"))
	scouts_label.text = "\n".join(lines)


func _refresh_facilities() -> void:
	var s = state
	var where := Loc.t("자리 %d/%d") % [s.inner_count(), s.slots()]
	if s.outer_state != "none":
		where += Loc.t(" · 외성 자리 %d/%d") % [s.outer_count(), s.outer_slots()]
	var lines: Array = [Loc.t("%s · 특수 시설 %d/%d · 마을 확장 %d/%d · 주민 %d") % [
		where, s.special_count(), s.special_cap(), s.expansions, s.max_expansions(), s.residents]]
	var parts: Array = []
	for f in s.facilities:
		var d: Dictionary = s.facility_def(f.id)
		var name := "%s Lv%d" % [d.name, f.level]
		if f.get("outer", false):
			name += Loc.t(" (외성)")
		if f.get("damaged", false):
			name = Loc.t("[color=#e06c6c]%s 파손[/color]") % name
		if s.is_special(f.id):
			name = "[color=#b07ce0]%s[/color]" % name
			if s.special_unpaid.has(f.id):
				name += Loc.t(" [color=#e06c6c](유지비 미납)[/color]")
		parts.append(name)
	lines.append(" · ".join(parts))
	facilities_label.text = "\n".join(lines)

	# Rebuild the build menu, keeping the selection when the same option is still there.
	var keep := {}
	if facility_select.selected >= 0 and facility_select.selected < facility_options.size():
		keep = facility_options[facility_select.selected]
	facility_options = []
	facility_select.clear()
	for i in s.facilities.size():
		if s.facilities[i].get("damaged", false):
			_add_repair_option(i)
	var defs: Array = s.balance.facilities.general + s.balance.facilities.special
	for d in defs:
		for i in s.facilities.size():
			if s.facilities[i].id == d.id and int(s.facilities[i].level) < 3 and not s.facilities[i].get("damaged", false):
				_add_facility_option(d, i)
		var built: bool = s.facilities.any(func(f): return f.id == d.id)
		if not built or d.get("multiple", false):
			_add_facility_option(d, -1)
			_add_facility_option(d, -1, true)
	var pick := 0
	for i in facility_options.size():
		var o: Dictionary = facility_options[i]
		if o.id == keep.get("id", "") and o.index == keep.get("index", -2) and o.outer == keep.get("outer", false) \
				and o.repair == keep.get("repair", false):
			pick = i
	if facility_options.size() > 0:
		facility_select.select(pick)
	buttons.major_repair.text = Loc.t("성벽 대보수 (손상 %d%%, %d골드, %d일)") % [
		int(round(s.wall_scar_pct() * 100)), s.major_repair_cost(), int(s.balance.wall_scar.major_repair_days)] \
		if s.wall_scar > 0 else Loc.t("성벽 대보수 (손상 없음)")
	var exp_cost: float = s.expansion_cost()
	buttons.expand.text = Loc.t("마을 확장 (%d골드, 10일)") % exp_cost if exp_cost >= 0 else Loc.t("마을 확장 (최대)")
	var oc: Dictionary = s.outer_cost()
	match s.outer_state:
		"standing":
			buttons.outer.text = Loc.t("외성 (서 있음)")
		"fallen":
			buttons.outer.text = Loc.t("외성 재건 (%d골드, %d일)") % [oc.cost, oc.days]
		_:
			buttons.outer.text = Loc.t("외성 건설 (%d골드, %d일)") % [oc.cost, oc.days] \
				if s.expansions >= int(s.outer_rules().needs_expansions) \
				else Loc.t("외성 건설 (마을 %d회 확장 후)") % int(s.outer_rules().needs_expansions)
	var why_support: String = s.support_check()
	if s.outer_state != "fallen":
		buttons.support.text = Loc.t("후방 지원 요청 (외성 함락 때)")
	elif why_support == "" or why_support.begins_with(Loc.t("쉬고")):
		buttons.support.text = Loc.t("후방 지원 요청 (%d번 남음, 보정 %+d)") % [s.support_left(), s.support_roll_bonus()]
	else:
		buttons.support.text = Loc.t("후방 지원 요청 (불가)")
	buttons.support.tooltip_text = why_support if why_support != "" else \
		Loc.t("정찰병 1명이 %d일 동안 후방에 다녀옵니다. 난수 %d~%d에 보정을 더해 지원금이 정해지며, 낮으면 정찰병이 다치거나 돌아오지 않습니다.") % [
			int(s.support_rules().trip_days), int(s.support_rules().roll_min), int(s.support_rules().roll_max)]
	var de: Dictionary = s.double_rules()
	for mode in ["intervene", "salvage"]:
		var why_cav: String = s.cavalry_check(mode)
		var b: Button = buttons["cav_" + mode]
		b.disabled = why_cav != ""
		var m: Dictionary = de[mode]
		b.tooltip_text = (why_cav + "\n\n" if why_cav != "" else "") + (
			Loc.t("두 세력이 싸우는 도중에 기병을 모두 보냅니다. 기병 손실 %d~%d%%, 전리품 %d배, 승자 병력 추가 -%d%%, 공멸 범위가 넓어집니다.") % [
				int(float(m.loss[0]) * 100), int(float(m.loss[1]) * 100), int(m.loot_mult), int(float(m.winner_extra_cut) * 100)]
			if mode == "intervene" else
			Loc.t("싸움이 끝난 뒤 기병을 모두 보내 전리품을 챙깁니다. 기병 손실 %d~%d%%.") % [int(float(m.loss[0]) * 100), int(float(m.loss[1]) * 100)]) + \
			Loc.t(" 기병은 %d일 동안 성을 비웁니다.") % s.cavalry_trip_days()
	var why_elite: String = s.elite_check()
	var el: Dictionary = s.balance.elite
	buttons.elite.tooltip_text = (why_elite + "\n\n" if why_elite != "" else "") + \
		Loc.t("병사 %d명을 정예병으로 키웁니다 (세금 %d일치, 훈련과 같은 기간). 정예병 비율만큼 전력이 오르고 (모두 정예면 +%d%%), 정예병 1명마다 하루 유지비 +%.2f.") % [
			int(el.batch), int(el.cost_tax_days), int(float(el.power_pct) * 100), float(el.upkeep_per_day)]
	if s.facility_mod("elite") <= 0:
		buttons.elite.disabled = true
	buttons.outer.tooltip_text = Loc.t("외성이 서 있는 동안 전투 피해를 먼저 받습니다. 함락되면 외성 시설이 파손되고, 몬스터면 주민이 피난하고 침략군이면 국고를 약탈당합니다. 계절마다 유지비 세금 %d일치.") % int(s.outer_rules().upkeep_tax_days_per_season)
	if s.facility_mod("festival") <= 0:
		buttons.festival.text = Loc.t("축제 열기 (광장 필요)")
	elif s.festival_year == s.year():
		buttons.festival.text = Loc.t("축제 열기 (올해는 열었음)")
	else:
		buttons.festival.text = Loc.t("축제 열기 (%d골드, 명성 +%d)") % [s.festival_cost(), s.festival_fame()]


func _add_repair_option(index: int) -> void:
	var s = state
	var why: String = s.facility_repair_check(index)
	if why != "" and not why.begins_with(Loc.t("건설 작업이")) and not why.begins_with(Loc.t("골드가")):
		return  # an outer facility cannot be repaired until the outer wall is rebuilt
	var c: Dictionary = s.facility_repair_cost()
	var f: Dictionary = s.facilities[index]
	facility_select.add_item(Loc.t("%s Lv%d 수리 (%d골드, %d일)") % [s.facility_def(f.id).name, f.level, c.cost, c.days])
	facility_select.set_item_tooltip(facility_select.item_count - 1, Loc.t("파손된 시설은 수리할 때까지 효과가 없습니다."))
	facility_options.append({"id": f.id, "index": index, "outer": false, "repair": true})


func _add_facility_option(d: Dictionary, index: int, outer: bool = false) -> void:
	var s = state
	var c: Dictionary = s.facility_cost(d.id, index)
	var verb: String = (Loc.t("외성에 건설") if outer else Loc.t("건설")) if index < 0 else Loc.t("Lv%d로") % c.level
	var text := Loc.t("%s %s (%d골드, %d일)") % [d.name, verb, c.cost, c.days]
	if index >= 0 and s.facilities[index].get("outer", false):
		text = Loc.t("%s (외성) %s (%d골드, %d일)") % [d.name, verb, c.cost, c.days]
	var why: String = s.facility_check(d.id, index, outer)
	if why != "" and not why.begins_with(Loc.t("건설 작업이")) and not why.begins_with(Loc.t("골드가")):
		return  # hide what cannot be built at all right now (no slot, cap, already built)
	facility_select.add_item(text)
	var effect_text := ""
	if not s.is_special(d.id):
		effect_text = d.levels[c.level - 1].text
		if d.levels[c.level - 1].has("note"):
			effect_text += Loc.t(" (시제품 미구현: %s)") % d.levels[c.level - 1].note
	else:
		effect_text = Loc.t("%s · %s 카드 사용 · 계절마다 유지비 세금 %d일치") % [d.levels[c.level - 1].get("text", ""), d.school, int(d.upkeep_tax_days_per_season)]
	facility_select.set_item_tooltip(facility_select.item_count - 1, effect_text)
	facility_options.append({"id": d.id, "index": index, "outer": outer, "repair": false})


func _refresh_staff() -> void:
	var s = state
	var lines: Array = []
	for m in s.staff:
		var role: Dictionary = s.staff_role(m.id)
		var state_text := ""
		match String(m.state):
			"ok":
				state_text = Loc.t("%d단계%s · %s") % [m.level, Loc.t(" (후임, 효과 절반)") if m.rookie else "", role.effect_text]
			"injured":
				state_text = Loc.t("[color=#e0b36c]중상 — %d일 뒤 복귀[/color]") % int(m.timer)
			"appointing":
				state_text = Loc.t("[color=#e0b36c]후임 부임까지 %d일[/color]") % int(m.timer)
			"dead":
				state_text = Loc.t("[color=#e06c6c]전사 — 효과와 조언 없음[/color]")
		lines.append("· [b]%s[/b]: %s" % [role.name, state_text])
	staff_label.text = "\n".join(lines)
	var dead: String = s.dead_staff()
	buttons.appoint.disabled = dead == "" or s.appoint_check(dead) != ""
	buttons.appoint.text = Loc.t("후임 임명 (%s, %d골드, %d일)") % [s.staff_role(dead).name, s.successor_cost(), int(s.staff_rules().successor_days)] \
		if dead != "" else Loc.t("후임 임명 (전사한 참모 없음)")
	buttons.appoint.tooltip_text = s.appoint_check(dead) if dead != "" else Loc.t("참모가 전사하면 세금 %d일치로 후임을 부를 수 있습니다.") % int(s.staff_rules().successor_tax_days)


func _refresh_bard() -> void:
	var s = state
	var tier: Dictionary = s.bard_tier()
	var lines: Array = [Loc.t("%s · 정확도 %d%% (식당 Lv%d)") % [tier.name, int(round(s.bard_accuracy() * 100)), s.facility_level("mess_hall")]]
	if not s.bard.is_empty():
		for l in s.bard.lines:
			lines.append(Loc.t("· %d년 차: \"%s\" — [b]%s[/b]") % [int(s.bard.year), l.text, l.meaning])
	bard_label.text = "\n".join(lines)
	for song in [2, 3]:
		var b: Button = buttons["song%d" % song]
		var why: String = s.song_check(song)
		var cost: float = s.song_cost(song)
		b.disabled = why != ""
		b.text = "%s (%s)" % [Loc.t("두 번째 곡") if song == 2 else Loc.t("세 번째 곡"), Loc.t("무료") if cost <= 0.0 else Loc.t("%d골드") % cost]
		b.tooltip_text = (why + "\n\n" if why != "" else "") + (
			Loc.t("올해 침공하는 쪽 (몬스터 / 침략군 / 양쪽)을 노래합니다.") if song == 2 else Loc.t("올해 침공 시기 (상반기 / 하반기)를 노래합니다.")) + \
			Loc.t(" 정확도는 첫 곡과 같고, 음유시인이 머무는 봄에만 들을 수 있습니다.")


func _refresh_threats() -> void:
	var s = state
	var lines: Array = []
	for inv in s.known_threats():
		if inv.known >= 0:
			lines.append("· [b]%s[/b]: %s" % [Loc.t(RunState.DIR_NAMES[inv.dir]), s.describe_invasion(inv)])
		if inv.get("event", "") == "pincer" and int(inv.pincer.known) >= 0:
			lines.append("· [b]%s[/b]: %s" % [Loc.t(RunState.DIR_NAMES[inv.pincer.dir]), s.describe_pincer(inv)])
	if lines.is_empty():
		lines.append(Loc.t("알려진 위협 없음. 정찰병이 없는 방향은 공격 %d일 전에야 소문으로 알 수 있습니다.") % int(s.balance.rumor_days))
	threats_label.text = "\n".join(lines)


func _refresh_cards() -> void:
	var s = state
	for box in [peace_box, pack_box, merchant_box, hand_box, field_box]:
		for c in box.get_children():
			c.queue_free()

	peace_panel.visible = not s.pending_peace.is_empty()
	if peace_panel.visible:
		peace_label.text = "[b]%s[/b] — %s" % [s.pending_peace.name, s.pending_peace.text]
		for i in s.pending_peace.options.size():
			var o: Dictionary = s.pending_peace.options[i]
			var b := Button.new()
			var cost: float = s.peace_option_cost(i)
			b.text = o.label + (Loc.t(" · %d골드") % cost if cost > 0.0 else "")
			var why: String = s.peace_option_check(i)
			b.disabled = why != ""
			b.tooltip_text = why if why != "" else o.result
			var index: int = i
			b.pressed.connect(func(): _act(func(): return s.choose_peace(index)))
			peace_box.add_child(b)

	pack_panel.visible = not s.pending_pack.is_empty()
	report_label.text = "\n".join(s.last_report.map(func(line): return "· " + str(line)))
	for id in s.pending_pack:
		var b := _card_button(id)
		b.pressed.connect(func(): _act(func(): s.choose_pack_card(id)))
		pack_box.add_child(b)

	merchant_panel.visible = not s.merchant.is_empty() and not (s.game_over or s.victory)
	for id in s.merchant:
		var col := VBoxContainer.new()
		col.add_child(_card_button(id))
		var buy := Button.new()
		buy.text = Loc.t("구매 · %d골드") % s.merchant_price(id)
		var why_buy: String = s.merchant_check(id)
		buy.disabled = why_buy != ""
		buy.tooltip_text = why_buy
		buy.pressed.connect(func(): _act(func(): return s.buy_from_merchant(id)))
		col.add_child(buy)
		merchant_box.add_child(col)

	if not transmute_from in s.hand or s.can_use(transmute_from) != "":
		transmute_from = ""
	var must_sell: bool = s.hand.size() > int(s.balance.cards.hand_max)
	for id in s.hand:
		var col := VBoxContainer.new()
		var b := _card_button(id)
		var sell := Button.new()
		if transmute_from != "":
			# Picking the card that transmutation sells.
			if id == transmute_from:
				b.tooltip_text += Loc.t("\n\n판매할 카드를 고르는 중입니다.")
				sell.text = Loc.t("변환 취소")
				sell.pressed.connect(_cancel_transmute)
				b.pressed.connect(_cancel_transmute)
			else:
				var mult: float = float(s.cards_by_id[transmute_from].effect.transmute_mult)
				sell.text = Loc.t("변환 판매 · %d골드") % round(s.sell_price(id) * mult)
				sell.tooltip_text = Loc.t("이 카드를 판매가의 %s배에 팝니다.") % str(mult)
				sell.pressed.connect(_transmute.bind(id))
				b.pressed.connect(_transmute.bind(id))
		else:
			var why: String = s.can_use(id)
			if why != "":
				b.tooltip_text += Loc.t("\n\n사용 불가: ") + why
				b.modulate = Color(1, 1, 1, 0.55)
			if why == "" and s.cards_by_id[id].effect.has("transmute_mult"):
				b.pressed.connect(_start_transmute.bind(id))
			else:
				b.pressed.connect(func(): _act(func(): return s.use_card(id)))
			var price: float = s.sell_price(id)
			sell.text = (Loc.t("판매해야 함 · ") if must_sell else Loc.t("판매 · ")) + Loc.t("%d골드") % price
			sell.pressed.connect(func(): _act(func(): s.sell_card(id)))
		col.add_child(b)
		col.add_child(sell)
		hand_box.add_child(col)

	for i in s.field.size():
		var f: Dictionary = s.field[i]
		var c: Dictionary = s.cards_by_id[f.id]
		var b := Button.new()
		b.text = "%s%s  ✕" % [c.name, Loc.t(" (강화)") if f.enhanced else ""]
		b.tooltip_text = c.text + Loc.t("\n클릭하면 필드에서 제거합니다.")
		var index: int = i
		b.pressed.connect(func(): _act(func(): s.remove_field(index)))
		field_box.add_child(b)


func _card_button(id: String) -> Button:
	var c: Dictionary = state.cards_by_id[id]
	var b := Button.new()
	b.custom_minimum_size = Vector2(190, 110)
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var kind := Loc.t("액티브") if c.kind == "active" else Loc.t("비액티브")
	var lock := ""
	if c.facility != null:
		lock = Loc.t("\n[%s 필요]") % Loc.t(FACILITY_NAMES[c.facility])
	b.text = "%s\n%s · %s\n%s%s" % [c.name, Loc.t(RARITY_NAMES[c.rarity]), kind, c.text, lock]
	b.tooltip_text = "%s (%s %s)\n%s" % [c.name, Loc.t(RARITY_NAMES[c.rarity]), kind, c.text]
	b.add_theme_color_override("font_color", RARITY_COLORS[c.rarity])
	return b


func _refresh_buttons() -> void:
	var s = state
	var blocked: bool = s.is_blocked()
	var battle: bool = not s.pending_battle.is_empty()
	var ended: bool = s.game_over or s.victory
	for key in ["day", "event", "season"]:
		buttons[key].disabled = blocked
	for key in ["scout1", "scout2", "repair", "major_repair", "infantry", "archer", "cavalry", "train", "elite", "build", "expand", "outer", "support", "festival",
			"dismiss_infantry", "dismiss_archer", "dismiss_cavalry"]:
		buttons[key].disabled = ended or battle
	buttons.fight.disabled = not battle
	buttons.fight.text = Loc.t("전투 시작 (%s)") % Loc.t(RunState.DIR_NAMES[s.pending_battle.dir]) if battle else Loc.t("전투 시작")
