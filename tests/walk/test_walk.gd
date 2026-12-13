extends TestCase
## Code-driven walk: leg IK, foot planting, stepping, body, limp.

const DT := 1.0 / 30.0
const L1 := 1.6
const L2 := 2.4


func _make_walker(id: String = "light_01", ground: Object = null) -> MechWalker:
	var w := MechWalker.new()
	w.auto_tick = false
	if ground != null:
		w.ground = ground
	(Engine.get_main_loop() as SceneTree).root.add_child(w)
	w.setup_from_id(id)
	return w


# Walk straight along `dir` at `speed` for `seconds`, calling `each` after
# every tick.
func _walk(w: MechWalker, dir: Vector3, speed: float, seconds: float, each: Callable = Callable()) -> void:
	w.desired_velocity = dir.normalized() * speed
	for i in int(seconds / DT):
		w.tick(DT)
		if each.is_valid():
			each.call()


# --- IK ---------------------------------------------------------------------

func test_ik_reaches_reachable_targets() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var hip := Vector3(0.3, 4.0, 0.9)
	for i in 200:
		var dir := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, -0.2), rng.randf_range(-1, 1)).normalized()
		var d := rng.randf_range(absf(L1 - L2) + 0.05, L1 + L2 - 0.05)
		var target := hip + dir * d
		var sol := LegIK.solve(hip, target, L1, L2, Vector3.FORWARD)
		var knee: Vector3 = sol.knee
		var ankle: Vector3 = sol.ankle
		check(sol.reached, "target %s should be reachable" % target)
		check(ankle.distance_to(target) < 1e-3, "ankle misses target by %f" % ankle.distance_to(target))
		check(absf(knee.distance_to(hip) - L1) < 1e-4, "upper bone length changed")
		check(absf(knee.distance_to(ankle) - L2) < 1e-4, "lower bone length changed")


func test_ik_clamps_unreachable_targets() -> void:
	var hip := Vector3(0, 4, 0)
	var far := hip + Vector3(1, -2, -6)
	var sol := LegIK.solve(hip, far, L1, L2, Vector3.FORWARD)
	var ankle: Vector3 = sol.ankle
	check(not sol.reached, "far target reported as reached")
	check(absf(ankle.distance_to(hip) - (L1 + L2)) < 1e-3, "far target: leg not at full length")
	check((ankle - hip).normalized().dot((far - hip).normalized()) > 0.9999, "far target: leg not pointing at it")
	check(absf((sol.knee as Vector3).distance_to(ankle) - L2) < 1e-4, "far target: lower bone length changed")
	var near := hip + Vector3(0, -0.2, 0)
	sol = LegIK.solve(hip, near, L1, L2, Vector3.FORWARD)
	check(not sol.reached, "too-close target reported as reached")
	check(absf((sol.ankle as Vector3).distance_to(hip) - absf(L1 - L2)) < 1e-3, "near target: leg not folded")


func test_ik_knee_follows_pole() -> void:
	var hip := Vector3(0, 4, 0)
	var target := Vector3(0, 0.8, -0.5)
	var fwd := LegIK.solve(hip, target, L1, L2, Vector3.FORWARD)
	var back := LegIK.solve(hip, target, L1, L2, Vector3.BACK)
	var mid := (hip + target) * 0.5
	check(((fwd.knee as Vector3) - mid).dot(Vector3.FORWARD) > 0.3, "knee does not bend forward")
	check(((back.knee as Vector3) - mid).dot(Vector3.BACK) > 0.3, "knee does not bend backward")


func test_bone_basis_maps_rest_to_solved() -> void:
	var rest_dir := Vector3(0, -1.2, -1.1)
	var rest_n := Vector3(1, 0, 0)
	var new_dir := Vector3(0.3, -1.5, 0.4)
	var new_n := new_dir.cross(Vector3.FORWARD)
	var b := LegIK.bone_basis(rest_dir, rest_n, new_dir, new_n)
	check((b * rest_dir).normalized().distance_to(new_dir.normalized()) < 1e-5, "bone does not point at solved joint")
	check(absf(b.determinant() - 1.0) < 1e-5, "bone basis is not a rotation")


# --- Layout -----------------------------------------------------------------

