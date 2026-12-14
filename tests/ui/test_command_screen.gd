extends TestCase
## Automated tests for the command screen UI:
## covers core brief requirements, all 9 correctness review regression cases,
## and UX invariants (>=12px scaled fonts, overheat signals, distinct markers, bottom-bar scroll exclusion).

const DEMO_SCENE := "res://scenes/command_demo.tscn"


class ElevatedGround extends RefCounted:
	var base_height := 10.0
	var slope_x := 0.0
	var slope_z := 0.0

	func _init(h: float = 10.0, sx: float = 0.0, sz: float = 0.0) -> void:
		base_height = h
		slope_x = sx
		slope_z = sz

	func height_at(x: float, z: float) -> float:
		return base_height + slope_x * x + slope_z * z


func _make_screen_harness() -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)

	var view := FakeUnitView.create_demo_roster()
	var sink := FakeCommandSink.new()
	var screen := CommandScreen.new()
	tree.root.add_child(screen)
	screen.setup(view, sink)
	screen.camera_rig.set_focus(Vector2(0.0, 9.0))
	screen.camera_rig.set_zoom_distance(76.0)
	screen.camera_rig.set_pitch_deg(47.0)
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


static func _mouse_motion(pos: Vector2, relative: Vector2 = Vector2.ZERO, shift: bool = false) -> InputEventMouseMotion:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.global_position = pos
	ev.relative = relative
	ev.shift_pressed = shift
	return ev


