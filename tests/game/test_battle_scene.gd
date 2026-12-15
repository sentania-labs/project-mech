extends TestCase
## The playable battle: scene, command sink, damage on the models, pending
## markers, and a full battle on the real terrain.

const SCENE := "res://scenes/battle.tscn"


func _make_scene(auto: bool = false) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	scene.autostart = false
	scene.both_auto = auto
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	return scene


func _free(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.get_parent().remove_child(node)
		node.free()


## Step the battle and draw it as a frame would, `seconds` of battle time.
## The runner's own _process is not driven (the frame cap would distort a
## fast-forward), so the battle clock's other listeners get the same delta:
## display walkers, weapon effects and falling wreckage.
func _play(scene: Node, seconds: float) -> void:
	for i in int(round(seconds * Battle.STEPS_PER_SECOND)):
		if scene.runner.is_finished():
			return
		scene.runner.step_once()
		scene._process(Battle.DT)
		scene.runner.clock_delta.emit(Battle.DT)


func test_scene_loads_and_steps_30_seconds() -> void:
	var scene := _make_scene()
	check(scene.runner.battle != null, "battle created")
	check_eq(scene.runner.battle.units.size(), 8, "units")
	check_eq(scene.displays.size(), 8, "one display per unit")
	var fired := [0]
	scene.runner.stepped.connect(func(events: Array[Dictionary]) -> void:
		for e in events:
			if e.type == "weapon_fired":
				fired[0] += 1)
	_play(scene, 30.0)
	check(absf(scene.runner.battle.time() - 30.0) < 0.01 or scene.runner.is_finished(),
		"30 s stepped, got %.2f" % scene.runner.battle.time())
	check(fired[0] > 0, "weapons fired in 30 s")
	# Every living unit's model stands where the battle says it is.
	for u in scene.runner.battle.units:
		var d: MechDisplay = scene.displays[u.id]
		if not u.destroyed:
			check(Vector2(d.position.x, d.position.z).distance_to(u.position) < 3.0, "%s placed" % u.definition.id)
			check(absf(d.position.y - scene.runner.ground.height_at(d.position.x, d.position.z)) < 0.01,
				"%s on the ground" % u.definition.id)
	_free(scene)


func test_units_start_on_dry_gentle_ground() -> void:
	var scene := _make_scene()
	for u in scene.runner.battle.units:
		check(Deployment.is_good_ground(scene.runner.ground, u.position),
			"%s starts on dry, gentle ground at %s" % [u.definition.id, u.position])
	_free(scene)


func test_side_two_option() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	scene.autostart = false
	scene.read_options(PackedStringArray(["--side=2", "--seed=11"]))
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	check_eq(scene.player_side, 2, "side")
	check_eq(scene.runner.auto_sides, [1] as Array[int], "side one on auto")
	for uid in scene.view.get_squad_ids():
		check_eq(scene.runner.battle.get_unit(uid).side, 2, "squad is side two")
	_free(scene)


func test_move_order_from_sink_moves_unit() -> void:
	var scene := _make_scene()
	# The sink is under test, not the opponent: with the computer opponent
	# firing, an opening hit can take the unit's leg and leave it crawling.
	scene.runner.auto_sides = [] as Array[int]
	var uid: int = scene.view.get_squad_ids()[0]
	var u: SimUnit = scene.runner.battle.get_unit(uid)
	var start := u.position
	var goal := start + Vector2(-60.0, 0.0)
	scene.sink.move([uid], Vector3(goal.x, 0.0, goal.y))
	check_eq(u.move_order, SimUnit.Move.GOTO, "order reached the battle")
	_play(scene, 5.0)
	check(u.position.distance_to(goal) < start.distance_to(goal) - 20.0,
		"unit moved toward goal: %s -> %s" % [start, u.position])
	# Enemy units do not take the player's orders.
	var enemy: SimUnit = null
	for e in scene.runner.battle.units:
		if e.side != scene.player_side:
			enemy = e
			break
	var before := enemy.move_point
	scene.sink.move([enemy.id], Vector3(0, 0, 0))
	check(enemy.move_order != SimUnit.Move.GOTO or enemy.move_point == before, "enemy ignored")
	_free(scene)


func test_destroyed_arm_comes_off_model() -> void:
	var scene := _make_scene()
	var u: SimUnit = null
	for v in scene.runner.battle.units:
		if MechDisplay.model_exists(String(v.definition.id)):
			u = v
			break
	check(u != null, "a unit with a model")
	if u == null:
		_free(scene)
		return
	var d: MechDisplay = scene.displays[u.id]
	check(d.model.find_child("arm_left_upper", true, false) != null, "arm present before")
	scene.runner.battle.damage_location(u, "arm_left", 1000.0)
	_play(scene, 1.0)
	check(u.is_part_destroyed("arm_left"), "arm destroyed in battle")
	check(d.model.find_child("arm_left_upper", true, false) == null, "upper arm gone from model")
	check(d.model.find_child("arm_left_lower", true, false) == null, "lower arm gone from model")
	check(d.model.find_child("arm_right_upper", true, false) != null, "other arm kept")
	check(scene.wreck_root.find_child("arm_left_upper", true, false) != null, "arm lies as wreckage")
	# A destroyed leg loses its lower leg and foot (they lie as wreckage); the
	# thigh stays as a stump and the walker limps, posing empty stand-ins.
	scene.runner.battle.damage_location(u, "leg_right", 1000.0)
	_play(scene, 0.5)
	check(d.model.find_child("leg_right_foot", true, false) == null, "foot came off")
	check(d.model.find_child("leg_right_lower", true, false) == null, "lower leg came off")
	check(d.model.find_child("leg_right_upper", true, false) != null, "thigh stump kept")
	check(scene.wreck_root.find_child("leg_right_foot", true, false) != null, "foot lies as wreckage")
	check(d.walker.is_leg_destroyed("right") and d.walker.is_limping(), "walker limps")
	var fallen := scene.wreck_root.find_child("leg_right_lower", true, false) as Node3D
	var at := fallen.global_position if fallen != null else Vector3.ZERO
	_play(scene, 1.0)
	check(fallen != null and fallen.global_position.distance_to(at) < 30.0, "the walker does not drag the fallen leg along")
	# Armour gone scorches the location's parts.
	scene.runner.battle.damage_location(u, "arm_right", u.armour["arm_right"])
	_play(scene, 0.1)
	var arm := d.model.find_child("arm_right_upper", true, false) as MeshInstance3D
	check(arm != null and arm.material_overlay != null, "armour-gone arm scorched")
	# A destroyed mech collapses and stays.
	scene.runner.battle.damage_location(u, "torso", 10000.0)
	_play(scene, 3.0)
	check(d.collapsed, "collapsed")
	check(d.body.global_basis.y.dot(Vector3.UP) < 0.5, "lying down")
	_free(scene)


## A part knocked off an UNSPOTTED enemy must not reveal it: the display does
## not detach the part at all while the unit stays hidden, and the moment the
## side spots it the part comes off as wreckage it.
func test_unspotted_enemy_detaches_nothing_until_spotted() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	scene.autostart = false
	scene.both_auto = true  # nobody commands: no auto orders can wander into sight
	scene.player_side = 1
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	var b: Battle = scene.runner.battle
	# A side-two unit with a model, parked out of side one's sensor range so
	# nothing spots it while it is damaged.
	var u: SimUnit = null
	for v in b.units:
		if v.side == 2 and MechDisplay.model_exists(String(v.definition.id)):
			u = v
			break
	check(u != null, "a side-two unit with a model")
	if u == null:
		_free(scene)
		return
	u.position = Vector2(0, 2000.0)
	b.spotted[1] = []
	check(not b.is_spotted(1, u), "the enemy starts unspotted")
	var d: MechDisplay = scene.displays[u.id]
	check(not d.visible, "the enemy is hidden")
	check(d.model.find_child("arm_left_upper", true, false) != null, "arm present before")
	b.damage_location(u, "arm_left", 1000.0)
	_play(scene, 1.0)
	check(not b.is_spotted(1, u), "the enemy is still unspotted after the damage")
	check(u.is_part_destroyed("arm_left"), "arm destroyed in battle")
	check(d.model.find_child("arm_left_upper", true, false) != null,
		"the hidden enemy keeps its arm on the model")
	check(scene.wreck_root.find_child("arm_left_upper", true, false) == null,
		"no wreckage reveals the hidden enemy")
	# Spot it: the part comes off now, as wreckage.
	var friend: SimUnit = null
	for v in b.units:
		if v.side == 1 and not v.destroyed:
			friend = v
			break
	friend.position = u.position + Vector2(50.0, 0.0)
	_play(scene, 0.2)
	check(b.is_spotted(1, u), "the side spots the enemy up close")
	check(d.model.find_child("arm_left_upper", true, false) == null, "arm came off once spotted")
	check(scene.wreck_root.find_child("arm_left_upper", true, false) != null,
		"the arm lies as wreckage once the enemy is visible")
	_free(scene)


func test_pending_marker_only_without_model() -> void:
	var scene := _make_scene()
	for u in scene.runner.battle.units:
		var d: MechDisplay = scene.displays[u.id]
		var has_glb := MechDisplay.model_exists(String(u.definition.id))
		check_eq(d.has_model, has_glb, "%s has_model" % u.definition.id)
		check_eq(d.body.find_child("PendingMarker", true, false) == null, has_glb, "%s pending marker" % u.definition.id)
	# A unit whose id has no model at all shows the marker with its name.
	var data := preload("res://data/loader.gd").load_all()
	var def: Dictionary = (data.units["light_01"] as Dictionary).duplicate(true)
	def["id"] = "no_such_mech_01"
	def["display_name"] = "Test Walker"
	var b := Battle.new(1, data.weapons)
	var u := b.add_unit(def, 1, Vector2.ZERO)
	var d := MechDisplay.new()
	scene.add_child(d)
	d.setup(u, b.ground, scene.wreck_root)
	check(not d.has_model, "no model")
	var label := d.body.find_child("PendingLabel", true, false) as Label3D
	check(label != null and "MODEL PENDING" in label.text and "Test Walker" in label.text,
		"pending label names the unit")
	var light := MechDisplay.new()
	scene.add_child(light)
	var u2 := b.add_unit(data.units["light_01"], 1, Vector2(50, 0))
	light.setup(u2, b.ground, scene.wreck_root)
	check(light.has_model and light.body.find_child("PendingMarker", true, false) == null, "light_01 has its model")
	_free(scene)


func test_auto_battle_on_terrain_reaches_result() -> void:
	var runner := BattleRunner.new()
	var both: Array[int] = [1, 2]
	check(runner.setup(3, both, TerrainGround.new()), "setup")
	runner.running = false
	var got := []
	runner.finished.connect(func(r: Dictionary) -> void: got.append(r))
	runner.advance(BattleRunner.MAX_SECONDS)
	check(runner.is_finished(), "battle finished")
	check_eq(got.size(), 1, "finished once")
	if not got.is_empty():
		check(int(got[0].winner) in [0, 1, 2], "winner")
		check(got[0].reason != "time limit", "decided before the time limit: %s" % got[0].reason)
		var alive := 0
		for u in runner.battle.units:
			if not u.destroyed:
				alive += 1
		check_eq((got[0].survivors as Array).size(), alive, "survivors listed")
	runner.free()


func test_models_walk_with_the_walker() -> void:
	var scene := _make_scene(true)
	var walkers := 0
	for u in scene.runner.battle.units:
		var d: MechDisplay = scene.displays[u.id]
		check_eq(d.walker != null, d.has_model, "%s walker iff model" % u.definition.id)
		if d.walker != null:
			walkers += 1
	check(walkers > 0, "some unit walks")
	var steps := {}
	for uid in scene.displays:
		var d: MechDisplay = scene.displays[uid]
		if d.walker != null:
			steps[uid] = d.walker.step_count("left") + d.walker.step_count("right")
	_play(scene, 6.0)
	for uid in steps:
		var d: MechDisplay = scene.displays[uid]
		var u: SimUnit = scene.runner.battle.get_unit(uid)
		var now: int = d.walker.step_count("left") + d.walker.step_count("right")
		if not u.destroyed:
			check(now > steps[uid] + 2, "%s took steps (%d -> %d)" % [u.definition.id, steps[uid], now])
			for side in ["left", "right"]:
				if d.walker.is_planted(side):
					var p: Vector3 = d.walker.foot_point(side)
					check(absf(p.y - scene.runner.ground.height_at(p.x, p.z)) < 0.3, "%s %s foot on ground" % [u.definition.id, side])
	_free(scene)
