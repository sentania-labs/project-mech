extends TestCase

const Review = preload("res://tools/art/mech_review.gd")
const REQUIRED_PARTS := [
	"pelvis", "torso", "arm_left_upper", "arm_left_lower",
	"arm_right_upper", "arm_right_lower", "leg_left_upper", "leg_left_lower",
	"leg_left_foot", "leg_right_upper", "leg_right_lower", "leg_right_foot",
]
const LOCATIONS := ["head", "torso", "arm_left", "arm_right", "leg_left", "leg_right"]
const FLOOR_TOLERANCE := 0.001
# Meshes are in metres. Weld split normals/UVs at 0.1 mm and allow small
# seams up to 1.5% of the mech's height between components.
const WELD_GRID := 0.0001
const ISLAND_GAP_RATIO := 0.015
const HEIGHT_RANGES := {
	"light": Vector2(7.0, 9.0),
	"medium": Vector2(9.0, 12.0),
	"heavy": Vector2(12.0, 16.0),
	"assault": Vector2(16.0, 22.0),
}


func test_light_01_parts() -> void:
	_check_model("light_01")


func test_light_02_parts() -> void:
	_check_model("light_02")


func test_medium_01_parts() -> void:
	_check_model("medium_01")


func test_medium_02_parts() -> void:
	_check_model("medium_02")


func test_heavy_01_parts() -> void:
	_check_model("heavy_01")


func test_heavy_02_parts() -> void:
	_check_model("heavy_02")


func test_assault_01_parts() -> void:
	_check_model("assault_01")


func test_assault_02_parts() -> void:
	_check_model("assault_02")


func test_island_distance() -> void:
	var faces := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0),
		Vector3(1.04, 0, 0), Vector3(1.10, 0, 0), Vector3(1.04, 0.06, 0),
		Vector3(4, 0, 0), Vector3(5, 0, 0), Vector3(4, 1, 0),
	])
	check_eq(_loose_islands(faces, 0.05), 1, "close seam stays connected and distant triangle fails")


func _check_model(id: String) -> void:
	var folder := "res://mechs/" + id + "/"
	var layout: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder + "parts.json"))
	check(layout is Dictionary and layout.get("parts") is Array, "%s parts.json is invalid" % id)
	var glb_path := folder + id + ".glb"
	var glb := FileAccess.open(glb_path, FileAccess.READ)
	check(glb != null and glb.get_length() < 10_000_000, "%s GLB exceeds 10 MB or is missing" % id)
	var model_scene := load(glb_path) as PackedScene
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
	var model_lowest := INF
	var model_highest := -INF
	for part in layout.parts:
		var part_name: String = part.name
		check(part.get("location") in LOCATIONS, "%s has an invalid damage location" % part_name)
		check(part_name not in names, "duplicate part entry %s" % part_name)
		names.append(part_name)
		var mesh := meshes.get(part_name) as MeshInstance3D
		check(mesh != null and mesh.mesh != null, "missing mesh %s" % part_name)
		if mesh == null or mesh.mesh == null:
			continue
		check(mesh.rotation.is_zero_approx(), "%s rest rotation must be identity" % part_name)
		check(mesh.scale.is_equal_approx(Vector3.ONE), "%s rest scale must be identity" % part_name)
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
		var lowest := INF
		var highest := -INF
		for surface in mesh.mesh.get_surface_count():
			var vertices: PackedVector3Array = mesh.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			for vertex in vertices:
				var y := (world_transform * vertex).y
				lowest = minf(lowest, y)
				highest = maxf(highest, y)
		model_lowest = minf(model_lowest, lowest)
		model_highest = maxf(model_highest, highest)
		if part_name.ends_with("_foot"):
			check(absf(lowest) < FLOOR_TOLERANCE,
					"%s sole is at y=%f instead of y=0" % [part_name, lowest])

	var height := model_highest - model_lowest
	var weight_class := id.get_slice("_", 0)
	var height_range: Vector2 = HEIGHT_RANGES[weight_class]
	check(height >= height_range.x and height <= height_range.y,
			"%s height %f m is outside the %s class" % [id, height, weight_class])
	check(absf(model_lowest) < FLOOR_TOLERANCE, "%s geometry extends off the rest floor" % id)
	if weight_class != "light":
		for part_name in meshes:
			var part_mesh: Mesh = meshes[part_name].mesh
			var count := _loose_islands(part_mesh.get_faces(), height * ISLAND_GAP_RATIO)
			check_eq(count, 0, "%s %s disconnected islands" % [id, part_name])
		_check_review_sweep(folder + id + "_review.tscn", meshes.size() - 1)

	for part_name in REQUIRED_PARTS:
		check(part_name in names, "missing part entry %s" % part_name)
	for part_name in names:
		check(part_name in REQUIRED_PARTS or part_name == "head", "unknown part %s" % part_name)
	check_eq(meshes.size(), names.size(), "%s mesh count" % id)
	model.free()


