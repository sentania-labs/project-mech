class_name Battle
extends RefCounted
## The battle simulation. Advance it with step() at STEPS_PER_SECOND.
## Deterministic: no wall clock, all randomness from `rng`, seeded at creation.
## Units are built from data/loader.gd definitions; the battle moves them,
## fires their weapons, flies the shots and applies the damage.
## See sim/README.md for the order, firing, Ground interface and events.

const STEPS_PER_SECOND := 30
const DT := 1.0 / STEPS_PER_SECOND

## Within this distance (m) a move order counts as arrived.
const ARRIVE_RADIUS := 0.5
## Turn in place (no forward motion) while facing more than this far off course.
const TURN_IN_PLACE_ANGLE := deg_to_rad(45.0)
## An attacker within engage_range plus this (m) holds position. Firing gives
## the same slack: a target within this of a weapon's range limits counts as
## at the limit, so an attacker held by the tolerance can always fire.
const ENGAGE_TOLERANCE := 0.001

## Terrain speed rules. Speed factor = slope factor * water factor.
## Slope: 1 at level, falling linearly to SLOPE_MIN_FACTOR at SLOPE_LIMIT degrees.
const SLOPE_LIMIT := 50.0
const SLOPE_MIN_FACTOR := 0.15
## Water: loses WATER_SLOW_PER_METRE per metre of depth, floored at WATER_MIN_FACTOR.
const WATER_SLOW_PER_METRE := 0.25
const WATER_MIN_FACTOR := 0.35

## The two firing angles, kept together. Both are provisional: the final
## numbers come from a separate study, and everything else (tests included)
## reads them from here.
##
## A unit fires only at a target within this angle either side of where its
## torso points (torso_facing: the heading plus SimUnit.torso_twist), not
## where its legs point: a cone of twice this.
const FIRE_ARC := deg_to_rad(45.0)
## How far the torso turns either side of the legs' heading
## (SimUnit.torso_twist): a 180 degree range. With FIRE_ARC on top, a target
## up to TORSO_TWIST_LIMIT + FIRE_ARC off the heading can be hit without
## turning the legs (in_torso_reach); one farther round cannot while the
## legs keep their course.
const TORSO_TWIST_LIMIT := deg_to_rad(90.0)
## With the aim target past the twist limit and out of the cone from either
## limit (out of reach, round behind), the torso changes sides only when the
## other limit is nearer the target by more than this. Stops a target
## crossing dead astern from swinging the torso across and back.
const TORSO_SIDE_HYSTERESIS := deg_to_rad(5.0)
## How a mount can fire at a target (_shot_mode).
const SHOT_NONE := 0
const SHOT_DIRECT := 1
const SHOT_INDIRECT := 2
## Heat events fire when heat crosses these fractions of heat capacity.
const HEAT_THRESHOLDS: Array[float] = [0.5, 0.75, 1.0]

## Line of sight sampling: the ground is sampled every LOS_STEP metres, and
## at least LOS_SAMPLES times along every shot line, so a ridge can never
## hide between samples (the shipped terrain has ridges narrower than one
## 48 m step, and shots shorter than two steps are sampled too).
const LOS_STEP := 48.0
const LOS_SAMPLES := 16
## How far along the shot line the first sample sits (metres), and the margin
## above ground it must clear: the shooter's and target's own bodies and the
## ground right at their feet must not block their own shot.
const LOS_START := 6.0
const LOS_MARGIN := 2.0

var rng := RandomNumberGenerator.new()
var ground: Object
## Weapon definitions keyed by id, as data/loader.gd returns them.
var weapon_catalog: Dictionary = {}
## Shots in flight, oldest first. Each: {unit, target, mount, weapon, damage,
## from (Vector2), fired_at, land_at (seconds), hit (bool)}. Display code may
## read it to draw projectiles.
var shots: Array[Dictionary] = []
var units: Array[SimUnit] = []
## Enemy unit ids each side has spotted: {side (1 or 2) -> Array[int]}.
## Sight is remembered: a side has spotted an enemy once any of its living
## units had line of sight to it within SimUnit.SENSOR_RANGE, and stays
## spotted after that (losing sight does not unspot). Refreshed once per
## step. Display code may read it (see the "spotted" event).
var spotted: Dictionary = {}
## Steps taken so far. Events carry the step they happened on.
var step_count := 0
## Simulated seconds so far: the sum of every dt passed to step().
var elapsed := 0.0
## What happened, oldest first. Display code reads it, then calls take_events()
## or clear_events(). Each event is a Dictionary with at least "type" and "step".
var events: Array[Dictionary] = []


## `weapons` is the loader's weapon dictionary keyed by id; every mount of
## every unit added must name one of them.
func _init(seed_value: int = 0, weapons: Dictionary = {}, ground_provider: Object = null) -> void:
	rng.seed = seed_value
	weapon_catalog = weapons
	ground = ground_provider if ground_provider != null else Ground.new()
	spotted = {1: [], 2: []}


