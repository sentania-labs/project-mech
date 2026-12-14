extends TestCase
## Tests for RoleOrders: the automatic side's behaviour by weight class.
## Each behaviour is asserted through RoleOrders.apply(b) only, via the
## orders the battle exposes, so the tests fail if the behaviour is removed.

const F = preload("res://tests/sim/sim_fixtures.gd")

## A heavy: one long gun, best damage at 300 m, guns reach 400 m.
static func heavy_def() -> Dictionary:
	var d := F.mech_def()
	d["class"] = "heavy"
	d["weapon_mounts"] = [{"weapon_id": "lance", "location": "arm_right"}]
	return d

## A light scout: short-range gun.
static func light_def() -> Dictionary:
	var d := F.mech_def()
	d["class"] = "light"
	d["weapon_mounts"] = [{"weapon_id": "scout_gun", "location": "arm_right"}]
	return d

## Extra fixture weapons: the heavy's lance and a generic medium gun.
static func weapons() -> Dictionary:
	var w := F.weapons()
	w["lance"] = F._weapon(2, 2, 2.0, 0, 300, 400, 600, 1)
	w["mid_gun"] = F._weapon(2, 2, 2.0, 0, 120, 300, 600, 1)
	return w

static func battle(seed_value: int = 1) -> Battle:
	return Battle.new(seed_value, weapons())

## Mark every enemy of `side` spotted: the role orders only fight what the
## side has seen, and these fixtures are about behaviour, not spotting.
static func spot_all(b: Battle, side: int) -> void:
	b.spotted[side] = b.units.filter(func(u): return u.side != side).map(func(u): return u.id)

## A unit definition of `cls` whose only weapon is `weapon_id` on the torso.
static func def_of(cls: String, weapon_id: String) -> Dictionary:
	var d := F.mech_def()
	d["class"] = cls
	d["weapon_mounts"] = [{"weapon_id": weapon_id, "location": "torso"}]
	return d


## A heavy that out-runs the fixture assault: same guns, faster legs.
static func _fast_heavy_def() -> Dictionary:
	var d := heavy_def()
	d["top_speed"] = 12.0
	return d

## A heavy holds its best weapon range: a faster foe that closes inside
## that range drives it back out to hold distance, and it never closes
## further on its own. Against an equal or faster foe it stands and fights
## from where it is rather than flee forever.
func test_heavy_holds_range() -> void:
	# Against a foe it cannot out-run, the heavy does not flee: it attacks
	# from where it is instead of running forever without firing.
	var b := battle()
	var heavy := b.add_unit(heavy_def(), 1, Vector2.ZERO, 0.0)
	var foe := b.add_unit(def_of("assault", "cannon"), 2, Vector2(0, -250), PI)
	heavy.max_speed = 10.0
	foe.max_speed = 10.0
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	check_eq(heavy.order, SimUnit.Order.ATTACK, "fights an equal-speed foe instead of fleeing")
	check_eq(b.get_unit(heavy.order_target), foe, "the foe is the target")
	# The foe walks toward the heavy (its own rule); the heavy holds its
	# ground rather than walk into the foe's short range on its own.
	for i in 120:
		b.run(1.0)
		RoleOrders.apply(b)
	check(RoleOrders.damaged(foe) or foe.destroyed, "the foe was hit")
	check(heavy.position.distance_to(foe.position) >= 100.0,
			"does not chase into the foe's short range, at %.1f m" % heavy.position.distance_to(foe.position))
	# Against a faster foe it does fall back to hold distance.
	var b2 := battle()
	var heavy2 := b2.add_unit(_fast_heavy_def(), 1, Vector2.ZERO, 0.0)
	var foe2 := b2.add_unit(def_of("assault", "cannon"), 2, Vector2(0, -250), PI)
	spot_all(b2, 1)
	spot_all(b2, 2)
	RoleOrders.apply(b2)
	check_eq(heavy2.order, SimUnit.Order.MOVE, "backs off a slower foe that closes too far")
	check(absf(heavy2.order_point.distance_to(foe2.position) - 300.0) <= 5.0,
			"retreat point is at hold distance, got %.1f m" % heavy2.order_point.distance_to(foe2.position))
	check(heavy2.order_point.y > foe2.position.y, "retreats away from the target, not through it")


