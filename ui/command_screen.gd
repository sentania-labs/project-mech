class_name CommandScreen
extends Node3D
## Player tactical command screen controller:
## coordinates CameraRig, unit selection (click, box drag, keys 1-4),
## ground selection rings, orders (move, attack, stop via CommandSink),
## brief order landing markers, and the bottom CommandBar.

signal selection_changed(selected_ids: Array)

const DRAG_THRESHOLD_PX := 6.0
const ORDER_MARKER_DURATION := 0.95

var camera_rig: CameraRig = null
var hud_root: Control = null
var selection_overlay: SelectionBoxOverlay = null
var command_bar: CommandBar = null

var unit_view: UnitView = null
var command_sink: CommandSink = null
var ground_y := 0.0

var _selected_ids: Array = []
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


func _init() -> void:
	_build_nodes()


func _ready() -> void:
	_build_nodes()
	refresh_ui()


func _build_nodes() -> void:
	if _ring_mesh == null:
		_ring_mesh = TacticalMeshes.create_ring_mesh(2.9, 3.45, 40, true)
		_ring_material = TacticalMeshes.create_unshaded_material(Color(0.36, 0.95, 0.78, 0.95))
		_move_marker_mesh = TacticalMeshes.create_order_beacon_mesh(2.5)
		_move_marker_material = TacticalMeshes.create_unshaded_material(Color(0.34, 0.96, 0.68, 0.95))
		_attack_marker_mesh = TacticalMeshes.create_order_beacon_mesh(3.2)
		_attack_marker_material = TacticalMeshes.create_unshaded_material(Color(0.98, 0.32, 0.26, 0.95))

	if camera_rig == null:
		var existing_rig := get_node_or_null("CameraRig")
		if existing_rig is CameraRig:
			camera_rig = existing_rig
		else:
			camera_rig = CameraRig.new()
			camera_rig.name = "CameraRig"
			add_child(camera_rig)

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
		command_bar.stop_requested.connect(issue_stop_order)
		hud_root.add_child(command_bar)


func setup(view: UnitView, sink: CommandSink) -> void:
	_build_nodes()
	unit_view = view
	command_sink = sink
	_rebuild_selection_rings()
	_prune_invalid_selection()
	refresh_ui()


func _process(delta: float) -> void:
	_step_order_markers(delta)
	_sync_selection_rings()
	if unit_view != null:
		command_bar.refresh(unit_view, _selected_ids)


func _unhandled_input(event: InputEvent) -> void:
	handle_input(event)


func handle_input(event: InputEvent) -> bool:
	_build_nodes()

	# Squad hotkeys 1-4 and S stop order.
	if event is InputEventKey:
		var kev: InputEventKey = event
		var code := kev.keycode if kev.keycode != KEY_NONE else kev.physical_keycode
		if kev.pressed and not kev.echo:
			match code:
				KEY_1:
					select_squad_slot(1)
					return true
				KEY_2:
					select_squad_slot(2)
					return true
				KEY_3:
					select_squad_slot(3)
					return true
				KEY_4:
					select_squad_slot(4)
					return true
				KEY_S:
					# Pass S through to CameraRig too so WASD pan and S stop both work cleanly.
					camera_rig.handle_input(event)
					if not _selected_ids.is_empty():
						issue_stop_order()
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
				selection_overlay.set_box(false)
				return true
			elif _left_pressing:
				_left_pressing = false
				if _box_dragging:
					var drag_rect := Rect2(_left_start_pos, mb.position - _left_start_pos).abs()
					_box_dragging = false
					selection_overlay.set_box(false)
					select_in_screen_rect(drag_rect, mb.shift_pressed)
				else:
					_handle_left_click(mb.position, mb.shift_pressed)
				return true
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if _is_over_command_bar(mb.position):
				return false
			return _handle_right_click(mb.position)

	if event is InputEventMouseMotion and _left_pressing:
		var mm: InputEventMouseMotion = event
		if not _box_dragging and mm.position.distance_to(_left_start_pos) >= DRAG_THRESHOLD_PX:
			_box_dragging = true
		if _box_dragging:
			selection_overlay.set_box(true, Rect2(_left_start_pos, mm.position - _left_start_pos))
		camera_rig.handle_input(event)
		return true

	return camera_rig.handle_input(event)


func _is_over_command_bar(screen_pos: Vector2) -> bool:
	if command_bar == null or not command_bar.visible:
		return false
	var vp := get_viewport()
	if vp != null:
		var vp_h := vp.get_visible_rect().size.y
		if vp_h > 0.0 and screen_pos.y >= vp_h - CommandBar.BAR_HEIGHT:
			return true
	return command_bar.get_global_rect().has_point(screen_pos)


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
	if _selected_ids.is_empty() or unit_view == null:
		return false

	# Right-clicking an enemy issues an attack order.
	var enemy_id = pick_unit_at_screen(screen_pos, true, false)
	if enemy_id != null:
		if command_sink != null:
			command_sink.attack(_selected_ids.duplicate(), enemy_id)
		_spawn_order_marker("attack", unit_view.get_unit_position(enemy_id))
		return true

	# Otherwise right-clicking ground issues a move order.
	var ground_hit = project_screen_to_ground(screen_pos, ground_y)
	if ground_hit is Vector3:
		if command_sink != null:
			command_sink.move(_selected_ids.duplicate(), ground_hit)
		_spawn_order_marker("move", ground_hit)
		return true

	return false


func issue_stop_order() -> void:
	_prune_invalid_selection()
	if _selected_ids.is_empty():
		return
	if command_sink != null:
		command_sink.stop(_selected_ids.duplicate())


