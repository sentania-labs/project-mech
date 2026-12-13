class_name FakeUnitView
extends UnitView
## Fake UnitView implementation for scenes/command_demo.tscn and UI tests.

var _squad_ids: Array = []
var _all_ids: Array = []
var _units: Dictionary = {}
var _demo_goals: Dictionary = {}


static func create_demo_roster() -> FakeUnitView:
	var view := FakeUnitView.new()

	# Four player squad members (_01 mechs across all four weight classes).
	view.add_unit({
		"id": 1,
		"name": "Silt Kite",
		"class": "light",
		"friendly": true,
		"position": Vector3(-22.0, 0.0, 18.0),
		"heading": deg_to_rad(12.0),
		"height": 8.0,
		"heat": 0.16,
		"weapons": [
			{"name": "Tracer Autocannon", "status": WeaponStatus.READY, "location": "arm_right"},
		],
	})

	view.add_unit({
		"id": 2,
		"name": "Span Bastion",
		"class": "medium",
		"friendly": true,
		"position": Vector3(-7.0, 0.0, 22.0),
		"heading": deg_to_rad(5.0),
		"height": 10.5,
		"heat": 0.28,
		"weapons": [
			{"name": "Span Autocannon", "status": WeaponStatus.READY, "location": "arm_right"},
			{"name": "Arch Missile Rack", "status": WeaponStatus.RELOADING, "location": "torso"},
		],
	})

	# Damaged squad member required by brief:
	# an arm destroyed, a leg with armour gone, heat at 70 percent.
	view.add_unit({
		"id": 3,
		"name": "Gravel Wall",
		"class": "heavy",
		"friendly": true,
		"position": Vector3(9.0, 0.0, 20.0),
		"heading": deg_to_rad(-8.0),
		"height": 14.0,
		"heat": 0.70,
		"conditions": {
			"head": LocationCondition.ARMOUR_INTACT,
			"torso": LocationCondition.ARMOUR_INTACT,
			"arm_left": LocationCondition.ARMOUR_INTACT,
			"arm_right": LocationCondition.DESTROYED,
			"leg_left": LocationCondition.ARMOUR_GONE,
			"leg_right": LocationCondition.ARMOUR_INTACT,
		},
		"weapons": [
			{"name": "Grain Rotary Cannon", "status": WeaponStatus.DESTROYED, "location": "arm_right"},
			{"name": "Arch Missile Rack", "status": WeaponStatus.RELOADING, "location": "torso"},
		],
	})

	view.add_unit({
		"id": 4,
		"name": "Deep Kiln",
		"class": "assault",
		"friendly": true,
		"position": Vector3(25.0, 0.0, 24.0),
		"heading": deg_to_rad(-14.0),
		"height": 18.0,
		"heat": 0.22,
		"weapons": [
			{"name": "Kiln Cannon", "status": WeaponStatus.READY, "location": "arm_right"},
			{"name": "Arch Missile Rack", "status": WeaponStatus.READY, "location": "torso"},
			{"name": "Arch Missile Rack", "status": WeaponStatus.RELOADING, "location": "arm_left"},
		],
	})

	# Two enemy units (_02 mechs).
	view.add_unit({
		"id": 5,
		"name": "Crosswind Jack",
		"class": "light",
		"friendly": false,
		"position": Vector3(-11.0, 0.0, -16.0),
		"heading": deg_to_rad(165.0),
		"height": 8.5,
		"heat": 0.30,
		"weapons": [
			{"name": "Flit Missile Pod", "status": WeaponStatus.READY, "location": "arm_left"},
		],
	})

	view.add_unit({
		"id": 6,
		"name": "Cloud Gantry",
		"class": "medium",
		"friendly": false,
		"position": Vector3(14.0, 0.0, -20.0),
		"heading": deg_to_rad(-160.0),
		"height": 11.0,
		"heat": 0.40,
		"weapons": [
			{"name": "Filament Beam", "status": WeaponStatus.READY, "location": "arm_right"},
			{"name": "Arch Missile Rack", "status": WeaponStatus.READY, "location": "torso"},
		],
	})

	return view


func add_unit(spec: Dictionary) -> void:
	var uid = spec["id"]
	var conds := {}
	var given_conds: Dictionary = spec.get("conditions", {})
	for loc in LOCATIONS:
		conds[loc] = given_conds.get(loc, LocationCondition.ARMOUR_INTACT)
	var weapons_copy: Array[Dictionary] = []
	for w in spec.get("weapons", []):
		weapons_copy.append({
			"name": String(w.get("name", "Weapon")),
			"status": int(w.get("status", WeaponStatus.READY)),
			"location": String(w.get("location", "torso")),
		})
	var friendly := bool(spec.get("friendly", true))
	_units[uid] = {
		"id": uid,
		"name": String(spec.get("name", "Unit")),
		"class": String(spec.get("class", "medium")),
		"friendly": friendly,
		"destroyed": bool(spec.get("destroyed", false)),
		"position": spec.get("position", Vector3.ZERO),
		"heading": float(spec.get("heading", 0.0)),
		"height": float(spec.get("height", 10.0)),
		"heat": float(spec.get("heat", 0.0)),
		"overheated": bool(spec.get("overheated", false)),
		"conditions": conds,
		"weapons": weapons_copy,
	}
	if uid not in _all_ids:
		_all_ids.append(uid)
	if friendly and uid not in _squad_ids and _squad_ids.size() < 4:
		_squad_ids.append(uid)


