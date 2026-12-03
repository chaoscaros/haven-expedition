"""MakeHuman core data adapter and continuous skinning builder.
Core mesh, targets, and weighting data: MakeHuman CC0, see source_manifest.json.
The adaptation, compatible rig, and prototype scene are project-owned code.
"""
from pathlib import Path
import bpy, bmesh, json, math, sys
from mathutils import Vector

ROOT=Path(__file__).resolve().parent
sys.path.insert(0,str(ROOT))
from player_build_options import build_options
SRC=ROOT/'player_sources/makehuman/makehuman/data'
OUT=build_options().output_dir
OUT.mkdir(parents=True,exist_ok=True)
bpy.ops.object.select_all(action='SELECT'); bpy.ops.object.delete(use_global=False)
verts=[]; uvs=[]; groups={}; group='default'
for line in (SRC/'3dobjs/base.obj').read_text(encoding='utf-8').splitlines():
    p=line.split()
    if not p: continue
    if p[0]=='v': verts.append(Vector(tuple(map(float,p[1:4]))))
    elif p[0]=='vt': uvs.append(tuple(map(float,p[1:3])))
    elif p[0]=='g': group=p[1]
    elif p[0]=='f': groups.setdefault(group,[]).append([tuple(int(n)-1 for n in s.split('/')[:2]) for s in p[1:]])
for filename,amount in [('asian-male-young.target',.35),('caucasian-male-young.target',.65),('universal-male-young-averagemuscle-averageweight.target',1.0)]:
    for line in (SRC/'targets/macrodetails'/filename).read_text(encoding='utf-8').splitlines():
        p=line.split()
        if not p or p[0].startswith('#'):continue
        verts[int(p[0])] += Vector(tuple(map(float,p[1:4])))*amount
rig=json.loads((SRC/'rigs/default.mhskel').read_text(encoding='utf-8'))
weights=json.loads((SRC/'rigs/default_weights.mhw').read_text(encoding='utf-8'))['weights']
body_ids=set(v[0] for f in groups['body'] for v in f)
min_y=min(verts[i].y for i in body_ids); max_y=max(verts[i].y for i in body_ids)
scale=1.715/(max_y-min_y)
# Source is Y up / +Z front. Blender is Z up / +Y front so glTF exports -Z front.
def conv(v):return Vector((v.x*scale,v.z*scale,(v.y-min_y)*scale))
vv=[conv(v) for v in verts]
for faces in groups.values():
    for face in faces:face.reverse()
def joint(name):
    ids=rig['joints'][name]
    return sum((vv[i] for i in ids),Vector())/len(ids)
def sourcepoint(bone,kind):return joint(rig['bones'][bone][kind])

def mat(name,color,rough=.6):
    m=bpy.data.materials.new(name);m.diffuse_color=(*color,1);m.use_nodes=True
    p=m.node_tree.nodes.get('Principled BSDF');p.inputs['Base Color'].default_value=(*color,1);p.inputs['Roughness'].default_value=rough
    return m
clay=mat('NeutralClay',(.42,.43,.42))
eye=mat('EyeSclera',(.68,.67,.61),.32)
iris=mat('EyeIris',(.055,.07,.06),.4)

bone_defs={}
pelvis=(sourcepoint('upperleg01.L','head')+sourcepoint('upperleg01.R','head'))*.5
bone_defs['Pelvis']=(None,pelvis,pelvis+Vector((0,0,.10)))
bone_defs['Torso']=('Pelvis',Vector((0,pelvis.y,1.0)),sourcepoint('neck01','head'))
bone_defs['Head']=('Torso',sourcepoint('head','head'),sourcepoint('head','tail'))
for side in ('L','R'):
    bone_defs['UpperArm_'+side]=('Torso',sourcepoint('upperarm01.'+side,'head'),sourcepoint('lowerarm01.'+side,'head'))
    bone_defs['Forearm_'+side]=('UpperArm_'+side,sourcepoint('lowerarm01.'+side,'head'),sourcepoint('wrist.'+side,'head'))
    wrist=sourcepoint('wrist.'+side,'head'); fore=sourcepoint('lowerarm01.'+side,'head')
    bone_defs['Hand_'+side]=('Forearm_'+side,wrist,wrist+(wrist-fore).normalized()*.13)
    bone_defs['Thigh_'+side]=('Pelvis',sourcepoint('upperleg01.'+side,'head'),sourcepoint('lowerleg01.'+side,'head'))
    bone_defs['Shin_'+side]=('Thigh_'+side,sourcepoint('lowerleg01.'+side,'head'),sourcepoint('foot.'+side,'head'))
    bone_defs['Foot_'+side]=('Shin_'+side,sourcepoint('foot.'+side,'head'),sourcepoint('foot.'+side,'tail'))
