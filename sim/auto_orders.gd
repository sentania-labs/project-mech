class_name AutoOrders
extends RefCounted
## A simple opponent order source, for tests and demos only. Not part of the
## battle: call apply(battle) between steps (once a second is plenty).
## Each living unit attacks the nearest living enemy. A unit already attacking
## keeps its target unless another enemy is closer by more than SWITCH_MARGIN,
## so it does not flip between two enemies at about the same distance.

const SWITCH_MARGIN := 0.25


static func apply(b: Battle) -> void:
	for u in b.units:
		if u.destroyed:
			continue
		var nearest := nearest_enemy(b, u)
		if nearest == null:
			if u.order == SimUnit.Order.ATTACK:
				b.order_stop(u)
			continue
		var current := b.get_unit(u.order_target) if u.order == SimUnit.Order.ATTACK else null
		if current != null and not current.destroyed and current != nearest:
			var d_cur := u.position.distance_to(current.position)
			var d_new := u.position.distance_to(nearest.position)
			if d_new > d_cur * (1.0 - SWITCH_MARGIN):
				continue
		if current != nearest:
			b.order_attack(u, nearest)


static func nearest_enemy(b: Battle, u: SimUnit) -> SimUnit:
	var best: SimUnit = null
	var best_d := INF
	for e in b.units:
		if e.destroyed or e.side == u.side:
			continue
		var d := u.position.distance_squared_to(e.position)
		if d < best_d:
			best_d = d
			best = e
	return best
