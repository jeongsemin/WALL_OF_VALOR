extends SceneTree
## Plays in English and looks for Korean text left untranslated.
##   godot --headless -s tests/loc_test.gd
## 1. Bot runs on every difficulty with the build options that reach most events (outer wall,
##    elites, special facilities): every log line and battle report.
## 2. The main scene, pressing its buttons like the UI smoke test: every label, button, tooltip
##    and menu item on screen, checked every few presses.
## Ends with "loc test: N texts checked, M with Korean" and lists them; also checks that the
## language switch rebuilds the screen in the other language.

const Loc = preload("res://scripts/core/loc.gd")
const Bot = preload("res://tests/bot.gd")
const DataLoader = preload("res://scripts/core/data_loader.gd")
const RunState = preload("res://scripts/core/run_state.gd")
const ALLOWED := ["언어 / Language", "한국어"]  # the language picker names Korean in Korean

var checked := 0
var found := {}  # text with Korean -> where it was seen


func _init() -> void:
	Loc.keep_locale = true
	TranslationServer.set_locale("en")
	_bot_runs()
	await _ui_run()
	print("loc test: %d texts checked, %d with Korean" % [checked, found.size()])
	for t in found:
		print("  [%s] %s" % [found[t], t.replace("\n", " / ").left(200)])
	quit(1 if found.size() > 0 else 0)


func _check(text: String, where: String) -> void:
	checked += 1
	if text in ALLOWED:
		return
	for i in text.length():
		var c := text.unicode_at(i)
		if c >= 0xAC00 and c <= 0xD7A3:
			if not found.has(text):
				found[text] = where
			return


func _bot_runs() -> void:
	var data := DataLoader.load_all()
	var setups := [["easy", "", false], ["normal", "", true], ["hard", "", true],
		["normal", "cathedral", true], ["normal", "mage_tower", false], ["normal", "alchemy", true], ["normal", "dragon", true]]
	var seed_value := 11
	for st in setups:
		Bot.build_outer = st[2]
		Bot.use_elite = st[2]
		Bot.build_special = st[1]
		var pool: Array = Bot.special_pool(data.balance, data.cards, st[1]) if st[1] != "" else []
		for k in 2:
			seed_value += 1
			var s := RunState.new()
			s.logged.connect(func(t): _check(t, "bot log"))
			s.setup(data.balance, data.cards, data.enemies, seed_value, pool, st[0])
			Bot.play_run(s)
			_check(s.date_text(), "date")
	Bot.build_special = ""


func _ui_run() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	main.unlock_path = "user://loc_progress.json"
	root.add_child(main)
	current_scene = main
	await process_frame
	_scan(main, "pool screen")
	print("english sample: %s | %s" % [main.pool_screen.rules_label.get_parsed_text().left(80), main.buttons.fight.text])
	main.pool_screen.start_button.pressed.emit()
	for seed_value in [5, 9]:
		main.new_run(seed_value)
		var presses := 0
		while presses < 1500 and not main.state.game_over and not main.state.victory:
			var s = main.state
			if not s.pending_peace.is_empty():
				main.peace_box.get_child(presses % main.peace_box.get_child_count()).pressed.emit()
			elif not s.pending_pack.is_empty():
				main.pack_box.get_child(0).pressed.emit()
			elif s.hand.size() > int(s.balance.cards.hand_max):
				main.hand_box.get_child(0).get_child(1).pressed.emit()
			elif not s.pending_battle.is_empty():
				if not s.hand.is_empty():
					main.hand_box.get_child(0).get_child(0).pressed.emit()
				main.buttons.fight.pressed.emit()
			else:
				if not s.idle_scouts().is_empty():
					main.dir_select.select(presses % 4)
					main.buttons.scout1.pressed.emit()
				for key in ["repair", "expand", "festival", "infantry", "archer", "train", "outer", "support"]:
					if main.buttons.has(key):
						main.buttons[key].pressed.emit()
				if main.facility_select.item_count > 0:
					main.facility_select.select(presses % main.facility_select.item_count)
					main.buttons.build.pressed.emit()
				main.buttons.event.pressed.emit()
			if presses % 10 == 0:
				_scan(main, "screen")
			presses += 1
			await process_frame
		_scan(main, "screen at the end")
	# The language switch rebuilds everything in Korean, keeping the picked cards.
	var picked: Array = main.pool_screen.selected.duplicate()
	main.set_language("ko")
	await process_frame
	await process_frame
	var again = current_scene
	if again == main or Loc.language() != "ko" or again.pool_screen.selected != picked \
			or not "장" in again.pool_screen.rules_label.text:
		found["language switch did not rebuild the screen in Korean"] = "switch: same scene %s, language %s, kept %s" % [
			again == main, Loc.language(), again.pool_screen.selected == picked if again != null else false]
	else:
		print("language switch: rebuilt in Korean, %d picked cards kept: %s" % [picked.size(), again.pool_screen.rules_label.text.left(60)])
	Loc.set_language("en", false)


func _scan(node: Node, where: String) -> void:
	if node is CanvasItem and not node.is_visible_in_tree():
		return
	if node is RichTextLabel:
		_check(node.get_parsed_text(), where)
	elif node is Label:
		_check(node.text, where)
	elif node is OptionButton:
		for i in node.item_count:
			_check(node.get_item_text(i), where)
			_check(node.get_item_tooltip(i), where)
	elif node is Button:
		_check(node.text, where)
	if node is Control:
		_check(node.tooltip_text, where)
	for c in node.get_children():
		_scan(c, where)
