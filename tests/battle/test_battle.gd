extends TestCase

const B = preload("res://tests/battle/battle_fixtures.gd")
const Skirmish = preload("res://tools/skirmish.gd")


func test_real_battle_runs_to_a_result() -> void:
	check(B.data().errors.is_empty(), "data loads: %s" % str(B.data().errors))
	var b := Skirmish.make(3)
	check_eq(b.units.size(), 8, "eight units")
	var kinds := {}
	var result := Skirmish.fight(b, func(evs):
		for e in evs:
			kinds[e.type] = true)
	check_eq(result.reason, "side destroyed", "ends with one side gone")
	check(result.winner in [1, 2], "has a winner")
	check(result.time > 20.0 and result.time < Skirmish.MAX_SECONDS, "time %.1f" % result.time)
	for k in ["weapon_fired", "shot_landed", "shot_missed", "hit", "part_destroyed", "unit_destroyed", "heat_level"]:
		check(kinds.has(k), "has %s" % k)


func test_same_seed_same_result() -> void:
	var runs := []
	for i in 2:
		var b := Skirmish.make(7)
		var events := []
		var result := Skirmish.fight(b, func(evs): events.append_array(evs))
		runs.append([result, events])
	check_eq(runs[0][0], runs[1][0], "same result")
	check(runs[0][1] == runs[1][1], "same event list (%d events)" % runs[0][1].size())
	var other := Skirmish.fight(Skirmish.make(8))
	check(other != runs[0][0], "another seed fights differently")


func test_missing_data_is_an_error() -> void:
	var weapons: Dictionary = B.data().weapons
	check(SimUnit.definition_errors(B.unit("medium_01"), weapons).is_empty(), "real unit is fine")
	var d: Dictionary = B.unit("medium_01").duplicate(true)
	d.erase("top_speed")
	d.locations.erase("arm_left")
	d.weapon_mounts.append({"weapon_id": "no_such_gun", "location": "torso"})
	var errors := SimUnit.definition_errors(d, weapons)
	var text := "\n".join(errors)
	check("top_speed" in text, "missing top_speed reported: %s" % text)
	check("locations.arm_left" in text, "missing location reported")
	check("no_such_gun" in text, "unknown weapon reported")
	var old := {"max_speed": 10.0, "armour": {}, "structure": {}, "weapons": []}
	check(SimUnit.definition_errors(old, weapons).size() >= 5, "old key names are not accepted")


func test_engage_range_comes_from_working_weapons() -> void:
	var b := B.battle()
	var u := b.add_unit(B.unit("heavy_02"), 1, Vector2.ZERO)  # farline cannon right arm, rockets left
	check_eq(u.engage_range(), 210.0, "both weapons: the rockets' optimal range")
	b.damage_location(u, "arm_left", 1000.0)
	check_eq(u.engage_range(), 530.0, "rockets gone: the cannon's optimal range")
	b.damage_location(u, "arm_right", 1000.0)
	check_eq(u.engage_range(), 0.0, "no weapons")


func test_destroyed_arm_stops_its_weapon() -> void:
	var b := B.battle(5)
	var a := b.add_unit(B.unit("medium_01"), 1, Vector2.ZERO, 0.0)  # mount 0 right arm, mount 1 torso
	var t := b.add_unit(B.dummy(), 2, Vector2(0, -200), PI)
	b.order_attack(a, t)
	var before := B.run(b, 10.0)
	var fired := B.of_type(before, "weapon_fired", a.id)
	check(fired.any(func(e): return e.mount == 0), "arm weapon fires while the arm is whole")
	check(fired.any(func(e): return e.mount == 1), "torso weapon fires")
	b.damage_location(a, "arm_right", 1000.0)
	check(a.is_part_destroyed("arm_right"), "arm gone")
	var after := B.of_type(B.run(b, 20.0), "weapon_fired", a.id)
	check(not after.any(func(e): return e.mount == 0), "arm weapon never fires again")
	check(after.filter(func(e): return e.mount == 1).size() >= 4, "torso weapon keeps firing")
	check(after.all(func(e): return e.location == "torso"), "fired events name the torso")