## Add a unit from a loader unit definition. `facing` is a heading in radians
## (see SimUnit.heading). A definition with missing or bad data is an error:
## it is reported with push_error and nothing is added (returns null).
func add_unit(definition: Dictionary, side: int, pos: Vector2, facing: float = 0.0) -> SimUnit:
	var errors := SimUnit.definition_errors(definition, weapon_catalog)
	if not errors.is_empty():
		push_error("unit %s: %s" % [str(definition.get("id", "?")), "; ".join(errors)])
		return null
	var u := SimUnit.new(definition, weapon_catalog, side, pos, facing)
	u.id = units.size()
	u.height = ground.height_at(pos.x, pos.y)
	units.append(u)
	# Parts the definition gives no structure start destroyed; say so.
	for loc in SimUnit.LOCATIONS:
		if u.is_part_destroyed(loc):
			_emit({"type": "part_destroyed", "unit": u.id, "location": loc,
				"weapons_lost": (u.weapons_at[loc] as Array).duplicate()})
	if u.legs_lost() == 2:
		_emit({"type": "unit_immobilized", "unit": u.id})
	if u.destroyed:
		_emit({"type": "unit_destroyed", "unit": u.id,
			"cause": "head" if u.is_part_destroyed("head") else "torso"})
	return u

## True if `u` was added to this battle. Units from another battle are ignored
## by every order and damage call (their ids would alias ours).
func owns(u: SimUnit) -> bool:
	return u != null and u.id >= 0 and u.id < units.size() and units[u.id] == u

func get_unit(unit_id: int) -> SimUnit:
	if unit_id < 0 or unit_id >= units.size():
		return null
	return units[unit_id]

func time() -> float:
	return elapsed


# --- orders -------------------------------------------------------------
#
# A unit holds two independent orders: a movement order (SimUnit.move_order)
# and a combat order (SimUnit.order_target). Giving one never clears the
# other. See sim/README.md, "Orders".

## Movement order: walk to `point` at `pace` (SimUnit.Pace, own speed by
## default). The combat order is kept: the legs follow the path while the
## upper body turns to the target and fires whenever it has range, line of
## sight and arc. With no combat order the unit fires at enemies of
## opportunity it passes. A together pace is capped for one unit's own
## speed here; use order_move_group for a group so the cap is the slowest
## unit's limit.
func order_move(u: SimUnit, point: Vector2, pace: int = SimUnit.Pace.OWN) -> void:
	if not owns(u) or u.destroyed:
		return
	u.move_order = SimUnit.Move.GOTO
	u.move_point = point
	u.move_pace = pace
	u.move_speed_cap = pace_cap([u], pace)
	u.move_single = true

## Movement order for a whole group at one point: every unit gets the point
## and the pace, and the together paces cap the group at the walking or
## running speed of the slowest unit that received the order (worked out
## now, from the receiving units' current speed limits, so leg damage lowers
## the cap and a unit destroyed later does not change it).
func order_move_group(units: Array, point: Vector2, pace: int = SimUnit.Pace.OWN) -> void:
	var goals: Array = []
	for u in units:
		goals.append(point)
	order_move_group_points(units, goals, pace)

## As order_move_group, with a goal per unit (`goals[i]` for `units[i]`).
## The cap is still the one the whole group shares.
func order_move_group_points(units: Array, goals: Array, pace: int = SimUnit.Pace.OWN) -> void:
	# The cap is worked out from the units that actually receive the order:
	# an already-destroyed unit is skipped entirely, so it neither drags the
	# cap down nor counts towards the group.
	var idx: Array = []
	var receivers: Array = []
	for i in units.size():
		var u: SimUnit = units[i]
		if owns(u) and not u.destroyed:
			receivers.append(u)
			idx.append(i)
	var cap := pace_cap(receivers, pace)
	for k in idx.size():
		var u: SimUnit = units[idx[k]]
		u.move_order = SimUnit.Move.GOTO
		u.move_point = goals[idx[k]]
		u.move_pace = pace
		u.move_speed_cap = cap
		u.move_single = receivers.size() == 1

## The speed cap a movement order at `pace` gives `units`: -1 for own speed
## (each unit runs at its own limit), otherwise the slowest unit's speed
## limit, scaled to walking for TOGETHER_WALK.
static func pace_cap(units: Array, pace: int) -> float:
	if pace == SimUnit.Pace.OWN:
		return -1.0
	var slowest := INF
	for u in units:
		slowest = minf(slowest, u.mobility_speed())
	if slowest == INF:
		return -1.0
	if pace == SimUnit.Pace.TOGETHER_WALK:
		return slowest * SimUnit.WALK_SPEED_FACTOR
	return slowest

