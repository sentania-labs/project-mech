extends RefCounted
## The reload timers and shared heat of one unit's weapon mounts.

const RECOVERY_FRACTION := 0.6
const RELOAD_EPSILON := 1e-9

var _weapons: Array[Dictionary] = []
var _reloads: Array[float] = []
var _heat_capacity: float
var _cooling_per_second: float
var _heat := 0.0
var _overheated := false


func _init(unit: Dictionary, weapon_definitions: Dictionary) -> void:
	_heat_capacity = unit.heat_capacity
	_cooling_per_second = unit.cooling_per_second
	for mount in unit.weapon_mounts:
		var weapon: Dictionary = weapon_definitions[mount.weapon_id]
		_weapons.append(weapon)
		_reloads.append(0.0)


func advance(elapsed: float) -> void:
	if elapsed <= 0.0 or not is_finite(elapsed):
		return
	for index in _reloads.size():
		var remaining := _reloads[index] - elapsed
		# Fixed steps can leave a tiny residue at the end of a reload.
		_reloads[index] = remaining if remaining > RELOAD_EPSILON else 0.0
	_heat = maxf(0.0, _heat - _cooling_per_second * elapsed)
	if _overheated and _heat < _heat_capacity * RECOVERY_FRACTION:
		_overheated = false


func can_fire(mount_index: int, distance: float) -> bool:
	if _overheated or mount_index < 0 or mount_index >= _weapons.size():
		return false
	var weapon := _weapons[mount_index]
	return _reloads[mount_index] == 0.0 and distance >= weapon.min_range and distance <= weapon.max_range


func fire(mount_index: int, distance: float) -> float:
	if not can_fire(mount_index, distance):
		return 0.0
	var weapon := _weapons[mount_index]
	_reloads[mount_index] = weapon.reload_time
	_heat += weapon.heat_per_shot * weapon.shots_per_salvo
	_overheated = _heat > _heat_capacity
	return weapon.damage * weapon.shots_per_salvo


func get_heat() -> float:
	return _heat


func is_overheated() -> bool:
	return _overheated
