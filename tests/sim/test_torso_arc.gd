extends TestCase
## Firing follows the torso, not the legs (sim/README.md, "Attacking and
## firing"): the torso twists up to Battle.TORSO_TWIST_LIMIT either side of
## the heading at the unit's turn rate, and weapons fire at a target inside
## Battle.FIRE_ARC of where it points. Every angle here comes from those two
## constants, so the tests hold whatever numbers they are given.

const F = preload("res://tests/sim/sim_fixtures.gd")
const R = preload("res://tests/sim/test_role_orders.gd")

const PATH_END := Vector2(0, -600)
## Far enough that the bearing barely changes while the torso comes round,
## close enough for the fixture cannon and laser (250 m and more).
const DIST := 200.0


## Ground point `dist` metres from `from` at `bearing` against heading 0
## (+ = to the left, the sense of the heading and the twist).
static func _at(bearing: float, dist: float = DIST, from: Vector2 = Vector2.ZERO) -> Vector2:
	return from + SimUnit.forward_for(bearing) * dist


static func _tough(d: Dictionary) -> Dictionary:
	for loc in d.locations:
		d.locations[loc].armour = 5000
	return d


## A unit at the origin facing -Z (heading 0) and a still enemy at `enemy_at`.
func _setup(enemy_at: Vector2) -> Dictionary:
	var b := F.battle(3)
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(_tough(F.mech_def()), 2, enemy_at, PI)
	return {"b": b, "u": u, "t": t}


## Step `seconds`, recording per step the position, heading, twist and the
## unit's shots, each with its target's bearing off the torso and the legs.
func _track(b: Battle, u: SimUnit, seconds: float) -> Dictionary:
	var out := {"pos": [], "heading": [], "twist": [], "fired": []}
	for i in int(round(seconds * Battle.STEPS_PER_SECOND)):
		var before := u.torso_twist
		b.step()
		out.pos.append(u.position)
		out.heading.append(u.heading)
		out.twist.append(u.torso_twist)
		check(absf(u.torso_twist - before) <= u.turn_rate * Battle.DT + 1e-6, "twist rate (step %d)" % i)
		check(absf(u.torso_twist) <= Battle.TORSO_TWIST_LIMIT + 1e-9, "twist limit (step %d)" % i)
		for e in b.take_events():
			if e.type == "weapon_fired" and e.unit == u.id:
				var t := b.get_unit(e.target)
				out.fired.append({"step": i, "target": e.target,
					"off": absf(Battle.bearing_off(u, t.position, Battle.torso_facing(u))),
					"legs_off": absf(Battle.bearing_off(u, t.position, u.heading))})
	return out


func _control_walk(seconds: float) -> Array:
	var s := _setup(Vector2(50000, 50000))
	s.b.order_move(s.u, PATH_END)
	return _track(s.b, s.u, seconds).pos


func test_constants_make_sense() -> void:
	check(Battle.FIRE_ARC > 0.0 and Battle.FIRE_ARC < PI, "a cone")
	check(Battle.TORSO_TWIST_LIMIT >= 0.0 and Battle.TORSO_TWIST_LIMIT + Battle.FIRE_ARC < PI,
		"something is always out of reach behind")


func test_fires_at_a_target_abeam_while_walking() -> void:
	# The enemy sits at the twist limit off the path (abeam with the shipped
	# numbers). The legs keep to the path at full pace; the torso comes
	# round and the weapons fire.
	var s := _setup(_at(Battle.TORSO_TWIST_LIMIT))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, PATH_END)
	var track := _track(s.b, s.u, 3.0)
	var control := _control_walk(3.0)
	for i in control.size():
		if (track.pos[i] as Vector2).distance_to(control[i]) > 1e-9:
			check(false, "step %d: walk slowed or turned by aiming" % i)
			break
	check(track.heading.all(func(h): return absf(h) < 1e-9), "legs on the path")
	check(not track.fired.is_empty(), "fired at the target off the side")
	for f in track.fired:
		check(f.off <= Battle.FIRE_ARC + 1e-6, "inside the torso's cone (%.1f deg off)" % rad_to_deg(f.off))
	check(track.fired.any(func(f): return f.legs_off > Battle.FIRE_ARC + deg_to_rad(1.0)),
		"a shot the legs' own cone would not have allowed")
	# The same with no attack order: opportunity fire does it too.
	var o := _setup(_at(-Battle.TORSO_TWIST_LIMIT))
	o.b.order_move(o.u, PATH_END)
	var ot := _track(o.b, o.u, 3.0)
	check(not ot.fired.is_empty(), "opportunity fire at a target off the right side")
	check(o.u.torso_twist < -Battle.FIRE_ARC, "twisted right (%.1f deg)" % rad_to_deg(o.u.torso_twist))


