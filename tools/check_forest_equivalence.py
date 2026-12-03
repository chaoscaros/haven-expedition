"""Compare rendered GLB triangle attributes, not just bounds or vertex counts."""
import argparse
import collections
import hashlib
import json
import math
from pathlib import Path
import sys

from check_forest_candidate import Glb


def triangles(glb, mesh):
    output = []
    vertex_count = 0
    for primitive in mesh['primitives']:
        arrays = {key: glb.read(primitive['attributes'][key]) for key in ('POSITION', 'TEXCOORD_0', 'NORMAL', 'COLOR_0', 'TANGENT')}
        for key in arrays:
            acc = glb.doc['accessors'][primitive['attributes'][key]]
            if acc.get('normalized', False):
                maximum = {5121: 255., 5123: 65535.}.get(acc['componentType'])
                if maximum:
                    arrays[key] = [tuple(v/maximum for v in row) for row in arrays[key]]
        vertex_count += len(arrays['POSITION'])
        material = glb.doc['materials'][primitive['material']]['name']
        indices = [v[0] for v in glb.read(primitive['indices'])]
        for offset in range(0, len(indices), 3):
            corners = [{key: arrays[key][i] for key in arrays} for i in indices[offset:offset+3]]
            # Only cyclic rotation is allowed. Reversed winding cannot pass.
            keys = [tuple(round(v, 6) for v in c['POSITION']+c['TEXCOORD_0']) for c in corners]
            start = min(range(3), key=lambda i: tuple(keys[i:]+keys[:i]))
            corners = corners[start:]+corners[:start]
            key = (material, tuple(keys[start:]+keys[:start]))
            output.append((key, corners))
    output.sort(key=lambda item: (item[0], tuple(tuple(c['NORMAL']) for c in item[1])))
    return output, vertex_count


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--reference', required=True)
    parser.add_argument('--candidate', required=True)
    parser.add_argument('--report', required=True)
    args = parser.parse_args()
    path = Path(args.report)
    if path.exists():
        raise RuntimeError('Use a new report filename, never replace existing evidence.')
    reference, candidate = Glb(Path(args.reference)), Glb(Path(args.candidate))
    rows = []
    for mesh in reference.doc['meshes']:
        other = next(m for m in candidate.doc['meshes'] if m['name'] == mesh['name'])
        a, va = triangles(reference, mesh)
        b, vb = triangles(candidate, other)
        maxima = {key: 0. for key in ('POSITION', 'TEXCOORD_0', 'NORMAL', 'COLOR_0', 'TANGENT')}
        same_keys = [t[0] for t in a] == [t[0] for t in b]
        exact_counts = dict.fromkeys(maxima, 0)
        tangent_angle, sign_changes = 0., 0
        if same_keys:
            for ta, tb in zip(a, b):
                for ca, cb in zip(ta[1], tb[1]):
                    for key in maxima:
                        delta = max(abs(x-y) for x, y in zip(ca[key], cb[key]))
                        maxima[key] = max(maxima[key], delta)
                        exact_counts[key] += delta == 0.
                    v, w = ca['TANGENT'][:3], cb['TANGENT'][:3]
                    denominator = math.sqrt(sum(x*x for x in v)*sum(x*x for x in w))
                    if denominator > 1e-12:
                        cosine = max(-1., min(1., sum(x*y for x, y in zip(v, w))/denominator))
                        tangent_angle = max(tangent_angle, math.degrees(math.acos(cosine)))
                    sign_changes += ca['TANGENT'][3] != cb['TANGENT'][3]
        rows.append({'mesh': mesh['name'], 'triangles_reference': len(a), 'triangles_candidate': len(b),
                     'vertices_reference': va, 'vertices_candidate': vb,
                     'same_oriented_triangle_position_uv_keys_1um': same_keys,
                     'max_attribute_component_delta': maxima,
                     'exact_equal_corner_counts': exact_counts, 'rendered_corner_count': len(a)*3,
                     'max_tangent_angle_degrees': tangent_angle, 'tangent_handedness_changes': sign_changes,
                     'position_uv_colour_equal_within_1e_6': same_keys and all(maxima[k] <= 1e-6 for k in ('POSITION', 'TEXCOORD_0', 'COLOR_0')),
                     'normal_equal_within_1e_5': same_keys and maxima['NORMAL'] <= 1e-5})
    a_manifest = json.loads(Path(args.reference).with_name('forest_sources.json').read_text(encoding='utf-8'))
    b_manifest = json.loads(Path(args.candidate).with_name('forest_sources.json').read_text(encoding='utf-8'))
    sampling_equal = all(all(a[k] == b[k] for k in ('source_spray_ids', 'local_spray_scale', 'triangles', 'leaf_triangles'))
                         for a, b in zip(a_manifest['meshes'], b_manifest['meshes']))
    passed = sampling_equal and all(r['position_uv_colour_equal_within_1e_6'] and r['normal_equal_within_1e_5'] for r in rows)
    result = {'reference': args.reference, 'candidate': args.candidate,
              'reference_sha256': hashlib.sha256(reference.raw).hexdigest(), 'candidate_sha256': hashlib.sha256(candidate.raw).hexdigest(),
              'passed_geometry_normal_colour_tolerances': passed, 'same_sampling_scale_triangle_counts': sampling_equal,
              'total_vertices_reference': sum(r['vertices_reference'] for r in rows),
              'total_vertices_candidate': sum(r['vertices_candidate'] for r in rows), 'meshes': rows,
              'limitations': 'Comparison is per oriented render triangle/corner. POSITION/UV/COLOR tolerance 1e-6, NORMAL 1e-5 are explicit; exact counts and maxima remain visible. Tangent differences are reported, not accepted as full rendering equivalence. Native appearance and frame times still required.'}
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(result, indent=2), encoding='utf-8')
    print(json.dumps({'passed': passed, 'vertices_before': result['total_vertices_reference'], 'vertices_after': result['total_vertices_candidate'], 'report': str(path)}))
    return 0 if passed else 1


if __name__ == '__main__':
    sys.exit(main())
