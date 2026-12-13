extends TestCase
## Line of sight, spotting and indirect fire (see sim/README.md).

const F = preload("res://tests/sim/sim_fixtures.gd")
const DataLoader = preload("res://data/loader.gd")

## Flat ground except one round hill centred on (x, z), `height` metres tall
## and `radius` metres wide: a smooth cone, steepest (45 deg at the 20 m
## height, 67 deg at the 30 m test height) at the rim.
class HillGround extends Ground:
	var x := 0.0
	var z := 0.0
	var height := 20.0
	var radius := 30.0
	func height_at(px: float, pz: float) -> float:
		var d := Vector2(px - x, pz - z).length()
		return height * clampf(1.0 - d / radius, 0.0, 1.0)

func _has_event(b: Battle, type: String) -> bool:
	return b.events.any(func(e): return e["type"] == type)

# A hill between two units blocks a direct-fire shot both ways, and no shot
# is ever fired through it.
func test_hill_blocks_direct_fire_both_ways() -> void:
	# Units 300 m apart with a 20 m hill at the midpoint: the 48 m LOS
	# sampling step would step over a 30 m wide cone, so the hill is wide.
	# The 20 m cone is tall enough that the 8 m cockpit line (0.8 x top
	# speed 10) stays under it even at the cone's rim.
	var g := HillGround.new()
	g.x = 0.0
	g.z = 0.0
	g.height = 20.0
	g.radius = 120.0
	var b := F.battle(1, g)
	var a := b.add_unit(F.mech_def(), 1, Vector2(0, -150), 0.0)
	var t := b.add_unit(F.mech_def(), 2, Vector2(0, 150), PI)
	check(not b.has_los(a, t), "hill blocks the shot line")
	check(not b.has_los(t, a), "and from the other side")
	b.order_attack(a, t)
	b.order_attack(t, a)
	b.run(10.0)
	# Both walk toward each other but stop at the cone: the hill never
	# opens a shot line, so nothing may be fired through it.
	var fired := b.events.filter(func(e): return e["type"] == "weapon_fired")
	check_eq(fired.size(), 0, "no shot through the hill")
	check(not b.has_los(a, t), "still no line of sight after 10 s")

# Water and units do not block; flat ground is clear.
func test_flat_and_water_do_not_block() -> void:
	var b := F.battle(1)
	var a := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	var t := b.add_unit(F.mech_def(), 2, Vector2(0, -200), PI)
	check(b.has_los(a, t), "flat ground is clear")
	var wet := F.StripGround.new()
	wet.depth = 3.0
	var b2 := F.battle(1, wet)
	var a2 := b2.add_unit(F.mech_def(), 1, Vector2.ZERO)
	var t2 := b2.add_unit(F.mech_def(), 2, Vector2(0, -200), PI)
	check(b2.has_los(a2, t2), "water does not block")
	check(b2.has_los(a2, t2), "other unit's body does not block its own target")

# A tall hill blocks even a long shot; a low one does not. Units 600 m apart,
# a wide hill at the midpoint: at the cone's rim the shot line is 8 m up, so
# a 20 m cone blocks and a 5 m bump does not.
func test_los_follows_terrain_height() -> void:
	var tall := HillGround.new()
	tall.height = 20.0
	tall.radius = 120.0
	var b := F.battle(1, tall)
	check(not b.has_los(b.add_unit(F.mech_def(), 1, Vector2(0, -300)), b.add_unit(F.mech_def(), 2, Vector2(0, 300), PI)),
		"20 m hill blocks a 600 m shot")
	var low := HillGround.new()
	low.height = 5.0
	low.radius = 120.0
	var b2 := F.battle(1, low)
	check(b2.has_los(b2.add_unit(F.mech_def(), 1, Vector2(0, -300)), b2.add_unit(F.mech_def(), 2, Vector2(0, 300), PI)),
		"5 m bump does not")

