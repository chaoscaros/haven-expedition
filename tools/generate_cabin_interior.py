"""Original fixed cabin furnishings, Godot metres/Y-up. Background Blender only.
Adds no collision, lights or animation. Existing furniture footprints are fixed.
"""
import bpy, math, json, os, hashlib, struct
from mathutils import Vector

ROOT=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT=os.path.join(ROOT,'game','assets','cabin_interior')
os.makedirs(OUT,exist_ok=True)
bpy.ops.object.select_all(action='SELECT');bpy.ops.object.delete(use_global=False)
def cv(v):return (v[0],-v[2],v[1])
palette={}
for key,color,metal,rough in [('wool',(.27,.32,.26),0,.94),('linen',(.58,.55,.45),0,.93),
    ('iron',(.055,.065,.065),.6,.68),('hardware',(.30,.34,.32),.78,.39),
    ('leather',(.21,.13,.085),0,.84),('paper',(.64,.60,.48),0,.91),
    ('wood',(.30,.23,.16),0,.88),('bottle',(.13,.19,.13),0,.23),
    ('embers',(.30,.065,.012),0,.90)]:
    m=bpy.data.materials.new(key);m.diffuse_color=(*color,1);m.use_nodes=True
    p=m.node_tree.nodes.get('Principled BSDF');p.inputs['Base Color'].default_value=(*color,1)
    p.inputs['Metallic'].default_value=metal;p.inputs['Roughness'].default_value=rough;palette[key]=m
root=bpy.data.objects.new('CabinInteriorCraft',None);bpy.context.collection.objects.link(root)
regions={}
def finish(o,name,key,bevel=0,region='bed'):
    o.name=name;o.parent=root;o.data.materials.append(palette[key]);o['region']=region
    if bevel:
        b=o.modifiers.new('Manufactured soft edge','BEVEL');b.width=bevel;b.segments=3 if bevel>.02 else 2
        o.modifiers.new('Weighted corner normals','WEIGHTED_NORMAL')
    return o
def box(name,p,size,key,bevel=.006,region='bed'):
    bpy.ops.mesh.primitive_cube_add(size=1,location=cv(p));o=bpy.context.object
    o.dimensions=(size[0],size[2],size[1]);bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    return finish(o,name,key,bevel,region)
def mesh(name,verts,faces,key,region='bed',smooth=False):
    me=bpy.data.meshes.new(name);me.from_pydata([cv(v) for v in verts],[],faces);me.update()
    for p in me.polygons:p.use_smooth=smooth
    o=bpy.data.objects.new(name,me);bpy.context.collection.objects.link(o)
    return finish(o,name,key,region=region)
def rod(name,a,b,r,key,region='bed',segments=8):
    a=Vector(cv(a));b=Vector(cv(b));d=b-a
    bpy.ops.mesh.primitive_cylinder_add(vertices=segments,radius=r,depth=d.length,location=(a+b)/2)
    o=bpy.context.object;o.rotation_euler=d.to_track_quat('Z','Y').to_euler()
    for p in o.data.polygons:p.use_smooth=len(p.vertices)==4
    return finish(o,name,key,region=region)
def tube(name,points,r,key,region='bed'):
    for a,b in zip(points,points[1:]):rod(name,a,b,r,key,region,6)

# The old mattress and pillow are visual-only boxes. World integration omits only
# those two meshes; the original wooden bed and its collider remain untouched.
box('Ticking mattress',(-3.4,.70,-2.4),(2.39,.24,1.39),'linen',.075)
for yy in [.625,.778]:
    path=[(-4.53,yy,-3.075),(-2.27,yy,-3.075),(-2.235,yy,-3.035),
          (-2.235,yy,-1.765),(-2.27,yy,-1.725),(-4.53,yy,-1.725),
          (-4.565,yy,-1.765),(-4.565,yy,-3.035),(-4.53,yy,-3.075)]
    tube('Mattress stitched piping',path,.004,'paper')

