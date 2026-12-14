extends RefCounted
## The eight real units, side one (the _01 mechs) against side two (the _02
## mechs), 600 m apart on flat ground, fought to a result with RoleOrders.
## Used by tools/fight.sh and tests/battle/.

const DataLoader = preload("res://data/loader.gd")

const CLASSES: Array[String] = ["light", "medium", "heavy", "assault"]
## Each side's line, metres from the centre along z.
const HALF_GAP := 300.0
## Spacing of the units along each line, metres along x.
const SPACING := 40.0
## A fight still going after this long is a draw.
const MAX_SECONDS := 600.0
## No shot possible and none in flight for this long, with both sides
## still fighting: a real stalemate. A single instant is not one: reloads
## and repositioning pause the guns all the time, and the fights run.
const STALEMATE_SECONDS := 30.0


## A battle with the eight units placed and no orders yet, or null if the data
## does not load (errors pushed).
static func make(seed_value: int) -> Battle:
	var data := DataLoader.load_all()
	if not data.errors.is_empty():
		for e in data.errors:
			push_error(e)
		return null
	var b := Battle.new(seed_value, data.weapons)
	for i in CLASSES.size():
		var x := (i - (CLASSES.size() - 1) / 2.0) * SPACING
		b.add_unit(data.units[CLASSES[i] + "_01"], 1, Vector2(x, HALF_GAP), 0.0)  # faces -Z
		b.add_unit(data.units[CLASSES[i] + "_02"], 2, Vector2(x, -HALF_GAP), PI)  # faces +Z
	return b


## Run `b` to a result: a side is gone and no shot is still in flight. `on_events` (optional) gets each step's events.
## Returns {winner: 1, 2 or 0 for a draw, time, reason, steps}.
static func fight(b: Battle, on_events: Callable = Callable(), max_seconds: float = MAX_SECONDS) -> Dictionary:
	var limit := int(max_seconds * Battle.STEPS_PER_SECOND)
	var stale_since := -1.0
	RoleOrders.apply(b)
	while true:
		b.step()
		if b.step_count % Battle.STEPS_PER_SECOND == 0:
			RoleOrders.apply(b)
		var events := b.take_events()
		if on_events.is_valid():
			on_events.call(events)
		var one := alive(b, 1)
		var two := alive(b, 2)
		# Not over while shots are in flight: a dead unit's last salvo still lands.
		if (one == 0 or two == 0) and b.shots.is_empty():
			return {"winner": 0 if one == two else (1 if two == 0 else 2), "time": b.time(),
				"reason": "both sides destroyed" if one == two else "side destroyed", "steps": b.step_count}
		if not armed(b, 1) and not armed(b, 2):
			return {"winner": 0, "time": b.time(), "reason": "no working weapons left", "steps": b.step_count}
		# Neither side can fire at anything and nothing is in flight: the
		# fight is a stalemate (two assaults permanently reloading at each
		# other ran seed 3 to the time limit). One silent instant is not a
		# stalemate: reloads and repositioning pause the guns for seconds
		# at a time while the fight continues, so only a silence lasting
		# STALEMATE_SECONDS ends it.
		if one > 0 and two > 0 and b.shots.is_empty() and not _any_shot_possible(b):
			if stale_since < 0.0:
				stale_since = b.time()
			elif b.time() - stale_since >= STALEMATE_SECONDS:
				return {"winner": 0, "time": b.time(), "reason": "no working weapons left", "steps": b.step_count}
		else:
			stale_since = -1.0
		if b.step_count >= limit:
			return {"winner": 0, "time": b.time(), "reason": "time limit", "steps": b.step_count}
	return {}


static func alive(b: Battle, side: int) -> int:
	var n := 0
	for u in b.units:
		if u.side == side and not u.destroyed:
			n += 1
	return n


static func armed(b: Battle, side: int) -> bool:
	for u in b.units:
		if u.side == side and not u.destroyed and not u.active_weapons().is_empty():
			return true
	return b.shots.any(func(s): return b.get_unit(s.unit).side == side)


## "light_01" style name for a unit.
static func name_of(b: Battle, unit_id: int) -> String:
	return String(b.get_unit(unit_id).definition.id)


## One line per surviving unit: name, and each damaged location as
## location armour/max structure/max, destroyed parts marked.
static func survivors(b: Battle) -> Array[String]:
	var out: Array[String] = []
	for u in b.units:
		if u.destroyed:
			continue
		var parts: Array[String] = []
		for loc in SimUnit.LOCATIONS:
			if u.is_part_destroyed(loc):
				parts.append("%s DESTROYED" % loc)
			elif u.armour[loc] < u.max_armour[loc] or u.structure[loc] < u.max_structure[loc]:
				parts.append("%s %.0f/%.0f armour %.0f/%.0f structure" % [loc, u.armour[loc],
					u.max_armour[loc], u.structure[loc], u.max_structure[loc]])
		out.append("side %d %-10s %s" % [u.side, u.definition.id,
			"undamaged" if parts.is_empty() else ", ".join(parts)])
	return out


## True when any living unit could fire at any living enemy from where it
## stands: a weapon off reload and not overheated, with the enemy inside
## its range limits.
static func _any_shot_possible(b: Battle) -> bool:
	for u in b.units:
		if u.destroyed:
			continue
		var working := u.active_weapons()
		if working.is_empty():
			continue
		for e in b.units:
			if e.destroyed or e.side == u.side:
				continue
			var d := u.position.distance_to(e.position)
			for i in working:
				var w: Dictionary = u.weapon_defs[i]
				if u.weapon_state.can_fire(i, d) and d >= float(w.min_range) and d <= float(w.max_range):
					return true
	return false
