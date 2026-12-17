class_name MechWalker
extends Node3D
## Code-driven walk and run for a mech built from rigid parts
## (mechs/<id>/<id>.glb plus parts.json). No skeleton, no animation data:
## every frame this node places the feet on the ground, steps them, solves
## both legs with two-bone IK and moves the pelvis. The upper body rides on
## the pelvis with a little life of its own: while walking with nothing to
## aim at the torso (and the head on it) turns slowly left and right as the
## pilot scans the ground; the arms swing from the shoulder in time with the
## opposite leg, and in the run the shoulders counter-rotate against the
## hips. Anything that aims the torso or an arm says so (set_torso_aiming,
## set_arm_aiming) and that part blends to its aim (straight ahead, or for
## the torso the yaw set_torso_aim_yaw gives) and holds.
## A weapon that fires calls aim_now: the firing part is brought to bear at
## once and held, so a shot never leaves a swinging gun. An arm that carries
## a weapon swings less (set_arm_swing_scale). Long frames are safe: the body
## springs sub-step, and a non-finite pose is never written.
##
## Feet: each foot is planted along the direction of travel. A model whose
## rest pose turns a foot in or out (measured from the sole, foot_rest_yaw)
## gets that turn taken out per side, so both feet point where it walks.
##
## The walker node itself is the mech's ground frame: its x, z is where the
## mech stands, its rotation.y is the heading (same convention as the
## simulation: forward = (-sin h, -cos h)). Two ways to move it:
##  - self_drive = true: set `desired_velocity` (world, xz) and the walker
##    accelerates, turns and moves itself with heavy inertia.
##  - self_drive = false: something else (the battle display) sets
##    position and rotation.y every frame; the walker reads the motion.
##
## Gait: a clock lifts the left foot at phase 0 and the right at the split
## point, strictly alternating. Walking keeps one foot down at all times.
## Above run_start_speed the gait blends into a run: longer strides, swings
## that overlap the other foot's swing (a short flight phase), more lean and
## heavier landings. A planted foot never moves; if the body gets out of its
## reach (a jump in the display position), the foot lifts instead.

signal step_started(side: String)
signal step_landed(side: String, from_point: Vector3, to_point: Vector3)

const SIDES: Array[String] = ["left", "right"]
## Leg length (m) the gait and upper-body settings are tuned for. Longer legs
## scale times by sqrt(leg / REFERENCE_LEG) (see MechDisplay.scale_gait) and
## swing and scan by its inverse.
const REFERENCE_LEG := 4.1
## Longest step (s) the body springs integrate in one go.
const SPRING_STEP := 1.0 / 60.0
## Longest frame (s) one tick accepts; a longer stall is cut to this.
const MAX_TICK := 0.25
## After a shot, the firing part stays aimed this long (s).
const FIRE_HOLD := 2.0
## Swing of an arm that carries a weapon, against an empty arm.
const ARMED_ARM_SWING := 0.25

## Mech id under res://mechs/. Loaded in _ready unless setup() ran first.
@export var mech_id := ""
## Run tick() from _physics_process. Tests turn this off and tick by hand.
@export var auto_tick := true
@export var self_drive := true

@export_group("Locomotion (self drive)")
@export var max_speed := 6.0
@export var acceleration := 2.5
@export var turn_rate_deg := 70.0
## Fraction of speed and turn rate left with a leg destroyed. Applies to any
## requested speed, not only the top speed.
@export var limp_speed_factor := 0.25

@export_group("Gait")
## Stance length (how far a planted foot travels back under the body) per
## m/s of speed: stance lasts about this many seconds at low speed.
@export var stance_time := 1.15
## Longest walking stance as a fraction of leg length.
@export var max_stance_fraction := 0.78
## Longest running stance as a fraction of leg length.
@export var run_stance_fraction := 0.9
@export var min_stance := 0.5
## Slowest swing (seconds), used at low speed. Swings speed up with speed.
@export var swing_time_slow := 0.85
@export var swing_time_fast := 0.42
@export var speed_for_fast_swing := 8.0
## Minimum time both feet are down between walking steps.
@export var min_double_support := 0.12
## A destroyed leg's swing takes this many times longer (it drags).
@export var drag_swing_factor := 2.2
## Foot lift as a fraction of leg length, scaled by step length.
@export var lift_fraction := 0.10
## Standing still: re-step when a foot is this far from its rest spot.
@export var settle_distance := 0.35

@export_group("Run")
## The gait blends from walk to run between these speeds (m/s).
@export var run_start_speed := 5.0
@export var run_full_speed := 7.5
## Run swing time at run_full_speed and at sprint_speed.
@export var run_swing_slow := 0.45
@export var run_swing_fast := 0.32
@export var sprint_speed := 22.0
@export var run_lean_deg := 8.0
@export var run_crouch := 0.3

@export_group("Upper body")
## Torso scan: furthest turn either side of straight ahead, and the fastest
## it turns (degrees, degrees per second, at the reference leg length).
@export var scan_limit_deg := 14.0
@export var scan_rate_deg := 9.0
## Seed for the scan's choice of where to look and for how long.
@export var scan_seed := 1
## Arm swing from the shoulder at full stride, walking and running (degrees,
## at the reference leg length; longer legs swing less).
@export var arm_swing_walk_deg := 5.0
@export var arm_swing_run_deg := 20.0
## Hip turn toward the leading leg in the run; the shoulders turn against it.
@export var hip_turn_run_deg := 5.0
@export var counter_rotation := 0.6
## Seconds to blend a part into or out of aiming.
@export var aim_blend_time := 0.6

@export_group("Body")
@export var bob_height := 0.07
@export var sway_width := 0.11
@export var sway_roll_deg := 1.6
@export var lean_deg_per_mps := 0.5
@export var crouch_per_stance := 0.06
## Downward kick (m/s) given to the pelvis spring when a foot lands.
@export var footfall_impact := 1.3
## Backward kick (m/s) to the pelvis on landing: the body checks over the
## new support foot instead of gliding through.
@export var footfall_surge := 0.45
@export var body_spring_hz := 1.9
@export var body_spring_damping := 0.55
## The pelvis never drops below this fraction of its rest height.
@export var min_pelvis_fraction := 0.68

