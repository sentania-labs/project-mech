extends TestCase

const F = preload("res://tests/sim/sim_fixtures.gd")

func _battle() -> Battle:
	return Battle.new(7)

func _has_event(b: Battle, type: String, key: String = "", value = null) -> bool:
	for e in b.events:
		if e["type"] == type and (key == "" or e.get(key) == value):
			return true
	return false

func test_armour_absorbs_before_structure() -> void:
	var b := _battle()
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	b.damage_location(u, "arm_right", 10.0)
	check_eq(u.armour["arm_right"], 2.0, "armour after 10")
	check_eq(u.structure["arm_right"], 8.0, "structure untouched")
	b.damage_location(u, "arm_right", 5.0)
	check_eq(u.armour["arm_right"], 0.0, "armour gone")
	check_eq(u.structure["arm_right"], 5.0, "structure took the rest")

func test_arm_lost_disables_its_weapons() -> void:
	var b := _battle()
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	check_eq(u.active_weapons(), [0, 1, 2, 3] as Array[int], "all weapons up")
	check_eq(u.weapons_at["arm_left"], [0, 1], "left arm mapping")
	b.damage_location(u, "arm_left", 20.0)
	check(u.is_part_destroyed("arm_left"), "left arm destroyed")
	check(u.is_weapon_disabled(0) and u.is_weapon_disabled(1), "left arm weapons disabled")
	check(not u.is_weapon_disabled(2) and not u.is_weapon_disabled(3), "others still work")
	check_eq(u.active_weapons(), [2, 3] as Array[int], "active after arm loss")
	check(not u.destroyed, "unit survives an arm")
	check(_has_event(b, "part_destroyed", "location", "arm_left"), "part_destroyed event")

func test_limb_overflow_is_lost_later_hits_go_to_torso() -> void:
	var b := _battle()
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	b.damage_location(u, "arm_left", 25.0)  # 12 + 8 = 20 destroys it, 5 is lost
	check(u.is_part_destroyed("arm_left"), "arm destroyed")
	check_eq(u.armour["torso"], 30.0, "destroying hit does not carry into torso")
	check_eq(b.events[0]["excess"], 5.0, "excess reported")
	b.damage_location(u, "arm_left", 4.0)
	check_eq(u.armour["torso"], 26.0, "later hit on lost arm lands on torso")
	check_eq(b.events[-1]["location"], "torso", "event location torso")
	check_eq(b.events[-1]["aimed"], "arm_left", "event aimed arm_left")
	var v := b.add_unit(F.mech_def(), 1, Vector2(10, 0))
	b.damage_location(v, "arm_left", 1000.0)
	check(not v.destroyed, "one huge arm hit does not kill the mech")

func test_torso_destroyed_ends_unit() -> void:
	var b := _battle()
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	b.order_move(u, Vector2(0, -100))
	b.damage_location(u, "torso", 50.0)
	check(u.destroyed, "destroyed")
	check(_has_event(b, "unit_destroyed", "cause", "torso"), "unit_destroyed event")
	check_eq(u.active_weapons(), [] as Array[int], "no weapons on a wreck")
	b.clear_events()
	b.run(2.0)
	check_eq(u.position, Vector2.ZERO, "wreck does not move")
	check_eq(b.apply_hit(u, 5.0, Vector2(0, -10)), "", "hits on a wreck do nothing")
	check_eq(b.events.size(), 0, "no events from a wreck")

func test_head_destroyed_ends_unit() -> void:
	var b := _battle()
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	b.damage_location(u, "head", 9.0)
	check(u.destroyed, "destroyed by head")

func test_rear_and_front_hits_land_differently() -> void:
	var b := Battle.new(1234)
	var u := b.add_unit(F.mech_def(), 1, Vector2.ZERO, 0.0)  # faces -Z
	var front := {}
	var rear := {}
	for loc in HitTable.LOCATIONS:
		front[loc] = 0
		rear[loc] = 0
	check_eq(HitTable.arc_for(u.position, u.heading, Vector2(0, -50)), "front", "shot from -Z is front")
	check_eq(HitTable.arc_for(u.position, u.heading, Vector2(0, 50)), "rear", "shot from +Z is rear")
	check_eq(HitTable.arc_for(u.position, u.heading, Vector2(50, 0)), "right", "shot from +X is right")
	check_eq(HitTable.arc_for(u.position, u.heading, Vector2(-50, 0)), "left", "shot from -X is left")
	var n := 4000
	for i in n:
		front[HitTable.roll(HitTable.arc_for(u.position, u.heading, Vector2(0, -50)), b.rng)] += 1
		rear[HitTable.roll(HitTable.arc_for(u.position, u.heading, Vector2(0, 50)), b.rng)] += 1
	# Rear hits favour legs and torso; front hits find the arms and head far more.
	check(rear["torso"] > front["torso"] + n * 0.08, "rear torso %d vs front %d" % [rear["torso"], front["torso"]])
	check(front["arm_left"] + front["arm_right"] > 2 * (rear["arm_left"] + rear["arm_right"]), "front arms %s rear arms %s" % [front, rear])
	check(front["head"] > 2 * rear["head"], "front head %d rear head %d" % [front["head"], rear["head"]])
	# Same through apply_hit, which turns the unit's heading into account.
	var b2 := Battle.new(99)
	var t := b2.add_unit(F.mech_def(), 2, Vector2.ZERO, PI / 2.0)  # faces -X
	check_eq(HitTable.arc_for(t.position, t.heading, Vector2(-30, 0)), "front", "turned unit, shot from -X is front")
	check_eq(HitTable.arc_for(t.position, t.heading, Vector2(0, 30)), "left", "turned unit: +Z is its left")
