extends TestCase
## Reproductions of the review's P2 findings, each asserted through
## RoleOrders.apply(b) and the orders the battle exposes.

const F = preload("res://tests/sim/sim_fixtures.gd")


static func weapons() -> Dictionary:
	var w: Dictionary = F.weapons()
	w["lance"] = F._weapon(2, 2, 2.0, 0, 300, 400, 600, 1)  # the heavy's gun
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
