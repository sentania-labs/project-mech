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
	HEAT_LOCKED,
	DISABLED,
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


## Helper mapping weapon mount state (damage, unit liveness, reload timer, heat lock)
## onto WeaponStatus without conflating heat lock or unit death with mount destruction.
static func weapon_status_from_state(
		location_destroyed: bool,
		unit_destroyed: bool,
		reload_remaining: float,
		unit_overheated: bool) -> WeaponStatus:
	if location_destroyed:
		return WeaponStatus.DESTROYED
	if unit_destroyed:
		return WeaponStatus.DISABLED
	if reload_remaining > 0.0:
		return WeaponStatus.RELOADING
	if unit_overheated:
		return WeaponStatus.HEAT_LOCKED
	return WeaponStatus.READY


## Short location label for weapon rows.
static func short_location_label(location: String) -> String:
	match location:
		"head":
			return "HD"
		"torso":
			return "TR"
		"arm_left":
			return "LA"
		"arm_right":
			return "RA"
		"leg_left":
			return "LL"
		"leg_right":
			return "RL"
	return "--"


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


## True if the player's side has spotted this unit (enemies are only shown
## once seen). Friendly units are always known.
func is_spotted(_unit_id) -> bool:
	return false


func is_destroyed(_unit_id) -> bool:
	return false


## True while the unit has a movement order (walking to a point, or closing
## on its target). X with none of the selection moving sends cease fire
## instead of halt (CommandScreen.issue_stop_order).
func has_move_order(_unit_id) -> bool:
	return true


## The pace of the unit's walk-to-point movement order (SimUnit.Pace), or -1
## when it has no such order (idle, or closing on a combat target).
func get_move_pace(_unit_id) -> int:
	return -1


## True while the unit closes on its combat target (a PURSUE order): moving,
## but no walk-to-point pace applies.
func is_closing_on_target(_unit_id) -> bool:
	return false


## True when the unit's walk order was given to it alone: the movement line
## then reads the pace as plain Walking / Running.
func move_order_is_single(_unit_id) -> bool:
	return false


## The pace's name for the unit cards' movement line and the PACE buttons.
## -1 or any unknown value gives "".
static func pace_name(pace: int) -> String:
	match pace:
		SimUnit.Pace.OWN:
			return "Own speed"
		SimUnit.Pace.TOGETHER_WALK:
			return "Together, walking"
		SimUnit.Pace.TOGETHER_RUN:
			return "Together, running"
	return ""


func get_unit_position(_unit_id) -> Vector3:
	return Vector3.ZERO


func get_unit_heading(_unit_id) -> float:
	return 0.0


## Approximate standing height in metres (used for selection and framing).
func get_unit_height(_unit_id) -> float:
	return 10.0


## Radius (metres) the selection ring must stay outside of, so the unit's
## feet and its own ground markings never cover it. 0 = the ring's own size.
func get_unit_ring_clearance(_unit_id) -> float:
	return 0.0


## Approximate torso/body half-width in metres for fallback picking when no 3D mesh is registered.
func get_unit_body_radius(unit_id) -> float:
	return clampf(get_unit_height(unit_id) * 0.13, 1.0, 2.2)


## Optional ground height query so UI raycasts match uneven terrain without touching sim/.
func has_ground_height() -> bool:
	return false


func get_ground_height(_x: float, _z: float) -> float:
	return 0.0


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