static func _key_event(code: Key, pressed: bool = true, shift: bool = false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	ev.shift_pressed = shift
	return ev


func test_box_selection_picks_right_units() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var view: FakeUnitView = h["view"]
	var cam := screen.camera_rig.camera

	var p1 := cam.unproject_position(view.get_unit_position(1))
	var p2 := cam.unproject_position(view.get_unit_position(2))
	var p5 := cam.unproject_position(view.get_unit_position(5))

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

	check_eq(screen.get_selected_ids(), [1, 2], "box selection should pick squad units 1 and 2 only")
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

	var u1_screen := cam.unproject_position(view.get_unit_position(1) + Vector3(0.0, 3.0, 0.0))
	screen.handle_input(_mouse_button(u1_screen, MOUSE_BUTTON_LEFT, true, true))
	screen.handle_input(_mouse_button(u1_screen, MOUSE_BUTTON_LEFT, false, true))
	check_eq(screen.get_selected_ids(), [1, 3], "shift-click should add unit 1 alongside unit 3")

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


func test_card_reflects_destroyed_arm() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var view: FakeUnitView = h["view"]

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

	rig.handle_input(_key_event(KEY_W, true))
	rig.step(0.5, Vector2(1280, 720))
	rig.handle_input(_key_event(KEY_W, false))
	check(rig.position.z < start_pos.z, "W key should pan camera forward (-Z)")

	var before_edge_x := rig.position.x
	rig.handle_input(_mouse_motion(Vector2(1275.0, 360.0)))
	rig.step(0.5, Vector2(1280, 720))
	check(rig.position.x > before_edge_x, "cursor at right screen edge should edge-scroll right")

	rig.set_focus(Vector2(9999.0, -9999.0))
	check_eq(rig.position.x, rig.bounds_max.x, "focus X clamped to bounds_max")
	check_eq(rig.position.z, rig.bounds_min.y, "focus Z clamped to bounds_min")

	var yaw0 := rig.rotation.y
	rig.handle_input(_key_event(KEY_Q, true))
	rig.step(0.25)
	rig.handle_input(_key_event(KEY_Q, false))
	check(rig.rotation.y != yaw0, "Q key should rotate camera yaw")

	var yaw1 := rig.rotation.y
	var pitch1 := rig.pitch_deg
	rig.handle_input(_mouse_button(Vector2(400, 300), MOUSE_BUTTON_MIDDLE, true))
	rig.handle_input(_mouse_motion(Vector2(460, 330), Vector2(60, 30), false))
	rig.handle_input(_mouse_button(Vector2(460, 330), MOUSE_BUTTON_MIDDLE, false))
	check(rig.rotation.y != yaw1, "middle-drag should rotate camera yaw")
	check_eq(rig.pitch_deg, pitch1, "unmodified middle-drag keeps pitch steady")

	for i in 40:
		rig.handle_input(_mouse_button(Vector2(400, 300), MOUSE_BUTTON_WHEEL_UP, true))
	check_eq(rig.zoom_distance, rig.min_zoom, "wheel zoom-in clamps at min_zoom")

	# Zoom out from min_zoom with no reset in between: the full reach from
	# the closest to the farthest zoom the player can take.
	for i in 60:
		rig.handle_input(_mouse_button(Vector2(400, 300), MOUSE_BUTTON_WHEEL_DOWN, true))
	check_eq(rig.zoom_distance, rig.max_zoom, "wheel zoom-out clamps at max_zoom")

	rig.free()


# --- Regression tests for REVIEW.md Findings #1 through #9 ---

## REVIEW.md Finding #1 (P2): non-flat ground move order projection and surface marker height.
func test_elevated_ground_move_projects_onto_surface() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var sink: FakeCommandSink = h["sink"]
	var cam := screen.camera_rig.camera

	var plateau := ElevatedGround.new(10.0, 0.0, 0.0)
	screen.set_ground_provider(plateau)
	screen.select_units([1])

	var center_screen := Vector2(640.0, 360.0)
	var expected_on_plateau: Vector3 = Plane(Vector3.UP, 10.0).intersects_ray(
		cam.project_ray_origin(center_screen),
		cam.project_ray_normal(center_screen)
	)

	screen.handle_input(_mouse_button(center_screen, MOUSE_BUTTON_RIGHT, true))
	screen.handle_input(_mouse_button(center_screen, MOUSE_BUTTON_RIGHT, false))

	check_eq(sink.orders.size(), 1, "elevated ground right-click emits move")
	if sink.orders.size() == 1:
		var pt: Vector3 = sink.last_order()["point"]
		check(pt.distance_to(expected_on_plateau) < 0.05, "move point %s lands on 10m surface %s (not ~9.3m past on y=0)" % [str(pt), str(expected_on_plateau)])
		check(absf(pt.y - 10.0) < 0.01, "move point y matches 10m ground elevation")

	var markers := screen.get_active_order_markers()
	check_eq(markers.size(), 1, "move marker spawned on elevated ground")
	if markers.size() == 1:
		var marker_node: Node3D = markers[0]["node"]
		check(marker_node.position.y >= 10.0, "move marker draws above 10m surface, not buried at y=0")

	# Sloped terrain via UnitView ground height hook also resolves accurately.
	screen.set_ground_provider(null)
	var sloped := ElevatedGround.new(6.0, 0.12, -0.08)
	var view: FakeUnitView = h["view"]
	view.set_ground_provider(sloped)
	var probe_world := Vector3(12.0, sloped.height_at(12.0, 3.0), 3.0)
	var probe_screen := cam.unproject_position(probe_world)
	var hit: Vector3 = screen.project_screen_to_ground(probe_screen)
	check(hit.distance_to(probe_world) < 0.05, "sloped terrain raycast hits %s, got %s" % [str(probe_world), str(hit)])

	_teardown_node(screen)


## REVIEW.md Finding #2 (P2) & UX Edge Scroll Rule: moving from right edge onto CommandBar
## must not leave camera stuck panning right, and hovering over the bottom bar must not edge-scroll.
func test_edge_scroll_updates_across_command_bar_and_suppresses_over_bar() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)
	var demo := (load(DEMO_SCENE) as PackedScene).instantiate()
	tree.root.add_child(demo)
	await tree.process_frame

	var rig: CameraRig = demo.command_screen.camera_rig
	var start_x := rig.position.x

	# Push real viewport input at right edge (above the bar): should pan right.
	tree.root.push_input(_mouse_motion(Vector2(1275.0, 350.0)))
	demo.command_screen._process(0.1)
	rig.step(0.25, Vector2(1280.0, 720.0))
	var after_right_edge_x := rig.position.x
	check(after_right_edge_x > start_x, "right screen edge above bar should pan right")

	# Move cursor onto a squad card on the bottom command bar (MOUSE_FILTER_STOP).
	tree.root.push_input(_mouse_motion(Vector2(620.0, 650.0)))
	demo.command_screen._process(0.1)
	rig.step(0.25, Vector2(1280.0, 720.0))
	check(absf(rig.position.x - after_right_edge_x) < 1e-4, "moving onto command bar card must stop right edge pan immediately")

	# Move cursor to bottom/right edge while still over the bottom bar: must NOT trigger edge scroll.
	var before_bar_bottom := rig.position
	tree.root.push_input(_mouse_motion(Vector2(620.0, 713.0)))
	demo.command_screen._process(0.1)
	rig.step(0.25, Vector2(1280.0, 720.0))
	tree.root.push_input(_mouse_motion(Vector2(1275.0, 690.0)))
	demo.command_screen._process(0.1)
	rig.step(0.25, Vector2(1280.0, 720.0))
	check(rig.position.distance_to(before_bar_bottom) < 1e-4, "edge scroll must not trigger while pointer is over the bottom bar")

	_teardown_node(demo)


