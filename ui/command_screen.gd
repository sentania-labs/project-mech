class_name CommandScreen
extends Node3D
## Player tactical command screen controller:
## coordinates CameraRig, unit selection (click, box drag, keys 1-4),
## ground selection rings, orders (move, attack, halt via CommandSink),
## distinct 3D order markers, and the bottom CommandBar.
##
## Input scheme:
## - WASD / Arrow keys / Top-Left-Right screen edges: pan camera (S is strictly pan back)
## - Q / E or Middle-mouse drag: rotate camera yaw (Shift + Middle-drag tilts pitch)
## - Mouse wheel: zoom camera within limits
## - Left-click / Shift+Left-click / Drag box / Keys 1-4: select squad members
## - Right-click ground: move order; Right-click enemy: attack order
## - T / R / F keys or the bar's PACE row: the pace move orders are given
##   at (together walking, together running, own speed); it stays until
##   changed
## - X key or HALT [X] button: halt selected squad members (movement only;
##   they keep their targets). X again on the same selection, or X when no
##   selected member is moving on an order, sends cease fire instead. The
##   screen decides which of the two orders to send and says which; the
##   battle (or the LAN host) does exactly that order.

signal selection_changed(selected_ids: Array)
signal unit_focus_requested(unit_id)

const DRAG_THRESHOLD_PX := 6.0
const ORDER_MARKER_DURATION := 1.15
## Widest terrain-pickable distance from the camera. The battle scene raises
## this for its 700 m far view, where visible terrain sits up to about
## 1870 m away and orders must reach the ground the player can see.
static var heightfield_max_ray_dist := 520.0
const HEIGHTFIELD_RAY_STEP := 0.85

var camera_rig: CameraRig = null
var hud_root: Control = null
var selection_overlay: SelectionBoxOverlay = null
var command_bar: CommandBar = null
var pause_overlay: PauseOverlay = null
var help_panel: HelpPanel = null

var unit_view: UnitView = null
var command_sink: CommandSink = null

## Optional terrain height provider with `height_at(x: float, z: float) -> float` (matches sim/ground.gd).
var ground_provider: Object = null
var ground_y := 0.0
var ground_collision_mask := 1

var _selected_ids: Array = []
## The selection the last halt went to, until any other order is given: X
## again on it ceases fire.
var _halted_ids: Array = []
## The pace the next move order is given at (T / R / F keys or the PACE
## buttons). It stays until the player changes it; the default at battle
## start is own speed, today's behaviour.
var pace := SimUnit.Pace.OWN
var _unit_visuals: Dictionary = {}
var _rings_root: Node3D = null
var _rings_by_unit: Dictionary = {}
var _markers_root: Node3D = null
var _order_markers: Array[Dictionary] = []

var _left_pressing := false
var _left_start_pos := Vector2.ZERO
var _box_dragging := false

var _ring_mesh: ArrayMesh = null
var _ring_material: StandardMaterial3D = null
var _move_marker_mesh: ArrayMesh = null
var _move_marker_material: StandardMaterial3D = null
var _attack_marker_mesh: ArrayMesh = null
var _attack_marker_material: StandardMaterial3D = null
var _halt_marker_mesh: ArrayMesh = null
var _halt_marker_material: StandardMaterial3D = null


## Inner radius and width (m) of the selection ring at its smallest. A unit
## that asks for more room (UnitView.get_unit_ring_clearance) gets a ring
## whose whole mesh, inward ticks included, stays outside that radius; the
## band widens with the ring, up to SELECTION_RING_MAX_WIDEN times.
const SELECTION_RING_INNER := 2.85
const SELECTION_RING_WIDTH := 0.55
const SELECTION_RING_MAX_WIDEN := 1.8
## The ring mesh's ticks reach this many band widths inside the band.
const SELECTION_RING_TICK := 1.6
## Selection ring meshes by inner radius in 5 cm steps.
var _ring_meshes: Dictionary = {}


func _init() -> void:
	_build_nodes()


func _ready() -> void:
	_build_nodes()
	_sync_camera_bar_exclusion()
	refresh_ui()