# A continuous cloth cross-section goes over the mattress and drapes down both
# long sides. Broad asymmetrical folds provide silhouette, not noisy scratches.
xs=[-3.84+i*1.62/16 for i in range(17)]
cross=[(-3.115,.48),(-3.115,.65),(-3.115,.79),(-3.045,.885)]
cross += [(-3.02+i*1.24/12,.892) for i in range(13)]
cross += [(-1.755,.885),(-1.685,.79),(-1.685,.64),(-1.685,.45)]
def blanket_top(x,z):
    # Mattress top is .82. The former .842 +/- .036 function cut into it,
    # exposing hard cream triangles. Every top sample now clears it by >3cm.
    return .892+math.sin(x*14+z*3)*.010+math.sin(x*5-z*2)*.020+math.exp(-((x+3.74)/.12)**2)*.042
verts=[]
for ix,x in enumerate(xs):
    for iz,(z,y) in enumerate(cross):
        if y>.80:
            cloth_y=blanket_top(x,z)+(y-.892)
        else:
            cloth_y=y+(math.sin(x*14+z*3)*.010+math.sin(x*5-z*2)*.020)*.25
        verts.append((x,cloth_y,z))
n=len(cross);faces=[]
for i in range(len(xs)-1):
    for j in range(n-1):faces.append((i*n+j,i*n+j+1,(i+1)*n+j+1,(i+1)*n+j))
cloth=mesh('Wool blanket with draped hem',verts,faces,'wool',smooth=True)
blanket_top_clearance=min(y-.82 for x,y,z in verts if -3.025<=z<=-1.775)
assert blanket_top_clearance>.03, 'Blanket top intersects mattress top'
solid=cloth.modifiers.new('Wool cloth thickness','SOLIDIFY');solid.thickness=.006
for j in [0,n-1]:tube('Blanket hem',[verts[i*n+j] for i in range(len(xs))],.004,'linen')
# A folded-over strip at the head is a second tangible layer, with a stitched edge.
foldverts=[]
for i in range(9):
    x=-3.84+i*.22/8
    for j in range(13):
        z=-3.04+j*1.28/12
        y=blanket_top(x,z)+.018+math.sin(i/8*math.pi)*.028
        foldverts.append((x,y,z))
foldfaces=[(i*13+j,i*13+j+1,(i+1)*13+j+1,(i+1)*13+j) for i in range(8) for j in range(12)]
mesh('Turned blanket cuff',foldverts,foldfaces,'linen',smooth=True)
cuff_clearance=min(y-blanket_top(x,z) for x,y,z in foldverts)
assert cuff_clearance>.017, 'Folded cuff intersects blanket'
tube('Cuff stitch',[foldverts[8*13+j] for j in range(13)],.003,'wool')

# Pinched, stuffed pillow: a superellipsoid with a small seam on its equator.
def signed_pow(v,p):return math.copysign(abs(v)**p,v)
pv=[];pf=[]
for i in range(13):
    lat=-math.pi/2+math.pi*i/12
    for j in range(24):
        lon=math.tau*j/24
        px=.268*signed_pow(math.cos(lat),.42)*signed_pow(math.cos(lon),.48)
        pz=.555*signed_pow(math.cos(lat),.42)*signed_pow(math.sin(lon),.48)
        py=.122*signed_pow(math.sin(lat),.85)
        pv.append((-4.09+px,.88+py,-2.4+pz))
for i in range(12):
    for j in range(24):pf.append(((i+1)*24+j,(i+1)*24+(j+1)%24,i*24+(j+1)%24,i*24+j))
mesh('Soft linen pillow',pv,pf,'linen',smooth=True)
tube('Pillow seam',[pv[6*24+j] for j in list(range(24))+[0]],.003,'paper')
# A broad woven border is legible from the room, unlike microscopic stitches.
for xx in [-2.42,-2.48]:
    points=[]
    for j in range(17):
        z=-3.055+j*1.30/16
        y=blanket_top(xx,z)+.010
        points.append((xx,y,z))
    tube('Woven foot stripe',points,.007,'linen')

