"""Original sign, porch and cold-climate cabin joinery; background-only authoring.
Coordinates are metres, Godot Y-up / sign facing +Z. Existing PBR materials are
assigned by home_art.gd. No physics, lights, downloaded meshes or bundled fonts.
"""
import bpy, math, os, json, hashlib
from mathutils import Vector

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'game', 'assets', 'home_art')
os.makedirs(OUT, exist_ok=True)
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete(use_global=False)

def cv(p): return (p[0], -p[2], p[1])
materials = {}
for name, color, metallic, roughness in [
    ('wood_dark',(.20,.15,.115),0,.91), ('wood_light',(.35,.27,.19),0,.87),
    ('iron',(.075,.085,.082),.7,.66), ('zinc',(.32,.36,.35),.65,.52),
    ('paint',(.69,.66,.51),0,.83),
    ('siding',(.33,.39,.35),0,.88), ('joinery',(.64,.60,.49),0,.84)]:
    m=bpy.data.materials.new(name);m.diffuse_color=(*color,1);m.use_nodes=True
    p=m.node_tree.nodes.get('Principled BSDF')
    p.inputs['Base Color'].default_value=(*color,1)
    p.inputs['Metallic'].default_value=metallic;p.inputs['Roughness'].default_value=roughness
    materials[name]=m
groups={}
for name, position in [('SignCraft',(-11,0,7)),('PorchJoinery',(-12,0,-12)),('CabinCraft',(-12,0,-12))]:
    group=bpy.data.objects.new(name,None);bpy.context.collection.objects.link(group)
    group.location=cv(position);groups[name]=group

def finish(o, name, material, group, bevel=.01):
    o.name=name;o.data.materials.append(materials[material]);o.parent=groups[group]
    if bevel:
        b=o.modifiers.new('Rounded cut and rolled edge','BEVEL');b.width=bevel;b.segments=1 if bevel<.006 else 2
        b.affect='EDGES'
        n=o.modifiers.new('Weighted face normals','WEIGHTED_NORMAL');n.keep_sharp=True
    return o

def box(name,p,size,material,group,bevel=.01):
    bpy.ops.mesh.primitive_cube_add(size=1,location=cv(p));o=bpy.context.object
    o.dimensions=(size[0],size[2],size[1]);bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    return finish(o,name,material,group,bevel)

def rod(name,a,b,r,material,group,vertices=8,bevel=.002):
    a=Vector(cv(a));b=Vector(cv(b));d=b-a
    bpy.ops.mesh.primitive_cylinder_add(vertices=vertices,radius=r,depth=d.length,location=(a+b)/2)
    o=bpy.context.object;o.rotation_euler=d.to_track_quat('Z','Y').to_euler()
    return finish(o,name,material,group,bevel)

def plate(name,points,depth,material,group,bevel=.006):
    # points are local x/y; faces look towards +Godot Z.
    verts=[cv((x,y,z)) for z in [depth[0],depth[1]] for x,y in points]
    n=len(points);faces=[tuple(range(n-1,-1,-1)),tuple(range(n,2*n))]
    faces += [(i,(i+1)%n,(i+1)%n+n,i+n) for i in range(n)]
    mesh=bpy.data.meshes.new(name);mesh.from_pydata(verts,[],faces);mesh.update()
    o=bpy.data.objects.new(name,mesh);bpy.context.collection.objects.link(o)
    return finish(o,name,material,group,bevel)

def bolt(x,y,z,group,r=.026):
    rod('Recess washer',(x,y,z-.012),(x,y,z+.002),r*1.45,'iron',group,12,.001)
    rod('Hex bolt',(x,y,z),(x,y,z+.023),r,'zinc',group,6,.002)

# Each physical board samples only ONE plank from the existing vertical-grain
# scan. Longitudinal V follows the timber; U never crosses the scan's plank seams.
GRAIN_STRIPS=[(.194,.260),(.300,.365),(.422,.489),(.534,.590),(.641,.701),(.749,.803),(.856,.917)]
def grain_uv(o, size, seed=0):
    axis=max(range(3), key=lambda i:size[i])
    across=1 if axis!=1 else 0
    uv=o.data.uv_layers.new(name='Board grain')
    lo,hi=GRAIN_STRIPS[seed%len(GRAIN_STRIPS)]
    for p in o.data.polygons:
        for li in p.loop_indices:
            v=o.data.vertices[o.data.loops[li].vertex_index].co
            q=(v.x,v.z,-v.y)
            uv.data[li].uv=(lo+(hi-lo)*(q[across]/max(.001,size[across])+.5),q[axis]/3.4+.13*(seed%5))
    return o

