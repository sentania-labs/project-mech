class_name LanPeer
extends Node
## What the LAN host and joiner share: the ENet peer on the scene tree's
## multiplayer, sending and receiving packets, the battle scene hook, the
## pause / connection banner, and an optional status file for tests.
##
## The battle scene calls, in order: make_runner(), make_sink(runner),
## attach(scene). leave() says goodbye and closes the connection.

signal lobby_changed
## The battle is starting (or, for a rejoin, carrying on): load it.
signal battle_ready

## ENet gives up on a silent peer after about this long (ms), so a pulled
## cable or killed program is noticed within a few seconds.
const PEER_TIMEOUT_MIN_MS := 2000
const PEER_TIMEOUT_MAX_MS := 5000
const STATUS_PERIOD := 0.25
## ENet channels: 0 reliable and ordered (control, events, results), 1
## unreliable and ordered (state snapshots: a late one is simply replaced,
## and never holds up a pause or result behind a retransmission).
const CHANNELS := 2
const STATE_CHANNEL := 1

var side := 1
var seed_value := 7
var port := NetProtocol.DEFAULT_PORT
## Lobby status line for the lobby screen.
var lobby_text := ""
## Write a JSON status file here every STATUS_PERIOD (tests); "" for none.
var status_path := ""

var scene: Node = null
var runner: BattleRunner = null
var banner: Label = null
## Tests: a Callable returning the time in seconds, in place of the real clock.
var clock: Callable
## Tests: a Callable(msg, peer_id, unreliable) that takes every packet sent
## in place of the network.
var send_hook: Callable
var _status_timer := 0.0


func now() -> float:
	if clock.is_valid():
		return clock.call()
	return Time.get_ticks_msec() / 1000.0


func mp() -> SceneMultiplayer:
	return multiplayer as SceneMultiplayer


func _enter_tree() -> void:
	var m := mp()
	if m != null and not m.peer_packet.is_connected(_on_packet):
		m.peer_packet.connect(_on_packet)
		# Two players only: nothing is passed between joiners.
		m.server_relay = false


func _exit_tree() -> void:
	var m := mp()
	if m != null and m.peer_packet.is_connected(_on_packet):
		m.peer_packet.disconnect(_on_packet)


## Send `msg` to `peer_id`: reliable on channel 0, or `unreliable` on the
## state channel.
func send(msg: Dictionary, peer_id: int, unreliable: bool = false) -> void:
	if send_hook.is_valid():
		send_hook.call(msg, peer_id, unreliable)
		return
	var m := mp()
	if m == null or m.multiplayer_peer == null or peer_id == 0:
		return
	if m.multiplayer_peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	if peer_id not in m.get_peers():
		return
	var bytes := NetProtocol.pack(msg)
	if bytes.size() > NetProtocol.MAX_PACKET:
		push_warning("LAN: packet %s too big, not sent" % msg.get("t"))
		return
	if unreliable:
		m.send_bytes(bytes, peer_id, MultiplayerPeer.TRANSFER_MODE_UNRELIABLE_ORDERED, STATE_CHANNEL)
	else:
		m.send_bytes(bytes, peer_id, MultiplayerPeer.TRANSFER_MODE_RELIABLE)


func _on_packet(peer_id: int, bytes: PackedByteArray) -> void:
	receive(peer_id, bytes)


## One packet from the network. Who sent it and how big it is are checked
## before anything is decoded: limit() says how much this sender may send
## now (0: nothing, drop unread).
func receive(peer_id: int, bytes: PackedByteArray) -> void:
	var max_size := limit(peer_id)
	if max_size <= 0:
		return
	if bytes.size() > max_size:
		bad_packet(peer_id, true)
		return
	var msg := NetProtocol.unpack(bytes, max_size)
	if msg.is_empty():
		bad_packet(peer_id, false)
		return
	handle(peer_id, msg)


## Override: the most bytes `peer_id` may send in its next packet, counting
## it against any rate budget; 0 means drop it unread.
func limit(_peer_id: int) -> int:
	return 0


## Override: `peer_id` sent a packet that was too big or not well formed.
func bad_packet(_peer_id: int, _oversized: bool) -> void:
	pass


## Override: one checked-for-shape packet from `peer_id`.
func handle(_peer_id: int, _msg: Dictionary) -> void:
	pass


func set_peer_timeout(peer_id: int) -> void:
	var enet := mp().multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return
	var p := enet.get_peer(peer_id)
	if p != null:
		p.set_timeout(8, PEER_TIMEOUT_MIN_MS, PEER_TIMEOUT_MAX_MS)


func close_peer() -> void:
	var m := mp()
	if m != null and m.multiplayer_peer != null:
		m.multiplayer_peer.close()
		m.multiplayer_peer = null


# --- battle scene hooks --------------------------------------------------

func make_runner() -> BattleRunner:
	return BattleRunner.new()


func make_sink(_r: BattleRunner) -> CommandSink:
	return CommandSink.new()


func attach(battle_scene: Node) -> void:
	scene = battle_scene
	runner = battle_scene.runner
	banner = Label.new()
	banner.name = "LanBanner"
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_theme_font_size_override("font_size", 28)
	banner.add_theme_color_override("font_color", Color(1.0, 0.86, 0.4))
	banner.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	banner.add_theme_constant_override("outline_size", 8)
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.visible = false
	var hud: Control = battle_scene.command_screen.hud_root
	hud.add_child(banner)
	# Full width across the top, under the status lines.
	banner.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	banner.offset_top = 90.0


## One line for the battle status bar.
func mode_text() -> String:
	return "LAN: you command side %s" % ("one" if side == 1 else "two")


func show_banner(text: String) -> void:
	if banner == null:
		return
	banner.text = text
	banner.visible = text != ""


## Esc in the battle: say goodbye so the other side knows at once.
func leave() -> void:
	close_peer()


## P in the battle: pause or resume the session. The host flips the session
## itself; the joiner asks the host (see LanClient). The battle scene's Space
## calls this too, so both paths go through the same LAN pause.
func toggle_pause() -> void:
	pass


static func side_word(s: int) -> String:
	return "side one" if s == 1 else "side two"


# --- status file (tests) ------------------------------------------------

func _process(delta: float) -> void:
	if status_path == "":
		return
	_status_timer -= delta
	if _status_timer > 0.0:
		return
	_status_timer = STATUS_PERIOD
	var s := status()
	if runner != null and runner.battle != null:
		s["time"] = runner.battle.time()
		s["result"] = runner.result.duplicate()
		var units: Array = []
		for u in runner.battle.units:
			units.append({"id": u.id, "side": u.side, "x": u.position.x, "z": u.position.y,
				"move": u.move_order, "move_x": u.move_point.x, "move_z": u.move_point.y,
				"target": u.order_target,
				"destroyed": u.destroyed})
		s["units"] = units
	var tmp := status_path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(s))
	f.close()
	DirAccess.rename_absolute(tmp, status_path)


## Override: role-specific fields for the status file.
func status() -> Dictionary:
	return {}
