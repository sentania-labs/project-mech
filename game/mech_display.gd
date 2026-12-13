class_name MechDisplay
extends Node3D
## One simulated unit on screen. This node sits at the smoothed ground point
## under the unit (no rotation). Under it, `Body` (moved only by the collapse)
## holds `Rig`, which carries the heading: for a unit with a model the rig is
## a MechWalker (mechs/walk/) with the model (mechs/<id>/<id>.glb) under it,
## walking at the unit's ground speed; while no model exists for the id it is
## a plain node with a tall labelled "model pending" marker. Reads simulation
## state; never writes it.
##
## Damage: armour gone on a location scorches its parts; a destroyed arm
## comes off whole, a destroyed leg stays on and is dragged (the walker's
## limp), a destroyed head comes off; a destroyed unit collapses and stays as a wreck. Team
## colour is a ring on the ground around the unit.

const SIDE_COLOURS := {1: Color(0.22, 0.72, 1.0), 2: Color(1.0, 0.42, 0.12)}
const WRECK_RING_COLOUR := Color(0.25, 0.25, 0.25, 0.7)
const COLLAPSE_TIME := 1.7
## Ring segments and how far above the ground it floats.
const RING_SEGMENTS := 48
const RING_LIFT := 0.25

var unit_id := -1
var side := 1
var mech_id := ""
var display_name := ""
var unit_class := ""
var has_model := false
var height := 10.0
## Model-space footprint radius (metres).
var radius := 3.0
var ground: Object
## Where knocked-off parts go (a world-space node).
var wreck_root: Node3D

var body: Node3D
## Carries the heading; the MechWalker when the unit has a model.
var rig: Node3D
var walker: MechWalker
var model: Node3D
var heading := 0.0
var pending_marker: Node3D
## part name -> MeshInstance3D, and the parts.json layout fields.
var parts: Dictionary = {}
var part_location: Dictionary = {}
var part_parent: Dictionary = {}

var lost_locations: Dictionary = {}
var scorched_locations: Dictionary = {}
var collapsed := false
var _collapse_t := -1.0
var _ring: MeshInstance3D
var _ring_material: StandardMaterial3D
var _ring_at := Vector3(INF, INF, INF)
var _ring_heading := INF

static var _scorch_material: StandardMaterial3D
static var _wreck_material: StandardMaterial3D


static func model_path(id: String) -> String:
	return "res://mechs/%s/%s.glb" % [id, id]


static func model_exists(id: String) -> bool:
	return ResourceLoader.exists(model_path(id))


## Call once the node is in the tree; it starts at the unit's position.
func setup(u: SimUnit, ground_provider: Object, wreckage: Node3D) -> void:
	unit_id = u.id
	side = u.side
	mech_id = String(u.definition.id)
	display_name = String(u.definition.display_name)
	unit_class = String(u.definition["class"])
	ground = ground_provider
	wreck_root = wreckage
	name = "Unit_%d_%s" % [unit_id, mech_id]
	position = Vector3(u.position.x, float(ground.height_at(u.position.x, u.position.y)), u.position.y)
	heading = u.heading
	body = Node3D.new()
	body.name = "Body"
	add_child(body)
	if model_exists(mech_id) and load(model_path(mech_id)) is PackedScene:
		_build_model()
	else:
		_build_pending_marker()
	_build_ring()


func _build_model() -> void:
	var scene := load(model_path(mech_id)) as PackedScene
	model = scene.instantiate() as Node3D
	model.name = "Model"
	walker = MechWalker.new()
	walker.name = "Rig"
	walker.mech_id = mech_id
	walker.self_drive = false
	walker.auto_tick = false
	walker.ground = ground
	walker.rotation.y = heading
	rig = walker
	body.add_child(walker)
	walker.add_child(model)
	has_model = true
	var layout: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://mechs/%s/parts.json" % mech_id))
	var meshes := {}
	for m in model.find_children("*", "MeshInstance3D", true, false):
		meshes[String(m.name)] = m
	if model is MeshInstance3D:
		meshes[String(model.name)] = model
	if layout is Dictionary and layout.get("parts") is Array:
		for p in layout.parts:
			var n := String(p.name)
			if meshes.has(n):
				parts[n] = meshes[n]
				part_location[n] = String(p.location)
				part_parent[n] = p.parent
	var box := _model_aabb()
	if layout is Dictionary:
		walker.setup(model, layout)
		scale_gait(walker, leg_length(layout))
	height = box.end.y
	radius = maxf(maxf(absf(box.position.x), absf(box.end.x)), maxf(absf(box.position.z), absf(box.end.z)))


