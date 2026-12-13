class_name WalkSlopedGround
extends Ground
## Test ground: a plane through the origin rising along +x (grade = dy/dx)
## and +z (grade_z).

var grade := 0.0
var grade_z := 0.0


func height_at(x: float, z: float) -> float:
	return x * grade + z * grade_z


func slope_at(_x: float, _z: float) -> float:
	return rad_to_deg(atan(Vector2(grade, grade_z).length()))