# Spotting: a side spots an enemy it can see within sensor range, and only
# then. Sight, once made, is remembered.
func test_spotted_within_sensor_range() -> void:
	var b := F.battle(1)
	var a := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	b.step()  # only one unit: nothing to spot yet
	var far := b.add_unit(F.mech_def(), 2, Vector2(0, -2000), PI)  # outside range
	b.step()
	check(not (b.spotted[1] as Array).has(far.id), "no spot beyond sensor range")
	var near := b.add_unit(F.mech_def(), 2, Vector2(0, -300), PI)
	b.step()
	check((b.spotted[1] as Array).has(near.id), "spotter sees the enemy")
	check(_has_event(b, "spotted"), "spotted event")
	check(not (b.spotted[1] as Array).has(far.id), "still no spot beyond range")
	check_eq(b.events.filter(func(e): return e["type"] == "spotted" and e["side"] == 1).size(), 1,
		"one spotted event for side one")
	check((b.spotted[2] as Array).has(a.id), "the other side spots too")

func test_hill_hides_until_it_crests() -> void:
	var g := HillGround.new()
	g.radius = 120.0  # wide enough that the 48 m sampling cannot step over it
	var b := F.battle(1, g)
	var a := b.add_unit(F.mech_def(), 1, Vector2(0, -150), 0.0)
	var t := b.add_unit(F.mech_def(), 2, Vector2(0, 150), PI)
	b.step()
	check(not (b.spotted[1] as Array).has(t.id), "hidden behind the hill")
	b.order_move(a, Vector2(0, 0))  # up to the crest: height 20, clear line
	b.run(25.0)
	check(a.position.length() < 25.0, "climbed the hill, at %s" % a.position)
	check((b.spotted[1] as Array).has(t.id), "spots once over the crest")

# A wreck spots nothing new, but past sight is remembered.
func test_destroyed_unit_keeps_no_new_sight() -> void:
	var b := F.battle(1)
	var a := b.add_unit(F.mech_def(), 1, Vector2.ZERO)
	var t := b.add_unit(F.mech_def(), 2, Vector2(0, -300), PI)
	b.step()
	check((b.spotted[1] as Array).has(t.id), "sees it while alive")
	b.damage_location(a, "torso", 1000.0)
	check(a.destroyed, "spotter destroyed")
	b.step()
	check((b.spotted[1] as Array).has(t.id), "sight is remembered")
	# A wreck never spots an enemy it has not seen.
	var b2 := F.battle(1)
	var wreck := b2.add_unit(F.mech_def(), 1, Vector2.ZERO)
	b2.step()
	var hidden := b2.add_unit(F.mech_def(), 2, Vector2(0, -300), PI)
	b2.damage_location(wreck, "torso", 1000.0)
	b2.step()
	check(not (b2.spotted[1] as Array).has(hidden.id), "a wreck spots nothing")

# Indirect fire: an indirect weapon hits a spotted target it cannot see, at
# the accuracy penalty; direct weapons stay blocked.
func test_indirect_fire_needs_a_spotter() -> void:
	var g := HillGround.new()
	g.height = 30.0
	g.radius = 120.0  # wide enough that the 48 m sampling cannot step over it
	var b := F.battle(1, g)
	var shooter_def := F.mech_def()
	shooter_def["weapon_mounts"] = [{"weapon_id": "cannon", "location": "arm_left"},
		{"weapon_id": "arc_rack", "location": "arm_right"}]
	# Shooter on the far slope, target on the near one, clear of the cone
	# (its own slope would put the centre-mass above the shot line): the
	# cone blocks the shot, the target is inside the rack's range, and the
	# shooter needs seconds to climb the crest and see over.
	var shooter := b.add_unit(shooter_def, 1, Vector2(0, -130), PI)  # already faces the target
	var target := b.add_unit(F.mech_def(), 2, Vector2(0, 150), PI)
	check(not b.has_los(shooter, target), "shooter cannot see the target")
	b.order_attack(shooter, target)
	b.run(1.0)  # before the shooter can climb the hill and see the target
	check(not (b.spotted[1] as Array).has(target.id), "nothing spots the target yet")
	check(not _has_event(b, "weapon_fired"), "no shot before anyone spots")
	var spotter := b.add_unit(F.mech_def(), 1, Vector2(0, 300), PI)  # sees past the hill
	b.step()
	check(b.has_los(spotter, target), "the spotter can see the target")
	check((b.spotted[1] as Array).has(target.id), "the spotter enables the rack")
	# Run while the shooter climbs toward the target, but stop the moment it
	# crests the hill: until then only the indirect rack may fire, blind.
	b.clear_events()
	var blind_rockets := 0
	var blind_cannon := 0
	for i in 200:
		b.step()
		if b.has_los(shooter, target):
			break
		for e in b.take_events():
			if e.type == "weapon_fired" and e.unit == shooter.id:
				if e.weapon == "arc_rack":
					blind_rockets += 1
					var direct := Accuracy.hit_chance(b.weapon_catalog["arc_rack"], e.distance, 0.0)
					check(is_equal_approx(e.chance, direct * Accuracy.INDIRECT_PENALTY),
						"indirect chance carries the penalty")
				else:
					blind_cannon += 1
	check(not b.has_los(shooter, target), "the run stopped while the hill still blocked")
	check(blind_rockets > 0, "indirect rack fires blind (%d salvos)" % blind_rockets)
	check_eq(blind_cannon, 0, "direct cannon stays blocked")

