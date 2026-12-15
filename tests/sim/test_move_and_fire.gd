extends TestCase
## Movement and combat orders held at once (sim/README.md, "Orders"):
##  (a) a mech on a move order walks at its full pace while it fires; the
##      upper body turns to the target within FIRE_ARC, the legs follow the
##      path, and a weapon fires only with range, line of sight and arc;
##  (b) a move keeps the target, an attack keeps the move;
##  (c) an attack with no move closes to range, as before;
##  (d) a move with no target fires at enemies of opportunity on the way;
##  (e) stop clears the move only, cease fire (or a second halt) the target.
## The computer opponent uses the same model. The LAN side is in
## tests/net/test_move_and_fire_lan.gd.

const F = preload("res://tests/sim/sim_fixtures.gd")
const L = preload("res://tests/sim/test_los.gd")
const R = preload("res://tests/sim/test_role_orders.gd")

const PATH_END := Vector2(0, -600)


## A unit at the origin facing -Z (heading 0) and an enemy at `enemy_at`
## that never moves or fires. `ground` optional.
func _setup(enemy_at: Vector2, ground: Object = null) -> Dictionary:
	var b := F.battle(3, ground)
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(_tough(F.mech_def()), 2, enemy_at, PI)
	return {"b": b, "u": u, "t": t}


static func _tough(d: Dictionary) -> Dictionary:
	for loc in d.locations:
		d.locations[loc].armour = 5000
	return d


## Step `b` `seconds`, recording the unit's position, speed, heading and
## twist each step and its weapon_fired events with the bearing and distance
## at the moment of firing.
func _track(b: Battle, u: SimUnit, seconds: float) -> Dictionary:
	var out := {"pos": [], "speed": [], "heading": [], "twist": [], "fired": [], "walking": []}
	for i in int(round(seconds * Battle.STEPS_PER_SECOND)):
		var before := u.torso_twist
		b.step()
		out.pos.append(u.position)
		out.speed.append(u.speed)
		out.heading.append(u.heading)
		out.twist.append(u.torso_twist)
		out.walking.append(u.move_order == SimUnit.Move.GOTO)
		check(absf(u.torso_twist - before) <= u.turn_rate * Battle.DT + 1e-6,
			"twist turns at no more than the turn rate (step %d)" % i)
		check(absf(u.torso_twist) <= Battle.FIRE_ARC + 1e-9, "twist within FIRE_ARC (step %d)" % i)
		for e in b.take_events():
			if e.type == "weapon_fired" and e.unit == u.id:
				var t := b.get_unit(e.target)
				var off := absf(wrapf(SimUnit.heading_toward(t.position - u.position) - u.heading, -PI, PI))
				out.fired.append({"step": i, "off": off, "distance": e.distance, "mount": e.mount,
					"los": b.has_los(u, t)})
	return out


## The same walk with no enemy anywhere near: the pace to match.
func _control_walk(seconds: float) -> Array:
	var s := _setup(Vector2(50000, 50000))
	s.b.order_move(s.u, PATH_END)
	return _track(s.b, s.u, seconds).pos


# --- (a) ------------------------------------------------------------------------

func test_a_walks_its_path_at_full_pace_while_firing() -> void:
	# The enemy is 17 deg right of the path at the start: in the arc, in
	# range of every weapon but the rockets' 200 m, and the path passes it.
	var s := _setup(Vector2(60, -200))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, PATH_END)
	var track := _track(s.b, s.u, 70.0)
	var control := _control_walk(70.0)
	check(track.fired.size() >= 4, "fired while walking (%d salvos)" % track.fired.size())
	var same := true
	for i in control.size():
		if (track.pos[i] as Vector2).distance_to(control[i]) > 1e-9:
			same = false
			check(false, "step %d: %s, the walk with nothing to shoot is at %s" % [i, track.pos[i], control[i]])
			break
	check(same, "firing never stopped or slowed the walk")
	check(s.u.position.distance_to(PATH_END) <= Battle.ARRIVE_RADIUS, "arrived at the end of the path")
	var walked: int = track.walking.find(false)
	check(walked > 0, "the walk ended")
	check(track.heading.slice(0, walked).all(func(h): return absf(h) < 1e-9),
		"the legs kept to the path, never turned to the target")
	check(track.twist.min() < -deg_to_rad(15.0), "the upper body turned right toward the target (%.1f deg)"
		% rad_to_deg(track.twist.min()))
	for f in track.fired:
		var w: Dictionary = s.u.weapon_defs[f.mount]
		check(f.off <= Battle.FIRE_ARC + 1e-6, "fired only in arc (%.1f deg off, step %d)" % [rad_to_deg(f.off), f.step])
		check(f.distance <= float(w.max_range) + Battle.ENGAGE_TOLERANCE, "fired only in range")
		check(f.los, "fired only with line of sight")
	# The target passes out of the arc, then out behind: no shots after.
	var walk_shots: Array = track.fired.filter(func(f): return f.step < walked)
	var last_shot: int = walk_shots.back().step
	var out_of_arc := -1
	for i in walked:
		var off := absf(wrapf(SimUnit.heading_toward(s.t.position - track.pos[i]) - track.heading[i], -PI, PI))
		if off > Battle.FIRE_ARC:
			out_of_arc = i
			break
	check(out_of_arc > 0 and last_shot <= out_of_arc, "no shot once the target left the arc")
	check(s.u.order_target == s.t.id, "still holds its target")
	check(absf(track.twist[walked - 1]) >= Battle.FIRE_ARC - 1e-6,
		"the twist holds at its limit with the target behind (%.1f deg)" % rad_to_deg(track.twist[walked - 1]))
	# Arrived with the target kept: it stands there and turns to face it.
	check(s.u.forward().dot((s.t.position - s.u.position).normalized()) > 0.99, "faces the target after arriving")


