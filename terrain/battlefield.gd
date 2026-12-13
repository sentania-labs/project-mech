extends Node3D
## Builds the display meshes and collision from the shared, metre-scale grid.

@export var heightmap: TerrainHeightmap

@onready var _land: MeshInstance3D = $Land
@onready var _water: MeshInstance3D = $Water
@onready var _collision: CollisionShape3D = $GroundBody/CollisionShape3D


func _ready() -> void:
	var side := heightmap.side
	var spacing := heightmap.spacing
	var extent := heightmap.half_extent()
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	vertices.resize(side * side)
	normals.resize(side * side)
	for row in range(side):
		for column in range(side):
			var index := row * side + column
			vertices[index] = Vector3(column * spacing - extent, heightmap.at(column, row),
					row * spacing - extent)
			normals[index] = _vertex_normal(column, row)
			if column < side - 1 and row < side - 1:
				var east := index + 1
				var south := index + side
				# Split each square along the diagonal from east to south, as in TerrainGround.
				indices.append_array([index, east, south, east, south + 1, south])
	(_land.material_override as ShaderMaterial).set_shader_parameter("water_level",
			heightmap.water_level)
	_land.mesh = _make_mesh(vertices, normals, indices)
	_collision.shape = _land.mesh.create_trimesh_shape()
	_water.mesh = _make_water(vertices, indices, heightmap.water_level)


func _vertex_normal(column: int, row: int) -> Vector3:
	var last := heightmap.side - 1
	var west := maxi(0, column - 1)
	var east := mini(last, column + 1)
	var north := maxi(0, row - 1)
	var south := mini(last, row + 1)
	var rise_x := heightmap.at(east, row) - heightmap.at(west, row)
	var rise_z := heightmap.at(column, south) - heightmap.at(column, north)
	return Vector3(-rise_x / ((east - west) * heightmap.spacing), 1.0,
			-rise_z / ((south - north) * heightmap.spacing)).normalized()


func _make_water(ground: PackedVector3Array, faces: PackedInt32Array, level: float) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var depths := PackedVector2Array()
	var water_index := PackedInt32Array()
	water_index.resize(ground.size())
	water_index.fill(-1)
	for face in range(0, faces.size(), 3):
		if minf(ground[faces[face]].y, minf(ground[faces[face + 1]].y,
				ground[faces[face + 2]].y)) >= level:
			continue
		for i in range(face, face + 3):
			var index := faces[i]
			if water_index[index] == -1:
				var point := ground[index]
				water_index[index] = vertices.size()
				vertices.append(Vector3(point.x, level, point.z))
				normals.append(Vector3.UP)
				depths.append(Vector2(level - point.y, 0.0))
			indices.append(water_index[index])
	if indices.is_empty():
		return null
	return _make_mesh(vertices, normals, indices, depths)


func _make_mesh(vertices: PackedVector3Array, normals: PackedVector3Array,
		indices: PackedInt32Array, uvs: PackedVector2Array = PackedVector2Array()) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	if not uvs.is_empty():
		arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