## REVIEW.md Finding #3 (P2) & UX Overheat Rule: loaded intact weapons on a heat-locked unit
## report HEAT_LOCKED (not Ready/Reloading/Destroyed), card displays explicit overheat signal,
## and intact mounts on a head-killed unit report DISABLED ("Offline").
func test_heat_locked_and_disabled_weapons_report_distinct_states() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var view: FakeUnitView = h["view"]

	# Simulate unit 4 cooling from overheat (72% heat, still heat-locked until < 60%):
	# mounts 0 and 1 have finished reloading while mount 2 is still reloading.
	view.set_heat_fraction(4, 0.72, true)
	screen.refresh_ui()

	var card4 := screen.command_bar.get_card_for_unit(4)
	check(card4.is_overheat_alert_visible(), "overheated card must display explicit ! OVERHEAT badge beyond bar colour")
	var w4 := card4.get_weapon_states()
	check_eq(w4[0]["status"], UnitView.WeaponStatus.HEAT_LOCKED, "loaded weapon during heat lock must be HEAT_LOCKED, not READY")
	check_eq(w4[0]["status_text"], "Heat Lock", "heat-locked weapon status text")
	check_eq(w4[2]["status"], UnitView.WeaponStatus.RELOADING, "still-reloading weapon remains RELOADING during heat lock")

	check_eq(
		UnitView.weapon_status_from_state(false, false, 0.0, true),
		UnitView.WeaponStatus.HEAT_LOCKED,
		"helper maps loaded mount on overheated unit to HEAT_LOCKED"
	)
	check_eq(
		UnitView.weapon_status_from_state(false, true, 0.0, false),
		UnitView.WeaponStatus.DISABLED,
		"helper maps intact mount on killed unit to DISABLED"
	)

	# Head-kill unit 1: its intact right-arm weapon becomes Offline (DISABLED), not Destroyed or Ready.
	view.set_location_condition(1, "head", UnitView.LocationCondition.DESTROYED)
	screen.refresh_ui()
	var card1 := screen.command_bar.get_card_for_unit(1)
	check_eq(card1.get_weapon_states()[0]["status"], UnitView.WeaponStatus.DISABLED, "intact arm mount on head-destroyed unit reports DISABLED")
	check_eq(card1.get_weapon_states()[0]["status_text"], "Offline", "disabled intact mount label reads Offline")

	_teardown_node(screen)


## REVIEW.md Finding #4 (P2) & UX Key Scheme: S strictly pans backward without halting orders;
## X halts selected units without panning the camera.
func test_s_pans_without_halting_and_x_halts_without_panning() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var sink: FakeCommandSink = h["sink"]
	var rig := screen.camera_rig

	screen.select_units([1, 2])
	sink.move([1, 2], Vector3(0.0, 0.0, -5.0))
	check_eq(sink.orders.size(), 1, "initial move order recorded")

	var z_before_s := rig.position.z
	screen.handle_input(_key_event(KEY_S, true))
	rig.step(0.3, Vector2(1280, 720))
	screen.handle_input(_key_event(KEY_S, false))

	check_eq(sink.orders.size(), 1, "pressing S must NOT emit a stop order or cancel squad orders")
	check(rig.position.z > z_before_s, "holding S pans the camera backward (+Z)")

	var pos_before_x := rig.position
	screen.handle_input(_key_event(KEY_X, true))
	rig.step(0.3, Vector2(1280, 720))
	screen.handle_input(_key_event(KEY_X, false))

	check_eq(sink.orders.size(), 2, "pressing X emits a stop order")
	check_eq(sink.last_order()["type"], "stop", "X order type is stop")
	check_eq(sink.last_order()["unit_ids"], [1, 2], "X halts selected units")
	check(rig.position.distance_to(pos_before_x) < 1e-5, "pressing X must NOT move the camera")

	screen.command_bar.stop_button.pressed.emit()
	check_eq(sink.orders.size(), 3, "clicking HALT [X] button also emits stop order")

	_teardown_node(screen)