func _check_review_sweep(path: String, expected_joints: int) -> void:
	var scene := load(path) as PackedScene
	check(scene != null, "%s review scene loads" % path)
	if scene == null:
		return
	var review := scene.instantiate() as Review
	check(review != null, "%s has the shared review script" % path)
	if review == null:
		return
	(Engine.get_main_loop() as SceneTree).root.add_child(review)
	var nodes := {}
	for joint: String in review.joint_names():
		nodes[joint] = review.find_child(joint, true, false) as Node3D
	check_eq(nodes.size(), expected_joints, "%s moving joints" % path)
	for joint: String in nodes:
		for angle in [-45.0, 45.0]:
			review.show_joint(joint, angle, false)
			for name: String in nodes:
				var node: Node3D = nodes[name]
				var axis := Vector3.UP if name in ["torso", "head"] else Vector3.RIGHT
				var expected := axis * deg_to_rad(angle) if name == joint else Vector3.ZERO
				check(node.rotation.is_equal_approx(expected), "%s isolated %s at %s°" % [path, joint, angle])
	review.free()


func _root_of(parents: PackedInt32Array, vertex: int) -> int:
	while parents[vertex] != vertex:
		parents[vertex] = parents[parents[vertex]]
		vertex = parents[vertex]
	return vertex


func _loose_islands(faces: PackedVector3Array, gap: float) -> int:
	var lookup := {}
	var points := PackedVector3Array()
	var parents := PackedInt32Array()
	var face_roots := PackedInt32Array()
	for face in range(0, faces.size(), 3):
		var anchor := -1
		for corner in range(face, face + 3):
			var point := faces[corner]
			var key := Vector3i((point / WELD_GRID).round())
			var index: int = lookup.get(key, -1)
			if index < 0:
				index = points.size()
				lookup[key] = index
				points.append(point)
				parents.append(index)
			var root := _root_of(parents, index)
			if anchor < 0:
				anchor = root
			else:
				parents[root] = anchor
		face_roots.append(anchor)

	var islands := {}
	var sizes := {}
	var main := -1
	for anchor in face_roots:
		var root := _root_of(parents, anchor)
		sizes[root] = int(sizes.get(root, 0)) + 1
		if sizes[root] > int(sizes.get(main, 0)):
			main = root
	for index in points.size():
		var root := _root_of(parents, index)
		if not islands.has(root):
			islands[root] = PackedVector3Array()
		islands[root].append(points[index])
	if islands.size() <= 1:
		return 0

	var grid := {}
	_add_to_grid(islands[main], gap, grid)
	islands.erase(main)
	while not islands.is_empty():
		var attached: Array[int] = []
		for root: int in islands:
			if _touches_grid(islands[root], gap, grid):
				attached.append(root)
		if attached.is_empty():
			break
		for root in attached:
			_add_to_grid(islands[root], gap, grid)
			islands.erase(root)
	return islands.size()


func _add_to_grid(points: PackedVector3Array, gap: float, grid: Dictionary) -> void:
	for point in points:
		var cell := Vector3i((point / gap).floor())
		if not grid.has(cell):
			grid[cell] = PackedVector3Array()
		grid[cell].append(point)


func _touches_grid(points: PackedVector3Array, gap: float, grid: Dictionary) -> bool:
	for point in points:
		var cell := Vector3i((point / gap).floor())
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in range(-1, 2):
					for neighbor: Vector3 in grid.get(cell + Vector3i(x, y, z), []):
						if point.distance_squared_to(neighbor) <= gap * gap:
							return true
	return false
