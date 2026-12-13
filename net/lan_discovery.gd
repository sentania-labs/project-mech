class_name LanDiscovery
extends Node
## Finding a host on the LAN without typing its address. The host
## broadcasts a short line on DISCOVERY_PORT once a second; the join screen
## listens and lists who it hears. The line is only ever split and checked,
## never run: "PMECH <protocol> <game port>".

signal host_found(address: String, port: int)

const PERIOD := 1.0
const MAGIC := "PMECH"

var _udp: PacketPeerUDP
var _announce_port := 0
var _timer := 0.0


## Host: broadcast `game_port` once a second.
func announce(game_port: int) -> void:
	stop()
	_udp = PacketPeerUDP.new()
	_udp.set_broadcast_enabled(true)
	_udp.set_dest_address("255.255.255.255", NetProtocol.DISCOVERY_PORT)
	_announce_port = game_port
	_timer = 0.0


## Join screen: listen for hosts. Returns false if the port is taken (another
## copy of the game on this machine is already listening).
func listen() -> bool:
	stop()
	_udp = PacketPeerUDP.new()
	if _udp.bind(NetProtocol.DISCOVERY_PORT) != OK:
		_udp = null
		return false
	return true


func stop() -> void:
	if _udp != null:
		_udp.close()
	_udp = null
	_announce_port = 0


static func announcement(game_port: int) -> String:
	return "%s %d %d" % [MAGIC, NetProtocol.PROTOCOL, game_port]


## The game port in announcement `text`, or 0 if it is not a valid one for
## this protocol.
static func parse(text: String) -> int:
	var parts := text.split(" ")
	if parts.size() != 3 or parts[0] != MAGIC or parts[1] != str(NetProtocol.PROTOCOL):
		return 0
	if not parts[2].is_valid_int():
		return 0
	var p := int(parts[2])
	return p if p > 0 and p < 65536 else 0


func _process(delta: float) -> void:
	if _udp == null:
		return
	if _announce_port != 0:
		_timer -= delta
		if _timer <= 0.0:
			_timer = PERIOD
			_udp.put_packet(announcement(_announce_port).to_ascii_buffer())
		return
	var n := 0
	while _udp.get_available_packet_count() > 0 and n < 32:
		n += 1
		var bytes := _udp.get_packet()
		if bytes.size() > 32:
			continue
		var p := parse(bytes.get_string_from_ascii())
		if p != 0:
			host_found.emit(_udp.get_packet_ip(), p)


func _exit_tree() -> void:
	stop()
