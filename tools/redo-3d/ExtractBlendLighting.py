"""Extract enabled Blender suns and constant World into the Redo resource bundle.
Run with Blender --background --factory-startup --disable-autoexec source.blend
--python tools/redo-3d/ExtractBlendLighting.py -- resource-directory.
The OBJ coordinate basis is (Blender x, Blender z, -Blender y).
"""
import bpy
import json
from pathlib import Path
import struct
import sys
import zlib
from mathutils import Vector

root = Path(sys.argv[sys.argv.index('--') + 1])
scene = bpy.context.scene
scene.frame_set(1)
world = scene.world
assert world and world.use_nodes, 'Expected a node-based constant World'
output = next(n for n in world.node_tree.nodes if n.type == 'OUTPUT_WORLD' and n.is_active_output)
background = output.inputs['Surface'].links[0].from_node
assert background.type == 'BACKGROUND' and not background.inputs['Color'].is_linked
assert not background.inputs['Strength'].is_linked
color = list(background.inputs['Color'].default_value[:3])
strength = background.inputs['Strength'].default_value
lights = []
for obj in scene.objects:
    if obj.type != 'LIGHT' or obj.hide_render or obj.hide_get():
        continue
    light = obj.data
    assert light.type == 'SUN', 'Unsupported source light: ' + obj.name
    direction = obj.matrix_world.to_quaternion() @ Vector((0, 0, 1))
    lights.append({'name': obj.name, 'direction': [direction.x, direction.z, -direction.y],
                   'color': list(light.color), 'energy': light.energy, 'angularDiameter': light.angle, 'castsShadow': light.use_shadow})
assert lights
assert max(l['angularDiameter'] for l in lights) - min(l['angularDiameter'] for l in lights) < 1e-6, 'Expected matching sun disk sizes'
info = json.loads((root / 'RedoModel.json').read_text())
info['lighting'] = {'worldColor': color, 'worldStrength': strength,
                    'exposure': scene.view_settings.exposure, 'suns': lights}
(root / 'RedoModel.json').write_text(json.dumps(info, indent=2) + '\n')
# Encode the source linear World color in sRGB; the environment loader decodes it.
def srgb(x):
    return round(255 * (12.92*x if x <= .0031308 else 1.055*x**(1/2.4)-.055))
pixel = bytes([srgb(x) for x in color] + [255])
def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
width, height = 512, 256
png = b'\x89PNG\r\n\x1a\n'
png += chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 6, 0, 0, 0))
png += chunk(b'sRGB', b'\0')
png += chunk(b'IDAT', zlib.compress((b'\0'+pixel*width)*height))
png += chunk(b'IEND', b'')
(root / 'RedoStudio.png').write_bytes(png)
print('Extracted', len(lights), 'source suns, World and exposure')
