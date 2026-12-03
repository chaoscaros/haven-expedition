"""Continuous clothed survivor; source data and license are recorded with the exported asset."""
from pathlib import Path
import bpy,bmesh,sys,runpy,math,json
from mathutils import Vector,Matrix
ROOT=Path(__file__).resolve().parent
sys.path.insert(0,str(ROOT))
from player_build_options import build_options,verify_sources
options=build_options()
verify_sources(ROOT.parent/'game/assets/player/source_manifest.json')
asset_dir=options.asset_dir
sys.argv.append('--skip-render')
base=runpy.run_path(str(ROOT/'player_mesh_base.py'))
sys.argv.remove('--skip-render')
globals().update({k:base[k] for k in ('OUT','SRC','vv','groups','merged','bone_defs','arm','make_mesh','mat','render','gd','sourcepoint','joint','camera','scene')})
bpy.data.objects.remove(base['body'],do_unlink=True)
head_mat=mat('SkinGray',(.38,.39,.38),.6)
jacket_mat=mat('JacketGray',(.24,.26,.25),.86)
pants_mat=mat('TrouserGray',(.19,.20,.20),.88)
glove_mat=mat('LeatherGray',(.12,.13,.13),.63)
rubber_mat=mat('BootGray',(.08,.085,.09),.9)

def average_weight(face,names):return sum(sum(merged[p[0]].get(n,0) for n in names) for p in face)/len(face)
def center(face):return sum((vv[p[0]] for p in face),Vector())/len(face)
def seal(obj):
    bm=bmesh.new();bm.from_mesh(obj.data)
    boundary=[e for e in bm.edges if e.is_boundary]
    if boundary:bmesh.ops.holes_fill(bm,edges=boundary,sides=0)
    bmesh.ops.recalc_face_normals(bm,faces=bm.faces);bm.to_mesh(obj.data);bm.free();obj.data.update()
    for p in obj.data.polygons:p.use_smooth=True
    return obj
def subdivide(obj):
    bpy.context.view_layer.objects.active=obj
    mod=obj.modifiers.new('GarmentSurface','SUBSURF');mod.levels=1
    # Evaluate subdivision before deformation to retain the continuous topology.
    bpy.ops.object.modifier_move_up(modifier=mod.name)
    bpy.ops.object.modifier_apply(modifier=mod.name)
def garment_rim(obj,collar=False):
    bm=bmesh.new();bm.from_mesh(obj.data);bm.normal_update()
    if collar:
        # Normalize the actual hem loop rather than leaving the zig-zag cut
        # inherited from selecting whole anatomical quads at a height threshold.
        for v in bm.verts:
            if any(e.is_boundary for e in v.link_edges) and v.co.z<1.0 and abs(v.co.x)<.28:
                v.co.z=.883+.012*(abs(v.co.x)/.25)**2
        cuff=[e for e in bm.edges if e.is_boundary and min(abs(v.co.x) for v in e.verts)>.30 and max(v.co.z for v in e.verts)<1.20]
        old=set(bm.verts);result=bmesh.ops.extrude_edge_only(bm,edges=cuff)
        for v in [x for x in result['geom'] if isinstance(x,bmesh.types.BMVert) and x not in old]:
            side='L' if v.co.x>0 else 'R'
            axis=(bone_defs['Hand_'+side][1]-bone_defs['Forearm_'+side][1]).normalized()
            v.co+=axis*.016+v.normal*.002
        neck=[e for e in bm.edges if e.is_boundary and min(v.co.z for v in e.verts)>1.39 and max(abs(v.co.x) for v in e.verts)<.12]
        old=set(bm.verts)
        result=bmesh.ops.extrude_edge_only(bm,edges=neck)
        for v in [x for x in result['geom'] if isinstance(x,bmesh.types.BMVert) and x not in old]:
            v.co.z=1.493-.018*max(0,min(1,(v.co.y+.03)/.13))
            v.co.x*=1.035
    bm.normal_update()
    # A turned cloth edge, not a cap spanning the entire neckline or wrist.
    boundary=[e for e in bm.edges if e.is_boundary]
    old=set(bm.verts);result=bmesh.ops.extrude_edge_only(bm,edges=boundary)
    for v in [x for x in result['geom'] if isinstance(x,bmesh.types.BMVert) and x not in old]:v.co-=v.normal*.003
    bmesh.ops.recalc_face_normals(bm,faces=bm.faces);bm.to_mesh(obj.data);bm.free();obj.data.update()
    for p in obj.data.polygons:p.use_smooth=True

