extends TestCase
## Movement pace on the command screen: the T / R / F keys and the PACE
## buttons change the pace, move orders carry it and the choice persists
## across orders, and the unit cards' movement line reads it.

const TEAL := Color(0.28, 0.92, 0.86, 1.0)


## Harness like tests/ui/test_command_screen.gd, but the sink drives the
## view's demo units so the cards show movement.
func _make_screen_harness() -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = Vector2i(1280, 720)

	var view := FakeUnitView.create_demo_roster()
	var sink := FakeCommandSink.new(view, true)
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


static func _key_event(code: Key, pressed: bool = true) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	return ev


static func _right_click(screen: CommandScreen, world: Vector3) -> void:
	var pt: Vector2 = screen.camera_rig.camera.unproject_position(world)
	screen.handle_input(_mouse_button(pt, MOUSE_BUTTON_RIGHT, true))
	screen.handle_input(_mouse_button(pt, MOUSE_BUTTON_RIGHT, false))


static func _mouse_button(pos: Vector2, button: MouseButton, pressed: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.position = pos
	ev.global_position = pos
	ev.button_index = button
	ev.pressed = pressed
	return ev


func test_default_pace_is_own_speed() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	check_eq(screen.pace, SimUnit.Pace.OWN, "the default at battle start is own speed")
	_teardown_node(screen)


func test_pace_keys_change_the_pace() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	screen.select_units([1, 2])
	screen.handle_input(_key_event(KEY_T))
	check_eq(screen.pace, SimUnit.Pace.TOGETHER_WALK, "T: together, walking")
	screen.handle_input(_key_event(KEY_R))
	check_eq(screen.pace, SimUnit.Pace.TOGETHER_RUN, "R with a group: together, running")
	screen.handle_input(_key_event(KEY_F))
	check_eq(screen.pace, SimUnit.Pace.OWN, "F: own speed")
	# With one unit selected the keys still store the together paces: R is
	# the Together, running shortcut whatever the selection, so the next
	# group order uses what the key says.
	screen.select_units([1])
	screen.handle_input(_key_event(KEY_T))
	check_eq(screen.pace, SimUnit.Pace.TOGETHER_WALK, "T still walks a single unit")
	screen.handle_input(_key_event(KEY_R))
	check_eq(screen.pace, SimUnit.Pace.TOGETHER_RUN, "R with one unit stores together, running")
	_teardown_node(screen)


func test_pace_keys_do_nothing_without_a_selection() -> void:
	# The PACE buttons are disabled with no selection, so the keys must not
	# change the saved pace behind the bar's back either.
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	screen.select_units([])
	screen.handle_input(_key_event(KEY_T))
	check_eq(screen.pace, SimUnit.Pace.OWN, "T does nothing with no selection")
	screen.handle_input(_key_event(KEY_R))
	check_eq(screen.pace, SimUnit.Pace.OWN, "R does nothing with no selection")
	screen.handle_input(_key_event(KEY_F))
	check_eq(screen.pace, SimUnit.Pace.OWN, "F does nothing with no selection")
	_teardown_node(screen)


func test_pace_buttons_change_the_pace_and_show_the_choice() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var bar := screen.command_bar
	screen.select_units([1, 2])
	screen.refresh_ui()
	check_eq(bar.pace_buttons.size(), 3, "three paces for a group")
	check(bar.pace_buttons[0].text == "Together, walking [T]", "button names the pace and its key")
	bar.pace_buttons[0].pressed.emit()
	check_eq(screen.pace, SimUnit.Pace.TOGETHER_WALK, "the walking button sets the pace")
	bar.pace_buttons[1].pressed.emit()
	check_eq(screen.pace, SimUnit.Pace.TOGETHER_RUN, "the running button sets the pace")
	bar.pace_buttons[2].pressed.emit()
	check_eq(screen.pace, SimUnit.Pace.OWN, "the own speed button sets the pace")
	# The current choice stands out the way a selected unit card does.
	screen.set_pace(SimUnit.Pace.TOGETHER_RUN)
	screen.refresh_ui()
	for i in 3:
		var st: StyleBoxFlat = bar.pace_buttons[i].get_theme_stylebox("normal")
		if i == 1:
			check_eq(st.border_color, TEAL, "the chosen pace is highlighted")
		else:
			check(st.border_color != TEAL, "the others are not")
	# One unit selected: only Walking and Running show. They keep the
	# together paces they store, so the next group order runs at what the
	# button says; a stored own speed reads as Running for one unit.
	screen.select_units([1])
	screen.refresh_ui()
	check(bar.pace_buttons[0].visible, "walking shows")
	check(bar.pace_buttons[1].visible, "running shows")
	check(not bar.pace_buttons[2].visible, "own speed does not")
	check(bar.pace_buttons[0].text == "Walking [T]", "the single-unit names")
	check(bar.pace_buttons[1].text == "Running [R]", "the single-unit names")
	check_eq(bar.pace_buttons[0].get_meta("pace"), SimUnit.Pace.TOGETHER_WALK,
		"walking stores together, walking")
	check_eq(bar.pace_buttons[1].get_meta("pace"), SimUnit.Pace.TOGETHER_RUN,
		"running stores together, running")
	check_eq(bar.pace_buttons[1].get_theme_stylebox("normal").border_color, TEAL,
		"together, running highlights Running for one unit")
	screen.set_pace(SimUnit.Pace.OWN)
	screen.refresh_ui()
	check_eq(bar.pace_buttons[1].get_theme_stylebox("normal").border_color, TEAL,
		"own speed reads as Running for one unit")
	check(bar.pace_buttons[0].get_theme_stylebox("normal").border_color != TEAL,
		"and not Walking")
	# No selection: disabled.
	screen.select_units([])
	screen.refresh_ui()
	for b in bar.pace_buttons:
		check(b.disabled, "the pace buttons need a selection")
	_teardown_node(screen)


func test_command_bar_fits_the_window_after_a_group_order() -> void:
	# The review's worst case: 1280x720, four units selected, speed x2 and a
	# move order shown. The bar must stay within the window so the minimap
	# and the legend stay fully visible; its content minimum (what the bar
	# needs at least) must fit both the width and the fixed bar height.
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var bar := screen.command_bar
	screen.select_units([1, 2, 3, 4])
	screen.refresh_ui()
	bar.set_speed_text("SPEED x2.0")
	screen.handle_input(_key_event(KEY_T))
	_right_click(screen, Vector3(2.0, 0.0, 4.0))
	check(bar.get_last_order_text().begins_with("ORDER: MOVE"), "the order shows on the bar")
	var win := Vector2(1280.0, 720.0)
	var need := bar.get_combined_minimum_size()
	check(need.x <= win.x, "the bar needs %.0f px of width, the window has %.0f" % [need.x, win.x])
	check(need.y <= bar.get_current_bar_height(win),
		"the bar needs %.0f px of height, the bar has %.0f" % [need.y, bar.get_current_bar_height(win)])
	_teardown_node(screen)


func test_move_orders_carry_the_pace_and_it_persists() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	var sink: FakeCommandSink = h["sink"]
	screen.select_units([1, 4])
	screen.handle_input(_key_event(KEY_T))
	_right_click(screen, Vector3(2.0, 0.0, 4.0))
	check_eq(sink.orders.size(), 1, "the move went")
	check_eq(sink.last_order()["pace"], SimUnit.Pace.TOGETHER_WALK, "the order carries the pace")
	# The choice stays for later orders until the player changes it.
	_right_click(screen, Vector3(-40.0, 0.0, -30.0))
	check_eq(sink.orders.size(), 2, "the second move went")
	check_eq(sink.last_order()["pace"], SimUnit.Pace.TOGETHER_WALK, "and carries the same pace")
	screen.handle_input(_key_event(KEY_F))
	_right_click(screen, Vector3(10.0, 0.0, -20.0))
	check_eq(sink.last_order()["pace"], SimUnit.Pace.OWN, "changing it changes the next order")
	_teardown_node(screen)


func test_unit_cards_show_the_movement_line() -> void:
	var h := _make_screen_harness()
	var screen: CommandScreen = h["screen"]
	screen.refresh_ui()
	check_eq(screen.command_bar.get_card_for_unit(1).get_movement_text(), "Idle", "no order: idle")
	# A group walking order: the together pace name on both cards.
	screen.select_units([1, 4])
	screen.handle_input(_key_event(KEY_T))
	_right_click(screen, Vector3(2.0, 0.0, 4.0))
	screen.refresh_ui()
	check_eq(screen.command_bar.get_card_for_unit(1).get_movement_text(), "Moving: Together, walking",
		"the group walk order")
	check_eq(screen.command_bar.get_card_for_unit(4).get_movement_text(), "Moving: Together, walking",
		"and on every unit that got it")
	# A single unit walking: plain Walking.
	screen.select_units([1])
	_right_click(screen, Vector3(-40.0, 0.0, -30.0))
	screen.refresh_ui()
	check_eq(screen.command_bar.get_card_for_unit(1).get_movement_text(), "Moving: Walking",
		"a single unit order reads as plain walking")
	# Own speed reads as its own name; a halt clears the line back to Idle.
	screen.handle_input(_key_event(KEY_F))
	screen.select_units([1, 4])
	_right_click(screen, Vector3(2.0, 0.0, 4.0))
	screen.refresh_ui()
	check_eq(screen.command_bar.get_card_for_unit(1).get_movement_text(), "Moving: Own speed",
		"own speed")
	screen.handle_input(_key_event(KEY_X))
	screen.refresh_ui()
	check_eq(screen.command_bar.get_card_for_unit(1).get_movement_text(), "Idle",
		"the halt cleared the order")
	_teardown_node(screen)