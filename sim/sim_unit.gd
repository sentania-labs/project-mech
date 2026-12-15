class_name SimUnit
extends RefCounted
## One mech in the battle. Plain state; the Battle moves it, fires its weapons
## and applies damage. Display code reads these fields and never writes them.
## Built from a unit definition exactly as data/loader.gd returns it (see
## data/README.md); `definition_errors` says what is missing or wrong.

const WeaponState = preload("res://sim/weapons/weapon_state.gd")

const LOCATIONS: Array[String] = ["head", "torso", "arm_left", "arm_right", "leg_left", "leg_right"]
const ARMS: Array[String] = ["arm_left", "arm_right"]
const LEGS: Array[String] = ["leg_left", "leg_right"]

## Unit fields the simulation reads. All must be finite positive numbers.
const REQUIRED_NUMBERS: Array[String] = ["top_speed", "turn_rate", "heat_capacity", "cooling_per_second"]
## Weapon fields the simulation reads. All must be finite numbers >= 0.
const WEAPON_NUMBERS: Array[String] = ["damage", "heat_per_shot", "reload_time", "min_range",
	"optimal_range", "max_range", "projectile_speed", "shots_per_salvo"]

## Seconds from standing to top speed on flat ground. The data has no
## acceleration field, so acceleration = top_speed / TIME_TO_TOP_SPEED.
const TIME_TO_TOP_SPEED := 2.0
## Walking is this fraction of the running speed limit (top_speed is the
## running speed). Used everywhere a pace caps movement.
const WALK_SPEED_FACTOR := 0.5
## Fraction of top speed with one leg gone.
const CRAWL_FACTOR := 0.2
## Fraction of turn rate with one leg gone.
const CRAWL_TURN_FACTOR := 0.5

## Standing height by class (metres), the same numbers the models are built
## at (game/battle_unit_view.gd). The cockpit sits COCKPIT_HEIGHT_FRACTION of
## this above the feet; the target is taken at its centre of mass, half of it.
const CLASS_HEIGHT := {"light": 8.0, "medium": 10.5, "heavy": 14.0, "assault": 18.0}
## Default standing height when a definition carries no known class.
const DEFAULT_HEIGHT := 10.0
## Fraction of the standing height at which the cockpit sits.
const COCKPIT_HEIGHT_FRACTION := 0.8
## Sensor range in metres: a side spots enemies it has line of sight to
## within this distance. A single constant for all units until sensors are
## real data.
const SENSOR_RANGE := 800.0

## The movement order. A unit holds one movement order and one combat order
## (`order_target`) at once; neither replaces the other.
##   NONE:   no movement order: stand (turning to face the combat target, if any).
##   GOTO:   walk to `move_point`; the legs follow the path whatever the
##           combat order is, and the order ends (NONE) on arrival.
##   PURSUE: close on the combat target to engage range (an attack order
##           given with no movement order). Ends when the target does.
enum Move { NONE, GOTO, PURSUE }

## The pace a GOTO movement order is given at:
##   OWN:            each unit runs at its own limit (today's behaviour).
##   TOGETHER_WALK:  the whole order moves at the walking speed of the
##                   slowest unit that received the order.
##   TOGETHER_RUN:   the whole order moves at the running speed of the
##                   slowest unit that received the order.
## The cap for a group order is worked out when the order is given, from the
## receiving units' current speed limits (leg damage lowers them), and does
## not change if a unit is later destroyed. It lives on `move_speed_cap` and
## applies to the movement order only: halt or arrival clears it.
enum Pace { OWN, TOGETHER_WALK, TOGETHER_RUN }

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

var max_speed := 0.0     # m/s, the definition's top_speed
var turn_rate := 0.0     # radians/s
var acceleration := 0.0  # m/s^2

var armour: Dictionary = {}     # location -> float
var structure: Dictionary = {}  # location -> float
var max_armour: Dictionary = {}
var max_structure: Dictionary = {}
var destroyed_parts: Dictionary = {}  # location -> true
var destroyed := false

## The definition's weapon_mounts, in order. Index is the mount index, the same
## index the weapon state uses. Each is {weapon_id, location}.
var weapons: Array = []
## Weapon definition for each mount, same index as `weapons`.
var weapon_defs: Array = []
## location -> Array of mount indices mounted there.
var weapons_at: Dictionary = {}
## Reload timers and heat (sim/weapons/weapon_state.gd).
var weapon_state: RefCounted
## How many of Battle.HEAT_THRESHOLDS heat is above, and the overheat flag,
## as last reported in events.
var heat_level := 0
var was_overheated := false

## Movement order (Move) and its goal, plus the order's pace (Pace) and the
## speed cap it was given: -1 for no cap (own speed), otherwise a speed in m/s
## that the unit keeps below while walking the order (leg damage and terrain
## scale it further). Both are set by Battle.order_move with the point and
## cleared when the movement order ends.
var move_order: int = Move.NONE
var move_point := Vector2.ZERO
var move_pace: int = Pace.OWN
var move_speed_cap := -1.0
## True when this walk order was given to this unit alone: the UI then reads
## the pace as plain Walking / Running instead of the group pace names.
## Set by Battle.order_move and a one-unit group order, cleared with the
## order.
var move_single := false
## Combat order: the unit id it is ordered to attack, -1 for none. Kept
## through movement orders; cleared by Battle.order_cease_fire, by the
## target's destruction and by the unit's own.
var order_target: int = -1
## Hold fire: while true the unit fires nothing, whatever its orders (it
## still aims). Set with Battle.order_hold_fire. The computer opponent uses
## it to keep heat down without giving up its target or its move.
var hold_fire := false
## Who the upper body tracks this step: the combat target, or with a GOTO
## and no combat order, an enemy of opportunity it can hit. -1 for none.
## Worked out by the battle each step before firing.
var aim_target: int = -1
## Upper body turn against the heading (radians, + = to the left, same sense
## as the heading). It turns toward the aim target at turn_rate, no farther
## than Battle.TORSO_TWIST_LIMIT either side, and back to 0 with nothing to
## aim at. Weapons fire along it (Battle.torso_facing), not along the legs.
var torso_twist := 0.0
## Who has hit this unit: shooter unit id -> battle time (s) of its latest
## hit that did damage. Set by Battle.damage_location when the hit names its
## source. Host-side bookkeeping for the computer opponent ("who is shooting
## my squadmate"); not sent to the LAN joiner, which runs no opponent.
var hit_by: Dictionary = {}


