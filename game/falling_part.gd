class_name FallingPart
extends Node3D
## A mech part knocked off its model: falls under gravity with a little spin
## until its lowest point meets the ground, then stays as wreckage.

const GRAVITY := 16.0
## Stop spinning and sliding once down.
const SETTLE_TIME := 6.0

var ground: Object
var velocity := Vector3.ZERO
var spin_axis := Vector3.RIGHT
var spin_speed := 2.0
var resting := false
var _age := 0.0
var _meshes: Array[MeshInstance3D] = []


## Wrap `part` (already removed from its parent) at world transform `xf`.
func take(part: Node3D, xf: Transform3D, ground_provider: Object, push: Vector3, spin: Vector3) -> void:
	ground = ground_provider
	transform = xf
	add_child(part)
	part.transform = Transform3D.IDENTITY
	velocity = push
	if spin.length() > 1e-4:
		spin_axis = spin.normalized()
		spin_speed = spin.length()
	if part is MeshInstance3D:
		_meshes.append(part)
	for m in part.find_children("*", "MeshInstance3D", true, false):
		_meshes.append(m)


func _process(delta: float) -> void:
	advance(delta)


func advance(delta: float) -> void:
	if resting or delta <= 0.0:
		return
	_age += delta
	velocity.y -= GRAVITY * delta
	position += velocity * delta
	rotate(spin_axis, spin_speed * delta)
	var low := lowest_point()
	var floor_y := float(ground.height_at(low.x, low.z)) if ground != null else 0.0
	if low.y <= floor_y:
		position.y += floor_y - low.y
		if absf(velocity.y) > 3.0 and _age < SETTLE_TIME:
			# One heavy thud: a small bounce, most energy gone.
			velocity = Vector3(velocity.x * 0.35, -velocity.y * 0.18, velocity.z * 0.35)
			spin_speed *= 0.4
		else:
			resting = true


## Lowest world point of the part's meshes.
func lowest_point() -> Vector3:
	var best := global_position
	var best_y := INF
	for m in _meshes:
		if not is_instance_valid(m) or m.mesh == null:
			continue
		var box := m.get_aabb()
		var xf := m.global_transform
		for i in 8:
			var p := xf * box.get_endpoint(i)
			if p.y < best_y:
				best_y = p.y
				best = p
	return best
