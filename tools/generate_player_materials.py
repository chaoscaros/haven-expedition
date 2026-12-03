"""Rebuild the clothed PBR survivor from checked-in CC0 source data.
Default output is isolated; --publish is the only production write option.
Skin albedo: former official MakeHuman skin, CC0; see player_sources/skin/source_manifest.json.
Canvas/knit/leather/iris textures below are original analytical material data.
"""
from pathlib import Path
import bpy,math,json,hashlib,random,sys,runpy
import numpy as np
from mathutils import Vector
ROOT=Path(__file__).resolve().parent
PROJECT=ROOT.parent
sys.path.insert(0,str(ROOT))
from player_build_options import build_options,verify_sources
options=build_options('evidence/player-v0123-garment-candidate')
OUT=options.output_dir
asset_dir=options.asset_dir
skin_manifest=verify_sources(ROOT/'player_sources/skin/source_manifest.json')
# Generate the base during this invocation. No previous evidence output is an input.
original_argv=sys.argv[:]
try:
    sys.argv=[sys.argv[0],'--','--output-dir',str(OUT/'base'),'--skip-render']
    runpy.run_path(str(ROOT/'generate_player.py'))
finally:
    sys.argv=original_argv
bpy.ops.wm.open_mainfile(filepath=str(OUT/'base/clothed_prototype.blend'))
arm=bpy.data.objects['SurvivorSkeleton']
from player_cloth_folds import apply_directional_folds
from player_head_atlas import export_head_atlas
from player_garment_details import apply_garment_details
fold_report=apply_directional_folds(arm)
print('DRAFT_STAGE folds',flush=True)

def image_from_array(name,rgb,noncolor=False):
    if rgb.shape[-1]==3:rgb=np.concatenate((rgb,np.ones((*rgb.shape[:2],1),dtype=np.float32)),axis=2)
    im=bpy.data.images.new(name,width=rgb.shape[1],height=rgb.shape[0],alpha=True)
    if noncolor:im.colorspace_settings.name='Non-Color'
    im.pixels.foreach_set(np.asarray(rgb,dtype=np.float32).ravel())
    im.filepath_raw=str(OUT/(name+'.png'));im.file_format='PNG';im.save()
    return im
def material(name,color,rough):
    m=bpy.data.materials.new(name);m.use_nodes=True;m.diffuse_color=(*color,1)
    p=m.node_tree.nodes.get('Principled BSDF');p.inputs['Base Color'].default_value=(*color,1)
    p.inputs['Roughness'].default_value=rough;p.inputs['Specular IOR Level'].default_value=.28
    return m
def texture(m,im,input_name):
    p=m.node_tree.nodes.get('Principled BSDF');n=m.node_tree.nodes.new('ShaderNodeTexImage');n.image=im
    m.node_tree.links.new(n.outputs['Color'],p.inputs[input_name]);return n
def normal_texture(m,im,strength=.35):
    p=m.node_tree.nodes.get('Principled BSDF');n=m.node_tree.nodes.new('ShaderNodeTexImage');n.image=im
    normal=m.node_tree.nodes.new('ShaderNodeNormalMap');normal.inputs['Strength'].default_value=strength
    m.node_tree.links.new(n.outputs['Color'],normal.inputs['Color']);m.node_tree.links.new(normal.outputs['Normal'],p.inputs['Normal'])
def assign(ob,m,uv_scale=1):
    ob.data.materials.clear();ob.data.materials.append(m)
    for p in ob.data.polygons:p.material_index=0
    if uv_scale!=1 and ob.data.uv_layers.active:
        for uv in ob.data.uv_layers.active.data:uv.uv*=uv_scale

size=512;y,x=np.mgrid[0:size,0:size]/size
phase_x=x*16*2*np.pi;phase_y=y*16*2*np.pi
weave=np.cos(phase_x)*np.cos(phase_y)
canvas_rgb=np.zeros((size,size,3),dtype=np.float32)+np.array([.27,.29,.255])
canvas_rgb+=weave[:,:,None]*.0015
canvas_albedo=image_from_array('canvas_albedo',canvas_rgb)
def normal_from_height(name,height,amount):
    dx=(np.roll(height,-1,axis=1)-np.roll(height,1,axis=1))*amount
    dy=(np.roll(height,-1,axis=0)-np.roll(height,1,axis=0))*amount
    n=np.stack((-dx,-dy,np.ones_like(dx)),axis=2);n/=np.linalg.norm(n,axis=2)[:,:,None]
    return image_from_array(name,n*.5+.5,True)
