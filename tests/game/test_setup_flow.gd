extends TestCase
## The full path: menu -> setup (side one, seed 11) -> battle runs to its
## end -> the summary scene takes over -> Play again starts a battle with a
## different seed. One test, so the chain cannot be half-built.
## Every scene is freed at the end: a leftover battle keeps its terrain
## collider in the shared physics space, which later UI tests would raycast
## against.

const MENU_SCENE := "res://scenes/main_menu.tscn"

## This one test builds three battles and plays two to their end, about 9s
## of real work on a laptop and more on a loaded CI runner. It is slow, not
## stuck (nothing in the flow waits on a signal), so it gets a longer limit
## than the runner's 10s default (a loaded runner took 35-50s in testing).
var timeout_sec := 90.0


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
		# Review finding 4: "Play again" draws a fresh seed and keeps it,
		# even when the draw lands on the seed just fought.
		check(battle2.seed_value > 0, "the new battle has a seed: %d" % battle2.seed_value)
		var drawn: int = battle2.seed_value
		battle2.runner.running = false
		battle2.runner.advance(BattleRunner.MAX_SECONDS)
		await tree.process_frame
		await tree.process_frame
		var summary2: Node = tree.current_scene
		check(summary2 != null and summary2.get("result") != null, "the second summary appeared")
		if summary2 != null:
			var buttons2: Array = summary2.find_children("*", "Button", true, false)
			check_eq(buttons2.size(), 3, "the second summary has three buttons")
			if buttons2.size() == 3:
				buttons2[1].pressed.emit()  # Same battle again
				await tree.process_frame
				var battle3: Node = tree.current_scene
				check(battle3 != null and battle3.get("runner") != null,
					"same battle again started")
				if battle3 != null and battle3.get("runner") != null:
					# Review finding 4 (second half): it must replay the
					# battle just fought (its drawn seed), not the setup's
					# original 11; the shared setup kept the last draw.
					check_eq(battle3.seed_value, drawn,
						"same battle again replays the drawn seed %d, not the setup's" % drawn)
					battle3.runner.running = false
				_cleanup(tree, [menu, setup, battle, summary, battle2, summary2, battle3])
				return
		_cleanup(tree, [menu, setup, battle, summary, battle2, summary2])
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