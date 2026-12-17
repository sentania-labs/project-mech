extends RefCounted
## A scripted 2 v 2 fight with the fixture mechs, for the determinism test and
## for reading the event log. The battle fires the weapons itself; this script
## only gives the orders (one of them late).

const F = preload("res://tests/sim/sim_fixtures.gd")

static func setup(seed_value: int) -> Battle:
	var b := F.battle(seed_value)
	var fast := F.mech_def()
	fast["id"] = "scout"
	fast["top_speed"] = 14.0
	fast["weapon_mounts"] = [  # engage range 90 m
		{"weapon_id": "scout_gun", "location": "arm_left"},
		{"weapon_id": "scout_gun", "location": "arm_right"},
	]
	var b1 := b.add_unit(F.mech_def(), 1, Vector2(-20, 200), 0.0)       # faces -Z
	var b2 := b.add_unit(fast, 1, Vector2(20, 200), 0.0)
	var r1 := b.add_unit(F.mech_def(), 2, Vector2(-20, -200), PI)       # faces +Z
	var r2 := b.add_unit(fast, 2, Vector2(60, -200), PI)
	b.order_attack(b1, r1)
	b.order_attack(b2, r2)
	b.order_attack(r1, b2)
	# r2 goes round the flank first; it is told to attack later. It holds
	# fire on the way: the torso's reach would otherwise give it shots of
	# opportunity at the fight it walks past.
	b.order_move(r2, Vector2(160, 0))
	b.order_hold_fire(r2, true)
	return b

## Run to the end (one side gone or `max_seconds`) and return every event.
static func run(seed_value: int, max_seconds: float = 120.0) -> Array:
	var b := setup(seed_value)
	var all: Array = []
	var steps := int(max_seconds * Battle.STEPS_PER_SECOND)
	# Units under attack orders; red-2 joins at 20 s. A unit only stands idle
	# (and keeps the scripted pause) until then.
	var fighting := {0: true, 1: true, 2: true}
	for i in steps:
		b.step()
		if b.step_count == 20 * Battle.STEPS_PER_SECOND:
			b.order_attack(b.units[3], b.units[0])
			b.order_hold_fire(b.units[3], false)
			fighting[3] = true
		# A fighter left idle by its target's death takes the nearest enemy.
		for u in b.units:
			if fighting.has(u.id) and not u.destroyed and (u.move_order == SimUnit.Move.NONE and not u.has_target()):
				var e := AutoOrders.nearest_enemy(b, u)
				if e != null:
					b.order_attack(u, e)
		all.append_array(b.take_events())
		if side_alive(b, 1) == 0 or side_alive(b, 2) == 0:
			break
	return all

static func side_alive(b: Battle, side: int) -> int:
	var n := 0
	for u in b.units:
		if u.side == side and not u.destroyed:
			n += 1
	return n
