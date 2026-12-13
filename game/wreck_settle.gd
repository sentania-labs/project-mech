class_name WreckSettle
extends RefCounted
## Settles wreckage onto the terrain using the meshes' own vertices (a
## sample of them), not a bounding box: fits the ground plane under the
## object, tilts the object onto it, optionally lays its long axis flat, and
## drops it until it rests on the ground with only a little sunk in.

## Vertices sampled per mesh.
const SAMPLES_PER_MESH := 400
## Fraction of sample points allowed just under the ground (a heavy object
## beds in a little; 0 would balance it on its single lowest point).
const BED_FRACTION := 0.01
## Deepest any point may sink: a fallen body, a loose part.
const MAX_SINK := 0.5
const MAX_SINK_PART := 0.2


## Sample vertices of every mesh under `root` (and `root` itself), in each
## mesh's local space: [[MeshInstance3D, PackedVector3Array], ...].
static func sample(root: Node) -> Array:
	var meshes: Array = []
	if root is MeshInstance3D:
		meshes.append(root)
	meshes.append_array(root.find_children("*", "MeshInstance3D", true, false))
	var out: Array = []
	for m: MeshInstance3D in meshes:
		if m.mesh == null:
			continue
		var pts := PackedVector3Array()
		for s in m.mesh.get_surface_count():
			var verts: PackedVector3Array = m.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			var stride := maxi(1, verts.size() / SAMPLES_PER_MESH)
			for i in range(0, verts.size(), stride):
				pts.append(verts[i])
		out.append([m, pts])
	return out


## World positions of the samples as the meshes stand now.
static func world_points(samples: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for pair in samples:
		var m: MeshInstance3D = pair[0]
		if not is_instance_valid(m) or not m.is_inside_tree():
			continue
		var xf := m.global_transform
		for p in pair[1]:
			out.append(xf * p)
	return out


## Ground clearance of each point (positive above the ground).
static func clearances(points: PackedVector3Array, ground: Object) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for p in points:
		out.append(p.y - float(ground.height_at(p.x, p.z)))
	return out


## World-space transform that, applied on the left of the object's current
## world transform, settles it. Without `lay_flat` the object's up is turned
## onto the ground's normal (a fallen body follows the slope); with it, its
## thinnest direction is (a loose part lies down, it does not stand on end).
static func settle_delta(samples: Array, ground: Object, lay_flat: bool) -> Transform3D:
	var pts := world_points(samples)
	if pts.is_empty():
		return Transform3D.IDENTITY
	var centre := Vector3.ZERO
	for p in pts:
		centre += p
	centre /= pts.size()
	var normal := ground_normal(pts, ground)
	# Turn so the object's own up (lay_flat: its thinnest direction, either
	# way up) meets the ground's normal, by the smallest rotation.
	var up := Vector3.UP
	if lay_flat:
		up = thin_axis(pts, centre)
		if up.dot(normal) < 0.0:
			up = -up
	var rot := Basis.IDENTITY
	var tilt_axis := up.cross(normal)
	if tilt_axis.length() > 1e-4:
		rot = Basis(tilt_axis.normalized(), up.signed_angle_to(normal, tilt_axis.normalized()))
	var turn := Transform3D(rot, centre - rot * centre)
	# Drop (or lift) so it rests on the ground.
	var moved := PackedVector3Array()
	for p in pts:
		moved.append(turn * p)
	var c := clearances(moved, ground)
	c.sort()
	# Bed in a little, but never sink any part deeper than MAX_SINK.
	var bed := minf(c[mini(c.size() - 1, int(c.size() * BED_FRACTION))], c[0] + (MAX_SINK_PART if lay_flat else MAX_SINK))
	return Transform3D(Basis.IDENTITY, Vector3(0.0, -bed, 0.0)) * turn


## Normal of the plane that best fits (least squares) the ground under the
## points' x, z.
static func ground_normal(points: PackedVector3Array, ground: Object) -> Vector3:
	var n := points.size()
	if n < 3:
		return Vector3.UP
	var cx := 0.0
	var cz := 0.0
	for p in points:
		cx += p.x
		cz += p.z
	cx /= n
	cz /= n
	# y = a x' + b z' + c over centred x', z'.
	var sxx := 0.0
	var szz := 0.0
	var sxz := 0.0
	var sxy := 0.0
	var szy := 0.0
	var sy := 0.0
	for p in points:
		var x := p.x - cx
		var z := p.z - cz
		var y := float(ground.height_at(p.x, p.z))
		sxx += x * x
		szz += z * z
		sxz += x * z
		sxy += x * y
		szy += z * y
		sy += y
	var det := sxx * szz - sxz * sxz
	if absf(det) < 1e-6:
		return Vector3.UP
	var a := (sxy * szz - szy * sxz) / det
	var b := (szy * sxx - sxy * sxz) / det
	return Vector3(-a, 1.0, -b).normalized()


## Direction of the points' least spread: the normal of the plane they lie
## closest to.
static func thin_axis(points: PackedVector3Array, centre: Vector3) -> Vector3:
	var cov := covariance(points, centre)
	var trace := cov.x.x + cov.y.y + cov.z.z
	# Power iteration on (trace I - cov) finds cov's smallest eigenvector.
	var shifted := Basis(Vector3(trace, 0, 0), Vector3(0, trace, 0), Vector3(0, 0, trace))
	shifted.x -= cov.x
	shifted.y -= cov.y
	shifted.z -= cov.z
	var v := Vector3(0.3, 1.0, 0.5).normalized()
	for i in 40:
		var w := shifted * v
		if w.length() < 1e-9:
			break
		v = w.normalized()
	return v


static func covariance(points: PackedVector3Array, centre: Vector3) -> Basis:
	var cov := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	for p in points:
		var d := p - centre
		cov.x += d * d.x
		cov.y += d * d.y
		cov.z += d * d.z
	return cov
