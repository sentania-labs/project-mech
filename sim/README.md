# sim: battle simulation

Plain GDScript (`RefCounted`) classes. No scene nodes, no rendering. Display
code reads this state and the event list; it never writes them.

| File | Class | What |
|---|---|---|
| `battle.gd` | `Battle` | units, orders, fixed step, firing, shots in flight, `apply_hit`, events, seeded generator |
| `sim_unit.gd` | `SimUnit` | one mech's state: position, heading, speed, armour, structure, mounts, weapon and heat state, engage range |
| `accuracy.gd` | `Accuracy` | chance to hit; every accuracy number is here |
| `auto_orders.gd` | `AutoOrders` | tests and demos only: each unit attacks the nearest living enemy, switching when another is strictly nearer |
| `role_orders.gd` | `RoleOrders` | opponent behaviour by weight class (light scout, medium support, heavy range, assault anchor), heat management and focus fire |
| `ground.gd` | `Ground` | ground interface, flat and dry by default |
| `hit_table.gd` | `HitTable` | shot arc and hit location table |
| `weapons/weapon_state.gd` | | one unit's reload timers and heat (see `weapons/README.md`) |

## Running a battle

```gdscript
var data := preload("res://data/loader.gd").load_all()
var b := Battle.new(seed, data.weapons, my_ground)  # ground optional, flat Ground if null
var u := b.add_unit(data.units["light_01"], 1, Vector2(x, z), heading)
b.order_move(u, Vector2(x, z))         # movement order (own speed); keeps the target
b.order_move_group([u, v], Vector2(x, z), SimUnit.Pace.TOGETHER_WALK)  # paced group move
b.order_attack(u, target)              # combat order; keeps the move
b.order_stop(u)                        # clears the move only
b.order_cease_fire(u)                  # clears the target only
b.order_hold_fire(u, true)             # fires nothing, both orders kept
b.step()                               # one step of Battle.DT = 1/30 s
for e in b.take_events(): ...          # read and clear
```

`tools/fight.sh [seed]` fights the eight real units with `RoleOrders` and
prints the log. The fight ends when a side is gone and no shot is still in
flight (both gone is a draw). `tools/skirmish.gd` holds that setup for tests.

- 30 steps per second (`Battle.STEPS_PER_SECOND`). Call `step()` with the
  default `Battle.DT`. `run(seconds)` is a test helper. `time()` is the sum
  of every `dt` passed to `step()`, so clock and movement always agree.
- Deterministic: no wall clock, randomness only from `battle.rng`
  (seeded in the constructor). Same seed, definitions, orders and
  `apply_hit` calls in the same steps give the same event list.
- Coordinates: ground plane `Vector2(x, z)` in metres. `SimUnit.height` is
  the ground height under the unit. `SimUnit.position_3d()` gives a
  `Vector3`.
- Heading: radians, the same sense as `Node3D.rotation.y` (0 faces -Z,
  +PI/2 faces -X), so display code can set `rotation.y = unit.heading`.
- Units get ids `0, 1, 2...` in the order added; `battle.get_unit(id)`.
- Every order and damage call ignores a unit that is not in this battle
  (`battle.owns(u)` is false), so a stale unit from another battle cannot
  alias a local id.

## Unit definitions

`add_unit` takes a unit definition exactly as `data/loader.gd` returns it
(format in `data/README.md`), and the battle's weapon dictionary must hold
every `weapon_id` it mounts. The simulation reads `top_speed` (m/s),
`turn_rate` (radians/s), `heat_capacity`, `cooling_per_second`,
`locations.<loc>.armour/structure` and `weapon_mounts`; other keys stay in
`unit.definition`. There are no defaults: `SimUnit.definition_errors(def,
weapons)` lists anything missing or wrong, and `add_unit` refuses such a
unit with `push_error` and returns null.

- Acceleration is not in the data: a unit reaches top speed in
  `SimUnit.TIME_TO_TOP_SPEED` (2 s); braking is twice as strong.
- Mount index `i` is the position in `weapon_mounts`; `unit.weapons[i]` is
  the mount, `unit.weapon_defs[i]` its weapon definition,
  `unit.weapons_at[loc]` the mount indices on a location.
- A location with 0 structure starts destroyed (the data files never do
  this; tests use it). `add_unit` emits its `part_destroyed`, and
  `unit_immobilized` / `unit_destroyed` if that follows.

## Attacking and firing

