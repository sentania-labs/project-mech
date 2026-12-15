class_name FakeCommandSink
extends CommandSink
## Fake CommandSink for scenes/command_demo.tscn and UI unit tests.
## Records every order in `orders` and optionally drives a FakeUnitView.

signal order_issued(order: Dictionary)

var orders: Array[Dictionary] = []
var unit_view: FakeUnitView = null
var drive_demo_units := false


func _init(linked_view: FakeUnitView = null, drive_units: bool = false) -> void:
	unit_view = linked_view
	drive_demo_units = drive_units


func move(unit_ids: Array, point: Vector3, pace: int = SimUnit.Pace.OWN) -> void:
	var rec := {
		"type": "move",
		"unit_ids": unit_ids.duplicate(),
		"point": point,
		"pace": pace,
	}
	orders.append(rec)
	if drive_demo_units and unit_view != null:
		unit_view.apply_demo_move(unit_ids, point, pace)
	order_issued.emit(rec)


func attack(unit_ids: Array, target_id) -> void:
	var rec := {
		"type": "attack",
		"unit_ids": unit_ids.duplicate(),
		"target_id": target_id,
	}
	orders.append(rec)
	if drive_demo_units and unit_view != null:
		unit_view.apply_demo_attack(unit_ids, target_id)
	order_issued.emit(rec)


func stop(unit_ids: Array) -> void:
	var rec := {
		"type": "stop",
		"unit_ids": unit_ids.duplicate(),
	}
	orders.append(rec)
	if drive_demo_units and unit_view != null:
		unit_view.apply_demo_stop(unit_ids)
	order_issued.emit(rec)


func cease_fire(unit_ids: Array) -> void:
	var rec := {
		"type": "cease_fire",
		"unit_ids": unit_ids.duplicate(),
	}
	orders.append(rec)
	order_issued.emit(rec)


func clear() -> void:
	orders.clear()


func last_order() -> Dictionary:
	if orders.is_empty():
		return {}
	return orders[orders.size() - 1]
