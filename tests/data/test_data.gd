extends TestCase

const DataLoader = preload("res://data/loader.gd")
const WeaponState = preload("res://sim/weapons/weapon_state.gd")
const MASS_BANDS := {
	"light": Vector2(20, 35),
	"medium": Vector2(40, 55),
	"heavy": Vector2(60, 75),
	"assault": Vector2(80, 100),
}
const MAX_SIDE_GAP := 0.15


func test_all_definitions_load() -> void:
	var result := DataLoader.load_all()
	check(result.errors.is_empty(), "bundled definitions: %s" % str(result.errors))
	check_eq(result.units.size(), 8, "unit count")
	check_eq(result.weapons.size(), 10, "weapon count")
	for folder in ["units", "weapons"]:
		for filename in DirAccess.get_files_at("res://data/" + folder):
			if filename.get_extension() == "json":
				check(result[folder].has(filename.get_basename()), "%s/%s loaded" % [folder, filename])


func test_broken_definitions_report_files_and_fields() -> void:
	var result := DataLoader.load_all("res://tests/data/fixtures/invalid")
	check(result.units.is_empty() and result.weapons.is_empty(), "invalid catalog is rejected")
	var diagnostics := "\n".join(result.errors)
	for message in [
		"weapons/malformed.json: $: JSON line 4:",
		"weapons/broken.json: kind: expected",
		"weapons/broken.json: reload_time: expected a finite positive number",
		"weapons/broken.json: optimal_range: ranges must satisfy",
		"weapons/broken.json: shots_per_salvo: expected a whole number",
		"weapons/bad_indirect.json: indirect: expected a boolean",
		"weapons/bad_indirect_kind.json: indirect: only missile racks",
		"units/broken_unit.json: weapon_mounts[0].weapon_id: unknown weapon 'absent_weapon'",
	]:
		check(message in diagnostics, "expected %s in %s" % [message, diagnostics])
	check_eq(diagnostics.count("unknown weapon"), 1, "only the absent weapon produces a mount diagnostic")


func test_class_balance() -> void:
	var result := DataLoader.load_all()
	check(result.errors.is_empty(), "balance needs a valid catalog")
	if not result.errors.is_empty():
		return
	print("\nClass      Mass t 01/02   Speed m/s 01/02   Armour 01/02   Raw DPS 01/02   Drill DPS 01/02")
	var previous_armour := 0.0
	var previous_dps := 0.0
	var previous_speed := INF
	for unit_class in DataLoader.UNIT_CLASSES:
		var first_id: String = unit_class + "_01"
		var second_id: String = unit_class + "_02"
		if not result.units.has(first_id) or not result.units.has(second_id):
			check(false, "both %s units are required" % unit_class)
			continue
		var first: Dictionary = result.units[first_id]
		var second: Dictionary = result.units[second_id]
		var first_armour := _total_armour(first)
		var second_armour := _total_armour(second)
		var first_dps := _raw_dps(first, result.weapons)
		var second_dps := _raw_dps(second, result.weapons)
		var first_drill_dps := _drill_dps(first, result.weapons)
		var second_drill_dps := _drill_dps(second, result.weapons)
		print("%-8s  %4.0f / %-4.0f    %5.1f / %-5.1f     %4.0f / %-4.0f    %5.1f / %-5.1f     %5.1f / %-5.1f" % [
			unit_class, first.mass, second.mass, first.top_speed, second.top_speed,
			first_armour, second_armour, first_dps, second_dps, first_drill_dps, second_drill_dps,
		])
		var band: Vector2 = MASS_BANDS[unit_class]
		for unit in [first, second]:
			check_eq(unit["class"], unit_class, unit.id + " class")
			check(unit.mass >= band.x and unit.mass <= band.y, unit.id + " mass class")
		check(absf(first_armour - second_armour) <= MAX_SIDE_GAP * maxf(first_armour, second_armour),
			unit_class + " side armour within 15%")
		check(absf(first_dps - second_dps) <= MAX_SIDE_GAP * maxf(first_dps, second_dps),
			unit_class + " side raw DPS within 15%")
		check(absf(first_drill_dps - second_drill_dps) <= MAX_SIDE_GAP * maxf(first_drill_dps, second_drill_dps),
			unit_class + " side firing drill DPS within 15%")
		check(minf(first_armour, second_armour) > previous_armour, unit_class + " gains armour")
		check(minf(first_dps, second_dps) > previous_dps, unit_class + " gains damage")
		check(maxf(first.top_speed, second.top_speed) < previous_speed, unit_class + " trades speed")
		previous_armour = maxf(first_armour, second_armour)
		previous_dps = maxf(first_dps, second_dps)
		previous_speed = minf(first.top_speed, second.top_speed)
	print("Raw DPS sums salvo damage / reload time per mount before range and heat limits.")
	print("Drill DPS fires all ready mounts at 200 metres for 120 seconds at 30 steps per second.")


func _total_armour(unit: Dictionary) -> float:
	var total := 0.0
	for part in unit.locations.values():
		total += part.armour
	return total


func _raw_dps(unit: Dictionary, weapons: Dictionary) -> float:
	var total := 0.0
	for mount in unit.weapon_mounts:
		var weapon: Dictionary = weapons[mount.weapon_id]
		total += weapon.damage * weapon.shots_per_salvo / weapon.reload_time
	return total


func _drill_dps(unit: Dictionary, weapons: Dictionary) -> float:
	const SECONDS := 120
	const STEPS_PER_SECOND := 30
	const RANGE_METRES := 200.0
	var state := WeaponState.new(unit, weapons)
	var damage := 0.0
	for tick in SECONDS * STEPS_PER_SECOND:
		for mount in unit.weapon_mounts.size():
			damage += state.fire(mount, RANGE_METRES)
		state.advance(1.0 / STEPS_PER_SECOND)
	return damage / SECONDS