- Engage range (`unit.engage_range()`): the distance, among each working
  weapon's `min_range` and `optimal_range`, at which the working weapons
  deal the most expected damage per second against a still target
  (`Accuracy.expected_dps`: salvo damage / reload x hit chance), the farther
  on a tie. Between those distances the total can only fall, so the best is
  always one of them. It is recomputed as weapons are lost; with none left
  it is 0. Example: `heavy_02` closes to 210 m (rockets at their optimal,
  cannon still at full accuracy); with its rocket arm gone, 530 m.
- An attack order given with no move order (`SimUnit.Move.PURSUE`) walks
  toward the target until within engage range, then stands and turns to
  face it. If nothing it carries can hit the target
  from where it stands (line of sight blocked, and no spotted indirect
  option), it walks the whole way instead of holding at engage range
  unable to shoot; the walk stops at engage range, or at the largest
  weapon minimum range when that is farther, so it never drives into a
  weapon's dead zone.
- Each step, a unit fires at its aim target (`unit.aim_target`: its attack
  target, or on a move with no attack order an enemy of opportunity, below)
  once that is inside the firing cone, at every mount that is working
  (its location not destroyed), ready (reloaded, unit not overheated, per
  `weapons/weapon_state.gd`) and in range (`min_range` to `max_range`,
  inclusive, with the same 0.001 m slack, `Battle.ENGAGE_TOLERANCE`, that
  lets an attacker hold just outside its engage range). Firing happens
  while closing too, so longer-range weapons open fire first.