## REVIEW.md Finding #5 (P2): clicking visible bare ground beside Crosswind Jack at (523, 182)
## in 1280x720 must send a ground move order, not a false enemy attack order.
func test_bare_ground_beside_enemy_moves_instead_of_attacking() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)
	var demo := (load(DEMO_SCENE) as PackedScene).instantiate()
	tree.root.add_child(demo)
	await tree.process_frame

	var screen: CommandScreen = demo.command_screen
	var sink: FakeCommandSink = demo.fake_sink
	sink.clear()

	# Exact reproduction coordinate from REVIEW.md Finding #5: (523, 182) is bare ground beside Crosswind Jack.
	var bare_ground_pt := Vector2(523.0, 182.0)
	screen.handle_input(_mouse_button(bare_ground_pt, MOUSE_BUTTON_RIGHT, true))
	screen.handle_input(_mouse_button(bare_ground_pt, MOUSE_BUTTON_RIGHT, false))

	check_eq(sink.orders.size(), 1, "right-clicking bare ground beside enemy emits one order")
	if sink.orders.size() == 1:
		check_eq(sink.last_order()["type"], "move", "clicking bare ground at (523, 182) beside Crosswind Jack must move, not attack")

	# Clicking directly on Crosswind Jack's pillar still emits attack.
	var jack_body_screen := screen.camera_rig.camera.unproject_position(
		demo.fake_view.get_unit_position(5) + Vector3(0.0, 4.5, 0.0)
	)
	screen.handle_input(_mouse_button(jack_body_screen, MOUSE_BUTTON_RIGHT, true))
	screen.handle_input(_mouse_button(jack_body_screen, MOUSE_BUTTON_RIGHT, false))
	check_eq(sink.last_order()["type"], "attack", "clicking directly on Crosswind Jack's mesh emits attack")
	check_eq(sink.last_order()["target_id"], 5, "attack targets Crosswind Jack")

	_teardown_node(demo)


## REVIEW.md Finding #6 (P3): stop replaces the order and brakes moving units over subsequent steps.
func test_fake_stop_brakes_gradually_instead_of_instant_freeze() -> void:
	var view := FakeUnitView.create_demo_roster()
	var sink := FakeCommandSink.new(view, true)

	sink.move([1], Vector3(-27.0, 0.0, -30.0))
	for _i in 30:
		view.step_demo(1.0 / 30.0)
	var speed_before_stop := view.get_unit_speed(1)
	var pos_at_stop := view.get_unit_position(1)
	check(speed_before_stop > 5.0, "unit accelerated to moving speed before stop")

	sink.stop([1])
	view.step_demo(1.0 / 30.0)
	var pos_after_first_brake_step := view.get_unit_position(1)
	var speed_after_first_brake_step := view.get_unit_speed(1)

	check(
		pos_after_first_brake_step.distance_to(pos_at_stop) > 0.05,
		"moving unit still advances while braking on the step after stop()"
	)
	check(
		speed_after_first_brake_step < speed_before_stop,
		"unit speed decreases on braking step"
	)

	for _i in 60:
		view.step_demo(1.0 / 30.0)
	check_eq(view.get_unit_speed(1), 0.0, "braking unit comes to complete rest")
	check(view.get_unit_position(1).z > -20.0, "halted unit stops well short of cancelled move target")


