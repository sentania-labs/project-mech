extends TestCase
## The display of a wide torso twist (review L1, L2): shots leave from the
## gun along the torso, the shot pose uses the twist the battle fired with,
## and the torso comes round onto it smoothly, on the host and on the LAN
## joiner. The sim side is tests/sim/test_torso_arc.gd.

const DT := 1.0 / 30.0
const DataLoader = preload("res://data/loader.gd")


func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


## A light walking up the -Z path with an enemy at `bearing` off it (+ =
## left), `dist` metres out, ordered to attack it.
func _duel(bearing: float, dist: float = 150.0) -> Dictionary:
	var data := DataLoader.load_all()
	var b := Battle.new(1, data.weapons, Ground.new())
	var u := b.add_unit(data.units["light_01"], 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(data.units["assault_02"], 2, SimUnit.forward_for(bearing) * dist, PI)
	for loc in t.armour:
		t.armour[loc] = 1.0e6
	var wreck := Node3D.new()
	_tree().root.add_child(wreck)
	var d := MechDisplay.new()
	_tree().root.add_child(d)
	d.setup(u, b.ground, wreck)
	return {"b": b, "u": u, "t": t, "d": d, "wreck": wreck}


func _free_duel(duel: Dictionary) -> void:
	(duel.d as Node).free()
	(duel.wreck as Node).free()


## One step and display frame as the battle scene runs them: the step and
## its events (muzzle points, with the twist fired with, as WeaponEffects
## passes it), then the battle clock ages the poses (tick_clock), then the
## scene's frame sets the pose inputs (update_from, no time of its own). Returns the unit's weapon_fired events with
## the muzzle and the shown torso yaw at that moment.
func _frame(duel: Dictionary) -> Array:
	var b: Battle = duel.b
	var u: SimUnit = duel.u
	var d: MechDisplay = duel.d
	var out := []
	b.step()
	for e in b.take_events():
		if e.type == "weapon_fired" and int(e.unit) == u.id:
			var at := d.muzzle_point(String(e.location), float(e.twist))
			out.append({"e": e, "at": at, "shown": d.walker.torso_yaw()})
	d.tick_clock(DT)
	d.engaged = MechDisplay.is_engaging(b, u)
	d.update_from(u, u.position_3d(), u.heading, 0.0, u.torso_twist)
	return out


## Review L1: at a wide twist the muzzle offset points where the torso (and
## the gun on it) points, not along the legs.
func test_muzzle_offset_follows_the_twist() -> void:
	var duel := _duel(Battle.TORSO_TWIST_LIMIT)
	var b: Battle = duel.b
	var u: SimUnit = duel.u
	var d: MechDisplay = duel.d
	b.order_move(u, Vector2(0, -600))
	b.order_attack(u, duel.t)
	var shots := []
	for i in 90:
		shots.append_array(_frame(duel))
	check(not shots.is_empty(), "set-up: it fired")
	var wide := 0
	for s in shots:
		var e: Dictionary = s.e
		# The muzzle at the twist the shot was fired with (this poses the
		# gun), against the gun's mesh as posed.
		var at := d.muzzle_point(String(e.location), float(e.twist))
		var ps := d.parts_at(String(e.location))
		var off: Vector3 = at - MechDisplay._global_aabb(ps[ps.size() - 1]).get_center()
		off.y = 0.0
		var torso_fwd := Vector3(-sin(u.heading + float(e.twist)), 0.0, -cos(u.heading + float(e.twist)))
		check(off.normalized().dot(torso_fwd) > 0.999, "the offset points along the torso (twist %.1f deg)"
			% rad_to_deg(float(e.twist)))
		if absf(float(e.twist)) > Battle.FIRE_ARC:
			wide += 1
	check(wide > 0, "some shots at a twist wider than the cone")
	_free_duel(duel)


## Review L2 (host): the torso turns onto a target off the side with the
## sim, and the first broadside's pose is the twist it was fired with: no
## jump into the shot.
func test_first_broadside_has_no_snap() -> void:
	var duel := _duel(Battle.TORSO_TWIST_LIMIT)
	var b: Battle = duel.b
	var u: SimUnit = duel.u
	var d: MechDisplay = duel.d
	# Walking and scanning with the enemy out of sensor range; then it is
	# put abeam, in range, and attacked.
	var t: SimUnit = duel.t
	t.position = Vector2(0, 5000)
	b.order_move(u, Vector2(0, -600))
	for i in int(2.0 / DT):
		_frame(duel)
	check(absf(u.torso_twist) < 1e-9, "set-up: the torso is straight")
	t.position = u.position + SimUnit.forward_for(u.heading + Battle.TORSO_TWIST_LIMIT) * 150.0
	b.order_attack(u, t)
	var last := d.walker.torso_yaw()
	var worst := 0.0
	var first: Dictionary = {}
	for i in 60:
		var shots := _frame(duel)
		var now := d.walker.torso_yaw()
		worst = maxf(worst, absf(now - last))
		last = now
		if first.is_empty() and not shots.is_empty():
			first = shots[0]
	check(not first.is_empty(), "set-up: it fired")
	if not first.is_empty():
		check(absf(float(first.shown) - float(first.e.twist)) < deg_to_rad(0.5),
			"the shot pose is the fired twist: %.1f against %.1f deg"
			% [rad_to_deg(float(first.shown)), rad_to_deg(float(first.e.twist))])
	# The display draws the pose one step behind the battle (the clock ages
	# it before the frame sets the new twist), so the shot frame may move the
	# torso two steps' turn, plus a little scan settling; never the jump out
	# of a half-done aim blend (about 30 degrees here before the fix).
	var bound := 2.0 * u.turn_rate * DT + deg_to_rad(3.0)
	check(worst <= bound, "largest jump in one frame %.1f deg (bound %.1f)" % [rad_to_deg(worst), rad_to_deg(bound)])
	_free_duel(duel)


## Review L2 (joiner): between state packets the replica carries the twist
## on as the host turns it, so when a shot's event arrives the joiner's
## torso is already where the host fired from; the event carries that twist
## over the wire.
func test_joiner_twist_is_current_when_a_shot_arrives() -> void:
	var host := BattleRunner.new()
	host.setup(7, [] as Array[int], Ground.new())
	host.running = false
	var rep := ReplicaRunner.new()
	rep.setup(7, [] as Array[int], Ground.new())
	var hb := host.battle
	for x in hb.units:
		x.position = Vector2(-460.0 + 40.0 * x.id, 460.0 if x.side == 1 else -460.0)
	var u := hb.units[4]
	u.position = Vector2(0, -300)
	u.heading = PI
	hb.units[0].position = u.position + SimUnit.forward_for(PI + Battle.TORSO_TWIST_LIMIT) * 150.0
	hb.order_attack(u, hb.units[0])
	hb.order_move(u, Vector2(0, 300))
	var ru := rep.battle.units[4]
	var fired := []
	host.stepped.connect(func(events: Array[Dictionary]) -> void:
		var msg := NetProtocol.unpack(NetProtocol.pack(NetProtocol.encode_events(host.battle, events)))
		var dec := NetProtocol.decode_events(msg, rep.battle)
		for e in dec.get("events", []):
			if e.type == "weapon_fired" and int(e.unit) == 4:
				fired.append({"twist": float(e.twist), "shown": rep.display_twist(ru)}))
	var worst_gap := 0.0
	var stale_gap := 0.0
	for i in 3 * Battle.STEPS_PER_SECOND:
		if i % 3 == 0:
			check(rep.apply_state(NetProtocol.unpack(NetProtocol.pack(NetProtocol.encode_state(hb)))), "state applied")
		host.step_once()
		rep._process(DT)
		if i >= 3:  # from the first state that carries the orders
			worst_gap = maxf(worst_gap, absf(rep.display_twist(ru) - u.torso_twist))
		stale_gap = maxf(stale_gap, absf(ru.torso_twist - u.torso_twist))
	check(not fired.is_empty(), "set-up: the host fired")
	# The event comes in before the joiner's frame moves the torso on: at
	# most one step's turn short of the fired twist, as on the host.
	for f in fired:
		check(absf(float(f.shown) - float(f.twist)) <= ru.turn_rate * DT + deg_to_rad(0.5),
			"the joiner's twist at the shot %.1f, fired with %.1f deg" % [rad_to_deg(float(f.shown)), rad_to_deg(float(f.twist))])
	check(stale_gap > deg_to_rad(3.0), "set-up: the state alone lags (%.1f deg)" % rad_to_deg(stale_gap))
	check(worst_gap < deg_to_rad(1.0), "the guessed twist stays with the host's (%.2f deg)" % rad_to_deg(worst_gap))
	host.free()
	rep.free()


func test_shot_twist_is_checked_on_the_wire() -> void:
	var host := BattleRunner.new()
	host.setup(7, [] as Array[int], Ground.new())
	var e := {"type": "weapon_fired", "unit": 0, "mount": 0, "weapon": String(host.battle.units[0].weapons[0].weapon_id),
		"location": String(host.battle.units[0].weapons[0].location), "target": 4, "shots": 1, "distance": 100.0,
		"chance": 0.5, "travel_time": 0.0, "twist": Battle.TORSO_TWIST_LIMIT, "step": 1}
	var msg := NetProtocol.encode_events(host.battle, [e] as Array[Dictionary])
	var ok := NetProtocol.decode_events(NetProtocol.unpack(NetProtocol.pack(msg)), host.battle)
	check(not ok.is_empty() and absf(float(ok.events[0].twist) - Battle.TORSO_TWIST_LIMIT) < 1e-9, "twist carried")
	(msg.events[0] as Dictionary).twist = Battle.TORSO_TWIST_LIMIT + 0.01
	check(NetProtocol.decode_events(NetProtocol.unpack(NetProtocol.pack(msg)), host.battle).is_empty(),
		"a twist past the limit is refused")
	host.free()