func get_squad_ids() -> Array:
	return _squad_ids.duplicate()


func get_all_unit_ids() -> Array:
	return _all_ids.duplicate()


func has_unit(unit_id) -> bool:
	return _units.has(unit_id)


func get_unit_name(unit_id) -> String:
	if not _units.has(unit_id):
		return ""
	return _units[unit_id]["name"]


func get_unit_class(unit_id) -> String:
	if not _units.has(unit_id):
		return ""
	return _units[unit_id]["class"]


func is_friendly(unit_id) -> bool:
	if not _units.has(unit_id):
		return false
	return _units[unit_id]["friendly"]


func is_destroyed(unit_id) -> bool:
	if not _units.has(unit_id):
		return true
	return _units[unit_id]["destroyed"]


func get_unit_position(unit_id) -> Vector3:
	if not _units.has(unit_id):
		return Vector3.ZERO
	return _units[unit_id]["position"]


func get_unit_heading(unit_id) -> float:
	if not _units.has(unit_id):
		return 0.0
	return _units[unit_id]["heading"]


func get_unit_height(unit_id) -> float:
	if not _units.has(unit_id):
		return 10.0
	return _units[unit_id]["height"]


func get_location_condition(unit_id, location: String) -> LocationCondition:
	if not _units.has(unit_id):
		return LocationCondition.DESTROYED
	var conds: Dictionary = _units[unit_id]["conditions"]
	return conds.get(location, LocationCondition.ARMOUR_INTACT)


func get_heat_fraction(unit_id) -> float:
	if not _units.has(unit_id):
		return 0.0
	return _units[unit_id]["heat"]


func is_overheated(unit_id) -> bool:
	if not _units.has(unit_id):
		return false
	return _units[unit_id]["overheated"] or float(_units[unit_id]["heat"]) > 1.0


func get_weapons(unit_id) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not _units.has(unit_id):
		return out
	for w in _units[unit_id]["weapons"]:
		out.append((w as Dictionary).duplicate())
	return out


func set_location_condition(unit_id, location: String, condition: LocationCondition) -> void:
	if not _units.has(unit_id) or location not in LOCATIONS:
		return
	_units[unit_id]["conditions"][location] = condition
	if condition == LocationCondition.DESTROYED:
		for w in _units[unit_id]["weapons"]:
			if w.get("location", "") == location:
				w["status"] = WeaponStatus.DESTROYED
		if location == "head" or location == "torso":
			_units[unit_id]["destroyed"] = true


func set_heat_fraction(unit_id, heat: float, overheated: bool = false) -> void:
	if not _units.has(unit_id):
		return
	_units[unit_id]["heat"] = maxf(0.0, heat)
	_units[unit_id]["overheated"] = overheated


func set_weapon_status(unit_id, weapon_index: int, status: WeaponStatus) -> void:
	if not _units.has(unit_id):
		return
	var weapons: Array = _units[unit_id]["weapons"]
	if weapon_index >= 0 and weapon_index < weapons.size():
		weapons[weapon_index]["status"] = status


func set_unit_position(unit_id, pos: Vector3) -> void:
	if _units.has(unit_id):
		_units[unit_id]["position"] = pos


func apply_demo_move(unit_ids: Array, point: Vector3) -> void:
	var count := unit_ids.size()
	for i in count:
		var uid = unit_ids[i]
		if not _units.has(uid) or not is_friendly(uid) or is_destroyed(uid):
			continue
		var spread := (float(i) - float(count - 1) * 0.5) * 6.0
		_demo_goals[uid] = Vector3(point.x + spread, 0.0, point.z)


func apply_demo_attack(unit_ids: Array, target_id) -> void:
	if not _units.has(target_id):
		return
	var target_pos := get_unit_position(target_id)
	for uid in unit_ids:
		if not _units.has(uid) or not is_friendly(uid) or is_destroyed(uid):
			continue
		_demo_goals.erase(uid)
		var pos := get_unit_position(uid)
		var dir := Vector2(target_pos.x - pos.x, target_pos.z - pos.z)
		if dir.length_squared() > 1e-4:
			_units[uid]["heading"] = atan2(-dir.x, -dir.y)


func apply_demo_stop(unit_ids: Array) -> void:
	for uid in unit_ids:
		_demo_goals.erase(uid)


func step_demo(dt: float) -> void:
	if dt <= 0.0:
		return
	var finished: Array = []
	for uid in _demo_goals:
		if not _units.has(uid) or is_destroyed(uid):
			finished.append(uid)
			continue
		var goal: Vector3 = _demo_goals[uid]
		var pos: Vector3 = _units[uid]["position"]
		var to_goal := Vector3(goal.x - pos.x, 0.0, goal.z - pos.z)
		var dist := to_goal.length()
		if dist <= 0.4:
			_units[uid]["position"] = goal
			finished.append(uid)
			continue
		var dir := to_goal / dist
		_units[uid]["heading"] = atan2(-dir.x, -dir.z)
		var speed := 11.0
		var step_dist := minf(dist, speed * dt)
		_units[uid]["position"] = pos + dir * step_dist
	for uid in finished:
		_demo_goals.erase(uid)