func _build_nodes() -> void:
	if _ring_mesh == null:
		# Selection ring: cyan-teal circular annulus with ticks.
		_ring_mesh = _selection_ring_mesh(SELECTION_RING_INNER)
		_ring_material = TacticalMeshes.create_unshaded_material(Color(0.24, 0.90, 0.88, 0.96))
		# Move marker: warm gold diamond + vertical waypoint pin.
		_move_marker_mesh = TacticalMeshes.create_move_marker_mesh(2.5)
		_move_marker_material = TacticalMeshes.create_unshaded_material(Color(0.98, 0.80, 0.18, 0.96))
		# Attack marker: vivid red-orange 4-blade X-crosshair + target brackets.
		_attack_marker_mesh = TacticalMeshes.create_attack_marker_mesh(4.3)
		_attack_marker_material = TacticalMeshes.create_unshaded_material(Color(1.00, 0.28, 0.18, 0.96))
		# Halt marker: amber octagonal brake frame.
		_halt_marker_mesh = TacticalMeshes.create_halt_marker_mesh(3.15)
		_halt_marker_material = TacticalMeshes.create_unshaded_material(Color(0.95, 0.60, 0.20, 0.94))

	if camera_rig == null:
		var existing_rig := get_node_or_null("CameraRig")
		if existing_rig is CameraRig:
			camera_rig = existing_rig
		else:
			camera_rig = CameraRig.new()
			camera_rig.name = "CameraRig"
			add_child(camera_rig)
	camera_rig.managed_input = true

	if _rings_root == null:
		_rings_root = Node3D.new()
		_rings_root.name = "SelectionRings"
		add_child(_rings_root)

	if _markers_root == null:
		_markers_root = Node3D.new()
		_markers_root.name = "OrderMarkers"
		add_child(_markers_root)

	if hud_root == null:
		hud_root = Control.new()
		hud_root.name = "HUD"
		hud_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(hud_root)

		selection_overlay = SelectionBoxOverlay.new()
		selection_overlay.name = "SelectionBoxOverlay"
		hud_root.add_child(selection_overlay)

		command_bar = CommandBar.new()
		command_bar.name = "CommandBar"
		command_bar.unit_card_selected.connect(_on_unit_card_selected)
		command_bar.unit_card_focused.connect(_on_unit_card_focused)
		command_bar.stop_requested.connect(issue_stop_order)
		command_bar.pace_requested.connect(set_pace)
		hud_root.add_child(command_bar)
		# A focused card also centres the camera here, so double-click focus
		# works even when the host does not react to the signal.
		unit_focus_requested.connect(focus_unit)

		var overlay_script: GDScript = load("res://ui/pause_overlay.gd")
		pause_overlay = overlay_script.new()
		pause_overlay.name = "PauseOverlay"
		hud_root.add_child(pause_overlay)

		var help_script: GDScript = load("res://ui/help_panel.gd")
		help_panel = help_script.new()
		help_panel.name = "HelpPanel"
		help_panel.apply_scale(CommandBar.scale_for_viewport(_get_viewport_size()))
		hud_root.add_child(help_panel)


func setup(view: UnitView, sink: CommandSink, terrain_ground: Object = null) -> void:
	_build_nodes()
	unit_view = view
	command_sink = sink
	if terrain_ground != null:
		ground_provider = terrain_ground
	_rebuild_selection_rings()
	_prune_invalid_selection()
	refresh_ui()


func set_ground_provider(terrain_ground: Object) -> void:
	ground_provider = terrain_ground


## Register a unit's 3D visual Node3D so mouse picking matches its rendered meshes tightly.
func register_unit_visual(unit_id, visual_node: Node3D) -> void:
	if visual_node == null:
		_unit_visuals.erase(unit_id)
	else:
		_unit_visuals[unit_id] = visual_node


func unregister_unit_visual(unit_id) -> void:
	_unit_visuals.erase(unit_id)


func clear_unit_visuals() -> void:
	_unit_visuals.clear()