func test_no_fire_beyond_the_torsos_reach() -> void:
	var reach := Battle.TORSO_TWIST_LIMIT + Battle.FIRE_ARC
	# Just inside the reach: it fires, the legs straight.
	var inside := _setup(_at(reach - deg_to_rad(3.0)))
	inside.b.order_attack(inside.u, inside.t)
	inside.b.order_move(inside.u, PATH_END)
	var ti := _track(inside.b, inside.u, 2.0)
	check(not ti.fired.is_empty(), "fires just inside the reach")
	# Just past it (and the walk takes it farther round): never.
	for bearing in [reach + deg_to_rad(3.0), -(reach + deg_to_rad(3.0))]:
		var s := _setup(_at(bearing))
		s.b.order_attack(s.u, s.t)
		s.b.order_move(s.u, PATH_END)
		check(not s.b.can_hit_now(s.u, s.t), "can_hit_now: out of reach")
		var t := _track(s.b, s.u, 3.0)
		check_eq(t.fired.size(), 0, "no shot past the reach (%.0f deg)" % rad_to_deg(bearing))
		check(absf(absf(s.u.torso_twist) - Battle.TORSO_TWIST_LIMIT) < 1e-6, "torso held at its limit")
		check(signf(s.u.torso_twist) == signf(bearing), "on the target's side")
		check(t.heading.all(func(h): return absf(h) < 1e-9), "legs keep their course")
		# Opportunity fire does not pick it either.
		var o := _setup(_at(bearing))
		o.b.order_move(o.u, PATH_END)
		check_eq(_track(o.b, o.u, 2.0).fired.size(), 0, "no opportunity shot past the reach")
		check_eq(o.u.aim_target, -1, "aims at nothing")


func test_the_torso_takes_time_to_come_round() -> void:
	var bearing := Battle.TORSO_TWIST_LIMIT
	var s := _setup(_at(bearing))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, PATH_END)
	var t := _track(s.b, s.u, 3.0)
	check(not t.fired.is_empty(), "fires in the end")
	# The torso must turn bearing - FIRE_ARC before the target is in the
	# cone; at turn_rate that is this many steps (less a step for the
	# bearing drift as it walks).
	var need := int(floor((bearing - Battle.FIRE_ARC) / (s.u.turn_rate * Battle.DT))) - 1
	var first: int = t.fired[0].step if not t.fired.is_empty() else -1
	check(first >= need, "first shot at step %d, the turn needs %d" % [first, need])
	check(first <= need + 3, "and soon after the torso is round (step %d)" % first)
	# A unit turning half as fast fires later.
	var b2 := F.battle(3)
	var d := F.mech_def()
	d.turn_rate = float(d.turn_rate) / 2.0
	var slow := b2.add_unit(d, 1, Vector2.ZERO, 0.0)
	var tt := b2.add_unit(_tough(F.mech_def()), 2, _at(bearing), PI)
	b2.order_attack(slow, tt)
	b2.order_move(slow, PATH_END)
	var t2 := _track(b2, slow, 4.0)
	check(not t2.fired.is_empty() and t2.fired[0].step > first, "a slower torso fires later")


