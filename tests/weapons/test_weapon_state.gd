extends TestCase

const DataLoader = preload("res://data/loader.gd")
const WeaponState = preload("res://sim/weapons/weapon_state.gd")


func test_reload_and_heat_are_tracked_per_unit() -> void:
	var state := _make_state()
	var other := _make_state()
	check_eq(state.get_heat(), 0.0, "initial heat")
	check_eq(state.fire(0, 50.0), 9.0, "three shots deal nine damage")
	check_eq(state.get_heat(), 9.0, "three shots add nine heat")
	check_eq(state.fire(0, 50.0), 0.0, "reload blocks repeated firing")
	check_eq(state.get_heat(), 9.0, "blocked shots add no heat")
	check(state.can_fire(1, 50.0), "a second mount with the same weapon has its own timer")
	check(other.can_fire(0, 50.0), "another unit has its own timer")
	check_eq(other.get_heat(), 0.0, "another unit has its own heat")
	state.advance(1.5)
	check_eq(state.get_heat(), 6.0, "cooling removes two heat per second")
	check(not state.can_fire(0, 50.0), "still reloading after 1.5 seconds")
	state.advance(0.5)
	check(state.can_fire(0, 50.0), "ready at exactly two seconds")
	state.advance(20.0)
	check_eq(state.get_heat(), 0.0, "heat clamps at zero")


func test_range_bounds_are_inclusive() -> void:
	var state := _make_state()
	check(not state.can_fire(0, 19.99), "inside the minimum")
	check(state.can_fire(0, 20.0), "minimum is inclusive")
	check(state.can_fire(0, 50.0), "optimal is inside range")
	check(state.can_fire(0, 80.0), "maximum is inclusive")
	check_eq(state.fire(0, 80.01), 0.0, "outside the maximum")
	check_eq(state.fire(0, NAN), 0.0, "undefined range is blocked")
	check_eq(state.fire(-1, 50.0), 0.0, "negative mount index is blocked")
	check_eq(state.fire(3, 50.0), 0.0, "missing mount index is blocked")
	check_eq(state.get_heat(), 0.0, "invalid attempts leave heat at zero")
	check_eq(state.fire(0, 80.0), 9.0, "salvo damage at maximum range")


func test_overheat_locks_all_mounts_until_below_recovery_threshold() -> void:
	var state := _make_state(9.0)
	check_eq(state.fire(0, 50.0), 9.0, "first salvo")
	check(not state.is_overheated(), "exactly at capacity remains ready")
	check_eq(state.fire(1, 50.0), 9.0, "salvo that exceeds capacity still deals damage")
	check_eq(state.get_heat(), 18.0, "heat retains overshoot")
	check(state.is_overheated(), "above capacity locks fire")
	check(not state.can_fire(2, 50.0), "a fresh mount is locked too")
	check_eq(state.fire(2, 50.0), 0.0, "overheated salvo is blocked")
	state.advance(4.5)
	check(state.is_overheated(), "cooling to capacity does not clear the lock")
	state.advance(1.8)
	check(is_equal_approx(state.get_heat(), 5.4), "60% heat")
	check(state.is_overheated(), "lock remains at 60%")
	state.advance(0.25)
	check(not state.is_overheated(), "below 60% clears the lock")
	check(state.can_fire(0, 50.0), "reload completed during the lock")


func test_bundled_fortress_fires_overheats_and_recovers_at_fixed_steps() -> void:
	var result := DataLoader.load_all()
	check(result.errors.is_empty(), "fortress needs a valid catalog")
	if not result.units.has("assault_02"):
		check(false, "fortress definition loaded")
		return
	var state := WeaponState.new(result.units.assault_02, result.weapons)
	var step := 1.0 / 30.0
	for cycle in 9:
		check_eq(state.fire(0, 300.0), 76.0, "energy cannon salvo %d" % (cycle + 1))
		check_eq(state.fire(1, 300.0), 20.0, "rocket salvo %d" % (cycle + 1))
		if cycle < 8:
			for tick in 120:
				state.advance(step)
	check(state.is_overheated(), "sustained full output overheats the fortress")
	check_eq(state.fire(0, 300.0), 0.0, "fortress cannot fire while locked")
	for tick in 150:
		state.advance(step)
	check_eq(state.fire(0, 300.0), 76.0, "fortress fires again after cooling")


func _make_state(capacity: float = 9.0) -> RefCounted:
	var unit := {
		"heat_capacity": capacity,
		"cooling_per_second": 2.0,
		"weapon_mounts": [
			{"weapon_id": "rack", "location": "arm_left"},
			{"weapon_id": "rack", "location": "arm_right"},
			{"weapon_id": "rack", "location": "torso"},
		],
	}
	var weapons := {"rack": {
		"damage": 3.0, "heat_per_shot": 3.0, "shots_per_salvo": 3,
		"reload_time": 2.0, "min_range": 20.0, "optimal_range": 50.0, "max_range": 80.0,
	}}
	return WeaponState.new(unit, weapons)