- Torso and firing cone. Firing follows the torso, not the legs. Two
  constants, side by side at the top of `battle.gd` and both provisional
  (the final numbers come from a separate study; tests derive every angle
  from them):
  - `Battle.TORSO_TWIST_LIMIT` (90°): how far the torso turns either side
    of the legs' heading (`unit.torso_twist`, + = left), a 180° range.
  - `Battle.FIRE_ARC` (45°): a weapon fires at a target within this either
    side of where the torso points (`Battle.torso_facing(u)` = heading +
    twist), a 90° cone.

  The torso turns toward the aim target at the unit's `turn_rate`, so a
  target off to the side is fired on only once the torso has come round
  far enough to put it in the cone; with nothing to aim at it turns back to
  straight ahead at the same rate. A target more than `TORSO_TWIST_LIMIT +
  FIRE_ARC` (135° with today's numbers) off the heading is out of reach
  (`Battle.in_torso_reach`) and cannot be hit while the legs keep their
  course: on a move the torso waits at the limit nearer the target, keeping
  its side for a target crossing dead astern (`Battle.twist_toward`; a
  target in reach is always brought into the cone, whatever the two
  numbers). Standing (no move order, or closing with an attack order) the
  legs turn to face the target as they always have. The torso never slows,
  stops or turns the legs. `Battle.mount_facing(u, i)` is the cone's centre
  for mount `i`; today every mount points where the torso does (it is the
  place to change if arms ever aim on their own).
- Enemies of opportunity: on a move with no attack order, the unit aims at
  a spotted enemy a working weapon can hit with the torso brought round
  (`battle.can_hit_now`: in torso reach, range, line of sight or a live
  spotter for indirect fire; reload and heat aside). One already inside
  the torso's cone (`Battle.in_torso_cone`) comes first, so it keeps
  shooting what it points at; then the nearest, ties by id.
- The computer opponent (`RoleOrders`) plays by the same rules: its
  units fire through the same battle code. When it judges which enemy is
  shooting a squadmate it takes the nearest enemy that hit the squadmate
  within its under-fire window (`unit.hit_by`, below), else the nearest
  that can fire at it right now (inside its current torso cone, a weapon in
  range, line of sight). An enemy that could only reach it by twisting does
  not count.
- `unit.hit_by` records, for each shooter id, the battle time of its
  latest hit on the unit (set by `damage_location` when the hit names its
  source). It is host-side bookkeeping for the opponent and is not sent to
  the LAN joiner.
- Every shot of a salvo rolls its own hit from `battle.rng` when fired, with
  `Accuracy.hit_chance(weapon, distance, target speed)`. It lands
  `distance / projectile_speed` seconds later (0 speed: the same step), at
  the first step whose time has reached that. In flight it is in
  `battle.shots`. A hit goes through `apply_hit` from the position it was
  fired from; a shot whose target is destroyed before it lands misses.
- All units choose their shots before any shot of that step lands, so the
  order units were added gives no first-strike advantage.
- Heat: firing adds heat, cooling runs every step. A salvo that takes heat
  over capacity locks every mount until heat falls below 60 % of capacity.

## Line of sight, spotting and indirect fire

- `battle.has_los(shooter, target)` samples `ground.height_at` every
  `Battle.LOS_STEP` (48 m) along the line from the firer's eye to the
  target's centre mass, at least `Battle.LOS_SAMPLES` (16) times so a ridge
  cannot hide between samples. The eye is the unit's ground height plus
  `SimUnit.COCKPIT_HEIGHT_FRACTION` (0.8) x its class height
  (`SimUnit.CLASS_HEIGHT`), the same heights the models are built at; the
  target is taken at half its class height. Sampling starts
  `Battle.LOS_START` (6 m) out and stops short of the target; the ground
  blocks only when more than `Battle.LOS_MARGIN` (2 m) above the line.
  Water and units never block.
- Direct fire (`kind` ballistic or energy) needs line of sight. A weapon
  with `"indirect": true` (missile racks only; the loader enforces it)
  needs no line of sight but the target must be **spotted** by the
  firer's side and inside the rack's own max range, and its hit chance
  carries `Accuracy.INDIRECT_PENALTY` (0.6) while the shot is blind. A rack
  with a clear line of sight fires at full accuracy.
- Spotting: every step, after movement and before firing, a living unit of
  a side spots an enemy within `SimUnit.SENSOR_RANGE` (800 m) it has line
  of sight to. The spot is remembered: losing sight never unspots, and a
  destroyed unit spots nothing new. `battle.spotted` maps side to the
  array of spotted unit ids; `battle.is_spotted(side, unit)` reads it.
  Each new spot emits a `spotted` event. Blind indirect fire needs more:
  `battle.has_sight(side, unit)` is true while a **living** unit of the
  side can see the target right now, so a dead or moved-off spotter stops
  the rack.
- The display follows the same rule: enemy mechs and minimap dots appear
  only once the player's side has spotted them (`UnitView.is_spotted`).

## Accuracy

`sim/accuracy.gd`: chance = `BASE_HIT` (0.3) x range factor x speed factor.
Range factor is 1 out to optimal range, then falls linearly to
`RANGE_FLOOR` (0.2) at max range. Speed factor is 1 - 0.025 per m/s of the
target's current speed, floored at 0.45. Tuned so the eight-unit skirmish
lasts about one to two and a half minutes.

## Movement

- Orders. A unit holds two independent orders at once, and giving one
  never clears the other:
  - Movement (`unit.move_order`, `SimUnit.Move`): `NONE` stands (turning
    to face the attack target, if any); `GOTO` walks to `unit.move_point`
    (`order_move`) and ends on arrival (within 0.5 m); `PURSUE` closes on
    the attack target to `engage_range` (any value, even under 0.5 m) and
    is what `order_attack` sets when there is no `GOTO`. `order_stop`
    clears it, along with the order's pace. A `GOTO` also carries a pace
    (`unit.move_pace`, `SimUnit.Pace`): `OWN` (default, each unit's own run
    speed), `TOGETHER_WALK` or `TOGETHER_RUN`, where the group is capped at
    the slowest receiver's walk / run speed (`unit.move_speed_cap`, -1 for
    no cap), worked out when the order is given
    (`Battle.order_move(u, point, pace)`, `order_move_group`). Walk is half
    run via `SimUnit.WALK_SPEED_FACTOR`; leg damage lowers the cap because
    it lowers `mobility_speed`. `move_single` marks an order given to one
    unit, so the UI can read the pace as plain Walking / Running.
  - Combat (`unit.order_target`, -1 for none): set by `order_attack`,
    cleared by `order_cease_fire` (which also ends a `PURSUE`) and when the
    target is destroyed.
  - On a `GOTO` the legs follow the path whatever the target; the upper
    body turns toward the aim target (`unit.torso_twist`, at `turn_rate`,
    no more than `TORSO_TWIST_LIMIT` either side of the heading) and the
    weapons fire whenever range, line of sight and the torso's cone allow
    (see "Torso and firing cone" above). Firing never stops or
    slows movement. A unit standing with no attack order does not fire.
  - Hold fire (`unit.hold_fire`, `order_hold_fire`) is a flag beside the
    two orders: the unit keeps both and keeps aiming but fires nothing,
    opportunity fire included. The computer opponent sets it for heat.
- Mechs turn at `turn_rate` and move only along their heading (no strafe,
  no reversing, no snapping to the goal). More than 45° off course they
  stop dead and turn in place. A step never carries a unit past the closest
  point to its goal along its heading (or inside its engage range).
