import bpy, json, pathlib, collections, math
ROOT=pathlib.Path(__file__).resolve().parents[1]
report=[]
for variant in "abc":
    ob=bpy.data.objects['fir_tree_01_'+variant+'_LOD2']; mesh=ob.data
    mats=[m.name for m in mesh.materials]
    counts=collections.Counter(); tris=collections.Counter()
    for p in mesh.polygons: counts[mats[p.material_index]]+=1; tris[mats[p.material_index]]+=len(p.vertices)-2
    parents=list(range(len(mesh.vertices)))
    def find(i):
        while parents[i]!=i: parents[i]=parents[parents[i]];i=parents[i]
        return i
    for e in mesh.edges:
        a,b=e.vertices; a,b=find(a),find(b)
        if a!=b: parents[b]=a
    groups={}
    for p in mesh.polygons:
        key=find(p.vertices[0]); groups.setdefault(key,[]).append(p.index)
    connected=[]
    for ps in groups.values():
        vs=set(v for pi in ps for v in mesh.polygons[pi].vertices)
        co=[mesh.vertices[v].co for v in vs]
        minimum=[min(p[a] for p in co) for a in range(3)]
        maximum=[max(p[a] for p in co) for a in range(3)]
        connected.append({'material':mats[mesh.polygons[ps[0]].material_index],'polygons':len(ps),'triangles':sum(len(mesh.polygons[i].vertices)-2 for i in ps),'min':minimum,'max':maximum})
    item={'variant':variant,'bounds':[list(v) for v in ob.bound_box],'materials':dict(counts),'triangles':dict(tris),'components':connected}
    report.append(item)
    print(variant,'materials',dict(tris),'components',len(connected),'distribution',collections.Counter((g['material'],g['triangles']) for g in connected))
(ROOT/'evidence/fir-source-cache-0.1.18/lod-inspection.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
