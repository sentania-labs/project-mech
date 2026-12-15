extends TestCase
## Finding 1 (REVIEW.md): the computer opponent of a real single-player
## battle runs RoleOrders, for its own side only. Proof: the battle scene's
## opponent moves exactly as a battle driven by RoleOrders.apply(b, 2) at the
## same cadence, on the same ground and seed, and differs from the old
## nearest-enemy rule; the player's side is never ordered.

const SCENE := "res://scenes/battle.tscn"
const SECONDS := 40


func test_single_player_opponent_is_role_orders() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	scene.autostart = false
	scene.both_auto = false
	scene.player_side = 1
	scene.seed_value = 7
	tree.root.add_child(scene)
	scene.start()
	var runner: BattleRunner = scene.runner
	runner.running = false
	check_eq(runner.auto_sides, [2] as Array[int], "the computer drives side two only")
	var game: Battle = runner.battle
	# The same battle by hand: same seed, ground and deployment, RoleOrders
	# for side two once a second, as BattleRunner documents.
	var data := preload("res://data/loader.gd").load_all()
	var role := Battle.new(7, data.weapons, runner.ground)
	Deployment.deploy(role, data.units)
	RoleOrders.apply(role, 2)
	# And with the old rule, to show the difference is visible here.
	var old := Battle.new(7, data.weapons, runner.ground)
	Deployment.deploy(old, data.units)
	var same := true
	var differs_from_old := false
	for s in SECONDS:
		for i in Battle.STEPS_PER_SECOND:
			runner.step_once()
			role.step()
			old.step()
			if role.step_count % Battle.STEPS_PER_SECOND == 0:
				RoleOrders.apply(role, 2)
				_nearest_enemy_orders(old, 2)
		for k in game.units.size():
			var g := game.units[k]
			var r := role.units[k]
			if g.move_order != r.move_order or g.order_target != r.order_target \
					or g.position.distance_to(r.position) > 1e-6:
				same = false
			if g.side == 2 and g.position.distance_to(old.units[k].position) > 1.0:
				differs_from_old = true
			if g.side == 1:
				check(g.move_order == SimUnit.Move.NONE and not g.has_target(), "the player's side gets no orders")
	check(same, "the opponent's orders and moves match RoleOrders step for step")
	check(differs_from_old, "and differ from the nearest-enemy rule")
	scene.get_parent().remove_child(scene)
	scene.free()


## The rule the playable opponent used before: attack the nearest spotted
## enemy (sim/auto_orders.gd), one side only.
static func _nearest_enemy_orders(b: Battle, side: int) -> void:
	for u in b.units:
		if u.destroyed or u.side != side:
			continue
		var e := AutoOrders.nearest_enemy(b, u)
		if e != null and (not u.has_target() or u.order_target != e.id):
			b.order_attack(u, e)
