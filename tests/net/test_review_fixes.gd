extends TestCase
## One test (or more) per finding of the hostile-peer review (REVIEW.md,
## LAN findings 1 to 13). Each fails on the code the review was made on.

var _sent: Array = []
var _t := [100.0]


func _clock() -> float:
	return _t[0]


func _hook(msg: Dictionary, peer_id: int, unreliable: bool) -> void:
	_sent.append({"msg": msg, "to": peer_id, "unreliable": unreliable})


func _sent_types(to: int = -1) -> Array:
	var out: Array = []
	for s in _sent:
		if to == -1 or s.to == to:
			out.append(s.msg.t)
	return out


func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


func _host(state: String = "running") -> LanHost:
	var h := LanHost.new(60.0)
	h.clock = _clock
	h.send_hook = _hook
	_tree().root.add_child(h)
	if state != "lobby":
		h.token = NetProtocol.new_token()
		h.session.joiner_joined(_clock())
		h.session.start(_clock())
	return h


func _client(token: String = "") -> LanClient:
	var c := LanClient.new()
	c.clock = _clock
	c.send_hook = _hook
	c.config_path = "user://review_fix_test.cfg"
	c.token = token
	_tree().root.add_child(c)
	return c


func _runner(seed_value: int = 7, auto: bool = true) -> BattleRunner:
	var r := BattleRunner.new()
	var sides: Array[int] = []
	if auto:
		sides = [1, 2]
	r.setup(seed_value, sides, Ground.new())
	r.running = false
	return r


func _replica(seed_value: int = 7) -> ReplicaRunner:
	var r := ReplicaRunner.new()
	r.setup(seed_value, [], Ground.new())
	return r


func _gone(n: Node) -> void:
	if n != null and is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.free()


func _cleanup_config() -> void:
	DirAccess.remove_absolute("user://review_fix_test.cfg")


## The bytes of a packet, as the network carries it.
func _bytes(msg: Dictionary) -> PackedByteArray:
	return NetProtocol.pack(msg)


# --- 1. the token is not a bearer credential ---------------------------

func test_f1_token_does_not_take_over_a_live_seat() -> void:
	var h := _host()
	h.joiner_id = 10
	# Old form: the token in plain text in the hello.
	h._on_peer_connected(11)
	h.handle(11, {"t": "hello", "version": h.version, "data": h.data_hash, "code": h.code_hash,
		"token": h.token})
	check_eq(h.joiner_id, 10, "plain-text token: live joiner keeps its seat")
	# New form, with a correct proof: still refused while the seat is live.
	h._on_peer_connected(12)
	var cn := NetProtocol.new_nonce()
	h.handle(12, NetProtocol.hello(true, cn))
	var ch: Dictionary = _sent[-1].msg
	check_eq(ch.t, "challenge", "challenged")
	h.handle(12, {"t": "prove", "proof": NetProtocol.join_proof(h.token, cn, ch.nonce)})
	check_eq(h.joiner_id, 10, "proof while the seat is live: seat kept")
	check_eq(h.session.state, "running", "no drop and recovery forced on the live joiner")
	check_eq(_sent[-1].msg.get("reason"), "the seat is taken", "told why")
	h.joiner_id = 0
	_gone(h)


func test_f1_joiner_never_sends_its_token() -> void:
	var token := NetProtocol.new_token()
	var c := _client(token)
	c._on_connected()
	for s in _sent:
		check(not NetProtocol.pack(s.msg).get_string_from_ascii().contains(token), "hello does not carry the token")
	# A host that cannot prove it holds the token gets nothing more.
	_sent.clear()
	c.handle(1, {"t": "challenge", "nonce": NetProtocol.new_nonce(), "proof": "00".repeat(32)})
	check_eq(_sent.size(), 0, "no answer to a host without the token")
	_gone(c)
	_cleanup_config()


func test_f1_proof_round_trip_and_rejoin_welcome_keeps_token() -> void:
	var token := NetProtocol.new_token()
	var c := _client(token)
	c.in_battle = true
	c.seed_value = 5
	c.link.connected(_clock())
	c.link.lost(_clock())
	c._on_connected()
	var cn: String = _sent[-1].msg.nonce
	var hn := NetProtocol.new_nonce()
	c.handle(1, {"t": "challenge", "nonce": hn, "proof": NetProtocol.host_proof(token, cn, hn)})
	check_eq(_sent[-1].msg.t, "prove", "proved after the host did")
	check(NetProtocol.proof_matches(_sent[-1].msg.proof, NetProtocol.join_proof(token, cn, hn)), "proof right")
	var other := NetProtocol.new_token()
	c.handle(1, {"t": "welcome", "token": other, "side": 2, "seed": 5, "started": true})
	check_eq(c.token, token, "a rejoin welcome cannot replace the token")
	_gone(c)
	_cleanup_config()


