class_name SideOrders
extends RefCounted
## RoleOrders (sim/role_orders.gd) for one side only, so the player's side
## is left to the player. Behaviour by weight class: scouts probe, mediums
## hold with the heavy line, heavies hold weapon range, assaults anchor.


static func apply(b: Battle, side: int) -> void:
	RoleOrders.apply(b, side)
