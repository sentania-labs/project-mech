class_name CommandSink
extends RefCounted
## Outgoing player order interface from the command screen to the simulation.
## The battle integration implements these three methods.


## Each unit holds a movement order and a combat order at once: a move keeps
## the current target (the unit fires on the way) and an attack keeps the
## current move.

## Order `unit_ids` to move to `point` (3D world point on the ground; x and z are ground coordinates)
## at `pace` (SimUnit.Pace): each unit at its own speed (the default), or the
## whole group together, walking or running.
func move(_unit_ids: Array, _point: Vector3, _pace: int = SimUnit.Pace.OWN) -> void:
	pass


## Order `unit_ids` to attack enemy `target_id`.
func attack(_unit_ids: Array, _target_id) -> void:
	pass


## Halt `unit_ids`: clear their movement orders (moving units brake to rest
## over subsequent steps). Their targets are kept: they stand and fire.
func stop(_unit_ids: Array) -> void:
	pass


## Cease fire for `unit_ids`: clear their targets (a unit closing on its
## target stops closing). Their movement orders are kept.
func cease_fire(_unit_ids: Array) -> void:
	pass