canvas_normal=normal_from_height('canvas_normal',weave,.18)
canvas=material('SurvivorCanvas',(.27,.29,.255),.94);texture(canvas,canvas_albedo,'Base Color');normal_texture(canvas,canvas_normal,.12)
pants=material('SurvivorTrouser',(.105,.13,.12),.95);normal_texture(pants,canvas_normal,.20)

course=(y*16)%1;column=(x*32+np.abs(course-.5)*.72)%1
knit_height=np.exp(-((column-.5)/.16)**2)*(.82+.18*np.cos(course*2*np.pi))
knit_rgb=np.zeros((size,size,3),dtype=np.float32)+np.array([.135,.16,.15])
knit_rgb+=(knit_height[:,:,None]-.4)*.004
knit=material('SurvivorKnit',(.135,.16,.15),.96)
texture(knit,image_from_array('knit_albedo',knit_rgb),'Base Color')
normal_texture(knit,normal_from_height('knit_normal',knit_height,.50),.18)

leather=material('SurvivorLeather',(.12,.085,.055),.64)
grain=np.sin(x*2*np.pi*77+.35*np.sin(y*2*np.pi*29))*np.sin(y*2*np.pi*81)
normal_texture(leather,normal_from_height('leather_normal',grain,.06),.16)
rubber=material('SurvivorRubber',(.035,.039,.04),.93)

skin=material('SurvivorSkin',(.6,.4,.3),.59)
skin_source=bpy.data.images.load(str(ROOT/'player_sources/skin/young_lightskinned_male_genitals_diffuse.png'));skin_texture=texture(skin,skin_source,'Base Color')

sclera=material('SurvivorSclera',(.61,.59,.54),.31)
iris=material('SurvivorIris',(.06,.042,.025),.40)
iy,ix=np.mgrid[0:256,0:256]/255;radius=np.sqrt((ix-.5)**2+(iy-.5)**2)*2;theta=np.arctan2(iy-.5,ix-.5)
iris_rgb=np.zeros((256,256,3),dtype=np.float32)+np.array([.16,.11,.065])
iris_rgb+=(np.sin(theta*47+radius*12)*.012)[:,:,None]
iris_rgb[radius<.29]=[.008,.006,.005];iris_rgb[radius>.87]*=.45
texture(iris,image_from_array('iris_albedo',iris_rgb),'Base Color')

# Small anatomical details for the material sample. These are staging-only
# geometry additions and must be reviewed/import-tested before production use.
import bmesh
from mathutils.bvhtree import BVHTree
def head_detail(name,vertices,faces,uvs=None):
    me=bpy.data.meshes.new(name);me.from_pydata(vertices,[],faces);me.update()
    ob=bpy.data.objects.new(name,me);bpy.context.collection.objects.link(ob);ob.parent=arm
    ob.vertex_groups.new(name='Head').add(list(range(len(vertices))),1,'REPLACE')
    mod=ob.modifiers.new('ContinuousSkin','ARMATURE');mod.object=arm
    uv=me.uv_layers.new(name='UVMap')
    for p in me.polygons:
        p.use_smooth=True
        for li in p.loop_indices:uv.data[li].uv=uvs[me.loops[li].vertex_index] if uvs else (.5,.5)
    bm=bmesh.new();bm.from_mesh(me);bmesh.ops.recalc_face_normals(bm,faces=bm.faces);bm.to_mesh(me);bm.free()
    return ob
