class_name GatedCommandSink
extends CommandSink
## A CommandSink that passes orders on only while `open` returns true. The
## host's own orders go through one so that neither player can give orders
## while the battle is paused, counting down or over.

var inner: CommandSink
var open: Callable


func _init(inner_sink: CommandSink, is_open: Callable) -> void:
	inner = inner_sink
	open = is_open


func move(unit_ids: Array, point: Vector3, pace: int = SimUnit.Pace.OWN) -> void:
	if open.call():
		inner.move(unit_ids, point, pace)


func attack(unit_ids: Array, target_id) -> void:
	if open.call():
		inner.attack(unit_ids, target_id)


func stop(unit_ids: Array) -> void:
	if open.call():
		inner.stop(unit_ids)


func cease_fire(unit_ids: Array) -> void:
	if open.call():
		inner.cease_fire(unit_ids)