# --- 2. bounds before decoding, budgets --------------------------------

func test_f2_malformed_bytes_never_reach_the_engine_decoder() -> void:
	# The engine logs errors for each of these; the runner fails on any.
	check(NetProtocol.unpack(var_to_bytes_with_objects({"t": "x", "o": RefCounted.new()})).is_empty(), "object")
	check(NetProtocol.unpack(PackedByteArray([1, 2, 3, 4, 5, 6, 7])).is_empty(), "junk")
	var b := _bytes({"t": "pause"})
	b.resize(b.size() - 2)
	check(NetProtocol.unpack(b).is_empty(), "truncated")
	var tail := _bytes({"t": "pause"})
	tail.append(0)
	check(NetProtocol.unpack(tail).is_empty(), "trailing byte")
	var deep: Variant = {"t": "x"}
	for i in 8:
		deep = [deep]
	check(NetProtocol.unpack(var_to_bytes(deep)).is_empty(), "foreign encoding")


func test_f2_unknown_and_oversized_peers_are_cut_off_unread() -> void:
	var h := _host("lobby")
	h._on_peer_connected(20)
	var big := _bytes({"t": "x", "pad": "a".repeat(200), "pad2": "b".repeat(200), "pad3": "c".repeat(200)})
	check(big.size() > NetProtocol.MAX_HELLO_PACKET, "test packet is big")
	h._on_packet(20, big)
	check(not h._pending.has(20), "oversized packet from a pending peer: cut off")
	for id in [30, 31, 32, 33, 34]:
		_t[0] += 0.01
		h._on_peer_connected(id)
	check(h._pending.size() <= LanHost.MAX_PENDING, "pending peers capped, got %d" % h._pending.size())
	check(h._pending.has(34), "the newest one is kept")
	_gone(h)


func test_f2_joiner_sending_garbage_is_cut_off() -> void:
	var h := _host()
	h.joiner_id = 40
	for i in 20:
		h._on_packet(40, PackedByteArray([9, 9, 9]))
	check_eq(h.joiner_id, 0, "joiner sending only garbage lost its seat")
	_gone(h)


func test_f2_replica_shots_are_bounded() -> void:
	var host := _runner()
	var rep := _replica()
	var row := PackedFloat64Array()
	for i in 500:
		row.append_array([0, 4, 0, 0.0, 5.0, 1])
	for step in range(1, 4):
		rep.apply_events({"t": "events", "step": step, "time": step / 30.0, "events": [], "shots": row})
	check(rep.battle.shots.size() <= NetProtocol.MAX_SHOTS, "shots in flight bounded, got %d" % rep.battle.shots.size())
	host.free()
	rep.free()


# --- 3. a deadline that passed counts even before the tick -------------

func test_f3_late_rejoin_concedes() -> void:
	var session := NetSession.new()
	session.joiner_joined(0.0)
	session.start(0.0)
	session.joiner_left(5.0)
	session.joiner_joined(65.001)
	session.tick(65.001)
	var link := HostLink.new()
	link.connected(0.0)
	link.lost(5.0)
	link.connected(65.001)
	link.tick(65.001)
	check_eq([session.state, session.conceded, link.state], ["over", true, "gone"], "both timed out")


# --- 4. handshake and freshness on the joiner --------------------------

func test_f4_nothing_counts_before_welcome() -> void:
	var c := _client()
	var host := _runner()
	c.handle(1, NetProtocol.encode_state(host.battle))
	check(c._pending_state.is_empty(), "state before welcome not kept")
	c.handle(1, {"t": "welcome", "token": NetProtocol.new_token(), "side": 2, "seed": 3, "started": false})
	var first := c.token
	c.handle(1, {"t": "welcome", "token": NetProtocol.new_token(), "side": 2, "seed": 4, "started": false})
	check_eq(c.token, first, "second welcome ignored")
	check_eq(c.seed_value, 3, "seed kept")
	c.handle(1, {"t": "welcome", "token": NetProtocol.new_token(), "side": 2.0, "seed": 4, "started": false})
	check_eq(c.token, first, "still ignored")
	host.free()
	_gone(c)
	_cleanup_config()


func test_f4_float_side_is_not_a_welcome() -> void:
	var c := _client()
	c.handle(1, {"t": "welcome", "token": NetProtocol.new_token(), "side": 2.0, "seed": 4, "started": false})
	check(not c.welcomed, "side must be the integer 2")
	_gone(c)
	_cleanup_config()


