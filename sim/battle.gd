class_name Battle
extends RefCounted
## The battle simulation. Advance it with step() at STEPS_PER_SECOND.
## Deterministic: no wall clock, all randomness from `rng`, seeded at creation.
## See sim/README.md for the definition keys, Ground interface and events.

const STEPS_PER_SECOND := 30
const DT := 1.0 / STEPS_PER_SECOND

## Within this distance (m) a move order counts as arrived.
const ARRIVE_RADIUS := 0.5
## Turn in place (no forward motion) while facing more than this far off course.
const TURN_IN_PLACE_ANGLE := deg_to_rad(45.0)

## Terrain speed rules. Speed factor = slope factor * water factor.
## Slope: 1 at level, falling linearly to SLOPE_MIN_FACTOR at SLOPE_LIMIT degrees.
const SLOPE_LIMIT := 50.0
const SLOPE_MIN_FACTOR := 0.15
## Water: loses WATER_SLOW_PER_METRE per metre of depth, floored at WATER_MIN_FACTOR.
const WATER_SLOW_PER_METRE := 0.25
const WATER_MIN_FACTOR := 0.35

var rng := RandomNumberGenerator.new()
var ground: Object
var units: Array[SimUnit] = []
## Steps taken so far. Events carry the step they happened on.
var step_count := 0
## What happened, oldest first. Display code reads it, then calls take_events()
## or clear_events(). Each event is a Dictionary with at least "type" and "step".
var events: Array[Dictionary] = []


func _init(seed_value: int = 0, ground_provider: Object = null) -> void:
	rng.seed = seed_value
	ground = ground_provider if ground_provider != null else Ground.new()


## Add a unit. `facing` is a heading in radians (see SimUnit.heading).
func add_unit(definition: Dictionary, side: int, pos: Vector2, facing: float = 0.0) -> SimUnit:
	var u := SimUnit.new(definition, side, pos, facing)
	u.id = units.size()
	u.height = ground.height_at(pos.x, pos.y)
	units.append(u)
	return u

func get_unit(unit_id: int) -> SimUnit:
	if unit_id < 0 or unit_id >= units.size():
		return null
	return units[unit_id]

func time() -> float:
	return step_count * DT


# --- orders -------------------------------------------------------------

func order_move(u: SimUnit, point: Vector2) -> void:
	if u.destroyed:
		return
	u.order = SimUnit.Order.MOVE
	u.order_point = point
	u.order_target = -1

func order_attack(u: SimUnit, target: SimUnit) -> void:
	if u.destroyed or target == null or target.destroyed or target == u:
		return
	u.order = SimUnit.Order.ATTACK
	u.order_target = target.id

func order_stop(u: SimUnit) -> void:
	u.order = SimUnit.Order.STOP
	u.order_target = -1


# --- stepping -----------------------------------------------------------

## Advance one fixed step. Pass DT (the default); other values work but the
## game runs at STEPS_PER_SECOND and determinism assumes the same dt sequence.
func step(dt: float = DT) -> void:
	step_count += 1
	for u in units:
		if not u.destroyed:
			_move_unit(u, dt)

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
				if to_t.length() > u.engage_range:
					goal = t.position
					has_goal = true

	var dist := 0.0
	var target_speed := 0.0
	var diff := 0.0
	if has_goal:
		var to_goal := goal - u.position
		dist = to_goal.length()
		if dist <= ARRIVE_RADIUS:
			_arrive(u)
			has_goal = false
		else:
			face = true
			face_heading = SimUnit.heading_toward(to_goal)

	if face and u.can_move():
		diff = wrapf(face_heading - u.heading, -PI, PI)
		var max_turn := u.mobility_turn_rate() * dt
		u.heading = wrapf(u.heading + clampf(diff, -max_turn, max_turn), -PI, PI)
		diff = wrapf(face_heading - u.heading, -PI, PI)

	if has_goal and u.can_move() and absf(diff) <= TURN_IN_PLACE_ANGLE:
		target_speed = u.mobility_speed() * terrain_factor(u.position) * cos(diff)
		# Ease in so we stop on the point instead of overshooting.
		target_speed = minf(target_speed, sqrt(2.0 * u.acceleration * maxf(dist - ARRIVE_RADIUS * 0.5, 0.0)) + 0.01)
	if not u.can_move():
		u.speed = 0.0
	elif u.speed < target_speed:
		u.speed = minf(u.speed + u.acceleration * dt, target_speed)
	else:
		# Mechs stop quickly: braking is twice as strong as accelerating.
		u.speed = maxf(u.speed - 2.0 * u.acceleration * dt, target_speed)

	if u.speed > 0.0:
		var travel := u.speed * dt
		if has_goal and travel >= dist and u.order == SimUnit.Order.MOVE:
			u.position = goal
		else:
			u.position += u.forward() * travel
		u.height = float(ground.height_at(u.position.x, u.position.y))
		_emit({"type": "unit_moved", "unit": u.id, "x": u.position.x, "z": u.position.y,
			"heading": u.heading, "speed": u.speed})
		if has_goal and u.order == SimUnit.Order.MOVE and u.position.distance_to(goal) <= ARRIVE_RADIUS:
			_arrive(u)

func _arrive(u: SimUnit) -> void:
	if u.order != SimUnit.Order.MOVE:
		return
	u.order = SimUnit.Order.STOP
	u.speed = 0.0
	_emit({"type": "unit_arrived", "unit": u.id, "x": u.position.x, "z": u.position.y})


# --- damage -------------------------------------------------------------

## A hit for `damage` on `target`, fired from `from_position` (Vector2 x,z or
## Vector3 world). Picks the location from the arc and the battle generator.
## `source_id` (optional) is the firing unit's id, copied into the events.
## Returns the location rolled, or "" if the target was already destroyed.
func apply_hit(target: SimUnit, damage: float, from_position, source_id: int = -1) -> String:
	if target == null or target.destroyed or damage <= 0.0:
		return ""
	var from_xz: Vector2 = from_position if from_position is Vector2 else Vector2(from_position.x, from_position.z)
	var arc := HitTable.arc_for(target.position, target.heading, from_xz)
	var loc := HitTable.roll(arc, rng)
	damage_location(target, loc, damage, arc, source_id)
	return loc

## Put `damage` on one location. Armour first, then structure. Damage to a
## destroyed limb, and damage left over after a limb is destroyed, goes to
## the torso. Emits a "hit" event per location that took damage.
func damage_location(target: SimUnit, loc: String, damage: float, arc: String = "", source_id: int = -1) -> void:
	var remaining := damage
	var aimed := loc
	while remaining > 0.0 and not target.destroyed:
		if target.is_part_destroyed(loc):
			if loc in SimUnit.ARMS or loc in SimUnit.LEGS:
				loc = "torso"
				continue
			return
		var to_armour := minf(remaining, target.armour[loc])
		target.armour[loc] -= to_armour
		remaining -= to_armour
		var to_structure := minf(remaining, target.structure[loc])
		target.structure[loc] -= to_structure
		remaining -= to_structure
		_emit({"type": "hit", "unit": target.id, "location": loc, "aimed": aimed, "arc": arc, "source": source_id,
			"damage": to_armour + to_structure, "armour_damage": to_armour,
			"structure_damage": to_structure, "armour_left": target.armour[loc],
			"structure_left": target.structure[loc]})
		if target.structure[loc] <= 0.0:
			_destroy_part(target, loc)
		if loc == "torso" or loc == "head":
			return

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