func _process(delta: float) -> void:
	_sync_camera_bar_exclusion()
	_prune_invalid_selection()
	_step_order_markers(delta)
	_sync_selection_rings()
	if command_bar != null:
		command_bar.apply_viewport_scale(_get_viewport_size())
		if unit_view != null:
			command_bar.refresh(unit_view, _selected_ids)
		_sync_pace_buttons()


func _sync_camera_bar_exclusion() -> void:
	if camera_rig == null:
		return
	camera_rig.managed_input = true
	camera_rig.edge_scroll_paused = _box_dragging
	camera_rig.excluded_screen_rect = _get_command_bar_rect()
	if pause_overlay != null:
		# The PAUSED label centres over the play area, above this bar.
		pause_overlay.set_bar_height(_get_command_bar_rect().size.y)


func _get_viewport_size() -> Vector2:
	var vp := get_viewport()
	if vp != null:
		var sz := vp.get_visible_rect().size
		if sz.x > 0.0 and sz.y > 0.0:
			return sz
	return Vector2(1280.0, 720.0)


func _get_command_bar_rect() -> Rect2:
	if command_bar == null or not command_bar.visible:
		return Rect2()
	var vp_sz := _get_viewport_size()
	var bar_h := command_bar.get_current_bar_height(vp_sz)
	return Rect2(0.0, vp_sz.y - bar_h, vp_sz.x, bar_h)


func _unhandled_input(event: InputEvent) -> void:
	if handle_input(event):
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()


func handle_input(event: InputEvent) -> bool:
	_build_nodes()
	_sync_camera_bar_exclusion()

	# Squad hotkeys 1-4 and X halt order (S is strictly WASD backward camera pan).
	if event is InputEventKey:
		var kev: InputEventKey = event
		var code := kev.keycode if kev.keycode != KEY_NONE else kev.physical_keycode
		if kev.pressed and not kev.echo:
			match code:
				KEY_1:
					select_squad_slot(1, kev.shift_pressed)
					return true
				KEY_2:
					select_squad_slot(2, kev.shift_pressed)
					return true
				KEY_3:
					select_squad_slot(3, kev.shift_pressed)
					return true
				KEY_4:
					select_squad_slot(4, kev.shift_pressed)
					return true
				KEY_X:
					_prune_invalid_selection()
					if not _selected_ids.is_empty():
						issue_stop_order()
					return true
				KEY_T:
					# The pace keys need a selection: the PACE buttons are
					# disabled without one, and a change the bar cannot show
					# would be feedback the player never saw.
					if not _selected_ids.is_empty():
						set_pace(SimUnit.Pace.TOGETHER_WALK)
					return true
				KEY_R:
					# Always together running, even with one unit selected:
					# the key is the shortcut for the pace, and the next
					# group order uses what the key says.
					if not _selected_ids.is_empty():
						set_pace(SimUnit.Pace.TOGETHER_RUN)
					return true
				KEY_F:
					if not _selected_ids.is_empty():
						set_pace(SimUnit.Pace.OWN)
					return true

	# Mouse buttons in the 3D battlefield area (above the bottom command bar).
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if _is_over_command_bar(mb.position):
					return false
				_left_pressing = true
				_left_start_pos = mb.position
				_box_dragging = false
				camera_rig.edge_scroll_paused = false
				selection_overlay.set_box(false)
				return true
			elif _left_pressing:
				_left_pressing = false
				if _box_dragging:
					var drag_rect := Rect2(_left_start_pos, mb.position - _left_start_pos).abs()
					_box_dragging = false
					camera_rig.edge_scroll_paused = false
					selection_overlay.set_box(false)
					select_in_screen_rect(drag_rect, mb.shift_pressed)
				else:
					camera_rig.edge_scroll_paused = false
					_handle_left_click(mb.position, mb.shift_pressed)
				return true
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if _is_over_command_bar(mb.position):
				return false
			return _handle_right_click(mb.position)
		elif mb.pressed and mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			# The wheel over the command bar (the minimap included) zooms
			# the camera: the map takes no wheel, and the bar swallows
			# nothing else from it.
			if camera_rig != null and _is_over_command_bar(mb.position):
				camera_rig.handle_input(event)
				return true

	if event is InputEventMouseMotion and _left_pressing:
		var mm: InputEventMouseMotion = event
		if not _box_dragging and mm.position.distance_to(_left_start_pos) >= DRAG_THRESHOLD_PX:
			_box_dragging = true
		camera_rig.edge_scroll_paused = _box_dragging
		if _box_dragging:
			selection_overlay.set_box(true, Rect2(_left_start_pos, mm.position - _left_start_pos))
		camera_rig.handle_input(event)
		return true

	return camera_rig.handle_input(event)


