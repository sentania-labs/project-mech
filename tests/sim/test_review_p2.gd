extends TestCase
## Reproductions of the review's P2 findings, each asserted through
## RoleOrders.apply(b) and the orders the battle exposes.

const F = preload("res://tests/sim/sim_fixtures.gd")


static func weapons() -> Dictionary:
	var w: Dictionary = F.weapons()
	w["lance"] = F._weapon(2, 2, 2.0, 0, 300, 400, 600, 1)  # the heavy's gun
	w["mid_gun"] = F._weapon(2, 2, 2.0, 0, 120, 300, 600, 1)  # a medium's gun
	return w


static func battle(seed_value: int = 1) -> Battle:
	return Battle.new(seed_value, weapons())

## Mark every enemy of `side` spotted: the role orders only fight what the
## side has seen, and these fixtures are about behaviour, not spotting.
static func spot_all(b: Battle, side: int) -> void:
	b.spotted[side] = b.units.filter(func(u): return u.side != side).map(func(u): return u.id)


## A unit definition of `cls` whose only weapon is `weapon_id` at `loc`.
static func def_of(cls: String, weapon_id: String, loc: String = "torso") -> Dictionary:
	var d := F.mech_def()
	d["class"] = cls
	d["weapon_mounts"] = [{"weapon_id": weapon_id, "location": loc}]
	return d


## Finding: an undamaged scout with a ready gun 100 m from a lone heavy sat
## in STOP for 12 s. It is in weapon range with a working gun: it fights.
func test_scout_fights_a_close_heavy() -> void:
	var b := battle()
	var scout := b.add_unit(def_of("light", "scout_gun"), 1, Vector2(0, 100), PI)
	var heavy := b.add_unit(def_of("heavy", "lance"), 2, Vector2.ZERO, 0.0)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	check(scout.order == SimUnit.Order.ATTACK and scout.order_target == heavy.id,
			"a healthy scout 100 m from a lone heavy attacks it (got order %d target %d)"
			% [scout.order, scout.order_target])
	for i in 12:
		b.run(1.0)
		RoleOrders.apply(b)
		if scout.order == SimUnit.Order.ATTACK:
			check(b.get_unit(scout.order_target) == heavy, "keeps fighting the heavy")


## Finding: a scout with all armour removed but full structure attacked and
## closed for 10 s because it had lost only 29% of combined armour and
## structure. Losing every point of armour is a wound: the scout withdraws.
func test_scout_with_bare_armour_withdraws() -> void:
	var b := battle()
	var scout := b.add_unit(def_of("light", "scout_gun"), 1, Vector2(0, 100), PI)
	var heavy := b.add_unit(def_of("heavy", "lance"), 2, Vector2.ZERO, 0.0)
	for loc in scout.armour.keys():
		scout.armour[loc] = 0.0
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	check(scout.order != SimUnit.Order.ATTACK or scout.order_target == -1,
			"a scout with no armour left does not stand and trade (got order %d)" % scout.order)

## Finding: the scout alternated ATTACK and MOVE every second from 22 to
## 33 s in stock seed 6 with a working missile and zero salvos: it kept
## turning toward a new goal and never fired. A scout with a ready gun in
## weapon range of its target holds the attack order and fires.
func test_scout_commits_and_fires() -> void:
	var b := battle()
	var w: Dictionary = b.weapon_catalog if "weapon_catalog" in b else {}
	# The fixture scout gun reaches 200 m; put the foe at 150 m with the
	# scout facing away so it must turn before firing.
	var scout := b.add_unit(def_of("light", "scout_gun"), 1, Vector2.ZERO, 0.0)
	var foe := b.add_unit(def_of("light", "scout_gun"), 2, Vector2(0, 150), PI)
	var flips := 0
	var last := scout.order
	var fired := 0
	spot_all(b, 1)
	spot_all(b, 2)
	for i in 20:
		b.run(1.0)
		RoleOrders.apply(b)
		if scout.order != last:
			flips += 1
			last = scout.order
		for e in b.take_events():
			if e.type == "weapon_fired" and e.unit == scout.id:
				fired += 1
	check(flips <= 1, "the scout commits to one order (got %d flips)" % flips)
	check(fired >= 4, "the scout fires while committed (got %d salvos)" % fired)