## Combat order: attack `target`. A GOTO movement order is kept (the unit
## walks its path and fires when it can). With no GOTO the unit closes on the
## target to engage range (PURSUE), as an attack order always has.
func order_attack(u: SimUnit, target: SimUnit) -> void:
	if not owns(u) or not owns(target) or u.destroyed or target.destroyed or target == u:
		return
	u.order_target = target.id
	if u.move_order != SimUnit.Move.GOTO:
		u.move_order = SimUnit.Move.PURSUE

## Stop (halt): clears the movement order only, and with it the order's pace
## and speed cap. A unit with a combat target stands, turns to face it and
## keeps firing; order_cease_fire clears that.
func order_stop(u: SimUnit) -> void:
	if not owns(u):
		return
	u.move_order = SimUnit.Move.NONE
	u.move_pace = SimUnit.Pace.OWN
	u.move_speed_cap = -1.0
	u.move_single = false

## Cease fire: clears the combat order. A PURSUE (closing on that target)
## ends with it; a GOTO is kept.
func order_cease_fire(u: SimUnit) -> void:
	if not owns(u):
		return
	u.order_target = -1
	u.aim_target = -1
	if u.move_order == SimUnit.Move.PURSUE:
		u.move_order = SimUnit.Move.NONE


## Hold fire (true) or free fire (false). Touches neither order: a unit
## holding fire keeps walking, keeps its target and keeps aiming, it just
## does not shoot. Opportunity fire is held too.
func order_hold_fire(u: SimUnit, hold: bool) -> void:
	if not owns(u):
		return
	u.hold_fire = hold


# --- stepping -----------------------------------------------------------

## Advance one fixed step. Pass DT (the default); other values work but the
## game runs at STEPS_PER_SECOND and determinism assumes the same dt sequence.
func step(dt: float = DT) -> void:
	step_count += 1
	elapsed += dt
	for u in units:
		if not u.destroyed:
			_move_unit(u, dt)
	_update_spotting()
	for u in units:
		if not u.destroyed:
			u.weapon_state.advance(dt)
			_heat_events(u)
	# Every unit picks its shots before any lands, so unit order gives no
	# first-strike advantage; instant shots land at the end of this step.
	for u in units:
		if not u.destroyed:
			_aim_unit(u, dt)
			_fire_unit(u)
	_land_shots()

## Convenience: run whole steps covering `seconds`.
func run(seconds: float) -> void:
	for i in int(round(seconds * STEPS_PER_SECOND)):
		step()

func take_events() -> Array[Dictionary]:
	var out := events
	events = []
	return out

func clear_events() -> void:
	events.clear()


## Speed multiplier from terrain at a ground point.
func terrain_factor(p: Vector2) -> float:
	var slope := clampf(float(ground.slope_at(p.x, p.y)), 0.0, 90.0)
	var sf := lerpf(1.0, SLOPE_MIN_FACTOR, clampf(slope / SLOPE_LIMIT, 0.0, 1.0))
	var depth := maxf(float(ground.water_depth_at(p.x, p.y)), 0.0)
	var wf := maxf(1.0 - depth * WATER_SLOW_PER_METRE, WATER_MIN_FACTOR)
	return sf * wf


