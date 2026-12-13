extends Node3D

## Select a capture angle with MECH_REVIEW_VIEW or press 1 through 7.
## The same scene works in the editor play window and the capture tool.
const VIEWS := {
	"front": Vector3(0, 0.15, -1),
	"side": Vector3(1, 0.15, 0),
	"back": Vector3(0, 0.15, 1),
	"overview": Vector3(-0.85, 0.84, -1),
	"pose": Vector3(-1, 0.74, -1),
	"pose-back": Vector3(1, 0.44, 1),
	"top": Vector3(0, 1, 0.001),
}

@export var height: float = 8.0
@export var overview_framing: float = 1.29

@onready var _model: Node3D = $Model
@onready var _camera: Camera3D = $Camera3D
@onready var _parts: Array[Node] = _model.find_children("*", "MeshInstance3D", true, false)


func _ready() -> void:
	if DisplayServer.get_name() != "headless":
		_use_matte_textures()
	var view := OS.get_environment("MECH_REVIEW_VIEW")
	show_view(view if VIEWS.has(view) else "overview")


func _use_matte_textures() -> void:
	for node in _parts:
		var part := node as MeshInstance3D
		for surface in part.mesh.get_surface_count():
			var material := part.get_active_material(surface) as StandardMaterial3D
			if material != null and material.albedo_texture != null:
				var matte := material.duplicate() as StandardMaterial3D
				matte.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
				part.set_surface_override_material(surface, matte)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode >= KEY_1 and key.keycode <= KEY_7:
		show_view(String(VIEWS.keys()[key.keycode - KEY_1]))


func joint_names() -> Array[String]:
	var names: Array[String] = []
	for part in _parts:
		if part.name != &"pelvis":
			names.append(String(part.name))
	return names


func show_joint(joint: String, angle: float, rear: bool) -> void:
	_reset_pose()
	var part := _model.find_child(joint, true, false) as Node3D
	_rotate_joint(part, angle)
	_plant_pose()
	var side := -1.0 if "_left" in joint else 1.0
	var direction := Vector3(side, 0.20, 0.85 if rear else -0.85)
	_set_camera(part.global_position, direction, height * 0.475)


func _set_camera(target: Vector3, direction: Vector3, size: float) -> void:
	_camera.size = size
	_camera.position = target + direction.normalized() * height * 3.125
	_camera.look_at(target)


func _reset_pose() -> void:
	_model.position.y = 0.0
	for node in _parts:
		var part := node as Node3D
		part.rotation = Vector3.ZERO


func _rotate_joint(part: Node3D, angle: float) -> void:
	var axis := Vector3.UP if part.name in [&"torso", &"head"] else Vector3.RIGHT
	part.rotation = axis * deg_to_rad(angle)


func _plant_pose() -> void:
	var lowest := INF
	for node in _parts:
		var part := node as MeshInstance3D
		for surface in part.mesh.get_surface_count():
			var vertices: PackedVector3Array = part.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			for vertex in vertices:
				lowest = minf(lowest, (part.global_transform * vertex).y)
	_model.position.y -= lowest


func show_view(view: String) -> void:
	_reset_pose()
	var framing := overview_framing if view == "overview" else 1.29
	if view.begins_with("pose"):
		framing = 1.50
		for node in _parts:
			var part := node as Node3D
			var part_name := String(part.name)
			if part_name == "pelvis":
				continue
			var backwards := part_name in [
				"head", "arm_left_lower", "arm_right_lower", "leg_left_upper",
				"leg_left_foot", "leg_right_lower",
			]
			_rotate_joint(part, -30.0 if backwards else 30.0)
		_plant_pose()
	_set_camera(Vector3(0.0, height * 0.53, 0.0), VIEWS[view], height * framing)
