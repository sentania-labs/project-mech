extends TestCase
## Camera and battle controls: zoom toward the cursor and +/- zoom, the pause
## and speed keys through the battle's own clock (BattleRunner / battle scene,
## not Engine.time_scale), minimap click routing, and double-click focus on a
## squad card.

const DEMO_SCENE := "res://scenes/command_demo.tscn"
const BATTLE_SCENE := "res://scenes/battle.tscn"


func _free(node: Node) -> void:
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()


## Stand a CameraRig into the tree at a known focus, zoom and pitch.
func _make_rig(tree: SceneTree, focus := Vector2.ZERO, zoom := 80.0, pitch := 47.0) -> CameraRig:
	tree.root.size = Vector2i(1280, 720)
	var rig := CameraRig.new()
	tree.root.add_child(rig)
	# A real frame of process runs between adding the rig and these calls,
	# so set the pose last or the frame's sync would clobber nothing and the
	# calls themselves must come after any pending setup.
	rig.set_focus(focus)
	rig.set_zoom_distance(zoom)
	rig.set_pitch_deg(pitch)
	# Two frames: one for the new Camera3D child to enter the tree and
	# become current, one for its projection caches to refresh.
	await tree.process_frame
	rig.set_focus(focus)
	rig.set_zoom_distance(zoom)
	rig.set_pitch_deg(pitch)
	await tree.process_frame
	return rig


static func _mouse_button(pos: Vector2, button: MouseButton, pressed: bool, shift: bool = false) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.position = pos
	ev.global_position = pos
	ev.button_index = button
	ev.pressed = pressed
	ev.shift_pressed = shift
	return ev


