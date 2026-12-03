"""Original static route props. Background Blender, metres, Godot Y-up.

Groups keep independent origins and material batches for spatial culling. No
height is baked into world terrain; route_art.gd grounds the groups at startup.
"""
import bpy, math, os, json, struct, hashlib
from mathutils import Vector
ROOT=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT=os.path.join(ROOT,'game','assets','route_art');os.makedirs(OUT,exist_ok=True)
bpy.ops.object.select_all(action='SELECT');bpy.ops.object.delete(use_global=False)
def cv(p):return (p[0],-p[2],p[1])
palette={}
for key,col,metal,rough in [('wood',(.37,.30,.22),0,.83),('steel',(.27,.32,.32),.7,.52),('rust',(.31,.17,.10),.3,.81),('paint',(.19,.27,.25),.3,.65),('iron',(.07,.085,.08),.6,.65),('rope',(.32,.29,.22),0,.96),('reflector',(.64,.55,.32),.1,.48)]:
    m=bpy.data.materials.new(key);m.use_nodes=True;m.diffuse_color=(*col,1)
    p=m.node_tree.nodes.get('Principled BSDF');p.inputs['Base Color'].default_value=(*col,1);p.inputs['Metallic'].default_value=metal;p.inputs['Roughness'].default_value=rough
    palette[key]=m
groups={};collisions=[];anchors={'PorchEdge':[-19.2,-5.0],'RouteEast':[-20,24.666667],'RouteWest':[-44,26.8],'Recovery':[-65,25]}
for key in anchors:
    o=bpy.data.objects.new(key,None);bpy.context.collection.objects.link(o);groups[key]=o
group='Recovery'
def finish(o,name,key,bevel=0,tier=0):
    o.name=name;o.parent=groups[group];o.data.materials.append(palette[key]);o['tier']=tier
    if bevel:
        b=o.modifiers.new('Rounded manufactured edge','BEVEL');b.width=bevel;b.segments=2
        o.modifiers.new('Weighted face normals','WEIGHTED_NORMAL')
    return o
def box(name,p,s,key='wood',bevel=.006,tier=0):
    bpy.ops.mesh.primitive_cube_add(size=1,location=cv(p));o=bpy.context.object;o.dimensions=(s[0],s[2],s[1]);bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    finish(o,name,key,bevel,tier)
    if key=='wood':
        uv=o.data.uv_layers.active or o.data.uv_layers.new(name='Timber UV')
        axis=max(range(3),key=lambda i:s[i]);across=1 if axis!=1 else 2
        for poly in o.data.polygons:
            for li in poly.loop_indices:
                v=o.data.vertices[o.data.loops[li].vertex_index].co;q=(v.x,v.z,-v.y)
                uv.data[li].uv=(.30+.062*(q[across]/s[across]+.5),q[axis]/3.4+.16)
    return o
def rod(name,a,b,r,key='steel',n=12,tier=0):
    a=Vector(cv(a));b=Vector(cv(b));d=b-a
    bpy.ops.mesh.primitive_cylinder_add(vertices=n,radius=r,depth=d.length,location=(a+b)/2)
    o=bpy.context.object;o.rotation_euler=d.to_track_quat('Z','Y').to_euler()
    for f in o.data.polygons:f.use_smooth=len(f.vertices)==4
    return finish(o,name,key,tier=tier)
def mesh(name,vs,fs,key='steel',tier=0,smooth=False):
    me=bpy.data.meshes.new(name);me.from_pydata([cv(v) for v in vs],[],fs);me.update()
    for f in me.polygons:f.use_smooth=smooth
    o=bpy.data.objects.new(name,me);bpy.context.collection.objects.link(o);return finish(o,name,key,tier=tier)
def ring(name,p,r,tube,key='steel',vertical=False,tier=0):
    bpy.ops.mesh.primitive_torus_add(major_radius=r,minor_radius=tube,major_segments=24,minor_segments=6,location=cv(p))
    o=bpy.context.object
    if vertical:o.rotation_euler.x=math.pi/2
    for f in o.data.polygons:f.use_smooth=True
    return finish(o,name,key,tier=tier)
def hull(name,p,s):collisions.append({'group':group,'name':name,'center':list(p),'size':list(s)})
def pallet(p,size=(1.3,.16,1.1),name='Timber pallet'):
    x,y,z=p;w,h,d=size
    for dx in [-w*.38,0,w*.38]:box(name+' spacer',(x+dx,y+.065,z),(.10,.13,d))
    for i in range(6):box(name+' deck plank',(x,y+h,z-d*.43+i*d*.172),(w,.045,d*.13))
    for dz in [-d*.38,d*.38]:box(name+' bottom runner',(x,y+.018,z+dz),(w,.036,.12))
