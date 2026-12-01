"""Build bounded static game meshes from Poly Haven fir_tree_01's actual LOD2.

Keep entire disconnected folded needle sprays, stratified across the original
three crowns. Never collapse an alpha spray with Decimate. Original source stays
in evidence; the game only receives this small GLB and a provenance manifest.
Run: blender -b --disable-autoexec <source.blend> --python tools/build_fir_forest.py
"""
import bpy, math, json, hashlib, pathlib, collections
from mathutils import Vector
ROOT=pathlib.Path(__file__).resolve().parents[1]
OUT=ROOT/'game/assets/environment/forest'
OUT.mkdir(parents=True,exist_ok=True)
SOURCE=ROOT/'evidence/fir-source-cache-0.1.18/fir_tree_01_1k.blend'
TARGET_HEIGHTS=(11.4,13.3,9.8)
LEAF_BUDGET=(5400,1600,400)
LEAF_SCALE=(1.45,2.0,3.0)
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
            groups.append({'polys':polys,'center':center,'tris':tri,'area':area,'id':polys[0]})
        elif 'bark' in name:
            lo=min(points,key=lambda p:p.z);hi=max(points,key=lambda p:p.z)
            # Furthest pair identifies the branch direction even for near-level limbs.
            a=max(points,key=lambda p:(p-center).length_squared)
            b=max(points,key=lambda p:(p-a).length_squared)
            if (a-b).length>.35:branches.append((a,b))
        elif 'trunk' in name:trunk=points
    maximum_radius=max(math.hypot(g['center'].x,g['center'].y) for g in groups)
    source_group_count=len(groups)
    levels=[18,12,9];sectors=[14,10,6]
    for lod in range(3):
        builder=Builder();bins={}
        # Round-robin over height and azimuth prevents a density-only simplifier
        # from deleting the whole upper crown or one side of the real source tree.
        for g in groups:
            c=g['center'];h=min(levels[lod]-1,int(c.z/TARGET_HEIGHTS[variant]*levels[lod]))
            angle=int((math.atan2(c.y,c.x)+math.pi)/math.tau*sectors[lod])%sectors[lod]
            radial=math.hypot(c.x,c.y)
            score=g['area']*(.72+.28*radial/maximum_radius)
            bins.setdefault((h,angle),[]).append((score,g))
        for values in bins.values():values.sort(key=lambda t:(-t[0],t[1]['id']))
        chosen=[];cost=0;rank=0
        # Cycle through every occupied height band before a second azimuth.
        # Far LOD has fewer sprays than bins; naive (height,angle) ordering would
        # consume its entire budget in the lower half and leave a naked tip.
        by_height={}
        for h,angle in bins:by_height.setdefault(h,[]).append(angle)
        keys=[]
        for h,angles in by_height.items():
            angles.sort(key=lambda a:((a-h*2)%sectors[lod])*0.61803398875%1.0)
        for column in range(sectors[lod]):
            for h in sorted(by_height):
                if column<len(by_height[h]):keys.append((h,by_height[h][column]))
        while cost<LEAF_BUDGET[lod]:
            any_added=False
            for key in keys:
                if rank>=len(bins[key]):continue
                g=bins[key][rank][1]
                if cost+g['tris']>LEAF_BUDGET[lod]:continue
                chosen.append(g);cost+=g['tris'];any_added=True
            if not any_added:break
            rank+=1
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
            center=g['center'];radial=math.hypot(center.x,center.y)
            normalized_height=center.z/TARGET_HEIGHTS[variant]
            shade=.57+.31*min(1,radial/(maximum_radius*.72))+.09*normalized_height
            shade*=.94+.10*((g['id']*17)%101)/100
            col=(shade*.94,shade,shade*.95,1)
            # Grow a selected intact folded spray around its own centre to keep
            # local canopy coverage as neighbours disappear; preserve source axes.
            enlargement=LEAF_SCALE[lod]
            for pi in g['polys']:
                poly=mesh.polygons[pi];coords=[];uvs=[];normals=[]
                for li in poly.loop_indices:
                    vertex=mesh.vertices[mesh.loops[li].vertex_index]
                    p=center+(point(vertex.co)-center)*enlargement
                    p.z=max(.25,min(TARGET_HEIGHTS[variant],p.z))
                    outward=Vector((p.x,p.y,.40)).normalized()
                    n=(vertex.normal*.42+outward*.58).normalized()
                    coords.append(p);uvs.append(tuple(uv_layer[li].vector)[:2]);normals.append(n)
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
        record={'variant':variant,'lod':lod,'source_folded_sprays':source_group_count,'retained_sprays':len(chosen),'leaf_triangles':cost,'triangles':len(outmesh.loop_triangles),'height':TARGET_HEIGHTS[variant]}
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
 'derivation':'Three original LOD2 crowns. Whole folded twig components selected by height/azimuth and area, enlarged locally; source-axis woody branch proxies and rooted trunk. Static per-spray crown-interior occlusion colors. No texture generation, no runtime simulation, no new physics.',
 'existing_textures':'../foliage_sources.json (CC0 fir diffuse/alpha/normal/roughness)',
 'file':'res://assets/environment/forest/fir_forest.glb','sha256':hashlib.sha256(path.read_bytes()).hexdigest(),'bytes':path.stat().st_size,'meshes':measurements,
 'limitations':'Geometry and texture budget are offline measurements. Native appearance, actual visible triangles/draw calls and frame timing require separate game render review.'}
(OUT/'forest_sources.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2),encoding='utf-8')
