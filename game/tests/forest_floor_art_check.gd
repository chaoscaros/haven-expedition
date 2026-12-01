extends "res://tests/art_contract_test.gd"
## Current 0.1.15 world visual revision against the saved 0.1.14 world.
## No render-buffer readback and no claims about native visual quality/performance.
var details: Dictionary={}

func tri_count(mesh: Mesh) -> int:
	var result:=0
	for index in mesh.get_surface_count():
		var arrays:=mesh.surface_get_arrays(index)
		var indices: Variant=arrays[Mesh.ARRAY_INDEX]
		result+=(indices.size() if indices is PackedInt32Array and not indices.is_empty() else arrays[Mesh.ARRAY_VERTEX].size())/3
	return result

func run_checks() -> void:
	var old_code:=FileAccess.get_file_as_string("res://../evidence/art-0.1.14-backup/scripts/world.gd").replace("\r\n","\n").replace("class_name HavenWorld\n","")
	var script:=GDScript.new()
	script.source_code=old_code
	check(script.reload()==OK,"backed-up world parses")
	if not failures.is_empty():done();return
	var old=script.new()
	root.add_child(old)
	old.build_world()
	var before:=collision_inventory(old)
	var roads: Array=old._roads.duplicate(true)
	var locations: Dictionary=old.locations.duplicate(true)
	var terrain: Dictionary={}
	for child in old.get_children():
		if child is MeshInstance3D and str(child.name).begins_with("Terrain_"):
			var arrays: Array=child.mesh.surface_get_arrays(0)
			terrain[str(child.name)]={"vertices":arrays[Mesh.ARRAY_VERTEX],"normals":arrays[Mesh.ARRAY_NORMAL],"indices":arrays[Mesh.ARRAY_INDEX]}
	var heights: Array[float]=[]
	for z in range(-2000,251,50):
		for x in range(-1200,1201,50):heights.append(old.ground_height(x,z))
	old.free()
	var world=load("res://scripts/world.gd").new()
	root.add_child(world)
	world.build_world()
	check(collision_inventory(world)==before,"all 4410 world collision shapes retain exact dimensions and transforms")
	check(world._roads==roads,"road control points unchanged")
	check(world.locations==locations,"all interaction/location coordinates unchanged")
	var error:=0.0
	var count:=0
	for z in range(-2000,251,50):
		for x in range(-1200,1201,50):
			error=maxf(error,absf(world.ground_height(x,z)-heights[count]))
			count+=1
	check(error==0.0,"2254 ground height samples unchanged")
	var surface_counts: Array[int]=[0,0,0,0]
	var maximum: Array[float]=[0,0,0,0]
	var minimum: Array[float]=[1,1,1,1]
	var samples:=0
	for child in world.get_children():
		if child is MeshInstance3D and str(child.name).begins_with("Terrain_"):
			var arrays: Array=child.mesh.surface_get_arrays(0)
			var baseline: Dictionary=terrain[str(child.name)]
			check(arrays[Mesh.ARRAY_VERTEX]==baseline.vertices and arrays[Mesh.ARRAY_NORMAL]==baseline.normals and arrays[Mesh.ARRAY_INDEX]==baseline.indices,"terrain positions, normals and topology unchanged "+str(child.name))
			for color: Color in arrays[Mesh.ARRAY_COLOR]:
				for channel in 4:
					maximum[channel]=maxf(maximum[channel],color[channel])
					minimum[channel]=minf(minimum[channel],color[channel])
					if color[channel]>0.5:surface_counts[channel]+=1
				samples+=1
	for channel in 4:
		check(minimum[channel]<0.05 and maximum[channel]>0.95,"terrain layer "+str(channel)+" has real differentiated coverage")
	var triangles: Array=[]
	for variant in 3:
		var tiers:Array[int]=[]
		for lod in 3:
			var mesh: ArrayMesh=world._pine_lod_meshes[variant][lod]
			tiers.append(tri_count(mesh))
			check(mesh.get_surface_count()==(2 if lod==0 else 1),"tree draw surface budget retained")
			check(mesh.get_aabb().size.y>9.0 and mesh.get_aabb().size.y<15.0,"tree metre scale retained")
		check(tiers[0]<=2200 and tiers[0]>1000,"near tree bounded substantive geometry")
		check(tiers[1]<tiers[0]*0.5 and tiers[2]<tiers[1]*0.5,"each LOD materially reduces geometry")
		triangles.append(tiers)
	var pine_count:=0
	var cover_count:=0
	var shrubs:=0
	var bad_pad:=0
	var bad_road:=0
	var bad_home:=0
	for group: Dictionary in world.vegetation_inventory:
		if group.kind=="pine":
			pine_count+=group.transforms.size()
			continue
		for placement: Transform3D in group.transforms:
			var p: Vector3=placement.origin+group.center
			cover_count+=1
			if group.kind=="scrub":shrubs+=1
			if p.x>=5 and p.x<=45 and p.z>=-24 and p.z<=24:bad_pad+=1
			if world._road_sample(p.x,p.z).x<5.3:bad_road+=1
			if not world._art_clearance(p.x,p.z,5.3):bad_home+=1
	check(pine_count==2791,"all original pine instances retained")
	check(cover_count<12000 and cover_count>8000,"fixed groundcover count stays bounded")
	check(shrubs>300 and shrubs<1000,"more low woody groundcover without a new large object layer")
	check(bad_pad==0 and bad_road==0 and bad_home==0,"all new groundcover respects construction, road and home interaction clearances")
	var packed:=load("res://assets/environment/forest_normal_roughness.png") as Texture2D
	check(packed.get_size()==Vector2(1024,1024) and packed.get_image().has_mipmaps(),"new packed detail map is 1K with complete mipmaps")
	check(packed.get_image().get_data_size()<6*1024*1024,"additional texture below 6MiB including mipmaps")
	var shader_text:=FileAccess.get_file_as_string("res://assets/environment/cold_forest_floor.gdshader")
	check(shader_text.count("texture(")==3,"terrain shader has a maximum of three texture reads")
	check(not world.is_processing() and not world.is_physics_processing(),"world adds no runtime update loop")
	details={"triangles_per_variant_lod":triangles,"pine_instances":pine_count,"cover_instances":cover_count,"shrub_instances":shrubs,"ground_max_error":error,"collision_shapes":inventory_count(before),"terrain_control_min":minimum,"terrain_control_max":maximum,"terrain_control_fraction_above_half":[float(surface_counts[0])/samples,float(surface_counts[1])/samples,float(surface_counts[2])/samples,float(surface_counts[3])/samples],"new_texture_mip_bytes":packed.get_image().get_data_size()}
	world.free()
	done()

func done() -> void:
	var report:={"checks":checks,"passed":checks-failures.size(),"failed":failures.size(),"failures":failures,"measurements":details,"scope":"Headless CPU geometry, unchanged collision/terrain, material channel and fixed allocation contract. Native visual appearance and GPU frame time are separate root-owned checks."}
	var file:=FileAccess.open("res://../evidence/forest-floor-art-check-0.1.15.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