def timber(name,p,size,group='CabinCraft',seed=0,material='joinery'):
    return grain_uv(box(name,p,size,material,group,.004),size,seed)

def face_point(u,y,d,face):
    if face=='front':return (u,y,d)
    if face=='rear':return (-u,y,-d)
    if face=='right':return (d,y,-u)
    return (-d,y,u)

def face_box(name,u,y,d,size,face,material='joinery',seed=0):
    p=face_point(u,y,d,face)
    dims=size if face in ['front','rear'] else (size[2],size[1],size[0])
    if material=='joinery':return timber(name,p,dims,seed=seed)
    return box(name,p,dims,material,'CabinCraft',.004)

architecture_checks=[]
def clapboard(u0,u1,y0,y1,face,seed,base=None):
    base=base if base is not None else (4 if face in ['front','rear'] else 5)
    # Thin upper edge, thick drip edge. The back penetrates the original wall:
    # this is attached cladding, not a floating second facade.
    sections=[(y0,base+.106),(y0,base+.229),(y1,base+.174),(y1,base+.106)]
    points=[face_point(u,y,d,face) for u in [u0,u1] for y,d in sections]
    verts=[cv(p) for p in points]
    faces=[(3,2,1,0),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)]
    mesh=bpy.data.meshes.new('Tapered clapboard');mesh.from_pydata(verts,[],[tuple(reversed(f)) for f in faces]);mesh.update()
    uv=mesh.uv_layers.new(name='Single plank grain')
    lo,hi=GRAIN_STRIPS[seed%len(GRAIN_STRIPS)]
    for p in mesh.polygons:
        for li in p.loop_indices:
            vi=mesh.loops[li].vertex_index
            y=sections[vi%4][0]
            u=u0 if vi<4 else u1
            uv.data[li].uv=(lo+(hi-lo)*(y-y0)/max(.001,y1-y0),(u-u0)/3.4+.17*(seed%5))
    o=bpy.data.objects.new('Long overlapping siding',mesh);bpy.context.collection.objects.link(o)
    finish(o,o.name,'siding','CabinCraft',0)
    # Explicit source-space footprints retained for independent runtime tests.
    architecture_checks.append({'face':face,'u':[u0,u1],'y':[y0,y1],'back':base+.106,'drip':base+.229})

def courses(u0,u1,y0,y1,face,seed=0):
    count=max(1,round((y1-y0)/.255))
    step=(y1-y0)/count
    for row in range(count):
        low=y0+row*step;high=y0+(row+1)*step-.007
        # Staggered 2.5-3.4m stock: a long readable board, not square tiles.
        cut=u0+2.35+(row%3)*.34
        ends=[u0]
        while cut<u1-.50:ends.append(cut);cut+=3.1
        ends.append(u1)
        for i in range(len(ends)-1):
            clapboard(ends[i]+(.005 if i else 0),ends[i+1]-(.005 if i<len(ends)-2 else 0),low,high,face,seed+row*3+i)

# Five separate, rounded timber planks with real seams and uneven cut ends.
g='SignCraft'
for i in range(5):
    low=1.205+i*.298;high=low+.282
    points=[(-2.38,low+.018),(-2.35,low),(2.365,low+.007),(2.39,low+.034),
            (2.373,high-.015),(2.35,high),(-2.368,high-.005),(-2.39,high-.03)]
    plate('Weathered sign plank %02d'%i,points,(-.055,.105+(i%2)*.003),'wood_dark' if i%3 else 'wood_light',g,.014)
for x in [-2.1,2.1]:
    box('Mortised upright',(x,1.37,-.095),(.21,2.74,.23),'wood_dark',g,.022)
    box('Buried iron shoe',(x,.22,-.095),(.242,.44,.254),'iron',g,.016)
    box('Back vertical strap',(x,2.01,-.205),(.12,1.58,.035),'iron',g,.008)
    for y in [1.36,1.99,2.59]:bolt(x,y,.126,g)
    bolt(x,.29,.05,g)
# Side corner plates are folded in two planes, with visibly rounded corners.
for x in [-2.35,2.35]:
    box('Edge strap',(x,1.96,.132),(.075,1.53,.035),'iron',g,.011)
    box('Return flange',(x,1.96,.045),(.035,1.53,.18),'iron',g,.008)
    for y in [1.27,2.66]:bolt(x,y,.153,g,.018)
