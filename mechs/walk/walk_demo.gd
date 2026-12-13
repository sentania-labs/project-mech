extends Node3D
## Walk demo: light_01 and light_02 walk a loop over flat ground and across a
## ramped block. Each walker drives itself toward a point ahead on the loop.
## On the long straight after the ramp light_01 runs up to RUN_SPEED and then
## slows back to a walk (walk -> run -> walk).
##
## Environment (for tools/capture_video.sh):
##   WALK_DEMO_VIEW   three_quarter (default) | side | overview
##   WALK_DEMO_FOCUS  light_01 (default) | light_02
##   WALK_DEMO_LIMP   seconds after which light_02 loses its left leg (off by default)
##   WALK_DEMO_SPEED  cruise speed in m/s (default 3.0)
##   WALK_DEMO_RUN    run speed for light_01's run pass in m/s (default 20, 0 = no run)
##   WALK_DEMO_DEBUG  1 draws the solved joint lines over the model

const STRAIGHT_START := -4.0
const STRAIGHT_END := 150.0
## Path distance where light_01 starts and stops running.
const RUN_FROM := 34.0
const RUN_TO := 112.0
const RADIUS := 8.0
const LOOKAHEAD := 5.0

@export var cruise_speed := 3.0
@export var limp_after := 0.0
@export var run_speed := 20.0
@export var view := "three_quarter"
@export var focus := "light_01"

var _ground := WalkRampGround.new()
var _path := PackedVector3Array()
var _path_s := PackedFloat32Array()
var _walkers: Array[MechWalker] = []
var _progress: Array[float] = []
var _time := 0.0
var _cam_yaw := 0.0
var _cam_pos := Vector3.ZERO
var _debug: MeshInstance3D

@onready var _camera: Camera3D = $Camera3D


func _ready() -> void:
	view = OS.get_environment("WALK_DEMO_VIEW") if OS.has_environment("WALK_DEMO_VIEW") else view
	focus = OS.get_environment("WALK_DEMO_FOCUS") if OS.has_environment("WALK_DEMO_FOCUS") else focus
	if OS.has_environment("WALK_DEMO_LIMP"):
		limp_after = float(OS.get_environment("WALK_DEMO_LIMP"))
	if OS.has_environment("WALK_DEMO_RUN"):
		run_speed = float(OS.get_environment("WALK_DEMO_RUN"))
	if OS.has_environment("WALK_DEMO_SPEED"):
		cruise_speed = float(OS.get_environment("WALK_DEMO_SPEED"))
	_build_path()
	_build_ground()
	_spawn("light_01", 0.0)
	_spawn("light_02", -18.0)
	if OS.get_environment("WALK_DEMO_DEBUG") == "1":
		_debug = MeshInstance3D.new()
		_debug.mesh = ImmediateMesh.new()
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.no_depth_test = true
		mat.albedo_color = Color(1, 0.2, 0.6)
		_debug.material_override = mat
		add_child(_debug)
	_place_camera(1.0)


func _physics_process(delta: float) -> void:
	_time += delta
	for i in _walkers.size():
		var w := _walkers[i]
		if limp_after > 0.0 and w.mech_id == "light_02" and _time >= limp_after and not w.is_leg_destroyed("left"):
			w.set_leg_destroyed("left", true)
		_progress[i] = _closest_s(w.global_position, _progress[i])
		var aim := _point_at(_progress[i] + LOOKAHEAD)
		var to := aim - w.global_position
		to.y = 0.0
		var speed := cruise_speed
		if w.mech_id == "light_01" and run_speed > 0.0 and _progress[i] > RUN_FROM and _progress[i] < RUN_TO:
			speed = run_speed
		w.desired_velocity = to.normalized() * speed
	_place_camera(delta)
	if _debug != null:
		_draw_debug()


func _spawn(id: String, s: float) -> void:
	var w := MechWalker.new()
	w.name = id
	w.ground = _ground
	if id == "light_01":
		w.max_speed = 22.0
		w.acceleration = 8.0
	var p := _point_at(s)
	var ahead := _point_at(s + 1.0) - p
	w.position = Vector3(p.x, 0.0, p.z)
	w.rotation.y = atan2(-ahead.x, -ahead.z)
	add_child(w)
	w.setup_from_id(id)
	_walkers.append(w)
	_progress.append(s)


