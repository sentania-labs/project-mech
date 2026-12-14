# Unit and weapon definitions

Each definition is a JSON object in `units/` or `weapons/`. The filename is `<id>.json` and the `id` is a lowercase identifier. Both definitions require a non-empty `display_name` for the UI.

## Unit fields

| Field | Meaning |
| --- | --- |
| `class` | `light`, `medium`, `heavy` or `assault` |
| `mass` | Tonnes |
| `top_speed` | Metres per second |
| `turn_rate` | Radians per second |
| `heat_capacity` | Heat units |
| `cooling_per_second` | Heat removed per second |
| `locations` | Object keyed by `head`, `torso`, `arm_left`, `arm_right`, `leg_left` and `leg_right`. Each entry has `armour` and `structure` in hit points. |
| `weapon_mounts` | Ordered array of objects with `weapon_id` and `location`. Each mount has its own reload timer, including mounts that use the same weapon definition. |

Unit numbers are finite and positive. Armour may be zero. Every mount references a weapon file and one of the unit's six locations.

## Weapon fields

| Field | Meaning |
| --- | --- |
| `kind` | `ballistic`, `energy` or `missile` |
| `damage` | Damage per shot |
| `heat_per_shot` | Heat per shot |
| `reload_time` | Seconds after firing a salvo |
| `min_range`, `optimal_range`, `max_range` | Ordered distances in metres. Min and max are inclusive. Optimal range describes the preferred engagement distance. |
| `projectile_speed` | Metres per second. Zero denotes an instant hit. |
| `shots_per_salvo` | Positive whole number of shots fired together |
| `indirect` | Optional boolean, missile racks only. An indirect weapon needs no line of sight, but the target must be spotted by the firer's side, and its hit chance carries `Accuracy.INDIRECT_PENALTY` (see sim/README.md). |

Weapon numbers are finite. Damage and reload time are positive, while heat, ranges and projectile speed may be zero. A salvo's damage and heat are each multiplied by `shots_per_salvo`.

## Roster

| Class | Side one | Side two |
| --- | --- | --- |
| Light | Silt Kite scouts, marks targets and raids with a light autocannon. | Crosswind Jack flanks with short bursts of missiles. |
| Medium | Span Bastion holds the line with an autocannon and missiles. | Cloud Gantry supports the line with a beam and high-arc missiles intended for indirect fire. |
| Heavy | Gravel Wall holds ground with a rotary cannon, missiles and reinforced armour. | Fault Strider strikes at long range and carries rockets for closer fights. |
| Assault | Deep Kiln carries the thickest armour, a siege cannon and two missile racks. | Vault Meridian anchors the line with a high-output energy cannon and rockets. |

The roster roles describe intended use. Indirect fire is not implemented yet. The weapon state uses range, damage, heat and reload timing.

Vault Meridian (`assault_02`) overheats under sustained full fire by design. Its cannon adds 44 heat and its rockets add 12 every four seconds. That averages 14 heat per second against 12 cooling per second. Starting cold and firing both mounts as soon as they reload, the ninth volley at 32 seconds raises heat to 120, above its 119 capacity. Fire resumes below 71.4 heat. In the 120-second drill at 200 metres, it delivers 21.6 DPS against a raw 24.0 DPS.

## Loading and checking

`preload("res://data/loader.gd").load_all()` returns a dictionary with `units`, `weapons` and `errors`. The first two contain definitions keyed by ID. If validation fails, both definition dictionaries are empty and `errors` contains file and field diagnostics. Run `tools/check_data.sh` to check the bundled definitions or pass an absolute path to another directory containing `units/` and `weapons/`.
