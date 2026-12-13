extends TestCase
## Automated tests for the command screen UI:
## selection (box, click, keys 1-4), orders (move, attack, stop),
## damaged squad card & paper-doll reflection, camera rig limits, and 720p/1080p layout.

const DEMO_SCENE := "res://scenes/command_demo.tscn"


func _make_screen_harness() -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)

	var view := FakeUnitView.create_demo_roster()
	var sink := FakeCommandSink.new()
	var screen := CommandScreen.new()
	tree.root.add_child(screen)
	screen.setup(view, sink)
	screen.camera_rig.set_focus(Vector2(0.0, 11.0))
	screen.camera_rig.set_zoom_distance(68.0)
	screen.camera_rig.set_pitch_deg(46.0)
	return {
		"tree": tree,
		"screen": screen,
		"view": view,
		"sink": sink,
	}


func _teardown_node(node: Node) -> void:
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()


static func _mouse_button(pos: Vector2, button: MouseButton, pressed: bool, shift: bool = false) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.position = pos
	ev.global_position = pos
	ev.button_index = button
	ev.pressed = pressed
	ev.shift_pressed = shift
	return ev


static func _mouse_motion(pos: Vector2, relative: Vector2 = Vector2.ZERO) -> InputEventMouseMotion:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.global_position = pos
	ev.relative = relative
	return ev


static func _key_event(code: Key, pressed: bool = true) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	return ev


func test_box_selection_picks_right_units() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var view: FakeUnitView = h["view"]
	var cam := screen.camera_rig.camera

	var p1 := cam.unproject_position(view.get_unit_position(1))
	var p2 := cam.unproject_position(view.get_unit_position(2))
	var p5 := cam.unproject_position(view.get_unit_position(5))

	# Build a drag rectangle enclosing squad units 1 and 2 AND enemy unit 5,
	# while excluding squad units 3 and 4 on the right side of the field.
	var min_x := minf(minf(p1.x, p2.x), p5.x) - 18.0
	var max_x := maxf(p1.x, p2.x) + 18.0
	var min_y := minf(minf(p1.y, p2.y), p5.y) - 24.0
	var max_y := maxf(maxf(p1.y, p2.y), p5.y) + 18.0

	var start := Vector2(min_x, min_y)
	var finish := Vector2(max_x, max_y)

	screen.handle_input(_mouse_button(start, MOUSE_BUTTON_LEFT, true))
	screen.handle_input(_mouse_motion(finish, finish - start))
	check(screen.selection_overlay.active, "drag box overlay should activate while dragging")
	screen.handle_input(_mouse_button(finish, MOUSE_BUTTON_LEFT, false))
	check(not screen.selection_overlay.active, "drag box overlay should hide on release")

	check_eq(screen.get_selected_ids(), [1, 2], "box selection should pick squad units 1 and 2 only (excluding enemies and out-of-box squad)")
	check(screen.is_ring_visible(1), "unit 1 selection ring should be visible")
	check(screen.is_ring_visible(2), "unit 2 selection ring should be visible")
	check(not screen.is_ring_visible(3), "unit 3 selection ring should be hidden")
	check(not screen.is_ring_visible(4), "unit 4 selection ring should be hidden")

	_teardown_node(screen)


func test_left_click_unit_and_empty_ground() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var view: FakeUnitView = h["view"]
	var cam := screen.camera_rig.camera

	var u3_screen := cam.unproject_position(view.get_unit_position(3) + Vector3(0.0, 5.0, 0.0))
	screen.handle_input(_mouse_button(u3_screen, MOUSE_BUTTON_LEFT, true))
	screen.handle_input(_mouse_button(u3_screen, MOUSE_BUTTON_LEFT, false))
	check_eq(screen.get_selected_ids(), [3], "left-click on unit 3 should select unit 3")
	check(screen.is_ring_visible(3), "unit 3 ground ring should be visible")

	# Shift-click unit 1 adds it in squad order.
	var u1_screen := cam.unproject_position(view.get_unit_position(1) + Vector3(0.0, 3.0, 0.0))
	screen.handle_input(_mouse_button(u1_screen, MOUSE_BUTTON_LEFT, true, true))
	screen.handle_input(_mouse_button(u1_screen, MOUSE_BUTTON_LEFT, false, true))
	check_eq(screen.get_selected_ids(), [1, 3], "shift-click should add unit 1 alongside unit 3")

	# Left-click empty ground clears selection.
	var empty_ground_screen := cam.unproject_position(Vector3(0.0, 0.0, 2.0))
	screen.handle_input(_mouse_button(empty_ground_screen, MOUSE_BUTTON_LEFT, true))
	screen.handle_input(_mouse_button(empty_ground_screen, MOUSE_BUTTON_LEFT, false))
	check_eq(screen.get_selected_ids(), [], "left-click on empty ground should clear selection")
	check(not screen.is_ring_visible(1) and not screen.is_ring_visible(3), "ground rings hide when deselected")

	_teardown_node(screen)


