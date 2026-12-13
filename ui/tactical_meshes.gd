class_name TacticalMeshes
extends RefCounted
## Procedural 3D meshes and unshaded materials for ground selection rings,
## distinct move/attack/halt order markers, and tactical ground grid markings.


static func create_unshaded_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if color.a < 0.999:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat


## Circular ring with inward cardinal ticks for selected squad units.
static func create_ring_mesh(
		inner_radius: float,
		outer_radius: float,
		segments: int = 40,
		with_ticks: bool = true) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segments:
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var p0_in := Vector3(cos(a0) * inner_radius, 0.0, sin(a0) * inner_radius)
		var p1_in := Vector3(cos(a1) * inner_radius, 0.0, sin(a1) * inner_radius)
		var p0_out := Vector3(cos(a0) * outer_radius, 0.0, sin(a0) * outer_radius)
		var p1_out := Vector3(cos(a1) * outer_radius, 0.0, sin(a1) * outer_radius)
		_add_quad(st, p0_in, p0_out, p1_out, p1_in)

	if with_ticks:
		var tick_len := (outer_radius - inner_radius) * 1.6
		var tick_half_w := (outer_radius - inner_radius) * 0.45
		for dir_idx in 4:
			var angle := float(dir_idx) * PI * 0.5
			var radial := Vector3(cos(angle), 0.0, sin(angle))
			var tangent := Vector3(-sin(angle), 0.0, cos(angle))
			var base_r := inner_radius - tick_len
			var a := radial * base_r - tangent * tick_half_w
			var b := radial * inner_radius - tangent * tick_half_w
			var c := radial * inner_radius + tangent * tick_half_w
			var d := radial * base_r + tangent * tick_half_w
			_add_quad(st, a, b, c, d)

	return st.commit()


## Move order marker: diamond waypoint outline + 4 cardinal inward arrows + vertical beacon pin.
## Distinct in both shape and colour from the circular selection ring and X-crosshair attack marker.
static func create_move_marker_mesh(radius: float = 2.6) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# 4-sided diamond border (vertices at N, E, S, W).
	var inner_r := radius * 0.78
	for i in 4:
		var a0 := float(i) * PI * 0.5
		var a1 := float(i + 1) * PI * 0.5
		var p0_in := Vector3(cos(a0) * inner_r, 0.0, sin(a0) * inner_r)
		var p1_in := Vector3(cos(a1) * inner_r, 0.0, sin(a1) * inner_r)
		var p0_out := Vector3(cos(a0) * radius, 0.0, sin(a0) * radius)
		var p1_out := Vector3(cos(a1) * radius, 0.0, sin(a1) * radius)
		_add_quad(st, p0_in, p0_out, p1_out, p1_in)

	# 4 inward waypoint chevrons along N, E, S, W.
	for i in 4:
		var angle := float(i) * PI * 0.5
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		var tangent := Vector3(-sin(angle), 0.0, cos(angle))
		var tip := radial * (radius * 0.22)
		var left := radial * (radius * 0.62) - tangent * (radius * 0.22)
		var right := radial * (radius * 0.62) + tangent * (radius * 0.22)
		_add_tri(st, tip, left, right, Vector3.UP)

	# Vertical waypoint pin stem + diamond banner top so it stands out in 3D.
	var stem_hw := 0.10
	var stem_h := 2.6
	_add_quad(st, Vector3(-stem_hw, 0.0, 0.0), Vector3(stem_hw, 0.0, 0.0), Vector3(stem_hw, stem_h, 0.0), Vector3(-stem_hw, stem_h, 0.0), Vector3.BACK)
	_add_quad(st, Vector3(0.0, 0.0, -stem_hw), Vector3(0.0, 0.0, stem_hw), Vector3(0.0, stem_h, stem_hw), Vector3(0.0, stem_h, -stem_hw), Vector3.RIGHT)
	var flag_r := 0.55
	var flag_cy := stem_h + flag_r * 0.8
	_add_quad(
		st,
		Vector3(0.0, flag_cy - flag_r, 0.0),
		Vector3(flag_r, flag_cy, 0.0),
		Vector3(0.0, flag_cy + flag_r, 0.0),
		Vector3(-flag_r, flag_cy, 0.0),
		Vector3.BACK
	)

	return st.commit()


## Attack order marker: bold 4-blade diagonal X-crosshair + corner target brackets outside unit base.
static func create_attack_marker_mesh(radius: float = 4.3) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Four diagonal crosshair blades extending outward past the unit base (0.52r .. 1.08r).
	var blade_half_w := radius * 0.10
	for i in 4:
		var angle := PI * 0.25 + float(i) * PI * 0.5
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		var tangent := Vector3(-sin(angle), 0.0, cos(angle))
		var tip := radial * (radius * 0.50)
		var outer_a := radial * (radius * 1.08) - tangent * blade_half_w
		var outer_b := radial * (radius * 1.08) + tangent * blade_half_w
		var mid_a := radial * (radius * 0.62) - tangent * (blade_half_w * 0.7)
		var mid_b := radial * (radius * 0.62) + tangent * (blade_half_w * 0.7)
		_add_tri(st, tip, mid_a, mid_b, Vector3.UP)
		_add_quad(st, mid_a, outer_a, outer_b, mid_b)

	# Four outer L-corner brackets framing the target box.
	var c := radius * 0.88
	var arm := radius * 0.34
	var thick := radius * 0.09
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var cx := sx * c
			var cz := sz * c
			_add_quad(
				st,
				Vector3(cx, 0.0, cz),
				Vector3(cx - sx * arm, 0.0, cz),
				Vector3(cx - sx * arm, 0.0, cz - sz * thick),
				Vector3(cx, 0.0, cz - sz * thick)
			)
			_add_quad(
				st,
				Vector3(cx, 0.0, cz),
				Vector3(cx - sx * thick, 0.0, cz),
				Vector3(cx - sx * thick, 0.0, cz - sz * arm),
				Vector3(cx, 0.0, cz - sz * arm)
			)

	return st.commit()


## Halt order marker: 8-sided octagonal brake ring around halted squad units.
static func create_halt_marker_mesh(radius: float = 3.1) -> ArrayMesh:
	return create_ring_mesh(radius * 0.82, radius, 8, false)


static func create_grid_lines_mesh(half_extent: float = 90.0, spacing: float = 10.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_LINES)
	var steps := int(round(half_extent / spacing))
	for i in range(-steps, steps + 1):
		var coord := float(i) * spacing
		st.add_vertex(Vector3(coord, 0.0, -half_extent))
		st.add_vertex(Vector3(coord, 0.0, half_extent))
		st.add_vertex(Vector3(-half_extent, 0.0, coord))
		st.add_vertex(Vector3(half_extent, 0.0, coord))
	return st.commit()


static func _add_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, normal: Vector3) -> void:
	st.set_normal(normal)
	st.add_vertex(a)
	st.set_normal(normal)
	st.add_vertex(b)
	st.set_normal(normal)
	st.add_vertex(c)


static func _add_quad(
		st: SurfaceTool,
		a: Vector3,
		b: Vector3,
		c: Vector3,
		d: Vector3,
		normal: Vector3 = Vector3.UP) -> void:
	_add_tri(st, a, b, c, normal)
	_add_tri(st, a, c, d, normal)
