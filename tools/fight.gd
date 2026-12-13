extends SceneTree
## Prints a readable log of the eight-unit skirmish and a summary.
## godot --headless --path . --script res://tools/fight.gd [-- <seed>]
## Movement is left out (positions are printed every 10 s); every salvo, hit,
## miss, part and unit lost and heat change is printed.

const Skirmish = preload("res://tools/skirmish.gd")

var b: Battle


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var seed_value := int(args[0]) if args.size() > 0 else 1
	b = Skirmish.make(seed_value)
	if b == null:
		quit(1)
		return
	print("seed %d: side one (_01) at z=+%d, side two (_02) at z=-%d, flat ground" % [seed_value,
		int(Skirmish.HALF_GAP), int(Skirmish.HALF_GAP)])
	for u in b.units:
		print("  %-10s side %d  %-16s engage range %3.0f m  top speed %4.1f m/s" % [u.definition.id,
			u.side, u.definition.display_name, u.engage_range(), u.max_speed])
	var result := Skirmish.fight(b, _print_events)
	print("")
	print("RESULT seed %d: %s after %.1f s (%s)" % [seed_value,
		"draw" if result.winner == 0 else "side %d wins" % result.winner, result.time, result.reason])
	var lost: Array[String] = []
	for u in b.units:
		if u.destroyed:
			lost.append(u.definition.id)
	print("  destroyed: %s" % (", ".join(lost) if not lost.is_empty() else "none"))
	for line in Skirmish.survivors(b):
		print("  survivor: " + line)
	quit()


func _n(id: int) -> String:
	return Skirmish.name_of(b, id)


func _print_events(events: Array[Dictionary]) -> void:
	var t := "%6.1fs" % b.time()
	# Misses in one step from one weapon at one target print as one line.
	var misses := {}
	for e in events:
		if e.type == "shot_missed":
			var k := "%d %s %d %s" % [e.unit, e.weapon, e.target, e.reason]
			misses[k] = misses.get(k, 0) + 1
	for e in events:
		match e.type:
			"weapon_fired":
				print("%s %-10s fires %s (%s) x%d at %s, %.0f m, %.0f%% per shot%s" % [t, _n(e.unit),
					e.weapon, e.location, e.shots, _n(e.target), e.distance, e.chance * 100.0,
					"" if e.travel_time == 0.0 else ", lands in %.2f s" % e.travel_time])
			"shot_missed":
				var k := "%d %s %d %s" % [e.unit, e.weapon, e.target, e.reason]
				if misses.has(k):
					print("%s %-10s   %s misses %s%s%s" % [t, _n(e.unit), e.weapon, _n(e.target),
						"" if misses[k] == 1 else " x%d" % misses[k],
						"" if e.reason == "missed" else " (target already destroyed)"])
					misses.erase(k)
			"hit":
				var via: String = "" if e.aimed == e.location else " (via lost %s)" % e.aimed
				print("%s %-10s   hits %s %s %s for %.0f%s -> armour %.0f structure %.0f" % [t,
					_n(e.source) if e.source >= 0 else "?", _n(e.unit), e.arc, e.location, e.damage, via,
					e.armour_left, e.structure_left])
			"part_destroyed":
				print("%s %-10s LOSES %s%s" % [t, _n(e.unit), e.location,
					"" if e.weapons_lost.is_empty() else " and mounts %s" % str(e.weapons_lost)])
			"unit_immobilized":
				print("%s %-10s IMMOBILIZED" % [t, _n(e.unit)])
			"unit_destroyed":
				print("%s %-10s DESTROYED (%s)" % [t, _n(e.unit), e.cause])
			"heat_level":
				if e.rising:
					print("%s %-10s heat %.0f, past %.0f%% of capacity" % [t, _n(e.unit), e.heat, e.threshold * 100.0])
			"overheated":
				print("%s %-10s OVERHEATED at %.0f heat, weapons locked" % [t, _n(e.unit), e.heat])
			"heat_recovered":
				print("%s %-10s heat recovered (%.0f), weapons unlocked" % [t, _n(e.unit), e.heat])
	if b.step_count % (10 * Battle.STEPS_PER_SECOND) == 0:
		var parts: Array[String] = []
		for u in b.units:
			if not u.destroyed:
				parts.append("%s (%.0f, %.0f)" % [u.definition.id, u.position.x, u.position.y])
		print("%s positions: %s" % [t, ", ".join(parts)])
