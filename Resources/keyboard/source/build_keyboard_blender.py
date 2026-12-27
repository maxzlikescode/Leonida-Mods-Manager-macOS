"""Builds a genuine 100% full-size Mac mechanical keyboard in Blender 5.3.1.

Reads `layout.json` and `key_atlas.png` (generated with macOS CoreText so authentic
Mac legends ⌘ ⌥ ⌃ ⇧ ⌦ ↩ ⇥ ↑ ↓ ← → render razor-sharp directly on the keycaps).
Produces:
  - mac_keyboard_100.blend
  - mac_keyboard_100.usdz (embedded textures, SceneKit-ready)
"""
import json
import math
import os
import bpy
import bmesh

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.dirname(HERE)
LAYOUT_PATH = os.path.join(HERE, "layout.json")
ATLAS_PATH = os.path.join(HERE, "key_atlas.png")
BLEND_OUT = os.path.join(HERE, "mac_keyboard_100.blend")
USDZ_OUT = os.path.join(OUT_DIR, "mac_keyboard_100.usdz")

# Reset scene
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

# Physical units (scaled cleanly so 1u = 1.9 cm -> 0.019 m, centered at origin)
U = 0.019
KEY_GAP = 0.0009
KEY_H = 0.0150
TOTAL_W_U = 23.0
TOTAL_D_U = 6.35
CASE_PAD_X = 0.015
CASE_PAD_Y = 0.015
CASE_W = TOTAL_W_U * U + CASE_PAD_X * 2
CASE_D = TOTAL_D_U * U + CASE_PAD_Y * 2
CASE_H = 0.0225
DECK_Z = 0.0110

# Origin shift to center keyboard in X/Y
OX = -(TOTAL_W_U * U) * 0.5
OY = (TOTAL_D_U * U) * 0.5

def make_pbr_mat(name, color, metallic=0.0, roughness=0.45):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    return mat

def load_atlas():
    img = bpy.data.images.load(ATLAS_PATH, check_existing=True)
    img.pack()
    return img

atlas_img = load_atlas()

# Materials
mat_case = make_pbr_mat("Mat_Chassis_Aluminum", (0.032, 0.035, 0.044), metallic=0.82, roughness=0.36)
mat_plate = make_pbr_mat("Mat_Switch_Plate", (0.010, 0.012, 0.018), metallic=0.45, roughness=0.52)
mat_plate_bsdf = mat_plate.node_tree.nodes.get("Principled BSDF")
if mat_plate_bsdf and "Emission Color" in mat_plate_bsdf.inputs:
    mat_plate_bsdf.inputs["Emission Color"].default_value = (0.08, 0.58, 1.0, 1.0)
    mat_plate_bsdf.inputs["Emission Strength"].default_value = 1.8
mat_knob = make_pbr_mat("Mat_Rotary_Knob", (0.08, 0.085, 0.10), metallic=0.92, roughness=0.25)
mat_navy_side = make_pbr_mat("Mat_Keycap_Navy", (0.055, 0.095, 0.24), metallic=0.0, roughness=0.42)
mat_white_side = make_pbr_mat("Mat_Keycap_White", (0.86, 0.88, 0.91), metallic=0.0, roughness=0.46)

# Shared atlas material factory (per-key material lets SceneKit tint each key independently!)
def make_key_material(key_id, is_navy):
    mat = bpy.data.materials.new(name=f"MatKey_{key_id}")
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = 0.42 if is_navy else 0.46
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = atlas_img
    tex.extension = "EXTEND"
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    return mat

# Helper: create beveled aluminum chassis with recessed inner cavity
def build_chassis():
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co.x *= CASE_W
        v.co.y *= CASE_D
        v.co.z = (v.co.z + 0.5) * CASE_H - 0.008
    # Bevel outer chassis edges for machined anodized look
    bmesh.ops.bevel(bm, geom=list(bm.edges), offset=0.0032, segments=3, affect='EDGES', clamp_overlap=True)
    mesh = bpy.data.meshes.new("ChassisMesh")
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("chassis", mesh)
    obj.data.materials.append(mat_case)
    scene.collection.objects.link(obj)

    # Recessed dark plate under keys
    bm_p = bmesh.new()
    bmesh.ops.create_cube(bm_p, size=1.0)
    plate_w = TOTAL_W_U * U + 0.005
    plate_d = TOTAL_D_U * U + 0.005
    for v in bm_p.verts:
        v.co.x *= plate_w
        v.co.y *= plate_d
        v.co.z = (v.co.z + 0.5) * 0.002 + DECK_Z - 0.001
    mesh_p = bpy.data.meshes.new("PlateMesh")
    bm_p.to_mesh(mesh_p)
    bm_p.free()
    plate = bpy.data.objects.new("switch_plate", mesh_p)
    plate.data.materials.append(mat_plate)
    scene.collection.objects.link(plate)

# Helper: build machined knurled rotary encoder knob in top-right (slot x=22, y=0)
def build_rotary_knob():
    cx = OX + (22.0 + 0.5) * U
    cy = OY - (0.0 + 0.5) * U
    cz = DECK_Z + 0.008
    bpy.ops.mesh.primitive_cylinder_add(vertices=48, radius=0.0088, depth=0.014, location=(cx, cy, cz))
    knob = bpy.context.active_object
    knob.name = "rotary_knob"
    knob.data.materials.append(mat_knob)
    # Bevel top edge of knob
    bm = bmesh.new()
    bm.from_mesh(knob.data)
    top_edges = [e for e in bm.edges if all(v.co.z > 0.006 for v in e.verts)]
    bmesh.ops.bevel(bm, geom=top_edges, offset=0.0014, segments=2, affect='EDGES', clamp_overlap=True)
    bm.to_mesh(knob.data)
    bm.free()