finger_names={1:'Thumb',2:'Index',3:'Middle',4:'Ring',5:'Little'}
for side in ('L','R'):
    for index,part in finger_names.items():
        for segment in (1,2,3):
            original='finger%d-%d.%s'%(index,segment,side)
            parent='Hand_'+side if segment==1 else part+str(segment-1)+'_'+side
            bone_defs[part+str(segment)+'_'+side]=(parent,sourcepoint(original,'head'),sourcepoint(original,'tail'))

armdata=bpy.data.armatures.new('SurvivorSkeleton');arm=bpy.data.objects.new('SurvivorSkeleton',armdata);bpy.context.collection.objects.link(arm)
bpy.context.view_layer.objects.active=arm;arm.select_set(True);bpy.ops.object.mode_set(mode='EDIT')
for name,(parent,head,tail) in bone_defs.items():
    b=armdata.edit_bones.new(name);b.head=head;b.tail=tail
    b.align_roll(Vector((0,-1,0)))
    if parent:b.parent=armdata.edit_bones[parent]
bpy.ops.object.mode_set(mode='OBJECT');arm.select_set(False)

def mapped_bone(name):
    side='L' if name.endswith('.L') else 'R'
    if name.startswith('upperarm'):return 'UpperArm_'+side
    if name.startswith('lowerarm'):return 'Forearm_'+side
    if name.startswith('finger'):
        digits=name.split('.')[0][6:].split('-')
        return finger_names[int(digits[0])]+digits[1]+'_'+side
    if name.startswith(('wrist','metacarpal')):return 'Hand_'+side
    if name.startswith('upperleg'):return 'Thigh_'+side
    if name.startswith('lowerleg'):return 'Shin_'+side
    if name.startswith(('foot','toe')):return 'Foot_'+side
    if name.startswith(('pelvis','root')):return 'Pelvis'
    if name.startswith(('spine','breast','clavicle','shoulder')):return 'Torso'
    return 'Head'
merged={i:{} for i in range(len(vv))}
for name,values in weights.items():
    bn=mapped_bone(name)
    for i,w in values:merged[i][bn]=merged[i].get(bn,0)+w
for i,w in merged.items():
    total=sum(w.values())
    if total:
        for bn in w:w[bn]/=total

def make_mesh(name,faces,material=clay):
    used=sorted(set(p[0] for f in faces for p in f));remap={old:new for new,old in enumerate(used)}
    mesh=bpy.data.meshes.new(name);mesh.from_pydata([vv[i] for i in used],[],[[remap[p[0]] for p in f] for f in faces]);mesh.update()
    ob=bpy.data.objects.new(name,mesh);bpy.context.collection.objects.link(ob);mesh.materials.append(material)
    uv=mesh.uv_layers.new(name='UVMap')
    for poly,face in zip(mesh.polygons,faces):
        poly.use_smooth=True
        for li,p in zip(poly.loop_indices,face):uv.data[li].uv=uvs[p[1]]
    for bn in bone_defs:ob.vertex_groups.new(name=bn)
    for ni,oi in enumerate(used):
        for bn,w in merged[oi].items():
            if w>.0001:ob.vertex_groups[bn].add([ni],w,'REPLACE')
    mod=ob.modifiers.new('ContinuousSkin','ARMATURE');mod.object=arm;mod.use_deform_preserve_volume=False
    ob.parent=arm
    return ob
body=make_mesh('AnatomicalGrayPrototype',groups['body'])

def eye_sphere(name,loc,radius,material):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=24,ring_count=16,radius=radius,location=loc)
    o=bpy.context.object;o.name=name;o.data.materials.append(material)
    for p in o.data.polygons:p.use_smooth=True
    bpy.ops.object.transform_apply(location=True,rotation=True,scale=True)
    o.vertex_groups.new(name='Head').add(list(range(len(o.data.vertices))),1,'REPLACE')
    m=o.modifiers.new('ContinuousSkin','ARMATURE');m.object=arm;o.parent=arm
    return o
for side in ('L','R'):
    center=sourcepoint('eye.'+side,'head');target=sourcepoint('eye.'+side,'tail')
    eye_sphere('Eye_'+side,center,.0115,eye)
    eye_sphere('Iris_'+side,center+(target-center).normalized()*.0105,.0048,iris)

def gd(v):return [round(v.x,6),round(v.z,6),round(-v.y,6)]
manifest={'stage':'offline anatomical/rig prototype, not in-game evidence','source_manifest':'../source_manifest.json','scale':scale,'source_body_vertex_count':len(body_ids),
 'bones':{n:{'parent':p,'head':gd(h),'tail':gd(t),'length':round((t-h).length,6)} for n,(p,h,t) in bone_defs.items()},'top':1.715,
 'rig':{'skeleton_name':'SurvivorSkeleton','mesh_roles':{},'palm_grips':{},'finger_curls':[]}}