func test_number_keys_select_squad_members() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]

	var keys: Array[Key] = [KEY_1, KEY_2, KEY_3, KEY_4]
	for i in keys.size():
		var expected_id := i + 1
		screen.handle_input(_key_event(keys[i], true))
		screen.handle_input(_key_event(keys[i], false))
		check_eq(screen.get_selected_ids(), [expected_id], "number key %d should select squad slot %d" % [expected_id, expected_id])
		check(screen.is_ring_visible(expected_id), "ring for squad member %d should be visible" % expected_id)
		var card := screen.command_bar.get_card_for_unit(expected_id)
		check(card != null and card.is_selected, "command bar card %d should highlight when selected" % expected_id)

	_teardown_node(screen)


func test_right_click_ground_calls_move() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var sink: FakeCommandSink = h["sink"]
	var cam := screen.camera_rig.camera

	screen.select_units([1, 4])
	var target_world := Vector3(2.0, 0.0, 4.0)
	var target_screen := cam.unproject_position(target_world)

	screen.handle_input(_mouse_button(target_screen, MOUSE_BUTTON_RIGHT, true))
	screen.handle_input(_mouse_button(target_screen, MOUSE_BUTTON_RIGHT, false))

	check_eq(sink.orders.size(), 1, "one move order should be emitted")
	if sink.orders.size() == 1:
		var order := sink.last_order()
		check_eq(order["type"], "move", "order type should be move")
		check_eq(order["unit_ids"], [1, 4], "move order should carry selected unit ids")
		var pt: Vector3 = order["point"]
		check(pt.distance_to(target_world) < 0.25, "move point %s should match clicked ground point %s" % [str(pt), str(target_world)])

	var markers := screen.get_active_order_markers()
	check_eq(markers.size(), 1, "a brief move order marker should spawn where the order landed")
	screen._process(CommandScreen.ORDER_MARKER_DURATION + 0.1)
	check_eq(screen.get_active_order_markers().size(), 0, "order marker should expire after its brief duration")

	_teardown_node(screen)


func test_right_click_enemy_calls_attack() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var view: FakeUnitView = h["view"]
	var sink: FakeCommandSink = h["sink"]
	var cam := screen.camera_rig.camera

	screen.select_units([2, 3])
	var enemy_id := 5
	var enemy_center := view.get_unit_position(enemy_id) + Vector3(0.0, 4.0, 0.0)
	var enemy_screen := cam.unproject_position(enemy_center)

	screen.handle_input(_mouse_button(enemy_screen, MOUSE_BUTTON_RIGHT, true))
	screen.handle_input(_mouse_button(enemy_screen, MOUSE_BUTTON_RIGHT, false))

	check_eq(sink.orders.size(), 1, "one attack order should be emitted")
	if sink.orders.size() == 1:
		var order := sink.last_order()
		check_eq(order["type"], "attack", "order type should be attack")
		check_eq(order["unit_ids"], [2, 3], "attack order should carry selected unit ids")
		check_eq(order["target_id"], enemy_id, "attack order should target clicked enemy id")

	check_eq(screen.get_active_order_markers().size(), 1, "attack order marker should spawn on enemy position")

	_teardown_node(screen)


func test_stop_key_and_button_call_stop() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var sink: FakeCommandSink = h["sink"]

	screen.select_units([1, 2, 3])
	screen.handle_input(_key_event(KEY_S, true))
	screen.handle_input(_key_event(KEY_S, false))

	check_eq(sink.orders.size(), 1, "pressing S should emit stop order")
	if sink.orders.size() == 1:
		check_eq(sink.last_order()["type"], "stop", "order type should be stop")
		check_eq(sink.last_order()["unit_ids"], [1, 2, 3], "stop order should carry selected unit ids")

	screen.command_bar.stop_button.pressed.emit()
	check_eq(sink.orders.size(), 2, "clicking HALT [S] button should also emit stop order")

	_teardown_node(screen)


