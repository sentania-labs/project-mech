extends SceneTree
## Prints the scripted fight's event log, one line per event, with movement
## thinned to once a second per unit. Not a test (no test_ prefix).
## godot --headless --path . --script res://tests/sim/fight_log.gd [-- <seed>]

const Fight = preload("res://tests/sim/scripted_fight.gd")
const NAMES := ["blue-1", "blue-2(scout)", "red-1", "red-2(scout)"]

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var seed_value := int(args[0]) if args.size() > 0 else 4242
	var events := Fight.run(seed_value)
	for e in events:
		var t := "%6.2fs" % (e["step"] / float(Battle.STEPS_PER_SECOND))
		var who: String = NAMES[e["unit"]]
		match e["type"]:
			"unit_moved":
				if e["step"] % Battle.STEPS_PER_SECOND == 0:
					print("%s %-14s moved  (%7.1f, %7.1f) hdg %4.0f spd %4.1f" % [t, who, e["x"], e["z"], rad_to_deg(e["heading"]), e["speed"]])
			"hit":
				var via := "" if e["aimed"] == e["location"] else " (via %s)" % e["aimed"]
				print("%s %-14s HIT    from %-14s %-6s %-9s %4.1f dmg%s -> armour %.0f structure %.0f" % [t, who, NAMES[e["source"]], e["arc"], e["location"], e["damage"], via, e["armour_left"], e["structure_left"]])
			_:
				var rest: Dictionary = e.duplicate()
				for k in ["type", "unit", "step"]:
					rest.erase(k)
				print("%s %-14s %s %s" % [t, who, String(e["type"]).to_upper(), rest])
	print("%d events, seed %d" % [events.size(), seed_value])
	quit()