## `def` must pass definition_errors(def, weapon_catalog); Battle.add_unit checks.
func _init(def: Dictionary, weapon_catalog: Dictionary, unit_side: int, pos: Vector2, facing: float) -> void:
	definition = def
	side = unit_side
	position = pos
	heading = wrapf(facing, -PI, PI)
	max_speed = float(def.top_speed)
	turn_rate = float(def.turn_rate)
	acceleration = max_speed / TIME_TO_TOP_SPEED
	for loc in LOCATIONS:
		var part: Dictionary = def.locations[loc]
		armour[loc] = float(part.armour)
		structure[loc] = float(part.structure)
		max_armour[loc] = armour[loc]
		max_structure[loc] = structure[loc]
		weapons_at[loc] = []
		# A location defined with no structure starts destroyed.
		if structure[loc] <= 0.0:
			destroyed_parts[loc] = true
			if loc == "head" or loc == "torso":
				destroyed = true
	for mount in def.weapon_mounts:
		weapons_at[String(mount.location)].append(weapons.size())
		weapons.append((mount as Dictionary).duplicate())
		weapon_defs.append(weapon_catalog[mount.weapon_id])
	weapon_state = WeaponState.new(def, weapon_catalog)


## Everything wrong with `def` as a unit the simulation can run, given the
## weapon definitions keyed by id. Empty means it is usable. Structure may be
## zero here (the part starts destroyed), which the data files never use.
static func definition_errors(def: Dictionary, weapon_catalog: Dictionary) -> Array[String]:
	var errors: Array[String] = []
	for key in REQUIRED_NUMBERS:
		if not _is_number(def.get(key)) or float(def.get(key)) <= 0.0:
			errors.append("%s: expected a finite positive number" % key)
	var locs: Variant = def.get("locations")
	if not locs is Dictionary:
		errors.append("locations: missing")
	else:
		for loc in LOCATIONS:
			var part: Variant = locs.get(loc)
			if not part is Dictionary:
				errors.append("locations.%s: missing" % loc)
				continue
			for key in ["armour", "structure"]:
				if not _is_number(part.get(key)) or float(part.get(key)) < 0.0:
					errors.append("locations.%s.%s: expected a finite number >= 0" % [loc, key])
	var mounts: Variant = def.get("weapon_mounts")
	if not mounts is Array:
		errors.append("weapon_mounts: missing")
		return errors
	for i in mounts.size():
		var m: Variant = mounts[i]
		if not m is Dictionary:
			errors.append("weapon_mounts[%d]: expected an object" % i)
			continue
		if m.get("location") not in LOCATIONS:
			errors.append("weapon_mounts[%d].location: expected one of the six locations" % i)
		var w: Variant = weapon_catalog.get(m.get("weapon_id"))
		if not w is Dictionary:
			errors.append("weapon_mounts[%d].weapon_id: unknown weapon %s" % [i, str(m.get("weapon_id"))])
			continue
		for key in WEAPON_NUMBERS:
			if not _is_number(w.get(key)) or float(w.get(key)) < 0.0:
				errors.append("weapon %s.%s: expected a finite number >= 0" % [m.weapon_id, key])
	return errors

static func _is_number(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))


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

func is_moving_on_order() -> bool:
	return move_order != Move.NONE

func has_target() -> bool:
	return order_target >= 0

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
	return destroyed_parts.has(String(weapons[index].location))

## Mount indices of weapons that still work.
func active_weapons() -> Array[int]:
	var out: Array[int] = []
	for i in weapons.size():
		if not is_weapon_disabled(i):
			out.append(i)
	return out

func heat() -> float:
	return weapon_state.get_heat()

func is_overheated() -> bool:
	return weapon_state.is_overheated()

func heat_capacity() -> float:
	return float(definition.heat_capacity)

## Distance an attack order closes to, in metres: the distance from which the
## working weapons deal the most expected damage per second against a still
## target (Accuracy.expected_dps), the farther one on a tie. Only distances
## where a weapon starts or stops being at its best are candidates (each
## working weapon's min_range and optimal_range), since in between the total
## only falls. With every weapon gone it is 0: the unit walks up to the target.
func engage_range() -> float:
	var best := 0.0
	var best_dps := -1.0
	for i in active_weapons():
		var w: Dictionary = weapon_defs[i]
		for d in [float(w.min_range), float(w.optimal_range)]:
			var dps := 0.0
			for j in active_weapons():
				dps += Accuracy.expected_dps(weapon_defs[j], d)
			if dps > best_dps + 1e-9 or (absf(dps - best_dps) <= 1e-9 and d > best):
				best = d
				best_dps = dps
	return best
