"""Independent exported-geometry checks. No renderer, import or live-asset writes."""
from pathlib import Path
import argparse, importlib.util, json, math

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('vehicle_geometry',ROOT/'game/tests/vehicle_art_geometry_check.py')
geometry=importlib.util.module_from_spec(spec)
spec.loader.exec_module(geometry)
parser=argparse.ArgumentParser()
parser.add_argument('--candidate',type=Path,default=ROOT/'evidence/vehicle-v0124-candidate-r1')
parser.add_argument('--baseline',type=Path,default=ROOT/'evidence/a24-prechange/game/assets/vehicle/expedition_truck.glb')
args=parser.parse_args()
old=geometry.read_asset(args.baseline)
new=geometry.read_asset(args.candidate/'expedition_truck.glb')
manifest=json.loads((args.candidate/'asset_manifest.json').read_text(encoding='utf-8'))
checks=[]
def check(label,value): checks.append({'name':label,'passed':bool(value)})
def cloud(points): return sorted(set(tuple(round(v,7) for v in p) for p in points))
check('exact mesh/material/surface budgets retained',(old['meshes'],old['materials'],old['surfaces'])==(new['meshes'],new['materials'],new['surfaces']))
check('bounded geometry increase under 15 percent',new['triangles']<=old['triangles']*1.15)
check('actual exterior bounds unchanged within 1 micrometre',max(abs(old['bounds'][a][b]-new['bounds'][a][b]) for a in range(2) for b in range(3))<1e-6)
check('manifest geometry and hash truthful',manifest['triangles']==new['triangles'] and manifest['glb_sha256']==new['sha256'])
check('no nodes added to static hierarchy',old['nodes'].keys()==new['nodes'].keys())
for name in old['nodes']:
    if name=='/ExpeditionTruck' or '/Wheel_' in name:
        check('immutable articulation '+name,old['nodes'][name]==new['nodes'].get(name))
for name,a in old['wheels'].items():
    b=new['wheels'][name]
    check('exact wheel world points '+name,cloud(a['vertices'])==cloud(b['vertices']))
    check('same wheel triangle count '+name,a['triangles']==b['triangles'])
    check('same wheel pivot '+name,a['pivot']==b['pivot'])
# Recover actual rim vertices from the frozen analytic torus, not author claims.
normal=(0,math.sin(.5),math.cos(.5))
center=(-.43,1.64,-1.41)
def rim(points):
    result=[]
    for p in points:
        d=tuple(p[i]-center[i] for i in range(3))
        plane=sum(d[i]*normal[i] for i in range(3))
        radial=math.sqrt(max(0,sum(v*v for v in d)-plane*plane))
        if abs(plane)<.0181 and abs(radial-.17)<.0181: result.append(p)
    return cloud(result)
old_rim,new_rim=rim(old['vertices']),rim(new['vertices'])
check('real steering ring samples found',len(old_rim)>=190)
check('real steering ring mesh points frozen',old_rim==new_rim)
for part in manifest['interior_contract']['seat_parts']:
    lo,hi=part['bounds']; side=-1 if hi[0]<0 else 1
    cx=side*.44
    if 'Headrest' in part['name']: allowed=([cx-.16,1.735,-.84],[cx+.16,1.925,-.70])
    elif 'Back' in part['name']: allowed=([cx-.27,1.20,-.85],[cx+.27,1.76,-.69])
    else: allowed=([cx-.27,1.115,-1.295],[cx+.27,1.265,-.765])
    check('post-bevel seat inside original envelope '+part['name'],all(lo[i]>=allowed[0][i]-1e-6 and hi[i]<=allowed[1][i]+1e-6 for i in range(3)))
parts=manifest['interior_contract']['instrument_parts']
check('actual instruments measured',len(parts)>20)
check('instruments stay behind hand and steering volume',all(p['bounds'][1][2]<=-1.624+1e-6 for p in parts))
check('instruments below windshield sill',all(p['bounds'][1][1]<1.68 for p in parts))
budget=lambda d:{k:d[k] for k in ['triangles','meshes','materials','surfaces','bytes','bounds','sha256']}
report={'checks':len(checks),'passed':sum(c['passed'] for c in checks),'failures':[c['name'] for c in checks if not c['passed']],'before':budget(old),'after':budget(new),'steering_sample_count':len(new_rim),'seat_parts':manifest['interior_contract']['seat_parts'],'instrument_parts':len(parts),'instrument_max_z':max(p['bounds'][1][2] for p in parts),'scope':'Actual exported wheels/rim/bounds plus post-modifier authoring interior. No native shader, visual or frame-time acceptance.'}
(args.candidate/'geometry-contract.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps({k:report[k] for k in ['checks','passed','failures','before','after','steering_sample_count','instrument_parts','instrument_max_z']}))
raise SystemExit(1 if report['failures'] else 0)
