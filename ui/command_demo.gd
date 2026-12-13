extends Node3D
## Standalone command screen demo scene script (scenes/command_demo.tscn).
## Wires CommandScreen to FakeUnitView and FakeCommandSink with flat ground
## and six simple unit markers clearly labelled on screen as demo scaffolding.

var fake_view: FakeUnitView = null
var fake_sink: FakeCommandSink = null
var command_screen: CommandScreen = null

var _markers_by_id: Dictionary = {}
var _labels_by_id: Dictionary = {}
var _labels_container: Control = null


func _enter_tree() -> void:
	_apply_capture_resolution_override()


func _ready() -> void:
	_apply_capture_resolution_override()
	_build_environment_and_ground()

	fake_view = FakeUnitView.create_demo_roster()
	fake_sink = FakeCommandSink.new(fake_view, true)

	command_screen = CommandScreen.new()
	command_screen.name = "CommandScreen"
	add_child(command_screen)
	command_screen.setup(fake_view, fake_sink)

	# Frame the squad and enemies cleanly above the bottom command bar.
	command_screen.camera_rig.set_focus(Vector2(0.0, 9.0))
	command_screen.camera_rig.set_zoom_distance(76.0)
	command_screen.camera_rig.set_pitch_deg(47.0)

	_build_placeholder_markers()
	_build_demo_scaffolding_hud()

	# Pre-select two squad members (including the damaged heavy mech) so selection
	# rings and active card borders are immediately visible in captures.
	command_screen.select_units([1, 3])
	_sync_markers_and_labels()


func _process(delta: float) -> void:
	if fake_view != null:
		fake_view.step_demo(delta)
	_sync_markers_and_labels()


func _apply_capture_resolution_override() -> void:
	var spec := OS.get_environment("CAPTURE_RESOLUTION").strip_edges()
	if spec.is_empty():
		return
	var parts := spec.to_lower().split("x")
	if parts.size() != 2:
		return
	var w := int(parts[0])
	var h := int(parts[1])
	if w >= 640 and h >= 360:
		var win := get_window()
		if win != null:
			win.size = Vector2i(w, h)
		DisplayServer.window_set_size(Vector2i(w, h))


func _build_environment_and_ground() -> void:
	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.14, 0.17, 0.20, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.68, 0.73, 0.78, 1.0)
	env.ambient_light_energy = 0.72
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-52.0, -32.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.90)
	sun.light_energy = 1.15
	sun.shadow_enabled = true
	add_child(sun)

	var ground := MeshInstance3D.new()
	ground.name = "FlatGround"
	var ground_box := BoxMesh.new()
	ground_box.size = Vector3(260.0, 0.4, 260.0)
	ground.mesh = ground_box
	ground.position = Vector3(0.0, -0.2, 0.0)
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.22, 0.26, 0.23, 1.0)
	ground_mat.roughness = 0.95
	ground.material_override = ground_mat
	add_child(ground)

	var grid := MeshInstance3D.new()
	grid.name = "TacticalGrid"
	grid.mesh = TacticalMeshes.create_grid_lines_mesh(120.0, 10.0)
	grid.material_override = TacticalMeshes.create_unshaded_material(Color(0.32, 0.38, 0.35, 0.45))
	grid.position = Vector3(0.0, 0.02, 0.0)
	grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(grid)


func _build_placeholder_markers() -> void:
	var markers_holder := Node3D.new()
	markers_holder.name = "DemoUnitMarkers"
	add_child(markers_holder)

	_labels_container = Control.new()
	_labels_container.name = "DemoMarkerLabels"
	_labels_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_labels_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	command_screen.hud_root.add_child(_labels_container)
	command_screen.hud_root.move_child(_labels_container, 0)

	var squad_ids := fake_view.get_squad_ids()
	for uid in fake_view.get_all_unit_ids():
		var friendly := fake_view.is_friendly(uid)
		var height := fake_view.get_unit_height(uid)
		var marker := _create_unit_placeholder_node(uid, friendly, height)
		markers_holder.add_child(marker)
		_markers_by_id[uid] = marker

		var tag := PanelContainer.new()
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tag_style := StyleBoxFlat.new()
		tag_style.bg_color = Color(0.08, 0.11, 0.14, 0.86)
		tag_style.border_color = Color(0.34, 0.78, 0.66, 0.85) if friendly else Color(0.86, 0.34, 0.30, 0.85)
		tag_style.set_border_width_all(1)
		tag_style.set_corner_radius_all(2)
		tag_style.content_margin_left = 5.0
		tag_style.content_margin_right = 5.0
		tag_style.content_margin_top = 2.0
		tag_style.content_margin_bottom = 2.0
		tag.add_theme_stylebox_override("panel", tag_style)

		var lbl := Label.new()
		var uname := fake_view.get_unit_name(uid)
		if friendly:
			var slot_idx := squad_ids.find(uid) + 1
			lbl.text = "[%d] %s (demo marker)" % [slot_idx, uname]
			lbl.add_theme_color_override("font_color", Color(0.84, 0.95, 0.90))
		else:
			lbl.text = "Hostile: %s (demo marker)" % uname
			lbl.add_theme_color_override("font_color", Color(0.96, 0.76, 0.74))
		lbl.add_theme_font_size_override("font_size", 10)
		tag.add_child(lbl)
		_labels_container.add_child(tag)
		_labels_by_id[uid] = tag


