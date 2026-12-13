class_name SideOrders
extends RefCounted
## AutoOrders (sim/auto_orders.gd) for one side only, so the player's side is
## left to the player. Same rule: attack the nearest spotted living enemy,
## switching when another is strictly nearer, keeping the target on a tie.


static func apply(b: Battle, side: int) -> void:
	for u in b.units:
		if u.destroyed or u.side != side:
			continue
		var nearest := AutoOrders.nearest_enemy(b, u)
		if nearest == null:
			if u.order == SimUnit.Order.ATTACK:
				b.order_stop(u)
			continue
		var current := b.get_unit(u.order_target) if u.order == SimUnit.Order.ATTACK else null
		if current != null and not current.destroyed and current != nearest \
				and u.position.distance_squared_to(current.position) <= u.position.distance_squared_to(nearest.position):
			continue
		if current != nearest:
			b.order_attack(u, nearest)