# Cast-iron stove details preserve the existing body, chimney, bars and fire.
# Door ring leaves a clear x[-3.815,-3.185], y[.425,1.015] fire aperture.
for x in [-3.86,-3.14]:box('Stove door upright',(x,.72,2.429),(.07,.75,.048),'iron',.014,'stove')
for y in [.363,1.077]:box('Stove door lintel',(-3.5,y,2.429),(.78,.065,.048),'iron',.012,'stove')
for y in [.49,.94]:rod('Hinge pin',(-3.88,y-.07,2.447),(-3.88,y+.07,2.447),.023,'hardware','stove',12)
rod('Door latch axle',(-3.115,.72,2.414),(-3.115,.72,2.46),.018,'hardware','stove',12)
rod('Cool touch latch',(-3.115,.72,2.46),(-3.115,.85,2.46),.022,'iron','stove',12)
box('Ash drawer fascia',(-3.5,.248,2.391),(.72,.10,.03),'iron',.012,'stove')
for x in [-3.74,-3.62,-3.50,-3.38,-3.26]:
    box('Air regulator slit',(x,.248,2.409),(.065,.013,.006),'hardware',.003,'stove')
box('Cast top lip',(-3.5,1.279,2),(.94,.035,.77),'iron',.012,'stove')
for x in [-3.87,-3.13]:
    for z in [1.73,2.28]:box('Cast foot',(x,.24,z),(.09,.12,.11),'iron',.018,'stove')
for x in [-3.965,-3.035]:
    for z in [1.79,2.01,2.21]:
        rod('Stove body stiffener',(x,.39,z),(x,1.08,z),.009,'iron','stove',8)
rod('Burner ring',(-3.5,1.297,2.0),(-3.5,1.307,2.0),.205,'iron','stove',32)
rod('Burner central lid',(-3.5,1.308,2.0),(-3.5,1.313,2.0),.163,'hardware','stove',32)

# Work diary over the existing paper block, one closed book and an open enamel
# mug. Their combined XZ projection remains inside the original desktop.
for y in [1.008,1.082]:box('Field diary cover',(2.4,y,-2.5),(.675,.012,.472),'leather',.006,'desk')
box('Diary spine',(2.066,1.045,-2.5),(.022,.08,.472),'leather',.006,'desk')
for z in [-2.66,-2.57,-2.48,-2.39]:
    rod('Diary binding stitch',(2.075,1.09,z),(2.108,1.09,z),.002,'paper','desk',6)
box('Notebook page block',(1.73,1.055,-2.64),(.38,.055,.28),'paper',.008,'desk')
for y in [1.025,1.088]:box('Notebook cloth cover',(1.73,y,-2.64),(.40,.009,.30),'wool',.004,'desk')
rod('Carpenter pencil',(2.26,1.098,-2.25),(2.62,1.098,-2.29),.009,'leather','desk',6)
rod('Pencil point',(2.62,1.098,-2.29),(2.647,1.098,-2.293),.004,'iron','desk',6)
for x in [2.92,3.18]:box('Supply tin rim',(x,1.345,-2.6),(.018,.018,.252),'hardware',.004,'desk')
for z in [-2.72,-2.48]:box('Supply tin rim',(3.05,1.345,z),(.278,.018,.018),'hardware',.004,'desk')
rod('Mug body',(2.97,1.035,-2.16),(2.97,1.18,-2.16),.071,'paper','desk',24)
rod('Mug dark interior',(2.97,1.181,-2.16),(2.97,1.183,-2.16),.059,'iron','desk',24)
path=[(2.97+.069*math.cos(a),1.185,-2.16+.069*math.sin(a)) for a in [math.tau*i/24 for i in range(25)]]
tube('Mug rolled rim',path,.006,'hardware','desk')
path=[(3.035+.055*math.sin(a),1.108+.052*math.cos(a),-2.16) for a in [math.pi*i/12 for i in range(13)]]
tube('Mug loop handle',path,.008,'paper','desk')