func _is_over_command_bar(screen_pos: Vector2) -> bool:
	var bar_rect := _get_command_bar_rect()
	if bar_rect.size.x > 0.0 and bar_rect.size.y > 0.0 and bar_rect.has_point(screen_pos):
		return true
	if command_bar != null and command_bar.visible:
		return command_bar.get_global_rect().has_point(screen_pos)
	return false


func _handle_left_click(screen_pos: Vector2, additive: bool = false) -> void:
	var hit_id = pick_unit_at_screen(screen_pos, false, true)
	if hit_id == null:
		if not additive:
			select_units([])
		return
	if additive:
		var next := _selected_ids.duplicate()
		if hit_id in next:
			next.erase(hit_id)
		else:
			next.append(hit_id)
		select_units(next)
	else:
		select_units([hit_id])


func _handle_right_click(screen_pos: Vector2) -> bool:
	_prune_invalid_selection()
	# No sink: nobody takes orders (spectating), so confirm none.
	if _selected_ids.is_empty() or unit_view == null or command_sink == null:
		return false

	var ground_hit = project_screen_to_ground(screen_pos)
	var enemy_pick := _pick_unit_with_distance(screen_pos, true, false)
	var enemy_id = enemy_pick["id"]

	# Only target the enemy if it is not occluded by foreground terrain.
	if enemy_id != null:
		var occluded := false
		if ground_hit is Vector3 and camera_rig != null and camera_rig.camera != null:
			var origin := camera_rig.camera.project_ray_origin(screen_pos)
			if origin.distance_to(ground_hit) + 0.1 < float(enemy_pick["distance"]):
				occluded = true
		if not occluded:
			if command_sink != null:
				command_sink.attack(_selected_ids.duplicate(), enemy_id)
				order_given()
			_spawn_order_marker("attack", unit_view.get_unit_position(enemy_id))
			if command_bar != null:
				command_bar.set_last_order_text("ORDER: ATTACK %s" % unit_view.get_unit_name(enemy_id))
			return true

	# Otherwise right-clicking ground issues a move order.
	if ground_hit is Vector3:
		if command_sink != null:
			command_sink.move(_selected_ids.duplicate(), ground_hit, pace)
			order_given()
		_spawn_order_marker("move", ground_hit)
		if command_bar != null:
			command_bar.set_last_order_text("ORDER: MOVE (%.0f, %.0f)" % [ground_hit.x, ground_hit.z])
		return true

	return false


func issue_stop_order() -> void:
	_prune_invalid_selection()
	if _selected_ids.is_empty() or command_sink == null:
		return
	# Halt, or cease fire: a second X on the halted selection, or X with no
	# selected member moving on an order. Two distinct orders, so what the
	# bar says is what the battle does.
	var ids := _selected_ids.duplicate()
	var cease := _same_ids(ids, _halted_ids)
	if not cease and unit_view != null:
		cease = true
		for uid in ids:
			if unit_view.has_move_order(uid):
				cease = false
	if cease:
		command_sink.cease_fire(ids)
		_halted_ids = []
	else:
		command_sink.stop(ids)
		_halted_ids = ids
	if unit_view != null:
		for uid in ids:
			_spawn_order_marker("stop", unit_view.get_unit_position(uid))
	if command_bar != null:
		command_bar.set_last_order_text("ORDER: CEASE FIRE" if cease else "ORDER: HALT")


