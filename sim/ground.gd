class_name Ground
extends RefCounted
## What the simulation asks about the ground. This base class is flat, dry
## ground at height 0. A terrain provider extends it (or supplies any object
## with these three methods) and overrides them. All positions are world
## x, z in metres. Must be deterministic: same point, same answer.

## Ground height (world y, metres) at (x, z).
func height_at(_x: float, _z: float) -> float:
	return 0.0

## Steepness at (x, z) in degrees, 0 = level, 90 = vertical.
func slope_at(_x: float, _z: float) -> float:
	return 0.0

## Water depth at (x, z) in metres, 0 = dry.
func water_depth_at(_x: float, _z: float) -> float:
	return 0.0