static func _key_event(code: Key, pressed: bool = true, shift: bool = false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	ev.shift_pressed = shift
	return ev


# --- Zoom -------------------------------------------------------------------


func test_zoom_toward_cursor_keeps_the_anchor_under_the_cursor() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var rig := await _make_rig(tree)
	var cam := rig.camera

	# A ground point off-centre: zoom toward it twice and check it stays put
	# on screen while the focus slides toward it.
	var target_world := Vector3(40.0, 0.0, 30.0)
	var before := cam.unproject_position(target_world)
	var focus_before := Vector2(rig.position.x, rig.position.z)

	rig.zoom_around_cursor(0.9, before)
	await tree.process_frame
	rig.zoom_around_cursor(0.9, before)
	await tree.process_frame

	check(rig.zoom_distance < 80.0, "zoom-in decreased the distance (%.1f)" % rig.zoom_distance)
	var after := cam.unproject_position(target_world)
	check(after.distance_to(before) < 8.0,
		"anchor stays near its cursor point through two zoom-ins: moved %.1f px" % after.distance_to(before))
	check(Vector2(rig.position.x, rig.position.z).distance_to(focus_before) > 1.0,
		"the focus shifted toward the anchor")

	# Zooming back out returns the focus close to where it started. Two
	# 1/0.9 steps undo the two 0.9 zoom-ins; extra steps would overshoot.
	for _i in 2:
		rig.zoom_around_cursor(1.0 / 0.9, cam.unproject_position(target_world))
		await tree.process_frame
	check(rig.zoom_distance > 79.0, "zoom-out restored the distance (%.1f)" % rig.zoom_distance)
	check(Vector2(rig.position.x, rig.position.z).distance_to(focus_before) < 2.0,
		"zoom-out returned the focus (%s vs %s)" % [str(Vector2(rig.position.x, rig.position.z)), str(focus_before)])

	# A point outside the viewport (over the command bar) zooms about the centre.
	var centre_before := rig.zoom_distance
	rig.zoom_around_cursor(0.9, Vector2(640.0, 1200.0))
	check(is_equal_approx(rig.zoom_distance, centre_before * 0.9), "off-viewport cursor zooms about the view centre")

	_free(rig)


func test_zoom_limits_and_plus_minus_keys() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var rig := await _make_rig(tree, Vector2.ZERO, 60.0)

	# `=` is unshifted `+` on the main row.
	rig.handle_input(_key_event(KEY_EQUAL, true))
	rig.handle_input(_key_event(KEY_EQUAL, false))
	check(rig.zoom_distance < 60.0, "+ key zooms in (%.1f)" % rig.zoom_distance)
	rig.handle_input(_key_event(KEY_MINUS, true))
	rig.handle_input(_key_event(KEY_MINUS, false))
	check(is_equal_approx(rig.zoom_distance, 60.0), "- key zooms back out (%.1f)" % rig.zoom_distance)

	for _i in 80:
		rig.handle_input(_key_event(KEY_EQUAL, true))
	check_eq(rig.zoom_distance, rig.min_zoom, "+ clamps at min_zoom")
	for _i in 120:
		rig.handle_input(_key_event(KEY_MINUS, true))
	check_eq(rig.zoom_distance, rig.max_zoom, "- clamps at max_zoom")
	_free(rig)


## REVIEW-correctness #3: the wheel and +/- keys must zoom about the cursor
## position they arrive with, not the view centre, and the anchor must be the
## terrain surface the player sees, not the y = 0 plane.
func test_wheel_and_keys_zoom_about_their_cursor_on_terrain() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var rig := await _make_rig(tree, Vector2.ZERO, 80.0, 42.0)
	# Raised ground, 6 m up: a y=0-plane anchor under the cursor lands far
	# short of the terrain, so the two anchors disagree by tens of metres.
	rig.ground = RaisedGround.new()
	rig.set_focus(Vector2.ZERO)
	rig.set_zoom_distance(80.0)
	rig.set_pitch_deg(42.0)
	await tree.process_frame
	var cursor := Vector2(920.0, 300.0)
	var anchor_before: Vector2 = rig.call("_anchor_point", cursor)
	check(anchor_before != Vector2.INF, "anchor found under the cursor")
	# The old y=0 plane projection of the same pixel:
	var cam := rig.camera
	var dir: Vector3 = cam.project_ray_normal(cursor)
	var origin: Vector3 = cam.project_ray_origin(cursor)
	var plane_t := float(cam.global_position.y) / -dir.y
	var plane_anchor := Vector2(origin.x + dir.x * plane_t, origin.z + dir.z * plane_t)
	check(anchor_before.distance_to(plane_anchor) > 5.0,
		"the anchor sits on the raised ground, not the y=0 plane (plane %s vs terrain %s)" %
		[str(plane_anchor), str(anchor_before)])
	var focus_before := Vector2(rig.position.x, rig.position.z)
	rig.handle_input(_mouse_button(cursor, MOUSE_BUTTON_WHEEL_UP, true))
	await tree.process_frame
	check(rig.zoom_distance < 80.0, "wheel zoomed in (%.1f)" % rig.zoom_distance)
	check(Vector2(rig.position.x, rig.position.z).distance_to(focus_before) > 0.5,
		"the focus moved toward the cursor (zoom is not about the centre)")
	var anchor_after: Vector2 = rig.call("_anchor_point", cursor)
	check(anchor_after != Vector2.INF and anchor_after.distance_to(anchor_before) < 2.0,
		"the terrain point stayed under the cursor (moved %.2f m)" % anchor_after.distance_to(anchor_before))

	# +/- keys zoom about the tracked cursor too.
	rig.track_mouse_position(cursor)
	var focus2 := Vector2(rig.position.x, rig.position.z)
	rig.handle_input(_key_event(KEY_KP_ADD, true))
	await tree.process_frame
	check(rig.zoom_distance < 80.0, "numpad + zooms in (%.1f)" % rig.zoom_distance)
	check(Vector2(rig.position.x, rig.position.z).distance_to(focus2) > 0.5,
		"+ key zoomed about the tracked cursor")
	_free(rig)


## Ground stand-in raised 6 m above y = 0 (raised terrain).
class RaisedGround extends RefCounted:
	func height_at(_x: float, _z: float) -> float:
		return 6.0
	func slope_at(_x: float, _z: float) -> float:
		return 0.0
	func water_depth_at(_x: float, _z: float) -> float:
		return 0.0


## REVIEW-correctness #7: at the player's closest zoom a centred mech shows
## fully (no crop into it), and at the player's farthest zoom most of the
## map is above the command bar. Measured through the real limits the battle
## scene sets (min 30, max 400), not through overrides.
func test_player_zoom_limits_frame_a_mech_and_the_map() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)
	var scene: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	scene.autostart = false
	tree.root.add_child(scene)
	scene.start()
	await tree.process_frame
	var rig: CameraRig = scene.command_screen.camera_rig
	var cam: Camera3D = rig.camera
	var bar_top: float = 720.0 - scene.command_screen.command_bar.get_current_bar_height(Vector2(1280, 720))

	# Closest zoom, focus on the tallest mech: its top must be on screen.
	var tallest: SimUnit = null
	for u in scene.runner.battle.units:
		var d: MechDisplay = scene.displays[u.id]
		if tallest == null or d.height > scene.displays[tallest.id].height:
			tallest = u
	rig.set_pitch_deg(scene.SPAWN_PITCH)
	rig.set_zoom_distance(rig.min_zoom)
	rig.set_focus(Vector2(tallest.position.x, tallest.position.y))
	await tree.process_frame
	rig.set_zoom_distance(rig.min_zoom)
	rig.set_focus(Vector2(tallest.position.x, tallest.position.y))
	await tree.process_frame
	var d_top: MechDisplay = scene.displays[tallest.id]
	var foot := cam.unproject_position(Vector3(tallest.position.x, 0.0, tallest.position.y))
	var top := cam.unproject_position(Vector3(tallest.position.x, d_top.height, tallest.position.y))
	check(top.y >= 0.0 and foot.y <= 720.0,
		"a centred mech at min zoom (%.0f m) fits on screen: foot %.0f, top %.0f" % [rig.min_zoom, foot.y, top.y])

	# Farthest zoom: most of the 1000 m battlefield square shows above the
	# command bar (the map is 500 m half-extent).
	rig.set_focus(Vector2.ZERO)
	rig.set_pitch_deg(scene.SPAWN_PITCH)
	rig.set_zoom_distance(rig.max_zoom)
	await tree.process_frame
	rig.set_zoom_distance(rig.max_zoom)
	rig.set_focus(Vector2.ZERO)
	await tree.process_frame
	var samples := 0
	var above := 0
	for i in 40:
		for j in 40:
			var x := -500.0 + float(i) / 39.0 * 1000.0
			var z := -500.0 + float(j) / 39.0 * 1000.0
			var p := Vector3(x, 0.0, z)
			if cam.is_position_behind(p):
				samples += 1
				continue
			samples += 1
			var s := cam.unproject_position(p)
			if s.x >= 0.0 and s.x <= 1280.0 and s.y >= 0.0 and s.y <= bar_top:
				above += 1
	check(float(above) / float(samples) > 0.6,
		"far view (%.0f m) shows %d/%d map samples above the bar" % [rig.max_zoom, above, samples])
	_free(scene)