for side in ('L','R'):
    b=arm.data.bones['Hand_'+side]
    wrist=sourcepoint('wrist.'+side,'head')
    index=sourcepoint('finger2-1.'+side,'head');little=sourcepoint('finger5-1.'+side,'head');middle=sourcepoint('finger3-1.'+side,'head')
    center=(index+little+wrist*1.5)/3.5
    forward=(middle-wrist).normalized();across=(index-little).normalized()
    normal=forward.cross(across).normalized()*(1 if side=='L' else -1)
    curl_axis=forward.cross(normal).normalized()
    local=b.matrix_local.inverted()
    manifest['rig']['palm_grips'][side]={'bone':'Hand_'+side,'local_position':list(local@center),'local_forward':list(local.to_3x3()@forward),'local_up':list(local.to_3x3()@normal),
        'blender_world_grip':list(center),'note':'Bone local coordinates retained by glTF exporter; model world transforms are Y-up. Pending Godot import contract check.'}
    for index,part in finger_names.items():
        for segment in (1,2,3):
            bn=part+str(segment)+'_'+side;fb=arm.data.bones[bn]
            axis=(fb.matrix_local.to_3x3().inverted()@curl_axis).normalized()
            # Thumb opposes other fingers; its MCP rotates less than finger PIP.
            relaxed=(.10,.13,.08)[segment-1] if index!=1 else (.05,.08,.08)[segment-1]
            grip=(.45,.82,.55)[segment-1] if index!=1 else (.25,.30,.27)[segment-1]
            manifest['rig']['finger_curls'].append({'bone':bn,'local_axis':list(axis),'relaxed_angle':relaxed,'grip_angle':grip})
grip_profile=ROOT/'player_sources/rig_grip_profile.json'
if grip_profile.exists():
    profile=json.loads(grip_profile.read_text(encoding='utf-8'))
    assert set(profile['palm_grips'])=={'L','R'}
    assert len(profile['finger_curls'])==30
    assert all(c['bone'] in bone_defs for c in profile['finger_curls'])
    manifest['rig']['palm_grips']=profile['palm_grips']
    manifest['rig']['finger_curls']=profile['finger_curls']
    manifest['rig']['wheel_grip_tilt_radians']=float(profile.get('wheel_grip_tilt_radians',0.0))
    manifest['rig']['grip_profile']='tools/player_sources/rig_grip_profile.json'
(OUT/'prototype_manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2),encoding='utf-8')
bpy.ops.object.select_all(action='DESELECT');arm.select_set(True)
for o in arm.children:o.select_set(True)
bpy.ops.export_scene.gltf(filepath=str(OUT/'anatomical_prototype.glb'),export_format='GLB',use_selection=True,export_animations=False,export_skins=True,export_yup=True)

# Separate offline studio evidence; never used as game acceptance.
world=bpy.context.scene.world;world.use_nodes=True;world.node_tree.nodes['Background'].inputs[0].default_value=(.18,.18,.18,1);world.node_tree.nodes['Background'].inputs[1].default_value=.65
def area(name,location,power,size):
    d=bpy.data.lights.new(name,'AREA');d.energy=power;d.shape='DISK';d.size=size
    o=bpy.data.objects.new(name,d);bpy.context.collection.objects.link(o);o.location=location;o.rotation_euler=(Vector((0,0,1.1))-o.location).to_track_quat('-Z','Y').to_euler()
area('StudioKey',(-2,-3,4),450,3);area('StudioFill',(3,-1,2),180,3);area('StudioRim',(0,2,3),350,2)
bpy.ops.mesh.primitive_plane_add(size=200,location=(0,0,-.006));bpy.context.object.data.materials.append(mat('StudioFloor',(.18,.18,.18)))
camera_data=bpy.data.cameras.new('PrototypeCamera');camera=bpy.data.objects.new('PrototypeCamera',camera_data);bpy.context.collection.objects.link(camera);bpy.context.scene.camera=camera
scene=bpy.context.scene;scene.render.engine='CYCLES';scene.cycles.samples=32;scene.render.resolution_x=900;scene.render.resolution_y=1100;scene.render.resolution_percentage=100
scene.view_settings.view_transform='AgX'
def render(name,cam,target,ortho):
    if '--skip-render' in sys.argv:return
    camera.location=cam;camera.rotation_euler=(Vector(target)-camera.location).to_track_quat('-Z','Y').to_euler();camera_data.type='ORTHO';camera_data.ortho_scale=ortho
    scene.render.filepath=str(OUT/(name+'.png'));bpy.ops.render.render(write_still=True)
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'anatomical_prototype.blend'))
if '--skip-render' not in sys.argv:
    render('gray-front',(0,4,1.30),(0,0,1.16),1.34)
    render('gray-side',(4,0,1.40),(0,0,1.40),.76)
    render('gray-three-quarter',(2,3,1.5),(0,0,1.47),.65)
print('PROTOTYPE_READY',json.dumps({'bones':len(bone_defs),'body_triangles':sum(len(f)-2 for f in groups['body'])}))
