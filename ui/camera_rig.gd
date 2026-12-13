class_name CameraRig
extends Node3D
## Overhead tactical camera rig supporting WASD / arrow and edge-scroll pan,
## Q/E and middle-drag rotation, and mouse-wheel zoom within limits.

@export var pan_speed := 36.0
@export var rotate_speed := 1.8
@export var middle_drag_sensitivity := 0.006
@export var pitch_drag_sensitivity := 0.18
@export var zoom_step := 6.0

@export var min_zoom := 30.0
@export var max_zoom := 300.0
@export var zoom_distance := 62.0
## A single mouse-wheel tick or +/- press multiplies the distance by this,
## so the zoom eases in proportionally at any distance.
@export var zoom_factor := 0.9

@export var min_pitch_deg := 32.0
@export var max_pitch_deg := 75.0
@export var pitch_deg := 47.0

@export var bounds_min := Vector2(-120.0, -120.0)
@export var bounds_max := Vector2(120.0, 120.0)

@export var edge_scroll_enabled := true
@export var edge_margin := 22.0

## March step (m) for the terrain ray under the zoom cursor; the same march
## CommandScreen uses for order picking.
const HEIGHTFIELD_RAY_STEP := 0.85

## When true, a parent controller (CommandScreen) routes unhandled input so
## wheel/key events are never double-dispatched.
@export var managed_input := false

var camera: Camera3D = null

## Optional ground with `height_at(x, z)`: the focus point sits on it, so the
## camera stays above hills instead of at y = 0.
var ground: Object = null

## Screen-space UI region (e.g. bottom CommandBar) where edge scrolling must not trigger.
var excluded_screen_rect := Rect2()
var edge_scroll_paused := false

var _held_keys: Dictionary = {}
var _middle_dragging := false
var _mouse_moved := false
var _mouse_in_window := true
var _last_mouse_pos := Vector2(-1.0, -1.0)


func _init() -> void:
	_ensure_camera()
	_sync_transform()


func _ready() -> void:
	_ensure_camera()
	camera.current = true
	_sync_transform()


func _ensure_camera() -> void:
	if camera != null and is_instance_valid(camera):
		return
	var existing := get_node_or_null("Camera3D")
	if existing is Camera3D:
		camera = existing
	else:
		camera = Camera3D.new()
		camera.name = "Camera3D"
		camera.fov = 48.0
		camera.near = 0.5
		camera.far = 600.0
		add_child(camera)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_mouse_in_window = false
		release_all_inputs()
	elif what == NOTIFICATION_WM_MOUSE_ENTER:
		_mouse_in_window = true


## Track cursor position before GUI controls consume mouse motion, so moving onto
## the command bar updates _last_mouse_pos and cancels any active edge pan.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event
		track_mouse_position(mm.position)
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_MIDDLE and not mb.pressed:
			_middle_dragging = false
	elif event is InputEventKey:
		var kev: InputEventKey = event
		if not kev.pressed:
			var code := kev.keycode if kev.keycode != KEY_NONE else kev.physical_keycode
			_held_keys.erase(code)


func _unhandled_input(event: InputEvent) -> void:
	if managed_input:
		return
	if handle_input(event):
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()


func track_mouse_position(pos: Vector2) -> void:
	_mouse_moved = true
	_mouse_in_window = true
	_last_mouse_pos = pos


func handle_input(event: InputEvent) -> bool:
	if event is InputEventKey:
		var kev: InputEventKey = event
		var code := kev.keycode if kev.keycode != KEY_NONE else kev.physical_keycode
		if code in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT]:
			if kev.pressed:
				_held_keys[code] = true
			else:
				_held_keys.erase(code)
			return true
		# `+` and `-` zoom (main row; numpad minus on many layouts is plain
		# MINUS already). Zoom about the tracked cursor, not the view centre.
		if code in [KEY_EQUAL, KEY_PLUS, KEY_KP_ADD] or code in [KEY_MINUS, KEY_KP_SUBTRACT]:
			if kev.pressed and not kev.echo:
				# + zooms in (closer), - zooms out; both ease by the factor.
				var f := zoom_factor if code in [KEY_EQUAL, KEY_PLUS, KEY_KP_ADD] else 1.0 / zoom_factor
				zoom_around_cursor(f, _last_mouse_pos)
			return true
	elif event is InputEventMouseButton:
		var mbev: InputEventMouseButton = event
		if mbev.button_index == MOUSE_BUTTON_MIDDLE:
			_middle_dragging = mbev.pressed
			return true
		# Wheel events can arrive without any motion first (a window opened
		# with the pointer already over the map): keep the tracked point
		# current so the zoom anchors on where the wheel actually is.
		if mbev.pressed:
			track_mouse_position(mbev.position)
		if mbev.pressed and mbev.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_around_cursor(zoom_factor, mbev.position)
			return true
		if mbev.pressed and mbev.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_around_cursor(1.0 / zoom_factor, mbev.position)
			return true
	elif event is InputEventMouseMotion:
		var mmev: InputEventMouseMotion = event
		track_mouse_position(mmev.position)
		if _middle_dragging:
			rotate_yaw(-mmev.relative.x * middle_drag_sensitivity)
			if mmev.shift_pressed:
				set_pitch_deg(pitch_deg + mmev.relative.y * pitch_drag_sensitivity)
			return true
	return false