func test_the_torso_returns_to_centre() -> void:
	var s := _setup(_at(Battle.TORSO_TWIST_LIMIT))
	s.b.order_attack(s.u, s.t)
	s.b.order_move(s.u, PATH_END)
	_track(s.b, s.u, 2.0)
	var start: float = s.u.torso_twist
	check(start > Battle.FIRE_ARC, "set-up: twisted well round (%.1f deg)" % rad_to_deg(start))
	s.b.damage_location(s.t, "torso", 1.0e6)
	var t := _track(s.b, s.u, start / s.u.turn_rate + 0.2)
	var last: float = start
	for x in t.twist:
		check(x <= last + 1e-9, "turns back steadily, never away")
		last = x
	check(absf(s.u.torso_twist) < 1e-9, "straight ahead again (%.2f deg)" % rad_to_deg(s.u.torso_twist))
	# Halt and cease fire: standing with no combat order, it aims at nothing.
	var c := _setup(_at(-Battle.TORSO_TWIST_LIMIT))
	c.b.order_attack(c.u, c.t)
	c.b.order_move(c.u, PATH_END)
	_track(c.b, c.u, 2.0)
	check(c.u.torso_twist < -Battle.FIRE_ARC, "set-up: twisted right")
	c.b.order_stop(c.u)
	c.b.order_cease_fire(c.u)
	_track(c.b, c.u, Battle.TORSO_TWIST_LIMIT / c.u.turn_rate + 0.2)
	check_eq(c.u.aim_target, -1, "no target")
	check(absf(c.u.torso_twist) < 1e-9, "centred after cease fire")


func test_opportunity_fire_prefers_a_target_in_the_cone() -> void:
	# A near enemy off to the side (in reach, outside the cone) and a far
	# one straight ahead (inside the cone): the far one, already covered.
	var b := F.battle(3)
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	var near := b.add_unit(_tough(F.mech_def()), 2,
		_at(minf(Battle.FIRE_ARC + deg_to_rad(15.0), Battle.TORSO_TWIST_LIMIT + Battle.FIRE_ARC), 120.0), PI)
	var ahead := b.add_unit(_tough(F.mech_def()), 2, _at(0.0, 220.0), PI)
	b.spotted[1] = [near.id, ahead.id]
	b.order_move(u, PATH_END)
	b.step()
	check(b.can_hit_now(u, near) and b.can_hit_now(u, ahead), "both can be hit")
	check(not Battle.in_torso_cone(u, near.position), "the near one is outside the cone")
	check_eq(u.aim_target, ahead.id, "aims at the one in the cone, not the nearest")
	# The one in the cone gone: it turns to the near one.
	b.damage_location(ahead, "torso", 1.0e6)
	b.step()
	check_eq(u.aim_target, near.id, "then the near one")
	# With neither in the cone, the nearest it can reach.
	var b2 := F.battle(3)
	var u2 := b2.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)
	var side := Battle.FIRE_ARC + Battle.TORSO_TWIST_LIMIT * 0.5
	var a := b2.add_unit(_tough(F.mech_def()), 2, _at(side, 150.0), PI)
	var c := b2.add_unit(_tough(F.mech_def()), 2, _at(-side, 120.0), PI)
	b2.spotted[1] = [a.id, c.id]
	b2.order_move(u2, PATH_END)
	b2.step()
	check(a != null, "fixture")
	check_eq(u2.aim_target, c.id, "nearest when none is in the cone")


func test_standing_unit_still_turns_its_legs_to_the_target() -> void:
	# No move order: a target past the torso's reach turns the legs, as before.
	var s := _setup(_at(PI - deg_to_rad(5.0), 150.0))
	s.b.order_attack(s.u, s.t)
	s.b.order_stop(s.u)
	var t := _track(s.b, s.u, 4.0)
	check(s.u.forward().dot((s.t.position - s.u.position).normalized()) > 0.99, "legs face the target")
	check(s.u.position.length() < 1e-6, "turned in place")
	check(not t.fired.is_empty(), "and fires")


func test_mount_facing_follows_the_torso() -> void:
	var s := _setup(_at(0.0))
	s.u.torso_twist = Battle.TORSO_TWIST_LIMIT * 0.5
	for i in s.u.weapons.size():
		check(absf(Battle.mount_facing(s.u, i) - Battle.torso_facing(s.u)) < 1e-9, "mount %d on the torso" % i)
	check(absf(Battle.torso_facing(s.u) - Battle.TORSO_TWIST_LIMIT * 0.5) < 1e-9, "heading plus twist")


# --- the computer opponent -------------------------------------------------------

