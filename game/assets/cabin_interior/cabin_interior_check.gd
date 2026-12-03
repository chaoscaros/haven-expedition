extends SceneTree
## Source-GLB verification only: no main scene, renderer, input or player save.
var checks: Array[Dictionary] = []

class FixtureWorld:
	extends Node3D
	func surface_material(_key: String) -> Material:
		var material := StandardMaterial3D.new()
		material.uv1_triplanar = true
		material.uv1_world_triplanar = true
		return material

func _initialize() -> void:
	_run.call_deferred()

func check(label: String, passed: bool) -> void:
	checks.append({"name":label,"passed":passed})
	if not passed: push_error(label)

func _run() -> void:
	var world := FixtureWorld.new()
	root.add_child(world)
	var house := Node3D.new()
	house.name = "HearthHouse"
	house.position = Vector3(-12,0.37,-12)
	world.add_child(house)
	var helper = load("res://scripts/cabin_interior_art.gd").new()
	world.add_child(helper)
	var document := GLTFDocument.new()
	var source := GLTFState.new()
	check("GLB imports directly from source",document.append_from_file(helper.ASSET,source) == OK)
	helper._geometry = document.generate_scene(source)
	helper.apply(world)
	var budget: Dictionary = helper.debug_snapshot()
	check("complete room asset below 55000 triangles",budget.triangles < 55000 and budget.triangles > 0)
	check("material batching below sixteen draw surfaces",budget.surfaces <= 16 and budget.meshes == budget.surfaces)
	check("asset introduces no physics",budget.collisions == 0)
	check("asset introduces no lights",budget.lights == 0)
	check("no runtime animation or processing",not budget.process_enabled and not helper.is_physics_processing())
	check("five fabric and furniture sun-shadow batches",budget.shadow_casters == 5)
	check("house transform respected",helper.global_transform.is_equal_approx(house.global_transform))
	var child_count: int = helper.get_child_count()
	helper.apply(world)
	check("repeated apply is idempotent",helper.get_child_count() == child_count and helper.debug_snapshot() == budget)
	var regions := {
		"bed": AABB(Vector3(-4.625,-.001,-3.18),Vector3(2.45,1.12,1.56)),
		"stove": AABB(Vector3(-3.99,.17,1.60),Vector3(.98,1.50,.90)),
		"desk": AABB(Vector3(.99,-.001,-3.06),Vector3(2.82,1.37,1.12)),
		"cabinet": AABB(Vector3(-1.22,.06,-3.82),Vector3(1.94,2.22,.88)),
		"picture": AABB(Vector3(1.04,1.51,-3.84),Vector3(.82,1.08,.09)),
		"rug": AABB(Vector3(-.84,.091,-.98),Vector3(1.68,.025,2.72)),
		"left_front_window": AABB(Vector3(-4.85,.46,3.45),Vector3(3.40,2.24,.41)),
		"right_front_window": AABB(Vector3(1.45,.46,3.45),Vector3(3.40,2.24,.41)),
		"left_window": AABB(Vector3(-4.85,.46,-1.56),Vector3(.42,2.24,3.12)),
		"right_window": AABB(Vector3(4.43,.46,-1.56),Vector3(.42,2.24,3.12)),
	}
	var counts: Dictionary = {}
	for key in regions: counts[key] = 0
	var invalid_points := 0
	var invalid_normals := 0
	var invalid_uv := 0
	var vertex_count := 0
	var door_obstructions := 0
	var blanket_top_min := INF
	var blanket_top_vertices := 0
	var used: Dictionary = {}
	for instance: MeshInstance3D in helper.find_children("*","MeshInstance3D",true,false):
		check("material supplied: "+str(instance.name),instance.material_override != null)
		var key := str(instance.name).get_slice("__",1)
		used[key] = true
		if key == "wood":
			var material := instance.material_override as StandardMaterial3D
			check("furniture respects authored wood UVs",not material.uv1_triplanar and not material.uv1_world_triplanar and material.uv1_scale == Vector3.ONE)
		var transform: Transform3D = helper.global_transform.affine_inverse()*instance.global_transform
		for surface in range(instance.mesh.get_surface_count()):
			var arrays := instance.mesh.surface_get_arrays(surface)
			for p: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
				var local: Vector3 = transform*p
				var contained := false
				for region in regions:
					if regions[region].grow(.0001).has_point(local):
						counts[region] += 1
						contained = true
				if not contained or not local.is_finite(): invalid_points += 1
				if key == "wool" and local.x > -3.85 and local.x < -2.21 and local.z > -3.02 and local.z < -1.78 and local.y > .70:
					blanket_top_min = minf(blanket_top_min,local.y)
					blanket_top_vertices += 1
				if absf(local.x) < 1.1 and local.z > 2.2 and local.y > .12 and local.y < 2.4: door_obstructions += 1
				vertex_count += 1
			for n: Vector3 in arrays[Mesh.ARRAY_NORMAL]:
				if not n.is_finite() or n.length_squared() < .9: invalid_normals += 1
			if key == "wood":
				for uv: Vector2 in arrays[Mesh.ARRAY_TEX_UV]:
					if not uv.is_finite(): invalid_uv += 1
	check("all vertices confined to agreed furnishing regions",invalid_points == 0)
	check("door and interior approach have no new mesh obstruction",door_obstructions == 0)
	check("finite normalized normals",invalid_normals == 0)
	check("finite timber UV coordinates",invalid_uv == 0)
	check("actual blanket top clears mattress by at least 25 mm",blanket_top_vertices > 100 and blanket_top_min > .845)
	for key in regions: check("populated room region: "+key,counts[key] > 0)
	check("separate painted timber, enamel and fabric palettes",used.has("paint") and used.has("enamel") and used.has("curtain") and used.has("rug"))
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/cabin_interior/manifest.json"))
	check("manifest triangle count matches source",manifest.triangles == budget.glb_triangles)
	check("manifest surface count matches source",manifest.surfaces == budget.glb_surfaces)
	var picture := helper.get_node_or_null("OriginalBotanicalPlate") as MeshInstance3D
	check("original illustration retained",picture != null)
	if picture:
		var material := picture.material_override as StandardMaterial3D
		var plane := picture.mesh as QuadMesh
		check("illustration keeps source aspect ratio",is_equal_approx(plane.size.x/plane.size.y,float(material.albedo_texture.get_width())/material.albedo_texture.get_height()))
	check("illustration provenance retained",manifest.botanical_plate.source == "botanical_sources.json")
	var failed := 0
	for result in checks:
		if not result.passed: failed += 1
	var report := {"checks":checks,"passed":checks.size()-failed,"failed":failed,"geometry":budget,"vertices_checked":vertex_count,"region_vertex_counts":counts,"out_of_bounds_vertices":invalid_points,"invalid_normals":invalid_normals,"door_obstructions":door_obstructions,"blanket_top_min_y":blanket_top_min,"blanket_top_vertices":blanket_top_vertices,"native_render_tested":false,"scope":"Source asset only; no main scene, input, save, collision simulation or lights."}
	var file := FileAccess.open("res://../evidence/cabin-interior-v0119-check.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	print("CABIN_INTERIOR_CHECK ",JSON.stringify(report))
	world.free()
	quit(0 if failed == 0 else 1)
