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
