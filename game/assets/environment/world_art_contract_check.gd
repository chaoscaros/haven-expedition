extends SceneTree
## Headless geometry/physics contract audit; this does not measure GPU performance.
var failures: Array[String]=[]
var checks := 0

func _initialize() -> void:
	call_deferred("run_check")

func check(ok: bool, label: String) -> void:
	checks+=1
	if not ok:failures.append(label)

func signature(world: Node3D) -> Array[String]:
	var entries: Array[String]=[]
	for node in world.find_children("*","CollisionShape3D",true,false):
		var shape: Shape3D=node.shape
		var data: Variant
		if shape is BoxShape3D:data=shape.size
		elif shape is CylinderShape3D:data=Vector2(shape.radius,shape.height)
		elif shape is ConcavePolygonShape3D:data=hash(shape.get_faces())
		else:data=shape.get_class()
		entries.append(str(shape.get_class(),"|",data,"|",node.global_transform))
	entries.sort()
	return entries

func run_check() -> void:
	var baseline := GDScript.new()
	baseline.source_code=FileAccess.get_file_as_string("res://../evidence/art-0.1.2-backup/game/scripts/world.gd").replace("class_name HavenWorld","")
	check(baseline.reload()==OK,"baseline parses")
	var old_world=baseline.new()
	root.add_child(old_world)
	old_world.build_world()
	var old_shapes:=signature(old_world)
	var old_roads: Array=old_world._roads.duplicate(true)
	var old_locations: Dictionary=old_world.locations.duplicate(true)
	var height_samples: Array[float]=[]
	for z in range(-2000,251,25):
		for x in range(-1200,1201,25):height_samples.append(old_world.ground_height(x,z))
	old_world.free()
	var world=load("res://scripts/world.gd").new()
	root.add_child(world)
	world.build_world()
	check(old_shapes==signature(world),"every existing collision shape and world transform unchanged")
	check(old_roads==world._roads,"all six road polylines unchanged")
	check(old_locations==world.locations,"all gameplay locations unchanged")
	var i := 0
	var height_error := 0.0
	for z in range(-2000,251,25):
		for x in range(-1200,1201,25):
			height_error=maxf(height_error,absf(world.ground_height(x,z)-height_samples[i]))
			i+=1
	check(height_error==0.0,"8827 surveyed ground heights exactly unchanged")
	var tree_triangles: Array[int]=[]
	var worst_backface := 0
	for variant in range(3):
		var mesh: ArrayMesh=world._tree_mesh(false,variant)
		var arrays:=mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array=arrays[Mesh.ARRAY_NORMAL]
		tree_triangles.append(vertices.size()/3)
		var backwards := 0
		for offset in range(0,vertices.size(),3):
			var normal: Vector3=(vertices[offset+2]-vertices[offset]).cross(vertices[offset+1]-vertices[offset]).normalized()
			if normal.dot(normals[offset]+normals[offset+1]+normals[offset+2])<-0.01:backwards+=1
		worst_backface=maxi(worst_backface,backwards)
	check(worst_backface==0,"opaque pine winding matches surface normals")
	var cover_instances := 0
	var cover_batches := 0
	var pad_overlap := 0
	for node in world.get_children():
		if node is MultiMeshInstance3D and node.name.begins_with("WoodlandFloor_"):
			cover_batches+=1
			cover_instances+=node.multimesh.instance_count
			for index in range(node.multimesh.instance_count):
				var p: Vector3=(node.global_transform*node.multimesh.get_instance_transform(index)).origin
				if p.x>=5.0 and p.x<=45.0 and p.z>=-24.0 and p.z<=24.0:pad_overlap+=1
	check(pad_overlap==0,"new vegetation leaves x5..45 z-24..24 construction area empty")
	var report={"test":"world_art_contract","headless":true,"checks":checks,"failures":failures,"collision_shapes":old_shapes.size(),"height_samples":height_samples.size(),"height_max_difference":height_error,"tree_triangles":tree_triangles,"new_floor_instances":cover_instances,"new_floor_batches_total":cover_batches,"scope":"Geometry and visibility inventory only; no GPU performance claim."}
	var file:=FileAccess.open("res://../evidence/world-art-contract.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print(JSON.stringify(report))
	world.free()
	quit(0 if failures.is_empty() else 1)
