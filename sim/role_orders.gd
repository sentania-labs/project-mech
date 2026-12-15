extends RefCounted
class_name RoleOrders
## Opponent behaviour by weight class, for the automatic side of a fight.
## Call apply(battle) (every side) or apply(battle, side) (one side, the
## playable battle's computer opponent) between steps, once a second, as
## tools/skirmish.gd and game/battle_runner.gd do.
##
## Deterministic: no wall clock and no randomness, so a seed still gives the
## same fight through the battle's own generator. Cheap: a few scans of the
## unit list per unit, no pathfinding. Only the orders the battle exposes
## are used: move, attack, stop and cease fire. A unit holds a movement and
## a combat order at once (sim/README.md, "Orders"), so a unit on a move
## (a back-step, a withdrawal, keeping station) keeps its target and fires
## on the way; engaging clears any move so the attack closes to range. No
## move goal is ever outside the field (FIELD_LIMIT), and an attack order
## only walks toward a unit on the field.
##
## What the orders read. Own side: everything (positions, orders, armour,
## heat, reloads). Enemies: only what a player can see: units the side has
## spotted, their position, heading, torso direction and speed, their class
## and roster loadout, their visible damage (a location whose armour is gone
## or that is destroyed; a destroyed location's weapons are gone), and which
## of them landed a hit on one of the side's units. Never exact
## enemy armour, heat, reloads, orders, or shots still in flight.
##
## Range keeping (every class). R is the unit's engage range
## (SimUnit.engage_range): the distance its working weapons do their best
## damage from, which is the optimal (or minimum) range of its best weapon
## set and the distance an attack order holds at. It changes only when a
## weapon is lost. Against its target:
##   - beyond R: attack order, which advances to R firing whatever reaches;
##   - between BAND_INNER x R and R: attack order and no move (it stands);
##   - inside BAND_INNER x R: one move back to BACK_STEP_TO x R if faster
##     than the target and BACK_STEP_COOLDOWN has passed since the last
##     back-step ended, else stand and fight. Faster means it can actually
##     open the gap: turning round (PI / turn rate) plus the gap over its
##     speed less the target's visible closing speed fits BACK_STEP_BUDGET.
##     A mech cannot walk backwards, so a slow-turning one that is only a
##     little faster would spend the whole step turning and not firing;
##   - inside every weapon's minimum range (nothing can fire), and nothing
##     else in reach: step back out of the dead zone.
## A unit with a spotted enemy in reach of a working weapon always has an
## attack order, except: during one back-step, a crippled scout withdrawing
## to its squad, and while holding fire for heat.
##
## Roles (the unit definition's `class`; any other class attacks the nearest):
## - light   scout: with nothing spotted it runs ahead of the squad toward
##           where the enemy should be; it prefers damaged and lighter
##           targets and avoids heavier ones; with a leg gone or half its
##           armour gone it withdraws to its squad and fights from there.
## - medium  workhorse: shoots what the heavy and assault shoot, engages
##           whoever is shooting a squadmate (cover), and with nothing in
##           reach keeps station just ahead of the heavy and assault.
## - heavy   holds at R and fires; advances only when nothing reaches.
## - assault anchor: advances on the enemy's largest unit, shoots the
##           largest in reach, and goes after lights only when nothing else
##           is left (a light in reach is still shot).
## - all     focus fire: a target a squadmate is attacking wins when it is
##           in reach. Heat: hold fire (Battle.order_hold_fire, on a move too;
##           an engaging unit also stands) when the salvos that can come
##           off reload before the next order would take heat over capacity.

