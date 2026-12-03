"""Offline, deterministic crown sampling; no Blender or rendering side effects.

Keep source twig centres and atlas coordinates. The LOD reducer only merges
short boundary edges when UV area, fold direction and point error remain bounded.
It is not a whole-crown Decimate and never substitutes a billboard for a crown.
"""
import math


def sub(a, b):
    return tuple(x-y for x, y in zip(a, b))


def dot(a, b):
    return sum(x*y for x, y in zip(a, b))


def cross(a, b):
    return (a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0])


def normalize(a):
    length = math.sqrt(dot(a, a))
    return tuple(x/max(length, 1e-20) for x in a)


def face_normal(vertices, face):
    a, b, c = (vertices[i]['p'] for i in face)
    return cross(sub(b, a), sub(c, a))


def uv_area(vertices, face):
    a, b, c = (vertices[i]['uv'] for i in face)
    return ((b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0]))*.5


def surface_area(vertices, faces):
    return sum(math.sqrt(dot(n, n))*.5 for n in (face_normal(vertices, f) for f in faces))


def reduce_spray(vertices, faces, lod):
    """Return a bounded folded twig approximation, retaining UV/normal mapping.

    A merge is rejected if it flips a surviving face, rotates its normal more
    than 22 degrees, crosses the atlas winding, or erases too much UV coverage.
    Source-point envelopes stop a sequence of individually short merges drifting.
    Failure to reach the requested count is safe: keep the remaining geometry.
    """
    original = [dict(v) for v in vertices]
    vertices = [dict(v, originals=[tuple(v['p'])]) for v in vertices]
    faces = [tuple(f) for f in faces]
    before = len(faces)
    if lod == 0:
        return original, faces, {'source_triangles': before, 'triangles': before, 'uv_area_ratio': 1.0, 'max_point_error': 0.0}
    target = max(5 if lod == 2 else 6, int(math.ceil(before*(.54 if lod == 2 else .72))))
    axis_spans = [max(v['p'][k] for v in vertices)-min(v['p'][k] for v in vertices) for k in range(3)]
    diagonal = math.sqrt(sum(v*v for v in axis_spans))
    max_error = diagonal*(.13 if lod == 2 else .085)
    keep_area = .80 if lod == 2 else .90
    original_uv_area = sum(abs(uv_area(vertices, f)) for f in faces)
    reference_normals = [normalize(face_normal(vertices, f)) for f in faces]
    reference_uv_sign = [uv_area(vertices, f) for f in faces]
    face_ids = list(range(len(faces)))
    cosine = math.cos(math.radians(22))
    while len(faces) > target:
        edges = {}
        for face in faces:
            for i in range(3):
                edge = tuple(sorted((face[i], face[(i+1)%3])))
                edges[edge] = edges.get(edge, 0)+1
        boundary = [e for e, count in edges.items() if count == 1]
        boundary.sort(key=lambda e: (dot(sub(vertices[e[0]]['p'], vertices[e[1]]['p']), sub(vertices[e[0]]['p'], vertices[e[1]]['p'])), e))
        accepted = False
        for a, b in boundary:
            va, vb = vertices[a], vertices[b]
            p = tuple((x+y)*.5 for x, y in zip(va['p'], vb['p']))
            origins = va['originals']+vb['originals']
            if any(dot(sub(p, v), sub(p, v)) > max_error*max_error for v in origins):
                continue
            merged = dict(p=p, uv=tuple((x+y)*.5 for x, y in zip(va['uv'], vb['uv'])),
                          n=normalize(tuple(x+y for x, y in zip(va['n'], vb['n']))), originals=origins)
            test_vertices = list(vertices)
            test_vertices[a] = merged
            test_faces, test_ids = [], []
            valid = True
            for face, ref in zip(faces, face_ids):
                next_face = tuple(a if i == b else i for i in face)
                if len(set(next_face)) < 3:
                    continue
                if a in next_face:
                    normal = face_normal(test_vertices, next_face)
                    if dot(normal, normal) < 1e-16 or dot(normalize(normal), reference_normals[ref]) < cosine:
                        valid = False
                        break
                    area = uv_area(test_vertices, next_face)
                    if area*reference_uv_sign[ref] <= 0:
                        valid = False
                        break
                test_faces.append(next_face)
                test_ids.append(ref)
            if not valid or len(test_faces) != len(faces)-1 or len(set(tuple(sorted(f)) for f in test_faces)) != len(test_faces):
                continue
            next_area = sum(abs(uv_area(test_vertices, f)) for f in test_faces)
            if next_area < original_uv_area*keep_area or next_area > original_uv_area*1.02:
                continue
            # A collapsed boundary must still be a single non-branching outline.
            test_edges = {}
            for f in test_faces:
                for i in range(3):
                    e = tuple(sorted((f[i], f[(i+1)%3])))
                    test_edges[e] = test_edges.get(e, 0)+1
            boundary_degree = {}
            for e, count in test_edges.items():
                if count > 2:
                    valid = False
                if count == 1:
                    for i in e:
                        boundary_degree[i] = boundary_degree.get(i, 0)+1
            if not valid or any(v != 2 for v in boundary_degree.values()):
                continue
            vertices, faces, face_ids = test_vertices, test_faces, test_ids
            accepted = True
            break
        if not accepted:
            break
    used = sorted({i for f in faces for i in f})
    mapping = {old: new for new, old in enumerate(used)}
    error = max(math.sqrt(dot(sub(vertices[i]['p'], p), sub(vertices[i]['p'], p))) for i in used for p in vertices[i]['originals'])
    stats = {'source_triangles': before, 'triangles': len(faces),
             'uv_area_ratio': sum(abs(uv_area(vertices, f)) for f in faces)/max(original_uv_area, 1e-20),
             'max_point_error': error}
    return [{k: vertices[i][k] for k in ('p', 'uv', 'n')} for i in used], [tuple(mapping[i] for i in f) for f in faces], stats


