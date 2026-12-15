extends TestCase
## The mech on screen: one model per unit, and sizes that step up evenly by
## weight class.

const CLASS_IDS := {
	"light": ["light_01", "light_02"],
	"medium": ["medium_01", "medium_02"],
	"heavy": ["heavy_01", "heavy_02"],
	"assault": ["assault_01", "assault_02"],
}


func _display(id: String) -> MechDisplay:
	var tree := Engine.get_main_loop() as SceneTree
	var data := preload("res://data/loader.gd").load_all()
	var b := Battle.new(1, data.weapons, Ground.new())
	var u := b.add_unit(data.units[id], 1, Vector2.ZERO)
	var d := MechDisplay.new()
	tree.root.add_child(d)
	d.setup(u, Ground.new(), d)
	for i in 20:
		d.update_from(u, Vector3(0.0, 0.0, -0.12 * i), 0.0, Battle.DT)
	return d


## Every part mesh under the rig is posed by the walker: no second, unposed
## copy of the model rides along (it showed as a doubled mech while walking).
func test_one_model_under_each_walking_mech() -> void:
	for cls in CLASS_IDS:
		for id in CLASS_IDS[cls]:
			var d := _display(id)
			var meshes := d.rig.find_children("*", "MeshInstance3D", true, false)
			check_eq(meshes.size(), d.parts.size(), "%s meshes under the rig" % id)
			var models := 0
			for c in d.rig.get_children():
				if c is Node3D and (c as Node3D).find_child("pelvis", true, false) != null:
					models += 1
			check_eq(models, 1, "%s models under the rig" % id)
			check_eq(d.walker.mech_id, id, "%s walker keeps its id" % id)
			d.free()


## Height and footprint grow by a steady step from class to class: the
## assault is the largest, but its step over the heavy is no bigger than
## the heavy's over the medium.
func test_class_sizes_step_up_evenly() -> void:
	var h := {}
	var r := {}
	for cls in CLASS_IDS:
		var hs := 0.0
		var rs := 0.0
		for id in CLASS_IDS[cls]:
			var d := _display(id)
			hs += d.height
			rs += d.radius
			check(absf(d.height - SimUnit.CLASS_HEIGHT[cls]) < 0.05,
					"%s model height %.2f matches the class height %.2f" % [id, d.height, SimUnit.CLASS_HEIGHT[cls]])
			# The art review scene frames the model by its height.
			var review: Node = (load("res://mechs/%s/%s_review.tscn" % [id, id]) as PackedScene).instantiate()
			check(absf(float(review.get("height")) - d.height) < 0.05,
					"%s review scene frames %.2f m for a %.2f m model" % [id, float(review.get("height")), d.height])
			review.free()
			d.free()
		h[cls] = hs / CLASS_IDS[cls].size()
		r[cls] = rs / CLASS_IDS[cls].size()
	check(h.assault > h.heavy and r.assault > r.heavy, "assault is the largest class")
	check(h.assault / h.heavy <= h.heavy / h.medium + 0.02,
			"assault height step %.2f within the heavy step %.2f" % [h.assault / h.heavy, h.heavy / h.medium])
	check(r.assault / r.heavy <= 1.3,
			"assault footprint step %.2f over the heavy" % (r.assault / r.heavy))
	check_eq(BattleUnitView.CLASS_HEIGHT, SimUnit.CLASS_HEIGHT, "display and simulation class heights agree")


## Farthest any foot reaches from the unit's ground point, across the ground.
static func _feet_reach(d: MechDisplay) -> float:
	var r := 0.0
	for s in ["left", "right"]:
		var m := d.parts["leg_%s_foot" % s] as MeshInstance3D
		for k in 8:
			var p := m.global_transform * m.get_aabb().get_endpoint(k) - d.global_position
			r = maxf(r, Vector2(p.x, p.z).length())
	return r


## The selection ring, ticks included, lies outside the feet and the team
## ring of every mech: an assault's feet no longer cover it (review finding).
func test_selection_ring_clears_feet_for_every_class() -> void:
	for cls in CLASS_IDS:
		for id in CLASS_IDS[cls]:
			var d := _display(id)
			var inner := CommandScreen.selection_ring_inner(d.selection_ring_clearance())
			var clear := inner - CommandScreen.SELECTION_RING_TICK * CommandScreen.selection_ring_width(inner)
			check(clear > _feet_reach(d), "%s ring clear radius %.2f outside the feet %.2f" % [id, clear, _feet_reach(d)])
			check(clear >= d.radius + 2.0, "%s ring clear radius %.2f outside the team ring %.2f" % [id, clear, d.radius + 2.0])
			d.free()


## In the battle, a selected unit's drawn ring is the one sized for it.
func test_battle_selection_ring_follows_the_unit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var scene: Node = (load("res://scenes/battle.tscn") as PackedScene).instantiate()
	scene.autostart = false
	scene.player_side = 1
	tree.root.add_child(scene)
	scene.start()
	scene.runner.running = false
	await tree.process_frame
	var seen := {}
	for uid in scene.command_screen.unit_view.get_squad_ids():
		var d: MechDisplay = scene.displays[uid]
		if not d.has_model:
			continue
		scene.command_screen.select_units([uid])
		scene.command_screen.refresh_ui()
		check(scene.command_screen.is_ring_visible(uid), "%s ring shown" % d.mech_id)
		var clear: float = scene.command_screen.ring_clear_radius(uid)
		check(clear > _feet_reach(d) and clear >= d.radius + 2.0,
				"%s drawn ring clear radius %.2f, feet %.2f, team ring %.2f" % [d.mech_id, clear, _feet_reach(d), d.radius + 2.0])
		seen[d.unit_class] = true
	check(seen.size() >= 2, "squad covers several classes: %s" % str(seen.keys()))
	scene.queue_free()
	await tree.process_frame
