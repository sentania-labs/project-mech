class_name HostLink
extends RefCounted
## The joiner's view of its connection to the host. Pure state; the caller
## passes the time to every call.
##
##   connecting -> connected   connected()
##   connected  -> lost        lost(): keep trying for RECONNECT_WINDOW
##   lost       -> connected   connected() inside the window (the host took us back)
##   lost       -> gone        tick() or connected() at or after the end of
##                             the window, reason "timeout"
##   any        -> gone        host_closed() (reason "closed"), refused(reason),
##                             finished() (reason "finished": the battle had
##                             its result, nothing to reconnect to)

const RECONNECT_WINDOW := 60.0

var window := RECONNECT_WINDOW
var state := "connecting"
var reason := ""
var _lost_at := 0.0


func _init(reconnect_window: float = RECONNECT_WINDOW) -> void:
	window = reconnect_window


## Returns false if it is too late: the window ran out, the link is gone.
func connected(now: float) -> bool:
	if state == "lost" and tick(now) == "gone":
		return false
	if state == "gone":
		return false
	state = "connected"
	return true


func lost(now: float) -> void:
	if state == "connected":
		state = "lost"
		_lost_at = now


## True while it should keep trying to reach the host.
func reconnecting() -> bool:
	return state == "lost"


## Start a rejoin from the lobby (the program restarted mid-battle): try
## for the same window as after a lost connection.
func rejoin(now: float) -> void:
	state = "lost"
	reason = ""
	_lost_at = now


func finished() -> void:
	state = "gone"
	reason = "finished"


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
