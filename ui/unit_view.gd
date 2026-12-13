class_name UnitView
extends RefCounted
## Read-only interface through which the command screen reads unit state.
## Keeps UI decoupled from simulation internals.

const LOCATIONS: Array[String] = [
	"head",
	"torso",
	"arm_left",
	"arm_right",
	"leg_left",
	"leg_right",
]

enum LocationCondition {
	ARMOUR_INTACT,
	ARMOUR_GONE,
	STRUCTURE_DAMAGED,
	DESTROYED,
}

enum WeaponStatus {
	READY,
	RELOADING,
	DESTROYED,
}


## Helper mapping raw armour/structure values onto the four paper-doll conditions.
static func condition_from_points(
		armour: float,
		structure: float,
		max_structure: float,
		part_destroyed: bool = false) -> LocationCondition:
	if part_destroyed or structure <= 0.0:
		return LocationCondition.DESTROYED
	if structure < max_structure:
		return LocationCondition.STRUCTURE_DAMAGED
	if armour <= 0.0:
		return LocationCondition.ARMOUR_GONE
	return LocationCondition.ARMOUR_INTACT


## Ordered ids (up to 4) of the player's squad members.
func get_squad_ids() -> Array:
	return []


## Ids of all visible units on the field (squad + enemies).
func get_all_unit_ids() -> Array:
	return []


func has_unit(_unit_id) -> bool:
	return false


func get_unit_name(_unit_id) -> String:
	return ""


func get_unit_class(_unit_id) -> String:
	return ""


func is_friendly(_unit_id) -> bool:
	return false


func is_destroyed(_unit_id) -> bool:
	return false


func get_unit_position(_unit_id) -> Vector3:
	return Vector3.ZERO


func get_unit_heading(_unit_id) -> float:
	return 0.0


## Approximate height in metres (used for selection ring / marker framing).
func get_unit_height(_unit_id) -> float:
	return 10.0


func get_location_condition(_unit_id, _location: String) -> LocationCondition:
	return LocationCondition.ARMOUR_INTACT


## Heat in [0.0, 1.0+] where 1.0 is heat capacity.
func get_heat_fraction(_unit_id) -> float:
	return 0.0


func is_overheated(_unit_id) -> bool:
	return false


## Array of Dictionaries: {"name": String, "status": WeaponStatus, "location": String}.
func get_weapons(_unit_id) -> Array[Dictionary]:
	return []