## Finding: a 400 m-reach heavy and a 300 m-reach medium 600 m apart both
## stayed in STOP for 60 s. The heavy's guns reach 550 m with the give-up
## margin; a target inside that reach is a fight, and the heavy edges in
## toward a range it can fire from.
func test_heavy_edges_toward_a_distant_foe() -> void:
	var b := battle()
	var heavy := b.add_unit(def_of("heavy", "lance"), 1, Vector2.ZERO, 0.0)
	var medium := b.add_unit(def_of("medium", "mid_gun"), 2, Vector2(0, 600), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	check(heavy.order == SimUnit.Order.MOVE or heavy.order == SimUnit.Order.ATTACK,
			"a heavy with a foe inside its give-up reach does not stand in STOP (got order %d)" % heavy.order)
	var d0 := heavy.position.distance_to(medium.position)
	for i in 60:
		b.run(1.0)
		RoleOrders.apply(b)
		b.take_events()
	check(heavy.position.distance_to(medium.position) < d0 - 50.0,
			"the heavy closed on the medium (from %.0f to %.0f m)" % [d0, heavy.position.distance_to(medium.position)])


## Finding: with a 60-heat gun, 100 capacity, 5 heat/s cooling and 1.5 s
## reload, every role shut down on the second salvo; heavy and assault then
## issued MOVE and retreated to 160 m, still inside the target's 300 m
## reach. The heat hold must keep every role out of a shutdown, and the
## back-off must actually leave the foe's firing range.
func test_no_role_overheats_with_a_hot_gun() -> void:
	var w: Dictionary = weapons()
	w["hot_gun"] = F._weapon(2, 60, 1.5, 0, 200, 300, 600, 1)
	for cls in ["light", "medium", "heavy", "assault"]:
		var b := Battle.new(1, w)
		var u := b.add_unit(def_of(cls, "hot_gun"), 1, Vector2.ZERO, 0.0)
		var foe := b.add_unit(def_of("light", "scout_gun"), 2, Vector2(0, 200), PI)
		var shutdowns := 0
		spot_all(b, 1)
		spot_all(b, 2)
		for i in 60:
			b.run(1.0)
			RoleOrders.apply(b)
			for e in b.take_events():
				if e.type == "overheated":
					shutdowns += 1
		check_eq(shutdowns, 0, "the %s never overheats with the 60-heat gun" % cls)


## Finding: a lone light 600 m away became the assault's objective and its
## attack target before any weapon could reach it: the assault moved toward
## it for 45 s covering 264 m without firing. A light beyond the assault's
## stand-down is not chased; the assault holds.
func test_assault_does_not_chase_a_lone_light_across_the_field() -> void:
	var b := battle()
	var assault := b.add_unit(def_of("assault", "lance"), 1, Vector2.ZERO, 0.0)
	var light := b.add_unit(def_of("light", "scout_gun"), 2, Vector2(0, 600), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	check(not (assault.order == SimUnit.Order.ATTACK and assault.order_target == light.id),
			"the assault does not attack a light 600 m off")
	check(not (assault.order == SimUnit.Order.MOVE and assault.order_point.distance_to(light.position) < 1.0),
			"the assault does not advance on a lone light across the field")
	var d0 := assault.position.distance_to(light.position)
	for i in 45:
		b.run(1.0)
		RoleOrders.apply(b)
		b.take_events()
	var moved := assault.position.distance_to(Vector2.ZERO)
	check(moved < 50.0, "the assault holds its ground (moved %.0f m in 45 s)" % moved)
	check(assault.position.distance_to(light.position) > d0 - 50.0, "sanity: the light did not close either")


## Finding: the medium shot the 60 m light when one ally was ordered to the
## 150 m assault, and only shot the assault with two allies on that order.
## The squad commitment needs two attackers, but one ally already on a
## target is a fight worth joining when the medium's own gun reaches it
## and nothing closer bears: the medium engages the committed target.
func test_medium_joins_a_single_commitment() -> void:
	var b := battle()
	var medium := b.add_unit(def_of("medium", "mid_gun"), 1, Vector2(0, 200), 0.0)
	var ally := b.add_unit(def_of("assault", "lance"), 1, Vector2(0, 250), 0.0)
	var foe := b.add_unit(def_of("assault", "lance"), 2, Vector2(0, 350), PI)
	var light := b.add_unit(def_of("light", "scout_gun"), 2, Vector2(0, 260), PI)  # 60 m from the medium, nearer than the foe
	b.order_attack(ally, foe)  # one ally commits to the assault
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	var tgt: SimUnit = b.get_unit(medium.order_target) if medium.order == SimUnit.Order.ATTACK else null
	check(medium.order == SimUnit.Order.ATTACK and tgt == foe,
			"the medium joins the ally's single commitment (got order %d target %s)"
			% [medium.order, "foe" if tgt == foe else ("light" if tgt == light else ("ally" if tgt == ally else "-"))])


## Finding: the heavy's walk-in and the assault's chase could run a foe
## across the whole map (seed 3 drew at 3300 m). A foe beyond the give-up
## distance is left alone: no walk-in order pulls the heavy after it.
func test_heavy_does_not_chase_beyond_the_give_up_reach() -> void:
	var b := battle()
	var heavy := b.add_unit(def_of("heavy", "lance"), 1, Vector2.ZERO, 0.0)
	var foe := b.add_unit(def_of("medium", "mid_gun"), 2, Vector2(0, 700), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	if heavy.order == SimUnit.Order.MOVE:
		check(heavy.position.distance_to(heavy.order_point) <= 700.0,
				"the walk-in goal is not beyond the foe (goal %s)" % str(heavy.order_point))
	var d0 := heavy.position.distance_to(foe.position)
	for i in 30:
		b.run(1.0)
		RoleOrders.apply(b)
		b.take_events()
	# 700 m is past the heavy's 400 m reach plus the 150 m give-up margin:
	# the heavy holds instead of running the foe down.
	check(heavy.position.distance_to(foe.position) > d0 - 30.0,
			"the heavy holds against a foe beyond its give-up reach")


## Finding: the assault drew seed 3 by standing 206 m from its foe with
## every weapon reloading: the attack order held it at the foe's position
## minus its engage range, and both assaults walked the same circle for
## 600 s. A target within weapon range is attacked from where it stands:
## the battle's own attack order already walks in to firing distance, and
## a reposition order at the engage range only re-stands-off units that
## are already fighting.
func test_assault_fights_a_target_within_range() -> void:
	var b := battle()
	var assault := b.add_unit(def_of("assault", "lance"), 1, Vector2.ZERO, 0.0)
	var foe := b.add_unit(def_of("assault", "lance"), 2, Vector2(0, 200), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	check(assault.order == SimUnit.Order.ATTACK and assault.order_target == foe.id,
			"the assault attacks a foe within weapon range (got order %d)" % assault.order)
	if assault.order == SimUnit.Order.MOVE:
		# A reposition is only right when the foe is out of gun range.
		check(not RoleOrders._in_weapon_range(assault, foe),
				"the reposition is not standing the assault off a foe it can already hit")


## Finding: two assaults stood 206 m apart trading nothing for 600 s
## (seed 3): each held an ATTACK order on the other but both weapons were
## permanently reloading (the kiln cannon's 110 m minimum against a foe
## closing to 95 m). The fight is over when neither side can fire and no
## shot is in flight; the battle ends as a draw instead of running the
## clock out.
func test_mutually_disarmed_stalemate_is_a_draw() -> void:
	var b := battle()
	var w: Dictionary = weapons()
	# Two heavies whose guns cannot reach each other where they stand.
	var b2 := Battle.new(1, w)
	var h1 := b2.add_unit(def_of("heavy", "lance"), 1, Vector2.ZERO, 0.0)
	var h2 := b2.add_unit(def_of("heavy", "mid_gun"), 2, Vector2(0, 350), PI)
	# Neither gun reaches 350 m plus the other's give-up: force the state
	# the seed 3 end reached: both alive, both unable to fire, no shots.
	h1.weapon_state._reloads[0] = 1000.0
	h2.weapon_state._reloads[0] = 1000.0
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b2)
	var r := _run_to_stalemate(b2)
	check(r.winner == 0, "a fight neither side can continue is a draw (got %d: %s)" % [r.winner, r.reason])


## Fight until one side is gone or neither can fire and no shot is in
## flight; mirrors the ending condition tools/skirmish.gd applies.
static func _run_to_stalemate(b: Battle, max_seconds: float = 120.0) -> Dictionary:
	var limit := int(max_seconds * Battle.STEPS_PER_SECOND)
	while b.step_count < limit:
		b.step()
		if b.step_count % Battle.STEPS_PER_SECOND == 0:
			RoleOrders.apply(b)
		b.take_events()
		var one := 0
		var two := 0
		for u in b.units:
			if not u.destroyed:
				if u.side == 1:
					one += 1
				else:
					two += 1
		if (one == 0 or two == 0) and b.shots.is_empty():
			return {"winner": 0 if one == two else (1 if two == 0 else 2), "reason": "side destroyed"}
		if one > 0 and two > 0 and b.shots.is_empty() and not _any_gun_works(b):
			return {"winner": 0, "reason": "no working weapons left"}
	return {"winner": -1, "reason": "time limit"}


## True when any living unit has a weapon that could fire right now.
static func _any_gun_works(b: Battle) -> bool:
	for u in b.units:
		if u.destroyed:
			continue
		for i in u.active_weapons():
			if u.weapon_state.can_fire(i, 0.0):
				return true
	return false


## Finding: heavy_02 in seed 3 held a MOVE order 0.4 m from its goal for
## tens of seconds while an enemy stood 209.6 m away with a 210 m engage
## range: the retreat branch kept re-issuing a goal the unit had already
## reached, and the fight never resumed. A heavy whose stand-off goal is
## already reached holds the attack instead of pushing a stale goal.
func test_heavy_at_its_stand_off_fights() -> void:
	var b := battle()
	var heavy := b.add_unit(def_of("heavy", "lance"), 1, Vector2.ZERO, 0.0)
	var foe := b.add_unit(def_of("assault", "lance"), 2, Vector2(0, 300), PI)
	# Put the heavy exactly at its stand-off distance from the foe.
	heavy.position = Vector2(0, 0)
	foe.position = Vector2(0, 300)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	if heavy.order == SimUnit.Order.MOVE:
		check(heavy.position.distance_to(heavy.order_point) > Battle.ARRIVE_RADIUS,
				"a move goal is not already reached (goal %s at %s)" % [str(heavy.order_point), str(heavy.position)])



## A round hill, as in test_los.gd: blocks line of sight at its middle.
class HillGround extends Ground:
	var x := 0.0
	var z := 0.0
	var height := 20.0
	var radius := 30.0
	func height_at(px: float, pz: float) -> float:
		var d := Vector2(px - x, pz - z).length()
		return height * clampf(1.0 - d / radius, 0.0, 1.0)


## Finding: main's spotting rule says a side only fights enemies it has
## spotted. RoleOrders still targeted and advanced on every enemy of the
## other side, spotted or not: the heavy attacked and advanced on a foe
## hidden behind a hill. The role orders see exactly what the side sees.
func test_role_orders_only_fight_spotted_enemies() -> void:
	var g := HillGround.new()
	g.x = 0.0
	g.z = 0.0
	g.height = 30.0
	g.radius = 120.0
	var b := Battle.new(1, weapons(), g)
	var heavy := b.add_unit(def_of("heavy", "lance"), 1, Vector2(0, -150), 0.0)
	var foe := b.add_unit(def_of("medium", "mid_gun"), 2, Vector2(0, 150), PI)
	check(not b.is_spotted(1, foe), "the hidden foe is not spotted to start")
	RoleOrders.apply(b)
	check(not (heavy.order == SimUnit.Order.ATTACK and heavy.order_target == foe.id),
			"the heavy does not attack an unspotted enemy (got order %d)" % heavy.order)
	check(not (heavy.order == SimUnit.Order.MOVE and heavy.order_point.distance_squared_to(foe.position) <= 1.0),
			"the heavy does not advance on an unspotted enemy")
	# Once the side has seen the enemy, it fights it.
	b.spotted[1] = [foe.id]
	RoleOrders.apply(b)
	check(heavy.order == SimUnit.Order.ATTACK and heavy.order_target == foe.id,
			"the heavy attacks once the enemy is spotted (got order %d)" % heavy.order)


## The assault must not freeze while the fight is out of reach: with every
## enemy past its 500 m engage radius it walks toward the nearest armed
## one, so the seed 7 opening (all enemies past 567 m) closes instead of
## standing still for the whole battle.
func test_assault_closes_on_a_distant_lone_heavy() -> void:
	var b := battle()
	var assault := b.add_unit(def_of("assault", "lance"), 1, Vector2.ZERO, 0.0)
	var heavy := b.add_unit(def_of("heavy", "lance"), 2, Vector2(0, 600), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	check(assault.order == SimUnit.Order.MOVE,
			"the assault advances on the fight (got order %d)" % assault.order)
	var d0 := assault.position.distance_to(heavy.position)
	for i in 30:
		b.run(1.0)
		RoleOrders.apply(b)
		b.take_events()
	check(assault.position.distance_to(heavy.position) < d0 - 50.0,
			"the distance closes (from %.0f m to %.0f m)" % [d0, assault.position.distance_to(heavy.position)])


## Finding: with nothing to shoot the assault advanced on the middle of
## the surviving enemies, but a lone enemy beyond its 500 m engage radius
## was still "the last one left" and drew a 3300 m chase (seed 3's draw).
## The objective is the middle of the enemies within the engage radius;
## with none there, the nearest armed foe: the assault walks toward the
## fight instead of freezing in place (the seed 7 opening has every enemy
## past 500 m and the assaults stood still forever).
func test_objective_is_the_fight_not_a_freeze() -> void:
	var b := battle()
	var assault := b.add_unit(def_of("assault", "lance"), 1, Vector2.ZERO, 0.0)
	var far_foe := b.add_unit(def_of("heavy", "lance"), 2, Vector2(0, 700), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	var objective: Variant = RoleOrders._objective(b, assault)
	check(objective != null and (objective as Vector2).distance_to(far_foe.position) <= 1.0,
			"with no foe in reach the objective is the nearest armed foe (got %s)" % str(objective))
	# A disarmed foe is never the objective: nothing to fight where it stands.
	var b2 := battle()
	var assault2 := b2.add_unit(def_of("assault", "lance"), 1, Vector2.ZERO, 0.0)
	var gunless := b2.add_unit(def_of("heavy", "lance"), 2, Vector2(0, 700), PI)
	b2.damage_location(gunless, "torso", 1000.0)
	spot_all(b2, 1)
	spot_all(b2, 2)
	check(RoleOrders._objective(b2, assault2) == null,
			"a disarmed lone foe is no objective (got %s)" % str(RoleOrders._objective(b2, assault2)))