## Any object with height_at(x, z) -> float (the terrain contract).
var ground: Object = Ground.new()
## Self drive input: wanted ground velocity, world xz.
var desired_velocity := Vector3.ZERO
## Current ground velocity (world, y = 0).
var velocity := Vector3.ZERO
## +1 knees bend forward, -1 reverse-jointed. Read from the part layout.
var knee_direction := 1
## Steps forced because the body moved out of a planted foot's reach.
var emergency_lifts := 0
## Times the body state went non-finite and was reset (should stay 0).
var nonfinite_recoveries := 0

## Rest yaw per foot mesh (by instance id), read once: models share their
## imported meshes.
static var _rest_yaw_cache := {}

var _model: Node3D
var _pelvis: Node3D
var _pelvis_rest := Vector3.ZERO
var _legs := {}
var _ready_to_walk := false
var _speed := 0.0
var _yaw := 0.0
var _yaw_rate := 0.0
var _last_origin := Vector3.ZERO
var _last_yaw := 0.0
var _body_y := 0.0
var _body_vy := 0.0
var _surge := 0.0
var _surge_v := 0.0
var _sway := 0.0
var _roll := 0.0
var _lean := 0.0
var _next_side := "left"
var _stance_length := 0.0
var _run := 0.0
var _phase := 0.0
var _was_moving := false

# Upper body.
var _torso: Node3D
var _torso_rest := Transform3D.IDENTITY
var _arms := {}
var _arm_rest := {}
var _arm_aiming := {"left": false, "right": false}
var _arm_lost := {"left": false, "right": false}
var _arm_free := {"left": 1.0, "right": 1.0}
var _arm_pitch := {"left": 0.0, "right": 0.0}
var _arm_swing_scale := {"left": 1.0, "right": 1.0}
var _arm_hold := {"left": 0.0, "right": 0.0}
var _torso_aiming := false
## Where an aimed torso points (radians against the heading, + = left).
var _torso_aim_yaw := 0.0
var _torso_free := 1.0
var _torso_hold := 0.0
var _scan_rng := RandomNumberGenerator.new()
var _scan_seeded := false
var _scan_on := 0.0
var _scan_yaw := 0.0
var _scan_vel := 0.0
var _scan_target := 0.0
var _scan_hold := 0.0
var _hip_yaw := 0.0
var _torso_yaw := 0.0


class Leg:
	var side: String
	var upper: Node3D
	var lower: Node3D
	var foot: Node3D
	var hip_rest: Vector3
	var knee_rest: Vector3
	var ankle_rest: Vector3
	var l1: float
	var l2: float
	var rest_normal: Vector3
	var pole_local: Vector3
	# Sole sample points relative to the ankle, in foot space.
	var sole: PackedVector3Array
	# The foot mesh's own turn in the rest pose (yaw, radians; + = toe to
	# the left). Taken out when planting so the foot points along travel.
	var rest_yaw := 0.0
	# Forward offset of the ankle from the hip in the rest pose (m).
	var rest_reach := 0.0
	var destroyed := false
	# Ground contact: the ground point under the ankle, the foot heading, and
	# the fitted foot pose while planted.
	var point := Vector3.ZERO
	var yaw := 0.0
	var plant_ankle := Vector3.ZERO
	var plant_basis := Basis.IDENTITY
	var planted := true
	var planted_time := 0.0
	# Swing.
	var t := 0.0
	var duration := 1.0
	var lift := 0.5
	var from_point := Vector3.ZERO
	var to_point := Vector3.ZERO
	var from_ankle := Vector3.ZERO
	var to_ankle := Vector3.ZERO
	var from_basis := Basis.IDENTITY
	var to_basis := Basis.IDENTITY
	var to_yaw := 0.0
	# Results of the last pose.
	var ankle := Vector3.ZERO
	var foot_basis := Basis.IDENTITY
	var reached := true
	var steps := 0
	var last_step_length := 0.0

	func swing_phase() -> float:
		return 0.0 if planted else clampf(t / duration, 0.0, 1.0)

	func leg_length() -> float:
		return l1 + l2


func _ready() -> void:
	if not _ready_to_walk and mech_id != "":
		setup_from_id(mech_id)


func _physics_process(delta: float) -> void:
	if auto_tick and _ready_to_walk:
		tick(delta)


## Load res://mechs/<id>/<id>.glb and parts.json, add the model as a child.
func setup_from_id(id: String) -> void:
	mech_id = id
	var folder := "res://mechs/%s/" % id
	var scene := load(folder + id + ".glb") as PackedScene
	var layout: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder + "parts.json"))
	assert(scene != null and layout is Dictionary, "cannot load mech " + id)
	var model := scene.instantiate() as Node3D
	model.name = "Model"
	add_child(model)
	setup(model, layout)


## Take a model (child of this node, parts named per the shared contract)
## and its parts.json layout. Feet start planted under the rest stance.
func setup(model: Node3D, layout: Dictionary) -> void:
	_model = model
	var pivots := {}
	var entries := {}
	for part in layout.parts:
		pivots[part.name] = Vector3(part.pivot[0], part.pivot[1], part.pivot[2])
		entries[part.name] = part
	_pelvis = _find_part("pelvis")
	_pelvis_rest = pivots.pelvis
	knee_direction = _knee_direction_from_layout(layout, entries, pivots)
	_legs.clear()
	for side in SIDES:
		var leg := Leg.new()
		leg.side = side
		leg.upper = _find_part("leg_%s_upper" % side)
		leg.lower = _find_part("leg_%s_lower" % side)
		leg.foot = _find_part("leg_%s_foot" % side)
		leg.hip_rest = pivots["leg_%s_upper" % side]
		leg.knee_rest = pivots["leg_%s_lower" % side]
		leg.ankle_rest = pivots["leg_%s_foot" % side]
		leg.l1 = leg.hip_rest.distance_to(leg.knee_rest)
		leg.l2 = leg.knee_rest.distance_to(leg.ankle_rest)
		var line := (leg.ankle_rest - leg.hip_rest).normalized()
		var to_knee := leg.knee_rest - leg.hip_rest
		var perp := to_knee - line * to_knee.dot(line)
		# Model space faces -Z: a forward knee has perp.z < 0. A straight or
		# wrong-way rest knee takes its bend from the knee setting.
		if perp.length() < 0.02 or signf(-perp.z) != float(knee_direction):
			perp = Vector3(perp.x * 0.2, 0.0, -float(knee_direction))
			perp = perp - line * perp.dot(line)
		leg.pole_local = perp.normalized()
		# Same convention as LegIK.solve's normal: bend x bone line. Defined
		# even when the rest leg is dead straight.
		leg.rest_normal = leg.pole_local.cross(line).normalized()
		leg.sole = _sole_points(leg.foot, leg.ankle_rest.y)
		leg.rest_yaw = foot_rest_yaw(leg.foot as MeshInstance3D)
		leg.rest_reach = leg.hip_rest.z - leg.ankle_rest.z
		_legs[side] = leg
	_setup_upper_body(pivots)
	_ready_to_walk = true
	reset_stance()