headfaces=[f for f in groups['body'] if center(f).z>1.425]
head=make_mesh('HeadMesh',headfaces,head_mat)
for i,v in enumerate(head.data.vertices):
    # Remove inherited low-neck facial motion; neck root remains on the torso.
    z=v.co.z
    blend=max(0,min(1,(z-1.44)/.085))
    for vg in head.vertex_groups:vg.remove([i])
    head.vertex_groups['Head'].add([i],blend,'REPLACE')
    head.vertex_groups['Torso'].add([i],1-blend,'REPLACE')

helper=groups['helper-tights']
print('HELPER_WEIGHT_COVERAGE',sum(bool(merged[p[0]]) for f in helper for p in f),sum(len(f) for f in helper))
jacketfaces=[f for f in helper if center(f).z>.865 and center(f).z<1.46 and average_weight(f,['Hand_L','Hand_R'])<.47]
jacket=make_mesh('JacketFull',jacketfaces,jacket_mat)
# The MakeHuman garment envelope already includes clothing clearance. Keep the
# normal offset small and spatially continuous; axis-threshold projection created
# an artificial breastplate edge in the first draft and is deliberately removed.
jacket.data.update()
for v in jacket.data.vertices:
    torso=sum(g.weight for g in v.groups if jacket.vertex_groups[g.group].name in ('Torso','Pelvis'))
    v.co+=v.normal*.006
    # Add cloth ease by scaling the torso cross-section, not by expanding every
    # local concavity (the latter amplifies the helper's under-pectoral fold).
    v.co.x*=1+.075*torso
    v.co.y*=1+.16*torso
garment_rim(jacket,collar=True);subdivide(jacket)
# The first-person cut follows the original garment vertex set, not a moving
# coordinate threshold after adding cloth ease near the upper sleeve.
fp_base_vertex_count=len(jacket.data.vertices)
fp_base_cut={v.index for v in jacket.data.vertices if abs(v.co.x)<.285}
from player_garment_shape import apply_garment_shape
garment_shape_report=apply_garment_shape(arm,jacket)

pantsfaces=[f for f in helper if center(f).z<.98 and center(f).z>.105]
pants=make_mesh('PantsLower',pantsfaces,pants_mat)
pants.data.update()
for v in pants.data.vertices:
    v.co+=v.normal*.008
seal(pants);subdivide(pants)

hand_bones=[n for n in bone_defs if n.startswith(('Hand_','Thumb','Index','Middle','Ring','Little'))]
glovefaces=[f for f in groups['body'] if average_weight(f,hand_bones)>.50]
gloves=make_mesh('Gloves',glovefaces,glove_mat)
for v in gloves.data.vertices:v.co+=v.normal*.003
seal(gloves)

def custom_mesh(name,vertices,faces,material,weights,closed=True):
    me=bpy.data.meshes.new(name);me.from_pydata(vertices,[],faces);me.update();me.materials.append(material)
    ob=bpy.data.objects.new(name,me);bpy.context.collection.objects.link(ob);ob.parent=arm
    for bn in bone_defs:ob.vertex_groups.new(name=bn)
    for i,ww in enumerate(weights):
        for bn,w in ww.items():ob.vertex_groups[bn].add([i],w,'REPLACE')
    mod=ob.modifiers.new('ContinuousSkin','ARMATURE');mod.object=arm
    return seal(ob) if closed else ob
