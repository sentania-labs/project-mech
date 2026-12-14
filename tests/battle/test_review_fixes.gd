extends TestCase
## Regression tests for the review of c053aaf (REVIEW.md), one per finding.

const B = preload("res://tests/battle/battle_fixtures.gd")
const Skirmish = preload("res://tools/skirmish.gd")
const ScriptedFight = preload("res://tests/sim/scripted_fight.gd")


# 1. The fight is not decided while shots are still in flight.
func test_fight_waits_for_shots_in_flight() -> void:
	var b := B.battle(1)
	# Limbs start destroyed, so any hit on this unit lands on the torso.
	var frail: Dictionary = B.unit("light_01").duplicate(true)
	for loc in ["arm_left", "arm_right", "leg_left", "leg_right"]:
		frail.locations[loc].structure = 0
	var a := b.add_unit(frail, 1, Vector2.ZERO, 0.0)
	var e := b.add_unit(B.unit("light_02"), 2, Vector2(0, -2000), PI)
	# e's lethal return shot is in flight; then e dies.
	b.shots.append({"unit": e.id, "target": a.id, "mount": 0, "weapon": "flit_missile",
		"damage": 1.0e6, "from": e.position, "fired_at": 0.0, "land_at": 3.0 * Battle.DT, "hit": true})
	b.damage_location(e, "torso", 1.0e6)
	b.clear_events()
	var result := Skirmish.fight(b)
	check(a.destroyed, "the shot in flight landed")
	check_eq(result.winner, 0, "both sides gone: a draw")


# 2. An attacker held by the movement tolerance just outside its only
# weapon's range still fires.
func test_attacker_at_tolerance_edge_fires() -> void:
	var point := {"kind": "ballistic", "display_name": "Point", "damage": 1, "heat_per_shot": 0,
		"reload_time": 1, "min_range": 100, "optimal_range": 100, "max_range": 100,
		"projectile_speed": 0, "shots_per_salvo": 1}
	var weapons: Dictionary = B.data().weapons.duplicate()
	weapons["point"] = point
	var b := Battle.new(1, weapons)
	var d: Dictionary = B.unit("medium_01").duplicate(true)
	d.weapon_mounts = [{"weapon_id": "point", "location": "torso"}]
	var a := b.add_unit(d, 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(B.dummy(), 2, Vector2(0, -100.0005), PI)
	check_eq(a.engage_range(), 100.0, "engage range")
	b.order_attack(a, t)
	var events := B.run(b, 3.0)
	check(a.position == Vector2.ZERO, "held still within tolerance")
	check(B.of_type(events, "weapon_fired", a.id).size() >= 2, "fires from the tolerance edge")
	# Outside the tolerance it walks in, then fires.
	var b2 := Battle.new(1, weapons)
	var a2 := b2.add_unit(d, 1, Vector2.ZERO, 0.0)
	var t2 := b2.add_unit(B.dummy(), 2, Vector2(0, -130.0), PI)
	b2.order_attack(a2, t2)
	check(B.of_type(B.run(b2, 10.0), "weapon_fired", a2.id).size() >= 2, "walks in and fires")


# 3. Auto orders always attack the nearest SPOTTED living enemy: an unspotted
# enemy is never targeted, and a spotted one is, even past sensor range.
func test_auto_orders_switch_to_nearest() -> void:
	var b := B.battle(1)
	var a := b.add_unit(B.unit("heavy_02"), 2, Vector2.ZERO, 0.0)
	var far := b.add_unit(B.dummy(), 1, Vector2(0, -400), 0.0)
	b.order_attack(a, far)
	var near := b.add_unit(B.dummy(), 1, Vector2(0, -305), 0.0)  # 76% of the distance
	# Both enemies are known to side two (the spot is forced: this test is
	# about target choice, not about the spotting pass).
	b.spotted[2] = [far.id, near.id]
	AutoOrders.apply(b)
	check_eq(a.order_target, near.id, "switched to the nearer enemy")
	check_eq(a.order, SimUnit.Order.ATTACK, "attacking")
	# With neither enemy spotted, no auto order targets either.
	var b2 := B.battle(1)
	var a2 := b2.add_unit(B.unit("heavy_02"), 2, Vector2.ZERO, 0.0)
	b2.add_unit(B.dummy(), 1, Vector2(0, -305), 0.0)
	b2.add_unit(B.dummy(), 1, Vector2(0, -400), 0.0)
	AutoOrders.apply(b2)
	check_eq(a2.order, SimUnit.Order.STOP, "unspotted enemies are never targeted")
	# Once spotted (however the spot happened), the nearer one is targeted.
	b2.spotted[2] = [1]
	AutoOrders.apply(b2)
	check_eq(a2.order, SimUnit.Order.ATTACK, "spotted enemy is targeted")


# 4. The scripted fight keeps its pause: red-2 does not fire before its
# attack order at 20 s.
func test_scripted_flanker_waits_for_its_order() -> void:
	var events := ScriptedFight.run(4242)
	var early := events.filter(func(e): return e.type == "weapon_fired" and e.unit == 3 \
		and e.step < 20 * Battle.STEPS_PER_SECOND)
	check(early.is_empty(), "red-2 fired %d times before 20 s" % early.size())
	var arrived := events.filter(func(e): return e.type == "unit_arrived" and e.unit == 3)
	check(not arrived.is_empty(), "red-2 reached its flank point")