## The walker's gait settings are tuned on the light mechs (legs about
## REFERENCE_LEG metres). Bigger mechs swing their legs like longer
## pendulums: times and the walk-to-run speeds scale with the square root of
## leg length, distances (bob, sway, crouch) with leg length.
const REFERENCE_LEG := 4.1


static func leg_length(layout: Dictionary) -> float:
	var piv := {}
	for p in layout.parts:
		piv[String(p.name)] = Vector3(p.pivot[0], p.pivot[1], p.pivot[2])
	var total := 0.0
	for side in ["left", "right"]:
		var hip: Vector3 = piv.get("leg_%s_upper" % side, Vector3.ZERO)
		var knee: Vector3 = piv.get("leg_%s_lower" % side, Vector3.ZERO)
		var ankle: Vector3 = piv.get("leg_%s_foot" % side, Vector3.ZERO)
		total += hip.distance_to(knee) + knee.distance_to(ankle)
	return total * 0.5


static func scale_gait(w: MechWalker, leg: float) -> void:
	var k := clampf(leg / REFERENCE_LEG, 0.5, 3.0)
	var t := sqrt(k)
	for key in ["stance_time", "swing_time_slow", "swing_time_fast", "min_double_support",
			"run_swing_slow", "run_swing_fast"]:
		w.set(key, float(w.get(key)) * t)
	for key in ["run_start_speed", "run_full_speed", "speed_for_fast_swing"]:
		w.set(key, float(w.get(key)) * t)
	for key in ["bob_height", "sway_width", "crouch_per_stance", "settle_distance", "min_stance", "run_crouch"]:
		w.set(key, float(w.get(key)) * k)
	w.body_spring_hz = w.body_spring_hz / t


func _model_aabb() -> AABB:
	var box := AABB()
	var first := true
	for n in parts:
		var m: MeshInstance3D = parts[n]
		var xf := _model_space(m)
		for i in 8:
			var p := xf * m.get_aabb().get_endpoint(i)
			if first:
				box = AABB(p, Vector3.ZERO)
				first = false
			else:
				box = box.expand(p)
	return box


## Transform of `n` relative to the model root.
func _model_space(n: Node3D) -> Transform3D:
	var xf := n.transform
	var p := n.get_parent() as Node3D
	while p != null and p != model and p != rig:
		xf = p.transform * xf
		p = p.get_parent() as Node3D
	return xf


func _build_pending_marker() -> void:
	has_model = false
	height = BattleUnitView.CLASS_HEIGHT.get(unit_class, 10.0)
	radius = clampf(height * 0.22, 2.0, 4.5)
	rig = Node3D.new()
	rig.name = "Rig"
	rig.rotation.y = heading
	body.add_child(rig)
	pending_marker = Node3D.new()
	pending_marker.name = "PendingMarker"
	rig.add_child(pending_marker)
	var hazard := StandardMaterial3D.new()
	hazard.albedo_color = Color(0.95, 0.78, 0.1)
	hazard.roughness = 0.8
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.12, 0.12, 0.12)
	# A tall post with alternating hazard bands: clearly scaffolding, not a mech.
	var band := height / 6.0
	for i in 6:
		var seg := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(1.6, band, 1.6)
		seg.mesh = box
		seg.material_override = hazard if i % 2 == 0 else dark
		seg.position = Vector3(0.0, band * (i + 0.5), 0.0)
		pending_marker.add_child(seg)
	# A pointer showing which way the unit faces (-Z).
	var nose := MeshInstance3D.new()
	var nose_box := BoxMesh.new()
	nose_box.size = Vector3(0.8, 0.8, 3.0)
	nose.mesh = nose_box
	nose.material_override = hazard
	nose.position = Vector3(0.0, height * 0.6, -2.2)
	pending_marker.add_child(nose)
	var label := Label3D.new()
	label.name = "PendingLabel"
	label.text = "MODEL PENDING\n%s (%s)" % [display_name, mech_id]
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = true
	label.pixel_size = 0.0012
	label.font_size = 18
	label.outline_size = 6
	label.modulate = Color(1.0, 0.86, 0.25)
	label.outline_modulate = Color(0, 0, 0, 0.9)
	label.position = Vector3(0.0, height + 2.5, 0.0)
	pending_marker.add_child(label)