func test_a_no_line_of_sight_no_shot_on_the_move() -> void:
	# The same walk toward a target that ends 290 m off, in range of the
	# cannon, but behind a hill the path stops short of.
	var hill := L.HillGround.new()
	hill.height = 20.0
	hill.radius = 120.0
	var blocked := _setup(Vector2(0, 130), hill)
	blocked.u.position = Vector2(0, -400)
	blocked.b.order_attack(blocked.u, blocked.t)
	blocked.b.order_move(blocked.u, Vector2(0, -160))
	var t1 := _track(blocked.b, blocked.u, 30.0)
	check(blocked.u.position.distance_to(Vector2(0, -160)) <= Battle.ARRIVE_RADIUS, "walked its path")
	check(not blocked.b.has_los(blocked.u, blocked.t), "hill in the way")
	check_eq(t1.fired.size(), 0, "no shot without line of sight")
	# Flat ground: the same walk fires.
	var open := _setup(Vector2(0, 130))
	open.u.position = Vector2(0, -400)
	open.b.order_attack(open.u, open.t)
	open.b.order_move(open.u, Vector2(0, -160))
	var t2 := _track(open.b, open.u, 30.0)
	check(t2.fired.size() > 0, "fires once in range with a clear line")


func test_a_target_out_of_arc_turns_the_torso_only() -> void:
	# Target 56 deg to the left of the path: the torso turns to its limit,
	# the legs keep straight, and nothing fires.
	var s := _setup(Vector2(-150, -100))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, Vector2(0, -60))
	var track := _track(s.b, s.u, 1.5)
	check_eq(track.fired.size(), 0, "no shot outside the arc")
	check(absf(s.u.torso_twist - Battle.FIRE_ARC) < 1e-6, "twisted left to the limit (%.1f deg)"
		% rad_to_deg(s.u.torso_twist))
	check(track.heading.all(func(h): return absf(h) < 1e-9), "legs on the path")


# --- (b) ------------------------------------------------------------------------

func test_b_move_keeps_target_and_attack_keeps_move() -> void:
	var s := _setup(Vector2(0, -300))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, Vector2(100, 0))
	check_eq(s.u.order_target, s.t.id, "a move keeps the target")
	check_eq(s.u.move_order, SimUnit.Move.GOTO, "moving")
	var s2 := _setup(Vector2(0, -300))
	s2.b.order_move(s2.u, Vector2(100, 0))
	s2.b.order_attack(s2.u, s2.t)
	check_eq(s2.u.move_order, SimUnit.Move.GOTO, "an attack keeps the move")
	check(s2.u.move_point == Vector2(100, 0), "and its point")
	check_eq(s2.u.order_target, s2.t.id, "attacking")
	# A new target on the move keeps the move too.
	var other: SimUnit = s2.b.add_unit(_tough(F.mech_def()), 2, Vector2(-300, 0), 0.0)
	s2.b.order_attack(s2.u, other)
	check_eq(s2.u.move_order, SimUnit.Move.GOTO, "switching target keeps the move")
	check_eq(s2.u.order_target, other.id, "new target")


