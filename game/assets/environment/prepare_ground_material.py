"""Reproducible channel packing of the already vendored CC0 ground scans.
No downloads, resizing, generated imagery or changes to the original source files.
"""
from pathlib import Path
import hashlib
import json
from PIL import Image

folder = Path(__file__).resolve().parent
textures = folder.parent / 'textures' / 'polyhaven'
target = folder / 'forest_normal_roughness.png'
normal_path = textures / 'forest_ground_04' / 'normal.jpg'
roughness_path = textures / 'forest_ground_04' / 'roughness.jpg'
normal = Image.open(normal_path).convert('RGB')
roughness = Image.open(roughness_path).convert('L')
assert normal.size == roughness.size == (1024, 1024)
Image.merge('RGBA', (*normal.split(), roughness)).save(target)
source_records = []
for path in [normal_path, roughness_path]:
    source_records.append({'path': 'res://' + path.relative_to(folder.parents[1]).as_posix(),
                           'sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
manifest = {'provider': 'Poly Haven', 'asset': 'forest_ground_04', 'license': 'CC0',
            'asset_page': 'https://polyhaven.com/a/forest_ground_04',
            'license_url': 'https://polyhaven.com/license',
            'processing': 'Existing 1K OpenGL normal RGB plus roughness alpha; no visual painting or new source acquisition.',
            'sources': source_records,
            'output': {'path': 'res://assets/environment/' + target.name,
                       'sha256': hashlib.sha256(target.read_bytes()).hexdigest(),
                       'width': 1024, 'height': 1024}}
(folder / 'ground_art_sources.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
print(json.dumps(manifest['output']))
