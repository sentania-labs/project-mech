class_name HostLink
extends RefCounted
## The joiner's view of its connection to the host. Pure state; the caller
## passes the time to every call.
##
##   connecting -> connected   connected()
##   connected  -> lost        lost(): keep trying for RECONNECT_WINDOW
##   lost       -> connected   connected() (the host took the token back)
##   lost       -> gone        tick() at the end of the window, reason "timeout"
##   any        -> gone        host_closed() (reason "closed"), refused(reason)

const RECONNECT_WINDOW := 60.0

var window := RECONNECT_WINDOW
var state := "connecting"
var reason := ""
var _lost_at := 0.0


func _init(reconnect_window: float = RECONNECT_WINDOW) -> void:
	window = reconnect_window


func connected(_now: float) -> void:
	if state != "gone":
		state = "connected"


func lost(now: float) -> void:
	if state == "connected":
		state = "lost"
		_lost_at = now


## True while it should keep trying to reach the host.
func reconnecting() -> bool:
	return state == "lost"


func host_closed() -> void:
	state = "gone"
	reason = "closed"


func refused(why: String) -> void:
	state = "gone"
	reason = why


## Returns "gone" when the reconnect window runs out, otherwise "".
func tick(now: float) -> String:
	if state == "lost" and now - _lost_at >= window:
		state = "gone"
		reason = "timeout"
		return "gone"
	return ""


func seconds_left(now: float) -> float:
	return maxf(0.0, window - (now - _lost_at)) if state == "lost" else 0.0
