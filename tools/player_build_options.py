"""Shared explicit-output contract for reproducible Blender character builds."""
from pathlib import Path
import argparse
import hashlib
import json
import sys

PROJECT = Path(__file__).resolve().parent.parent


def build_options(default_output='evidence/player-v0122-build'):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output-dir', type=Path, default=PROJECT / default_output)
    parser.add_argument('--skip-render', action='store_true')
    parser.add_argument('--publish', action='store_true', help='Explicitly replace the production player asset')
    args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    options = parser.parse_args(args)
    options.output_dir = options.output_dir.resolve()
    options.asset_dir = PROJECT / 'game/assets/player' if options.publish else options.output_dir
    options.output_dir.mkdir(parents=True, exist_ok=True)
    options.asset_dir.mkdir(parents=True, exist_ok=True)
    return options


def verify_sources(manifest_path):
    manifest = json.loads(Path(manifest_path).read_text(encoding='utf-8'))
    for entry in manifest['files']:
        path = PROJECT / entry['project_source_path']
        data = path.read_bytes()
        if len(data) != entry['bytes'] or hashlib.sha256(data).hexdigest() != entry['sha256']:
            raise RuntimeError('Character source hash mismatch: ' + str(path))
    return manifest
