"""Cut a textured, triangulated Blender import into pivot-local rigid parts.

blender -b --factory-startup --python-exit-code 1 -t 4 \
  -P tools/art/prepare_mech.py -- source.glb cuts.json mechs/light_01

The cut recipe lists parts in parent-first order, with pivots and split-plane
normals in Godot model space. cut_order sets the priority of competing
regions. A part owns the positive side of its plane within its cut parent's
region. The cut parent defaults to the mesh parent. Alternate regions can
claim a feature that crosses the main plane, and guards restrict all regions
of a part. The root owns any remainder.
Connected shells can be assigned to a part using an anchor on their surface.

The stance fits both legs to aligned ankles and can rotate each sole before
planting it. A leaf part can use mesh_yaw to align its geometry at rest while
keeping an identity transform.
"""

import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass
import json
import math
from pathlib import Path
import sys

import bpy
from mathutils import Euler, Matrix, Vector


MAX_BYTES = 10_000_000
SEAM_CLEARANCE = 0.004


def to_blender(point):
    x, y, z = point
    return Vector((x, -z, y))


def to_model(point):
    return [round(value, 6) for value in (point.x, point.z, -point.y)]


@dataclass
class Corner:
    position: Vector
    normal: Vector
    uv: Vector


@dataclass
class Triangle:
    corners: tuple
    material: bpy.types.Material

    @property
    def center(self):
        return sum((corner.position for corner in self.corners), Vector()) / 3


def read_surface(path, height, yaw, ground_center):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if path.suffix.lower() == ".glb":
        bpy.ops.import_scene.gltf(filepath=str(path))
    elif path.suffix.lower() == ".fbx":
        bpy.ops.import_scene.fbx(filepath=str(path))
    else:
        raise ValueError("Expected a GLB or FBX source")
    rotation = Matrix.Rotation(math.radians(yaw), 4, "Z")
    triangles = []
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        mesh = obj.data
        mesh.calc_loop_triangles()
        uv = mesh.uv_layers.active
        if uv is None:
            raise ValueError(f"Source mesh {obj.name} has no UVs")
        transform = rotation @ obj.matrix_world
        normals = transform.to_3x3().inverted().transposed()
        for tri in mesh.loop_triangles:
            loops = tri.loops if transform.determinant() > 0 else tri.loops[::-1]
            corners = tuple(
                Corner(
                    transform @ mesh.vertices[mesh.loops[li].vertex_index].co,
                    (normals @ mesh.corner_normals[li].vector).normalized(),
                    uv.data[li].uv.copy(),
                )
                for li in loops
            )
            triangles.append(Triangle(corners, mesh.materials[tri.material_index]))
    if not triangles:
        raise ValueError("Source contains no triangles")

    points = [corner.position for tri in triangles for corner in tri.corners]
    bottom = min(point.z for point in points)
    scale = height / (max(point.z for point in points) - bottom)
    offset = Vector((*ground_center, bottom))
    for point in points:
        point -= offset
        point *= scale
    return triangles


def trim_source_slivers(triangles, min_vertical_span, max_altitude):
    """Drop long, thin source triangles that stretch between unrelated pieces."""
    kept = []
    for triangle in triangles:
        a, b, c = (corner.position for corner in triangle.corners)
        span = max(a.z, b.z, c.z) - min(a.z, b.z, c.z)
        if span >= min_vertical_span:
            edge = max((a - b).length, (b - c).length, (c - a).length)
            altitude = (b - a).cross(c - a).length / edge
            if altitude <= max_altitude:
                continue
        kept.append(triangle)
    return kept


