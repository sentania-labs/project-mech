extends TestCase

func test_arithmetic() -> void:
	check_eq(2 + 2, 4, "2+2")

func test_sandbox_scene_loads() -> void:
	var scene: PackedScene = load("res://scenes/sandbox.tscn")
	check(scene != null, "sandbox.tscn loads")
	var root := scene.instantiate()
	check(root.get_node_or_null("Box") != null, "sandbox has a Box")
	root.free()
