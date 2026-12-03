"""Build an isolated, bounded forest candidate from the licensed source.

Run with Blender and -- --output <candidate directory>. No render is performed.
The default writes evidence, never production. Root reviews/promotes separately.
"""
import bpy, math, json, hashlib, pathlib, collections, argparse, sys
from mathutils import Vector
ROOT=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools'))
from forest_sampling import reduce_spray, select_branch_chains, attach_branch_support, branch_adjacency, baseline_selection, surface_area
parser=argparse.ArgumentParser()
parser.add_argument('--output',default=str(ROOT/'evidence/forest-v0125-candidate-r2'))
args=parser.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
OUT=pathlib.Path(args.output).resolve()
if OUT==ROOT/'game' or ROOT/'game' in OUT.parents:
    raise RuntimeError('Forest candidates must not overwrite any live game assets.')
if (OUT/'fir_forest.glb').exists() or (OUT/'forest_sources.json').exists():
    raise RuntimeError('Candidate evidence already exists. Choose a new output directory.')
SOURCE=ROOT/'evidence/fir-source-cache-0.1.18/fir_tree_01_1k.blend'
if pathlib.Path(bpy.data.filepath).resolve()!=SOURCE.resolve():
    raise RuntimeError('Open the exact licensed fir_tree_01_1k.blend before generation.')
OUT.mkdir(parents=True,exist_ok=True)
TARGET_HEIGHTS=(11.4,13.3,9.8)
LEAF_BUDGET=(5400,1600,400)
BASELINE_SCALE=(1.45,2.0,3.0)
LEAF_SCALE=(1.45,1.82,2.50)
made=[]; measurements=[]
materials=[]
for name in ('HavenFirBark','HavenFirNeedles'):
    mat=bpy.data.materials.new(name);mat.diffuse_color=(.25,.32,.26,1)
    materials.append(mat)

def connected(mesh):
    parent=list(range(len(mesh.vertices)))
    def find(i):
        while parent[i]!=i:parent[i]=parent[parent[i]];i=parent[i]
        return i
    for edge in mesh.edges:
        a,b=(find(v) for v in edge.vertices)
        if a!=b:parent[b]=a
    result={}
    for p in mesh.polygons:result.setdefault(find(p.vertices[0]),[]).append(p.index)
    return list(result.values())

class Builder:
    def __init__(self):self.v=[];self.faces=[];self.uv=[];self.colors=[];self.mat=[];self.norm=[]
    def face(self,coords,uvs,colors,material=1,normals=None):
        start=len(self.v);self.v.extend(coords);self.faces.append(tuple(range(start,start+len(coords))))
        self.uv.extend(uvs);self.colors.extend(colors);self.mat.append(material)
        self.norm.extend(normals if normals else [None]*len(coords))
    def tube(self,a,b,r0,r1,sides,lod):
        axis=(b-a).normalized();u=axis.cross(Vector((0,1,0))).normalized()
        if u.length<.1:u=axis.cross(Vector((1,0,0))).normalized()
        v=axis.cross(u).normalized()
        for i in range(sides):
            p=u*math.cos(i*math.tau/sides)+v*math.sin(i*math.tau/sides)
            q=u*math.cos((i+1)*math.tau/sides)+v*math.sin((i+1)*math.tau/sides)
            coords=[a+p*r0,a+q*r0,b+q*r1,b+p*r1]
            if lod==0:uv=[(i/sides,a.z*.45),((i+1)/sides,a.z*.45),((i+1)/sides,b.z*.45),(i/sides,b.z*.45)]
            else:uv=[(.025+i/sides*.07,a.z/15),(.025+(i+1)/sides*.07,a.z/15),(.025+(i+1)/sides*.07,b.z/15),(.025+i/sides*.07,b.z/15)]
            self.face(coords,uv,[(.85,.86,.81,1)]*4,0 if lod==0 else 1,[p,q,q,p])

