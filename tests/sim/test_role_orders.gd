extends TestCase
## RoleOrders: behaviour by weight class, range keeping, focus fire, heat,
## and the reproductions from the review (REVIEW.md) of the first version.
## Every behaviour is driven through RoleOrders.apply and the battle's own
## stepping, once a second as the skirmish and the game do.

const F = preload("res://tests/sim/sim_fixtures.gd")
const Skirmish = preload("res://tools/skirmish.gd")


static func weapons() -> Dictionary:
	var w: Dictionary = F.weapons()
	w["long"] = F._weapon(1, 1, 2.0, 0, 300, 400, 0, 1)        # R = 300 m
	w["sniper"] = F._weapon(1, 1, 2.0, 0, 500, 600, 0, 1)
	w["flit"] = F._weapon(1, 1, 1.8, 35, 180, 360, 0, 1)       # 35 m minimum
	w["siege"] = F._weapon(40, 1, 4.0, 110, 620, 950, 0, 1)     # 110 m minimum
	w["hot"] = F._weapon(1, 60, 1.5, 0, 200, 300, 0, 1)        # 60 heat a salvo
	return w


static func battle(seed_value: int = 1) -> Battle:
	return Battle.new(seed_value, weapons())


## A fixture mech of `cls` with one `weapon` on `loc`.
static func def_of(cls: String, weapon: String, speed: float = 10.0, loc: String = "torso") -> Dictionary:
	var d := F.mech_def()
	d["class"] = cls
	d["mass"] = {"light": 25, "medium": 50, "heavy": 70, "assault": 95}[cls]
	d["top_speed"] = speed
	d["turn_rate"] = PI
	d["weapon_mounts"] = [{"weapon_id": weapon, "location": loc}]
	return d


## Armour that does not run out in a test.
static func tough(d: Dictionary) -> Dictionary:
	for loc in d.locations:
		d.locations[loc].armour = 5000
	return d


static func spot_all(b: Battle) -> void:
	for side in [1, 2]:
		b.spotted[side] = b.units.filter(func(x): return x.side != side).map(func(x): return x.id)


## Step `seconds`, applying RoleOrders for `side` (-1 all) once a second,
## draining events every step as the game does. `tick` gets (time) after
## each apply; `events` gets every event.
static func drive(b: Battle, seconds: float, side: int = -1, tick: Callable = Callable(), events: Array = []) -> void:
	RoleOrders.apply(b, side)
	for i in int(round(seconds * Battle.STEPS_PER_SECOND)):
		b.step()
		if b.step_count % Battle.STEPS_PER_SECOND == 0:
			RoleOrders.apply(b, side)
			if tick.is_valid():
				tick.call(b.time())
		events.append_array(b.take_events())


static func fired(events: Array, unit: SimUnit) -> int:
	return events.filter(func(e): return e.type == "weapon_fired" and e.unit == unit.id).size()


# --- heavy: the band ------------------------------------------------------------

func test_heavy_advances_then_holds_without_moving() -> void:
	var b := battle()
	var heavy := b.add_unit(def_of("heavy", "long"), 1, Vector2(0, 500), 0.0)
	var foe := b.add_unit(tough(def_of("medium", "touch", 4.0)), 2, Vector2.ZERO, PI)
	spot_all(b)
	check_eq(heavy.engage_range(), 300.0, "R is the engage range")
	var moves := [0]
	var held: Array[Vector2] = []
	var events := []
	drive(b, 40.0, 1, func(t):
		if heavy.move_order == SimUnit.Move.GOTO:
			moves[0] += 1
		if t >= 25.0:
			held.append(heavy.position), events)
	check_eq(moves[0], 0, "the heavy never takes a move order against a target beyond R")
	check(heavy.has_target(), "attacking")
	check(absf(heavy.position.distance_to(foe.position) - 300.0) < 1.0,
		"holds at R: %.1f" % heavy.position.distance_to(foe.position))
	check(held.all(func(p): return p.distance_to(held[0]) < 0.01), "no move inside the band")
	var first_shot: Array = events.filter(func(e): return e.type == "weapon_fired" and e.unit == heavy.id)
	check(not first_shot.is_empty() and first_shot[0].distance > 300.5, "fires on the way in")


