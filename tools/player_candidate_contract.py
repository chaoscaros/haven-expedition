"""Read-only candidate comparison against the current production character."""
import argparse
import hashlib
import json
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--candidate-dir', required=True, type=Path)
options = parser.parse_args()
candidate = options.candidate_dir.resolve()
formal = ROOT / 'game/assets/player'
manifest = json.loads((candidate / 'manifest.json').read_text(encoding='utf-8'))
baseline = json.loads((formal / 'manifest.json').read_text(encoding='utf-8'))
profile = json.loads((ROOT / 'tools/player_sources/rig_grip_profile.json').read_text(encoding='utf-8'))


def load_glb(path):
    data = path.read_bytes()
    assert data[:4] == b'glTF' and struct.unpack_from('<I', data, 8)[0] == len(data)
    offset = 12
    chunks = {}
    while offset < len(data):
        size, tag = struct.unpack_from('<I4s', data, offset)
        chunks[tag] = data[offset + 8:offset + 8 + size]
        offset += 8 + size
    return json.loads(chunks[b'JSON']), chunks[b'BIN\0']


def geometry(glb, blob, mesh_name):
    node = next(item for item in glb['nodes'] if item.get('name') == mesh_name and 'mesh' in item)
    mesh = glb['meshes'][node['mesh']]
    fields = []
    for primitive in mesh['primitives']:
        attributes = dict(primitive['attributes'])
        attributes['INDICES'] = primitive['indices']
        for key, index in sorted(attributes.items()):
            accessor = glb['accessors'][index]
            view = glb['bufferViews'][accessor['bufferView']]
            dimensions = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}[accessor['type']]
            component_size = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}[accessor['componentType']]
            width = dimensions * component_size
            stride = view.get('byteStride', width)
            start = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
            payload = b''.join(blob[start + i * stride:start + i * stride + width] for i in range(accessor['count']))
            fields.append((key, accessor['count'], accessor['type'], accessor['componentType'], hashlib.sha256(payload).hexdigest()))
    return fields


def vertex_skin_signature(glb, blob, mesh_name):
    """Ignore exporter vertex order, retaining positions and every skin weight.

    Blender's sealed n-gons may retriangulate/reorder while keeping the same
    surface. Coordinates are quantized at one micrometre solely for float32
    roundoff (observed baseline/rebuild cap difference: 2.98e-8 metres).
    Triangle totals are checked separately; raw hashes remain in the report.
    """
    node = next(item for item in glb['nodes'] if item.get('name') == mesh_name and 'mesh' in item)
    signatures = []
    for primitive in glb['meshes'][node['mesh']]['primitives']:
        columns = []
        for key, index in sorted(primitive['attributes'].items()):
            if key != 'POSITION' and not key.startswith(('JOINTS_', 'WEIGHTS_')):
                continue
            accessor = glb['accessors'][index]
            view = glb['bufferViews'][accessor['bufferView']]
            dimensions = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[accessor['type']]
            code = {5120: 'b', 5121: 'B', 5122: 'h', 5123: 'H', 5125: 'I', 5126: 'f'}[accessor['componentType']]
            width = struct.calcsize(code) * dimensions
            stride = view.get('byteStride', width)
            start = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
            values = [struct.unpack_from('<' + code * dimensions, blob, start + i * stride) for i in range(accessor['count'])]
            columns.append((key, values))
        signatures.append(sorted(tuple((key, tuple(round(value, 6) for value in values[i])) for key, values in columns) for i in range(len(columns[0][1]))))
    return signatures


document, binary = load_glb(candidate / 'survivor.glb')
reference, reference_binary = load_glb(formal / 'survivor.glb')
protected = ['HeadMesh', 'Eye_L', 'Eye_R', 'Iris_L', 'Iris_R', 'Gloves', 'Boots', 'PantsLower', 'KnitCap', 'KnitBand', 'Eyebrows']
checks = {
    'candidate_hash_matches': hashlib.sha256((candidate / 'survivor.glb').read_bytes()).hexdigest() == manifest['sha256'],
    'formal_hash_matches': hashlib.sha256((formal / 'survivor.glb').read_bytes()).hexdigest() == baseline['sha256'],
    'entire_rig_unchanged': manifest['rig'] == baseline['rig'],
    '45_bone_rest_contract_unchanged': len(manifest['bones']) == 45 and manifest['bones'] == baseline['bones'],
    'within_60000_triangles': manifest['triangles'] <= 60000,
    '8_materials': len(document['materials']) == 8,
    'all_images_embedded': all('bufferView' in entry and 'uri' not in entry for entry in document['images']),
}
for field in ('palm_grips', 'finger_curls', 'wheel_grip_tilt_radians'):
    checks['frozen_' + field] = manifest['rig'][field] == profile[field]
for mesh in protected:
    checks['protected_vertex_skin_' + mesh] = vertex_skin_signature(document, binary, mesh) == vertex_skin_signature(reference, reference_binary, mesh)
    checks['protected_triangle_count_' + mesh] = manifest['meshes'][mesh]['triangles'] == baseline['meshes'][mesh]['triangles']
checks['first_person_cut_topology_count_unchanged'] = manifest['meshes']['FPArms'] == baseline['meshes']['FPArms']
report = {
    'passed': all(checks.values()), 'checks': checks,
    'candidate_sha256': manifest['sha256'], 'baseline_sha256': baseline['sha256'],
    'candidate_triangles': manifest['triangles'], 'baseline_triangles': baseline['triangles'],
    'garment_shape': manifest.get('garment_shape'),
    'raw_geometry_byte_equal': {mesh: geometry(document, binary, mesh) == geometry(reference, reference_binary, mesh) for mesh in protected},
    'vertex_skin_precision': 'Position and every joint/weight compared independent of export order; float32 values rounded to 6 decimals (1 micrometre positions). Raw all-attribute byte comparisons retained separately. Existing cap regeneration can alter normals by about 0.0001 and UVs by about 0.000001; those are not asserted byte-equal.',
    'generator_sha256': {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in sorted((ROOT / 'tools').glob('player_*.py')) + [ROOT / 'tools/generate_player.py', ROOT / 'tools/generate_player_materials.py']},
    'limits': 'Raw asset comparison only. Native cloth appearance, pose deformation and performance remain separate acceptance.',
}
(candidate / 'source-contract-check.json').write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
print(json.dumps(report, ensure_ascii=False))
raise SystemExit(0 if report['passed'] else 1)
