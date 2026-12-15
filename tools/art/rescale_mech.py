"""Scale an exported mech (GLB plus parts.json) per axis, in place.

blender -b --factory-startup --python-exit-code 1 \
  -P tools/art/rescale_mech.py -- mechs/assault_01 <width> <height> <depth>

The three factors are in Godot model space: width is x, height is y,
depth is z. Pivots in parts.json, part offsets and vertices are scaled by
the same factors about the model origin (centre of the feet on the ground),
and custom normals are carried through the inverse-transpose so shading
stays right after a non-uniform scale. Parts must have no rotation or
scale of their own, as prepare_mech.py exports them; the script refuses
anything else. Export settings match prepare_mech.py.
"""

import json
from pathlib import Path
import sys

import bpy
from mathutils import Vector


MAX_BYTES = 10_000_000


def main():
    args = sys.argv[sys.argv.index("--") + 1:]
    folder = Path(args[0])
    sx, sy, sz = (float(value) for value in args[1:4])
    # Godot (x, y, z) is Blender (x, -z, y): depth is Blender y, height z.
    scale = Vector((sx, sz, sy))
    glb = folder / f"{folder.name}.glb"
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(glb))
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            raise ValueError(f"Unexpected {obj.type} object {obj.name}")
        if obj.rotation_quaternion != obj.rotation_quaternion.__class__() or tuple(obj.scale) != (1.0, 1.0, 1.0):
            raise ValueError(f"Part {obj.name} carries a rotation or scale")
        obj.location = Vector(a * b for a, b in zip(obj.location, scale))
        mesh = obj.data
        normals = [Vector(a / b for a, b in zip(n.vector, scale)).normalized() for n in mesh.corner_normals]
        for vertex in mesh.vertices:
            vertex.co = Vector(a * b for a, b in zip(vertex.co, scale))
        mesh.normals_split_custom_set(normals)
        mesh.update()
    bpy.ops.export_scene.gltf(
        filepath=str(glb), export_format="GLB",
        export_image_format="JPEG", export_jpeg_quality=92,
        export_yup=True, export_animations=False, export_extras=False,
    )
    if glb.stat().st_size >= MAX_BYTES:
        raise ValueError(f"Export exceeds the {MAX_BYTES:,} byte limit")
    layout_path = folder / "parts.json"
    layout = json.loads(layout_path.read_text())
    for part in layout["parts"]:
        part["pivot"] = [round(v * s, 6) for v, s in zip(part["pivot"], (sx, sy, sz))]
    layout_path.write_text(json.dumps(layout, indent=2) + "\n")


if __name__ == "__main__":
    main()