## Plant both feet at their rest spots under the current position and heading.
func reset_stance() -> void:
	_yaw = rotation.y
	_last_yaw = _yaw
	_last_origin = global_position
	velocity = Vector3.ZERO
	_speed = 0.0
	_was_moving = false
	for side in SIDES:
		var leg: Leg = _legs[side]
		_plant_at(leg, _home_point(leg, global_position, _yaw), _yaw)
		leg.planted = true
		leg.planted_time = 1.0
	_body_y = _target_body_height(0.0)
	_body_vy = 0.0
	_pose()


## Something (the battle display) is aiming the torso: the scan and the run
## counter-turn blend out, leaving the torso on the aim yaw
## (set_torso_aim_yaw, straight ahead by default) over the hips.
func set_torso_aiming(aiming: bool) -> void:
	_torso_aiming = aiming


## Where the torso points (radians against the heading, + = to the left):
## the simulation's torso twist. 0 (the default) is straight ahead. The
## torso always follows it; a free (not aiming) torso scans and counter-turns
## on top of it, so the scan blending in or out never drags the torso away
## from the twist, and a twist that moves smoothly is drawn smoothly.
func set_torso_aim_yaw(yaw: float) -> void:
	if is_finite(yaw):
		_torso_aim_yaw = yaw


## An arm that aims or fires does not swing: it blends back to its rest pose.
func set_arm_aiming(side: String, aiming: bool) -> void:
	_arm_aiming[side] = aiming


## Swing of one arm against the default: an arm that carries a weapon
## swings ARMED_ARM_SWING, so its barrel does not dip at every stride.
func set_arm_swing_scale(side: String, scale: float) -> void:
	_arm_swing_scale[side] = scale


## A weapon fires now: bring the torso (and the arm, for "left" or "right")
## to bear at once, so the shot leaves an aimed gun, and hold it there for
## FIRE_HOLD seconds. Poses straight away. `yaw` is the twist the shot was
## fired with (the weapon_fired event's), when known: the shot pose uses it
## rather than whatever twist the display last had.
func aim_now(arm_side: String = "", yaw: float = NAN) -> void:
	if not _ready_to_walk:
		return
	if is_finite(yaw):
		_torso_aim_yaw = yaw
	_torso_hold = FIRE_HOLD
	_torso_free = 0.0
	_torso_yaw = -_hip_yaw + _torso_aim_yaw
	if arm_side in SIDES:
		_arm_hold[arm_side] = FIRE_HOLD
		_arm_free[arm_side] = 0.0
		_arm_pitch[arm_side] = 0.0
	_pose_upper_body()


## A destroyed arm is gone: the walker stops posing it. (An arm node that
## has been taken out of the model counts as lost without this call.)
func set_arm_destroyed(side: String, destroyed: bool) -> void:
	_arm_lost[side] = destroyed


func is_arm_lost(side: String) -> bool:
	if _arm_lost[side]:
		return true
	# Untyped: a freed node cannot be assigned to a typed variable.
	var arm: Variant = _arms.get(side)
	return arm == null or not is_instance_valid(arm) or not _model.is_ancestor_of(arm as Node)


## Torso turn (radians, + = to the left) against the heading, scan and run
## counter-rotation together.
func torso_yaw() -> float:
	return _hip_yaw + _torso_yaw


## Hip turn (radians) against the heading.
func hip_yaw() -> float:
	return _hip_yaw


## The scan's own angle (radians) before blending; within scan_limit_deg.
func scan_angle() -> float:
	return _scan_yaw


## Shoulder swing (radians, + = arm forward) applied this frame.
func arm_pitch(side: String) -> float:
	return _arm_pitch[side]


## How far a foot is ahead of its hip, against the rest pose, in half
## strides (about -1 at lift, +1 at landing).
func leg_reach(side: String) -> float:
	var leg: Leg = _legs[side]
	var hip := _pelvis.global_transform * (leg.hip_rest - _pelvis_rest)
	var fwd := Vector3(-sin(_yaw), 0.0, -cos(_yaw))
	var half := maxf(_stance_length * 0.5, 0.25)
	return clampf(((leg.ankle - hip).dot(fwd) - leg.rest_reach) / half, -1.3, 1.3)


## Planted heading of the foot's sole (radians, world yaw) as fitted.
func foot_yaw(side: String) -> float:
	var leg: Leg = _legs[side]
	return leg.yaw


## Gait scale: leg length over REFERENCE_LEG (clamped like scale_gait).
func gait_scale() -> float:
	return clampf((_legs.left as Leg).leg_length() / REFERENCE_LEG, 0.5, 3.0)


func set_leg_destroyed(side: String, destroyed: bool) -> void:
	(_legs[side] as Leg).destroyed = destroyed


## Pose `node` in place of one leg part ("upper", "lower" or "foot") from now
## on, for example an empty stand-in once the real part has been knocked off.
func replace_leg_part(side: String, part: String, node: Node3D) -> void:
	var leg: Leg = _legs[side]
	match part:
		"upper":
			leg.upper = node
		"lower":
			leg.lower = node
		"foot":
			leg.foot = node


