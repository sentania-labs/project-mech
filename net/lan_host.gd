class_name LanHost
extends LanPeer
## The host: plays side one and runs the only battle. Takes one joiner (side
## two): checks its game version, build and data, gives it a session token,
## applies its orders (only for side two's living units, only while the
## battle runs), sends it the battle state STATE_RATE times a second and
## each step's events. If the joiner drops the battle pauses for
## NetSession.DROP_TIMEOUT seconds; a joiner that proves it holds the token
## (see NetProtocol) gets the full state and a three second countdown,
## otherwise side two concedes.
##
## Untrusted peers: a peer is listened to only while it is pending (said
## nothing valid yet: small packets, a few of them, HELLO_TIMEOUT seconds)
## or seated. Everything else is dropped unread. While the seat is taken no
## new connections are accepted at all.

const HELLO_TIMEOUT := 2.0
## ENet peer slots. Pending peers beyond MAX_PENDING push out the oldest.
const MAX_PEERS := 8
const MAX_PENDING := 3
## A pending peer sending more packets than this is cut off.
const MAX_PENDING_PACKETS := 4
## Packets per second the seated joiner may send; more are dropped unread,
## and far more (KICK_FACTOR times) cut it off.
const JOINER_PACKETS_PER_SECOND := 60
const KICK_FACTOR := 3
## Malformed packets per second from the joiner before it is cut off.
const MAX_BAD_PER_SECOND := 10
const MAX_ORDERS_PER_SECOND := 20

var session: NetSession
var token := ""
var joiner_id := 0
var joiner_address := ""
var version := NetProtocol.game_version()
var data_hash := NetProtocol.data_hash()
var code_hash := NetProtocol.code_hash()
## Start the battle as soon as a joiner is present (tests).
var autostart := false
var discovery: LanDiscovery

## peer id -> {at, packets, cnonce, hnonce}
var _pending: Dictionary = {}
var _state_timer := 0.0
var _session_timer := 0.0
var _last_session := {}
var _remote_sink: BattleCommandSink
var _window_start := 0.0
var _packets_in_window := 0
var _bad_in_window := 0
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
	# connection is still timing out; only one is ever let in. Two channels:
	# ENet refuses traffic on any other.
	var err := enet.create_server(port, MAX_PEERS, CHANNELS)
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
	_sync_runner()
	battle_ready.emit()
	return true


# --- connections --------------------------------------------------------

func _on_peer_connected(id: int) -> void:
	# Too many half-open peers: the oldest makes room.
	while _pending.size() >= MAX_PENDING:
		var oldest := -1
		for p in _pending:
			if oldest == -1 or float(_pending[p].at) < float(_pending[oldest].at):
				oldest = p
		_drop_now(oldest)
	_pending[id] = {"at": now(), "packets": 0, "cnonce": "", "hnonce": ""}


func _on_peer_disconnected(id: int) -> void:
	_pending.erase(id)
	if id != joiner_id:
		return
	joiner_id = 0
	joiner_address = ""
	_update_refuse()
	if session.state == "lobby":
		token = ""
		lobby_text = "The other player left. Waiting for the other player"
		session.joiner_present = false
		lobby_changed.emit()
		return
	session.joiner_left(now())
	_sync_runner()
	_send_session(true)


## Turn `id` away with a reason it can show, then disconnect it.
func _kick(id: int, reason: String) -> void:
	send({"t": "reject", "reason": reason}, id)
	var enet := mp().multiplayer_peer as ENetMultiplayerPeer
	if enet != null and enet.get_peer(id) != null:
		enet.get_peer(id).peer_disconnect_later()
	_pending.erase(id)


## Cut `id` off at once, without a word.
func _drop_now(id: int) -> void:
	_pending.erase(id)
	var enet := mp().multiplayer_peer as ENetMultiplayerPeer
	if enet != null and enet.get_peer(id) != null:
		enet.get_peer(id).peer_disconnect_now()
	if id == joiner_id:
		_on_peer_disconnected(id)


## While the seat is taken nobody new may connect.
func _update_refuse() -> void:
	if mp() != null and mp().multiplayer_peer is ENetMultiplayerPeer:
		mp().refuse_new_connections = joiner_id != 0


