class_name LanHost
extends LanPeer
## The host: plays side one and runs the only battle. Takes one joiner (side
## two): checks its game version and data hash, gives it a session token,
## applies its orders (only for side two's living units), sends it the
## battle state STATE_RATE times a second and each step's events. If the
## joiner drops the battle pauses for NetSession.DROP_TIMEOUT seconds; a
## joiner back with the same token gets the full state and a three second
## countdown, otherwise side two concedes.

## A connected peer that has not said a valid hello by then is cut off.
const HELLO_TIMEOUT := 5.0
## A joiner sending more orders than this per second has the rest ignored.
const MAX_ORDERS_PER_SECOND := 20

var session: NetSession
var token := ""
var joiner_id := 0
var joiner_address := ""
var version := NetProtocol.game_version()
var data_hash := NetProtocol.data_hash()
## Start the battle as soon as a joiner is present (tests).
var autostart := false
var discovery: LanDiscovery

var _pending: Dictionary = {}  # peer id -> time connected
var _state_timer := 0.0
var _session_timer := 0.0
var _last_session := {}
var _remote_sink: BattleCommandSink
var _order_window := 0.0
var _orders_in_window := 0


func _init(drop_timeout: float = NetSession.DROP_TIMEOUT) -> void:
	side = 1
	session = NetSession.new(drop_timeout)
	seed_value = randi() % 1000000


## Listen on `listen_port`. Returns an error code (OK on success).
func host(listen_port: int) -> int:
	port = listen_port
	var enet := ENetMultiplayerPeer.new()
	# A few slots so a joiner coming back is not refused while its old
	# connection is still timing out; only one is ever let in.
	var err := enet.create_server(port, 4)
	if err != OK:
		lobby_text = "Could not listen on port %d (%s)" % [port, error_string(err)]
		return err
	mp().multiplayer_peer = enet
	mp().peer_connected.connect(_on_peer_connected)
	mp().peer_disconnected.connect(_on_peer_disconnected)
	discovery = LanDiscovery.new()
	discovery.name = "Discovery"
	add_child(discovery)
	discovery.announce(port)
	lobby_text = "Waiting for the other player"
	return OK


## This machine's LAN addresses (IPv4, not loopback or link-local).
static func lan_addresses() -> Array[String]:
	var out: Array[String] = []
	for a in IP.get_local_addresses():
		if a.contains(":") or a.begins_with("127.") or a.begins_with("169.254."):
			continue
		out.append(a)
	out.sort()
	return out


func can_start() -> bool:
	return session.can_start()


func start_battle() -> bool:
	if not session.start(now()):
		return false
	if discovery != null:
		discovery.stop()
	send({"t": "start", "seed": seed_value}, joiner_id)
	battle_ready.emit()
	return true


# --- connections --------------------------------------------------------

func _on_peer_connected(id: int) -> void:
	_pending[id] = now()


func _on_peer_disconnected(id: int) -> void:
	_pending.erase(id)
	if id != joiner_id:
		return
	joiner_id = 0
	joiner_address = ""
	if session.state == "lobby":
		token = ""
		lobby_text = "The other player left. Waiting for the other player"
		session.joiner_present = false
		lobby_changed.emit()
		return
	session.joiner_left(now())


func _kick(id: int, reason: String) -> void:
	send({"t": "reject", "reason": reason}, id)
	var enet := mp().multiplayer_peer as ENetMultiplayerPeer
	if enet != null and enet.get_peer(id) != null:
		enet.get_peer(id).peer_disconnect_later()
	_pending.erase(id)


func handle(id: int, msg: Dictionary) -> void:
	if id == joiner_id:
		_from_joiner(msg)
	elif _pending.has(id) and msg.t == "hello":
		_hello(id, msg)
	# Anything else from anyone else is ignored.


func _hello(id: int, msg: Dictionary) -> void:
	var err := NetProtocol.hello_error(msg, version, data_hash)
	if err != "":
		_kick(id, err)
		return
	var their_token: String = msg.get("token", "")
	if session.state == "over":
		_kick(id, "the battle is over")
		return
	if session.state == "lobby":
		if joiner_id != 0:
			_kick(id, "the game is full")
			return
		token = NetProtocol.new_token()
	elif their_token == "" or their_token != token:
		_kick(id, "a battle is in progress")
		return
	elif joiner_id != 0:
		# Same player again while its old connection has not timed out yet.
		var old := joiner_id
		joiner_id = 0
		var enet := mp().multiplayer_peer as ENetMultiplayerPeer
		if enet != null and enet.get_peer(old) != null:
			enet.get_peer(old).peer_disconnect_now()
		session.joiner_left(now())
	_pending.erase(id)
	joiner_id = id
	set_peer_timeout(id)
	var enet_peer := (mp().multiplayer_peer as ENetMultiplayerPeer).get_peer(id)
	joiner_address = enet_peer.get_remote_address() if enet_peer != null else ""
	var started := session.state != "lobby"
	send({"t": "welcome", "token": token, "side": 2, "seed": seed_value, "started": started}, id)
	session.joiner_joined(now())
	if started:
		_send_state()
		_send_session(true)
	else:
		lobby_text = "Player joined from %s" % joiner_address
		lobby_changed.emit()
		if autostart:
			start_battle.call_deferred()


