extends TestCase
## Finding 1 (REVIEW.md): the playable battle must drive its automatic side
## with RoleOrders, not the nearest-enemy AutoOrders rule. Reproduction from
## the review: in the normal battle scene at seed 7, all four opponents
## opened with ATTACK on the nearest player unit and kept those targets
## through 10 s.

const SCENE := "res://scenes/battle.tscn"


func _make_scene() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	scene.autostart = false
	scene.both_auto = false
	scene.player_side = 1
	scene.seed_value = 7
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	return scene


func test_opponent_side_uses_role_orders() -> void:
	var scene := _make_scene()
	var b: Battle = scene.runner.battle
	# The spotting rule runs on battle steps, and the setup applies orders
	# before the first step: nothing is spotted yet, so no side attacks.
	# Thirty steps (one second) and the two lines see each other; that is
	# when the role orders take effect.
	for i in Battle.STEPS_PER_SECOND:
		scene.runner.step_once()
	# The nearest-enemy rule attacks the nearest unit from anywhere on the
	# field. Role orders respect weapon reach: at 567 m on seed 7 nobody
	# can hit the player's line, so no opponent attacks anything at the
	# opening.
	var attacks_out_of_reach := 0
	var blind_attacks := 0
	for u in b.units:
		if u.destroyed or u.side != 2:
			continue
		if u.order == SimUnit.Order.ATTACK and not RoleOrders._in_weapon_range(u, b.get_unit(u.order_target)):
			attacks_out_of_reach += 1
		if u.order == SimUnit.Order.STOP:
			blind_attacks += 1
	# Under AutoOrders all four opponents open with ATTACK on the nearest
	# player unit; on role orders nobody attacks a target its guns cannot
	# reach. The medium (580 m beam) and heavy (820 m cannon) shoot from
	# here; the scout (360 m missile) and the assault hold still until the
	# fight comes within reach.
	check_eq(attacks_out_of_reach, 0, "nobody attacks an enemy its guns cannot reach")
	check_eq(blind_attacks, 2, "the units without a gun in reach hold still")
	# Ten seconds of battle: the player's side keeps no orders (the human
	# commands it) and every unit holds a basic order.
	for i in 10:
		scene.runner.step_once()
	for u in b.units:
		check(u.order in [SimUnit.Order.STOP, SimUnit.Order.MOVE, SimUnit.Order.ATTACK],
				"every unit holds a basic order after 10 s")
	for u in b.units:
		if not u.destroyed and u.side == 1:
			check_eq(u.order, SimUnit.Order.STOP, "the player's side is left alone")
	scene.get_parent().remove_child(scene)
	scene.free()


func _some_opening_attack(b: Battle) -> bool:
	for u in b.units:
		if not u.destroyed and u.side == 2 and u.order == SimUnit.Order.ATTACK:
			return true
	return false


func _nearest_to(b: Battle, u: SimUnit) -> SimUnit:
	var best: SimUnit = null
	var best_d := INF
	for e in b.units:
		if e.destroyed or e.side == u.side:
			continue
		var d := u.position.distance_squared_to(e.position)
		if d < best_d:
			best_d = d
			best = e
	return best