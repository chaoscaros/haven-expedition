extends SceneTree
## Actual active glass/shadow settings and bounded closed cabin trim geometry.
var checks := 0
var failures: Array[String] = []
var output := "res://../evidence/vehicle-cabin-v0125.json"

func _initialize() -> void: run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		printerr(label)

func run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="): output = arg.trim_prefix("--output=")
	var visual = load("res://scripts/vehicle_visual.gd").new()
	root.add_child(visual)
	visual.setup()
	var glazing_meshes := 0
	var opaque_meshes := 0
	for mi: MeshInstance3D in visual._body.find_children("*", "MeshInstance3D", true, false):
		var glazing := true
		for surface in mi.mesh.get_surface_count():
			var material := mi.get_active_material(surface)
			glazing = glazing and material is ShaderMaterial and material.shader.resource_path == "res://assets/vehicle/vehicle_glass.gdshader"
		if glazing:
			glazing_meshes += 1
			check(mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "clear glazing cannot cast an opaque sun shadow")
		else:
			opaque_meshes += 1
			check(mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "opaque imported body still casts shadows: " + str(mi.name))
	check(glazing_meshes == 1 and opaque_meshes == 27, "only the separate authored glazing mesh changes shadow casting")
	var trim: Node3D = visual.find_child("CabinInterior", true, false)
	check(is_instance_valid(trim), "physical cabin lining exists")
	var surfaces := 0
	var triangles := 0
	var outside := 0
	var bad_winding := 0
	var nonfinite := 0
	var actual_materials: Dictionary = {}
	for mi: MeshInstance3D in trim.find_children("*", "MeshInstance3D", true, false):
		for surface in mi.mesh.get_surface_count():
			surfaces += 1
			var active := mi.get_active_material(surface) as ShaderMaterial
			actual_materials[str(active.get_shader_parameter("base_color"))] = true
			check(active.get_shader_parameter("emission_strength") == 0.0, "cabin trim has no emissive lighting fill")
			var arrays := mi.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var transform: Transform3D = visual._rest_transform(mi)
			for vertex in vertices:
				var point := transform * vertex
				var rear := absf(point.x) <= 0.835 and point.y >= 1.30 and point.y <= 2.15 and point.z >= -0.675 and point.z <= -0.635
				var door := absf(point.x) >= 0.84 and absf(point.x) <= 0.92 and point.y >= 1.20 and point.y <= 1.57 and point.z >= -1.53 and point.z <= -0.79
				if not rear and not door: outside += 1
				if not point.is_finite(): nonfinite += 1
			var count := indices.size() if not indices.is_empty() else vertices.size()
			triangles += count / 3
			for i in range(0, count, 3):
				var ia := indices[i] if not indices.is_empty() else i
				var ib := indices[i+1] if not indices.is_empty() else i+1
				var ic := indices[i+2] if not indices.is_empty() else i+2
				var face := (vertices[ib]-vertices[ia]).cross(vertices[ic]-vertices[ia])
				if face.length_squared() > 0.00000000001 and face.dot(normals[ia]+normals[ib]+normals[ic]) >= 0.0: bad_winding += 1
	check(surfaces <= 3, "new rigid interior uses at most three batched surfaces")
	check(triangles > 0 and triangles <= 1000, "interior geometry stays inside 1000-triangle budget")
	check(actual_materials.size() == 3, "liner, binding and fasteners have distinct actual materials")
	check(outside == 0, "actual trim vertices stay behind seats or against closed lower doors, outside driver/wheel/window volume")
	check(nonfinite == 0 and bad_winding == 0, "actual cabin triangles have finite vertices and consistent outward normals/front faces")
	check(not visual.is_processing() and not visual.is_physics_processing(), "no new frame callbacks")
	check(visual.find_children("*", "Light3D", true, false).size() == 3, "existing lights only")
	check(visual.find_children("*", "CollisionObject3D", true, false).is_empty(), "visual adds no collision")
	var report := {"checks":checks,"passed":checks-failures.size(),"failures":failures,"glazing_meshes":glazing_meshes,"opaque_meshes":opaque_meshes,"trim_surfaces":surfaces,"trim_triangles":triangles,"out_of_envelope_vertices":outside,"bad_winding_triangles":bad_winding,"visual_budget":visual.visual_budget,"scope":"Actual imported shadow flags and merged trim geometry. No GPU shader, native pixels, performance or user visual acceptance."}
	var file := FileAccess.open(output, FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	visual.free()
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
