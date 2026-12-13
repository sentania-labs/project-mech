class_name NetSession
extends RefCounted
## The host's view of a two-player LAN battle: lobby, running, paused,
## waiting for a dropped joiner, counting down to resume, over. Pure state:
## the caller passes the time (seconds, any clock) to every call, so tests
## drive it with a fake clock.
##
##   lobby     -> running      start(), once a joiner is present
##   running   -> paused       pause(side)
##   paused    -> countdown    resume(side)            (either player)
##   countdown -> running      tick(), RESUME_COUNTDOWN seconds later
##   running, paused, countdown -> dropped   joiner_left()
##   dropped   -> countdown    joiner_joined() before the deadline
##   dropped   -> over         tick() or joiner_joined() at or after the
##                             deadline: side two concedes
##   any       -> over         finish()

const DROP_TIMEOUT := 60.0
const RESUME_COUNTDOWN := 3.0

var drop_timeout := DROP_TIMEOUT
var state := "lobby"
## Side that paused (paused) or dropped (dropped); 0 otherwise.
var by := 0
var joiner_present := false
## True once the joiner's side lost by not coming back in time.
var conceded := false
var _until := 0.0


func _init(timeout: float = DROP_TIMEOUT) -> void:
	drop_timeout = timeout


func can_start() -> bool:
	return state == "lobby" and joiner_present


func start(_now: float) -> bool:
	if not can_start():
		return false
	state = "running"
	return true


## True while the battle should step.
func sim_running() -> bool:
	return state == "running"


## A joiner is in. Returns false if it came too late: the deadline has
## passed (even if tick() has not run since), side two has conceded.
func joiner_joined(now: float) -> bool:
	if state == "dropped" and tick(now) == "concede":
		return false
	joiner_present = true
	if state == "dropped":
		state = "countdown"
		by = 0
		_until = now + RESUME_COUNTDOWN
	return true


func joiner_left(now: float) -> void:
	joiner_present = false
	if state in ["running", "paused", "countdown"]:
		state = "dropped"
		by = 2
		_until = now + drop_timeout


func pause(side: int, _now: float) -> bool:
	if state not in ["running", "countdown"] or side not in [1, 2]:
		return false
	state = "paused"
	by = side
	return true


func resume(side: int, now: float) -> bool:
	if state != "paused" or side not in [1, 2]:
		return false
	state = "countdown"
	by = 0
	_until = now + RESUME_COUNTDOWN
	return true


func finish() -> void:
	state = "over"
	by = 0


## Move on with time. Returns "resumed" when a countdown ends, "concede"
## when a dropped joiner's time runs out, otherwise "".
func tick(now: float) -> String:
	if state == "countdown" and now >= _until:
		state = "running"
		return "resumed"
	if state == "dropped" and now >= _until:
		state = "over"
		by = 0
		conceded = true
		return "concede"
	return ""


## Seconds until the current countdown or drop deadline, 0 if none.
func seconds_left(now: float) -> float:
	if state in ["countdown", "dropped"]:
		return maxf(0.0, _until - now)
	return 0.0


func status(now: float) -> Dictionary:
	return {"state": state, "by": by, "left": seconds_left(now)}