head=bpy.data.objects['HeadMesh'];bm=bmesh.new();bm.from_mesh(head.data);face_bvh=BVHTree.FromBMesh(bm)
verts=[];faces=[];hair_random=random.Random(2212)
for side,sign in [('L',1),('R',-1)]:
    eye=bpy.data.objects['Eye_'+side];center=sum((v.co for v in eye.data.vertices),Vector())/len(eye.data.vertices)
    for hair in range(112):
        t=(hair+hair_random.uniform(-.35,.35))/111;t=max(0,min(1,t))
        x=sign*(.016+.043*t);z=center.z+.014+.005*math.sin(t*math.pi)-.009*t+hair_random.uniform(-.0014,.0014)
        length=hair_random.uniform(.0020,.0038)*(1-.35*abs(t-.5)*2)
        drift=hair_random.uniform(.0008,.0023)
        start=len(verts)
        for row in range(4):
            q=row/3
            hx=x+sign*drift*q;hz=z+length*q
            for edge in (-1,1):
                xx=hx+edge*.00023*(1-q*.85)
                hit=face_bvh.ray_cast(Vector((xx,1,hz)),Vector((0,-1,0)))
                yy=hit[0].y+.0005 if hit[0] else center.y+.009
                verts.append((xx,yy,hz))
        for row in range(3):faces.append((start+row*2,start+(row+1)*2,start+(row+1)*2+1,start+row*2+1))
brows=head_detail('Eyebrows',verts,faces);bm.free()
cap=bpy.data.objects['KnitCap'];bm=bmesh.new();bm.from_mesh(cap.data);cap_bvh=BVHTree.FromBMesh(bm)
cx=(min(v.co.x for v in cap.data.vertices)+max(v.co.x for v in cap.data.vertices))*.5
cy=(min(v.co.y for v in cap.data.vertices)+max(v.co.y for v in cap.data.vertices))*.5
verts=[];faces=[];uvs=[];segments=64
for row,(z,offset) in enumerate([(1.647,.0025),(1.651,.004),(1.669,.004),(1.673,.0015)]):
    for i in range(segments):
        a=2*math.pi*i/segments;direction=Vector((math.cos(a),math.sin(a),0));origin=Vector((cx,cy,z))+direction*.3
        hit=cap_bvh.ray_cast(origin,-direction)
        point=hit[0]+direction*offset if hit[0] else Vector((cx+.085*math.cos(a),cy+.095*math.sin(a),z))
        verts.append(point);uvs.append((i/segments*4,row/3*.65))
for row in range(3):
    for i in range(segments):faces.append((row*segments+i,row*segments+(i+1)%segments,(row+1)*segments+(i+1)%segments,(row+1)*segments+i))
band=head_detail('KnitBand',verts,faces,uvs);bm.free()

for ob in arm.children:
    if ob.type!='MESH':continue
    if ob.name=='HeadMesh':assign(ob,skin)
    elif ob.name in ('JacketFull','FPArms'):assign(ob,canvas,8)
    elif ob.name=='PantsLower':assign(ob,pants,8)
    elif ob.name=='KnitCap':assign(ob,knit,5)
    elif ob.name=='KnitBand':assign(ob,knit)
    elif ob.name=='Eyebrows':assign(ob,leather)
    elif ob.name=='Gloves':assign(ob,leather,8)
    elif ob.name=='Boots':
        assign(ob,rubber);ob.data.materials.append(leather)
        for polygon in ob.data.polygons:
            polygon.material_index=1 if sum(ob.data.vertices[i].co.z for i in polygon.vertices)/len(polygon.vertices)>.035 else 0
    elif ob.name.startswith('Eye_'):assign(ob,sclera)
    elif ob.name.startswith('Iris_'):
        assign(ob,iris);center=sum((v.co for v in ob.data.vertices),Vector())/len(ob.data.vertices)
        for p in ob.data.polygons:
            for li in p.loop_indices:
                v=ob.data.vertices[ob.data.loops[li].vertex_index].co-center
                ob.data.uv_layers.active.data[li].uv=(v.x/.0096+.5,v.z/.0096+.5)

garment_detail_report=apply_garment_details(arm,{'canvas':canvas,'pants':pants,'knit':knit,'leather':leather,'rubber':rubber})

