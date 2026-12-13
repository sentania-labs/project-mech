extends TestCase

const Fight = preload("res://tests/sim/scripted_fight.gd")

func test_same_seed_same_events() -> void:
	var a: Array = Fight.run(4242)
	var b: Array = Fight.run(4242)
	check(a.size() > 100, "fight produced events (%d)" % a.size())
	check_eq(a.size(), b.size(), "same length")
	check(a == b, "identical event lists")

func test_different_seed_differs() -> void:
	var a: Array = Fight.run(1)
	var b: Array = Fight.run(2)
	check(a != b, "different seeds give different fights")

func test_fight_has_every_event_kind() -> void:
	var kinds := {}
	for e in Fight.run(4242):
		kinds[e["type"]] = true
	for k in ["unit_moved", "hit", "part_destroyed", "unit_destroyed"]:
		check(kinds.has(k), "has %s" % k)
