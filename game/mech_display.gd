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
const WRECK_RING_COLOUR := Color(0.2, 0.2, 0.2, 0.45)
## Team marker over each living unit: constant size on screen, so far-off
## units keep their colour when their ring is only a sliver.
const MARKER_SIZE := 0.022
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
## Set by the battle scene each frame (is_engaging): the unit's target is in
## weapon range. The walker then holds torso and arms on it: no scan, no
## arm swing. Firing holds them too (muzzle_point).
var engaged := false
## Top speed with one leg gone (m/s), from the battle's crawl rule.
var crawl_speed := 0.0
var pending_marker: Node3D
## part name -> MeshInstance3D, and the parts.json layout fields.
var parts: Dictionary = {}
var part_location: Dictionary = {}
var part_parent: Dictionary = {}

var lost_locations: Dictionary = {}
var scorched_locations: Dictionary = {}
## Set by the battle scene while the unit's side has not spotted it: damage
## is tracked but nothing is detached or thrown, so a knocked-off part of a
## hidden enemy never reveals where it is. Once spotted, the queued damage
## shows at once.
var hidden := false
var collapsed := false
var _collapse_t := -1.0
var _collapse_settle := Transform3D.IDENTITY
## Legs that go limp in the fall: [{node, from, to}] local transforms of
## each thigh, eased in with the fall.
var _droop: Array[Dictionary] = []
## Which way the wreck fell (radians from straight ahead).
var fall_turn := 0.0
const FALL_DIRECTIONS: Array[float] = [0.0, PI, PI * 0.5, -PI * 0.5]
var team_marker: MeshInstance3D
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
	crawl_speed = u.max_speed * SimUnit.CRAWL_FACTOR
	body = Node3D.new()
	body.name = "Body"
	add_child(body)
	if model_exists(mech_id) and load(model_path(mech_id)) is PackedScene:
		_build_model()
	else:
		_build_pending_marker()
	_build_ring()
	_build_team_marker()
	if walker != null:
		for s in armed_arm_sides(u.definition):
			walker.set_arm_swing_scale(s, MechWalker.ARMED_ARM_SWING)