func test_heavy_steps_back_once_when_faster_and_waits_the_cooldown() -> void:
	var b := battle()
	var heavy := b.add_unit(tough(def_of("heavy", "long", 10.0)), 1, Vector2(0, 150), 0.0)
	# A slower foe that walks up to touch range and keeps following.
	var foe := b.add_unit(tough(def_of("assault", "touch", 3.0)), 2, Vector2.ZERO, PI)
	spot_all(b)
	b.order_attack(foe, heavy)
	var starts: Array[float] = []
	var ends: Array[float] = []
	var was_moving := [false]
	var events := []
	drive(b, 60.0, 1, func(t):
		var moving := heavy.move_order == SimUnit.Move.GOTO
		if moving and not was_moving[0]:
			starts.append(t)
		if was_moving[0] and not moving:
			ends.append(t)
		was_moving[0] = moving
		b.order_attack(foe, heavy), events)
	check(starts.size() >= 2, "it steps back from a slower foe inside 0.6 R (%d)" % starts.size())
	for i in range(1, starts.size()):
		check(starts[i] - ends[i - 1] >= RoleOrders.BACK_STEP_COOLDOWN - 0.01,
			"8 s between back-steps: ended %.0f, next %.0f" % [ends[i - 1], starts[i]])
	check(fired(events, heavy) >= 10, "and fights between them (%d salvos)" % fired(events, heavy))


func test_heavy_stands_and_fights_a_faster_foe() -> void:
	var b := battle()
	var heavy := b.add_unit(tough(def_of("heavy", "long", 10.0)), 1, Vector2(0, 100), 0.0)
	var foe := b.add_unit(tough(def_of("light", "touch", 20.0)), 2, Vector2.ZERO, PI)
	spot_all(b)
	var moves := [0]
	var events := []
	drive(b, 20.0, 1, func(_t):
		if heavy.move_order != SimUnit.Move.PURSUE or not heavy.has_target():
			moves[0] += 1, events)
	check_eq(moves[0], 0, "never anything but an attack order against a faster foe")
	check(fired(events, heavy) >= 8, "fires (%d)" % fired(events, heavy))


func test_heavy_closes_on_a_foe_beyond_its_reach() -> void:
	# Review: a 400 m heavy and a 300 m medium 600 m apart both sat in STOP.
	var b := battle()
	var heavy := b.add_unit(tough(def_of("heavy", "long")), 1, Vector2(0, 600), 0.0)
	var med := b.add_unit(tough(def_of("medium", "gun")), 2, Vector2.ZERO, PI)
	spot_all(b)
	var events := []
	drive(b, 60.0, -1, Callable(), events)
	check(fired(events, heavy) > 5, "the heavy closes and fires (%d)" % fired(events, heavy))
	check(heavy.position.distance_to(med.position) <= 400.0, "within its reach")


# --- light: the scout -----------------------------------------------------------

func test_light_withdraws_to_its_squad_when_crippled() -> void:
	for how in ["leg", "armour"]:
		var b := battle()
		var scout := b.add_unit(def_of("light", "scout_gun", 20.0), 1, Vector2(0, 100), PI)
		var mate := b.add_unit(tough(def_of("heavy", "long")), 1, Vector2(0, 400), 0.0)
		var foe := b.add_unit(tough(def_of("medium", "touch", 2.0)), 2, Vector2.ZERO, PI)
		spot_all(b)
		if how == "leg":
			b.damage_location(scout, "leg_left", 1000.0)
		else:
			# All armour gone, structure whole: crippled by armour, not by the
			# share of armour and structure together.
			for loc in SimUnit.LOCATIONS:
				scout.armour[loc] = 0.0
		check(RoleOrders.crippled(scout), "%s: crippled" % how)
		var start := scout.position.distance_to(mate.position)
		drive(b, 90.0, 1)
		var now := scout.position.distance_to(mate.position)
		check(now < start - 100.0 and now <= RoleOrders.REGROUP_RADIUS + 15.0,
			"%s: back with the squad (%.0f m from it, was %.0f)" % [how, now, start])


func test_healthy_light_fires_at_a_heavy_in_reach() -> void:
	# Review: a scout with a ready gun 100 m from a lone heavy sat in STOP.
	var b := battle()
	var scout := b.add_unit(tough(def_of("light", "flit", 20.0)), 1, Vector2(0, 100), PI)
	b.add_unit(tough(def_of("heavy", "touch", 10.0)), 2, Vector2.ZERO, PI)
	spot_all(b)
	var stops := [0]
	var events := []
	drive(b, 12.0, 1, func(_t):
		if (scout.move_order == SimUnit.Move.NONE and not scout.has_target()):
			stops[0] += 1, events)
	check_eq(stops[0], 0, "never standing idle")
	check(fired(events, scout) >= 4, "fires (%d)" % fired(events, scout))


