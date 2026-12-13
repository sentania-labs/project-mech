extends Node3D
## Standalone command screen demo scene script (scenes/command_demo.tscn).
## Wires CommandScreen to FakeUnitView and FakeCommandSink with flat ground
## and six simple unit markers clearly labelled on screen as demo scaffolding.

var fake_view: FakeUnitView = null
var fake_sink: FakeCommandSink = null
var command_screen: CommandScreen = null

var _markers_by_id: Dictionary = {}
var _labels_by_id: Dictionary = {}
var _tag_texts_by_id: Dictionary = {}
var _labels_container: Control = null
var _banner: PanelContainer = null
var _banner_line1: Label = null
var _banner_line2: Label = null
var _last_ui_scale := 0.0


func _enter_tree() -> void:
	_apply_capture_resolution_override()


func _ready() -> void:
	_apply_capture_resolution_override()
	_build_environment_and_ground()

	fake_view = FakeUnitView.create_demo_roster()
	if OS.get_environment("DEMO_OVERHEAT").strip_edges() == "1":
		# Optional capture preset exercising an overheated squad member (Deep Kiln at 108% heat,
		# heat-locking its loaded weapons while its third mount continues reloading).
		fake_view.set_heat_fraction(4, 1.08, true)

	fake_sink = FakeCommandSink.new(fake_view, true)

	command_screen = CommandScreen.new()
	command_screen.name = "CommandScreen"
	add_child(command_screen)
	command_screen.setup(fake_view, fake_sink)

	# Frame the squad and enemies cleanly between the top banner and bottom command bar.
	command_screen.camera_rig.set_focus(Vector2(0.0, 8.5))
	command_screen.camera_rig.set_zoom_distance(84.0)
	command_screen.camera_rig.set_pitch_deg(48.0)

	_build_placeholder_markers()
	_build_demo_scaffolding_hud()

	# Pre-select two squad members (including the damaged heavy mech) so selection
	# rings and active card borders are immediately visible in captures.
	command_screen.select_units([1, 3])

	if OS.get_environment("DEMO_OVERHEAT").strip_edges() == "1":
		# Show distinct move (gold diamond + pin) and attack (red X-crosshair) feedback in the overheat capture.
		command_screen._spawn_order_marker("move", Vector3(-6.0, 0.0, 4.0))
		command_screen._spawn_order_marker("attack", fake_view.get_unit_position(6))
		command_screen.command_bar.set_last_order_text("ORDER: ATTACK Cloud Gantry")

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

	for uid in fake_view.get_all_unit_ids():
		var friendly := fake_view.is_friendly(uid)
		var height := fake_view.get_unit_height(uid)
		var marker := _create_unit_placeholder_node(uid, friendly, height)
		markers_holder.add_child(marker)
		_markers_by_id[uid] = marker
		# Register exact 3D visual node so clicking bare ground beside a marker never false-hits it.
		command_screen.register_unit_visual(uid, marker)

		var tag := PanelContainer.new()
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tag_style := StyleBoxFlat.new()
		tag_style.bg_color = Color(0.08, 0.11, 0.14, 0.88)
		tag_style.border_color = Color(0.34, 0.84, 0.76, 0.88) if friendly else Color(0.90, 0.36, 0.30, 0.88)
		tag_style.set_border_width_all(1)
		tag_style.set_corner_radius_all(2)
		tag_style.content_margin_left = 6.0
		tag_style.content_margin_right = 6.0
		tag_style.content_margin_top = 2.0
		tag_style.content_margin_bottom = 2.0
		tag.add_theme_stylebox_override("panel", tag_style)

		var lbl := Label.new()
		if friendly:
			lbl.add_theme_color_override("font_color", Color(0.86, 0.96, 0.93))
		else:
			lbl.add_theme_color_override("font_color", Color(0.98, 0.78, 0.76))
		tag.add_child(lbl)
		_labels_container.add_child(tag)
		_labels_by_id[uid] = tag
		_tag_texts_by_id[uid] = lbl


func _format_unit_tag_text(uid) -> String:
	var uname := fake_view.get_unit_name(uid)
	var friendly := fake_view.is_friendly(uid)
	if not friendly:
		return "Hostile: %s (demo marker)" % uname

	var squad_ids := fake_view.get_squad_ids()
	var slot_idx := squad_ids.find(uid) + 1
	var alerts: Array[String] = []
	if fake_view.is_overheated(uid):
		alerts.append("OVERHEAT")
	if _unit_has_serious_damage(uid):
		alerts.append("DAMAGED")
	var suffix := (" [" + ", ".join(alerts) + "]") if not alerts.is_empty() else ""
	return "[%d] %s%s (demo marker)" % [slot_idx, uname, suffix]


