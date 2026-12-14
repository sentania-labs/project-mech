extends RefCounted
class_name RoleOrders
## Opponent behaviour by weight class, for the automatic side of a fight.
## Call apply(battle) between steps, once a second is plenty (as AutoOrders
## is driven). Deterministic: no wall clock and no randomness at all, so a
## seed still gives the same fight through the battle's own generator.
## Cheap: linear scans of the unit list, no pathfinding. Every unit is
## steered with only the orders the battle exposes: move, attack, stop.
##
## Behaviour comes from the unit definition's `class` (see data/README.md).
## A unit whose class is unknown gets the old AutoOrders rule: attack the
## nearest living enemy.
##
## - light   scouts: move ahead of their line to find enemies and keep
##           moving, avoid standing in front of heavier enemies, prefer
##           targets that are already damaged, and pull back toward their
##           squad when they have lost a leg or most of their armour.
## - medium  the workhorse: stays near the heavy and assault units, engages
##           whatever they engage, and moves to cover a squadmate under fire.
## - heavy   sustained fire from range: holds at about its best weapon range
##           from its target and does not close further unless it cannot hit.
## - assault the anchor: advances slowly on the objective (the middle of the
##           surviving enemies), does not chase lights.
##
## Shared rules for every class, within the orders and state the sim
## exposes: heat (stop firing and back out of range before the weapons would
## lock at overheat) and focus fire (prefer a target a squadmate is already
## shooting when it is in range).

## A target counts as the squad's when at least this many of its units
## attack it (one scout poking at something is not the squad's fight).
const SQUAD_COMMIT := 2
## Distance (m) from the squad centre beyond which a medium does not stay
## with the heavy and assault units.
const MEDIUM_LEASH := 150.0
## Fraction of armour+structure lost before a light pulls back.
const LIGHT_WOUNDED_FRAC := 0.6
## Extra metres (on top of engage range) a scout keeps from a heavy enemy
## that is not a squad target.
const LIGHT_STANDOFF_MARGIN := 60.0
## How close a light must be before it counts as "in front of" a heavier
## enemy it is not helping to fight (m).
const HEAVY_THREAT_RADIUS := 250.0
## A heavy stands down against a light only beyond this distance (m): the
## scout is not worth spending move on, and standing still it cannot be hit.
const LIGHT_STAND_DOWN := 450.0
## A squadmate hit within this many seconds counts as under fire.
const UNDER_FIRE_WINDOW := 3.0
## How far beyond a squadmate under fire the medium covers it (m).
const COVER_DISTANCE := 60.0
## How far beyond its engage range a heavy edges in when the target is out
## of reach of every weapon and it cannot hit from where it stands (m).
const GIVE_UP_MARGIN := 150.0
## How far a heavy will walk toward an enemy it cannot yet hit: the same
## reach the assault advances on (a foe beyond this is left alone).
const HEAVY_ADVANCE_REACH := 600.0
## The assault holds this close to the objective point once there (m).
const ASSAULT_HOLD_RADIUS := 25.0
## The assault only shoots at enemies within this distance (m); beyond it
## it advances on the objective instead.
const ASSAULT_ENGAGE_RADIUS := 500.0
## Above this fraction of heat capacity, or when a ready salvo would cross
## it, the unit stops firing and backs out of the target's range to cool.
const HEAT_HOLD_FRACTION := 0.7
## How far beyond its engage range the unit falls back while heat-holding.
const HEAT_BACKOFF_MARGIN := 40.0


