extends TestCase
## The full path: menu -> setup (side one, seed 11) -> battle runs to its
## end -> the summary scene takes over -> Play again starts a battle with a
## different seed. One test, so the chain cannot be half-built.
## Every scene is freed at the end: a leftover battle keeps its terrain
## collider in the shared physics space, which later UI tests would raycast
## against.

const MENU_SCENE := "res://scenes/main_menu.tscn"


func test_menu_setup_battle_summary_play_again() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu: Control = (load(MENU_SCENE) as PackedScene).instantiate()
	tree.root.add_child(menu)
	menu.open_setup(1)
	await tree.process_frame
	var setup: Control = tree.current_scene
	check(setup != null and setup.player_side == 1, "setup open for side one")
	if setup == null:
		_cleanup(tree, [menu, setup])
		return
	setup.find_child("SeedField", true, false).text = "11"
	setup.call("_start")
	await tree.process_frame
	var battle: Node = tree.current_scene
	check(battle != null and battle.get("runner") != null, "battle started from the setup")
	if battle == null or battle.get("runner") == null:
		_cleanup(tree, [menu, setup, battle])
		return
	check_eq(battle.seed_value, 11, "the chosen seed reached the battle")
	battle.runner.running = false
	battle.runner.advance(BattleRunner.MAX_SECONDS)
	await tree.process_frame
	await tree.process_frame
	var summary: Node = tree.current_scene
	check(summary != null and summary.get("result") != null, "the summary took over: %s" % str(summary))
	if summary == null:
		_cleanup(tree, [menu, setup, battle])
		return
	var labels: Array = []
	for l in summary.find_children("*", "Label", true, false):
		labels.append(l.text)
	check(not "\n".join(labels).is_empty(), "the summary shows content")
	var buttons: Array = summary.find_children("*", "Button", true, false)
	check_eq(buttons.size(), 3, "three buttons")
	if buttons.size() != 3:
		_cleanup(tree, [menu, setup, battle, summary])
		return
	buttons[0].pressed.emit()  # Play again: same setup, a new seed
	await tree.process_frame
	var battle2: Node = tree.current_scene
	check(battle2 != null and battle2.get("runner") != null, "the next battle started")
	if battle2 != null and battle2.get("runner") != null:
		check_eq(battle2.player_side, 1, "same side")
		# Review finding 4: the new seed differs from the one just fought.
		# (Retry-safe: only fails when the draw happens to equal 11.)
		check(battle2.seed_value != 11, "play again used a new seed, got %d" % battle2.seed_value)
		# Stop it before freeing: a running battle that finishes during a
		# later test would swap the scene under that test.
		battle2.runner.running = false
		_cleanup(tree, [menu, setup, battle, summary, battle2])
		return
	_cleanup(tree, [menu, setup, battle, summary, battle2])


func _cleanup(tree: SceneTree, nodes: Array) -> void:
	await tree.process_frame
	for n in nodes:
		if is_instance_valid(n) and n.get_parent() != null:
			n.get_parent().remove_child(n)
		if is_instance_valid(n):
			n.free()
	tree.current_scene = null
	await tree.process_frame