func _build_ring() -> void:
	_ring = MeshInstance3D.new()
	_ring.name = "TeamRing"
	_ring.top_level = true
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.mesh = ImmediateMesh.new()
	_ring_material = StandardMaterial3D.new()
	_ring_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ring_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ring_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ring_material.albedo_color = SIDE_COLOURS.get(side, Color.WHITE)
	_ring.material_override = _ring_material
	add_child(_ring)


func ring_colour() -> Color:
	return _ring_material.albedo_color


## Basis of the unit's facing (no tilt).
func facing() -> Basis:
	return Basis(Vector3.UP, heading)


## Put the unit at ground point `pos` facing `unit_heading`, walk, follow damage.
func update_from(u: SimUnit, pos: Vector3, unit_heading: float, delta: float) -> void:
	if not collapsed:
		position = pos
		heading = unit_heading
		rig.rotation.y = heading
		if walker != null and is_inside_tree():
			walker.tick(delta)
	sync_damage(u)
	_step_collapse(delta)
	_update_ring()


func sync_damage(u: SimUnit) -> void:
	for loc in SimUnit.LOCATIONS:
		if u.is_part_destroyed(loc):
			if not lost_locations.has(loc):
				lose_location(loc)
		elif u.armour[loc] <= 0.0 and not scorched_locations.has(loc):
			scorch_location(loc)
	if u.destroyed and not collapsed:
		collapse()


func parts_at(loc: String) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for n in parts:
		if part_location[n] == loc and is_instance_valid(parts[n]):
			out.append(parts[n])
	return out


func scorch_location(loc: String) -> void:
	scorched_locations[loc] = true
	for m in parts_at(loc):
		if m.material_overlay == null:
			m.material_overlay = scorch_material()


## The parts that come off when `loc` is destroyed: the top of each chain
## for that location (children ride along). Legs keep the upper leg.
func detach_roots(loc: String) -> Array[String]:
	var out: Array[String] = []
	match loc:
		"arm_left", "arm_right":
			for n in parts:
				if part_location[n] == loc and (part_parent[n] == null or part_location.get(part_parent[n], "") != loc):
					out.append(n)
		# Legs stay on: the walker drags a destroyed leg.
		"head":
			if parts.has("head"):
				out.append("head")
	return out


func lose_location(loc: String) -> void:
	lost_locations[loc] = true
	scorch_location(loc)
	if not has_model:
		return
	if loc in SimUnit.LEGS:
		walker.set_leg_destroyed("left" if loc == "leg_left" else "right", true)
		for m in parts_at(loc):
			m.material_overlay = wreck_material()
	var i := 0
	for n in detach_roots(loc):
		var part: MeshInstance3D = parts[n]
		if not is_instance_valid(part) or not part.is_inside_tree():
			continue
		var xf := part.global_transform
		var side_dir := facing().x * (-1.0 if loc.ends_with("_left") else 1.0)
		part.get_parent().remove_child(part)
		for m in [part] + part.find_children("*", "MeshInstance3D", true, false):
			(m as MeshInstance3D).material_overlay = wreck_material()
		var faller := FallingPart.new()
		faller.name = "Wreck_%d_%s" % [unit_id, n]
		wreck_root.add_child(faller)
		var push := side_dir * (3.0 + i) + Vector3.UP * 3.5
		var spin := facing().z * (2.5 if loc.ends_with("_left") else -2.5)
		faller.take(part, xf, ground, push, spin)
		# The part no longer belongs to the model.
		for k in parts.keys():
			if not is_instance_valid(parts[k]) or parts[k] == part or part.is_ancestor_of(parts[k]):
				parts.erase(k)
		i += 1


func collapse() -> void:
	if collapsed:
		return
	collapsed = true
	_collapse_t = 0.0
	for m in body.find_children("*", "MeshInstance3D", true, false):
		(m as MeshInstance3D).material_overlay = wreck_material()
	if pending_marker != null:
		var label := pending_marker.get_node_or_null("PendingLabel") as Label3D
		if label != null:
			label.text = "MODEL PENDING\n%s (%s) - destroyed" % [display_name, mech_id]
	_ring_material.albedo_color = WRECK_RING_COLOUR
	_ring_at = Vector3(INF, INF, INF)