## REVIEW-correctness #4: at max zoom the terrain the player can see must
## still take ground-pick orders (the 520 m picking limit left the far
## ground unpickable).
func test_far_view_ground_is_pickable_for_orders() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)
	var scene: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	scene.autostart = false
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	await tree.process_frame
	var rig: CameraRig = scene.command_screen.camera_rig
	rig.set_focus(Vector2.ZERO)
	rig.set_pitch_deg(scene.SPAWN_PITCH)
	rig.set_zoom_distance(rig.max_zoom)
	await tree.process_frame
	rig.set_zoom_distance(rig.max_zoom)
	rig.set_focus(Vector2.ZERO)
	await tree.process_frame
	# Terrain at XZ (0, -150) is visible from the far view; projecting it
	# must succeed (the review measured null there at the old 520 m limit).
	var p := Vector3(0.0, float(scene.runner.ground.height_at(0.0, -150.0)), -150.0)
	var hit = scene.command_screen.project_screen_to_ground(scene.command_screen.camera_rig.camera.unproject_position(p))
	check(hit is Vector3, "far ground under (0, -150) projects (got %s)" % str(hit))
	if hit is Vector3:
		check(Vector2(hit.x, hit.z).distance_to(Vector2(p.x, p.z)) < 20.0,
			"the projection lands near where that ground is (%s)" % str(hit))
	_free(scene)


func test_close_view_fills_a_third_of_the_screen() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var rig := await _make_rig(tree, Vector2.ZERO, 42.0, 40.0)
	var cam := rig.camera
	# One mech is 7 to 22 m tall; a 12 m medium at a medium-close zoom should
	# take about a third of a 720 px screen.
	var foot := cam.unproject_position(Vector3.ZERO)
	var top := cam.unproject_position(Vector3(0.0, 12.0, 0.0))
	var frac := absf(foot.y - top.y) / 720.0
	check(frac > 0.25 and frac < 0.45,
		"at 42 m a 12 m mech fills %.2f of the screen height (want about a third)" % frac)

	# Far view: most of the 1000 m battlefield fits on screen at the
	# follow-camera distance (the battle scene raises max_zoom to 460).
	# The focus sits a little forward of the centre (the spawn camera aims
	# toward the enemy), so the near edge is just off the bottom.
	rig.bounds_min = Vector2(-480.0, -480.0)
	rig.bounds_max = Vector2(480.0, 480.0)
	rig.max_zoom = 900.0
	rig.camera.far = 3000.0
	rig.set_zoom_distance(750.0)
	rig.set_pitch_deg(rig.max_pitch_deg)
	await tree.process_frame
	rig.set_zoom_distance(750.0)
	rig.set_pitch_deg(rig.max_pitch_deg)
	await tree.process_frame
	await tree.process_frame
	var corners := [Vector3(-480.0, 0.0, -480.0), Vector3(480.0, 0.0, -480.0),
		Vector3(-480.0, 0.0, 480.0), Vector3(480.0, 0.0, 480.0)]
	var visible_count := 0
	for c: Vector3 in corners:
		if not cam.is_position_behind(c):
			var p := cam.unproject_position(c)
			if p.x >= -2.0 and p.x <= 1282.0 and p.y >= -72.0 and p.y <= 962.0:
				visible_count += 1
	check(visible_count >= 3, "far view shows most of the map (%d of 4 corners on screen)" % visible_count)
	_free(rig)


# --- Pause ------------------------------------------------------------------


func test_battle_runner_pause_freezes_the_clock_only() -> void:
	var runner := BattleRunner.new()
	runner.setup(5, [1, 2], TerrainGround.new())
	runner.running = true

	runner.paused = true
	runner._process(0.5)
	check_eq(runner.battle.step_count, 0, "paused: _process feeds no time to the battle")

	runner.paused = false
	runner.speed_scale = 1.0
	runner._process(0.5)
	check(runner.battle.step_count > 0,
		"resumed: the clock runs again (%d steps)" % runner.battle.step_count)
	runner.free()