static func apply(b: Battle, side: int = -1) -> void:
	# With `side` given, only that side's living units are ordered (the
	# playable battle's automatic side); the player's side keeps its own.
	# Per-unit memory of when each enemy was last hit, so "under fire"
	# survives the event list being cleared between calls.
	if not b.has_meta("role_orders"):
		b.set_meta("role_orders", {})
	var memory: Dictionary = b.get_meta("role_orders")
	for e in b.events:
		if e.type == "hit":
			var victim := b.get_unit(e.unit)
			var shooter := b.get_unit(e.source) if e.source >= 0 else null
			if victim != null and shooter != null and shooter.side != victim.side:
				memory[victim.id] = b.elapsed
	var under_fire := _under_fire(b, memory)
	# Squad commitments are read from every side's orders, including the
	# player's: the automatic side's focus fire follows the whole fight.
	var squad_targets := {}
	for u in b.units:
		if u.destroyed:
			continue
		if not squad_targets.has(u.side):
			squad_targets[u.side] = _squad_targets(b, u.side)
	for u in b.units:
		if u.destroyed or (side >= 0 and u.side != side):
			continue
		match _class_of(u):
			"light":
				_order_light(b, u, squad_targets[u.side], under_fire)
			"medium":
				_order_medium(b, u, squad_targets[u.side], under_fire)
			"heavy":
				_order_heavy(b, u, squad_targets[u.side], under_fire)
			"assault":
				_order_assault(b, u, squad_targets[u.side], under_fire)
			_:
				_order_nearest(b, u)


## The enemies a side commits to: target id -> number of that side's living
## units attacking it, for targets with at least SQUAD_COMMIT attackers.
## This is what the side's units fight together (focus fire), and what
## each of its units reads as "the squad's targets".
static func _squad_targets(b: Battle, side: int) -> Dictionary:
	var counts := {}
	for u in b.units:
		if u.destroyed or u.side != side or u.order != SimUnit.Order.ATTACK:
			continue
		var t := b.get_unit(u.order_target)
		if t == null or t.destroyed:
			continue
		# The enemies this side commits to: only enemies of the side count.
		if t.side == side:
			continue
		counts[t.id] = counts.get(t.id, 0) + 1
	var out := {}
	for id in counts:
		if counts[id] >= SQUAD_COMMIT:
			out[id] = counts[id]
	return out


# --- light: the scout --------------------------------------------------------

static func _order_light(b: Battle, u: SimUnit, squad_targets: Dictionary, under_fire: Dictionary) -> void:
	# A scout out of weapons (its last gun arm gone) is out of the fight
	# whatever else it is: chasing an armed attacker is a fight it cannot
	# stall, so it withdraws first, before any other branch.
	if u.active_weapons().is_empty():
		var foe0 := nearest_enemy(b, u)
		var home0: Variant = squad_centre(b, u)
		if home0 != null:
			if u.position.distance_to(home0) > Battle.ARRIVE_RADIUS:
				b.order_move(u, home0)
			elif u.order != SimUnit.Order.STOP:
				b.order_stop(u)
			return
		if foe0 != null:
			# Alone and disarmed: keep its distance for good. Once away,
			# stay away; pacing back and forth within stand-down range
			# would let a chasing enemy eventually catch it.
			var away := u.position.distance_to(foe0.position) > LIGHT_STAND_DOWN
			if not away:
				b.order_move(u, u.position + (u.position - foe0.position).normalized() * LIGHT_STAND_DOWN)
			return
	if crippled(u):
		# Lost a leg or most of its armour: pull back toward the squad and
		# heal, while the squad is out of danger. The scout does not stand
		# and trade: it keeps firing at whatever is closest as it withdraws,
		# and fights from where it stands when cornered or already there.
		# A scout out of weapons does not stand in the open at all: it
		# withdraws to the squad whatever the danger, and when the squad
		# itself is gone, it keeps its distance from the enemy instead of
		# sitting beside it.
		var foe := nearest_enemy(b, u)
		var home: Variant = squad_centre(b, u)
		if u.active_weapons().is_empty():
			# (handled before this branch: a disarmed scout never reaches here)
			pass
		if foe != null and (u.order != SimUnit.Order.ATTACK or b.get_unit(u.order_target) != foe):
			b.order_attack(u, foe)
		# The withdrawal ends where the squad is, and the scout fights from
		# there: it does not drag the squad's centre toward the enemy to
		# keep withdrawing.
		if home != null and u.position.distance_to(home) > Battle.ARRIVE_RADIUS \
				and u.order != SimUnit.Order.MOVE:
			b.order_move(u, home)
			return
		# No squad to withdraw to and a foe bearing: keep the stand-off
		# distance while firing, instead of standing beside it.
		if foe != null and u.position.distance_to(foe.position) < LIGHT_STAND_DOWN:
			b.order_move(u, u.position + (u.position - foe.position).normalized() * LIGHT_STAND_DOWN)
			return
		if foe == null and u.order != SimUnit.Order.STOP:
			b.order_stop(u)
		return
	# Probe ahead of its own line, toward where the enemies are.
	var probe: Variant = _probe_point(b, u)
	if probe != null:
		b.order_move(u, probe)
		return
	_fight_at_home(b, u, squad_targets, under_fire)