func test_f4_stale_state_and_repeated_events_are_dropped() -> void:
	var host := _runner()
	var rep := _replica()
	host.advance(1.0)
	var old := NetProtocol.encode_state(host.battle)
	host.advance(5.0)
	var newer := NetProtocol.encode_state(host.battle)
	check(rep.apply_state(newer), "newer state")
	check(not rep.apply_state(old), "older state dropped")
	check_eq(rep.battle.step_count, host.battle.step_count, "clock not rolled back")
	var emitted := [0]
	rep.stepped.connect(func(_e: Array[Dictionary]) -> void: emitted[0] += 1)
	var ev := {"t": "events", "step": host.battle.step_count + 1, "time": 7.0,
		"events": [{"type": "unit_immobilized", "unit": 1}], "shots": PackedFloat64Array()}
	rep.apply_events(ev)
	rep.apply_events(ev)
	check_eq(emitted[0], 1, "a repeated events batch is shown once")
	host.free()
	rep.free()


func test_f4_impossible_session_states_are_refused() -> void:
	check(NetProtocol.decode_session({"t": "session", "state": "paused", "by": 0, "left": 0.0}).is_empty(), "paused by nobody")
	check(NetProtocol.decode_session({"t": "session", "state": "running", "by": 1, "left": 0.0}).is_empty(), "running, paused by 1")
	check(NetProtocol.decode_session({"t": "session", "state": "dropped", "by": 1, "left": 5.0}).is_empty(), "host dropped")
	var rep := _replica()
	var s := NetProtocol.encode_state(rep.battle)
	var a: PackedFloat64Array = s.units[0]
	a[8] = 9.0  # order target beyond the eight units
	s.units[0] = a
	check(NetProtocol.apply_state(s, rep.battle) != "", "target outside the roster")
	rep.free()


# --- 5. no orders while paused, counting down or over ------------------

func test_f5_orders_only_while_running() -> void:
	var h := _host()
	var r := _runner(7, false)
	h.runner = r
	var local := h.make_sink(r)
	h.joiner_id = 50
	h._sync_runner()
	check(r.running, "running")
	h._from_joiner({"t": "pause"})
	check(not r.running, "runner stopped at once by the pause, not next frame")
	h._from_joiner(NetProtocol.order_move([4], Vector3(1, 0, 1)))
	local.move([0], Vector3(1, 0, 1))
	check(r.battle.units[4].move_order == SimUnit.Move.NONE and not r.battle.units[4].has_target(), "joiner order refused while paused")
	check(r.battle.units[0].move_order == SimUnit.Move.NONE and not r.battle.units[0].has_target(), "host order refused while paused")
	h._from_joiner({"t": "resume"})
	h._from_joiner(NetProtocol.order_move([4], Vector3(1, 0, 1)))
	check(r.battle.units[4].move_order == SimUnit.Move.NONE and not r.battle.units[4].has_target(), "refused during the countdown")
	_t[0] += 3.1
	h._tick_session()
	h._from_joiner(NetProtocol.order_move([4], Vector3(1, 0, 1)))
	check_eq(r.battle.units[4].move_order, SimUnit.Move.GOTO, "accepted once running")
	h._on_peer_disconnected(50)
	check(not r.running, "runner stopped at once by the drop")
	h.runner = null
	r.free()
	_gone(h)


# --- 6. a connection without a welcome is given up ---------------------

func test_f6_no_welcome_times_out() -> void:
	var c := _client()
	c.send_hook = Callable()
	check_eq(c.join("127.0.0.1", 1), OK, "connecting")
	_t[0] += LanClient.WELCOME_TIMEOUT + 1.0
	c._process(0.016)
	check(c.mp().multiplayer_peer == null, "attempt given up")
	check(c.lobby_text.contains("No answer"), "lobby says so: %s" % c.lobby_text)
	_gone(c)
	_tree().root.multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_cleanup_config()


# --- 7. after the result there is nothing to reconnect to --------------

func test_f7_loss_after_result_is_not_a_reconnect() -> void:
	var client := _client()
	client.in_battle = true
	client.link.connected(0.0)
	client.runner = ReplicaRunner.new()
	client.runner.result = {"winner": 1}
	client.banner = Label.new()
	client.add_child(client.runner)
	client.add_child(client.banner)
	client._on_lost()
	client._process(0.0)
	check(client.link.state != "lost", "no reconnecting over a finished battle (%s)" % client.link.state)
	check(not client.banner.text.contains("Reconnecting"), "no countdown shown")
	_gone(client)
	_cleanup_config()


