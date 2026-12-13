class_name LegIK
extends RefCounted
## Two-bone inverse kinematics for a rigid-part leg (upper leg, lower leg).
## Pure math, no nodes: the walker and the tests both call it.


## Solve hip -> knee -> ankle so the ankle reaches `target`.
## `pole` is a world direction the knee bends toward (forward for a normal
## knee, backward for a reverse-jointed one). Out-of-reach targets clamp:
## the leg points straight at the target and stops at full length (or at the
## shortest fold for targets too close to the hip).
## Returns {knee, ankle, normal, reached}. `normal` is the leg-plane normal
## (bend x hip-ankle direction); it stays well defined when the leg is
## straight.
static func solve(hip: Vector3, target: Vector3, l1: float, l2: float, pole: Vector3) -> Dictionary:
	var to := target - hip
	var d := to.length()
	var dir := to / d if d > 1e-6 else Vector3.DOWN
	var max_d := (l1 + l2) * 0.9999
	var min_d := absf(l1 - l2) + 1e-4
	var reached := d <= max_d and d >= min_d
	d = clampf(d, min_d, max_d)
	var a := (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
	var h := sqrt(maxf(l1 * l1 - a * a, 0.0))
	var bend := pole - dir * pole.dot(dir)
	if bend.length_squared() < 1e-10:
		bend = dir.cross(Vector3.RIGHT if absf(dir.x) < 0.9 else Vector3.FORWARD)
	bend = bend.normalized()
	return {
		"knee": hip + dir * a + bend * h,
		"ankle": hip + dir * d,
		"normal": bend.cross(dir),
		"reached": reached,
	}


## Orthonormal frame with x along `dir` and z along `normal` (made
## perpendicular to `dir`).
static func frame(dir: Vector3, normal: Vector3) -> Basis:
	var x := dir.normalized()
	var z := normal - x * normal.dot(x)
	if z.length_squared() < 1e-10:
		z = x.cross(Vector3.UP if absf(x.y) < 0.9 else Vector3.RIGHT)
	z = z.normalized()
	var y := z.cross(x)
	return Basis(x, y, z)


## Rotation that carries a bone from its rest direction and leg-plane normal
## to a new direction and normal. Keeps the bone from twisting about itself.
static func bone_basis(rest_dir: Vector3, rest_normal: Vector3, new_dir: Vector3, new_normal: Vector3) -> Basis:
	return frame(new_dir, new_normal) * frame(rest_dir, rest_normal).transposed()
