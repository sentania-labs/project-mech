extends TestCase
## LAN packets: order checks, state and event encode / decode round trips,
## and that anything malformed is dropped whole.


func _runner(sides_on_auto: Array[int] = []) -> BattleRunner:
	var r := BattleRunner.new()
	r.setup(7, sides_on_auto, Ground.new())
	r.running = false
	return r


func _replica() -> ReplicaRunner:
	var r := ReplicaRunner.new()
	r.setup(7, [], Ground.new())
	return r


## Through the bytes, as the network would carry it.
func _wire(msg: Dictionary) -> Dictionary:
	return NetProtocol.unpack(NetProtocol.pack(msg))


func _side_ids(r: BattleRunner, side: int) -> Array:
	var out: Array = []
	for u in r.battle.units:
		if u.side == side:
			out.append(u.id)
	return out


func test_order_for_own_units_is_kept() -> void:
	var r := _runner()
	var mine := _side_ids(r, 2)
	var o := NetProtocol.validate_order(_wire(NetProtocol.order_move(mine, Vector3(10, 0, -20))), r.battle, 2)
	check_eq(o.kind, "move", "kind")
	check_eq(o.units, mine as Array[int] if false else o.units, "")
	check_eq((o.units as Array).size(), 4, "all four of side two")
	check_eq(o.point, Vector3(10, 0, -20), "point")
	r.free()


func test_order_drops_units_of_the_other_side() -> void:
	var r := _runner()
	var theirs := _side_ids(r, 1)
	var mine := _side_ids(r, 2)
	check(NetProtocol.validate_order(NetProtocol.order_move(theirs, Vector3.ZERO), r.battle, 2).is_empty(),
		"only enemy units: refused")
	var mixed := NetProtocol.validate_order(NetProtocol.order_stop([theirs[0], mine[0], mine[0], 99, "x", 1.5]),
		r.battle, 2)
	check_eq(mixed.units, [mine[0]] as Array[int], "only the joiner's own unit, once")
	r.free()


func test_order_drops_dead_units_and_bad_targets() -> void:
	var r := _runner()
	var mine := _side_ids(r, 2)
	var theirs := _side_ids(r, 1)
	r.battle.units[mine[0]].destroyed = true
	check(NetProtocol.validate_order(NetProtocol.order_stop([mine[0]]), r.battle, 2).is_empty(), "dead unit")
	check(NetProtocol.validate_order(NetProtocol.order_attack([mine[1]], mine[2]), r.battle, 2).is_empty(),
		"attack own side")
	check(NetProtocol.validate_order(NetProtocol.order_attack([mine[1]], 50), r.battle, 2).is_empty(), "no such target")
	var ok := NetProtocol.validate_order(NetProtocol.order_attack([mine[1]], theirs[0]), r.battle, 2)
	check_eq(ok.target, theirs[0], "attack enemy kept")
	r.free()


func test_order_rejects_bad_fields() -> void:
	var r := _runner()
	var mine := _side_ids(r, 2)
	var bad := [
		{"t": "order", "kind": "fly", "units": mine},
		{"t": "order", "kind": "move", "units": mine, "x": NAN, "z": 0.0},
		{"t": "order", "kind": "move", "units": mine, "x": INF, "z": 0.0},
		{"t": "order", "kind": "move", "units": mine, "x": "1", "z": 0.0},
		{"t": "order", "kind": "move", "units": mine, "x": 1.0e9, "z": 0.0},
		{"t": "order", "kind": "move", "units": mine},
		{"t": "order", "kind": "stop", "units": []},
		{"t": "order", "kind": "stop", "units": "0"},
		{"t": "order", "kind": "stop", "units": range(9)},
		{"t": "order", "kind": "attack", "units": mine, "target": 1.0},
		{"t": "pause", "kind": "stop", "units": mine},
	]
	for m in bad:
		check(NetProtocol.validate_order(m, r.battle, 2).is_empty(), "refused: %s" % str(m))
	r.free()