func test_b_arriving_keeps_the_target_and_stands_to_fight() -> void:
	# Walk 50 m with a target 250 m off: on arrival it stands where it was
	# sent (no closing to the target), turns to face it and fires.
	var s := _setup(Vector2(200, -150))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, Vector2(0, -50))
	s.b.run(10.0)
	s.b.clear_events()
	var here: Vector2 = s.u.position
	check(here.distance_to(Vector2(0, -50)) <= Battle.ARRIVE_RADIUS, "arrived")
	check_eq(s.u.move_order, SimUnit.Move.NONE, "the move is done")
	check_eq(s.u.order_target, s.t.id, "the target is kept")
	var track := _track(s.b, s.u, 6.0)
	check(s.u.position.distance_to(here) < 1e-6, "stands where it was sent")
	check(s.u.forward().dot((s.t.position - s.u.position).normalized()) > 0.99, "faces the target")
	check(track.fired.size() > 0, "and fires")


func test_b_target_destroyed_on_the_move_keeps_walking() -> void:
	var s := _setup(Vector2(60, -200))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, PATH_END)
	s.b.run(2.0)
	s.b.damage_location(s.t, "torso", 1.0e6)
	s.b.run(1.0)
	check(s.t.destroyed, "target destroyed")
	check_eq(s.u.order_target, -1, "target order ended")
	check_eq(s.u.move_order, SimUnit.Move.GOTO, "still walking its path")
	s.b.run(70.0)
	check(s.u.position.distance_to(PATH_END) <= Battle.ARRIVE_RADIUS, "arrived")


# --- (c) ------------------------------------------------------------------------

func test_c_attack_with_no_move_closes_to_range() -> void:
	var b := F.battle(1)
	var a := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(F.mech_def(), 2, Vector2(300, 0), 0.0)
	b.order_attack(a, t)
	check_eq(a.move_order, SimUnit.Move.PURSUE, "closing on the target")
	b.run(40.0)
	var d := a.position.distance_to(t.position)
	check(d <= a.engage_range() + 1.0 and d > a.engage_range() - 15.0, "holds near engage range, %f" % d)
	check(a.forward().dot((t.position - a.position).normalized()) > 0.99, "faces target")
	check_eq(a.speed, 0.0, "stopped in range")
	# After a halt, an attack closes again, as an attack from standing did.
	var b2 := F.battle(1)
	var a2 := b2.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	var t2 := b2.add_unit(F.mech_def(), 2, Vector2(300, 0), 0.0)
	b2.order_move(a2, Vector2(0, -50))
	b2.order_stop(a2)
	b2.order_attack(a2, t2)
	check_eq(a2.move_order, SimUnit.Move.PURSUE, "attack from a halt closes")
	b2.run(40.0)
	check(absf(a2.position.distance_to(t2.position) - a2.engage_range()) < 15.0, "closed to range")


# --- (d) ------------------------------------------------------------------------

func test_d_move_fires_at_enemies_of_opportunity_without_leaving_the_path() -> void:
	var s := _setup(Vector2(60, -200))
	s.b.add_unit(_tough(F.mech_def()), 2, Vector2(-40, -280), PI)
	s.b.order_move(s.u, PATH_END)
	var track := _track(s.b, s.u, 70.0)
	var control := _control_walk(70.0)
	check(track.fired.size() >= 4, "fired as it passed (%d salvos)" % track.fired.size())
	for i in control.size():
		if (track.pos[i] as Vector2).distance_to(control[i]) > 1e-9:
			check(false, "step %d off the path: %s against %s" % [i, track.pos[i], control[i]])
			break
	check(track.heading.all(func(h): return absf(h) < 1e-9), "legs on the path")
	check_eq(s.u.order_target, -1, "no target order was taken")
	check_eq(s.u.move_order, SimUnit.Move.NONE, "the move finished")
	for f in track.fired:
		check(f.off <= Battle.FIRE_ARC + 1e-6 and f.los, "opportunity fire keeps the arc and sight rules")
	# The first shots go at the nearer one.
	var b2 := _setup(Vector2(60, -200))
	b2.b.add_unit(_tough(F.mech_def()), 2, Vector2(-40, -280), PI)
	b2.b.order_move(b2.u, PATH_END)
	var first_target := -1
	for i in 200:
		b2.b.step()
		for e in b2.b.take_events():
			if e.type == "weapon_fired" and first_target < 0:
				first_target = e.target
		if first_target >= 0:
			break
	check_eq(first_target, b2.t.id, "opportunity fire takes the nearest it can hit")


func test_d_standing_with_no_orders_holds_fire_as_before() -> void:
	var s := _setup(Vector2(60, -200))
	var track := _track(s.b, s.u, 5.0)
	check_eq(track.fired.size(), 0, "no move, no target: no shots")
	check_eq(s.u.aim_target, -1, "aims at nothing")


# --- (e) ------------------------------------------------------------------------