def select_spatial(groups, budget, height, lod):
    """Greedy coverage in 3D rather than largest outer card in angular bins.

    A crown is sampled at its original twig centres; the vertical axis uses the
    same metric as radial axes. High and low extrema seed the sequence so a tiny
    far budget cannot accidentally consume only one end of the crown.
    """
    if not groups:
        return []
    groups = sorted(groups, key=lambda g: g['id'])
    centres = [tuple(g['center']) for g in groups]
    areas = sorted(max(g['area'], 1e-8) for g in groups)
    median_area = areas[len(areas)//2]
    distance = [float('inf')]*len(groups)
    chosen, selected, cost = [], set(), 0
    seeds = [max(range(len(groups)), key=lambda i: (centres[i][2], -groups[i]['id'])),
             min(range(len(groups)), key=lambda i: (centres[i][2], groups[i]['id']))]
    for unused in range(len(groups)):
        eligible = [i for i, g in enumerate(groups) if i not in selected and cost+g['tris'] <= budget]
        if not eligible:
            break
        if seeds:
            i = seeds.pop(0)
            if i not in eligible:
                continue
        else:
            def score(i):
                # Area is only a mild tiebreaker. No preference for the outer
                # radius, which previously removed the crown's interior volume.
                area_weight = .85+.15*min(1.5, math.sqrt(groups[i]['area']/median_area))
                return (distance[i]*area_weight/math.sqrt(groups[i]['tris']), -groups[i]['id'])
            i = max(eligible, key=score)
        selected.add(i)
        chosen.append(groups[i])
        cost += groups[i]['tris']
        for j in range(len(groups)):
            delta = sub(centres[j], centres[i])
            distance[j] = min(distance[j], dot(delta, delta))
    return chosen


def baseline_selection(groups, budget, height, lod):
    """The published .24 selection, retained only as an area-budget reference."""
    levels, sectors = (18, 12, 9)[lod], (14, 10, 6)[lod]
    maximum_radius = max(math.hypot(*g['center'][:2]) for g in groups)
    bins = {}
    for g in groups:
        c = g['center']
        h = min(levels-1, int(c[2]/height*levels))
        angle = int((math.atan2(c[1], c[0])+math.pi)/math.tau*sectors)%sectors
        score = g['area']*(.72+.28*math.hypot(c[0], c[1])/maximum_radius)
        bins.setdefault((h, angle), []).append((score, g))
    for values in bins.values():
        values.sort(key=lambda pair: (-pair[0], pair[1]['id']))
    by_height = {}
    for h, angle in bins:
        by_height.setdefault(h, []).append(angle)
    for h, angles in by_height.items():
        angles.sort(key=lambda a: ((a-h*2)%sectors)*.61803398875%1.0)
    keys = [(h, by_height[h][column]) for column in range(sectors) for h in sorted(by_height) if column < len(by_height[h])]
    chosen, cost, rank = [], 0, 0
    while cost < budget:
        added = False
        for key in keys:
            if rank >= len(bins[key]):
                continue
            g = bins[key][rank][1]
            if cost+g['tris'] <= budget:
                chosen.append(g)
                cost += g['tris']
                added = True
        if not added:
            break
        rank += 1
    return chosen


def attach_branch_support(groups, branches):
    """Associate source sprays with the nearest authored woody segment.

    This only tags existing geometry; it neither moves a twig nor adds branches.
    Bounding radii are a conservative adjacency proxy, not proof of connected
    alpha silhouettes in any particular camera view.
    """
    for g in groups:
        center = tuple(g['center'])
        best = None
        for branch_id, (a, b) in enumerate(branches):
            a, b = tuple(a), tuple(b)
            axis = sub(b, a)
            t = max(0., min(1., dot(sub(center, a), axis)/max(dot(axis, axis), 1e-12)))
            projected = tuple(x+t*y for x, y in zip(a, axis))
            distance = dot(sub(center, projected), sub(center, projected))
            key = (distance, branch_id)
            if best is None or key < best[0]:
                best = (key, branch_id, t)
        g['branch_id'] = best[1] if best else 0
        g['branch_t'] = best[2] if best else math.hypot(*center[:2])
        g['radius'] = max(math.sqrt(dot(sub(v['p'], center), sub(v['p'], center))) for v in g['vertices'])
    return groups


def select_branch_chains(groups, budget, height, lod):
    """Spend the same triangle cap on neighbouring sprays along source branches.

    r1's farthest-point sampling kept small isolated sprays. Here a candidate is
    a local run of up to three neighbouring sprays with the same woody support,
    ranked by retained leaf area per triangle and coarse crown coverage. There
    is no global enlargement or change to any source centre.
    """
    if not groups:
        return []
    groups = sorted(groups, key=lambda g: g['id'])
    low = min(g['center'][2] for g in groups)
    high = max(g['center'][2] for g in groups)
    levels, sectors = (10, 8, 6)[lod], (12, 10, 8)[lod]
    cells = []
    support = {}
    for i, g in enumerate(groups):
        c = g['center']
        band = min(levels-1, int((c[2]-low)/max(high-low, 1e-6)*levels))
        sector = int((math.atan2(c[1], c[0])+math.pi)/math.tau*sectors)%sectors
        cells.append((band, sector))
        support.setdefault(g['branch_id'], []).append(i)
    bundles = []
    for i, g in enumerate(groups):
        neighbours = []
        for j in support[g['branch_id']]:
            if i == j:
                continue
            delta = sub(g['center'], groups[j]['center'])
            distance = math.sqrt(dot(delta, delta))
            # A branch ID alone is insufficient: long source branches can own
            # several separate clusters, so prevent jumps through a bare gap.
            if distance <= (g['radius']+groups[j]['radius'])*1.15:
                neighbours.append((distance/(g['radius']+groups[j]['radius']), j))
        neighbours.sort(key=lambda pair: (pair[0], -groups[pair[1]]['geometry_area']/groups[pair[1]]['tris'], groups[pair[1]]['id']))
        bundles.append(tuple([i]+[j for unused, j in neighbours[:2]]))
    chosen, selected, cost = [], set(), 0
    occupied, height_coverage = {}, {}
    # Keep the original crown's top and bottom twigs even when a tiny far
    # budget would otherwise prefer only broad, high-area middle branches.
    extremes = (max(range(len(groups)), key=lambda i: (groups[i]['center'][2], -groups[i]['id'])),
                min(range(len(groups)), key=lambda i: (groups[i]['center'][2], groups[i]['id'])))
    for index in extremes:
        for i in bundles[index]:
            if i in selected or cost+groups[i]['tris'] > budget:
                continue
            selected.add(i)
            chosen.append(groups[i])
            cost += groups[i]['tris']
            occupied[cells[i]] = occupied.get(cells[i], 0)+1
            height_coverage[cells[i][0]] = height_coverage.get(cells[i][0], 0)+1
    while cost < budget:
        best = None
        for bundle in bundles:
            remaining = tuple(i for i in bundle if i not in selected)
            if not remaining:
                continue
            price = sum(groups[i]['tris'] for i in remaining)
            if cost+price > budget:
                continue
            area = sum(groups[i]['geometry_area'] for i in remaining)
            efficiency = area/price
            # Fill crown bands and azimuths before repeatedly packing the one
            # largest limb, while still avoiding r1's tiny-card preference.
            novelty = sum(1./(1.+occupied.get(cells[i], 0)*1.5) for i in remaining)/len(remaining)
            band_novelty = sum(1./(1.+height_coverage.get(cells[i][0], 0)*.25) for i in remaining)/len(remaining)
            continuity = 1.16 if len(bundle) > 1 else .75
            score = efficiency*(.55+novelty*1.30+band_novelty*.75)*continuity
            key = (score, -groups[remaining[0]]['id'])
            if best is None or key > best[0]:
                best = (key, remaining, price)
        if best is None:
            # Only a few triangles remain: a neighbouring single source spray
            # can fill the budget; never manufacture an isolated replacement quad.
            remaining = [i for i, g in enumerate(groups) if i not in selected and cost+g['tris'] <= budget]
            if not remaining:
                break
            i = max(remaining, key=lambda j: (groups[j]['geometry_area']/groups[j]['tris'], -groups[j]['id']))
            best = (None, (i,), groups[i]['tris'])
        for i in best[1]:
            selected.add(i)
            chosen.append(groups[i])
            occupied[cells[i]] = occupied.get(cells[i], 0)+1
            height_coverage[cells[i][0]] = height_coverage.get(cells[i][0], 0)+1
        cost += best[2]
    return chosen


def branch_adjacency(groups):
    pairs, joined = 0, set()
    for i, a in enumerate(groups):
        for j in range(i+1, len(groups)):
            b = groups[j]
            if a['branch_id'] != b['branch_id']:
                continue
            delta = sub(a['center'], b['center'])
            if dot(delta, delta) <= ((a['radius']+b['radius'])*1.15)**2:
                pairs += 1
                joined.update((i, j))
    return {'same_source_branch_neighbour_pairs': pairs,
            'sprays_with_source_branch_neighbour_fraction': len(joined)/max(len(groups), 1),
            'limitation': 'Source-support and bounding-radius adjacency proxy, not alpha silhouette continuity proof.'}