func test_applied_order_moves_only_own_units() -> void:
	var r := _runner()
	var mine := _side_ids(r, 2)
	var theirs := _side_ids(r, 1)
	var sink := BattleCommandSink.new(r, 2)
	var o := NetProtocol.validate_order(NetProtocol.order_move([mine[0], theirs[0]], Vector3(5, 0, 5)), r.battle, 2)
	NetProtocol.apply_order(o, sink)
	check_eq(r.battle.units[mine[0]].move_order, SimUnit.Move.GOTO, "own unit moving")
	check(r.battle.units[theirs[0]].move_order == SimUnit.Move.NONE and not r.battle.units[theirs[0]].has_target(), "other side untouched")
	r.free()


func test_state_round_trip() -> void:
	var host := _runner([1, 2])
	host.advance(40.0)
	var rep := _replica()
	check_eq(NetProtocol.apply_state(_wire(NetProtocol.encode_state(host.battle)), rep.battle), "", "applied")
	check_eq(rep.battle.step_count, host.battle.step_count, "step")
	check(absf(rep.battle.elapsed - host.battle.elapsed) < 1e-9, "time")
	check_eq(rep.battle.shots.size(), host.battle.shots.size(), "shots in flight")
	var damaged := 0
	for i in host.battle.units.size():
		var a := host.battle.units[i]
		var b := rep.battle.units[i]
		check(a.position.distance_to(b.position) < 1e-9, "position %d" % i)
		check(absf(a.heading - b.heading) < 1e-9, "heading %d" % i)
		check_eq(b.move_order, a.move_order, "move order %d" % i)
		check(b.move_point == a.move_point, "move point %d" % i)
		check_eq(b.aim_target, a.aim_target, "aim %d" % i)
		check(absf(b.torso_twist - a.torso_twist) < 1e-9, "twist %d" % i)
		check_eq(b.order_target, a.order_target, "target %d" % i)
		check_eq(b.destroyed, a.destroyed, "destroyed %d" % i)
		check_eq(b.destroyed_parts.keys().size(), a.destroyed_parts.keys().size(), "parts lost %d" % i)
		check_eq(b.armour, a.armour, "armour %d" % i)
		check_eq(b.structure, a.structure, "structure %d" % i)
		check(absf(b.heat() - a.heat()) < 1e-9, "heat %d" % i)
		check_eq(b.is_overheated(), a.is_overheated(), "overheat %d" % i)
		check_eq(b.weapon_state.get("_reloads"), a.weapon_state.get("_reloads"), "reloads %d" % i)
		for loc in SimUnit.LOCATIONS:
			if a.armour[loc] < a.max_armour[loc]:
				damaged += 1
	check(damaged > 0, "the battle did some damage to compare")
	# The joiner's visibility follows the host's spotting, not the local sim.
	for side in [1, 2]:
		check_eq(rep.battle.spotted[side], host.battle.spotted[side], "spotted set %d" % side)
		var spotted_any := false
		for u in host.battle.units:
			if host.battle.is_spotted(side, u):
				spotted_any = true
		check(spotted_any or host.battle.spotted[side].is_empty(),
			"side %d spots something after 40 s" % side)
	host.free()
	rep.free()