## A move or attack was given (here or from the minimap): the next X halts.
func order_given() -> void:
	_halted_ids = []


## Change the pace move orders are given at (T / R / F keys or the PACE
## buttons). It stays for later orders until changed again.
func set_pace(new_pace: int) -> void:
	pace = new_pace
	_sync_pace_buttons()


## Mirror the pace state onto the bar's PACE row.
func _sync_pace_buttons() -> void:
	if command_bar != null:
		command_bar.set_pace_selection(pace, _selected_ids.size() == 1, not _selected_ids.is_empty())


static func _same_ids(a: Array, b: Array) -> bool:
	if a.is_empty() or a.size() != b.size():
		return false
	for x in a:
		if x not in b:
			return false
	return true


func select_squad_slot(slot_one_based: int, additive: bool = false) -> void:
	if unit_view == null:
		return
	var squad := unit_view.get_squad_ids()
	var idx := slot_one_based - 1
	if idx < 0 or idx >= squad.size():
		return
	var uid = squad[idx]
	if unit_view.is_destroyed(uid):
		return
	if additive:
		var next := _selected_ids.duplicate()
		if uid in next:
			next.erase(uid)
		else:
			next.append(uid)
		select_units(next)
	else:
		select_units([uid])


func select_in_screen_rect(screen_rect: Rect2, additive: bool = false) -> Array:
	if unit_view == null or camera_rig == null or camera_rig.camera == null:
		return _selected_ids.duplicate()
	var rect := screen_rect.abs()
	var cam := camera_rig.camera
	var picked: Array = _selected_ids.duplicate() if additive else []
	for uid in unit_view.get_squad_ids():
		if unit_view.is_destroyed(uid):
			continue
		var foot := unit_view.get_unit_position(uid)
		var center := foot + Vector3(0.0, unit_view.get_unit_height(uid) * 0.45, 0.0)
		var matched := false
		if not cam.is_position_behind(center) and rect.has_point(cam.unproject_position(center)):
			matched = true
		elif not cam.is_position_behind(foot) and rect.has_point(cam.unproject_position(foot)):
			matched = true
		if matched and uid not in picked:
			picked.append(uid)
	select_units(picked)
	return _selected_ids.duplicate()


func select_units(ids: Array) -> void:
	var cleaned: Array = []
	if unit_view != null:
		var squad := unit_view.get_squad_ids()
		for uid in squad:
			if uid in ids and not unit_view.is_destroyed(uid) and uid not in cleaned:
				cleaned.append(uid)
	else:
		cleaned = ids.duplicate()
	var changed := cleaned != _selected_ids
	_selected_ids = cleaned
	refresh_ui()
	if changed:
		selection_changed.emit(_selected_ids.duplicate())


func get_selected_ids() -> Array:
	return _selected_ids.duplicate()


func _on_unit_card_selected(uid, additive: bool = false) -> void:
	if unit_view == null or unit_view.is_destroyed(uid):
		return
	if additive:
		var next := _selected_ids.duplicate()
		if uid in next:
			next.erase(uid)
		else:
			next.append(uid)
		select_units(next)
	else:
		select_units([uid])


## Double-click on a squad card: select it and ask the host to centre the
## camera on the unit.
func _on_unit_card_focused(uid) -> void:
	if unit_view == null or unit_view.is_destroyed(uid):
		return
	select_units([uid])
	unit_focus_requested.emit(uid)


## Centre the camera on a unit (also usable from the host directly).
func focus_unit(unit_id) -> void:
	if unit_view == null or not unit_view.has_unit(unit_id):
		return
	var pos: Vector3 = unit_view.get_unit_position(unit_id)
	camera_rig.set_focus(Vector2(pos.x, pos.z))


func _prune_invalid_selection() -> bool:
	if unit_view == null:
		return false
	var valid: Array = []
	for uid in _selected_ids:
		if unit_view.has_unit(uid) and unit_view.is_friendly(uid) and not unit_view.is_destroyed(uid):
			valid.append(uid)
	if valid.size() != _selected_ids.size():
		_selected_ids = valid
		_sync_selection_rings()
		if command_bar != null:
			command_bar.refresh(unit_view, _selected_ids)
		selection_changed.emit(_selected_ids.duplicate())
		return true
	return false