## Attack the best target from wherever the light stands, keeping its
## standoff from unshared heavies. A target only its own weapons cannot
## reach is not attacked: standing 567 m from guns that reach 360 m and
## shooting at it is the nearest-enemy stall, and the probe above already
## walks the scout toward a fight it can join.
static func _fight_at_home(b: Battle, u: SimUnit, squad_targets: Dictionary, under_fire: Dictionary) -> void:
	var target := _pick_light_target(b, u, squad_targets, under_fire)
	if target != null and not _in_weapon_range(u, target):
		target = null
	if target == null:
		if u.order != SimUnit.Order.STOP:
			b.order_stop(u)
		return
	if u.order != SimUnit.Order.ATTACK or b.get_unit(u.order_target) != target:
		b.order_attack(u, target)
	if _heat_holding(u):
		# Out of the target's firing range while the heatsink recovers:
		# a hot gun must not fire itself into a shutdown.
		var cool := u.engage_range() + HEAT_BACKOFF_MARGIN
		var to_t := target.position - u.position
		if to_t.length_squared() > 1e-8 and to_t.length() < cool:
			b.order_move(u, target.position - to_t.normalized() * cool)
		return
	_keep_light_off_heavies(b, u, target)


## Where the scout moves ahead to: a point LIGHT_PROBE_AHEAD metres past
## the middle of its own side, toward the enemies. Null when there is no
## squad front to probe past, the light is already at or past it, enemies
## are close enough to fight, or there are no enemies.
const LIGHT_PROBE_AHEAD := 120.0
## Enemies this close count as found: the scout fights instead of probing.
const LIGHT_ENGAGED_RADIUS := 250.0

static func _probe_point(b: Battle, u: SimUnit) -> Variant:
	var foes := enemies(b, u)
	if foes.is_empty() or u.position.distance_to(foes[0].position) < LIGHT_ENGAGED_RADIUS:
		return null
	var centre: Variant = squad_centre(b, u)
	if centre == null:
		return null  # no squad front to probe past
	var middle := Vector2.ZERO
	for e in foes:
		middle += e.position
	middle /= float(foes.size())
	var dir: Vector2 = (middle - centre).normalized()
	if dir == Vector2.ZERO:
		return null
	# Already at or past the squad's front: hold here and fight instead.
	if (u.position - centre).dot(dir) >= -Battle.ARRIVE_RADIUS:
		return null
	return centre + dir * LIGHT_PROBE_AHEAD


## Higher is better: squad targets the squad is committed to come first
## (the medium fights where the fight is), then enemies already damaged,
## then the nearest. Heavies only where the squad is committed to them too,
## and never one it would have to stand close to fight alone.
static func _pick_light_target(b: Battle, u: SimUnit, squad_targets: Dictionary, under_fire: Dictionary) -> SimUnit:
	var best: SimUnit = null
	var best_score := -INF
	for e in enemies(b, u):
		var d := u.position.distance_to(e.position)
		var score := -d
		if damaged(e):
			score += 250.0
		if squad_targets.has(e.id):
			score += 120.0
		if under_fire.has(e.id):
			score += 60.0
		if _class_of(e) == "heavy" and not squad_targets.has(e.id):
			if d < HEAVY_THREAT_RADIUS:
				# Avoid standing in front of a heavier enemy, but a gun
				# that already bears is fired: going deaf to a heavy in
				# weapon range left the scout in STOP with a ready gun.
				if not _in_weapon_range(u, e):
					continue
				score -= 2.0e6  # last resort, only when nothing else bears
			else:
				score -= 1.0e6  # fine only from well away
		if score > best_score:
			best_score = score
			best = e
	return best


