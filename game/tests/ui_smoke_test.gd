extends SceneTree
## Loads the main scene and presses its buttons like a player would.
## Run from the game folder:
##   godot --headless -s tests/ui_smoke_test.gd
## Script errors show up in the output; the run ends with "UI smoke test done".

func _init() -> void:
	TranslationServer.set_locale("ko")  # the checks read the Korean source texts
	preload("res://scripts/core/loc.gd").keep_locale = true
	var main = load("res://scenes/main.tscn").instantiate()
	main.unlock_path = "user://smoke_progress.json"
	if FileAccess.file_exists(main.unlock_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(main.unlock_path))
	root.add_child(main)
	await process_frame

	# Card pool screen: shown first; start stays off until the pool follows the rules.
	var ps = main.pool_screen
	ps.preset_path = "user://smoke_pool_presets.json"
	if not ps.visible:
		push_error("pool screen should open on start")
	ps.load_ids([])
	if not ps.start_button.disabled:
		push_error("start must be disabled for an empty pool")
	for c in main.data.cards:
		ps.toggle(c.id)
	print("pool screen: picked %d, problems: %s" % [ps.selected.size(), ps.problems_label.text.replace("\n", " / ")])
	ps.rarity_filter.select(3)
	ps.refresh()
	ps.load_ids(main.data.balance.cards.default_pool)
	ps.save_slot(0)
	ps.load_ids([])
	ps.preset_load[0].pressed.emit()
	if ps.start_button.disabled:
		push_error("the saved recommended pool should be valid")
	ps.start_button.pressed.emit()
	if ps.visible or main.state.pool != main.data.balance.cards.default_pool:
		push_error("start should begin a run with the chosen pool")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(ps.preset_path))
	main.buttons.new.pressed.emit()
	if not ps.visible or not ps.cancel_button.visible:
		push_error("new game reopens the pool screen with a way back")
	ps.cancel_button.pressed.emit()
	main.new_run(3)

	var presses := 0
	var battles := 0
	var peace_picks := 0
	while presses < 4000 and not main.state.game_over and not main.state.victory and battles < 8:
		var s = main.state
		if not s.pending_peace.is_empty():
			main.peace_box.get_child(main.peace_box.get_child_count() - 1).pressed.emit()
			peace_picks += 1
		elif not s.pending_pack.is_empty():
			main.pack_box.get_child(0).pressed.emit()
		elif s.hand.size() > int(s.balance.cards.hand_max):
			main.hand_box.get_child(0).get_child(1).pressed.emit()
		elif not s.pending_battle.is_empty():
			if not s.hand.is_empty():
				main.hand_box.get_child(0).get_child(0).pressed.emit()
			main.buttons.fight.pressed.emit()
			battles += 1
		else:
			if not s.idle_scouts().is_empty():
				main.dir_select.select(presses % 4)
				main.buttons.scout1.pressed.emit()
			main.buttons.repair.pressed.emit()
			if s.unpaid_days > 0:
				main.buttons.dismiss_infantry.pressed.emit()
			if main.facility_select.item_count > 0:
				main.facility_select.select(presses % main.facility_select.item_count)
				main.buttons.build.pressed.emit()
			main.buttons.expand.pressed.emit()
			main.buttons.festival.pressed.emit()
			main.buttons.infantry.pressed.emit()
			main.buttons.event.pressed.emit()
		presses += 1
		await process_frame

	# Outer wall: the button builds it after 3 expansions; outer slots show up in the build menu.
	main.new_run(7)
	var o = main.state
	o.expansions = 4
	o.gold = 1000000.0
	main.refresh()
	if not main.buttons.outer.text.begins_with("외성 건설 ("):
		push_error("outer wall button should offer the build: " + main.buttons.outer.text)
	main.buttons.outer.pressed.emit()
	for i in 40:
		o.advance_day()
	main.refresh()
	if o.outer_state != "standing" or not main.status_label.get_parsed_text().contains("외성 "):
		push_error("the outer wall should stand and show in the status")
	var outer_items := 0
	for i in main.facility_select.item_count:
		if main.facility_select.get_item_text(i).contains("외성에 건설"):
			outer_items += 1
	if outer_items == 0:
		push_error("the build menu should offer outer slots")
	print("outer wall: %s, %d outer build options" % [main.buttons.outer.text, outer_items])
	# Support from the rear: once the outer wall has fallen, the button sends a scout.
	o.facilities.append({"id": "scout_lodge", "level": 1})
	o._sync_scout_count()
	o.outer_state = "fallen"
	o.outer_fall_tax = o.daily_tax()
	main.refresh()
	var support_text: String = main.buttons.support.text
	main.buttons.support.pressed.emit()
	if o.support_trips.size() != 1 or not main.scouts_label.get_parsed_text().contains("후방 지원 요청 중"):
		push_error("the support button should send a scout to the rear")
	print("support: %s -> %s" % [support_text, main.buttons.support.text])

	# Unlock progress: meeting a condition saves it and opens the card on the pool screen.
	main.state.fame = 2600
	main.refresh()
	if not "fame_2500" in main.unlocked or not FileAccess.file_exists(main.unlock_path):
		push_error("fame 2,500 should be saved as unlocked")
	main.open_pool_screen()
	if main.pool_screen.catalog_buttons.legendary_bard.disabled:
		push_error("the unlocked card should be pickable")
	print("unlocks: %s, pool screen shows %d unlocked cards" % [str(main.unlocked), main.pool_screen.unlock_count()])
	# Easy does not unlock hero cards, and says so once.
	main.unlocked.clear()
	main.difficulty_select.select(0)
	main.new_run(5)
	main.state.fame = 2600
	main.refresh()
	main.refresh()
	var told: int = main.log_label.get_parsed_text().count("해금되지 않습니다")
	if "fame_2500" in main.unlocked or told != 1:
		push_error("easy should not unlock fame 2,500 (told %d times)" % told)
	print("easy unlocks: %s" % str(main.unlocked))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(main.unlock_path))

	var s = main.state
	var summary := "UI smoke test done: %s, %d battles, %d button presses, %d log lines, facilities %s" % [
		s.date_text(), battles, presses, main.log_label.get_paragraph_count(),
		", ".join(s.facilities.map(func(f): return "%s %d" % [f.id, f.level]))]
	# Transmutation: pressing it asks which hand card to sell.
	main.new_run(3)
	var st = main.state
	st.facilities.append({"id": "alchemy", "level": 2})
	st.hand = ["transmutation", "shield_wall", "arrow_rain"]
	main.refresh()
	await process_frame
	main.hand_box.get_child(0).get_child(0).pressed.emit()
	await process_frame
	if main.transmute_from != "transmutation" or st.hand.size() != 3:
		push_error("transmutation should wait for a card pick")
	var gold_before: float = st.gold
	main.hand_box.get_child(2).get_child(1).pressed.emit()
	await process_frame
	if st.hand != ["shield_wall"] or st.gold - gold_before != round(st.sell_price("arrow_rain") * 3.0):
		push_error("transmutation should sell the picked card (hand %s)" % str(st.hand))
	print("transmutation pick: sold arrow_rain, kept %s" % str(st.hand))
	print(summary + ", peaceful-season picks %d" % peace_picks)
	quit(0 if battles > 0 else 1)