## The battlefield is FIELD_LIMIT metres either side of the origin on both
## axes (the terrain is 1000 m square; the player's orders are clamped to
## the same 485 m in game/battle_command_sink.gd).
const FIELD_LIMIT := 485.0
## How often apply() is called (s); the heat check looks this far ahead.
const ORDER_PERIOD := 1.0
const BAND_INNER := 0.6
const BACK_STEP_TO := 0.8
const BACK_STEP_COOLDOWN := 8.0
## A back-step is taken only if it can finish within this long, turn
## included, and is given up after it (s).
const BACK_STEP_BUDGET := 12.0
## A back-step must gain at least this much distance to be worth taking (m).
const BACK_STEP_MIN_GAIN := 10.0
## Clearance beyond the smallest weapon minimum range when stepping out of
## the dead zone (m).
const DEAD_ZONE_MARGIN := 15.0
## A squadmate that lost armour or structure within this many seconds is
## under fire.
const UNDER_FIRE_WINDOW := 4.0
## The medium stays within this distance of its heavy and assault (m) when
## nothing is in reach, keeping station MEDIUM_ESCORT ahead of them.
const MEDIUM_LEASH := 150.0
const MEDIUM_ESCORT := 75.0
## A withdrawing unit counts as back with its squad within this (m).
const REGROUP_RADIUS := 60.0
## A light with less than this fraction of its armour left is crippled.
const LIGHT_ARMOUR_CRIPPLED := 0.5
## How far ahead of the squad a scout runs while nothing is spotted (m).
const SCOUT_AHEAD := 250.0
## A standing move order is replaced only when the new goal is farther than
## this from the old one (m): no re-ordering a moving goal every second.
const GOAL_SLACK := 30.0
## The squad has reached a search point within this distance (m).
const SEARCH_ARRIVE := 80.0
## Focus fire outweighs every other preference among targets in reach.
const FOCUS_SCORE := 1000.0

const CLASS_RANK := {"light": 0, "medium": 1, "heavy": 2, "assault": 3}


static func apply(b: Battle, side: int = -1) -> void:
	var st := _state(b)
	var now := b.time()
	for s in [1, 2]:
		if not (st.home as Dictionary).has(s):
			var c: Variant = _centroid(b.units.filter(func(x: SimUnit) -> bool:
				return x.side == s and not x.destroyed))
			if c != null:
				st.home[s] = c
	# Own-side bookkeeping first: who lost armour or structure since the
	# last call (under fire), read from the units, not from events, so it
	# does not matter who drains the event list or when.
	for u in b.units:
		if u.destroyed or (side >= 0 and u.side != side):
			continue
		var us := _unit_state(st, u)
		var hp := _hp(u)
		if hp < float(us.hp) - 1e-6:
			us.hit_at = now
		us.hp = hp
	for s in [1, 2]:
		if side < 0 or s == side:
			_advance_search(b, st, s)
	for u in b.units:
		if u.destroyed or (side >= 0 and u.side != side):
			continue
		_order_unit(b, st, u, now)


# --- one unit ------------------------------------------------------------------

static func _order_unit(b: Battle, st: Dictionary, u: SimUnit, now: float) -> void:
	var us := _unit_state(st, u)
	var n := u.active_weapons().size()
	if int(us.nw) != n:
		us.nw = n
		us.r = u.engage_range()
	var foes := enemies(b, u)
	# Heat, every tick and on every path (a move fires too): hold fire while
	# the salvos that could come off reload at the target, or with none at
	# the nearest spotted enemy, would take heat over capacity. The flag
	# keeps both orders; _engage also stands a hot unit still.
	var heat_d := INF
	var current := b.get_unit(u.order_target)
	if current != null and not current.destroyed:
		heat_d = u.position.distance_to(current.position)
	elif not foes.is_empty():
		heat_d = u.position.distance_to(foes[0].position)
	var hot := heat_hold(u, heat_d)
	if u.hold_fire != hot:
		b.order_hold_fire(u, hot)
	# A back-step under way runs to its end (arrival turns it into a stop);
	# the cooldown counts from that end.
	if float(us.back_until) >= 0.0:
		if u.move_order == SimUnit.Move.GOTO and float(us.back_until) > now:
			return
		us.back_until = -1.0
		us.next_back = now + BACK_STEP_COOLDOWN
	var cls := _class_of(u)
	if n == 0:
		_order_disarmed(b, st, u)
		return
	if cls == "light" and crippled(u):
		var mates := allies(b, u)
		var anchor: Variant = _centroid(mates)
		if anchor != null and u.position.distance_to(anchor) > REGROUP_RADIUS and u.can_move():
			# Withdraw, firing on the way: a target it cannot hit from the
			# route (one left behind) is dropped, so it shoots whatever it
			# can hit as it goes (opportunity fire) instead of nothing.
			if current != null and not b.can_hit_now(u, current):
				b.order_cease_fire(u)
			_move(b, u, anchor)
			return
	var in_reach: Array[SimUnit] = []
	for e in foes:
		if reaches(u, e):
			in_reach.append(e)
	if not in_reach.is_empty():
		_engage(b, st, u, _pick_in_reach(b, st, u, in_reach, now), now)
		return
	if foes.is_empty():
		_search(b, st, u)
		return
	# Something spotted, nothing in reach. Too close for every weapon: step
	# out of the dead zone (an attack order would stand there unable to fire).
	var close := foes[0]
	if u.can_move() and u.position.distance_to(close.position) < _min_reach(u) - Battle.ENGAGE_TOLERANCE:
		var p := _clamp(close.position + _away(st, u, close) * (_min_reach(u) + DEAD_ZONE_MARGIN))
		b.order_move(u, p)
		us.back_until = now + BACK_STEP_BUDGET
		return
	var target: SimUnit = null
	match cls:
		"light":
			if crippled(u) and not allies(b, u).is_empty():
				_stop(b, u)  # back with the squad: fight from here, do not advance
				return
			target = _light_approach(u, foes)
		"medium":
			var plan: Variant = _medium_plan(b, st, u, foes, now)
			if plan is Vector2:
				_move(b, u, plan)
				return
			target = plan
		"heavy":
			target = _focus_or(b, u, foes, _nearest_not_light(foes))
		"assault":
			target = _largest(foes)
		_:
			target = foes[0]
	if target == null:
		_stop(b, u)
		return
	# Nothing reaches: the attack order walks in to R, firing as soon as
	# anything reaches.
	_engage(b, st, u, target, now)