func _move_unit(u: SimUnit, dt: float) -> void:
	_drop_dead_target(u)
	var goal := Vector2.ZERO
	var has_goal := false
	# Distance short of the goal at which to stop: 0 for a GOTO (it arrives
	# within ARRIVE_RADIUS), engage_range for a PURSUE.
	var stop_short := 0.0
	var face := false
	var face_heading := u.heading
	var t := get_unit(u.order_target)
	match u.move_order:
		SimUnit.Move.GOTO:
			# The legs follow the path; the combat target only turns the
			# upper body (_aim_unit).
			goal = u.move_point
			has_goal = true
		SimUnit.Move.PURSUE:
			var to_t := t.position - u.position
			if to_t.length_squared() > 1e-8:
				face = true
				face_heading = SimUnit.heading_toward(to_t)
			var engage := u.engage_range()
			var hittable := _can_fire_at(u, t)
			if to_t.length() > engage + ENGAGE_TOLERANCE or not hittable:
				goal = t.position
				has_goal = true
				# Closing to fire. Out of range: stop at the engage range,
				# the distance the weapons are meant to fire from. In
				# range but unable to hit (line of sight blocked, no
				# spotted indirect option): walk the whole way, hoping to
				# find a firing position, but never closer than the
				# weapons' minimum range: driving into a weapon's dead
				# zone cannot open a shot.
				if to_t.length() > engage + ENGAGE_TOLERANCE:
					stop_short = engage
				else:
					stop_short = _min_reach(u)
		_:
			# No movement order: stand, turning to face a combat target.
			if t != null:
				var to_t := t.position - u.position
				if to_t.length_squared() > 1e-8:
					face = true
					face_heading = SimUnit.heading_toward(to_t)

	var remaining := 0.0
	var target_speed := 0.0
	var diff := 0.0
	if has_goal:
		var to_goal := goal - u.position
		remaining = to_goal.length() - stop_short
		if u.move_order == SimUnit.Move.GOTO and to_goal.length() <= ARRIVE_RADIUS:
			_arrive(u)
			has_goal = false
		elif to_goal.length_squared() > 1e-8:
			face = true
			face_heading = SimUnit.heading_toward(to_goal)

	if face and u.can_move():
		diff = wrapf(face_heading - u.heading, -PI, PI)
		var max_turn := u.mobility_turn_rate() * dt
		u.heading = wrapf(u.heading + clampf(diff, -max_turn, max_turn), -PI, PI)
		diff = wrapf(face_heading - u.heading, -PI, PI)

	if not u.can_move() or (face and absf(diff) > TURN_IN_PLACE_ANGLE):
		# Turning in place: the mech plants its feet and does not drift on.
		u.speed = 0.0
		return

	if has_goal:
		# A movement order's pace caps the speed: the cap is already in the
		# unit's own speed terms (leg damage included), so terrain still
		# scales both the cap and the unit's own limit together.
		var limit := u.mobility_speed()
		if u.move_order == SimUnit.Move.GOTO and u.move_speed_cap >= 0.0:
			limit = minf(limit, u.move_speed_cap)
		target_speed = limit * terrain_factor(u.position) * cos(diff)
		# Ease in so we stop at the goal instead of overshooting.
		target_speed = minf(target_speed, sqrt(2.0 * u.acceleration * maxf(remaining, 0.0)) + 0.01)
	if u.speed < target_speed:
		u.speed = minf(u.speed + u.acceleration * dt, target_speed)
	else:
		# Mechs stop quickly: braking is twice as strong as accelerating.
		u.speed = maxf(u.speed - 2.0 * u.acceleration * dt, target_speed)

	var travel := u.speed * dt
	if has_goal:
		# Never pass the goal: no farther than the closest point along the heading
		# (GOTO) or than the engage range (PURSUE). Always along the heading.
		var along := (goal - u.position).dot(u.forward()) - stop_short
		travel = clampf(travel, 0.0, maxf(along, 0.0))
	if travel > 0.0:
		u.position += u.forward() * travel
		u.height = float(ground.height_at(u.position.x, u.position.y))
		_emit({"type": "unit_moved", "unit": u.id, "x": u.position.x, "z": u.position.y,
			"heading": u.heading, "speed": u.speed})
	elif has_goal:
		u.speed = 0.0
	if has_goal and u.move_order == SimUnit.Move.GOTO and u.position.distance_to(goal) <= ARRIVE_RADIUS:
		_arrive(u)

## A combat target that is gone (destroyed, or not a unit of this battle)
## ends the combat order, and a PURSUE with it.
func _drop_dead_target(u: SimUnit) -> void:
	if u.order_target < 0:
		if u.move_order == SimUnit.Move.PURSUE:
			u.move_order = SimUnit.Move.NONE
		return
	var t := get_unit(u.order_target)
	if t == null or t.destroyed:
		order_cease_fire(u)

func _arrive(u: SimUnit) -> void:
	if u.move_order != SimUnit.Move.GOTO:
		return
	u.move_order = SimUnit.Move.NONE
	u.move_pace = SimUnit.Pace.OWN
	u.move_speed_cap = -1.0
	u.move_single = false
	u.speed = 0.0
	_emit({"type": "unit_arrived", "unit": u.id, "x": u.position.x, "z": u.position.y})


## At least one weapon of `u` could fire at `t` from where it stands: in
## reach of the torso (in_torso_reach), in some weapon's range, and allowed
## to shoot at all: line of sight for direct fire, or an indirect weapon
## with the target spotted by the side. Movement uses it to decide whether
## to keep closing (nothing can hit) or hold at the engage range. Reload,
## heat and range are checked by the firing code, not here.
func _can_fire_at(u: SimUnit, t: SimUnit) -> bool:
	if not in_torso_reach(u, t.position):
		return false
	var dist := u.position.distance_to(t.position)
	var los := has_los(u, t)
	for i in u.active_weapons():
		var w: Dictionary = u.weapon_defs[i]
		if bool(w.get("indirect", false)):
			# An indirect weapon needs the target spotted by the side and
			# within its own range: a remembered spot outside the rack's
			# envelope is no shot at all.
			var hi := float(w.max_range)
			if is_spotted(u.side, t) and (dist <= hi or (dist <= hi + ENGAGE_TOLERANCE and los)):
				return true
		elif los:
			# Same tolerance as the firing code's _range_for: a target just
			# outside max_range (or just inside min_range) is still hittable.
			var lo := float(w.min_range)
			var hi := float(w.max_range)
			if dist > hi and dist > hi + ENGAGE_TOLERANCE:
				continue
			if dist < lo and dist < lo - ENGAGE_TOLERANCE:
				continue
			return true
	return false


# --- line of sight and spotting ------------------------------------------

