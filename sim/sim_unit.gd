class_name SimUnit
extends RefCounted
## One mech in the battle. Plain state; the Battle moves it and applies damage.
## Display code reads these fields and never writes them.

const LOCATIONS: Array[String] = ["head", "torso", "arm_left", "arm_right", "leg_left", "leg_right"]
const ARMS: Array[String] = ["arm_left", "arm_right"]
const LEGS: Array[String] = ["leg_left", "leg_right"]

const DEFAULT_MAX_SPEED := 10.0     # m/s
const DEFAULT_TURN_RATE := 90.0     # degrees/s
const DEFAULT_ACCELERATION := 4.0   # m/s^2
const DEFAULT_ENGAGE_RANGE := 150.0 # m
const DEFAULT_ARMOUR := 10.0
const DEFAULT_STRUCTURE := 5.0

## Fraction of top speed with one leg gone.
const CRAWL_FACTOR := 0.2
## Fraction of turn rate with one leg gone.
const CRAWL_TURN_FACTOR := 0.5

enum Order { STOP, MOVE, ATTACK }

var id: int = -1
var side: int = 0
var definition: Dictionary = {}

## Ground plane position: x is world x, y is world z.
var position := Vector2.ZERO
## World height of the feet, taken from the Ground each step.
var height := 0.0
## Radians, same sense as a Godot Node3D rotation.y: 0 faces -Z, +PI/2 faces -X.
var heading := 0.0
## Current forward speed in m/s (never negative; mechs do not back up).
var speed := 0.0

var max_speed := DEFAULT_MAX_SPEED
var turn_rate := deg_to_rad(DEFAULT_TURN_RATE)  # radians/s
var acceleration := DEFAULT_ACCELERATION
var engage_range := DEFAULT_ENGAGE_RANGE

var armour: Dictionary = {}     # location -> float
var structure: Dictionary = {}  # location -> float
var max_armour: Dictionary = {}
var max_structure: Dictionary = {}
var destroyed_parts: Dictionary = {}  # location -> true
var destroyed := false

## Copy of the definition's weapon list. Index is the weapon's id within the unit.
var weapons: Array = []
## location -> Array of weapon indices mounted there.
var weapons_at: Dictionary = {}

var order: int = Order.STOP
var order_point := Vector2.ZERO
var order_target: int = -1


func _init(def: Dictionary, unit_side: int, pos: Vector2, facing: float) -> void:
	definition = def
	side = unit_side
	position = pos
	heading = wrapf(facing, -PI, PI)
	max_speed = float(def.get("max_speed", DEFAULT_MAX_SPEED))
	turn_rate = deg_to_rad(float(def.get("turn_rate", DEFAULT_TURN_RATE)))
	acceleration = float(def.get("acceleration", DEFAULT_ACCELERATION))
	engage_range = float(def.get("engage_range", DEFAULT_ENGAGE_RANGE))
	var a: Dictionary = def.get("armour", {})
	var s: Dictionary = def.get("structure", {})
	for loc in LOCATIONS:
		armour[loc] = float(a.get(loc, DEFAULT_ARMOUR))
		structure[loc] = float(s.get(loc, DEFAULT_STRUCTURE))
		max_armour[loc] = armour[loc]
		max_structure[loc] = structure[loc]
		weapons_at[loc] = []
		# A location defined with no structure starts destroyed.
		if structure[loc] <= 0.0:
			structure[loc] = 0.0
			destroyed_parts[loc] = true
			if loc == "head" or loc == "torso":
				destroyed = true
	for w in def.get("weapons", []):
		var wd: Dictionary = (w as Dictionary).duplicate(true)
		var loc := String(wd.get("location", "torso"))
		if loc not in LOCATIONS:
			push_error("weapon %s has unknown location %s" % [str(wd), loc])
			loc = "torso"
			wd["location"] = loc
		weapons_at[loc].append(weapons.size())
		weapons.append(wd)


static func forward_for(h: float) -> Vector2:
	return Vector2(-sin(h), -cos(h))

static func right_for(h: float) -> Vector2:
	return Vector2(cos(h), -sin(h))

## Heading that faces along `dir` (x, z).
static func heading_toward(dir: Vector2) -> float:
	return atan2(-dir.x, -dir.y)

func forward() -> Vector2:
	return forward_for(heading)

func position_3d() -> Vector3:
	return Vector3(position.x, height, position.y)

func is_part_destroyed(loc: String) -> bool:
	return destroyed_parts.has(loc)

func legs_lost() -> int:
	var n := 0
	for l in LEGS:
		if destroyed_parts.has(l):
			n += 1
	return n

func can_move() -> bool:
	return not destroyed and legs_lost() < 2

## Top speed after leg damage, before terrain.
func mobility_speed() -> float:
	match legs_lost():
		0: return max_speed
		1: return max_speed * CRAWL_FACTOR
	return 0.0

func mobility_turn_rate() -> float:
	match legs_lost():
		0: return turn_rate
		1: return turn_rate * CRAWL_TURN_FACTOR
	return 0.0

func is_weapon_disabled(index: int) -> bool:
	if destroyed:
		return true
	return destroyed_parts.has(String(weapons[index].get("location", "torso")))

## Indices of weapons that still work.
func active_weapons() -> Array[int]:
	var out: Array[int] = []
	for i in weapons.size():
		if not is_weapon_disabled(i):
			out.append(i)
	return out