## The medium's target: what the squad is committed to (focus fire, the
## fight is there anyway), else the nearest enemy within its own weapons'
## reach. A light is chased only when it is close: a scout that poked in
## from far away is not worth walking the medium out of the heavy guns'
## reach to chase. Null when nothing is worth engaging; the medium then
## covers a squadmate under fire or holds ground.
static func _pick_medium_target(b: Battle, u: SimUnit, squad_targets: Dictionary) -> SimUnit:
	var shared := _nearest_squad_target(b, u, squad_targets)
	if shared == null:
		# One ally already on a target is a fight worth joining when the
		# medium's own gun reaches it: a single commitment is not the squad
		# commitment (two attackers), but it is still where the fight is.
		shared = _nearest_single_commitment(b, u)
	if shared == null:
		shared = _nearest_reachable_enemy(b, u)
	if shared != null and _class_of(shared) == "light" \
			and u.position.distance_to(shared.position) > LIGHT_STAND_DOWN:
		return null  # a scout that poked in from far away is not chased
	return shared


## The nearest enemy one ally is already attacking and the medium's own
## weapons can reach, or null.
static func _nearest_single_commitment(b: Battle, u: SimUnit) -> SimUnit:
	var best: SimUnit = null
	var best_d := INF
	for e in enemies(b, u):
		var attackers := 0
		for a in b.units:
			if a.destroyed or a.side != u.side or a.order != SimUnit.Order.ATTACK:
				continue
			if b.get_unit(a.order_target) == e:
				attackers += 1
		if attackers < 1:
			continue
		var d := u.position.distance_squared_to(e.position)
		if d < best_d and _in_weapon_range(u, e):
			best_d = d
			best = e
	return best


## A scout fighting a heavy that is not a squad target keeps its distance
## instead of standing in front of it.
static func _keep_light_off_heavies(b: Battle, u: SimUnit, target: SimUnit) -> void:
	if _class_of(target) != "heavy" or not u.can_move():
		return
	var to_t := target.position - u.position
	# Out of the heavy's guns' reach, but never so far that the scout's own
	# guns lose the target: a standoff it cannot shoot from is a scout in
	# STOP with a ready gun.
	var heavy_reach := 0.0
	for i in target.active_weapons():
		heavy_reach = maxf(heavy_reach, float(target.weapon_defs[i].max_range))
	var stand := heavy_reach + LIGHT_STANDOFF_MARGIN
	if to_t.length_squared() > 0.0 and to_t.length() < stand:
		if _in_weapon_range(u, target):
			return  # already a fight it can have
		b.order_move(u, target.position - to_t.normalized() * stand)


## A light with a leg gone, or most of its armour lost.
static func crippled(u: SimUnit) -> bool:
	return u.legs_lost() > 0 or _damage_fraction(u) >= LIGHT_WOUNDED_FRAC


# --- medium: the workhorse ----------------------------------------------------