func test_f7_rejoin_after_the_end_gets_the_result() -> void:
	var h := _host()
	var r := _runner()
	h.runner = r
	r.concede(1, "side two disconnected")
	h.session.finish()
	h._on_peer_connected(60)
	var cn := NetProtocol.new_nonce()
	h.handle(60, NetProtocol.hello(true, cn))
	var ch: Dictionary = _sent[-1].msg
	h.handle(60, {"t": "prove", "proof": NetProtocol.join_proof(h.token, cn, ch.nonce)})
	check("welcome" in _sent_types(60) and "result" in _sent_types(60), "welcomed and given the result: %s" % str(_sent_types(60)))
	h.joiner_id = 0
	h.runner = null
	r.free()
	_gone(h)


# --- 8. build identity -------------------------------------------------

func test_f8_version_and_build_hash() -> void:
	check(NetProtocol.game_version().ends_with("/" + str(ProjectSettings.get_setting("application/config/version"))), "project version in the game version: %s" % NetProtocol.game_version())
	var dir := "user://code_hash_test"
	DirAccess.make_dir_recursive_absolute(dir.path_join("sub"))
	var f := FileAccess.open(dir.path_join("sub/rules.gd"), FileAccess.WRITE)
	f.store_string("const SPEED := 1")
	f.close()
	var folders: Array[String] = [dir]
	var h1 := NetProtocol.code_hash(folders)
	f = FileAccess.open(dir.path_join("sub/rules.gd"), FileAccess.WRITE)
	f.store_string("const SPEED := 2")
	f.close()
	check(NetProtocol.code_hash(folders) != h1, "a changed script changes the build hash")
	DirAccess.remove_absolute(dir.path_join("sub/rules.gd"))
	DirAccess.remove_absolute(dir.path_join("sub"))
	DirAccess.remove_absolute(dir)


# --- 9. snapshots on their own channel, countdown throttled ------------

func test_f9_state_unreliable_and_session_throttled() -> void:
	var h := _host()
	var r := _runner()
	h.runner = r
	h.joiner_id = 70
	h._process(0.2)
	var states := _sent.filter(func(s: Dictionary) -> bool: return s.msg.t == "state")
	check(not states.is_empty() and states[-1].unreliable, "snapshots go unreliable on the state channel")
	h._on_peer_disconnected(70)
	_sent.clear()
	for i in 10:
		_t[0] += 0.016
		h._process(0.016)
	var sessions := _sent.filter(func(s: Dictionary) -> bool: return s.msg.t == "session")
	check(sessions.size() <= 1, "countdown sent at most 4 a second, got %d in 0.16 s" % sessions.size())
	h.runner = null
	r.free()
	_gone(h)


# --- 10. the token stays out of status files ---------------------------

func test_f10_status_never_holds_the_token() -> void:
	var h := _host()
	var c := _client(NetProtocol.new_token())
	check(not h.status().has("token") and not str(h.status()).contains(h.token), "host status")
	check(not c.status().has("token") and not str(c.status()).contains(c.token), "joiner status")
	check(not LanLobby.read_options(PackedStringArray(["--lan-token=" + c.token])).has("token"),
		"no command line option for the token")
	_gone(h)
	_gone(c)
	_cleanup_config()


# --- 11. the saved port comes back with the address --------------------

func test_f11_saved_port_shown() -> void:
	var cfg := "user://review_fix_lobby.cfg"
	var cf := ConfigFile.new()
	cf.set_value("lan", "address", "127.0.0.1")
	cf.set_value("lan", "port", 25000)
	cf.set_value("lan", "token", "")
	cf.save(cfg)
	var lobby: Node = (load("res://scenes/lan_lobby.tscn") as PackedScene).instantiate()
	lobby.config_path = cfg
	_tree().root.add_child(lobby)
	check_eq(lobby._address_edit.text, "127.0.0.1:25000", "address field")
	_gone(lobby)
	DirAccess.remove_absolute(cfg)


# --- 13. discovery forgets hosts that went quiet -----------------------

func test_f13_discovery_expires_hosts() -> void:
	var d := LanDiscovery.new()
	for i in 8:
		check(d.seen("10.0.0.%d" % i, 24860, 0.0), "host %d listed" % i)
	check(not d.seen("10.0.0.99", 24860, 1.0), "list full")
	check_eq(d.expire(LanDiscovery.EXPIRE + 0.5).size(), 8, "quiet hosts dropped")
	check(d.seen("10.0.0.99", 24860, 6.0), "a ninth host shows once there is room")
	d.free()
