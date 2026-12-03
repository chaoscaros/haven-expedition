"""Render reproducible offline garment views from a freshly built candidate.

Uses the candidate's authored lights/materials without changing production.
These are Blender inspection images, not game capture or performance evidence.
"""
import argparse
from pathlib import Path
import sys
import bpy
from mathutils import Vector

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--candidate-dir', required=True, type=Path)
args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
options = parser.parse_args(args)
candidate = options.candidate_dir.resolve()


def render(filename, position, target, scale):
    scene = bpy.context.scene
    scene.camera.location = position
    scene.camera.rotation_euler = (Vector(target) - scene.camera.location).to_track_quat('-Z', 'Y').to_euler()
    scene.camera.data.type = 'ORTHO'
    scene.camera.data.ortho_scale = scale
    scene.render.filepath = str(candidate / (filename + '.png'))
    bpy.ops.render.render(write_still=True)


bpy.ops.wm.open_mainfile(filepath=str(candidate / 'materials_staging.blend'))
render('material-full-body', (2, 4, 1.4), (0, 0, .89), 1.95)
render('material-elbow-detail', (2, 3, 1.30), (.30, .08, 1.18), .48)
bpy.ops.wm.open_mainfile(filepath=str(candidate / 'materials_sitting_staging.blend'))
render('cloth-sitting-elbow', (2, 3, 1.35), (0, .12, 1.16), 1.06)
print('GARMENT_OFFLINE_VIEWS_READY', candidate)
