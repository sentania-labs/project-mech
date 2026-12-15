extends TestCase
## Regression tests for review findings on 990599a (REVIEW.md).

const F = preload("res://tests/sim/sim_fixtures.gd")

func _moved_events(b: Battle, unit_id: int) -> Array:
	return b.events.filter(func(e): return e["type"] == "unit_moved" and e["unit"] == unit_id)

# 1a. A moving mech told to go somewhere behind it stops and turns in place.
func test_redirect_behind_does_not_drift_on() -> void:
	var b := F.battle(1)
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	b.order_move(u, Vector2(0, -1000))
	b.run(3.0)
	check(u.speed > 5.0, "moving before redirect")
	b.order_move(u, u.position + Vector2(0, 100))  # directly behind
	var p := u.position
	b.clear_events()
	for i in 15:  # half a second, still far more than 45 deg off course
		b.step()
		check_eq(u.position, p, "no forward drift while turning in place, step %d" % i)
	check_eq(u.speed, 0.0, "speed zero while turning in place")
	check_eq(_moved_events(b, u.id).size(), 0, "no move events while turning in place")

# 1b. A fast mech told to go to a point just to its side does not snap sideways.
func test_redirect_sideways_does_not_snap() -> void:
	var b := F.battle(1)
	var d := F.mech_def()
	d["top_speed"] = 20.0
	var u := b.add_unit(d, 1, Vector2.ZERO, 0.0)
	b.order_move(u, Vector2(0, -5000))
	b.run(6.0)
	var goal := u.position + SimUnit.right_for(u.heading) * 0.6
	b.order_move(u, goal)
	var last := u.position
	var arrived_step := -1
	for i in 120:
		b.step()
		var step_move := u.position - last
		if step_move.length() > 1e-6:
			check(step_move.normalized().dot(u.forward()) > 0.999, "moved along heading at step %d" % i)
		last = u.position
		if (u.move_order == SimUnit.Move.NONE and not u.has_target()) and arrived_step < 0:
			arrived_step = i
	check(arrived_step > 0, "arrives eventually")
	check(u.position.distance_to(goal) <= Battle.ARRIVE_RADIUS, "at goal")
	# It had to turn in place to within 45 degrees (15 steps at 90 deg/s)
	# before walking. Acceleration now scales with top speed (20 m/s here).
	check(arrived_step >= 15, "arrival waited for the turn, step %d" % arrived_step)

# 2. Zero structure in the definition means the part starts destroyed.
func test_zero_structure_parts_start_destroyed() -> void:
	var b := F.battle(1)
	var d := F.mech_def()
	for loc in ["arm_left", "leg_left", "leg_right"]:
		d["locations"][loc]["structure"] = 0
	var u := b.add_unit(d, 1, Vector2.ZERO)
	check(u.is_part_destroyed("arm_left"), "arm starts destroyed")
	check(u.is_weapon_disabled(0) and u.is_weapon_disabled(1), "arm weapons disabled")
	check_eq(u.legs_lost(), 2, "both legs lost")
	check(not u.can_move(), "cannot move")
	b.order_move(u, Vector2(0, -100))
	b.run(2.0)
	check_eq(u.position, Vector2.ZERO, "does not move")
	check(not u.destroyed, "alive with head and torso")
	d["locations"]["head"]["structure"] = 0
	var v := b.add_unit(d, 1, Vector2(20, 0))
	check(v.destroyed, "zero head structure: destroyed")
	var types := b.events.filter(func(e): return e["unit"] == v.id).map(func(e): return e["type"])
	check("unit_destroyed" in types, "destroyed event at spawn")