func test_battle_scene_pause_and_speed_keys() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	scene.autostart = false
	tree.root.add_child(scene)
	scene.start()
	# The runner stays `running` (frame-time stepping is the feature under
	# test); Space toggles `paused`, which is what freezes the clock.

	# Space pauses through the scene's key path.
	check(scene.handle_key(KEY_SPACE), "Space handled")
	check(scene.runner.paused, "battle paused")
	check(scene.command_screen.pause_overlay.visible, "PAUSED label shows")
	check_eq(scene.command_screen.command_bar.get_speed_text(), "PAUSED (x1.00)", "bar shows PAUSED with the resumed speed")

	# The battle clock is frozen but the screen keeps running.
	var t0: float = scene.runner.battle.time()
	scene.runner._process(1.0)
	scene._process(0.1)
	check_eq(scene.runner.battle.time(), t0, "battle time frozen while paused")

	# Orders given while paused reach the battle and are carried out on resume.
	var uid: int = scene.view.get_squad_ids()[0]
	var u: SimUnit = scene.runner.battle.get_unit(uid)
	var goal := u.position + Vector2(0.0, -80.0)
	scene.sink.move([uid], Vector3(goal.x, 0.0, goal.y))
	check_eq(u.move_order, SimUnit.Move.GOTO, "order recorded while paused")
	scene.runner.step_once()
	check_eq(u.move_order, SimUnit.Move.GOTO, "the paused step did not drop the order")

	# Speed keys with Shift (plain 1/2/3 are squad selection on the command screen).
	check(not scene.handle_key(KEY_2), "plain 2 stays squad selection")
	check(scene.handle_key(KEY_1, true), "Shift+1 handled")
	check_eq(scene.runner.speed_scale, 0.5, "Shift+1 = half speed")
	check_eq(scene.command_screen.command_bar.get_speed_text(), "PAUSED (x0.50)",
		"bar keeps PAUSED while paused, with the half speed it resumes at")
	check(scene.handle_key(KEY_3, true), "Shift+3 handled")
	check_eq(scene.runner.speed_scale, 2.0, "Shift+3 = double speed")

	# Resume: the runner's own clock now runs at the set speed.
	check(scene.handle_key(KEY_SPACE), "Space again resumes")
	check(not scene.runner.paused, "resumed")
	check(not scene.command_screen.pause_overlay.visible, "PAUSED label hidden")
	check_eq(scene.command_screen.command_bar.get_speed_text(), "SPEED x2.00",
		"bar shows the resumed speed")
	# The runner steps from frame time only while `running`; the scene's pause
	# key manages `paused`, so enable frame stepping. One _process call feeds
	# at most MAX_STEPS_PER_FRAME steps (6), each a fixed Battle.DT.
	scene.runner.running = true
	var steps_before: int = scene.runner.battle.step_count
	scene.runner._process(0.2)
	check_eq(scene.runner.battle.step_count - steps_before, 6,
		"0.2 s of frame time at x2 fed six battle steps (the frame cap)")
	check(scene.runner.battle.step_count > 0, "the battle stepped while resumed")

	# F1 toggles the help panel.
	check(scene.handle_key(KEY_F1), "F1 handled")
	check(scene.command_screen.help_panel.visible, "F1 shows the key help")
	scene.handle_key(KEY_F1)
	check(not scene.command_screen.help_panel.visible, "F1 again hides it")

	_free(scene)


func test_speed_scales_the_runner_clock() -> void:
	var runner := BattleRunner.new()
	runner.setup(5, [1, 2], TerrainGround.new())
	runner.running = false
	runner.speed_scale = 2.0
	runner._process(0.1)
	runner.running = true
	runner._process(0.1)
	check_eq(runner.battle.step_count, 6, "x2 speed: 0.1 s of frame time stepped six battle steps")
	runner.free()

	runner = BattleRunner.new()
	runner.setup(5, [1, 2], TerrainGround.new())
	runner.running = true
	runner.speed_scale = 0.5
	runner._process(Battle.DT)
	check_eq(runner.battle.step_count, 0, "x0.5 speed: one DT of frame time is below one battle step")
	runner._process(Battle.DT * 2.0)
	check_eq(runner.battle.step_count, 1, "x0.5 speed: two DT of frame time stepped one battle step")
	runner.free()


## REVIEW-correctness #1: visual timers (weapon effects, falling wreckage,
## walkers) age on the battle's clock, not frame time. A paused battle
## freezes them; x2 runs them at double; the frame cap clamps them so a
## missile can never outrun the simulation.
func test_display_timers_follow_the_battle_clock() -> void:
	var runner := BattleRunner.new()
	var sides: Array[int] = [1, 2]
	runner.setup(5, sides, TerrainGround.new())
	runner.running = true
	var deltas: Array[float] = []
	runner.clock_delta.connect(func(d: float) -> void: deltas.append(d))

	# Paused: no battle time, no display time.
	var before := runner.battle.time()
	runner.paused = true
	runner._process(1.0)
	check_eq(runner.battle.time(), before, "paused: battle frozen")
	check(not deltas.is_empty() and deltas[deltas.size() - 1] == 0.0, "paused: clock_delta 0")
	deltas.clear()

	# x2: 0.2 s of frame time carries at most the 6-step cap of battle time
	# (0.2 s), which is exactly what the display gets.
	runner.paused = false
	runner.speed_scale = 2.0
	runner._process(0.2)
	check(not deltas.is_empty(), "resumed: clock_delta emitted")
	var last: float = deltas[deltas.size() - 1]
	check(last > 0.0 and last <= Battle.DT * 6.0 + 1e-6,
		"x2: display delta %s clamped to the frame cap" % str(last))

	# A long stall cannot push display time past the steps taken.
	deltas.clear()
	runner._process(3.0)
	last = deltas[deltas.size() - 1]
	check(last <= Battle.DT * 6.0 + 1e-6,
		"a 3 s stall fed at most the cap to the display (%s)" % str(last))
	runner.free()

	# The scene wires the deltas into effects, walkers and wreckage. One
	# effect item, then a paused frame: it must not age.
	var scene: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	scene.autostart = false
	(Engine.get_main_loop() as SceneTree).root.add_child(scene)
	scene.start()
	scene.runner.running = true
	scene.runner.paused = true
	var uid: int = scene.view.get_squad_ids()[0]
	var target: int = -1
	for u in scene.runner.battle.units:
		if u.side == 2:
			target = u.id
			break
	var events: Array[Dictionary] = []
	events.append({"type": "weapon_fired", "unit": uid, "target": target, "mount": 0,
		"weapon": String(scene.runner.battle.get_unit(uid).weapons[0].weapon_id),
		"shots": 1, "travel_time": 1.0})
	scene.effects.on_events(events)
	var items_before: int = scene.effects.active_count()
	check(items_before > 0, "an in-flight round was spawned")
	var age_before: float = scene.effects._items[0].age
	# A falling part hangs in the air while paused (take() reparents the
	# stub, so it never needs its own add_child).
	var faller := FallingPart.new()
	scene.wreck_root.add_child(faller)
	var stub := Node3D.new()
	faller.take(stub, Transform3D(Basis.IDENTITY, Vector3(0.0, 30.0, 0.0)),
		scene.runner.ground, Vector3.ZERO, Vector3.ZERO)
	var y_paused := faller.global_position.y
	scene.runner._process(0.5)
	check_eq(scene.effects._items[0].age, age_before, "paused: the effect did not age")
	check_eq(faller.global_position.y, y_paused, "paused: the wreckage does not fall")
	scene.runner.paused = false
	scene.runner._process(0.5)
	check(scene.effects._items[0].age > age_before if scene.effects.active_count() > 0 else true,
		"resumed: the effect aged on the battle clock")
	scene.runner.speed_scale = 2.0
	scene.runner._process(0.5)
	check(faller.global_position.y < y_paused, "x2: the wreckage falls on the battle clock")
	_free(scene)


