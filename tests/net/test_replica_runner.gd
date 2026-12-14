extends TestCase
## The joiner's battle follows the host's through packets only.


func test_replica_follows_host() -> void:
	var host := BattleRunner.new()
	host.setup(3, [1, 2], Ground.new())
	host.running = false
	var rep := ReplicaRunner.new()
	rep.setup(3, [], Ground.new())
	var seen := {}
	rep.stepped.connect(func(events: Array[Dictionary]) -> void:
		for e in events:
			seen[e.type] = true)
	host.stepped.connect(func(events: Array[Dictionary]) -> void:
		rep.apply_events(NetProtocol.unpack(NetProtocol.pack(NetProtocol.encode_events(host.battle, events)))))
	var steps := 0
	while steps < 90 * Battle.STEPS_PER_SECOND and not host.is_finished():
		host.step_once()
		steps += 1
		if steps % 3 == 0:
			check(rep.apply_state(NetProtocol.unpack(NetProtocol.pack(NetProtocol.encode_state(host.battle)))), "state")
	rep.apply_state(NetProtocol.encode_state(host.battle))
	check_eq(rep.rejected, 0, "nothing rejected")
	check(seen.has("weapon_fired") and seen.has("hit"), "events reached the replica: %s" % str(seen.keys()))
	for i in host.battle.units.size():
		check(host.battle.units[i].position.distance_to(rep.battle.units[i].position) < 1e-6, "unit %d" % i)
		check_eq(rep.battle.units[i].destroyed, host.battle.units[i].destroyed, "destroyed %d" % i)
	# The joiner's visibility is the host's spotting, not a local sim.
	check_eq(rep.battle.spotted[1], host.battle.spotted[1], "spotted set 1")
	check_eq(rep.battle.spotted[2], host.battle.spotted[2], "spotted set 2")
	check(not rep.battle.spotted[1].is_empty() and not rep.battle.spotted[2].is_empty(),
		"both sides have spotted something by the end")
	# The replica never steps on its own.
	var t := rep.battle.time()
	rep.step_once()
	rep.advance(5.0)
	check_eq(rep.battle.time(), t, "never steps")
	# The result travels too: the fight's own if it ended inside the 90 s,
	# else a concede.
	if not host.is_finished():
		host.concede(1, "side two disconnected")
	check(host.is_finished(), "the host has a result")
	check(rep.apply_result(NetProtocol.encode_result(host.result)), "result")
	check_eq(rep.result.winner, host.result.winner, "winner")
	check_eq(rep.result.reason, host.result.reason, "reason")
	host.free()
	rep.free()


func test_replica_receives_a_concede() -> void:
	var host := BattleRunner.new()
	host.setup(3, [1, 2], Ground.new())
	host.running = false
	var rep := ReplicaRunner.new()
	rep.setup(3, [], Ground.new())
	host.advance(5.0)
	check(not host.is_finished(), "still fighting at 5 s")
	rep.apply_state(NetProtocol.unpack(NetProtocol.pack(NetProtocol.encode_state(host.battle))))
	host.concede(1, "side two disconnected")
	check(rep.apply_result(NetProtocol.unpack(NetProtocol.pack(NetProtocol.encode_result(host.result)))), "result")
	check_eq(rep.result.winner, 1, "winner")
	check_eq(rep.result.reason, "side two disconnected", "reason")
	host.free()
	rep.free()


func test_replica_eases_between_states() -> void:
	var host := BattleRunner.new()
	host.setup(3, [], Ground.new())
	host.running = false
	var u := host.battle.units[4]
	host.battle.order_move(u, u.position + Vector2(0, 100))
	var rep := ReplicaRunner.new()
	rep.setup(3, [], Ground.new())
	rep.apply_state(NetProtocol.encode_state(host.battle))
	var start := rep.display_xz(rep.battle.units[4])
	host.advance(1.0)
	rep.apply_state(NetProtocol.encode_state(host.battle))
	check(rep.display_xz(rep.battle.units[4]).distance_to(start) < 1e-6, "starts where it was drawn")
	rep._process(rep.state_period * 0.5)
	var mid := rep.display_xz(rep.battle.units[4])
	check(mid.distance_to(start) > 0.01 and mid.distance_to(u.position) > 0.01, "half way")
	rep._process(rep.state_period)
	check(rep.display_xz(rep.battle.units[4]).distance_to(u.position) < 1e-6, "arrives")
	host.free()
	rep.free()