func test_light_does_not_flip_between_attack_and_move() -> void:
	# Review seed 6: a scout alternated ATTACK and MOVE every second for 12 s
	# against a light 95 to 106 m away with a heavy nearby, firing nothing.
	var b := battle()
	var scout := b.add_unit(tough(def_of("light", "flit", 20.0)), 1, Vector2(0, 100), PI)
	b.add_unit(tough(def_of("light", "touch", 18.0)), 2, Vector2.ZERO, PI)
	b.add_unit(tough(def_of("heavy", "touch", 10.0)), 2, Vector2(60, -120), PI)
	spot_all(b)
	var changes := [0]
	var last := [scout.move_order]
	var events := []
	drive(b, 12.0, 1, func(_t):
		if scout.move_order != last[0]:
			changes[0] += 1
			last[0] = scout.move_order, events)
	check(changes[0] <= 2, "order changed %d times" % changes[0])
	check(fired(events, scout) >= 4, "fires (%d)" % fired(events, scout))


func test_light_prefers_damaged_and_ignores_hidden_damage() -> void:
	# Review: 0.001 armour off a farther enemy flipped the scout's target.
	var b := battle()
	var scout := b.add_unit(tough(def_of("light", "scout_gun", 20.0)), 1, Vector2(0, 150), PI)
	var near := b.add_unit(tough(def_of("light", "touch")), 2, Vector2(0, 50), PI)
	var far := b.add_unit(tough(def_of("light", "touch")), 2, Vector2(40, 10), PI)
	spot_all(b)
	far.armour["torso"] -= 0.001
	RoleOrders.apply(b, 1)
	check_eq(scout.order_target, near.id, "a scratch it cannot see changes nothing")
	far.armour["arm_left"] = 0.0  # armour gone: the model shows it
	RoleOrders.apply(b, 1)
	check_eq(scout.order_target, far.id, "goes for the visibly damaged one")


func test_light_never_targets_inside_its_minimum_range() -> void:
	# Review seed 29: a scout stuck on a target inside its 35 m minimum while
	# another enemy was in reach.
	var b := battle()
	var scout := b.add_unit(tough(def_of("light", "flit", 20.0)), 1, Vector2(0, 0), PI)
	var close := b.add_unit(tough(def_of("light", "touch")), 2, Vector2(0, 20), PI)
	var other := b.add_unit(tough(def_of("light", "touch")), 2, Vector2(0, -200), 0.0)
	spot_all(b)
	b.order_attack(scout, close)
	RoleOrders.apply(b, 1)
	check_eq(scout.order_target, other.id, "attacks the one it can hit")


# --- medium ---------------------------------------------------------------------

func test_focus_fire_picks_the_shared_target() -> void:
	# Review: one squadmate on the 150 m assault, the medium shot the 60 m light.
	for cls in ["light", "medium", "heavy", "assault"]:
		var b := battle()
		var u := b.add_unit(tough(def_of(cls, "long")), 1, Vector2.ZERO, PI)
		var mate := b.add_unit(tough(def_of("heavy", "long")), 1, Vector2(30, 0), PI)
		var light := b.add_unit(tough(def_of("light", "touch")), 2, Vector2(0, 60), PI)
		var big := b.add_unit(tough(def_of("assault", "touch")), 2, Vector2(0, 150), PI)
		spot_all(b)
		RoleOrders.apply(b, 1)
		var own := u.order_target
		check(own == light.id or own == big.id, "%s attacks one of them" % cls)
		var other := big if own == light.id else light
		b.order_attack(mate, other)
		RoleOrders.apply(b, 1)
		b.order_attack(mate, other)
		RoleOrders.apply(b, 1)
		check_eq(u.order_target, other.id, "%s joins the squadmate's target" % cls)


