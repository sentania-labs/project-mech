extends TestCase
## Walk, review fix round (REVIEW.md on b8762e7) and the long-frame NaN found
## on main. Each test fails on b8762e7.

const DT := 1.0 / 30.0
const DataLoader = preload("res://data/loader.gd")
const ALL := ["light_01", "light_02", "medium_01", "medium_02",
		"heavy_01", "heavy_02", "assault_01", "assault_02"]


func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


static func _amplitude(a: PackedFloat32Array) -> float:
	var lo := INF
	var hi := -INF
	for v in a:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	return (hi - lo) * 0.5


## Every posed part of a walker has a finite transform.
static func _walker_finite(w: MechWalker) -> bool:
	for n in w.find_children("*", "Node3D", true, false):
		if not (n as Node3D).global_transform.is_finite():
			return false
	return w.global_transform.is_finite()


# --- Long frames (found on main: non-finite legs on a slow machine) ---------

# One long frame (a slow software-GL machine runs 5 fps) used to step the
# body springs past their stability limit; the pelvis went to infinity and
# the leg solve normalised NaN vectors every frame after.
func test_long_frames_keep_the_walker_finite() -> void:
	var w := MechWalker.new()
	w.auto_tick = false
	_tree().root.add_child(w)
	w.setup_from_id("light_01")
	w.desired_velocity = Vector3.FORWARD * 5.0
	var bad := -1
	for i in 60:
		w.tick(0.2 if i % 3 != 2 else 0.4)
		if bad < 0 and not _walker_finite(w):
			bad = i
	check(bad < 0, "walker went non-finite at frame %d" % bad)
	check(w.nonfinite_recoveries == 0, "walker needed %d recoveries" % w.nonfinite_recoveries)
	check(w.ground_speed() > 3.0, "walker stopped walking (%.2f m/s)" % w.ground_speed())
	w.free()


# A plain single-player battle (side two on auto orders) through damage,
# limb loss and wrecks, with uneven frame times including long ones. Any
# engine error fails the test (runner); so does any non-finite part.
func test_battle_with_damage_and_long_frames_stays_finite() -> void:
	var scene: Node = (load("res://scenes/battle.tscn") as PackedScene).instantiate()
	scene.autostart = false
	scene.both_auto = false
	scene.player_side = 1
	scene.seed_value = 1
	_tree().root.add_child(scene)
	scene.start()
	scene.runner.running = false
	var frames := [0.2, 1.0 / 60.0, 0.25, 0.05, 0.4, 1.0 / 30.0]
	var lost := {}
	var collapsed := 0
	var bad := ""
	var i := 0
	while not scene.runner.is_finished() and scene.runner.battle.time() < 120.0 and bad == "":
		var fd: float = frames[i % frames.size()]
		i += 1
		scene.runner._accum += fd
		while scene.runner._accum >= Battle.DT and not scene.runner.is_finished():
			scene.runner._accum -= Battle.DT
			scene.runner.step_once()
		scene._process(fd)
		scene.effects.advance(fd)
		for d: MechDisplay in scene.displays.values():
			for loc in d.lost_locations:
				lost[loc] = true
			if d.walker != null and not d.collapsed and not _walker_finite(d.walker):
				bad = "%s at %.1f s" % [d.mech_id, scene.runner.battle.time()]
			if d.walker != null and d.walker.nonfinite_recoveries > 0:
				bad = "%s needed a recovery at %.1f s" % [d.mech_id, scene.runner.battle.time()]
	for d: MechDisplay in scene.displays.values():
		if d.collapsed:
			collapsed += 1
	check(bad == "", "non-finite walker: " + bad)
	check(lost.has("arm_left") or lost.has("arm_right") or lost.has("leg_left") or lost.has("leg_right"),
			"battle lost no limb (lost: %s)" % [lost.keys()])
	check(collapsed >= 2, "only %d units destroyed" % collapsed)
	scene.get_parent().remove_child(scene)
	scene.free()


# --- Finding 1 and engagement -----------------------------------------------

