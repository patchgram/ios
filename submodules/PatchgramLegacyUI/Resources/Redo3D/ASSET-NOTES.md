# Redo 3D resources

Current geometry remains the corrected new_2.obj/new_2.mtl/new_2.fbx. The supplied low (2).blend is the material and lighting authority. Original files are read only; their SHA256 values are in RedoModel.json.

PrepareOBJ retains all16objects/1298positions/normals and omits793faces in repeated solidify inner layers (751 exactly coincide;42differ slightly within the same identified layer). Expanded shells and rims remain. Source Blender world-space vertices at frame1 match OBJ after (+X,+Y,+Z)→(+X,-Z,+Y) axis conversion within0.000001.

ExtractBlendMaterials reads real nodes: LayerWeight blend0.28, view-dependent CONSTANT colour ramps, animated Object Mapping→LINEAR Gradient→EASE shine ramp, ADD factor0.72 and Principled roughness0.2/IOR1.5/specular1/coat0.65/coat roughness0.06. Head has a separate light ramp. Material.003 has an IOR1 Fresnel/diffuse graph with a single constant dark-blue ramp, simplifying to Lambert. Source backface policies are preserved; the crystal nose shell is double-sided. Generated16per-object aliases retain geometry and bind source Object coordinates through inverse source-world/OBJ-axis matrices. The extraction is idempotent.

Generated surface modifiers run the authored Facing/ramp/animated-shine calculations. Mapping is sampled at60FPS over the source scene frames1–200 and interpolated. Direct GGX supports exported specular and the separate coat lobe; the coat denominator guard preserves numerical precision. Source roughness remains0.06, with the broad sun disk approximated by GGX lobe broadening. Lighting and environment response remain SceneKit approximations of Blender/AgX rather than pixel-identical Blender rendering.

Native Metal snapshots verify blue crystal, light head, dark contour and opaque geometry at four yaw angles. The prior renderer fails the colour-graph installation regression; the updated renderer passes. iOS13 strict standalone typecheck passes.

Cold preparation is asynchronous: concept factory starts the serial background load and a real reflection-enabled render. Main queue publishes immutable shared assets; weak callbacks attach clones only to surviving views. A cached transparent256px preview stays visible until the first model frame. Rendering pauses while detached/hidden/offscreen/backgrounded. Unchanged interaction/playback values do not reset SCNView cadence. Drag is enabled only after model installation, changes Y/yaw only, targets60FPS in details (grid30FPS), and keeps the camera fixed; smooth return and existing176sample/2.983second loop remain.

Performance evidence is from a native macOS harness: build39 mesh loading25–55ms and first reflection render163–175ms; prepare alone still161ms. Build40 background request0.17ms, preparation537ms including shader compilation, subsequent renderer first640px frame7.23ms and following frames0.85–0.90ms. These establish that expensive work moved away from the UI request; they do not measure physical iPhone SCNView touch FPS.

RedoPreview.png is rendered from actual production loader/material/light methods at the initial yaw. RedoStudio.png now encodes the constant source World (linear RGB0.050876, strength1.8), replacing the generic softboxes. ExtractBlendLighting transfers both visible white Sun lights, energy10 each, angular diameter0.774926radians, and source exposure0. Directions use the actual world rotation and the Blender→OBJ basis. Light position15units is only for shadow-map coverage; the illumination is directional and world-fixed.512px four-sample PCF shadows approximate softness and do not reproduce Blender's distance-dependent broad-sun penumbrae. SceneKit HDR tone mapping also differs from AgX. RedoGamepad.tgs is only the symbol backdrop; the gift mesh is actual OBJ geometry.

Reproduce (macOS with Xcode and Blender4.4.1):

```sh
python3 tools/redo-3d/PrepareOBJ.py new_2.obj new_2.fbx submodules/PatchgramLegacyUI/Resources/Redo3D
/path/to/Blender --background --factory-startup --disable-autoexec "low (2).blend" --python tools/redo-3d/ExtractBlendMaterials.py -- submodules/PatchgramLegacyUI/Resources/Redo3D
/path/to/Blender --background --factory-startup --disable-autoexec "low (2).blend" --python tools/redo-3d/ExtractBlendLighting.py -- submodules/PatchgramLegacyUI/Resources/Redo3D
tools/redo-3d/render.sh preview /tmp/redo-preview   # then copy RedoPreview.png here
```

## Smoothing and outline (2026-10-26)

The OBJ is unchanged; the client smooths it at load (`PatchgramRedoMesh`). Each object is welded by
its position indices, given area-weighted vertex normals and refined twice with Phong tessellation,
which keeps the original vertices, so the silhouette does not shrink, and shares edge points between
triangles, so no cracks open. The feet and the nose shell are wound inside out in the source and are
re-oriented by the sign of their volume. The eight Material.003 solidify shells are no longer drawn:
their thickness followed the geometry and their inner layers z-fought the surface. Every closed part
instead gets an inverted hull pushed out along its smooth normals (a width in model units with a
pixel floor) and nudged towards the camera so a part resting on another still shows its contour.
Sun shadows are off: a 512px map on the smooth surface striped it on some GPUs. The authored colour
ramps are blended over a narrow band instead of switching hard. The nose is ink black and glossy.

## Granted models

Further models are recipes over the same smoothed mesh (`PatchgramRedoScene`): per-part vinyl
materials with an optional shader effect, plus accessories built from parametric shapes. The client
downloads a recipe only for an account an administrator granted it to on the backend. The
recipes of the first thirteen Resistance Dog models are authored in `tools/redo-3d/recipes/Recipes.swift`;
`tools/redo-3d/render.sh recipes <out>` exports them as `redo-<N>.json` files, the format the backend
serves, and renders each one with the client's scene code.