func test_knee_direction_from_layout() -> void:
	var w := _make_walker("light_01")
	check_eq(w.knee_direction, 1, "light_01 knee direction")
	w.free()
	w = _make_walker("light_02")
	check_eq(w.knee_direction, 1, "light_02 knee direction")
	w.free()
	var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://mechs/light_01/parts.json"))
	var entries := {}
	var pivots := {}
	for part in layout.parts:
		entries[part.name] = part
		pivots[part.name] = Vector3(part.pivot[0], part.pivot[1], part.pivot[2])
	# Knee pivots moved behind the hip-ankle line: reverse-jointed.
	var reversed := pivots.duplicate()
	for side in ["left", "right"]:
		var k: Vector3 = reversed["leg_%s_lower" % side]
		reversed["leg_%s_lower" % side] = Vector3(k.x, k.y, 1.9)
	check_eq(MechWalker._knee_direction_from_layout(layout, entries, reversed), -1, "derived reverse knee")
	# An explicit setting wins over the pivots.
	var explicit := layout.duplicate(true)
	explicit["knee_direction"] = "reverse"
	check_eq(MechWalker._knee_direction_from_layout(explicit, entries, pivots), -1, "explicit reverse knee")


func test_reverse_knee_setting_bends_backward() -> void:
	var w := _make_walker("light_01")
	var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://mechs/light_01/parts.json"))
	layout["knee_direction"] = "reverse"
	var model := w.get_node("Model") as Node3D
	w.setup(model, layout)
	_walk(w, Vector3.FORWARD, 2.0, 2.0, func() -> void:
		for side in MechWalker.SIDES:
			var knee := (w.foot_node(side).get_parent() as Node3D).global_position
			var hip := (w.foot_node(side).get_parent().get_parent() as Node3D).global_position
			var ankle := w.foot_node(side).global_position
			var off := knee - (hip + ankle) * 0.5
			check(off.dot(Vector3.FORWARD) < 0.0, "reverse knee bent forward"))
	w.free()


# --- Walking ----------------------------------------------------------------

func test_planted_foot_does_not_move() -> void:
	for ground in [Ground.new(), _slope(0.15, 0.05), WalkRampGround.new()]:
		var w := _make_walker("light_01", ground)
		var last := {}
		var checked := [0]
		_walk(w, Vector3(1, 0, -0.3), 3.0, 9.0, func() -> void:
			for side in MechWalker.SIDES:
				var pos := w.foot_node(side).global_position
				if w.is_planted(side) and last.has(side):
					checked[0] += 1
					check(pos.distance_to(last[side]) < 0.001,
							"%s foot slid %.4f m while planted" % [side, pos.distance_to(last[side])])
				if w.is_planted(side):
					last[side] = pos
				else:
					last.erase(side)
				check(w.leg_reached(side), "%s leg could not reach its foot" % side))
		check(checked[0] > 200, "too few planted frames checked")
		check(w.step_count("left") >= 4 and w.step_count("right") >= 4, "mech did not step")
		w.free()


func test_planted_foot_sits_on_ground() -> void:
	var ground := _slope(0.2, 0.0)
	var w := _make_walker("light_01", ground)
	_walk(w, Vector3.RIGHT, 2.5, 6.0, func() -> void:
		for side in MechWalker.SIDES:
			if w.is_planted(side):
				var p := w.foot_point(side)
				check(absf(p.y - ground.height_at(p.x, p.z)) < 1e-4, "planted foot off the ground"))
	w.free()


func test_feet_alternate() -> void:
	var w := _make_walker("light_02")
	var order: Array[String] = []
	w.step_started.connect(func(side: String) -> void: order.append(side))
	var both_up := [0]
	_walk(w, Vector3.FORWARD, 3.0, 10.0, func() -> void:
		if not w.is_planted("left") and not w.is_planted("right"):
			both_up[0] += 1)
	check(order.size() >= 8, "only %d steps" % order.size())
	for i in range(1, order.size()):
		check(order[i] != order[i - 1], "two %s steps in a row at step %d" % [order[i], i])
	check_eq(both_up[0], 0, "frames with both feet in the air")
	w.free()