func test_medium_covers_a_squadmate_whatever_drains_the_events() -> void:
	# Review: hits drained before the order call were missed, and the cover
	# goal sat behind the squadmate. Covering is going after the shooter.
	var b := battle()
	var med := b.add_unit(tough(def_of("medium", "long", 16.0)), 1, Vector2.ZERO, PI)
	var mate := b.add_unit(tough(def_of("light", "touch", 10.0, "arm_left")), 1, Vector2(0, -100), PI)
	b.damage_location(mate, "arm_left", 99999.0)  # unarmed: it attacks nobody
	var shooter := b.add_unit(tough(def_of("heavy", "sniper")), 2, Vector2(0, -430), PI)
	var decoy := b.add_unit(tough(def_of("heavy", "touch")), 2, Vector2(420, 0), PI)
	spot_all(b)
	RoleOrders.apply(b, 1)
	check_eq(med.order_target, decoy.id, "nobody hurt: the nearest")
	# A shot in flight at the mate is not something the side can see.
	b.shots.append({"unit": shooter.id, "target": mate.id, "mount": 0, "weapon": "sniper",
		"damage": 1.0, "from": shooter.position, "fired_at": 0.0, "land_at": 99.0, "hit": true})
	RoleOrders.apply(b, 1)
	check_eq(med.order_target, decoy.id, "a pending shot changes nothing")
	b.shots.clear()
	b.damage_location(mate, "torso", 5.0, "front", shooter.id)
	b.take_events()  # drained by somebody else
	b.step()
	b.take_events()
	RoleOrders.apply(b, 1)
	check(med.has_target(), "attacks")
	check_eq(med.order_target, shooter.id, "the shooter")
	var z0 := med.position.y
	b.run(5.0)
	check(med.position.y < z0 - 20.0, "walks toward the shooter, not behind the mate")


func test_medium_stays_with_the_heavy_line() -> void:
	var b := battle()
	var med := b.add_unit(tough(def_of("medium", "long", 16.0)), 1, Vector2.ZERO, PI)
	var heavy := b.add_unit(tough(def_of("heavy", "touch", 1.0)), 1, Vector2(0, 300), PI)
	b.add_unit(tough(def_of("heavy", "touch", 1.0)), 2, Vector2(0, -700), PI)
	spot_all(b)
	drive(b, 30.0, 1)
	check(med.position.distance_to(heavy.position) <= RoleOrders.MEDIUM_LEASH + 1.0,
		"%.0f m from the heavy" % med.position.distance_to(heavy.position))


# --- assault ---------------------------------------------------------------------

func test_assault_goes_for_the_largest_not_lights() -> void:
	var b := battle()
	var a := b.add_unit(tough(def_of("assault", "long", 6.0)), 1, Vector2.ZERO, PI)
	b.add_unit(tough(def_of("light", "touch")), 2, Vector2(0, 600), PI)
	var heavy := b.add_unit(tough(def_of("heavy", "touch")), 2, Vector2(100, 700), PI)
	spot_all(b)
	RoleOrders.apply(b, 1)
	check_eq(a.order_target, heavy.id, "advances on the largest, not the nearer light")
	var b2 := battle()
	var a2 := b2.add_unit(tough(def_of("assault", "long", 6.0)), 1, Vector2.ZERO, PI)
	b2.add_unit(tough(def_of("light", "touch")), 2, Vector2(0, 153), PI)
	var med := b2.add_unit(tough(def_of("medium", "touch")), 2, Vector2(0, 250), PI)
	spot_all(b2)
	RoleOrders.apply(b2, 1)
	check_eq(a2.order_target, med.id, "in reach: the heavier one")


func test_assault_does_not_stall_on_a_disarmed_light_at_its_feet() -> void:
	# Review: an assault and a gunless light on the same spot, both inside
	# every assault minimum range, attacked each other with no fire to 600 s.
	var b := battle()
	var a := b.add_unit(def_of("assault", "siege", 6.0, "arm_right"), 1, Vector2(50.9, -239.7), 0.0)
	var scout := b.add_unit(def_of("light", "flit", 20.0, "arm_right"), 2, Vector2(50.9, -239.7), PI)
	b.damage_location(scout, "arm_right", 1000.0)
	spot_all(b)
	var t := [0.0]
	drive(b, 120.0, -1, func(now):
		if not scout.destroyed:
			t[0] = now)
	check(scout.destroyed, "the disarmed scout is destroyed (last seen %.0f s)" % t[0])
	check(not a.destroyed, "the assault stands")


# --- every class ---------------------------------------------------------------------

