extends TestCase
## LAN play with a movement and a combat order held at once: the joiner's
## order packets reach the host's battle without one clearing the other, the
## host's state carries both (and the upper body's aim) to the joiner, and a
## halt then a second halt clear the move and then the target. A peer on the
## old wire format is refused by the version check. The sim side is in
## tests/sim/test_move_and_fire.gd.

const JOINER_UNIT := 4   # side two's light
const ENEMY := 0         # side one's light
const START := Vector2(0, -300)
const GOAL := Vector2(0, 300)

var _t := [100.0]


func _clock() -> float:
	return _t[0]


func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


## A host battle (no automatic sides, so only the orders given here count)
## with the joiner's light at START facing +Z and the enemy light 17 deg off
## its path, 209 m ahead. `enemy_at` moves the enemy instead.
func _runner(enemy_at: Vector2 = Vector2(60, -100)) -> BattleRunner:
	var r := BattleRunner.new()
	r.setup(7, [] as Array[int], Ground.new())
	r.running = false
	var b := r.battle
	for u in b.units:
		# Everyone else well out of the way and out of the arc.
		u.position = Vector2(-460.0 + 40.0 * u.id, 460.0 if u.side == 1 else -460.0)
	b.units[JOINER_UNIT].position = START
	b.units[JOINER_UNIT].heading = PI
	b.units[ENEMY].position = enemy_at
	return r


func _host(r: BattleRunner) -> LanHost:
	var h := LanHost.new(60.0)
	h.clock = _clock
	h.send_hook = func(_m: Dictionary, _p: int, _u: bool) -> void: pass
	_tree().root.add_child(h)
	h.token = NetProtocol.new_token()
	h.session.joiner_joined(_clock())
	h.session.start(_clock())
	h.runner = r
	h.make_sink(r)
	h.joiner_id = 50
	h._sync_runner()
	r.running = false
	return h


## The joiner's own sink, its packets carried as bytes to the host.
func _joiner_sink(h: LanHost) -> NetCommandSink:
	return NetCommandSink.new(func(m: Dictionary) -> void:
		h._from_joiner(NetProtocol.unpack(NetProtocol.pack(m), NetProtocol.MAX_JOINER_PACKET)))


func _sync(r: BattleRunner, rep: ReplicaRunner) -> void:
	check(rep.apply_state(NetProtocol.unpack(NetProtocol.pack(NetProtocol.encode_state(r.battle)))),
		"state packet applied")