static func _order_medium(b: Battle, u: SimUnit, squad_targets: Dictionary, under_fire: Dictionary) -> void:
	# Stay with the heavy and assault units.
	var home: Variant = squad_centre(b, u, ["heavy", "assault"])
	if home == null:
		home = squad_centre(b, u)
	if home != null and u.position.distance_to(home) > MEDIUM_LEASH and u.can_move():
		b.order_move(u, home)
		return
	# Stay with the fight: engage what the squad is shooting when a weapon
	# can reach it (focus fire), else what is within the medium's own reach,
	# damaged ones first. A target beyond every weapon's reach is not worth
	# walking alone into the enemy's long guns; the medium holds where the
	# squad is and shoots what comes, or covers a squadmate under fire.
	# Anything within its own weapons' reach at the squad's feet is fought
	# like anything else, scout or not: nothing stands ignored beside the
	# fight.
	var shared := _pick_medium_target(b, u, squad_targets)
	if shared == null:
		shared = _nearest_reachable_enemy(b, u)
	if shared != null:
		b.order_attack(u, shared)
		if _heat_holding(u):
			# Out of the target's firing range while the heatsink
			# recovers: a hot gun must not fire itself into a shutdown.
			var cool := u.engage_range() + HEAT_BACKOFF_MARGIN
			var to_t := shared.position - u.position
			if to_t.length_squared() > 1e-8 and to_t.length() < cool:
				b.order_move(u, shared.position - to_t.normalized() * cool)
		return
	# Nothing in reach: cover a squadmate under fire.
	var cover: Variant = _cover_point(b, u, under_fire)
	if cover != null:
		b.order_move(u, cover)
		return
	# Nothing to do: hold ground and shoot whatever comes.
	if u.order != SimUnit.Order.STOP:
		b.order_stop(u)


## The nearest squad target a working weapon of `u` can reach; null if none.
static func _nearest_squad_target(b: Battle, u: SimUnit, squad_targets: Dictionary) -> SimUnit:
	var best: SimUnit = null
	var best_d := INF
	for t in squad_targets:
		var e := b.get_unit(t)
		if e == null or e.destroyed:
			continue
		var d := u.position.distance_squared_to(e.position)
		if d < best_d and _in_weapon_range(u, e):
			best_d = d
			best = e
	return best


## The nearest enemy a working weapon of `u` can reach, damaged ones first;
## null when nothing is within reach.
static func _nearest_reachable_enemy(b: Battle, u: SimUnit) -> SimUnit:
	var damaged_target := _nearest_damaged(b, u)
	if damaged_target != null and _in_weapon_range(u, damaged_target):
		return damaged_target
	for e in enemies(b, u):
		if _in_weapon_range(u, e):
			return e
	return null


## A point COVER_DISTANCE beyond a squadmate that was recently hit, on the
## far side from its nearest enemy: the medium steps into the fight for it.
## Null if nobody is under fire.
static func _cover_point(b: Battle, u: SimUnit, under_fire: Dictionary) -> Variant:
	var best: SimUnit = null
	var best_age := INF
	for a in allies(b, u):
		if under_fire.has(a.id) and float(under_fire[a.id]) < best_age:
			best = a
			best_age = float(under_fire[a.id])
	if best == null:
		return null
	var shooter := nearest_enemy(b, best)
	if shooter == null:
		return best.position
	return best.position + (best.position - shooter.position).normalized() * COVER_DISTANCE


# --- heavy: sustained fire from range ------------------------------------------

static func _order_heavy(b: Battle, u: SimUnit, squad_targets: Dictionary, under_fire: Dictionary) -> void:
	var target := _pick_heavy_target(b, u, squad_targets)
	if target == null:
		if u.order != SimUnit.Order.STOP:
			b.order_stop(u)
		return
	if u.order != SimUnit.Order.ATTACK or b.get_unit(u.order_target) != target:
		b.order_attack(u, target)
	_hold_range(b, u, target)


