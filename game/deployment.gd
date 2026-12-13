class_name Deployment
extends RefCounted
## Where each side's four units start on the battlefield: a line of units on
## open, dry, gentle ground at each end of the map, facing the other side.
## Deterministic: the same ground always gives the same places.

const CLASSES: Array[String] = ["light", "medium", "heavy", "assault"]
## Nominal centre of each side's line (x, z in metres).
const LINE_CENTRE := {1: Vector2(-20.0, 300.0), 2: Vector2(-110.0, -260.0)}
## Spacing between units along a line, metres.
const SPACING := 40.0
## A start point must be dry and no steeper than this (degrees).
const MAX_SLOPE := 12.0
## Units start at least this far apart (metres).
const MIN_GAP := 25.0
## How far from its nominal point a unit may be moved to find good ground.
const SEARCH_RADIUS := 120.0
const SEARCH_STEP := 5.0


## Adds the eight units to `b`: side one the `_01` mechs, side two the `_02`.
## Returns the units added, in order (side one light..assault, then side two).
static func deploy(b: Battle, unit_defs: Dictionary) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	var taken: Array[Vector2] = []
	for side in [1, 2]:
		var centre: Vector2 = LINE_CENTRE[side]
		var enemy_centre: Vector2 = LINE_CENTRE[3 - side]
		var facing := SimUnit.heading_toward(enemy_centre - centre)
		var along := SimUnit.right_for(facing)
		for i in CLASSES.size():
			var nominal := centre + along * (i - (CLASSES.size() - 1) / 2.0) * SPACING
			var p := find_spot(b.ground, nominal, taken)
			taken.append(p)
			var def: Dictionary = unit_defs["%s_0%d" % [CLASSES[i], side]]
			var u := b.add_unit(def, side, p, SimUnit.heading_toward(enemy_centre - p))
			if u != null:
				out.append(u)
	return out


## True if a unit may start at `p`.
static func is_good_ground(ground: Object, p: Vector2) -> bool:
	return float(ground.water_depth_at(p.x, p.y)) <= 0.0 and float(ground.slope_at(p.x, p.y)) <= MAX_SLOPE


## The nearest good point to `nominal` (searched outward in rings) that is at
## least MIN_GAP from every point in `taken`. Falls back to `nominal`.
static func find_spot(ground: Object, nominal: Vector2, taken: Array[Vector2]) -> Vector2:
	var r := 0.0
	while r <= SEARCH_RADIUS:
		var count := maxi(1, int(TAU * r / SEARCH_STEP))
		for k in count:
			var p := nominal + Vector2.from_angle(TAU * k / count) * r
			if is_good_ground(ground, p) and _clear_of(p, taken):
				return p
		r += SEARCH_STEP
	return nominal


static func _clear_of(p: Vector2, taken: Array[Vector2]) -> bool:
	for q in taken:
		if p.distance_to(q) < MIN_GAP:
			return false
	return true
