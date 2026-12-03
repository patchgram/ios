"""Run Blender with --disable-autoexec input.blend --python this.py -- resource-directory.
Translate Redo's authored view-dependent colour/animated shine nodes into Metal.
Geometry is retained from the corrected OBJ; only per-object material aliases change.
"""
import bpy
import hashlib
import json
from pathlib import Path
import sys
from mathutils import Matrix

output = Path(sys.argv[sys.argv.index('--') + 1])
info = json.loads((output / 'RedoModel.json').read_text())
original_materials = info['materials']
obj_lines = (output / 'Redo.obj').read_text().splitlines()
mtl_blocks = {}
for block in (output / 'Redo.mtl').read_text().split('newmtl ')[1:]:
    name, body = block.split('\n', 1)
    mtl_blocks[name] = body
bpy.context.scene.frame_set(1)
# OBJ (+X,+Y,+Z) -> Blender (+X,-Z,+Y).
axis = Matrix(((1,0,0,0),(0,0,-1,0),(0,1,0,0),(0,0,0,1)))
object_transforms = {o.name: o.matrix_world.inverted() @ axis for o in bpy.context.scene.objects if o.type == 'MESH'}

def number(v):
    return format(float(v), '.9g') + ('f' if '.' in format(float(v), '.9g') or 'e' in format(float(v), '.9g') else '.0f')

def vector(v):
    return f'float{len(v)}(' + ', '.join(number(x) for x in v) + ')'

def ramp_code(ramp, argument, result):
    elements = list(ramp.elements)
    assert ramp.interpolation in ('CONSTANT', 'EASE', 'LINEAR')
    lines = [f'float3 {result} = {vector(elements[0].color[:3])};']
    if ramp.interpolation == 'CONSTANT':
        for e in elements[1:]:
            lines.append(f'if ({argument} >= {number(e.position)}) {result} = {vector(e.color[:3])};')
    else:
        for index, (a, b) in enumerate(zip(elements, elements[1:])):
            t = f'clamp(({argument} - {number(a.position)}) / {number(b.position-a.position)}, 0.0f, 1.0f)'
            if ramp.interpolation == 'EASE': t = f'smoothstep(0.0f, 1.0f, {t})'
            condition = '' if index == 0 else f'if ({argument} >= {number(a.position)}) '
            lines.append(f'{condition}{result} = mix({vector(a.color[:3])}, {vector(b.color[:3])}, {t});')
    return '\n'.join(lines)