# --- Pause and speed in a LAN game ------------------------------------------


## The battle scene with a LAN peer attached (no sockets: send_hook takes
## every packet), like tests/net/test_lan_scene.gd.
func _battle_with_lan(lan: LanPeer) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	scene.autostart = false
	scene.lan = lan
	tree.root.add_child(scene)
	scene.add_child(lan)
	scene.start()
	return scene


func test_lan_space_pauses_through_the_session_not_the_runner() -> void:
	var host := LanHost.new()
	host.seed_value = 7
	host.send_hook = func(_m: Dictionary, _peer: int, _unreliable: bool) -> void:
		pass
	var scene := _battle_with_lan(host)
	host.session.joiner_joined(0.0)
	host.session.start(0.0)
	host._sync_runner()

	# Space does exactly what P does: the session pauses, the runner's own
	# pause flag stays untouched (the joiner never runs the battle).
	check(scene.handle_key(KEY_SPACE), "Space handled")
	check_eq(host.session.state, "paused", "the session paused")
	check(not scene.runner.paused, "runner.paused untouched in a LAN game")
	check(not scene.runner.running, "the session stop froze the battle")
	check(host.banner.visible and host.banner.text.contains("PAUSED"), "banner shows the pause")

	# Space again resumes: the session counts down first, then runs.
	scene.handle_key(KEY_SPACE)
	check_eq(host.session.state, "countdown", "Space resumed the session (counting down)")
	host.session.tick(host.now() + 10.0)
	host._sync_runner()
	check_eq(host.session.state, "running", "the countdown ended in a running session")
	check(host.runner.running, "the battle runs again")

	# P still works on the host.
	host.toggle_pause()
	check_eq(host.session.state, "paused", "P still pauses")
	_free(scene)


func test_lan_joiner_space_asks_the_host_and_speed_is_refused() -> void:
	var client := LanClient.new()
	client.seed_value = 7
	client._conn_welcomed = true
	var sent: Array = []
	client.send_hook = func(m: Dictionary, peer: int, _unreliable: bool) -> void:
		sent.append({"msg": m, "peer": peer})
	var scene := _battle_with_lan(client)
	check(scene.runner is ReplicaRunner, "joiner runs no battle of its own")

	# Space sends the same packet P would.
	check(scene.handle_key(KEY_SPACE), "Space handled")
	check_eq(sent.size(), 1, "one packet sent")
	check_eq(sent[0].msg, {"t": "pause"}, "Space asks the host to pause")
	check_eq(sent[0].peer, 1, "asked of the host")
	check(not scene.runner.paused, "the joiner never touches runner.paused")

	# The host's answer shows in the banner.
	client.link.connected(0.0)
	client.handle(1, {"t": "session", "state": "paused", "by": 1, "left": 0.0})
	check(client.banner.visible and client.banner.text.contains("PAUSED"), "banner shows the pause")
	sent.clear()
	scene.handle_key(KEY_SPACE)
	check_eq(sent[0].msg, {"t": "resume"}, "Space again asks to resume")

	# Speed keys are refused: the label says so, the runner's speed is 1.
	check(scene.handle_key(KEY_3, true), "Shift+3 consumed (refused)")
	check_eq(scene.runner.speed_scale, 1.0, "speed unchanged")
	check_eq(scene.command_screen.command_bar.get_speed_text(), "SPEED: LAN",
		"label explains the refusal")
	_free(scene)


