extends Control
## Card pool screen shown before a run: pick 25 cards under the pool rules, or load the
## recommended pool or a saved preset. Emits start_requested with the chosen card ids.
const Loc = preload("res://scripts/core/loc.gd")

signal start_requested(pool_ids: Array)
signal closed
signal language_requested(code: String)

const CardPool = preload("res://scripts/core/card_pool.gd")
const Unlocks = preload("res://scripts/core/unlocks.gd")

const RARITY_NAMES := {"common": "일반", "rare": "희귀", "hero": "영웅", "legend": "전설"}
const RARITY_COLORS := {
	"common": Color("b8b8b8"), "rare": Color("6ca6e0"), "hero": Color("b07ce0"), "legend": Color("e0b36c"),
}
const FACILITY_NAMES := {"cathedral": "성당", "mage_tower": "마법사의 탑", "alchemy": "연금술 공방", "dragon": "용 사육장"}
const KIND_FILTERS := [["all", "전체 종류"], ["active", "액티브"], ["passive", "비액티브"]]
const RARITY_FILTERS := [["all", "전체 등급"], ["common", "일반"], ["rare", "희귀"], ["hero", "영웅"], ["legend", "전설"]]
const GROUP_FILTERS := [["all", "일반 + 판타지"], ["base", "일반 카드"], ["fantasy", "판타지 카드"]]

var balance: Dictionary
var cards: Array = []
var cards_by_id: Dictionary = {}
var preset_path: String = CardPool.PRESET_PATH
var selected: Array = []  # card ids, in the order they were picked
var unlocked: Array = []  # unlock condition ids met in earlier runs
var note := ""  # one-line answer to the last click, e.g. "the pool is full"

var catalog: GridContainer
var pool_list: VBoxContainer
var rules_label: RichTextLabel
var problems_label: Label
var kind_filter: OptionButton
var rarity_filter: OptionButton
var group_filter: OptionButton
var start_button: Button
var cancel_button: Button
var preset_load: Array = []
var preset_save: Array = []
var catalog_buttons := {}  # card id -> Button


func setup(p_balance: Dictionary, p_cards: Array, initial: Array, p_unlocked: Array = []) -> void:
	unlocked = p_unlocked
	balance = p_balance
	cards = p_cards
	for c in cards:
		cards_by_id[c.id] = c
	selected = initial.duplicate()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()
	refresh()


func open(initial: Array, can_cancel: bool) -> void:
	selected = initial.duplicate()
	cancel_button.visible = can_cancel
	visible = true
	refresh()