## The firer's eye: the cockpit, COCKPIT_HEIGHT_FRACTION of the unit's
## standing height (its class height, the same number the models are built
## at) above its feet.
func eye_of(u: SimUnit) -> Vector3:
	return u.position_3d() + Vector3.UP * SimUnit.COCKPIT_HEIGHT_FRACTION * SimUnit.CLASS_HEIGHT.get(
		String(u.definition.get("class", "")), SimUnit.DEFAULT_HEIGHT)

## True if a direct-fire shot from `shooter` to `target` has a clear line:
## the straight line from the firer's cockpit to the target's centre mass
## (half its standing height) is clear of the ground. Ground.height_at is
## sampled every LOS_STEP metres and at least LOS_SAMPLES times: cheap, and
## fine enough that no ridge of the shipped terrain hides between samples.
## Water never blocks (it is not height) and units never block.
func has_los(shooter: SimUnit, target: SimUnit) -> bool:
	var from := eye_of(shooter)
	var to := _centre_of_mass(target)
	var flat := Vector2(to.x - from.x, to.z - from.z)
	var length := flat.length()
	if length < LOS_START:
		return true  # closer than the first sample: nothing between to block
	var dir := flat / length
	var climb := to.y - from.y
	var count := maxi(int(ceil((length - LOS_START) / LOS_STEP)), LOS_SAMPLES)
	for i in range(1, count):
		# Samples from LOS_START along the line to just short of the target.
		var d := LOS_START + float(i) * (length - LOS_START) / float(count)
		var p := Vector2(from.x + dir.x * d, from.z + dir.y * d)
		var ray_y := from.y + climb * d / length
		if float(ground.height_at(p.x, p.y)) > ray_y + LOS_MARGIN:
			return false
	return true

## The target's centre of mass: half its standing height above its feet.
func _centre_of_mass(u: SimUnit) -> Vector3:
	return Vector3(u.position.x, u.height + 0.5 * SimUnit.CLASS_HEIGHT.get(
		String(u.definition.get("class", "")), SimUnit.DEFAULT_HEIGHT), u.position.y)

## Closest distance at which at least one working weapon of `u` can reach
## `t`: the smallest of the weapons' minimum ranges. Used so a walk to an
## unreachable target never drives inside every weapon's dead zone.
func _min_reach(u: SimUnit) -> float:
	var best := 0.0
	var first := true
	for i in u.active_weapons():
		if first:
			best = float(u.weapon_defs[i].min_range)
			first = false
		else:
			best = minf(best, float(u.weapon_defs[i].min_range))
	return best

## True if `side` has `target` spotted: a living unit of the side has seen it
## (line of sight within SENSOR_RANGE) at some point since it appeared.
## Sight is remembered: losing sight does not unspot, so the display keeps
## showing the enemy. The cache is `spotted`. A unit from another battle that
## shares a local id is never in `spotted`, so it never reads as spotted.
func is_spotted(side: int, target: SimUnit) -> bool:
	if not owns(target) or target.destroyed:
		return false
	return (spotted.get(side, []) as Array).has(target.id)

## True if a LIVING unit of `side` can see `target` right now: direct line of
## sight within SENSOR_RANGE. Indirect fire needs this, not the remembered
## `spotted` set: a dead or moved-off spotter must not keep a rack firing
## blind through a hill.
func has_sight(side: int, target: SimUnit) -> bool:
	if target == null or not owns(target) or target.destroyed:
		return false
	for observer in units:
		if observer.destroyed or observer.side != side:
			continue
		if observer.position.distance_to(target.position) > SimUnit.SENSOR_RANGE:
			continue
		if has_los(observer, target):
			return true
	return false

## A side's own ids only: a unit from another battle can share an id with a
## local one but is never in `spotted`.
func _spotted_valid(side: int, target: SimUnit) -> bool:
	return owns(target) and not target.destroyed

## Refresh spotting once per step, after movement and before firing: an enemy
## a living unit of the side can see within SENSOR_RANGE becomes spotted,
## once. Emits "spotted" as it happens.
func _update_spotting() -> void:
	for side in [1, 2]:
		var known: Array = spotted.get(side, [])
		for observer in units:
			if observer.destroyed or observer.side != side:
				continue
			for target in units:
				if target.destroyed or target.side == side or known.has(target.id):
					continue
				if observer.position.distance_to(target.position) > SimUnit.SENSOR_RANGE:
					continue
				if has_los(observer, target):
					known.append(target.id)
					_emit({"type": "spotted", "side": side, "unit": target.id})
		spotted[side] = known


# --- firing ------------------------------------------------------------

## Where the torso points now: the legs' heading plus the twist, wrapped.
static func torso_facing(u: SimUnit) -> float:
	return wrapf(u.heading + u.torso_twist, -PI, PI)

## Where mount `i` of `u` points now, the centre of its FIRE_ARC cone. Every
## mount points where the torso does; this is the one place to change if
## arms ever aim on their own.
static func mount_facing(u: SimUnit, _i: int) -> float:
	return torso_facing(u)