## REVIEW.md Finding #7 (P3): destroying a selected mech prunes it on frame update,
## clears card highlight and count, and emits selection_changed without waiting for a new order.
func test_destroyed_selected_unit_prunes_immediately_and_emits_signal() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var view: FakeUnitView = h["view"]

	screen.select_units([2])
	var card2 := screen.command_bar.get_card_for_unit(2)
	check(card2.is_selected, "card 2 initially highlighted")
	check_eq(screen.command_bar.get_selection_summary_text(), "1 selected", "HUD initially shows 1 selected")

	var emissions: Array = []
	screen.selection_changed.connect(func(ids: Array) -> void: emissions.append(ids))

	view.set_location_condition(2, "head", UnitView.LocationCondition.DESTROYED)
	screen._process(0.016)

	check_eq(screen.get_selected_ids(), [], "dead unit pruned from selection on frame tick")
	check(not card2.is_selected, "dead unit's card loses selection highlight")
	check_eq(screen.command_bar.get_selection_summary_text(), "0 selected", "HUD updates to 0 selected")
	check_eq(emissions.size(), 1, "selection_changed emitted when dead unit is pruned")
	if emissions.size() == 1:
		check_eq(emissions[0], [], "selection_changed payload is empty array")

	_teardown_node(screen)


## REVIEW.md Finding #8 (P3): viewport wheel input must zoom once per tick (not double-dispatch).
func test_viewport_wheel_zoom_dispatches_once_per_tick() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)
	var demo := (load(DEMO_SCENE) as PackedScene).instantiate()
	tree.root.add_child(demo)
	await tree.process_frame

	var rig: CameraRig = demo.command_screen.camera_rig
	check_eq(rig.zoom_distance, 84.0, "demo initial zoom is 84m")
	check(is_equal_approx(rig.zoom_factor, 0.9), "demo zoom factor is 0.9")

	tree.root.push_input(_mouse_button(Vector2(640, 300), MOUSE_BUTTON_WHEEL_UP, true))
	tree.root.push_input(_mouse_button(Vector2(640, 300), MOUSE_BUTTON_WHEEL_UP, false))
	check(is_equal_approx(rig.zoom_distance, 84.0 * 0.9),
		"one wheel-up tick zooms once by the factor (84 -> %.1f), not double" % (84.0 * 0.9))

	for _i in 4:
		tree.root.push_input(_mouse_button(Vector2(640, 300), MOUSE_BUTTON_WHEEL_UP, true))
		tree.root.push_input(_mouse_button(Vector2(640, 300), MOUSE_BUTTON_WHEEL_UP, false))
	check(is_equal_approx(rig.zoom_distance, 84.0 * pow(0.9, 5.0)),
		"five total wheel-up ticks zoom once each (84m -> %.1fm), not slammed to the limit"
			% (84.0 * pow(0.9, 5.0)))

	_teardown_node(demo)


## REVIEW.md Finding #9 (P3): rebinding a slot to unassigned resets its paper-doll state.
func test_unassigned_card_resets_previous_paper_doll_damage() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var sink: FakeCommandSink = h["sink"]

	var card3 := screen.command_bar.cards[2]
	check_eq(card3.get_location_condition("arm_right"), UnitView.LocationCondition.DESTROYED, "slot 3 initially shows Gravel Wall's destroyed arm")

	var small_roster := FakeUnitView.new()
	small_roster.add_unit({"id": 1, "name": "Silt Kite", "class": "light", "friendly": true})
	small_roster.add_unit({"id": 2, "name": "Span Bastion", "class": "medium", "friendly": true})
	screen.setup(small_roster, sink)

	check_eq(card3.get_unit_name_text(), "Unassigned", "slot 3 label reads Unassigned")
	check(card3.paper_doll.is_unassigned, "slot 3 paper-doll marks unassigned state")
	check_eq(
		card3.get_location_condition("arm_right"),
		UnitView.LocationCondition.ARMOUR_INTACT,
		"unassigned slot 3 clears previous destroyed arm state"
	)
	check_eq(
		card3.get_location_condition("leg_left"),
		UnitView.LocationCondition.ARMOUR_GONE if false else UnitView.LocationCondition.ARMOUR_INTACT,
		"unassigned slot 3 clears previous stripped leg state"
	)

	_teardown_node(screen)