func test_step_length_scales_with_speed() -> void:
	var lengths := []
	for speed in [1.0, 2.0, 3.5]:
		var w := _make_walker("light_01")
		var steps: Array[float] = []
		w.step_landed.connect(func(_s: String, a: Vector3, b: Vector3) -> void:
			steps.append(Vector2(b.x - a.x, b.z - a.z).length()))
		_walk(w, Vector3.FORWARD, speed, 12.0)
		# Skip the steps taken while speeding up.
		var steady := steps.slice(4)
		var mean := 0.0
		for s in steady:
			mean += s
		mean /= maxf(steady.size(), 1)
		lengths.append(mean)
		# Feet never slide, so all steps together cover twice the distance.
		check(steady.size() >= 3, "too few steady steps at %.1f m/s" % speed)
		check(absf(mean * float(steps.size()) / 2.0 - speed * 12.0) < speed * 12.0 * 0.35,
				"steps do not cover the distance at %.1f m/s" % speed)
		w.free()
	check(lengths[0] < lengths[1] and lengths[1] < lengths[2], "step length does not grow with speed: %s" % str(lengths))
	check(lengths[2] > lengths[0] * 2.0, "step length barely changes with speed: %s" % str(lengths))


func test_parts_stay_connected_and_knees_do_not_flip() -> void:
	var w := _make_walker("light_01", WalkRampGround.new())
	w.global_position = Vector3(-4, 0, 0)
	w.reset_stance()
	var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://mechs/light_01/parts.json"))
	var piv := {}
	for part in layout.parts:
		piv[part.name] = Vector3(part.pivot[0], part.pivot[1], part.pivot[2])
	_walk(w, Vector3.RIGHT, 3.0, 12.0, func() -> void:
		var pelvis := w.pelvis_node()
		for side in MechWalker.SIDES:
			var foot := w.foot_node(side)
			var lower := foot.get_parent() as Node3D
			var upper := lower.get_parent() as Node3D
			var u := "leg_%s_upper" % side
			var l := "leg_%s_lower" % side
			var f := "leg_%s_foot" % side
			var hip_from_pelvis: Vector3 = pelvis.global_transform * (piv[u] - piv.pelvis)
			var knee_from_upper: Vector3 = upper.global_transform * (piv[l] - piv[u])
			var ankle_from_lower: Vector3 = lower.global_transform * (piv[f] - piv[l])
			check(hip_from_pelvis.distance_to(upper.global_position) < 1e-3, "%s hip separated" % side)
			check(knee_from_upper.distance_to(lower.global_position) < 1e-3, "%s knee separated" % side)
			check(ankle_from_lower.distance_to(foot.global_position) < 1e-3, "%s ankle separated" % side)
			var mid := (upper.global_position + foot.global_position) * 0.5
			var fwd := -pelvis.global_basis.z
			check((lower.global_position - mid).dot(fwd) > 0.05, "%s knee flipped backward" % side))
	w.free()


func test_body_level_on_slope_feet_follow_ground() -> void:
	var ground := _slope(0.25, 0.0)
	var w := _make_walker("light_01", ground)
	_walk(w, Vector3.RIGHT, 2.0, 6.0, func() -> void:
		var up := w.pelvis_node().global_basis.y.normalized()
		check(up.dot(Vector3.UP) > cos(deg_to_rad(6.0)), "pelvis tilted %.1f deg on slope" % rad_to_deg(up.angle_to(Vector3.UP)))
		for side in MechWalker.SIDES:
			if w.is_planted(side):
				var foot_up := w.foot_node(side).global_basis.y.normalized()
				var n := w.ground_normal(w.foot_point(side).x, w.foot_point(side).z)
				check(foot_up.dot(n) > 0.999, "planted %s foot not flat on slope" % side))
	w.free()


func test_pelvis_height_follows_ground() -> void:
	var ground := _slope(0.2, 0.0)
	var w := _make_walker("light_01", ground)
	_walk(w, Vector3.RIGHT, 2.5, 8.0)
	var p := w.pelvis_node().global_position
	var above := p.y - ground.height_at(p.x, p.z)
	check(above > 3.2 and above < 4.3, "pelvis %.2f m above ground after climbing" % above)
	w.free()


func test_standing_still_settles_feet() -> void:
	var w := _make_walker("light_01")
	_walk(w, Vector3.FORWARD, 3.0, 4.0)
	_walk(w, Vector3.ZERO, 0.0, 6.0)
	check(w.ground_speed() < 0.01, "did not stop")
	check(w.is_planted("left") and w.is_planted("right"), "a foot is still in the air")
	var spread := w.foot_point("left").distance_to(w.foot_point("right"))
	check(spread < 2.2, "feet left %.2f m apart after stopping" % spread)
	w.free()


