"""Integrate one reviewed, checked character candidate without regenerating it."""
from pathlib import Path
from datetime import datetime
import argparse
import hashlib
import json
import re
import shutil

project = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--candidate-dir', type=Path, required=True)
parser.add_argument('--target-version', required=True, help='Reviewed iteration version, e.g. 0.1.23')
args = parser.parse_args()
if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', args.target_version):
    parser.error('target-version must be a semantic version')
candidate = args.candidate_dir.resolve()
manifest = json.loads((candidate / 'manifest.json').read_text(encoding='utf-8'))
report = json.loads((candidate / 'asset-check.json').read_text(encoding='utf-8'))
profile = json.loads((project / 'tools/player_sources/rig_grip_profile.json').read_text(encoding='utf-8'))
binary = (candidate / 'survivor.glb').read_bytes()
digest = hashlib.sha256(binary).hexdigest()
assert manifest['sha256'] == digest and manifest['bytes'] == len(binary), 'Candidate content mismatch'
assert report['passed'] and report['asset_sha256'] == digest, 'Run the raw asset check on this exact candidate first'
for field in ('palm_grips', 'finger_curls', 'wheel_grip_tilt_radians'):
    assert manifest['rig'][field] == profile[field], 'Candidate grip profile is stale: ' + field
assert manifest['triangles'] <= 60000 and len(manifest['bones']) == 45
provenance = (candidate / 'material_provenance.json').read_bytes()
destination = project / 'game/assets/player'
backup = project / 'evidence' / ('player-before-material-' + datetime.now().strftime('%Y%m%d-%H%M%S'))
backup.mkdir(parents=True, exist_ok=False)
for filename in ('survivor.glb', 'manifest.json', 'material_provenance.json'):
    if (destination / filename).exists(): shutil.copy2(destination / filename, backup / filename)
manifest['asset'] = 'res://assets/player/survivor.glb'
manifest['stage'] = args.target_version + ' 已接入候选；原生视觉验收以 docs/ai/STATE.json 为准'
for filename, data in (
    ('survivor.glb', binary),
    ('manifest.json', json.dumps(manifest, ensure_ascii=False, indent=2).encode('utf-8')),
    ('material_provenance.json', provenance),
):
    temporary = destination / (filename + '.tmp')
    temporary.write_bytes(data)
    temporary.replace(destination / filename)
print(json.dumps({'asset_sha256': digest, 'backup': str(backup), 'triangles': manifest['triangles']}))
