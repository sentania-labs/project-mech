extends TestCase
## The after-battle summary: the runner records what the sim recorded (the
## summary numbers equal a replay of the same seed); the summary scene shows
## them and its buttons swap scenes.

const SUMMARY_SCENE := "res://scenes/battle_summary.tscn"
const MENU_SCENE := "res://scenes/main_menu.tscn"
const BATTLE_SCENE := "res://scenes/battle.tscn"


func _free(node) -> void:
	if node != null and is_instance_valid(node) and node.get_parent() != null:
		node.get_parent().remove_child(node)
	if node != null and is_instance_valid(node):
		node.free()


## Run a fixed-seed battle on the real terrain to its end with auto orders on
## both sides, replaying its events, so the test can compare the runner's
## per-unit stats with what the sim itself recorded.
func _run_battle(seed_value: int) -> Dictionary:
	var data := preload("res://data/loader.gd").load_all()
	check(data.errors.is_empty(), "data loads: %s" % [data.errors])
	var ground := TerrainGround.new()
	var b := Battle.new(seed_value, data.weapons, ground)
	Deployment.deploy(b, data.units)
	var dealt := {}
	var taken := {}
	var kills_by_source := {}
	while true:
		AutoOrders.apply(b) if b.step_count % Battle.STEPS_PER_SECOND == 0 else null
		b.step()
		for e in b.take_events():
			if e.type != "hit":
				continue
			dealt[int(e.source)] = float(dealt.get(int(e.source), 0.0)) + float(e.damage)
			taken[int(e.unit)] = float(taken.get(int(e.unit), 0.0)) + float(e.damage)
			var u := b.get_unit(int(e.unit))
			if u != null and u.destroyed:
				kills_by_source[int(e.source)] = int(kills_by_source.get(int(e.source), 0)) + 1
		var one := 0
		var two := 0
		for u in b.units:
			if not u.destroyed:
				if u.side == 1:
					one += 1
				else:
					two += 1
		if b.step_count > 30 * BattleRunner.MAX_SECONDS:
			break
		if (one == 0 or two == 0) and b.shots.is_empty():
			break
	return {"battle": b, "dealt": dealt, "taken": taken, "kills": kills_by_source}


func test_runner_stats_equal_what_the_sim_recorded() -> void:
	var seed_value := 11
	var expected := _run_battle(seed_value)
	var b: Battle = expected["battle"]
	var runner := BattleRunner.new()
	check(runner.setup(seed_value, [1, 2], TerrainGround.new()), "runner setup")
	runner.running = false
	runner.advance(BattleRunner.MAX_SECONDS)
	check(runner.is_finished(), "battle finished")
	var stats: Array = runner.result.get("stats", [])
	check_eq(stats.size(), 8, "one record per unit")
	var total_dealt := 0.0
	var total_kills := 0
	for s in stats:
		var id := int(s.id)
		check_eq(int(round(float(s.dealt))), int(round(float(expected["dealt"].get(id, 0.0)))), "%s dealt" % s.name)
		check_eq(int(round(float(s.taken))), int(round(float(expected["taken"].get(id, 0.0)))), "%s taken" % s.name)
		check_eq(int(s.kills), int(expected["kills"].get(id, 0)), "%s kills" % s.name)
		check_eq(int(s.lost), b.get_unit(id).destroyed_parts.size(), "%s locations lost" % s.name)
		check_eq(s.survived, not b.get_unit(id).destroyed, "%s survived" % s.name)
		total_dealt += float(s.dealt)
		total_kills += int(s.kills)
	check(total_dealt > 0.0, "damage was dealt in the battle")
	check(total_kills > 0 or int(runner.result.winner) == 0, "kills recorded where units died")
	runner.free()


func test_summary_scene_shows_the_result() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var runner := BattleRunner.new()
	check(runner.setup(5, [1, 2], TerrainGround.new()), "setup")
	runner.running = false
	runner.advance(BattleRunner.MAX_SECONDS)
	check(runner.is_finished(), "finished")
	var host: Node = (load(SUMMARY_SCENE) as PackedScene).instantiate()
	host.result = runner.result
	tree.root.add_child(host)
	var texts: Array = []
	for l in host.find_children("*", "Label", true, false):
		texts.append(l.text)
	var joined := "\n".join(texts)
	var winner := int(runner.result.winner)
	if winner == 0:
		check("DRAW" in joined, "draw shown")
	else:
		check(("%s wins" % ResultPanel.side_name(winner).to_upper()) in joined, "winner shown")
	check("Battle length" in joined, "battle length shown")
	for name in ["Silt Kite", "Deep Kiln", "Vault Meridian"]:
		check(name in joined, "mech %s listed" % name)
	for heading in ["DEALT", "TAKEN", "LOST", "KILLS", "STATUS"]:
		check(heading in joined, "column %s" % heading)
	for b in host.find_children("*", "Button", true, false):
		check(b.text in ["Play again", "Same battle again", "Back to start"], "button %s" % b.text)
	_free(host)
	runner.free()


