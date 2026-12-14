extends TestCase
## Reproductions of the stall findings in REVIEW.md, each asserted through
## RoleOrders.apply(b) and the orders the battle exposes.

const F = preload("res://tests/sim/sim_fixtures.gd")


static func weapons() -> Dictionary:
	var w: Dictionary = F.weapons()
	# A gun with a 35 m minimum, like the flit missile rack.
	w["min_gun"] = F._weapon(2, 2, 2.0, 35, 180, 360, 200, 1)  # 35 m minimum
	w["cannon"] = F._weapon(2, 2, 2.0, 110, 620, 950, 600, 1)  # like the kiln cannon
	return w


static func battle(seed_value: int = 1) -> Battle:
	return Battle.new(seed_value, weapons())

## Mark every enemy of `side` spotted: the role orders only fight what the
## side has seen, and these fixtures are about the stalls, not spotting.
static func spot_all(b: Battle, side: int) -> void:
	b.spotted[side] = b.units.filter(func(u): return u.side != side).map(func(u): return u.id)


## A unit definition of `cls` whose only weapon is `weapon_id` at `loc`.
static func def_of(cls: String, weapon_id: String, loc: String = "torso") -> Dictionary:
	var d := F.mech_def()
	d["class"] = cls
	d["weapon_mounts"] = [{"weapon_id": weapon_id, "location": loc}]
	return d


## Finding: the assault draws a battle against a disarmed survivor by
## standing inside all its own minimum ranges. Reproduction: an assault and
## a gunless light beside it, both issuing ATTACK with zero fire. The
## disarmed scout must not chase the assault (an armed attacker it cannot
## hurt is a fight the scout cannot stall), and the assault must not pick
## the disarmed scout up as a target.
func test_assault_does_not_stall_against_a_disarmed_light() -> void:
	var b := battle()
	var assault := b.add_unit(def_of("assault", "cannon", "arm_right"), 1, Vector2.ZERO, 0.0)
	var gunless := b.add_unit(def_of("light", "min_gun", "arm_right"), 2, Vector2(2.0, 0.0), PI)
	b.damage_location(gunless, "arm_right", 1000.0)  # its only gun arm gone
	var attacked_it := false
	var shots_at_disarmed := 0
	var received := 0.0
	var chased := false
	spot_all(b, 1)
	spot_all(b, 2)
	for i in 20:
		b.run(1.0)
		RoleOrders.apply(b)
		if assault.order == SimUnit.Order.ATTACK and assault.order_target == gunless.id:
			attacked_it = true
		if gunless.order == SimUnit.Order.ATTACK and gunless.order_target == assault.id:
			chased = true  # a gunless scout chasing an armed attacker
		for e in b.take_events():
			if e.type == "weapon_fired" and e.unit == assault.id:
				shots_at_disarmed += 1
			if e.type == "hit" and e.unit == gunless.id and e.source == assault.id:
				received += float(e.get("damage", 0.0))
	# The disarmed foe is never picked up: no attack order on it, no fire
	# wasted on a target its own guns cannot hit, and it never gets shot
	# by accident while walking somewhere else. The scout, out of weapons,
	# withdraws instead of chasing.
	check(not attacked_it, "the assault never attacks the disarmed foe")
	check(shots_at_disarmed == 0,
			"the assault does not shoot at the disarmed foe it cannot hit")
	check(received == 0.0, "the disarmed foe takes no further damage")
	check(not chased, "the disarmed scout does not chase the armed assault")


## Finding: the light attacks a target inside its missile minimum while
## another enemy is within range. A light at 20 m from a foe whose gun has
## a 35 m minimum must not attack that foe; it steps out or picks another.
## Reproduction: stock seed 29, light_02 targeting light_01 inside its
## 35 m missile minimum from 25 s while another enemy was in missile range.
func test_light_does_not_attack_inside_its_minimum_range() -> void:
	var b := battle()
	var scout := b.add_unit(def_of("light", "min_gun", "torso"), 1, Vector2.ZERO, 0.0)
	var near_foe := b.add_unit(def_of("light", "min_gun", "torso"), 2, Vector2(20.0, 0.0), PI)
	var far_foe := b.add_unit(def_of("light", "min_gun", "torso"), 2, Vector2(0.0, -150.0), PI)
	spot_all(b, 1)
	spot_all(b, 2)
	RoleOrders.apply(b)
	var t: SimUnit = b.get_unit(scout.order_target) if scout.order == SimUnit.Order.ATTACK else null
	if t != null:
		check(scout.position.distance_to(t.position) >= 35.0 - Battle.ENGAGE_TOLERANCE,
				"target is not inside the 35 m minimum (d %.1f)" % scout.position.distance_to(t.position))
	for i in 30:
		b.run(1.0)
		RoleOrders.apply(b)
		if scout.order == SimUnit.Order.ATTACK:
			t = b.get_unit(scout.order_target)
			check(t == null or scout.position.distance_to(t.position) >= 35.0 - Battle.ENGAGE_TOLERANCE,
					"keeps its target out of the minimum range")
	check(not (near_foe.destroyed and far_foe.destroyed), "sanity: foes survive")