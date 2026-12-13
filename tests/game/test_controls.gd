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
	check_eq(scene.command_screen.command_bar.get_speed_text(), "PAUSED", "bar shows PAUSED")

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
	check_eq(u.order, SimUnit.Order.MOVE, "order recorded while paused")
	scene.runner.step_once()
	check_eq(u.order, SimUnit.Order.MOVE, "the paused step did not drop the order")

	# Speed keys with Shift (plain 1/2/3 are squad selection on the command screen).
	check(not scene.handle_key(KEY_2), "plain 2 stays squad selection")
	check(scene.handle_key(KEY_1, true), "Shift+1 handled")
	check_eq(scene.runner.speed_scale, 0.5, "Shift+1 = half speed")
	check_eq(scene.command_screen.command_bar.get_speed_text(), "PAUSED",
		"bar keeps PAUSED while paused, even at half speed")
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


# --- Minimap ----------------------------------------------------------------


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
	check(u.order == SimUnit.Order.MOVE and u.order_point.distance_to(target) < 2.0,
		"right-click ordered unit %d to %s (order_point %s)" % [uid, str(target), str(u.order_point)])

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
