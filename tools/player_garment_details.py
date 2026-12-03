"""Small surface-following garment construction, sharing the original skin."""
import bpy, bmesh, math
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from mathutils.geometry import barycentric_transform


def apply_garment_details(arm, materials):
    report = {}
    for name in ('JacketFull', 'FPArms', 'PantsLower', 'Boots'):
        target = bpy.data.objects[name]
        if name == 'JacketFull':
            # Tuck the coarse cut neck envelope beneath a continuous folded edge.
            # The opening remains open; only the last few millimetres are tucked.
            for vertex in target.data.vertices:
                if vertex.co.z > 1.448 and abs(vertex.co.x) < .14 and abs(vertex.co.y) < .14:
                    angle = math.atan2((vertex.co.y - .014) / .078, vertex.co.x / .096)
                    ceiling = 1.482 - .014 * max(0, math.sin(angle))
                    blend = max(0, min(1, (vertex.co.z - 1.448) / max(.012, ceiling - 1.451)))
                    blend = blend * blend * (3 - 2 * blend)
                    vertex.co.x += (.096 * math.cos(angle) - vertex.co.x) * blend
                    vertex.co.y += (.014 + .078 * math.sin(angle) - vertex.co.y) * blend
                    vertex.co.z = min(vertex.co.z, ceiling)
            target.data.update()
        target.data.calc_loop_triangles()
        source_triangles = [tuple(t.vertices) for t in target.data.loop_triangles]
        source_points = [v.co.copy() for v in target.data.vertices]
        tree = BVHTree.FromPolygons(source_points, source_triangles, all_triangles=True)
        parts = []

        def hit(origin, direction):
            location, normal, _, _ = tree.ray_cast(Vector(origin), Vector(direction))
            return (location, normal) if location is not None else None

        def nearest(point):
            location, normal, _, _ = tree.find_nearest(Vector(point))
            return (location, normal) if location is not None else None

        def front(x, z): return hit((x, 1, z), (0, -1, 0))

        def skin_detail(label, vertices, faces, material):
            mesh = bpy.data.meshes.new(label); mesh.from_pydata(vertices, [], faces); mesh.update()
            obj = bpy.data.objects.new(label, mesh); bpy.context.collection.objects.link(obj)
            obj.data.materials.append(material)
            for group in target.vertex_groups: obj.vertex_groups.new(name=group.name)
            for index, point in enumerate(vertices):
                location, _, triangle_index, _ = tree.find_nearest(point)
                indices = source_triangles[triangle_index]
                barycentric = barycentric_transform(location, *(source_points[i] for i in indices), Vector((1,0,0)), Vector((0,1,0)), Vector((0,0,1)))
                weighted = {}; total = sum(max(0.0, component) for component in barycentric)
                for vi, component in zip(indices, barycentric):
                    contribution = max(0.0, component)
                    for weight in target.data.vertices[vi].groups:
                        group_name = target.vertex_groups[weight.group].name
                        weighted[group_name] = weighted.get(group_name, 0.0) + weight.weight * contribution
                for group_name, weight in weighted.items(): obj.vertex_groups[group_name].add([index], weight / total, 'REPLACE')
            uv = mesh.uv_layers.new(name='UVMap')
            for polygon in mesh.polygons:
                polygon.use_smooth = True
                for li in polygon.loop_indices:
                    vi = mesh.loops[li].vertex_index; uv.data[li].uv = ((vi % 3) / 2, (vi // 3) / 8)
            parts.append(obj)

        def ridge(label, samples, width, material, height=.0015):
            samples = [sample for sample in samples if sample is not None]
            if len(samples) < 2: return
            vertices = []; faces = []
            for index, (point, normal) in enumerate(samples):
                tangent = samples[min(index + 1, len(samples) - 1)][0] - samples[max(0, index - 1)][0]
                if tangent.length < .000001: tangent = Vector((0, 0, 1))
                across = tangent.normalized().cross(normal).normalized()
                for u, lift in ((-1, .0008), (0, height), (1, .0008)):
                    vertices.append(point + across * width * u + normal * lift)
            for row in range(len(samples) - 1):
                for col in range(2):
                    i = row * 3 + col; faces.append((i, i + 1, i + 4, i + 3))
            skin_detail(label, vertices, faces, material)

        def collar_tube():
            vertices = []; faces = []; rows = 81; sides = 8
            for i in range(rows):
                angle = 2 * math.pi * i / (rows - 1)
                center = Vector((.096 * math.cos(angle), .014 + .078 * math.sin(angle), 1.482 - .014 * max(0, math.sin(angle))))
                outward = Vector((math.cos(angle), math.sin(angle), 0))
                for j in range(sides):
                    phase = 2 * math.pi * j / sides
                    vertices.append(center + outward * (.0035 * math.cos(phase)) + Vector((0, 0, .0030 * math.sin(phase))))
            for row in range(rows - 1):
                for j in range(sides):
                    a = row * sides + j; b = row * sides + (j + 1) % sides
                    faces.append((a, b, b + sides, a + sides))
            faces.extend([tuple(reversed(range(sides))), tuple((rows - 1) * sides + j for j in range(sides))])
            skin_detail('FoldedCollarEdge', vertices, faces, materials['canvas'])

        if name in ('JacketFull', 'FPArms'):
            # An actual layered 18 mm cuff follows the sleeve, not the hand.
            for side in ('L', 'R'):
                wrist = arm.data.bones['Hand_' + side].head_local
                axis = (wrist - arm.data.bones['Forearm_' + side].head_local).normalized()
                a = axis.cross(Vector((0, 0, 1))).normalized(); b = axis.cross(a).normalized()
                for distance, width, material in ((-.020, .006, materials['knit']), (-.008, .0025, materials['pants'])):
                    center = wrist + axis * distance
                    ring = []
                    for i in range(33):
                        angle = 2 * math.pi * i / 32; direction = a * math.cos(angle) + b * math.sin(angle)
                        ring.append(hit(center + direction * .13, -direction))
                    ridge('Cuff_' + side, ring, width, material, .0022)
            if name == 'JacketFull':
                # Narrow folded collar binding, with the same front opening.
                collar_tube()
                ridge('FrontZipperTrack', [front(0, .917 + i * .008) for i in range(64)], .0035, materials['rubber'], .0017)
                for i in range(74):
                    z = .926 + i * .0065
                    ridge('ZipperTooth', [front(-.0038, z), front(.0038, z + .001)], .00105, materials['leather'], .0030)
                # Pull tab is small enough to read as hardware, not a chest plate.
                ridge('ZipperPull', [front(.004, 1.421), front(.008, 1.414), front(.008, 1.403), front(.002, 1.400), front(-.001, 1.413), front(.004, 1.421)], .0014, materials['rubber'], .004)
                for sign in (-1, 1):
                    ridge('ChestYokeSeam', [front(sign * (.012 + i * .008), 1.321 - .04 * (i / 19) ** 1.3) for i in range(20)], .00145, materials['pants'])
                    ridge('JacketPanelSeam', [front(sign * (.115 + .023 * math.sin(i / 24 * math.pi)), .925 + i * .014) for i in range(25)], .0013, materials['pants'])
                    # Stitch along the existing angled pocket lip.
                    ridge('PocketStitch', [front(sign * (.09 + i * .009), 1.104 - i * .012) for i in range(8)], .00125, materials['leather'])
                hem = []
                for i in range(65):
                    angle = 2 * math.pi * i / 64; direction = Vector((math.cos(angle), math.sin(angle), 0))
                    hem.append(hit(Vector((0, 0, .901)) + direction * .40, -direction))
                ridge('HemBinding', hem, .0035, materials['pants'])

        elif name == 'PantsLower':
            for side, sign in (('L', 1), ('R', -1)):
                samples = []
                for i in range(47):
                    z = .195 + i * .015
                    samples.append(hit((sign * .7, .015, z), (-sign, 0, 0)))
                ridge('TrouserOutsideSeam', samples, .0016, materials['knit'], .0018)
                knee = arm.data.bones['Shin_' + side].head_local
                for offset in (-.055, .065):
                    samples = [front(knee.x + .062 * math.cos(math.pi * i / 20), knee.z + offset - .012 * math.sin(math.pi * i / 20)) for i in range(21)]
                    ridge('ArticulatedKneeStitch', samples, .0013, materials['knit'], .0015)

        elif name == 'Boots':
            for side in ('L', 'R'):
                ankle = arm.data.bones['Foot_' + side].head_local
                ring = []
                for i in range(41):
                    angle = 2 * math.pi * i / 40; direction = Vector((math.cos(angle), math.sin(angle), 0))
                    ring.append(hit(Vector((ankle.x, ankle.y + .002, .175)) + direction * .15, -direction))
                ridge('BootShaftBinding', ring, .003, materials['rubber'], .0018)
                # Distinct toe cap / vamp construction and three short lace runs.
                samples = [hit((ankle.x - .045 + i * .0045, ankle.y + .078 + .012 * math.sin(math.pi * i / 20), .40), (0, 0, -1)) for i in range(21)]
                ridge('BootToeCapSeam', samples, .0016, materials['rubber'], .0020)
                for z in (.126, .142, .158):
                    ridge('BootLace', [front(ankle.x - .017, z), front(ankle.x, z + .002), front(ankle.x + .017, z)], .0016, materials['rubber'], .0025)
                for sign in (-1, 1):
                    ridge('BootQuarterSeam', [nearest((ankle.x + sign * .046, ankle.y + .014 + .03 * i / 13, .174 - i * .007)) for i in range(14)], .0014, materials['rubber'])

        before = sum(len(p.vertices) - 2 for p in target.data.polygons)
        if parts:
            bpy.ops.object.select_all(action='DESELECT'); target.select_set(True)
            for part in parts: part.select_set(True)
            bpy.context.view_layer.objects.active = target; bpy.ops.object.join()
        after = sum(len(p.vertices) - 2 for p in target.data.polygons)
        report[name] = {'added_triangles': after - before, 'detail_groups': len(parts), 'method': 'surface-following construction, closest triangle barycentric interpolation of original normalized skin weights'}
    return report
