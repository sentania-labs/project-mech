extends RefCounted
## A scripted 2 v 2 fight for the determinism test and for reading the event
## log. Weapons are faked here (fixed damage, 1 shot per weapon per second,
## hit chance from the battle's generator); real firing belongs to another task.

const F = preload("res://tests/sim/sim_fixtures.gd")

static func setup(seed_value: int) -> Battle:
	var b := Battle.new(seed_value)
	var fast := F.mech_def()
	fast["id"] = "scout"
	fast["max_speed"] = 14.0
	fast["engage_range"] = 90.0
	var b1 := b.add_unit(F.mech_def(), 1, Vector2(-20, 200), 0.0)       # faces -Z
	var b2 := b.add_unit(fast, 1, Vector2(20, 200), 0.0)
	var r1 := b.add_unit(F.mech_def(), 2, Vector2(-20, -200), PI)       # faces +Z
	var r2 := b.add_unit(fast, 2, Vector2(60, -200), PI)
	b.order_attack(b1, r1)
	b.order_attack(b2, r2)
	b.order_attack(r1, b2)
	# r2 goes round the flank first; it is told to attack later.
	b.order_move(r2, Vector2(160, 0))
	return b

## Run to the end (one side gone or `max_seconds`) and return every event.
static func run(seed_value: int, max_seconds: float = 120.0) -> Array:
	var b := setup(seed_value)
	var all: Array = []
	var steps := int(max_seconds * Battle.STEPS_PER_SECOND)
	for i in steps:
		b.step()
		if b.step_count == 20 * Battle.STEPS_PER_SECOND:
			b.order_attack(b.units[3], b.units[0])
		if b.step_count % Battle.STEPS_PER_SECOND == 0:
			fire_all(b)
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

## Each attacker in range and facing its target fires every working weapon.
static func fire_all(b: Battle) -> void:
	for u in b.units:
		if u.destroyed or u.order != SimUnit.Order.ATTACK:
			continue
		var t := b.get_unit(u.order_target)
		if t == null or t.destroyed:
			continue
		var to_t := t.position - u.position
		if to_t.length() > u.engage_range + 5.0 or u.forward().dot(to_t.normalized()) < 0.9:
			continue
		for w in u.active_weapons():
			if t.destroyed:
				break
			if b.rng.randf() < 0.6:
				b.apply_hit(t, 5.0, u.position, u.id)
