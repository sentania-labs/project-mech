class_name Accuracy
extends RefCounted
## Chance that one shot hits. Every accuracy number lives here.
##
##   chance = BASE_HIT * range_factor * speed_factor
##
## range_factor: 1 out to the weapon's optimal_range, then falls linearly to
## RANGE_FLOOR at its max_range (0 beyond max_range or inside min_range).
## speed_factor: 1 - SPEED_PENALTY per m/s of the target's current speed,
## never below SPEED_FLOOR. A mech standing still is the easiest target.
## Each shot of a salvo draws once from the battle's generator.

const BASE_HIT := 0.3
const RANGE_FLOOR := 0.2
const SPEED_PENALTY := 0.025  # per m/s
const SPEED_FLOOR := 0.45
## Indirect fire: the target is not in the firer's line of sight, so its
## position comes from a spotter's report. Multiplied into the hit chance.
const INDIRECT_PENALTY := 0.6


static func range_factor(weapon: Dictionary, distance: float) -> float:
	var lo := float(weapon.min_range)
	var opt := float(weapon.optimal_range)
	var hi := float(weapon.max_range)
	if distance < lo or distance > hi:
		return 0.0
	if distance <= opt or hi <= opt:
		return 1.0
	return lerpf(1.0, RANGE_FLOOR, (distance - opt) / (hi - opt))


static func speed_factor(target_speed: float) -> float:
	return maxf(1.0 - SPEED_PENALTY * maxf(target_speed, 0.0), SPEED_FLOOR)


static func hit_chance(weapon: Dictionary, distance: float, target_speed: float) -> float:
	return BASE_HIT * range_factor(weapon, distance) * speed_factor(target_speed)


## Expected damage per second of one mount at `distance` against a still
## target, ignoring heat. Used to pick the engage range.
static func expected_dps(weapon: Dictionary, distance: float) -> float:
	var salvo := float(weapon.damage) * float(weapon.shots_per_salvo)
	return salvo / float(weapon.reload_time) * hit_chance(weapon, distance, 0.0)
