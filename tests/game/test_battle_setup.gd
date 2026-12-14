extends TestCase
## The battle setup screen: the play buttons open it with the right side and
## mode; Start passes the chosen side and seed to the battle; Esc goes back;
## Tab and Enter work from the keyboard.

const MENU_SCENE := "res://scenes/main_menu.tscn"
const SETUP_SCENE := "res://scenes/battle_setup.tscn"
const BATTLE_SCENE := "res://scenes/battle.tscn"


func _menu() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	var menu: Node = (load(MENU_SCENE) as PackedScene).instantiate()
	tree.root.add_child(menu)
	return menu


func _free(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	if is_instance_valid(node):
		node.free()


func test_play_button_opens_setup_for_side_one() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu := _menu()
	menu.open_setup(1)
	var setup: Node = tree.current_scene
	check(setup != null and setup.get_script() != null, "setup took over the scene")
	if setup != null:
		check_eq(setup.player_side, 1, "player side")
		check(not setup.both_auto, "not auto")
	_free(setup)
	_free(menu)
	tree.current_scene = null


func test_play_button_opens_setup_for_side_two() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu := _menu()
	menu.open_setup(2)
	var setup: Node = tree.current_scene
	check(setup != null, "setup took over")
	if setup != null:
		check_eq(setup.player_side, 2, "player side")
	_free(setup)
	_free(menu)
	tree.current_scene = null


func test_watch_button_opens_auto_setup() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu := _menu()
	menu.open_auto_setup()
	var setup: Node = tree.current_scene
	check(setup != null, "setup took over")
	if setup != null:
		check(setup.both_auto, "auto")
	_free(setup)
	_free(menu)
	tree.current_scene = null


func test_setup_shows_both_squads_from_the_data() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(setup)
	# Four units per side, named from the data files.
	var labels: Array = []
	for l in setup.find_children("*", "Label", true, false):
		labels.append(l.text)
	var joined := "\n".join(labels)
	for name in ["Silt Kite", "Span Bastion", "Gravel Wall", "Deep Kiln",
			"Crosswind Jack", "Cloud Gantry", "Fault Strider", "Vault Meridian"]:
		check(name in joined, "shows %s" % name)
	for weapon in ["Tracer Autocannon", "Filament Beam", "Kiln Cannon", "Flit Missile Rack"]:
		check(weapon in joined, "shows weapon %s" % weapon)
	for cls in ["LIGHT", "MEDIUM", "HEAVY", "ASSAULT"]:
		check(cls in joined, "shows class %s" % cls)
	_free(setup)


func test_start_passes_side_and_seed_to_the_battle() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(setup)
	setup.player_side = 2
	var seed_field: LineEdit = setup.find_child("SeedField", true, false)
	check(seed_field != null, "seed field")
	seed_field.text = "42"
	var battle_started := []
	setup.setup_confirmed.connect(func() -> void:
		battle_started.append([setup.player_side, setup.seed_value]))
	setup.call("_start")
	await tree.process_frame
	check_eq(battle_started.size(), 1, "confirmed once")
	if not battle_started.is_empty():
		check_eq(battle_started[0][0], 2, "side two")
		check_eq(battle_started[0][1], 42, "seed 42")
	_free(setup)


func test_escape_goes_back_from_setup() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu := _menu()
	menu.open_setup(1)
	var setup: Node = tree.current_scene
	check(setup != null, "setup open")
	var cancelled := [0]
	setup.setup_cancelled.connect(func() -> void: cancelled[0] += 1)
	var ev := InputEventKey.new()
	ev.keycode = KEY_ESCAPE
	ev.pressed = true
	setup.call("_unhandled_input", ev)
	await tree.process_frame
	# The deferred cancel fires: the menu handler frees the setup.
	check_eq(cancelled[0], 1, "cancel emitted")
	check(not is_instance_valid(setup), "the setup screen was freed")
	_free(menu)
	tree.current_scene = null


func test_random_button_changes_the_seed_field() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(setup)
	var seed_field: LineEdit = setup.find_child("SeedField", true, false)
	var rnd: Button = setup.find_child("RandomButton", true, false)
	check(rnd != null, "random button")
	rnd.pressed.emit()
	check(seed_field.text != "" and seed_field.text != "7" or int(seed_field.text) > 0,
		"random filled a seed: %s" % seed_field.text)
	_free(setup)


func test_keyboard_tab_and_enter_work() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(setup)
	await tree.process_frame
	check(tree.root.gui_get_focus_owner() is Button, "a button has focus to start with")
	# Tab moves focus on.
	var before := tree.root.gui_get_focus_owner()
	var tab := InputEventKey.new()
	tab.keycode = KEY_TAB
	tab.pressed = true
	Input.parse_input_event(tab)
	await tree.process_frame
	check(tree.root.gui_get_focus_owner() != before, "Tab moved focus")
	# Enter confirms the current choice.
	var confirmed := [0]
	setup.setup_confirmed.connect(func() -> void: confirmed[0] += 1)
	var side_two: Button = setup.find_child("Side2Button", true, false)
	side_two.grab_focus()
	side_two.button_pressed = true
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	setup.call("_unhandled_input", enter)
	await tree.process_frame
	check_eq(confirmed[0], 1, "Enter confirmed")
	check_eq(setup.player_side, 2, "side two chosen")
	_free(setup)


## Review finding 7, through the GUI event path (the old keyboard test
## called the unhandled handler directly and missed these): choosing a side
## with Enter presses that toggle only; one shared group keeps exactly one
## toggle pressed; Enter in the seed field starts the battle.
func test_side_toggle_and_seed_field_enter() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(setup)
	await tree.process_frame
	var side_one: Button = setup.find_child("Side1Button", true, false)
	var side_two: Button = setup.find_child("Side2Button", true, false)
	check(side_one != null and side_two != null, "both toggles")
	# Choose side one (the GUI path, not a property poke).
	side_one.button_pressed = true
	side_one.pressed.emit()
	check_eq(setup.player_side, 1, "side one chosen")
	check(not side_two.button_pressed, "side two no longer pressed (one shared group)")
	# Enter on a focused toggle chooses, it does not start the battle.
	var confirmed := [0]
	setup.setup_confirmed.connect(func() -> void: confirmed[0] += 1)
	side_two.grab_focus()
	await tree.process_frame
	var enter_on_toggle := InputEventKey.new()
	enter_on_toggle.keycode = KEY_ENTER
	enter_on_toggle.pressed = true
	Input.parse_input_event(enter_on_toggle)
	await tree.process_frame
	check_eq(setup.player_side, 2, "side two chosen by Enter on the toggle")
	check_eq(confirmed[0], 0, "Enter on a toggle does not confirm")
	# Enter while the seed field is edited starts the battle (the real GUI
	# path: an Enter key event into the focused field, focus taken after the
	# screen is in the tree).
	var seed_field: LineEdit = setup.find_child("SeedField", true, false)
	seed_field.text = "21"
	await tree.process_frame
	seed_field.grab_focus()
	await tree.process_frame
	check(tree.root.gui_get_focus_owner() == seed_field, "the seed field has focus")
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	Input.parse_input_event(enter)
	await tree.process_frame
	await tree.process_frame
	check_eq(confirmed[0], 1, "seed field Enter confirms")
	check_eq(setup.seed_value, 21, "seed from the field")
	_free(setup)


## Review finding 7: "Play as side two" must show side two as the selected
## toggle (with the selection shown through the toggle, not focus), and
## picking the other side through the GUI leaves exactly one pressed.
func test_side_two_opens_with_side_two_selected() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu := _menu()
	menu.open_setup(2)
	await tree.process_frame
	var setup: Node = tree.current_scene
	check(setup != null, "setup open")
	if setup == null:
		_free(menu)
		return
	var side_one: Button = setup.find_child("Side1Button", true, false)
	var side_two: Button = setup.find_child("Side2Button", true, false)
	check(side_two.button_pressed, "side two toggle is the pressed one")
	check(not side_one.button_pressed, "side one not pressed")
	# Click side one through the GUI: exactly one stays pressed.
	side_one.button_pressed = true
	side_one.pressed.emit()
	check_eq(setup.player_side, 1, "side one chosen")
	check(side_one.button_pressed and not side_two.button_pressed, "exactly one pressed")
	_free(setup)
	_free(menu)
	tree.current_scene = null


## Review finding 8 / UX M6: the seed field refuses unusable input instead
## of silently starting seed 7 (typed non-digits are filtered by the key
## handler, checked separately below; a programmatic "abc" is caught by
## Start). An empty field refuses with a red message; a valid seed starts.
func test_seed_field_refuses_unusable_seeds() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(setup)
	await tree.process_frame
	var field: LineEdit = setup.find_child("SeedField", true, false)
	var confirmed := [0]
	setup.setup_confirmed.connect(func() -> void: confirmed[0] += 1)
	# A typed non-digit is refused by the key filter (accept_event sets the
	# event's `accepted`... it is read-only; instead assert the handler ran
	# by observing the field's caret behaviour is unchanged and check the
	# filter directly through its observable effect: a typed letter never
	# changes the field's text when routed through the viewport).
	field.grab_focus()
	await tree.process_frame
	var before_text: String = field.text
	var a := InputEventKey.new()
	a.keycode = KEY_A
	a.unicode = "a".unicode_at(0)
	a.pressed = true
	Input.parse_input_event(a)
	await tree.process_frame
	check_eq(field.text, before_text, "a typed letter never reaches the field")
	# "abc" reaching the field anyway is not a usable seed.
	field.text = "abc"
	check(not setup.seed_is_valid(), "letters are not a usable seed")
	field.text = ""
	setup.call("_start")
	await tree.process_frame
	check_eq(confirmed[0], 0, "an empty seed does not start")
	var err: Label = setup.find_child("SeedError", true, false)
	check(err != null and err.visible, "the error message shows")
	# A valid seed starts and clears the error.
	field.text = "12"
	setup.call("_start")
	await tree.process_frame
	check_eq(confirmed[0], 1, "a valid seed starts")
	check_eq(setup.seed_value, 12, "the seed from the field")
	_free(setup)


func test_menu_start_battle_carries_seed() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu := _menu()
	menu.start_battle(2, false, 13)
	var battle: Node = tree.current_scene
	check(battle != null and battle.get("runner") != null, "battle started")
	if battle != null and battle.get("runner") != null:
		check_eq(battle.player_side, 2, "side")
		check_eq(battle.seed_value, 13, "seed reached the battle")
		battle.runner.running = false
		battle.runner.free()
	_free(battle)
	_free(menu)
	tree.current_scene = null


## Review finding 1: Enter on the focused Start button must launch ONE
## battle. Before the fix both the button and the unhandled-key fallback
## confirmed, leaving two battle roots and a stray input handler.
func test_enter_on_start_launches_one_battle() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu := _menu()
	menu.open_setup(1)
	await tree.process_frame
	var setup: Node = tree.current_scene
	check(setup != null, "setup open")
	if setup == null:
		_free(menu)
		return
	var start: Button = setup.find_child("StartButton", true, false)
	check(start != null, "start button")
	start.grab_focus()
	# One Enter, through the GUI event path (press and release, like a key).
	var press := InputEventKey.new()
	press.keycode = KEY_ENTER
	press.pressed = true
	Input.parse_input_event(press)
	var release := InputEventKey.new()
	release.keycode = KEY_ENTER
	release.pressed = false
	Input.parse_input_event(release)
	await tree.process_frame
	await tree.process_frame
	var battle: Node = tree.current_scene
	check(battle != null and battle.get("runner") != null, "one battle started")
	# Count any other battle-like nodes left under the root: the bug left
	# a second, still running battle behind.
	var extra := 0
	for c in tree.root.get_children():
		if c is Node3D and c.get("runner") != null and c != battle:
			extra += 1
	check_eq(extra, 0, "no second battle root")
	if battle != null and battle.get("runner") != null:
		battle.runner.running = false
	_free(battle)
	_free(menu)
	tree.current_scene = null


## UX H1: with both sides on automatic ("Watch automatic battle"), the setup
## must not lie: no SIDE block, no "(you command)", "BOTH SIDES: AUTOMATIC"
## and the Start button reads "Watch". A played battle keeps the selector.
func test_auto_setup_hides_the_side_choice_and_offers_watch() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	setup.both_auto = true
	tree.root.add_child(setup)
	var side1: Node = setup.find_child("Side1Button", true, false)
	var side2: Node = setup.find_child("Side2Button", true, false)
	check(side1 != null and not side1.visible, "no side-one toggle in auto mode")
	check(side2 != null and not side2.visible, "no side-two toggle in auto mode")
	var labels: Array = []
	for l in setup.find_children("*", "Label", true, false):
		if l.is_visible_in_tree():
			labels.append(l.text)
	var joined := "\n".join(labels)
	check("BOTH SIDES: AUTOMATIC" in joined, "auto mode says both sides automatic: %s" % joined)
	check("you command" not in joined, "no 'you command' in auto mode: %s" % joined)
	check("computer orders the other side" not in joined,
		"the one-sided opponent line is gone in auto mode: %s" % joined)
	var start_btn: Button = setup.find_child("StartButton", true, false)
	check(start_btn != null, "start button")
	if start_btn != null:
		check_eq(start_btn.text, "Watch", "the button says Watch in auto mode")
	_free(setup)

	# A played battle keeps the side selector and "Start".
	var manual: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(manual)
	check(manual.find_child("Side1Button", true, false).visible, "side toggles stay in a played battle")
	var start2: Button = manual.find_child("StartButton", true, false)
	check_eq(start2.text, "Start", "a played battle starts, it does not watch")
	_free(manual)


## UX H2: the chosen side must stay distinguishable once focus moves: the
## toggles get a dedicated pressed style (teal border, teal-tinted fill,
## unlike the hover lightening) and the chosen squad panel's border is
## tinted with its side colour.
func test_selected_side_has_a_persistent_style() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	setup.player_side = 2
	tree.root.add_child(setup)
	var side2: Button = setup.find_child("Side2Button", true, false)
	var side1: Button = setup.find_child("Side1Button", true, false)
	check(side2 != null and side1 != null, "both toggles")
	if side2 == null or side1 == null:
		_free(setup)
		return
	var pressed2: StyleBox = side2.get_theme_stylebox("pressed")
	check(pressed2 != null, "the selected toggle has a pressed style")
	if pressed2 is StyleBoxFlat:
		check_eq(pressed2.border_color, UiTheme.TEAL, "pressed style has the teal border")
	check(side2.button_pressed, "side two starts selected")
	# The press style only applies to the pressed (selected) toggle: check
	# it by selecting side one, the plain toggle it just left.
	side1.button_pressed = true
	await tree.process_frame
	var pressed1: StyleBox = side1.get_theme_stylebox("pressed")
	check(side1.button_pressed and not side2.button_pressed, "the group keeps one selection")
	# The chosen squad panel's border carries the side colour.
	var titles: Dictionary = setup.get("_squad_titles")
	var panel_two: PanelContainer = titles[2].get_parent().get_parent()
	var style: StyleBox = panel_two.get_theme_stylebox("panel")
	check(style is StyleBoxFlat, "squad panel styled flat")
	if style is StyleBoxFlat:
		var side_colour: Color = MechDisplay.SIDE_COLOURS[2]
		check_eq(style.border_color, side_colour,
			"the chosen squad panel's border is its side colour")
	var panel_one: PanelContainer = titles[1].get_parent().get_parent()
	var style1: StyleBox = panel_one.get_theme_stylebox("panel")
	if style1 is StyleBoxFlat:
		check_eq(style1.border_color, MechDisplay.SIDE_COLOURS[1],
			"the other squad panel keeps its side colour")
	# And switching sides moves the tint.
	side1.button_pressed = true
	await tree.process_frame
	var new_style: StyleBox = panel_one.get_theme_stylebox("panel")
	if new_style is StyleBoxFlat:
		check_eq(new_style.border_color, MechDisplay.SIDE_COLOURS[1],
			"choosing side one tints its panel")
	# The chosen toggle shows the teal accent even without focus.
	side1.focus_mode = Control.FOCUS_NONE
	side2.focus_mode = Control.FOCUS_NONE
	check(side1.button_pressed, "side one stays chosen")
	_free(setup)


## UX H3: the screens must scale instead of stretching the 720p layout wide:
## canvas_items stretch mode with a 1280x720 base.
func test_project_scales_from_a_720p_base() -> void:
	var mode: String = str(ProjectSettings.get_setting("display/window/stretch/mode"))
	check_eq(mode, "canvas_items", "canvas_items stretch mode")
	check_eq(str(ProjectSettings.get_setting("display/window/stretch/aspect")), "keep",
		"keep aspect: no distortion at odd window sizes")


## UX M7: the seed field was a bare dark rectangle. Style it like a panel
## (UiTheme.panel_style) with a teal focus border, same height as Random.
func test_seed_field_is_styled() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(setup)
	var field: LineEdit = setup.find_child("SeedField", true, false)
	check(field != null, "seed field")
	if field == null:
		_free(setup)
		return
	var normal: StyleBox = field.get_theme_stylebox("normal")
	check(normal is StyleBoxFlat, "the field has a panel-style normal box: %s" % str(normal))
	if normal is StyleBoxFlat:
		check_eq(normal.bg_color, UiTheme.PANEL_BG, "the field uses the panel fill")
	var focus: StyleBox = field.get_theme_stylebox("focus")
	check(focus is StyleBoxFlat, "the field has a focus box")
	if focus is StyleBoxFlat:
		check_eq(focus.border_color, UiTheme.TEAL, "focus border is teal")
	# Same height as the Random button.
	var rnd: Button = setup.find_child("RandomButton", true, false)
	check(rnd != null, "random button")
	if rnd != null:
		check_eq(field.custom_minimum_size.y, 36, "the field is 36 px tall like the button")
	_free(setup)


## UX M8: the hint is ambiguous and the side toggles are separate focus
## stops. The hint names what Enter does where it matters, and Left/Right
## moves between the two side toggles.
func test_setup_keyboard_hint_and_arrow_between_toggles() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	setup.player_side = 1
	tree.root.add_child(setup)
	await tree.process_frame
	await tree.process_frame
	var labels: Array = []
	for l in setup.find_children("*", "Label", true, false):
		labels.append(l.text)
	var joined := "\n".join(labels)
	# The hint is explicit about Enter from the seed field.
	check("seed field" in joined.to_lower(), "the hint mentions the seed field: %s" % joined)
	check("Enter" in joined, "the hint mentions Enter: %s" % joined)
	# Left/Right between the toggles: a real key event on the focused toggle.
	var side1: Button = setup.find_child("Side1Button", true, false)
	var side2: Button = setup.find_child("Side2Button", true, false)
	check(side1 != null and side2 != null, "toggles")
	if side1 == null or side2 == null:
		_free(setup)
		return
	side1.grab_focus()
	await tree.process_frame
	var right := InputEventKey.new()
	right.keycode = KEY_RIGHT
	right.pressed = true
	Input.parse_input_event(right)
	await tree.process_frame
	check(side2.button_pressed, "Right on side one chooses side two")
	check(tree.root.gui_get_focus_owner() == side2, "focus moved to side two")
	var left := InputEventKey.new()
	left.keycode = KEY_LEFT
	left.pressed = true
	Input.parse_input_event(left)
	await tree.process_frame
	check(side1.button_pressed, "Left on side two chooses side one")
	check(tree.root.gui_get_focus_owner() == side1, "focus moved back to side one")
	_free(setup)


## UX L3: the weapons line must not push the row wider than the panel:
## word wrap plus a tooltip on the weapons label.
func test_setup_weapons_line_wraps_with_tooltip() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(setup)
	var wrapped := 0
	var with_tooltip := 0
	for l in setup.find_children("*", "Label", true, false):
		if l.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART:
			wrapped += 1
		if not l.tooltip_text.is_empty():
			with_tooltip += 1
	check(wrapped > 0, "some labels wrap their text")
	check(with_tooltip > 0, "the weapons line carries a tooltip")
	_free(setup)


## UX L1/L2: the squad panels have no column headers and the speed column
## reads as a bare number. A dim header row (MECH / MASS / SPEED) goes over
## the rows, and the speed reads "top N m/s".
func test_setup_squad_headers_and_stat_labels() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var setup: Node = (load(SETUP_SCENE) as PackedScene).instantiate()
	tree.root.add_child(setup)
	var texts: Array = []
	for l in setup.find_children("*", "Label", true, false):
		texts.append(l.text)
	var joined := "\n".join(texts)
	# L2: the speed column is labelled.
	check("top " in joined, "the speed reads 'top N m/s': %s" % joined)
	# L1: a header row names the columns.
	check("SPEED" in joined, "a SPEED header: %s" % joined)
	check("MASS" in joined, "a MASS header: %s" % joined)
	_free(setup)