## REVIEW-correctness #6: the minimap confirms only orders that land. On a
## paused host session the gate discards the order, and the bar must say it
## was refused, not that it went through.
func test_lan_minimap_order_refused_while_paused() -> void:
	var host := LanHost.new()
	host.seed_value = 7
	host.send_hook = func(_m: Dictionary, _peer: int, _unreliable: bool) -> void:
		pass
	var scene := _battle_with_lan(host)
	host.session.joiner_joined(0.0)
	host.session.start(0.0)
	host._sync_runner()
	var tree := Engine.get_main_loop() as SceneTree
	await tree.process_frame
	var uid: int = scene.view.get_squad_ids()[0]
	scene.command_screen.select_units([uid])
	# Pause: the session gate closes.
	scene.handle_key(KEY_SPACE)
	check_eq(host.session.state, "paused", "session paused")
	var before: Vector2 = host.runner.battle.get_unit(uid).move_point
	await tree.process_frame
	scene._on_minimap_order(Vector2(123.0, -87.0))
	var text: String = scene.command_screen.command_bar.get_last_order_text()
	check(text.contains("REFUSED"), "the bar says the order was refused (%s)" % text)
	check(host.runner.battle.get_unit(uid).move_point == before,
		"the unit kept its old order")
	_free(scene)


## The F1 help rows match the mode: single-player lists Shift+1/2/3 for
## speed; only a LAN game says speed is fixed there.
func test_help_rows_match_the_mode() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var solo: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	solo.autostart = false
	tree.root.add_child(solo)
	solo.start()
	var solo_text := _help_speed_text(solo)
	check(solo_text.contains("Shift+1"), "single-player help lists the speed keys (%s)" % solo_text)
	check(not solo_text.contains("LAN"), "single-player help says nothing about LAN (%s)" % solo_text)
	_free(solo)

	var host := LanHost.new()
	host.seed_value = 7
	host.send_hook = func(_m: Dictionary, _peer: int, _unreliable: bool) -> void:
		pass
	var lan_scene := _battle_with_lan(host)
	var lan_text := _help_speed_text(lan_scene)
	check(lan_text.contains("fixed"), "LAN help says speed is fixed (%s)" % lan_text)
	check(not lan_text.contains("Shift+1"), "LAN help drops the speed keys (%s)" % lan_text)
	_free(lan_scene)


## The help panel's text for the SPEED row.
func _help_speed_text(scene: Node) -> String:
	var panel: HelpPanel = scene.command_screen.help_panel
	for i in panel._key_labels.size():
		if panel._key_labels[i].text == "SPEED":
			return panel._text_labels[i].text
	return ""


func test_lan_host_speed_is_refused() -> void:
	var host := LanHost.new()
	host.seed_value = 7
	host.send_hook = func(_m: Dictionary, _peer: int, _unreliable: bool) -> void:
		pass
	var scene := _battle_with_lan(host)
	host.session.joiner_joined(0.0)
	host.session.start(0.0)
	host._sync_runner()
	check(scene.handle_key(KEY_2, true), "Shift+2 consumed (refused)")
	check_eq(scene.runner.speed_scale, 1.0, "host speed unchanged in a LAN game")
	check_eq(scene.command_screen.command_bar.get_speed_text(), "SPEED: LAN",
		"label explains the refusal")
	_free(scene)


## REVIEW-correctness #2: a paused LAN session freezes every visual timer,
## host and joiner alike. The host's runner.running goes false (its
## clock_delta emits 0); the joiner's replica stops easing on real time.
func test_lan_pause_freezes_display_timers_on_both_sides() -> void:
	# Host.
	var host := LanHost.new()
	host.seed_value = 7
	host.send_hook = func(_m: Dictionary, _peer: int, _unreliable: bool) -> void:
		pass
	var hscene := _battle_with_lan(host)
	host.session.joiner_joined(0.0)
	host.session.start(0.0)
	host._sync_runner()
	var deltas: Array[float] = []
	host.runner.clock_delta.connect(func(d: float) -> void: deltas.append(d))
	# The battle steps once, then the session pauses mid-swing.
	host.runner._process(0.1)
	check_eq(host.session.state, "running", "running before Space")
	hscene.handle_key(KEY_SPACE)
	check_eq(host.session.state, "paused", "session paused")
	var steps := host.runner.battle.step_count
	host.runner._process(1.0)
	hscene._process(0.1)
	check_eq(host.runner.battle.step_count, steps, "host battle frozen")
	check(not deltas.is_empty() and deltas[deltas.size() - 1] == 0.0, "host display clock frozen")

	# Joiner: the replica eases toward the latest state over one state
	# period; while the session is paused it must not advance.
	var client := LanClient.new()
	client.seed_value = 7
	client._conn_welcomed = true
	client.send_hook = func(_m: Dictionary, _peer: int, _unreliable: bool) -> void:
		pass
	var jscene := _battle_with_lan(client)
	check(jscene.runner is ReplicaRunner, "joiner runs a replica")
	client.link.connected(0.0)
	# The host battle with its units a step apart, sent as two state
	# packets: the replica eases from the first toward the second over one
	# state period. The unit is given a move order first; walking starts
	# slow, so it takes many steps before the packets differ.
	var r := BattleRunner.new()
	r.setup(7, [], TerrainGround.new())
	r.running = false
	var u4: SimUnit = r.battle.units[4]
	r.battle.order_move(u4, u4.position + Vector2(0.0, -60.0))
	for i in 60:
		r.step_once()
	var old_msg := NetProtocol.encode_state(r.battle)
	client.handle(1, NetProtocol.unpack(NetProtocol.pack(old_msg)))
	check_eq(jscene.runner.rejected, 0, "first state accepted")
	for i in 6:
		r.step_once()
	var new_msg := NetProtocol.encode_state(r.battle)
	client.handle(1, NetProtocol.unpack(NetProtocol.pack(new_msg)))
	check_eq(jscene.runner.rejected, 0, "second state accepted")
	var prev_pos: PackedFloat64Array = old_msg["units"][4]
	var new_pos: PackedFloat64Array = new_msg["units"][4]
	check(Vector2(new_pos[0], new_pos[1]).distance_to(Vector2(prev_pos[0], prev_pos[1])) > 1.0,
		"the two states differ by more than the ease tolerance")
	# Partway through the ease: moving, but not yet there.
	jscene.runner._process(jscene.runner.state_period * 0.5)
	var mid: Vector2 = jscene.runner.display_xz(jscene.runner.battle.units[4])
	check(mid.distance_to(Vector2(new_pos[0], new_pos[1])) > 0.05,
		"the replica is easing toward the latest state")
	client.handle(1, {"t": "session", "state": "paused", "by": 1, "left": 0.0})
	var frozen: Vector2 = jscene.runner.display_xz(jscene.runner.battle.units[4])
	for i in 10:
		jscene.runner._process(0.05)
	check_eq(jscene.runner.display_xz(jscene.runner.battle.units[4]), frozen,
		"joiner: the replica holds still while the session is paused")
	client.handle(1, {"t": "session", "state": "running", "by": 0, "left": 0.0})
	for i in 10:
		jscene.runner._process(0.05)
	check(jscene.runner.display_xz(jscene.runner.battle.units[4]).distance_to(frozen) > 1e-6,
		"joiner: the replica eases again once running")
	r.free()
	_free(hscene)
	_free(jscene)




