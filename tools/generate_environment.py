"""Original small environment props, authored in Blender; no external assets.

Run: blender --background --python tools/generate_environment.py
Outputs: game/assets/environment/{depot,repair,industrial}_props.glb
The Godot environment uses batched primitive architecture and instanced vegetation;
these GLB clusters add readable mechanical details without large texture budgets.
"""
from pathlib import Path
import math
import bpy
from mathutils import Vector

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "game" / "assets" / "environment"
OUT.mkdir(parents=True, exist_ok=True)


def material(name, rgb, metal=0.0, rough=0.7):
    m = bpy.data.materials.new(name)
    m.diffuse_color = (*rgb, 1)
    m.use_nodes = True
    shader = m.node_tree.nodes.get("Principled BSDF")
    shader.inputs["Base Color"].default_value = (*rgb, 1)
    shader.inputs["Metallic"].default_value = metal
    shader.inputs["Roughness"].default_value = rough
    return m


M = {
    "steel": material("weathered galvanized steel", (.24, .29, .31), .6),
    "dark": material("graphite cast iron", (.06, .08, .09), .45),
    "rust": material("oxidized copper brown", (.30, .14, .07), .35),
    "yellow": material("faded safety ochre", (.60, .37, .10), .25),
    "wood": material("weathered pine", (.32, .23, .15)),
    "wood_light": material("cut grain", (.47, .36, .23)),
    "cream": material("dirty gauge enamel", (.72, .72, .60)),
    "rubber": material("aged rubber", (.025, .031, .030), 0, .95),
}


def finish(obj, name, mat, bevel=0):
    obj.name = name
    obj.data.materials.append(M[mat])
    if bevel:
        mod = obj.modifiers.new("machined corners", "BEVEL")
        mod.width = bevel
        mod.segments = 2
        mod.affect = "EDGES"
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=mod.name)
    return obj


def cube(name, p, size, mat="steel", bevel=.015):
    bpy.ops.mesh.primitive_cube_add(size=1, location=p)
    obj = bpy.context.object
    obj.scale = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    return finish(obj, name, mat, bevel)


def cylinder(name, p, radius, depth, mat="steel", axis=(0, 0, 1), vertices=16):
    bpy.ops.mesh.primitive_cylinder_add(vertices=vertices, radius=radius, depth=depth, location=p)
    obj = bpy.context.object
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(Vector(axis))
    return finish(obj, name, mat, .008)


def rod(name, a, b, radius=.025, mat="steel"):
    a, b = Vector(a), Vector(b)
    return cylinder(name, (a+b)/2, radius, (b-a).length, mat, b-a)


def torus(name, p, radius, tube, mat="steel", axis=(0, 0, 1)):
    bpy.ops.mesh.primitive_torus_add(major_radius=radius, minor_radius=tube, major_segments=20, minor_segments=6, location=p)
    obj = bpy.context.object
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(Vector(axis))
    return finish(obj, name, mat)


def pallet(p=(0, 0, 0)):
    x, y, z = p
    for xx in [-.5, 0, .5]:
        cube("pallet runner", (x+xx, y, z+.1), (.12, 1.0, .19), "wood", .006)
    for i in range(6):
        cube("individual deck plank", (x, y-.45+i*.18, z+.22), (1.2, .135, .07), "wood_light", .004)
    for xx in [-.48, .48]:
        for yy in [-.42, .42]:
            cylinder("nail head", (x+xx, y+yy, z+.26), .009, .005, "dark", vertices=6)


def barrel(p, mat="rust"):
    x, y, z = p
    cylinder("oil drum", (x, y, z+.52), .34, 1.04, mat)
    for h in [.08, .32, .77, 1.00]:
        torus("drum reinforcing ring", (x, y, z+h), .34, .018, "dark")
    cylinder("drum filler cap", (x+.18, y, z+1.05), .055, .025, "steel")


def reset():
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)


def export(name):
    # Merge objects sharing material: each file uses at most eight draw surfaces.
    for mat in M.values():
        members = [o for o in bpy.context.scene.objects if o.type == "MESH" and len(o.data.materials) and o.data.materials[0] == mat]
        if not members:
            continue
        bpy.ops.object.select_all(action="DESELECT")
        for o in members:
            o.select_set(True)
        bpy.context.view_layer.objects.active = members[0]
        bpy.ops.object.join()
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=str(OUT / f"{name}_props.glb"), export_format="GLB", export_yup=True, export_materials="EXPORT", export_cameras=False, export_lights=False)
    triangles = sum(len(o.data.polygons) for o in bpy.context.scene.objects if o.type == "MESH")
    print(f"HAVEN_ENV {name}: {triangles} polygons, {len(bpy.context.scene.objects)} material batches")