## UX layout, font floor, and distinct order marker checks. With the canvas
## items stretch (UX H3) the UI always lays out in the 1280x720 base: a
## bigger window scales the same layout up, it does not re-flow, so the
## typography floor is checked once, in base coordinates, and the loop only
## proves the panels fit and stay distinct at each window size.
func test_demo_scene_loads_scales_typography_and_fits_720p_and_1080p() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var packed := load(DEMO_SCENE) as PackedScene
	check(packed != null, "scenes/command_demo.tscn should load")
	if packed == null:
		return

	for res in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		tree.root.size = res
		var demo := packed.instantiate()
		tree.root.add_child(demo)
		demo._process(0.016)
		demo.command_screen._process(0.016)
		await tree.process_frame
		await tree.process_frame

		var bar: CommandBar = demo.command_screen.command_bar
		check_eq(bar.cards.size(), 4, "command bar has 4 squad cards at %s" % str(res))
		check_eq(bar.map_label.text, "map", "minimap placeholder is labelled 'map'")

		# The layout base is 1280x720 whatever the window size (UX H3):
		# fonts are authored for it and scaled with everything else.
		var min_expected_px := 12
		var controls: Array[Node] = [demo.command_screen.hud_root]
		while not controls.is_empty():
			var node: Node = controls.pop_back()
			if node is Label:
				var lbl: Label = node
				if lbl.visible and not lbl.text.is_empty():
					var fsize := lbl.get_theme_font_size("font_size")
					check(fsize >= min_expected_px, "Label '%s' font_size %d >= %d at %s" % [lbl.text, fsize, min_expected_px, str(res)])
			elif node is Button:
				var btn: Button = node
				if btn.visible:
					var bsize := btn.get_theme_font_size("font_size")
					check(bsize >= min_expected_px, "Button '%s' font_size %d >= %d at %s" % [btn.text, bsize, min_expected_px, str(res)])
			for ch in node.get_children():
				controls.append(ch)

		var panels: Array[Control] = []
		for c in bar.cards:
			panels.append(c)
		panels.append(bar.map_panel)

		for i in panels.size():
			var r := panels[i].get_global_rect()
			check(r.size.x > 75.0 and r.size.y > 120.0, "panel %d has readable size %s at %s" % [i, str(r.size), str(res)])
			check(r.position.x >= 0.0 and r.end.x <= float(res.x) + 1.0, "panel %d fits horizontally inside %s" % [i, str(res)])
			if i > 0:
				var prev := panels[i - 1].get_global_rect()
				check(r.position.x >= prev.end.x - 0.5, "panel %d does not overlap panel %d at %s" % [i, i - 1, str(res)])

		var tag_rects: Array[Rect2] = []
		for uid in demo._labels_by_id:
			var tag_ctrl: Control = demo._labels_by_id[uid]
			check(tag_ctrl.visible, "unit %s demo tag visible at %s" % [str(uid), str(res)])
			var tr := Rect2(tag_ctrl.position, tag_ctrl.get_combined_minimum_size())
			for prev_tr in tag_rects:
				check(not tr.intersects(prev_tr), "floating unit tags must not overlap at %s" % str(res))
			tag_rects.append(tr)
		var cs: CommandScreen = demo.command_screen
		check(cs._ring_mesh != cs._move_marker_mesh, "move marker mesh differs from selection ring mesh")
		check(cs._move_marker_mesh != cs._attack_marker_mesh, "attack marker mesh differs from move marker mesh")
		var ring_rgb := Vector3(cs._ring_material.albedo_color.r, cs._ring_material.albedo_color.g, cs._ring_material.albedo_color.b)
		var move_rgb := Vector3(cs._move_marker_material.albedo_color.r, cs._move_marker_material.albedo_color.g, cs._move_marker_material.albedo_color.b)
		var atk_rgb := Vector3(cs._attack_marker_material.albedo_color.r, cs._attack_marker_material.albedo_color.g, cs._attack_marker_material.albedo_color.b)
		check(ring_rgb.distance_to(move_rgb) > 0.4, "move marker colour distinct from selection ring")
		check(move_rgb.distance_to(atk_rgb) > 0.4, "attack marker colour distinct from move marker")

		_teardown_node(demo)
