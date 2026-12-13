extends TestCase
## The start screen has the expected buttons and can start a battle.


func test_menu_has_expected_buttons() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu: Node = (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
	tree.root.add_child(menu)
	var texts: Array = []
	for b in menu.find_children("*", "Button", true, false):
		texts.append(b.text)
	check_eq(texts, ["Play as side one", "Play as side two", "Watch automatic battle", "LAN game", "Sound", "Quit"], "buttons")
	menu.get_parent().remove_child(menu)
	menu.free()


func test_side_two_starts_battle_for_side_two() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu: Node = (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
	tree.root.add_child(menu)
	menu.start_battle(2, false)
	var battle: Node = tree.current_scene
	check(battle != null and battle.get("runner") != null, "battle started")
	if battle != null and battle.get("runner") != null:
		check_eq(battle.player_side, 2, "player side")
		check(not battle.both_auto, "not auto")
		battle.runner.running = false
	var auto_menu: Node = (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
	tree.root.add_child(auto_menu)
	auto_menu.start_battle(1, true)
	var auto_battle: Node = tree.current_scene
	check(auto_battle.both_auto, "auto battle")
	for n in [menu, auto_menu, battle, auto_battle]:
		if is_instance_valid(n) and n.get_parent() != null:
			n.get_parent().remove_child(n)
		if is_instance_valid(n):
			n.free()
	tree.current_scene = null
