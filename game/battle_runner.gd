class_name BattleRunner
extends Node
## Owns the Battle and steps it at Battle.STEPS_PER_SECOND from frame time.
## Keeps each unit's pose from before the last step so display code can
## smooth between steps (display_xz, display_heading). Sides listed in
## Sides listed in `auto_sides` are driven by RoleOrders (through SideOrders)
## once a second. Emits every step's events and, once, the result. The result
## carries `stats`: a per-unit record (per_unit_stats) the after-battle
## summary shows.

signal stepped(events: Array[Dictionary])
signal finished(result: Dictionary)
## The battle-time delta of this frame: 0 while paused or not stepping,
## frame time x `speed_scale` otherwise (clamped to what the step cap can
## carry). Display code (poses, effects, walkers) ages by this, never by
## frame time, so it freezes and runs at speed with the battle.
signal clock_delta(delta: float)

const DataLoader = preload("res://data/loader.gd")
const Skirmish = preload("res://tools/skirmish.gd")

## Never run more than this many steps in one frame (a long stall drops time
## instead of freezing the game while it catches up).
const MAX_STEPS_PER_FRAME := 6
## A battle still going after this long ends as a draw.
const MAX_SECONDS := 900.0

var battle: Battle
var ground: Object
var weapons: Dictionary = {}
var auto_sides: Array[int] = [2]
## False stops stepping from frame time (tests step by hand).
var running := true
var result: Dictionary = {}
## Battle clock controls. `paused` freezes battle time (UI keeps running);
## `speed_scale` scales the frame time fed into the accumulator (0.5, 1.0,
## 2.0). Both go through `_process`'s own clock, never Engine.time_scale.
## (Not named `speed`: that name collides with reserved Node property state.)
var paused := false
var speed_scale := 1.0

var _accum := 0.0
var _prev_xz: Dictionary = {}       # unit id -> Vector2
var _prev_heading: Dictionary = {}  # unit id -> float
var _dealt: Dictionary = {}         # unit id -> damage it has landed
var _taken: Dictionary = {}         # unit id -> damage it has absorbed


## Build the battle on `ground_provider` (TerrainGround if null) with the
## eight units deployed. Returns false (errors pushed) if the data fails.
func setup(seed_value: int, sides_on_auto: Array[int], ground_provider: Object = null) -> bool:
	var data := DataLoader.load_all()
	if not data.errors.is_empty():
		for e in data.errors:
			push_error(e)
		return false
	ground = ground_provider if ground_provider != null else TerrainGround.new()
	weapons = data.weapons
	battle = Battle.new(seed_value, data.weapons, ground)
	_dealt.clear()
	_taken.clear()
	_last_alive_shooter.clear()
	_shot_deaths.clear()
	Deployment.deploy(battle, data.units)
	auto_sides = sides_on_auto
	_snapshot()
	_apply_auto_orders()
	# Placement events (none for the real data) are not needed by display.
	battle.clear_events()
	return true


func _process(delta: float) -> void:
	if battle == null or is_finished():
		return
	var battle_delta := 0.0
	if running and not paused:
		battle_delta = delta * speed_scale
		_accum += battle_delta
		var n := 0
		while _accum >= Battle.DT and n < MAX_STEPS_PER_FRAME:
			_accum -= Battle.DT
			step_once()
			n += 1
			if is_finished():
				break
		if n == MAX_STEPS_PER_FRAME:
			_accum = minf(_accum, Battle.DT)
		# The cap clamps what the frame can carry: hand out that much so
		# display time never outruns the battle (a missile would land before
		# the simulation lands the shot).
		battle_delta = minf(battle_delta, float(n) * Battle.DT)
	clock_delta.emit(battle_delta)


## One battle step: orders for auto sides, step, events, result check.
func step_once() -> void:
	if battle == null or is_finished():
		return
	_snapshot()
	battle.step()
	if battle.step_count % Battle.STEPS_PER_SECOND == 0:
		_apply_auto_orders()
	var events := battle.take_events()
	_record_events(events)
	stepped.emit(events)
	_check_result()


## Step `seconds` of battle time at once (tests, fast forward).
func advance(seconds: float) -> void:
	for i in int(round(seconds * Battle.STEPS_PER_SECOND)):
		if is_finished():
			return
		step_once()


func is_finished() -> bool:
	return not result.is_empty()


## Fraction of the way from the last step to the next, for smoothing.
func alpha() -> float:
	return clampf(_accum / Battle.DT, 0.0, 1.0)


func display_xz(u: SimUnit) -> Vector2:
	var prev: Vector2 = _prev_xz.get(u.id, u.position)
	return prev.lerp(u.position, alpha())


func display_heading(u: SimUnit) -> float:
	var prev: float = _prev_heading.get(u.id, u.heading)
	return lerp_angle(prev, u.heading, alpha())


## The torso twist to draw: the battle's own. (The LAN joiner's replica
## guesses it between state packets.)
func display_twist(u: SimUnit) -> float:
	return u.torso_twist


