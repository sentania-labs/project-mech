class_name TerrainGround
extends Ground
## Samples the same triangle planes used by the battlefield mesh and collision.

const BATTLEFIELD := preload("res://terrain/battlefield_heightmap.res")

var _heightmap: TerrainHeightmap


func _init(heightmap: TerrainHeightmap = BATTLEFIELD) -> void:
	_heightmap = heightmap


func height_at(x: float, z: float) -> float:
	return _surface(_heightmap.grid_position(x, z)).y


func slope_at(x: float, z: float) -> float:
	var surface := _surface(_heightmap.grid_position(x, z))
	var rise := Vector2(surface.x, surface.z).length()
	return rad_to_deg(atan(rise / _heightmap.spacing))


func water_depth_at(x: float, z: float) -> float:
	var grid := _heightmap.grid_position(x, z)
	var last := float(_heightmap.side - 1)
	if grid.x < 0.0 or grid.y < 0.0 or grid.x > last or grid.y > last:
		return 0.0
	return maxf(0.0, _heightmap.water_level - _surface(grid).y)


## Returns grid-step rises along x and z, with the interpolated height in y.
func _surface(grid: Vector2) -> Vector3:
	var last := float(_heightmap.side - 1)
	grid = grid.clamp(Vector2.ZERO, Vector2.ONE * last)
	var column := mini(floori(grid.x), _heightmap.side - 2)
	var row := mini(floori(grid.y), _heightmap.side - 2)
	var offset := grid - Vector2(column, row)
	var east := _heightmap.at(column + 1, row)
	var south := _heightmap.at(column, row + 1)
	if offset.x + offset.y <= 1.0:
		var corner := _heightmap.at(column, row)
		var rise := Vector2(east - corner, south - corner)
		return Vector3(rise.x, corner + rise.dot(offset), rise.y)
	var corner := _heightmap.at(column + 1, row + 1)
	var rise := Vector2(corner - south, corner - east)
	return Vector3(rise.x, corner + rise.dot(offset - Vector2.ONE), rise.y)
