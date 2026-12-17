class_name ReplicaRunner
extends BattleRunner
## The joiner's battle: the same eight units built from the same data, but it
## never steps. Its state comes from the host's state packets and its events
## from the host's event packets, so every display reading a BattleRunner
## (unit view, models, weapon effects, minimap) works unchanged. Positions are
## eased from where they were drawn to the latest state over one state period.

var state_period := 1.0 / NetProtocol.STATE_RATE
var has_state := false
## The session's battle is running (set by LanClient on every session
## change; open by default, because the first state packet only arrives
## while the battle runs). While false the visual clock holds: the
## interpolation must freeze with the battle, or a paused session still
## walks the joiner's mechs.
var session_open := true
## Packets dropped because a check failed.
var rejected := 0
## Packets dropped because they were older than one already applied (a
## late snapshot, a repeated events batch).
var stale := 0
var _since := 0.0
var _last_state_step := -1
var _last_event_step := -1


func setup(seed_value: int, _sides_on_auto: Array[int], ground_provider: Object = null) -> bool:
	var none: Array[int] = []
	if not super.setup(seed_value, none, ground_provider):
		return false
	running = false
	return true


## The joiner's visual clock is the session's: while the session is not
## running the interpolation holds still with the battle it draws, so a
## paused session cannot leave the joiner's mechs walking. LanClient sets
## `session_open` on every session change. It starts open: the first state
## packet only arrives while the battle runs. The display clock
## (clock_delta: walker poses, torso aim, weapon effects, wreckage) runs on
## the same rule, so the joiner's rigs walk and turn their torsos to the
## host's twist as the host's do, and hold still while the session does.
func _process(delta: float) -> void:
	var d := 0.0
	if session_open:
		_since += delta
		if has_state and not is_finished():
			d = delta
	clock_delta.emit(d)


## Never steps: the host runs the only battle.
func step_once() -> void:
	pass


func alpha() -> float:
	return clampf(_since / state_period, 0.0, 1.0)


## The torso twist to draw. State packets come STATE_RATE times a second,
## so between them the twist is carried on the way the host turns it
## (Battle.turned_twist: toward the aim target at the unit's turn rate, for
## the time since the packet, at most one and a half state periods). The
## torso then moves smoothly, and is where the host had it when a shot's
## event (fired with the host's twist) arrives: no jump into the shot pose.
func display_twist(u: SimUnit) -> float:
	if not has_state or u.destroyed:
		return u.torso_twist
	var t := clampf(_since, 0.0, state_period * 1.5)
	return Battle.turned_twist(u, battle.get_unit(u.aim_target), t)


## Take a state packet. Returns false (and counts it) if it fails a check.
func apply_state(msg: Dictionary) -> bool:
	if battle == null:
		return false
	var step: Variant = msg.get("step")
	if step is int and step < _last_state_step:
		stale += 1
		return false
	# Ease on from where the units are drawn now.
	var drawn_xz := {}
	var drawn_heading := {}
	for u in battle.units:
		drawn_xz[u.id] = display_xz(u)
		drawn_heading[u.id] = display_heading(u)
	var err := NetProtocol.apply_state(msg, battle)
	if err != "":
		rejected += 1
		push_warning("LAN: state packet dropped: " + err)
		return false
	if has_state:
		_prev_xz = drawn_xz
		_prev_heading = drawn_heading
	else:
		_snapshot()
	has_state = true
	_last_state_step = battle.step_count
	_since = 0.0
	return true


## Take an events packet: shots fired this step join the shots in flight so
## the effects can tell hits from misses, then the events go to the display.
func apply_events(msg: Dictionary) -> bool:
	if battle == null:
		return false
	var d := NetProtocol.decode_events(msg, battle)
	if d.is_empty():
		rejected += 1
		push_warning("LAN: events packet dropped")
		return false
	if int(d.step) <= _last_event_step:
		stale += 1
		return false
	_last_event_step = d.step
	for s in d.shots:
		battle.shots.append(s)
	# Never more shots in flight than a state packet may carry.
	if battle.shots.size() > NetProtocol.MAX_SHOTS:
		battle.shots = battle.shots.slice(battle.shots.size() - NetProtocol.MAX_SHOTS)
	if not (d.events as Array).is_empty():
		# Snapshots come on their own channel and may be ahead of or behind
		# these events: show the events at their own step, then keep the
		# later clock.
		var keep_step := battle.step_count
		var keep_time := battle.elapsed
		battle.step_count = d.step
		battle.elapsed = d.time
		stepped.emit(d.events)
		battle.step_count = maxi(keep_step, d.step)
		battle.elapsed = maxf(keep_time, d.time)
	return true


func apply_result(msg: Dictionary) -> bool:
	var r := NetProtocol.decode_result(msg)
	if r.is_empty() or battle == null:
		rejected += 1
		return false
	if is_finished():
		return true
	r["survivors"] = survivors()
	result = r
	finished.emit(result)
	return true
