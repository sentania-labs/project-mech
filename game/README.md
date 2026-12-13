# game: glue that joins the pieces into the playable battle

`scenes/battle.tscn` (script `battle_scene.gd`) puts together the terrain,
the battle (`sim/`), the mech models (`mechs/`) and the command screen
(`ui/`). Display code here reads simulation state and events; it never
writes them, except orders given through the command sink.

| File | What |
|---|---|
| `battle_runner.gd` | `BattleRunner`: owns the `Battle` on `TerrainGround`, steps it at 30 Hz from frame time, keeps the previous step's poses for smoothing, runs auto orders for the sides on auto, emits each step's events and the result |
| `deployment.gd` | `Deployment`: each side's four units in a line at its end of the map, moved to the nearest dry ground of at most 12° slope |
| `side_orders.gd` | `SideOrders`: `AutoOrders` for one side only |
| `battle_unit_view.gd` | `BattleUnitView`: the UI's `UnitView` backed by the battle |
| `battle_command_sink.gd` | `BattleCommandSink`: the UI's `CommandSink`; only the player's living units take orders, a group move spreads them in a line |
| `mech_display.gd` | `MechDisplay`: one unit on screen (model or "model pending" marker), damage, collapse, team ring |
| `falling_part.gd` | `FallingPart`: a knocked-off part falling to the ground and staying as wreckage |
| `weapon_effects.gd` | `WeaponEffects`: beams and tracers, projectiles, hit flashes, miss puffs |
| `result_panel.gd`, `minimap.gd` | end panel; overhead map in the command bar |

## Running

    tools/play.sh                 # you command side one (needs a display)
    tools/play.sh --side=2        # command side two
    tools/play.sh --auto          # both sides on auto, camera follows the fight
    tools/capture_battle.sh 120 out.mp4 [seed]   # record an auto battle, no display needed

The same options work as environment variables (`BATTLE_SIDE`, `BATTLE_AUTO=1`,
`BATTLE_SEED`).

## Showing the battle

- Each unit is drawn from `mechs/<id>/<id>.glb` and `parts.json`. If the glb
  does not exist yet the unit is a banded post labelled "MODEL PENDING" with
  its name; it is replaced automatically once the model is added.
- Position and heading are smoothed between steps; the unit stands on
  `TerrainGround` at its smoothed position.
- Armour gone on a location: its parts get a soot overlay. Location
  destroyed: an arm comes off whole, a leg loses its lower leg and foot, the
  head comes off; parts fall and stay. Unit destroyed: the mech topples
  forward and stays as a darkened wreck with a grey ring.
- Team colour: a ring on the ground, blue for side one, orange for side two.
- Instant weapons draw a beam (energy, cyan) or tracer (ballistic, yellow)
  from the weapon's part; travelling weapons a projectile (missiles arc);
  hits flash at the location hit, misses throw up dust beside the target.
