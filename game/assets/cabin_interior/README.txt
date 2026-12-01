Original cabin interior craft, 0.1.16

All furnishings and fabric shader are original procedural project artwork.
No external meshes, fonts, or brand assets are included. New wooden framing
reuses the project's licensed timber PBR through world.surface_material.
botanical_plate.png is an original generated illustration supplied separately;
its generation provenance and hash are in botanical_sources.json (root-owned).
The existing project ownership/license applies. Regenerate with Blender:
  blender --background --factory-startup --python tools/generate_cabin_interior.py

Integration, after HearthHouse exists (world final integration owns these edits):
  var interior = preload("res://scripts/cabin_interior_art.gd").new()
  add_child(interior)
  interior.apply(self)

Remove only these two old visual-only calls in world._make_home:
  _box(home,Vector3(-3.4,0.68,-2.4),Vector3(2.4,0.18,1.4),"canvas")
  _box(home,Vector3(-4.1,0.83,-2.4),Vector3(0.55,0.16,1.15),"white")
Keep the original wooden bed base/collider, entire stove including fire, bars,
chimney and existing light, plus the desk and its existing objects.

Static meshes are merged per material, plus one matte botanical picture plane.
Two fabric batches cast shadows. No new lights,
physics objects, input, interactions, or per-frame callbacks. Mesh bounds are
measured per semantic furniture region in manifest.json. Blanket hems use a
15 mm surface allowance outside the original bed sides so wood cannot occlude
the drape; storage-bed trim and handles use at most 70 mm attached skin. The
original solid bed base remains visibly a storage base, never a false open gap.
Stove fittings remain within a 110 mm front surface allowance. The original real
stove light supplies illumination; tiny ember faces are low-power emission only.
Boots, provision bottles and kindling sit on the existing shelf. The framed
picture is on blank rear wall above the desk, ahead of the new plaster surface.
No collision footprint changes. The asset is authored
in HearthHouse local coordinates. The helper follows its startup transform.
Raw GLB source can be loaded before editor import for headless acceptance.
Native shader/appearance approval belongs to the actual Compatibility renderer.

0.1.18 close-up fixture replacement (original startup mesh, no Blender dependency)
-----------------------------------------------------------------------------
fixture_meshes.gd caches two genuine rounded meshes, one surface / 588 triangles
each. Stove radius 22 mm, hearth radius 28 mm; original outer dimensions remain
exact. Normals and tangents are generated for the rounded surface. Existing
furniture GLB, door ring, fire, kettle and chimney are not changed or duplicated.
The hearth copies the existing licensed rock PBR without mutating the shared
material. Stove cast iron has independent metallic/roughness response. No lights,
emission, collision nodes or per-frame work are added.

world._make_home minimal replacement (keep the original _box arguments):
  CabinInterior.finish_fixture(_box(home,Vector3(-3.5,0.1,2.0),Vector3(1.7,0.16,1.5),"concrete"),"hearth",_m["rock_surface"])
  CabinInterior.finish_fixture(_box(home,Vector3(-3.5,0.72,2.0),Vector3(0.92,1.1,0.75),"iron",true),"stove")

Call before existing _merge_visuals(home). _box still creates the same collider;
only its returned visible node changes mesh/material. Guarded exact-size checks
reject other furniture. The scene-wide source-material batching remains active;
two independently styled material groups can add at most two color draw surfaces.
Replacing two 12-triangle boxes with two 588-triangle meshes adds 1,152 triangles.
Acceptance: fixture_meshes_check.gd and evidence/cabin-fixture-bevel-v0118-check.json.
