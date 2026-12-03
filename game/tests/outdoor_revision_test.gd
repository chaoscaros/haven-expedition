extends "res://tests/art_contract_test.gd"
## Compare actual built world geometry against this revision's saved source.
## Requires the explicitly recorded local backup; never invents a passing baseline.
var output_path := ""

func run_checks() -> void:
	output_path=ProjectSettings.globalize_path("res://../evidence/outdoor-v0123-contract.json")
	var source_path:="res://../evidence/a23-prechange/game/scripts/world.gd"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="):output_path=arg.trim_prefix("--output=")
		if arg.begins_with("--baseline="):source_path=arg.trim_prefix("--baseline=")
	check(FileAccess.file_exists(source_path),"explicitly recorded pre-change world backup exists")
	if not failures.is_empty():_done({});return
	var script:=GDScript.new()
	script.source_code=FileAccess.get_file_as_string(source_path).replace("\r\n","\n").replace("class_name HavenWorld\n","")
	check(script.reload()==OK,"saved pre-change world compiles")
	if not failures.is_empty():_done({});return
	var before=script.new()
	root.add_child(before)
	before.build_world()
	var after=load("res://scripts/world.gd").new()
	root.add_child(after)
	after.build_world()
	check(collision_inventory(before)==collision_inventory(after),"all actual world collision dimensions and transforms unchanged")
	check(before._roads==after._roads,"all road control points unchanged")
	check(before.locations==after.locations,"all gameplay interaction locations unchanged")
	check(before._road_surface_triangles==after._road_surface_triangles,"rendered road contact triangles unchanged")
	var sample_count:=0
	var height_error:=0.0
	for z in range(-2000,251,50):
		for x in range(-1200,1201,50):
			height_error=maxf(height_error,absf(before.ground_height(x,z)-after.ground_height(x,z)))
			sample_count+=1
	check(height_error==0.0,"sampled physical terrain heights unchanged")
	var terrain_count:=0
	var original_terrain_names:Array[String]=[]
	var current_terrain_names:Array[String]=[]
	for node in after.get_children():
		if node is MeshInstance3D and str(node.name).begins_with("Terrain_"):current_terrain_names.append(str(node.name))
	for node in before.get_children():
		if node is MeshInstance3D and str(node.name).begins_with("Terrain_"):
			original_terrain_names.append(str(node.name))
			var current=after.get_node_or_null(NodePath(node.name))
			check(current is MeshInstance3D,"terrain chunk retained "+str(node.name))
			if current is MeshInstance3D:
				check(node.global_transform==current.global_transform,"terrain world placement unchanged "+str(node.name))
				var original:Array=node.mesh.surface_get_arrays(0)
				var revised:Array=current.mesh.surface_get_arrays(0)
				check(original[Mesh.ARRAY_VERTEX]==revised[Mesh.ARRAY_VERTEX] and original[Mesh.ARRAY_NORMAL]==revised[Mesh.ARRAY_NORMAL] and original[Mesh.ARRAY_INDEX]==revised[Mesh.ARRAY_INDEX],"terrain vertices normals topology unchanged "+str(node.name))
				terrain_count+=1
	original_terrain_names.sort()
	current_terrain_names.sort()
	check(original_terrain_names==current_terrain_names,"complete terrain node set unchanged")
	var pines_before:=_pine_placements(before)
	var pines_after:=_pine_placements(after)
	check(pines_before.size()==2791 and pines_after.size()==2791,"saved baseline and production both contain the established 2791 pines")
	check(pines_before==pines_after,"each tree's world placement and chosen crown variant retained independent of render grouping")
	# Dummy headless RenderingServer returns identity MultiMesh readback.
	# Actual instance data is separately checked by the native Route review.
	var lod_readback_indices:Array[int]=[]
	if DisplayServer.get_name()!="headless":lod_readback_indices=[0,1,2]
	for lod in lod_readback_indices:
		var rendered_before:=_rendered_pines(before,lod)
		var rendered_after:=_rendered_pines(after,lod)
		check(rendered_before.size()==2791 and rendered_after.size()==2791,"actual MultiMesh instances retained in LOD "+str(lod))
		var equivalent:=rendered_before.size()==rendered_after.size()
		if equivalent:
			for i in rendered_before.size():
				var a:Dictionary=rendered_before[i]
				var b:Dictionary=rendered_after[i]
				if a.variant!=b.variant or a.origin.distance_to(b.origin)>0.0005 or not a.basis.is_equal_approx(b.basis):
					print("RENDERED_TREE_MISMATCH ",lod," ",i," before=",a," after=",b," distance=",a.origin.distance_to(b.origin))
					equivalent=false
					break
		check(equivalent,"actual rendered world transforms and crown variants agree within 0.5mm in LOD "+str(lod))
	check(not after.is_processing() and not after.is_physics_processing(),"static environment adds no per-frame rebuild")
	for value in [0.0,0.5,1.0]:
		before.apply_weather(value)
		after.apply_weather(value)
		check(before._sun.light_energy==after._sun.light_energy and before._sun.light_color==after._sun.light_color and before._sun.rotation==after._sun.rotation,"sun unchanged at weather "+str(value))
		check(before._environment.tonemap_exposure==after._environment.tonemap_exposure and before._environment.fog_density==after._environment.fog_density,"exposure and fog not altered to hide geometry at weather "+str(value))
	for source in ["res://assets/environment/cold_forest_floor.gdshader","res://assets/environment/compacted_gravel_road.gdshader"]:
		check(load(source) is Shader,"production material shader resource available "+source)
	var summary={"height_samples":sample_count,"max_height_error":height_error,"terrain_chunks":terrain_count,"pines":pines_after.size(),"collision_shapes":inventory_count(collision_inventory(after)),"before_source_sha256":FileAccess.get_sha256(source_path),"after_source_sha256":FileAccess.get_sha256("res://scripts/world.gd")}
	before.free()
	after.free()
	_done(summary)

func _pine_placements(world:Node)->Array[String]:
	var result:Array[String]=[]
	for group:Dictionary in world.vegetation_inventory:
		if group.kind!="pine":continue
		for placement:Transform3D in group.transforms:
			result.append(str(group.variant)+"|"+str(placement))
	result.sort()
	return result

func _rendered_pines(world:Node,lod:int)->Array[Dictionary]:
	var result:Array[Dictionary]=[]
	for node in world.get_children():
		if not node is MultiMeshInstance3D or not str(node.name).begins_with("PineLOD_"+str(lod)+"_"):continue
		var variant:=int(str(node.name).get_slice("_",4))
		for i in node.multimesh.instance_count:
			var transform:Transform3D=node.global_transform*node.multimesh.get_instance_transform(i)
			result.append({"variant":variant,"origin":transform.origin,"basis":transform.basis})
	result.sort_custom(func(a:Dictionary,b:Dictionary)->bool:
		if a.origin.x!=b.origin.x:return a.origin.x<b.origin.x
		return a.origin.z<b.origin.z)
	return result

func _done(details:Dictionary)->void:
	var report={"completed":true,"checks":checks,"passed":checks-failures.size(),"failures":failures,"measurements":details,"skipped":(["Three LODs: actual MultiMesh readback requires native RenderingServer; checked separately by visual_route_review.gd"] if DisplayServer.get_name()=="headless" else []),"scope":"Built-world collision, terrain, road contact and intended tree placement regression. Both world versions preload current helpers; shader pixels and actual headless MultiMesh buffers are outside this contract. No GPU speed, motion or human input claim."}
	var file:=FileAccess.open(output_path,FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print("OUTDOOR_REVISION_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