# 3. Units from another battle are ignored, not aliased by id.
func test_foreign_units_are_ignored() -> void:
	var other := F.battle(1)
	other.add_unit(F.mech_def(), 1, Vector2.ZERO)
	var foreign := other.add_unit(F.mech_def(), 2, Vector2(-100, 0))  # id 1
	var b := F.battle(1)
	var a := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	var local := b.add_unit(F.mech_def(), 2, Vector2(100, 0))           # id 1
	check(not b.owns(foreign) and b.owns(local), "owns()")
	b.order_attack(a, foreign)
	check(a.move_order == SimUnit.Move.NONE and not a.has_target(), "attack on foreign unit refused")
	b.run(1.0)
	check_eq(a.heading, 0.0, "did not turn toward the local id-1 unit")
	check_eq(b.apply_hit(foreign, 10.0, Vector2(-100, -50)), "", "foreign hit refused")
	b.damage_location(foreign, "torso", 10.0)
	check_eq(foreign.armour["torso"], 30.0, "foreign unit undamaged")
	check_eq(local.armour["torso"], 30.0, "local unit undamaged")
	# Spotting is new: exactly the two local units spot each other. The
	# foreign unit shares a local id, so an event on that id names the local
	# unit; the foreign unit itself is only guarded by owns(), which is_spotted
	# already enforces.
	var spots: Array = b.events.filter(func(e): return e["type"] == "spotted")
	check_eq(spots.size(), 2, "exactly two spotting events")
	var spotted_pairs: Array = spots.map(func(e): return [e["side"], e["unit"]])
	check(spotted_pairs.has([1, local.id]) and spotted_pairs.has([2, a.id]),
		"the two local units spotted each other")
	check(b.is_spotted(1, local) and b.is_spotted(2, a), "is_spotted sees the local spots")
	check(not b.is_spotted(1, foreign) and not b.is_spotted(2, foreign),
		"a foreign unit with a local id is not spotted")
	var own_events: Array = b.events.filter(func(e): return e["type"] != "spotted")
	check_eq(own_events.size(), 0, "no events recorded beyond spotting")
	b.order_move(foreign, Vector2(5, 5))
	check(foreign.move_order == SimUnit.Move.NONE and not foreign.has_target(), "move on foreign unit refused")

# 5. An attacker closes to its engage range even when it is under the move arrival radius.
func test_attack_closes_inside_arrive_radius() -> void:
	var b := F.battle(1)
	var d := F.mech_def()
	d["weapon_mounts"] = [{"weapon_id": "touch", "location": "torso"}]  # engage range 0.25 m
	var a := b.add_unit(d, 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(F.mech_def(), 2, Vector2(0, -0.4))  # straight ahead
	b.order_attack(a, t)
	b.run(10.0)
	var dist := a.position.distance_to(t.position)
	check(dist <= 0.25 + Battle.ENGAGE_TOLERANCE, "closed to engage range, %f" % dist)
	check(dist > 0.2, "did not overshoot, %f" % dist)
	check(_moved_events(b, a.id).size() > 0, "moved")
	check(a.has_target(), "still attacking")
	var n := _moved_events(b, a.id).size()
	b.run(2.0)
	check_eq(_moved_events(b, a.id).size(), n, "holds still once in range")

# 6. Clock and movement advance by the same dt.
func test_clock_matches_dt() -> void:
	var b1 := F.battle(1)
	var u1 := b1.add_unit(F.mech_def(), 1, Vector2.ZERO)
	b1.order_move(u1, Vector2(0, -1000))
	for i in 60:
		b1.step(1.0 / 60.0)
	check(absf(b1.time() - 1.0) < 1e-9, "60 steps of 1/60 = 1 s, got %f" % b1.time())
	var b2 := F.battle(1)
	var u2 := b2.add_unit(F.mech_def(), 1, Vector2.ZERO)
	b2.order_move(u2, Vector2(0, -1000))
	b2.run(1.0)
	check(absf(b2.time() - 1.0) < 1e-9, "30 default steps = 1 s")
	check(absf(u1.speed - u2.speed) < 1e-6, "same speed after 1 s: %f vs %f" % [u1.speed, u2.speed])
	check(absf(u1.speed - 5.0) < 1e-6, "accelerated 5 m/s^2 for 1 s")