- Speed = top speed x leg factor x terrain factor x cos(heading error).
  - Legs: one gone = 0.2 of top speed and half turn rate; both gone = no
    movement and no turning.
  - Slope: factor falls linearly from 1 at level to 0.15 at 50° and steeper.
  - Water: factor loses 0.25 per metre of depth, floor 0.35.
  - Terrain is sampled at the unit's current position.
- Units do not collide with each other (not built yet).

## Ground interface

Any object with these three methods, deterministic, x and z in world metres.
Extending `Ground` is the easy way.

```gdscript
func height_at(x: float, z: float) -> float       # world y of the ground
func slope_at(x: float, z: float) -> float        # degrees, 0 level .. 90 vertical
func water_depth_at(x: float, z: float) -> float  # metres, 0 dry
```

## Damage

`battle.apply_hit(target, damage, from_position, source_id = -1)`:
`from_position` is the shooter's `Vector2(x, z)` or a `Vector3`. Returns the
location rolled, or `""` if the target was already destroyed.

1. Arc from the shot direction relative to where the target's **torso**
   points (`Battle.torso_facing`: heading + `torso_twist`), not its legs,
   since the table's locations are mostly the upper body: `front` (within
   60° of ahead), `rear` (within 45° of behind), else `left`/`right`. A unit
   twisted 90° to its left and shot from straight ahead of its legs takes
   the hit on its right side.
2. Location rolled from the arc's row in `HitTable.TABLE` with `battle.rng`.
   Front hits spread over arms and head; rear hits mostly torso and legs;
   side hits favour that side's arm and leg.
3. Armour absorbs first, then structure, on that one location. Damage
   beyond what the location can take is lost (reported as `excess`); the
   hit that destroys a limb does not carry into the torso. A later hit on
   an already destroyed arm or leg lands on the torso instead.
4. Arm at zero structure: gone, its weapons disabled
   (`unit.is_weapon_disabled(i)`, `unit.active_weapons()`,
   `unit.weapons_at[location]`). Leg at zero: crawl. Both legs: immobile.
   Head or torso at zero: unit destroyed (ignores orders and further hits).

`battle.damage_location(target, location, damage)` applies damage to a
chosen location without a roll (tests, scripted events).

## Events

`battle.events` is an `Array[Dictionary]`, oldest first. `take_events()`
returns it and clears it; `clear_events()` just clears. Every event has
`type` and `step` (the step count when it happened; hits applied between
steps carry the last step's number).

| type | other keys |
|---|---|
| `unit_moved` | `unit`, `x`, `z`, `heading`, `speed` (every step the unit moves) |
| `unit_arrived` | `unit`, `x`, `z` |
| `hit` | `unit`, `location` (where damage went), `aimed` (where it was rolled), `arc`, `source`, `damage` (taken), `armour_damage`, `structure_damage`, `excess` (lost), `armour_left`, `structure_left` |
| `part_destroyed` | `unit`, `location`, `weapons_lost` (weapon indices) |
| `unit_immobilized` | `unit` (second leg gone) |
| `unit_destroyed` | `unit`, `cause` (`head` or `torso`) |
| `weapon_fired` | `unit`, `mount`, `weapon` (weapon id), `location` (mount location), `target`, `shots`, `distance`, `chance` (per shot), `travel_time` (s, 0 for instant), `twist` (the torso twist it fired with; the display poses the shot with it) |
| `spotted` | `side` (who did the spotting), `unit` (the enemy spotted) |
| `shot_landed` | `unit` (shooter), `target`, `mount`, `weapon`, `damage`, `flight_time`; the `hit` event follows |
| `shot_missed` | `unit` (shooter), `target`, `mount`, `weapon`, `flight_time`, `reason` (`missed` or `target_destroyed`) |
| `heat_level` | `unit`, `heat`, `threshold` (fraction of capacity crossed: 0.5, 0.75 or 1.0), `level` (how many are exceeded), `rising` |
| `overheated` | `unit`, `heat` (weapons locked) |
| `heat_recovered` | `unit`, `heat` (weapons unlocked) |

Every hit produces exactly one `hit` event. One event per shot of a salvo,
so a six-shot salvo gives one `weapon_fired` and six landed or missed.

## Looking at a fight

`tools/fight.sh [seed]` prints the eight-unit skirmish. `tests/sim/scripted_fight.gd`
is a 2 v 2 fight with fixture mechs. Print its log (movement thinned to once a second):

    godot --headless --path . --script res://tests/sim/fight_log.gd -- 4242