bootverts=[];bootfaces=[];bootweights=[]
for side in ('L','R'):
    ankle=bone_defs['Foot_'+side][1];start=len(bootverts);segments=32
    # Elliptical rounded toe, bevelled outsole, heel cup, tapered ankle shaft.
    levels=[(.000,.059,.132,.060),(.012,.062,.134,.060),(.029,.061,.130,.059),(.034,.055,.125,.060),
            (.060,.055,.117,.060),(.092,.053,.096,.045),(.125,.050,.063,.014),(.180,.047,.049,.002),(.190,.047,.048,.002)]
    for z,width,depth,cy in levels:
        for i in range(segments):
            a=2*math.pi*i/segments
            x=ankle.x+width*math.cos(a);y=ankle.y+cy+depth*math.sin(a)
            bootverts.append((x,y,z));bootweights.append({'Foot_'+side:1})
    for j in range(len(levels)-1):
        for i in range(segments):
            k=start+j*segments+i;q=start+j*segments+(i+1)%segments
            bootfaces.append((k,q,q+segments,k+segments))
boots=custom_mesh('Boots',bootverts,bootfaces,rubber_mat,bootweights)
subdivide(boots)

# Simple garment construction, built on the deformed jacket surface so it does
# not read as floating plates. These details share the jacket skin and material.
from mathutils.bvhtree import BVHTree
from mathutils.geometry import barycentric_transform
jacket.data.calc_loop_triangles()
surface_triangles=[tuple(t.vertices) for t in jacket.data.loop_triangles]
surface_points=[v.co.copy() for v in jacket.data.vertices]
tree=BVHTree.FromPolygons(surface_points,surface_triangles,all_triangles=True)
def front_y(x,z):
    hit=tree.ray_cast(Vector((x,1,z)),Vector((0,-1,0)))
    return hit[0].y if hit[0] else .11
def torso_weights(z):
    t=max(0,min(1,(z-.92)/.17));return {'Torso':t,'Pelvis':1-t}
def garment_surface_weights(x,z):
    location,normal,triangle_index,distance=tree.ray_cast(Vector((x,1,z)),Vector((0,-1,0)))
    if location is None:return torso_weights(z)
    indices=surface_triangles[triangle_index]
    bary=barycentric_transform(location,*(surface_points[i] for i in indices),Vector((1,0,0)),Vector((0,1,0)),Vector((0,0,1)))
    result={};total=sum(max(0,component) for component in bary)
    for vi,component in zip(indices,bary):
        for weight in jacket.data.vertices[vi].groups:
            bone=jacket.vertex_groups[weight.group].name
            result[bone]=result.get(bone,0)+weight.weight*max(0,component)/total
    return result
def strip(name,points,width,depth):
    verts=[];faces=[];weights=[]
    for x,z in points:
        for dx,dy in [(-width,-depth),(width,-depth),(width,depth),(-width,depth)]:
            verts.append((x+dx,front_y(x+dx,z)+.003+dy,z));weights.append(garment_surface_weights(x+dx,z))
    for row in range(len(points)-1):
        for j in range(4):faces.append((row*4+j,row*4+(j+1)%4,(row+1)*4+(j+1)%4,(row+1)*4+j))
    ob=custom_mesh(name,verts,faces,jacket_mat,weights);return ob
placket=strip('JacketPlacket',[(0,.90+i*.038) for i in range(15)],.009,.002)
pockets=[]
for sign in (-1,1):
    pockets.append(strip('JacketPocket'+str(sign),[(sign*(.093+i*.009),1.10-i*.012) for i in range(8)],.005,.003))

# A folded collar surrounding, but not hiding, the natural neck/jaw silhouette.
cverts=[];cfaces=[];cweights=[];segments=36
for row in range(4):
    for j in range(segments):
        a=2*math.pi*j/segments
        # Omit a small front gap for the zipper opening.
        outward=(0,.009,.017,.022)[row]
        x=(.070+outward)*math.cos(a);y=.008+(.057+outward)*math.sin(a)
        z=(1.477,1.495,1.475,1.450)[row]-.014*max(0,math.sin(a))
        cverts.append((x,y,z));cweights.append({'Torso':1})
