class_name BattleUnitView
extends UnitView
## UnitView backed by a running battle: the command screen reads unit state
## from the simulation through this. Positions are the smoothed display
## positions so selection rings sit under the drawn mechs.

## Standing height by class when no model says otherwise (metres).
const CLASS_HEIGHT := {"light": 8.0, "medium": 10.5, "heavy": 14.0, "assault": 18.0}

var runner: BattleRunner
var player_side := 1
## Optional: unit id -> measured model height (set by the display).
var heights: Dictionary = {}
## unit id -> selection ring clearance (m), from MechDisplay.selection_ring_clearance.
var ring_clearances: Dictionary = {}


func _init(battle_runner: BattleRunner, side: int) -> void:
	runner = battle_runner
	player_side = side


func _unit(unit_id) -> SimUnit:
	if runner == null or runner.battle == null or not (unit_id is int):
		return null
	return runner.battle.get_unit(unit_id)


func get_squad_ids() -> Array:
	var out: Array = []
	for u in runner.battle.units:
		if u.side == player_side and out.size() < 4:
			out.append(u.id)
	return out


func get_all_unit_ids() -> Array:
	var out: Array = []
	for u in runner.battle.units:
		out.append(u.id)
	return out


func has_unit(unit_id) -> bool:
	return _unit(unit_id) != null


func get_unit_name(unit_id) -> String:
	var u := _unit(unit_id)
	return String(u.definition.display_name) if u != null else ""


func get_unit_class(unit_id) -> String:
	var u := _unit(unit_id)
	return String(u.definition["class"]) if u != null else ""


func is_friendly(unit_id) -> bool:
	var u := _unit(unit_id)
	return u != null and u.side == player_side


func is_spotted(unit_id) -> bool:
	var u := _unit(unit_id)
	if u == null or u.side == player_side:
		return u != null
	return runner.battle.is_spotted(player_side, u)


func is_destroyed(unit_id) -> bool:
	var u := _unit(unit_id)
	return u == null or u.destroyed


func has_move_order(unit_id) -> bool:
	var u := _unit(unit_id)
	return u != null and u.is_moving_on_order()


func get_move_pace(unit_id) -> int:
	var u := _unit(unit_id)
	if u == null or u.move_order != SimUnit.Move.GOTO:
		return -1
	return u.move_pace


func is_closing_on_target(unit_id) -> bool:
	var u := _unit(unit_id)
	return u != null and u.move_order == SimUnit.Move.PURSUE


func move_order_is_single(unit_id) -> bool:
	var u := _unit(unit_id)
	return u != null and u.move_single


func get_unit_position(unit_id) -> Vector3:
	var u := _unit(unit_id)
	return runner.display_position(u) if u != null else Vector3.ZERO


func get_unit_heading(unit_id) -> float:
	var u := _unit(unit_id)
	return runner.display_heading(u) if u != null else 0.0


func get_unit_height(unit_id) -> float:
	if heights.has(unit_id):
		return heights[unit_id]
	return CLASS_HEIGHT.get(get_unit_class(unit_id), 10.0)


func get_unit_ring_clearance(unit_id) -> float:
	return float(ring_clearances.get(unit_id, 0.0))


func has_ground_height() -> bool:
	return true


func get_ground_height(x: float, z: float) -> float:
	return float(runner.ground.height_at(x, z))


func get_location_condition(unit_id, location: String) -> LocationCondition:
	var u := _unit(unit_id)
	if u == null or location not in SimUnit.LOCATIONS:
		return LocationCondition.DESTROYED
	return condition_from_points(u.armour[location], u.structure[location],
		u.max_structure[location], u.is_part_destroyed(location))


func get_heat_fraction(unit_id) -> float:
	var u := _unit(unit_id)
	return u.heat() / u.heat_capacity() if u != null else 0.0


func is_overheated(unit_id) -> bool:
	var u := _unit(unit_id)
	return u != null and u.is_overheated()


func get_weapons(unit_id) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var u := _unit(unit_id)
	if u == null:
		return out
	for i in u.weapons.size():
		var loc := String(u.weapons[i].location)
		out.append({"name": String(u.weapon_defs[i].display_name), "location": loc,
			"status": weapon_status_from_state(u.is_part_destroyed(loc), u.destroyed,
				reload_remaining(u, i), u.is_overheated())})
	return out


## Seconds until mount `i` is loaded. The weapon state keeps its timers
## private; reading them here changes nothing in the simulation.
static func reload_remaining(u: SimUnit, i: int) -> float:
	var reloads: Array = u.weapon_state.get("_reloads")
	return float(reloads[i]) if reloads != null and i < reloads.size() else 0.0