# ---------------------------------------------------------------- layout

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = Color("1e2126")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	var top := HBoxContainer.new()
	root.add_child(top)
	var title := Label.new()
	title.text = Loc.t("카드 풀 고르기 · 이번 판의 카드팩은 이 25장에서만 나옵니다")
	title.add_theme_font_size_override("font_size", 22)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	# The language picker shows each language in its own words, so anyone can find theirs.
	var lang_label := Label.new()
	lang_label.text = "언어 / Language"
	top.add_child(lang_label)
	var lang := OptionButton.new()
	lang.name = "language"
	for l in Loc.LANGUAGES:
		lang.add_item(l[1])
		if l[0] == Loc.language():
			lang.select(lang.item_count - 1)
	lang.item_selected.connect(func(i): language_requested.emit(Loc.LANGUAGES[i][0]))
	top.add_child(lang)
	rules_label = RichTextLabel.new()
	rules_label.bbcode_enabled = true
	rules_label.fit_content = true
	root.add_child(rules_label)

	var filters := HBoxContainer.new()
	root.add_child(filters)
	kind_filter = _filter(filters, KIND_FILTERS)
	rarity_filter = _filter(filters, RARITY_FILTERS)
	group_filter = _filter(filters, GROUP_FILTERS)
	var hint := Label.new()
	hint.text = Loc.t("  카드를 누르면 풀에 넣고, 다시 누르면 뺍니다. 판타지 카드는 특수 시설을 지어야 쓸 수 있습니다.")
	hint.add_theme_color_override("font_color", Color("8a919c"))
	filters.add_child(hint)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 16)
	root.add_child(body)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	catalog = GridContainer.new()
	catalog.columns = 5
	catalog.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(catalog)
	for c in cards:
		var b := Button.new()
		b.toggle_mode = true
		b.custom_minimum_size = Vector2(200, 96)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var col: Color = RARITY_COLORS[c.rarity]
		for key in ["font_color", "font_pressed_color", "font_hover_color", "font_hover_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(key, col)
		b.add_theme_color_override("font_disabled_color", col.darkened(0.55))
		var id: String = c.id
		b.pressed.connect(func(): toggle(id))
		catalog.add_child(b)
		catalog_buttons[id] = b

	var side := VBoxContainer.new()
	side.custom_minimum_size.x = 300
	side.add_theme_constant_override("separation", 6)
	body.add_child(side)
	_heading(side, Loc.t("고른 카드"))
	var pool_scroll := ScrollContainer.new()
	pool_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pool_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side.add_child(pool_scroll)
	pool_list = VBoxContainer.new()
	pool_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pool_scroll.add_child(pool_list)

	problems_label = Label.new()
	problems_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	problems_label.add_theme_color_override("font_color", Color("e06c6c"))
	side.add_child(problems_label)

	_heading(side, Loc.t("풀 불러오기 / 저장"))
	var rec := Button.new()
	rec.text = Loc.t("추천 풀 불러오기")
	rec.pressed.connect(func(): load_ids(CardPool.recommended(balance)))
	side.add_child(rec)
	for i in CardPool.PRESET_SLOTS:
		var row := HBoxContainer.new()
		side.add_child(row)
		var slot := i
		var l := Button.new()
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.pressed.connect(func(): load_ids(CardPool.load_presets(preset_path)[slot]))
		row.add_child(l)
		preset_load.append(l)
		var s := Button.new()
		s.text = Loc.t("저장")
		s.pressed.connect(func(): save_slot(slot))
		row.add_child(s)
		preset_save.append(s)
	var clear := Button.new()
	clear.text = Loc.t("모두 비우기")
	clear.pressed.connect(func(): load_ids([]))
	side.add_child(clear)

	start_button = Button.new()
	start_button.custom_minimum_size.y = 44
	start_button.pressed.connect(func(): start_requested.emit(selected.duplicate()))
	side.add_child(start_button)
	cancel_button = Button.new()
	cancel_button.text = Loc.t("돌아가기 (지금 판 계속)")
	cancel_button.pressed.connect(func():
		visible = false
		closed.emit())
	side.add_child(cancel_button)


func _filter(parent: Control, items: Array) -> OptionButton:
	var o := OptionButton.new()
	for it in items:
		o.add_item(Loc.t(it[1]))
	o.item_selected.connect(func(_i): refresh())
	parent.add_child(o)
	return o


func _heading(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", Color("8a919c"))
	parent.add_child(l)


# ---------------------------------------------------------------- actions

func toggle(id: String) -> void:
	note = ""
	if id in selected:
		selected.erase(id)
	elif not CardPool.is_unlocked(cards_by_id[id], unlocked):
		note = Loc.t("아직 해금되지 않은 카드입니다.")
	elif selected.size() >= int(balance.cards.pool_rules.size):
		note = Loc.t("%d장이 다 찼습니다. 먼저 한 장을 빼세요.") % int(balance.cards.pool_rules.size)
	else:
		selected.append(id)
	refresh()


func load_ids(ids: Array) -> void:
	note = ""
	selected = ids.filter(func(id): return cards_by_id.has(id) and CardPool.is_unlocked(cards_by_id[id], unlocked))
	refresh()


func save_slot(slot: int) -> void:
	CardPool.save_preset(slot, selected, preset_path)
	refresh()


func unlock_count() -> int:
	return cards.filter(func(c): return c.unlock != null and c.unlock in unlocked).size()


func is_valid() -> bool:
	return CardPool.problems(selected, cards_by_id, balance, unlocked).is_empty()


# ---------------------------------------------------------------- refresh

func refresh() -> void:
	var rules: Dictionary = balance.cards.pool_rules
	var n := CardPool.counts(selected, cards_by_id)
	var parts: Array = [
		_rule(Loc.t("총 %d / %d장") % [n.total, int(rules.size)], n.total == int(rules.size)),
		_rule(Loc.t("액티브 %d (%d 이상)") % [n.active, int(rules.min_active)], n.active >= int(rules.min_active)),
		_rule(Loc.t("비액티브 %d (%d 이상)") % [n.passive, int(rules.min_passive)], n.passive >= int(rules.min_passive)),
		_rule(Loc.t("영웅 %d (%d 이하)") % [n.hero, int(rules.max_hero)], n.hero <= int(rules.max_hero)),
		_rule(Loc.t("전설 %d (%d 이하)") % [n.legend, int(rules.max_legend)], n.legend <= int(rules.max_legend)),
		Loc.t("일반 %d · 희귀 %d · 판타지 %d") % [n.common, n.rare, n.fantasy],
		Loc.t("해금 카드 %d / %d") % [unlock_count(), cards.filter(func(c): return c.unlock != null).size()],
	]
	rules_label.text = "   ".join(parts)

	for c in cards:
		var b: Button = catalog_buttons[c.id]
		b.visible = _passes_filters(c)
		var unlocked_card := CardPool.is_unlocked(c, unlocked)
		var picked: bool = c.id in selected
		b.set_pressed_no_signal(picked)
		b.disabled = not unlocked_card
		var note := ""
		if not unlocked_card:
			note = Loc.t("\n[해금: %s · %s]") % [Unlocks.text(c.unlock),
				"·".join(Unlocks.allowed_difficulties(balance, c.rarity))]
		elif c.unlock != null:
			note = Loc.t("\n[해금한 카드]")
		elif c.facility != null:
			note = Loc.t("\n[%s 필요]") % Loc.t(FACILITY_NAMES[c.facility])
		var kind := Loc.t("액티브") if c.kind == "active" else Loc.t("비액티브")
		b.text = "%s%s\n%s · %s%s" % ["✔ " if picked else "", c.name, Loc.t(RARITY_NAMES[c.rarity]), kind, note]
		var tip: String = "%s (%s %s)\n%s" % [c.name, Loc.t(RARITY_NAMES[c.rarity]), kind, c.text]
		if c.effect == null:
			tip += Loc.t("\n(시제품에서 아직 효과가 없는 카드)")
		if not unlocked_card and Unlocks.waiting_text(c.unlock) != "":
			tip += "\n(%s)" % Unlocks.waiting_text(c.unlock)
		if not unlocked_card:
			tip += Loc.t("\n(%s에서 해금할 수 있습니다%s)") % [", ".join(Unlocks.allowed_difficulties(balance, c.rarity)),
				Loc.t(", 조건을 맞춘 채 클리어해야 합니다") if c.rarity == "legend" else ""]
		b.tooltip_text = tip

	for child in pool_list.get_children():
		child.queue_free()
	var order := {"legend": 0, "hero": 1, "rare": 2, "common": 3}
	var sorted := selected.duplicate()
	sorted.sort_custom(func(a, b):
		var ca: Dictionary = cards_by_id[a]
		var cb: Dictionary = cards_by_id[b]
		if ca.kind != cb.kind:
			return ca.kind == "active"
		return order[ca.rarity] < order[cb.rarity])
	for id in sorted:
		var c: Dictionary = cards_by_id[id]
		var row := Button.new()
		row.text = "%s  (%s · %s)  ✕" % [c.name, Loc.t(RARITY_NAMES[c.rarity]), Loc.t("액티브") if c.kind == "active" else Loc.t("비액티브")]
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.add_theme_color_override("font_color", RARITY_COLORS[c.rarity])
		var cid: String = id
		row.pressed.connect(func(): toggle(cid))
		pool_list.add_child(row)

	var probs := CardPool.problems(selected, cards_by_id, balance, unlocked)
	problems_label.text = "\n".join(([note] if note != "" else []) + probs)
	start_button.disabled = not probs.is_empty()
	start_button.text = Loc.t("이 풀로 시작") if probs.is_empty() else Loc.t("규칙을 맞추면 시작할 수 있습니다")

	var presets := CardPool.load_presets(preset_path)
	for i in CardPool.PRESET_SLOTS:
		var ids: Array = presets[i]
		preset_load[i].text = Loc.t("프리셋 %d 불러오기 (%s)") % [i + 1, Loc.t("%d장") % ids.size() if not ids.is_empty() else Loc.t("비어 있음")]
		preset_load[i].disabled = ids.is_empty()


func _rule(text: String, ok: bool) -> String:
	return "[color=%s]%s %s[/color]" % ["#8fd18f" if ok else "#e06c6c", "✔" if ok else "✘", text]


func _passes_filters(c: Dictionary) -> bool:
	var k: String = KIND_FILTERS[max(kind_filter.selected, 0)][0]
	var r: String = RARITY_FILTERS[max(rarity_filter.selected, 0)][0]
	var g: String = GROUP_FILTERS[max(group_filter.selected, 0)][0]
	if k != "all" and c.kind != k:
		return false
	if r != "all" and c.rarity != r:
		return false
	if g == "base" and c.facility != null:
		return false
	if g == "fantasy" and c.facility == null:
		return false
	return true
