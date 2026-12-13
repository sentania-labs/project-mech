"""Cut a textured, triangulated Blender import into pivot-local rigid parts.

blender -b --factory-startup --python-exit-code 1 -t 4 \
  -P tools/art/prepare_light_mech.py -- source.glb cuts.json mechs/light_01

The cut recipe lists parts in parent-first order, with pivots and split-plane
normals in Godot model space. cut_order sets the priority of competing
regions. A part owns the positive side of its plane within its cut parent's
region. The cut parent defaults to the mesh parent. Alternate regions can
claim a feature that crosses the main plane, and guards restrict all regions
of a part. The root owns any remainder.
"""

import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass
import json
import math
from pathlib import Path
import sys

import bpy
from mathutils import Matrix, Vector


MAX_BYTES = 10_000_000
SEAM_CLEARANCE = 0.004


def to_blender(point):
    x, y, z = point
    return Vector((x, -z, y))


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


def build_part_surfaces(triangles, parts, cut_order, seam_rings):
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
        planes = [[(to_blender(part["pivot"]), to_blender(part["normal"]))]]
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

    rejoin_cut_fragments(groups, owners, neighbors)
    surfaces = {}
    for part in parts:
        name = part["name"]
        group = groups[name]
        if not group:
            raise ValueError(f"Cut assigned zero triangles to {name}")
        adjacent = {part["parent"], *joint_children[name]}
        frontier = group
        extras = set()
        for _ in range(seam_rings):
            frontier = {
                neighbor for index in frontier for neighbor in neighbors[index]
                if owners[neighbor] in adjacent and neighbor not in extras
            }
            extras.update(frontier)
        caps = []
        for index in sorted(group):
            corners = triangles[index].corners
            for edge_id, key in enumerate(triangle_edges[index]):
                for neighbor in sorted(edges[key] - {index}):
                    other = owners[neighbor]
                    if other not in adjacent:
                        continue
                    child = part if other == part["parent"] else by_name[other]
                    joint = child["bearing"]
                    hub = to_blender(child["pivot"])
                    reach = 2.15 * max(joint["radius"], joint["half_width"])
                    a = corners[edge_id].position
                    b = corners[(edge_id + 1) % 3].position
                    normal = (a - b).cross(hub - b)
                    if max((a - hub).length, (b - hub).length) <= reach and normal.length_squared > 1e-16:
                        caps.append((b, a, hub))
                    break
        surfaces[name] = (sorted(group), sorted(extras), caps)
    return surfaces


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


def create_mesh(part, triangles, surface, bearing_material):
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("recipe", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    recipe = json.loads(args.recipe.read_text())
    settings = recipe["source"]
    triangles = read_surface(args.source, settings["height"], settings["yaw"], settings["ground_center"])
    parts = recipe["parts"]
    surfaces = build_part_surfaces(triangles, parts, recipe["cut_order"], recipe["seam_rings"])

    # Remove the import after reading its surface and retaining the texture material.
    for obj in list(bpy.context.scene.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    bearing = bpy.data.materials.new("Mechanical joints")
    bearing.diffuse_color = (0.048, 0.042, 0.036, 1)
    bearing.metallic = 0.65
    bearing.roughness = 0.48
    bsdf = bearing.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = bearing.diffuse_color
    bsdf.inputs["Metallic"].default_value = bearing.metallic
    bsdf.inputs["Roughness"].default_value = bearing.roughness

    pieces = {}
    for part in parts:
        name = part["name"]
        mesh = create_mesh(part, triangles, surfaces[name], bearing)
        mesh.calc_loop_triangles()
        core, band, _caps = surfaces[name]
        print(f"{name}: {len(core)} source triangles, {len(band)} overlap, {len(mesh.loop_triangles)} total")
        obj = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(obj)
        obj.location = to_blender(part["pivot"])
        if part["parent"] is not None:
            parent, parent_pivot = pieces[part["parent"]]
            obj.parent = parent
            obj.location -= parent_pivot
        pieces[name] = (obj, to_blender(part["pivot"]))

    args.output.mkdir(parents=True, exist_ok=True)
    output = args.output / f"{args.output.name}.glb"
    bpy.ops.export_scene.gltf(
        filepath=str(output), export_format="GLB",
        export_image_format="JPEG", export_jpeg_quality=92,
        export_yup=True, export_animations=False, export_extras=False,
    )
    if output.stat().st_size >= MAX_BYTES:
        raise ValueError(f"Export exceeds the {MAX_BYTES:,} byte limit")
    layout = {"parts": [{key: part[key] for key in ("name", "parent", "pivot", "location")} for part in parts]}
    (args.output / "parts.json").write_text(json.dumps(layout, indent=2) + "\n")


if __name__ == "__main__":
    main()