## Attack `t`, keeping the band: stand between BAND_INNER x R and R, one
## back-step from inside it when faster and off cooldown, hold fire for heat.
static func _engage(b: Battle, st: Dictionary, u: SimUnit, t: SimUnit, now: float) -> void:
	var us := _unit_state(st, u)
	var d := u.position.distance_to(t.position)
	if heat_hold(u, d):
		# Hold fire and stand; the target is kept for when it cools.
		if not u.hold_fire:
			b.order_hold_fire(u, true)
		if u.move_order != SimUnit.Move.NONE:
			b.order_stop(u)
		return
	var r := float(us.r)
	if d < BAND_INNER * r and now >= float(us.next_back) and u.can_move():
		var away := _away(st, u, t)
		var p := _clamp(t.position + away * BACK_STEP_TO * r)
		var gain := p.distance_to(t.position) - d
		# The target's visible speed toward us eats into the gain.
		var closing := maxf(0.0, t.speed * t.forward().dot(away))
		var rate := u.mobility_speed() - maxf(closing, 0.0)
		if gain >= BACK_STEP_MIN_GAIN and u.mobility_speed() > t.mobility_speed() and rate > 0.0 \
				and PI / u.mobility_turn_rate() + gain / rate <= BACK_STEP_BUDGET:
			# The move keeps the combat order: it fires at `t` as it backs off.
			b.order_move(u, p)
			if u.order_target != t.id:
				b.order_attack(u, t)
			us.back_until = now + BACK_STEP_BUDGET
			return
	# Engage: attack with no move, so it closes to R (an attack order keeps a
	# move, which here would walk on past the fight).
	if u.move_order != SimUnit.Move.PURSUE or u.order_target != t.id:
		if u.move_order == SimUnit.Move.GOTO:
			b.order_stop(u)
		b.order_attack(u, t)


## Best target among those in reach. Focus fire first (squadmates already
## attacking it), then the class's preferences, then distance; the current
## target keeps a small edge so equal choices do not flip.
static func _pick_in_reach(b: Battle, st: Dictionary, u: SimUnit, in_reach: Array[SimUnit], now: float) -> SimUnit:
	var cls := _class_of(u)
	var shooter: SimUnit = null
	if cls == "medium":
		shooter = _shooter_of_hurt_ally(b, st, u, now)
	var best: SimUnit = null
	var best_score := -INF
	for e in in_reach:
		var d := u.position.distance_to(e.position)
		var score := FOCUS_SCORE * _attackers(b, u, e) - 0.1 * d
		if u.order_target == e.id:
			score += 20.0
		var heavier := maxi(0, _rank(e) - _rank(u))
		match cls:
			"light":
				if visibly_damaged(e):
					score += 200.0
				score -= 150.0 * heavier
			"medium":
				if e == shooter:
					score += 500.0
				if visibly_damaged(e):
					score += 50.0
			"heavy":
				if visibly_damaged(e):
					score += 50.0
				if _class_of(e) == "light":
					score -= 50.0
			"assault":
				score += 100.0 * _rank(e)
		if score > best_score:
			best_score = score
			best = e
	return best


# --- roles, nothing in reach -----------------------------------------------------