def build_part_surfaces(triangles, parts, cut_order, seam_rings, preserve_panels=False, connected_shells=()):
    by_name = {part["name"]: part for part in parts}
    branches = defaultdict(list)
    joint_children = defaultdict(list)
    for name in cut_order:
        part = by_name[name]
        branches[part.get("cut_parent", part["parent"])].append(part)
    for part in parts[1:]:
        joint_children[part["parent"]].append(part["name"])

    cuts = {}
    for part in parts[1:]:
        planes = [[(to_blender(part.get("split_point", part["pivot"])), to_blender(part["normal"]))]]
        planes.extend(
            [(to_blender(plane["point"]), to_blender(plane["normal"])) for plane in alternate]
            for alternate in part.get("alternates", [])
        )
        guards = [
            (to_blender(guard["point"]), to_blender(guard["normal"]))
            for guard in part.get("guards", [])
        ]
        cuts[part["name"]] = (planes, guards)

    def inside(point, planes):
        return all((point - base).dot(normal) >= 0 for base, normal in planes)

    def owner(name, point):
        for child in branches[name]:
            child_name = child["name"]
            planes, guards = cuts[child_name]
            if inside(point, guards) and any(inside(point, region) for region in planes):
                return owner(child_name, point)
        return name

    groups = {part["name"]: set() for part in parts}
    owners = []
    edges = defaultdict(set)
    triangle_edges = []
    for index, tri in enumerate(triangles):
        name = owner(parts[0]["name"], tri.center)
        owners.append(name)
        groups[name].add(index)
        vertices = [tuple(round(value, 5) for value in corner.position) for corner in tri.corners]
        keys = [tuple(sorted((a, b))) for a, b in zip(vertices, vertices[1:] + vertices[:1])]
        triangle_edges.append(keys)
        for key in keys:
            edges[key].add(index)

    neighbors = defaultdict(set)
    for touching in edges.values():
        if len(touching) > 1:
            for index in touching:
                neighbors[index].update(touching - {index})

    for shell in connected_shells:
        anchor = to_blender(shell["point"])
        seed = min(range(len(triangles)), key=lambda index: (triangles[index].center - anchor).length_squared)
        name = shell["part"]
        for index in collect_component(seed, set(range(len(triangles))), neighbors):
            groups[owners[index]].remove(index)
            groups[name].add(index)
            owners[index] = name
    if preserve_panels:
        keep_armor_panels(groups, owners, neighbors, by_name)
    rejoin_cut_fragments(groups, owners, neighbors)
    for index, name in enumerate(owners):
        if not name.endswith("_lower") or not name.startswith("leg_"):
            continue
        foot = name.removesuffix("_lower") + "_foot"
        if min(corner.position.z for corner in triangles[index].corners) < by_name[foot]["pivot"][1] * 0.4:
            groups[name].remove(index)
            groups[foot].add(index)
            owners[index] = foot
    surfaces = {}
    for part in parts:
        name = part["name"]
        group = groups[name]
        if not group:
            raise ValueError(f"Cut assigned zero triangles to {name}")
        adjacent = {part["parent"], *joint_children[name]}
        hinges = {}
        for neighbor_name in adjacent - {None}:
            child = part if neighbor_name == part["parent"] else by_name[neighbor_name]
            joint = child["bearing"]
            reach = child.get("seam_reach", 2.15 * max(joint["radius"], joint["half_width"]))
            hinges[neighbor_name] = (to_blender(child["pivot"]), reach)
        frontier = group
        extras = set()
        for _ in range(seam_rings):
            frontier = {
                neighbor for index in frontier for neighbor in neighbors[index]
                if owners[neighbor] in hinges and neighbor not in extras
            }
            # Duplicate the skin at the seam. A long source triangle reaching
            # into the next armor plate would otherwise swing as a loose spike.
            close = set()
            for index in frontier:
                hub, reach = hinges[owners[index]]
                if all((corner.position - hub).length <= reach for corner in triangles[index].corners):
                    close.add(index)
            frontier = close
            if name.startswith("leg_") and name.endswith("_lower"):
                foot = by_name[name.removesuffix("_lower") + "_foot"]
                frontier = {
                    index for index in frontier
                    if owners[index] != foot["name"]
                    or min(corner.position.z for corner in triangles[index].corners) >= foot["pivot"][1] * 0.4
                }
            extras.update(frontier)
        caps = []
        for index in sorted(group):
            corners = triangles[index].corners
            for edge_id, key in enumerate(triangle_edges[index]):
                for neighbor in sorted(edges[key] - {index}):
                    other = owners[neighbor]
                    if other not in hinges:
                        continue
                    hub, reach = hinges[other]
                    a = corners[edge_id].position
                    b = corners[(edge_id + 1) % 3].position
                    normal = (a - b).cross(hub - b)
                    if max((a - hub).length, (b - hub).length) <= reach and normal.length_squared > 1e-16:
                        caps.append((b, a, hub))
                    break
        surfaces[name] = (sorted(group), sorted(extras), caps)
    return surfaces


def collect_component(start, unvisited, neighbors):
    unvisited.remove(start)
    component = [start]
    pending = [start]
    while pending:
        added = neighbors[pending.pop()] & unvisited
        unvisited.difference_update(added)
        component.extend(added)
        pending.extend(added)
    return component