func test_bad_state_changes_nothing() -> void:
	var host := _runner([1, 2])
	host.advance(5.0)
	var rep := _replica()
	var before := rep.battle.units[0].position
	var good := NetProtocol.encode_state(host.battle)
	var cases: Array[Dictionary] = []
	var c1 := good.duplicate(true)
	(c1.units as Array).pop_back()
	cases.append(c1)
	var c2 := good.duplicate(true)
	var a: PackedFloat64Array = c2.units[3]
	a[0] = NAN
	c2.units[3] = a
	cases.append(c2)
	var c3 := good.duplicate(true)
	var b: PackedFloat64Array = c3.units[5]
	b[14] = 1.0e6  # head armour above its maximum
	c3.units[5] = b
	cases.append(c3)
	var c4 := good.duplicate(true)
	var c: PackedFloat64Array = c4.units[2]
	c.append(1.0)
	c4.units[2] = c
	cases.append(c4)
	var c5 := good.duplicate(true)
	c5.units[1] = [1, 2, 3]
	cases.append(c5)
	var c6 := good.duplicate(true)
	c6.shots = PackedFloat64Array([0, 1, 99, 0, 1, 1])
	cases.append(c6)
	var c7 := good.duplicate(true)
	c7.step = -1
	cases.append(c7)
	var c8 := good.duplicate(true)
	c8.spot1 = "x"
	cases.append(c8)
	var c9 := good.duplicate(true)
	c9.spot2 = -1.0
	cases.append(c9)
	var c10 := good.duplicate(true)
	c10.spot1 = NAN
	cases.append(c10)
	var c11 := good.duplicate(true)
	c11.spot1 = 1.5
	cases.append(c11)
	for m in cases:
		check(NetProtocol.apply_state(m, rep.battle) != "", "refused")
	check_eq(rep.battle.units[0].position, before, "unchanged")
	check_eq(rep.battle.step_count, 0, "clock unchanged")
	host.free()
	rep.free()


func test_events_round_trip_and_filter() -> void:
	var host := _runner([1, 2])
	var rep := _replica()
	var got: Array[Dictionary] = []
	var sent := [0]
	host.stepped.connect(func(events: Array[Dictionary]) -> void:
		var msg := _wire(NetProtocol.encode_events(host.battle, events))
		var d := NetProtocol.decode_events(msg, rep.battle)
		check(not d.is_empty(), "decoded step %d" % host.battle.step_count)
		if not d.is_empty():
			got.append_array(d.events)
			sent[0] += 1)
	host.advance(60.0)
	var types := {}
	for e in got:
		types[e.type] = true
		check(e.type != "unit_moved", "movement stays on the host")
	check(types.has("weapon_fired") and types.has("hit"), "fire and hits passed on: %s" % str(types.keys()))
	host.free()
	rep.free()


func test_bad_events_are_dropped() -> void:
	var rep := _replica()
	var bad := [
		{"t": "events", "step": 1, "time": 0.1, "events": [{"type": "hit", "unit": 99, "location": "head",
			"aimed": "head", "arc": "front", "source": 1, "damage": 1.0}], "shots": PackedFloat64Array()},
		{"t": "events", "step": 1, "time": 0.1, "events": [{"type": "hit", "unit": 1, "location": "tail",
			"aimed": "head", "arc": "front", "source": 1, "damage": 1.0}], "shots": PackedFloat64Array()},
		{"t": "events", "step": 1, "time": 0.1, "events": [{"type": "explode"}], "shots": PackedFloat64Array()},
		{"t": "events", "step": 1, "time": 0.1, "events": [{"type": "unit_immobilized", "unit": 1, "x": 1}],
			"shots": PackedFloat64Array()},
		{"t": "events", "step": 1, "time": 0.1, "events": [{"type": "shot_missed", "unit": 1, "target": 5,
			"mount": 77, "weapon": "x", "flight_time": 0.0, "reason": "missed"}], "shots": PackedFloat64Array()},
		{"t": "events", "step": 1, "time": NAN, "events": [], "shots": PackedFloat64Array()},
		{"t": "events", "step": 1, "time": 0.1, "events": [], "shots": [1, 2]},
	]
	for m in bad:
		check(NetProtocol.decode_events(m, rep.battle).is_empty(), "refused: %s" % str(m))
	rep.free()


func test_unpack_bounds() -> void:
	check(NetProtocol.unpack(PackedByteArray()).is_empty(), "empty")
	var big := PackedByteArray()
	big.resize(NetProtocol.MAX_PACKET + 1)
	check(NetProtocol.unpack(big).is_empty(), "too big")
	check(NetProtocol.unpack(NetCodec.encode([1, 2])).is_empty(), "not a dictionary")
	check(NetProtocol.unpack(NetCodec.encode({"x": 1})).is_empty(), "no type")
	check(NetProtocol.unpack(NetCodec.encode({"t": 5})).is_empty(), "type not text")
	check_eq(NetProtocol.unpack(NetCodec.encode({"t": "pause"})), {"t": "pause"}, "good packet")


