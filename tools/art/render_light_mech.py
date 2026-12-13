"""Render the Blender turntable when the Godot capture helper is unavailable.

blender -b --factory-startup --python-exit-code 1 -t 4 \
  -P tools/art/render_light_mech.py -- model.glb /mnt/holding/captures
Use --source to normalize an unsplit source and render axis-aligned fitting views.
"""

import argparse
import math
from pathlib import Path
import sys

import bpy
from mathutils import Matrix, Vector


def import_model(path, source, height, yaw):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(path))
    if not source:
        return
    meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
    rotation = Matrix.Rotation(math.radians(yaw), 4, "Z")
    points = [rotation @ obj.matrix_world @ vert.co for obj in meshes for vert in obj.data.vertices]
    low = Vector(tuple(min(point[axis] for point in points) for axis in range(3)))
    high = Vector(tuple(max(point[axis] for point in points) for axis in range(3)))
    center = Vector(((low.x + high.x) / 2, (low.y + high.y) / 2, low.z))
    transform = Matrix.Scale(height / (high.z - low.z), 4) @ Matrix.Translation(-center) @ rotation
    for obj in list(bpy.context.scene.objects):
        if obj.parent is None:
            obj.matrix_world = transform @ obj.matrix_world
    print("Rotated source ground centre:", list(center))


def pose():
    parts = [obj for obj in bpy.context.scene.objects if obj.type == "MESH" and obj.name != "Ground"]
    backwards = {
        "head", "arm_left_lower", "arm_right_lower", "leg_left_upper",
        "leg_left_foot", "leg_right_lower",
    }
    for obj in parts:
        if obj.name == "pelvis" or obj.parent is None:
            continue
        angle = -30 if obj.name in backwards else 30
        axis = "Z" if obj.name in ("torso", "head") else "X"
        obj.rotation_mode = "XYZ"
        obj.rotation_euler.rotate_axis(axis, math.radians(angle))
    bpy.context.view_layer.update()
    low = min((obj.matrix_world @ vert.co).z for obj in parts for vert in obj.data.vertices)
    bpy.data.objects["pelvis"].location.z -= low


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--source", action="store_true")
    parser.add_argument("--height", type=float, default=8.0)
    parser.add_argument("--yaw", type=float, default=0)
    parser.add_argument("--views", nargs="+")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    args.output.mkdir(parents=True, exist_ok=True)
    import_model(args.model, args.source, args.height, args.yaw)
    scene = bpy.context.scene

    for material in bpy.data.materials:
        if material.node_tree is None:
            continue
        for node in material.node_tree.nodes:
            if node.type == "TEX_IMAGE":
                material.node_tree.nodes.active = node
                break

    if not args.source:
        bpy.ops.mesh.primitive_plane_add(size=200, location=(0, 0, -0.015))
        floor = bpy.context.object
        floor.name = "Ground"
        material = bpy.data.materials.new("Ground")
        material.diffuse_color = (0.22, 0.26, 0.30, 1)
        floor.data.materials.append(material)

    scene.render.engine = "BLENDER_WORKBENCH"
    scene.render.resolution_x = 900
    scene.render.resolution_y = 900
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    shading = scene.display.shading
    shading.light = "STUDIO"
    shading.color_type = "TEXTURE"
    shading.background_type = "WORLD"
    scene.world = bpy.data.worlds.new("Review world")
    scene.world.color = (0.14, 0.17, 0.20)
    shading.show_shadows = True
    shading.show_cavity = True
    shading.cavity_type = "WORLD"
    scene.view_settings.view_transform = "Standard"
    bpy.ops.object.camera_add()
    camera = bpy.context.object
    scene.camera = camera
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = args.height * 1.25
    target = Vector((0, 0, args.height / 2))

    directions = [
        ("front", (0, 1, 0)), ("side", (1, 0, 0)), ("back", (0, -1, 0)),
        ("other-side", (-1, 0, 0)), ("overview", (-0.85, 1, 0.70)),
    ]
    if args.source:
        directions.append(("top", (0, 0.001, 1)))
    else:
        directions.extend([("pose", (-1, 1, 0.60)), ("pose-back", (1, -1, 0.30))])
    posed = False
    for name, direction in directions:
        if args.views and name not in args.views:
            continue
        if name.startswith("pose") and not posed:
            pose()
            posed = True
            camera.data.ortho_scale = args.height * 1.50
        if args.source:
            camera.location = target + Vector(direction).normalized() * 25
        else:
            x, y, z = direction
            camera.location = target + Vector((x, y, z + 0.14)).normalized() * 25
        camera.rotation_euler = (target - camera.location).to_track_quat("-Z", "Y").to_euler()
        scene.render.filepath = str(args.output / f"{name}.png")
        bpy.ops.render.render(write_still=True)


if __name__ == "__main__":
    main()