## Sustained fire from range. An attack order closes only to the heavy's
## engage range, and the battle holds it there, so at or outside that range
## the heavy stands and fires. What the heavy adds: back away when a target
## that can shoot back closes inside that range, and edge in when the target
## is beyond every weapon's reach, where standing still it cannot hit at
## all. A target that cannot reach it (a scout that poked, a gun out of
## range) does not draw the heavy off its ground.
static func _hold_range(b: Battle, u: SimUnit, target: SimUnit) -> void:
	if not u.can_move():
		return
	if _heat_holding(u):
		# Out of the target's firing range while the heatsink recovers.
		var cool := u.engage_range() + HEAT_BACKOFF_MARGIN
		var to_t_cool := target.position - u.position
		if to_t_cool.length_squared() > 1e-8 and to_t_cool.length() < cool:
			b.order_move(u, target.position - to_t_cool.normalized() * cool)
		return
	var hold := u.engage_range()
	var reach := _weapon_reach(u)
	var to_t := target.position - u.position
	var d := to_t.length()
	if d <= Battle.ENGAGE_TOLERANCE or not _threatens(target, u):
		return
	if d < hold - Battle.ENGAGE_TOLERANCE:
		# Too close for its best guns: fall back to hold distance, away
		# from the target (the target is at to_t from the unit, so the
		# stand-off point is the target minus the unit-to-target
		# direction). Fleeing only buys distance when the target is
		# slower than the heavy; against an equal or faster foe it can
		# never catch up, so the heavy stands and trades blows from
		# where it is rather than run forever without firing.
		if target.max_speed >= u.max_speed:
			return
		b.order_move(u, target.position - to_t.normalized() * hold)
	elif d > reach + GIVE_UP_MARGIN:
		# Cannot hit from here: move to a range where it can.
		var edge := clampf(hold, reach - GIVE_UP_MARGIN, reach)
		b.order_move(u, target.position - to_t.normalized() * edge)

## Farthest distance any working weapon reaches (0 with no weapons).
static func _weapon_reach(u: SimUnit) -> float:
	var best := 0.0
	for i in u.active_weapons():
		best = maxf(best, float(u.weapon_defs[i].max_range))
	return best


## True if `a` has a working weapon that can reach `b` right now.
static func _threatens(a: SimUnit, b: SimUnit) -> bool:
	var working := a.active_weapons()
	if working.is_empty():
		return false
	var d := a.position.distance_to(b.position)
	for i in working:
		var w: Dictionary = a.weapon_defs[i]
		if d >= float(w.min_range) and d <= float(w.max_range):
			return true
	return false


## A squad target the squad is committed to wins; else the nearest enemy
## within reach of the heavy's weapons. A light is a fight only when it is
## close: beyond LIGHT_STAND_DOWN the heavy stands down rather than spend
## its move running scouts down.
static func _pick_heavy_target(b: Battle, u: SimUnit, squad_targets: Dictionary) -> SimUnit:
	var best: SimUnit = null
	var best_d := INF
	for id in squad_targets:
		var t := b.get_unit(id)
		if t == null or t.destroyed or _class_of(t) == "light":
			continue
		var d := u.position.distance_squared_to(t.position)
		if d < best_d:
			best_d = d
			best = t
	if best != null:
		return best
	var reach := _weapon_reach(u)
	for e in enemies(b, u):
		if _class_of(e) == "light" and u.position.distance_to(e.position) > LIGHT_STAND_DOWN:
			continue  # scouts too far to bother with
		var d2 := u.position.distance_squared_to(e.position)
		if d2 > HEAVY_ADVANCE_REACH * HEAVY_ADVANCE_REACH:
			continue  # not a fight from here
		if d2 < best_d:
			best_d = d2
			best = e
	return best


# --- assault: the anchor --------------------------------------------------------

static func _order_assault(b: Battle, u: SimUnit, squad_targets: Dictionary, under_fire: Dictionary) -> void:
	# Fight what is worth fighting, never chase lights; with nothing to
	# shoot, advance slowly on the objective: the middle of the surviving
	# enemies.
	var target := _pick_assault_target(b, u, squad_targets)
	if target != null:
		if u.order != SimUnit.Order.ATTACK or b.get_unit(u.order_target) != target:
			b.order_attack(u, target)
		if _heat_holding(u):
			# Out of the target's firing range while the heatsink recovers.
			var cool := u.engage_range() + HEAT_BACKOFF_MARGIN
			var to_t := target.position - u.position
			if to_t.length_squared() > 1e-8 and to_t.length() < cool:
				b.order_move(u, target.position - to_t.normalized() * cool)
		elif not _in_weapon_range(u, target):
			# Under the target's minimum range or at an angle: no gun
			# bears. Step to a range where one does, rather than stand
			# and trade blows it cannot answer.
			var stand := u.engage_range()
			var to_t2 := target.position - u.position
			if to_t2.length_squared() > 1e-8 and to_t2.length() > Battle.ENGAGE_TOLERANCE:
				b.order_move(u, target.position - to_t2.normalized() * stand)
		return
	var objective: Variant = _objective(b, u)
	if objective != null and u.can_move() \
			and u.position.distance_to(objective) > ASSAULT_HOLD_RADIUS:
		if u.order != SimUnit.Order.MOVE or u.order_point.distance_squared_to(objective) > 1.0:
			b.order_move(u, objective)
	elif u.order != SimUnit.Order.STOP:
		b.order_stop(u)


