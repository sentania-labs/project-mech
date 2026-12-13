class_name CommandSink
extends RefCounted
## Outgoing player order interface from the command screen to the simulation.
## The battle integration implements these three methods.


## Order `unit_ids` to move to `point` (3D world point on the ground; x and z are ground coordinates).
func move(_unit_ids: Array, _point: Vector3) -> void:
	pass


## Order `unit_ids` to attack enemy `target_id`.
func attack(_unit_ids: Array, _target_id) -> void:
	pass


## Order `unit_ids` to halt (replaces active move/attack order; moving units brake to rest over subsequent steps).
func stop(_unit_ids: Array) -> void:
	pass