## Arm sides ("left", "right") that carry a weapon mount in a unit definition.
static func armed_arm_sides(def: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for m in def.get("weapon_mounts", []):
		var loc := String((m as Dictionary).get("location", ""))
		if loc.begins_with("arm_") and not out.has(loc.trim_prefix("arm_")):
			out.append(loc.trim_prefix("arm_"))
	return out


## Distance short of weapon range at which a unit starts bringing its guns
## up, on top of what it covers in the aim blend at its speed (m).
const ENGAGE_LEAD := 15.0


## True when `u` aims at a live target (its combat target, or an enemy of
## opportunity on the move: SimUnit.aim_target) that its longest working
## weapon reaches now or will within the aim blend: the walker should hold
## aim. Walking or standing makes no difference.
static func is_engaging(b: Battle, u: SimUnit) -> bool:
	if u.destroyed:
		return false
	var t := b.get_unit(u.aim_target if u.aim_target >= 0 else u.order_target)
	if t == null or t.destroyed:
		return false
	var reach := 0.0
	for i in u.active_weapons():
		reach = maxf(reach, float(u.weapon_defs[i].max_range))
	var lead := ENGAGE_LEAD + u.speed * 1.0
	return u.position.distance_to(t.position) <= reach + lead


func _build_model() -> void:
	var scene := load(model_path(mech_id)) as PackedScene
	model = scene.instantiate() as Node3D
	model.name = "Model"
	walker = MechWalker.new()
	walker.name = "Rig"
	# No mech_id until setup has run: a walker that enters the tree with an
	# id and no setup loads a model of its own in _ready, and that second,
	# unposed copy stood inside the walking one.
	walker.self_drive = false
	walker.auto_tick = false
	walker.ground = ground
	walker.scan_seed = 1 + unit_id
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
	walker.mech_id = mech_id
	height = box.end.y
	radius = maxf(maxf(absf(box.position.x), absf(box.end.x)), maxf(absf(box.position.z), absf(box.end.z)))


## The walker's gait settings are tuned on the light mechs (legs about
## REFERENCE_LEG metres). Bigger mechs swing their legs like longer
## pendulums: times and the walk-to-run speeds scale with the square root of
## leg length, distances (bob, sway, crouch) with leg length.
const REFERENCE_LEG := MechWalker.REFERENCE_LEG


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


func ring_width() -> float:
	return clampf(radius * 0.3, 1.2, 2.6)


## Gap between the team ring and the selection ring outside it (m).
const SELECTION_RING_GAP := 0.3


## Radius the command screen's selection ring stays outside of: just past
## the team ring, which itself grows with the footprint. Clear of the feet
## for every class (an assault's feet stand past a fixed small ring).
func selection_ring_clearance() -> float:
	return radius + 2.0 + SELECTION_RING_GAP


func _build_team_marker() -> void:
	team_marker = MeshInstance3D.new()
	team_marker.name = "TeamMarker"
	var tri := PrismMesh.new()
	tri.size = Vector3(MARKER_SIZE, MARKER_SIZE * 0.85, 0.0001)
	tri.left_to_right = 0.5
	team_marker.mesh = tri
	team_marker.scale = Vector3(1.0, -1.0, 1.0)  # point down at the unit
	team_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.fixed_size = true
	mat.no_depth_test = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = SIDE_COLOURS.get(side, Color.WHITE)
	team_marker.material_override = mat
	team_marker.position = Vector3(0.0, height + 3.0, 0.0)
	add_child(team_marker)


func ring_colour() -> Color:
	return _ring_material.albedo_color


## Basis of the unit's facing (no tilt).
func facing() -> Basis:
	return Basis(Vector3.UP, heading)


## Put the unit at ground point `pos` facing `unit_heading`, walk, follow damage.
## `twist` is the torso twist to draw (BattleRunner.display_twist); NAN for
## the unit's own.
func update_from(u: SimUnit, pos: Vector3, unit_heading: float, delta: float, twist: float = NAN) -> void:
	if not collapsed:
		position = pos
		heading = unit_heading
		rig.rotation.y = heading
		if walker != null and is_inside_tree():
			# Engaging (target in range): torso and arms hold on it, the torso
			# turned by the sim's twist (the legs keep to the path). Walking
			# toward a far target still scans and swings.
			walker.set_torso_aiming(engaged)
			# The sim's upper body twist toward the target (legs follow the path).
			walker.set_torso_aim_yaw(twist if is_finite(twist) else u.torso_twist)
			for s in MechWalker.SIDES:
				walker.set_arm_aiming(s, engaged)
			walker.tick(delta)
	sync_damage(u)
	_step_collapse(delta)
	_update_ring()


## The pose timers the frame loop cannot age itself (the walker's legs and
## the collapse): the battle scene feeds them BattleRunner.clock_delta so
## they freeze while paused and run at speed_scale. Positions and the ring
## still follow the battle state in update_from every frame.
func tick_clock(delta: float) -> void:
	if walker != null and not collapsed and is_inside_tree():
		walker.tick(delta)
	_step_collapse(delta)


func sync_damage(u: SimUnit) -> void:
	for loc in SimUnit.LOCATIONS:
		if u.is_part_destroyed(loc):
			if not lost_locations.has(loc):
				# A hidden enemy keeps its parts on: detaching one would
				# show where it is. It comes off when the unit is spotted.
				if hidden:
					continue
				lose_location(loc)
		elif u.armour[loc] <= 0.0 and not scorched_locations.has(loc):
			scorch_location(loc)
	if u.destroyed and not collapsed and not hidden:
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
		"leg_left", "leg_right":
			# The thigh stays on as a stump for the walker's limp; the lower
			# leg and foot come off.
			if parts.has(loc + "_lower"):
				out.append(loc + "_lower")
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
		_leave_stand_ins(loc)
		walker.set_leg_destroyed("left" if loc == "leg_left" else "right", true)
		walker.drag_swing_factor = limp_drag_factor(crawl_speed)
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


## Slowest drag swing (relative to a normal swing) for a slow crawl, and the
## quickest for a fast one. The battle lets a light crawl at over 4 m/s: a
## long drag there leaves the good foot out of reach and it has to hop.
const LIMP_DRAG_SLOW := 2.2
const LIMP_DRAG_FAST := 1.4


static func limp_drag_factor(speed: float) -> float:
	return lerpf(LIMP_DRAG_SLOW, LIMP_DRAG_FAST, clampf((speed - 1.5) / 2.5, 0.0, 1.0))


## Before a leg's lower part and foot come off: empty nodes in their place for
## the walker to keep posing (it limps on the stump), so it never moves the
## wreckage.
func _leave_stand_ins(loc: String) -> void:
	var side := "left" if loc == "leg_left" else "right"
	var lower := parts.get(loc + "_lower") as Node3D
	var foot := parts.get(loc + "_foot") as Node3D
	if lower == null or foot == null or not is_instance_valid(lower) or not is_instance_valid(foot):
		return
	var lower_stand := Node3D.new()
	lower_stand.name = loc + "_lower_stump"
	lower_stand.transform = lower.transform
	lower.get_parent().add_child(lower_stand)
	var foot_stand := Node3D.new()
	foot_stand.name = loc + "_foot_stump"
	foot_stand.transform = foot.transform
	lower_stand.add_child(foot_stand)
	walker.replace_leg_part(side, "lower", lower_stand)
	walker.replace_leg_part(side, "foot", foot_stand)


func collapse() -> void:
	if collapsed:
		return
	collapsed = true
	_collapse_t = 0.0
	_collapse_settle = _settled_correction()
	_plan_leg_droop()
	for m in body.find_children("*", "MeshInstance3D", true, false):
		(m as MeshInstance3D).material_overlay = wreck_material()
	if pending_marker != null:
		var label := pending_marker.get_node_or_null("PendingLabel") as Label3D
		if label != null:
			label.text = "MODEL PENDING\n%s (%s) - destroyed" % [display_name, mech_id]
	_ring_material.albedo_color = WRECK_RING_COLOUR
	team_marker.visible = false
	_ring_at = Vector3(INF, INF, INF)


## Topple forward about the front of the feet, easing into the settled pose.
func _step_collapse(delta: float) -> void:
	if _collapse_t < 0.0 or _collapse_t > COLLAPSE_TIME:
		return
	_collapse_t = minf(_collapse_t + delta, COLLAPSE_TIME)
	var k := _collapse_t / COLLAPSE_TIME
	body.transform = Transform3D.IDENTITY.interpolate_with(_collapse_settle, k * k) * collapse_pose(k)
	var limp := smoothstep(0.0, 1.0, k)
	for dr in _droop:
		if is_instance_valid(dr.node):
			(dr.node as Node3D).transform = (dr.from as Transform3D).interpolate_with(dr.to, limp)
	if _collapse_t >= COLLAPSE_TIME:
		_collapse_t = COLLAPSE_TIME + 1.0


## Body transform `k` of the way through a fall about the edge of the feet,
## toward `fall_turn` (radians from straight ahead: 0 forward, PI back, +-PI/2
## to a side), on level ground (the settle then fits it to the terrain).
func collapse_pose(k: float, turn_from_ahead: float = NAN) -> Transform3D:
	if is_nan(turn_from_ahead):
		turn_from_ahead = fall_turn
	var angle := deg_to_rad(84.0) * k * k
	var pivot_dist := radius * 0.5
	var lie := height * 0.18
	# Built in a frame facing the fall, then turned to the unit's heading (the
	# rig under the body already carries the heading).
	var c := Transform3D.IDENTITY
	c = c.translated_local(Vector3(0.0, 0.0, -pivot_dist))
	c = c.rotated_local(Vector3.RIGHT, -angle)
	c = c.translated_local(Vector3(0.0, -lie * k * k, pivot_dist))
	var turn := Transform3D(facing() * Basis(Vector3.UP, turn_from_ahead), Vector3.ZERO)
	return turn * c * turn.affine_inverse()


## Choose which way to fall and the correction (in this node's space) that
## takes the fallen body from level ground onto the terrain: of falling
## forward, back or to either side, the one that lies flattest on this
## ground once settled (least buried, least held up on protruding parts).
func _settled_correction() -> Transform3D:
	if not is_inside_tree():
		return Transform3D.IDENTITY
	var saved := body.transform
	var samples := WreckSettle.sample(body)
	var here := Transform3D(Basis.IDENTITY, global_position)
	var best := INF
	var best_delta := Transform3D.IDENTITY
	for turn_from_ahead in FALL_DIRECTIONS:
		body.transform = collapse_pose(1.0, turn_from_ahead)
		var world := WreckSettle.settle_delta(samples, ground, false)
		var moved := PackedVector3Array()
		for p in WreckSettle.world_points(samples):
			moved.append(world * p)
		var c := WreckSettle.clearances(moved, ground)
		c.sort()
		var score := c[int(c.size() * 0.1)] + 2.0 * maxf(0.0, -c[0])
		# A fall that leaves a foot hanging in the air (on its side across a
		# slope, one leg stacked on the other) looks propped up: count every
		# raised foot against that way.
		score += feet_hang(samples, world, ground)
		if score < best:
			best = score
			best_delta = world
			fall_turn = turn_from_ahead
	body.transform = saved
	return here.affine_inverse() * best_delta * here


## A wreck is rigid, so on a slope no way of falling may leave both feet on
## the ground. With the body in its settled pose, swing each leg that still
## hangs (foot more than half of FOOT_HANG_FREE up) down about its hip, as
## far as it needs to rest, never burying the leg.
const DROOP_MAX_DEG := 80.0


func _plan_leg_droop() -> void:
	_droop.clear()
	if not has_model or not is_inside_tree():
		return
	var saved := body.transform
	body.transform = _collapse_settle * collapse_pose(1.0)
	var samples := WreckSettle.sample(body)
	for s in ["left", "right"]:
		var upper := parts.get("leg_%s_upper" % s) as Node3D
		var foot := parts.get("leg_%s_foot" % s) as Node3D
		if upper == null or foot == null or not is_instance_valid(upper) or not is_instance_valid(foot) \
				or not upper.is_ancestor_of(foot):
			continue
		var leg_pts := PackedVector3Array()
		var foot_pts := PackedVector3Array()
		for pair in samples:
			var m: Variant = pair[0]
			if not is_instance_valid(m) or not (m as Node3D).is_inside_tree():
				continue
			if m == upper or upper.is_ancestor_of(m as Node):
				var xf := (m as Node3D).global_transform
				for p in pair[1]:
					var w: Vector3 = xf * p
					leg_pts.append(w)
					if m == foot:
						foot_pts.append(w)
		if foot_pts.is_empty():
			continue
		var hang := _lowest_clearance(foot_pts, Transform3D.IDENTITY)
		if hang <= FOOT_HANG_FREE * 0.5:
			continue
		var hip := upper.global_position
		var centre := Vector3.ZERO
		for p in foot_pts:
			centre += p
		centre /= foot_pts.size()
		var axis := (centre - hip).cross(Vector3.DOWN)
		if axis.length() < 1e-3:
			continue
		axis = axis.normalized()
		var best := Transform3D.IDENTITY
		var best_hang := hang
		for i in range(1, int(DROOP_MAX_DEG / 2.0) + 1):
			var rot := Transform3D(Basis.IDENTITY, hip) * Transform3D(Basis(axis, deg_to_rad(2.0 * i)), Vector3.ZERO) \
					* Transform3D(Basis.IDENTITY, -hip)
			if _lowest_clearance(leg_pts, rot) < -WreckSettle.MAX_SINK:
				break
			var f := _lowest_clearance(foot_pts, rot)
			if f < best_hang:
				best_hang = f
				best = rot
			if f <= 0.2:
				break
		if best != Transform3D.IDENTITY:
			var parent := upper.get_parent() as Node3D
			var to := parent.global_transform.affine_inverse() * best * upper.global_transform
			_droop.append({"node": upper, "from": upper.transform, "to": to})
	body.transform = saved


func _lowest_clearance(points: PackedVector3Array, xf: Transform3D) -> float:
	var low := INF
	for p in points:
		var w := xf * p
		low = minf(low, w.y - float(ground.height_at(w.x, w.z)))
	return low


## Sum over the feet of how far each foot's lowest point stays above the
## ground past FOOT_HANG_FREE, with the wreck moved by `world`.
const FOOT_HANG_FREE := 1.0


static func feet_hang(samples: Array, world: Transform3D, ground_provider: Object) -> float:
	var total := 0.0
	for pair in samples:
		var m: Variant = pair[0]
		if not is_instance_valid(m) or not (m as Node3D).is_inside_tree() or not String((m as Node).name).ends_with("_foot"):
			continue
		var xf := world * (m as Node3D).global_transform
		var low := INF
		for p in pair[1]:
			var w: Vector3 = xf * p
			low = minf(low, w.y - float(ground_provider.height_at(w.x, w.z)))
		total += maxf(0.0, low - FOOT_HANG_FREE)
	return total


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
	var r_in := r_out - (ring_width() if not collapsed else 0.6)
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in RING_SEGMENTS + 1:
		var a := TAU * i / RING_SEGMENTS
		var d := Vector3(cos(a), 0.0, sin(a))
		for r in [r_out, r_in]:
			var p: Vector3 = at + d * r
			p.y = float(ground.height_at(p.x, p.z)) + RING_LIFT
			im.surface_add_vertex(p)
	im.surface_end()


## World point to fire from for a weapon on `loc`. Asked when a shot goes
## out: the walker brings that weapon to bear first (aim_now), so the shot
## never leaves a gun that is still swinging or scanning. `twist` is the
## torso twist the shot was fired with (the weapon_fired event's), NAN when
## not known. The offset from the gun's mesh points where the torso does,
## not along the legs.
func muzzle_point(loc: String, twist: float = NAN) -> Vector3:
	if walker != null and not collapsed:
		walker.aim_now(loc.trim_prefix("arm_") if loc.begins_with("arm_") else "", twist)
	var turn := twist
	if not is_finite(turn):
		turn = walker.torso_yaw() if walker != null and not collapsed else 0.0
	var aim := Basis(Vector3.UP, heading + turn)
	var fwd := -aim.z
	if has_model:
		var ps := parts_at(loc)
		if not ps.is_empty():
			# The lowest part in the chain (forearm, torso) is where the gun is.
			var m: MeshInstance3D = ps[ps.size() - 1]
			var box := _global_aabb(m)
			return box.get_center() + fwd * box.size.length() * 0.25
	var y := height * (0.85 if loc == "head" else 0.65)
	var across := aim.x * (2.0 if loc == "arm_right" else (-2.0 if loc == "arm_left" else 0.0))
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