func test_overheated_unit_stops_and_resumes() -> void:
	var b := B.battle(2)
	var a := b.add_unit(B.unit("assault_02"), 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(B.dummy(), 2, Vector2(0, -200), PI)
	b.order_attack(a, t)
	var events := B.run(b, 90.0)
	var hot := B.of_type(events, "overheated", a.id)
	var cool := B.of_type(events, "heat_recovered", a.id)
	check(hot.size() >= 1 and cool.size() >= 1, "overheats and recovers")
	if hot.is_empty() or cool.is_empty():
		return
	var start: int = hot[0].step
	var end: int = cool[0].step
	check(end > start + Battle.STEPS_PER_SECOND, "locked for over a second")
	var fired := B.of_type(events, "weapon_fired", a.id)
	# The salvo that overheats is in the same step; nothing fires after it until recovery.
	var during := fired.filter(func(e): return e.step > start and e.step < end)
	check(during.is_empty(), "no fire while overheated (%d salvos)" % during.size())
	check(fired.any(func(e): return e.step >= end), "fires again after recovering")
	check(cool[0].heat < a.heat_capacity() * 0.6, "recovers below 60%% of capacity (%.1f)" % cool[0].heat)
	var levels := B.of_type(events, "heat_level", a.id)
	check(levels.any(func(e): return e.rising) and levels.any(func(e): return not e.rising), "heat level events both ways")


func _first_fire_distance(unit_id: String) -> float:
	var b := B.battle(4)
	var a := b.add_unit(B.unit(unit_id), 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(B.dummy(), 2, Vector2(0, -1500), PI)
	b.order_attack(a, t)
	for i in 300 * Battle.STEPS_PER_SECOND:
		b.step()
		for e in b.take_events():
			if e.type == "weapon_fired":
				return e.distance
	return -1.0


func test_long_range_unit_opens_fire_farther() -> void:
	var long := _first_fire_distance("assault_01")   # kiln cannon, 950 m
	var short := _first_fire_distance("light_01")    # tracer autocannon, 340 m
	check(long > 900.0 and long <= 950.0, "long-range first shot at %.0f m" % long)
	check(short > 300.0 and short <= 340.0, "short-range first shot at %.0f m" % short)
	check(long > short, "long %.0f > short %.0f" % [long, short])


func test_projectiles_land_after_travel_time() -> void:
	var b := B.battle(6)
	var a := b.add_unit(B.unit("heavy_02"), 1, Vector2.ZERO, 0.0)   # farline 890 m/s, rockets 215 m/s
	var c := b.add_unit(B.unit("medium_02"), 1, Vector2(30, 0), 0.0)  # filament beam, instant
	var t := b.add_unit(B.dummy(), 2, Vector2(0, -300), PI)
	b.order_attack(a, t)
	b.order_attack(c, t)
	var events := B.run(b, 8.0)
	var checked := {}
	for f in B.of_type(events, "weapon_fired"):
		var expect: float = f.distance / float(B.data().weapons[f.weapon].projectile_speed) \
			if B.data().weapons[f.weapon].projectile_speed > 0 else 0.0
		check(absf(f.travel_time - expect) < 1e-6, "%s travel time" % f.weapon)
		var landed := events.filter(func(e): return e.type in ["shot_landed", "shot_missed"] \
			and e.unit == f.unit and e.mount == f.mount and e.step >= f.step)
		if landed.is_empty():
			continue  # fired near the end of the run
		var first: Dictionary = landed[0]
		var delay: float = (first.step - f.step) * Battle.DT
		check(delay >= expect - 1e-6 and delay < expect + Battle.DT + 1e-6,
			"%s landed after %.3f s, travel %.3f s" % [f.weapon, delay, expect])
		check(absf(first.flight_time - delay) < 1e-6, "flight_time matches")
		checked[f.weapon] = true
	for w in ["farline_cannon", "bank_rocket", "filament_beam"]:
		check(checked.has(w), "%s fired and landed" % w)


func test_hits_use_the_damage_path() -> void:
	var b := B.battle(9)
	var a := b.add_unit(B.unit("assault_01"), 1, Vector2.ZERO, 0.0)
	var t := b.add_unit(B.unit("heavy_01"), 2, Vector2(0, -300), 0.0)  # facing away: rear arc
	b.order_attack(a, t)
	var events := B.run(b, 20.0)
	var landed := B.of_type(events, "shot_landed")
	var hits := events.filter(func(e): return e.type == "hit" and e.source == a.id)
	check(landed.size() > 0, "some shots land")
	check_eq(hits.size(), landed.size(), "each landed shot is one hit event")
	check(hits.all(func(e): return e.arc == "rear"), "arc from where it was fired")


func test_hit_chance_falls_with_range_and_speed() -> void:
	var w: Dictionary = B.data().weapons.kiln_cannon  # min 110, optimal 620, max 950
	check_eq(Accuracy.hit_chance(w, 100.0, 0.0), 0.0, "inside min range")
	check_eq(Accuracy.hit_chance(w, 300.0, 0.0), Accuracy.BASE_HIT, "flat to optimal")
	check_eq(Accuracy.hit_chance(w, 620.0, 0.0), Accuracy.BASE_HIT, "at optimal")
	var mid := Accuracy.hit_chance(w, 785.0, 0.0)
	check(mid < Accuracy.BASE_HIT and mid > Accuracy.BASE_HIT * Accuracy.RANGE_FLOOR, "falls past optimal")
	check(is_equal_approx(Accuracy.hit_chance(w, 950.0, 0.0), Accuracy.BASE_HIT * Accuracy.RANGE_FLOOR), "floor at max")
	check_eq(Accuracy.hit_chance(w, 951.0, 0.0), 0.0, "beyond max")
	check(Accuracy.hit_chance(w, 300.0, 10.0) < Accuracy.hit_chance(w, 300.0, 0.0), "moving target is harder")
	check(Accuracy.hit_chance(w, 300.0, 20.0) < Accuracy.hit_chance(w, 300.0, 10.0), "faster is harder still")
	check(Accuracy.hit_chance(w, 300.0, 1000.0) >= Accuracy.BASE_HIT * Accuracy.SPEED_FLOOR - 1e-9, "speed floor")

