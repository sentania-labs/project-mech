extends TestCase
## Movement pace on move orders: the speed caps a together order gives its
## group, own speed matching today's behaviour, leg damage lowering the cap,
## single-unit walking and running, and halt / arrival clearing the cap.

const F = preload("res://tests/sim/sim_fixtures.gd")

## A fixture mech of `top_speed` m/s on side one.
func _mech(b: Battle, pos: Vector2, top_speed: float = 10.0, side: int = 1) -> SimUnit:
	var def := F.mech_def()
	def.top_speed = top_speed
	return b.add_unit(def, side, pos, 0.0)

## Top speed `u` reaches over `seconds` of stepping (the order is already given).
func _top_speed(b: Battle, u: SimUnit, seconds: float) -> float:
	var top := 0.0
	for i in int(seconds * Battle.STEPS_PER_SECOND):
		b.step()
		top = maxf(top, u.speed)
	return top


func test_mixed_group_pace_caps() -> void:
	# A slow (10 m/s) and a fast (20 m/s) mech on one order.
	var walk := F.battle(1)
	var slow := _mech(walk, Vector2.ZERO, 10.0)
	var fast := _mech(walk, Vector2(40, 0), 20.0)
	walk.order_move_group([slow, fast], Vector2(0, -600), SimUnit.Pace.TOGETHER_WALK)
	check_eq(slow.move_speed_cap, 5.0, "walk cap is the slowest unit's walk speed")
	check_eq(fast.move_speed_cap, 5.0, "the fast unit is capped to the same")
	check(_top_speed(walk, slow, 8.0) <= 5.01, "the slow unit walks its cap")
	check(_top_speed(walk, fast, 8.0) <= 5.01, "the fast unit walks with the group")

	var run := F.battle(1)
	slow = _mech(run, Vector2.ZERO, 10.0)
	fast = _mech(run, Vector2(40, 0), 20.0)
	run.order_move_group([slow, fast], Vector2(0, -600), SimUnit.Pace.TOGETHER_RUN)
	check_eq(slow.move_speed_cap, 10.0, "run cap is the slowest unit's run speed")
	check_eq(fast.move_speed_cap, 10.0, "the fast unit is capped to the same")
	check(_top_speed(run, slow, 8.0) <= 10.01, "the slow unit runs its cap")
	check(_top_speed(run, fast, 8.0) <= 10.01, "the fast unit runs with the group")

	var own := F.battle(1)
	slow = _mech(own, Vector2.ZERO, 10.0)
	fast = _mech(own, Vector2(40, 0), 20.0)
	own.order_move_group([slow, fast], Vector2(0, -600), SimUnit.Pace.OWN)
	check_eq(slow.move_speed_cap, -1.0, "own speed caps nothing")
	check_eq(fast.move_speed_cap, -1.0, "neither does the group")
	check(_top_speed(own, slow, 8.0) > 9.0, "the slow unit runs its own speed")
	check(_top_speed(own, fast, 8.0) > 15.0, "the fast unit keeps its own speed")


func test_together_units_starting_together_arrive_together() -> void:
	# Same start, same goal, together walking: both walk the cap, so they
	# arrive within a second of each other (their accelerations differ).
	var b := F.battle(1)
	var slow := _mech(b, Vector2.ZERO, 10.0)
	var fast := _mech(b, Vector2(8, 0), 20.0)
	b.order_move_group([slow, fast], Vector2(0, -400), SimUnit.Pace.TOGETHER_WALK)
	var arrived := {}
	for i in int(120.0 * Battle.STEPS_PER_SECOND):
		b.step()
		for e in b.take_events():
			if e["type"] == "unit_arrived" and not arrived.has(e["unit"]):
				arrived[e["unit"]] = b.elapsed
	check_eq(arrived.size(), 2, "both arrived")
	check(absf(float(arrived[slow.id]) - float(arrived[fast.id])) < 1.0,
		"together, walking, they arrive together (%.2f vs %.2f)" % [arrived[slow.id], arrived[fast.id]])


func test_own_speed_matches_today() -> void:
	# An own-speed group order moves exactly like plain per-unit orders.
	var paced := F.battle(1)
	var a := _mech(paced, Vector2.ZERO, 10.0)
	var c := _mech(paced, Vector2(40, 0), 16.0)
	paced.order_move_group([a, c], Vector2(0, -300), SimUnit.Pace.OWN)
	check_eq(a.move_pace, SimUnit.Pace.OWN, "own speed")
	check_eq(a.move_speed_cap, -1.0, "no cap")

	var plain := F.battle(1)
	var pa := _mech(plain, Vector2.ZERO, 10.0)
	var pc := _mech(plain, Vector2(40, 0), 16.0)
	plain.order_move(pa, Vector2(0, -300))
	plain.order_move(pc, Vector2(0, -300))
	plain.run(15.0)
	paced.run(15.0)
	check(a.position == pa.position, "same path and pace as today")
	check(c.position == pc.position, "same path and pace as today")