# Bent galvanized cap with a rolled front drip lip and folded side ends.
box('Cap crown',(0,2.764,.015),(4.98,.055,.40),'zinc',g,.018)
box('Cap drip edge',(0,2.715,.207),(4.98,.075,.04),'iron',g,.012)
for x in [-2.48,2.48]:box('Cap folded end',(x,2.717,.012),(.035,.085,.39),'zinc',g,.01)
# Original cut-metal forest emblem: three silhouettes on the left of lettering.
for x,y,s in [(-1.58,1.62,.72),(-1.88,1.55,.47),(-1.27,1.55,.43)]:
    outline=[(x-.04*s,y),(x+.04*s,y),(x+.04*s,y+.16*s),(x+.30*s,y+.16*s),
             (x+.15*s,y+.38*s),(x+.24*s,y+.38*s),(x+.10*s,y+.62*s),
             (x+.16*s,y+.62*s),(x,y+1.0*s),(x-.16*s,y+.62*s),
             (x-.10*s,y+.62*s),(x-.24*s,y+.38*s),(x-.15*s,y+.38*s),
             (x-.30*s,y+.16*s),(x-.04*s,y+.16*s)]
    plate('Forest badge',outline,(.134,.148),'paint',g,.002)
box('Badge separator',(-.93,1.99,.143),(.015,.94,.012),'paint',g,.002)
# Low relief end-grain checks/splits, kept outside the sign's readable type area.
for x,y,length in [(-2.13,2.48,.26),(1.77,1.31,.34),(-1.9,1.32,.19),(1.88,2.61,.22)]:
    plate('Timber end check',[(x,y),(x+length,y+.007),(x+.11,y+.012)],(.113,.116),'iron',g,0)

# Porch details follow the existing two structural posts, never the doorway.
g='PorchJoinery'
for x in [-4.9,4.9]:
    box('Post stone damp break',(x,.04,5.8),(.34,.08,.34),'zinc',g,.022)
    for z in [5.665,5.935]:
        box('Post shoe plate',(x,.24,z),(.28,.38,.025),'iron',g,.015)
        for y in [.14,.32]:bolt(x,y,z+.02,g,.021)
    for side in [-1,1]:
        box('Post shoe side',(x+side*.135,.24,5.8),(.025,.38,.28),'iron',g,.01)
    # Upper straps terminate below the canopy; visible fixing points carry load.
    box('Beam saddle front',(x,2.78,5.94),(.30,.27,.032),'iron',g,.012)
    for dx in [-.085,.085]:bolt(x+dx,2.78,5.967,g,.021)
    near=x-math.copysign(.65,x)
    plate('Knee brace gusset',[(x,2.75),(x,2.34),(near,2.75)],(5.905,5.937),'iron',g,.009)
    for px,py in [(x,2.46),(x,2.67),(near+math.copysign(.13,x),2.69)]:bolt(px,py,5.957,g,.017)
# Real drip edges / folded corners over the long canopy fascia.
box('Porch front timber fascia',(0,2.815,6.49),(10.86,.19,.12),'wood_dark',g,.022)
box('Rolled canopy drip',(0,2.942,6.51),(10.94,.065,.11),'zinc',g,.015)
for side in [-1,1]:
    # Roof slope is +0.10 rad around X: front y approximately 2.875.
    a=Vector((side*5.43,2.96,6.47));b=Vector((side*5.43,3.20,3.63))
    rod('End roof roll',a,b,.035,'zinc',g,8,.003)
    for z,y in [(6.42,2.89),(3.68,3.13)]:box('Fascia end fold',(side*5.43,y,z),(.09,.18,.18),'iron',g,.012)
# Slim door jamb stops and brass-grey strike plates leave the 2.2m opening clear.
for side in [-1,1]:
    box('Door trim stop',(side*1.155,1.23,4.17),(.085,2.36,.09),'wood_light',g,.014)
    box('Door sill corner',(side*1.16,.075,4.19),(.10,.15,.10),'iron',g,.008)

# Cabin envelope: the original walls, window openings and roof retain all
# collision/shelter responsibilities. These are thin, fixed visual attachments.
g='CabinCraft'
for side in [-1,1]:
    u0,u1=(1.10,4.98) if side>0 else (-4.98,-1.10)
    courses(u0,u1,.075,.90,'front',3+int(side))
    courses(u0,u1,2.42,3.10,'front',7+int(side))
    for a,b in [(1.10,1.725),(4.375,4.98)]:
        lo,hi=(a,b) if side>0 else (-b,-a)
        courses(lo,hi,.90,2.42,'front',12+int(side))