func _process(delta: float) -> void:
	var vp_size := Vector2.ZERO
	var vp := get_viewport()
	if vp != null:
		vp_size = vp.get_visible_rect().size
	step(delta, vp_size)


func step(delta: float, viewport_size: Vector2 = Vector2.ZERO) -> void:
	if delta <= 0.0:
		return

	var pan_dir := _sample_key_pan()
	if (
		edge_scroll_enabled
		and not edge_scroll_paused
		and _mouse_moved
		and _mouse_in_window
		and viewport_size.x > 0.0
		and viewport_size.y > 0.0
	):
		pan_dir += sample_edge_scroll(_last_mouse_pos, viewport_size)
	if pan_dir.length_squared() > 1.0:
		pan_dir = pan_dir.normalized()

	if pan_dir.length_squared() > 0.0:
		var zoom_scale := clampf(zoom_distance / 60.0, 0.55, 1.8)
		pan_local(pan_dir * pan_speed * zoom_scale * delta)

	var rot_dir := 0.0
	if _is_key_active(KEY_Q):
		rot_dir += 1.0
	if _is_key_active(KEY_E):
		rot_dir -= 1.0
	if rot_dir != 0.0:
		rotate_yaw(rot_dir * rotate_speed * delta)


func _is_key_active(keycode: Key) -> bool:
	if _held_keys.get(keycode, false):
		return true
	return Input.is_key_pressed(keycode)


func _sample_key_pan() -> Vector2:
	var dir := Vector2.ZERO
	if _is_key_active(KEY_W) or _is_key_active(KEY_UP):
		dir.y -= 1.0
	if _is_key_active(KEY_S) or _is_key_active(KEY_DOWN):
		dir.y += 1.0
	if _is_key_active(KEY_A) or _is_key_active(KEY_LEFT):
		dir.x -= 1.0
	if _is_key_active(KEY_D) or _is_key_active(KEY_RIGHT):
		dir.x += 1.0
	return dir


func sample_edge_scroll(mouse_pos: Vector2, viewport_size: Vector2) -> Vector2:
	var dir := Vector2.ZERO
	if mouse_pos.x < 0.0 or mouse_pos.y < 0.0:
		return dir
	if mouse_pos.x > viewport_size.x or mouse_pos.y > viewport_size.y:
		return dir
	if excluded_screen_rect.size.x > 0.0 and excluded_screen_rect.size.y > 0.0:
		if excluded_screen_rect.has_point(mouse_pos):
			return dir
	if mouse_pos.x <= edge_margin:
		dir.x -= 1.0
	elif mouse_pos.x >= viewport_size.x - edge_margin:
		dir.x += 1.0
	if mouse_pos.y <= edge_margin:
		dir.y -= 1.0
	elif mouse_pos.y >= viewport_size.y - edge_margin:
		dir.y += 1.0
	return dir


func pan_local(local_xz: Vector2) -> void:
	var yaw := rotation.y
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var back := Vector3(sin(yaw), 0.0, cos(yaw))
	var moved := position + right * local_xz.x + back * local_xz.y
	set_focus(Vector2(moved.x, moved.z))


func set_focus(xz: Vector2) -> void:
	var x := clampf(xz.x, bounds_min.x, bounds_max.x)
	var z := clampf(xz.y, bounds_min.y, bounds_max.y)
	var y := 0.0
	if ground != null and ground.has_method("height_at"):
		y = maxf(float(ground.height_at(x, z)), 0.0)
	position = Vector3(x, y, z)
	_sync_transform()


