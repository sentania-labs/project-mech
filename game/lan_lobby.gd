class_name LanLobby
extends Control
## scenes/lan_lobby.tscn: set up a two-player LAN game. Host: shows this
## machine's addresses and port, waits for the other player, Start when both
## are here (host plays side one). Join: address (remembered), Connect, and a
## list of hosts heard on the LAN. Both then move into scenes/battle.tscn
## with the connection (net/) carried along.
##
## Options after `--` (tests and scripts; the screen works without them):
##   --lan-host               host at once
##   --lan-join=ADDRESS       join ADDRESS at once
##   --lan-port=N             port (default 24860)
##   --lan-autostart          host: start as soon as the joiner is here
##   --lan-drop-timeout=S     host: seconds a dropped joiner has to return
##   --lan-status=PATH        write a JSON status file every quarter second
##   --lan-config=PATH        where the joiner remembers address and token
##                            (a joiner with a token saved for that address
##                            and port asks for its seat back)
##   --lan-test-move=U:X:Z    joiner: order unit U to X,Z on the first state
##                            (or attack:U:T, U = -1 for the whole squad)

const BATTLE_SCENE := "res://scenes/battle.tscn"
const MENU_SCENE := "res://scenes/main_menu.tscn"

var net: LanPeer = null
var options := {}
## Where the joiner's settings live, unless --lan-config says otherwise
## (tests set it before the lobby is added to the tree).
var config_path := LanClient.DEFAULT_CONFIG

var _status: Label
var _addresses: Label
var _address_edit: LineEdit
var _host_button: Button
var _connect_button: Button
var _start_button: Button
var _found_box: VBoxContainer
var _found: Dictionary = {}  # "addr:port" -> its button
var _discovery: LanDiscovery
var _config_path := LanClient.DEFAULT_CONFIG


func _ready() -> void:
	options = read_options(OS.get_cmdline_user_args())
	_config_path = options.get("config", config_path)
	_build()
	if options.has("host"):
		host_game()
	elif options.has("join"):
		_address_edit.text = options.join
		join_game()
	else:
		_discovery = LanDiscovery.new()
		_discovery.name = "Discovery"
		add_child(_discovery)
		_discovery.host_found.connect(_on_host_found)
		_discovery.host_lost.connect(_on_host_lost)
		_discovery.listen()


static func read_options(args: PackedStringArray) -> Dictionary:
	var out := {}
	for a in args:
		if a == "--lan-host":
			out["host"] = true
		elif a == "--lan-autostart":
			out["autostart"] = true
		elif a.begins_with("--lan-join="):
			out["join"] = a.trim_prefix("--lan-join=")
		elif a.begins_with("--lan-port=") and a.trim_prefix("--lan-port=").is_valid_int():
			out["port"] = clampi(int(a.trim_prefix("--lan-port=")), 1, 65535)
		elif a.begins_with("--lan-drop-timeout=") and a.trim_prefix("--lan-drop-timeout=").is_valid_float():
			out["drop_timeout"] = clampf(float(a.trim_prefix("--lan-drop-timeout=")), 1.0, 3600.0)
		elif a.begins_with("--lan-status="):
			out["status"] = a.trim_prefix("--lan-status=")
		elif a.begins_with("--lan-config="):
			out["config"] = a.trim_prefix("--lan-config=")
		elif a.begins_with("--lan-test-move="):
			out["test_move"] = a.trim_prefix("--lan-test-move=")
	return out


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.10, 0.12)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(460, 0)
	box.add_theme_constant_override("separation", 10)
	center.add_child(box)

	var title := Label.new()
	title.text = "LAN game"
	title.add_theme_font_size_override("font_size", 36)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	_host_button = _button(box, "Host a game (you play side one)", host_game)
	_addresses = _label(box, "")
	_start_button = _button(box, "Start", _on_start)
	_start_button.visible = false

	_label(box, "Or join a game (you play side two):")
	var row := HBoxContainer.new()
	box.add_child(row)
	_address_edit = LineEdit.new()
	_address_edit.placeholder_text = "host address, e.g. 192.168.1.20"
	_address_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_address_edit.custom_minimum_size = Vector2(0, 40)
	_address_edit.max_length = 64
	_address_edit.text = LanClient.address_text(LanClient.load_config(_config_path))
	_address_edit.text_submitted.connect(func(_t: String) -> void: join_game())
	row.add_child(_address_edit)
	_connect_button = _button(row, "Connect", join_game)
	_found_box = VBoxContainer.new()
	box.add_child(_found_box)

	_status = _label(box, "")
	_status.add_theme_color_override("font_color", Color(1.0, 0.86, 0.4))
	_button(box, "Back", _back)


