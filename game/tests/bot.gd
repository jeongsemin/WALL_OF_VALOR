extends RefCounted
## A simple rule-based player used by the headless tests and the balance simulation.
## It is not clever: it keeps scouts moving, repairs, hires, trains and uses every card.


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