## The enemy's largest surviving unit, preferring one the squad is already
## shooting and one within weapon range. Lights within HEAVY_THREAT_RADIUS
## are not chased; further ones only as a last resort. Null when even that
## is out of reach: the assault advances instead.
static func _pick_assault_target(b: Battle, u: SimUnit, squad_targets: Dictionary) -> SimUnit:
	var best: SimUnit = null
	var best_score := -INF
	for e in enemies(b, u):
		var d := u.position.distance_to(e.position)
		if d > ASSAULT_ENGAGE_RADIUS:
			continue  # advances on the objective instead of shooting at distance
		if e.active_weapons().is_empty():
			continue  # disarmed: cannot answer, and standing on one to
			# shoot nothing would stall the fight to the time limit
		var score := -d * d
		if _class_of(e) == "light":
			# Does not chase lights across the field, but a light at its
			# feet is shot like anything else: standing over one shooting
			# nothing would stall the fight.
			if d > LIGHT_STAND_DOWN:
				continue
			score -= 1.0e9
		score -= float(e.definition.get("mass", 0.0)) * 1.0e6  # the largest first
		if squad_targets.has(e.id):
			score += 5.0e8
		if score > best_score:
			best_score = score
			best = e
	return best


## The assault advances on: the middle of the enemies it can still fight
## (anything within its guns' reach or the advance radius). Enemies it
## will not engage (a scout across the field) do not drag the objective.
## A disarmed enemy cannot fight at all: walking across the field to sit
## on one stalls the fight to the time limit, so it is no objective. An
## armed enemy beyond even the advance radius still counts: it may be the
## last one left, and the assault must advance on it rather than stall.
static func _objective(b: Battle, u: SimUnit) -> Variant:
	var foes := enemies(b, u)
	if foes.is_empty():
		return null
	var near := 0
	var sum := Vector2.ZERO
	for e in foes:
		if e.active_weapons().is_empty():
			continue  # disarmed: cannot fight, not worth walking to
		if _class_of(e) == "light" and u.position.distance_to(e.position) > LIGHT_STAND_DOWN:
			continue  # a scout across the field is not an objective: the
			# assault does not chase lights it cannot shoot
		sum += e.position
		near += 1
	if near == 0:
		return null
	var best: SimUnit = null
	var best_d := INF
	for e in foes:
		if e.active_weapons().is_empty():
			continue
		if _class_of(e) == "light" and u.position.distance_to(e.position) > LIGHT_STAND_DOWN:
			continue
		var d := u.position.distance_to(e.position)
		if d < best_d:
			best_d = d
			best = e
	if best != null and best_d > ASSAULT_ENGAGE_RADIUS:
		return best.position  # lone armed enemy far off: advance on it
	return sum / float(near)


# --- shared: heat, range, helpers ----------------------------------------------

## True if the unit could engage `e` from where it stands: at least one
## working weapon has `e` within its range limits. A unit with no working
## weapons can always engage (it walks up to fight).
static func _in_weapon_range(u: SimUnit, e: SimUnit) -> bool:
	var working := u.active_weapons()
	if working.is_empty():
		return true
	var d := u.position.distance_to(e.position)
	for i in working:
		var w: Dictionary = u.weapon_defs[i]
		if d >= float(w.min_range) and d <= float(w.max_range):
			return true
	return false