for variant,letter in enumerate('abc'):
    original=bpy.data.objects['fir_tree_01_'+letter+'_LOD2']; mesh=original.data
    mesh.calc_loop_triangles()
    poly_triangles={}
    for triangle in mesh.loop_triangles:
        poly_triangles.setdefault(triangle.polygon_index,[]).append(tuple(triangle.loops))
    names=[m.name for m in mesh.materials]
    # Geometry Nodes stores UVMap as a CORNER vector attribute in the source.
    # Preserve that authored mapping rather than inventing rectangular twig UVs.
    uv_layer=mesh.attributes['UVMap'].data
    minimum=min(v.co.z for v in mesh.vertices); maximum=max(v.co.z for v in mesh.vertices)
    factor=TARGET_HEIGHTS[variant]/(maximum-minimum)
    # The source a is a very narrow mature fir: a little radial spread gives it
    # the broad, middle-height role of the old variant without changing the root.
    spread=(1.26,1.0,1.13)[variant]
    def point(co):return Vector((co.x*factor*spread,co.y*factor*spread,(co.z-minimum)*factor))
    groups=[]; branches=[]; trunk=[]
    for polys in connected(mesh):
        ids=sorted({v for pi in polys for v in mesh.polygons[pi].vertices})
        points=[point(mesh.vertices[i].co) for i in ids]
        center=sum(points,Vector())/len(points)
        name=names[mesh.polygons[polys[0]].material_index]
        tri=sum(len(mesh.polygons[i].vertices)-2 for i in polys)
        if 'twig' in name and tri>=4:
            area=sum(mesh.polygons[i].area for i in polys)*factor*factor
            vertices=[];faces=[];lookup={}
            for pi in polys:
                for loop_triangle in poly_triangles[pi]:
                    face=[]
                    for li in loop_triangle:
                        vi=mesh.loops[li].vertex_index
                        source_uv=tuple(uv_layer[li].vector)[:2]
                        key=(vi,source_uv)
                        if key not in lookup:
                            lookup[key]=len(vertices)
                            vertices.append({'p':tuple(point(mesh.vertices[vi].co)),
                                             'uv':source_uv,'n':tuple(mesh.vertices[vi].normal)})
                        face.append(lookup[key])
                    faces.append(tuple(face))
            groups.append({'polys':polys,'center':tuple(center),'tris':tri,'area':area,'id':polys[0],
                           'vertices':vertices,'faces':faces,'geometry_area':surface_area(vertices,faces)})
        elif 'bark' in name:
            lo=min(points,key=lambda p:p.z);hi=max(points,key=lambda p:p.z)
            # Furthest pair identifies the branch direction even for near-level limbs.
            a=max(points,key=lambda p:(p-center).length_squared)
            b=max(points,key=lambda p:(p-a).length_squared)
            if (a-b).length>.35:branches.append((a,b))
        elif 'trunk' in name:trunk=points
    maximum_radius=max(math.hypot(*g['center'][:2]) for g in groups)
    source_group_count=len(groups)
    attach_branch_support(groups,branches)
    previous_ids=None
    for lod in range(3):
        builder=Builder()
        baseline=baseline_selection(groups,LEAF_BUDGET[lod],TARGET_HEIGHTS[variant],lod)
        baseline_area=sum(g['geometry_area'] for g in baseline)*BASELINE_SCALE[lod]**2
        pool=[]
        for g in groups:
            if previous_ids is not None and g['id'] not in previous_ids:continue
            vertices,faces,reduction=reduce_spray(g['vertices'],g['faces'],lod)
            pool.append(dict(g,vertices=vertices,faces=faces,tris=len(faces),
                             geometry_area=surface_area(vertices,faces),reduction=reduction))
        chosen=select_branch_chains(pool,LEAF_BUDGET[lod],TARGET_HEIGHTS[variant],lod)
        previous_ids={g['id'] for g in chosen}
        cost=sum(g['tris'] for g in chosen)
        # This is a surface-area proxy, NOT a measurement of screen overdraw.
        # More retained centres must not silently buy density with larger cards.
        unscaled_area=sum(g['geometry_area'] for g in chosen)
        enlargement=min(LEAF_SCALE[lod],math.sqrt(baseline_area/max(unscaled_area,1e-9)))
        candidate_area=unscaled_area*enlargement**2
        assert cost<=LEAF_BUDGET[lod] and candidate_area<=baseline_area+1e-6
        # Rooted, slightly wandering trunk follows the actual scanned centreline.
        rings=10 if lod==0 else 6 if lod==1 else 4
        sides=8 if lod==0 else 6 if lod==1 else 4
        centers=[];radii=[]
        for i in range(rings+1):
            z=TARGET_HEIGHTS[variant]*i/rings
            local=[p for p in trunk if abs(p.z-z)<TARGET_HEIGHTS[variant]/rings*.65]
            c=sum(local,Vector())/len(local) if local else Vector((0,0,z))
            c.z=z
            if i==0:c=Vector((0,0,0))
            r=max(.018,.21*(1-i/rings)**.82)
            centers.append(c);radii.append(r)
        for i in range(rings):builder.tube(centers[i],centers[i+1],radii[i],radii[i+1],sides,lod)
        for a,b in sorted(branches,key=lambda ab:-(ab[0]-ab[1]).length)[:48 if lod==0 else 14 if lod==1 else 0]:
            builder.tube(a,b,.022 if lod==0 else .019,.007,3,lod)
        for g in chosen:
            center=Vector(g['center']);radial=math.hypot(center.x,center.y)
            normalized_height=center.z/TARGET_HEIGHTS[variant]
            shade=.57+.31*min(1,radial/(maximum_radius*.72))+.09*normalized_height
            shade*=.94+.10*((g['id']*17)%101)/100
            col=(shade*.94,shade,shade*.95,1)
            # L0 keeps the source fold. Lower LODs retain the source fold directions
            # and atlas mapping under bounded boundary simplification, not a quad.
            for face in g['faces']:
                coords=[];uvs=[];normals=[]
                for vi in face:
                    vertex=g['vertices'][vi]
                    p=center+(Vector(vertex['p'])-center)*enlargement
                    p.z=max(.25,min(TARGET_HEIGHTS[variant],p.z))
                    outward=Vector((p.x,p.y,.40)).normalized()
                    n=(Vector(vertex['n'])*.42+outward*.58).normalized()
                    coords.append(p);uvs.append(vertex['uv']);normals.append(n)
                builder.face(coords,uvs,[col]*len(coords),1,normals)
        outmesh=bpy.data.meshes.new('Fir_%s_L%s'%(letter,lod))
        # A leaning trunk ring lies perpendicular to its segment. Its radius
        # otherwise extends millimetres below the root or above the last centre.
        for p in builder.v:p.z=max(0.0,min(TARGET_HEIGHTS[variant],p.z))
        outmesh.from_pydata(builder.v,[],builder.faces);outmesh.update()
        outmesh.materials.clear()
        for mat in materials:outmesh.materials.append(mat)
        outmesh.uv_layers.new(name='UVMap')
        outmesh.color_attributes.new(name='Color',type='FLOAT_COLOR',domain='CORNER')
        # Adding a custom-data layer reallocates Mesh corner storage. Reacquire
        # both RNA layer references only after all layers exist; a stale UV
        # reference can otherwise overwrite the newly allocated colour data.
        uv=outmesh.uv_layers['UVMap']
        color=outmesh.color_attributes['Color']
        custom=[]
        for poly,material in zip(outmesh.polygons,builder.mat):
            poly.material_index=material;poly.use_smooth=True
            for li in poly.loop_indices:
                vi=outmesh.loops[li].vertex_index;uv.data[li].uv=builder.uv[vi]
                color.data[li].color=builder.colors[vi];custom.append(builder.norm[vi] or poly.normal)
        outmesh.normals_split_custom_set(custom)
        obj=bpy.data.objects.new('Fir_%s_L%s'%(letter,lod),outmesh)
        bpy.context.scene.collection.objects.link(obj);made.append(obj)
        outmesh.calc_loop_triangles()
        record={'variant':variant,'lod':lod,'source_folded_sprays':source_group_count,'retained_sprays':len(chosen),
                'leaf_triangles':cost,'leaf_triangle_budget':LEAF_BUDGET[lod],'triangles':len(outmesh.loop_triangles),
                'height':TARGET_HEIGHTS[variant],'local_spray_scale':enlargement,
                'baseline_retained_sprays':len(baseline),'baseline_leaf_triangles':sum(g['tris'] for g in baseline),
                'baseline_leaf_surface_area_m2':baseline_area,'candidate_leaf_surface_area_m2':candidate_area,
                'surface_area_proxy_ratio':candidate_area/baseline_area,
                'simplified_sprays':sum(g['reduction']['triangles']<g['reduction']['source_triangles'] for g in chosen),
                'min_spray_uv_area_ratio':min(g['reduction']['uv_area_ratio'] for g in chosen),
                'max_spray_point_error_m':max(g['reduction']['max_point_error'] for g in chosen),
                'point_error_space':'before local spray enlargement and height clamp; not final exported vertex error',
                'branch_adjacency':branch_adjacency(chosen),
                'source_spray_ids':[g['id'] for g in chosen],
                'spray_centres_unchanged':True,'lod_centres_subset_of_nearer_lod':True}
        measurements.append(record);print('FIR_DERIVATIVE',record,flush=True)

