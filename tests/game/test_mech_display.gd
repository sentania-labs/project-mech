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
			d.free()
		h[cls] = hs / CLASS_IDS[cls].size()
		r[cls] = rs / CLASS_IDS[cls].size()
	check(h.assault > h.heavy and r.assault > r.heavy, "assault is the largest class")
	check(h.assault / h.heavy <= h.heavy / h.medium + 0.02,
			"assault height step %.2f within the heavy step %.2f" % [h.assault / h.heavy, h.heavy / h.medium])
	check(r.assault / r.heavy <= 1.3,
			"assault footprint step %.2f over the heavy" % (r.assault / r.heavy))
	check_eq(BattleUnitView.CLASS_HEIGHT, SimUnit.CLASS_HEIGHT, "display and simulation class heights agree")
