"""CPU-only regression for offline forest sampling; no bpy/Godot needed."""
import ast
import hashlib
import json
import math
from pathlib import Path
import sys
import unittest

from forest_sampling import attach_branch_support, branch_adjacency, baseline_selection, reduce_spray, select_branch_chains, select_spatial, surface_area, uv_area

ROOT = Path(__file__).resolve().parents[1]


def folded_strip():
    # A fold along the centreline, with redundant boundary points along its
    # length. This is intentionally not planar and has real authored UVs.
    vertices = []
    for x in range(9):
        for y in (-1, 0, 1):
            vertices.append({'p': (x*.05, y*.08, abs(y)*.025),
                             'uv': (.2+x*.0125, .4+(y+1)*.06), 'n': (0., 0., 1.)})
    faces = []
    for x in range(8):
        for y in range(2):
            a, b, c, d = x*3+y, (x+1)*3+y, (x+1)*3+y+1, x*3+y+1
            faces.extend(((a, b, c), (a, c, d)))
    return vertices, faces


class SamplingTests(unittest.TestCase):
    def test_l0_source_fold_exact(self):
        v, f = folded_strip()
        nv, nf, stats = reduce_spray(v, f, 0)
        self.assertEqual((nv, nf), (v, f))
        self.assertEqual(stats['max_point_error'], 0)

    def test_lods_reduce_without_flattening(self):
        v, f = folded_strip()
        for lod, min_area in ((1, .9), (2, .8)):
            nv, nf, stats = reduce_spray(v, f, lod)
            self.assertLess(len(nf), len(f))
            self.assertGreaterEqual(stats['uv_area_ratio'], min_area-1e-9)
            self.assertLessEqual(stats['uv_area_ratio'], 1.02)
            self.assertGreater(max(a['p'][2] for a in nv)-min(a['p'][2] for a in nv), .015)
            self.assertTrue(all(abs(uv_area(nv, face)) > 0 for face in nf))
            self.assertLessEqual(surface_area(nv, nf), surface_area(v, f)*1.02)

    def test_deterministic_and_no_source_mutation(self):
        v, f = folded_strip()
        before = json.dumps([v, f], sort_keys=True)
        self.assertEqual(reduce_spray(v, f, 2), reduce_spray(v, f, 2))
        self.assertEqual(json.dumps([v, f], sort_keys=True), before)

    def test_spatial_budget_extrema_interior_and_order(self):
        groups = [{'id': i, 'center': (math.cos(i)*r, math.sin(i)*r, z), 'tris': 8,
                   'area': 1.} for i, (r, z) in enumerate((r, z) for z in (3., 4., 5., 6.) for r in (.1, .8, 1.6))]
        chosen = select_spatial(groups, 64, 10, 1)
        self.assertEqual(len(chosen), 8)
        self.assertEqual(sum(g['tris'] for g in chosen), 64)
        self.assertEqual(min(g['center'][2] for g in chosen), 3.)
        self.assertEqual(max(g['center'][2] for g in chosen), 6.)
        self.assertTrue(any(math.hypot(*g['center'][:2]) < .5 for g in chosen))
        self.assertEqual([g['id'] for g in chosen], [g['id'] for g in select_spatial(list(reversed(groups)), 64, 10, 1)])
        farther = select_spatial(chosen, 32, 10, 2)
        self.assertTrue({g['id'] for g in farther} <= {g['id'] for g in chosen})

    def test_unaffordable_spray_and_empty_input(self):
        self.assertEqual(select_spatial([], 10, 10, 2), [])
        self.assertEqual(select_spatial([{'id': 1, 'center': (1, 1, 1), 'tris': 11, 'area': 1}], 10, 10, 2), [])

    def test_branch_runs_preserve_centres_budget_and_extremes(self):
        groups = []
        branches = [((0., 0., z), (2., 0., z)) for z in (3., 5., 7.)]
        for branch, z in enumerate((3., 5., 7.)):
            for x in (.4, .6, .8, 1.4, 1.6, 1.8):
                center = (x, 0., z)
                groups.append({'id': len(groups), 'center': center, 'tris': 8, 'area': .08, 'geometry_area': .08,
                               'vertices': [{'p': (x-.16, 0., z-.04)}, {'p': (x+.16, 0., z+.04)}]})
        attach_branch_support(groups, branches)
        before = {g['id']: g['center'] for g in groups}
        chosen = select_branch_chains(groups, 96, 10., 1)
        self.assertLessEqual(sum(g['tris'] for g in chosen), 96)
        self.assertEqual(min(g['center'][2] for g in chosen), 3.)
        self.assertEqual(max(g['center'][2] for g in chosen), 7.)
        self.assertTrue(all(g['center'] == before[g['id']] for g in chosen))
        self.assertGreaterEqual(branch_adjacency(chosen)['sprays_with_source_branch_neighbour_fraction'], .8)
        self.assertEqual([g['id'] for g in chosen], [g['id'] for g in select_branch_chains(list(reversed(groups)), 96, 10., 1)])

    def test_generator_candidate_guard_precedes_directory_write(self):
        source = (ROOT/'tools/build_fir_forest.py').read_text(encoding='utf-8')
        ast.parse(source)
        self.assertLess(source.index("ROOT/'game' in OUT.parents"), source.index('OUT.mkdir'))
        self.assertLess(source.index("(OUT/'fir_forest.glb').exists()"), source.index('OUT.mkdir'))
        self.assertIn('LEAF_BUDGET=(5400,1600,400)', source)
        self.assertIn('LEAF_SCALE=(1.45,1.82,2.50)', source)


if __name__ == '__main__':
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(SamplingTests)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    if '--report' in sys.argv:
        path = Path(sys.argv[sys.argv.index('--report')+1])
        if path.exists():
            raise RuntimeError('Do not overwrite prior evidence; use a new report filename.')
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({'scope': 'CPU synthetic fold, deterministic selection and candidate output guards',
            'tests': result.testsRun, 'failures': len(result.failures), 'errors': len(result.errors),
            'passed': result.wasSuccessful(),
            'sampling_sha256': hashlib.sha256((ROOT/'tools/forest_sampling.py').read_bytes()).hexdigest(),
            'generator_sha256': hashlib.sha256((ROOT/'tools/build_fir_forest.py').read_bytes()).hexdigest(),
            'limitations': 'No Blender candidate, GPU appearance, alpha overdraw or frame-time acceptance.'}, indent=2), encoding='utf-8')
    sys.exit(0 if result.wasSuccessful() else 1)
