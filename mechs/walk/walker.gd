class_name MechWalker
extends Node3D
## Code-driven walk for a mech built from rigid parts (mechs/<id>/<id>.glb
## plus parts.json). No skeleton, no animation data: every frame this node
## places the feet on the ground, steps them, solves both legs with two-bone
## IK and moves the pelvis. Torso, head and arms ride on the pelvis and are
## never posed here.
##
## The walker node itself is the mech's ground frame: its x, z is where the
## mech stands, its rotation.y is the heading (same convention as the
## simulation: forward = (-sin h, -cos h)). Two ways to move it:
##  - self_drive = true: set `desired_velocity` (world, xz) and the walker
##    accelerates, turns and moves itself with heavy inertia.
##  - self_drive = false: something else (the battle display) sets
##    position and rotation.y every frame; the walker reads the motion.

signal step_started(side: String)
signal step_landed(side: String, from_point: Vector3, to_point: Vector3)

const SIDES: Array[String] = ["left", "right"]

## Mech id under res://mechs/. Loaded in _ready unless setup() ran first.
@export var mech_id := ""
## Run tick() from _physics_process. Tests turn this off and tick by hand.
@export var auto_tick := true
@export var self_drive := true

@export_group("Locomotion (self drive)")
@export var max_speed := 6.0
@export var acceleration := 2.5
@export var turn_rate_deg := 70.0
## Fraction of speed and turn rate left with a leg destroyed.
@export var limp_speed_factor := 0.25

@export_group("Gait")
## Stance length (how far a planted foot travels back under the body) per
## m/s of speed: stance lasts about this many seconds at low speed.
@export var stance_time := 1.15
## Longest stance as a fraction of leg length.
@export var max_stance_fraction := 0.78
@export var min_stance := 0.5
## Slowest swing (seconds), used at low speed. Swings speed up with speed.
@export var swing_time_slow := 0.85
@export var swing_time_fast := 0.42
@export var speed_for_fast_swing := 8.0
## Minimum time both feet are down between steps.
@export var min_double_support := 0.12
## A destroyed leg's swing takes this many times longer (it drags).
@export var drag_swing_factor := 2.2
## Foot lift as a fraction of leg length, scaled by step length.
@export var lift_fraction := 0.13
## Standing still: re-step a foot that is this far from its rest spot.
@export var settle_distance := 0.35

@export_group("Body")
@export var bob_height := 0.07
@export var sway_width := 0.11
@export var sway_roll_deg := 1.6
@export var lean_deg_per_mps := 0.5
@export var crouch_per_stance := 0.06
## Downward kick (m/s) given to the pelvis spring when a foot lands.
@export var footfall_impact := 0.9
@export var body_spring_hz := 1.9
@export var body_spring_damping := 0.55

## Any object with height_at(x, z) -> float (the terrain contract).
var ground: Object = Ground.new()
## Self drive input: wanted ground velocity, world xz.
var desired_velocity := Vector3.ZERO
## Current ground velocity (world, y = 0).
var velocity := Vector3.ZERO
## +1 knees bend forward, -1 reverse-jointed. Read from the part layout.
var knee_direction := 1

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
var _sway := 0.0
var _roll := 0.0
var _lean := 0.0
var _next_side := "left"
var _stance_length := 0.0
var _phase := 0.0
var _was_moving := false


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
	var destroyed := false
	# Ground contact: the sole point under the ankle, and the foot's heading
	# and ground normal there.
	var point := Vector3.ZERO
	var yaw := 0.0
	var normal := Vector3.UP
	var planted := true
	var planted_time := 0.0
	# Swing.
	var t := 0.0
	var duration := 1.0
	var lift := 0.5
	var from_point := Vector3.ZERO
	var to_point := Vector3.ZERO
	var from_yaw := 0.0
	var to_yaw := 0.0
	var from_normal := Vector3.UP
	var to_normal := Vector3.UP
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
		var to_ankle := leg.ankle_rest - leg.hip_rest
		var to_knee := leg.knee_rest - leg.hip_rest
		leg.rest_normal = to_knee.cross(to_ankle).normalized()
		var perp := to_knee - to_ankle.normalized() * to_knee.dot(to_ankle.normalized())
		# Model space faces -Z: a forward knee has perp.z < 0.
		if perp.length() < 0.02 or signf(-perp.z) != float(knee_direction):
			perp = Vector3(perp.x * 0.2, 0.0, -float(knee_direction))
		leg.pole_local = perp.normalized()
		_legs[side] = leg
	_ready_to_walk = true
	reset_stance()