func _from_joiner(msg: Dictionary) -> void:
	match msg.t:
		"order":
			if runner == null or _remote_sink == null:
				return
			var t := now()
			if t - _order_window >= 1.0:
				_order_window = t
				_orders_in_window = 0
			_orders_in_window += 1
			if _orders_in_window > MAX_ORDERS_PER_SECOND:
				return
			var order := NetProtocol.validate_order(msg, runner.battle, 2)
			if not order.is_empty():
				NetProtocol.apply_order(order, _remote_sink)
		"pause":
			if session.pause(2, now()):
				_send_session(true)
		"resume":
			if session.resume(2, now()):
				_send_session(true)
		"bye":
			# The joiner quit on purpose: same as a drop, it may still come back.
			var enet := mp().multiplayer_peer as ENetMultiplayerPeer
			if enet != null and enet.get_peer(joiner_id) != null:
				enet.get_peer(joiner_id).peer_disconnect_later()


# --- battle -------------------------------------------------------------

func make_sink(r: BattleRunner) -> CommandSink:
	_remote_sink = BattleCommandSink.new(r, 2)
	return BattleCommandSink.new(r, 1)


func attach(battle_scene: Node) -> void:
	super.attach(battle_scene)
	runner.running = session.sim_running()
	runner.stepped.connect(_on_stepped)
	runner.finished.connect(_on_finished)
	_send_state()


func _on_stepped(events: Array[Dictionary]) -> void:
	if joiner_id == 0:
		return
	var msg := NetProtocol.encode_events(runner.battle, events)
	if not (msg.events as Array).is_empty() or not (msg.shots as PackedFloat64Array).is_empty():
		send(msg, joiner_id)


func _on_finished(result: Dictionary) -> void:
	session.finish()
	_send_state()
	send(NetProtocol.encode_result(result), joiner_id)
	_send_session(true)


func _send_state() -> void:
	if joiner_id != 0 and runner != null and runner.battle != null:
		send(NetProtocol.encode_state(runner.battle), joiner_id)


func _send_session(force: bool = false) -> void:
	var s := session.status(now())
	var key := {"state": s.state, "by": s.by}
	if not force and key == _last_session and s.state not in ["countdown", "dropped"]:
		return
	_last_session = key
	_show_status(s)
	send(NetProtocol.encode_session(s), joiner_id)


func _show_status(s: Dictionary) -> void:
	show_banner(banner_text(s, side))


## The banner for session status `s` as seen by `viewer_side`.
static func banner_text(s: Dictionary, viewer_side: int) -> String:
	var left := ceili(float(s.left))
	match String(s.state):
		"paused":
			var who := "you" if int(s.by) == viewer_side else LanPeer.side_word(int(s.by))
			return "PAUSED by %s\nP: resume" % who
		"countdown":
			return "Resuming in %d" % maxi(1, left)
		"dropped":
			if viewer_side == 2:
				return "Reconnecting to the host"
			return "Side two lost its connection\nWaiting %d s for it to come back, then side two concedes" % left
	return ""


func _process(delta: float) -> void:
	super._process(delta)
	var t := now()
	var outcome := session.tick(t)
	if outcome == "concede" and runner != null:
		runner.concede(1, "side two disconnected")
	for id in _pending.keys():
		if t - float(_pending[id]) > HELLO_TIMEOUT:
			_kick(id, "no hello")
	if runner == null:
		return
	runner.running = session.sim_running()
	_state_timer -= delta
	if _state_timer <= 0.0:
		_state_timer = 1.0 / NetProtocol.STATE_RATE
		_send_state()
	_session_timer -= delta
	var periodic := _session_timer <= 0.0
	if periodic:
		_session_timer = 0.25
	_send_session(outcome != "" or periodic and session.state in ["countdown", "dropped"])


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or runner == null:
		return
	if k.keycode == KEY_P:
		if session.state == "paused":
			session.resume(side, now())
		else:
			session.pause(side, now())
		_send_session(true)
		get_viewport().set_input_as_handled()


func leave() -> void:
	send({"t": "bye"}, joiner_id)
	var enet := mp().multiplayer_peer as ENetMultiplayerPeer
	if enet != null and joiner_id != 0 and enet.get_peer(joiner_id) != null:
		enet.get_peer(joiner_id).peer_disconnect_later()
		# Give ENet a moment to send the goodbye.
		var host_conn := enet.host
		if host_conn != null:
			for i in 5:
				host_conn.flush()
				OS.delay_msec(10)
	close_peer()


func status() -> Dictionary:
	return {"role": "host", "session": session.state, "by": session.by, "joiner": joiner_id != 0,
		"token": token, "left": session.seconds_left(now())}