func select_squad_slot(slot_one_based: int) -> void:
	if unit_view == null:
		return
	var squad := unit_view.get_squad_ids()
	var idx := slot_one_based - 1
	if idx < 0 or idx >= squad.size():
		return
	var uid = squad[idx]
	if not unit_view.is_destroyed(uid):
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
		# Preserve canonical squad ordering.
		for uid in squad:
			if uid in ids and not unit_view.is_destroyed(uid) and uid not in cleaned:
				cleaned.append(uid)
	else:
		cleaned = ids.duplicate()
	_selected_ids = cleaned
	refresh_ui()
	selection_changed.emit(_selected_ids.duplicate())


func get_selected_ids() -> Array:
	return _selected_ids.duplicate()


func _on_unit_card_selected(uid) -> void:
	if unit_view != null and not unit_view.is_destroyed(uid):
		select_units([uid])


func _prune_invalid_selection() -> void:
	if unit_view == null:
		return
	var valid: Array = []
	for uid in _selected_ids:
		if unit_view.has_unit(uid) and unit_view.is_friendly(uid) and not unit_view.is_destroyed(uid):
			valid.append(uid)
	if valid.size() != _selected_ids.size():
		_selected_ids = valid


func refresh_ui() -> void:
	_build_nodes()
	_rebuild_selection_rings()
	_sync_selection_rings()
	if command_bar != null:
		command_bar.refresh(unit_view, _selected_ids)


func _rebuild_selection_rings() -> void:
	if unit_view == null:
		return
	var squad := unit_view.get_squad_ids()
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


func is_ring_visible(uid) -> bool:
	if not _rings_by_unit.has(uid):
		return false
	return (_rings_by_unit[uid] as MeshInstance3D).visible


func _spawn_order_marker(kind: String, world_pos: Vector3) -> void:
	var inst := MeshInstance3D.new()
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if kind == "attack":
		inst.mesh = _attack_marker_mesh
		inst.material_override = _attack_marker_material.duplicate()
	else:
		inst.mesh = _move_marker_mesh
		inst.material_override = _move_marker_material.duplicate()
	inst.position = Vector3(world_pos.x, world_pos.y + 0.08, world_pos.z)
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
			var scale_factor := lerpf(1.18, 0.72, progress)
			node.scale = Vector3(scale_factor, 1.0, scale_factor)
			var mat := node.material_override as StandardMaterial3D
			if mat != null:
				var c := mat.albedo_color
				mat.albedo_color = Color(c.r, c.g, c.b, clampf(rem / ORDER_MARKER_DURATION, 0.0, 0.95))
			survivors.append(item)
	_order_markers = survivors


func get_active_order_markers() -> Array[Dictionary]:
	return _order_markers.duplicate()


func project_screen_to_ground(screen_pos: Vector2, plane_y: float = 0.0):
	if camera_rig == null or camera_rig.camera == null:
		return null
	var cam := camera_rig.camera
	var origin := cam.project_ray_origin(screen_pos)
	var dir := cam.project_ray_normal(screen_pos)
	var hit = Plane(Vector3.UP, plane_y).intersects_ray(origin, dir)
	return hit


func pick_unit_at_screen(
		screen_pos: Vector2,
		enemies_only: bool = false,
		friendlies_only: bool = false):
	if unit_view == null or camera_rig == null or camera_rig.camera == null:
		return null
	var cam := camera_rig.camera
	var origin := cam.project_ray_origin(screen_pos)
	var dir := cam.project_ray_normal(screen_pos)

	var best_id = null
	var best_t := INF
	for uid in unit_view.get_all_unit_ids():
		if unit_view.is_destroyed(uid):
			continue
		var friendly := unit_view.is_friendly(uid)
		if enemies_only and friendly:
			continue
		if friendlies_only and not friendly:
			continue
		var pos := unit_view.get_unit_position(uid)
		var h := maxf(unit_view.get_unit_height(uid), 4.0)
		var radius := clampf(h * 0.30, 2.4, 4.8)
		var t := _ray_cylinder_hit(origin, dir, pos.x, pos.z, pos.y, pos.y + h, radius)
		if t >= 0.0 and t < best_t:
			best_t = t
			best_id = uid
	return best_id


static func _ray_cylinder_hit(
		origin: Vector3,
		dir: Vector3,
		cx: float,
		cz: float,
		y_min: float,
		y_max: float,
		radius: float) -> float:
	var ox := origin.x - cx
	var oz := origin.z - cz
	var dx := dir.x
	var dz := dir.z
	var r2 := radius * radius
	var best := INF

	if absf(dir.y) > 1e-6:
		for y_cap: float in [y_min, y_max]:
			var t_cap: float = (y_cap - origin.y) / dir.y
			if t_cap > 0.0:
				var hx: float = ox + dx * t_cap
				var hz: float = oz + dz * t_cap
				if hx * hx + hz * hz <= r2:
					best = minf(best, t_cap)

	var a := dx * dx + dz * dz
	if a > 1e-8:
		var b := 2.0 * (ox * dx + oz * dz)
		var c := ox * ox + oz * oz - r2
		var disc := b * b - 4.0 * a * c
		if disc >= 0.0:
			var root := sqrt(disc)
			for sign_val: float in [-1.0, 1.0]:
				var t: float = (-b + sign_val * root) / (2.0 * a)
				if t > 0.0:
					var y_hit: float = origin.y + dir.y * t
					if y_hit >= y_min and y_hit <= y_max:
						best = minf(best, t)

	return best if best < INF else -1.0
