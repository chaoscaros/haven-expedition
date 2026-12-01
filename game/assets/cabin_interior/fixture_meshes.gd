extends RefCounted
## Original cached startup geometry. Replaces only the two old visible BoxMeshes;
## their positions, material-independent scene logic and sibling colliders stay put.
const SIZES := {"stove":Vector3(0.92,1.1,0.75),"hearth":Vector3(1.7,0.16,1.5)}
const RADII := {"stove":0.022,"hearth":0.028}
static var _meshes: Dictionary = {}
static var _materials: Dictionary = {}
const SLATE_SHADER := """shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
uniform sampler2D stone_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 slate_dark : source_color;
uniform vec4 slate_light : source_color;
uniform vec2 texture_scale = vec2(1.0);
uniform vec2 texture_offset = vec2(0.0);
uniform float normal_strength = 0.55;
uniform bool has_normal = false;
uniform bool has_roughness = false;
void fragment() {
    vec2 uv = UV * texture_scale + texture_offset;
    // The source_color sampler is already linear. Preserve the scanned stone's
    // brightness structure, discard only its brown chroma, then tint cool slate.
    float luminance = dot(texture(stone_color, uv).rgb, vec3(0.2126,0.7152,0.0722));
    float tone = clamp(luminance * 2.20 + 0.10, 0.0, 1.0);
    ALBEDO = mix(slate_dark.rgb, slate_light.rgb, tone);
    ROUGHNESS = has_roughness ? mix(0.72,0.98,texture(stone_roughness,uv).r) : 0.88;
    METALLIC = 0.0;
    SPECULAR = 0.28;
    if (has_normal) {
        NORMAL_MAP = texture(stone_normal, uv).rgb;
        NORMAL_MAP_DEPTH = normal_strength;
    }
}
"""

static func finish_fixture(instance: MeshInstance3D, kind: String, stone_source: Material = null) -> bool:
	if instance == null or not SIZES.has(kind): return false
	if instance.get_meta("cabin_beveled_fixture","") == kind: return true
	# Guard integration mistakes before changing any resource. Existing exact size
	# is the contract; a caller cannot accidentally bevel another room's furniture.
	var old_box := instance.mesh as BoxMesh
	if old_box == null or not old_box.size.is_equal_approx(SIZES[kind]): return false
	instance.mesh = mesh_for(kind)
	instance.material_override = material_for(kind,stone_source)
	instance.set_meta("cabin_beveled_fixture",kind)
	return true

static func mesh_for(kind: String) -> ArrayMesh:
	if not SIZES.has(kind): return null
	if not _meshes.has(kind): _meshes[kind] = _rounded_box(SIZES[kind],RADII[kind])
	return _meshes[kind]

static func material_for(kind: String, stone_source: Material = null) -> Material:
	var key := kind+":"+str(stone_source.get_instance_id() if stone_source else 0)
	if _materials.has(key): return _materials[key]
	var material: Material
	if kind == "hearth" and stone_source is StandardMaterial3D:
		var slate := ShaderMaterial.new()
		var shader := Shader.new()
		shader.code = SLATE_SHADER
		slate.shader = shader
		slate.set_shader_parameter("stone_color",stone_source.albedo_texture)
		slate.set_shader_parameter("stone_normal",stone_source.normal_texture)
		slate.set_shader_parameter("stone_roughness",stone_source.roughness_texture)
		slate.set_shader_parameter("has_normal",stone_source.normal_enabled and stone_source.normal_texture != null)
		slate.set_shader_parameter("has_roughness",stone_source.roughness_texture != null)
		slate.set_shader_parameter("normal_strength",stone_source.normal_scale)
		slate.set_shader_parameter("texture_scale",Vector2(stone_source.uv1_scale.x,stone_source.uv1_scale.y))
		slate.set_shader_parameter("texture_offset",Vector2(stone_source.uv1_offset.x,stone_source.uv1_offset.y))
		slate.set_shader_parameter("slate_dark",Color("3d4852"))
		slate.set_shader_parameter("slate_light",Color("8c979d"))
		material = slate
	else:
		var standard := StandardMaterial3D.new()
		standard.albedo_color = Color("424a4f") if kind == "stove" else Color("535e63")
		standard.metallic = 0.58 if kind == "stove" else 0.0
		standard.roughness = 0.62 if kind == "stove" else 0.91
		standard.emission_enabled = false
		material = standard
	_materials[key] = material
	return material

static func _axis_steps(half: float, radius: float) -> PackedFloat32Array:
	var core := half-radius
	return PackedFloat32Array([-half,-core-radius*2.0/3.0,-core-radius/3.0,-core,core,core+radius/3.0,core+radius*2.0/3.0,half])

static func _rounded_box(size: Vector3, radius: float) -> ArrayMesh:
	var half := size*0.5
	var core := half-Vector3.ONE*radius
	# For every face u cross v points outwards. Godot's visible triangle winding
	# is clockwise; the order below matches the existing BoxMesh front faces.
	var faces := [
		[Vector3.RIGHT,Vector3.UP,Vector3.BACK,half.x,half.y,half.z],
		[Vector3.LEFT,Vector3.DOWN,Vector3.BACK,half.x,half.y,half.z],
		[Vector3.UP,Vector3.BACK,Vector3.RIGHT,half.y,half.z,half.x],
		[Vector3.DOWN,Vector3.FORWARD,Vector3.RIGHT,half.y,half.z,half.x],
		[Vector3.BACK,Vector3.RIGHT,Vector3.UP,half.z,half.x,half.y],
		[Vector3.FORWARD,Vector3.LEFT,Vector3.UP,half.z,half.x,half.y]
	]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for face in faces:
		var n: Vector3 = face[0]
		var u: Vector3 = face[1]
		var v: Vector3 = face[2]
		var us := _axis_steps(face[4],radius)
		var vs := _axis_steps(face[5],radius)
		for row in range(vs.size()-1):
			for column in range(us.size()-1):
				for corner in [Vector2i(0,0),Vector2i(1,1),Vector2i(1,0),Vector2i(0,0),Vector2i(0,1),Vector2i(1,1)]:
					var raw: Vector3 = n*float(face[3])+u*us[column+corner.x]+v*vs[row+corner.y]
					var nearest := raw.clamp(-core,core)
					var normal := (raw-nearest).normalized()
					var point := nearest+normal*radius
					surface.set_normal(normal)
					surface.set_uv(Vector2(raw.dot(u),raw.dot(v)))
					surface.add_vertex(point)
	surface.index()
	surface.generate_tangents()
	var result := surface.commit()
	result.resource_name = "Original rounded cabin fixture"
	return result
