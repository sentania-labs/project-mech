class_name TacticalMeshes
extends RefCounted
## Procedural 3D meshes and unshaded materials for ground selection rings,
## order landing beacons, and tactical ground grid markings.


static func create_unshaded_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if color.a < 0.999:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat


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


static func create_order_beacon_mesh(radius: float = 2.4) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var inner_r := radius * 0.78
	var segments := 32
	for i in segments:
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var p0_in := Vector3(cos(a0) * inner_r, 0.0, sin(a0) * inner_r)
		var p1_in := Vector3(cos(a1) * inner_r, 0.0, sin(a1) * inner_r)
		var p0_out := Vector3(cos(a0) * radius, 0.0, sin(a0) * radius)
		var p1_out := Vector3(cos(a1) * radius, 0.0, sin(a1) * radius)
		_add_quad(st, p0_in, p0_out, p1_out, p1_in)

	# Four inward-pointing chevrons around the landing spot.
	for i in 4:
		var angle := PI * 0.25 + float(i) * PI * 0.5
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		var tangent := Vector3(-sin(angle), 0.0, cos(angle))
		var tip := radial * (radius * 0.24)
		var left := radial * (radius * 0.66) - tangent * (radius * 0.20)
		var right := radial * (radius * 0.66) + tangent * (radius * 0.20)
		st.set_normal(Vector3.UP)
		st.add_vertex(tip)
		st.set_normal(Vector3.UP)
		st.add_vertex(left)
		st.set_normal(Vector3.UP)
		st.add_vertex(right)

	return st.commit()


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


static func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	st.set_normal(Vector3.UP)
	st.add_vertex(a)
	st.set_normal(Vector3.UP)
	st.add_vertex(b)
	st.set_normal(Vector3.UP)
	st.add_vertex(c)

	st.set_normal(Vector3.UP)
	st.add_vertex(a)
	st.set_normal(Vector3.UP)
	st.add_vertex(c)
	st.set_normal(Vector3.UP)
	st.add_vertex(d)
