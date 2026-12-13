extends RefCounted
## Shared unit definitions and test grounds for the sim tests.

static func mech_def() -> Dictionary:
	return {
		"id": "test_mech",
		"max_speed": 10.0,
		"turn_rate": 90.0,
		"acceleration": 5.0,
		"engage_range": 120.0,
		"armour": {"head": 6, "torso": 30, "arm_left": 12, "arm_right": 12, "leg_left": 16, "leg_right": 16},
		"structure": {"head": 3, "torso": 20, "arm_left": 8, "arm_right": 8, "leg_left": 10, "leg_right": 10},
		"weapons": [
			{"id": "cannon", "location": "arm_left"},
			{"id": "laser", "location": "arm_left"},
			{"id": "rockets", "location": "arm_right"},
			{"id": "gun", "location": "torso"},
		],
	}

## Flat ground with a sloped band and a pond, by x.
class StripGround extends Ground:
	var slope_deg := 0.0
	var depth := 0.0
	func slope_at(_x: float, _z: float) -> float:
		return slope_deg
	func water_depth_at(_x: float, _z: float) -> float:
		return depth
