extends Node3D

## Select a capture angle with MECH_REVIEW_VIEW or press 1 through 6.
## The same scene works in the editor play window and the capture tool.
const VIEWS := {
	"front": Vector3(0, 0.15, -1),
	"side": Vector3(1, 0.15, 0),
	"back": Vector3(0, 0.15, 1),
	"overview": Vector3(-0.85, 0.84, -1),
	"pose": Vector3(-1, 0.74, -1),
	"pose-back": Vector3(1, 0.44, 1),
}

@export var height: float = 8.0

@onready var _model: Node3D = $Model
@onready var _camera: Camera3D = $Camera3D


func _ready() -> void:
	var view := OS.get_environment("MECH_REVIEW_VIEW")
	_set_view(view if VIEWS.has(view) else "overview")


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode >= KEY_1 and key.keycode <= KEY_6:
		_set_view(String(VIEWS.keys()[key.keycode - KEY_1]))


func _set_view(view: String) -> void:
	var target := Vector3(0.0, height * 0.5, 0.0)
	var direction: Vector3 = VIEWS[view]
	_camera.size = height * 1.29
	_camera.position = target + direction.normalized() * 25.0
	_camera.look_at(target)
	var posed := view.begins_with("pose")
	_model.position.y = 0.0
	var parts := _model.find_children("*", "MeshInstance3D", true, false)
	for mesh in parts:
		var part := String(mesh.name)
		if part == "pelvis":
			continue
		var sign_of_angle := -1.0 if ("_left" in part or "_lower" in part or "_foot" in part) else 1.0
		var angle := deg_to_rad(30.0) * sign_of_angle if posed else 0.0
		var axis := Vector3.UP if part in ["torso", "head"] else Vector3.RIGHT
		mesh.rotation = axis * angle
	if posed:
		var lowest := INF
		for node in parts:
			var part := node as MeshInstance3D
			for surface in part.mesh.get_surface_count():
				var vertices: PackedVector3Array = part.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
				for vertex in vertices:
					lowest = minf(lowest, (part.global_transform * vertex).y)
		_model.position.y -= lowest