# Repack and bake only the head/neck UV islands. The runtime image contains no
# unused body regions. Source pixels remain unchanged in the licensed inputs.
print('DRAFT_STAGE before_atlas_uv',flush=True)
head=bpy.data.objects['HeadMesh'];source_uv_name=str(head.data.uv_layers.active.name)
source_uv_coordinates=[tuple(x.uv) for x in head.data.uv_layers[source_uv_name].data]
head.data.uv_layers.new(name='HeadAtlasUV',do_init=True)
head.data.uv_layers.active_index=len(head.data.uv_layers)-1;head.data.uv_layers['HeadAtlasUV'].active_render=True
uv_node=skin.node_tree.nodes.new('ShaderNodeUVMap');uv_node.uv_map=source_uv_name
skin.node_tree.links.new(uv_node.outputs['UV'],skin_texture.inputs['Vector'])
bpy.ops.object.select_all(action='DESELECT');head.select_set(True);bpy.context.view_layer.objects.active=head
bpy.ops.object.mode_set(mode='EDIT');bpy.ops.mesh.select_all(action='SELECT');bpy.ops.uv.select_all(action='SELECT')
bpy.ops.uv.pack_islands(rotate=False,margin=.012)
bpy.ops.object.mode_set(mode='OBJECT')
print('DRAFT_STAGE packed_uv',flush=True)
target_uv_coordinates=[tuple(x.uv) for x in head.data.uv_layers['HeadAtlasUV'].data]
head_atlas,atlas_report=export_head_atlas(head.data,source_uv_coordinates,target_uv_coordinates,skin_source,OUT)
print('DRAFT_STAGE exported_atlas',flush=True)
for source,coordinate in zip(head.data.uv_layers[source_uv_name].data,target_uv_coordinates):source.uv=coordinate
head.data.uv_layers.remove(head.data.uv_layers['HeadAtlasUV']);head.data.uv_layers.active_index=0;head.data.uv_layers[source_uv_name].active_render=True
skin_texture.image=head_atlas

for name,position,power in [('StudioKey',(-2,3,3.5),350),('StudioFill',(3,1,2),90),('StudioRim',(0,-2,3),180)]:
    light=bpy.data.objects[name];light.location=position;light.data.energy=power
    light.rotation_euler=(Vector((0,0,1.2))-light.location).to_track_quat('-Z','Y').to_euler()
scene=bpy.context.scene;scene.cycles.samples=40
cam=scene.camera;cam.data.type='ORTHO'
def render(name,pos,target,scale):
    if options.skip_render:return
    cam.location=pos;cam.rotation_euler=(Vector(target)-cam.location).to_track_quat('-Z','Y').to_euler();cam.data.ortho_scale=scale
    scene.render.filepath=str(OUT/(name+'.png'));bpy.ops.render.render(write_still=True)
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'materials_staging.blend'))
render('material-full-body',(2,4,1.4),(0,0,.89),1.95)
render('material-face-three-quarter',(2,3,1.56),(0,0,1.54),.49)
render('material-face-side',(4,0,1.55),(0,0,1.53),.52)
render('material-elbow-detail',(2,3,1.30),(.30,.08,1.18),.48)
render('material-knee-back-detail',(2,-4,.62),(.12,0,.50),.56)
bpy.ops.object.select_all(action='DESELECT');arm.select_set(True)
for ob in arm.children:ob.select_set(True)
bpy.ops.export_scene.gltf(filepath=str(asset_dir/'survivor.glb'),export_format='GLB',use_selection=True,export_animations=False,export_skins=True,export_yup=True)