func _unit_has_serious_damage(uid) -> bool:
	for loc in UnitView.LOCATIONS:
		var cond := fake_view.get_location_condition(uid, loc)
		if cond == UnitView.LocationCondition.DESTROYED or cond == UnitView.LocationCondition.STRUCTURE_DAMAGED:
			return true
	return false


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
	cyl.top_radius = 2.0
	cyl.bottom_radius = 2.2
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
	nose_box.size = Vector3(body_w * 0.32, 0.45, 1.5)
	nose.mesh = nose_box
	nose.position = Vector3(0.0, 0.65, -body_w * 0.45 - 0.55)
	nose.material_override = TacticalMeshes.create_unshaded_material(nose_color)
	root.add_child(nose)

	return root


func _build_demo_scaffolding_hud() -> void:
	_banner = PanelContainer.new()
	_banner.name = "DemoScaffoldingBanner"
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.92)
	style.border_color = Color(0.76, 0.60, 0.24, 0.95)
	style.set_border_width_all(1)
	style.border_width_left = 4
	style.set_corner_radius_all(3)
	style.content_margin_left = 10.0
	style.content_margin_right = 12.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	_banner.add_theme_stylebox_override("panel", style)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	_banner.add_child(vbox)

	_banner_line1 = Label.new()
	_banner_line1.text = "UI DEMO SCAFFOLDING - 3D blocks are placeholder unit markers driven by fake state"
	_banner_line1.add_theme_color_override("font_color", Color(0.96, 0.84, 0.46))
	vbox.add_child(_banner_line1)

	_banner_line2 = Label.new()
	_banner_line2.text = "Pan: WASD / Arrows / Edge   Rotate: Q/E / Mid-Drag   Zoom: Wheel   Select: Click / Box / 1-4   Orders: RMB Move or Attack / X Halt"
	_banner_line2.add_theme_color_override("font_color", Color(0.78, 0.84, 0.90))
	vbox.add_child(_banner_line2)

	command_screen.hud_root.add_child(_banner)


func _apply_hud_scale(vp_size: Vector2) -> void:
	var scale_val := CommandBar.scale_for_viewport(vp_size)
	if absf(scale_val - _last_ui_scale) < 1e-3:
		return
	_last_ui_scale = scale_val
	var px_12 := maxi(12, roundi(12.0 * scale_val))
	var px_13 := maxi(13, roundi(13.0 * scale_val))
	if _banner != null:
		_banner.position = Vector2(roundf(12.0 * scale_val), roundf(10.0 * scale_val))
	if _banner_line1 != null:
		_banner_line1.add_theme_font_size_override("font_size", px_13)
	if _banner_line2 != null:
		_banner_line2.add_theme_font_size_override("font_size", px_12)
	for uid in _tag_texts_by_id:
		var lbl: Label = _tag_texts_by_id[uid]
		lbl.add_theme_font_size_override("font_size", px_12)


func _sync_markers_and_labels() -> void:
	if fake_view == null or command_screen == null:
		return
	var cam := command_screen.camera_rig.camera
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2(1280.0, 720.0)
	_apply_hud_scale(vp_size)
	command_screen.command_bar.apply_viewport_scale(vp_size)
	var bar_h := command_screen.command_bar.get_current_bar_height(vp_size)
	var max_label_y := vp_size.y - bar_h - 24.0 * _last_ui_scale

	var placed_rects: Array[Rect2] = []
	if _banner != null and _banner.visible:
		placed_rects.append(Rect2(_banner.position, _banner.get_combined_minimum_size()))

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

		var lbl: Label = _tag_texts_by_id[uid]
		var next_text := _format_unit_tag_text(uid)
		if lbl.text != next_text:
			lbl.text = next_text

		var head_world := pos + Vector3(0.0, fake_view.get_unit_height(uid) + 0.9, 0.0)
		if cam == null or cam.is_position_behind(head_world):
			tag.visible = false
		else:
			var screen_pt := cam.unproject_position(head_world)
			var tag_size := tag.get_combined_minimum_size()
			var placed := Vector2(
				clampf(screen_pt.x - tag_size.x * 0.5, 6.0, maxf(6.0, vp_size.x - tag_size.x - 6.0)),
				screen_pt.y - tag_size.y
			)
			var candidate := Rect2(placed, tag_size)
			for _pass in 3:
				for prev_r in placed_rects:
					if candidate.grow(2.0).intersects(prev_r):
						if candidate.position.y >= prev_r.position.y:
							candidate.position.y = prev_r.end.y + 4.0
						else:
							candidate.position.y = prev_r.position.y - tag_size.y - 4.0
			var in_bounds := (
				candidate.position.y >= 4.0
				and candidate.position.y <= max_label_y
			)
			tag.visible = in_bounds
			tag.position = candidate.position
			if in_bounds:
				placed_rects.append(candidate)