func _duel(target_at: Vector2) -> Dictionary:
	var data := DataLoader.load_all()
	var b := Battle.new(1, data.weapons, Ground.new())
	var u := b.add_unit(data.units["light_01"], 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(data.units["assault_02"], 2, target_at, PI)
	var wreck := Node3D.new()
	_tree().root.add_child(wreck)
	var d := MechDisplay.new()
	_tree().root.add_child(d)
	d.setup(u, b.ground, wreck)
	return {"b": b, "u": u, "t": t, "d": d, "wreck": wreck}


## One 30 Hz battle step and display frame, the way the battle scene runs
## them: events (and their muzzle points) first, then the display.
func _frame(duel: Dictionary, on_fire: Callable = Callable()) -> void:
	var b: Battle = duel.b
	var u: SimUnit = duel.u
	var d: MechDisplay = duel.d
	b.step()
	for e in b.take_events():
		if e.type == "weapon_fired" and int(e.unit) == u.id:
			var at := d.muzzle_point(String(e.location))
			if on_fire.is_valid():
				on_fire.call(String(e.location), at)
	d.engaged = MechDisplay.is_engaging(b, u)
	d.update_from(u, u.position_3d(), u.heading, DT)


func _free_duel(duel: Dictionary) -> void:
	(duel.d as Node).free()
	(duel.wreck as Node).free()


# Finding 1: the reviewer's case. The light walks (arms swinging) with
# nothing in reach, a target appears in range dead ahead, it is ordered to
# attack, and fires on the next step. The shot must leave an aimed gun: no
# shoulder swing, no torso scan. (A walking mech now fires at anything in
# reach, so the target starts out of sensor range and is put in range.)
func test_first_shot_leaves_an_aimed_gun() -> void:
	var duel := _duel(Vector2(0, -1500))
	var b: Battle = duel.b
	var u: SimUnit = duel.u
	var d: MechDisplay = duel.d
	b.order_move(u, Vector2(0, -500))
	for i in int(3.4 / DT):
		_frame(duel)
	check(absf(d.walker.arm_pitch("right")) > deg_to_rad(1.0), "set-up: the gun arm is not swinging")
	(duel.t as SimUnit).position = u.position + Vector2(0, -280)
	b.order_attack(u, duel.t)
	var shots := []
	for i in 90:
		_frame(duel, func(loc: String, _at: Vector3) -> void:
			var side := loc.trim_prefix("arm_")
			shots.append({"loc": loc, "pitch": d.walker.arm_pitch(side) if side in MechWalker.SIDES else 0.0,
				"torso": d.walker.torso_yaw()}))
		if not shots.is_empty():
			break
	check(not shots.is_empty(), "no shot fired")
	for s in shots:
		check(absf(float(s.pitch)) < deg_to_rad(0.05), "%s fired with the shoulder at %.2f deg" % [s.loc, rad_to_deg(s.pitch)])
		check(absf(float(s.torso)) < deg_to_rad(0.05), "%s fired with the torso turned %.2f deg" % [s.loc, rad_to_deg(s.torso)])
	# It stays on aim while it keeps firing.
	var worst := {"v": 0.0}
	for i in 60:
		_frame(duel)
		worst.v = maxf(worst.v, absf(d.walker.arm_pitch("right")))
	check(worst.v < deg_to_rad(0.05), "gun arm swung %.2f deg while engaged" % rad_to_deg(worst.v))
	_free_duel(duel)


# Addition (b): walking toward a far target is not engaging; the scan and
# the empty arm's swing go on until the target comes into range.
func test_far_target_does_not_freeze_the_upper_body() -> void:
	var duel := _duel(Vector2(0, -1500))
	var b: Battle = duel.b
	var u: SimUnit = duel.u
	var d: MechDisplay = duel.d
	b.order_attack(u, duel.t)
	var arm := PackedFloat32Array()
	var torso := PackedFloat32Array()
	for i in int(8.0 / DT):
		_frame(duel)
		if i > int(3.0 / DT):
			arm.append(d.walker.arm_pitch("left"))
			torso.append(d.walker.torso_yaw())
	check(u.speed > 3.0, "light is not walking to its target")
	check(not MechDisplay.is_engaging(b, u), "far target counted as engaged")
	check(_amplitude(arm) > deg_to_rad(1.5), "empty arm frozen on a far target (%.2f deg)" % rad_to_deg(_amplitude(arm)))
	check(_amplitude(torso) > deg_to_rad(1.0), "torso scan frozen on a far target")
	# Bring the target into range: now it engages.
	(duel.t as SimUnit).position = u.position + Vector2(0, -250)
	_frame(duel)
	check(MechDisplay.is_engaging(b, u), "target in range not counted as engaged")
	_free_duel(duel)


# --- Addition (a): armed arms swing less -------------------------------------

func test_arm_with_a_weapon_swings_much_less() -> void:
	var data := DataLoader.load_all()
	var b := Battle.new(1, data.weapons, Ground.new())
	var u := b.add_unit(data.units["light_01"], 1, Vector2.ZERO, 0.0)
	check(MechDisplay.armed_arm_sides(u.definition) == ["right"], "light_01 should carry its gun on the right arm")
	var wreck := Node3D.new()
	_tree().root.add_child(wreck)
	var d := MechDisplay.new()
	_tree().root.add_child(d)
	d.setup(u, b.ground, wreck)
	var arms := {"left": PackedFloat32Array(), "right": PackedFloat32Array()}
	var z := 0.0
	var speed := 0.0
	for i in int(9.0 / DT):
		speed = minf(speed + 6.0 * DT, 12.0)
		z -= speed * DT
		d.update_from(u, Vector3(0, 0, z), 0.0, DT)
		if i > int(5.0 / DT):
			for side in MechWalker.SIDES:
				arms[side].append(d.walker.arm_pitch(side))
	var empty := rad_to_deg(_amplitude(arms.left))
	var armed := rad_to_deg(_amplitude(arms.right))
	check(empty > 12.0, "empty arm swing in the run only %.1f deg" % empty)
	check(armed < empty * 0.35, "gun arm swings %.1f deg against %.1f for the empty arm" % [armed, empty])
	check(armed < 6.0, "gun arm swings %.1f deg in the run" % armed)
	d.free()
	wreck.free()


# --- Finding 2: a freed arm ---------------------------------------------------

func test_freed_arm_is_lost_without_errors() -> void:
	var w := MechWalker.new()
	w.auto_tick = false
	_tree().root.add_child(w)
	w.setup_from_id("light_01")
	var arm := w.pelvis_node().get_node("torso/arm_right_upper")
	arm.get_parent().remove_child(arm)
	arm.free()
	w.desired_velocity = Vector3.FORWARD * 3.0
	for i in 60:
		w.tick(DT)
	check(w.is_arm_lost("right"), "freed arm not seen as lost")
	check(not w.is_arm_lost("left"), "left arm reported lost")
	w.free()


# --- Finding 3: wreck feet, all eight mechs ----------------------------------

## A standing unit of `id` at `pos` facing `heading` on the battlefield, one
## display tick, then destroyed and let fall. Returns each remaining foot's
## lowest clearance and the whole body's lowest clearance.
func _fall(data: Dictionary, ground: TerrainGround, id: String, pos: Vector2, heading: float) -> Dictionary:
	var b := Battle.new(1, data.weapons, ground)
	var u := b.add_unit(data.units[id], 1, pos, heading)
	var wreck := Node3D.new()
	_tree().root.add_child(wreck)
	var d := MechDisplay.new()
	_tree().root.add_child(d)
	d.setup(u, ground, wreck)
	d.update_from(u, u.position_3d(), u.heading, Battle.DT)
	b.damage_location(u, "torso", 10000.0)
	for i in 70:
		d.update_from(u, u.position_3d(), u.heading, Battle.DT)
	var out := {"feet": {}, "body": INF}
	for m in d.body.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		var low := INF
		var xf := mi.global_transform
		for s in mi.mesh.get_surface_count():
			var verts: PackedVector3Array = mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			for k in range(0, verts.size(), maxi(1, verts.size() / 200)):
				var p := xf * verts[k]
				low = minf(low, p.y - ground.height_at(p.x, p.z))
		out.body = minf(out.body, low)
		if String(mi.name).ends_with("_foot"):
			out.feet[String(mi.name)] = low
	d.free()
	wreck.free()
	return out


## No foot of a wreck hangs higher than this above the ground (m).
const FOOT_HANG_LIMIT := 2.5


func _check_wrecks(ids: Array) -> void:
	var data := DataLoader.load_all()
	var ground := TerrainGround.new()
	# The slope spot used by the battle's wreck tests, and the reviewer's case.
	var spot: Array = load("res://tests/game/test_review_fixes.gd")._slope_spot(ground)
	check(not spot.is_empty(), "found a slope")
	var cases := [[Vector2(-400, -300), -1.002399]]
	for k in 4:
		cases.append([spot[0], float(spot[1]) + k * PI * 0.5])
	for id in ids:
		for c in cases:
			var r := _fall(data, ground, id, c[0], c[1])
			for foot in r.feet:
				check(float(r.feet[foot]) < FOOT_HANG_LIMIT, "%s at %s heading %.2f: %s hangs %.2f m up"
						% [id, c[0], c[1], foot, r.feet[foot]])
			check(float(r.body) > -0.8, "%s at %s heading %.2f buried %.2f m" % [id, c[0], c[1], -float(r.body)])
			check(float(r.body) < 0.3, "%s at %s heading %.2f floats %.2f m up" % [id, c[0], c[1], r.body])


func test_wreck_feet_rest_light() -> void:
	_check_wrecks(ALL.slice(0, 2))


func test_wreck_feet_rest_medium() -> void:
	_check_wrecks(ALL.slice(2, 4))


func test_wreck_feet_rest_heavy() -> void:
	_check_wrecks(ALL.slice(4, 6))


func test_wreck_feet_rest_assault() -> void:
	_check_wrecks(ALL.slice(6, 8))
