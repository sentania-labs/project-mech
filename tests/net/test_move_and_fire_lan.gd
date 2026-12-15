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
	# Halt again: nothing moves on an order, so it ceases fire.
	joiner.stop([JOINER_UNIT])
	check_eq(u.order_target, -1, "second halt ceased fire")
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


func test_state_checks_and_version() -> void:
	var r := _runner()
	var rep := ReplicaRunner.new()
	rep.setup(7, [] as Array[int], Ground.new())
	r.battle.order_attack(r.battle.units[JOINER_UNIT], r.battle.units[ENEMY])
	r.step_once()
	var good := NetProtocol.encode_state(r.battle)
	check_eq(NetProtocol.apply_state(good.duplicate(true), rep.battle), "", "a sound state applies")
	var bad := {
		"torso twist past the arc": [NetProtocol.UNIT_FIXED - 1, Battle.FIRE_ARC + 0.01],
		"aim target outside the roster": [NetProtocol.UNIT_FIXED - 2, 8.0],
		"aim target not a whole number": [NetProtocol.UNIT_FIXED - 2, 0.5],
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
