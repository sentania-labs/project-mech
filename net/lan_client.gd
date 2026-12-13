class_name LanClient
extends LanPeer
## The joiner: plays side two. Never runs the battle; sends its orders to the
## host and draws the state the host sends (through a ReplicaRunner). If the
## host goes quiet it keeps trying to reconnect with its session token for
## HostLink.RECONNECT_WINDOW seconds.

const RETRY_PERIOD := 2.0
const DEFAULT_CONFIG := "user://lan.cfg"

var address := ""
var token := ""
var link := HostLink.new()
var welcomed := false
var in_battle := false
## Where the last address and the session token are remembered.
var config_path := DEFAULT_CONFIG
## Tests: "unit:x:z" (move) or "attack:unit:target" (unit -1 = all of ours),
## sent as an order once the first state arrives.
var test_move := ""

var _pending_state: Dictionary = {}
var _retry_timer := 0.0
var _session: Dictionary = {}


func _init() -> void:
	side = 2


func _ready() -> void:
	var m := mp()
	m.connected_to_server.connect(_on_connected)
	m.connection_failed.connect(_on_failed)
	m.server_disconnected.connect(_on_lost)


## Connect to `host_address`:`host_port`. `session_token` is "" for a new
## player, or the token from an earlier join to take that seat back.
func join(host_address: String, host_port: int, session_token: String = "") -> int:
	address = host_address
	port = host_port
	token = session_token if NetProtocol.is_token(session_token) else ""
	save_config()
	lobby_text = "Connecting to %s:%d" % [address, port]
	return _connect()


func _connect() -> int:
	close_peer()
	var enet := ENetMultiplayerPeer.new()
	var err := enet.create_client(address, port)
	if err != OK:
		lobby_text = "Could not connect (%s)" % error_string(err)
		lobby_changed.emit()
		return err
	mp().multiplayer_peer = enet
	return OK


func _on_connected() -> void:
	set_peer_timeout(1)
	send(NetProtocol.hello(token), 1)


func _on_failed() -> void:
	close_peer()
	if not link.reconnecting():
		lobby_text = "Could not reach %s:%d" % [address, port]
		lobby_changed.emit()


func _on_lost() -> void:
	close_peer()
	if in_battle and link.state == "connected":
		link.lost(now())
		_retry_timer = RETRY_PERIOD
	elif not in_battle:
		welcomed = false
		lobby_text = "Disconnected from the host"
		lobby_changed.emit()


func handle(id: int, msg: Dictionary) -> void:
	if id != 1:
		return
	match msg.t:
		"welcome":
			_welcome(msg)
		"reject":
			var why := NetProtocol.clean_text(msg.get("reason"))
			close_peer()
			if in_battle:
				link.refused(why)
				forget_token()
			else:
				lobby_text = "The host refused: %s" % why
				lobby_changed.emit()
		"start":
			if welcomed and not in_battle:
				var s: Variant = msg.get("seed")
				if s is int and s >= 0 and s < 1000000:
					seed_value = s
				_enter_battle()
		"state":
			if runner is ReplicaRunner:
				if (runner as ReplicaRunner).apply_state(msg):
					_maybe_test_move()
			else:
				_pending_state = msg
		"events":
			if runner is ReplicaRunner:
				(runner as ReplicaRunner).apply_events(msg)
		"result":
			if runner is ReplicaRunner and (runner as ReplicaRunner).apply_result(msg):
				forget_token()
		"session":
			var s := NetProtocol.decode_session(msg)
			if not s.is_empty():
				_session = s
				if link.state == "connected":
					show_banner(LanHost.banner_text(s, side))
		"bye":
			close_peer()
			link.host_closed()
			forget_token()
			if not in_battle:
				lobby_text = "The host closed the game"
				lobby_changed.emit()


func _welcome(msg: Dictionary) -> void:
	var t: Variant = msg.get("token")
	var s: Variant = msg.get("seed")
	var started: Variant = msg.get("started")
	if not NetProtocol.is_token(t) or msg.get("side") != 2 or not s is int or s < 0 or s >= 1000000 \
			or not started is bool:
		close_peer()
		lobby_text = "The host sent a bad welcome"
		lobby_changed.emit()
		return
	if in_battle and s != seed_value:
		# A different battle on the same address: ours is gone.
		close_peer()
		link.refused("a different battle")
		return
	token = t
	seed_value = s
	welcomed = true
	save_config()
	link.connected(now())
	if started:
		show_banner("")
		_enter_battle()
	else:
		lobby_text = "Connected. Waiting for the host to start"
		lobby_changed.emit()