for row in range(3):
    for j in range(segments):
        a=2*math.pi*(j+.5)/segments
        if math.sin(a)>.93:continue
        cfaces.append((row*segments+j,row*segments+(j+1)%segments,(row+1)*segments+(j+1)%segments,(row+1)*segments+j))
collar=custom_mesh('JacketCollar',cverts,cfaces,jacket_mat,cweights,closed=False)
garment_rim(collar)
subdivide(collar)

# A knit cap follows the anatomical scalp, with a modest folded brim. No hair
# cards or facial silhouette masking are needed for this gray-model stage.
capfaces=[f for f in groups['body'] if center(f).z>1.642]
cap=make_mesh('KnitCap',capfaces,jacket_mat)
for v in cap.data.vertices:
    v.co+=v.normal*.007
    if v.co.z>1.69:v.co.z+=.011*max(0,min(1,(v.co.z-1.69)/.025))
for v in cap.data.vertices:
    for vg in cap.vertex_groups:vg.remove([v.index])
    cap.vertex_groups['Head'].add([v.index],1,'REPLACE')
bm=bmesh.new();bm.from_mesh(cap.data)
boundary=[v for v in bm.verts if any(e.is_boundary for e in v.link_edges)]
for _ in range(3):
    new={v:sum((e.other_vert(v).co for e in v.link_edges if e.is_boundary),Vector())/max(1,sum(e.is_boundary for e in v.link_edges)) for v in boundary}
    for v,p in new.items():v.co.x=(v.co.x+p.x)*.5;v.co.y=(v.co.y+p.y)*.5;v.co.z=1.645
bm.to_mesh(cap.data);bm.free()
garment_rim(cap)
subdivide(cap)

# Combine clothing details into the full jacket without breaking the mesh skin.
bpy.ops.object.select_all(action='DESELECT')
for o in [jacket,placket,collar]+pockets:o.select_set(True)
bpy.context.view_layer.objects.active=jacket;bpy.ops.object.join()

# The first-person sleeve copy shares skinning, and is closed before export.
fp=jacket.copy();fp.data=jacket.data.copy();fp.name='FPArms';bpy.context.collection.objects.link(fp)
bm=bmesh.new();bm.from_mesh(fp.data)
remove=[v for v in bm.verts if (v.index in fp_base_cut if v.index<fp_base_vertex_count else abs(v.co.x)<.285)]
bmesh.ops.delete(bm,geom=remove,context='VERTS');bm.to_mesh(fp.data);bm.free();seal(fp)
fp.hide_render=True

def save_manifest():
    m=json.loads((OUT/'prototype_manifest.json').read_text(encoding='utf-8'))
    m['rig']['mesh_roles']={o.name:role for o,role in [(head,'head'),(cap,'head'),(jacket,'jacket_full'),(fp,'fp_arms'),(pants,'legs'),(gloves,'gloves'),(boots,'boots')]}
    for o in arm.children:
        if o.name.startswith(('Eye_','Iris_')):m['rig']['mesh_roles'][o.name]='head'
    m['meshes']={o.name:{'vertices':len(o.data.vertices),'triangles':sum(len(p.vertices)-2 for p in o.data.polygons)} for o in arm.children if o.type=='MESH'}
    m['triangles']=sum(x['triangles'] for x in m['meshes'].values())
    m['garment_shape']=garment_shape_report
    (OUT/'clothed_manifest.json').write_text(json.dumps(m,ensure_ascii=False,indent=2),encoding='utf-8')
save_manifest()
bpy.ops.object.select_all(action='DESELECT');arm.select_set(True)
for o in arm.children:o.select_set(True)
bpy.ops.export_scene.gltf(filepath=str(asset_dir/'survivor.glb'),export_format='GLB',use_selection=True,export_animations=False,export_skins=True,export_yup=True)
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'clothed_prototype.blend'))
render('clothed-rest',(2,4,1.4),(0,0,.89),1.95)

