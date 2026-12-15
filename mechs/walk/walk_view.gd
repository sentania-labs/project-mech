extends Node3D
## One mech walking a straight line over flat checkered ground, with a camera
## close enough to see arms, torso and feet. For captures and for looking at
## the gait of any of the eight models.
##
## Environment (for tools/capture_video.sh mechs/walk/walk_view.tscn ...):
##   WALK_VIEW_MECH      mech id (default light_01)
##   WALK_VIEW_SPEED     cruise speed in m/s (default 3.0)
##   WALK_VIEW_RUN       run speed in m/s, used from WALK_VIEW_RUN_AT on (default 0 = never)
##   WALK_VIEW_RUN_AT    seconds before the run starts (default 4)
##   WALK_VIEW_CAM       three_quarter (default) | front | top (feet only) | side
##                       | wide (high, behind and to the right: the walker and
##                       a WALK_VIEW_TWIST enemy on its left both in view)
##   WALK_VIEW_SEED      seed for the walker's scan (default 1)
##   WALK_VIEW_AIM       "from-to" seconds during which the torso and arms are
##                       held as if aiming (default none)
##   WALK_VIEW_TURN      degrees per second of steady turning (default 0)
##   WALK_VIEW_TWIST     degrees of torso twist against the heading (+ = left,
##                       the simulation's SimUnit.torso_twist): the torso and
##                       arms aim there for the whole walk, and an enemy model
##                       (WALK_VIEW_ENEMY, default medium_02) stands on that
##                       bearing, kept there as the walker goes, as if it were
##                       walking past it. For checking a wide twist for
##                       clipping (default none)

@export var mech_id := "light_01"
@export var cruise_speed := 3.0
@export var run_speed := 0.0
@export var run_at := 4.0
@export var cam := "three_quarter"
@export var scan_seed := 1
@export var turn_deg := 0.0

var _walker: MechWalker
var _ground := Ground.new()
var _time := 0.0
var _height := 8.0
var _aim_from := INF
var _aim_to := INF
var _cam_pos := Vector3.ZERO
var _label: Label
var _twist := NAN
var _enemy: Node3D

@onready var _camera: Camera3D = $Camera3D


func _ready() -> void:
	mech_id = _env("WALK_VIEW_MECH", mech_id)
	cruise_speed = float(_env("WALK_VIEW_SPEED", str(cruise_speed)))
	run_speed = float(_env("WALK_VIEW_RUN", str(run_speed)))
	run_at = float(_env("WALK_VIEW_RUN_AT", str(run_at)))
	cam = _env("WALK_VIEW_CAM", cam)
	scan_seed = int(_env("WALK_VIEW_SEED", str(scan_seed)))
	turn_deg = float(_env("WALK_VIEW_TURN", str(turn_deg)))
	var aim := _env("WALK_VIEW_AIM", "")
	if aim.contains("-"):
		_aim_from = float(aim.get_slice("-", 0))
		_aim_to = float(aim.get_slice("-", 1))
	if OS.has_environment("WALK_VIEW_TWIST"):
		_twist = deg_to_rad(float(_env("WALK_VIEW_TWIST", "0")))
	_build_ground()
	_walker = MechWalker.new()
	_walker.name = mech_id
	_walker.ground = _ground
	_walker.max_speed = maxf(cruise_speed, run_speed) + 1.0
	_walker.acceleration = 4.0
	if "scan_seed" in _walker:
		_walker.set("scan_seed", scan_seed)
	add_child(_walker)
	_walker.setup_from_id(mech_id)
	var layout: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://mechs/%s/parts.json" % mech_id))
	MechDisplay.scale_gait(_walker, MechDisplay.leg_length(layout))
	# Arms that carry a weapon swing less, as in the battle.
	var data: Dictionary = preload("res://data/loader.gd").load_all()
	if data.units.has(mech_id):
		for side in MechDisplay.armed_arm_sides(data.units[mech_id]):
			_walker.set_arm_swing_scale(side, MechWalker.ARMED_ARM_SWING)
	_height = _model_height()
	if is_finite(_twist):
		_walker.set_torso_aim_yaw(_twist)
		var enemy_id := _env("WALK_VIEW_ENEMY", "medium_02")
		_enemy = (load(MechDisplay.model_path(enemy_id)) as PackedScene).instantiate() as Node3D
		add_child(_enemy)
	if cam == "top":
		# Only the feet, so the view down shows which way they point.
		for m in _walker.find_children("*", "MeshInstance3D", true, false):
			if not String(m.name).ends_with("_foot"):
				(m as MeshInstance3D).layers = 2
		_camera.cull_mask = 1
	var layer := CanvasLayer.new()
	_label = Label.new()
	_label.position = Vector2(16, 12)
	_label.add_theme_font_size_override("font_size", 22)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	layer.add_child(_label)
	add_child(layer)
	_place_camera(1.0)