# The original solid, collidable bed base remains. Dress it as a fitted storage
# bed rather than inventing a falsely walkable gap under an invisible collider.
def timber(name,p,size,region='bed',seed=0):
    o=box(name,p,size,'wood',.009,region)
    # Select one real plank strip; long UV follows the physical board grain.
    uv=o.data.uv_layers.new(name='Timber grain')
    axis=max(range(3),key=lambda i:size[i]);across=1 if axis!=1 else 2
    strip=[(.194,.260),(.300,.365),(.422,.489),(.534,.590)][seed%4]
    for poly in o.data.polygons:
        for li in poly.loop_indices:
            v=o.data.vertices[o.data.loops[li].vertex_index].co;q=(v.x,v.z,-v.y)
            uv.data[li].uv=(strip[0]+(strip[1]-strip[0])*(q[across]/size[across]+.5),q[axis]/3.4+.14*(seed%3))
    return o
for z in [-3.102,-1.698]:
    for y in [.105,.55]:timber('Bed perimeter rail',(-3.4,y,z),(2.39,.085,.026),seed=int(y*10))
    for x in [-4.53,-3.40,-2.27]:
        timber('Bed mortised upright',(x,.315,z),(.075,.39,.032),seed=int(abs(x)*10))
        for y in [.16,.49]:rod('Inset iron bolt',(x,y,z-.022),(x,y,z+.022),.012,'iron',segments=8)
    # Two inset drawer faces, fitted over the old base without changing its hull.
    for i,x in enumerate([-3.96,-2.84]):
        timber('Storage drawer front',(x,.316,z+(.012 if z>-2 else -.012)),(1.03,.29,.022),seed=i+1)
        front=z+(.032 if z>-2 else -.032)
        for dx in [-.09,.09]:rod('Drawer pull mount',(x+dx,.365,front),(x+dx,.365,front+.018*(1 if z>-2 else -1)),.015,'iron',segments=8)
        rod('Recessed drawer pull',(x-.09,.365,front+.018*(1 if z>-2 else -1)),(x+.09,.365,front+.018*(1 if z>-2 else -1)),.012,'iron',segments=10)
for x in [-4.585,-2.215]:
    for z in [-3.02,-1.78]:timber('Bed corner joinery',(x,.38,z),(.036,.43,.09),seed=3)
for y in [.83,1.03]:timber('Headboard cross rail',(-4.575,y,-2.4),(.045,.095,1.36),seed=3)
for z in [-3.02,-2.4,-1.78]:timber('Headboard peg',(-4.575,.86,z),(.045,.44,.075),seed=1)

# A real small kettle on the existing stove top. It clears the existing 0.15m
# chimney radius and never creates a new light or interactive object.
rod('Kettle rounded vessel',(-3.77,1.32,2.15),(-3.77,1.49,2.15),.108,'iron','stove',20)
rod('Kettle top lip',(-3.77,1.485,2.15),(-3.77,1.505,2.15),.095,'hardware','stove',20)
rod('Kettle lid',(-3.77,1.50,2.15),(-3.77,1.513,2.15),.083,'iron','stove',20)
rod('Kettle knob',(-3.77,1.513,2.15),(-3.77,1.54,2.15),.019,'wood','stove',12)
rod('Kettle spout',(-3.77,1.39,2.225),(-3.77,1.49,2.355),.027,'hardware','stove',12)
handle=[(-3.77+.118*math.cos(a),1.45+.18*math.sin(a),2.15) for a in [math.pi*i/12 for i in range(13)]]
tube('Kettle bail handle',handle,.009,'iron','stove')
# Thin charcoal and ember facets sit in front of the existing fire panel but
# behind the protective bars; the original warm OmniLight supplies illumination.
for x,y,length in [(-3.62,.55,.27),(-3.38,.57,.28),(-3.53,.67,.39)]:
    o=box('Charred split firewood',(x,y,2.414),(length,.06,.008),'iron',.006,'stove')
    o.rotation_euler.y=.11