## A healthy scout goes for damaged and lighter targets first, heavier ones
## last.
static func _light_approach(u: SimUnit, foes: Array[SimUnit]) -> SimUnit:
	var best: SimUnit = null
	var best_score := -INF
	for e in foes:
		var score := -u.position.distance_to(e.position) - 400.0 * maxi(0, _rank(e) - _rank(u))
		if visibly_damaged(e):
			score += 300.0
		if score > best_score:
			best_score = score
			best = e
	return best


## The medium with nothing in reach: cover a squadmate under fire by going
## after its shooter (when that is within MEDIUM_LEASH + R of the heavy
## line); else, with a heavy or assault on its side, keep station at the
## escort point MEDIUM_ESCORT metres ahead of them toward their target and
## let the fight come within reach; alone, go for the squad's target or the
## nearest. Returns a target or a point to move to.
static func _medium_plan(b: Battle, st: Dictionary, u: SimUnit, foes: Array[SimUnit], now: float) -> Variant:
	var big := allies(b, u, ["heavy", "assault"])
	var anchor: Variant = _centroid(big)
	var shooter := _shooter_of_hurt_ally(b, st, u, now)
	if shooter != null:
		var from: Vector2 = anchor if anchor != null else u.position
		if from.distance_to(shooter.position) <= MEDIUM_LEASH + float(_unit_state(st, u).r):
			return shooter
	# What the heavy and assault attack, the most of them first.
	var joined: SimUnit = null
	var most := 0
	for a in big:
		if not a.has_target():
			continue
		var t := b.get_unit(a.order_target)
		if t == null or t.destroyed or not foes.has(t):
			continue
		var c := 0
		for a2 in big:
			if a2.order_target == t.id:
				c += 1
		if c > most:
			most = c
			joined = t
	if joined == null:
		joined = _focus_or(b, u, foes, _nearest_not_light(foes))
	if anchor == null or joined == null:
		return joined
	var to_t: Vector2 = joined.position - anchor
	var escort: Vector2 = anchor
	if to_t.length() > 1.0:
		escort = anchor + to_t.normalized() * minf(MEDIUM_ESCORT, to_t.length() * 0.5)
	return escort


## The enemy shooting the squadmate most recently hurt (within
## UNDER_FIRE_WINDOW). First the nearest spotted enemy that actually hit it
## within the window (SimUnit.hit_by: the side saw the shot land); else the
## nearest that can fire at it right now: inside its current torso cone
## (Battle.in_torso_cone, read from the visible heading and torso), a working
## weapon in range, and a clear line of sight. An enemy that could only
## reach it by twisting does not count. Null if nobody is under fire.
static func _shooter_of_hurt_ally(b: Battle, st: Dictionary, u: SimUnit, now: float) -> SimUnit:
	var hurt: SimUnit = null
	var latest := -INF
	for a in allies(b, u):
		var at := float(_unit_state(st, a).hit_at)
		if now - at <= UNDER_FIRE_WINDOW and at > latest:
			latest = at
			hurt = a
	if hurt == null:
		return null
	var hitter: SimUnit = null
	var hitter_d := INF
	var able: SimUnit = null
	var able_d := INF
	for e in enemies(b, u):
		var d := e.position.distance_to(hurt.position)
		if now - float(hurt.hit_by.get(e.id, -INF)) <= UNDER_FIRE_WINDOW:
			if d < hitter_d:
				hitter_d = d
				hitter = e
			continue
		if d < able_d and reaches(e, hurt) and Battle.in_torso_cone(e, hurt.position) and b.has_los(e, hurt):
			able_d = d
			able = e
	return hitter if hitter != null else able


## The nearest enemy a squadmate attacks, else `fallback`.
static func _focus_or(b: Battle, u: SimUnit, foes: Array[SimUnit], fallback: SimUnit) -> SimUnit:
	for e in foes:
		if _attackers(b, u, e) > 0:
			return e
	return fallback


static func _nearest_not_light(foes: Array[SimUnit]) -> SimUnit:
	for e in foes:
		if _class_of(e) != "light":
			return e
	return foes[0] if not foes.is_empty() else null


## The enemy's largest unit (mass, then nearest). Lights only when nothing
## else is left.
static func _largest(foes: Array[SimUnit]) -> SimUnit:
	var best: SimUnit = null
	var best_mass := -INF
	for e in foes:
		if _class_of(e) == "light":
			continue
		var m := float(e.definition.get("mass", 0.0))
		if m > best_mass:
			best_mass = m
			best = e
	if best == null and not foes.is_empty():
		return foes[0]
	return best


