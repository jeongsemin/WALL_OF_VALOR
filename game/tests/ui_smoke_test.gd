extends SceneTree
## Loads the main scene and presses its buttons like a player would.
## Run from the game folder:
##   godot --headless -s tests/ui_smoke_test.gd
## Script errors show up in the output; the run ends with "UI smoke test done".

func _init() -> void:
	var main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.new_run(3)

	var presses := 0
	var battles := 0
	while presses < 4000 and not main.state.game_over and not main.state.victory and battles < 8:
		var s = main.state
		if not s.pending_pack.is_empty():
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

	var s = main.state
	print("UI smoke test done: %s, %d battles, %d button presses, %d log lines, facilities %s" % [
		s.date_text(), battles, presses, main.log_label.get_paragraph_count(),
		", ".join(s.facilities.map(func(f): return "%s %d" % [f.id, f.level]))])
	quit(0 if battles > 0 else 1)