func limit(id: int) -> int:
	if id == joiner_id and id != 0:
		var t := now()
		if t - _window_start >= 1.0:
			_window_start = t
			_packets_in_window = 0
			_bad_in_window = 0
			_orders_in_window = 0
		_packets_in_window += 1
		if _packets_in_window > JOINER_PACKETS_PER_SECOND * KICK_FACTOR:
			_drop_now(id)
			return 0
		if _packets_in_window > JOINER_PACKETS_PER_SECOND:
			return 0
		return NetProtocol.MAX_JOINER_PACKET
	if _pending.has(id):
		_pending[id].packets += 1
		if int(_pending[id].packets) > MAX_PENDING_PACKETS:
			_drop_now(id)
			return 0
		return NetProtocol.MAX_HELLO_PACKET
	return 0


func bad_packet(id: int, oversized: bool) -> void:
	if _pending.has(id) or oversized:
		_drop_now(id)
	elif id == joiner_id:
		_bad_in_window += 1
		if _bad_in_window > MAX_BAD_PER_SECOND:
			_drop_now(id)


func handle(id: int, msg: Dictionary) -> void:
	if id == joiner_id and id != 0:
		_from_joiner(msg)
	elif _pending.has(id):
		match msg.t:
			"hello":
				_hello(id, msg)
			"prove":
				_prove(id, msg)
			_:
				_drop_now(id)


func _hello(id: int, msg: Dictionary) -> void:
	var err := NetProtocol.hello_error(msg, version, data_hash, code_hash)
	if err != "":
		_kick(id, err)
		return
	var p: Dictionary = _pending[id]
	if p.cnonce != "":
		_drop_now(id)  # one hello per connection
		return
	if msg.rejoin:
		if token == "":
			_kick(id, "no battle to rejoin")
			return
		# Prove we hold the token, without sending it; ask for its proof.
		p.cnonce = msg.nonce
		p.hnonce = NetProtocol.new_nonce()
		send({"t": "challenge", "nonce": p.hnonce, "proof": NetProtocol.host_proof(token, p.cnonce, p.hnonce)}, id)
		return
	if session.state == "over":
		_kick(id, "the battle is over")
		return
	if session.state != "lobby":
		_kick(id, "a battle is in progress")
		return
	if joiner_id != 0:
		_kick(id, "the game is full")
		return
	token = NetProtocol.new_token()
	_seat(id)
	send({"t": "welcome", "token": token, "side": 2, "seed": seed_value, "started": false}, id)
	session.joiner_joined(now())
	lobby_text = "Player joined from %s" % joiner_address
	lobby_changed.emit()
	if autostart:
		start_battle.call_deferred()


func _prove(id: int, msg: Dictionary) -> void:
	var p: Dictionary = _pending[id]
	if p.hnonce == "" or token == "" \
			or not NetProtocol.proof_matches(msg.get("proof"), NetProtocol.join_proof(token, p.cnonce, p.hnonce)):
		_kick(id, "the token did not match")
		return
	if joiner_id != 0:
		# The seat is held by a live connection: a copied token does not
		# take it over. The real player gets back in once the old
		# connection has timed out.
		_kick(id, "the seat is taken")
		return
	# A deadline that passed before this frame's tick still counts.
	_tick_session()
	_seat(id)
	var started := session.state != "lobby"
	send({"t": "welcome", "side": 2, "seed": seed_value, "started": started}, id)
	if session.state == "over":
		# Came back after the end: give it the final state and the result.
		_send_state(true)
		if runner != null and runner.is_finished():
			send(NetProtocol.encode_result(runner.result), id)
		_send_session(true)
		return
	session.joiner_joined(now())
	_sync_runner()
	if started:
		_send_state(true)
		_send_session(true)
	else:
		lobby_text = "Player joined from %s" % joiner_address
		lobby_changed.emit()


func _seat(id: int) -> void:
	_pending.erase(id)
	joiner_id = id
	_window_start = now()
	_packets_in_window = 0
	_bad_in_window = 0
	_orders_in_window = 0
	set_peer_timeout(id)
	var enet := mp().multiplayer_peer as ENetMultiplayerPeer
	var enet_peer := enet.get_peer(id) if enet != null else null
	joiner_address = enet_peer.get_remote_address() if enet_peer != null else ""
	_update_refuse()


