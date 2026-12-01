extends SceneTree
## Isolated raw-source GLB check; no renderer, main scene, save or input access.
var checks: Array[Dictionary] = []

func _initialize() -> void:
	_run.call_deferred()

func check(name: String, passed: bool) -> void:
	checks.append({"name":name,"passed":passed})
	if not passed: push_error(name)

func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var house := Node3D.new()
	house.name = "HearthHouse"
	house.position = Vector3(-12,0.37,-12)
	world.add_child(house)
	var helper = load("res://scripts/cabin_interior_art.gd").new()
	world.add_child(helper)
	var document := GLTFDocument.new()
	var source := GLTFState.new()
	check("raw source GLB loads independently of editor cache",document.append_from_file(helper.ASSET,source) == OK)
	helper._geometry = document.generate_scene(source)
	helper.apply(world)
	var budget: Dictionary = helper.debug_snapshot()
	var previous: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://../evidence/art-0.1.15-backup/assets/cabin_interior/manifest.json"))
	check("additional color surfaces under eight",budget.surfaces-previous.surfaces < 8 and budget.surfaces > 0)
	check("each color batch has one mesh instance",budget.meshes == budget.surfaces)
	check("additional geometry under 15000 triangles",budget.triangles-previous.triangles < 15000)
	check("no new physics",budget.collisions == 0)
	check("no new lights",budget.lights == 0)
	check("no process callback",not budget.process_enabled and not helper.is_physics_processing())
	check("only two fabric shadow batches",budget.shadow_casters == 2)
	check("house transform respected",helper.global_transform.is_equal_approx(house.global_transform))
	var child_count: int = helper.get_child_count()
	helper.apply(world)
	check("startup application idempotent",helper.get_child_count() == child_count and helper.debug_snapshot() == budget)
	var regions := {
		# Existing solid furniture plus bounded attached trim/pulls. No open false
		# floor space is made underneath the retained collidable bed storage base.
		"bed": AABB(Vector3(-4.625,0.05,-3.175),Vector3(2.435,1.10,1.55)),
		"stove": AABB(Vector3(-3.99,0.17,1.60),Vector3(0.98,1.50,0.90)),
		"desk": AABB(Vector3(1.0,1.0,-3.05),Vector3(2.8,0.37,1.1)),
		"shelf": AABB(Vector3(3.1,1.035,-3.25),Vector3(1.9,1.365,0.96)),
		"picture": AABB(Vector3(1.04,1.51,-3.84),Vector3(0.82,1.08,0.09))
	}
	var counts := {"bed":0,"stove":0,"desk":0,"shelf":0,"picture":0}
	var invalid_points := 0
	var invalid_normal_count := 0
	var vertex_count := 0
	var used: Dictionary = {}
	for instance: MeshInstance3D in helper.find_children("*","MeshInstance3D",true,false):
		check("material assigned: "+str(instance.name),instance.material_override != null)
		used[str(instance.name).get_slice("__",1)] = true
		var transform: Transform3D = helper.global_transform.affine_inverse()*instance.global_transform
		for surface in range(instance.mesh.get_surface_count()):
			var arrays := instance.mesh.surface_get_arrays(surface)
			for p: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
				var local: Vector3 = transform*p
				var contained := false
				for key in regions:
					if regions[key].grow(0.0001).has_point(local):
						counts[key] += 1
						contained = true
				if not contained: invalid_points += 1
				vertex_count += 1
			for n: Vector3 in arrays[Mesh.ARRAY_NORMAL]:
				if not n.is_finite() or n.length_squared() < 0.9: invalid_normal_count += 1
	check("every actual vertex within existing furniture footprint or bounded stove skin",invalid_points == 0)
	check("all three original furnishing regions dressed",counts.bed > 0 and counts.stove > 0 and counts.desk > 0)
	check("shelf supplies stay in existing furnishing footprint",counts.shelf > 0)
	check("picture clear of new plaster surface and inside blank rear wall",counts.picture > 0)
	check("all exported normals finite and normalized",invalid_normal_count == 0)
	check("fabric and cast metal are separate material batches",used.has("wool") and used.has("linen") and used.has("iron") and used.has("hardware"))
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/cabin_interior/manifest.json"))
	check("manifest triangles match actual GLB",manifest.triangles == budget.glb_triangles)
	check("manifest surfaces match actual GLB",manifest.surfaces == budget.glb_surfaces)
	var picture := helper.get_node_or_null("OriginalBotanicalPlate") as MeshInstance3D
	check("original botanical picture exists",picture != null)
	if picture:
		var material := picture.material_override as StandardMaterial3D
		var plane := picture.mesh as QuadMesh
		check("picture preserves source aspect ratio",is_equal_approx(plane.size.x/plane.size.y,float(material.albedo_texture.get_width())/material.albedo_texture.get_height()))
		check("picture is lit matte paper, no emission or shadow",not material.emission_enabled and material.roughness > 0.8 and picture.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	check("manifest points to separately owned image provenance",manifest.botanical_plate.source == "botanical_sources.json")
	var failed := 0
	for result in checks:
		if not result.passed: failed += 1
	var report := {"checks":checks,"passed":checks.size()-failed,"failed":failed,"geometry":budget,"actual_vertices_checked":vertex_count,"region_vertex_counts":counts,"out_of_bounds_vertices":invalid_points,"invalid_normals":invalid_normal_count,"native_render_tested":false,"scope":"Original fixture only: no main, input, saves, collisions or lights."}
	var file := FileAccess.open("res://../evidence/cabin-interior-v0116-check.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	print("CABIN_INTERIOR_CHECK ",JSON.stringify(report))
	world.free()
	quit(0 if failed == 0 else 1)