func refresh_ui() -> void:
	_build_nodes()
	_sync_camera_bar_exclusion()
	_prune_invalid_selection()
	_rebuild_selection_rings()
	_sync_selection_rings()
	if command_bar != null:
		command_bar.apply_viewport_scale(_get_viewport_size())
		command_bar.refresh(unit_view, _selected_ids)
		_sync_pace_buttons()
	if help_panel != null:
		help_panel.apply_scale(CommandBar.scale_for_viewport(_get_viewport_size()))


func _rebuild_selection_rings() -> void:
	var squad: Array = unit_view.get_squad_ids() if unit_view != null else []
	var stale: Array = []
	for uid in _rings_by_unit:
		if uid not in squad:
			stale.append(uid)
	for uid in stale:
		var old_ring: MeshInstance3D = _rings_by_unit[uid]
		_rings_by_unit.erase(uid)
		if is_instance_valid(old_ring):
			old_ring.queue_free()
	for uid in squad:
		if _rings_by_unit.has(uid):
			continue
		var ring := MeshInstance3D.new()
		ring.name = "Ring_%s" % str(uid)
		ring.mesh = _ring_mesh
		ring.material_override = _ring_material
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ring.visible = false
		_rings_root.add_child(ring)
		_rings_by_unit[uid] = ring


func _sync_selection_rings() -> void:
	if unit_view == null:
		return
	for uid in _rings_by_unit:
		var ring: MeshInstance3D = _rings_by_unit[uid]
		var show_ring: bool = (
			unit_view.has_unit(uid)
			and not unit_view.is_destroyed(uid)
			and (uid in _selected_ids)
		)
		ring.visible = show_ring
		if show_ring:
			var pos := unit_view.get_unit_position(uid)
			ring.position = Vector3(pos.x, pos.y + 0.06, pos.z)
			ring.mesh = _selection_ring_mesh(selection_ring_inner(float(unit_view.get_unit_ring_clearance(uid))))


## Band width (m) of a selection ring with inner radius `inner`.
static func selection_ring_width(inner: float) -> float:
	return SELECTION_RING_WIDTH * clampf(inner / SELECTION_RING_INNER, 1.0, SELECTION_RING_MAX_WIDEN)


## Inner radius (m) of the band for a unit that must be clear of `clearance`
## metres: the ticks, the innermost part, end just outside it.
static func selection_ring_inner(clearance: float) -> float:
	if clearance <= 0.0:
		return SELECTION_RING_INNER
	var inner := SELECTION_RING_INNER
	# The tick length grows with the band, so settle the two together.
	for i in 4:
		inner = maxf(SELECTION_RING_INNER, clearance + SELECTION_RING_TICK * selection_ring_width(inner))
	return inner


func _selection_ring_mesh(inner: float) -> ArrayMesh:
	# 5 cm steps, rounded up so the ring never comes inside `inner`.
	var key := int(ceilf(inner * 20.0 - 1e-4))
	if not _ring_meshes.has(key):
		var r := key / 20.0
		_ring_meshes[key] = TacticalMeshes.create_ring_mesh(r, r + selection_ring_width(r), 40, true)
	return _ring_meshes[key]


## Innermost radius (m) of a unit's selection ring as drawn now, ticks
## included (the ring mesh is centred on the unit).
func ring_clear_radius(uid) -> float:
	if not _rings_by_unit.has(uid):
		return 0.0
	var mesh := (_rings_by_unit[uid] as MeshInstance3D).mesh
	var lowest := INF
	var arrays := mesh.surface_get_arrays(0)
	for v in arrays[Mesh.ARRAY_VERTEX]:
		lowest = minf(lowest, Vector2(v.x, v.z).length())
	return lowest


func is_ring_visible(uid) -> bool:
	if not _rings_by_unit.has(uid):
		return false
	return (_rings_by_unit[uid] as MeshInstance3D).visible