func is_leg_destroyed(side: String) -> bool:
	return (_legs[side] as Leg).destroyed


func is_limping() -> bool:
	return _legs.left.destroyed or _legs.right.destroyed


func is_planted(side: String) -> bool:
	return (_legs[side] as Leg).planted


func foot_node(side: String) -> Node3D:
	return (_legs[side] as Leg).foot


## Ground point under a foot's ankle (where it is planted, or last planted).
func foot_point(side: String) -> Vector3:
	return (_legs[side] as Leg).point


func step_count(side: String) -> int:
	return (_legs[side] as Leg).steps


func leg_reached(side: String) -> bool:
	return (_legs[side] as Leg).reached


func pelvis_node() -> Node3D:
	return _pelvis


func ground_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()


## 0 = walking, 1 = running, blended by speed.
func run_blend(speed: float) -> float:
	return smoothstep(run_start_speed, run_full_speed, speed)


## Stance length the gait uses at a given ground speed (m).
func stance_length_for(speed: float) -> float:
	var leg: Leg = _legs.left
	var frac := lerpf(max_stance_fraction, run_stance_fraction, run_blend(speed))
	return clampf(speed * stance_time, min_stance, leg.leg_length() * frac)


## Swing duration at a given ground speed (s). Walking: heavy and slow, never
## longer than the stance allows so one foot is always down. Running: short
## swings that outlast the stance, giving a flight phase.
func swing_time_for(speed: float) -> float:
	var walk := lerpf(swing_time_slow, swing_time_fast, clampf(speed / speed_for_fast_swing, 0.0, 1.0))
	if speed > 0.05:
		walk = minf(walk, stance_length_for(speed) / speed - 2.0 * min_double_support)
	walk = maxf(walk, 0.25)
	var run := lerpf(run_swing_slow, run_swing_fast,
			clampf((speed - run_full_speed) / maxf(sprint_speed - run_full_speed, 0.1), 0.0, 1.0))
	return lerpf(walk, run, run_blend(speed))


## Gait clock timing at a speed: full cycle (s), the phase at which the right
## foot lifts (the left lifts at 0), and each foot's swing time. A destroyed
## leg drags: its swing is slower and the cycle stretches to fit it.
func gait_timing(speed: float) -> Dictionary:
	var r := run_blend(speed)
	var ts := swing_time_for(speed)
	var ts_l := ts * (drag_swing_factor if _legs.left.destroyed else 1.0)
	var ts_r := ts * (drag_swing_factor if _legs.right.destroyed else 1.0)
	var cycle := stance_length_for(speed) / maxf(speed, 0.05) + (ts_l + ts_r) * 0.5
	var split := 0.5
	if r < 0.5:
		cycle = maxf(cycle, ts_l + ts_r + 2.0 * min_double_support)
		split = clampf(0.5, (ts_l + min_double_support) / cycle, 1.0 - (ts_r + min_double_support) / cycle)
	return {"cycle": cycle, "split": split, "left": ts_l, "right": ts_r, "run": r}


