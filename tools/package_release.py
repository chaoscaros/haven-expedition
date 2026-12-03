"""Package the portable Windows build with UTF-8 entry names and verify CRCs."""
from pathlib import Path
import hashlib
import json
import re
import zipfile

root = Path(__file__).resolve().parents[1]
version_match = re.search(r'^config/version="([0-9]+\.[0-9]+\.[0-9]+)"$', (root / "game/project.godot").read_text(encoding="utf-8-sig"), re.MULTILINE)
if not version_match:
    raise ValueError("Missing semantic project version")
version = version_match.group(1)
output = root / "dist" / f"归途-可玩原型-{version}-Windows.zip"
if output.exists():
    raise FileExistsError(f"Preserve the previous package: {output}")

def validate_cmd_bytes(name: str, data: bytes) -> None:
    """cmd.exe requires the tested Windows line endings, including inside ZIPs."""
    data.decode("utf-8")
    if data.startswith(b"\xef\xbb\xbf") or b"\n" in data.replace(b"\r\n", b"") or not data.endswith(b"\r\n"):
        raise ValueError(f"Invalid Windows CMD encoding or line endings: {name}")

source_manifests = [
    "game/assets/textures/polyhaven/sources.json",
    "game/assets/environment/foliage_sources.json",
    "game/assets/environment/forest/forest_sources.json",
    "game/assets/environment/ground_art_sources.json",
    "game/assets/environment/sky/sources.json",
    "game/assets/environment/cabin_wallpaper_sources.json",
    "game/assets/ui/sources.json",
    "game/assets/home_art/manifest.json",
    "game/assets/cabin_interior/manifest.json",
    "game/assets/cabin_interior/botanical_sources.json",
    "game/assets/cabin_interior/fixture_manifest.json",
    "game/assets/vehicle/asset_manifest.json",
    "game/assets/route_art/manifest.json",
    "game/assets/player/manifest.json",
    "game/assets/player/source_manifest.json",
    "tools/player_sources/skin/source_manifest.json",
    "game/assets/player/material_provenance.json",
]
asset_sources = {
    "project": f"归途 {version} · 生存与远征",
    "sources": [{"manifest": name, "details": json.loads((root / name).read_text(encoding="utf-8-sig"))}
                for name in source_manifests],
}
(root / "build/ASSET_SOURCES.json").write_text(json.dumps(asset_sources, ensure_ascii=False, indent=2), encoding="utf-8")
for license_name in ["MAKEHUMAN_ASSETS_CC0.md", "MAKEHUMAN_LICENSE_SCOPE.md", "PLAYER_ART_SOURCES.md"]:
    (root / "build" / license_name).write_bytes((root / "game/assets/player" / license_name).read_bytes())
entries = [
    "build/HavenExpedition.exe",
    "build/HavenExpedition.pck",
    "build/LICENSES.txt",
    "build/ASSET_SOURCES.json",
    "build/MAKEHUMAN_ASSETS_CC0.md",
    "build/MAKEHUMAN_LICENSE_SCOPE.md",
    "build/PLAYER_ART_SOURCES.md",
    "开始游戏.cmd",
    "远程预览（90秒自动关闭）.cmd",
    "tools/remote_preview.ps1",
    "快速开始.txt",
]
output.parent.mkdir(exist_ok=True)
(root / "evidence").mkdir(exist_ok=True)
for name in entries:
    if name.endswith(".cmd"):
        validate_cmd_bytes(name, (root / name).read_bytes())
with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
    for name in entries:
        archive.write(root / name, arcname=name)
with zipfile.ZipFile(output) as archive:
    assert archive.namelist() == entries, "Entry names must preserve Chinese Unicode"
    assert archive.testzip() is None, "Archive CRC validation failed"
    for name in entries:
        if name.endswith(".cmd"):
            validate_cmd_bytes(name, archive.read(name))
manifest = {
    "package": output.name,
    "bytes": output.stat().st_size,
    "sha256": hashlib.sha256(output.read_bytes()).hexdigest(),
    "entries": entries,
    "crc_check": "passed",
    "filename_unicode_check": "passed",
    "windows_cmd_encoding_check": "passed",
    "includes_player_save": False,
}
(root / "evidence" / "package.json").write_text(
    json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8"
)
print(json.dumps(manifest, ensure_ascii=True))
