class_name FallingPart
extends Node3D
## A mech part knocked off its model: falls under gravity with a little spin
## until its lowest vertex meets the ground, bounces once, then tips over onto
## the terrain (WreckSettle) and stays as wreckage. Aged by the battle's own
## clock (BattleRunner.clock_delta): a paused battle leaves wreckage hanging
## in mid-air and x2 drops it at double speed.

const GRAVITY := 16.0
## Bounces only while younger than this (s).
const MAX_BOUNCE_AGE := 6.0
## Seconds to tip over and bed in once down.
const SETTLE_DURATION := 0.35

var ground: Object
var velocity := Vector3.ZERO
var spin_axis := Vector3.RIGHT
var spin_speed := 2.0
var resting := false
var _age := 0.0
var _samples: Array = []
var _settling := false
var _settle_t := 0.0
var _settle_from := Transform3D.IDENTITY
var _settle_to := Transform3D.IDENTITY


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
	_samples = WreckSettle.sample(part)


func _process(_delta: float) -> void:
	pass


func advance(delta: float) -> void:
	if resting or delta <= 0.0:
		return
	_age += delta
	if _settling:
		_settle_t = minf(_settle_t + delta / SETTLE_DURATION, 1.0)
		var k := _settle_t * _settle_t * (3.0 - 2.0 * _settle_t)
		global_transform = _settle_from.interpolate_with(_settle_to, k)
		if _settle_t >= 1.0:
			resting = true
		return
	velocity.y -= GRAVITY * delta
	position += velocity * delta
	rotate(spin_axis, spin_speed * delta)
	var low := lowest_point()
	var floor_y := float(ground.height_at(low.x, low.z)) if ground != null else 0.0
	if low.y <= floor_y:
		position.y += floor_y - low.y
		if absf(velocity.y) > 3.0 and _age < MAX_BOUNCE_AGE:
			# One heavy thud: a small bounce, most energy gone.
			velocity = Vector3(velocity.x * 0.35, -velocity.y * 0.18, velocity.z * 0.35)
			spin_speed *= 0.4
		else:
			_start_settle()


## Down for good: tip over onto the ground (long side down) and bed in.
func _start_settle() -> void:
	_settling = true
	_settle_t = 0.0
	_settle_from = global_transform
	_settle_to = WreckSettle.settle_delta(_samples, ground, true) * global_transform


## Lowest world point of the part's sampled mesh vertices.
func lowest_point() -> Vector3:
	var best := global_position
	var best_y := INF
	for p in WreckSettle.world_points(_samples):
		if p.y < best_y:
			best_y = p.y
			best = p
	return best
