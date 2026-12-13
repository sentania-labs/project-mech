# sim: battle simulation

Plain GDScript (`RefCounted`) classes. No scene nodes, no rendering. Display
code reads this state and the event list; it never writes them.

| File | Class | What |
|---|---|---|
| `battle.gd` | `Battle` | units, orders, fixed step, `apply_hit`, events, seeded generator |
| `sim_unit.gd` | `SimUnit` | one mech's state: position, heading, speed, armour, structure, weapons |
| `ground.gd` | `Ground` | ground interface, flat and dry by default |
| `hit_table.gd` | `HitTable` | shot arc and hit location table |

## Running a battle

```gdscript
var b := Battle.new(seed, my_ground)   # ground optional, flat Ground if null
var u := b.add_unit(definition, 1, Vector2(x, z), heading)
b.order_move(u, Vector2(x, z))         # or order_attack(u, target), order_stop(u)
b.step()                               # one step of Battle.DT = 1/30 s
for e in b.take_events(): ...          # read and clear
```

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

## Unit definition keys

`add_unit` takes a plain Dictionary. Keys read (all optional, defaults in
brackets):

| Key | Type | Meaning |
|---|---|---|
| `max_speed` | float | top speed on flat dry ground, m/s [10] |
| `turn_rate` | float | degrees per second [90] |
| `acceleration` | float | m/s² [4]; braking is twice this |
| `engage_range` | float | an attack order closes to this distance, then holds and faces, m [150] |
| `armour` | Dictionary | location -> armour points [10 each] |
| `structure` | Dictionary | location -> structure points [5 each] |
| `weapons` | Array of Dictionary | each must have `location` (one of the six; default `torso`); other keys are kept untouched for the weapons task |

Locations: `head`, `torso`, `arm_left`, `arm_right`, `leg_left`, `leg_right`.
A location given 0 structure starts destroyed (`add_unit` emits its
`part_destroyed`, and `unit_immobilized` / `unit_destroyed` if that follows).
Any other keys (`id`, names, ...) are ignored and kept in `unit.definition`.

## Movement

- Orders: move to a point, attack a unit, stop. A move order turns into a
  stop when the unit arrives (within 0.5 m). An attack order walks toward
  the target until within `engage_range` (any value, even under 0.5 m),
  then stands facing it; it becomes a stop when the target is destroyed.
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

1. Arc from the shot direction relative to the target's facing: `front`
   (within 60° of ahead), `rear` (within 45° of behind), else `left`/`right`.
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

Every hit produces exactly one `hit` event.

## Looking at a fight

`tests/sim/scripted_fight.gd` is a 2 v 2 fight with faked weapons. Print its
log (movement thinned to once a second):

    godot --headless --path . --script res://tests/sim/fight_log.gd -- 4242
