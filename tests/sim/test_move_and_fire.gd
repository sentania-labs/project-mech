extends TestCase
## Movement and combat orders held at once (sim/README.md, "Orders"):
##  (a) a mech on a move order walks at its full pace while it fires; the
##      upper body turns to the target within TORSO_TWIST_LIMIT, the legs
##      follow the path, and a weapon fires only with range, line of sight
##      and the target inside FIRE_ARC of where the torso points;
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
## twist each step and its weapon_fired events with the bearing (off the
## torso, and off the legs) and distance at the moment of firing.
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
		check(absf(u.torso_twist) <= Battle.TORSO_TWIST_LIMIT + 1e-9, "twist within the limit (step %d)" % i)
		for e in b.take_events():
			if e.type == "weapon_fired" and e.unit == u.id:
				var t := b.get_unit(e.target)
				var bearing := SimUnit.heading_toward(t.position - u.position)
				var off := absf(wrapf(bearing - u.heading - u.torso_twist, -PI, PI))
				var legs_off := absf(wrapf(bearing - u.heading, -PI, PI))
				out.fired.append({"step": i, "off": off, "legs_off": legs_off, "distance": e.distance,
					"mount": e.mount, "los": b.has_los(u, t)})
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
		check(f.off <= Battle.FIRE_ARC + 1e-6, "fired only in the torso's arc (%.1f deg off, step %d)"
			% [rad_to_deg(f.off), f.step])
		check(f.distance <= float(w.max_range) + Battle.ENGAGE_TOLERANCE, "fired only in range")
		check(f.los, "fired only with line of sight")
	# The target passes abeam (shots there), then out behind the torso's
	# reach: no shots after.
	var walk_shots: Array = track.fired.filter(func(f): return f.step < walked)
	check(walk_shots.any(func(f): return f.legs_off > Battle.FIRE_ARC + deg_to_rad(5.0)),
		"fired with the target off to the side, outside the legs' own cone")
	var last_shot: int = walk_shots.back().step
	var out_of_reach := -1
	for i in walked:
		var off := absf(wrapf(SimUnit.heading_toward(s.t.position - track.pos[i]) - track.heading[i], -PI, PI))
		if off > Battle.TORSO_TWIST_LIMIT + Battle.FIRE_ARC:
			out_of_reach = i
			break
	check(out_of_reach > 0 and last_shot <= out_of_reach, "no shot once the target left the torso's reach")
	check(s.u.order_target == s.t.id, "still holds its target")
	check(absf(track.twist[walked - 1]) >= Battle.TORSO_TWIST_LIMIT - 1e-6,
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


func test_a_target_out_of_reach_turns_the_torso_only() -> void:
	# Target 15 deg past TORSO_TWIST_LIMIT + FIRE_ARC to the left of the
	# path: the torso turns to its limit, the legs keep straight, and
	# nothing fires.
	var s := _setup(200.0 * SimUnit.forward_for(Battle.TORSO_TWIST_LIMIT + Battle.FIRE_ARC + deg_to_rad(15.0)))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, Vector2(0, -60))
	var track := _track(s.b, s.u, 4.0)
	check_eq(track.fired.size(), 0, "no shot beyond the torso's reach")
	check(absf(s.u.torso_twist - Battle.TORSO_TWIST_LIMIT) < 1e-6, "twisted left to the limit (%.1f deg)"
		% rad_to_deg(s.u.torso_twist))
	check(track.heading.all(func(h): return absf(h) < 1e-9), "legs on the path")
	check(not s.b.can_hit_now(s.u, s.t), "can_hit_now says so")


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


func test_e_halt_and_cease_fire_are_distinct_player_orders() -> void:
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
	check(s.u.has_target() and mate.has_target(), "a halt never clears a target, however often")
	sink.move([s.u.id], Vector3(0, 0, -600))
	sink.cease_fire([s.u.id, mate.id])
	check(not s.u.has_target() and not mate.has_target(), "cease fire clears the targets")
	check_eq(s.u.move_order, SimUnit.Move.GOTO, "and keeps the move")
	runner.free()