func test_leg_damaged_unit_lowers_the_cap() -> void:
	var b := F.battle(1)
	var whole := _mech(b, Vector2.ZERO, 10.0)
	var lame := _mech(b, Vector2(40, 0), 10.0)
	b.damage_location(lame, "leg_left", 30.0)
	check(lame.is_part_destroyed("leg_left"), "leg gone")
	b.order_move_group([whole, lame], Vector2(0, -600), SimUnit.Pace.TOGETHER_RUN)
	check_eq(whole.move_speed_cap, lame.mobility_speed(), "the crawl speeds the group")
	check(whole.move_speed_cap < 10.0, "below the healthy run speed")
	b.order_move_group([whole, lame], Vector2(0, -600), SimUnit.Pace.TOGETHER_WALK)
	check_eq(whole.move_speed_cap, lame.mobility_speed() * SimUnit.WALK_SPEED_FACTOR,
		"and half of it walking")
	# The cap was worked out when the order was given: destroying the lame
	# unit later does not change what the order carries.
	lame.destroyed = true
	check_eq(whole.move_speed_cap, lame.mobility_speed() * SimUnit.WALK_SPEED_FACTOR,
		"the cap stays as it was given")


func test_single_unit_walk_is_half_and_run_is_full() -> void:
	var walk := F.battle(1)
	var w := _mech(walk, Vector2.ZERO, 10.0)
	walk.order_move(w, Vector2(0, -600), SimUnit.Pace.TOGETHER_WALK)
	check_eq(w.move_speed_cap, 5.0, "walking is half the run speed")
	check(w.move_single, "a one-unit order reads as single")
	check(_top_speed(walk, w, 8.0) <= 5.01, "and walks it")

	var run := F.battle(1)
	var r := _mech(run, Vector2.ZERO, 10.0)
	run.order_move(r, Vector2(0, -600), SimUnit.Pace.TOGETHER_RUN)
	check_eq(r.move_speed_cap, 10.0, "running is the full speed")
	check(_top_speed(run, r, 8.0) > 9.0, "and runs it")


func test_destroyed_unit_does_not_count_towards_the_cap() -> void:
	# A group order skips destroyed units entirely: they get no order, and
	# they neither drag the cap down nor count towards the group.
	var b := F.battle(1)
	var dead := _mech(b, Vector2.ZERO, 10.0)
	var live := _mech(b, Vector2(40, 0), 20.0)
	dead.destroyed = true
	b.order_move_group([dead, live], Vector2(0, -600), SimUnit.Pace.TOGETHER_RUN)
	check_eq(dead.move_order, SimUnit.Move.NONE, "the destroyed unit gets no order")
	check_eq(live.move_speed_cap, 20.0, "the living unit's own speed sets the cap")
	check(live.move_single, "one receiver: a single-unit order")
	b.order_move_group([dead, live], Vector2(0, -600), SimUnit.Pace.TOGETHER_WALK)
	check_eq(live.move_speed_cap, 10.0, "and half of it walking")


func test_halt_and_arrival_clear_the_cap() -> void:
	var b := F.battle(1)
	var a := _mech(b, Vector2.ZERO, 10.0)
	var c := _mech(b, Vector2(40, 0), 16.0)
	b.order_move_group([a, c], Vector2(0, -600), SimUnit.Pace.TOGETHER_WALK)
	check(a.move_speed_cap >= 0.0, "the order carries a cap")
	b.order_stop(a)
	check_eq(a.move_speed_cap, -1.0, "halt clears the cap")
	check_eq(a.move_pace, SimUnit.Pace.OWN, "and the pace back to own")
	check(not a.move_single, "and the single flag")

	b.order_move_group([a, c], Vector2(0, -100), SimUnit.Pace.TOGETHER_RUN)
	check(a.move_speed_cap >= 0.0, "a new order carries a cap again")
	b.run(30.0)
	check_eq(a.move_order, SimUnit.Move.NONE, "arrived")
	check_eq(a.move_speed_cap, -1.0, "arrival clears the cap")
	check_eq(a.move_pace, SimUnit.Pace.OWN, "and the pace back to own")