for x,y in [(-3.70,.47),(-3.47,.48),(-3.30,.49),(-3.56,.60)]:
    mesh('Glowing ember',[(x-.035,y,2.416),(x+.036,y+.006,2.416),(x+.012,y+.024,2.416)],[(0,1,2)],'embers','stove')

# Supplies live only on the existing shelf's open middle/right-upper bays.
# Boots face into the room, resting on y=1.04; no object sits in a walking lane.
for i,x in enumerate([4.16,4.45]):
    z=-2.72+i*.025
    box('Boot lug sole',(x,1.065,z+.08),(.195,.043,.35),'iron',.018,'shelf')
    box('Rounded leather boot toe',(x,1.135,z+.11),(.185,.115,.32),'leather',.045,'shelf')
    box('Boot ankle upper',(x,1.285,z-.015),(.17,.30,.18),'leather',.045,'shelf')
    rod('Boot dark cuff',(x,1.430,z-.015),(x,1.438,z-.015),.069,'iron','shelf',12)
    for y in [1.22,1.28,1.34]:
        rod('Boot crossed lace',(x-.052,y-.015,z+.080),(x+.052,y+.015,z+.080),.003,'linen','shelf',6)
        rod('Boot crossed lace',(x+.052,y-.015,z+.082),(x-.052,y+.015,z+.082),.003,'linen','shelf',6)
    for dz in [-.045,.04,.125,.21]:box('Boot sole tread',(x,1.047,z+dz),(.20,.012,.018),'iron',.002,'shelf')
def lathe(name,p,profile,key,region='shelf',segments=16):
    verts=[(p[0]+r*math.cos(math.tau*j/segments),p[1]+y,p[2]+r*math.sin(math.tau*j/segments)) for r,y in profile for j in range(segments)]
    faces=[]
    for i in range(len(profile)-1):
        for j in range(segments):faces.append((i*segments+j,(i+1)*segments+j,(i+1)*segments+(j+1)%segments,i*segments+(j+1)%segments))
    faces.extend([tuple(range(segments)),tuple((len(profile)-1)*segments+j for j in reversed(range(segments)))])
    return mesh(name,verts,faces,key,region,smooth=True)
for x,height,radius in [(3.46,.48,.068),(3.70,.33,.075)]:
    lathe('Provision bottle',(x,1.04,-2.82),[(radius*.85,0),(radius,.018),(radius,height*.64),(radius*.75,height*.76),(.025,height*.83),(.025,height)],'bottle')
    rod('Bottle stopper',(x,1.04+height,-2.82),(x,1.065+height,-2.82),.027,'wood','shelf',12)
    box('Paper bottle label',(x,1.04+height*.40,-2.82+radius+.001),(radius*1.55,height*.27,.006),'paper',.003,'shelf')