func test_joiner_moves_and_fires_with_both_orders_kept_in_sync() -> void:
	var r := _runner()
	var h := _host(r)
	var rep := ReplicaRunner.new()
	rep.setup(7, [] as Array[int], Ground.new())
	var joiner := _joiner_sink(h)
	var u := r.battle.units[JOINER_UNIT]
	var ru := rep.battle.units[JOINER_UNIT]

	# Attack, then move: the move keeps the target.
	joiner.attack([JOINER_UNIT], ENEMY)
	check_eq(u.order_target, ENEMY, "host took the joiner's attack")
	joiner.move([JOINER_UNIT], Vector3(GOAL.x, 0.0, GOAL.y))
	check_eq(u.move_order, SimUnit.Move.GOTO, "host took the joiner's move")
	check(u.move_point.distance_to(GOAL) < 1e-6, "to the goal")
	check_eq(u.order_target, ENEMY, "the move kept the target")
	# And an attack given on the move keeps the move.
	joiner.attack([JOINER_UNIT], ENEMY)
	check_eq(u.move_order, SimUnit.Move.GOTO, "the attack kept the move")

	# The same walk with the enemy far off: the pace to match.
	var control := _runner(Vector2(5000, 5000))
	control.battle.order_move(control.battle.units[JOINER_UNIT], GOAL)
	var fired := [0]
	r.stepped.connect(func(events: Array[Dictionary]) -> void:
		for e in events:
			if e.type == "weapon_fired" and e.unit == JOINER_UNIT:
				fired[0] += 1)
	var twisted := false
	for i in 10 * Battle.STEPS_PER_SECOND:
		r.step_once()
		control.step_once()
		check(u.position.distance_to(control.battle.units[JOINER_UNIT].position) < 1e-9,
			"step %d: walks the same as with nothing to shoot" % i)
		if i % 3 == 2:
			_sync(r, rep)
			check_eq(ru.move_order, u.move_order, "joiner sees the move order")
			check(ru.move_point == u.move_point, "and its point")
			check_eq(ru.order_target, u.order_target, "joiner sees the target")
			check_eq(ru.aim_target, u.aim_target, "joiner sees the aim")
			check(absf(ru.torso_twist - u.torso_twist) < 1e-9, "joiner sees the torso twist")
			twisted = twisted or absf(ru.torso_twist) > deg_to_rad(10.0)
	check(fired[0] >= 3, "fired on the move (%d salvos)" % fired[0])
	check(twisted, "the joiner saw the upper body turned to the target")
	check_eq(ru.move_order, SimUnit.Move.GOTO, "still moving on the joiner's screen")
	check_eq(ru.order_target, ENEMY, "still on target on the joiner's screen")

	# Halt: the move goes, the target stays, on both machines.
	joiner.stop([JOINER_UNIT])
	check_eq(u.move_order, SimUnit.Move.NONE, "halted")
	check_eq(u.order_target, ENEMY, "halt kept the target")
	r.step_once()
	_sync(r, rep)
	check_eq(ru.move_order, SimUnit.Move.NONE, "joiner sees the halt")
	check_eq(ru.order_target, ENEMY, "and the kept target")
	# Review M3: a halt is a halt, whatever the host's state when it lands.
	joiner.stop([JOINER_UNIT])
	check_eq(u.order_target, ENEMY, "a second halt still only halts")
	# Cease fire is its own order kind, sent as such.
	var kinds: Array = []
	var wire := NetCommandSink.new(func(m: Dictionary) -> void:
		kinds.append(m.kind)
		h._from_joiner(NetProtocol.unpack(NetProtocol.pack(m), NetProtocol.MAX_JOINER_PACKET)))
	wire.cease_fire([JOINER_UNIT])
	check_eq(kinds, ["cease_fire"], "cease fire goes as its own kind")
	check_eq(u.order_target, -1, "the host ceased fire")
	r.step_once()
	_sync(r, rep)
	check_eq(ru.order_target, -1, "joiner sees the cease fire")
	check_eq(ru.aim_target, -1, "aiming at nothing")

	h.runner = null
	h.joiner_id = 0
	h.get_parent().remove_child(h)
	h.free()
	r.free()
	control.free()
	rep.free()


## The torso twists past FIRE_ARC (up to TORSO_TWIST_LIMIT) to fire at an
## enemy off the side of the path: the state packet carries that twist
## exactly and the joiner's check lets it through.
func test_joiner_sees_a_wide_twist_at_an_enemy_abeam() -> void:
	# The joiner's light walks +Z (heading PI); the enemy sits at the twist
	# limit off its path, 150 m away.
	var r := _runner(START + SimUnit.forward_for(PI + Battle.TORSO_TWIST_LIMIT) * 150.0)
	var rep := ReplicaRunner.new()
	rep.setup(7, [] as Array[int], Ground.new())
	var b := r.battle
	var u := b.units[JOINER_UNIT]
	var ru := rep.battle.units[JOINER_UNIT]
	b.order_attack(u, b.units[ENEMY])
	b.order_move(u, GOAL)
	var fired := [0]
	r.stepped.connect(func(events: Array[Dictionary]) -> void:
		for e in events:
			if e.type == "weapon_fired" and e.unit == JOINER_UNIT:
				fired[0] += 1)
	var widest := 0.0
	for i in 4 * Battle.STEPS_PER_SECOND:
		r.step_once()
		check(absf(u.heading - PI) < 1e-6 or absf(u.heading + PI) < 1e-6, "legs on the path (step %d)" % i)
		_sync(r, rep)
		check(absf(ru.torso_twist - u.torso_twist) < 1e-12, "joiner has the twist exactly (step %d)" % i)
		widest = maxf(widest, absf(ru.torso_twist))
	check(widest > Battle.FIRE_ARC, "the joiner saw a twist past FIRE_ARC (%.1f deg)" % rad_to_deg(widest))
	check(fired[0] >= 1, "the host fired across (%d salvos)" % fired[0])
	# The largest twist there is goes through the joiner's checks.
	var s := NetProtocol.encode_state(b)
	var a: PackedFloat64Array = s.units[JOINER_UNIT]
	a[27] = -Battle.TORSO_TWIST_LIMIT
	s.units[JOINER_UNIT] = a
	check_eq(NetProtocol.apply_state(s, rep.battle), "", "a twist at the limit applies")
	check(absf(ru.torso_twist + Battle.TORSO_TWIST_LIMIT) < 1e-12, "and arrives exact")
	r.free()
	rep.free()


