"""Fetch bounded CC0 plant texture maps, verify hashes, and pack game textures.

No source models are fetched. Geometry is authored in world_art.gd. Original
maps stay in evidence, outside the game package. Requires existing Pillow only.
"""
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
import json
import urllib.request
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'game/assets/environment/foliage'
CACHE = ROOT / 'evidence/foliage-source-cache-0.1.12'
OUT.mkdir(parents=True, exist_ok=True)
CACHE.mkdir(parents=True, exist_ok=True)
SPECS = [
    ('fir_tree_01','twig_diff','jpg',371741,'d267b1117a5d6dbbbd620bd997fb498e'),
    ('fir_tree_01','twig_alpha','png',371026,'02ab808c8b2ff77ad9fdb2f92892db80'),
    ('fir_tree_01','twig_nor_gl','png',1825146,'300954dfeee0541ad8512db4616de3c1'),
    ('fir_tree_01','twig_arm','jpg',407309,'b0d09189350cb716533c1590fec8f8a4'),
    ('fir_tree_01','bark_diff','jpg',776567,'93265c0d9fbd3cf17deabdb68aa8b5e9'),
    ('fir_tree_01','bark_nor_gl','png',5778805,'2210cba4d4f7474a3e195c81f3b47093'),
    ('fir_tree_01','bark_arm','jpg',789264,'4e48a7fa876a1ad47401fe86277a4373'),
    ('grass_medium_02','diff','jpg',161235,'4bb5230e09358d60dd767331685b2d36'),
    ('grass_medium_02','alpha','png',110617,'b231cd6a1b5eb7ae21e7c2e626f8318c'),
    ('grass_medium_02','nor_gl','png',625476,'f135bfb74a1af3c4e1ace04bae565d88'),
    ('grass_medium_02','arm','jpg',241181,'2b7a7e6f8b71fd2da62cf172d4784bbb'),
    ('grass_medium_02','dry_diff','jpg',157463,'c75d7c4c3e5e1cee70a0fea1b4b656ae'),
]

def fetch(spec):
    asset, channel, fmt, expected_size, expected_md5 = spec
    name = '%s_%s_1k.%s' % (asset, channel, fmt)
    url = 'https://dl.polyhaven.org/file/ph-assets/Models/%s/1k/%s/%s' % (fmt, asset, name)
    path = CACHE / name
    if path.exists():
        data = path.read_bytes()
    else:
        req = urllib.request.Request(url, headers={'User-Agent':'HavenExpedition/0.1.12 asset preparation'})
        with urllib.request.urlopen(req, timeout=60) as response:
            data = response.read(expected_size + 1)
    assert len(data) == expected_size, (name, len(data), expected_size)
    assert hashlib.md5(data).hexdigest() == expected_md5, name
    im = Image.open(io.BytesIO(data))
    assert im.size == (1024,1024), (name, im.size)
    path.write_bytes(data)
    return {'asset':asset,'channel':channel,'url':url,'asset_page':'https://polyhaven.com/a/'+asset,
            'metadata_url':'https://api.polyhaven.com/files/'+asset,'bytes':len(data),'dimensions':[1024,1024],
            'md5':expected_md5,'sha256':hashlib.sha256(data).hexdigest(),'license':'CC0',
            'license_url':'https://polyhaven.com/license','cache_file':str(path.relative_to(ROOT))}

def im(asset, channel, fmt):
    image = Image.open(CACHE / ('%s_%s_1k.%s' % (asset,channel,fmt)))
    if image.mode in ('I','I;16'):
        image=image.point(lambda x:x*(1.0/257.0)).convert('L')
    return image.convert('RGB')

def save_rgba(name, rgb, alpha):
    image = rgb.convert('RGBA')
    image.putalpha(alpha.convert('L'))
    image.save(OUT / name, optimize=True)

if __name__ == '__main__':
    with ThreadPoolExecutor(max_workers=4) as pool:
        sources = list(pool.map(fetch, SPECS))
    for kind,asset,prefix in [('fir','fir_tree_01','twig_'),('grass','grass_medium_02','')]:
        save_rgba(kind+'_albedo.png',im(asset,prefix+'diff','jpg'),im(asset,prefix+'alpha','png'))
        # OpenGL tangent normal RGB + measured roughness in alpha; shader uses two
        # texture samples. ARM is AO(R), roughness(G), metallic(B).
        save_rgba(kind+'_normal_roughness.png',im(asset,prefix+'nor_gl','png'),im(asset,prefix+'arm','jpg').getchannel('G'))
    save_rgba('grass_dry_albedo.png',im('grass_medium_02','dry_diff','jpg'),im('grass_medium_02','alpha','png'))
    im('fir_tree_01','bark_diff','jpg').save(OUT/'bark_albedo.png',optimize=True)
    save_rgba('bark_normal_roughness.png',im('fir_tree_01','bark_nor_gl','png'),im('fir_tree_01','bark_arm','jpg').getchannel('G'))
    derivatives=[]
    for path in sorted(OUT.glob('*.png')):
        data=path.read_bytes()
        derivatives.append({'path':'res://assets/environment/foliage/'+path.name,'dimensions':[1024,1024],
                            'sha256':hashlib.sha256(data).hexdigest(),'bytes':len(data)})
        # Shader-only runtime textures are not automatically detected as 3D by
        # the editor. Supply their mip policy before the first import.
        resource='res://assets/environment/foliage/'+path.name
        digest=hashlib.md5(resource.encode('utf-8')).hexdigest()
        imported='res://.godot/imported/'+path.name+'-'+digest+'.ctex'
        settings='''[remap]
importer="texture"
type="CompressedTexture2D"
path="%s"
metadata={"vram_texture":false}
[deps]
source_file="%s"
dest_files=["%s"]
[params]
compress/mode=0
compress/high_quality=false
compress/lossy_quality=0.7
compress/normal_map=2
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/size_limit=0
detect_3d/compress_to=0
''' % (imported,resource,imported)
        Path(str(path)+'.import').write_text(settings,encoding='utf-8')
    manifest={'provider':'Poly Haven','license':'CC0','license_url':'https://polyhaven.com/license',
              'source_kind':'Downloaded photographic PBR plant maps; not original or AI-generated textures.',
              'geometry':'Original branch, trunk and groundcover meshes authored by Haven world_art.gd; no downloaded models.',
              'processing':'RGB diffuse plus original alpha; OpenGL normal RGB plus original ARM green roughness; 8-bit PNG, no painted changes.',
              'sources':sources,'derivatives':derivatives,'source_download_bytes':sum(x['bytes'] for x in sources),
              'estimated_uncompressed_gpu_bytes_with_full_mips':len(derivatives)*1024*1024*4*4//3}
    (OUT.parent/'foliage_sources.json').write_text(json.dumps(manifest,indent=2),encoding='utf-8')
    print(json.dumps({'sources':len(sources),'download_bytes':manifest['source_download_bytes'],
                      'derived_maps':len(derivatives),'estimated_gpu_bytes':manifest['estimated_uncompressed_gpu_bytes_with_full_mips']}))