## Topple forward about the front of the feet, then settle.
func _step_collapse(delta: float) -> void:
	if _collapse_t < 0.0 or _collapse_t > COLLAPSE_TIME:
		return
	_collapse_t = minf(_collapse_t + delta, COLLAPSE_TIME)
	var k := _collapse_t / COLLAPSE_TIME
	var angle := deg_to_rad(84.0) * k * k
	# Ground ahead of the unit decides how far it can go before it lies flat.
	var pivot_dist := radius * 0.5
	var lie := height * 0.18
	var front: Vector3 = global_position + facing().z * -pivot_dist
	var drop := float(ground.height_at(front.x, front.z)) - global_position.y
	# Built in the unit's facing frame, then turned to its heading (the rig
	# under the body already carries the heading).
	var c := Transform3D.IDENTITY
	c = c.translated_local(Vector3(0.0, drop * k, -pivot_dist))
	c = c.rotated_local(Vector3.RIGHT, -angle)
	c = c.translated_local(Vector3(0.0, -lie * k * k, pivot_dist))
	var turn := Transform3D(facing(), Vector3.ZERO)
	body.transform = turn * c * turn.affine_inverse()
	if _collapse_t >= COLLAPSE_TIME:
		_collapse_t = COLLAPSE_TIME + 1.0


func _update_ring() -> void:
	if _ring == null or ground == null or not is_inside_tree():
		return
	var at := global_position
	if at.distance_squared_to(_ring_at) < 0.01:
		return
	_ring_at = at
	var im := _ring.mesh as ImmediateMesh
	im.clear_surfaces()
	var r_out := radius + 2.0
	var r_in := r_out - 0.9
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in RING_SEGMENTS + 1:
		var a := TAU * i / RING_SEGMENTS
		var d := Vector3(cos(a), 0.0, sin(a))
		for r in [r_out, r_in]:
			var p: Vector3 = at + d * r
			p.y = float(ground.height_at(p.x, p.z)) + RING_LIFT
			im.surface_add_vertex(p)
	im.surface_end()


## World point to fire from for a weapon on `loc`.
func muzzle_point(loc: String) -> Vector3:
	var fwd := -facing().z
	if has_model:
		var ps := parts_at(loc)
		if not ps.is_empty():
			# The lowest part in the chain (forearm, torso) is where the gun is.
			var m: MeshInstance3D = ps[ps.size() - 1]
			var box := _global_aabb(m)
			return box.get_center() + fwd * box.size.length() * 0.25
	var y := height * (0.85 if loc == "head" else 0.65)
	var across := facing().x * (2.0 if loc == "arm_right" else (-2.0 if loc == "arm_left" else 0.0))
	return global_position + Vector3.UP * y + across + fwd * 1.5


## World point at the middle of location `loc` (where a hit shows).
func location_point(loc: String) -> Vector3:
	if has_model and not collapsed:
		var ps := parts_at(loc)
		if ps.is_empty():
			ps = parts_at("torso")
		if not ps.is_empty():
			var box := _global_aabb(ps[0])
			for i in range(1, ps.size()):
				box = box.merge(_global_aabb(ps[i]))
			return box.get_center()
	var frac := {"head": 0.92, "torso": 0.7, "arm_left": 0.65, "arm_right": 0.65, "leg_left": 0.3, "leg_right": 0.3}
	var across := {"arm_left": -1.5, "arm_right": 1.5, "leg_left": -0.8, "leg_right": 0.8}
	var h: float = height * float(frac.get(loc, 0.6))
	if collapsed:
		h = height * 0.12
	return global_position + Vector3.UP * h + facing().x * float(across.get(loc, 0.0))


func centre_point() -> Vector3:
	return location_point("torso")


static func _global_aabb(m: MeshInstance3D) -> AABB:
	var xf := m.global_transform
	var local := m.get_aabb()
	var box := AABB(xf * local.position, Vector3.ZERO)
	for i in range(1, 8):
		box = box.expand(xf * local.get_endpoint(i))
	return box


static func scorch_material() -> StandardMaterial3D:
	if _scorch_material == null:
		_scorch_material = _make_soot(0.62)
	return _scorch_material


static func wreck_material() -> StandardMaterial3D:
	if _wreck_material == null:
		_wreck_material = _make_soot(0.8)
	return _wreck_material


## Blotchy soot drawn over the part's own material.
static func _make_soot(strength: float) -> StandardMaterial3D:
	var noise := FastNoiseLite.new()
	noise.seed = 913
	noise.frequency = 0.05
	var tex := NoiseTexture2D.new()
	tex.width = 128
	tex.height = 128
	tex.seamless = true
	tex.noise = noise
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.06, 0.05, 0.04, strength)
	mat.albedo_texture = tex
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3(0.35, 0.35, 0.35)
	mat.roughness = 1.0
	return mat
