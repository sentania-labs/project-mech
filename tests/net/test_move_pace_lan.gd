extends TestCase
## LAN pace: the joiner's move order carries the pace, the host works out the
## group cap when the order arrives (its own battle, its own numbers), and the
## joiner's state shows each unit's pace, whether the order was a group's or
## a single unit's. The wire checks are in tests/net/test_net_protocol.gd.

const GOAL := Vector2(0, 300)

var _t := [100.0]


func _clock() -> float:
	return _t[0]


func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


## A host battle with no automatic sides, everyone well out of the way.
func _runner() -> BattleRunner:
	var r := BattleRunner.new()
	r.setup(7, [] as Array[int], Ground.new())
	r.running = false
	for u in r.battle.units:
		u.position = Vector2(-460.0 + 40.0 * u.id, 460.0 if u.side == 1 else -460.0)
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


func _side_ids(r: BattleRunner, side: int) -> Array:
	var out: Array = []
	for u in r.battle.units:
		if u.side == side:
			out.append(u.id)
	return out


func test_joiner_group_order_with_pace_caps_on_host_and_shows_on_joiner() -> void:
	var r := _runner()
	var h := _host(r)
	var rep := ReplicaRunner.new()
	rep.setup(7, [] as Array[int], Ground.new())
	var joiner := _joiner_sink(h)
	var ids := _side_ids(r, 2)
	check(ids.size() >= 2, "the joiner's side has a group")

	# The cap the host must reach: the slowest receiver's walk speed.
	var slowest := INF
	for u in r.battle.units:
		if u.side == 2:
			slowest = minf(slowest, u.mobility_speed())

	joiner.move(ids, Vector3(GOAL.x, 0.0, GOAL.y), SimUnit.Pace.TOGETHER_WALK)
	for uid in ids:
		var u: SimUnit = r.battle.get_unit(uid)
		check_eq(u.move_order, SimUnit.Move.GOTO, "the host took the order")
		check_eq(u.move_pace, SimUnit.Pace.TOGETHER_WALK, "with the pace on it")
		check_eq(u.move_speed_cap, slowest * SimUnit.WALK_SPEED_FACTOR,
			"capped at the slowest unit's walk speed")
		check(not u.move_single, "a group order is not a single unit's")

	# The joiner's state carries each unit's pace.
	_sync(r, rep)
	for i in rep.battle.units.size():
		var ru: SimUnit = rep.battle.units[i]
		if ru.side == 2:
			check_eq(ru.move_order, SimUnit.Move.GOTO, "joiner sees the order")
			check_eq(ru.move_pace, SimUnit.Pace.TOGETHER_WALK, "joiner sees the pace")
			check(not ru.move_single, "and that the order was the group's")

	# A single unit's order: its own walk speed, read as single on both.
	var one := [ids[0]]
	var u0: SimUnit = r.battle.get_unit(ids[0])
	joiner.move(one, Vector3(GOAL.x, 0.0, GOAL.y), SimUnit.Pace.TOGETHER_RUN)
	check_eq(u0.move_speed_cap, u0.mobility_speed(), "one unit runs its own speed")
	_sync(r, rep)
	var ru0: SimUnit = rep.battle.get_unit(ids[0])
	check_eq(ru0.move_pace, SimUnit.Pace.TOGETHER_RUN, "joiner sees the single unit's pace")
	check(ru0.move_single, "and that the order was one unit's")

	# A pace the protocol does not know drops the whole order.
	stop_all(h, r, ids)
	var bad := NetProtocol.order_move(one, Vector3(GOAL.x, 0.0, GOAL.y), 9)
	h._from_joiner(NetProtocol.unpack(NetProtocol.pack(bad), NetProtocol.MAX_JOINER_PACKET))
	check(NetProtocol.validate_order(bad, r.battle, 2).is_empty(), "the bad pace fails validation")
	for uid in ids:
		check_eq(r.battle.get_unit(uid).move_order, SimUnit.Move.NONE, "and nothing moved")

	h.runner = null
	h.joiner_id = 0
	h.get_parent().remove_child(h)
	h.free()
	r.free()
	rep.free()


## Halt everyone on `side` through the joiner's sink.
func stop_all(h: LanHost, r: BattleRunner, ids: Array) -> void:
	_joiner_sink(h).stop(ids)
	for uid in ids:
		check_eq(r.battle.get_unit(uid).move_order, SimUnit.Move.NONE, "halted")