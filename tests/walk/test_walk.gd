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
	_walk(limping, Vector3.FORWARD, 5.0, 8.0, func() -> void:
		var p := limping.foot_point("left")
		var sole := limping.foot_node("left").global_position.y - 0.53
		if not limping.is_planted("left"):
			bad_lift[0] = maxf(bad_lift[0], sole - p.y))
	check(limping.ground_speed() < healthy.ground_speed() * 0.4,
			"limp speed %.2f vs healthy %.2f" % [limping.ground_speed(), healthy.ground_speed()])
	check(limping.step_count("left") >= 2 and limping.step_count("right") >= 2, "limping mech did not step")
	check(bad_lift[0] < 0.2, "destroyed leg lifted %.2f m instead of dragging" % bad_lift[0])
	check(torso.transform.is_equal_approx(torso_rest), "walker moved the torso")
	healthy.free()
	limping.free()


func _slope(grade: float, grade_z: float) -> WalkSlopedGround:
	var g := WalkSlopedGround.new()
	g.grade = grade
	g.grade_z = grade_z
	return g
