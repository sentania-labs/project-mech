class_name BattleCommandSink
extends CommandSink
## CommandSink that gives the player's orders to the battle. Only the
## commanding side's living units take orders. A group move spreads the
## units in a line across the direction of travel so they do not pile up.

## Spacing of a group across its direction of travel (metres).
const FORMATION_SPACING := 22.0

var runner: BattleRunner
var player_side := 1


func _init(battle_runner: BattleRunner, side: int) -> void:
	runner = battle_runner
	player_side = side


func _own_units(unit_ids: Array) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	for uid in unit_ids:
		if not (uid is int):
			continue
		var u := runner.battle.get_unit(uid)
		if u != null and u.side == player_side and not u.destroyed and u not in out:
			out.append(u)
	return out


func move(unit_ids: Array, point: Vector3) -> void:
	var units := _own_units(unit_ids)
	if units.is_empty():
		return
	var goal := Vector2(point.x, point.z)
	var centre := Vector2.ZERO
	for u in units:
		centre += u.position
	centre /= units.size()
	var travel := goal - centre
	var across := Vector2(-travel.y, travel.x).normalized() if travel.length() > 1.0 else Vector2.RIGHT
	# Keep each unit on the same side of the line it already holds, so paths do not cross.
	units.sort_custom(func(a: SimUnit, b: SimUnit) -> bool: return a.position.dot(across) < b.position.dot(across))
	for i in units.size():
		var offset := (i - (units.size() - 1) / 2.0) * FORMATION_SPACING
		runner.battle.order_move(units[i], goal + across * offset)


func attack(unit_ids: Array, target_id) -> void:
	if not (target_id is int):
		return
	var target := runner.battle.get_unit(target_id)
	if target == null or target.side == player_side:
		return
	for u in _own_units(unit_ids):
		runner.battle.order_attack(u, target)


func stop(unit_ids: Array) -> void:
	for u in _own_units(unit_ids):
		runner.battle.order_stop(u)