# Helper: sculpted cherry-style tapered keycap with UV-mapped top legend face
def build_keycap(k):
    kid = k["id"]
    w = k["w"] * U - KEY_GAP
    d = k["h"] * U - KEY_GAP
    cx = OX + (k["x"] + k["w"] * 0.5) * U
    cy = OY - (k["y"] + k["h"] * 0.5) * U
    is_navy = bool(k["navy"])

    taper_x = 0.0015
    taper_y = 0.0016
    tw = max(0.004, w - taper_x * 2)
    td = max(0.004, d - taper_y * 2)

    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")

    # Bottom 4 vertices (z = 0)
    b0 = bm.verts.new((-w * 0.5, -d * 0.5, 0.0))
    b1 = bm.verts.new(( w * 0.5, -d * 0.5, 0.0))
    b2 = bm.verts.new(( w * 0.5,  d * 0.5, 0.0))
    b3 = bm.verts.new((-w * 0.5,  d * 0.5, 0.0))
    # Top 4 vertices (z = KEY_H, slight back-to-front sculpt)
    t0 = bm.verts.new((-tw * 0.5, -td * 0.5, KEY_H))
    t1 = bm.verts.new(( tw * 0.5, -td * 0.5, KEY_H))
    t2 = bm.verts.new(( tw * 0.5,  td * 0.5, KEY_H + 0.0010))
    t3 = bm.verts.new((-tw * 0.5,  td * 0.5, KEY_H + 0.0010))

    f_top = bm.faces.new((t0, t1, t2, t3))
    f_bot = bm.faces.new((b3, b2, b1, b0))
    f_s0 = bm.faces.new((b0, b1, t1, t0))
    f_s1 = bm.faces.new((b1, b2, t2, t1))
    f_s2 = bm.faces.new((b2, b3, t3, t2))
    f_s3 = bm.faces.new((b3, b0, t0, t3))

    # Map top face directly to its exact 1:1 cell in key_atlas.png
    pu = 0.0004
    pv = 0.0008
    u0 = k["u0"] + pu
    u1 = k["u1"] - pu
    v0 = k["v0"] + pv
    v1 = k["v1"] - pv
    top_uvs = [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]
    for loop, uv in zip(f_top.loops, top_uvs):
        loop[uv_layer].uv = uv

    # Side walls map cleanly to solid keycap corner pixel of the same cell
    side_uv = (k["u0"] + 0.0006, k["v0"] + 0.0012)
    for f in (f_bot, f_s0, f_s1, f_s2, f_s3):
        for loop in f.loops:
            loop[uv_layer].uv = side_uv

    # Subtle top-edge bevel for realistic PBT highlights
    top_edges = list(f_top.edges)
    bmesh.ops.bevel(bm, geom=top_edges, offset=0.0009, segments=2, affect='EDGES', clamp_overlap=True)
    # Re-assign clean corner UV on newly created bevel faces
    for f in bm.faces:
        f.material_index = 0
        if f != f_top and any(l[uv_layer].uv.x == 0.0 and l[uv_layer].uv.y == 0.0 for l in f.loops):
            for l in f.loops:
                l[uv_layer].uv = side_uv

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh = bpy.data.meshes.new(f"MeshKey_{kid}")
    bm.to_mesh(mesh)
    bm.free()

    for poly in mesh.polygons:
        poly.use_smooth = True

    obj = bpy.data.objects.new(f"key_{kid}", mesh)
    obj.location = (cx, cy, DECK_Z)
    obj.data.materials.append(make_key_material(kid, is_navy))
    scene.collection.objects.link(obj)

build_chassis()
build_rotary_knob()

with open(LAYOUT_PATH, "r", encoding="utf-8") as f:
    layout = json.load(f)

for k in layout:
    build_keycap(k)

# Dramatic angled studio key light + 18-degree perspective camera showing full 3D depth
bpy.ops.object.light_add(type="AREA", location=(-0.16, -0.28, 0.42), rotation=(math.radians(34.0), math.radians(-16.0), 0.0))
key_light = bpy.context.active_object
key_light.data.energy = 16.0
key_light.data.size = 0.45

bpy.ops.object.camera_add(location=(0.0, -0.24, 0.68), rotation=(math.radians(19.0), 0.0, 0.0))
cam = bpy.context.active_object
scene.camera = cam

# Save genuine .blend project
bpy.ops.wm.save_as_mainfile(filepath=BLEND_OUT)
print(f"Saved Blender file: {BLEND_OUT} ({len(layout)} keys)")

# Export USDZ with embedded textures for native macOS SceneKit loading
bpy.ops.wm.usd_export(
    filepath=USDZ_OUT,
    export_materials=True,
    export_uvmaps=True,
    export_normals=True,
    use_instancing=False,
)
print(f"Exported USDZ: {USDZ_OUT}")

# Render a quick verification preview image so we can inspect the Blender model visually
scene.render.engine = 'BLENDER_EEVEE'
scene.render.resolution_x = 1280
scene.render.resolution_y = 520
scene.render.filepath = os.path.join(HERE, "preview.png")
bpy.ops.render.render(write_still=True)
