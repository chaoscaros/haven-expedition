class_name HavenCabinInteriorArt
extends Node3D
## Fixed, original interior dressing. Add to world then apply(world) once.
## No collision, light, interaction or process callback is created here.
const ASSET := "res://assets/cabin_interior/cabin_furnishings.glb"
const FABRIC := preload("res://assets/cabin_interior/fabric.gdshader")
const BOTANICAL := "res://assets/cabin_interior/botanical_plate.png"
const FIXTURES := preload("res://assets/cabin_interior/fixture_meshes.gd")
var _applied := false
var _geometry: Node3D

static func finish_fixture(instance: MeshInstance3D, kind: String, stone_source: Material = null) -> bool:
	return FIXTURES.finish_fixture(instance,kind,stone_source)

func apply(world: Node3D) -> void:
	if _applied: return
	var house := world.get_node_or_null("HearthHouse") as Node3D
	if house == null:
		push_error("Cabin interior requires HearthHouse to exist")
		return
	_applied = true
	name = "CabinInteriorCraft"
	global_transform = house.global_transform
	# The source-only contract fixture can supply a GLTFDocument scene here,
	# avoiding stale .godot import caches while production uses PackedScene.
	if not _geometry:
		var scene: PackedScene = load(ASSET) if ResourceLoader.exists(ASSET,"PackedScene") else null
		if scene:
			_geometry = scene.instantiate()
		else:
			var document := GLTFDocument.new()
			var state := GLTFState.new()
			if document.append_from_file(ASSET,state) != OK:
				push_error("Cabin interior asset could not be loaded")
				return
			_geometry = document.generate_scene(state)
	add_child(_geometry)
	var palette: Dictionary = {}
	for key in ["wool","linen","curtain","curtain_border","rug"]:
		var cloth := ShaderMaterial.new()
		cloth.shader = FABRIC
		var colors: Dictionary = {"wool":"65796e","linen":"c6bea7","curtain":"aaa995","curtain_border":"536a6d","rug":"79715a"}
		cloth.set_shader_parameter("cloth_color",Color(colors[key]))
		cloth.set_shader_parameter("weave_scale",120.0 if key in ["wool","rug"] else 180.0)
		cloth.set_shader_parameter("weave_style",3 if key == "rug" else (2 if key == "curtain" else 1))
		palette[key] = cloth
	for pair in [["iron",Color("343c3d"),0.60,0.69],["hardware",Color("929286"),0.72,0.38],["leather",Color("68513d"),0.0,0.84],["paper",Color("c6bea7"),0.0,0.92],["wood",Color("857057"),0.0,0.88],["bottle",Color("465a43"),0.0,0.24],["embers",Color("6e2710"),0.0,0.92],["paint",Color("8b9b91"),0.0,0.72],["enamel",Color("d0cbb4"),0.12,0.27]]:
		var material := StandardMaterial3D.new()
		material.albedo_color = pair[1]
		material.metallic = pair[2]
		material.roughness = pair[3]
		palette[pair[0]] = material
	if world.has_method("surface_material"):
		var wood: Material = world.surface_material("wood")
		if wood is StandardMaterial3D:
			var rough_wood := wood.duplicate() as StandardMaterial3D
			rough_wood.albedo_color = Color("b3a28a")
			rough_wood.roughness = 0.78
			# Authored component UVs select one photographed timber strip. World
			# triplanar would ignore them and stamp wall-scale plank seams on legs.
			rough_wood.uv1_triplanar = false
			rough_wood.uv1_world_triplanar = false
			rough_wood.uv1_scale = Vector3.ONE
			rough_wood.normal_scale = 0.28
			palette.wood = rough_wood
	# Only the old real stove light illuminates the room. Ember faces glow softly
	# through the unchanged fire aperture; no Light3D or new shadow pass is added.
	palette.embers.emission_enabled = true
	palette.embers.emission = Color("b84512")
	palette.embers.emission_energy_multiplier = 0.65
	for instance: MeshInstance3D in _geometry.find_children("*","MeshInstance3D",true,false):
		var key := str(instance.name).get_slice("__",1)
		if palette.has(key): instance.material_override = palette[key]
		instance.visibility_range_end = 65.0
		instance.visibility_range_end_margin = 5.0
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if key in ["wool","linen","curtain","wood","paint"] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_add_botanical_picture()

func _add_botanical_picture() -> void:
	var texture: Texture2D = load(BOTANICAL) if ResourceLoader.exists(BOTANICAL,"Texture2D") else null
	if not texture:
		var image := Image.load_from_file(BOTANICAL)
		if image and not image.is_empty():
			image.generate_mipmaps()
			texture = ImageTexture.create_from_image(image)
	if not texture:
		push_error("Original botanical illustration is missing")
		return
	var material := StandardMaterial3D.new()
	material.albedo_texture = texture
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	material.roughness = 0.94
	material.metallic = 0.0
	var plane := QuadMesh.new()
	plane.size = Vector2(0.62,0.93)
	var picture := MeshInstance3D.new()
	picture.name = "OriginalBotanicalPlate"
	picture.mesh = plane
	picture.material_override = material
	picture.position = Vector3(1.45,2.05,-3.803)
	picture.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	picture.visibility_range_end = 35.0
	add_child(picture)

func debug_snapshot() -> Dictionary:
	var result := {"meshes":0,"surfaces":0,"triangles":0,"glb_surfaces":0,"glb_triangles":0,"shadow_casters":0,"collisions":0,"lights":0,"process_enabled":is_processing()}
	if not _geometry: return result
	for instance: MeshInstance3D in find_children("*","MeshInstance3D",true,false):
		result.meshes += 1
		result.surfaces += instance.mesh.get_surface_count()
		result.triangles += instance.mesh.get_faces().size()/3
		if _geometry.is_ancestor_of(instance):
			result.glb_surfaces += instance.mesh.get_surface_count()
			result.glb_triangles += instance.mesh.get_faces().size()/3
		if instance.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON: result.shadow_casters += 1
	result.collisions = find_children("*","CollisionObject3D",true,false).size()
	result.lights = find_children("*","Light3D",true,false).size()
	return result
