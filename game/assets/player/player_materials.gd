extends RefCounted
## 保留标准 PBR 与原始资产。仅补偿已知三张原创颜色图的导出编码缺失。
## 生成器把线性数组直接写为 8-bit PNG；glTF 按 sRGB 读取会再次压低反射率。
## 不修改皮肤、法线、GLB，不用发光/环境光替代真实光照。
const AUTHORED_LINEAR_COLORS := {
	"SurvivorCanvas": {"size": Vector2i(512,512), "sha256": "f3cefa051deae44c4a10aa4a4422c9c956c5b2ad6fe68a1941bdc1dee522f1d3"},
	"SurvivorKnit": {"size": Vector2i(512,512), "sha256": "9c254457f2e4c2320213586b00c46febb3f7503c385f0d35aa91430c300cd2eb"},
	"SurvivorIris": {"size": Vector2i(256,256), "sha256": "49998a247fa3dd9ba777717ef2a33ea9bfa408f2760f635b25b4a128a5ced2eb"},
}
# Keyed by the actual source resource, so shared jacket/FP and repeated setup
# reuse one conversion. Future/re-exported textures must pass the pixel signature.
static var _authored_color_cache: Dictionary = {}

static func _authoring_color_texture(source: Texture2D, material_name: String) -> Texture2D:
	if source == null or not AUTHORED_LINEAR_COLORS.has(material_name):
		return source
	var cache: Dictionary = _authored_color_cache.get(material_name, {})
	if cache.has(source):
		return cache[source]
	var image := source.get_image()
	if image == null or image.is_empty():
		return source
	image = image.duplicate()
	if image.is_compressed() and image.decompress() != OK:
		return source
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RGBA8)
	var contract: Dictionary = AUTHORED_LINEAR_COLORS[material_name]
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(image.get_data())
	if image.get_size() != contract.size or hash.finish().hex_encode() != contract.sha256:
		# A corrected or newly authored texture is left untouched, not corrected twice.
		return source
	# Build filtered levels in the authored linear domain, then encode all levels.
	image.generate_mipmaps()
	image.linear_to_srgb()
	var corrected := ImageTexture.create_from_image(image)
	corrected.resource_name = material_name + "_sRGB"
	cache[source] = corrected
	_authored_color_cache[material_name] = cache
	return corrected

static func apply(model: Node3D) -> void:
	for instance: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		instance.material_override = null
		if instance.mesh == null:
			continue
		for surface in range(instance.mesh.get_surface_count()):
			var imported := instance.mesh.surface_get_material(surface) as StandardMaterial3D
			if imported == null:
				continue
			var material := imported.duplicate() as StandardMaterial3D
			material.metallic = 0.0
			material.emission_enabled = false
			material.vertex_color_use_as_albedo = false
			material.albedo_texture = _authoring_color_texture(imported.albedo_texture, imported.resource_name)
			instance.set_surface_override_material(surface, material)
