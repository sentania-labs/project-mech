class_name LanClient
extends LanPeer
## The joiner: plays side two. Never runs the battle; sends its orders to the
## host and draws the state the host sends (through a ReplicaRunner). If the
## host goes quiet it keeps trying to reconnect for HostLink.RECONNECT_WINDOW
## seconds, proving it holds the session token without sending it, and only
## after the host has proved the same (see NetProtocol).
##
## Every connection starts unwelcomed: until the host's one welcome on this
## connection, only a challenge, welcome or reject is read. A connection
## that gets no welcome within WELCOME_TIMEOUT is dropped (and retried while
## reconnecting).

const RETRY_PERIOD := 2.0
const WELCOME_TIMEOUT := 5.0
## Packets per second read from the host; more are dropped unread. The
## host sends about 30 events + 10 states + 4 session packets a second.
const HOST_PACKETS_PER_SECOND := 400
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
## This connection: when it was opened, our nonce, whether we answered a
## challenge and whether the host has welcomed us on it.
var _attempt_at := 0.0
var _cnonce := ""
var _answered := false
var _conn_welcomed := false
var _window_start := 0.0
var _packets_in_window := 0
var _lobby_gone_shown := false


func _init() -> void:
	side = 2


func _ready() -> void:
	var m := mp()
	m.connected_to_server.connect(_on_connected)
	m.connection_failed.connect(_on_failed)
	m.server_disconnected.connect(_on_lost)


## Connect to `host_address`:`host_port`. `session_token` is "" for a new
## player, or the token from an earlier join to take that seat back (it is
## then retried for the reconnect window, like a lost connection).
func join(host_address: String, host_port: int, session_token: String = "") -> int:
	address = host_address
	port = host_port
	token = session_token if NetProtocol.is_token(session_token) else ""
	save_config()
	link = HostLink.new(link.window)
	if token != "":
		link.rejoin(now())
		_retry_timer = RETRY_PERIOD
	lobby_text = "Connecting to %s:%d" % [address, port]
	return _connect()


func _connect() -> int:
	close_peer()
	_attempt_at = now()
	_cnonce = ""
	_answered = false
	_conn_welcomed = false
	var enet := ENetMultiplayerPeer.new()
	var err := enet.create_client(address, port, CHANNELS)
	if err != OK:
		lobby_text = "Could not connect (%s)" % error_string(err)
		lobby_changed.emit()
		return err
	mp().multiplayer_peer = enet
	return OK


func close_peer() -> void:
	super.close_peer()
	_conn_welcomed = false


func _on_connected() -> void:
	set_peer_timeout(1)
	_cnonce = NetProtocol.new_nonce()
	send(NetProtocol.hello(token != "", _cnonce), 1)


func _on_failed() -> void:
	close_peer()
	if not link.reconnecting():
		lobby_text = "Could not reach %s:%d" % [address, port]
		lobby_changed.emit()


func _on_lost() -> void:
	var was_welcomed := _conn_welcomed
	close_peer()
	if runner != null and runner.is_finished():
		# The battle has its result: nothing to come back to.
		link.finished()
		forget_token()
	elif in_battle and link.state == "connected":
		link.lost(now())
		_retry_timer = RETRY_PERIOD
	elif link.reconnecting():
		pass  # this attempt failed; _process tries again
	elif not in_battle and was_welcomed:
		welcomed = false
		lobby_text = "Disconnected from the host"
		lobby_changed.emit()


func limit(id: int) -> int:
	if id != 1:
		return 0
	var t := now()
	if t - _window_start >= 1.0:
		_window_start = t
		_packets_in_window = 0
	_packets_in_window += 1
	if _packets_in_window > HOST_PACKETS_PER_SECOND:
		return 0
	return NetProtocol.MAX_PACKET


func handle(id: int, msg: Dictionary) -> void:
	if id != 1:
		return
	if not _conn_welcomed:
		match msg.t:
			"challenge":
				_challenge(msg)
			"welcome":
				_welcome(msg)
			"reject":
				_reject(msg)
		# Nothing else counts before the welcome on this connection.
		return
	match msg.t:
		"reject":
			_reject(msg)
		"start":
			if welcomed and not in_battle:
				var s: Variant = msg.get("seed")
				if s is int and s >= 0 and s < 1000000:
					seed_value = s
				_enter_battle()
				if runner is ReplicaRunner:
					# The battle starts in the session's clock: the visual
					# interpolation eases from the first state on.
					(runner as ReplicaRunner).session_open = true
		"state":
			if runner is ReplicaRunner:
				if (runner as ReplicaRunner).apply_state(msg):
					_maybe_test_move()
			elif _pending_state.is_empty() or int(msg.get("step", -1)) >= int(_pending_state.get("step", -1)):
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
				if runner is ReplicaRunner:
					# The joiner's visual clock is the session's.
					(runner as ReplicaRunner).session_open = String(s.get("state", "")) == "running"
				if link.state == "connected":
					show_banner(LanHost.banner_text(s, side))
		"bye":
			close_peer()
			link.host_closed()
			forget_token()
			if not in_battle:
				lobby_text = "The host closed the game"
				lobby_changed.emit()