courses(-1.10,1.10,2.42,3.10,'front',20)
for face in ['left','right']:
    courses(-3.98,3.98,.075,.90,face,21)
    courses(-3.98,3.98,2.42,3.10,face,22)
    for a,b in [(-3.98,-1.30),(1.30,3.98)]:courses(a,b,.90,2.42,face,24)
courses(-4.98,4.98,.075,3.10,'rear',30)
for face in ['front','rear']:
    for row in range(8):
        low=3.13+row*.207;high=low+.199
        width=max(.24,5.45*(1-(high-3.13)/1.8)-.07)
        clapboard(-width,width,low,high,face,35+row,3.94)
    # Two-piece corner casing wraps existing posts instead of hovering beside it.
    for side in [-1,1]:face_box('Weathered corner casing',side*4.98,1.56,4.25,(.18,3.04,.10),face,seed=2)
for face in ['left','right']:
    for side in [-1,1]:face_box('Corner return casing',side*3.99,1.56,5.25,(.20,3.04,.10),face,seed=3)

# Four deep-set windows. The old transparent glass stays behind these frames;
# sill, head flashing, raised mullions and apron provide real parallax.
def window(u,width,face,seed):
    base=4 if face=='front' else 5
    for edge in [-1,1]:
        face_box('Window casing',u+edge*(width/2+.025),1.66,base+.27,(.14,1.68,.20),face,seed=seed)
        face_box('Inner window reveal',u+edge*(width/2-.06),1.66,base+.14,(.035,1.47,.17),face,'iron')
    face_box('Window head',u,2.48,base+.28,(width+.30,.16,.22),face,seed=seed+1)
    face_box('Window sill',u,.87,base+.32,(width+.36,.115,.48),face,seed=seed+2)
    face_box('Sill apron',u,.765,base+.24,(width+.12,.115,.11),face,seed=seed+3)
    face_box('Window mullion',u,1.66,base+.16,(.058,1.45,.14),face,seed=seed)
    face_box('Window transom',u,1.66,base+.16,(width-.12,.058,.14),face,seed=seed+1)
    face_box('Galvanized head flashing',u,2.584,base+.29,(width+.38,.024,.28),face,'zinc')
    face_box('Head drip fold',u,2.563,base+.435,(width+.38,.045,.018),face,'zinc')
    face_box('Window sill drip',u,.90,base+.565,(width+.38,.028,.025),face,'zinc')
for side in [-1,1]:window(side*3.05,2.65,'front',2+int(side))
for face in ['left','right']:window(0,2.60,face,5)
# The entry remains a 2.2m clear opening, with the existing floor unchanged.
for side in [-1,1]:timber('Door surround',(side*1.205,1.23,4.27),(.16,2.36,.20),seed=4)
timber('Entry head',(0,2.48,4.28),(2.56,.14,.22),seed=2)
box('Entry head flashing',(0,2.575,4.30),(2.66,.025,.29),'zinc',g,.003)

# Readable gable vent: shadowed recess, louvre ends and a weather cap.
for x in [-.53,.53]:timber('Gable vent jamb',(x,3.69,4.265),(.075,.62,.16),seed=3)
for y in [3.37,4.01]:timber('Gable vent head',(0,y,4.265),(1.13,.075,.16),seed=6)
for i in range(5):
    o=box('Angled vent slat',(0,3.46+i*.108,4.28),(.98,.035,.18),'iron',g,.003)
    o.rotation_euler.x=-.28
box('Vent drip hood',(0,4.067,4.29),(1.20,.025,.28),'zinc',g,.004)

# Folded roof edges and open gutters occupy existing overhangs. No new roof,
# canopy, light, collision or shelter is introduced.
for z in [-4.56,4.56]:
    for side in [-1,1]:
        rod('Gable folded flashing',(0,5.045,z),(side*5.48,3.245,z),.043,'zinc',g,6,.002)
for side in [-1,1]:
    x=side*5.49
    box('Eave drip fold',(x,3.135,0),(.055,.16,9.12),'iron',g,.004)
    # Three sides, visibly hollow from above rather than a solid tube.
    box('Side gutter bottom',(x,3.025,0),(.25,.025,9.16),'zinc',g,.004)
    for dx in [-.115,.115]:box('Side gutter lip',(x+dx,3.09,0),(.025,.13,9.16),'zinc',g,.004)
    for z in [-4,-2,0,2,4]:box('Gutter bracket',(x,3.01,z),(.27,.035,.055),'iron',g,.004)
    # Rear corner downspout, away from the entry, bench and driving route.
    rod('Rear rain elbow',(x,3.04,-4.33),(side*5.22,2.75,-4.33),.061,'zinc',g,8,.002)
    rod('Rear downpipe',(side*5.22,2.75,-4.33),(side*5.22,.25,-4.33),.061,'zinc',g,8,.002)
    rod('Downpipe outlet',(side*5.22,.25,-4.33),(side*5.22,.13,-4.56),.061,'zinc',g,8,.002)
    for y in [.6,1.65,2.6]:box('Downpipe wall clip',(side*5.22,y,-4.34),(.16,.035,.15),'iron',g,.003)