## Records the kind of each order and passes it to the battle.
class RecordingSink extends CommandSink:
	var inner: CommandSink
	var kinds: Array[String] = []
	func _init(sink: CommandSink) -> void:
		inner = sink
	func move(ids: Array, p: Vector3, pace: int = SimUnit.Pace.OWN) -> void:
		kinds.append("move")
		inner.move(ids, p, pace)
	func attack(ids: Array, t) -> void:
		kinds.append("attack")
		inner.attack(ids, t)
	func stop(ids: Array) -> void:
		kinds.append("stop")
		inner.stop(ids)
	func cease_fire(ids: Array) -> void:
		kinds.append("cease_fire")
		inner.cease_fire(ids)


func test_e_x_key_halts_then_ceases_fire_and_says_which() -> void:
	var s := _setup(Vector2(60, -260))
	var mate: SimUnit = s.b.add_unit(F.mech_def(), 1, Vector2(30, 0), 0.0)
	var runner := BattleRunner.new()
	runner.battle = s.b
	runner.ground = s.b.ground
	var sink := RecordingSink.new(BattleCommandSink.new(runner, 1))
	var screen := CommandScreen.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(screen)
	screen.setup(BattleUnitView.new(runner, 1), sink)
	screen.select_units([s.u.id, mate.id])
	sink.attack([s.u.id, mate.id], s.t.id)
	sink.move([s.u.id], Vector3(0, 0, -600))
	screen.order_given()
	screen.issue_stop_order()
	check_eq(sink.kinds.back(), "stop", "X: halt")
	check_eq(screen.command_bar.get_last_order_text(), "ORDER: HALT", "says HALT")
	check(s.u.has_target() and not s.u.is_moving_on_order(), "halted, target kept")
	screen.issue_stop_order()
	check_eq(sink.kinds.back(), "cease_fire", "X again: cease fire")
	check_eq(screen.command_bar.get_last_order_text(), "ORDER: CEASE FIRE", "says CEASE FIRE")
	check(not s.u.has_target() and not mate.has_target(), "targets cleared")
	# A new order resets it: X halts first again.
	sink.attack([s.u.id], s.t.id)
	sink.move([s.u.id], Vector3(0, 0, -600))
	screen.order_given()
	screen.issue_stop_order()
	check_eq(sink.kinds.back(), "stop", "after a new order X halts again")
	# Nothing moving on an order: the first X ceases fire.
	screen.select_units([mate.id])
	sink.attack([mate.id], s.t.id)
	sink.stop([mate.id])
	screen.order_given()
	screen.issue_stop_order()
	check_eq(sink.kinds.back(), "cease_fire", "nothing moving: X ceases fire")
	check(not mate.has_target(), "and the battle did that")
	screen.get_parent().remove_child(screen)
	screen.free()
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


# --- review findings -------------------------------------------------------------

## A fixture mech carrying only `weapon`.
static func _armed(weapon: String) -> Dictionary:
	var d := F.mech_def()
	d["weapon_mounts"] = [{"weapon_id": weapon, "location": "torso"}]
	return d


## Review M2: an enemy no weapon can hit (inside the rack's minimum range)
## must not take opportunity fire from a farther one it can hit.
func test_m2_opportunity_skips_an_enemy_no_weapon_can_hit() -> void:
	var b := F.battle(3)
	var u := b.add_unit(_armed("arc_rack"), 1, Vector2.ZERO, 0.0)  # 20 m minimum
	var near := b.add_unit(_tough(F.mech_def()), 2, Vector2(0, -12), PI)
	var far := b.add_unit(_tough(F.mech_def()), 2, Vector2(20, -150), PI)
	b.order_move(u, Vector2(0, -600))
	b.step()
	check(not b.can_hit_now(u, near), "the near one is inside the minimum range")
	check(b.can_hit_now(u, far), "the far one can be hit")
	check_eq(u.aim_target, far.id, "aims at the one it can hit, not the nearest")
	var fired := b.events.filter(func(e): return e.type == "weapon_fired" and e.unit == u.id)
	check_eq(fired.size(), 1, "and fires at once")
	check_eq(fired[0].target if not fired.is_empty() else -1, far.id, "at the far one")


