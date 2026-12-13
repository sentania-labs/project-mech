class_name HitTable
extends RefCounted
## Which location a hit lands on, by the arc the shot comes from relative to
## the target's facing. Weights are relative chances per arc.

const LOCATIONS: Array[String] = ["head", "torso", "arm_left", "arm_right", "leg_left", "leg_right"]

## Front arc: within FRONT_HALF_ANGLE of straight ahead. Rear arc: within
## REAR_HALF_ANGLE of straight behind. Everything else is left or right side.
const FRONT_HALF_ANGLE := 60.0
const REAR_HALF_ANGLE := 45.0

const TABLE := {
	"front": {"head": 6, "torso": 40, "arm_left": 15, "arm_right": 15, "leg_left": 12, "leg_right": 12},
	"rear": {"head": 2, "torso": 56, "arm_left": 6, "arm_right": 6, "leg_left": 15, "leg_right": 15},
	"left": {"head": 4, "torso": 30, "arm_left": 30, "arm_right": 4, "leg_left": 28, "leg_right": 4},
	"right": {"head": 4, "torso": 30, "arm_left": 4, "arm_right": 30, "leg_left": 4, "leg_right": 28},
}

## Arc of a shot fired from `from_xz` at a unit at `target_xz` with `heading`
## (radians, see SimUnit.heading). Returns "front", "rear", "left" or "right".
static func arc_for(target_xz: Vector2, heading: float, from_xz: Vector2) -> String:
	var to_shooter := from_xz - target_xz
	if to_shooter.length_squared() < 1e-8:
		return "front"
	var fwd := SimUnit.forward_for(heading)
	var right := SimUnit.right_for(heading)
	var ang := rad_to_deg(atan2(to_shooter.dot(right), to_shooter.dot(fwd)))  # 0 = ahead, +90 = right
	if absf(ang) <= FRONT_HALF_ANGLE:
		return "front"
	if absf(ang) >= 180.0 - REAR_HALF_ANGLE:
		return "rear"
	return "right" if ang > 0.0 else "left"

## Roll a location for `arc` using the battle's generator.
static func roll(arc: String, rng: RandomNumberGenerator) -> String:
	var row: Dictionary = TABLE[arc]
	var total := 0
	for loc in LOCATIONS:
		total += int(row[loc])
	var r := rng.randi_range(0, total - 1)
	for loc in LOCATIONS:
		r -= int(row[loc])
		if r < 0:
			return loc
	return "torso"