# No spotter: no indirect fire at all.
func test_no_spotter_no_indirect_fire() -> void:
	var g := HillGround.new()
	g.radius = 120.0  # wide enough that the 48 m sampling cannot step over it
	var b := F.battle(1, g)
	var shooter_def := F.mech_def()
	shooter_def["weapon_mounts"] = [{"weapon_id": "cannon", "location": "arm_left"},
		{"weapon_id": "arc_rack", "location": "arm_right"}]
	var shooter := b.add_unit(shooter_def, 1, Vector2(0, -150), 0.0)
	var target := b.add_unit(F.mech_def(), 2, Vector2(0, 150), PI)
	check(not b.has_los(shooter, target), "shooter cannot see the target")
	b.order_attack(shooter, target)
	b.run(2.0)  # before the shooter can climb the hill and see the target
	check(not (b.spotted[1] as Array).has(target.id), "nothing spots the target")
	check(not _has_event(b, "weapon_fired"), "no weapon fires blind")

# Indirect weapons fire at visible targets too (no LOS needed).
func test_indirect_fires_at_visible_target() -> void:
	var b := F.battle(1)
	var d := F.mech_def()
	d["weapon_mounts"] = [{"weapon_id": "arc_rack", "location": "arm_right"}]
	var a := b.add_unit(d, 1, Vector2.ZERO)
	var t := b.add_unit(F.mech_def(), 2, Vector2(0, -100), PI)
	b.order_attack(a, t)
	var events := _run(b, 15.0)
	check(events.any(func(e): return e["type"] == "weapon_fired" and e["weapon"] == "arc_rack"),
		"rack fires at a spotted target")

# A unit ordered at a target it cannot hit walks toward it instead of
# holding at its engage range.
func test_attack_moves_until_it_can_hit() -> void:
	var g := HillGround.new()
	g.radius = 60.0
	var b := F.battle(1, g)
	var d := F.mech_def()
	d["weapon_mounts"] = [{"weapon_id": "touch", "location": "torso"}]  # range 1 m
	var a := b.add_unit(d, 1, Vector2(0, -300), 0.0)
	var t := b.add_unit(F.mech_def(), 2, Vector2(0, 300), PI)
	b.order_attack(a, t)
	# The hill blocks the whole way: nothing can hit from anywhere.
	check(not b._can_fire_at(a, t), "cannot hit from the start")
	b.run(70.0)
	check(a.position.distance_to(t.position) < 15.0, "walked up the hill to reach it, at %s" % a.position)

## Step for `seconds`, returning every event.
static func _run(b: Battle, seconds: float) -> Array:
	var all: Array = []
	for i in int(round(seconds * Battle.STEPS_PER_SECOND)):
		b.step()
		all.append_array(b.take_events())
	return all