## Plant both feet at their rest spots under the current position and heading.
func reset_stance() -> void:
	_yaw = rotation.y
	_last_yaw = _yaw
	_last_origin = global_position
	velocity = Vector3.ZERO
	_speed = 0.0
	for side in SIDES:
		var leg: Leg = _legs[side]
		leg.point = _home_point(leg, global_position, _yaw)
		leg.yaw = _yaw
		leg.normal = ground_normal(leg.point.x, leg.point.z)
		leg.planted = true
		leg.planted_time = 1.0
	_body_y = _target_body_height(0.0)
	_body_vy = 0.0
	_pose()


func set_leg_destroyed(side: String, destroyed: bool) -> void:
	(_legs[side] as Leg).destroyed = destroyed


func is_leg_destroyed(side: String) -> bool:
	return (_legs[side] as Leg).destroyed


func is_limping() -> bool:
	return _legs.left.destroyed or _legs.right.destroyed


func is_planted(side: String) -> bool:
	return (_legs[side] as Leg).planted


func foot_node(side: String) -> Node3D:
	return (_legs[side] as Leg).foot


## Contact point (sole, on the ground) of a foot.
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


## Stance length the gait uses at a given ground speed (m).
func stance_length_for(speed: float) -> float:
	var leg: Leg = _legs.left
	var max_l := leg.leg_length() * max_stance_fraction
	return clampf(speed * stance_time, min_stance, max_l)


## Swing duration at a given ground speed (s). Heavier and slower at low speed;
## never longer than the stance allows, so one foot is always down.
func swing_time_for(speed: float) -> float:
	var t := lerpf(swing_time_slow, swing_time_fast, clampf(speed / speed_for_fast_swing, 0.0, 1.0))
	if speed > 0.05:
		t = minf(t, stance_length_for(speed) / speed - 2.0 * min_double_support)
	return maxf(t, 0.25)