def set_world_direction(bone_name,direction):
    pb=arm.pose.bones[bone_name]
    rest=arm.data.bones[bone_name]
    rot=(rest.tail_local-rest.head_local).normalized().rotation_difference(Vector(direction).normalized()).to_matrix().to_4x4()
    target=rot@rest.matrix_local
    if pb.parent:
        # Pose local basis accounts for parent's already solved rotation.
        basis=rest.matrix_local.inverted()@pb.parent.bone.matrix_local@pb.parent.matrix.inverted()@target
    else:basis=rest.matrix_local.inverted()@target
    pb.rotation_mode='QUATERNION';pb.rotation_quaternion=basis.to_quaternion();bpy.context.view_layer.update()
for side,sign in [('L',1),('R',-1)]:
    set_world_direction('UpperArm_'+side,(sign*.04,.11,-.25))
    set_world_direction('Forearm_'+side,(-sign*.04,.23,.06))
    set_world_direction('Hand_'+side,(0,.08,-.05))
    set_world_direction('Thigh_'+side,(sign*.03,.38,-.12))
    set_world_direction('Shin_'+side,(0,.02,-.41))
    set_world_direction('Foot_'+side,(0,.15,-.02))
from mathutils import Quaternion
finger_manifest=json.loads((OUT/'clothed_manifest.json').read_text(encoding='utf-8'))
for curl in finger_manifest['rig']['finger_curls']:
    pb=arm.pose.bones[curl['bone']];pb.rotation_mode='QUATERNION';pb.rotation_quaternion=Quaternion(Vector(curl['local_axis']),curl['grip_angle'])
render('clothed-sitting',(2,4,1.3),(0,.1,.98),1.70)
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'clothed_sitting_prototype.blend'))
print('CLOTHED_PROTOTYPE_READY')

# Publish only the asset and its reproducibility contract. Offline studio images
# remain in evidence and cannot substitute for the in-engine review.
import hashlib
published=json.loads((OUT/'clothed_manifest.json').read_text(encoding='utf-8'))
published['stage']='0.1.23 garment-volume candidate; material/native acceptance pending'
published['asset']='res://assets/player/survivor.glb' if options.publish else (asset_dir/'survivor.glb').as_posix()
published['coordinate_system']='metres, Y-up, forward -Z; bone-local rest axes read from Skeleton3D'
published['generator']='tools/generate_player.py + tools/player_mesh_base.py'
published['source_manifest']='source_manifest.json'
data=(asset_dir/'survivor.glb').read_bytes()
published['bytes']=len(data);published['sha256']=hashlib.sha256(data).hexdigest()
published['rig']['main_bones']=[n for n in bone_defs if not n.startswith(('Thumb','Index','Middle','Ring','Little'))]
published['rig']['bone_count']=len(bone_defs)
published['rig']['finger_bone_count']=30
published['rig']['armature_node']='SurvivorSkeleton'
published['rig']['skeleton_name']='Skeleton3D'
def bounds_of(objects,side=0):
    points=[Vector(gd(v.co)) for ob in objects for v in ob.data.vertices if side==0 or v.co.x*side>0]
    return {'min':[min(v[i] for v in points) for i in range(3)],'max':[max(v[i] for v in points) for i in range(3)]}
published['rig']['head_bounds']=bounds_of([ob for ob in arm.children if ob.type=='MESH' and published['rig']['mesh_roles'].get(ob.name)=='head'])
published['rig']['foot_bounds']={side:bounds_of([boots],sign) for side,sign in [('L',1),('R',-1)]}
published['materials_stage']='Neutral rough StandardMaterial3D; final cloth/skin/knit textures pending phase C'
published['source']='MakeHuman CC0 anatomical mesh/targets/weights; project-authored garment shaping, shoes, cap, compatible skeleton and adaptation'
(asset_dir/'manifest.json').write_text(json.dumps(published,ensure_ascii=False,indent=2),encoding='utf-8')
print('PLAYER_ASSET_EXPORTED',json.dumps({'triangles':published['triangles'],'bones':len(bone_defs),'bytes':len(data),'sha256':published['sha256']}))
