extends TestCase

const Generator := preload("res://terrain/generate_heightmap.gd")
const Battlefield := preload("res://terrain/battlefield.tscn")
const SimFixtures := preload("res://tests/sim/sim_fixtures.gd")
const DataLoader := preload("res://data/loader.gd")


func test_height_matches_grid_samples_and_edges() -> void:
	var map := TerrainGround.BATTLEFIELD
	var ground := TerrainGround.new()
	var extent := map.half_extent()
	for sample in [Vector2i(0, 0), Vector2i(44, 85), Vector2i(123, 111),
			Vector2i(156, 54), Vector2i(200, 0), Vector2i(200, 200)]:
		var world: Vector2 = Vector2(sample) * map.spacing - Vector2.ONE * extent
		check(is_equal_approx(ground.height_at(world.x, world.y), map.at(sample.x, sample.y)),
				"Height at sample %s" % str(sample))
	check_eq(ground.height_at(extent + 20.0, extent), ground.height_at(extent, extent),
			"Height clamps to the edge")
	check_eq(ground.water_depth_at(extent + 20.0, extent), 0.0, "Dry beyond the grid")


func test_height_interpolates_both_triangle_planes() -> void:
	var map := TerrainHeightmap.new()
	map.side = 2
	map.spacing = 10.0
	map.heights = PackedFloat32Array([0.0, 10.0, 20.0, 0.0])
	var ground := TerrainGround.new(map)
	check_eq(ground.height_at(-2.5, -2.5), 7.5, "Northwest triangle")
	check_eq(ground.height_at(2.5, 2.5), 7.5, "Southeast triangle")
	check_eq(ground.height_at(0.0, 0.0), 15.0, "Shared diagonal")
	check(is_equal_approx(ground.slope_at(-2.5, -2.5), rad_to_deg(atan(sqrt(5.0)))),
			"Slope follows the triangle gradient in degrees")


func test_ridge_is_steeper_than_flat_ground() -> void:
	var ground := TerrainGround.new()
	var ridge := ground.slope_at(-220.0, -83.0)
	var flat := ground.slope_at(28.0, 300.0)
	check(ridge > 25.0 and flat < 12.0, "Ridge %.2f°, flat %.2f°" % [ridge, flat])


func test_lake_river_and_hill_depths() -> void:
	var ground := TerrainGround.new()
	check(ground.water_depth_at(115.0, 53.0) > 8.0, "Lake has a deep basin")
	var ford := ground.water_depth_at(77.0, -235.0)
	check(ford > 0.4 and ford < 2.0, "River crossing is shallow (%.2f m)" % ford)
	check_eq(ground.water_depth_at(-278.0, -80.0), 0.0, "Ridge crest is dry")


func test_mech_wades_across_river() -> void:
	var ground := TerrainGround.new()
	var battle := SimFixtures.battle(1, ground)
	var start := Vector2(42, -235)
	var finish := Vector2(115, -235)
	var unit := battle.add_unit(SimFixtures.mech_def(), 1, start, -PI / 2.0)
	battle.order_move(unit, finish)
	var deepest := 0.0
	for step in 20 * Battle.STEPS_PER_SECOND:
		battle.step()
		deepest = maxf(deepest, ground.water_depth_at(unit.position.x, unit.position.y))
	check_eq(ground.water_depth_at(start.x, start.y), 0.0, "Starts on a dry bank")
	check(deepest > 0.4, "Wades through the channel")
	check(unit.position.distance_to(finish) <= Battle.ARRIVE_RADIUS, "Reaches the far bank")
	check_eq(ground.water_depth_at(unit.position.x, unit.position.y), 0.0, "Ends on dry land")


func test_real_mech_slows_on_hill_and_in_river() -> void:
	var data := DataLoader.load_all()
	var definition: Dictionary = data.units.get("light_01", {})
	if definition.is_empty():
		check(false, "Could not load light_01: %s" % [data.errors])
		return
	var ground := TerrainGround.new()
	var battle := Battle.new(1, data.weapons, ground)
	# Head east across the western ridge, its foot, and the northern river.
	var start := Vector2(-400, -160)
	var finish := Vector2(122, -160)
	var unit := battle.add_unit(definition, 1, start, SimUnit.heading_toward(finish - start))
	if unit == null:
		check(false, "Battle rejected the loaded light_01 definition")
		return
	battle.order_move(unit, finish)
	var flat_speed := 0.0
	var hill_speed := 0.0
	var river_speed := 0.0
	for step in 50 * Battle.STEPS_PER_SECOND:
		# The step uses terrain at the unit's starting position.
		var point := unit.position
		var slope := ground.slope_at(point.x, point.y)
		var depth := ground.water_depth_at(point.x, point.y)
		battle.step()
		if (unit.move_order == SimUnit.Move.NONE and not unit.has_target()):
			break
		if depth == 0.0 and slope <= 3.0:
			flat_speed = maxf(flat_speed, unit.speed)
		elif depth == 0.0 and slope >= 25.0:
			hill_speed = maxf(hill_speed, unit.speed)
		elif depth >= 0.8 and slope <= 5.0:
			# A nearly level bed isolates wading from the effect of slope.
			river_speed = maxf(river_speed, unit.speed)
	check(flat_speed > 0.9 * unit.max_speed, "Dry flat speed %.2f m/s" % flat_speed)
	check(hill_speed > 0.0 and hill_speed < 0.85 * flat_speed,
			"Dry hill %.2f m/s versus dry flat %.2f m/s" % [hill_speed, flat_speed])
	check(river_speed > 0.0 and river_speed < 0.85 * flat_speed,
			"Wet riverbed %.2f m/s versus dry flat %.2f m/s" % [river_speed, flat_speed])
	check(unit.position.distance_to(finish) <= Battle.ARRIVE_RADIUS, "Reached the far bank")
	check_eq(ground.water_depth_at(unit.position.x, unit.position.y), 0.0, "Ended on dry ground")


func test_generation_matches_checked_in_seed() -> void:
	var first := Generator.generate(Generator.DEFAULT_SEED)
	var second := Generator.generate(Generator.DEFAULT_SEED)
	var other_seed := Generator.generate(Generator.DEFAULT_SEED + 1)
	var saved := TerrainGround.BATTLEFIELD
	check(first.heights == second.heights, "The same seed yields identical samples")
	check(first.heights != other_seed.heights, "Changing the seed changes the samples")
	check(first.heights == saved.heights, "The default seed reproduces the saved resource")
	check_eq(first.side, saved.side, "Grid size")
	check_eq(first.spacing, saved.spacing, "Sample spacing")
	check_eq(first.water_level, saved.water_level, "Water plane height")


func test_collision_matches_ground_queries() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var field := Battlefield.instantiate() as Node3D
	tree.root.add_child(field)
	await tree.physics_frame
	await tree.physics_frame
	var ground := TerrainGround.new()
	var space := field.get_world_3d().direct_space_state
	for point in [Vector2(-218.8, -83.7), Vector2(-217.0, -81.0), Vector2(114.4, 53.2)]:
		var ray := PhysicsRayQueryParameters3D.create(Vector3(point.x, 120.0, point.y),
				Vector3(point.x, -30.0, point.y))
		var hit := space.intersect_ray(ray)
		check(not hit.is_empty(), "Terrain collision at %s" % str(point))
		if not hit.is_empty():
			check(absf(hit.position.y - ground.height_at(point.x, point.y)) < 0.002,
					"Collision height matches ground at %s" % str(point))
	field.queue_free()