## No working weapons: back to the squad, or alone, back toward its own
## start line, and wait there.
static func _order_disarmed(b: Battle, st: Dictionary, u: SimUnit) -> void:
	var anchor: Variant = _centroid(allies(b, u))
	if anchor == null:
		anchor = st.home.get(u.side)
	if anchor != null and u.can_move() and u.position.distance_to(anchor) > REGROUP_RADIUS:
		_move(b, u, anchor)
	else:
		_stop(b, u)


# --- searching -----------------------------------------------------------------

## Nothing spotted. The squad heads for the side's search point; a scout runs
## SCOUT_AHEAD metres in front of the squad toward it.
static func _search(b: Battle, st: Dictionary, u: SimUnit) -> void:
	var goal := _search_point(st, u.side)
	if _class_of(u) == "light" and u.can_move():
		var centre: Variant = _centroid(allies(b, u))
		if centre != null:
			var to_goal: Vector2 = goal - centre
			if to_goal.length() > SCOUT_AHEAD:
				goal = centre + to_goal.normalized() * SCOUT_AHEAD
	if u.position.distance_to(goal) <= SEARCH_ARRIVE * 0.5:
		_stop(b, u)
		return
	_move(b, u, goal)


## Search points in turn: the mirror of the side's start (where the enemy
## usually starts), the centre, then the two flanks.
static func _search_point(st: Dictionary, side: int) -> Vector2:
	var home: Vector2 = st.home.get(side, Vector2.ZERO)
	var ahead := -home
	var points: Array[Vector2] = [ahead, Vector2.ZERO, Vector2(ahead.y, -ahead.x), Vector2(-ahead.y, ahead.x)]
	return _clamp(points[int(st.search.get(side, 0)) % points.size()])


static func _advance_search(b: Battle, st: Dictionary, side: int) -> void:
	var c: Variant = _centroid(b.units.filter(func(x: SimUnit) -> bool:
		return x.side == side and not x.destroyed))
	if c != null and (c as Vector2).distance_to(_search_point(st, side)) <= SEARCH_ARRIVE:
		st.search[side] = int(st.search.get(side, 0)) + 1


# --- shared --------------------------------------------------------------------

## True while `u` should hold fire: overheated, or the salvos that can come
## off reload before the next order (every working weapon whose range holds
## the target, fired as often as its reload allows in ORDER_PERIOD) would
## take heat over capacity and lock every weapon. A unit whose whole salvo
## is beyond its capacity fires from cold rather than never.
static func heat_hold(u: SimUnit, d: float) -> bool:
	if u.is_overheated():
		return true
	var add := 0.0
	for i in u.active_weapons():
		var w: Dictionary = u.weapon_defs[i]
		if d < float(w.min_range) - Battle.ENGAGE_TOLERANCE or d > float(w.max_range) + Battle.ENGAGE_TOLERANCE:
			continue
		var salvos := 1 + int(floor(ORDER_PERIOD / maxf(float(w.reload_time), 0.01)))
		add += float(w.heat_per_shot) * float(w.shots_per_salvo) * salvos
	if u.heat() <= 0.0:
		return false
	return u.heat() + add > u.heat_capacity()


## True if a working weapon of `u` has `e` inside its range limits (with
## the battle's tolerance).
static func reaches(u: SimUnit, e: SimUnit) -> bool:
	var d := u.position.distance_to(e.position)
	for i in u.active_weapons():
		var w: Dictionary = u.weapon_defs[i]
		if d >= float(w.min_range) - Battle.ENGAGE_TOLERANCE and d <= float(w.max_range) + Battle.ENGAGE_TOLERANCE:
			return true
	return false


## A light with a leg gone or less than LIGHT_ARMOUR_CRIPPLED of its armour
## left (own side: the exact numbers are known).
static func crippled(u: SimUnit) -> bool:
	if u.legs_lost() > 0:
		return true
	var left := 0.0
	var total := 0.0
	for loc in SimUnit.LOCATIONS:
		left += float(u.armour[loc])
		total += float(u.max_armour[loc])
	return total > 0.0 and left < LIGHT_ARMOUR_CRIPPLED * total


## Damage a player can see on an enemy: a location with its armour gone
## (scorched on the model) or destroyed.
static func visibly_damaged(e: SimUnit) -> bool:
	for loc in SimUnit.LOCATIONS:
		if e.is_part_destroyed(loc) or float(e.armour[loc]) <= 0.0:
			return true
	return false


