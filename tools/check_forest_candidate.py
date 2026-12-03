"""Read actual GLB buffers and candidate metadata; CPU only, never changes assets."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct
import sys

from forest_sampling import surface_area

ROOT = Path(__file__).resolve().parents[1]


class Glb:
    def __init__(self, path):
        self.raw = path.read_bytes()
        magic, version, length = struct.unpack_from('<III', self.raw, 0)
        assert magic == 0x46546C67 and version == 2 and length == len(self.raw)
        size, kind = struct.unpack_from('<II', self.raw, 12)
        assert kind == 0x4E4F534A
        self.doc = json.loads(self.raw[20:20+size])
        bin_size, bin_kind = struct.unpack_from('<II', self.raw, 20+size)
        assert bin_kind == 0x004E4942
        self.data = self.raw[28+size:28+size+bin_size]

    def read(self, index):
        acc = self.doc['accessors'][index]
        view = self.doc['bufferViews'][acc['bufferView']]
        fmt = '<'+{5126: 'f', 5125: 'I', 5123: 'H', 5121: 'B'}[acc['componentType']]*{'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[acc['type']]
        size = struct.calcsize(fmt)
        offset = view.get('byteOffset', 0)+acc.get('byteOffset', 0)
        return [struct.unpack_from(fmt, self.data, offset+i*view.get('byteStride', size)) for i in range(acc['count'])]

    def mesh_stats(self, mesh):
        positions, triangles, leaf_triangles, leaf_area = [], 0, 0, 0.
        finite, normals_ok, uv_ok, index_ok = True, True, True, True
        degenerate_leaf, zero_uv_leaf, uv_positive, uv_negative = 0, 0, 0, 0
        materials = []
        for primitive in mesh['primitives']:
            assert primitive.get('mode', 4) == 4
            attrs = primitive['attributes']
            p, uv, normals = (self.read(attrs[k]) for k in ('POSITION', 'TEXCOORD_0', 'NORMAL'))
            tangent = self.read(attrs['TANGENT'])
            colour = self.read(attrs['COLOR_0'])
            indices = [x[0] for x in self.read(primitive['indices'])]
            index_ok &= len(indices)%3 == 0 and all(0 <= i < len(p) for i in indices)
            finite &= all(math.isfinite(x) for array in (p, uv, normals, tangent, colour) for vertex in array for x in vertex)
            normals_ok &= all(abs(sum(x*x for x in n)-1.) < .003 for n in normals)
            materials.append(self.doc['materials'][primitive['material']]['name'])
            if materials[-1] == 'HavenFirNeedles':
                uv_ok &= all(-.0001 <= u <= 1.0001 and -.0001 <= v <= 1.0001 for u, v in uv)
            for offset in range(0, len(indices), 3):
                face = indices[offset:offset+3]
                triangles += 1
                if materials[-1] == 'HavenFirNeedles' and min(uv[i][0] for i in face) > .16:
                    leaf_triangles += 1
                    area = surface_area([{'p': p[i]} for i in face], [(0, 1, 2)])
                    leaf_area += area
                    degenerate_leaf += area < 1e-10
                    a, b, c = (uv[i] for i in face)
                    signed_uv = ((b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]))*.5
                    zero_uv_leaf += abs(signed_uv) < 1e-12
                    uv_positive += signed_uv > 1e-12
                    uv_negative += signed_uv < -1e-12
            positions.extend(p)
        return {'triangles': triangles, 'leaf_triangles': leaf_triangles, 'leaf_area_m2': leaf_area,
                'surfaces': len(mesh['primitives']), 'materials': materials, 'finite': finite,
                'normals_unit': normals_ok, 'needle_uv_in_atlas': uv_ok, 'valid_indices': index_ok,
                'degenerate_leaf_triangles': degenerate_leaf, 'zero_uv_leaf_triangles': zero_uv_leaf,
                'positive_uv_leaf_triangles': uv_positive, 'negative_uv_leaf_triangles': uv_negative,
                'min': [min(p[k] for p in positions) for k in range(3)],
                'max': [max(p[k] for p in positions) for k in range(3)]}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--candidate', required=True)
    parser.add_argument('--baseline', required=True)
    parser.add_argument('--report', required=True)
    args = parser.parse_args()
    directory = Path(args.candidate).resolve()
    report = Path(args.report).resolve()
    if report.exists():
        raise RuntimeError('Use a unique report filename; existing evidence must be retained.')
    candidate = Glb(directory/'fir_forest.glb')
    baseline = Glb(Path(args.baseline))
    manifest = json.loads((directory/'forest_sources.json').read_text(encoding='utf-8'))
    checks = []
    def check(name, passed):
        checks.append({'name': name, 'passed': bool(passed)})
    check('candidate hash matches manifest', hashlib.sha256(candidate.raw).hexdigest() == manifest['sha256'])
    check('candidate byte count matches manifest', len(candidate.raw) == manifest['bytes'])
    names = ['Fir_%s_L%d' % (letter, lod) for letter in 'abc' for lod in range(3)]
    check('same nine named meshes', sorted(m['name'] for m in candidate.doc['meshes']) == sorted(names))
    check('only the two shared materials', sorted(m['name'] for m in candidate.doc['materials']) == ['HavenFirBark', 'HavenFirNeedles'])
    check('no embedded textures, animation or skin', not any(candidate.doc.get(k) for k in ('images', 'textures', 'animations', 'skins')))
    check('candidate isolated from baseline', directory/'fir_forest.glb' != Path(args.baseline).resolve())
    check('baseline content differs from candidate', hashlib.sha256(candidate.raw).hexdigest() != hashlib.sha256(baseline.raw).hexdigest())
    previous = {}
    rows = []
    for mesh in candidate.doc['meshes']:
        variant, lod = 'abc'.index(mesh['name'][4]), int(mesh['name'][-1])
        record = next(m for m in manifest['meshes'] if m['variant'] == variant and m['lod'] == lod)
        actual = candidate.mesh_stats(mesh)
        old = baseline.mesh_stats(next(m for m in baseline.doc['meshes'] if m['name'] == mesh['name']))
        prefix = mesh['name']+' '
        check(prefix+'actual triangle cap', actual['triangles'] <= (5848, 1756, 432)[lod])
        check(prefix+'actual leaf cap and recorded counts', actual['leaf_triangles'] <= (5400, 1600, 400)[lod] and actual['triangles'] == record['triangles'] and actual['leaf_triangles'] == record['leaf_triangles'])
        check(prefix+'same surfaces and material assignment', actual['surfaces'] == old['surfaces'] and actual['materials'] == old['materials'])
        check(prefix+'finite attributes, normal and index bounds', actual['finite'] and actual['normals_unit'] and actual['valid_indices'] and actual['needle_uv_in_atlas'])
        check(prefix+'root and height preserved', abs(actual['min'][1]) < .0005 and abs(actual['max'][1]-(11.4, 13.3, 9.8)[variant]) < .0005)
        check(prefix+'actual leaf area does not exceed baseline', actual['leaf_area_m2'] <= old['leaf_area_m2']*1.0001)
        check(prefix+'post clamp leaf has no new degeneracies', actual['degenerate_leaf_triangles'] <= old['degenerate_leaf_triangles'] and actual['zero_uv_leaf_triangles'] <= old['zero_uv_leaf_triangles'])
        check(prefix+'inside existing six metre culling padding', max(abs(actual['min'][0]), abs(actual['min'][2]), abs(actual['max'][0]), abs(actual['max'][2])) < 6.)
        ids = set(record['source_spray_ids'])
        check(prefix+'recorded centres nested and unique', len(ids) == record['retained_sprays'] and (lod == 0 or ids <= previous[variant]))
        previous[variant] = ids
        rows.append({'name': mesh['name'], 'actual': actual, 'baseline': old,
                     'actual_leaf_area_ratio': actual['leaf_area_m2']/old['leaf_area_m2'],
                     'retained_sprays': record['retained_sprays'], 'baseline_retained_sprays': record['baseline_retained_sprays']})
    result = {'candidate': str(directory), 'candidate_sha256': hashlib.sha256(candidate.raw).hexdigest(),
              'baseline': args.baseline, 'baseline_sha256': hashlib.sha256(baseline.raw).hexdigest(),
              'checks': checks, 'passed': all(c['passed'] for c in checks),
              'check_count': len(checks), 'failure_count': sum(not c['passed'] for c in checks), 'meshes': rows,
              'limitations': 'CPU GLB evidence only. Same surface count does not prove same actual draw calls; surface area is not screen overdraw. Spray IDs/nesting come from the generator manifest. UV sign counts are observed, not a correspondence proof against each source face. Manifest source-point error is pre enlargement/pre height-clamp, not final exported vertex error. Native appearance, runtime placements, shadows and frame times require separate review.'}
    report.parent.mkdir(parents=True, exist_ok=True)
    report.write_text(json.dumps(result, indent=2), encoding='utf-8')
    print(json.dumps({'checks': len(checks), 'failures': result['failure_count'], 'report': str(report)}))
    for check in checks:
        if not check['passed']:
            print('FAIL', check['name'])
    return 0 if result['passed'] else 1


if __name__ == '__main__':
    sys.exit(main())