func ground_normal(x: float, z: float) -> Vector3:
	var e := 0.4
	var dx: float = ground.height_at(x + e, z) - ground.height_at(x - e, z)
	var dz: float = ground.height_at(x, z + e) - ground.height_at(x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()


func tick(delta: float) -> void:
	if not _ready_to_walk or delta <= 0.0:
		return
	delta = minf(delta, MAX_TICK)
	_update_motion(delta)
	_update_gait(delta)
	_update_body(delta)
	_update_upper_body(delta)
	_pose()


# --- Motion ---------------------------------------------------------------

func _update_motion(delta: float) -> void:
	var origin := global_position
	if self_drive:
		var limp := limp_speed_factor if is_limping() else 1.0
		if _legs.left.destroyed and _legs.right.destroyed:
			limp = 0.0
		var want := Vector2(desired_velocity.x, desired_velocity.z)
		var target_speed := 0.0
		if want.length() > 0.05:
			var target_yaw := atan2(-want.x, -want.y)
			var turn := deg_to_rad(turn_rate_deg) * (0.5 if is_limping() else 1.0) * delta
			_yaw = rotate_toward(_yaw, target_yaw, turn)
			var diff := angle_difference(_yaw, target_yaw)
			target_speed = minf(want.length(), max_speed) * limp * maxf(cos(diff), 0.0)
		var rate := acceleration if target_speed > _speed else acceleration * 2.0
		_speed = move_toward(_speed, target_speed, rate * delta)
		origin += Vector3(-sin(_yaw), 0.0, -cos(_yaw)) * _speed * delta
		rotation.y = _yaw
	else:
		_yaw = rotation.y
	origin.y = ground.height_at(origin.x, origin.z)
	global_position = origin
	var v := (origin - _last_origin) / delta
	v.y = 0.0
	velocity = velocity.lerp(v, clampf(delta * 12.0, 0.0, 1.0)) if not self_drive else v
	_yaw_rate = angle_difference(_last_yaw, _yaw) / delta
	_last_origin = origin
	_last_yaw = _yaw


# --- Gait -----------------------------------------------------------------

func _home_point(leg: Leg, origin: Vector3, yaw: float) -> Vector3:
	var p := origin + Basis(Vector3.UP, yaw) * Vector3(leg.ankle_rest.x, 0.0, leg.ankle_rest.z)
	p.y = ground.height_at(p.x, p.z)
	return p


func _other(leg: Leg) -> Leg:
	return _legs["right" if leg.side == "left" else "left"]


func _update_gait(delta: float) -> void:
	var speed := ground_speed()
	var moving := speed > 0.15
	_stance_length = stance_length_for(speed) if moving else 0.0
	_run = run_blend(speed)
	var timing := gait_timing(speed)

	for side in SIDES:
		var leg: Leg = _legs[side]
		if leg.planted:
			leg.planted_time += delta
			continue
		leg.t += delta
		if leg.t >= leg.duration:
			_land(leg)
		elif leg.t < leg.duration * 0.7:
			# Follow speed and turn changes until the foot commits to landing.
			_aim_swing(leg, speed if moving else 0.0, timing)

	if _legs.left.destroyed and _legs.right.destroyed:
		return
	if moving:
		_clock_steps(delta, speed, timing)
	else:
		_settle_steps()
	_was_moving = moving


# A lift is allowed for the foot whose turn it is, once the other foot is
# down (walking) or well into its own swing (running: flight phase).
func _can_lift(leg: Leg, run: float) -> bool:
	if leg.side != _next_side or not leg.planted or leg.planted_time < 0.05:
		return false
	var other := _other(leg)
	if other.planted:
		return other.planted_time >= min_double_support * (1.0 - run)
	return run > 0.3 and other.t >= other.duration * 0.5


# Moving: a clock drives the steps, timed against the speed, not chased
# after the body. An event that is not allowed yet holds the clock; an event
# for the wrong foot (after a settle or forced step) is skipped, so the feet
# always alternate.
func _clock_steps(delta: float, speed: float, timing: Dictionary) -> void:
	var split: float = timing.split
	var run: float = timing.run
	if not _was_moving:
		_phase = (split if _next_side == "right" else 1.0) - 0.0005
	var next := _phase + delta / float(timing.cycle)
	if _phase < split and next >= split:
		var right: Leg = _legs.right
		if _next_side == "right":
			if _can_lift(right, run):
				_start_swing(right, speed, timing)
			else:
				next = split - 0.0001
	if next >= 1.0:
		var left: Leg = _legs.left
		if _next_side == "left" and not _can_lift(left, run):
			next = 1.0 - 0.0001
		else:
			if _next_side == "left":
				_start_swing(left, speed, timing)
			next -= 1.0
	_phase = next


# Standing or turning on the spot: when a foot is out of place, step the feet
# in turn (still alternating) until both are home.
func _settle_steps() -> void:
	for side in SIDES:
		var leg: Leg = _legs[side]
		if not leg.planted or leg.planted_time < min_double_support:
			return
	var off := false
	for side in SIDES:
		var leg: Leg = _legs[side]
		var e := _home_point(leg, global_position, _yaw) - leg.point
		e.y = 0.0
		if e.length() > settle_distance or absf(angle_difference(leg.yaw, _yaw)) > 0.35:
			off = true
	if off:
		_start_swing(_legs[_next_side], 0.0, gait_timing(0.0))


# Where a swinging foot will land: half a stance ahead of where the hip will
# be, so the foot passes under the hip mid-stance and lifts again half a
# stance behind it.
func _aim_swing(leg: Leg, speed: float, timing: Dictionary) -> void:
	var remaining := maxf(leg.duration - leg.t, 0.0)
	var vdir := velocity.normalized() if speed > 0.0 else Vector3.ZERO
	var yaw_then := _yaw + clampf(_yaw_rate, -1.5, 1.5) * remaining
	var ahead := speed * maxf(float(timing.cycle) - float(timing[leg.side]), 0.0) * 0.5
	ahead = minf(ahead, leg.leg_length() * run_stance_fraction * 0.5)
	var target := _home_point(leg, global_position + velocity * remaining, yaw_then) + vdir * ahead
	leg.to_yaw = yaw_then + (0.18 * (1.0 if leg.side == "left" else -1.0) if leg.destroyed else 0.0)
	var fit := _fit_plant(leg, target, leg.to_yaw)
	leg.to_point = fit.point
	leg.to_ankle = fit.ankle
	leg.to_basis = fit.basis


func _start_swing(leg: Leg, speed: float, timing: Dictionary) -> void:
	if not leg.planted:
		return
	var dur: float = timing[leg.side]
	leg.planted = false
	leg.t = 0.0
	leg.duration = dur
	leg.from_point = leg.point
	leg.from_ankle = leg.plant_ankle
	leg.from_basis = leg.plant_basis
	_aim_swing(leg, speed, timing)
	var horizontal := Vector2(leg.to_point.x - leg.point.x, leg.to_point.z - leg.point.z).length()
	if leg.destroyed:
		leg.lift = 0.04
	else:
		var top := lerpf(1.0, 1.5, float(timing.get("run", 0.0)))
		leg.lift = clampf(leg.leg_length() * lift_fraction * (0.45 + horizontal / 4.0), 0.2, top)
	_next_side = "right" if leg.side == "left" else "left"
	step_started.emit(leg.side)


func _land(leg: Leg) -> void:
	leg.planted = true
	leg.planted_time = 0.0
	leg.point = leg.to_point
	leg.yaw = leg.to_yaw
	leg.plant_ankle = leg.to_ankle
	leg.plant_basis = leg.to_basis
	leg.steps += 1
	leg.last_step_length = Vector2(leg.to_point.x - leg.from_point.x, leg.to_point.z - leg.from_point.z).length()
	var weight := clampf(leg.last_step_length / 2.0, 0.35, 1.3) * (1.0 + 1.5 * _run)
	if leg.destroyed:
		weight *= 0.5
	_body_vy -= footfall_impact * weight
	_surge_v += footfall_surge * weight
	step_landed.emit(leg.side, leg.from_point, leg.to_point)


# --- Feet -----------------------------------------------------------------

# Sole sample points relative to the ankle (foot space): the corners, edge
# midpoints and centre of the bottom of the foot's bounding box.
static func _sole_points(foot: Node3D, ankle_height: float) -> PackedVector3Array:
	var box := AABB(Vector3(-0.4, -ankle_height, -0.7), Vector3(0.8, ankle_height, 1.4))
	var mi := foot as MeshInstance3D
	if mi != null and mi.mesh != null:
		box = mi.mesh.get_aabb()
	var pts := PackedVector3Array()
	var y := box.position.y
	for fx in [0.0, 0.5, 1.0]:
		for fz in [0.0, 0.5, 1.0]:
			pts.append(Vector3(box.position.x + box.size.x * fx, y, box.position.z + box.size.z * fz))
	return pts


# Pose a foot so its sole fits the ground at `point` with heading `yaw`:
# tilt from heights at toe, heel and both sides, then set it down so the
# lowest sole point just touches. Returns {point, ankle, basis}.
func _fit_plant(leg: Leg, point: Vector3, yaw: float) -> Dictionary:
	yaw -= leg.rest_yaw
	var flat := Basis(Vector3.UP, yaw)
	var lo := leg.sole[0]
	var hi := leg.sole[leg.sole.size() - 1]
	var c := Vector3(point.x, 0.0, point.z)
	var toe := c + flat * Vector3(0, 0, lo.z)
	var heel := c + flat * Vector3(0, 0, hi.z)
	var lft := c + flat * Vector3(lo.x, 0, 0)
	var rgt := c + flat * Vector3(hi.x, 0, 0)
	toe.y = ground.height_at(toe.x, toe.z)
	heel.y = ground.height_at(heel.x, heel.z)
	lft.y = ground.height_at(lft.x, lft.z)
	rgt.y = ground.height_at(rgt.x, rgt.z)
	var n := (rgt - lft).cross(toe - heel).normalized()
	if n.y < 0.2:
		n = Vector3.UP
	var basis := _foot_basis(yaw, n)
	var gy: float = ground.height_at(point.x, point.z)
	var ankle := Vector3(point.x, gy, point.z) + basis * Vector3(0.0, -lo.y, 0.0)
	ankle.y += _sole_depth(leg, ankle, basis)
	return {"point": Vector3(point.x, gy, point.z), "ankle": ankle, "basis": basis}


# How far the foot must rise (negative: may drop) for its lowest sole point
# to sit exactly on the ground.
func _sole_depth(leg: Leg, ankle: Vector3, basis: Basis) -> float:
	var depth := -INF
	for s in leg.sole:
		var w := ankle + basis * s
		depth = maxf(depth, float(ground.height_at(w.x, w.z)) - w.y)
	return depth


# Where the ankle and foot orientation are this frame.
func _foot_pose(leg: Leg) -> void:
	if leg.planted:
		leg.ankle = leg.plant_ankle
		leg.foot_basis = leg.plant_basis
		return
	var s := leg.swing_phase()
	# Heavy swing: slow to break away, fast through the middle, firm plant.
	var k := s * s * (3.0 - 2.0 * s)
	# Lift peaks early and comes down steep, so the foot is set down, not floated.
	var arc := sin(PI * pow(s, 0.75))
	var p := leg.from_ankle.lerp(leg.to_ankle, k) + Vector3.UP * leg.lift * arc
	var flat := leg.from_basis.slerp(leg.to_basis, k)
	var pitch := -0.22 * arc if not leg.destroyed else -0.4 * sin(PI * s)
	var basis := flat * Basis(Vector3.RIGHT, pitch)
	# Keep every part of the sole above the ground (a dragged toe scrapes
	# along the surface instead of cutting into it).
	p.y += maxf(_sole_depth(leg, p, basis), 0.0)
	leg.ankle = p
	leg.foot_basis = basis


func _plant_at(leg: Leg, point: Vector3, yaw: float) -> void:
	var fit := _fit_plant(leg, point, yaw)
	leg.point = fit.point
	leg.yaw = yaw
	leg.plant_ankle = fit.ankle
	leg.plant_basis = fit.basis


func _foot_basis(yaw: float, normal: Vector3) -> Basis:
	var tilt := Basis.IDENTITY
	var axis := Vector3.UP.cross(normal)
	if axis.length() > 1e-5:
		tilt = Basis(axis.normalized(), Vector3.UP.angle_to(normal))
	return tilt * Basis(Vector3.UP, yaw)


# --- Body -----------------------------------------------------------------

func _feet_ground_y() -> float:
	var ys := 0.0
	for side in SIDES:
		var leg: Leg = _legs[side]
		if leg.planted:
			ys += leg.point.y
		else:
			var s := leg.swing_phase()
			ys += lerpf(leg.from_point.y, leg.to_point.y, s * s * (3.0 - 2.0 * s))
	return ys / 2.0


func _target_body_height(phase_bob: float) -> float:
	var y := _feet_ground_y() + _pelvis_rest.y - crouch_per_stance * _stance_length - run_crouch * _run + phase_bob
	if is_limping():
		y -= 0.22
	return y


func _update_body(delta: float) -> void:
	# Bob and sway come from the swing phase of whichever foot is in the air.
	var bob := 0.0
	var sway := 0.0
	var roll := 0.0
	var motion := clampf(_stance_length / 2.0, 0.0, 1.0)
	for side in SIDES:
		var leg: Leg = _legs[side]
		if leg.planted:
			continue
		var w := sin(PI * leg.swing_phase())
		var toward_stance := 1.0 if leg.side == "left" else -1.0
		bob += bob_height * w * motion
		sway += sway_width * w * toward_stance * maxf(motion, 0.3) * (1.0 - 0.6 * _run)
		roll += deg_to_rad(sway_roll_deg) * w * toward_stance * maxf(motion, 0.3)
	if is_limping():
		var good := 1.0 if _legs.left.destroyed else -1.0
		sway += 0.16 * good
		roll += deg_to_rad(4.0) * good
	var target := _target_body_height(bob)
	# Heavy springs: the pelvis lags its target, sags and checks back on each
	# footfall.
	# Integrated in short sub-steps: one long frame (a slow machine, a stall)
	# in a single explicit step is unstable once w0 * dt passes 2, and the
	# springs run off to infinity.
	var w0 := TAU * body_spring_hz
	var n := ceili(delta / SPRING_STEP)
	var h := delta / n
	for i in n:
		var acc := w0 * w0 * (target - _body_y) - 2.0 * body_spring_damping * w0 * _body_vy
		_body_vy += acc * h
		_body_y += _body_vy * h
		var sacc := -w0 * w0 * _surge - 2.0 * body_spring_damping * w0 * _surge_v
		_surge_v += sacc * h
		_surge += _surge_v * h
	var f := clampf(delta * 5.0, 0.0, 1.0)
	_sway = lerpf(_sway, sway, f)
	_roll = lerpf(_roll, roll, f)
	var lean_deg := clampf(ground_speed() * lean_deg_per_mps, 0.0, 4.0) + run_lean_deg * _run
	_lean = lerpf(_lean, -deg_to_rad(lean_deg), f)


func _recover_body() -> void:
	nonfinite_recoveries += 1
	_body_y = _target_body_height(0.0)
	_body_vy = 0.0
	_surge = 0.0
	_surge_v = 0.0
	_sway = 0.0
	_roll = 0.0
	_lean = 0.0
	_hip_yaw = 0.0
	_torso_yaw = 0.0
	if not is_finite(_body_y):
		_body_y = global_position.y + _pelvis_rest.y


func _pelvis_transform(y: float) -> Transform3D:
	var yaw_basis := Basis(Vector3.UP, _yaw)
	var basis := yaw_basis * Basis(Vector3.UP, _hip_yaw) * Basis(Vector3.FORWARD, _roll) * Basis(Vector3.RIGHT, _lean)
	var origin := global_position + yaw_basis * Vector3(_pelvis_rest.x + _sway, 0.0, _pelvis_rest.z + _surge)
	origin.y = y
	return Transform3D(basis, origin)


# Highest pelvis height at which every hip still reaches its ankle.
func _reach_limit(t: Transform3D) -> float:
	var limit := INF
	for side in SIDES:
		var leg: Leg = _legs[side]
		var hip := t * (leg.hip_rest - _pelvis_rest)
		var r := leg.leg_length() * 0.985
		var dxz := Vector2(hip.x - leg.ankle.x, hip.z - leg.ankle.z).length()
		var dy := sqrt(maxf(r * r - dxz * dxz, 0.0))
		limit = minf(limit, t.origin.y + (leg.ankle.y + dy - hip.y))
	return limit


func _pose() -> void:
	for side in SIDES:
		_foot_pose(_legs[side])
	var t := _pelvis_transform(_body_y)
	var limit := _reach_limit(t)
	if _body_y > limit:
		_body_y = maxf(limit, _feet_ground_y() + _pelvis_rest.y * min_pelvis_fraction)
		_body_vy = minf(_body_vy, 0.0)
		t = _pelvis_transform(_body_y)
	# A planted foot the hip can no longer reach lifts; it is never dragged.
	for side in SIDES:
		var leg: Leg = _legs[side]
		var hip := t * (leg.hip_rest - _pelvis_rest)
		if leg.planted and hip.distance_to(leg.ankle) > leg.leg_length() * 0.999:
			emergency_lifts += 1
			_start_swing(leg, ground_speed(), gait_timing(ground_speed()))
			_foot_pose(leg)
	if not t.is_finite():
		# Never pose from a broken body state: start the body over.
		_recover_body()
		t = _pelvis_transform(_body_y)
	_pelvis.global_transform = t
	for side in SIDES:
		var leg: Leg = _legs[side]
		var hip := t * (leg.hip_rest - _pelvis_rest)
		var pole := t.basis * leg.pole_local
		var sol := LegIK.solve(hip, leg.ankle, leg.l1, leg.l2, pole)
		var knee: Vector3 = sol.knee
		var ankle: Vector3 = sol.ankle
		var normal: Vector3 = sol.normal
		leg.reached = sol.reached
		var rest_upper := leg.knee_rest - leg.hip_rest
		var rest_lower := leg.ankle_rest - leg.knee_rest
		leg.upper.global_transform = Transform3D(
				LegIK.bone_basis(rest_upper, leg.rest_normal, knee - hip, normal), hip)
		leg.lower.global_transform = Transform3D(
				LegIK.bone_basis(rest_lower, leg.rest_normal, ankle - knee, normal), knee)
		leg.foot.global_transform = Transform3D(leg.foot_basis, ankle)
	_pose_upper_body()


# --- Upper body -----------------------------------------------------------

func _setup_upper_body(pivots: Dictionary) -> void:
	_torso = _model.find_child("torso", true, false) as Node3D
	if _torso != null:
		_torso_rest = _torso.transform
	_arms.clear()
	_arm_rest.clear()
	for side in SIDES:
		var arm := _model.find_child("arm_%s_upper" % side, true, false) as Node3D
		if arm != null:
			_arms[side] = arm
			_arm_rest[side] = arm.transform
	_torso_yaw = 0.0
	_hip_yaw = 0.0
	_scan_seeded = false


func _scan_pick() -> void:
	var lim := deg_to_rad(scan_limit_deg)
	if _scan_rng.randf() < 0.3:
		_scan_target = 0.0
	else:
		# Mostly look the other way from where it looks now.
		var side := -signf(_scan_yaw) if absf(_scan_yaw) > 0.02 else (1.0 if _scan_rng.randf() < 0.5 else -1.0)
		if _scan_rng.randf() < 0.25:
			side = -side
		_scan_target = side * _scan_rng.randf_range(0.35, 1.0) * lim
	_scan_hold = _scan_rng.randf_range(0.8, 3.5)


# The pilot's scan: pick a bearing, turn to it at a slow, eased rate, hold a
# while, pick the next. Seeded, so a run repeats exactly.
func _update_scan(delta: float, inv: float) -> void:
	if not _scan_seeded:
		_scan_rng.seed = scan_seed
		_scan_seeded = true
		_scan_yaw = 0.0
		_scan_vel = 0.0
		_scan_target = 0.0
		_scan_hold = _scan_rng.randf_range(0.5, 2.0)
	var lim := deg_to_rad(scan_limit_deg)
	var rate := deg_to_rad(scan_rate_deg) * inv
	var err := _scan_target - _scan_yaw
	if absf(err) < deg_to_rad(0.5):
		_scan_hold -= delta
		if _scan_hold <= 0.0:
			_scan_pick()
	var want_v := clampf(err * 1.5, -rate, rate)
	_scan_vel = move_toward(_scan_vel, want_v, rate * 1.5 * delta)
	_scan_yaw = clampf(_scan_yaw + _scan_vel * delta, -lim, lim)


func _update_upper_body(delta: float) -> void:
	var inv := 1.0 / sqrt(gait_scale())
	var speed := ground_speed()
	var go := clampf(speed / 0.8, 0.0, 1.0)
	_update_scan(delta, inv)
	_scan_on = move_toward(_scan_on, 1.0 if speed > 0.3 else 0.0, delta / 1.5)
	var blend := delta / maxf(aim_blend_time, 0.01)
	_torso_hold = maxf(_torso_hold - delta, 0.0)
	_torso_free = move_toward(_torso_free, 0.0 if _torso_aiming or _torso_hold > 0.0 else 1.0, blend)
	var reach := {}
	for side in SIDES:
		reach[side] = leg_reach(side) * go
		_arm_hold[side] = maxf(_arm_hold[side] - delta, 0.0)
		var held: bool = _arm_aiming[side] or _arm_hold[side] > 0.0
		_arm_free[side] = move_toward(_arm_free[side], 0.0 if held else 1.0, blend)
	# Light smoothing only: the swing must stay in time with the legs.
	var f := clampf(delta * 25.0, 0.0, 1.0)
	# Hips turn toward the leading leg in the run (left leg ahead: left hip
	# forward, a turn to the right).
	var hip := -deg_to_rad(hip_turn_run_deg) * inv * _run * (float(reach.left) - float(reach.right)) * 0.5
	_hip_yaw = lerpf(_hip_yaw, hip, f)
	var free := smoothstep(0.0, 1.0, _torso_free)
	var scan := _scan_yaw * smoothstep(0.0, 1.0, _scan_on)
	_torso_yaw = -_hip_yaw + _torso_aim_yaw + free * (scan - counter_rotation * _run * _hip_yaw)
	var amp := deg_to_rad(lerpf(arm_swing_walk_deg, arm_swing_run_deg, _run)) * inv
	for side in SIDES:
		var opposite := "right" if side == "left" else "left"
		var want := amp * float(_arm_swing_scale[side]) * clampf(float(reach[opposite]), -1.0, 1.0) \
				* smoothstep(0.0, 1.0, _arm_free[side])
		if is_arm_lost(side):
			want = 0.0
		_arm_pitch[side] = lerpf(_arm_pitch[side], want, f)


func _pose_upper_body() -> void:
	if is_instance_valid(_torso):
		_torso.transform = Transform3D(Basis(Vector3.UP, _torso_yaw) * _torso_rest.basis, _torso_rest.origin)
	for side in _arms:
		if is_arm_lost(side):
			continue
		var arm: Node3D = _arms[side]
		var rest: Transform3D = _arm_rest[side]
		arm.transform = Transform3D(Basis(Vector3.RIGHT, _arm_pitch[side]) * rest.basis, rest.origin)


# --- Layout ---------------------------------------------------------------

## The foot mesh's own turn in the model (yaw, radians, + = toe to the left,
## the same sense as a heading): the direction of the long side of the
## smallest rectangle round the bottom of the foot, read in the rest pose.
## 0 when the sole has no clear long side (near square) or no mesh.
static func foot_rest_yaw(foot: MeshInstance3D, xf: Transform3D = Transform3D.IDENTITY) -> float:
	if foot == null or foot.mesh == null:
		return 0.0
	var cached := xf == Transform3D.IDENTITY
	var key := foot.mesh.get_instance_id()
	if cached and _rest_yaw_cache.has(key):
		return _rest_yaw_cache[key]
	var yaw := _sole_yaw(foot.mesh, xf)
	if cached:
		_rest_yaw_cache[key] = yaw
	return yaw


static func _sole_yaw(mesh: Mesh, xf: Transform3D) -> float:
	var pts := PackedVector3Array()
	var lo := INF
	var hi := -INF
	for s in mesh.get_surface_count():
		for v in mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array:
			var w := xf * v
			pts.append(w)
			lo = minf(lo, w.y)
			hi = maxf(hi, w.y)
	var cut := lo + (hi - lo) * 0.3
	var sole := PackedVector2Array()
	for w in pts:
		if w.y <= cut:
			sole.append(Vector2(w.x, w.z))
	sole = Geometry2D.convex_hull(sole)
	if sole.size() < 3:
		return 0.0
	var best := 0.0
	var best_area := INF
	var ratio := 1.0
	for i in 361:
		var a := deg_to_rad(-45.0 + i * 0.25)
		var c := cos(a)
		var sn := sin(a)
		var x0 := INF
		var x1 := -INF
		var z0 := INF
		var z1 := -INF
		for q in sole:
			var x := q.x * c - q.y * sn
			var z := q.x * sn + q.y * c
			x0 = minf(x0, x)
			x1 = maxf(x1, x)
			z0 = minf(z0, z)
			z1 = maxf(z1, z)
		var area := (x1 - x0) * (z1 - z0)
		if area < best_area:
			best_area = area
			best = a
			ratio = (z1 - z0) / maxf(x1 - x0, 1e-6)
	return best if ratio >= 1.15 else 0.0



func _find_part(part_name: String) -> Node3D:
	var node := _model.find_child(part_name, true, false) as Node3D
	assert(node != null, "%s: missing part %s" % [mech_id, part_name])
	return node


## Knee direction: an explicit "knee": "forward" | "reverse" on the lower leg
## entries (or "knee_direction" at the top of parts.json) wins; otherwise it
## is read from the rest pose: which side of the hip-ankle line the knee
## pivot sits on.
static func _knee_direction_from_layout(layout: Dictionary, entries: Dictionary, pivots: Dictionary) -> int:
	var explicit: Variant = layout.get("knee_direction", null)
	for side in SIDES:
		var e: Dictionary = entries["leg_%s_lower" % side]
		if e.has("knee"):
			explicit = e.knee
	if explicit != null:
		return -1 if String(explicit) == "reverse" else 1
	var sum := 0.0
	for side in SIDES:
		var hip: Vector3 = pivots["leg_%s_upper" % side]
		var knee: Vector3 = pivots["leg_%s_lower" % side]
		var ankle: Vector3 = pivots["leg_%s_foot" % side]
		var line := (ankle - hip).normalized()
		var perp := (knee - hip) - line * (knee - hip).dot(line)
		sum += -perp.z
	return 1 if sum >= 0.0 else -1