func _create_unit_placeholder_node(uid, friendly: bool, height: float) -> Node3D:
	var root := Node3D.new()
	root.name = "PlaceholderUnit_%s" % str(uid)

	var body_color := Color(0.28, 0.54, 0.47) if friendly else Color(0.68, 0.25, 0.23)
	var base_color := Color(0.18, 0.24, 0.26) if friendly else Color(0.28, 0.16, 0.16)
	var nose_color := Color(0.62, 0.95, 0.84) if friendly else Color(0.96, 0.56, 0.32)

	var base_mat := StandardMaterial3D.new()
	base_mat.albedo_color = base_color
	base_mat.roughness = 0.85

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = body_color
	body_mat.roughness = 0.65

	# Plinth disc on y = 0.
	var plinth := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 2.1
	cyl.bottom_radius = 2.3
	cyl.height = 0.35
	plinth.mesh = cyl
	plinth.position = Vector3(0.0, 0.175, 0.0)
	plinth.material_override = base_mat
	root.add_child(plinth)

	# Simple geometric block scaled to unit class height (scaffolding marker, not mech art).
	var pillar := MeshInstance3D.new()
	var box := BoxMesh.new()
	var body_w := clampf(height * 0.24, 1.9, 3.8)
	var body_h := height - 0.35
	box.size = Vector3(body_w, body_h, body_w * 0.78)
	pillar.mesh = box
	pillar.position = Vector3(0.0, 0.35 + body_h * 0.5, 0.0)
	pillar.material_override = body_mat
	root.add_child(pillar)

	# Forward heading fin (-Z is forward per project contract).
	var nose := MeshInstance3D.new()
	var nose_box := BoxMesh.new()
	nose_box.size = Vector3(body_w * 0.32, 0.45, 1.7)
	nose.mesh = nose_box
	nose.position = Vector3(0.0, 0.65, -body_w * 0.45 - 0.65)
	nose.material_override = TacticalMeshes.create_unshaded_material(nose_color)
	root.add_child(nose)

	return root


func _build_demo_scaffolding_hud() -> void:
	var banner := PanelContainer.new()
	banner.name = "DemoScaffoldingBanner"
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.position = Vector2(12.0, 10.0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.90)
	style.border_color = Color(0.76, 0.60, 0.24, 0.95)
	style.set_border_width_all(1)
	style.border_width_left = 4
	style.set_corner_radius_all(3)
	style.content_margin_left = 10.0
	style.content_margin_right = 12.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	banner.add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	banner.add_child(vbox)

	var line1 := Label.new()
	line1.text = "UI DEMO SCAFFOLDING - 3D blocks are placeholder unit markers driven by fake state"
	line1.add_theme_font_size_override("font_size", 12)
	line1.add_theme_color_override("font_color", Color(0.96, 0.84, 0.46))
	vbox.add_child(line1)

	var line2 := Label.new()
	line2.text = "Pan: WASD / Screen Edge   Rotate: Q/E / Mid-Drag   Zoom: Wheel   Select: Click / Box / 1-4   Orders: Right-Click / S"
	line2.add_theme_font_size_override("font_size", 10)
	line2.add_theme_color_override("font_color", Color(0.74, 0.80, 0.86))
	vbox.add_child(line2)

	command_screen.hud_root.add_child(banner)


func _sync_markers_and_labels() -> void:
	if fake_view == null or command_screen == null:
		return
	var cam := command_screen.camera_rig.camera
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(1280.0, 720.0)
	var max_label_y := vp_size.y - CommandBar.BAR_HEIGHT - 24.0

	for uid in _markers_by_id:
		var marker: Node3D = _markers_by_id[uid]
		var visible_unit := fake_view.has_unit(uid) and not fake_view.is_destroyed(uid)
		marker.visible = visible_unit
		var tag: PanelContainer = _labels_by_id[uid]
		if not visible_unit:
			tag.visible = false
			continue
		var pos := fake_view.get_unit_position(uid)
		marker.position = pos
		marker.rotation.y = fake_view.get_unit_heading(uid)

		var head_world := pos + Vector3(0.0, fake_view.get_unit_height(uid) + 0.9, 0.0)
		if cam == null or cam.is_position_behind(head_world):
			tag.visible = false
		else:
			var screen_pt := cam.unproject_position(head_world)
			var tag_size := tag.get_combined_minimum_size()
			var placed := Vector2(screen_pt.x - tag_size.x * 0.5, screen_pt.y - tag_size.y)
			var in_bounds := (
				placed.x >= -20.0
				and placed.x + tag_size.x <= vp_size.x + 20.0
				and placed.y >= 6.0
				and placed.y <= max_label_y
			)
			tag.visible = in_bounds
			tag.position = placed