func test_state_checks_and_version() -> void:
	var r := _runner()
	var rep := ReplicaRunner.new()
	rep.setup(7, [] as Array[int], Ground.new())
	r.battle.order_attack(r.battle.units[JOINER_UNIT], r.battle.units[ENEMY])
	r.step_once()
	var good := NetProtocol.encode_state(r.battle)
	check_eq(NetProtocol.apply_state(good.duplicate(true), rep.battle), "", "a sound state applies")
	var bad := {
		"torso twist past the limit": [27, Battle.TORSO_TWIST_LIMIT + 0.01],
		"torso twist past the limit, right": [27, -Battle.TORSO_TWIST_LIMIT - 0.01],
		"aim target outside the roster": [26, 8.0],
		"aim target not a whole number": [26, 0.5],
		"hold fire not a flag": [28, 0.5],
		"closing with no target": [8, -1.0],
		"unknown movement order": [5, 3.0],
	}
	for what in bad:
		var s: Dictionary = good.duplicate(true)
		var a: PackedFloat64Array = s.units[JOINER_UNIT]
		a[int(bad[what][0])] = float(bad[what][1])
		s.units[JOINER_UNIT] = a
		check(NetProtocol.apply_state(s, rep.battle) != "", "refused: %s" % what)
	# The wire format changed, so the version a peer says hello with did.
	check(NetProtocol.PROTOCOL >= 2, "protocol bumped")
	var v := NetProtocol.game_version()
	check(v.begins_with("p%d/" % NetProtocol.PROTOCOL), "version names the protocol: %s" % v)
	var old := NetProtocol.hello(false, NetProtocol.new_nonce())
	old.version = "p1/" + v.split("/", true, 1)[1]
	check(NetProtocol.hello_error(old, v, old.data, old.code).begins_with("different game version"),
		"a peer on the old orders is refused")
	r.free()
	rep.free()


## Review M1: the joiner's rigs must show the host's torso twist. Its
## replica never steps, so its display clock has to run on frame time (held
## while the session is not running), or the walker never poses the twist.
func test_joiner_rig_shows_the_hosts_torso_twist() -> void:
	var tree := _tree()
	var client := LanClient.new()
	client.seed_value = 7
	var scene: Node = (load("res://scenes/battle.tscn") as PackedScene).instantiate()
	scene.autostart = false
	scene.lan = client
	tree.root.add_child(scene)
	scene.add_child(client)
	scene.start()
	client._conn_welcomed = true
	# The host, on the joiner's own terrain: unit 4 walking past an enemy
	# 30 deg off its path, its torso turned toward it.
	var host := BattleRunner.new()
	host.setup(7, [] as Array[int], TerrainGround.new())
	host.running = false
	var hb := host.battle
	var u := hb.units[JOINER_UNIT]
	for x in hb.units:
		x.position = Vector2(-460.0 + 40.0 * x.id, 460.0 if x.side == 1 else -460.0)
	u.position = Vector2(0, -100)
	u.heading = PI
	hb.units[ENEMY].position = Vector2(-100, 60)
	hb.order_attack(u, hb.units[ENEMY])
	hb.order_move(u, Vector2(0, 300))
	for i in 15:
		host.step_once()
	check(absf(u.torso_twist) > deg_to_rad(8.0), "set-up: the host's torso is turned (%.1f deg)"
		% rad_to_deg(u.torso_twist))
	client.handle(1, NetProtocol.unpack(NetProtocol.pack(NetProtocol.encode_state(host.battle))))
	var ru: SimUnit = scene.runner.battle.units[JOINER_UNIT]
	check(absf(ru.torso_twist - u.torso_twist) < 1e-9, "the joiner has the twist")
	var d: MechDisplay = scene.displays[JOINER_UNIT]
	for i in 60:
		scene.runner._process(1.0 / 60.0)
		scene._process(1.0 / 60.0)
	check(d.engaged, "the joiner's mech is engaging")
	var shown := d.walker.torso_yaw()
	check(absf(shown - u.torso_twist) < deg_to_rad(1.0), "the joiner's rig shows the twist: %.1f deg against %.1f"
		% [rad_to_deg(shown), rad_to_deg(u.torso_twist)])
	# Paused: the display clock holds.
	(scene.runner as ReplicaRunner).session_open = false
	var deltas: Array[float] = []
	scene.runner.clock_delta.connect(func(x: float) -> void: deltas.append(x))
	scene.runner._process(0.1)
	check(deltas.size() == 1 and deltas[0] == 0.0, "no display time while the session is not running")
	host.free()
	scene.get_parent().remove_child(scene)
	scene.free()