bpy.ops.object.select_all(action='DESELECT')
for obj in made:obj.select_set(True)
bpy.context.view_layer.objects.active=made[0]
path=OUT/'fir_forest.glb'
bpy.ops.export_scene.gltf(filepath=str(path),export_format='GLB',use_selection=True,
    export_yup=True,export_normals=True,export_tangents=True,export_vertex_color='NAME',export_vertex_color_name='Color',
    export_materials='EXPORT',export_cameras=False,export_lights=False,export_animations=False)
manifest={'provider':'Poly Haven','asset':'fir_tree_01','authors':{'Rob Tuytel':'photography','Rico Cilliers':'modeling'},'license':'CC0','license_url':'https://polyhaven.com/license',
 'asset_page':'https://polyhaven.com/a/fir_tree_01','metadata_url':'https://api.polyhaven.com/files/fir_tree_01',
 'original':{'url':'https://dl.polyhaven.org/file/ph-assets/Models/blend/1k/fir_tree_01/fir_tree_01_1k.blend','bytes':SOURCE.stat().st_size,
 'md5':hashlib.md5(SOURCE.read_bytes()).hexdigest(),'sha256':hashlib.sha256(SOURCE.read_bytes()).hexdigest(),'packaged':False},
 'derivation':'Three original LOD2 crowns. Local runs of neighbouring sprays sharing authored woody branch support keep original twig centres, with nested LOD selections. Area-per-triangle and crown-band coverage replace isolated farthest-point sampling. L0 source folds intact; L1/L2 boundary-only reduction bounds fold normals, source-point error and atlas UV area. Smaller spray enlargement, unchanged leaf triangle caps and woody proxies. No runtime rebuilding, texture or physics changes.',
 'status':'isolated_candidate_not_production','profile':'branch_chain_folded_sprays_v0125_r2',
 'generator_sha256':hashlib.sha256(pathlib.Path(__file__).read_bytes()).hexdigest(),
 'sampling_sha256':hashlib.sha256((ROOT/'tools/forest_sampling.py').read_bytes()).hexdigest(),
 'existing_textures':'../foliage_sources.json (CC0 fir diffuse/alpha/normal/roughness)',
 'file':str(path),'runtime_target':'res://assets/environment/forest/fir_forest.glb','sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'bytes':path.stat().st_size,'meshes':measurements,
 'limitations':'Geometry and texture budget are offline measurements. Native appearance, actual visible triangles/draw calls and frame timing require separate game render review.'}
(OUT/'forest_sources.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2),encoding='utf-8')