func _spawn_order_marker(kind: String, world_pos: Vector3) -> void:
	var inst := MeshInstance3D.new()
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	match kind:
		"attack":
			inst.mesh = _attack_marker_mesh
			inst.material_override = _attack_marker_material.duplicate()
		"stop":
			inst.mesh = _halt_marker_mesh
			inst.material_override = _halt_marker_material.duplicate()
		_:
			inst.mesh = _move_marker_mesh
			inst.material_override = _move_marker_material.duplicate()
	inst.position = Vector3(world_pos.x, world_pos.y + 0.09, world_pos.z)
	_markers_root.add_child(inst)
	_order_markers.append({
		"type": kind,
		"position": world_pos,
		"remaining": ORDER_MARKER_DURATION,
		"node": inst,
	})


func _step_order_markers(dt: float) -> void:
	if dt <= 0.0 or _order_markers.is_empty():
		return
	var survivors: Array[Dictionary] = []
	for item in _order_markers:
		var rem := float(item["remaining"]) - dt
		var node: MeshInstance3D = item["node"]
		if rem <= 0.0:
			if is_instance_valid(node):
				node.queue_free()
		else:
			item["remaining"] = rem
			var progress := 1.0 - (rem / ORDER_MARKER_DURATION)
			var scale_factor := lerpf(1.14, 0.80, progress)
			node.scale = Vector3(scale_factor, 1.0, scale_factor)
			var mat := node.material_override as StandardMaterial3D
			if mat != null:
				var c := mat.albedo_color
				mat.albedo_color = Color(c.r, c.g, c.b, clampf((rem / ORDER_MARKER_DURATION) * 1.2, 0.0, 0.96))
			survivors.append(item)
	_order_markers = survivors


func get_active_order_markers() -> Array[Dictionary]:
	return _order_markers.duplicate()


## Projects a screen point onto the terrain surface:
## 1) `ground_provider.height_at(x, z)` if set (matches sim/ground.gd),
## 2) `unit_view.get_ground_height(x, z)` if implemented,
## 3) 3D physics world terrain collider if present,
## 4) constant `y = fallback_y` plane (`ground_y` by default).
func project_screen_to_ground(screen_pos: Vector2, fallback_y: float = INF):
	if camera_rig == null or camera_rig.camera == null:
		return null
	var cam := camera_rig.camera
	var origin := cam.project_ray_origin(screen_pos)
	var dir := cam.project_ray_normal(screen_pos)

	if ground_provider != null and ground_provider.has_method("height_at"):
		return _intersect_heightfield(origin, dir, Callable(ground_provider, "height_at"))
	if unit_view != null and unit_view.has_ground_height():
		return _intersect_heightfield(origin, dir, Callable(unit_view, "get_ground_height"))

	if is_inside_tree() and get_world_3d() != null and get_world_3d().direct_space_state != null:
		var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * heightfield_max_ray_dist, ground_collision_mask)
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty() and hit.has("position"):
			return hit["position"]

	var plane_y := ground_y if not is_finite(fallback_y) else fallback_y
	return Plane(Vector3.UP, plane_y).intersects_ray(origin, dir)


static func _intersect_heightfield(origin: Vector3, dir: Vector3, height_fn: Callable):
	var prev_t := 0.0
	var prev_pt := origin
	var prev_diff := prev_pt.y - float(height_fn.call(prev_pt.x, prev_pt.z))
	if absf(prev_diff) <= 1e-4:
		return Vector3(prev_pt.x, prev_pt.y - prev_diff, prev_pt.z)

	var t := HEIGHTFIELD_RAY_STEP
	while t <= heightfield_max_ray_dist:
		var pt := origin + dir * t
		var h := float(height_fn.call(pt.x, pt.z))
		var diff := pt.y - h
		# First crossing from camera side onto or below terrain surface.
		if (prev_diff > 0.0 and diff <= 0.0) or (prev_diff < 0.0 and diff >= 0.0):
			var lo := prev_t
			var hi := t
			var lo_sign := prev_diff > 0.0
			for _iter in 16:
				var mid := (lo + hi) * 0.5
				var mpt := origin + dir * mid
				var mdiff := mpt.y - float(height_fn.call(mpt.x, mpt.z))
				if (mdiff > 0.0) == lo_sign:
					lo = mid
				else:
					hi = mid
			var hit_t := (lo + hi) * 0.5
			var hit_pt := origin + dir * hit_t
			return Vector3(hit_pt.x, float(height_fn.call(hit_pt.x, hit_pt.z)), hit_pt.z)
		prev_t = t
		prev_diff = diff
		t += HEIGHTFIELD_RAY_STEP
	return null