box('Ridge folded crown',(0,5.10,0),(.30,.025,9.16),'zinc',g,.005)
for side in [-1,1]:box('Ridge cap seam',(side*.155,5.06,0),(.018,.10,9.16),'iron',g,.003)

# Existing stove pipe passes through the roof at (-3.5, *, 2). Add weathering
# hardware to that same pipe, with a genuine vent gap under the rain hat.
flashing=box('Stove roof flashing',(-3.50,3.885,2),(.64,.025,.70),'iron',g,.006)
flashing.rotation_euler.y=-math.atan(1.8/5.45)
for y in [4.10,4.42,4.60]:
    rod('Stove pipe collar',(-3.5,y-.025,2),(-3.5,y+.025,2),.177,'zinc',g,12,.002)
for dx,dz in [(-.16,0),(.16,0),(0,-.16),(0,.16)]:
    rod('Chimney cap standoff',(-3.5+dx,4.67,2+dz),(-3.5+dx,4.87,2+dz),.012,'iron',g,6,0)
rod('Chimney rain hat',(-3.5,4.865,2),(-3.5,4.90,2),.29,'zinc',g,12,.005)
# Timber skirt masks the slab edge without lifting the floor or covering stones.
for face in ['left','right','rear']:
    length=8.04 if face in ['left','right'] else 10.04
    base=5.22 if face in ['left','right'] else 4.22
    face_box('Foundation skirt',0,.035,base,(length,.13,.065),face,seed=1)

# Apply bevels then join by material per spatial group: bounded draw-call count.
counts=[]
for group_name,group in groups.items():
    for material in materials:
        objects=[o for o in list(group.children) if o.type=='MESH' and o.data.materials[0].name==material]
        if not objects:continue
        for o in objects:
            bpy.context.view_layer.objects.active=o
            for modifier in list(o.modifiers):bpy.ops.object.modifier_apply(modifier=modifier.name)
        bpy.ops.object.select_all(action='DESELECT')
        for o in objects:o.select_set(True)
        bpy.context.view_layer.objects.active=objects[0]
        if len(objects)>1:bpy.ops.object.join()
        o=bpy.context.object;o.name=group_name+'__'+material
        # Bevelled n-gons must be triangulated before exporting tangent frames.
        modifier=o.modifiers.new('Export triangles','TRIANGULATE')
        bpy.ops.object.modifier_apply(modifier=modifier.name)
        o.data.calc_loop_triangles()
        counts.append({'node':o.name,'material':material,'triangles':len(o.data.loop_triangles),'vertices':len(o.data.vertices)})
triangles=sum(r['triangles'] for r in counts)
assert triangles<=23000,triangles
assert len(counts)+2<=18,len(counts)
path=os.path.join(OUT,'home_joinery.glb')
bpy.ops.export_scene.gltf(filepath=path,export_format='GLB',export_yup=True,export_apply=True,export_animations=False,export_tangents=True)
manifest={'author':'Original procedural geometry for Haven; no third-party geometry','license':'Project original; reused PBR material provenance remains assets/textures/polyhaven/sources.json','generator':'tools/generate_home_art.py','asset':'home_joinery.glb','sha256':hashlib.sha256(open(path,'rb').read()).hexdigest(),'triangles':triangles,'mesh_draw_calls':len(counts),'text_draw_calls':2,'maximum_material_draw_calls':len(counts)+2,'runtime_shadow_casters':2,'maximum_draw_calls_current_two_split_sun':len(counts)+6,'batches':counts,'collision_shapes':0,'lights':0,'cladding':architecture_checks,'coordinates':'Godot metres Y-up, sign faces +Z. SignCraft (-11,0,7); PorchJoinery and CabinCraft (-12,0,-12). Runtime adjusts ground Y. All details visual only.'}
with open(os.path.join(OUT,'manifest.json'),'w',encoding='utf8') as f:json.dump(manifest,f,ensure_ascii=False,indent=2)
print('HOME_ART_BUDGET',json.dumps({k:v for k,v in manifest.items() if k!='cladding'}))