func display_position(u: SimUnit) -> Vector3:
	var p := display_xz(u)
	return Vector3(p.x, float(ground.height_at(p.x, p.y)), p.y)


func _snapshot() -> void:
	for u in battle.units:
		_prev_xz[u.id] = u.position
		_prev_heading[u.id] = u.heading


func _apply_auto_orders() -> void:
	for side in auto_sides:
		SideOrders.apply(battle, side)


func _check_result() -> void:
	var one := Skirmish.alive(battle, 1)
	var two := Skirmish.alive(battle, 2)
	var r := {}
	if (one == 0 or two == 0) and battle.shots.is_empty():
		r = {"winner": 0 if one == two else (1 if two == 0 else 2),
			"reason": "both sides destroyed" if one == two else "side destroyed"}
	elif not Skirmish.armed(battle, 1) and not Skirmish.armed(battle, 2):
		r = {"winner": 0, "reason": "no working weapons left"}
	elif battle.time() >= MAX_SECONDS:
		r = {"winner": 0, "reason": "time limit"}
	if r.is_empty():
		return
	r["time"] = battle.time()
	r["survivors"] = survivors()
	r["stats"] = per_unit_stats()
	result = r
	finished.emit(result)


## End the battle now: `winner` wins for `reason` (a LAN player who did not
## come back). Does nothing once the battle has a result. The result carries
## `stats` like a natural end does (review finding 5: the concede path used
## to omit them, leaving the host summary with two empty tables).
func concede(winner: int, reason: String) -> void:
	if is_finished() or battle == null:
		return
	result = {"winner": winner, "reason": reason, "time": battle.time(),
		"survivors": survivors(), "stats": per_unit_stats()}
	finished.emit(result)


## [{id, side, name, class}] for every unit still standing.
func survivors() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for u in battle.units:
		if not u.destroyed:
			out.append({"id": u.id, "side": u.side, "name": String(u.definition.display_name),
				"class": String(u.definition["class"])})
	return out


## Per-unit end-of-battle record for every unit, from the battle's own state
## and the damage events accumulated while stepping: {id, side, name, class,
## dealt, taken, lost, kills, survived}. `dealt`/`taken` sum the landed shot
## damage per unit; `lost` counts destroyed locations; `kills` credits the
## shooter whose last landed hit on a unit was still the one that ended it:
## the shooter of the last hit while the unit was alive, credited only when
## that unit's destruction came from a hit (review finding 3: earlier
## nonlethal hits by another shooter no longer steal the kill).
## Order: side one's units, then side two's, as deployed.
func per_unit_stats() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for u in battle.units:
		out.append({"id": u.id, "side": u.side, "name": String(u.definition.display_name),
			"class": String(u.definition["class"]), "dealt": float(_dealt.get(u.id, 0.0)),
			"taken": float(_taken.get(u.id, 0.0)),
			"lost": u.destroyed_parts.size(), "kills": 0, "survived": not u.destroyed})
	for victim in _last_alive_shooter:
		if not battle.units[victim].destroyed or not _shot_deaths.has(victim):
			continue
		var src := int(_last_alive_shooter[victim])
		if src >= 0 and src < out.size():
			out[src].kills += 1
	return out


## The runner keeps the damage numbers as they land because Battle takes its
## events each step. Kills track the shooter of each unit's last hit while it
## was still alive.
## victim id -> shooter of its last landed hit while it was alive.
var _last_alive_shooter: Dictionary = {}
## victim ids the runner saw destroyed by a shot (a hit or part loss), so a
## kill is never credited for a non-shot destruction.
var _shot_deaths: Dictionary = {}


func _record_events(events: Array[Dictionary]) -> void:
	# Units whose unit_destroyed event has gone by in this batch. The events
	# are read after the step, when the unit is already flagged destroyed, so
	# "alive at this hit" comes from the event order, not the unit's flag:
	# the lethal hit comes before its unit_destroyed event.
	var died: Dictionary = {}
	for e in events:
		match String(e.get("type", "")):
			"hit":
				var src := int(e.source)
				var tgt := int(e.unit)
				if src >= 0:
					_dealt[src] = float(_dealt.get(src, 0.0)) + float(e.damage)
				_taken[tgt] = float(_taken.get(tgt, 0.0)) + float(e.damage)
				var u := battle.get_unit(tgt)
				e["destroyed"] = u != null and u.destroyed
				# The shooter of the last hit while the unit lived gets the
				# kill when the destruction came from shots (review finding 3).
				if u != null and not died.has(tgt) and src >= 0:
					_last_alive_shooter[tgt] = src
				if u != null and u.destroyed:
					_shot_deaths[tgt] = true
			"unit_destroyed":
				var vid := int(e.unit)
				died[vid] = true
				if battle.get_unit(vid) != null and battle.get_unit(vid).destroyed:
					_shot_deaths[vid] = true