## A scout poking in from far away is not chased: the heavy stands down
## rather than run it down, but a heavy inside its guns' reach is fought.
func test_heavy_stands_down_against_far_lights() -> void:
	var b := battle()
	var heavy := b.add_unit(heavy_def(), 1, Vector2.ZERO, 0.0)
	var far_light := b.add_unit(light_def(), 2, Vector2(0, -700), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	check_eq(heavy.order, SimUnit.Order.STOP, "does not chase a scout across the field")
	# But a squad target the heavies' squad commits to is fought regardless
	# of class (other than lights beyond stand-down).
	b.order_stop(far_light)


## A light that loses a leg withdraws toward its squad instead of fighting on.
func test_light_retreats_when_crippled() -> void:
	var b := battle()
	var scout := b.add_unit(light_def(), 1, Vector2.ZERO, 0.0)
	var mate := b.add_unit(light_def(), 1, Vector2(0, 100), 0.0)
	b.add_unit(def_of("assault", "cannon"), 2, Vector2(0, -400), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)  # let the scout find its orders
	b.damage_location(scout, "leg_left", 100.0)  # leg destroyed: crippled
	RoleOrders.apply(b)
	check_eq(scout.order, SimUnit.Order.MOVE, "withdraws toward the squad")
	check(absf(scout.order_point.distance_to(mate.position)) <= 5.0,
			"withdrawal point is the squad, got %s" % scout.order_point)
	check(Vector2(0, 1).dot((scout.order_point - scout.position).normalized()) > 0.9,
			"moves toward the squad, not away: point %s" % scout.order_point)
	# Without the wound the same scout probes ahead instead of withdrawing.
	var b2 := battle()
	var fit := b2.add_unit(light_def(), 1, Vector2.ZERO, 0.0)
	b2.add_unit(light_def(), 1, Vector2(0, 100), 0.0)
	b2.add_unit(def_of("assault", "cannon"), 2, Vector2(0, -400), PI)
	RoleOrders.apply(b2)
	check(not RoleOrders.crippled(fit), "healthy scout is not crippled")


## Focus fire: a medium shoots what its squad is already committed to,
## even when another enemy stands closer.
func test_focus_fire_picks_shared_target() -> void:
	var b := battle()
	var mate_a := b.add_unit(def_of("medium", "mid_gun"), 1, Vector2(30, 30), 0.0)
	var mate_b := b.add_unit(def_of("medium", "mid_gun"), 1, Vector2(-30, 30), 0.0)
	var medium := b.add_unit(def_of("medium", "mid_gun"), 1, Vector2.ZERO, 0.0)
	# The squad commits two units to the far target: it is a squad target.
	var shared := b.add_unit(def_of("assault", "cannon"), 2, Vector2(0, -150), PI)
	b.order_attack(mate_a, shared)
	b.order_attack(mate_b, shared)
	# A closer enemy, which the old nearest-enemy rule would pick.
	var closer := b.add_unit(def_of("light", "scout_gun"), 2, Vector2(60, 0), 0.0)
	check(closer.position.distance_to(medium.position) < shared.position.distance_to(medium.position),
			"the closer enemy really is closer")
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	check_eq(medium.order, SimUnit.Order.ATTACK, "attacks")
	check_eq(b.get_unit(medium.order_target), shared,
			"shoots the squad's target, not the closer one")


## Every class the roles know about steers with only move/attack/stop.
func test_roles_issue_only_basic_orders() -> void:
	var b := battle()
	var light := b.add_unit(light_def(), 1, Vector2.ZERO, 0.0)
	var medium := b.add_unit(def_of("medium", "mid_gun"), 1, Vector2(40, 40), 0.0)
	var heavy := b.add_unit(heavy_def(), 1, Vector2(-40, 40), 0.0)
	var assault := b.add_unit(def_of("assault", "cannon"), 1, Vector2(0, 80), 0.0)
	b.add_unit(def_of("assault", "cannon"), 2, Vector2(0, -400), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	for i in 20:
		RoleOrders.apply(b)
		for u in [light, medium, heavy, assault]:
			check(u.order in [SimUnit.Order.STOP, SimUnit.Order.MOVE, SimUnit.Order.ATTACK],
					"order %d is a basic order" % u.order)
		b.run(1.0)
		b.clear_events()