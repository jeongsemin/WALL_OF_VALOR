extends RefCounted
## Auto-resolved battle for the prototype.
## The real game will have unit placement on the walls; this stands in for it so the
## loop (scout → prepare → fight → card pack) can be played and balanced.


## state: the RunState. inv: the invasion. mods: effects from active cards used for this battle.
static func resolve(state, inv: Dictionary, mods: Dictionary) -> Dictionary:
	var b: Dictionary = state.balance.battle
	var traits: Array = inv.traits
	var unit_power: Dictionary = b.unit_power

	var inf_mult := 0.5 if "flying" in traits else 1.0
	var arc_mult: float = 1.0 + state.mod("archer_power_pct")
	if "heavy" in traits:
		arc_mult *= 0.5
	if "flying" in traits:
		arc_mult *= 1.5 + state.mod("archer_vs_flying_plus")
	var cav_mult: float = 1.0 + state.mod("cavalry_power_pct")
	if "anti_cavalry" in traits:
		cav_mult *= 0.5

	var infantry: float = state.troops.infantry + float(mods.get("temp_troops", 0))
	var my_power: float = infantry * float(unit_power.infantry) * inf_mult \
		+ state.troops.archer * float(unit_power.archer) * arc_mult \
		+ state.troops.cavalry * float(unit_power.cavalry) * cav_mult
	var atk: float = 1.0 + state.train_level * float(state.balance.prep.train_atk_per_level) \
		+ state.mod("atk_pct") + float(mods.get("atk_buff", 0.0))
	my_power *= atk * (1.0 - state.morale_penalty())
	my_power *= 1.0 + state.elite_share() * float(state.balance.elite.power_pct)
	# Dragons on our side (the elder dragon, a hatched whelp) and anti-air ballistas against flyers.
	my_power *= 1.0 + state.mod("dragon_power_pct") + state.whelp_power()
	if "flying" in traits:
		my_power *= 1.0 + state.mod("flying_power_pct")
	if inv.get("faction", "") == "monster":
		my_power *= 1.0 + state.mod("vs_monster_pct")

	var enemy_power: float = inv.count * float(b.enemy_unit_power)
	if inv.epic != "":
		enemy_power += epic_power(state, int(inv.get("epic_count", inv.count)))
	if inv.boss != "":
		enemy_power += boss_power(state, inv)
	enemy_power += float(inv.get("extra_power", 0.0))  # the second epic of a pincer
	enemy_power *= 1.0 + state.season_enemy_pct(inv)  # spring monsters, summer invaders, winter cold
	var enemy_cut: float = float(mods.get("enemy_dmg", 0.0)) + state.field_mod("enemy_dmg_auto") + state.mod("enemy_cut_pct")
	# The snow ambush card hits twice as hard in winter.
	var winter: bool = state.season_index_at(int(inv.get("day", state.day))) == 3
	enemy_cut += float(mods.get("enemy_dmg_winter", 0.0)) * (2.0 if winter else 1.0)
	if "swarm" in traits or "siege" in traits:
		enemy_cut += state.mod("catapult")
	enemy_power *= max(0.3, 1.0 - enemy_cut)

	var ratio: float = my_power / max(enemy_power, 1.0)
	# Wall damage is a share of the wall's max HP that depends only on the power ratio,
	# so the same ratio hurts the same in year 1 and year 30.
	var share: float = float(b.wall_damage_at_even) / pow(max(ratio, 0.2), float(b.wall_damage_exponent))
	if "siege" in traits:
		share *= float(b.siege_wall_mult_with_cavalry) if state.troops.cavalry > 0 else float(b.siege_wall_mult)
	var reduce: float = state.mod("def_pct") + state.field_mod("wall_reduce") + float(mods.get("wall_reduce", 0.0))
	share *= max(0.2, 1.0 - reduce)
	share = soft_cap(share, float(b.wall_damage_soft_cap), float(b.wall_damage_over_cap_mult))
	var dmg: float = share * state.wall_max()

	var loss_frac: float = clamp(0.25 / max(ratio, 0.1), 0.02, 0.6)
	# Elites (a share of every unit type) lose only loss_mult as many as ordinary soldiers.
	var e_share: float = state.elite_share()
	var e_mult: float = float(state.balance.elite.loss_mult)
	var losses := {}
	for k in ["infantry", "archer", "cavalry"]:
		losses[k] = int(round(state.troops[k] * loss_frac * (1.0 - e_share * (1.0 - e_mult))))
	var present: int = state.troops.infantry + state.troops.archer + state.troops.cavalry
	var elite_losses := int(round(present * e_share * loss_frac * e_mult))

	return {
		"my_power": my_power,
		"enemy_power": enemy_power,
		"ratio": ratio,
		"wall_damage": dmg,
		"wall_share": share,  # wall damage as a share of the wall's max HP
		"losses": losses,
		"elite_losses": elite_losses,  # counted inside losses
		"kills": int(inv.count),
	}


## Damage share above cap counts only over_mult as much, so one battle wipes out a full wall
## only when the defenders are badly outmatched.
static func soft_cap(share: float, cap: float, over_mult: float) -> float:
	if share <= cap:
		return share
	return cap + (share - cap) * over_mult


## A boss adds a share of its army's power, so it matters as much in year 30 and on every difficulty.
static func boss_power(state, inv: Dictionary) -> float:
	var b: Dictionary = state.balance.battle
	var key := "final" if int(inv.get("year", state.year())) >= int(state.balance.term_years) else "mid"
	return inv.count * float(b.enemy_unit_power) * float(b.boss_share[key])


## An epic enemy adds a share of its own army's power (count soldiers), like a boss but smaller.
static func epic_power(state, count: int) -> float:
	var b: Dictionary = state.balance.battle
	return count * float(b.enemy_unit_power) * float(b.epic_share)