def keep_armor_panels(groups, owners, neighbors, parts):
    """Keep a loose source shell whole when one joint plane grazes its edge."""
    unvisited = set(range(len(owners)))
    while unvisited:
        component = collect_component(next(iter(unvisited)), unvisited, neighbors)
        counts = Counter(owners[index] for index in component)
        if len(counts) != 2 or len(component) > 1500:
            continue
        (primary, majority), (secondary, minority) = counts.most_common()
        if minority * 3 > majority * 2:
            continue
        if parts[primary]["parent"] != secondary and parts[secondary]["parent"] != primary:
            continue
        for index in component:
            if owners[index] == secondary:
                groups[secondary].remove(index)
                groups[primary].add(index)
                owners[index] = primary


def rejoin_cut_fragments(groups, owners, neighbors):
    """Rejoin small islands left on the wrong side of a plane cut."""
    fixes = []
    for name, group in groups.items():
        unvisited = group.copy()
        components = []
        while unvisited:
            start = unvisited.pop()
            pending = [start]
            component = {start}
            while pending:
                index = pending.pop()
                added = neighbors[index] & unvisited
                unvisited.difference_update(added)
                component.update(added)
                pending.extend(added)
            components.append(component)
        components.sort(key=len, reverse=True)
        if len(components) < 2:
            continue
        limit = min(180, len(components[0]) // 5)
        for component in components[1:]:
            if len(component) > limit:
                continue
            boundary = Counter(
                owners[neighbor]
                for index in component
                for neighbor in neighbors[index]
                if owners[neighbor] != name
            )
            if boundary:
                target, shared = boundary.most_common(1)[0]
                if (shared >= 3 or len(component) < 16) and shared * 3 >= boundary.total() * 2:
                    fixes.append((name, target, component))

    for name, target, component in fixes:
        for index in component:
            owners[index] = target
        groups[name].difference_update(component)
        groups[target].update(component)


def add_bearing(vertices, faces, uvs, normals, axis, radius, half_width):
    """A stepped, bevelled barrel centred on the rotation axis."""
    axial = to_blender(axis).normalized()
    radial = axial.orthogonal().normalized()
    tangent = axial.cross(radial)
    profile = [
        (-1.0, 0.0), (-1.0, 0.55), (-0.83, 0.76), (-0.67, 0.76),
        (-0.54, 1.0), (0.54, 1.0), (0.67, 0.76), (0.83, 0.76),
        (1.0, 0.55), (1.0, 0.0),
    ]
    sides = 16
    rings = []
    for depth, width in profile:
        ring = []
        for step in range(sides if width else 1):
            angle = math.tau * step / sides
            ring.append(len(vertices))
            vertices.append(
                axial * (half_width * depth)
                + (radial * math.cos(angle) + tangent * math.sin(angle)) * (radius * width)
            )
        rings.append(ring)
    for near, far in zip(rings, rings[1:]):
        for step in range(sides):
            next_step = (step + 1) % sides
            if len(near) == 1:
                face = [near[0], far[next_step], far[step]]
            elif len(far) == 1:
                face = [near[step], near[next_step], far[0]]
            else:
                face = [near[step], near[next_step], far[next_step], far[step]]
            a, b, c = (vertices[index] for index in face[:3])
            normal = (b - a).cross(c - a).normalized()
            faces.append(face)
            uvs.extend([(0, 0)] * len(face))
            normals.extend([normal] * len(face))


def add_panel(panel, pivot, vertices, faces, uvs, normals):
    """Fit a bevelled metal endplate or a shallow signal lens to the shell."""
    center_x, center_y, center_z = panel["center"]
    width, height = (value / 2 for value in panel["size"])
    pitch_x, pitch_y = panel["slopes"]
    front_lens = panel.get("front_lens", False)
    depth = panel.get("depth", 0.028 if front_lens else 0.10)
    facing = -1 if front_lens else 1
    bevel = min(panel.get("bevel", 0.065), width * 0.45, height * 0.45)
    outline = [
        (-width + bevel, -height), (width - bevel, -height),
        (width, -height + bevel), (width, height - bevel),
        (width - bevel, height), (-width + bevel, height),
        (-width, height - bevel), (-width, -height + bevel),
    ]
    first = len(vertices)
    for offset, shrink in [(-depth, 1.0), (-depth * 0.45, 1.0), (0.0, 0.88)]:
        for x, y in outline:
            z = center_z + pitch_x * x * shrink + pitch_y * y * shrink + offset * facing
            vertices.append(to_blender([center_x + x * shrink, center_y + y * shrink, z]) - pivot)
    count = len(outline)
    panel_faces = []
    for ring in range(2):
        start = first + ring * count
        for index in range(count):
            nxt = (index + 1) % count
            panel_faces.append([start + index, start + nxt, start + count + nxt, start + count + index])
    panel_faces.append(list(range(first + 2 * count, first + 3 * count)))
    for face in panel_faces:
        if front_lens:
            face.reverse()
        a, b, c = (vertices[index] for index in face[:3])
        normal = (b - a).cross(c - a).normalized()
        faces.append(face)
        uvs.extend([(0, 0)] * len(face))
        normals.extend([normal] * len(face))


def create_mesh(part, triangles, surface, bearing_material, details):
    name = part["name"]
    pivot = to_blender(part["pivot"])
    vertices, faces, uvs, normals, materials = [], [], [], [], []
    vertex_indices = {}
    face_indices = set()
    core, band, caps = surface
    for inset, indices in ((0.0, core), (SEAM_CLEARANCE, band)):
        for index in indices:
            tri = triangles[index]
            face = []
            for corner in tri.corners:
                vertex = corner.position - pivot - inset * corner.normal
                key = tuple(vertex)
                if key not in vertex_indices:
                    vertex_indices[key] = len(vertices)
                    vertices.append(vertex)
                face.append(vertex_indices[key])
            face_key = tuple(sorted(face))
            a, b, c = (vertices[index] for index in face)
            if face_key in face_indices or (b - a).cross(c - a).length_squared < 1e-16:
                continue
            face_indices.add(face_key)
            for corner in tri.corners:
                uvs.append(corner.uv)
                normals.append(corner.normal)
            faces.append(face)
            materials.append(tri.material)

    for a, b, hub in caps:
        first = len(vertices)
        vertices.extend([a - pivot, b - pivot, hub - pivot])
        faces.append([first, first + 1, first + 2])
        normals.extend([(b - a).cross(hub - a).normalized()] * 3)
        uvs.extend([(0, 0)] * 3)
        materials.append(bearing_material)
    if part["parent"] is not None:
        joint_start = len(faces)
        bearing = part["bearing"]
        add_bearing(vertices, faces, uvs, normals, bearing["axis"], bearing["radius"], bearing["half_width"])
        materials.extend([bearing_material] * (len(faces) - joint_start))
    for panel, material in details:
        start = len(faces)
        add_panel(panel, pivot, vertices, faces, uvs, normals)
        materials.extend([material] * (len(faces) - start))

    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    slots = list(dict.fromkeys(materials))
    for material in slots:
        mesh.materials.append(material)
    uv = mesh.uv_layers.new(name="UVMap")
    for corner, value in zip(uv.data, uvs, strict=True):
        corner.uv = value
    for polygon, material in zip(mesh.polygons, materials, strict=True):
        polygon.material_index = slots.index(material)
        polygon.use_smooth = True
    mesh.normals_split_custom_set(normals)
    mesh.validate(clean_customdata=False)
    return mesh


def limb_frame(direction):
    lengthwise = direction.normalized()
    lateral = (Vector((1, 0, 0)) - lengthwise * lengthwise.x).normalized()
    return Matrix((lateral, lengthwise.cross(lateral), lengthwise)).transposed()


def rotate_mesh(mesh, rotation):
    normals = [rotation @ corner.vector for corner in mesh.corner_normals]
    mesh.transform(rotation.to_4x4())
    mesh.normals_split_custom_set(normals)


def bake_neutral_stance(parts, meshes, stance):
    """Fit each two-link leg to a level sole while preserving link lengths."""
    pivots = {part["name"]: to_blender(part["pivot"]) for part in parts}
    for side, outward in (("left", -1), ("right", 1)):
        upper, lower, foot = (f"leg_{side}_{suffix}" for suffix in ("upper", "lower", "foot"))
        hip, knee, ankle = (pivots[name] for name in (upper, lower, foot))
        if side in stance.get("foot_rotation", {}):
            pitch, yaw, roll = (math.radians(value) for value in stance["foot_rotation"][side])
            rotate_mesh(meshes[foot], Euler((pitch, -roll, yaw)).to_matrix())
        sole = min(vertex.co.z for vertex in meshes[foot].vertices)
        aligned_ankle = Vector((hip.x + outward * stance["half_spread"], -stance["depth"], -sole))
        line = aligned_ankle - hip
        length = line.length
        top, bottom = (knee - hip).length, (ankle - knee).length
        if not abs(top - bottom) < length < top + bottom:
            raise ValueError(f"{side} ankle target is outside the leg's range")
        along = (top * top - bottom * bottom + length * length) / (2 * length)
        forward = Vector((0, 1, 0))
        along_axis = line.normalized()
        bend_axis = (forward - along_axis * forward.dot(along_axis)).normalized()
        aligned_knee = hip + along_axis * along + bend_axis * math.sqrt(top * top - along * along)
        for name, old_bone, new_bone in (
            (upper, knee - hip, aligned_knee - hip),
            (lower, ankle - knee, aligned_ankle - aligned_knee),
        ):
            rotation = limb_frame(new_bone) @ limb_frame(old_bone).transposed()
            rotate_mesh(meshes[name], rotation)
        pivots[lower], pivots[foot] = aligned_knee, aligned_ankle
    return pivots


def solid_material(name, color, metallic, roughness):
    material = bpy.data.materials.new(name)
    material.diffuse_color = (*color, 1)
    material.metallic = metallic
    material.roughness = roughness
    bsdf = material.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = material.diffuse_color
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    return material


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("recipe", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    recipe = json.loads(args.recipe.read_text())
    settings = recipe["source"]
    triangles = read_surface(args.source, settings["height"], settings["yaw"], settings["ground_center"])
    if "trim_slivers" in settings:
        triangles = trim_source_slivers(triangles, *settings["trim_slivers"])
    parts = recipe["parts"]
    surfaces = build_part_surfaces(
        triangles, parts, recipe["cut_order"], recipe["seam_rings"],
        preserve_panels=recipe.get("preserve_panels", False),
        connected_shells=recipe.get("connected_shells", ()),
    )

    # Remove the import after reading its surface and retaining the texture material.
    for obj in list(bpy.context.scene.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    bearing = solid_material("Mechanical joints", (0.048, 0.042, 0.036), 0.65, 0.48)
    housing = solid_material("Launcher breech", (0.14, 0.12, 0.085), 0.25, 0.75)
    amber = solid_material("Amber nose light", (0.33, 0.12, 0.018), 0.0, 0.55)
    lamp = amber.node_tree.nodes.get("Principled BSDF")
    lamp.inputs["Emission Color"].default_value = (1, 0.30, 0.012, 1)
    lamp.inputs["Emission Strength"].default_value = 0.72
    details = defaultdict(list)
    for key, material in (("pod_endplates", housing), ("nose_lenses", amber)):
        for panel in recipe.get(key, []):
            details[panel.get("part", "torso")].append((panel, material))
    meshes = {
        part["name"]: create_mesh(
            part, triangles, surfaces[part["name"]], bearing, details[part["name"]],
        )
        for part in parts
    }
    for part in parts:
        if "mesh_yaw" in part:
            yaw = math.radians(part["mesh_yaw"])
            rotate_mesh(meshes[part["name"]], Matrix.Rotation(yaw, 3, "Z"))
    pivots = bake_neutral_stance(parts, meshes, recipe["neutral_stance"])
    if settings.get("center_on_pelvis", False):
        origin = pivots["pelvis"].copy()
        origin.z = 0.0
        for pivot in pivots.values():
            pivot -= origin

    pieces = {}
    for part in parts:
        name = part["name"]
        mesh = meshes[name]
        mesh.calc_loop_triangles()
        core, band, _caps = surfaces[name]
        print(f"{name}: {len(core)} source triangles, {len(band)} overlap, {len(mesh.loop_triangles)} total")
        obj = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(obj)
        obj.location = pivots[name]
        if part["parent"] is not None:
            obj.parent = pieces[part["parent"]]
            obj.location -= pivots[part["parent"]]
        pieces[name] = obj

    args.output.mkdir(parents=True, exist_ok=True)
    output = args.output / f"{args.output.name}.glb"
    bpy.ops.export_scene.gltf(
        filepath=str(output), export_format="GLB",
        export_image_format="JPEG", export_jpeg_quality=92,
        export_yup=True, export_animations=False, export_extras=False,
    )
    if output.stat().st_size >= MAX_BYTES:
        raise ValueError(f"Export exceeds the {MAX_BYTES:,} byte limit")
    layout = {"parts": [
        dict(name=part["name"], parent=part["parent"], pivot=to_model(pivots[part["name"]]), location=part["location"])
        for part in parts
    ]}
    (args.output / "parts.json").write_text(json.dumps(layout, indent=2) + "\n")


if __name__ == "__main__":
    main()