func _enter_battle() -> void:
	if in_battle:
		return
	in_battle = true
	battle_ready.emit()


func _maybe_test_move() -> void:
	if test_move == "":
		return
	var parts := test_move.split(":")
	test_move = ""
	if parts.size() == 3 and parts[0] == "attack" and parts[1].is_valid_int() and parts[2].is_valid_int():
		var ids: Array = []
		for u in runner.battle.units:
			if u.side == side:
				ids.append(u.id)
		send_order(NetProtocol.order_attack(ids if int(parts[1]) < 0 else [int(parts[1])], int(parts[2])))
	elif parts.size() == 3 and parts[0].is_valid_int() and parts[1].is_valid_float() and parts[2].is_valid_float():
		send_order(NetProtocol.order_move([int(parts[0])], Vector3(float(parts[1]), 0.0, float(parts[2]))))


func send_order(msg: Dictionary) -> void:
	send(msg, 1)


# --- battle -------------------------------------------------------------

func make_runner() -> BattleRunner:
	return ReplicaRunner.new()


func make_sink(_r: BattleRunner) -> CommandSink:
	return NetCommandSink.new(send_order)


func attach(battle_scene: Node) -> void:
	super.attach(battle_scene)
	if not _pending_state.is_empty():
		if (runner as ReplicaRunner).apply_state(_pending_state):
			_maybe_test_move()
		_pending_state = {}


func _process(delta: float) -> void:
	super._process(delta)
	if not in_battle:
		return
	var t := now()
	link.tick(t)
	match link.state:
		"lost":
			show_banner("Connection to the host lost\nReconnecting... %d s" % ceili(link.seconds_left(t)))
			_retry_timer -= delta
			if _retry_timer <= 0.0:
				_retry_timer = RETRY_PERIOD
				var m := mp()
				if m.multiplayer_peer == null or m.multiplayer_peer.get_connection_status() \
						== MultiplayerPeer.CONNECTION_DISCONNECTED:
					_connect()
		"gone":
			close_peer()
			if runner != null and runner.is_finished():
				show_banner("")
			else:
				show_banner(gone_text(link.reason))


static func gone_text(reason: String) -> String:
	match reason:
		"closed":
			return "The host closed the game. The battle is gone.\nEsc: leave"
		"timeout":
			return "Connection to the host lost. The battle is over with no result.\nEsc: leave"
	return "The host turned us away (%s). The battle is over with no result.\nEsc: leave" % reason


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or runner == null or link.state != "connected":
		return
	if k.keycode == KEY_P:
		send({"t": "resume" if _session.get("state") == "paused" else "pause"}, 1)
		get_viewport().set_input_as_handled()


func leave() -> void:
	send({"t": "bye"}, 1)
	var enet := mp().multiplayer_peer as ENetMultiplayerPeer
	if enet != null and enet.host != null:
		for i in 5:
			enet.host.flush()
			OS.delay_msec(10)
	close_peer()


# --- remembered settings ------------------------------------------------

## {address, port, token}: the last host joined, and the token if a battle
## with it was still going.
static func load_config(path: String = DEFAULT_CONFIG) -> Dictionary:
	var cf := ConfigFile.new()
	var out := {"address": "", "port": NetProtocol.DEFAULT_PORT, "token": ""}
	if cf.load(path) != OK:
		return out
	var a: Variant = cf.get_value("lan", "address", "")
	var p: Variant = cf.get_value("lan", "port", NetProtocol.DEFAULT_PORT)
	var t: Variant = cf.get_value("lan", "token", "")
	out.address = NetProtocol.clean_text(a)
	out.port = p if p is int and p > 0 and p < 65536 else NetProtocol.DEFAULT_PORT
	out.token = t if NetProtocol.is_token(t) else ""
	return out


func save_config() -> void:
	var cf := ConfigFile.new()
	cf.set_value("lan", "address", address)
	cf.set_value("lan", "port", port)
	cf.set_value("lan", "token", token)
	cf.save(config_path)


func forget_token() -> void:
	token = ""
	save_config()


func status() -> Dictionary:
	var s := {"role": "join", "link": link.state, "reason": link.reason, "token": token,
		"in_battle": in_battle, "session": _session.get("state", "")}
	if runner is ReplicaRunner:
		s["have_state"] = (runner as ReplicaRunner).has_state
		s["rejected"] = (runner as ReplicaRunner).rejected
	return s
