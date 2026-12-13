extends RefCounted
## Shared unit and weapon definitions (in the data/README.md format) and test
## grounds for the sim tests.

static func mech_def() -> Dictionary:
	return {
		"id": "test_mech",
		"display_name": "Test Mech",
		"class": "medium",
		"mass": 50,
		"top_speed": 10.0,
		"turn_rate": PI / 2.0,  # 90 degrees a second
		"heat_capacity": 40.0,
		"cooling_per_second": 4.0,
		"locations": {
			"head": {"armour": 6, "structure": 3},
			"torso": {"armour": 30, "structure": 20},
			"arm_left": {"armour": 12, "structure": 8},
			"arm_right": {"armour": 12, "structure": 8},
			"leg_left": {"armour": 16, "structure": 10},
			"leg_right": {"armour": 16, "structure": 10},
		},
		"weapon_mounts": [
			{"weapon_id": "cannon", "location": "arm_left"},
			{"weapon_id": "laser", "location": "arm_left"},
			{"weapon_id": "rockets", "location": "arm_right"},
			{"weapon_id": "gun", "location": "torso"},
		],
	}

## Weapons for mech_def. Small damage so the movement tests are not about
## killing; every optimal range is 120 m, so the engage range is 120 m.
static func weapons() -> Dictionary:
	return {
		"cannon": _weapon(2, 2, 2.0, 0, 120, 300, 600, 1),
		"laser": _weapon(1, 1, 1.0, 0, 120, 250, 0, 1),
		"rockets": _weapon(1, 1, 3.0, 20, 120, 200, 200, 3),
		"arc_rack": _weapon(1, 1, 3.0, 20, 120, 400, 200, 3).merged({"indirect": true}),
		"gun": _weapon(1, 1, 1.0, 0, 120, 150, 500, 1),
		"scout_gun": _weapon(3, 2, 1.0, 0, 90, 200, 0, 1),
		"touch": _weapon(1, 0, 1.0, 0, 0.25, 1.0, 0, 1),
	}

static func _weapon(damage, heat, reload, lo, opt, hi, speed, shots) -> Dictionary:
	return {"kind": "ballistic", "display_name": "test", "damage": damage, "heat_per_shot": heat,
		"reload_time": reload, "min_range": lo, "optimal_range": opt, "max_range": hi,
		"projectile_speed": speed, "shots_per_salvo": shots}

## A battle that knows the fixture weapons.
static func battle(seed_value: int = 1, ground: Object = null) -> Battle:
	return Battle.new(seed_value, weapons(), ground)

## Flat ground with a sloped band and a pond, by x.
class StripGround extends Ground:
	var slope_deg := 0.0
	var depth := 0.0
	func slope_at(_x: float, _z: float) -> float:
		return slope_deg
	func water_depth_at(_x: float, _z: float) -> float:
		return depth
