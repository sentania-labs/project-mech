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
| `wreck_settle.gd` | `WreckSettle`: lays wreckage onto the terrain from its mesh vertices (fits the ground plane, tips a loose part onto its flat side, caps how deep it sinks) |
| `weapon_effects.gd` | `WeaponEffects`: beams and tracers, projectiles, hit flashes, miss puffs |
| `result_panel.gd`, `minimap.gd` | end panel; overhead map in the command bar (left-click moves the camera, right-click orders the selected units) |
| `lan_lobby.gd` | `LanLobby` (`scenes/lan_lobby.tscn`): host or join a two-player LAN game, then into the battle with the connection (see `net/README.md`) |

## Running

    tools/play.sh                 # you command side one (needs a display)
    tools/play.sh --side=2        # command side two
    tools/play.sh --auto          # both sides on auto, camera follows the fight
    tools/capture_battle.sh 120 out.mp4 [seed]   # record an auto battle, no display needed
                                                 # (refuses to replace a file unless OVERWRITE=1)

LAN game: start screen, "LAN game". The battle scene takes a `lan` (a
`LanHost` or `LanClient` from `net/`) before `start()`; it then supplies the
runner, the command sink and the side.

The same options work as environment variables (`BATTLE_SIDE`, `BATTLE_AUTO=1`,
`BATTLE_SEED`).

## Showing the battle

- Each unit is drawn from `mechs/<id>/<id>.glb` and `parts.json`. If the glb
  does not exist yet the unit is a banded post labelled "MODEL PENDING" with
  its name; it is replaced automatically once the model is added.
- Position and heading are smoothed between steps; the unit stands on
  `TerrainGround` at its smoothed position.
- Each model walks with `MechWalker` (mechs/walk) at the battle's ground
  speed, its gait scaled to its leg length.
- Armour gone on a location: its parts get a soot overlay. Location
  destroyed: an arm comes off whole, the head comes off, a leg loses its
  lower leg and foot (the thigh stays as a stump; the walker limps on empty
  stand-ins for the lost parts, with a quicker drag for a fast crawl so a
  light does not hop). Knocked-off parts fall, bounce once and tip onto
  their flat side on the terrain. Unit destroyed: the mech topples the way
  that lies flattest on the ground under it (forward, back or to a side),
  fitted to the slope, and stays as a darkened wreck with a thin grey ring.
- Team colour: a ring on the ground (wider for bigger mechs), blue for side
  one, orange for side two, and a small arrow of the same colour over each
  living unit that stays the same size on screen at any distance.
- Instant weapons draw a beam (energy, cyan) or tracer (ballistic, yellow)
  from the weapon's part to the point hit; travelling weapons a projectile
  (missiles arc) pointing along its flight. A salvo's rounds all arrive by
  the time the battle lands the shot; a hit flashes at the location hit,
  a miss throws up dust beside the target.
- Camera: you start behind your squad, looking toward the enemy, with the
  squad above the command bar. With both sides on auto the camera follows
  the closest pair, blending from "behind side one's unit" when they are
  far apart to "side on, both in view" as they close (no cut), and the
  command bar shows the units but takes no orders.
- Clock and help: `Space` pauses (the battle's own clock stops through
  `BattleRunner.paused`; the UI keeps running and a `PAUSED` label shows),
  `Shift+1/2/3` set battle speed 0.5x / 1x / 2x (plain `1`-`3` stay squad
  selection; the command bar shows `SPEED x…` or `PAUSED`), and `F1`
  toggles an on-screen key reference.