## REVIEW-correctness #5: Shift+1/2/3 are speed keys, so they must not also
## toggle squad selection: the selection stays as it was. (Outside a LAN
## game Shift+4 still adds/toggles slot 4 through CommandScreen.)
func test_shift_speed_keys_do_not_change_selection() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	scene.autostart = false
	tree.root.add_child(scene)
	scene.start()
	await tree.process_frame
	var squad: Array = scene.view.get_squad_ids()
	# Select slot 4 through the real input path.
	scene.command_screen.handle_input(_key_event(KEY_4))
	check_eq(scene.command_screen.get_selected_ids(), [squad[3]], "slot 4 selected")
	# Shift+1 sets half speed and leaves slot 4 selected.
	check(scene.handle_key(KEY_1, true), "Shift+1 handled")
	check_eq(scene.runner.speed_scale, 0.5, "half speed")
	check_eq(scene.command_screen.get_selected_ids(), [squad[3]],
		"Shift+1 did not add slot 1 to the selection")
	check(scene.handle_key(KEY_3, true), "Shift+3 handled")
	check_eq(scene.command_screen.get_selected_ids(), [squad[3]],
		"Shift+3 did not touch the selection either")
	# Plain 1 still selects slot 1 through CommandScreen.
	check(not scene.handle_key(KEY_1), "plain 1 left to the screen")
	scene.command_screen.handle_input(_key_event(KEY_1))
	check_eq(scene.command_screen.get_selected_ids(), [squad[0]], "plain 1 selects slot 1")
	_free(scene)


## REVIEW-correctness #10: the minimap's actionable area matches what the
## camera and the order sink can reach: clicks land on the ground the
## minimap shows, not on a clamped point a long way off.
func test_minimap_clicks_reach_where_the_map_shows() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)
	var scene: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	scene.autostart = false
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	await tree.process_frame
	var minimap: Minimap = scene._minimap
	var rig: CameraRig = scene.command_screen.camera_rig

	# A point near the map edge (the review's XZ 495, 0): the camera goes to
	# the clicked point clamped by its own bounds, and the order text reports
	# the world point actually ordered, not the raw map point.
	var edge := Vector2(495.0, 0.0)
	var local := minimap_point_for(minimap, edge)
	minimap._gui_input(_mouse_button(local, MOUSE_BUTTON_LEFT, true))
	var cam_xz := Vector2(rig.position.x, rig.position.z)
	check(absf(cam_xz.x - clampf(edge.x, rig.bounds_min.x, rig.bounds_max.x)) < 1.0,
		"camera went where the bounds allow (%s)" % str(cam_xz))
	var uid: int = scene.view.get_squad_ids()[0]
	scene.command_screen.select_units([uid])
	minimap._gui_input(_mouse_button(local, MOUSE_BUTTON_RIGHT, true))
	var text: String = scene.command_screen.command_bar.get_last_order_text()
	check(text.begins_with("ORDER: MOVE"), "order confirmed (%s)" % text)
	# The ordered point (what the sink clamped) is what the text shows.
	var u: SimUnit = scene.runner.battle.get_unit(uid)
	check(text.contains("%.0f, %.0f" % [u.move_point.x, u.move_point.y]),
		"the bar shows the ordered point %s, not the raw map point (%s)" % [str(u.move_point), str(edge)])
	_free(scene)


# --- Minimap ----------------------------------------------------------------