func rotate_yaw(delta_rad: float) -> void:
	rotation.y = wrapf(rotation.y + delta_rad, -PI, PI)
	_sync_transform()


func set_pitch_deg(deg: float) -> void:
	pitch_deg = clampf(deg, min_pitch_deg, max_pitch_deg)
	_sync_transform()


func zoom_by(delta_zoom: float) -> void:
	set_zoom_distance(zoom_distance + delta_zoom)


## Zoom by a distance multiplier and move the focus so the world point under
## `screen_pos` stays under the cursor. `screen_pos` INF (or outside the
## viewport) zooms about the view centre.
func zoom_around_cursor(factor: float, screen_pos: Vector2 = Vector2.INF) -> void:
	var next := clampf(zoom_distance * factor, min_zoom, max_zoom)
	if is_finite(screen_pos.x) and is_finite(screen_pos.y):
		var anchor := _anchor_point(screen_pos)
		if anchor != Vector2.INF:
			# Geometry: the camera sits at focus + R(yaw) * (0, sin p, cos p) d
			# and looks at the focus, so with the focus fixed the ground point
			# under a screen position moves away from the anchor by (d'/d - 1)
			# of the anchor-to-focus offset. Moving the focus by (d'/d - 1)
			# times that offset cancels it, keeping the anchor under the cursor.
			var offset := Vector2(position.x - anchor.x, position.z - anchor.y)
			var k := next / zoom_distance - 1.0
			position.x += offset.x * k
			position.z += offset.y * k
	set_zoom_distance(next)
	_sync_transform()


## World XZ the camera ray through `screen_pos` meets the ground plane.
func _anchor_point(screen_pos: Vector2) -> Vector2:
	var vp := get_viewport()
	var vp_size := vp.get_visible_rect().size if vp != null else Vector2.ZERO
	if screen_pos.x < 0.0 or screen_pos.y < 0.0 or vp_size.x <= 0.0 or vp_size.y <= 0.0 \
			or screen_pos.x > vp_size.x or screen_pos.y > vp_size.y:
		return Vector2.INF
	_ensure_camera()
	camera.current = true
	var dir := camera.project_ray_normal(screen_pos)
	if dir.y >= -1e-4:
		return Vector2.INF
	var origin := camera.project_ray_origin(screen_pos)
	# The terrain surface, not the y = 0 plane: on raised ground the plane
	# hit sits well past the point the player sees under the cursor.
	var hit = _terrain_hit(origin, dir)
	if hit != null:
		return Vector2(hit.x, hit.z)
	var t := float(camera.global_position.y) / -dir.y
	return Vector2(origin.x + dir.x * t, origin.z + dir.z * t)


## Where the camera ray meets the terrain the rig sits on, or null: the same
## height-field march CommandScreen uses for order picking, so the anchor a
## zoom keeps under the cursor is the ground the player sees there.
func _terrain_hit(origin: Vector3, dir: Vector3):
	if ground == null or not ground.has_method("height_at"):
		return null
	var height_fn := Callable(ground, "height_at")
	var prev_t := 0.0
	var prev_pt := origin
	var prev_diff := prev_pt.y - float(height_fn.call(prev_pt.x, prev_pt.z))
	if absf(prev_diff) <= 1e-4:
		return Vector3(prev_pt.x, prev_pt.y - prev_diff, prev_pt.z)
	var step := HEIGHTFIELD_RAY_STEP
	var t := step
	while t <= zoom_distance * 3.0 + 200.0:
		var pt := origin + dir * t
		var diff := pt.y - float(height_fn.call(pt.x, pt.z))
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
		t += step
	return null


func set_zoom_distance(dist: float) -> void:
	zoom_distance = clampf(dist, min_zoom, max_zoom)
	_sync_transform()


func release_all_inputs() -> void:
	_held_keys.clear()
	_middle_dragging = false


func _sync_transform() -> void:
	_ensure_camera()
	zoom_distance = clampf(zoom_distance, min_zoom, max_zoom)
	pitch_deg = clampf(pitch_deg, min_pitch_deg, max_pitch_deg)
	position.x = clampf(position.x, bounds_min.x, bounds_max.x)
	position.z = clampf(position.z, bounds_min.y, bounds_max.y)
	var pitch_rad := deg_to_rad(pitch_deg)
	camera.position = Vector3(
		0.0,
		sin(pitch_rad) * zoom_distance,
		cos(pitch_rad) * zoom_distance
	)
	camera.rotation = Vector3(-pitch_rad, 0.0, 0.0)