func test_destroyed_leg_limps() -> void:
	var healthy := _make_walker("light_01")
	_walk(healthy, Vector3.FORWARD, 5.0, 8.0)
	var limping := _make_walker("light_01")
	limping.set_leg_destroyed("left", true)
	var torso := limping.pelvis_node().get_node("torso") as Node3D
	var torso_rest := torso.transform
	var bad_lift := [0.0]
	var pts := _mesh_points(limping.foot_node("left") as MeshInstance3D)
	_walk(limping, Vector3.FORWARD, 5.0, 8.0, func() -> void:
		if limping.is_planted("left"):
			return
		# Lowest point of the dragged foot above the (flat) ground.
		var xf := limping.foot_node("left").global_transform
		var low := INF
		for v in pts:
			low = minf(low, (xf * v).y)
		bad_lift[0] = maxf(bad_lift[0], low))
	check(limping.ground_speed() < healthy.ground_speed() * 0.4,
			"limp speed %.2f vs healthy %.2f" % [limping.ground_speed(), healthy.ground_speed()])
	check(limping.step_count("left") >= 2 and limping.step_count("right") >= 2, "limping mech did not step")
	check(bad_lift[0] < 0.2, "destroyed leg lifted %.2f m instead of dragging" % bad_lift[0])
	# The torso may turn (scan) but stays on its pivot and upright.
	check(torso.transform.origin.is_equal_approx(torso_rest.origin), "walker moved the torso off its pivot")
	check((torso.transform.basis * Vector3.UP).is_equal_approx(Vector3.UP), "walker tilted the torso")
	healthy.free()
	limping.free()


func _slope(grade: float, grade_z: float) -> WalkSlopedGround:
	var g := WalkSlopedGround.new()
	g.grade = grade
	g.grade_z = grade_z
	return g


# --- Review fixes (one regression test per finding) -------------------------

# Finding 1: sim-driven sprint to 22 m/s. Planted feet must never slide and
# the pelvis must not collapse.
func test_review_1_sim_driven_sprint_keeps_planted_feet() -> void:
	var w := _make_walker("light_01")
	w.self_drive = false
	var speed := 0.0
	var last := {}
	var min_pelvis := [INF]
	for i in int(5.0 / DT):
		speed = minf(speed + 11.0 * DT, 22.0)
		w.position += Vector3.FORWARD * speed * DT
		w.tick(DT)
		min_pelvis[0] = minf(min_pelvis[0], w.pelvis_node().global_position.y)
		for side in MechWalker.SIDES:
			var pos := w.foot_node(side).global_position
			if w.is_planted(side):
				check(w.leg_reached(side), "planted %s leg out of reach at %.2f s" % [side, i * DT])
				if last.has(side):
					check(pos.distance_to(last[side]) < 0.001,
							"planted %s foot slid %.3f m at %.2f s" % [side, pos.distance_to(last[side]), i * DT])
				last[side] = pos
			else:
				last.erase(side)
	check(min_pelvis[0] > 2.6, "pelvis fell to %.2f m" % min_pelvis[0])
	check_eq(w.emergency_lifts, 0, "steps forced by lost reach during a smooth sprint")
	w.free()


# Finding 1, the hard case: the display position jumps. A planted foot that
# cannot be reached lifts; it is never dragged.
func test_review_1_position_jump_never_drags_planted_foot() -> void:
	var w := _make_walker("light_01")
	w.self_drive = false
	w.tick(DT)
	var before := {}
	for side in MechWalker.SIDES:
		before[side] = w.foot_node(side).global_position
	w.position += Vector3(0, 0, -9.0)
	w.tick(DT)
	for side in MechWalker.SIDES:
		var pos := w.foot_node(side).global_position
		if w.is_planted(side):
			check(pos.distance_to(before[side]) < 0.001, "planted %s foot dragged %.2f m" % [side, pos.distance_to(before[side])])
	w.free()


# Finding 2: stop and restart, and a sudden speed change, at 60 Hz. Feet
# alternate strictly and never both swing at walking speed.
func test_review_2_restart_and_speed_change_keep_alternation() -> void:
	var dt := 1.0 / 60.0
	for profile in [[3.0, 0.0, 3.0], [1.0, 5.0, 5.0]]:
		var w := _make_walker("light_01")
		var order: Array[String] = []
		w.step_started.connect(func(side: String) -> void: order.append(side))
		var both_up := 0
		for i in int(6.0 / dt):
			var t := i * dt
			var v: float = profile[0] if t < 2.267 else (profile[1] if t < 3.017 else profile[2])
			w.desired_velocity = Vector3.FORWARD * v
			w.tick(dt)
			if not w.is_planted("left") and not w.is_planted("right"):
				both_up += 1
		check_eq(both_up, 0, "both feet in swing (profile %s), ticks" % str(profile))
		for i in range(1, order.size()):
			check(order[i] != order[i - 1], "%s lifted twice in a row (profile %s, step %d)" % [order[i], str(profile), i])
		w.free()