# Metadata stays tied to the freshly generated skeleton/weights, including the
# checked-in grip profile. Materials never import an older runtime rig manifest.
manifest=json.loads((OUT/'base/manifest.json').read_text(encoding='utf-8'))
manifest['stage']='0.1.23 garment-volume material candidate; native visual acceptance pending'
manifest['asset']='res://assets/player/survivor.glb' if options.publish else (asset_dir/'survivor.glb').as_posix()
manifest['generator']='tools/generate_player_materials.py (rebuilds tools/generate_player.py and checked-in source data)'
manifest['materials_stage']='8 PBR materials; 2K head-only licensed color atlas, original canvas/knit/leather/iris, no baked illumination'
manifest['material_provenance']='material_provenance.json'
manifest['rig']['mesh_roles'].update({'Eyebrows':'head','KnitBand':'head'})
manifest['meshes']={o.name:{'vertices':len(o.data.vertices),'triangles':sum(len(p.vertices)-2 for p in o.data.polygons)} for o in arm.children if o.type=='MESH'}
manifest['triangles']=sum(entry['triangles'] for entry in manifest['meshes'].values())
points=[Vector((v.co.x,v.co.z,-v.co.y)) for o in arm.children if o.type=='MESH' and manifest['rig']['mesh_roles'].get(o.name)=='head' for v in o.data.vertices]
manifest['rig']['head_bounds']={'min':[min(p[i] for p in points) for i in range(3)],'max':[max(p[i] for p in points) for i in range(3)]}
asset_bytes=(asset_dir/'survivor.glb').read_bytes()
manifest['bytes']=len(asset_bytes);manifest['sha256']=hashlib.sha256(asset_bytes).hexdigest()
manifest['material_contract']={'unique_materials':8,'head_albedo_size':[2048,2048],'max_texture_size':2048,'max_cloth_displacement_m':.017,'garment_shape_limit_m':.012,'detail_fold_limit_m':.005,'no_emission':True}
(asset_dir/'manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2),encoding='utf-8')
def point_direction(bone_name,direction):
    pb=arm.pose.bones[bone_name];rest=arm.data.bones[bone_name]
    rotation=(rest.tail_local-rest.head_local).normalized().rotation_difference(Vector(direction).normalized()).to_matrix().to_4x4()
    target=rotation@rest.matrix_local
    basis=rest.matrix_local.inverted()@pb.parent.bone.matrix_local@pb.parent.matrix.inverted()@target if pb.parent else rest.matrix_local.inverted()@target
    pb.rotation_mode='QUATERNION';pb.rotation_quaternion=basis.to_quaternion();bpy.context.view_layer.update()
for side,sign in [('L',1),('R',-1)]:
    point_direction('UpperArm_'+side,(sign*.04,.11,-.25));point_direction('Forearm_'+side,(-sign*.04,.23,.06))
    point_direction('Hand_'+side,(0,.08,-.05));point_direction('Thigh_'+side,(sign*.03,.38,-.12))
    point_direction('Shin_'+side,(0,.02,-.41));point_direction('Foot_'+side,(0,.15,-.02))
render('cloth-sitting-elbow',(2,3,1.35),(0,.12,1.16),1.06)
render('cloth-sitting-knee-back',(2,-3,.70),(.1,.12,.66),1.10)
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'materials_sitting_staging.blend'))
sources=skin_manifest
sources['original_materials']=['Analytical canvas weave','Analytical knit stitches','Subtle leather grain','Procedural iris']
sources['staging_geometry_additions']=['Eyebrows: 224 short tapered hair ribbons of varied length and spacing following the real face surface','KnitBand: folded 26 mm brim following the anatomical cap surface']
sources['directional_cloth_folds']=fold_report
sources['garment_shape']=manifest['garment_shape']
sources['garment_construction']=garment_detail_report
sources['runtime_skin_image']='head_atlas.png'
sources['skin_processing']='Repacked existing head/neck UV islands; UV triangle pixel transfer from licensed source to 2048x2048 runtime atlas. No light, shadow, AO, or normal shading baked. Full source texture retained only as making input.'
sources['head_atlas_report']=atlas_report
sources['limits']='Offline staging only; no in-game weather/lighting/performance acceptance. No directional fake shading or skin normal from questionable source.'
(asset_dir/'material_provenance.json').write_text(json.dumps(sources,ensure_ascii=False,indent=2),encoding='utf-8')
if asset_dir!=(PROJECT/'game/assets/player'):
    import shutil
    shutil.copyfile(PROJECT/'game/assets/player/source_manifest.json',asset_dir/'source_manifest.json')
print('MATERIAL_CANDIDATE_READY',json.dumps({'asset':str(asset_dir/'survivor.glb'),'triangles':manifest['triangles'],'sha256':manifest['sha256']}))