## Review L1: a crippled scout withdrawing with a stale target behind it
## fires at an enemy it can hit on its route.
func test_l1_withdrawal_fires_at_enemies_on_the_route() -> void:
	var b := R.battle(5)
	var d := R.tough(R.def_of("light", "long", 10.0))
	d.locations.leg_left.structure = 0
	var scout := b.add_unit(d, 1, Vector2.ZERO, 0.0)
	b.add_unit(R.tough(R.def_of("medium", "touch", 2.0)), 1, Vector2(0, -320), 0.0)
	var behind := b.add_unit(R.tough(R.def_of("heavy", "touch", 1.0)), 2, Vector2(0, 150), 0.0)
	var ahead := b.add_unit(R.tough(R.def_of("heavy", "touch", 1.0)), 2, Vector2(40, -200), PI)
	R.spot_all(b)
	b.order_attack(scout, behind)
	var events := []
	R.drive(b, 5.0, 1, Callable(), events)
	var at_ahead := events.filter(func(e): return e.type == "weapon_fired" and e.unit == scout.id \
		and e.target == ahead.id).size()
	check(at_ahead >= 2, "fired at the enemy on its route (%d salvos)" % at_ahead)
	check_eq(scout.move_order, SimUnit.Move.GOTO, "still withdrawing")


## Hold fire is a flag of its own: the unit keeps its move and its target
## and keeps aiming, it only does not shoot. Opportunity fire is held too.
func test_l2_hold_fire_keeps_both_orders_and_fires_nothing() -> void:
	var s := _setup(Vector2(60, -200))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, PATH_END)
	s.b.order_hold_fire(s.u, true)
	var held := _track(s.b, s.u, 3.0)
	check_eq(held.fired.size(), 0, "holds fire")
	check_eq(s.u.order_target, s.t.id, "keeps the target")
	check_eq(s.u.move_order, SimUnit.Move.GOTO, "keeps the move")
	check(s.u.torso_twist < -deg_to_rad(10.0), "keeps aiming")
	s.b.order_hold_fire(s.u, false)
	check(_track(s.b, s.u, 3.0).fired.size() > 0, "fires once released")
	var o := _setup(Vector2(60, -200))
	o.b.order_move(o.u, PATH_END)
	o.b.order_hold_fire(o.u, true)
	check_eq(_track(o.b, o.u, 3.0).fired.size(), 0, "no opportunity fire while holding")


## Review L2: a hot opponent on a move (a crippled scout withdrawing past an
## enemy it can hit) holds fire instead of shooting itself into a shutdown.
func test_l2_hot_opponent_holds_fire_on_a_move() -> void:
	for hot in [false, true]:
		var b := R.battle(5)
		var d := R.tough(R.def_of("light", "hot", 10.0))  # 60 heat a salvo
		d.locations.leg_left.structure = 0
		d.heat_capacity = 100.0
		d.cooling_per_second = 0.5
		var scout := b.add_unit(d, 1, Vector2.ZERO, 0.0)
		b.add_unit(R.tough(R.def_of("medium", "touch", 2.0)), 1, Vector2(0, -320), 0.0)
		b.add_unit(R.tough(R.def_of("heavy", "touch", 1.0)), 2, Vector2(40, -200), PI)
		R.spot_all(b)
		if hot:
			scout.weapon_state.set("_heat", 50.0)
		var events := []
		var moving := [true]
		var overheated := [false]
		R.drive(b, 5.0, 1, func(_t):
			moving[0] = moving[0] and scout.move_order == SimUnit.Move.GOTO
			overheated[0] = overheated[0] or scout.is_overheated(), events)
		var shots := R.fired(events, scout)
		if hot:
			check_eq(shots, 0, "a hot scout holds fire on the move")
			check(scout.hold_fire, "holding fire")
		else:
			check(shots >= 1, "a cool scout fires on the same move (%d)" % shots)
		check(not overheated[0], "never overheated (hot %s)" % hot)
		check(moving[0], "withdrawing the whole time (hot %s)" % hot)