func _from_joiner(msg: Dictionary) -> void:
	match msg.t:
		"order":
			# Orders count only while the battle is running.
			if not orders_open() or _remote_sink == null:
				return
			_orders_in_window += 1
			if _orders_in_window > MAX_ORDERS_PER_SECOND:
				return
			var order := NetProtocol.validate_order(msg, runner.battle, 2)
			if not order.is_empty():
				NetProtocol.apply_order(order, _remote_sink)
		"pause":
			if session.pause(2, now()):
				_sync_runner()
				_send_session(true)
		"resume":
			if session.resume(2, now()):
				_sync_runner()
				_send_session(true)
		"bye":
			# The joiner quit on purpose: same as a drop, it may still come back.
			var enet := mp().multiplayer_peer as ENetMultiplayerPeer
			if enet != null and enet.get_peer(joiner_id) != null:
				enet.get_peer(joiner_id).peer_disconnect_later()


# --- battle -------------------------------------------------------------

## True while orders may change the battle: running, not paused, not in a
## countdown, not over.
func orders_open() -> bool:
	return runner != null and session.sim_running() and not runner.is_finished()


func make_sink(r: BattleRunner) -> CommandSink:
	_remote_sink = BattleCommandSink.new(r, 2)
	return GatedCommandSink.new(BattleCommandSink.new(r, 1), orders_open)


func attach(battle_scene: Node) -> void:
	super.attach(battle_scene)
	_sync_runner()
	runner.stepped.connect(_on_stepped)
	runner.finished.connect(_on_finished)
	_send_state(true)


## The battle steps exactly while the session is running. Called at every
## session change, so no step slips through before the next frame.
func _sync_runner() -> void:
	if runner != null:
		runner.running = session.sim_running() and not runner.is_finished()


func _tick_session() -> String:
	var outcome := session.tick(now())
	if outcome == "concede" and runner != null:
		runner.concede(1, "side two disconnected")
	_sync_runner()
	if outcome != "":
		_send_session(true)
	return outcome


func _on_stepped(events: Array[Dictionary]) -> void:
	if joiner_id == 0:
		return
	var msg := NetProtocol.encode_events(runner.battle, events)
	if not (msg.events as Array).is_empty() or not (msg.shots as PackedFloat64Array).is_empty():
		send(msg, joiner_id)


func _on_finished(result: Dictionary) -> void:
	session.finish()
	_sync_runner()
	_send_state(true)
	send(NetProtocol.encode_result(result), joiner_id)
	_send_session(true)


## Full state to the joiner: unreliable on the state channel normally,
## reliable (in order with control packets) after a welcome or at the end.
func _send_state(reliable: bool = false) -> void:
	if joiner_id != 0 and runner != null and runner.battle != null:
		send(NetProtocol.encode_state(runner.battle), joiner_id, not reliable)


## Session status to the joiner and the banner: when it changes, or when
## `force` (the 4 per second countdown updates, a fresh joiner).
func _send_session(force: bool = false) -> void:
	var s := session.status(now())
	var key := {"state": s.state, "by": s.by}
	if not force and key == _last_session:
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
	var outcome := _tick_session()
	for id in _pending.keys():
		if t - float(_pending[id].at) > HELLO_TIMEOUT:
			_drop_now(id)
	if runner == null:
		return
	_state_timer -= delta
	if _state_timer <= 0.0:
		_state_timer = 1.0 / NetProtocol.STATE_RATE
		_send_state()
	_session_timer -= delta
	if _session_timer <= 0.0:
		_session_timer = 0.25
		if outcome == "" and session.state in ["countdown", "dropped"]:
			_send_session(true)
	_send_session()


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or runner == null:
		return
	if k.keycode == KEY_P:
		toggle_pause()
		get_viewport().set_input_as_handled()


func toggle_pause() -> void:
	if session.state == "paused":
		session.resume(side, now())
	else:
		session.pause(side, now())
	_sync_runner()
	_send_session(true)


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


## Status for tests. Never the token itself.
func status() -> Dictionary:
	return {"role": "host", "session": session.state, "by": session.by, "joiner": joiner_id != 0,
		"has_token": token != "", "left": session.seconds_left(now())}
