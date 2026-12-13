# Weapon state

Construct `preload("res://sim/weapons/weapon_state.gd").new(unit, weapons)` once per unit, using a validated unit dictionary and the weapon dictionary keyed by ID from the data loader. Mount indices are zero-based positions in `unit.weapon_mounts`.

- `advance(elapsed)` advances the reload timers and cools the unit. Pass elapsed simulation seconds once per battle step.
- `can_fire(mount_index, distance)` checks whether that mount is ready at a distance in metres. Both range limits are inclusive. Invalid mount indices and out-of-range distances return `false`.
- `fire(mount_index, distance)` repeats the eligibility check and returns the salvo damage, or `0.0` if blocked. A successful salvo starts the mount's reload and adds heat for every shot.
- `get_heat()` returns current heat and `is_overheated()` reports whether heat has locked the weapons.

A salvo can push heat above capacity. The entire salvo fires, then every mount locks until heat falls strictly below 60% of capacity. Reaching capacity exactly is allowed. Reload timers continue while locked and cooling stops at zero heat.

The caller chooses live mounts and applies returned damage. Projectile speed and optimal range are available to the caller as weapon metadata.
