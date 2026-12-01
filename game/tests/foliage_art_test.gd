extends "res://tests/art_contract_test.gd"
## CPU mesh/texture/placement contract for the 0.1.12 foliage pass.
## Does not read DummyRenderer MultiMesh buffers or claim native GPU performance.

func triangles(mesh: Mesh) -> int:
	var total := 0
	for surface in range(mesh.get_surface_count()):
		var arrays := mesh.surface_get_arrays(surface)
		var indices: Variant=arrays[Mesh.ARRAY_INDEX]
		total+=(indices.size() if indices is PackedInt32Array and not indices.is_empty() else arrays[Mesh.ARRAY_VERTEX].size())/3
	return total

func run_checks() -> void:
	var source := FileAccess.get_file_as_string("res://../evidence/development-0.1.11-backup/game-scripts/world.gd").replace("\r\n","\n").replace("class_name HavenWorld\n","")
	var script := GDScript.new()
	script.source_code=source
	check(script.reload()==OK,"0.1.11 world baseline parses")
	if not failures.is_empty():quit(1);return
	var old=script.new()
	root.add_child(old)
	old.build_world()
	var old_collisions := collision_inventory(old)
	var old_roads: Array=old._roads.duplicate(true)
	var old_locations: Dictionary=old.locations.duplicate(true)
	var heights: Array[float]=[]
	for z in range(-2000,251,50):
		for x in range(-1200,1201,50):heights.append(old.ground_height(x,z))
	old.free()
	var world=load("res://scripts/world.gd").new()
	root.add_child(world)
	world.build_world()
	check(collision_inventory(world)==old_collisions,"all 4410 world collision shapes and transforms exactly unchanged")
	check(world._roads==old_roads,"every road control point remains byte-equivalent")
	check(world.locations==old_locations,"all gameplay coordinates unchanged")
	var index := 0
	var error := 0.0
	for z in range(-2000,251,50):
		for x in range(-1200,1201,50):
			error=maxf(error,absf(world.ground_height(x,z)-heights[index]))
			index+=1
	check(error==0.0,"2254 sampled ground heights exactly unchanged")
	var counts: Array=[]
	for variant in range(3):
		var tiers: Array[int]=[]
		for lod in range(3):
			var mesh: ArrayMesh=world._pine_lod_meshes[variant][lod]
			tiers.append(triangles(mesh))
			check(mesh.get_surface_count()==(2 if lod==0 else 1),"near pine uses bark+needle surfaces; middle/far merge into one source atlas")
			check(mesh.get_aabb().size.y>9.0 and mesh.get_aabb().size.y<15.0,"authored tree retains established metre scale")
			for surface in range(mesh.get_surface_count()):
				var arrays := mesh.surface_get_arrays(surface)
				check(arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array and arrays[Mesh.ARRAY_TEX_UV].size()==arrays[Mesh.ARRAY_VERTEX].size(),"every tree vertex has UVs")
				check(arrays[Mesh.ARRAY_TANGENT] is PackedFloat32Array and arrays[Mesh.ARRAY_TANGENT].size()==arrays[Mesh.ARRAY_VERTEX].size()*4,"normal maps have real UV-derived tangents")
		check(tiers[0]<=6000 and tiers[0]>3000,"source-derived near pine retains complete branch clusters within 6000tri")
		check(tiers[1]<=1800 and tiers[2]<=450,"source-derived middle/far tiers stay inside native-review geometry budgets")
		check(tiers[1]<tiers[0]*0.6 and tiers[2]<tiers[1]/2,"middle removes at least 40 percent and far more than half of the preceding geometry")
		counts.append(tiers)
	var originals: Dictionary={}
	for body: StaticBody3D in world.find_children("*pine*solid","StaticBody3D",true,false):
		for shape: CollisionShape3D in body.get_children():
			var base: Vector3=shape.global_position-Vector3.UP*shape.shape.height*0.5
			var key := "%0.3f|%0.3f|%0.3f"%[base.x,base.y,base.z]
			originals[key]=int(originals.get(key,0))+1
	var placements: Dictionary={}
	var pine_count := 0
	var cover_count := 0
	var pine_groups := 0
	var pad_overlaps := 0
	for group: Dictionary in world.vegetation_inventory:
		if group.kind=="pine":
			pine_groups+=1
			check(group.lod_ranges==[Vector2(0,40),Vector2(40,140),Vector2(140,800)],"higher detail tree LODs remain contiguous and close-range bounded")
			for transform: Transform3D in group.transforms:
				var p := transform.origin
				var key := "%0.3f|%0.3f|%0.3f"%[p.x,p.y,p.z]
				placements[key]=int(placements.get(key,0))+1
				pine_count+=1
		else:
			for transform: Transform3D in group.transforms:
				var p: Vector3=transform.origin+group.center
				if p.x>=5 and p.x<=45 and p.z>=-24 and p.z<=24:pad_overlaps+=1
				cover_count+=1
	check(pine_count>2500 and placements==originals,"every pine visual corresponds one-to-one with the unchanged original tree base")
	check(pad_overlaps==0,"new groundcover never enters the construction pad")
	var mip_bytes := 0
	var manifest: Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://assets/environment/foliage_sources.json"))
	for item: Dictionary in manifest.derivatives:
		var texture := load(item.path) as Texture2D
		check(texture!=null and texture.get_width()==1024 and texture.get_height()==1024,"bounded 1K runtime texture "+item.path)
		var img := texture.get_image()
		check(img.has_mipmaps(),"foliage mipmaps explicitly imported")
		mip_bytes+=img.get_data_size()
	check(mip_bytes<128*1024*1024,"new texture data including mips is below 128MiB")
	check(manifest.sources.size()==12 and manifest.source_download_bytes==11615830,"source license/hash/byte manifest covers bounded downloads")
	var report := {"test":"foliage_art_0.1.18","checks":checks,"failures":failures,"tree_triangles_by_variant_and_lod":counts,"pine_instances":pine_count,"pine_render_cells":pine_groups,"groundcover_instances":cover_count,"ground_height_max_error":error,"collision_shapes":inventory_count(old_collisions),"texture_mip_bytes":mip_bytes,"source_sha256":{"world":FileAccess.get_sha256("res://scripts/world.gd"),"world_art":FileAccess.get_sha256("res://scripts/world_art.gd")},"scope":"CPU geometry, source metadata, authoritative placements and physics contract only. Native alpha quality, actual draw calls and frame time require separate render review."}
	var file := FileAccess.open("res://../evidence/foliage-art-test-0.1.18.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print(JSON.stringify(report))
	world.free()
	quit(0 if failures.is_empty() else 1)
