extends SceneTree
## Regenerate with godot --headless --path . --script res://terrain/generate_heightmap.gd

const DEFAULT_SEED := 65231
const OUTPUT := "res://terrain/battlefield_heightmap.res"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 1 or (args.size() == 1 and not args[0].is_valid_int()):
		printerr("Usage: generate_heightmap.gd [-- <integer seed>]")
		quit(1)
		return
	var seed_value := DEFAULT_SEED if args.is_empty() else args[0].to_int()
	var result := ResourceSaver.save(generate(seed_value), OUTPUT, ResourceSaver.FLAG_COMPRESS)
	if result == OK:
		print("Saved %s (seed %d)" % [OUTPUT, seed_value])
	else:
		printerr("Could not save %s: %s" % [OUTPUT, error_string(result)])
	quit(0 if result == OK else 1)


static func generate(seed_value: int) -> TerrainHeightmap:
	var map := TerrainHeightmap.new()
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	noise.frequency = 0.010
	map.heights.resize(map.side * map.side)
	var extent := map.half_extent()
	for row in range(map.side):
		var z := row * map.spacing - extent
		for column in range(map.side):
			var x := column * map.spacing - extent
			map.heights[row * map.side + column] = _elevation(x, z, noise)
	return map


static func _elevation(x: float, z: float, noise: FastNoiseLite) -> float:
	var detail := noise.get_noise_2d(x, z)
	var broad := noise.get_noise_2d(x * 0.34 + 459.0, z * 0.34 - 322.0)
	var height := 15.0 + 11.0 * broad + 5.0 * detail

	# The western ridge has two crests and a low saddle towards the north.
	var crest_x := -244.0 + 37.0 * sin(z * 0.009) + 11.0 * sin(z * 0.026)
	var along_ridge := 65.0 * exp(-pow((z + 80.0) / 160.0, 2.0))
	along_ridge += 59.0 * exp(-pow((z + 321.0) / 103.0, 2.0))
	var ridge := along_ridge * exp(-pow((x - crest_x) / 74.0, 2.0))
	var folds := noise.get_noise_2d(x * 1.42 - 278.0, z * 0.62 + 478.0)
	height += ridge * (1.0 + 0.23 * detail + 0.15 * folds)
	height += _hill(x, z, -333.0, 230.0, 113.0, 125.0, 48.0)
	height += _hill(x, z, -150.0, 327.0, 102.0, 88.0, 28.0)
	height += _hill(x, z, 340.0, -240.0, 105.0, 175.0, 58.0)
	height += _hill(x, z, 351.0, 225.0, 102.0, 115.0, 36.0)
	height += _hill(x, z, -21.0, -340.0, 108.0, 117.0, 22.0)

	# Uneven banks and a broad shelf enclose a deeper lake basin.
	var lake_point := Vector2(x - 115.0, z - 53.0).rotated(0.29)
	var lake_distance := Vector2(lake_point.x / 151.0, lake_point.y / 116.0).length()
	lake_distance = maxf(0.0, lake_distance + 0.16 * broad + 0.13 * detail)
	var lake_bed := -12.5 + 12.5 * pow(lake_distance, 1.8)
	var lake_blend := 1.0 - smoothstep(1.06, 1.78, lake_distance)
	var lake_cut := lerpf(height, minf(height, lake_bed), lake_blend)

	# A meandering channel stays shallow even where it crosses the map edge.
	var river_z := z - 53.0
	var river_x := 128.0 + 0.14 * river_z
	river_x += 51.0 * sin(river_z * 0.009) + 23.0 * sin(river_z * 0.019)
	river_x += 10.0 * sin((z + 235.0) * 0.027) + 12.0 * sin((z + 235.0) * 0.013)
	var mouth := 1.0 - smoothstep(0.04, 0.30, absf(lake_distance - 1.0))
	var river_half_width := 25.0 + 5.0 * sin(river_z * 0.021) + 9.0 * mouth
	var river_distance := absf(x - river_x) / river_half_width
	var bank_height := 5.4 * river_distance * river_distance / (1.0 + 0.72 * river_distance)
	var river_bed := -1.25 + 0.35 * detail + bank_height
	var river_blend := 1.0 - smoothstep(0.94, 5.1, river_distance)
	var river_cut := lerpf(height, minf(height, river_bed), river_blend)

	# Round the bank where the two cuts meet. The blend is local to the mouths.
	var blend_range := 6.0 * mouth * (1.0 - smoothstep(0.9, 1.65, river_distance))
	var surface_height := minf(lake_cut, river_cut)
	if blend_range > 0.0:
		var overlap := maxf(0.0, blend_range - absf(lake_cut - river_cut))
		surface_height -= 0.25 * overlap * overlap / blend_range
	return surface_height


static func _hill(x: float, z: float, cx: float, cz: float, rx: float, rz: float,
		amplitude: float) -> float:
	return amplitude * exp(-pow((x - cx) / rx, 2.0) - pow((z - cz) / rz, 2.0))
