extends TestCase
## Walk, second pass: torso scan, arm swing, run counter-rotation, and feet
## planted along the direction of travel on all eight mechs.

const DT := 1.0 / 30.0
## Planted foot sole against the direction of travel, largest allowed error.
const FOOT_YAW_TOLERANCE_DEG := 3.0
const ALL := ["light_01", "light_02", "medium_01", "medium_02",
		"heavy_01", "heavy_02", "assault_01", "assault_02"]


func _make_walker(id: String = "light_01", seed_value: int = 1, scaled: bool = false) -> MechWalker:
	var w := MechWalker.new()
	w.auto_tick = false
	w.scan_seed = seed_value
	(Engine.get_main_loop() as SceneTree).root.add_child(w)
	w.setup_from_id(id)
	if scaled:
		var layout: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://mechs/%s/parts.json" % id))
		MechDisplay.scale_gait(w, MechDisplay.leg_length(layout))
	return w


func _walk(w: MechWalker, dir: Vector3, speed: float, seconds: float, each: Callable = Callable()) -> void:
	w.desired_velocity = dir.normalized() * speed
	for i in int(seconds / DT):
		w.tick(DT)
		if each.is_valid():
			each.call()


static func _corr(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var n := a.size()
	var ma := 0.0
	var mb := 0.0
	for i in n:
		ma += a[i]
		mb += b[i]
	ma /= n
	mb /= n
	var sab := 0.0
	var saa := 0.0
	var sbb := 0.0
	for i in n:
		sab += (a[i] - ma) * (b[i] - mb)
		saa += (a[i] - ma) * (a[i] - ma)
		sbb += (b[i] - mb) * (b[i] - mb)
	return sab / sqrt(maxf(saa * sbb, 1e-12))


static func _amplitude(a: PackedFloat32Array) -> float:
	var lo := INF
	var hi := -INF
	for v in a:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	return (hi - lo) * 0.5


# --- Scan -------------------------------------------------------------------

func test_scan_stays_within_limit_and_turns_slowly() -> void:
	var w := _make_walker()
	var lim := deg_to_rad(w.scan_limit_deg)
	var rate := deg_to_rad(w.scan_rate_deg) / sqrt(w.gait_scale())
	var stats := {"lo": INF, "hi": -INF, "step": 0.0, "last": 0.0}
	_walk(w, Vector3.FORWARD, 3.0, 60.0, func() -> void:
		var y := w.torso_yaw()
		stats.lo = minf(stats.lo, y)
		stats.hi = maxf(stats.hi, y)
		stats.step = maxf(stats.step, absf(y - float(stats.last)))
		stats.last = y)
	check(maxf(-stats.lo, stats.hi) <= lim + deg_to_rad(0.5),
			"scan reached %.1f deg, limit %.1f" % [rad_to_deg(maxf(-stats.lo, stats.hi)), w.scan_limit_deg])
	check(stats.lo < -lim * 0.5 and stats.hi > lim * 0.5,
			"scan did not look both ways: %.1f .. %.1f deg" % [rad_to_deg(stats.lo), rad_to_deg(stats.hi)])
	check(float(stats.step) <= rate * DT * 1.1,
			"scan turned %.2f deg in one tick (rate limit %.1f deg/s)" % [rad_to_deg(stats.step), rad_to_deg(rate)])
	# The torso node itself carries the turn (head rides on it).
	var torso := w.pelvis_node().get_node("torso") as Node3D
	var node_yaw := torso.transform.basis.get_euler().y
	check(absf(node_yaw - (w.torso_yaw() - w.hip_yaw())) < 1e-4,
			"torso node turn %.2f does not match %.2f" % [rad_to_deg(node_yaw), rad_to_deg(w.torso_yaw())])
	w.free()


func test_scan_is_still_when_standing() -> void:
	var w := _make_walker()
	_walk(w, Vector3.FORWARD, 0.0, 6.0)
	check(absf(w.torso_yaw()) < deg_to_rad(0.05), "standing mech scanned %.2f deg" % rad_to_deg(w.torso_yaw()))
	w.free()


func test_scan_repeats_for_a_seed() -> void:
	var a := _make_walker("light_01", 5)
	var b := _make_walker("light_01", 5)
	var c := _make_walker("light_01", 6)
	var diff := {"ab": 0.0, "ac": 0.0}
	a.desired_velocity = Vector3.FORWARD * 3.0
	b.desired_velocity = Vector3.FORWARD * 3.0
	c.desired_velocity = Vector3.FORWARD * 3.0
	for i in 600:
		a.tick(DT)
		b.tick(DT)
		c.tick(DT)
		diff.ab = maxf(diff.ab, absf(a.torso_yaw() - b.torso_yaw()))
		diff.ac = maxf(diff.ac, absf(a.torso_yaw() - c.torso_yaw()))
	check(diff.ab == 0.0, "same seed, scans differ by %f" % diff.ab)
	check(diff.ac > deg_to_rad(2.0), "different seeds scan the same")
	a.free()
	b.free()
	c.free()


func test_scan_yields_to_aim_and_blends_back() -> void:
	var w := _make_walker()
	_walk(w, Vector3.FORWARD, 3.0, 12.0)
	# Wait for a moment where it is clearly looking aside.
	for i in 600:
		if absf(w.torso_yaw()) > deg_to_rad(w.scan_limit_deg) * 0.5:
			break
		w.tick(DT)
	check(absf(w.torso_yaw()) > deg_to_rad(4.0), "never looked aside before aiming")
	var max_step := {"v": 0.0, "last": w.torso_yaw()}
	var track := func() -> void:
		max_step.v = maxf(max_step.v, absf(w.torso_yaw() - float(max_step.last)))
		max_step.last = w.torso_yaw()
	w.set_torso_aiming(true)
	_walk(w, Vector3.FORWARD, 3.0, w.aim_blend_time + 0.1, track)
	check(absf(w.torso_yaw()) < deg_to_rad(0.2), "aimed torso still turned %.2f deg" % rad_to_deg(w.torso_yaw()))
	var worst := {"v": 0.0}
	_walk(w, Vector3.FORWARD, 3.0, 5.0, func() -> void:
		worst.v = maxf(worst.v, absf(w.torso_yaw())))
	check(worst.v < deg_to_rad(0.2), "aimed torso drifted %.2f deg" % rad_to_deg(worst.v))
	w.set_torso_aiming(false)
	var seen := {"v": 0.0}
	_walk(w, Vector3.FORWARD, 3.0, 8.0, func() -> void:
		track.call()
		seen.v = maxf(seen.v, absf(w.torso_yaw())))
	check(seen.v > deg_to_rad(3.0), "scan did not come back after aiming")
	# No snaps either way: never more than a slow turn's worth per tick.
	check(max_step.v < deg_to_rad(1.2), "torso snapped %.2f deg in one tick" % rad_to_deg(max_step.v))
	w.free()


# --- Arms -------------------------------------------------------------------

func _arm_series(w: MechWalker, speed: float, seconds: float) -> Dictionary:
	var out := {"arm_left": PackedFloat32Array(), "arm_right": PackedFloat32Array(),
			"leg_left": PackedFloat32Array(), "leg_right": PackedFloat32Array(), "t": PackedFloat32Array(),
			"torso": PackedFloat32Array(), "hip": PackedFloat32Array()}
	var t := [0.0]
	_walk(w, Vector3.FORWARD, speed, seconds, func() -> void:
		t[0] += DT
		out.t.append(t[0])
		for side in MechWalker.SIDES:
			out["arm_" + side].append(w.arm_pitch(side))
			out["leg_" + side].append(w.leg_reach(side))
		out.torso.append(w.torso_yaw() - w.scan_angle())
		out.hip.append(w.hip_yaw()))
	return out


func test_arm_swing_is_opposite_the_leg() -> void:
	var w := _make_walker()
	_walk(w, Vector3.FORWARD, 3.0, 4.0)
	var s := _arm_series(w, 3.0, 12.0)
	var c_rl := _corr(s.arm_right, s.leg_left)
	var c_lr := _corr(s.arm_left, s.leg_right)
	var c_ll := _corr(s.arm_left, s.leg_left)
	check(c_rl > 0.85, "right arm vs left leg correlation %.2f" % c_rl)
	check(c_lr > 0.85, "left arm vs right leg correlation %.2f" % c_lr)
	check(c_ll < -0.5, "left arm moves with its own leg (%.2f)" % c_ll)
	# The shoulder node carries the swing.
	var arm := w.pelvis_node().get_node("torso/arm_right_upper") as Node3D
	var down := arm.transform.basis * Vector3.DOWN
	var pitch := atan2(-down.z, -down.y)
	check(absf(pitch - w.arm_pitch("right")) < 1e-3, "arm node pitch %.3f vs %.3f" % [pitch, w.arm_pitch("right")])
	w.free()


func test_arm_swing_small_walking_clear_running() -> void:
	var w := _make_walker()
	w.max_speed = 22.0
	w.acceleration = 8.0
	_walk(w, Vector3.FORWARD, 3.0, 4.0)
	var walk := _arm_series(w, 3.0, 8.0)
	_walk(w, Vector3.FORWARD, 12.0, 4.0)
	var run := _arm_series(w, 12.0, 6.0)
	var a_walk := rad_to_deg(_amplitude(walk.arm_right))
	var a_run := rad_to_deg(_amplitude(run.arm_right))
	check(a_walk > 2.0 and a_walk < 8.0, "walking arm swing %.1f deg" % a_walk)
	check(a_run > 12.0, "running arm swing only %.1f deg" % a_run)
	check(_corr(run.arm_right, run.leg_left) > 0.8, "running swing out of time with the legs (%.2f)" % _corr(run.arm_right, run.leg_left))
	# Run: hips turn with the leading leg, shoulders turn against the hips.
	check(rad_to_deg(_amplitude(run.hip)) > 1.5, "no hip turn in the run")
	check(_corr(run.torso, run.hip) < -0.9, "torso does not counter-rotate against the hips")
	check(rad_to_deg(_amplitude(walk.hip)) < 0.5, "hips turn while walking")
	w.free()


func test_aiming_and_destroyed_arms_do_not_swing() -> void:
	var w := _make_walker()
	_walk(w, Vector3.FORWARD, 3.0, 4.0)
	w.set_arm_aiming("left", true)
	_walk(w, Vector3.FORWARD, 3.0, w.aim_blend_time + 0.3)
	var s := _arm_series(w, 3.0, 6.0)
	check(_amplitude(s.arm_left) < deg_to_rad(0.05), "aiming arm swung %.2f deg" % rad_to_deg(_amplitude(s.arm_left)))
	check(_amplitude(s.arm_right) > deg_to_rad(2.0), "other arm stopped swinging")
	# Lost arm, the way the battle display does it: the part leaves the model.
	var arm := w.pelvis_node().get_node("torso/arm_right_upper") as Node3D
	var holder := Node3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(holder)
	arm.get_parent().remove_child(arm)
	holder.add_child(arm)
	var xf := Transform3D(Basis(Vector3.UP, 0.7), Vector3(5, 1, 2))
	arm.transform = xf
	_walk(w, Vector3.FORWARD, 3.0, 4.0)
	check(w.is_arm_lost("right"), "detached arm not seen as lost")
	check(arm.transform.is_equal_approx(xf), "walker moved a detached arm")
	check(absf(w.arm_pitch("right")) < deg_to_rad(0.5), "lost arm still swinging")
	# Explicitly destroyed arm: no swing, node left alone.
	var left := w.pelvis_node().get_node("torso/arm_left_upper") as Node3D
	w.set_arm_aiming("left", false)
	w.set_arm_destroyed("left", true)
	var lxf := left.transform
	_walk(w, Vector3.FORWARD, 3.0, 3.0)
	check(left.transform.is_equal_approx(lxf), "walker posed a destroyed arm")
	holder.free()
	w.free()


func test_heavier_mechs_swing_less_and_slower() -> void:
	var res := {}
	for id in ["light_01", "assault_01"]:
		var w := _make_walker(id, 1, true)
		w.max_speed = 40.0
		w.acceleration = 10.0
		var speed := w.run_full_speed * 1.1
		_walk(w, Vector3.FORWARD, speed, 5.0)
		var s := _arm_series(w, speed, 6.0)
		# Swing period: time between upward zero crossings.
		var ups: Array[float] = []
		var a: PackedFloat32Array = s.arm_right
		var mid := (a[0] + a[a.size() - 1]) * 0.0
		for i in range(1, a.size()):
			if a[i - 1] < mid and a[i] >= mid:
				ups.append(s.t[i])
		var period := (ups[ups.size() - 1] - ups[0]) / maxf(ups.size() - 1, 1) if ups.size() > 1 else 0.0
		res[id] = {"amp": _amplitude(a), "period": period}
		w.free()
	check(res.assault_01.amp < res.light_01.amp * 0.85,
			"assault swing %.1f deg vs light %.1f" % [rad_to_deg(res.assault_01.amp), rad_to_deg(res.light_01.amp)])
	check(res.assault_01.period > res.light_01.period * 1.15,
			"assault swing period %.2f s vs light %.2f s" % [res.assault_01.period, res.light_01.period])


# --- Feet -------------------------------------------------------------------

func test_foot_rest_yaw_reads_a_turned_box() -> void:
	var box := BoxMesh.new()
	box.size = Vector3(0.8, 0.4, 2.0)
	var mi := MeshInstance3D.new()
	mi.mesh = box
	for deg in [-30.0, -8.0, 0.0, 12.0, 35.0]:
		var got := MechWalker.foot_rest_yaw(mi, Transform3D(Basis(Vector3.UP, deg_to_rad(deg)), Vector3.ZERO))
		check(absf(rad_to_deg(got) - deg) < 0.3, "box turned %.0f read as %.2f" % [deg, rad_to_deg(got)])
	# Square sole: no long side, no correction.
	box.size = Vector3(1.0, 0.4, 1.05)
	check(MechWalker.foot_rest_yaw(mi) == 0.0, "square sole given a turn")
	mi.free()


# Every planted foot's sole, read the same way as the rest pose, points along
# the direction of travel. Walks at an angle so world axes do not help.
func _check_feet_along_travel(ids: Array) -> void:
	for id in ids:
		var w := _make_walker(id, 1, true)
		var dir := Vector3(-0.6, 0.0, -0.8)
		w.rotation.y = atan2(-dir.x, -dir.z)
		w.reset_stance()
		var meshes := {}
		for side in MechWalker.SIDES:
			meshes[side] = w.foot_node(side) as MeshInstance3D
		var worst := {"left": 0.0, "right": 0.0, "n": 0}
		var was_planted := {"left": true, "right": true}
		var heading := atan2(-dir.x, -dir.z)
		# Measure each foot on the first frame it is down after a step.
		_walk(w, dir, 3.0, 9.0, func() -> void:
			for side in MechWalker.SIDES:
				var down := w.is_planted(side)
				if down and not was_planted[side]:
					var rel: Basis = Basis(Vector3.UP, -heading) * (meshes[side] as MeshInstance3D).global_transform.basis
					var err := absf(MechWalker.foot_rest_yaw(meshes[side] as MeshInstance3D, Transform3D(rel, Vector3.ZERO)))
					worst[side] = maxf(worst[side], err)
					worst.n += 1
				was_planted[side] = down)
		check(int(worst.n) >= 6, "%s: only %d steps measured" % [id, worst.n])
		for side in MechWalker.SIDES:
			check(rad_to_deg(worst[side]) < FOOT_YAW_TOLERANCE_DEG,
					"%s %s foot %.1f deg off the line of travel" % [id, side, rad_to_deg(worst[side])])
		w.free()


func test_feet_point_along_travel_light() -> void:
	_check_feet_along_travel(ALL.slice(0, 2))


func test_feet_point_along_travel_medium() -> void:
	_check_feet_along_travel(ALL.slice(2, 4))


func test_feet_point_along_travel_heavy() -> void:
	_check_feet_along_travel(ALL.slice(4, 6))


func test_feet_point_along_travel_assault() -> void:
	_check_feet_along_travel(ALL.slice(6, 8))
