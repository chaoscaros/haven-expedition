extends SceneTree
## Actual imported materials and CPU pixel data, no world/native rendering/save.
const Materials = preload("res://assets/player/player_materials.gd")
var checks := 0
var failures: Array[String] = []
var observations: Dictionary = {}
var output := "res://../evidence/player-material-v0125.json"

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="): output = arg.trim_prefix("--output=")
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); printerr(label)

func pixels(texture: Texture2D) -> Image:
	var im := texture.get_image().duplicate() as Image
	if im.is_compressed(): im.decompress()
	im.clear_mipmaps(); im.convert(Image.FORMAT_RGBA8)
	return im

func digest(bytes: PackedByteArray) -> String:
	var hash := HashingContext.new(); hash.start(HashingContext.HASH_SHA256); hash.update(bytes)
	return hash.finish().hex_encode()

func run() -> void:
	var original_glb := FileAccess.get_sha256("res://assets/player/survivor.glb")
	var original_runtime := FileAccess.get_sha256("res://scripts/player_visual.gd")
	var model := load("res://assets/player/survivor.glb").instantiate() as Node3D
	root.add_child(model)
	var original_materials: Dictionary = {}
	var image_hashes: Dictionary = {}
	var mesh_ids: Array[int] = []
	var skin_ids: Array[int] = []
	var meshes: Array[Node] = model.find_children("*", "MeshInstance3D", true, false)
	for instance: MeshInstance3D in meshes:
		mesh_ids.append(instance.mesh.get_instance_id())
		skin_ids.append(instance.skin.get_instance_id() if instance.skin else 0)
		for surface in instance.mesh.get_surface_count():
			var material := instance.mesh.surface_get_material(surface) as StandardMaterial3D
			if original_materials.has(material.resource_name): continue
			original_materials[material.resource_name] = material
			if material.albedo_texture:
				image_hashes[material.resource_name] = digest(pixels(material.albedo_texture).get_data())
	var started := Time.get_ticks_usec()
	Materials.apply(model)
	observations["first_apply_cpu_ms"] = (Time.get_ticks_usec()-started)/1000.0
	var corrected_by_name: Dictionary = {}
	for i in meshes.size():
		var instance := meshes[i] as MeshInstance3D
		check(instance.mesh.get_instance_id() == mesh_ids[i], instance.name+" mesh identity unchanged")
		check((instance.skin.get_instance_id() if instance.skin else 0) == skin_ids[i], instance.name+" skin identity unchanged")
		for surface in instance.mesh.get_surface_count():
			var material := instance.get_surface_override_material(surface) as StandardMaterial3D
			check(material != null, instance.name+" keeps StandardMaterial3D")
			if material == null: continue
			var name := material.resource_name
			if corrected_by_name.has(name):
				check(material.albedo_texture == corrected_by_name[name].albedo_texture, name+" shared meshes reuse corrected texture")
				continue
			corrected_by_name[name] = material
			var original: StandardMaterial3D = original_materials[name]
			check(material != original, name+" does not mutate imported material")
			check(material.albedo_color == original.albedo_color, name+" original base factor retained")
			check(material.roughness == original.roughness and material.metallic_specular == original.metallic_specular, name+" original BRDF retained")
			check(material.normal_texture == original.normal_texture and material.normal_scale == original.normal_scale, name+" original normal retained")
			check(not material.emission_enabled and material.metallic == 0.0 and not material.vertex_color_use_as_albedo, name+" lit dielectric without emission or color multiplier")
			if name in ["SurvivorCanvas", "SurvivorKnit", "SurvivorIris"]:
				check(material.albedo_texture != original.albedo_texture, name+" corrected copy assigned")
				var before := pixels(original.albedo_texture)
				var after := pixels(material.albedo_texture)
				var max_error := 0.0
				var alpha_unchanged := true
				for y in range(0,before.get_height(),17):
					for x in range(0,before.get_width(),13):
						var expected := before.get_pixel(x,y)
						var encoded := after.get_pixel(x,y)
						var decoded := encoded.srgb_to_linear()
						max_error = maxf(max_error, maxf(absf(decoded.r-expected.r), maxf(absf(decoded.g-expected.g),absf(decoded.b-expected.b))))
						alpha_unchanged = alpha_unchanged and encoded.a == expected.a
				check(max_error < 0.005, name+" standard sRGB decoding recovers authored linear values")
				check(alpha_unchanged, name+" alpha unchanged")
				check(material.albedo_texture.get_image().has_mipmaps(), name+" filtered mip chain preserved")
				var expected_mips := before.duplicate() as Image
				expected_mips.generate_mipmaps()
				var expected_data := expected_mips.get_data()
				var actual_mips := material.albedo_texture.get_image()
				var actual_data := actual_mips.get_data()
				var mip_error := 0.0
				for level in range(1,expected_mips.get_mipmap_count()+1):
					var offset := expected_mips.get_mipmap_offset(level)
					var expected := Color(expected_data[offset]/255.0,expected_data[offset+1]/255.0,expected_data[offset+2]/255.0)
					var actual := Color(actual_data[offset]/255.0,actual_data[offset+1]/255.0,actual_data[offset+2]/255.0).srgb_to_linear()
					mip_error=maxf(mip_error,maxf(absf(actual.r-expected.r),maxf(absf(actual.g-expected.g),absf(actual.b-expected.b))))
				check(mip_error < 0.005, name+" every mip level is encoded and retains linear-domain filtering")
				check(digest(before.get_data()) == image_hashes[name], name+" source pixel bytes unchanged")
				check(Materials._authoring_color_texture(material.albedo_texture,name) == material.albedo_texture, name+" corrected texture cannot be corrected twice")
				observations[name] = {"max_linear_error":max_error,"max_mip_linear_error":mip_error,"source_pixel":str(before.get_pixel(0,0)),"corrected_srgb_pixel":str(after.get_pixel(0,0)),"source_sha256":image_hashes[name],"corrected_rgba8_sha256":digest(after.get_data())}
			else:
				check(material.albedo_texture == original.albedo_texture, name+" unrelated texture unchanged")
	check(original_materials.size() == 8 and corrected_by_name.size() == 8, "exactly original eight material families retained")
	check(model.find_children("*","Skeleton3D",true,false).size() == 1, "one existing skeleton")
	var skeleton: Skeleton3D = model.find_children("*","Skeleton3D",true,false)[0]
	check(skeleton.get_bone_count() == 45, "45 bones unchanged")
	var skin_material: StandardMaterial3D = original_materials.SurvivorSkin
	check(digest(pixels(skin_material.albedo_texture).get_data()) == image_hashes.SurvivorSkin, "licensed skin atlas untouched")
	var foreign_image := Image.create(512,512,false,Image.FORMAT_RGBA8)
	foreign_image.fill(Color(.3,.3,.3,1))
	var foreign := ImageTexture.create_from_image(foreign_image)
	check(Materials._authoring_color_texture(foreign,"SurvivorCanvas") == foreign, "new same-size image fails signature and is left unchanged")
	check(Materials._authoring_color_texture(original_materials.SurvivorCanvas.albedo_texture,"SurvivorIris") == original_materials.SurvivorCanvas.albedo_texture, "known texture with wrong material identity is not reused")
	started = Time.get_ticks_usec()
	Materials.apply(model)
	observations["cached_apply_cpu_ms"] = (Time.get_ticks_usec()-started)/1000.0
	var repeat_cache_ok := true
	for instance: MeshInstance3D in meshes:
		for surface in instance.mesh.get_surface_count():
			var material := instance.get_surface_override_material(surface) as StandardMaterial3D
			repeat_cache_ok = repeat_cache_ok and material.albedo_texture == corrected_by_name[material.resource_name].albedo_texture
	check(repeat_cache_ok, "repeat application reuses cached textures without re-encoding")
	check(FileAccess.get_sha256("res://assets/player/survivor.glb") == original_glb, "formal GLB bytes unchanged")
	check(FileAccess.get_sha256("res://scripts/player_visual.gd") == original_runtime, "runtime pose/IK source unchanged")
	model.queue_free(); await process_frame
	var report := {"completed":true,"checks":checks,"passed":checks-failures.size(),"failures":failures,"observations":observations,"asset_sha256":original_glb,"runtime_sha256":original_runtime,"material_source_sha256":FileAccess.get_sha256("res://assets/player/player_materials.gd"),"scope":"CPU imported materials and texture pixels only. No native lighting, appearance, performance, input or user acceptance."}
	var f := FileAccess.open(output,FileAccess.WRITE); f.store_string(JSON.stringify(report,"\t")); f.close()
	print("PLAYER_MATERIAL_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"output":output}))
	quit(0 if failures.is_empty() else 1)
