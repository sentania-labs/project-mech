extends TestCase
## Line of sight, spotting and indirect fire: the sim rules (tests/sim/
## test_los.gd) and the smallest display wiring, that enemy units appear
## only once the player's side has spotted them.

const SCENE := "res://scenes/battle.tscn"
const VIEW := Vector2i(1152, 648)

const DataLoader = preload("res://data/loader.gd")


func _make_scene(auto: bool, side: int = 1, seed_value: int = 7) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = VIEW
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	scene.autostart = false
	scene.both_auto = auto
	scene.player_side = side
	scene.seed_value = seed_value
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	return scene


func _free(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.get_parent().remove_child(node)
		node.free()


func _step(scene: Node, steps: int = 1) -> void:
	for i in steps:
		if scene.runner.is_finished():
			return
		scene.runner.step_once()
		scene._process(Battle.DT)


## Enemy mechs are hidden until the player's side spots them, and the
## minimap and unit picking follow the same rule.
func test_enemies_appear_only_once_spotted() -> void:
	var scene := _make_scene(true)
	var b: Battle = scene.runner.battle
	var enemy: SimUnit = null
	for u in b.units:
		if u.side != scene.player_side:
			enemy = u
			break
	check(enemy != null, "the scene has an enemy")
	var display: MechDisplay = scene.displays[enemy.id]
	check(not display.visible, "the unspotted enemy is hidden")
	check(not scene.view.is_spotted(enemy.id), "the view reports it unspotted")
	# Force a spot: put a friendly within sensor range with a clear line.
	var friend: SimUnit = null
	for u in b.units:
		if u.side == scene.player_side and not u.destroyed:
			friend = u
			break
	friend.position = enemy.position + Vector2(50.0, 0.0)
	_step(scene, 2)
	check(b.is_spotted(scene.player_side, enemy), "the side spots the enemy up close")
	_step(scene, 1)
	check(display.visible, "the spotted enemy is drawn")
	check(scene.view.is_spotted(enemy.id), "the view reports it spotted")
	_free(scene)


## Indirect weapons carry the accuracy penalty; direct weapons do not.
func test_indirect_flag_on_real_data() -> void:
	var weapons: Dictionary = DataLoader.load_all().weapons
	var indirect := 0
	for id in weapons:
		if bool(weapons[id].get("indirect", false)):
			indirect += 1
			check(String(weapons[id].kind) == "missile", "%s is indirect and a missile" % id)
	check_eq(indirect, 3, "the three missile racks fire indirectly")