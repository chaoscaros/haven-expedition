extends SceneTree
## Headless raw GLB / skin contract. No game launch, input capture or save access.
var checks: Array[Dictionary] = []
var manifest_path := "res://assets/player/manifest.json"
var report_path := "res://../evidence/player-skinned-asset-v0122-check.json"
func _initialize() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--manifest="):
			manifest_path = arg.trim_prefix("--manifest=")
		elif arg.begins_with("--report="):
			report_path = arg.trim_prefix("--report=")
	_run.call_deferred()
func check(label: String, passed: bool) -> void:
	checks.append({"name": label, "passed": passed})
	if not passed:
		push_error(label)
func vector(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))
func _run() -> void:
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	var material_contract: Dictionary = manifest.get("material_contract", {})
	check("asset hash matches manifest", FileAccess.get_sha256(manifest.asset) == str(manifest.sha256))
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	check("raw GLB imports", document.append_from_file(manifest.asset, state) == OK)
	var actor := document.generate_scene(state)
	root.add_child(actor)
	var skeletons := actor.find_children("*", "Skeleton3D", true, false)
	check("one Skeleton3D", skeletons.size() == 1)
	if skeletons.size() != 1:
		quit(1)
		return
	var skeleton := skeletons[0] as Skeleton3D
	check("45 compatible main/finger bones", skeleton.get_bone_count() == 45)
	for bone_name: String in manifest.bones:
		var id := skeleton.find_bone(bone_name)
		check("named bone " + bone_name, id >= 0)
		if id < 0:
			continue
		var record: Dictionary = manifest.bones[bone_name]
		var rest := skeleton.get_bone_global_rest(id)
		check("global rest " + bone_name, rest.origin.distance_to(vector(record.head)) < .0001)
		check("parent comes before child " + bone_name, skeleton.get_bone_parent(id) < id)
		if record.parent != null:
			check("parent chain " + bone_name, str(skeleton.get_bone_name(skeleton.get_bone_parent(id))) == str(record.parent))
	var triangles := 0
	var surfaces := 0
	var invalid_normals := 0
	var invalid_weights := 0
	var weighted_vertices := 0
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	var materials: Dictionary = {}
	for mesh: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
		check("declared mesh role " + str(mesh.name), manifest.rig.mesh_roles.has(str(mesh.name)))
		check("skin attached " + str(mesh.name), mesh.skin != null)
		triangles += mesh.mesh.get_faces().size() / 3
		surfaces += mesh.mesh.get_surface_count()
		for surface in range(mesh.mesh.get_surface_count()):
			var material := mesh.mesh.surface_get_material(surface)
			check("standard PBR material " + str(mesh.name), material is StandardMaterial3D)
			if material != null:
				materials[material.resource_name] = true
			if material is StandardMaterial3D and not material_contract.is_empty():
				check("no baked emission " + str(mesh.name), not material.emission_enabled)
				check("receives light " + str(mesh.name), material.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL)
				for texture_type in [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_NORMAL]:
					var texture: Texture2D = material.get_texture(texture_type)
					if texture != null:
						check("texture budget " + str(mesh.name) + "/" + str(texture_type), texture.get_width() <= int(material_contract.max_texture_size) and texture.get_height() <= int(material_contract.max_texture_size))
				if str(mesh.name) == "HeadMesh":
					var head_texture: Texture2D = material.albedo_texture
					check("head-only 2K albedo atlas", head_texture != null and head_texture.get_width() == 2048 and head_texture.get_height() == 2048)
			var arrays := mesh.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var influences := weights.size() / vertices.size() if not vertices.is_empty() else 0
			for i in range(vertices.size()):
				lo = lo.min(vertices[i])
				hi = hi.max(vertices[i])
				if not normals[i].is_finite() or absf(normals[i].length() - 1.0) > .002:
					invalid_normals += 1
				var sum := 0.0
				for j in range(influences):
					sum += weights[i * influences + j]
				if absf(sum - 1.0) > .002:
					invalid_weights += 1
				weighted_vertices += 1
	check("finite normalized normals", invalid_normals == 0)
	check("normalized continuous skin weights", invalid_weights == 0 and weighted_vertices > 10000)
	check("triangle budget and manifest", triangles == int(manifest.triangles) and triangles >= 35000 and triangles <= 60000)
	check("major materials <= 8", materials.size() <= 8)
	if not material_contract.is_empty():
		check("declared PBR material count", materials.size() == int(material_contract.unique_materials))
	check("standing soles near zero", absf(lo.y) < .015)
	check("natural human cap height", hi.y >= 1.72 and hi.y <= 1.75)
	check("forward face on -Z", skeleton.get_bone_global_rest(skeleton.find_bone("Head")).origin.z < 0)
	check("no lights or collision proxies", actor.find_children("*", "Light3D", true, false).is_empty() and actor.find_children("*", "CollisionObject3D", true, false).is_empty())
	check("30 finger curl records", manifest.rig.finger_curls.size() == 30)
	var failed := checks.filter(func(c: Dictionary) -> bool: return not c.passed)
	var report := {"phase":manifest.stage, "asset_sha256":manifest.sha256, "manifest_path":manifest_path, "passed":failed.is_empty(), "checks":checks, "triangles":triangles, "surfaces":surfaces, "materials":materials.keys(), "skeleton_name":str(skeleton.name), "bounds":{"min":[lo.x,lo.y,lo.z], "max":[hi.x,hi.y,hi.z]}, "limits":"No native visual, animation, frame-time, or 16GB acceptance."}
	var file := FileAccess.open(report_path, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t"))
	print("PLAYER_SKINNED_ASSET_CHECK ", checks.size() - failed.size(), "/", checks.size(), " ", JSON.stringify(report.bounds))
	actor.queue_free()
	quit(0 if failed.is_empty() else 1)
