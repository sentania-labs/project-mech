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

## A unit fires only at a target within this angle of its heading.
const FIRE_ARC := deg_to_rad(30.0)
## Heat events fire when heat crosses these fractions of heat capacity.
const HEAT_THRESHOLDS: Array[float] = [0.5, 0.75, 1.0]

var rng := RandomNumberGenerator.new()
var ground: Object
## Weapon definitions keyed by id, as data/loader.gd returns them.
var weapon_catalog: Dictionary = {}
## Shots in flight, oldest first. Each: {unit, target, mount, weapon, damage,
## from (Vector2), fired_at, land_at (seconds), hit (bool)}. Display code may
## read it to draw projectiles.
var shots: Array[Dictionary] = []
var units: Array[SimUnit] = []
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

func order_move(u: SimUnit, point: Vector2) -> void:
	if not owns(u) or u.destroyed:
		return
	u.order = SimUnit.Order.MOVE
	u.order_point = point
	u.order_target = -1

func order_attack(u: SimUnit, target: SimUnit) -> void:
	if not owns(u) or not owns(target) or u.destroyed or target.destroyed or target == u:
		return
	u.order = SimUnit.Order.ATTACK
	u.order_target = target.id

func order_stop(u: SimUnit) -> void:
	if not owns(u):
		return
	u.order = SimUnit.Order.STOP
	u.order_target = -1


# --- stepping -----------------------------------------------------------

## Advance one fixed step. Pass DT (the default); other values work but the
## game runs at STEPS_PER_SECOND and determinism assumes the same dt sequence.
func step(dt: float = DT) -> void:
	step_count += 1
	elapsed += dt
	for u in units:
		if not u.destroyed:
			_move_unit(u, dt)
	for u in units:
		if not u.destroyed:
			u.weapon_state.advance(dt)
			_heat_events(u)
	# Every unit picks its shots before any lands, so unit order gives no
	# first-strike advantage; instant shots land at the end of this step.
	for u in units:
		if not u.destroyed:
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
	var goal := Vector2.ZERO
	var has_goal := false
	# Distance short of the goal at which to stop: 0 for a move (it arrives
	# within ARRIVE_RADIUS), engage_range for an attack.
	var stop_short := 0.0
	var face := false
	var face_heading := u.heading
	match u.order:
		SimUnit.Order.MOVE:
			goal = u.order_point
			has_goal = true
		SimUnit.Order.ATTACK:
			var t := get_unit(u.order_target)
			if t == null or t.destroyed:
				order_stop(u)
			else:
				var to_t := t.position - u.position
				if to_t.length_squared() > 1e-8:
					face = true
					face_heading = SimUnit.heading_toward(to_t)
				var engage := u.engage_range()
				if to_t.length() > engage + ENGAGE_TOLERANCE:
					goal = t.position
					has_goal = true
					stop_short = engage

	var remaining := 0.0
	var target_speed := 0.0
	var diff := 0.0
	if has_goal:
		var to_goal := goal - u.position
		remaining = to_goal.length() - stop_short
		if u.order == SimUnit.Order.MOVE and to_goal.length() <= ARRIVE_RADIUS:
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
		target_speed = u.mobility_speed() * terrain_factor(u.position) * cos(diff)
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
		# (move) or than the engage range (attack). Always along the heading.
		var along := (goal - u.position).dot(u.forward()) - stop_short
		travel = clampf(travel, 0.0, maxf(along, 0.0))
	if travel > 0.0:
		u.position += u.forward() * travel
		u.height = float(ground.height_at(u.position.x, u.position.y))
		_emit({"type": "unit_moved", "unit": u.id, "x": u.position.x, "z": u.position.y,
			"heading": u.heading, "speed": u.speed})
	elif has_goal:
		u.speed = 0.0
	if has_goal and u.order == SimUnit.Order.MOVE and u.position.distance_to(goal) <= ARRIVE_RADIUS:
		_arrive(u)

func _arrive(u: SimUnit) -> void:
	if u.order != SimUnit.Order.MOVE:
		return
	u.order = SimUnit.Order.STOP
	u.speed = 0.0
	_emit({"type": "unit_arrived", "unit": u.id, "x": u.position.x, "z": u.position.y})


# --- firing ------------------------------------------------------------

## Under an attack order, fire every working, ready mount that has the target
## in range, once the target is inside FIRE_ARC of the heading.
func _fire_unit(u: SimUnit) -> void:
	if u.order != SimUnit.Order.ATTACK:
		return
	var t := get_unit(u.order_target)
	if t == null or t.destroyed:
		return
	var to_t := t.position - u.position
	var dist := to_t.length()
	if dist > 1e-4 and absf(wrapf(SimUnit.heading_toward(to_t) - u.heading, -PI, PI)) > FIRE_ARC:
		return
	for i in u.active_weapons():
		var w: Dictionary = u.weapon_defs[i]
		var d := _range_for(w, dist)
		if not u.weapon_state.can_fire(i, d):
			continue
		u.weapon_state.fire(i, d)
		var n := int(w.shots_per_salvo)
		var chance := Accuracy.hit_chance(w, d, t.speed)
		var travel := 0.0 if float(w.projectile_speed) <= 0.0 else dist / float(w.projectile_speed)
		_emit({"type": "weapon_fired", "unit": u.id, "mount": i, "weapon": String(u.weapons[i].weapon_id),
			"location": String(u.weapons[i].location), "target": t.id, "shots": n,
			"distance": dist, "chance": chance, "travel_time": travel})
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
## Vector3 world). Picks the location from the arc and the battle generator.
## `source_id` (optional) is the firing unit's id, copied into the events.
## Returns the location rolled, or "" if the target was already destroyed.
func apply_hit(target: SimUnit, damage: float, from_position, source_id: int = -1) -> String:
	if not owns(target) or target.destroyed or damage <= 0.0:
		return ""
	var from_xz: Vector2 = from_position if from_position is Vector2 else Vector2(from_position.x, from_position.z)
	var arc := HitTable.arc_for(target.position, target.heading, from_xz)
	var loc := HitTable.roll(arc, rng)
	damage_location(target, loc, damage, arc, source_id)
	return loc

## Put `damage` on one location. Armour first, then structure. A hit on an
## already destroyed arm or leg lands on the torso instead. Damage beyond what
## the location can take (the hit that destroys it) is lost, not carried on.
## Emits one "hit" event. Ignores units not in this battle.
func damage_location(target: SimUnit, loc: String, damage: float, arc: String = "", source_id: int = -1) -> void:
	if not owns(target) or target.destroyed or damage <= 0.0 or loc not in SimUnit.LOCATIONS:
		return
	var aimed := loc
	if target.is_part_destroyed(loc):
		loc = "torso"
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
		_emit({"type": "unit_destroyed", "unit": u.id, "cause": loc})
	elif loc in SimUnit.LEGS and u.legs_lost() == 2:
		u.speed = 0.0
		_emit({"type": "unit_immobilized", "unit": u.id})

func _emit(e: Dictionary) -> void:
	e["step"] = step_count
	events.append(e)