reset()
pallet()
pallet((1.6, .2, 0))
for p in [(-.25, 0, .26), (.40, .1, .26), (1.4, .2, .26)]:
    barrel(p)
cube("shipping chest", (2.1, -.5, .55), (1.1, .75, .8), "wood", .02)
for xx in [1.68, 2.52]:
    cube("crate strap", (xx, -.5, .55), (.07, .78, .82), "dark", .003)
cube("crate latch", (2.1, -.89, .65), (.17, .04, .2), "steel", .005)
for i in range(5):
    cube("loose plank", (-.5+i*.13, 1.2, .08+i*.07), (2.5, .15, .08), "wood_light", .004)
export("depot")

reset()
# Portable compressor: receiver, motor fins, gauge, wheels and coiled pressure hose.
cylinder("compressor receiver", (0, 0, .62), .38, 1.5, "yellow", (1, 0, 0))
for x in [-.68, .68]:
    cylinder("receiver end", (x, 0, .62), .32, .15, "yellow", (1, 0, 0))
    for y in [-.37, .37]:
        cylinder("transport wheel", (x, y, .24), .22, .12, "rubber", (0, 1, 0))
        cylinder("wheel hub", (x, y*1.18, .24), .07, .04, "steel", (0, 1, 0))
cube("electric motor", (0, 0, 1.12), (.62, .42, .38), "dark", .03)
for i in range(9):
    cube("motor cooling fin", (-.29+i*.07, 0, 1.14), (.025, .48, .37), "steel", .002)
cylinder("pressure gauge rim", (.45, -.07, 1.15), .13, .05, "steel", (0, -1, 0))
cylinder("pressure dial", (.45, -.10, 1.15), .105, .008, "cream", (0, -1, 0))
rod("gauge needle", (.45, -.111, 1.15), (.49, -.111, 1.21), .007, "dark")
for i in range(5):
    torus("coiled pressure hose", (1.1, 0, .055+i*.03), .31+i*.016, .025, "rubber")
rod("handle left", (-.7, -.25, .8), (-1.0, -.25, 1.4), .035)
rod("handle right", (-.7, .25, .8), (-1.0, .25, 1.4), .035)
rod("handle grip", (-1.0, -.25, 1.4), (-1.0, .25, 1.4), .04, "rubber")
for i in range(4):
    torus("stacked spare tire", (2.0, 0, .13+i*.23), .29, .105, "rubber")
cube("parts trolley deck", (0, 1.5, .8), (1.3, .75, .07), "steel")
for x in [-.53, .53]:
    for y in [1.20, 1.80]:
        cube("trolley leg", (x, y, .43), (.04, .04, .75), "dark", .003)
        cylinder("caster", (x, y, .11), .09, .055, "rubber", (1, 0, 0))
export("repair")

reset()
# Fixed pump skid, pipe manifold and valves. These are decorative, not collectible.
cube("pump skid", (0, 0, .16), (2.8, 1.8, .3), "dark", .03)
cylinder("pump motor body", (-.55, 0, .7), .35, 1.1, "steel", (1, 0, 0))
for i in range(11):
    cylinder("motor heat sink ring", (-1.03+i*.09, 0, .7), .38, .025, "dark", (1, 0, 0))
cylinder("pump housing", (.4, 0, .7), .42, .7, "rust", (1, 0, 0))
cylinder("outlet pipe", (.8, 0, 1.25), .12, 1.0, "steel")
for z in [1.0, 1.66]:
    cylinder("flanged joint", (.8, 0, z), .20, .09, "rust")
    for i in range(6):
        a = i*math.tau/6
        cylinder("flange bolt", (.8+math.cos(a)*.16, math.sin(a)*.16, z+.06), .027, .045, "steel", vertices=6)
rod("valve spindle", (.8, 0, 1.3), (.8, -.3, 1.3), .035)
torus("valve wheel", (.8, -.32, 1.3), .23, .027, "yellow", (0, 1, 0))
for i in range(4):
    a = i*math.pi/2
    rod("valve spoke", (.8, -.32, 1.3), (.8+math.cos(a)*.23, -.32, 1.3+math.sin(a)*.23), .014, "yellow")
cube("control pedestal", (1.6, .65, .65), (.16, .16, 1.3), "steel")
cube("control box", (1.6, .65, 1.45), (.65, .3, .55), "yellow", .025)
for i in range(3):
    cylinder("control button", (1.4+i*.19, .48, 1.43), .045, .03, "dark", (0, 1, 0))
for y in [1.2, 1.55]:
    cylinder("spare pipe", (0, y, .3), .16, 3.4, "rust", (1, 0, 0))
export("industrial")
print("HAVEN_ENV complete: original environment props exported")
