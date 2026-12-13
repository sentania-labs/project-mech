class_name TerrainHeightmap
extends Resource
## Square grid centered on the world origin, with x changing fastest.

@export var side := 201
@export var spacing := 5.0
@export var water_level := 0.0
@export var heights: PackedFloat32Array


func half_extent() -> float:
	return (side - 1) * spacing * 0.5


func grid_position(x: float, z: float) -> Vector2:
	return (Vector2(x, z) + Vector2.ONE * half_extent()) / spacing


func at(column: int, row: int) -> float:
	return heights[row * side + column]
