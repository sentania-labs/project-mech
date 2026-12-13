extends TestCase
## Exact flow test copy.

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
		return
	setup.find_child("SeedField", true, false).text = "11"
	setup.call("_start")
	await tree.process_frame
	var battle: Node = tree.current_scene
	check(battle != null and battle.get("runner") != null, "battle started from the setup")
	if battle == null or battle.get("runner") == null:
		return
	check_eq(battle.seed_value, 11, "the chosen seed reached the battle")
	battle.runner.running = false
	battle.runner.advance(BattleRunner.MAX_SECONDS)
	await tree.process_frame
	await tree.process_frame
	var summary: Node = tree.current_scene
	check(summary != null and summary.get("result") != null, "the summary took over")
	if summary == null:
		return
	var buttons: Array = summary.find_children("*", "Button", true, false)
	check_eq(buttons.size(), 3, "three buttons")
	if buttons.size() != 3:
		return
	buttons[0].pressed.emit()
	await tree.process_frame
	var battle2: Node = tree.current_scene
	check(battle2 != null and battle2.get("runner") != null, "the next battle started")
	if battle2 != null and battle2.get("runner") != null:
		# Stop it before freeing: a running battle that finishes during a
		# later test would swap the scene under that test.
		battle2.runner.running = false
	await tree.process_frame
	for n in [menu, setup, battle, summary, battle2]:
		if is_instance_valid(n) and n.get_parent() != null:
			n.get_parent().remove_child(n)
		if is_instance_valid(n):
			n.free()
	tree.current_scene = null
	await tree.process_frame