def barrel(p,key='paint',h=.89,r=.30):
    x,y,z=p
    profile=[(r*.91,0),(r,.025),(r,.13),(r*1.04,.16),(r*1.04,.19),(r,.22),(r,h*.70),(r*1.04,h*.73),(r*1.04,h*.77),(r,h*.80),(r,h-.025),(r*.94,h)]
    vs=[(x+rr*math.cos(math.tau*j/24),y+yy,z+rr*math.sin(math.tau*j/24)) for rr,yy in profile for j in range(24)]
    fs=[(i*24+j,(i+1)*24+j,(i+1)*24+(j+1)%24,i*24+(j+1)%24) for i in range(len(profile)-1) for j in range(24)]
    fs.extend([tuple(range(24)),tuple((len(profile)-1)*24+j for j in reversed(range(24)))])
    drum=mesh('Rolled steel drum',vs,fs,key,smooth=True)
    for f in drum.data.polygons[:-2]:
        radial=Vector((f.center.x-x,f.center.y+z,0))
        assert f.normal.dot(radial)>0, 'Drum wall must face outwards'
    assert drum.data.polygons[-1].normal.z>.99 and drum.data.polygons[-2].normal.z<-.99, 'Drum caps must face outwards'
    for yy in [.027,h-.016]:ring('Drum rolled seam',(x,y+yy,z),r*.96,.011,'steel',tier=1)
    rod('Drum screw bung',(x+r*.46,y+h,z),(x+r*.46,y+h+.018,z),.040,'iron',n=12,tier=1)
    box('Worn drum label',(x,y+h*.52,z+r+.001),(.17,.14,.008),'reflector',.003,1)
def spool(p):
    x,y,z=p
    # Horizontal axle, individually joined boards on both timber flanges.
    rod('Cable spool inner core',(x,y+.58,z-.35),(x,y+.58,z+.35),.26,'wood',n=20)
    for dz in [-.39,.39]:
        rod('Cable spool round flange',(x,y+.58,z+dz-.027),(x,y+.58,z+dz+.027),.57,'wood',n=32)
        for dx in [-.35,0,.35]:
            hh=2*math.sqrt(max(.01,.53*.53-dx*dx))
            box('Flange joined vertical board',(x+dx,y+.58,z+dz+.034),(.027,hh,.012),'iron',.001,1)
        rod('Spool axle hub',(x,y+.58,z+dz-.045),(x,y+.58,z+dz+.048),.07,'iron',n=16)
    for i in range(12):ring('Coiled salvage cable',(x,y+.58,z-.31+i*.056),.37,.029,'iron',vertical=True,tier=1)
    hull('SpoolHull',(x,y+.59,z),(1.16,1.18,.88))

# Roof and its original two supports belong to the world. Props sit behind the
# carriageway and do not change the existing canopy/shelter registration.
box('Back workbench top',(1.25,.96,-4.65),(3.4,.13,.94))
for x in [-.27,2.77]:
    for z in [-5.00,-4.30]:
        box('Bench square steel leg',(x,.47,z),(.075,.94,.075),'paint')
for z in [-5.01,-4.29]:box('Bench steel apron',(1.25,.80,z),(3.12,.15,.045),'paint')
box('Bench lower shelf',(1.25,.24,-4.65),(3.12,.055,.78))
for i in range(5):box('Toolboard fitted timber',(1.25,1.49+i*.14,-5.10),(3.35,.132,.065))
for x in [-.18,2.68]:box('Toolboard rear upright',(x,1.54,-5.15),(.075,1.6,.075),'paint')
# Visible forged tools, with shapes readable at the first person distance.
for i in range(5):
    x=.05+i*.45
    rod('Toolboard peg',(x,1.92,-5.03),(x,1.92,-4.96),.014,'iron',n=8,tier=1)
    if i%2==0:
        rod('Hammer ash handle',(x,1.49,-4.96),(x,1.87,-4.96),.022,'wood',n=10,tier=1)
        box('Hammer forged head',(x,1.87,-4.96),(.21,.065,.075),'steel',.012,1)
    else:
        rod('Spanner shaft',(x,1.47,-4.965),(x,1.84,-4.965),.017,'steel',n=8,tier=1)
        for yy in [1.49,1.84]:ring('Spanner ring',(x,yy,-4.965),.043,.013,'steel',vertical=True,tier=1)