func test_e_stop_clears_the_move_only_and_cease_fire_the_target() -> void:
	var s := _setup(Vector2(60, -260))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, PATH_END)
	s.b.run(3.0)
	s.b.order_stop(s.u)
	check_eq(s.u.move_order, SimUnit.Move.NONE, "the move is gone")
	check_eq(s.u.order_target, s.t.id, "the target is kept")
	s.b.run(3.0)
	check_eq(s.u.speed, 0.0, "stopped")
	var here: Vector2 = s.u.position
	s.b.clear_events()
	var track := _track(s.b, s.u, 4.0)
	check(s.u.position.distance_to(here) < 1e-6, "stays put, does not close on the target")
	check(track.fired.size() > 0, "keeps firing at its target")
	s.b.order_cease_fire(s.u)
	check_eq(s.u.order_target, -1, "cease fire clears the target")
	s.b.clear_events()
	var after := _track(s.b, s.u, 4.0)
	check_eq(after.fired.size(), 0, "and the firing")
	# Cease fire while closing on a target ends the closing too; on a move it
	# leaves the move.
	var c := _setup(Vector2(0, -400))
	c.b.order_attack(c.u, c.t)
	c.b.order_cease_fire(c.u)
	check_eq(c.u.move_order, SimUnit.Move.NONE, "no closing without a target")
	c.b.order_move(c.u, PATH_END)
	c.b.order_attack(c.u, c.t)
	c.b.order_cease_fire(c.u)
	check_eq(c.u.move_order, SimUnit.Move.GOTO, "cease fire keeps a move")


func test_e_player_halt_then_halt_again_ceases_fire() -> void:
	var s := _setup(Vector2(60, -260))
	var mate: SimUnit = s.b.add_unit(F.mech_def(), 1, Vector2(30, 0), 0.0)
	var runner := BattleRunner.new()
	runner.battle = s.b
	var sink := BattleCommandSink.new(runner, 1)
	var view := BattleUnitView.new(runner, 1)
	sink.attack([s.u.id, mate.id], s.t.id)
	sink.move([s.u.id], Vector3(0, 0, -600))
	check(view.has_move_order(s.u.id), "the view sees the move")
	check_eq(s.u.order_target, s.t.id, "the player's move kept the target")
	sink.stop([s.u.id, mate.id])
	check(not s.u.is_moving_on_order() and not mate.is_moving_on_order(), "halt: no unit moves on an order")
	check(s.u.has_target() and mate.has_target(), "halt keeps the targets")
	check(not view.has_move_order(s.u.id), "the view sees the halt")
	sink.stop([s.u.id, mate.id])
	check(not s.u.has_target() and not mate.has_target(), "halting again ceases fire")
	runner.free()


# --- the computer opponent -------------------------------------------------------

func test_opponent_withdraws_firing_and_engages_without_a_stale_move() -> void:
	# A crippled scout (a leg gone) withdraws to its squadmate; the enemy
	# sits ahead of it in its arc. It walks back to the squad and fires on
	# the way, where it used to walk back silent.
	var b := R.battle(5)
	var d := R.tough(R.def_of("light", "long", 10.0))
	d.locations.leg_left.structure = 0
	var scout := b.add_unit(d, 1, Vector2.ZERO, 0.0)
	var mate := b.add_unit(R.tough(R.def_of("medium", "touch", 2.0)), 1, Vector2(0, -320), 0.0)
	var foe := b.add_unit(R.tough(R.def_of("heavy", "touch", 1.0)), 2, Vector2(40, -200), PI)
	R.spot_all(b)
	var moving := [0, 0]
	var events := []
	R.drive(b, 10.0, 1, func(_t):
		moving[0] += 1
		if scout.move_order == SimUnit.Move.GOTO:
			moving[1] += 1, events)
	check_eq(moving[1], moving[0], "withdrawing the whole time (%d of %d)" % [moving[1], moving[0]])
	check(scout.position.y < -10.0, "walked toward the squad (%s)" % scout.position)
	check(R.fired(events, scout) >= 3, "and fired on the way (%d)" % R.fired(events, scout))
	check(mate != null and foe != null, "fixtures")
	# Engaging from a move clears the move, so the attack closes to range.
	var b2 := R.battle(5)
	var heavy := b2.add_unit(R.def_of("heavy", "long"), 1, Vector2(0, 600), 0.0)
	var far := b2.add_unit(R.def_of("heavy", "long", 0.1), 2, Vector2.ZERO, PI)
	R.spot_all(b2)
	b2.order_move(heavy, Vector2(400, 600))
	RoleOrders.apply(b2, 1)
	check_eq(heavy.move_order, SimUnit.Move.PURSUE, "the opponent's attack closes, not the old move")
	check_eq(heavy.order_target, far.id, "on its target")
