extends RefCounted

const UNIT_CLASSES := ["light", "medium", "heavy", "assault"]
const WEAPON_KINDS := ["ballistic", "energy", "missile"]
const LOCATIONS := ["head", "torso", "arm_left", "arm_right", "leg_left", "leg_right"]


static func load_all(data_dir: String = "res://data") -> Dictionary:
	var errors: Array[String] = []
	var weapon_folder := _load_folder(data_dir.path_join("weapons"), _validate_weapon, errors)
	var units_dir := data_dir.path_join("units")
	var units: Dictionary = _load_folder(units_dir, _validate_unit, errors).definitions
	for unit_id in units:
		_validate_mounted_weapons(units[unit_id], weapon_folder, units_dir.path_join(unit_id + ".json"), errors)
	if not errors.is_empty():
		return {"weapons": {}, "units": {}, "errors": errors}
	return {"weapons": weapon_folder.definitions, "units": units, "errors": errors}


static func _load_folder(path: String, validate: Callable, errors: Array[String]) -> Dictionary:
	var definitions := {}
	var file_ids := {}
	var result := {"definitions": definitions, "file_ids": file_ids}
	var directory := DirAccess.open(path)
	if directory == null:
		_error(errors, path, "$", error_string(DirAccess.get_open_error()))
		return result
	for filename in directory.get_files():
		if filename.get_extension() != "json":
			continue
		var file_id := filename.get_basename()
		file_ids[file_id] = true
		var file_path := path.path_join(filename)
		var error_count := errors.size()
		var definition := _read_object(file_path, errors)
		if errors.size() != error_count:
			continue
		var id: Variant = definition.get("id")
		if not (id is String and id.is_valid_identifier() and id == id.to_lower()
				and id == file_id):
			_error(errors, file_path, "id", "expected a lowercase identifier matching the filename")
		_check_string(definition.get("display_name"), file_path, "display_name", errors)
		validate.call(definition, file_path, errors)
		if errors.size() == error_count:
			definitions[id] = definition
	if file_ids.is_empty():
		_error(errors, path, "$", "expected at least one .json file")
	return result


static func _read_object(path: String, errors: Array[String]) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_error(errors, path, "$", error_string(FileAccess.get_open_error()))
		return {}
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK:
		_error(errors, path, "$", "JSON line %d: %s" % [parser.get_error_line() + 1, parser.get_error_message()])
		return {}
	if not parser.data is Dictionary:
		_error(errors, path, "$", "expected a JSON object")
		return {}
	return parser.data


static func _validate_weapon(definition: Dictionary, path: String, errors: Array[String]) -> void:
	if definition.get("kind") not in WEAPON_KINDS:
		_error(errors, path, "kind", "expected ballistic, energy or missile")
	if definition.has("indirect") and not definition.indirect is bool:
		_error(errors, path, "indirect", "expected a boolean")
	elif definition.get("indirect") == true and definition.get("kind") != "missile":
		_error(errors, path, "indirect", "only missile racks fire indirectly")
	for field in ["damage", "reload_time"]:
		_check_number(definition.get(field), path, field, errors)
	for field in ["heat_per_shot", "projectile_speed"]:
		_check_number(definition.get(field), path, field, errors, true)
	var previous_range := 0.0
	for field in ["min_range", "optimal_range", "max_range"]:
		var distance: Variant = definition.get(field)
		if _check_number(distance, path, field, errors, true):
			if distance < previous_range:
				_error(errors, path, field, "ranges must satisfy min_range <= optimal_range <= max_range")
			previous_range = distance
	var shots: Variant = definition.get("shots_per_salvo")
	if _check_number(shots, path, "shots_per_salvo", errors):
		if shots != floorf(shots):
			_error(errors, path, "shots_per_salvo", "expected a whole number")
		for field in ["damage", "heat_per_shot"]:
			var value: Variant = definition.get(field)
			if (value is float or value is int) and is_finite(value) and not is_finite(value * shots):
				_error(errors, path, field, "total per salvo must be finite")


static func _validate_unit(definition: Dictionary, path: String, errors: Array[String]) -> void:
	if definition.get("class") not in UNIT_CLASSES:
		_error(errors, path, "class", "expected light, medium, heavy or assault")
	for field in ["mass", "top_speed", "turn_rate", "heat_capacity", "cooling_per_second"]:
		_check_number(definition.get(field), path, field, errors)
	_validate_locations(definition.get("locations"), path, errors)
	_validate_mounts(definition.get("weapon_mounts"), path, errors)


static func _validate_locations(locations: Variant, path: String, errors: Array[String]) -> void:
	if not locations is Dictionary:
		_error(errors, path, "locations", "expected an object keyed by damage location")
		return
	for location in locations:
		if location not in LOCATIONS:
			_error(errors, path, "locations." + location, "unknown damage location")
	for location in LOCATIONS:
		var field: String = "locations." + location
		var part: Variant = locations.get(location)
		if not part is Dictionary:
			_error(errors, path, field, "expected an object with armour and structure")
			continue
		_check_number(part.get("armour"), path, field + ".armour", errors, true)
		_check_number(part.get("structure"), path, field + ".structure", errors)


static func _validate_mounts(mounts: Variant, path: String, errors: Array[String]) -> void:
	if not mounts is Array:
		_error(errors, path, "weapon_mounts", "expected an array of mount objects")
		return
	for index in mounts.size():
		var field := "weapon_mounts[%d]" % index
		var mount: Variant = mounts[index]
		if not mount is Dictionary:
			_error(errors, path, field, "expected an object with weapon_id and location")
			continue
		_check_string(mount.get("weapon_id"), path, field + ".weapon_id", errors)
		if mount.get("location") not in LOCATIONS:
			_error(errors, path, field + ".location", "expected one of the six damage locations")


static func _validate_mounted_weapons(unit: Dictionary, weapon_folder: Dictionary, path: String,
		errors: Array[String]) -> void:
	for index in unit.weapon_mounts.size():
		var weapon_id: String = unit.weapon_mounts[index].weapon_id
		var field := "weapon_mounts[%d].weapon_id" % index
		if not weapon_folder.definitions.has(weapon_id):
			if not weapon_folder.file_ids.has(weapon_id):
				_error(errors, path, field, "unknown weapon '%s'" % weapon_id)
			continue
		var weapon: Dictionary = weapon_folder.definitions[weapon_id]
		if not is_finite(unit.heat_capacity + weapon.heat_per_shot * weapon.shots_per_salvo):
			_error(errors, path, field, "heat capacity plus salvo heat must be finite")


static func _check_string(value: Variant, path: String, field: String, errors: Array[String]) -> void:
	if not value is String or value.strip_edges().is_empty():
		_error(errors, path, field, "expected a non-empty string")


static func _check_number(value: Variant, path: String, field: String, errors: Array[String],
		allow_zero: bool = false) -> bool:
	if (value is float or value is int) and is_finite(value):
		if value > 0 or (allow_zero and value == 0):
			return true
	var allowed := "non-negative" if allow_zero else "positive"
	_error(errors, path, field, "expected a finite %s number" % allowed)
	return false


static func _error(errors: Array[String], path: String, field: String, message: String) -> void:
	errors.append("%s: %s: %s" % [path, field, message])
