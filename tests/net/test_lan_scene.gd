extends TestCase
## The battle scene with a LAN connection attached (no sockets opened): the
## joiner gets a battle that only follows received state, the host takes the
## joiner's orders for side two only.

const SCENE := "res://scenes/battle.tscn"


func _battle_with(lan: LanPeer) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	scene.autostart = false
	scene.lan = lan
	tree.root.add_child(scene)
	scene.add_child(lan)
	scene.start()
	return scene


func _free(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.get_parent().remove_child(node)
		node.free()


func test_joiner_scene_follows_host_state() -> void:
	var client := LanClient.new()
	client.seed_value = 7
	var scene := _battle_with(client)
	check(scene.runner is ReplicaRunner, "joiner runs no battle of its own")
	check(scene.sink is NetCommandSink, "joiner orders go to the host")
	check_eq(scene.player_side, 2, "joiner plays side two")
	check_eq(scene.displays.size(), 8, "eight units drawn")
	check(client.banner != null and not client.banner.visible, "banner hidden")
	# A host battle on the same terrain, moved on a little.
	var host := BattleRunner.new()
	host.setup(7, [1, 2], TerrainGround.new())
	host.running = false
	host.advance(3.0)
	var sent: Array = []
	scene.sink.send = func(m: Dictionary) -> void: sent.append(m)
	client._conn_welcomed = true
	client.handle(1, NetProtocol.unpack(NetProtocol.pack(NetProtocol.encode_state(host.battle))))
	var t0: float = scene.runner.battle.time()
	for i in 10:
		scene._process(0.02)
	check_eq(t0, host.battle.time(), "joiner clock is the host's")
	check_eq(scene.runner.battle.time(), t0, "joiner clock does not run on its own")
	var u: SimUnit = scene.runner.battle.units[5]
	check(u.position.distance_to(host.battle.units[5].position) < 1e-6, "unit where the host has it")
	scene.sink.move([5, 0], Vector3(1, 0, 2))
	check_eq(sent.size(), 1, "order sent")
	check_eq(sent[0].kind, "move", "move order")
	client.link.connected(0.0)
	client.handle(1, {"t": "session", "state": "paused", "by": 1, "left": 0.0})
	check(client.banner.visible and client.banner.text.contains("side one"), "pause shown with who")
	client.handle(1, {"t": "session", "state": "running", "by": 0, "left": 0.0})
	check(not client.banner.visible, "banner gone when running")
	host.free()
	_free(scene)


func test_host_scene_takes_only_side_two_orders_from_joiner() -> void:
	var h := LanHost.new()
	h.seed_value = 7
	var scene := _battle_with(h)
	check_eq(scene.player_side, 1, "host plays side one")
	check(not (scene.runner is ReplicaRunner), "host runs the battle")
	check(not scene.runner.running, "battle waits for the session to start")
	h.joiner_id = 77
	h._from_joiner({"t": "pause"})
	check_eq(h.session.state, "lobby", "no pause before the battle starts")
	h.session.joiner_joined(0.0)
	h.session.start(0.0)
	h._sync_runner()
	h._from_joiner(NetProtocol.order_move([4, 0], Vector3(10, 0, 10)))
	check_eq(scene.runner.battle.units[4].move_order, SimUnit.Move.GOTO, "joiner's own unit moves")
	check(scene.runner.battle.units[0].move_order == SimUnit.Move.NONE and not scene.runner.battle.units[0].has_target(), "host's unit untouched")
	h._from_joiner({"t": "pause"})
	check_eq([h.session.state, h.session.by], ["paused", 2], "joiner paused")
	h.joiner_id = 0
	_free(scene)


func test_lobby_options() -> void:
	var o := LanLobby.read_options(PackedStringArray(["--lan-host", "--lan-port=99999", "--lan-drop-timeout=5",
		"--lan-join=10.0.0.2", "--lan-port=x", "--other"]))
	check(o.has("host"), "host")
	check_eq(o.port, 65535, "port clamped")
	check_eq(o.drop_timeout, 5.0, "timeout")
	check_eq(o.join, "10.0.0.2", "join")
	check_eq(LanLobby.read_options(PackedStringArray()), {}, "none")