func ground_normal(x: float, z: float) -> Vector3:
	var e := 0.4
	var dx: float = ground.height_at(x + e, z) - ground.height_at(x - e, z)
	var dz: float = ground.height_at(x, z + e) - ground.height_at(x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()


func tick(delta: float) -> void:
	if not _ready_to_walk or delta <= 0.0:
		return
	_update_motion(delta)
	_update_gait(delta)
	_update_body(delta)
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
			target_speed = minf(want.length(), max_speed * limp) * maxf(cos(diff), 0.0)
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


## Gait clock timing at a speed: full cycle (s), the phase at which the right
## foot lifts (the left lifts at 0), and each foot's swing time. A destroyed
## leg drags: its swing is slower and the cycle stretches to fit it.
func gait_timing(speed: float) -> Dictionary:
	var ts := swing_time_for(speed)
	var ts_l := ts * (drag_swing_factor if _legs.left.destroyed else 1.0)
	var ts_r := ts * (drag_swing_factor if _legs.right.destroyed else 1.0)
	var cycle := stance_length_for(speed) / maxf(speed, 0.05) + (ts_l + ts_r) * 0.5
	cycle = maxf(cycle, ts_l + ts_r + 2.0 * min_double_support)
	var split := clampf(0.5, (ts_l + min_double_support) / cycle, 1.0 - (ts_r + min_double_support) / cycle)
	return {"cycle": cycle, "split": split, "left": ts_l, "right": ts_r}


func _update_gait(delta: float) -> void:
	var speed := ground_speed()
	var moving := speed > 0.15
	_stance_length = stance_length_for(speed) if moving else 0.0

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
			_aim_swing(leg, speed if moving else 0.0, gait_timing(speed))

	if _legs.left.destroyed and _legs.right.destroyed:
		return
	if moving:
		_clock_steps(delta, speed)
	else:
		_settle_steps()
	_was_moving = moving


# Walking: a clock drives the steps so left and right always alternate and
# every step is timed against the speed, not chased after the body.
func _clock_steps(delta: float, speed: float) -> void:
	var timing := gait_timing(speed)
	var split: float = timing.split
	if not _was_moving:
		# Start with the foot that is further behind, almost at once.
		var lag_l := _lag(_legs.left)
		var lag_r := _lag(_legs.right)
		_phase = (split if lag_r > lag_l else 1.0) - 0.001
	var prev := _phase
	_phase += delta / float(timing.cycle)
	if prev < split and _phase >= split:
		_start_swing(_legs.right, speed, timing)
	if _phase >= 1.0:
		_phase -= 1.0
		_start_swing(_legs.left, speed, timing)


func _lag(leg: Leg) -> float:
	var e := _home_point(leg, global_position, _yaw) - leg.point
	return e.dot(velocity.normalized())


# Standing or turning on the spot: re-plant a foot that is out of place, one
# at a time.
func _settle_steps() -> void:
	for side in SIDES:
		var leg: Leg = _legs[side]
		if not leg.planted or leg.planted_time < min_double_support:
			return
	var best: Leg = null
	var best_err := 0.0
	for side in SIDES:
		var leg: Leg = _legs[side]
		var e := _home_point(leg, global_position, _yaw) - leg.point
		e.y = 0.0
		var err := e.length()
		if err < settle_distance and absf(angle_difference(leg.yaw, _yaw)) < 0.35:
			continue
		err += 0.05 if side == _next_side else 0.0
		if err > best_err:
			best_err = err
			best = leg
	if best != null:
		_start_swing(best, 0.0, gait_timing(0.0))


# Where a swinging foot will land. Land half a stance ahead of where the hip
# will be, so the foot passes under the hip mid-stance and lifts again half a
# stance behind it.
func _aim_swing(leg: Leg, speed: float, timing: Dictionary) -> void:
	var remaining := maxf(leg.duration - leg.t, 0.0)
	var vdir := velocity.normalized() if speed > 0.0 else Vector3.ZERO
	var yaw_then := _yaw + clampf(_yaw_rate, -1.5, 1.5) * remaining
	var ahead := speed * (float(timing.cycle) - float(timing[leg.side])) * 0.5
	var target := _home_point(leg, global_position + velocity * remaining, yaw_then) + vdir * ahead
	target.y = ground.height_at(target.x, target.z)
	leg.to_point = target
	leg.to_yaw = yaw_then + (0.18 * (1.0 if leg.side == "left" else -1.0) if leg.destroyed else 0.0)
	leg.to_normal = ground_normal(target.x, target.z)


func _start_swing(leg: Leg, speed: float, timing: Dictionary) -> void:
	if not leg.planted:
		return
	var dur: float = timing[leg.side]
	leg.planted = false
	leg.t = 0.0
	leg.duration = dur
	leg.from_point = leg.point
	leg.from_yaw = leg.yaw
	leg.from_normal = leg.normal
	_aim_swing(leg, speed, timing)
	var target := leg.to_point
	var horizontal := Vector2(target.x - leg.point.x, target.z - leg.point.z).length()
	if leg.destroyed:
		leg.lift = 0.04
	else:
		leg.lift = clampf(leg.leg_length() * lift_fraction * (0.45 + horizontal / 4.0), 0.2, 1.0)
	_next_side = "right" if leg.side == "left" else "left"
	step_started.emit(leg.side)


func _land(leg: Leg) -> void:
	leg.planted = true
	leg.planted_time = 0.0
	leg.point = leg.to_point
	leg.yaw = leg.to_yaw
	leg.normal = leg.to_normal
	leg.steps += 1
	leg.last_step_length = Vector2(leg.to_point.x - leg.from_point.x, leg.to_point.z - leg.from_point.z).length()
	var weight := clampf(leg.last_step_length / 2.0, 0.35, 1.3)
	_body_vy -= footfall_impact * weight * (0.5 if leg.destroyed else 1.0)
	step_landed.emit(leg.side, leg.from_point, leg.to_point)


# Where the sole point and foot orientation are this frame.
func _foot_pose(leg: Leg) -> void:
	var h := leg.ankle_rest.y
	if leg.planted:
		leg.foot_basis = _foot_basis(leg.yaw, leg.normal)
		leg.ankle = leg.point + leg.foot_basis * Vector3(0.0, h, 0.0)
		return
	var s := leg.swing_phase()
	# Heavy swing: slow to break away, fast through the middle, firm plant.
	var k := s * s * (3.0 - 2.0 * s)
	var p := leg.from_point.lerp(leg.to_point, k)
	var base_y := maxf(p.y, ground.height_at(p.x, p.z))
	# Lift peaks early and comes down steep, so the foot is set down, not floated.
	var arc := sin(PI * pow(s, 0.75))
	p.y = base_y + leg.lift * arc
	var n := leg.from_normal.slerp(leg.to_normal, k)
	var flat := _foot_basis(lerp_angle(leg.from_yaw, leg.to_yaw, k), n)
	var pitch := -0.22 * arc if not leg.destroyed else -0.4 * sin(PI * s)
	leg.ankle = p + flat * Vector3(0.0, h, 0.0)
	leg.foot_basis = flat * Basis(Vector3.RIGHT, pitch)


func _foot_basis(yaw: float, normal: Vector3) -> Basis:
	var tilt := Basis.IDENTITY
	var axis := Vector3.UP.cross(normal)
	if axis.length() > 1e-5:
		tilt = Basis(axis.normalized(), Vector3.UP.angle_to(normal))
	return tilt * Basis(Vector3.UP, yaw)


# --- Body -----------------------------------------------------------------

func _target_body_height(phase_bob: float) -> float:
	var ys := 0.0
	for side in SIDES:
		var leg: Leg = _legs[side]
		if leg.planted:
			ys += leg.point.y
		else:
			var s := leg.swing_phase()
			ys += lerpf(leg.from_point.y, leg.to_point.y, s * s * (3.0 - 2.0 * s))
	var y := ys / 2.0 + _pelvis_rest.y - crouch_per_stance * _stance_length + phase_bob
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
		sway += sway_width * w * toward_stance * maxf(motion, 0.3)
		roll += deg_to_rad(sway_roll_deg) * w * toward_stance * maxf(motion, 0.3)
	if is_limping():
		var good := 1.0 if _legs.left.destroyed else -1.0
		sway += 0.16 * good
		roll += deg_to_rad(4.0) * good
	var target := _target_body_height(bob)
	# Heavy spring: the pelvis lags its target and sags on each footfall.
	var w0 := TAU * body_spring_hz
	var acc := w0 * w0 * (target - _body_y) - 2.0 * body_spring_damping * w0 * _body_vy
	_body_vy += acc * delta
	_body_y += _body_vy * delta
	var f := clampf(delta * 5.0, 0.0, 1.0)
	_sway = lerpf(_sway, sway, f)
	_roll = lerpf(_roll, roll, f)
	_lean = lerpf(_lean, -deg_to_rad(clampf(ground_speed() * lean_deg_per_mps, 0.0, 4.0)), f)


func _pelvis_transform(y: float) -> Transform3D:
	var yaw_basis := Basis(Vector3.UP, _yaw)
	var basis := yaw_basis * Basis(Vector3.FORWARD, _roll) * Basis(Vector3.RIGHT, _lean)
	var origin := global_position + yaw_basis * Vector3(_pelvis_rest.x + _sway, 0.0, _pelvis_rest.z)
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
		_body_y = limit
		_body_vy = minf(_body_vy, 0.0)
		t = _pelvis_transform(_body_y)
	_pelvis.global_transform = t
	for side in SIDES:
		var leg: Leg = _legs[side]
		var hip := t * (leg.hip_rest - _pelvis_rest)
		var pole := t.basis * leg.pole_local
		var sol := LegIK.solve(hip, leg.ankle, leg.l1, leg.l2, pole)
		var knee: Vector3 = sol.knee
		var ankle: Vector3 = sol.ankle
		leg.reached = sol.reached
		var normal := (knee - hip).cross(ankle - hip)
		var rest_upper := leg.knee_rest - leg.hip_rest
		var rest_lower := leg.ankle_rest - leg.knee_rest
		leg.upper.global_transform = Transform3D(
				LegIK.bone_basis(rest_upper, leg.rest_normal, knee - hip, normal), hip)
		leg.lower.global_transform = Transform3D(
				LegIK.bone_basis(rest_lower, leg.rest_normal, ankle - knee, normal), knee)
		leg.foot.global_transform = Transform3D(leg.foot_basis, ankle)


# --- Layout ---------------------------------------------------------------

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