func _env(key: String, fallback: String) -> String:
	return OS.get_environment(key) if OS.has_environment(key) else fallback


func _physics_process(delta: float) -> void:
	_time += delta
	var speed := cruise_speed
	if run_speed > 0.0 and _time >= run_at:
		speed = run_speed
	var yaw := deg_to_rad(turn_deg) * _time
	_walker.desired_velocity = Vector3(-sin(yaw), 0.0, -cos(yaw)) * speed
	var aiming := (_time >= _aim_from and _time < _aim_to) or is_finite(_twist)
	if _enemy != null:
		var bearing := _walker.rotation.y + _twist
		var dir := Vector3(-sin(bearing), 0.0, -cos(bearing))
		_enemy.global_position = _walker.global_position + dir * _height * 2.2
		_enemy.rotation.y = bearing + PI  # facing the walker
	if _walker.has_method("set_torso_aiming"):
		_walker.call("set_torso_aiming", aiming)
		for side in MechWalker.SIDES:
			_walker.call("set_arm_aiming", side, aiming)
	_label.text = "%s  %.1f m/s%s%s" % [mech_id, _walker.ground_speed(), "  AIMING" if aiming else "",
		"  twist %.0f deg" % rad_to_deg(_twist) if is_finite(_twist) else ""]
	_place_camera(delta)


func _model_height() -> float:
	var top := 0.0
	for m in _walker.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		var box := mi.get_aabb()
		for i in 8:
			top = maxf(top, (mi.global_transform * box.get_endpoint(i)).y)
	return top


func _place_camera(delta: float) -> void:
	var b := Basis(Vector3.UP, _walker.rotation.y)
	# Models are not centred on their origin: look at the pelvis line.
	var p := _walker.global_position + b * Vector3(_walker.pelvis_node().position.x, 0.0, 0.0)
	var h := _height
	var target := p + Vector3.UP * h * 0.55
	var want: Vector3
	match cam:
		"front":
			target = p + Vector3.UP * h * 0.22
			want = p + b * Vector3(0.0, h * 0.28, -h * 1.15)
		"top":
			target = p + Vector3.UP * 0.0
			want = p + Vector3(0.0, h * float(_env("WALK_VIEW_TOP_H", "1.1")), 0.0) + b * Vector3(0.0, 0.0, 0.01)
		"side":
			want = p + b * Vector3(-h * 1.5, h * 0.45, 0.0)
		"wide":
			target = p + b * Vector3(-h * 0.9, h * 0.35, -h * 0.4)
			want = p + b * Vector3(h * 1.3, h * 1.5, h * 2.4)
		_:
			target = p + Vector3.UP * h * 0.45
			want = p + b * Vector3(-h * 1.05, h * 0.55, -h * 1.05)
	_cam_pos = want if delta >= 1.0 else _cam_pos.lerp(want, clampf(delta * 6.0, 0.0, 1.0))
	_camera.global_position = _cam_pos
	if cam == "top":
		_camera.look_at(target, b * Vector3.FORWARD)
	else:
		_camera.look_at(target)


func _build_ground() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(600, 600)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _checker_texture()
	mat.uv1_scale = Vector3(150, 150, 1)
	mat.roughness = 0.9
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var mi := MeshInstance3D.new()
	mi.name = "Ground"
	mi.mesh = plane
	mi.material_override = mat
	add_child(mi)


# 4 m tiles with a line every metre, so foot direction and slip are easy to see.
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
