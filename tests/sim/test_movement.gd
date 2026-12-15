extends TestCase

const F = preload("res://tests/sim/sim_fixtures.gd")

## Top speed reached while walking to a far point for `seconds`.
func _top_speed(b: Battle, u: SimUnit, seconds: float) -> float:
	b.order_move(u, u.position + u.forward() * 1000.0)
	var top := 0.0
	for i in int(seconds * Battle.STEPS_PER_SECOND):
		b.step()
		top = maxf(top, u.speed)
	return top

func test_move_order_reaches_point() -> void:
	var b := F.battle(1)
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	b.order_move(u, Vector2(40, 30))  # behind and to the right
	b.run(20.0)
	check(u.position.distance_to(Vector2(40, 30)) <= Battle.ARRIVE_RADIUS, "arrived, at %s" % u.position)
	check(u.move_order == SimUnit.Move.NONE and not u.has_target(), "order done")
	check_eq(u.speed, 0.0, "stopped")
	var arrived := b.events.filter(func(e): return e["type"] == "unit_arrived")
	check_eq(arrived.size(), 1, "one arrival event")

func test_turning_takes_time_and_no_strafe() -> void:
	var b := F.battle(1)
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)  # faces -Z
	b.order_move(u, Vector2(0, 100))  # straight behind
	b.run(1.0)  # 90 deg/s: only half way round
	check(absf(absf(u.heading) - PI / 2.0) < 0.05, "turned 90 deg in 1 s, heading %f" % u.heading)
	check(u.position.length() < 0.01, "does not move while facing away, at %s" % u.position)
	b.run(1.5)
	check(u.position.y > 0.5, "now walking toward the goal")
	# Every move is along the heading: no sideways motion.
	var last := Vector2.ZERO
	var b2 := F.battle(1)
	var v := b2.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	b2.order_move(v, Vector2(30, -30))
	for i in 120:
		last = v.position
		b2.step()
		var d := v.position - last
		if d.length() > 1e-6:
			check(d.normalized().dot(v.forward()) > 0.999, "moved along heading at step %d" % i)

func test_stop_order() -> void:
	var b := F.battle(1)
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	b.order_move(u, Vector2(0, -500))
	b.run(3.0)
	b.order_stop(u)
	b.run(2.0)
	check_eq(u.speed, 0.0, "stopped")
	var p := u.position
	b.run(1.0)
	check_eq(u.position, p, "stays put")

func test_one_leg_lost_drops_speed() -> void:
	var b := F.battle(1)
	var whole := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	var lame := b.add_unit(F.mech_def(), 1, Vector2(50, 0))
	b.damage_location(lame, "leg_left", 30.0)
	check(lame.is_part_destroyed("leg_left"), "leg gone")
	check(not lame.destroyed and lame.can_move(), "still mobile")
	var s_whole := _top_speed(b, whole, 6.0)
	var s_lame := _top_speed(b, lame, 6.0)
	check(s_whole > 9.0, "whole mech reaches speed, %f" % s_whole)
	check(s_lame > 0.5 and s_lame <= s_whole * SimUnit.CRAWL_FACTOR + 0.01, "lame crawls, %f vs %f" % [s_lame, s_whole])

func test_both_legs_lost_cannot_move() -> void:
	var b := F.battle(1)
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	b.order_move(u, Vector2(0, -200))
	b.run(2.0)
	check(u.speed > 0.0, "was moving")
	b.damage_location(u, "leg_left", 30.0)
	b.damage_location(u, "leg_right", 30.0)
	check(not u.destroyed, "not destroyed")
	check(not u.can_move(), "cannot move")
	var p := u.position
	var h := u.heading
	b.order_move(u, Vector2(100, 100))
	b.run(3.0)
	check_eq(u.position, p, "position fixed")
	check_eq(u.heading, h, "cannot turn either")
	check_eq(u.speed, 0.0, "speed zero")

func test_slope_slows() -> void:
	var flat := F.battle(1)
	var g := F.StripGround.new()
	g.slope_deg = 25.0
	var hill := F.battle(1, g)
	var s_flat := _top_speed(flat, flat.add_unit(F.mech_def(), 1, Vector2.ZERO), 6.0)
	var s_hill := _top_speed(hill, hill.add_unit(F.mech_def(), 1, Vector2.ZERO), 6.0)
	check(s_hill < s_flat * 0.75, "slope slows: %f vs %f" % [s_hill, s_flat])
	g.slope_deg = 45.0
	var steep := F.battle(1, g)
	var s_steep := _top_speed(steep, steep.add_unit(F.mech_def(), 1, Vector2.ZERO), 6.0)
	check(s_steep < s_hill, "steeper is slower: %f vs %f" % [s_steep, s_hill])

func test_water_slows() -> void:
	var flat := F.battle(1)
	var g := F.StripGround.new()
	g.depth = 1.5
	var wet := F.battle(1, g)
	var s_flat := _top_speed(flat, flat.add_unit(F.mech_def(), 1, Vector2.ZERO), 6.0)
	var s_wet := _top_speed(wet, wet.add_unit(F.mech_def(), 1, Vector2.ZERO), 6.0)
	check(s_wet < s_flat * 0.75, "water slows: %f vs %f" % [s_wet, s_flat])

func test_attack_order_closes_and_faces() -> void:
	var b := F.battle(1)
	var a := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(F.mech_def(), 2, Vector2(300, 0), 0.0)
	b.order_attack(a, t)
	b.run(40.0)
	var d := a.position.distance_to(t.position)
	check(d <= a.engage_range() + 1.0 and d > a.engage_range() - 15.0, "holds near engage range, %f" % d)
	check(a.forward().dot((t.position - a.position).normalized()) > 0.99, "faces target")
	check_eq(a.speed, 0.0, "stopped in range")