## UX #11: the wheel over the minimap (inside the command bar) zooms the
## camera like it does over the 3D view: the map takes no wheel of its own.
func test_wheel_over_minimap_zooms_the_camera() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)
	var scene: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	scene.autostart = false
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	# One frame so the HUD lays the minimap out to its real size.
	await tree.process_frame
	var minimap: Minimap = scene._minimap
	var rig: CameraRig = scene.command_screen.camera_rig
	var zoom0 := rig.zoom_distance
	var centre: Vector2 = minimap.get_global_rect().get_center()
	scene.command_screen.handle_input(_mouse_button(centre, MOUSE_BUTTON_WHEEL_UP, true))
	check(rig.zoom_distance < zoom0, "wheel over the minimap zoomed in (%.1f -> %.1f)" % [zoom0, rig.zoom_distance])
	scene.command_screen.handle_input(_mouse_button(centre, MOUSE_BUTTON_WHEEL_DOWN, true))
	check(rig.zoom_distance > zoom0 * 0.99, "wheel back out (%.1f)" % rig.zoom_distance)
	_free(scene)


func test_minimap_left_click_moves_camera_right_click_orders() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	scene.autostart = false
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	# One frame so the HUD lays the minimap out to its real size.
	await tree.process_frame

	var minimap: Minimap = scene._minimap

	# Map square maths: the middle of the map.
	var centre_local := minimap._map_rect().get_center()
	var world_centre = minimap.map_point_to_world(centre_local)
	check(world_centre != null and world_centre.length() < 10.0,
		"minimap centre maps near the world origin, got %s" % str(world_centre))

	# Left-click: camera focus jumps there.
	var target := Vector2(120.0, -80.0)
	var local := minimap_point_for(minimap, target)
	minimap._gui_input(_mouse_button(local, MOUSE_BUTTON_LEFT, true))
	var rig: CameraRig = scene.command_screen.camera_rig
	check(Vector2(rig.position.x, rig.position.z).distance_to(target) < 2.0,
		"left-click moved the camera focus to %s, got %s" % [str(target), str(Vector2(rig.position.x, rig.position.z))])

	# Right-click: move order for the selected units.
	var uid: int = scene.view.get_squad_ids()[0]
	scene.command_screen.select_units([uid])
	minimap._gui_input(_mouse_button(local, MOUSE_BUTTON_RIGHT, true))
	var u: SimUnit = scene.runner.battle.get_unit(uid)
	check(u.move_order == SimUnit.Move.GOTO and u.move_point.distance_to(target) < 2.0,
		"right-click ordered unit %d to %s (move_point %s)" % [uid, str(target), str(u.move_point)])

	# Points off the map square do nothing.
	var before_focus := Vector2(rig.position.x, rig.position.z)
	minimap._gui_input(_mouse_button(Vector2(-50.0, -50.0), MOUSE_BUTTON_LEFT, true))
	check(Vector2(rig.position.x, rig.position.z).distance_to(before_focus) < 0.001,
		"click off the map square is ignored")

	_free(scene)


## Minimap-local point for a world XZ, using the minimap's own mapping.
func minimap_point_for(minimap: Minimap, world: Vector2) -> Vector2:
	var r: Rect2 = minimap._map_rect()
	var t := (world + Vector2.ONE * Minimap.HALF_EXTENT) / (2.0 * Minimap.HALF_EXTENT)
	return r.position + t * r.size


# --- Focus (double-click a unit card) ----------------------------------------


func test_double_click_unit_card_focuses_camera_on_unit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)
	var demo := (load(DEMO_SCENE) as PackedScene).instantiate()
	tree.root.add_child(demo)
	await tree.process_frame

	var screen: CommandScreen = demo.command_screen
	var view: FakeUnitView = demo.fake_view

	# A controllable clock so the double-click window is deterministic.
	var clock := [0.0]
	var card_focused: Array = []
	for card: UnitCard in screen.command_bar.cards:
		card.set_now_provider(func() -> float: return clock[0])
		card.card_focused.connect(func(uid) -> void: card_focused.append(uid))

	var uid = view.get_squad_ids()[1]
	var card: UnitCard = screen.command_bar.get_card_for_unit(uid)
	var unit_pos: Vector3 = view.get_unit_position(uid)

	# Single click selects but does not focus.
	screen.camera_rig.set_focus(Vector2(60.0, 60.0))
	card._gui_input(_mouse_button(Vector2(30.0, 20.0), MOUSE_BUTTON_LEFT, true))
	check_eq(screen.get_selected_ids(), [uid], "single click selects")
	check_eq(card_focused.size(), 0, "single click does not focus")
	check(Vector2(screen.camera_rig.position.x, screen.camera_rig.position.z).distance_to(Vector2(unit_pos.x, unit_pos.z)) > 5.0,
		"single click did not move the camera")

	# Second click within the window emits the focus signal and, through the
	# screen's own handler, centres the camera on the unit.
	clock[0] += 0.1
	card._gui_input(_mouse_button(Vector2(31.0, 20.0), MOUSE_BUTTON_LEFT, true))
	check_eq(card_focused, [uid], "double-click emitted the focus signal")
	check(absf(screen.camera_rig.position.x - unit_pos.x) < 1.0
			and absf(screen.camera_rig.position.z - unit_pos.z) < 1.0,
		"double-click centred the camera on the unit")

	# A click well outside the window does not focus again.
	clock[0] += 2.0
	screen.camera_rig.set_focus(Vector2(60.0, 60.0))
	card_focused.clear()
	card._gui_input(_mouse_button(Vector2(30.0, 20.0), MOUSE_BUTTON_LEFT, true))
	check_eq(card_focused.size(), 0, "a slow second click is not a double-click")

	_free(demo)