## Angle (radians, wrapped to -PI..PI) from `facing` round to ground point
## `p` as seen from `u`; 0 when `p` is on top of the unit.
static func bearing_off(u: SimUnit, p: Vector2, facing: float) -> float:
	var to_p := p - u.position
	if to_p.length() <= 1e-4:
		return 0.0
	return wrapf(SimUnit.heading_toward(to_p) - facing, -PI, PI)

## True if ground point `p` is inside the torso's firing cone right now:
## within FIRE_ARC of torso_facing.
static func in_torso_cone(u: SimUnit, p: Vector2) -> bool:
	return absf(bearing_off(u, p, torso_facing(u))) <= FIRE_ARC

## True if the torso can be brought round onto ground point `p` with the
## legs on their present heading: within TORSO_TWIST_LIMIT + FIRE_ARC of the
## heading. Whether it can fire this step also needs the torso to have come
## round (in_torso_cone).
static func in_torso_reach(u: SimUnit, p: Vector2) -> bool:
	return absf(bearing_off(u, p, u.heading)) <= TORSO_TWIST_LIMIT + FIRE_ARC

## Pick what the upper body aims at this step (SimUnit.aim_target) and turn
## it (SimUnit.torso_twist). The combat target if there is one; else, under a
## GOTO, an enemy of opportunity (_opportunity_target). Standing with no
## combat order it aims at nothing, as before. The twist turns at the unit's
## turn rate toward the aim bearing, no farther than TORSO_TWIST_LIMIT either
## side of the heading, and back to straight ahead with nothing to aim at.
## The side the torso takes for a target past the limit is twist_toward's.
## It never moves the legs.
func _aim_unit(u: SimUnit, dt: float) -> void:
	_drop_dead_target(u)
	u.aim_target = u.order_target
	if u.aim_target < 0 and u.move_order == SimUnit.Move.GOTO:
		u.aim_target = _opportunity_target(u)
	u.torso_twist = turned_twist(u, get_unit(u.aim_target), dt)

## The twist `u` has after turning `seconds` at its turn rate toward
## `target` (null: back to straight ahead), within TORSO_TWIST_LIMIT. The
## battle's own aiming, and the LAN joiner's guess between state packets.
static func turned_twist(u: SimUnit, target: SimUnit, seconds: float) -> float:
	var want := 0.0
	if target != null and not target.destroyed and u.position.distance_squared_to(target.position) > 1e-8:
		want = twist_toward(bearing_off(u, target.position, u.heading), u.torso_twist)
	return clampf(move_toward(u.torso_twist, want, u.turn_rate * maxf(seconds, 0.0)),
		-TORSO_TWIST_LIMIT, TORSO_TWIST_LIMIT)

## The twist to turn toward for a target `rel` radians off the legs' heading
## (+ = left), from the current `twist`. Within the limit: straight at it.
## Past it, one of the two limits:
##   - the one on the current side if the target is inside its cone there;
##   - else the other one if the target is inside its cone there (a target
##     in reach is never left outside the cone);
##   - else (out of reach) the limit nearer the target, the current side
##     winning unless the other is nearer by more than TORSO_SIDE_HYSTERESIS.
## `limit` and `arc` default to the battle's constants; tests pass others.
static func twist_toward(rel: float, twist: float, limit: float = TORSO_TWIST_LIMIT,
		arc: float = FIRE_ARC) -> float:
	rel = wrapf(rel, -PI, PI)
	if absf(rel) <= limit:
		return rel
	var side := signf(twist) if absf(twist) > 1e-9 else signf(rel)
	var here := side * limit
	var there := -here
	var d_here := absf(wrapf(rel - here, -PI, PI))
	var d_there := absf(wrapf(rel - there, -PI, PI))
	if d_here <= arc:
		return here
	if d_there <= arc:
		return there
	return there if d_there < d_here - TORSO_SIDE_HYSTERESIS else here

## The enemy a unit with no combat order fires at as it passes: spotted,
## living, and one a working weapon can hit with the torso brought round
## (can_hit_now: torso reach, minimum and maximum range, line of sight or a
## live spotter, as _fire_unit decides). An enemy no weapon can hit, say
## inside every rack's minimum range, is passed over for the next one. One
## already inside the torso's firing cone (in_torso_cone) comes first, so a
## unit keeps shooting what it is pointed at instead of turning away; then
## the nearest, ties by id. Reload and heat do not count. -1 for none.
func _opportunity_target(u: SimUnit) -> int:
	var best := -1
	var best_d := INF
	var best_in_cone := false
	for e in units:
		if e.destroyed or e.side == u.side or not is_spotted(u.side, e):
			continue
		var d := u.position.distance_squared_to(e.position)
		var cone := in_torso_cone(u, e.position)
		if best_in_cone and not cone:
			continue
		if (cone and not best_in_cone) or d < best_d:
			if can_hit_now(u, e):
				best_d = d
				best = e.id
				best_in_cone = cone
	return best