func test_card_reflects_destroyed_arm() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var view: FakeUnitView = h["view"]

	# Demo squad unit 3 (Gravel Wall) starts with arm_right destroyed, leg_left armour gone, 70% heat.
	var card3 := screen.command_bar.get_card_for_unit(3)
	check(card3 != null, "squad member 3 card should exist")
	if card3 != null:
		check_eq(card3.get_unit_name_text(), "Gravel Wall", "card 3 name")
		check_eq(card3.get_unit_class_text(), "HEAVY", "card 3 class")
		check_eq(
			card3.get_location_condition("arm_right"),
			UnitView.LocationCondition.DESTROYED,
			"card 3 paper-doll should show arm_right destroyed"
		)
		check_eq(
			card3.get_location_condition("leg_left"),
			UnitView.LocationCondition.ARMOUR_GONE,
			"card 3 paper-doll should show leg_left armour gone"
		)
		check_eq(
			card3.get_location_condition("arm_left"),
			UnitView.LocationCondition.ARMOUR_INTACT,
			"card 3 paper-doll should show arm_left armour intact"
		)
		check(
			card3.paper_doll.get_location_color("arm_right") != card3.paper_doll.get_location_color("arm_left"),
			"destroyed arm colour must differ from intact arm colour"
		)
		check(absf(card3.get_heat_fraction() - 0.70) < 0.001, "card 3 heat bar should be at 70%")
		var weapons := card3.get_weapon_states()
		check(weapons.size() >= 1, "card 3 should list weapons")
		if weapons.size() >= 1:
			check_eq(weapons[0]["status"], UnitView.WeaponStatus.DESTROYED, "right-arm weapon should show destroyed")
			check_eq(weapons[0]["status_text"], "Destroyed", "destroyed weapon label text")

	# Also mutate an intact unit's arm to DESTROYED dynamically and verify its card updates.
	var card2 := screen.command_bar.get_card_for_unit(2)
	check_eq(card2.get_location_condition("arm_right"), UnitView.LocationCondition.ARMOUR_INTACT, "card 2 arm_right initially intact")
	view.set_location_condition(2, "arm_right", UnitView.LocationCondition.DESTROYED)
	screen.refresh_ui()
	check_eq(card2.get_location_condition("arm_right"), UnitView.LocationCondition.DESTROYED, "card 2 reflects newly destroyed arm_right")
	check_eq(card2.get_weapon_states()[0]["status"], UnitView.WeaponStatus.DESTROYED, "card 2 right-arm weapon updates to destroyed")

	_teardown_node(screen)


func test_camera_rig_pan_rotate_zoom_limits() -> void:
	var rig := CameraRig.new()
	var start_pos := rig.position

	# WASD pan forward (-Z when yaw == 0).
	rig.handle_input(_key_event(KEY_W, true))
	rig.step(0.5, Vector2(1280, 720))
	rig.handle_input(_key_event(KEY_W, false))
	check(rig.position.z < start_pos.z, "W key should pan camera forward (-Z)")

	# Edge scroll pan right (+X when yaw == 0).
	var before_edge_x := rig.position.x
	rig.handle_input(_mouse_motion(Vector2(1275.0, 360.0)))
	rig.step(0.5, Vector2(1280, 720))
	check(rig.position.x > before_edge_x, "cursor at right screen edge should edge-scroll right")

	# Bounds clamp.
	rig.set_focus(Vector2(9999.0, -9999.0))
	check_eq(rig.position.x, rig.bounds_max.x, "focus X clamped to bounds_max")
	check_eq(rig.position.z, rig.bounds_min.y, "focus Z clamped to bounds_min")

	# Q/E and middle-drag rotation.
	var yaw0 := rig.rotation.y
	rig.handle_input(_key_event(KEY_Q, true))
	rig.step(0.25)
	rig.handle_input(_key_event(KEY_Q, false))
	check(rig.rotation.y != yaw0, "Q key should rotate camera yaw")

	var yaw1 := rig.rotation.y
	rig.handle_input(_mouse_button(Vector2(400, 300), MOUSE_BUTTON_MIDDLE, true))
	rig.handle_input(_mouse_motion(Vector2(460, 300), Vector2(60, 0)))
	rig.handle_input(_mouse_button(Vector2(460, 300), MOUSE_BUTTON_MIDDLE, false))
	check(rig.rotation.y != yaw1, "middle-drag should rotate camera yaw")

	# Wheel zoom clamping at min and max limits.
	for i in 40:
		rig.handle_input(_mouse_button(Vector2(400, 300), MOUSE_BUTTON_WHEEL_UP, true))
	check_eq(rig.zoom_distance, rig.min_zoom, "wheel zoom-in clamps at min_zoom")

	for i in 60:
		rig.handle_input(_mouse_button(Vector2(400, 300), MOUSE_BUTTON_WHEEL_DOWN, true))
	check_eq(rig.zoom_distance, rig.max_zoom, "wheel zoom-out clamps at max_zoom")

	rig.free()


func test_demo_scene_loads_and_fits_720p_and_1080p() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := load(DEMO_SCENE) as PackedScene
	check(packed != null, "scenes/command_demo.tscn should load")
	if packed == null:
		return

	for res in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		tree.root.size = res
		var demo := packed.instantiate()
		tree.root.add_child(demo)
		await tree.process_frame
		await tree.process_frame

		var bar: CommandBar = demo.command_screen.command_bar
		check_eq(bar.cards.size(), 4, "command bar has 4 squad cards at %s" % str(res))
		check_eq(bar.map_label.text, "map", "minimap placeholder is labelled 'map'")

		var panels: Array[Control] = []
		for c in bar.cards:
			panels.append(c)
		panels.append(bar.map_panel)

		for i in panels.size():
			var r := panels[i].get_global_rect()
			check(r.size.x > 100.0 and r.size.y > 120.0, "panel %d has readable size %s at %s" % [i, str(r.size), str(res)])
			check(r.position.x >= 0.0 and r.end.x <= float(res.x) + 1.0, "panel %d fits horizontally inside %s" % [i, str(res)])
			if i > 0:
				var prev := panels[i - 1].get_global_rect()
				check(r.position.x >= prev.end.x - 0.5, "panel %d does not overlap panel %d at %s" % [i, i - 1, str(res)])

		_teardown_node(demo)