func test_no_role_overheats_on_a_hot_gun() -> void:
	# Review: 60-heat gun, 100 capacity, 5/s cooling, 1.5 s reload: every role
	# shut down on its second salvo.
	for cls in ["light", "medium", "heavy", "assault"]:
		var b := battle()
		var d := tough(def_of(cls, "hot"))
		d["heat_capacity"] = 100.0
		d["cooling_per_second"] = 5.0
		var u := b.add_unit(d, 1, Vector2(0, 100), PI)
		b.add_unit(tough(def_of("medium", "touch", 1.0)), 2, Vector2.ZERO, PI)
		spot_all(b)
		var events := []
		drive(b, 60.0, 1, Callable(), events)
		check_eq(events.filter(func(e): return e.type == "overheated").size(), 0, "%s never locks up" % cls)
		check(fired(events, u) >= 4, "%s still fires (%d)" % [cls, fired(events, u)])


func test_no_order_leaves_the_field() -> void:
	# Review: retreat goals sent units to z=727 and z=920.
	var b := battle()
	var scout := b.add_unit(def_of("light", "flit", 20.0, "arm_right"), 1, Vector2(0, 470), PI)
	b.damage_location(scout, "leg_left", 1000.0)
	b.damage_location(scout, "arm_right", 1000.0)
	var heavy := b.add_unit(tough(def_of("heavy", "long", 10.0)), 1, Vector2(200, 470), PI)
	var foe := b.add_unit(tough(def_of("assault", "touch", 3.0)), 2, Vector2(200, 350), 0.0)
	b.add_unit(tough(def_of("medium", "touch", 3.0)), 2, Vector2(0, 300), 0.0)
	spot_all(b)
	var bad := [0]
	var moves := [0]
	drive(b, 60.0, 1, func(_t):
		b.order_attack(foe, heavy)
		for u in [scout, heavy]:
			if u.move_order == SimUnit.Move.GOTO:
				moves[0] += 1
				if absf(u.move_point.x) > RoleOrders.FIELD_LIMIT or absf(u.move_point.y) > RoleOrders.FIELD_LIMIT:
					bad[0] += 1
			if absf(u.position.x) > RoleOrders.FIELD_LIMIT or absf(u.position.y) > RoleOrders.FIELD_LIMIT:
				bad[0] += 1)
	check_eq(bad[0], 0, "no goal or position past the field edge")
	# The skirmish, with every unit on role orders.
	for s in [14, 22]:
		var sb := Skirmish.make(s)
		var worst := [0.0]
		var r := Skirmish.fight(sb, func(_e):
			for u in sb.units:
				worst[0] = maxf(worst[0], maxf(absf(u.position.x), absf(u.position.y)))
				if u.move_order == SimUnit.Move.GOTO:
					worst[0] = maxf(worst[0], maxf(absf(u.move_point.x), absf(u.move_point.y))))
		check(worst[0] <= RoleOrders.FIELD_LIMIT, "seed %d: everything within %.0f m" % [s, worst[0]])
		check(r.reason == "side destroyed" or r.reason == "both sides destroyed",
			"seed %d ends by a side being destroyed (%s at %.0f s)" % [s, r.reason, r.time])
		check(r.time < 300.0, "seed %d under 300 s" % s)


func test_in_reach_means_an_attack_order() -> void:
	# Skirmish seeds: whenever an enemy is in reach of a working weapon the
	# unit has an attack order, unless it is holding fire for heat or on one
	# back-step / withdrawal move.
	var b := Skirmish.make(3)
	var idle := [0]
	var checks := [0]
	Skirmish.fight(b, func(_e):
		if b.step_count % Battle.STEPS_PER_SECOND != 0:
			return
		for u in b.units:
			if u.destroyed or (u.move_order != SimUnit.Move.NONE or u.has_target()):
				continue
			for e in RoleOrders.enemies(b, u):
				if RoleOrders.reaches(u, e):
					checks[0] += 1
					if not RoleOrders.heat_hold(u, u.position.distance_to(e.position)):
						idle[0] += 1
					break)
	check_eq(idle[0], 0, "no unit stands idle with an enemy in reach")


func test_orders_use_no_randomness() -> void:
	var b := Skirmish.make(5)
	b.run(20.0)
	RoleOrders.apply(b)
	var state := b.rng.state
	for i in 10:
		RoleOrders.apply(b)
	check_eq(b.rng.state, state, "the battle's generator is untouched")
	var a := Skirmish.fight(Skirmish.make(9))
	var c := Skirmish.fight(Skirmish.make(9))
	check_eq(a, c, "same seed, same fight")