# Bench vice with useful silhouette; all below the awning.
box('Vice iron base',(2.45,1.055,-4.45),(.30,.07,.28),'iron',.018,1)
box('Vice fixed body',(2.45,1.17,-4.45),(.20,.20,.20),'paint',.025,1)
for x in [2.34,2.60]:box('Vice jaw',(x,1.28,-4.45),(.065,.10,.28),'steel',.008,1)
rod('Vice lead screw',(2.46,1.15,-4.45),(2.80,1.15,-4.45),.025,'iron',n=12,tier=1)
rod('Vice handle',(2.81,1.03,-4.45),(2.81,1.30,-4.45),.012,'steel',n=10,tier=1)
hull('WorkbenchHull',(1.25,.55,-4.65),(3.4,1.10,.94))
hull('ToolboardHull',(1.25,1.75,-5.10),(3.35,.68,.12))

# Sorted material bays: low timber stack left, pipes and sheet metal at the end.
pallet((-3.15,0,-4.55),(2.55,.16,1.17),'Long sorting pallet')
for layer in range(5):
    for j in range(3):
        box('Recovered squared timber',(-3.15+.018*layer,.27+layer*.12,-4.91+j*.33),(2.44-.08*(j%2),.105,.29),'wood',.014)
for dx in [-.83,.83]:box('Stack retaining strap',(-3.15+dx,.49,-3.99),(.05,.70,.014),'iron',.003,1)
hull('TimberStackHull',(-3.15,.47,-4.55),(2.60,.94,1.20))
spool((-6.50,0,-4.65))
pallet((6.20,0,-5.30),(1.55,.16,1.35),'Drum pallet')
for x,z,key in [(5.84,-5.55,'paint'),(6.50,-5.55,'rust'),(6.17,-4.95,'steel')]:barrel((x,.19,z),key)
hull('DrumPalletHull',(6.20,.56,-5.30),(1.55,1.12,1.35))
# Separate pipe rack to the west, kept out of the road's end-turning space.
for x in [-8.9,-7.9]:box('Pipe rack bearer',(x,.16,-4.8),(.15,.30,1.2),'wood')
for i in range(7):
    z=-5.18+(i%4)*.23;y=.42+(i//4)*.20
    rod('Reclaimed pipe',(-9.45,y,z),(-7.35,y,z),.083,'rust',n=16)
    # Dark cap plus a thin lip conveys hollow pipe ends without fragile alpha.
    rod('Pipe hollow mouth',(-7.346,y,z),(-7.341,y,z),.063,'iron',n=16,tier=1)
hull('PipeStackHull',(-8.4,.45,-4.82),(2.2,.90,1.12))

# Roof-edge braces and a gutter add construction logic without replacing roof.
for x in [-5,5]:
    rod('Awning knee brace',(x,.95+1.7,-4),(x+(.70 if x<0 else -.70),3.28,-4),.057,'wood',n=8)
rod('Awning rear gutter',(-5.18,3.48,-5.66),(5.18,3.48,-5.66),.075,'steel',n=12)
rod('Awning downpipe',(5.18,3.48,-5.66),(5.18,.22,-5.66),.055,'steel',n=12)
# Work zone barrier at its back, leaving the front wide open for access.
for x in [-5.2,0,5.2]:box('Rear sorting marker',(x,.60,-6.40),(.12,1.20,.12),'wood')
for x in [-2.6,2.6]:box('Rear weathered rail',(x,.85,-6.40),(5.2,.10,.06),'wood')

# Small sparse road-edge landmarks, kept well outside the 6.6 m carriageway.
for group in ['RouteEast','RouteWest']:
    for x,z in [(-3,-6.8),(3,6.8)]:
        box('Low shoulder marker',(x,.39,z),(.14,.78,.14),'wood',.012)
        box('Marker dull reflector',(x,.61,z+.074),(.105,.13,.012),'reflector',.002,1)
    # A restrained arrow sign, no billboard facing the camera.
    if group=='RouteEast':
        box('Footpath sign post',(-4, .83,-7.7),(.12,1.66,.12),'wood')
        box('Footpath sign board',(-4,1.42,-7.63),(1.65,.31,.085),'paint',.018)
        # Primitive geometry arrow on the board is original and readable at range.
        mesh('Wayfinding arrow',[(-4.65,1.42,-7.58),(-4.38,1.53,-7.58),(-4.38,1.46,-7.58),(-3.45,1.46,-7.58),(-3.45,1.38,-7.58),(-4.38,1.38,-7.58),(-4.38,1.31,-7.58)],[(2,1,0),(5,2,0),(6,5,0),(4,3,2),(5,4,2)],'reflector',1)
    else:
        # Two old sleepers retain the edge of a shallow gravel shoulder.
        for z in [6.9,7.18]:box('Shoulder retained sleeper',(1,.08,z),(3.0,.16,.22),'wood',.016)

# Porch-side service details, away from the x=-12 front door and the workshop.
group='PorchEdge'
box('Porch boot scraper frame',(1.1,.09,.30),(.80,.16,.43),'iron',.012)
for i in range(7):box('Boot scraper bar',(.79+i*.105,.18,.30),(.018,.025,.36),'steel',.003,1)
# A low open firewood carrier is bounded by the pre-existing yard woodpile.
for x in [-1.2,1.2]:
    rod('Carrier iron upright',(x,.05,-1),(x,.83,-1),.025,'iron')
for y in [.16,.74]:rod('Carrier cross rail',(-1.2,y,-1),(1.2,y,-1),.025,'iron')
for z in [-1.17,-.83]:box('Carrier timber foot',(0,.07,z),(2.55,.14,.12),'wood')
# Stacked empty crates with slatted faces, deliberately outside walking lanes.
for y in [.08,.51]:
    for z in [-2.0,-1.42]:
        for j in range(3):box('Crate horizontal slat',(0,y+.11+j*.11,z),(.92,.092,.037),'wood',.004)
    for x in [-.44,.44]:
        for j in range(3):box('Crate end slat',(x,y+.11+j*.11,-1.71),(.037,.092,.58),'wood',.004)
    box('Crate bottom',(0,y+.055,-1.71),(.90,.055,.58),'wood',.004)
hull('PorchCratesHull',(0,.49,-1.71),(.96,.98,.64))

# Bake, capture independent bounds, and merge per spatial group/material/tier.
region_bounds={}
for key,parent in groups.items():
    points=[]
    for o in list(parent.children):
        bpy.context.view_layer.objects.active=o
        for mod in list(o.modifiers):bpy.ops.object.modifier_apply(modifier=mod.name)
        for v in o.data.vertices:
            p=o.matrix_world@v.co;points.append((p.x,p.z,-p.y))
    region_bounds[key]={'min':[min(p[i] for p in points) for i in range(3)],'max':[max(p[i] for p in points) for i in range(3)]}
    for mat in palette:
        for tier in [0,1]:
            objects=[o for o in parent.children if o.type=='MESH' and o.data.materials[0].name==mat and o.get('tier')==tier]
            if not objects:continue
            bpy.ops.object.select_all(action='DESELECT')
            for o in objects:o.select_set(True)
            bpy.context.view_layer.objects.active=objects[0]
            if len(objects)>1:bpy.ops.object.join()
            objects[0].name=key+'__'+mat+'__'+str(tier)
target=os.path.join(OUT,'route_dressing.glb')
bpy.ops.export_scene.gltf(filepath=target,export_format='GLB',export_yup=True,export_cameras=False,export_lights=False)
raw=open(target,'rb').read();doc=json.loads(raw[20:20+struct.unpack_from('<I',raw,12)[0]])
tri=sum(len(p.vertices)-2 for parent in groups.values() for o in parent.children if o.type=='MESH' for p in o.data.polygons)
manifest={'revision':'0.1.20','original':True,'provenance':'Original project-authored Blender geometry; existing licensed project PBR textures are assigned in Godot. No extracted game assets.','coordinates':'Group-local metres, Godot Y-up; anchors [world_x,world_z] grounded at startup','anchors':anchors,'region_bounds':region_bounds,'collisions':collisions,'triangles':tri,'surfaces':sum(len(m['primitives']) for m in doc['meshes']),'bytes':len(raw),'sha256':hashlib.sha256(raw).hexdigest(),'visibility_m':{'major':180,'detail':65},'keep_clear':{'build_zone':[10,50,-24,24],'door_xz':[-14.1,-9.9,-6,8],'workshop_xz':[-7.5,.8,-10,1],'recovery_point':[-65,28],'recovery_point_radius':2.6,'road_half_width':3.3},'integration':'Call HavenRouteArt.apply(world) after existing world/yard. Keep original recovery roof, supports and shelter registration; omit only its five old log cylinders. No road or terrain height is changed.'}
with open(os.path.join(OUT,'manifest.json'),'w',encoding='utf8') as f:json.dump(manifest,f,ensure_ascii=False,indent=2)
print('ROUTE_ART_MANIFEST',json.dumps(manifest,ensure_ascii=False))