## True while `u` should not fire: overheated, or one ready salvo would
## take it past the heat hold fraction of its capacity. The unit then backs
## out of the target's firing range to cool.
static func _heat_holding(u: SimUnit) -> bool:
	if u.is_overheated():
		return true
	var salvo_heat := 0.0
	var any_ready := false
	for i in u.active_weapons():
		var w: Dictionary = u.weapon_defs[i]
		# The salvo would fire at the engage range or wherever the target is.
		if u.weapon_state.can_fire(i, u.engage_range()) or u.weapon_state.can_fire(i, 0.0):
			any_ready = true
			salvo_heat += float(w.heat_per_shot) * float(w.shots_per_salvo)
	return any_ready and u.heat() + salvo_heat > HEAT_HOLD_FRACTION * u.heat_capacity()


## Enemies of `u` its side has spotted, closest first: the role orders
## fight what the side has seen, as AutoOrders and the display do. A
## hidden enemy is never a target, never an objective, and never drags
## the scout's probe.
static func enemies(b: Battle, u: SimUnit) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	for e in b.units:
		if not e.destroyed and e.side != u.side and b.is_spotted(u.side, e):
			out.append(e)
	out.sort_custom(func(a: SimUnit, c: SimUnit) -> bool:
		return u.position.distance_squared_to(a.position) < u.position.distance_squared_to(c.position))
	return out


## Living units of `u`'s side other than `u`, optionally only those whose
## class is in `classes`.
static func allies(b: Battle, u: SimUnit, classes: Array = []) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	for a in b.units:
		if a.destroyed or a.id == u.id or a.side != u.side:
			continue
		if not classes.is_empty() and not _class_of(a) in classes:
			continue
		out.append(a)
	return out


## The nearest living enemy, as AutoOrders.nearest_enemy.
static func nearest_enemy(b: Battle, u: SimUnit) -> SimUnit:
	return AutoOrders.nearest_enemy(b, u)


## Centre of the living units of `u`'s side other than `u` (optionally only
## those of the given classes); null if there are none.
static func squad_centre(b: Battle, u: SimUnit, classes: Array = []) -> Variant:
	var mates := allies(b, u, classes)
	if mates.is_empty():
		return null
	var sum := Vector2.ZERO
	for a in mates:
		sum += a.position
	return sum / float(mates.size())


## Enemy id -> simulated seconds since it was last hit by the other side,
## counting hits still in flight as now. Only enemies hit within the last
## UNDER_FIRE_WINDOW seconds are in the dictionary.
static func _under_fire(b: Battle, memory: Dictionary) -> Dictionary:
	var out := {}
	for id in memory:
		var age := b.elapsed - float(memory[id])
		if age <= UNDER_FIRE_WINDOW:
			out[id] = age
	for s in b.shots:
		var t := b.get_unit(s.target)
		if t != null and not t.destroyed:
			out[t.id] = 0.0
	return out


## Fraction of total armour + structure lost.
static func _damage_fraction(u: SimUnit) -> float:
	var total := 0.0
	var left := 0.0
	for loc in SimUnit.LOCATIONS:
		total += float(u.max_armour[loc]) + float(u.max_structure[loc])
		left += float(u.armour[loc]) + float(u.structure[loc])
	return 1.0 - left / total if total > 0.0 else 0.0


static func damaged(u: SimUnit) -> bool:
	return _damage_fraction(u) > 0.0


## The nearest living enemy that has taken some damage; null if none has.
static func _nearest_damaged(b: Battle, u: SimUnit) -> SimUnit:
	for e in enemies(b, u):
		if damaged(e):
			return e
	return null


## The old rule: attack the nearest living enemy, keeping the target on a tie.
static func _order_nearest(b: Battle, u: SimUnit) -> void:
	var nearest := nearest_enemy(b, u)
	if nearest == null:
		if u.order != SimUnit.Order.STOP:
			b.order_stop(u)
	elif u.order != SimUnit.Order.ATTACK or b.get_unit(u.order_target) != nearest:
		b.order_attack(u, nearest)


static func _class_of(u: SimUnit) -> String:
	return String(u.definition.get("class", ""))