## True if some working weapon of `u` could fire at `t` from where it is by
## the firing rules (_shot_mode), with the legs on their present heading:
## the target is in torso reach (in_torso_reach), though the torso may still
## have to come round before it fires. Reload and heat aside.
func can_hit_now(u: SimUnit, t: SimUnit) -> bool:
	if not owns(u) or not owns(t) or u.destroyed or t.destroyed:
		return false
	if not in_torso_reach(u, t.position):
		return false
	var dist := u.position.distance_to(t.position)
	var los := has_los(u, t)
	for i in u.active_weapons():
		if _shot_mode(u, t, i, dist, los) != SHOT_NONE:
			return true
	return false

## How mount `i` of `u` could fire at `t` at `dist` (arc checked by the caller,
## reload and heat aside): SHOT_NONE, SHOT_DIRECT or SHOT_INDIRECT. Direct
## fire needs line of sight and the range limits (with ENGAGE_TOLERANCE). An
## indirect weapon with line of sight fires directly; without, it needs a
## living spotter with current sight and the target inside its own limits.
func _shot_mode(u: SimUnit, t: SimUnit, i: int, dist: float, los: bool) -> int:
	var w: Dictionary = u.weapon_defs[i]
	var lo := float(w.min_range)
	var hi := float(w.max_range)
	var d := _range_for(w, dist)
	if d < lo or d > hi:
		return SHOT_NONE
	if los:
		return SHOT_DIRECT
	if not bool(w.get("indirect", false)):
		return SHOT_NONE
	# Indirect fire needs a living observer with current sight, not a
	# remembered spot (the step's spotting pass ran before firing), and the
	# target inside the rack's own envelope.
	if dist > hi or dist < lo or not has_sight(u.side, t):
		return SHOT_NONE
	return SHOT_INDIRECT

## Fire every working, ready mount that has the aim target (_aim_unit: the
## combat target, or an enemy of opportunity on the move) in range, once the
## target is inside the mount's FIRE_ARC cone (mount_facing: where the torso
## points, not the legs). The torso turns at turn_rate (_aim_unit), so a
## target well off to the side waits for it to come round. Movement never
## waits for this and firing never slows it. Direct-fire weapons also need
## line of sight.
## An indirect weapon (data flag `indirect`) fires at a target its side has
## spotted even without line of sight, but only while a living unit of the
## side can still see it (SimUnit.SENSOR_RANGE, current sight), at
## Accuracy.INDIRECT_PENALTY of the hit chance. A rack with a clear line of
## sight fires directly, at full accuracy.
func _fire_unit(u: SimUnit) -> void:
	if u.hold_fire:
		return
	var t := get_unit(u.aim_target)
	if t == null or t.destroyed:
		return
	var dist := u.position.distance_to(t.position)
	var los := false
	var los_known := false
	for i in u.active_weapons():
		if absf(bearing_off(u, t.position, mount_facing(u, i))) > FIRE_ARC:
			continue
		if not los_known:
			# Only once some mount bears: the sight line is the costly part.
			los = has_los(u, t)
			los_known = true
		var w: Dictionary = u.weapon_defs[i]
		var d := _range_for(w, dist)
		var mode := _shot_mode(u, t, i, dist, los)
		if mode == SHOT_NONE:
			continue
		var indirect := mode == SHOT_INDIRECT
		if not u.weapon_state.can_fire(i, d):
			continue
		u.weapon_state.fire(i, d)
		var n := int(w.shots_per_salvo)
		var chance := Accuracy.hit_chance(w, d, t.speed)
		if indirect:
			chance *= Accuracy.INDIRECT_PENALTY
		var travel := 0.0 if float(w.projectile_speed) <= 0.0 else dist / float(w.projectile_speed)
		_emit({"type": "weapon_fired", "unit": u.id, "mount": i, "weapon": String(u.weapons[i].weapon_id),
			"location": String(u.weapons[i].location), "target": t.id, "shots": n,
			"distance": dist, "chance": chance, "travel_time": travel, "twist": u.torso_twist})
		for s in n:
			shots.append({"unit": u.id, "target": t.id, "mount": i, "weapon": String(u.weapons[i].weapon_id),
				"damage": float(w.damage), "from": u.position, "fired_at": elapsed,
				"land_at": elapsed + travel, "hit": rng.randf() < chance})
		_heat_events(u)

## `dist` moved onto the weapon's range limits when it is within
## ENGAGE_TOLERANCE outside them; otherwise unchanged.
static func _range_for(w: Dictionary, dist: float) -> float:
	var lo := float(w.min_range)
	var hi := float(w.max_range)
	if dist > hi and dist <= hi + ENGAGE_TOLERANCE:
		return hi
	if dist < lo and dist >= lo - ENGAGE_TOLERANCE:
		return lo
	return dist