func test_summary_buttons_swap_scenes() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var host: Node = (load(SUMMARY_SCENE) as PackedScene).instantiate()
	tree.root.add_child(host)
	await tree.process_frame
	var buttons: Array = host.find_children("*", "Button", true, false)
	check_eq(buttons.size(), 3, "three buttons")
	buttons[2].pressed.emit()  # Back to start
	await tree.process_frame
	var current: Node = tree.current_scene
	var scene_script: String = current.get_script().resource_path if current != null and current.get_script() != null else ""
	check_eq(scene_script, "res://game/main_menu.gd", "back to start")
	_free(current)
	_free(host)
	tree.current_scene = null


## A LAN joiner's summary: the replica never steps, so the screen shows the
## winner and battle length only, with a single "Back to start" button that
## says goodbye (lan.leave()) and frees the kept battle scene with it.
func test_lan_joiner_summary_shows_only_back_to_start() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var runner := BattleRunner.new()
	check(runner.setup(5, [1, 2], TerrainGround.new()), "setup")
	runner.running = false
	runner.advance(BattleRunner.MAX_SECONDS)
	check(runner.is_finished(), "finished")
	# A stub battle scene the summary keeps (as a LAN battle would be kept).
	var kept := Node3D.new()
	kept.name = "KeptBattle"
	tree.root.add_child(kept)
	# leave() only closes the (empty) multiplayer peer; watch it with a
	# subclass instead.
	var watcher := LanLeaveWatcher.new()
	var left := [false]
	watcher.left.connect(func() -> void: left[0] = true)
	var host: Node = (load(SUMMARY_SCENE) as PackedScene).instantiate()
	host.result = runner.result
	host.lan = watcher
	host.joiner = true
	host.battle = kept
	tree.root.add_child(host)
	await tree.process_frame
	var texts: Array = []
	for l in host.find_children("*", "Label", true, false):
		texts.append(l.text)
	var joined := "\n".join(texts)
	var winner := int(runner.result.winner)
	if winner == 0:
		check("DRAW" in joined, "draw shown")
	else:
		check(("%s wins" % ResultPanel.side_name(winner).to_upper()) in joined, "winner shown")
	check("Battle length" in joined, "battle length shown")
	check("DEALT" not in joined, "no stat columns for the joiner")
	check("Silt Kite" not in joined, "no mech list for the joiner")
	var buttons: Array = host.find_children("*", "Button", true, false)
	check_eq(buttons.size(), 1, "one button only")
	check_eq(buttons[0].text, "Back to start", "the only button")
	buttons[0].pressed.emit()
	await tree.process_frame
	check(left[0], "lan.leave() called before going back")
	check(not is_instance_valid(kept), "the kept battle scene was freed")
	var current: Node = tree.current_scene
	var scene_script: String = current.get_script().resource_path if current != null and current.get_script() != null else ""
	check_eq(scene_script, "res://game/main_menu.gd", "back to start")
	_free(current)
	_free(host)
	watcher.free()
	runner.free()
	tree.current_scene = null


class LanLeaveWatcher extends LanPeer:
	signal left
	func leave() -> void:
		left.emit()


## Review finding 2: a LAN host's summary may offer the replay buttons, but
## replaying must call lan.leave() first (main's Enter path left the
## session). The joiner stays limited to "Back to start".
func test_lan_host_replay_leaves_the_game_first() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var runner := BattleRunner.new()
	check(runner.setup(5, [1, 2], TerrainGround.new()), "setup")
	runner.running = false
	runner.advance(BattleRunner.MAX_SECONDS)
	check(runner.is_finished(), "finished")
	var kept := Node3D.new()
	kept.name = "KeptBattle"
	tree.root.add_child(kept)
	var watcher := LanLeaveWatcher.new()
	var left := [false]
	watcher.left.connect(func() -> void: left[0] = true)
	var host: Node = (load(SUMMARY_SCENE) as PackedScene).instantiate()
	host.result = runner.result
	host.lan = watcher
	host.joiner = false  # the host
	host.battle = kept
	host.battle_scene = "res://scenes/battle.tscn"
	tree.root.add_child(host)
	await tree.process_frame
	var buttons: Array = host.find_children("*", "Button", true, false)
	check_eq(buttons.size(), 3, "the host keeps all three buttons")
	if buttons.size() != 3:
		_free(host)
		watcher.free()
		runner.free()
		return
	buttons[0].pressed.emit()  # Play again
	await tree.process_frame
	check(left[0], "lan.leave() called before replaying")
	check(not is_instance_valid(kept), "the kept battle scene was freed")
	var current: Node = tree.current_scene
	check(current != null and current.get("runner") != null, "a solo battle started")
	if current != null and current.get("runner") != null:
		current.runner.running = false
	_free(current)
	_free(host)
	watcher.free()
	runner.free()
	tree.current_scene = null