func test_opponent_fires_abeam_while_withdrawing() -> void:
	# A crippled scout walks back to its squad; the enemy is at the twist
	# limit off its path. It keeps walking and fires across.
	var b := R.battle(5)
	var d := R.tough(R.def_of("light", "long", 10.0))
	d.locations.leg_left.structure = 0
	var scout := b.add_unit(d, 1, Vector2.ZERO, 0.0)
	b.add_unit(R.tough(R.def_of("medium", "touch", 2.0)), 1, Vector2(0, -320), 0.0)
	var foe := b.add_unit(R.tough(R.def_of("heavy", "touch", 0.01)), 2, _at(Battle.TORSO_TWIST_LIMIT, 150.0), PI)
	R.spot_all(b)
	var events := []
	var headings := []
	R.drive(b, 6.0, 1, func(_t): headings.append(scout.heading), events)
	check_eq(scout.move_order, SimUnit.Move.GOTO, "still withdrawing")
	check(headings.all(func(h): return absf(h) < 1e-6), "legs on the withdrawal path")
	var at_foe := events.filter(func(e): return e.type == "weapon_fired" and e.unit == scout.id \
		and e.target == foe.id).size()
	check(at_foe >= 2, "fired across at the enemy (%d)" % at_foe)


## Review M2: the medium covering a hurt squadmate goes after the enemy
## shooting it: one that hit it lately, else one that can fire at it right
## now (inside its torso cone, in range, line of sight). An enemy that could
## only reach it by twisting is no shooter.
static func _cover_setup(decoy_off: float, shooter_off: float) -> Dictionary:
	var b := R.battle()
	var med := b.add_unit(R.tough(R.def_of("medium", "long", 16.0)), 1, Vector2.ZERO, PI)
	var mate := b.add_unit(R.tough(R.def_of("light", "touch", 10.0, "arm_left")), 1, Vector2(0, -100), PI)
	b.damage_location(mate, "arm_left", 99999.0)  # unarmed: it attacks nobody
	# Both face the mate (heading toward it) turned `off` away. The decoy is
	# nearer the mate than the shooter; neither is in the medium's 400 m.
	var shooter := b.add_unit(R.tough(R.def_of("heavy", "sniper")), 2, Vector2(0, -450), 0.0)
	var decoy := b.add_unit(R.tough(R.def_of("heavy", "sniper")), 2, Vector2(250, -330), 0.0)
	for pair in [[shooter, shooter_off], [decoy, decoy_off]]:
		var e: SimUnit = pair[0]
		e.heading = wrapf(SimUnit.heading_toward(mate.position - e.position) - float(pair[1]), -PI, PI)
	var far := b.add_unit(R.tough(R.def_of("heavy", "touch")), 2, Vector2(-420, 0), PI)
	b.order_hold_fire(decoy, true)
	R.spot_all(b)
	RoleOrders.apply(b, 1)
	return {"b": b, "med": med, "mate": mate, "shooter": shooter, "decoy": decoy, "far": far}


func test_opponent_covers_against_the_enemy_actually_shooting() -> void:
	var reach := Battle.TORSO_TWIST_LIMIT + Battle.FIRE_ARC
	var in_reach_only := (Battle.FIRE_ARC + reach) * 0.5  # past the cone, inside the reach
	# The decoy could reach the mate by twisting; the sniper hit it.
	var s := _cover_setup(in_reach_only, in_reach_only)
	check(Battle.in_torso_reach(s.decoy, s.mate.position) and not Battle.in_torso_cone(s.decoy, s.mate.position),
		"set-up: the decoy only reaches the mate by twisting")
	s.b.damage_location(s.mate, "torso", 5.0, "front", s.shooter.id)
	s.b.step()
	RoleOrders.apply(s.b, 1)
	check_eq(s.med.order_target, s.shooter.id, "goes after the enemy that hit the mate, not the nearer decoy")
	# A hit from nobody known: the enemy that can fire on the mate now counts,
	# one that would have to twist does not.
	for case in [[0.0, true], [in_reach_only, false]]:
		var c := _cover_setup(float(case[0]), reach + deg_to_rad(10.0))
		c.b.damage_location(c.mate, "torso", 5.0, "front", -1)
		c.b.step()
		RoleOrders.apply(c.b, 1)
		var found: SimUnit = RoleOrders._shooter_of_hurt_ally(c.b, RoleOrders._state(c.b), c.med, c.b.time())
		if bool(case[1]):
			check(found == c.decoy, "an enemy with the mate in its cone is the shooter")
			check_eq(c.med.order_target, c.decoy.id, "and the medium goes after it")
		else:
			check(found == null, "an enemy that would have to twist is not")


# --- review M1: incoming hits read the torso ---------------------------------------