## The host proves it holds our token; we answer with our proof.
func _challenge(msg: Dictionary) -> void:
	var hnonce: Variant = msg.get("nonce")
	if _answered or token == "" or _cnonce == "" or not NetProtocol.is_nonce(hnonce):
		return
	_answered = true
	if not NetProtocol.proof_matches(msg.get("proof"), NetProtocol.host_proof(token, _cnonce, hnonce)):
		# Not the host we were playing with (or it has restarted): our
		# battle is not there. Never send it anything about the token.
		close_peer()
		forget_token()
		_refused("that host is not running our battle")
		return
	send({"t": "prove", "proof": NetProtocol.join_proof(token, _cnonce, hnonce)}, 1)


func _reject(msg: Dictionary) -> void:
	var why := NetProtocol.clean_text(msg.get("reason"))
	close_peer()
	if why == "the seat is taken" and link.reconnecting():
		return  # our old connection has not timed out on the host yet: retry
	if not in_battle and why == "no battle to rejoin":
		# The battle our saved token was for is gone: join as a new player.
		forget_token()
		join(address, port, "")
		return
	if why == "the token did not match":
		forget_token()
	_refused(why)


func _refused(why: String) -> void:
	if in_battle or link.reconnecting():
		link.refused(why)
	if not in_battle:
		lobby_text = "The host refused: %s" % why
		lobby_changed.emit()


func _welcome(msg: Dictionary) -> void:
	var s: Variant = msg.get("seed")
	var started: Variant = msg.get("started")
	var side_v: Variant = msg.get("side")
	var t: Variant = msg.get("token")
	var rejoining := token != ""
	var ok: bool = side_v is int and side_v == 2 and s is int and s >= 0 and s < 1000000 and started is bool
	# A new player gets its token here; a player coming back keeps its own
	# and must have answered the host's challenge first.
	if rejoining:
		ok = ok and _answered and t == null
	else:
		ok = ok and NetProtocol.is_token(t)
	if not ok:
		close_peer()
		_refused("the host sent a bad welcome")
		return
	if in_battle and s != seed_value:
		close_peer()
		_refused("a different battle")
		return
	if not link.connected(now()):
		close_peer()  # too late: the reconnect window ran out
		return
	_conn_welcomed = true
	if not rejoining:
		token = t
	seed_value = s
	welcomed = true
	save_config()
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
	if _conn_welcomed:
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
	var t := now()
	# An attempt the host never welcomed is given up.
	if mp() != null and mp().multiplayer_peer != null and not _conn_welcomed \
			and t - _attempt_at > WELCOME_TIMEOUT:
		close_peer()
		if link.reconnecting():
			_retry_timer = 0.0
		else:
			lobby_text = "No answer from %s:%d" % [address, port]
			lobby_changed.emit()
	link.tick(t)
	match link.state:
		"lost":
			if in_battle:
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
			if in_battle:
				show_banner("" if link.reason == "finished" else gone_text(link.reason))
			elif not _lobby_gone_shown:
				_lobby_gone_shown = true
				if link.reason == "timeout":
					lobby_text = "Could not get back into the battle at %s:%d" % [address, port]
					lobby_changed.emit()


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
		toggle_pause()
		get_viewport().set_input_as_handled()


## P (and the battle scene's Space): ask the host to pause or resume.
func toggle_pause() -> void:
	send({"t": "resume" if _session.get("state") == "paused" else "pause"}, 1)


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


## What the address field shows for remembered settings `cfg`: the address,
## with ":port" when it is not the default.
static func address_text(cfg: Dictionary) -> String:
	var a := String(cfg.get("address", ""))
	var p := int(cfg.get("port", NetProtocol.DEFAULT_PORT))
	if a == "" or p == NetProtocol.DEFAULT_PORT:
		return a
	return "%s:%d" % [a, p]


func save_config() -> void:
	var cf := ConfigFile.new()
	cf.set_value("lan", "address", address)
	cf.set_value("lan", "port", port)
	cf.set_value("lan", "token", token)
	if cf.save(config_path) == OK:
		# The token is a seat key: readable by this user only, where the
		# system allows it.
		FileAccess.set_unix_permissions(ProjectSettings.globalize_path(config_path),
			FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)


func forget_token() -> void:
	token = ""
	save_config()


## Status for tests. Never the token itself.
func status() -> Dictionary:
	var s := {"role": "join", "link": link.state, "reason": link.reason, "has_token": token != "",
		"in_battle": in_battle, "session": _session.get("state", "")}
	if runner is ReplicaRunner:
		s["have_state"] = (runner as ReplicaRunner).has_state
		s["rejected"] = (runner as ReplicaRunner).rejected
	return s
