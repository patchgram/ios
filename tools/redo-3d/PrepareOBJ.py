"""Prepare Redo's OBJ/MTL, adapting its solidify outlines for SceneKit.
Usage: python3 tools/redo-3d/PrepareOBJ.py source.obj source.fbx output-directory
"""
from pathlib import Path
import hashlib
import json
import math
import sys

obj_path, fbx_path, output_path = map(Path, sys.argv[1:])
source = obj_path.read_text()
mtl_names = [line.split(maxsplit=1)[1] for line in source.splitlines() if line.startswith("mtllib ")]
assert len(mtl_names) == 1
mtl_path = obj_path.parent / mtl_names[0]
mtl_source = mtl_path.read_text()
materials = {}
current = None
for raw in mtl_source.splitlines():
    line = raw.split("#", 1)[0].strip()
    if not line:
        continue
    key, *values = line.split()
    if key == "newmtl":
        current = " ".join(values)
        materials[current] = {}
    elif current is not None:
        assert not key.startswith("map_"), "Texture maps require explicit packaging"
        if key in ["Ka", "Kd", "Ks", "Ke", "Ns", "Ni", "d", "Tr", "illum", "Pr", "Pm", "Pc", "Pcr"]:
            materials[current][key] = list(map(float, values))
settings = {}
for name, m in materials.items():
    ns = m.get("Ns", [0])[0]
    settings[name] = {
        "diffuse": m.get("Kd", [0.8, 0.8, 0.8]),
        "ambient": m.get("Ka", [0, 0, 0]),
        "emissive": m.get("Ke", [0, 0, 0]),
        "specular": m.get("Ks", [1, 1, 1]),
        "shininess": ns,
        "roughness": m.get("Pr", [1 - math.sqrt(max(0, min(1000, ns)) / 1000)])[0],
        "metallic": m.get("Pm", [0])[0],
        "clearcoat": m.get("Pc", [0])[0],
        "clearcoatRoughness": m.get("Pcr", [0.1])[0],
        "indexOfRefraction": m.get("Ni", [1.5])[0],
        "opacity": m.get("d", [1 - m.get("Tr", [0])[0]])[0],
    }
materials = settings
source = obj_path.read_text()
objects = {}
current_object = None
for line in source.splitlines():
    if line.startswith('o '):
        current_object = line.split(maxsplit=1)[1]
        objects[current_object] = {'faces': [], 'material': None}
    elif line.startswith('usemtl '):
        objects[current_object]['material'] = line.split(maxsplit=1)[1]
    elif line.startswith('f '):
        objects[current_object]['faces'].append(line)
vertices = [tuple(map(float, line.split()[1:4])) for line in source.splitlines() if line.startswith('v ')]
outline_sources = {
    'Head.001': 'Head', 'Nose.001': 'Nose', 'Body.001': 'Body',
    'Hood.001': 'Hood', 'Arms.001': 'Arms.002', 'Arms.004': 'Arms.003',
    'Cube.003': 'Cube.002', 'Cube.004': 'Cube',
}
def face_positions(face):
    return tuple(sorted(vertices[int(index.split('/')[0]) - 1] for index in face.split()[1:]))

outline_face_ranges = {}
outline_materials = set()
for outline, base in outline_sources.items():
    base_faces = objects[base]['faces']
    shell_faces = objects[outline]['faces']
    count = len(base_faces)
    assert len(shell_faces) in [2 * count, 2 * count + 4], f'Unexpected outline topology: {outline}'
    base_positions = {face_positions(face) for face in base_faces}
    overlaps = [len(base_positions & {face_positions(face) for face in shell_faces[start:start + count]}) for start in [0, count]]
    start = 0 if overlaps[0] > overlaps[1] else count
    assert max(overlaps) >= 0.7 * count, f'Outline no longer matches base: {outline}'
    # Solidify exported the base surface again alongside an expanded,
    # reversed shell. The feet have these layers in the opposite order.
    # Drop only the duplicate inner layer to avoid z-fighting.
    outline_face_ranges[outline] = range(start, start + count)
    outline_materials.add(objects[outline]['material'])
for material in materials.values():
    material['doubleSided'] = True  # The supplied base meshes include reversed faces.
for name in outline_materials:
    materials[name + '_outline'] = {**materials[name], 'doubleSided': False}

prepared_mtl = mtl_source
for block in mtl_source.split('newmtl ')[1:]:
    name, body = block.split('\n', 1)
    if name in outline_materials:
        prepared_mtl += '\nnewmtl ' + name + '_outline\n' + body
minimum = [min(v[i] for v in vertices) for i in range(3)]
maximum = [max(v[i] for v in vertices) for i in range(3)]
centre = [(a + b) / 2 for a, b in zip(minimum, maximum)]
radius = max(math.dist(v, centre) for v in vertices)
used = {line.split(maxsplit=1)[1] for line in source.splitlines() if line.startswith('usemtl ')}
assert used <= materials.keys()
prepared_lines = []
current_object = None
face_index = 0
for line in source.splitlines():
    if line.startswith('o '):
        current_object = line.split(maxsplit=1)[1]
        face_index = 0
    elif line.startswith('f '):
        omit = face_index in outline_face_ranges.get(current_object, ())
        face_index += 1
        if omit:
            continue
    elif line.startswith('usemtl ') and current_object in outline_sources:
        line += '_outline'
    if line.startswith('mtllib '):
        line = 'mtllib Redo.mtl'
    prepared_lines.append(line)
source = '\n'.join(prepared_lines) + '\n'
output_path.mkdir(parents=True, exist_ok=True)
(output_path / 'Redo.obj').write_text(source)
(output_path / 'Redo.mtl').write_text(prepared_mtl)
info = {'radius': radius, 'materials': materials, 'sourceObjSha256': hashlib.sha256(obj_path.read_bytes()).hexdigest(), 'sourceFbxSha256': hashlib.sha256(fbx_path.read_bytes()).hexdigest(), 'sourceMtlSha256': hashlib.sha256(mtl_path.read_bytes()).hexdigest()}
(output_path / 'RedoModel.json').write_text(json.dumps(info, indent=2, sort_keys=True) + '\n')
print(f'Prepared {len(vertices)} OBJ positions, {len(settings) - len(outline_materials)} authored MTL materials, {sum(len(indices) for indices in outline_face_ranges.values())} duplicate outline faces omitted, radius {radius}')
