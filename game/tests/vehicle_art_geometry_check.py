"""CPU-only exported GLB contract comparison against the preserved 0.1.14 asset.

No Godot import, renderer, user input, or save access. Checks actual vertices,
including tread corners, rather than assuming a nominal wheel radius.
"""
import hashlib
import json
import math
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OLD = ROOT / "evidence/art-0.1.14-backup/assets/vehicle/expedition_truck.glb"
NEW = ROOT / "game/assets/vehicle/expedition_truck.glb"


def matmul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def local_matrix(node):
    if "matrix" in node:
        v = node["matrix"]
        return [[v[j * 4 + i] for j in range(4)] for i in range(4)]
    x, y, z, w = node.get("rotation", [0, 0, 0, 1])
    s = node.get("scale", [1, 1, 1])
    t = node.get("translation", [0, 0, 0])
    r = [[1 - 2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w)],
         [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w)],
         [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)]]
    return [[r[i][j]*s[j] for j in range(3)]+[t[i]] for i in range(3)]+[[0, 0, 0, 1]]


def transform(matrix, point):
    return tuple(sum(matrix[i][j]*point[j] for j in range(3))+matrix[i][3] for i in range(3))


def read_asset(path):
    raw = path.read_bytes()
    length = struct.unpack_from("<I", raw, 12)[0]
    doc = json.loads(raw[20:20+length])
    binary_start = 20+length+8

    def positions(primitive):
        acc = doc["accessors"][primitive["attributes"]["POSITION"]]
        assert acc["componentType"] == 5126 and acc["type"] == "VEC3"
        view = doc["bufferViews"][acc["bufferView"]]
        offset = binary_start+view.get("byteOffset", 0)+acc.get("byteOffset", 0)
        stride = view.get("byteStride", 12)
        return [struct.unpack_from("<3f", raw, offset+i*stride) for i in range(acc["count"])]

    result = {"nodes": {}, "vertices": [], "wheels": {}, "triangles": 0,
              "meshes": len(doc["meshes"]), "materials": len(doc["materials"]),
              "surfaces": sum(len(m["primitives"]) for m in doc["meshes"]),
              "sha256": hashlib.sha256(raw).hexdigest(), "bytes": len(raw)}
    identity = [[int(i == j) for j in range(4)] for i in range(4)]

    def visit(index, parent_path, parent_transform, wheel=None):
        node = doc["nodes"][index]
        name = node.get("name", str(index))
        path_key = parent_path+"/"+name
        matrix = matmul(parent_transform, local_matrix(node))
        result["nodes"][path_key] = local_matrix(node)
        if name in ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]:
            wheel = name
            result["wheels"][wheel] = {"pivot": transform(matrix, (0, 0, 0)), "vertices": [], "triangles": 0}
        if "mesh" in node:
            for primitive in doc["meshes"][node["mesh"]]["primitives"]:
                points = [transform(matrix, p) for p in positions(primitive)]
                count = doc["accessors"][primitive["indices"]]["count"] if "indices" in primitive else len(points)
                assert count % 3 == 0
                result["triangles"] += count//3
                result["vertices"].extend(points)
                if wheel:
                    result["wheels"][wheel]["vertices"].extend(points)
                    result["wheels"][wheel]["triangles"] += count//3
        for child in node.get("children", []):
            visit(child, path_key, matrix, wheel)

    for node in doc["scenes"][doc.get("scene", 0)]["nodes"]:
        visit(node, "", identity)
    result["bounds"] = [[min(v[i] for v in result["vertices"]) for i in range(3)],
                        [max(v[i] for v in result["vertices"]) for i in range(3)]]
    return result


def main():
    old, new = read_asset(OLD), read_asset(NEW)
    checks = []

    def check(name, condition):
        checks.append({"name": name, "passed": bool(condition)})

    check("node hierarchy names unchanged", old["nodes"].keys() == new["nodes"].keys())
    for name, matrix in old["nodes"].items():
        # A static material batch may choose a different authoring object origin
        # when new parts are joined. Its world-space bounds are checked below.
        # Animation pivots and every wheel mesh transform must stay exact.
        if name == "/ExpeditionTruck" or "/Wheel_" in name:
            check("local transform unchanged: "+name, new["nodes"].get(name) == matrix)
    check("original complete body bounds preserved within 1 micrometre",
          max(abs(old["bounds"][a][b]-new["bounds"][a][b]) for a in range(2) for b in range(3)) < 0.000001)
    check("no additional static draw surfaces", new["surfaces"] == old["surfaces"])
    check("no additional material count", new["materials"] == old["materials"])
    check("static asset under 38000 triangles", new["triangles"] < 38000)
    manifest = json.loads((ROOT/"game/assets/vehicle/asset_manifest.json").read_text(encoding="utf-8"))
    check("manifest actual triangle count", manifest["triangles"] == new["triangles"])
    wheel_report = {}
    for wheel in old["wheels"]:
        a, b = old["wheels"][wheel], new["wheels"][wheel]
        # Exporter may split vertices for a newly differing mask. Compare the
        # complete geometric point set; triangle count is checked independently.
        cloud_a = sorted(set(tuple(round(v, 8) for v in p) for p in a["vertices"]))
        cloud_b = sorted(set(tuple(round(v, 8) for v in p) for p in b["vertices"]))
        check(wheel+" actual vertex positions unchanged", cloud_a == cloud_b)
        check(wheel+" triangle count unchanged", a["triangles"] == b["triangles"])
        check(wheel+" pivot unchanged", a["pivot"] == b["pivot"])
        pivot = b["pivot"]
        rolled_minima = [min((p[1]-pivot[1])*math.cos(roll)-(p[2]-pivot[2])*math.sin(roll)+pivot[1]
                            for p in b["vertices"]) for roll in [0, .31, .79, 1.23, 2.71]]
        wheel_report[wheel] = {"pivot": pivot, "unique_vertex_positions": len(cloud_b),
                              "triangles": b["triangles"], "sample_roll_lowest_y_m": rolled_minima,
                              "maximum_contact_radius_m": max(math.hypot(p[1]-pivot[1], p[2]-pivot[2]) for p in b["vertices"])}
    budget = lambda d: {k: d[k] for k in ["triangles", "meshes", "materials", "surfaces", "bytes", "bounds", "sha256"]}
    report = {"checks": checks, "passed": sum(c["passed"] for c in checks),
              "failed": sum(not c["passed"] for c in checks), "before": budget(old), "after": budget(new),
              "wheel_geometry": wheel_report, "native_render_tested": False}
    (ROOT/"evidence/vehicle-art-v0115-geometry.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(json.dumps({k: report[k] for k in ["passed", "failed", "before", "after"]}, indent=2))
    raise SystemExit(1 if report["failed"] else 0)


if __name__ == "__main__":
    main()