func test_hit_arc_follows_the_torso() -> void:
	var b := F.battle(9)
	var u := b.add_unit(_tough(F.mech_def()), 1, Vector2.ZERO, 0.0)
	var from := _at(0.0, 50.0)  # straight ahead of the legs
	check_eq(b.apply_hit(u, 1.0, from) != "", true, "set-up: a hit lands")
	check_eq(String(b.events.back().arc), "front", "untwisted: the front row")
	for twist in [Battle.TORSO_TWIST_LIMIT, -Battle.TORSO_TWIST_LIMIT, Battle.TORSO_TWIST_LIMIT * 0.5]:
		u.torso_twist = twist
		var want := HitTable.arc_for(u.position, u.heading + twist, from)
		b.clear_events()
		var arms := {"arm_left": 0, "arm_right": 0}
		for i in 600:
			var loc := b.apply_hit(u, 0.001, from)
			if arms.has(loc):
				arms[loc] += 1
		check(b.events.filter(func(e): return e.type == "hit").all(func(e): return e.arc == want),
			"twist %.0f deg: every hit uses the torso's arc (%s)" % [rad_to_deg(twist), want])
		if want == "right":
			check(arms.arm_right > 3 * arms.arm_left, "the torso's right side takes the arm hits (%s)" % arms)
		elif want == "left":
			check(arms.arm_left > 3 * arms.arm_right, "the torso's left side takes the arm hits (%s)" % arms)


# --- review L3: the side the torso takes past its limit -----------------------------

## For every bearing and starting twist, a target the torso can reach ends
## up inside its cone, for the battle's numbers and for a 60 degree cone (and
## a few other twist limits): the side choice never strands it.
func test_side_choice_never_strands_a_reachable_target() -> void:
	var cones := [Battle.FIRE_ARC, deg_to_rad(60.0)]
	var limits := [Battle.TORSO_TWIST_LIMIT, Battle.TORSO_TWIST_LIMIT * 0.5, Battle.TORSO_TWIST_LIMIT * 1.5]
	for arc in cones:
		for limit in limits:
			var bad := 0
			for deg in range(-180, 181):
				var rel := deg_to_rad(float(deg))
				for f in [-1.0, -0.5, 0.0, 0.5, 1.0]:
					var twist: float = limit * f
					var want := Battle.twist_toward(rel, twist, limit, arc)
					if absf(want) > limit + 1e-9:
						bad += 1
					if absf(rel) <= limit + arc and absf(wrapf(rel - want, -PI, PI)) > arc + 1e-9:
						bad += 1
					# Turned all the way round, it stays put (the choice is stable).
					if absf(Battle.twist_toward(rel, want, limit, arc) - want) > 1e-9:
						bad += 1
			check_eq(bad, 0, "cone %.0f, limit %.0f deg: stranded or unstable choices"
				% [rad_to_deg(arc), rad_to_deg(limit)])
	# Out of reach and near dead astern: the torso keeps its side.
	var l := Battle.TORSO_TWIST_LIMIT
	if l + Battle.FIRE_ARC < PI - deg_to_rad(2.0):
		check(absf(Battle.twist_toward(PI - deg_to_rad(1.0), -l) + l) < 1e-9, "astern, twisted right: stays right")
		check(absf(Battle.twist_toward(-PI + deg_to_rad(1.0), l) - l) < 1e-9, "astern, twisted left: stays left")


## The reviewer's case in a battle with the shipped numbers: the torso held
## at one limit, then a target in reach on the far side, past the limit
## there. It swings across and fires.
func test_torso_swings_across_to_a_reachable_target() -> void:
	var reach := Battle.TORSO_TWIST_LIMIT + Battle.FIRE_ARC
	for side in [1.0, -1.0]:
		var s := _setup(_at(side * (reach - deg_to_rad(3.0))))
		s.u.torso_twist = -side * Battle.TORSO_TWIST_LIMIT
		s.b.order_attack(s.u, s.t)
		s.b.order_move(s.u, PATH_END)
		var t := _track(s.b, s.u, 2.0 * Battle.TORSO_TWIST_LIMIT / s.u.turn_rate + 1.0)
		check(not t.fired.is_empty(), "fired after swinging across (side %d)" % side)
		check(signf(s.u.torso_twist) == side, "the torso is on the target's side")