func pick_unit_at_screen(
		screen_pos: Vector2,
		enemies_only: bool = false,
		friendlies_only: bool = false):
	return _pick_unit_with_distance(screen_pos, enemies_only, friendlies_only)["id"]


func _pick_unit_with_distance(
		screen_pos: Vector2,
		enemies_only: bool = false,
		friendlies_only: bool = false) -> Dictionary:
	if unit_view == null or camera_rig == null or camera_rig.camera == null:
		return {"id": null, "distance": INF}
	var cam := camera_rig.camera
	var origin := cam.project_ray_origin(screen_pos)
	var dir := cam.project_ray_normal(screen_pos)

	var best_id = null
	var best_t := INF
	for uid in unit_view.get_all_unit_ids():
		if unit_view.is_destroyed(uid) or not unit_view.is_spotted(uid):
			continue
		var friendly := unit_view.is_friendly(uid)
		if enemies_only and friendly:
			continue
		if friendlies_only and not friendly:
			continue

		var t := -1.0
		if _unit_visuals.has(uid) and is_instance_valid(_unit_visuals[uid]):
			var visual: Node3D = _unit_visuals[uid]
			t = _ray_visual_tree_hit(origin, dir, visual)
		else:
			var pos := unit_view.get_unit_position(uid)
			var h := maxf(unit_view.get_unit_height(uid), 2.0)
			var radius := unit_view.get_unit_body_radius(uid)
			var heading := unit_view.get_unit_heading(uid)
			t = _ray_oriented_box_hit(origin, dir, pos, heading, Vector3(radius * 2.0, h, radius * 1.7))

		if t >= 0.0 and t < best_t:
			best_t = t
			best_id = uid
	return {"id": best_id, "distance": best_t}


static func _ray_visual_tree_hit(origin: Vector3, dir: Vector3, root_node: Node3D) -> float:
	if not root_node.visible:
		return -1.0
	var best := INF
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		if current is Node3D and not (current as Node3D).visible:
			continue
		if current is MeshInstance3D:
			var mi: MeshInstance3D = current
			if mi.mesh != null:
				var inv := mi.global_transform.affine_inverse()
				var local_origin := inv * origin
				var local_target := inv * (origin + dir)
				var local_dir := (local_target - local_origin).normalized()
				var hit = mi.get_aabb().intersects_ray(local_origin, local_dir)
				if hit is Vector3:
					var world_hit: Vector3 = mi.global_transform * (hit as Vector3)
					var dist := origin.distance_to(world_hit)
					if (world_hit - origin).dot(dir) > 0.0:
						best = minf(best, dist)
		for child in current.get_children():
			stack.append(child)
	return best if best < INF else -1.0


static func _ray_oriented_box_hit(
		origin: Vector3,
		dir: Vector3,
		foot_pos: Vector3,
		heading: float,
		box_size: Vector3) -> float:
	var xf := Transform3D(Basis(Vector3.UP, heading), foot_pos)
	var inv := xf.affine_inverse()
	var local_origin := inv * origin
	var local_dir := (inv * (origin + dir) - local_origin).normalized()
	var aabb := AABB(Vector3(-box_size.x * 0.5, 0.0, -box_size.z * 0.5), box_size)
	var hit = aabb.intersects_ray(local_origin, local_dir)
	if hit is Vector3:
		var world_hit: Vector3 = xf * (hit as Vector3)
		if (world_hit - origin).dot(dir) > 0.0:
			return origin.distance_to(world_hit)
	return -1.0
