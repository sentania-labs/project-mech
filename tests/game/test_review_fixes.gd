extends TestCase
## Regression tests for the review of the playable battle (REVIEW.md, one
## per finding). Each measures behaviour through APIs the first version also
## had, so it fails on that version.

const SCENE := "res://scenes/battle.tscn"
## The layout base: the project stretches canvas_items from 1280x720 (UX
## H3), so the UI always lays out in base coordinates whatever the window
## size. The camera projects into that same space, and the tests below force
## a window size for their framing checks; the base is what everything
## (projection, bar height, bounds) must be measured against.
const BASE := Vector2i(1280, 720)


func _make_scene(auto: bool, side: int = 1, seed_value: int = 7) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	# The window size only sets the letterboxed window; the UI and the
	# camera both live in the 1280x720 base (UX H3 stretch).
	tree.root.size = BASE
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	scene.autostart = false
	scene.both_auto = auto
	scene.player_side = side
	scene.seed_value = seed_value
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	return scene


func _free(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.get_parent().remove_child(node)
		node.free()


func _step(scene: Node, steps: int = 1) -> void:
	for i in steps:
		if scene.runner.is_finished():
			return
		scene.runner.step_once()
		scene._process(Battle.DT)
		scene.effects.advance(Battle.DT)


## World positions of a sample of the vertices of every mesh under `root`.
static func _vertices(root: Node) -> PackedVector3Array:
	var out := PackedVector3Array()
	var meshes: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.append(root)
	for m: MeshInstance3D in meshes:
		if m.mesh == null or not m.is_inside_tree():
			continue
		var xf := m.global_transform
		for s in m.mesh.get_surface_count():
			var verts: PackedVector3Array = m.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			for i in range(0, verts.size(), maxi(1, verts.size() / 150)):
				out.append(xf * verts[i])
	return out


static func _clearances(points: PackedVector3Array, ground: Object) -> Array[float]:
	var out: Array[float] = []
	for p in points:
		out.append(p.y - float(ground.height_at(p.x, p.z)))
	out.sort()
	return out


## Screen point of a world point, or null if behind the camera.
static func _screen(cam: Camera3D, p: Vector3):
	if cam.is_position_behind(p):
		return null
	return cam.unproject_position(p)


## True if world point `p` shows in the open play area (above the command
## bar). Measured in the stretch base (UX H3): the camera projects into the
## 1280x720 layout, not the window size.
static func _in_play_area(scene: Node, p: Vector3) -> bool:
	var cam: Camera3D = scene.command_screen.camera_rig.camera
	var s = _screen(cam, p)
	if s == null:
		return false
	var bar: float = scene.command_screen.command_bar.get_current_bar_height(Vector2(BASE))
	return s.x >= 0.0 and s.x <= BASE.x and s.y >= 0.0 and s.y <= BASE.y - bar


# --- Correctness 1: beam and bolt geometry -------------------------------

func test_beam_ends_on_muzzle_and_impact() -> void:
	for pair in [[Vector3.ZERO, Vector3(100, 0, 100)], [Vector3(5, 20, -3), Vector3(-40, 2, 60)],
			[Vector3(0, 0, 0), Vector3(0, 30, 0)]]:
		var m := MeshInstance3D.new()
		WeaponEffects._place_between(m, pair[0], pair[1], 0.45)
		var a: Vector3 = m.transform * Vector3(0, 0, -0.5)
		var b: Vector3 = m.transform * Vector3(0, 0, 0.5)
		var ok := (a.distance_to(pair[0]) < 0.01 and b.distance_to(pair[1]) < 0.01) \
			or (a.distance_to(pair[1]) < 0.01 and b.distance_to(pair[0]) < 0.01)
		check(ok, "bar from %s to %s ends at %s and %s" % [pair[0], pair[1], a, b])
		# Its thickness is the width, across the bar.
		var side: Vector3 = m.transform.basis * Vector3(0.5, 0, 0)
		check(absf(side.length() - 0.225) < 0.01, "half width %.3f" % side.length())
		m.free()


func test_flying_bolt_points_along_its_path() -> void:
	# Each bolt's long axis must follow its motion from one step to the next
	# (missiles climb and dive, so this checks pitch as well as heading).
	var scene := _make_scene(true)
	var last := {}
	var checked := 0
	var worst := 0.0
	for i in 30 * 45:
		_step(scene)
		var now := {}
		for it in scene.effects._items:
			if it.kind != "projectile" or it.delay > 0.0 or not is_instance_valid(it.node):
				continue
			var m: MeshInstance3D = it.node
			if not m.visible:
				continue
			now[m] = m.position
			if last.has(m):
				var moved: Vector3 = m.position - last[m]
				if moved.length() > 0.5:
					var axis: Vector3 = (m.transform.basis * Vector3(0, 0, 1)).normalized()
					worst = maxf(worst, rad_to_deg(acos(clampf(absf(axis.dot(moved.normalized())), 0.0, 1.0))))
					checked += 1
		last = now
	check(checked > 50, "saw bolts in flight (%d)" % checked)
	check(worst < 3.0, "every bolt points along its path, worst off by %.1f deg" % worst)
	_free(scene)


# --- Correctness 2: group moves stay on the map --------------------------

func test_group_move_goals_stay_on_the_map() -> void:
	var scene := _make_scene(false)
	var ids: Array = scene.view.get_squad_ids()
	scene.sink.move(ids, Vector3(490, 0, 490))
	for uid in ids:
		var u: SimUnit = scene.runner.battle.get_unit(uid)
		check(absf(u.move_point.x) <= 490.0 and absf(u.move_point.y) <= 490.0,
			"%s goal %s inside the map" % [u.definition.id, u.move_point])
	scene.sink.move(ids, Vector3(-499, 0, 300))
	for uid in ids:
		var u: SimUnit = scene.runner.battle.get_unit(uid)
		check(absf(u.move_point.x) <= 490.0, "%s goal %s inside the map" % [u.definition.id, u.move_point])
	_free(scene)


# --- Correctness 3: destroyed leg parts come off (test_battle_scene) -------
# Covered in test_battle_scene.gd::test_destroyed_arm_comes_off_model.


# --- Correctness 4: travelling rounds arrive when the battle lands them ---

func test_salvo_rounds_arrive_by_landing_time() -> void:
	var scene := _make_scene(true)
	var checked := 0
	for i in 30 * 60:
		var fired := []
		var watch := func(events: Array[Dictionary]) -> void:
			for e in events:
				if e.type == "weapon_fired" and float(e.travel_time) > 0.0 and int(e.shots) > 1:
					fired.append(e)
		scene.runner.stepped.connect(watch)
		_step(scene)
		scene.runner.stepped.disconnect(watch)
		for e in fired:
			for it in scene.effects._items:
				if it.kind == "projectile" and it.shooter == e.unit and it.age == 0.0:
					check(float(it.delay) + float(it.life) <= float(e.travel_time) + 1e-4,
						"%s round lands at %.3f s, battle lands it at %.3f s" % [e.weapon,
						float(it.delay) + float(it.life), float(e.travel_time)])
					checked += 1
		if checked >= 12:
			break
	check(checked > 0, "saw salvo rounds")
	_free(scene)


# --- Correctness 5: auto mode confirms no orders ---------------------------

func test_auto_mode_command_bar_confirms_no_orders() -> void:
	var scene := _make_scene(true)
	var screen: CommandScreen = scene.command_screen
	screen.select_squad_slot(1)
	var before: String = screen.command_bar._last_order_label.text
	var uid: int = scene.view.get_squad_ids()[0]
	var order_before: int = scene.runner.battle.get_unit(uid).move_order
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_RIGHT
	ev.pressed = true
	ev.position = Vector2(BASE.x * 0.5, BASE.y * 0.3)
	screen.handle_input(ev)
	check(screen.get_active_order_markers().is_empty(), "no order marker in auto mode")
	check_eq(screen.command_bar._last_order_label.text, before, "order text unchanged")
	screen.issue_stop_order()
	check(screen.get_active_order_markers().is_empty(), "no halt marker in auto mode")
	check_eq(scene.runner.battle.get_unit(uid).move_order, order_before, "unit keeps its auto order")
	_free(scene)


# --- Visual: player spawn framing ----------------------------------------

func test_spawn_view_shows_the_whole_squad() -> void:
	for side in [1, 2]:
		var scene := _make_scene(false, side)
		await (Engine.get_main_loop() as SceneTree).process_frame
		for uid in scene.view.get_squad_ids():
			var d: MechDisplay = scene.displays[uid]
			for p in [d.global_position, d.global_position + Vector3.UP * d.height]:
				check(_in_play_area(scene, p), "side %d %s (%s) shows above the command bar" % [side,
					d.mech_id, "feet" if p == d.global_position else "head"])
		_free(scene)


# --- Visual: follow camera keeps the fight in view -----------------------

func test_follow_camera_keeps_the_fighting_pair_in_view() -> void:
	var scene := _make_scene(true, 1, 3)
	await (Engine.get_main_loop() as SceneTree).process_frame
	var seconds := 0
	var missed: Array[String] = []
	for i in 30 * 130:
		_step(scene)
		if scene.runner.is_finished():
			break
		if i % 30 != 0 or i < 60:
			continue
		var best := INF
		var a: SimUnit
		var b: SimUnit
		for u in scene.runner.battle.units:
			if u.destroyed or u.side != 1:
				continue
			for e in scene.runner.battle.units:
				if not e.destroyed and e.side == 2 and u.position.distance_to(e.position) < best:
					best = u.position.distance_to(e.position)
					a = u
					b = e
		if a == null:
			continue
		seconds += 1
		var need: Array[SimUnit] = [a]
		if best < 250.0:
			need.append(b)
		for u in need:
			if not _in_play_area(scene, (scene.displays[u.id] as MechDisplay).centre_point()):
				missed.append("%ds %s at %.0f m" % [i / 30, u.definition.id, best])
	# Allow the odd second while the view eases onto a new pair.
	check(missed.size() <= maxi(2, seconds / 20), "out of view: %s" % ", ".join(missed))
	_free(scene)


# --- Visual: wreckage rests on the terrain ---------------------------------

## A point on the battlefield with a clear slope, and the downhill heading.
static func _slope_spot(ground: TerrainGround) -> Array:
	for z in range(-300, 300, 10):
		for x in range(-400, -150, 10):
			var s := ground.slope_at(x, z)
			if s > 16.0 and s < 26.0 and ground.water_depth_at(x, z) <= 0.0:
				var gx := ground.height_at(x + 2, z) - ground.height_at(x - 2, z)
				var gz := ground.height_at(x, z + 2) - ground.height_at(x, z - 2)
				return [Vector2(x, z), SimUnit.heading_toward(Vector2(-gx, -gz))]
	return []


func test_toppled_wreck_lies_on_a_slope() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var data := preload("res://data/loader.gd").load_all()
	var ground := TerrainGround.new()
	var spot := _slope_spot(ground)
	check(not spot.is_empty(), "found a slope")
	if spot.is_empty():
		return
	for id in ["assault_02", "heavy_01"]:
		for turn in [0.0, PI]:  # falling downhill and uphill
			var b := Battle.new(1, data.weapons, ground)
			var u := b.add_unit(data.units[id], 1, spot[0], spot[1] + turn)
			var wreck := Node3D.new()
			tree.root.add_child(wreck)
			var d := MechDisplay.new()
			tree.root.add_child(d)
			d.setup(u, ground, wreck)
			d.update_from(u, u.position_3d(), u.heading, Battle.DT)
			b.damage_location(u, "torso", 10000.0)
			for i in 90:
				d.update_from(u, u.position_3d(), u.heading, Battle.DT)
			var c := _clearances(_vertices(d.body), ground)
			var way: String = "down" if turn == 0.0 else "up"
			check(c[0] > -0.8, "%s (%s) buried %.2f m below the slope" % [id, way, -c[0]])
			check(c[0] < 0.3, "%s (%s) rests on the ground, lowest point %.2f m up" % [id, way, c[0]])
			var feet := PackedVector3Array()
			for side in ["left", "right"]:
				var foot := d.model.find_child("leg_%s_foot" % side, true, false)
				if foot != null:
					feet.append_array(_vertices(foot))
			var fc := _clearances(feet, ground)
			check(fc.is_empty() or fc[0] < 2.5, "%s feet hang %.2f m above the slope" % [id, fc[0] if not fc.is_empty() else 0.0])
			d.free()
			wreck.free()


func test_knocked_off_parts_lie_on_the_ground() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var data := preload("res://data/loader.gd").load_all()
	var ground := TerrainGround.new()
	var spot := _slope_spot(ground)
	for id in ["medium_01", "heavy_02", "light_01"]:
		var b := Battle.new(1, data.weapons, ground)
		var u := b.add_unit(data.units[id], 1, spot[0] if not spot.is_empty() else Vector2.ZERO, 0.4)
		var wreck := Node3D.new()
		tree.root.add_child(wreck)
		var d := MechDisplay.new()
		tree.root.add_child(d)
		d.setup(u, ground, wreck)
		d.update_from(u, u.position_3d(), u.heading, Battle.DT)
		b.damage_location(u, "arm_left", 10000.0)
		d.update_from(u, u.position_3d(), u.heading, Battle.DT)
		for i in 30 * 8:
			for f in wreck.get_children():
				f.advance(Battle.DT)
		var arm := wreck.get_child(0) as Node3D
		var pts := _vertices(arm)
		var c := _clearances(pts, ground)
		check(c[0] > -0.4 and c[0] < 0.05, "%s arm lowest point %.2f m from the ground" % [id, c[0]])
		# Lying down, not balanced on end: its long side is along the ground.
		var lo := pts[0]
		var hi := pts[0]
		for p in pts:
			lo = lo.min(p)
			hi = hi.max(p)
		var size := hi - lo
		check(size.y < maxf(size.x, size.z), "%s arm lies down (extent %s)" % [id, size])
		d.free()
		wreck.free()


# --- Visual: team colour at any distance -----------------------------------

func test_living_units_carry_a_team_marker_wrecks_do_not() -> void:
	var scene := _make_scene(true)
	for u in scene.runner.battle.units:
		var d: MechDisplay = scene.displays[u.id]
		var marker := d.find_child("TeamMarker", true, false) as GeometryInstance3D
		check(marker != null and marker.visible, "%s has a team marker" % u.definition.id)
		if marker != null:
			var mat := marker.material_override as StandardMaterial3D
			check(mat != null and mat.fixed_size and mat.albedo_color == MechDisplay.SIDE_COLOURS[u.side],
				"%s marker is its side's colour at a fixed screen size" % u.definition.id)
	var u: SimUnit = scene.runner.battle.units[0]
	scene.runner.battle.damage_location(u, "torso", 10000.0)
	_step(scene)
	var marker := (scene.displays[u.id] as MechDisplay).find_child("TeamMarker", true, false) as Node3D
	check(marker != null and not marker.visible, "wreck has no team marker")
	_free(scene)


# --- Own finding: a one-legged light drags instead of hopping --------------

func test_one_legged_light_drags_instead_of_hopping() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var data := preload("res://data/loader.gd").load_all()
	for id in ["light_01", "light_02"]:
		var b := Battle.new(1, data.weapons, TerrainGround.new())
		var u := b.add_unit(data.units[id], 1, Vector2(-60, 300), 0.0)
		var wreck := Node3D.new()
		tree.root.add_child(wreck)
		var d := MechDisplay.new()
		tree.root.add_child(d)
		d.setup(u, b.ground, wreck)
		b.damage_location(u, "leg_left", 1000.0)
		d.update_from(u, u.position_3d(), u.heading, Battle.DT)
		var pts := [Vector2(-20, 250), Vector2(-60, 210), Vector2(-10, 170), Vector2(-70, 130)]
		for i in 30 * 60:
			if i % 270 == 0:
				b.order_move(u, pts[(i / 270) % 4])
			b.step()
			d.update_from(u, u.position_3d(), u.heading, Battle.DT)
		check(d.walker.emergency_lifts <= 12, "%s emergency foot lifts in a minute of limping: %d" % [id, d.walker.emergency_lifts])
		d.free()
		wreck.free()


# --- Security: the capture tool does not replace an existing file ----------

func test_capture_battle_refuses_to_overwrite() -> void:
	var path := OS.get_user_data_dir().path_join("capture_overwrite_test.mp4")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("keep me")
	f.close()
	var out := []
	var script := ProjectSettings.globalize_path("res://tools/capture_battle.sh")
	var code := OS.execute("bash", [script, "1", path], out, true)
	check(code != 0, "refused (exit %d)" % code)
	check_eq(FileAccess.get_file_as_string(path), "keep me", "file kept")
	DirAccess.remove_absolute(path)