# Finding 3: no part of a foot goes below the ground, damaged foot included,
# while crossing the ramp.
func test_review_3_feet_never_cut_into_ground() -> void:
	var ground := WalkRampGround.new()
	for damaged in [false, true]:
		var w := _make_walker("light_02", ground)
		w.global_position = Vector3(-2, 0, 0)
		w.rotation.y = -PI / 2
		w.reset_stance()
		if damaged:
			w.set_leg_destroyed("left", true)
		var verts := {}
		for side in MechWalker.SIDES:
			verts[side] = _mesh_points(w.foot_node(side) as MeshInstance3D)
		var worst := [0.0, ""]
		for i in int((40.0 if damaged else 10.0) / DT):
			w.desired_velocity = Vector3.RIGHT * 3.0
			w.tick(DT)
			if i % 2 != 0:
				continue
			for side in MechWalker.SIDES:
				var xf := w.foot_node(side).global_transform
				for v in verts[side]:
					var p: Vector3 = xf * v
					var depth := ground.height_at(p.x, p.z) - p.y
					if depth > worst[0]:
						worst[0] = depth
						worst[1] = "%s foot at x=%.1f" % [side, p.x]
		check(w.global_position.x > 26.0, "did not cross the ramp (x=%.1f)" % w.global_position.x)
		check(worst[0] < 0.03, "%s: foot %.2f m into the ground (%s)" % ["damaged" if damaged else "healthy", worst[0], worst[1]])
		w.free()


# Finding 4: a layout whose rest legs are dead straight, with an explicit knee
# direction, still poses with proper rotations.
func test_review_4_straight_rest_legs_pose_cleanly() -> void:
	var model := Node3D.new()
	model.name = "Model"
	var parts := [
		["pelvis", null, Vector3(0, 4.2, 0)],
		["leg_left_upper", "pelvis", Vector3(-0.6, 4.0, 0)],
		["leg_left_lower", "leg_left_upper", Vector3(-0.6, 2.25, 0)],
		["leg_left_foot", "leg_left_lower", Vector3(-0.6, 0.5, 0)],
		["leg_right_upper", "pelvis", Vector3(0.6, 4.0, 0)],
		["leg_right_lower", "leg_right_upper", Vector3(0.6, 2.25, 0)],
		["leg_right_foot", "leg_right_lower", Vector3(0.6, 0.5, 0)],
	]
	var nodes := {}
	var entries := []
	for p in parts:
		var n := Node3D.new()
		n.name = p[0]
		var parent: Node3D = model if p[1] == null else nodes[p[1]]
		var parent_pivot: Vector3 = Vector3.ZERO if p[1] == null else parts.filter(func(q: Array) -> bool: return q[0] == p[1])[0][2]
		n.position = (p[2] as Vector3) - parent_pivot
		parent.add_child(n)
		nodes[p[0]] = n
		entries.append({"name": p[0], "parent": p[1], "pivot": [p[2].x, p[2].y, p[2].z], "location": "torso"})
	var w := MechWalker.new()
	w.auto_tick = false
	(Engine.get_main_loop() as SceneTree).root.add_child(w)
	w.add_child(model)
	w.setup(model, {"knee_direction": "forward", "parts": entries})
	_walk(w, Vector3.FORWARD, 2.0, 3.0, func() -> void:
		for side in MechWalker.SIDES:
			var lower := w.foot_node(side).get_parent() as Node3D
			var upper := lower.get_parent() as Node3D
			for n in [upper, lower]:
				check(absf((n as Node3D).global_basis.determinant() - 1.0) < 1e-3, "%s basis is not a rotation" % n.name)
			var mid := (upper.global_position + w.foot_node(side).global_position) * 0.5
			check((lower.global_position - mid).dot(Vector3.FORWARD) > 0.0, "%s knee not bent forward" % side))
	w.free()


# Finding 5: losing a leg slows a mech that was already walking slowly.
func test_review_5_damage_slows_slow_walker() -> void:
	var w := _make_walker("light_01")
	_walk(w, Vector3.FORWARD, 1.0, 6.0)
	var before := w.ground_speed()
	w.set_leg_destroyed("left", true)
	_walk(w, Vector3.FORWARD, 1.0, 6.0)
	check(w.ground_speed() < before * 0.4, "speed %.2f before damage, %.2f after" % [before, w.ground_speed()])
	w.free()