# Stadium loop: +x along z = 0 across the ramp, turn, back along z = -2R.
func _build_path() -> void:
	var pts := PackedVector3Array()
	var n := 48
	for i in n + 1:
		pts.append(Vector3(lerpf(STRAIGHT_START, STRAIGHT_END, float(i) / n), 0, 0))
	for i in range(1, n):
		var a := PI * float(i) / n
		pts.append(Vector3(STRAIGHT_END + RADIUS * sin(a), 0, -RADIUS + RADIUS * cos(a)))
	for i in n + 1:
		pts.append(Vector3(lerpf(STRAIGHT_END, STRAIGHT_START, float(i) / n), 0, -2.0 * RADIUS))
	for i in range(1, n + 1):
		var a := PI * float(i) / n
		pts.append(Vector3(STRAIGHT_START - RADIUS * sin(a), 0, -RADIUS - RADIUS * cos(a)))
	_path = pts
	_path_s.resize(pts.size())
	var s := 0.0
	for i in pts.size():
		if i > 0:
			s += pts[i].distance_to(pts[i - 1])
		_path_s[i] = s


func _loop_length() -> float:
	return _path_s[_path_s.size() - 1]


func _point_at(s: float) -> Vector3:
	s = fposmod(s, _loop_length())
	var i := _path_s.bsearch(s)
	i = clampi(i, 1, _path.size() - 1)
	var t := inverse_lerp(_path_s[i - 1], _path_s[i], s)
	return _path[i - 1].lerp(_path[i], t)


func _closest_s(p: Vector3, near: float) -> float:
	var best := near
	var best_d := INF
	var s := near - 3.0
	while s < near + 8.0:
		var q := _point_at(s)
		var d := Vector2(q.x - p.x, q.z - p.z).length()
		if d < best_d:
			best_d = d
			best = s
		s += 0.25
	return best


func _build_ground() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x0 := -40.0
	var z0 := -50.0
	var step := 1.0
	var nx := 210
	var nz := 80
	for iz in nz:
		for ix in nx:
			var quad := [Vector2(ix, iz), Vector2(ix + 1, iz), Vector2(ix + 1, iz + 1), Vector2(ix, iz + 1)]
			var v: Array[Vector3] = []
			for q in quad:
				var x: float = x0 + q.x * step
				var z: float = z0 + q.y * step
				v.append(Vector3(x, _ground.height_at(x, z), z))
			for k in [0, 1, 2, 0, 2, 3]:
				st.set_uv(Vector2(v[k].x, v[k].z) / 4.0)
				st.add_vertex(v[k])
	st.generate_normals()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _checker_texture()
	mat.roughness = 0.9
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var mi := MeshInstance3D.new()
	mi.name = "Ground"
	mi.mesh = mesh
	mi.material_override = mat
	add_child(mi)


# 4 m tiles with a thin line every metre, so foot slip is easy to see.
func _checker_texture() -> ImageTexture:
	var px := 128
	var img := Image.create(px, px, true, Image.FORMAT_RGB8)
	for y in px:
		for x in px:
			var tile := ((x * 2 / px) + (y * 2 / px)) % 2
			var c := Color(0.24, 0.26, 0.27) if tile == 0 else Color(0.30, 0.32, 0.33)
			if x % (px / 4) == 0 or y % (px / 4) == 0:
				c = c.darkened(0.25)
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _focus_walker() -> MechWalker:
	for w in _walkers:
		if w.mech_id == focus:
			return w
	return _walkers[0]


func _place_camera(delta: float) -> void:
	var w := _focus_walker()
	var target := w.global_position + Vector3(0, 3.6, 0)
	if view == "overview":
		_camera.global_position = Vector3(12, 38, 26)
		_camera.look_at(Vector3(12, 0, -10))
		return
	_cam_yaw = lerp_angle(_cam_yaw, w.rotation.y, clampf(delta * 1.2, 0.0, 1.0))
	var offset := Vector3(-10.0, 5.0, -11.0)
	if view == "side":
		offset = Vector3(-17.0, 1.0, -1.0)
	var want := target + Basis(Vector3.UP, _cam_yaw) * offset
	_cam_pos = want if delta >= 1.0 else _cam_pos.lerp(want, clampf(delta * 10.0, 0.0, 1.0))
	_camera.global_position = _cam_pos
	_camera.look_at(target)


func _draw_debug() -> void:
	var im := _debug.mesh as ImmediateMesh
	im.clear_surfaces()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for w in _walkers:
		for side in MechWalker.SIDES:
			var hip := (w.foot_node(side).get_parent().get_parent() as Node3D).global_position
			var knee := (w.foot_node(side).get_parent() as Node3D).global_position
			var ankle := w.foot_node(side).global_position
			for pair in [[hip, knee], [knee, ankle], [ankle, w.foot_point(side)]]:
				im.surface_add_vertex(pair[0])
				im.surface_add_vertex(pair[1])
	im.surface_end()
