class_name AutoOrders
extends RefCounted
## A simple opponent order source, for tests and demos only. Not part of the
## battle: call apply(battle) between steps (once a second is plenty).
## Each living unit attacks the nearest SPOTTED living enemy (an enemy its
## own side has line of sight to within SENSOR_RANGE, even if the sight was
## lost since: the side knows where it was), switching whenever another
## spotted enemy is strictly nearer. On an exact tie it keeps its target.
## For behaviour by weight class (scouting, holding range, focusing fire,
## heat management) see RoleOrders in sim/role_orders.gd.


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
		if current != null and not current.destroyed and current != nearest \
				and u.position.distance_squared_to(current.position) <= u.position.distance_squared_to(nearest.position):
			continue  # a tie
		if current != nearest:
			b.order_attack(u, nearest)


## The nearest enemy of `u` its side has spotted: known position, so the
## automatic opponent never tracks a mech it has never seen.
static func nearest_enemy(b: Battle, u: SimUnit) -> SimUnit:
	var best: SimUnit = null
	var best_d := INF
	for e in b.units:
		if e.destroyed or e.side == u.side or not b.is_spotted(u.side, e):
			continue
		var d := u.position.distance_squared_to(e.position)
		if d < best_d:
			best_d = d
			best = e
	return best
