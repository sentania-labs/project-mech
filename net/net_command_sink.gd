class_name NetCommandSink
extends CommandSink
## The joiner's CommandSink: each order goes to the host as an order packet.
## The host checks it and applies it to its battle; the joiner sees the
## result in the next state.

## Called with each order Dictionary (NetProtocol.order_*).
var send: Callable


func _init(sender: Callable) -> void:
	send = sender


func move(unit_ids: Array, point: Vector3, pace: int = SimUnit.Pace.OWN) -> void:
	send.call(NetProtocol.order_move(_ids(unit_ids), point, pace))


func attack(unit_ids: Array, target_id) -> void:
	if target_id is int:
		send.call(NetProtocol.order_attack(_ids(unit_ids), target_id))


func stop(unit_ids: Array) -> void:
	send.call(NetProtocol.order_stop(_ids(unit_ids)))


func cease_fire(unit_ids: Array) -> void:
	send.call(NetProtocol.order_cease_fire(_ids(unit_ids)))


static func _ids(unit_ids: Array) -> Array:
	var out: Array = []
	for v in unit_ids:
		if v is int and v not in out and out.size() < NetProtocol.MAX_ORDER_UNITS:
			out.append(v)
	return out