## Enemies of `u` its side has spotted, nearest first (ties by id).
static func enemies(b: Battle, u: SimUnit) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	for e in b.units:
		if not e.destroyed and e.side != u.side and b.is_spotted(u.side, e):
			out.append(e)
	out.sort_custom(func(a: SimUnit, c: SimUnit) -> bool:
		var da := u.position.distance_squared_to(a.position)
		var dc := u.position.distance_squared_to(c.position)
		return da < dc or (da == dc and a.id < c.id))
	return out


## Living units of `u`'s side other than `u`, optionally only these classes.
static func allies(b: Battle, u: SimUnit, classes: Array = []) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	for a in b.units:
		if a.destroyed or a.id == u.id or a.side != u.side:
			continue
		if not classes.is_empty() and not _class_of(a) in classes:
			continue
		out.append(a)
	return out


## Squadmates of `u` with an attack order on `e`.
static func _attackers(b: Battle, u: SimUnit, e: SimUnit) -> int:
	var n := 0
	for a in b.units:
		if a != u and not a.destroyed and a.side == u.side \
				and a.order_target == e.id:
			n += 1
	return n


## The smallest minimum range among the working weapons.
static func _min_reach(u: SimUnit) -> float:
	var best := INF
	for i in u.active_weapons():
		best = minf(best, float(u.weapon_defs[i].min_range))
	return 0.0 if best == INF else best


## Unit direction from `from` to `u`; when they stand on the same spot, the
## direction toward `u`'s own start line.
static func _away(st: Dictionary, u: SimUnit, from: SimUnit) -> Vector2:
	var v := u.position - from.position
	if v.length_squared() > 1e-6:
		return v.normalized()
	var home: Vector2 = st.home.get(u.side, Vector2.ZERO)
	v = home - u.position
	if v.length_squared() > 1e-6:
		return v.normalized()
	return Vector2(0.0, 1.0) if u.side == 1 else Vector2(0.0, -1.0)


static func _clamp(p: Vector2) -> Vector2:
	return p.clamp(Vector2(-FIELD_LIMIT, -FIELD_LIMIT), Vector2(FIELD_LIMIT, FIELD_LIMIT))


## Move toward `p` (clamped to the field). A standing move whose goal is
## within GOAL_SLACK of `p` is left alone, and so is a unit standing within
## GOAL_SLACK of it.
static func _move(b: Battle, u: SimUnit, p: Vector2) -> void:
	p = _clamp(p)
	if u.move_order == SimUnit.Move.GOTO and u.move_point.distance_to(p) <= GOAL_SLACK:
		return
	# Standing within the slack of the goal: inside the band, no move.
	if u.move_order == SimUnit.Move.NONE and u.position.distance_to(p) <= GOAL_SLACK:
		return
	if u.position.distance_to(p) <= Battle.ARRIVE_RADIUS:
		if u.move_order != SimUnit.Move.NONE:
			b.order_stop(u)
		return
	b.order_move(u, p)


## Stand and hold fire: clear both the movement and the combat order.
static func _stop(b: Battle, u: SimUnit) -> void:
	if u.move_order != SimUnit.Move.NONE:
		b.order_stop(u)
	if u.has_target():
		b.order_cease_fire(u)


static func _centroid(list: Array) -> Variant:
	if list.is_empty():
		return null
	var sum := Vector2.ZERO
	for a in list:
		sum += (a as SimUnit).position
	return sum / float(list.size())


static func _hp(u: SimUnit) -> float:
	var t := 0.0
	for loc in SimUnit.LOCATIONS:
		t += float(u.armour[loc]) + float(u.structure[loc])
	return t


static func _rank(u: SimUnit) -> int:
	return int(CLASS_RANK.get(_class_of(u), 1))


static func _class_of(u: SimUnit) -> String:
	return String(u.definition.get("class", ""))


## Per-battle memory, kept on the battle object.
static func _state(b: Battle) -> Dictionary:
	if not b.has_meta("role_orders"):
		b.set_meta("role_orders", {"home": {}, "search": {}, "units": {}})
	return b.get_meta("role_orders")


static func _unit_state(st: Dictionary, u: SimUnit) -> Dictionary:
	var units: Dictionary = st.units
	if not units.has(u.id):
		units[u.id] = {"nw": -1, "r": 0.0, "back_until": -1.0, "next_back": 0.0,
			"hp": _hp(u), "hit_at": -INF}
	return units[u.id]