material_settings = {}
frame_start = bpy.context.scene.frame_start
frame_end = bpy.context.scene.frame_end
fps = bpy.context.scene.render.fps / bpy.context.scene.render.fps_base
for material in bpy.data.materials:
    nodes = material.node_tree.nodes
    name = material.name.replace(' ', '_')
    original = original_materials.get(name)
    if original is None:
        original = next(settings for key, settings in original_materials.items() if key.startswith(name + '__'))
    settings = dict(original)
    settings['doubleSided'] = not material.use_backface_culling
    if 'Principled BSDF' not in nodes:
        # This source's IOR1 Fresnel contributes zero: Mix Shader selects
        # the diffuse branch, whose one-element colour ramp is constant.
        assert nodes['Fresnel'].inputs['IOR'].default_value == 1
        ramp = nodes['Color Ramp.001'].color_ramp
        assert len(ramp.elements) == 1
        settings.update(diffuse=list(ramp.elements[0].color[:3]), roughness=0.0, lightingModel='diffuse')
    else:
        bsdf = nodes['Principled BSDF']
        for target, source in [('roughness','Roughness'),('metallic','Metallic'),('clearcoat','Coat Weight'),('clearcoatRoughness','Coat Roughness'),('indexOfRefraction','IOR'),('opacity','Alpha')]:
            settings[target] = float(bsdf.inputs[source].default_value)
        settings['emissive'] = [v * bsdf.inputs['Emission Strength'].default_value for v in bsdf.inputs['Emission Color'].default_value[:3]]
        settings['specular'] = [bsdf.inputs['Specular IOR Level'].default_value] * 3
        facing_blend = nodes['Layer Weight'].inputs['Blend'].default_value
        exponent = 2 * facing_blend if facing_blend < .5 else .5 / (1-facing_blend)
        assert nodes['Moving gradient shine'].gradient_type == 'LINEAR'
        mapping = nodes['Animated shine movement']
        assert mapping.vector_type == 'POINT'
        mix_node = nodes['Add animated shine']
        assert mix_node.data_type == 'RGBA' and mix_node.blend_type == 'ADD' and not mix_node.clamp_result
        factor = mix_node.inputs[0].default_value
        rows = []
        for frame in range(frame_start, frame_end + 1):
            bpy.context.scene.frame_set(frame)
            location = mapping.inputs['Location'].default_value
            rotation = mapping.inputs['Rotation'].default_value
            scale = mapping.inputs['Scale'].default_value
            from mathutils import Euler
            transform = Euler(rotation).to_matrix() @ Matrix.Diagonal(scale)
            rows.append(list(transform[0]) + [location[0]])
        samples = ',\n'.join(vector(row) for row in rows)
        color_code = ramp_code(nodes['Crystal edge colors'].color_ramp, 'redoFacing', 'redoCrystal')
        shine_code = ramp_code(nodes['Thin bright shine'].color_ramp, 'redoGradient', 'redoShine')
        settings['surfaceShader'] = f'''#pragma arguments
float4x4 redoObjectTransform;
#pragma declaration
constant float4 redoMappingSamples[{len(rows)}] = {{
{samples}
}};
#pragma body
{{
float redoFacing = 1.0f - pow(clamp(abs(dot(normalize(_surface.normal), normalize(_surface.view))), 0.0f, 1.0f), {number(exponent)});
{color_code}
float3 redoPoint = (redoObjectTransform * scn_node.inverseModelViewTransform * float4(_surface.position, 1.0f)).xyz;
float redoFrame = fmod(scn_frame.time * {number(fps)}, {number(len(rows))});
int redoIndex = int(floor(redoFrame));
float4 redoMapping = mix(redoMappingSamples[redoIndex], redoMappingSamples[(redoIndex + 1) % {len(rows)}], fract(redoFrame));
float redoGradient = dot(redoMapping, float4(redoPoint, 1.0f));
{shine_code}
_surface.diffuse = float4(redoCrystal + {number(factor)} * redoShine, 1.0f);
}}
'''
        settings['lightingModel'] = 'physicallyBased'
    material_settings[name] = settings

prepared = []
new_materials = {}
new_mtl = []
current_object = None
for line in obj_lines:
    if line.startswith('o '): current_object = line.split(maxsplit=1)[1]
    if line.startswith('usemtl '):
        old_name = line.split(maxsplit=1)[1]
        source_name = bpy.data.objects[current_object].data.materials[0].name.replace(' ', '_')
        assert old_name.split('__', 1)[0].removesuffix('_outline') == source_name
        alias = source_name + '__' + current_object
        settings = dict(material_settings[source_name])
        transform = object_transforms[current_object]
        settings['objectTransform'] = [float(v) for row in transform for v in row]
        new_materials[alias] = settings
        new_mtl.append('newmtl ' + alias + '\n' + mtl_blocks[old_name].rstrip() + '\n')
        line = 'usemtl ' + alias
    prepared.append(line)
vertices = [list(map(float, line.split()[1:4])) for line in obj_lines if line.startswith('v ')]
info['extent'] = [max(v[i] for v in vertices) - min(v[i] for v in vertices) for i in range(3)]
info['materials'] = new_materials
info['sourceBlendSha256'] = hashlib.sha256(Path(bpy.data.filepath).read_bytes()).hexdigest()
(output / 'Redo.obj').write_text('\n'.join(prepared) + '\n')
(output / 'Redo.mtl').write_text('\n'.join(new_mtl).rstrip() + '\n')
(output / 'RedoModel.json').write_text(json.dumps(info, indent=2, sort_keys=True) + '\n')
print('EXPORTED', len(new_materials), 'object materials with Blender colour ramps, animated shine and coat')
