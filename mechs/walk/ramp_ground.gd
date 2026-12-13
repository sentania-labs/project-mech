class_name WalkRampGround
extends Ground
## Test and demo ground: flat at y = 0 with one ramped block. Along x it
## rises from rise_start to rise_end, stays level to fall_start, and comes
## down to fall_end. Across z it is level for |z - center_z| <= half_width
## and slopes down to the flat over side_run metres. Same height_at(x, z)
## contract as the terrain.

var height := 2.0
var rise_start := 4.0
var rise_end := 12.0
var fall_start := 17.0
var fall_end := 25.0
var center_z := 0.0
var half_width := 7.0
var side_run := 4.0


func height_at(x: float, z: float) -> float:
	var fx := 0.0
	if x > rise_start and x < fall_end:
		fx = minf(inverse_lerp(rise_start, rise_end, x), inverse_lerp(fall_end, fall_start, x))
	var fz := 1.0 - (absf(z - center_z) - half_width) / side_run
	return height * clampf(fx, 0.0, 1.0) * clampf(fz, 0.0, 1.0)


func slope_at(x: float, z: float) -> float:
	var e := 0.25
	var gx := (height_at(x + e, z) - height_at(x - e, z)) / (2.0 * e)
	var gz := (height_at(x, z + e) - height_at(x, z - e)) / (2.0 * e)
	return rad_to_deg(atan(Vector2(gx, gz).length()))
