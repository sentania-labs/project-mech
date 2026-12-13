extends TestCase

const REQUIRED_PARTS := [
	"pelvis", "torso", "arm_left_upper", "arm_left_lower",
	"arm_right_upper", "arm_right_lower", "leg_left_upper", "leg_left_lower",
	"leg_left_foot", "leg_right_upper", "leg_right_lower", "leg_right_foot",
]


func test_light_01_parts() -> void:
	_check_model("light_01")


func test_light_02_parts() -> void:
	_check_model("light_02")


func _check_model(id: String) -> void:
	var folder := "res://mechs/" + id + "/"
	var layout: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder + "parts.json"))
	check(layout is Dictionary and layout.get("parts") is Array, "%s parts.json is invalid" % id)
	var model_scene := load(folder + id + ".glb") as PackedScene
	check(model_scene != null, "%s GLB failed to import" % id)
	if not failures.is_empty():
		return

	var model := model_scene.instantiate() as Node3D
	check(model != null, "%s GLB has no Node3D root" % id)
	if model == null:
		return

	var meshes: Dictionary = {}
	if model is MeshInstance3D:
		meshes[String(model.name)] = model
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var part_name := String(node.name)
		check(not meshes.has(part_name), "duplicate mesh %s" % part_name)
		meshes[part_name] = node

	var names: Array[String] = []
	for part in layout.parts:
		var part_name: String = part.name
		check(part_name not in names, "duplicate part entry %s" % part_name)
		names.append(part_name)
		var mesh := meshes.get(part_name) as MeshInstance3D
		check(mesh != null and mesh.mesh != null, "missing mesh %s" % part_name)
		if mesh == null:
			continue
		var parent := mesh.get_parent()
		var parent_name: Variant = null
		if parent != null and (parent != model or model is MeshInstance3D):
			parent_name = String(parent.name)
		check_eq(parent_name, part.parent, "%s parent" % part_name)

		var pivot := Vector3(part.pivot[0], part.pivot[1], part.pivot[2])
		var world_transform := mesh.transform
		var ancestor := parent as Node3D
		while ancestor != null:
			world_transform = ancestor.transform * world_transform
			ancestor = ancestor.get_parent() as Node3D
		check(world_transform.origin.distance_to(pivot) < 0.0001,
				"%s pivot expected %s, got %s" % [part_name, pivot, world_transform.origin])

	for part_name in REQUIRED_PARTS:
		check(part_name in names, "missing part entry %s" % part_name)
	for part_name in names:
		check(part_name in REQUIRED_PARTS or part_name == "head", "unknown part %s" % part_name)
	check_eq(meshes.size(), names.size(), "%s mesh count" % id)
	model.free()