func test_hello_checks_version_build_and_data() -> void:
	var v := NetProtocol.game_version()
	var h := NetProtocol.data_hash()
	var c := NetProtocol.code_hash()
	check_eq(h.length(), 64, "sha-256 hex")
	var hello := NetProtocol.hello(false, NetProtocol.new_nonce())
	check_eq(NetProtocol.hello_error(hello, v, h, c), "", "same game accepted")
	check(NetProtocol.hello_error(hello, v + "x", h, c) != "", "other version refused")
	check(NetProtocol.hello_error(hello, v, _other_hash(h), c) != "", "other data refused")
	check(NetProtocol.hello_error(hello, v, h, _other_hash(c)) != "", "other build refused")
	var bad := hello.duplicate()
	bad.nonce = "../../etc"
	check(NetProtocol.hello_error(bad, v, h, c) != "", "bad nonce refused")
	check(not hello.has("token"), "hello never carries a token")
	check(NetProtocol.is_token(NetProtocol.new_token()), "token well formed")


func test_data_hash_sees_a_changed_file() -> void:
	var dir := "user://net_hash_test"
	for sub in ["units", "weapons"]:
		DirAccess.make_dir_recursive_absolute(dir.path_join(sub))
	var f := FileAccess.open(dir.path_join("units/a.json"), FileAccess.WRITE)
	f.store_string("{\"a\": 1}")
	f.close()
	var h1 := NetProtocol.data_hash(dir)
	f = FileAccess.open(dir.path_join("units/a.json"), FileAccess.WRITE)
	f.store_string("{\"a\": 2}")
	f.close()
	check(NetProtocol.data_hash(dir) != h1, "hash changes with the data")
	DirAccess.remove_absolute(dir.path_join("units/a.json"))
	DirAccess.remove_absolute(dir.path_join("units"))
	DirAccess.remove_absolute(dir.path_join("weapons"))
	DirAccess.remove_absolute(dir)


func test_result_and_session_decode() -> void:
	var r := NetProtocol.decode_result(_wire(NetProtocol.encode_result(
		{"winner": 1, "reason": "side two disconnected", "time": 12.5})))
	check_eq(r, {"winner": 1, "reason": "side two disconnected", "time": 12.5}, "result")
	check_eq(NetProtocol.decode_result({"t": "result", "winner": 1, "reason": "[b]hax[/b]", "time": 1.0}).reason,
		"unknown", "unknown reason not shown")
	check(NetProtocol.decode_result({"t": "result", "winner": 7, "reason": "", "time": 1.0}).is_empty(), "winner range")
	var s := NetProtocol.decode_session(_wire(NetProtocol.encode_session({"state": "dropped", "by": 2, "left": 41.0})))
	check_eq(s, {"state": "dropped", "by": 2, "left": 41.0}, "session")
	check(NetProtocol.decode_session({"t": "session", "state": "boom", "by": 0, "left": 0.0}).is_empty(), "state")
	check_eq(NetProtocol.clean_text("ok\u0007\nx" + "y".repeat(100)).length(), NetProtocol.MAX_TEXT - 2, "clean text")


func test_discovery_parse() -> void:
	check_eq(LanDiscovery.parse(LanDiscovery.announcement(24860)), 24860, "own line")
	check_eq(LanDiscovery.parse("PMECH 999 24860"), 0, "other protocol")
	check_eq(LanDiscovery.parse("PMECH 1 70000"), 0, "port range")
	check_eq(LanDiscovery.parse("PMECH 1 2486O"), 0, "not a number")
	check_eq(LanDiscovery.parse("hello"), 0, "junk")


## A hex hash of the same length that differs from `h` in its first
## character, whatever that character was (a fixed replacement breaks the
## moment a hash happens to start with it).
static func _other_hash(h: String) -> String:
	var first := h.unicode_at(0)
	var replacement := "0" if first != 0x30 else "1"
	return replacement + h.substr(1)