for i in range(5):
    x=4.58+(i%2)*.145;y=1.91+(i//2)*.13
    rod('Split kindling billet',(x,y,-3.05),(x+.015,y,-2.59),.065,'wood','shelf',7)
    rod('Kindling cut end',(x+.015,y,-2.588),(x+.015,y,-2.583),.053,'leather','shelf',7)

# Framed original botanical plate: root supplies the exact 2:3 PNG separately.
# New interior plaster reaches z=-3.8505; frame and picture sit clearly in front.
for x in [1.096,1.804]:timber('Botanical frame stile',(x,2.05,-3.790),(.044,1.035,.047),'picture',3)
for y in [1.554,2.546]:timber('Botanical frame rail',(1.45,y,-3.790),(.75,.044,.047),'picture',2)
box('Botanical acid free mount',(1.45,2.05,-3.816),(.704,.990,.018),'paper',.003,'picture')

# The room revision supplies complete furniture bodies and tailored window
# furnishings. It uses these same metre/coordinate/material helpers.
exec(compile(open(os.path.join(ROOT,'tools','generate_cabin_interior_details.py'),encoding='utf-8').read(),'generate_cabin_interior_details.py','exec'),globals())

# Bake all bevels, retain semantic region bounds for independent acceptance,
# then merge rigid geometry to exactly one surface per material.
for o in list(root.children):
    bpy.context.view_layer.objects.active=o
    for mod in list(o.modifiers):bpy.ops.object.modifier_apply(modifier=mod.name)
    pts=[o.matrix_world@v.co for v in o.data.vertices]
    godot=[(v.x,v.z,-v.y) for v in pts]
    regions.setdefault(o['region'],[]).extend(godot)
for key in palette:
    objs=[o for o in root.children if o.type=='MESH' and o.data.materials[0].name==key]
    if not objs:continue
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:o.select_set(True)
    bpy.context.view_layer.objects.active=objs[0]
    if len(objs)>1:bpy.ops.object.join()
    objs[0].name='Cabin__'+key
target=os.path.join(OUT,'cabin_furnishings.glb')
bpy.ops.export_scene.gltf(filepath=target,export_format='GLB',export_yup=True,export_cameras=False,export_lights=False)
raw=open(target,'rb').read();doc=json.loads(raw[20:20+struct.unpack_from('<I',raw,12)[0]])
tri=sum(sum(len(p.vertices)-2 for p in o.data.polygons) for o in root.children if o.type=='MESH')
bounds={key:{'min':[min(p[i] for p in pts) for i in range(3)],'max':[max(p[i] for p in pts) for i in range(3)]} for key,pts in regions.items()}
manifest={'revision':'0.1.19','original':True,'provenance':'Original authored Blender geometry. Timber reuses project licensed weathered_planks PBR; botanical illustration provenance remains botanical_sources.json. No borrowed game assets.','coordinates':'HearthHouse-local metres; Godot Y up','triangles':tri,'surfaces':sum(len(m['primitives']) for m in doc['meshes']),'materials':len(doc['materials']),'bytes':len(raw),'sha256':hashlib.sha256(raw).hexdigest(),'region_bounds':bounds,'collision_shapes':0,'lights':0,'replaces_visual_only':['old bed body, mattress and pillow','old table and desktop blocks','old shelf and all its boxes','interior _room_window_trim only; exterior glazing and muntins remain'],'integration':{'keep_existing_collision':['bed','table','stove','house walls and floor'],'new_cupboard_collision':{'center':[-0.25,1.12,-3.40],'size':[1.8,2.08,.72]},'clear_front_door_x':[-1.1,1.1],'floor_top_y':.09,'table_top_y':1.02,'curtains':'Four pairs; all outside original window clear centre; no cloth physics or transparency.'},'botanical_plate':{'file':'botanical_plate.png','source':'botanical_sources.json','display_size_m':[.62,.93],'position':[1.45,2.05,-3.803],'notes':'Image unchanged by this generator.'},'notes':'Complete replacement furniture and fixed curtain cloth. Shelf moved to rear centre to remove desk intersection. Original bed/table colliders retain their solid footprints; no deceptive walk-through gaps. No lights, animation or physics added by this asset. Native visual acceptance remains separate.'}
with open(os.path.join(OUT,'manifest.json'),'w',encoding='utf-8') as f:json.dump(manifest,f,indent=2)
cloth_check={'mattress_top_y':.82,'blanket_min_top_clearance_m':blanket_top_clearance,'folded_cuff_min_clearance_m':cuff_clearance,'blanket_top_vertices_checked':sum(1 for x,y,z in verts if -3.025<=z<=-1.775),'folded_cuff_vertices_checked':len(foldverts),'blanket_side_outside_mattress_edge_m':.020,'native_render_tested':False}
with open(os.path.join(OUT,'cloth_clearance.json'),'w',encoding='utf-8') as f:json.dump(cloth_check,f,indent=2)
print('CABIN_INTERIOR_MANIFEST',json.dumps(manifest))