func _button(parent: Control, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 40)
	b.add_theme_font_size_override("font_size", 18)
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 16)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


func _port() -> int:
	return options.get("port", NetProtocol.DEFAULT_PORT)


func host_game() -> void:
	if net != null:
		return
	if _discovery != null:
		_discovery.queue_free()
		_discovery = null
	var h := LanHost.new(options.get("drop_timeout", NetSession.DROP_TIMEOUT))
	h.name = "LanHost"
	h.autostart = options.has("autostart")
	h.status_path = options.get("status", "")
	add_child(h)
	if h.host(_port()) != OK:
		_status.text = h.lobby_text
		h.queue_free()
		return
	net = h
	h.lobby_changed.connect(_refresh)
	h.battle_ready.connect(_go_battle, CONNECT_DEFERRED)
	var addrs := LanHost.lan_addresses()
	_addresses.text = "Your address: %s   port %d" % [
		", ".join(addrs) if not addrs.is_empty() else "(no LAN address found)", _port()]
	_host_button.disabled = true
	_connect_button.disabled = true
	_address_edit.editable = false
	_start_button.visible = true
	_refresh()


func join_game() -> void:
	var text := _address_edit.text.strip_edges()
	var address := text
	var port := _port()
	# "address:port" is allowed (IPv4 or a name).
	if text.count(":") == 1 and text.get_slice(":", 1).is_valid_int():
		address = text.get_slice(":", 0)
		port = clampi(int(text.get_slice(":", 1)), 1, 65535)
	if address == "":
		_status.text = "Type the host's address"
		return
	if net == null:
		var c := LanClient.new()
		c.name = "LanClient"
		c.config_path = _config_path
		c.status_path = options.get("status", "")
		c.test_move = options.get("test_move", "")
		add_child(c)
		c.lobby_changed.connect(_refresh)
		c.battle_ready.connect(_go_battle, CONNECT_DEFERRED)
		net = c
	elif not net is LanClient:
		return
	var client := net as LanClient
	# Take back our seat if this is the host we were last in a battle with.
	var saved := LanClient.load_config(_config_path)
	var token := ""
	if saved.address == address and saved.port == port:
		token = saved.token
	client.join(address, port, token)
	_refresh()


func _on_host_found(address: String, port: int) -> void:
	var key := "%s:%d" % [address, port]
	if _found.has(key):
		return
	var shown := address if port == NetProtocol.DEFAULT_PORT else key
	_found[key] = _button(_found_box, "Host found: %s" % shown, func() -> void:
		_address_edit.text = shown
		join_game())


func _on_host_lost(address: String, port: int) -> void:
	var key := "%s:%d" % [address, port]
	if _found.has(key):
		(_found[key] as Node).queue_free()
		_found.erase(key)


func _refresh() -> void:
	if net == null:
		return
	_status.text = net.lobby_text
	if net is LanHost:
		_start_button.disabled = not (net as LanHost).can_start()


func _on_start() -> void:
	if net is LanHost:
		(net as LanHost).start_battle()


## Move into the battle, taking the connection along.
func _go_battle() -> void:
	if net == null:
		return
	var battle: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	battle.autostart = false
	var tree := get_tree()
	remove_child(net)
	battle.lan = net
	tree.current_scene = null
	tree.root.add_child(battle)
	battle.add_child(net)
	tree.current_scene = battle
	battle.start()
	net = null
	queue_free()


func _back() -> void:
	if net != null:
		net.leave()
	get_tree().change_scene_to_file(MENU_SCENE)


func _process(_delta: float) -> void:
	if net is LanHost:
		_start_button.disabled = not (net as LanHost).can_start()