func _mesh_points(mi: MeshInstance3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for s in mi.mesh.get_surface_count():
		var arr: PackedVector3Array = mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
		for i in range(0, arr.size(), 3):
			out.append(arr[i])
	return out


# --- Run gait -----------------------------------------------------------------

# Walk, run up to 22 m/s, back to a walk. Planted feet never slide, every
# planted leg reaches, the run has a flight phase, the walk does not.
func test_walk_run_walk_no_slide() -> void:
	var w := _make_walker("light_01")
	w.max_speed = 22.0
	w.acceleration = 11.0
	var last := {}
	var flight := {"walk": 0, "run": 0}
	var lean := {"walk": 0.0, "run": 0.0}
	var strides := {"walk": [], "run": []}
	w.step_landed.connect(func(_s: String, a: Vector3, b: Vector3) -> void:
		var key := "run" if w.ground_speed() > 15.0 else ("walk" if w.ground_speed() < 3.5 else "")
		if key != "":
			strides[key].append(Vector2(b.x - a.x, b.z - a.z).length()))
	for i in int(14.0 / DT):
		var t := i * DT
		var want := 3.0 if t < 3.0 or t > 9.0 else 22.0
		w.desired_velocity = Vector3.FORWARD * want
		w.tick(DT)
		var key := ""
		if w.ground_speed() > 15.0:
			key = "run"
		elif w.ground_speed() < 3.5 and w.ground_speed() > 2.5:
			key = "walk"
		if key != "":
			if not w.is_planted("left") and not w.is_planted("right"):
				flight[key] += 1
			lean[key] = maxf(lean[key], w.pelvis_node().global_basis.z.normalized().y)
		for side in MechWalker.SIDES:
			var pos := w.foot_node(side).global_position
			if w.is_planted(side):
				check(w.leg_reached(side), "planted %s leg out of reach at %.2f s (%.1f m/s)" % [side, t, w.ground_speed()])
				if last.has(side):
					check(pos.distance_to(last[side]) < 0.001,
							"planted %s foot slid %.3f m at %.2f s" % [side, pos.distance_to(last[side]), t])
				last[side] = pos
			else:
				last.erase(side)
	check(flight.run > 3, "no flight phase while running (%d frames)" % flight.run)
	check_eq(flight.walk, 0, "frames with both feet up while walking")
	check_eq(w.emergency_lifts, 0, "forced steps")
	check(lean.run > lean.walk + 0.08, "run lean %.2f not clearly above walk lean %.2f" % [lean.run, lean.walk])
	check(strides.run.size() >= 3 and strides.walk.size() >= 3, "too few strides %s" % str(strides))
	if strides.run.size() > 0 and strides.walk.size() > 0:
		check(strides.run.max() > strides.walk.max() * 1.6, "run strides %s not longer than walk %s" % [str(strides.run), str(strides.walk)])
	check(w.ground_speed() < 3.5, "did not slow back to a walk")
	w.free()


func test_gait_blends_walk_to_run_by_speed() -> void:
	var w := _make_walker("light_01")
	check_eq(w.run_blend(3.0), 0.0, "run blend at 3 m/s")
	check_eq(w.run_blend(22.0), 1.0, "run blend at 22 m/s")
	var prev := -1.0
	var walk_stride: float = 3.0 * float(w.gait_timing(3.0).cycle)
	for v: float in [3.0, 5.0, 6.0, 7.0, 8.0, 12.0, 22.0]:
		var timing := w.gait_timing(v)
		var stance: float = w.stance_length_for(v) / v
		var swing: float = timing.left
		# Walking keeps double support; running has the swing outlast the stance.
		if v <= 5.0:
			check(swing < stance, "%.0f m/s: swing %.2f >= stance %.2f" % [v, swing, stance])
		if v >= 12.0:
			check(swing > stance, "%.0f m/s: no flight (swing %.2f, stance %.2f)" % [v, swing, stance])
		# Stance (foot travel under the hip) never shrinks as speed rises.
		check(w.stance_length_for(v) >= prev, "stance shrinks at %.0f m/s" % v)
		prev = w.stance_length_for(v)
	var run_stride: float = 22.0 * float(w.gait_timing(22.0).cycle)
	check(run_stride > walk_stride * 1.6, "run stride %.1f m vs walk %.1f m" % [run_stride, walk_stride])
	w.free()