## Land every shot due by now, in the order fired. A hit goes through
## apply_hit from where it was fired; a shot whose target died in flight misses.
func _land_shots() -> void:
	var still: Array[Dictionary] = []
	var due: Array[Dictionary] = []
	for s in shots:
		if s.land_at <= elapsed + 1e-9:
			due.append(s)
		else:
			still.append(s)
	shots = still
	for s in due:
		var t := get_unit(s.target)
		var base := {"unit": s.unit, "target": s.target, "mount": s.mount, "weapon": s.weapon,
			"flight_time": elapsed - s.fired_at}
		if t.destroyed or not s.hit:
			base["type"] = "shot_missed"
			base["reason"] = "target_destroyed" if t.destroyed else "missed"
			_emit(base)
			continue
		base["type"] = "shot_landed"
		base["damage"] = s.damage
		_emit(base)
		apply_hit(t, s.damage, s.from, s.unit)

## Heat events: crossing a HEAT_THRESHOLDS level either way, overheating, and
## recovering. Called after cooling and after each salvo.
func _heat_events(u: SimUnit) -> void:
	var heat := u.heat()
	var level := 0
	for f in HEAT_THRESHOLDS:
		if heat > f * u.heat_capacity():
			level += 1
	if level != u.heat_level:
		var rising := level > u.heat_level
		# The threshold farthest along the way it moved.
		var crossed := HEAT_THRESHOLDS[level - 1] if rising else HEAT_THRESHOLDS[level]
		_emit({"type": "heat_level", "unit": u.id, "heat": heat, "threshold": crossed,
			"level": level, "rising": rising})
		u.heat_level = level
	if u.is_overheated() != u.was_overheated:
		u.was_overheated = u.is_overheated()
		_emit({"type": "overheated" if u.was_overheated else "heat_recovered", "unit": u.id, "heat": heat})


# --- damage -------------------------------------------------------------

## A hit for `damage` on `target`, fired from `from_position` (Vector2 x,z or
## Vector3 world). Picks the location from the arc (taken from the target's
## torso direction, torso_facing, not its legs) and the battle generator.
## `source_id` (optional) is the firing unit's id, copied into the events.
## Returns the location rolled, or "" if the target was already destroyed.
func apply_hit(target: SimUnit, damage: float, from_position, source_id: int = -1) -> String:
	if not owns(target) or target.destroyed or damage <= 0.0:
		return ""
	var from_xz: Vector2 = from_position if from_position is Vector2 else Vector2(from_position.x, from_position.z)
	# The arc is read off where the torso points: the table's locations are
	# mostly the upper body, and a turned torso shows its side.
	var arc := HitTable.arc_for(target.position, torso_facing(target), from_xz)
	var loc := HitTable.roll(arc, rng)
	damage_location(target, loc, damage, arc, source_id)
	return loc

## Put `damage` on one location. Armour first, then structure. A hit on an
## already destroyed arm or leg lands on the torso instead. Damage beyond what
## the location can take (the hit that destroys it) is lost, not carried on.
## Emits one "hit" event. Ignores units not in this battle. A hit with a
## `source_id` records when that unit last hit the target (SimUnit.hit_by).
func damage_location(target: SimUnit, loc: String, damage: float, arc: String = "", source_id: int = -1) -> void:
	if not owns(target) or target.destroyed or damage <= 0.0 or loc not in SimUnit.LOCATIONS:
		return
	var aimed := loc
	if target.is_part_destroyed(loc):
		loc = "torso"
	if source_id >= 0 and source_id != target.id and get_unit(source_id) != null:
		target.hit_by[source_id] = elapsed
	var to_armour := minf(damage, target.armour[loc])
	target.armour[loc] -= to_armour
	var to_structure := minf(damage - to_armour, target.structure[loc])
	target.structure[loc] -= to_structure
	_emit({"type": "hit", "unit": target.id, "location": loc, "aimed": aimed, "arc": arc, "source": source_id,
		"damage": to_armour + to_structure, "armour_damage": to_armour,
		"structure_damage": to_structure, "excess": damage - to_armour - to_structure,
		"armour_left": target.armour[loc], "structure_left": target.structure[loc]})
	if target.structure[loc] <= 0.0:
		_destroy_part(target, loc)

func _destroy_part(u: SimUnit, loc: String) -> void:
	u.destroyed_parts[loc] = true
	var lost: Array = (u.weapons_at[loc] as Array).duplicate()
	_emit({"type": "part_destroyed", "unit": u.id, "location": loc, "weapons_lost": lost})
	if loc == "torso" or loc == "head":
		u.destroyed = true
		u.speed = 0.0
		order_stop(u)
		order_cease_fire(u)
		u.torso_twist = 0.0
		_emit({"type": "unit_destroyed", "unit": u.id, "cause": loc})
	elif loc in SimUnit.LEGS and u.legs_lost() == 2:
		u.speed = 0.0
		_emit({"type": "unit_immobilized", "unit": u.id})

func _emit(e: Dictionary) -> void:
	e["step"] = step_count
	events.append(e)
