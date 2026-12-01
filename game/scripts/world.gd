extends Node3D
class_name HavenWorld

const WoodlandArt = preload("res://scripts/world_art.gd")
const HomeCraft = preload("res://scripts/home_art.gd")
const CabinInterior = preload("res://scripts/cabin_interior_art.gd")
const TEXTURE_ROOT = "res://assets/textures/polyhaven/"
const ROAD_SURFACE_CELL_SIZE := 16.0
const ROAD_SURFACE_EDGE_EPSILON := 0.0000001

## Deterministic, collision-backed exploration landscape. All construction is startup-only.
var locations: Dictionary = {
	"base": Vector3(0, 0, 0), "A": Vector3(-450, 0, -600),
	"B": Vector3(650, 0, -900), "C": Vector3(150, 0, -1600),
	"recovery": Vector3(-65, 0, 25), "winch": Vector3(565,0,-737.5)
}
var winch_gate_rotation: float = atan2(-170.0,235.0)
var _m: Dictionary = {}
var _roads: Array = []
var _road_surface_cells: Dictionary = {}
var _road_surface_triangles: Array[PackedVector3Array] = []
var _noise := FastNoiseLite.new()
var _detail_noise := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()
var _built := false
var _terrain_material: Material
var _environment: Environment
var _sun: DirectionalLight3D
var _sky_material: ShaderMaterial
var _ridge_material: ShaderMaterial
var _sky_weather := -1.0
var shelter_roofs: Array[Dictionary] = []
var shelter_canopies: Array[Dictionary] = []
var vegetation_inventory: Array[Dictionary] = []
var _pine_lod_meshes: Array = []

func shelter_at(point:Vector3)->bool:
	# The authored roofs are visual meshes. Their shelter volumes derive from the
	# same dimensions/transform rather than adding physics obstacles to old saves.
	for roof in shelter_roofs:
		var local:Vector3=roof.transform.affine_inverse()*point
		if absf(local.x)>float(roof.width)*0.5 or absf(local.z)>float(roof.depth)*0.5:continue
		var top=float(roof.eave)+float(roof.rise)*(1.0-absf(local.x)/(float(roof.width)*0.5))
		if local.y>=-0.2 and local.y<top-0.12:return true
	for canopy in shelter_canopies:
		if point.y<float(canopy.base_y)-0.2:continue
		var local:Vector3=canopy.inverse*point
		var up:Vector3=canopy.local_up
		# Project vertically onto the real tilted underside. Testing the point's
		# local X/Z alone would shift the sheltered footprint near sloping eaves.
		var distance:float=(float(canopy.underside)-local.y)/up.y
		if distance<=0.12:continue
		var hit:Vector3=local+up*distance
		if absf(hit.x)<=float(canopy.width)*0.5 and absf(hit.z)<=float(canopy.depth)*0.5:return true
	return false

func _register_canopy(roof:MeshInstance3D,base:Node3D)->void:
	var slab:=roof.mesh as BoxMesh
	var inverse:=roof.global_transform.affine_inverse()
	shelter_canopies.append({"inverse":inverse,"local_up":inverse.basis*Vector3.UP,
		"width":slab.size.x,"depth":slab.size.z,"underside":-slab.size.y*0.5,"base_y":base.global_position.y})

func surface_material(key: String) -> Material:
	return _m.get(key,_m.get("wood"))

func build_world() -> void:
	if _built:
		return
	_built = true
	_rng.seed = 294108
	_noise.seed = 392
	_noise.frequency = 0.0027
	_noise.fractal_octaves = 3
	_detail_noise.seed = 185
	_detail_noise.frequency = 0.032
	_detail_noise.fractal_octaves = 2
	_make_roads()
	_make_materials()
	_make_atmosphere()
	_make_terrain()
	_make_road_surfaces()
	for key: String in locations:
		var p: Vector3 = locations[key]
		p.y = ground_height(p.x, p.z)
		locations[key] = p
	_make_home()
	_make_warehouse()
	_make_repair_station()
	_make_industrial_yard()
	_make_recovery()
	_make_forest()
	_make_yard_details()
	_make_woodland_floor()
	_make_home_finish()
	var home_craft := HomeCraft.new()
	add_child(home_craft)
	home_craft.apply(self)
	var cabin_interior := CabinInterior.new()
	add_child(cabin_interior)
	cabin_interior.apply(self)
	_make_distant_ridges()

func _make_roads() -> void:
	# Every junction shares one surveyed height. No route requires an upgrade.
	_roads = [
		[Vector3(0,0,30),Vector3(0,0,-70),Vector3(-80,4,-190),Vector3(-120,8,-280),Vector3(-260,14,-420),Vector3(-450,22,-545),Vector3(-450,22,-600)],
		[Vector3(-120,8,-280),Vector3(90,10,-345),Vector3(240,16,-480),Vector3(480,26,-620),Vector3(650,36,-770),Vector3(650,39,-900)],
		[Vector3(-450,22,-565),Vector3(-500,22,-565),Vector3(-512,23,-685),Vector3(-520,28,-820),Vector3(-400,34,-1050),Vector3(-160,41,-1200),Vector3(80,49,-1410),Vector3(150,54,-1600)],
		[Vector3(650,39,-875),Vector3(705,39,-875),Vector3(710,40,-970),Vector3(610,43,-1130),Vector3(400,48,-1300),Vector3(80,49,-1410)],
		[Vector3(0,0,18),Vector3(-30,0,28),Vector3(-65,0,25)],
		# Optional gated cut-through; road[1] remains the ungated route to B.
		[Vector3(480,26,-620),Vector3(565,32.5,-737.5),Vector3(650,39,-855)]
	]

func _road_sample(x: float, z: float) -> Vector2:
	var p := Vector2(x,z)
	var best := 10000000.0
	var height := 0.0
	for road: Array in _roads:
		for i in range(road.size()-1):
			var a: Vector3 = road[i]
			var b: Vector3 = road[i+1]
			var av := Vector2(a.x,a.z)
			var bv := Vector2(b.x,b.z)
			var delta := bv-av
			var t := clampf((p-av).dot(delta)/delta.length_squared(),0.0,1.0)
			var distance := p.distance_squared_to(av+delta*t)
			if distance < best:
				best = distance
				height = lerpf(a.y,b.y,t)
	return Vector2(sqrt(best),height)

func road_surface_height(x: float, z: float, fallback: float) -> float:
	# Roads are static world-coordinate ribbons without collision. Use their actual
	# committed triangle planes, not the analytic terrain height between vertices.
	if not is_finite(x) or not is_finite(z):
		return fallback
	var cell := Vector2i(floori(x / ROAD_SURFACE_CELL_SIZE), floori(z / ROAD_SURFACE_CELL_SIZE))
	if not _road_surface_cells.has(cell):
		return fallback
	var found := false
	var highest := 0.0
	for triangle_id: int in _road_surface_cells[cell]:
		var triangle: PackedVector3Array = _road_surface_triangles[triangle_id]
		var a := triangle[0]
		var b := triangle[1]
		var c := triangle[2]
		var bx := float(b.x) - float(a.x)
		var bz := float(b.z) - float(a.z)
		var cx := float(c.x) - float(a.x)
		var cz := float(c.z) - float(a.z)
		var determinant := bx * cz - bz * cx
		var dx := x - float(a.x)
		var dz := z - float(a.z)
		var u := (dx * cz - dz * cx) / determinant
		var v := (bx * dz - bz * dx) / determinant
		if u < -ROAD_SURFACE_EDGE_EPSILON or v < -ROAD_SURFACE_EDGE_EPSILON or u + v > 1.0 + ROAD_SURFACE_EDGE_EPSILON:
			continue
		var height := float(a.y) + u * (float(b.y) - float(a.y)) + v * (float(c.y) - float(a.y))
		if not found or height > highest:
			highest = height
			found = true
	return highest if found else fallback

func _index_road_surface(mesh: ArrayMesh) -> void:
	# Startup-only index built from final mesh data, including any vertex/index
	# conversion performed by SurfaceTool.commit(). Queries never add cache entries.
	for surface in range(mesh.get_surface_count()):
		var arrays := mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
		var count := vertices.size() if indices.is_empty() else indices.size()
		for i in range(0, count - 2, 3):
			var a := vertices[i if indices.is_empty() else indices[i]]
			var b := vertices[i + 1 if indices.is_empty() else indices[i + 1]]
			var c := vertices[i + 2 if indices.is_empty() else indices[i + 2]]
			var determinant := (float(b.x) - float(a.x)) * (float(c.z) - float(a.z)) - (float(b.z) - float(a.z)) * (float(c.x) - float(a.x))
			if absf(determinant) <= 0.000000000001:
				continue
			var triangle_id := _road_surface_triangles.size()
			_road_surface_triangles.append(PackedVector3Array([a,b,c]))
			var min_x := floori(minf(a.x,minf(b.x,c.x)) / ROAD_SURFACE_CELL_SIZE)
			var max_x := floori(maxf(a.x,maxf(b.x,c.x)) / ROAD_SURFACE_CELL_SIZE)
			var min_z := floori(minf(a.z,minf(b.z,c.z)) / ROAD_SURFACE_CELL_SIZE)
			var max_z := floori(maxf(a.z,maxf(b.z,c.z)) / ROAD_SURFACE_CELL_SIZE)
			for z_cell in range(min_z,max_z + 1):
				for x_cell in range(min_x,max_x + 1):
					var cell := Vector2i(x_cell,z_cell)
					if not _road_surface_cells.has(cell):
						_road_surface_cells[cell] = []
					_road_surface_cells[cell].append(triangle_id)

func ground_height(x: float, z: float) -> float:
	# Called by vehicles, player grounding, construction and recovery placement.
	var natural := -z*0.022 + _noise.get_noise_2d(x,z)*48.0
	natural += _detail_noise.get_noise_2d(x,z)*1.4
	var road := _road_sample(x,z)
	var h := lerpf(road.y,natural,smoothstep(10.0,48.0,road.x))
	var sites := [Vector4(0,0,0,76),Vector4(-450,-600,22,46),Vector4(650,-900,39,49),Vector4(150,-1600,54,62),Vector4(-65,25,0,18)]
	for s: Vector4 in sites:
		var d := Vector2(x-s.x,z-s.y).length()
		h = lerpf(s.z,h,smoothstep(s.w,s.w+42.0,d))
	return h

func _make_materials() -> void:
	for pair: Array in [
		["wood",Color("685245")],["wood_light",Color("927153")],["wood_dark",Color("3f3630")],
		["roof",Color("343e45")],["steel",Color("677177")],["iron",Color("272f35")],
		["concrete",Color("737b7b")],["rust",Color("7c4936")],["red",Color("6b3832")],
		["yellow",Color("ba8d40")],["canvas",Color("5a6250")],["white",Color("bec4be")],
		["road",Color("454b49")],["rut",Color("333c3b")],["gravel",Color("65706c")],
		["soil",Color("4e5047")],["black",Color("151d20")],["snow",Color("aebdbd")]
	]:
		var material := StandardMaterial3D.new()
		material.albedo_color = pair[1]
		material.roughness = 0.89
		_m[pair[0]] = material
	for key: String in ["steel","iron","roof","rust"]:
		_m[key].metallic = 0.38
	_m["wood"].albedo_texture = _wood_texture()
	_m["wood_light"].albedo_texture = _m["wood"].albedo_texture
	for key in ["wood","wood_light","wood_dark"]:
		_apply_surface_textures(_m[key],"weathered_planks",0.65)
		_m[key].albedo_color=Color.WHITE if key=="wood" else (Color("efe3cb") if key=="wood_light" else Color("82776a"))
	_make_room_materials()
	var rock_surface := StandardMaterial3D.new()
	_apply_surface_textures(rock_surface,"rock_face",0.52)
	rock_surface.albedo_color=Color("bfc6bf")
	_m["rock_surface"]=rock_surface
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color("ffcd83")
	glow.emission_enabled = true
	glow.emission = Color("ff9b3c")
	glow.emission_energy_multiplier = 1.3
	_m["glow"] = glow
	var fire := glow.duplicate() as StandardMaterial3D
	fire.albedo_color = Color("ff6a20")
	fire.emission_energy_multiplier = 2.0
	_m["fire"] = fire
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.58,0.72,0.73,0.25)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.15
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	_m["glass"] = glass
	var nature := StandardMaterial3D.new()
	nature.vertex_color_use_as_albedo = true
	nature.vertex_color_is_srgb = true
	nature.roughness = 1.0
	_m["nature"] = nature
	_m["pine_bark"] = WoodlandArt.bark_material()
	_m["pine_needles"] = WoodlandArt.plant_material("fir")
	_m["meadow_grass"] = WoodlandArt.plant_material("grass")
	_m["meadow_dry"] = WoodlandArt.plant_material("grass",true)
	var terrain_noise := NoiseTexture2D.new()
	terrain_noise.width = 256
	terrain_noise.height = 256
	terrain_noise.seamless = true
	var surface_noise := FastNoiseLite.new()
	surface_noise.seed = 2719
	surface_noise.frequency = 0.08
	surface_noise.fractal_octaves = 4
	terrain_noise.noise = surface_noise
	var ramp := Gradient.new()
	ramp.colors = PackedColorArray([Color(0.45,0.48,0.44),Color(0.84,0.85,0.79)])
	terrain_noise.color_ramp = ramp
	var ground_material := ShaderMaterial.new()
	ground_material.shader = load("res://assets/environment/cold_forest_floor.gdshader")
	ground_material.set_shader_parameter("forest_color",load(TEXTURE_ROOT+"forest_ground_04/albedo.jpg"))
	ground_material.set_shader_parameter("gravel_color",load(TEXTURE_ROOT+"gravel_floor/albedo.jpg"))
	ground_material.set_shader_parameter("forest_detail",load("res://assets/environment/forest_normal_roughness.png"))
	_terrain_material = ground_material
	var road_shader := Shader.new()
	road_shader.code = """shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;
uniform sampler2D gravel_color : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_rough : filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 world_position;
varying vec3 world_normal;
void vertex() {
 world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
 world_normal=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment() {
 vec2 p = world_position.xz;
 vec3 scan=texture(gravel_color,p*0.40).rgb;
 float grains=dot(scan,vec3(0.299,0.587,0.114));
 float patch=0.55+sin(p.x*0.17)*sin(p.y*0.13)*0.08;
 float edge = abs(UV.x*2.0-1.0);
 float rut = 1.0-smoothstep(0.045,0.13,abs(abs(UV.x-0.5)-0.20)+(patch-0.6)*0.04);
 // Preserve photographic contrast and make compacted damp wheel ruts readable.
 ALBEDO=scan*vec3(0.50,0.55,0.55)*(1.0-rut*0.33);
 ROUGHNESS=0.88-rut*0.24;
 float near_detail=1.0-smoothstep(10.0,24.0,length(VERTEX));
 if(near_detail>0.01) {
  ROUGHNESS=mix(0.96,texture(gravel_rough,p*0.40).r,near_detail*0.6);
  vec3 n=normalize(world_normal);
  vec3 t=normalize(vec3(1.0,-n.x/max(n.y,0.1),0.0));
  vec3 b=normalize(cross(t,n));
  vec3 detail_normal=texture(gravel_normal,p*0.40).rgb*2.0-1.0;
  NORMAL=normalize((VIEW_MATRIX*vec4(t*detail_normal.x*0.37*near_detail+b*detail_normal.y*0.37*near_detail+n*max(detail_normal.z,0.6),0.0)).xyz);
 }
 ALPHA = 1.0-smoothstep(0.62,1.0,edge+(patch-0.58)*0.55+(grains-0.6)*0.18);
}
"""
	var road_material := ShaderMaterial.new()
	road_material.shader = road_shader
	road_material.set_shader_parameter("gravel_color",load(TEXTURE_ROOT+"gravel_floor/albedo.jpg"))
	road_material.set_shader_parameter("gravel_normal",load(TEXTURE_ROOT+"gravel_floor/normal.jpg"))
	road_material.set_shader_parameter("gravel_rough",load(TEXTURE_ROOT+"gravel_floor/roughness.jpg"))
	_m["road_soft"] = road_material
	_m["roof"].roughness=0.83
	_m["roof"].metallic=0.22
	_m["roof"].roughness_texture=terrain_noise
	_m["steel"].roughness=0.64
	# Interior slabs retain their original geometry; worn concrete is a visual surface.
	var floor_shader := Shader.new()
	floor_shader.code="""shader_type spatial;
uniform sampler2D wear_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wear_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 world_position;
varying vec3 local_position;
void vertex() {
 world_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
 local_position=VERTEX;
}
void fragment() {
 vec2 uv=world_position.xz*0.63;
 float scan=dot(texture(wear_texture,uv).rgb,vec3(0.299,0.587,0.114));
 float detail=clamp(scan/0.48,0.65,1.35);
 vec2 cell=fract(world_position.xz/3.0);
 vec2 edge=min(cell,vec2(1.0)-cell);
 float joint=1.0-smoothstep(0.001,0.0035+fwidth(world_position.x/3.0),min(edge.x,edge.y));
 float oil=(1.0-smoothstep(0.3,1.3,length((local_position.xz-vec2(3.0,-2.0))/vec2(2.6,0.85))))*0.60;
 oil+=1.0-smoothstep(0.2,1.2,length((local_position.xz-vec2(-5.0,3.0))/vec2(1.0,0.65)));
 ALBEDO=pow(vec3(0.47,0.49,0.47),vec3(2.2))*detail*(1.0-joint*0.30)*(1.0-oil*0.15);
 ROUGHNESS=0.96-oil*0.09;
 float near_detail=1.0-smoothstep(8.0,24.0,length(VERTEX));
 if(near_detail>0.01) {
  vec3 n=texture(wear_normal,uv).rgb*2.0-1.0;
  NORMAL=normalize((VIEW_MATRIX*vec4(n.x*0.17*near_detail,max(n.z,0.8),n.y*0.17*near_detail,0.0)).xyz);
 }
}
"""
	var floor_material := ShaderMaterial.new()
	floor_material.shader=floor_shader
	floor_material.set_shader_parameter("wear_texture",load(TEXTURE_ROOT+"rock_face/albedo.jpg"))
	floor_material.set_shader_parameter("wear_normal",load(TEXTURE_ROOT+"rock_face/normal.jpg"))
	_m["concrete_floor"]=floor_material

func _make_room_materials() -> void:
	for entry: Array in [["room_floor",0,0.19],["room_wainscot",1,0.145],["room_ceiling",2,0.18],["room_trim",3,0.16]]:
		var material:=ShaderMaterial.new()
		material.shader=load("res://assets/environment/room_timber.gdshader")
		material.set_shader_parameter("finish",entry[1])
		material.set_shader_parameter("board_width",entry[2])
		material.set_shader_parameter("wood_color",_m.wood.albedo_texture)
		material.set_shader_parameter("wood_normal",_m.wood.normal_texture)
		material.set_shader_parameter("wood_roughness",_m.wood.roughness_texture)
		_m[entry[0]]=material
	var wear:=NoiseTexture2D.new()
	wear.width=128
	wear.height=128
	wear.seamless=true
	wear.generate_mipmaps=true
	var noise:=FastNoiseLite.new()
	noise.seed=48593
	noise.frequency=0.08
	noise.fractal_octaves=2
	wear.noise=noise
	var plaster:=ShaderMaterial.new()
	plaster.shader=load("res://assets/environment/room_plaster.gdshader")
	plaster.set_shader_parameter("wear_map",wear)
	_m["room_plaster"]=plaster
	var bulb:=StandardMaterial3D.new()
	bulb.albedo_color=Color("cdb991")
	bulb.roughness=0.64
	bulb.emission_enabled=true
	bulb.emission=Color("ffdfaa")
	bulb.emission_energy_multiplier=0.42
	_m["room_bulb"]=bulb

func _apply_surface_textures(material: StandardMaterial3D, asset: String, scale_m: float) -> void:
	material.albedo_texture=load(TEXTURE_ROOT+asset+"/albedo.jpg")
	material.normal_enabled=true
	material.normal_texture=load(TEXTURE_ROOT+asset+"/normal.jpg")
	material.normal_scale=0.65
	material.roughness=1.0
	material.roughness_texture=load(TEXTURE_ROOT+asset+"/roughness.jpg")
	material.uv1_triplanar=true
	material.uv1_world_triplanar=true
	material.uv1_scale=Vector3.ONE*scale_m
	if asset=="weathered_planks":
		# Keep the scanned plank width, but let vertical grain span a room-height
		# board instead of repeating a horizontal texture seam every 1.5 metres.
		material.uv1_scale.y=scale_m*0.31

func _wood_texture() -> ImageTexture:
	var img := Image.create(64,256,false,Image.FORMAT_RGB8)
	var n := FastNoiseLite.new()
	n.seed = 391
	n.frequency = 0.12
	for y in range(256):
		for x in range(64):
			var grain := 0.81+n.get_noise_2d(x*2.0,y*0.15)*0.15
			if x%16 == 0:
				grain *= 0.55
			img.set_pixel(x,y,Color(grain,grain,grain))
	return ImageTexture.create_from_image(img)

func _make_atmosphere() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	# Photographic sky only: no painted terrain, buildings or gameplay backdrop.
	# The fixed panorama costs one texture read; weather changes tint/exposure.
	var sky_shader := Shader.new()
	sky_shader.code="""shader_type sky;
uniform sampler2D panorama : source_color, filter_linear_mipmap, repeat_enable;
uniform float weather = 0.0;
uniform float sky_rotation = 0.43;
void sky() {
 vec3 photo=texture(panorama,vec2(fract(SKY_COORDS.x+sky_rotation),SKY_COORDS.y)).rgb;
 // Compatibility sky output is LDR: compress the photographic HDR shoulder
 // before output so bright clouds retain structure instead of clipping white.
 photo=photo*0.42/(vec3(1.0)+photo*0.42);
 float luminance=dot(photo,vec3(0.2126,0.7152,0.0722));
 vec3 cold_cloud=luminance*vec3(0.68,0.80,0.94);
 vec3 color=mix(photo,cold_cloud,weather*0.88)*mix(0.72,0.29,weather);
 COLOR=mix(vec3(0.16,0.20,0.22),color,smoothstep(-0.08,0.025,EYEDIR.y));
}
"""
	var sky_material := ShaderMaterial.new()
	sky_material.shader=sky_shader
	sky_material.set_shader_parameter("panorama",load("res://assets/environment/sky/kloppenheim_01_puresky_2k.hdr"))
	_sky_material=sky_material
	sky.sky_material = sky_material
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color("9daebc")
	e.ambient_light_energy = 0.45
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	# Native A/B on the integrated GPU measured ~2 ms for limited visible gain.
	# Keep the actual lamp shadow and material AO without a full-screen SSAO pass.
	e.ssao_enabled=false
	e.ssao_radius=1.15
	e.ssao_intensity=1.25
	e.fog_enabled = true
	e.fog_light_color = Color("9bafb9")
	e.fog_light_energy = 0.55
	e.fog_density = 0.0007
	e.fog_sky_affect = 0.26
	env.environment = e
	_environment=e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.name = "Late afternoon sun"
	sun.rotation_degrees = Vector3(-28,-34,0)
	sun.light_color = Color("ffe0ba")
	sun.light_energy = 1.0
	sun.shadow_enabled = true
	sun.shadow_bias = 0.035
	sun.shadow_normal_bias = 0.8
	sun.directional_shadow_max_distance = 100.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	add_child(sun)
	_sun=sun
	apply_weather(0.0)

func apply_weather(amount: float) -> void:
	var weather := clampf(amount,0.0,1.0) if is_finite(amount) else 0.0
	if _ridge_material:
		_ridge_material.set_shader_parameter("ridge_color",Color("424d54").lerp(Color("344049"),weather))
	if _sky_material and (absf(weather-_sky_weather)>=0.02 or weather in [0.0,1.0] and weather!=_sky_weather):
		_sky_material.set_shader_parameter("weather",weather)
		_sky_weather=weather
	if _environment:
		_environment.fog_density=lerpf(0.00065,0.008,weather)
		_environment.fog_light_color=Color("9eafb5").lerp(Color("788b96"),weather)
		_environment.ambient_light_color=Color("9eacb5").lerp(Color("9caebc"),weather)
		_environment.ambient_light_energy=lerpf(0.35,0.48,weather)
	if _sun:
		_sun.light_energy=lerpf(1.15,0.36,weather)
		_sun.light_color=Color("fff0db").lerp(Color("d8e1e8"),weather)

func _make_terrain() -> void:
	# 36 chunks; 115,200 triangles total, each with a matching static collision mesh.
	for tz in range(6):
		for tx in range(6):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			var origin := Vector2(-1200+tx*400,-2100+tz*400)
			var grid: Array[Vector3] = []
			var colors: Array[Color] = []
			for z in range(41):
				for x in range(41):
					var wx := origin.x+x*10.0
					var wz := origin.y+z*10.0
					var h := ground_height(wx,wz)
					grid.append(Vector3(wx,h,wz))
					var n := _noise.get_noise_2d(wx*3.2+124.0,wz*3.2-275.0)
					var moss := smoothstep(-0.20,0.22,n)
					var stone := smoothstep(-0.02,0.33,_detail_noise.get_noise_2d(wx*0.65+300.0,wz*0.65+115.0))
					var frost := smoothstep(0.04,0.33,_detail_noise.get_noise_2d(wx*1.35-910.0,wz*1.35+673.0))
					var road := _road_sample(wx,wz).x
					var cleared := 1.0-smoothstep(4.0,12.0,road)
					# Packed static surface weights, not albedo: the source photographs
					# retain their contrast instead of being forced through grey tint.
					var color := Color(moss*(1.0-cleared*0.80),maxf(stone,cleared*0.52),frost,cleared)
					colors.append(color)
			for z in range(40):
				for x in range(40):
					var a := z*41+x
					for index: int in [a,a+1,a+41,a+1,a+42,a+41]:
						st.set_color(colors[index])
						st.add_vertex(grid[index])
			st.generate_normals()
			st.index()
			var mesh := st.commit()
			var node := MeshInstance3D.new()
			node.name = "Terrain_%s_%s"%[tx,tz]
			node.mesh = mesh
			node.material_override = _terrain_material
			# Terrain still receives building/tree shadows; avoid distant landscape self-shadow acne.
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(node)
			node.create_trimesh_collision()

func _make_road_surfaces() -> void:
	for road: Array in _roads:
		_ribbon(road,6.6,0.06,_m["road_soft"],0.0)
	# Distinct roadside posts, sparse enough not to form an obstacle course.
	var roadside := Node3D.new()
	add_child(roadside)
	for road: Array in _roads:
		for j in range(road.size()-1):
			var a: Vector3 = road[j]
			var b: Vector3 = road[j+1]
			var direction := (b-a).normalized()
			var side := Vector3(-direction.z,0,direction.x)
			for d in range(28,int(a.distance_to(b)),65):
				var p := a.lerp(b,float(d)/a.distance_to(b))+side*8.0
				p.y = ground_height(p.x,p.z)
				_box(roadside,p+Vector3(0,0.55,0),Vector3(0.15,1.1,0.15),"wood_dark")
				_box(roadside,p+Vector3(0,0.94,0),Vector3(0.17,0.14,0.17),"white")
	_merge_visuals(roadside)

func _ribbon(points: Array,width: float,lift: float,material: Material,offset: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(points.size()-1):
		var a: Vector3 = points[i]
		var b: Vector3 = points[i+1]
		var delta := b-a
		var side := Vector3(-delta.z,0,delta.x).normalized()
		var count := maxi(1,int(delta.length()/5.0))
		for j in range(count):
			var p := a.lerp(b,float(j)/count)+side*offset
			var q := a.lerp(b,float(j+1)/count)+side*offset
			var corners := [p-side*width*0.5,p+side*width*0.5,q-side*width*0.5,q+side*width*0.5]
			for k: int in [0,2,1,1,2,3]:
				var v: Vector3 = corners[k]
				v.y = ground_height(v.x,v.z)+lift
				st.set_uv(Vector2(float(k%2),float(j+int(k/2))))
				st.add_vertex(v)
	st.generate_normals()
	var node := MeshInstance3D.new()
	node.mesh = st.commit()
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	_index_road_surface(node.mesh)

func _box(parent: Node3D,p: Vector3,size: Vector3,material: String,solid := false,rotation := Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _m[material]
	node.position = p
	node.rotation = rotation
	parent.add_child(node)
	if solid:
		var body := StaticBody3D.new()
		body.position = p
		body.rotation = rotation
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		collision.shape = shape
		body.add_child(collision)
		parent.add_child(body)
	return node

func _cylinder(parent: Node3D,p: Vector3,radius: float,height: float,material: String,rotation := Vector3.ZERO) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 12
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _m[material]
	node.position = p
	node.rotation = rotation
	parent.add_child(node)

func _beam(parent: Node3D,a: Vector3,b: Vector3,width: float,material: String) -> void:
	var node := _box(parent,(a+b)*0.5,Vector3(width,a.distance_to(b),width),material)
	node.quaternion = Quaternion(Vector3.UP,(b-a).normalized())

func _merge_visuals(parent: Node3D) -> void:
	# Build once, batch all static architecture by material; retain simple collisions.
	var batches: Dictionary = {}
	var old_nodes: Array[Node] = []
	for child in parent.get_children():
		if child is MeshInstance3D and child.mesh != null:
			# Keep intentionally shadow-free slabs separate; batching must preserve this flag.
			if child.cast_shadow!=GeometryInstance3D.SHADOW_CASTING_SETTING_ON:continue
			var material: Material = child.material_override
			if not batches.has(material):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				batches[material] = st
			for surface in range(child.mesh.get_surface_count()):
				batches[material].append_from(child.mesh,surface,child.transform)
			old_nodes.append(child)
	for material: Material in batches:
		var instance := MeshInstance3D.new()
		instance.mesh = batches[material].commit()
		instance.material_override = material
		parent.add_child(instance)
	for node in old_nodes:
		node.free()

func _lamp(parent: Node3D,p: Vector3,energy := 1.7,range_m := 8.0) -> void:
	_box(parent,p,Vector3(0.24,0.34,0.24),"glow")
	_box(parent,p+Vector3(0,0.21,0),Vector3(0.37,0.08,0.37),"iron")
	var light := OmniLight3D.new()
	light.position = p
	light.light_color = Color("ffbe70")
	light.light_energy = energy
	light.omni_range = range_m
	light.shadow_enabled = false
	parent.add_child(light)

func _sign(parent: Node3D,p: Vector3,title: String,subtitle: String,width := 5.0) -> void:
	_box(parent,p,Vector3(width,1.6,0.14),"canvas")
	_box(parent,p+Vector3(0,0.85,0),Vector3(width+0.2,0.12,0.3),"roof")
	var label := Label3D.new()
	label.text = title+"\n"+subtitle
	label.font_size = 50
	label.pixel_size = 0.008
	label.outline_size = 3
	label.modulate = Color("ddd6bc")
	label.position = p+Vector3(0,0,0.09)
	label.no_depth_test = false
	parent.add_child(label)

func _make_home() -> void:
	var home := Node3D.new()
	home.name = "HearthHouse"
	home.position = Vector3(-12,ground_height(-12,-12),-12)
	add_child(home)
	_box(home,Vector3(0,-0.08,0),Vector3(10.3,0.24,8.3),"concrete",true)
	_box(home,Vector3(0,0.04,0),Vector3(10,0.10,8),"room_floor")
	_box(home,Vector3(0,1.55,-4),Vector3(10,3.1,0.22),"wood",true)
	# Front entry 2.2 m wide; walls leave real door and window openings.
	for side in [-1.0,1.0]:
		_box(home,Vector3(side*3.05,0.45,4),Vector3(3.9,0.9,0.22),"wood",true)
		_box(home,Vector3(side*3.05,2.76,4),Vector3(3.9,0.68,0.22),"wood",true)
		for x in [side*1.42,side*4.72]:
			_box(home,Vector3(x,1.66,4),Vector3(0.64,1.52,0.22),"wood",true)
		_window(home,Vector3(side*3.05,1.66,4.02),Vector2(2.65,1.52),0.0)
		_box(home,Vector3(side*5,0.45,0),Vector3(0.22,0.9,8),"wood",true)
		_box(home,Vector3(side*5,2.76,0),Vector3(0.22,0.68,8),"wood",true)
		for z in [-2.65,2.65]:
			_box(home,Vector3(side*5,1.66,z),Vector3(0.22,1.52,2.7),"wood",true)
		_window(home,Vector3(side*5.02,1.66,0),Vector2(2.6,1.52),PI*0.5)
	_box(home,Vector3(0,2.76,4),Vector3(2.2,0.68,0.25),"wood",true)
	for x in [-5.0,5.0]:
		for z in [-4.0,4.0]:
			_box(home,Vector3(x,1.58,z),Vector3(0.26,3.15,0.26),"wood_light")
	_gable_roof(home,10.9,9.0,3.13,1.8,"roof")
	# Porch is flush with the ground, avoiding character step-controller assumptions.
	_box(home,Vector3(0,-0.06,5.05),Vector3(10.7,0.2,2),"wood_dark")
	for x in [-4.9,4.9]:
		_box(home,Vector3(x,1.45,5.8),Vector3(0.22,2.9,0.22),"wood_light",true)
		_beam(home,Vector3(x,2.2,5.8),Vector3(x-signf(x)*0.8,2.9,5.8),0.16,"wood_light")
	var porch_roof:=_box(home,Vector3(0,3.02,5.05),Vector3(10.8,0.15,2.9),"roof",false,Vector3(0.10,0,0))
	_register_canopy(porch_roof,home)
	for x in [-4.0,-2.0,0.0,2.0,4.0]:
		_box(home,Vector3(x,2.85,5.0),Vector3(0.14,0.22,2.5),"wood_light")
	_home_lamp(home,"PorchLantern",Vector3(-1.4,2.15,4.5),2.0,9.0,Color("ffd3a5"),false)
	_home_lamp(home,"RoomPendant",Vector3(1.0,2.60,-0.7),1.7,8.0,Color("ffe0bd"),true)
	# Bed, desk, shelves, stove and a real visible firebox.
	_box(home,Vector3(-3.4,0.30,-2.4),Vector3(2.4,0.6,1.4),"wood_dark",true)
	# The original bed body/collision remains; CabinInterior supplies the bedding.
	_table(home,Vector3(2.4,0,-2.5),Vector2(2.8,1.1))
	_box(home,Vector3(2.4,1.04,-2.5),Vector3(0.65,0.07,0.45),"white")
	_box(home,Vector3(3.05,1.18,-2.6),Vector3(0.28,0.32,0.24),"canvas")
	_shelf(home,Vector3(4.1,0,-2.8),2.0,0.9)
	CabinInterior.finish_fixture(_box(home,Vector3(-3.5,0.1,2.0),Vector3(1.7,0.16,1.5),"concrete"),"hearth",_m["rock_surface"])
	CabinInterior.finish_fixture(_box(home,Vector3(-3.5,0.72,2.0),Vector3(0.92,1.1,0.75),"iron",true),"stove")
	_box(home,Vector3(-3.5,0.72,2.39),Vector3(0.63,0.59,0.035),"fire")
	for x in [-3.77,-3.59,-3.41,-3.23]:
		_box(home,Vector3(x,0.72,2.42),Vector3(0.035,0.64,0.035),"black")
	_cylinder(home,Vector3(-3.5,2.9,2.0),0.15,3.4,"iron")
	_cylinder(home,Vector3(-3.5,4.66,2.0),0.23,0.1,"roof")
	_home_lamp(home,"StoveLamp",Vector3(-4.65,2.08,2.45),0.72,4.5,Color("ffd0a0"),false)
	for i in range(6):
		_cylinder(home,Vector3(-4.3+(i%2)*0.28,0.2+(i/2)*0.24,3.15),0.13,0.65,"wood_light",Vector3(PI*0.5,0,0))
	_merge_visuals(home)
	_make_room_shell(home)
	var yard := Node3D.new()
	yard.name = "HomeYard"
	add_child(yard)
	# Workbench interaction point (-4,-4) stays open on its forward side.
	_table(yard,Vector3(-4,0,-6.0),Vector2(2.8,0.95))
	_box(yard,Vector3(-4,1.72,-6.44),Vector3(2.7,1.15,0.12),"wood_dark")
	for i in range(5):
		_box(yard,Vector3(-4.9+i*0.43,1.75,-6.34),Vector3(0.06,0.44,0.10),"steel",false,Vector3(0,0,0.13))
	_box(yard,Vector3(-3.1,1.12,-5.95),Vector3(0.4,0.25,0.33),"steel")
	_cylinder(yard,Vector3(-22,0.6,-8),0.55,1.2,"steel")
	_cylinder(yard,Vector3(-23.4,0.6,-8),0.55,1.2,"canvas")
	# The authored HomeCraft sign replaces only the old sign's visible meshes.
	for x in [-13.1,-8.9]:
		_box(yard,Vector3(x,0.8,7),Vector3(0.14,1.6,0.14),"wood_dark",true).free()
	for z in [-32.0,-26.0,-20.0,-14.0,4.0,10.0]:
		_box(yard,Vector3(-30,0.7,z),Vector3(0.18,1.4,0.18),"wood_light")
		if z < -14:
			for y in [0.5,1.0]:
				_box(yard,Vector3(-30,y,z+3),Vector3(0.12,0.12,6),"wood_dark")
	_merge_visuals(yard)

func _home_lamp(home: Node3D,label: String,p: Vector3,energy: float,range_m: float,color: Color,pendant: bool) -> void:
	var fixture:=Node3D.new()
	fixture.name=label+"Fixture"
	home.add_child(fixture)
	# These replace the three existing light fixtures, never add a fourth light.
	# Small milk-glass globes, hood/rim and a mount give the emitter a real object.
	_cylinder(fixture,p,0.105,0.23,"room_bulb")
	_cylinder(fixture,p+Vector3(0,-0.15,0),0.145,0.045,"iron")
	var hood:=MeshInstance3D.new()
	var shade:=CylinderMesh.new()
	shade.top_radius=0.12
	shade.bottom_radius=0.265 if pendant else 0.19
	shade.height=0.13
	shade.radial_segments=12
	hood.mesh=shade
	hood.material_override=_m.iron
	hood.position=p+Vector3(0,0.18,0)
	fixture.add_child(hood)
	for offset: Vector3 in [Vector3(-0.12,0,0),Vector3(0.12,0,0),Vector3(0,0,-0.12),Vector3(0,0,0.12)]:
		_box(fixture,p+offset,Vector3(0.018,0.32,0.018),"iron")
	if pendant:
		var ceiling_y:=4.78-absf(p.x)*1.62/4.9-0.04
		_cylinder(fixture,Vector3(p.x,(ceiling_y+p.y+0.27)*0.5,p.z),0.014,ceiling_y-p.y-0.27,"iron")
		_cylinder(fixture,Vector3(p.x,ceiling_y,p.z),0.11,0.035,"iron")
	elif label=="StoveLamp":
		_box(fixture,Vector3(-4.845,p.y+0.17,p.z),Vector3(0.045,0.25,0.15),"iron")
		_box(fixture,Vector3(-4.74,p.y+0.24,p.z),Vector3(0.24,0.035,0.035),"iron")
	else:
		_box(fixture,Vector3(p.x,p.y+0.18,4.16),Vector3(0.17,0.25,0.045),"iron")
		_box(fixture,Vector3(p.x,p.y+0.24,4.32),Vector3(0.035,0.035,0.35),"iron")
	_merge_visuals(fixture)
	for mesh:MeshInstance3D in fixture.get_children():
		mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var light:=OmniLight3D.new()
	light.name=label
	light.position=p
	light.light_color=color
	light.light_energy=energy
	light.omni_range=range_m
	light.omni_attenuation=1.12 if pendant else 1.3
	# Native deployment A/B found a repeatable ~0.5 s hitch during vehicle
	# deployment with a shadowed pendant on Compatibility. Keep the cheap
	# unshadowed room lights and the existing directional shadows by default.
	light.shadow_enabled=false
	home.add_child(light)

func _make_room_shell(home: Node3D) -> void:
	var room:=Node3D.new()
	room.name="RoomSurfaces"
	home.add_child(room)
	# Inner linings are 22-40mm inside the existing wall faces. They never enter
	# the 2.2m door or the four existing window rectangles and add no physics.
	_box(room,Vector3(0,0.45,-3.868),Vector3(9.78,0.86,0.035),"room_wainscot")
	_box(room,Vector3(0,2.0,-3.868),Vector3(9.78,2.22,0.035),"room_plaster")
	for side in [-1.0,1.0]:
		_box(room,Vector3(side*4.868,0.45,0),Vector3(0.035,0.86,7.78),"room_wainscot")
		_box(room,Vector3(side*4.868,2.765,0),Vector3(0.035,0.69,7.78),"room_plaster")
		for z in [-2.595,2.595]:
			_box(room,Vector3(side*4.868,1.66,z),Vector3(0.035,1.52,2.59),"room_plaster")
		_box(room,Vector3(side*2.995,0.45,3.868),Vector3(3.79,0.86,0.035),"room_wainscot")
		_box(room,Vector3(side*1.42,1.66,3.868),Vector3(0.62,1.52,0.035),"room_plaster")
		_box(room,Vector3(side*4.64,1.66,3.868),Vector3(0.50,1.52,0.035),"room_plaster")
		# Base, chair and cornice rails provide contact layers, without dark decals.
		for rail: Vector2 in [Vector2(0.15,0.13),Vector2(0.915,0.065),Vector2(3.075,0.10)]:
			_box(room,Vector3(side*4.815,rail.x,0),Vector3(0.07,rail.y,7.78),"room_trim")
			if rail.x<2.0:_box(room,Vector3(side*2.995,rail.x,3.81),Vector3(3.79,rail.y,0.07),"room_trim")
		for z in [-3.80,3.80]:
			_box(room,Vector3(side*4.80,1.55,z),Vector3(0.12,2.96,0.12),"room_trim")
		# Front and side windows get full trim/sills on the room side.
		_room_window_trim(room,Vector3(side*3.05,1.66,3.815),Vector2(2.65,1.52),0.0)
		_room_window_trim(room,Vector3(side*4.815,1.66,0),Vector2(2.60,1.52),PI*0.5)
		_box(room,Vector3(side*1.155,1.21,3.81),Vector3(0.08,2.42,0.075),"room_trim")
	_box(room,Vector3(0,2.765,3.868),Vector3(9.78,0.69,0.035),"room_plaster")
	_box(room,Vector3(0,2.475,3.81),Vector3(2.39,0.08,0.075),"room_trim")
	for rail: Vector2 in [Vector2(0.15,0.13),Vector2(0.915,0.065),Vector2(3.075,0.10)]:
		_box(room,Vector3(0,rail.x,-3.81),Vector3(9.78,rail.y,0.07),"room_trim")
	_box(room,Vector3(0,3.075,3.81),Vector3(9.78,0.10,0.07),"room_trim")
	# Keep the pitched room volume. The pale lining follows the actual roof,
	# while three small rafters and a ridge give scale to the former black void.
	var slope:=atan2(1.62,4.9)
	var roof_length:=sqrt(4.9*4.9+1.62*1.62)
	for side in [-1.0,1.0]:
		_box(room,Vector3(side*2.45,3.97,0),Vector3(roof_length,0.035,7.78),"room_ceiling",false,Vector3(0,0,-side*slope))
		for z in [-3.6,0.0,3.6]:
			_beam(room,Vector3(0,4.66,z),Vector3(side*4.84,3.055,z),0.14,"room_trim")
	_box(room,Vector3(0,4.66,0),Vector3(0.17,0.18,7.78),"room_trim")
	for side in [-1.0,1.0]:
		var st:=SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var points: Array[Vector3]=[Vector3(-4.88,3.10,side*3.868),Vector3(0,4.73,side*3.868),Vector3(4.88,3.10,side*3.868)]
		# Godot uses clockwise front faces; both gable normals must face the room.
		if side>0.0:points.reverse()
		for p: Vector3 in points:st.add_vertex(p)
		st.generate_normals()
		# The room batch already contains indexed BoxMeshes. Give this triangle
		# its own indices so append_from cannot leave it as unreferenced vertices.
		st.index()
		var gable:=MeshInstance3D.new()
		gable.mesh=st.commit()
		gable.material_override=_m.room_plaster
		room.add_child(gable)
	_merge_visuals(room)
	for node in room.get_children():
		if node is MeshInstance3D:
			node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.visibility_range_end=65.0
			node.visibility_range_end_margin=5.0
	for node in home.get_children():
		if node is MeshInstance3D and node.material_override==_m.room_bulb:
			node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _room_window_trim(room: Node3D,p: Vector3,size: Vector2,angle: float) -> void:
	var rotation_value:=Vector3(0,angle,0)
	for side in [-1.0,1.0]:
		_box(room,p+Vector3(side*(size.x*0.5+0.04),0,0).rotated(Vector3.UP,angle),Vector3(0.08,size.y+0.16,0.075),"room_trim",false,rotation_value)
	_box(room,p+Vector3(0,size.y*0.5+0.04,0),Vector3(size.x+0.24,0.08,0.075),"room_trim",false,rotation_value)
	_box(room,p+Vector3(0,-size.y*0.5-0.03,0),Vector3(size.x+0.26,0.09,0.24),"room_trim",false,rotation_value)

func _window(parent: Node3D,p: Vector3,size: Vector2,angle: float) -> void:
	var rot := Vector3(0,angle,0)
	_box(parent,p,Vector3(size.x,size.y,0.025),"glass",false,rot)
	for offset: Vector3 in [Vector3(-size.x/2,0,0),Vector3(size.x/2,0,0),Vector3.ZERO]:
		_box(parent,p+offset.rotated(Vector3.UP,angle),Vector3(0.09,size.y+0.15,0.11),"wood_light",false,rot)
	for y in [-size.y/2,size.y/2,0.0]:
		_box(parent,p+Vector3(0,y,0),Vector3(size.x+0.17,0.09,0.11),"wood_light",false,rot)

func _gable_roof(parent: Node3D,width: float,depth: float,eave: float,rise: float,material: String) -> void:
	shelter_roofs.append({"transform":parent.global_transform,"width":width,"depth":depth,"eave":eave,"rise":rise})
	var half := width*0.5
	var slope := atan2(rise,half)
	var length := sqrt(half*half+rise*rise)
	for side in [-1.0,1.0]:
		_box(parent,Vector3(side*half*0.5,eave+rise*0.5,0),Vector3(length,0.18,depth),material,false,Vector3(0,0,-side*slope))
		for z in [-depth*0.5,0.0,depth*0.5]:
			_beam(parent,Vector3(0,eave+rise-0.1,z),Vector3(side*half,eave-0.1,z),0.17,"wood_light")
		for z in range(int(-depth*0.5),int(depth*0.5)+1):
			_beam(parent,Vector3(0,eave+rise+0.12,z),Vector3(side*half,eave+0.12,z),0.035,"steel")
	_box(parent,Vector3(0,eave+rise+0.10,0),Vector3(0.22,0.13,depth+0.1),material)

func _table(parent: Node3D,p: Vector3,size: Vector2) -> void:
	_box(parent,p+Vector3(0,0.94,0),Vector3(size.x,0.16,size.y),"wood_light",true)
	for x in [-size.x*0.42,size.x*0.42]:
		for z in [-size.y*0.36,size.y*0.36]:
			_box(parent,p+Vector3(x,0.45,z),Vector3(0.10,0.9,0.10),"iron")

func _shelf(parent: Node3D,p: Vector3,width: float,depth: float) -> void:
	for x in [-width*0.5,width*0.5]:
		for z in [-depth*0.5,depth*0.5]:
			_box(parent,p+Vector3(x,1.3,z),Vector3(0.1,2.6,0.1),"steel")
	for y in [0.2,1.0,1.8,2.6]:
		_box(parent,p+Vector3(0,y,0),Vector3(width+0.12,0.08,depth+0.12),"wood_dark")
	for i in range(5):
		_box(parent,p+Vector3(-width*0.3+(i%3)*width*0.3,0.48+(i/3)*1.6,0),Vector3(width*0.22,0.48,depth*0.8),"canvas")

func _site_root(key: String,title: String) -> Node3D:
	var root := Node3D.new()
	root.name = title
	root.position = locations[key]
	add_child(root)
	_box(root,Vector3(0,-0.13,0),Vector3(40,0.22,40),"soil")
	return root

func _shed(root: Node3D,width: float,depth: float,height: float,material: String) -> void:
	var floor_visual := _box(root,Vector3(0,-0.04,-4),Vector3(width,0.12,depth),"concrete_floor",true)
	floor_visual.name="InteriorConcreteFloor"
	floor_visual.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_box(root,Vector3(0,height/2,-depth/2-4),Vector3(width,height,0.22),material,true)
	for side in [-1.0,1.0]:
		_box(root,Vector3(side*width/2,height/2,-4),Vector3(0.22,height,depth),material,true)
		_box(root,Vector3(side*(width/2-2),height/2,depth/2-4),Vector3(4,height,0.22),material,true)
		for z in range(int(-depth/2-4),int(depth/2-3),4):
			_box(root,Vector3(side*(width/2-0.16),height/2,z),Vector3(0.3,height,0.3),"steel")
	_box(root,Vector3(0,height-0.4,depth/2-4),Vector3(width-8,0.8,0.28),material,true)
	# Separate roof parent to keep its origin aligned over the hall.
	var roof := Node3D.new()
	roof.position.z = -4
	root.add_child(roof)
	_gable_roof(roof,width+1,depth+1,height,2.0,"roof")
	_merge_visuals(roof)

func _make_warehouse() -> void:
	var root := _site_root("A","NorthDepot")
	_shed(root,24,20,6.5,"red")
	_sign(root,Vector3(0,5.5,6.2),"北岭物资仓库","NORTH DEPOT  /  A",8)
	for x in [-8.0,8.0]:
		for z in [-9.0,-3.0]:
			_shelf(root,Vector3(x,0,z),4.8,1.5)
	for z in [-10.0,-5.0,0.0]:
		_box(root,Vector3(-16,1.2,z),Vector3(2.5,2.4,3.4),"wood_dark",true)
		for k in range(4):
			_box(root,Vector3(-16,0.3+k*0.55,z+1.74),Vector3(2.6,0.12,0.1),"wood_light")
	for x in [-9.0,9.0]:
		_lamp(root,Vector3(x,4.1,6.4),0.9,7)
	_box(root,Vector3(16,0.35,-8),Vector3(4.5,0.7,10),"concrete",true)
	for i in range(6):
		_cylinder(root,Vector3(15+(i%2)*1.3,1.25,-11+(i/2)*2),0.52,1.3,"rust")
	_add_imported(root,"depot_props",Vector3(9,0,0))
	_merge_visuals(root)

func _make_repair_station() -> void:
	var root := _site_root("B","HillsideRepair")
	_shed(root,22,17,5.5,"concrete")
	_sign(root,Vector3(0,4.7,4.7),"山坡维修站","HILLSIDE SERVICE  /  B",9)
	for x in [-8.0,8.0]:
		_box(root,Vector3(x,2.0,-4),Vector3(0.45,4,0.55),"yellow",true)
		_box(root,Vector3(x-signf(x)*1.2,0.3,-4),Vector3(2.4,0.28,0.36),"yellow")
		_table(root,Vector3(x,0,-10),Vector2(3.2,1.1))
	_box(root,Vector3(0,4.3,-4),Vector3(17,0.45,0.55),"yellow")
	_box(root,Vector3(2,3.85,-4),Vector3(0.9,0.5,0.8),"iron")
	_cylinder(root,Vector3(2,2.7,-4),0.035,2.0,"iron")
	_box(root,Vector3(2,1.66,-4),Vector3(0.5,0.1,0.3),"steel")
	_shelf(root,Vector3(-7,0,-7),4,1.1)
	for i in range(4):
		_cylinder(root,Vector3(-14,0.4+i*0.4,-5),0.75,0.33,"black")
	_box(root,Vector3(15,0.07,1),Vector3(7,0.12,14),"concrete")
	for z in [-6.0,8.0]:
		_box(root,Vector3(15,0.13,z),Vector3(7,0.035,0.18),"yellow")
	_lamp(root,Vector3(-6,4.0,5.0),1.3,9)
	_add_imported(root,"repair_props",Vector3(8,0,-8))
	_merge_visuals(root)

func _make_industrial_yard() -> void:
	var root := _site_root("C","OldIndustrialYard")
	_box(root,Vector3(0,-0.08,-4),Vector3(57,0.14,53),"concrete")
	_shed(root,28,24,8.0,"rust")
	_sign(root,Vector3(0,6.6,8.2),"旧工业联合工场","RIDGE WORKS  /  C",10)
	for x in [-20.0,20.0]:
		_box(root,Vector3(x,5.5,0),Vector3(0.75,11,0.75),"yellow",true)
		_box(root,Vector3(x,0.32,0),Vector3(2,0.64,6),"iron")
		_beam(root,Vector3(x,3,-2.4),Vector3(x,7,0),0.24,"steel")
	_box(root,Vector3(0,10.5,0),Vector3(41,0.75,0.8),"yellow")
	for x in range(-18,19,4):
		_beam(root,Vector3(x,10.1,0),Vector3(x+2,11.1,0),0.12,"iron")
	_box(root,Vector3(-7,9.6,0),Vector3(2,1,1.3),"iron")
	_cylinder(root,Vector3(-7,7.0,0),0.055,4.5,"steel")
	_cylinder(root,Vector3(22,5,-14),3.2,10,"steel")
	var tank_body:=StaticBody3D.new()
	tank_body.name="StorageTankCollider"
	tank_body.position=Vector3(22,5,-14)
	var tank_collision:=CollisionShape3D.new()
	tank_collision.name="TankCylinder"
	var tank_shape:=CylinderShape3D.new()
	tank_shape.radius=3.2
	tank_shape.height=10.0
	tank_collision.shape=tank_shape
	tank_body.add_child(tank_collision)
	root.add_child(tank_body)
	_cylinder(root,Vector3(22,10.1,-14),3.4,0.22,"rust")
	for y in [2.0,6.0,9.0]:
		_cylinder(root,Vector3(22,y,-14),3.28,0.18,"iron")
	for z in [-19.0,-16.0,-13.0]:
		_cylinder(root,Vector3(-20,0.8,z),0.8,11,"rust",Vector3(0,0,PI*0.5))
	for x in [-10.0,10.0]:
		_box(root,Vector3(x,1.2,-12),Vector3(3,2.4,3),"steel",true)
		_box(root,Vector3(x,2.6,-12),Vector3(1.2,0.4,1.1),"iron")
	_lamp(root,Vector3(-10,6.2,8.3),1.0,10)
	_add_imported(root,"industrial_props",Vector3(-9,0,-5))
	_merge_visuals(root)

func _make_recovery() -> void:
	var root := Node3D.new()
	root.name = "FootpathSalvage"
	root.position = locations["recovery"]
	add_child(root)
	for x in [-5.0,5.0]:
		_box(root,Vector3(x,1.7,-4),Vector3(0.18,3.4,0.18),"wood_dark",true)
	var awning:=_box(root,Vector3(0,3.4,-4),Vector3(10.5,0.2,3.5),"roof",false,Vector3(0.08,0,0))
	_register_canopy(awning,root)
	for i in range(5):
		_cylinder(root,Vector3(-3+i*0.5,0.3,-3.5),0.23,2.3,"wood_light",Vector3(PI*0.5,0,0))
	_sign(root,Vector3(0,2.3,-4),"近郊回收点","FOOTPATH SALVAGE",5)
	_merge_visuals(root)

func _add_imported(parent: Node3D,asset: String,p: Vector3) -> void:
	var path := "res://assets/environment/"+asset+".glb"
	if ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		if scene:
			var instance := scene.instantiate() as Node3D
			instance.position = p
			parent.add_child(instance)

func _make_forest() -> void:
	var pines: Array[ArrayMesh] = [_tree_mesh(false,0),_tree_mesh(false,1),_tree_mesh(false,2)]
	_pine_lod_meshes=[]
	for variant in range(3):
		_pine_lod_meshes.append([pines[variant],_tree_mesh(false,variant,1),_tree_mesh(false,variant,2)])
	var birch := _tree_mesh(true)
	var rock := _rock_mesh()
	var grass := _grass_mesh()
	var cells: Dictionary = {}
	for i in range(3300):
		var x := _rng.randf_range(-1190,1190)
		var z := _rng.randf_range(-2070,280)
		if _blocked_nature(x,z,14.0):
			continue
		var cell := Vector2i(floori((x+1200)/300),floori((z+2100)/300))
		var kind := "pine" if _rng.randf() < 0.78 else "birch"
		var key := "%s_%s_%s"%[cell.x,cell.y,kind]
		if not cells.has(key):
			var variation := posmod(cell.x+cell.y*2,3)
			cells[key] = {"mesh":pines[variation] if kind == "pine" else birch,"transforms":[]}
		var scale_factor := _rng.randf_range(0.75,1.65)
		var basis := Basis(Vector3.UP,_rng.randf()*TAU).scaled(Vector3(scale_factor,scale_factor*_rng.randf_range(0.9,1.2),scale_factor))
		cells[key].transforms.append(Transform3D(basis,Vector3(x,ground_height(x,z)-0.1,z)))
	for i in range(850):
		var x := _rng.randf_range(-1160,1160)
		var z := _rng.randf_range(-2030,260)
		if _blocked_nature(x,z,10.0):
			continue
		var cell := Vector2i(floori((x+1200)/400),floori((z+2100)/400))
		var key := "rock_%s_%s"%[cell.x,cell.y]
		if not cells.has(key):
			cells[key] = {"mesh":rock,"transforms":[]}
		var scale_factor := _rng.randf_range(0.8,3.5)
		var basis := Basis(Vector3.UP,_rng.randf()*TAU).scaled(Vector3(scale_factor,scale_factor*_rng.randf_range(0.55,0.9),scale_factor))
		cells[key].transforms.append(Transform3D(basis,Vector3(x,ground_height(x,z)-0.25,z)))
	# Higher near-home density makes the initial scene a forest, not an empty field.
	for i in range(300):
		var angle := _rng.randf()*TAU
		var radius := _rng.randf_range(44,185)
		var x := cos(angle)*radius-14.0
		var z := sin(angle)*radius-24.0
		if _blocked_nature(x,z,11.0):
			continue
		var variant := i%3
		var key := "home_pines_%s"%variant
		if not cells.has(key):
			cells[key] = {"mesh":pines[variant],"transforms":[]}
		var scale_factor := _rng.randf_range(0.9,1.7)
		cells[key].transforms.append(Transform3D(Basis(Vector3.UP,angle).scaled(Vector3.ONE*scale_factor),Vector3(x,ground_height(x,z),z)))
	for i in range(2100):
		var x := _rng.randf_range(-260,260)
		var z := _rng.randf_range(-300,170)
		if _blocked_nature(x,z,6.8):
			continue
		if not cells.has("home_grass"):
			cells["home_grass"] = {"mesh":grass,"transforms":[]}
		var scale_factor := _rng.randf_range(0.6,1.5)
		cells["home_grass"].transforms.append(Transform3D(Basis(Vector3.UP,_rng.randf()*TAU).scaled(Vector3.ONE*scale_factor),Vector3(x,ground_height(x,z),z)))
	var pine_groups: Dictionary={}
	for key: String in cells:
		var data: Dictionary = cells[key]
		if key.contains("pine"):
			# Rebucket rendering only. Original RNG consumption and the collision
			# transform array below are deliberately unchanged.
			for placement: Transform3D in data.transforms:
				var cell := Vector2i(floori(placement.origin.x/160.0),floori(placement.origin.z/160.0))
				var variant := posmod(cell.x*7+cell.y*11,3)
				if key.begins_with("home_pines"):variant=int(key.get_slice("_",2))
				var group_key := "%s_%s_%s"%[cell.x,cell.y,variant]
				if not pine_groups.has(group_key):pine_groups[group_key]={"variant":variant,"transforms":[]}
				pine_groups[group_key].transforms.append(placement)
		else:
			var multi := MultiMesh.new()
			multi.transform_format = MultiMesh.TRANSFORM_3D
			multi.mesh = data.mesh
			multi.instance_count = data.transforms.size()
			for i in range(data.transforms.size()):multi.set_instance_transform(i,data.transforms[i])
			var node := MultiMeshInstance3D.new()
			node.name = key
			node.multimesh = multi
			node.visibility_range_end = 780 if not key.contains("grass") else 105
			node.visibility_range_end_margin = 25
			if key.contains("grass"):node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(node)
		if not key.contains("grass"):
			var collision_body := StaticBody3D.new()
			collision_body.name = key+"_solid"
			for transform: Transform3D in data.transforms:
				var scales := transform.basis.get_scale()
				var collision := CollisionShape3D.new()
				if key.contains("rock"):
					var shape := BoxShape3D.new()
					shape.size = Vector3(1.5*scales.x,1.05*scales.y,1.5*scales.z)
					collision.shape = shape
					collision.position = transform.origin+Vector3(0,0.55*scales.y,0)
					collision.basis = transform.basis.orthonormalized()
				else:
					var shape := CylinderShape3D.new()
					shape.radius = 0.20*scales.x
					shape.height = 3.0*scales.y
					collision.shape = shape
					collision.position = transform.origin+Vector3(0,1.5*scales.y,0)
				collision_body.add_child(collision)
			add_child(collision_body)
	for key: String in pine_groups:
		_add_pine_lods(key,pine_groups[key].transforms,pine_groups[key].variant)

func _add_pine_lods(key: String,placements: Array,variant: int) -> void:
	# Separate range representations use the same bounds, local origin and exact
	# instance transforms. Zero transition margins avoid overlapping alpha crowns.
	var bounds := AABB(placements[0].origin,Vector3.ZERO)
	for placement: Transform3D in placements:bounds=bounds.expand(placement.origin)
	var center := bounds.get_center()
	var local_bounds := AABB(bounds.position-center-Vector3(6,0,6),bounds.size+Vector3(12,28,12))
	var tiers := [Vector2(0,40),Vector2(40,140),Vector2(140,800)]
	for lod in range(3):
		var multi := MultiMesh.new()
		multi.transform_format=MultiMesh.TRANSFORM_3D
		multi.mesh=_pine_lod_meshes[variant][lod]
		multi.instance_count=placements.size()
		multi.custom_aabb=local_bounds
		for i in range(placements.size()):
			var transform: Transform3D=placements[i]
			transform.origin-=center
			multi.set_instance_transform(i,transform)
		var node := MultiMeshInstance3D.new()
		node.name="PineLOD_%s_%s"%[lod,key]
		node.position=center
		node.multimesh=multi
		node.visibility_range_begin=tiers[lod].x
		node.visibility_range_end=tiers[lod].y
		node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_ON if lod==0 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
	vegetation_inventory.append({"kind":"pine","variant":variant,"center":center,"bounds":bounds,"transforms":placements.duplicate(),"lod_ranges":tiers})

func _blocked_nature(x: float,z: float,road_margin: float) -> bool:
	if _road_sample(x,z).x < road_margin:
		return true
	if x > -37 and x < 63 and z > -40 and z < 40:
		return true
	for key: String in locations:
		var p: Vector3 = locations[key]
		var clearance := 46.0
		if key == "base":
			clearance = 43.0
		elif key == "recovery":
			clearance = 13.0
		elif key == "C":
			clearance = 62.0
		elif key == "winch":
			clearance = 8.0
		if Vector2(x-p.x,z-p.z).length() < clearance:
			return true
	return false

func _tree_mesh(bare: bool,variant: int = 0,lod: int=0) -> ArrayMesh:
	if not bare:return WoodlandArt.pine(_m["pine_bark"],variant,_m["pine_needles"],lod)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if bare:
		_colored_cylinder(st,Vector3(0,0,0),Vector3(0.15,9.5,0),0.20,0.055,Color("a6aaa1"),7)
		for i in range(11):
			var a := i*2.399
			var y := 3.0+i*0.49
			var tip := Vector3(cos(a)*(2.6-i*0.1),y+2.2,sin(a)*(2.6-i*0.1))
			_colored_cylinder(st,Vector3(0,y,0),tip,0.075,0.018,Color("919b95"),5)
			_colored_cylinder(st,tip.lerp(Vector3(0,y,0),0.3),tip+Vector3(0.4,1.1,-0.3),0.035,0.008,Color("8c9690"),4)
	st.generate_normals()
	st.set_material(_m["nature"])
	return st.commit()

func _make_yard_details() -> void:
	var detail_rng := RandomNumberGenerator.new()
	detail_rng.seed = 49825
	var details := Node3D.new()
	details.name = "HomeLivedInDetails"
	add_child(details)
	# The woodpile is beside the house, outside both the doorway and build pad.
	for i in range(11):
		var p := Vector3(-22.0+(i%4)*0.34,0.19+floorf(float(i)/4.0)*0.31,-2.4)
		var length := 2.2+detail_rng.randf_range(-0.18,0.20)
		_cylinder(details,p,0.18,length,"wood_dark",Vector3(PI*0.5,0,0))
		_cylinder(details,p+Vector3(0,0,length*0.5+0.005),0.153,0.014,"wood_light",Vector3(PI*0.5,0,0))
	var stack_collision := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.4,0.9,2.5)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	stack_collision.position = Vector3(-21.5,0.45,-2.4)
	stack_collision.add_child(collider)
	details.add_child(stack_collision)
	# A hand-built chopping block, a few split billets and stacked planks.
	_cylinder(details,Vector3(-24,0.34,-2.1),0.37,0.68,"wood_dark")
	_cylinder(details,Vector3(-24,0.687,-2.1),0.34,0.025,"wood_light")
	_box(details,Vector3(-24,1.0,-2.1),Vector3(0.065,0.62,0.06),"wood_light",false,Vector3(0,0,-0.18))
	_box(details,Vector3(-24.07,1.24,-2.1),Vector3(0.29,0.15,0.07),"steel")
	for i in range(7):
		_box(details,Vector3(-19.8,0.09+i*0.085,-20.2),Vector3(3.2,0.075,0.22),"wood_light",false,Vector3(0,i*0.018,0))
	for i in range(5):
		_box(details,Vector3(-25.4+i*0.17,0.11,-1.3+i*0.22),Vector3(0.18,0.16,0.66),"wood_light",false,Vector3(0,i*0.43,0))
	_merge_visuals(details)
	var grass_transforms: Array[Transform3D] = []
	for i in range(950):
		var x := detail_rng.randf_range(-36,8)
		var z := detail_rng.randf_range(-36,25)
		if _road_sample(x,z).x < 5.6:
			continue
		if x > -19 and x < -5 and z > -18 and z < -4:
			continue
		if x > -7 and x < 0 and z > -9 and z < -1:
			continue
		if x > -14 and x < -10 and z > -6 and z < 9:
			continue
		if _detail_noise.get_noise_2d(x*3.0,z*3.0) < -0.09:
			continue
		var size := detail_rng.randf_range(0.35,0.88)
		grass_transforms.append(Transform3D(Basis(Vector3.UP,detail_rng.randf()*TAU).scaled(Vector3.ONE*size),Vector3(x,ground_height(x,z),z)))
	var grass := MultiMesh.new()
	grass.transform_format = MultiMesh.TRANSFORM_3D
	grass.mesh = _grass_mesh()
	grass.instance_count = grass_transforms.size()
	for i in range(grass_transforms.size()):
		grass.set_instance_transform(i,grass_transforms[i])
	var grass_node := MultiMeshInstance3D.new()
	grass_node.name = "YardDryGrass"
	grass_node.multimesh = grass
	grass_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grass_node.visibility_range_end = 140
	add_child(grass_node)
	var stones := MultiMesh.new()
	stones.transform_format = MultiMesh.TRANSFORM_3D
	stones.mesh = _rock_mesh()
	var positions := [Vector3(-26,0,-21),Vector3(-29,0,-18),Vector3(-31,0,-25),Vector3(-32,0,9),Vector3(-28,0,12),Vector3(-22,0,9),Vector3(-6,0,-24),Vector3(-3,0,-26),Vector3(-23,0,-25)]
	stones.instance_count = positions.size()
	for i in range(positions.size()):
		var p: Vector3 = positions[i]
		p.y = ground_height(p.x,p.z)-0.13
		var scale_factor := detail_rng.randf_range(0.35,0.70)
		var basis := Basis(Vector3.UP,detail_rng.randf()*TAU).scaled(Vector3(scale_factor,scale_factor*0.65,scale_factor*1.3))
		stones.set_instance_transform(i,Transform3D(basis,p))
	var stones_node := MultiMeshInstance3D.new()
	stones_node.name = "YardStones"
	stones_node.multimesh = stones
	stones_node.visibility_range_end = 210
	add_child(stones_node)

func _art_clearance(x: float,z: float,margin: float) -> bool:
	# Visual dressing obeys all existing functional clearances; never adds physics.
	if _road_sample(x,z).x<margin:return false
	if x>2.0 and x<48.0 and z>-28.0 and z<28.0:return false
	if x>-19.8 and x<-4.4 and z>-18.6 and z<-3.0:return false
	if x>-14.1 and x<-9.9 and z>-6.0 and z<8.0:return false
	if x>-7.5 and x<0.8 and z>-10.0 and z<1.0:return false
	if Vector2(x+65,z-25).length()<14.0:return false
	return true

func _make_woodland_floor() -> void:
	# Independent RNG is essential: old tree/rock physics placement remains identical.
	var rng := RandomNumberGenerator.new()
	rng.seed=414701
	var meshes := {"grass":WoodlandArt.groundcover(_m["meadow_grass"],0),"herb":WoodlandArt.groundcover(_m["meadow_dry"],1),"scrub":WoodlandArt.scrub(_m["pine_needles"])}
	var groups: Dictionary={}
	var patches := [Vector2(-23,-6),Vector2(-22,4),Vector2(-18,13),Vector2(-8,9),Vector2(-8,17),Vector2(-28,16),Vector2(-31,-12),Vector2(-26,-24),Vector2(-6,-23),Vector2(-32,4)]
	for i in range(17000):
		var x := rng.randf_range(-170.0,145.0)
		var z := rng.randf_range(-185.0,105.0)
		var planted_patch := i>=14000
		if planted_patch:
			var anchor: Vector2=patches[i%patches.size()]
			var angle := rng.randf()*TAU
			var radius := sqrt(rng.randf())*4.0
			x=anchor.x+cos(angle)*radius
			z=anchor.y+sin(angle)*radius
		if not _art_clearance(x,z,5.3):continue
		var cluster := _detail_noise.get_noise_2d(x*0.74+175.0,z*0.74-83.0)
		if not planted_patch and (cluster<-0.16 or rng.randf()>0.67+cluster):continue
		var kind := "herb" if rng.randf()<0.28 else "grass"
		# Short woody clusters break up the repeated single grass species. Existing
		# draw groups are reused; the whole construction and road apron stays clear.
		if i%17==0 and (planted_patch or cluster>0.06) and _art_clearance(x,z,6.0):kind="scrub"
		var cell := Vector2i(floori(x/96.0),floori(z/96.0))
		var key := "%s_%s_%s"%[kind,cell.x,cell.y]
		var origin := Vector3(cell.x*96.0+48.0,0,cell.y*96.0+48.0)
		if not groups.has(key):groups[key]={"kind":kind,"origin":origin,"transforms":[]}
		var scale_factor := rng.randf_range(0.60,1.22)
		if kind=="scrub":scale_factor=rng.randf_range(0.65,1.15)
		var transform := Transform3D(Basis(Vector3.UP,rng.randf()*TAU).scaled(Vector3.ONE*scale_factor),Vector3(x,ground_height(x,z)-0.015,z)-origin)
		groups[key].transforms.append(transform)
	for key: String in groups:
		var data: Dictionary=groups[key]
		var multi := MultiMesh.new()
		multi.transform_format=MultiMesh.TRANSFORM_3D
		multi.mesh=meshes[data.kind]
		multi.instance_count=data.transforms.size()
		for i in range(data.transforms.size()):multi.set_instance_transform(i,data.transforms[i])
		var node := MultiMeshInstance3D.new()
		node.name="WoodlandFloor_"+key
		node.position=data.origin
		node.multimesh=multi
		node.visibility_range_end=145.0 if data.kind=="scrub" else 100.0
		node.visibility_range_end_margin=14.0
		node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
		vegetation_inventory.append({"kind":data.kind,"center":data.origin,"transforms":data.transforms.duplicate(),"local_transforms":true})

func _make_home_finish() -> void:
	var home := Node3D.new()
	home.name="CabinSurfaceDetails"
	home.position=Vector3(-12,ground_height(-12,-12),-12)
	add_child(home)
	# Gables, lapped siding, fascia and sills provide real depth under raking sunlight.
	for front in [-1.0,1.0]:
		for i in range(8):
			var y := 3.22+i*0.205
			var width := maxf(0.35,10.0*(1.0-(y-3.13)/1.8))
			_box(home,Vector3(0,y,front*4.04),Vector3(width,0.195,0.13),"wood")
	for i in range(4):
		var y := 0.12+i*0.22
		for side in [-1.0,1.0]:
			_box(home,Vector3(side*3.05,y,4.13),Vector3(3.9,0.19,0.055),"wood")
			_box(home,Vector3(side*5.13,y,0),Vector3(0.055,0.19,8.0),"wood")
	for i in range(13):
		_box(home,Vector3(0,0.15+i*0.22,-4.13),Vector3(10.0,0.19,0.055),"wood")
	for side in [-1.0,1.0]:
		_box(home,Vector3(side*3.05,0.88,4.20),Vector3(2.95,0.12,0.32),"wood_light")
		_box(home,Vector3(side*3.05,2.49,4.15),Vector3(3.0,0.13,0.16),"wood_light")
		_box(home,Vector3(side*5.21,0.87,0),Vector3(0.36,0.12,2.9),"wood_light")
		_beam(home,Vector3(0,4.97,4.60),Vector3(side*5.45,3.18,4.60),0.16,"wood_dark")
		_box(home,Vector3(side*5.44,3.1,0),Vector3(0.13,0.19,9.05),"wood_dark")
	_box(home,Vector3(0,3.69,4.15),Vector3(0.94,0.53,0.06),"black")
	for i in range(5):_box(home,Vector3(0,3.48+i*0.105,4.21),Vector3(0.94,0.055,0.11),"wood_light",false,Vector3(-0.20,0,0))
	# A narrow porch seat, boots and a kettle stay against the facade, off the entry.
	_box(home,Vector3(-3.55,0.51,4.32),Vector3(1.85,0.12,0.48),"wood_dark")
	for x in [-4.25,-2.85]:_box(home,Vector3(x,0.23,4.32),Vector3(0.14,0.46,0.32),"wood_dark")
	for x in [2.9,3.17]:
		_box(home,Vector3(x,0.11,4.35),Vector3(0.18,0.20,0.31),"black")
		_cylinder(home,Vector3(x,0.27,4.29),0.09,0.24,"canvas")
	_cylinder(home,Vector3(-3.85,0.70,4.29),0.13,0.25,"steel")
	_box(home,Vector3(-3.85,0.85,4.29),Vector3(0.30,0.035,0.035),"iron")
	_merge_visuals(home)
	var stones := MultiMesh.new()
	stones.transform_format=MultiMesh.TRANSFORM_3D
	stones.mesh=_rock_mesh()
	var transforms: Array[Transform3D]=[]
	var rng := RandomNumberGenerator.new()
	rng.seed=22984
	for side in [-1.0,1.0]:
		for i in range(17):
			var p := home.position+Vector3(side*5.16,-0.12,-3.9+i*0.47)
			transforms.append(Transform3D(Basis(Vector3.UP,rng.randf()*TAU).scaled(Vector3(0.25,0.22,0.30)),p))
	for i in range(21):
		var p := home.position+Vector3(-4.8+i*0.47,-0.12,-4.18)
		transforms.append(Transform3D(Basis(Vector3.UP,rng.randf()*TAU).scaled(Vector3(0.28,0.22,0.26)),p))
	stones.instance_count=transforms.size()
	for i in range(transforms.size()):stones.set_instance_transform(i,transforms[i])
	var node := MultiMeshInstance3D.new()
	node.name="CabinStoneFooting"
	node.multimesh=stones
	node.visibility_range_end=160
	add_child(node)

func _colored_cylinder(st: SurfaceTool,a: Vector3,b: Vector3,r1: float,r2: float,color: Color,segments: int) -> void:
	var direction := (b-a).normalized()
	var side := direction.cross(Vector3.FORWARD).normalized()
	if side.length_squared() < 0.1:
		side = direction.cross(Vector3.RIGHT).normalized()
	var forward := direction.cross(side).normalized()
	for i in range(segments):
		var angle := float(i)/segments*TAU
		var next := float(i+1)/segments*TAU
		var u := side*cos(angle)+forward*sin(angle)
		var v := side*cos(next)+forward*sin(next)
		var ca := a+u*r1
		var cb := a+v*r1
		var cc := b+u*r2
		var cd := b+v*r2
		st.set_color(color.lightened((i%3)*0.025))
		for p: Vector3 in [ca,cc,cb,cb,cc,cd]:
			st.add_vertex(p)
		st.set_color(color.darkened(0.12))
		for p: Vector3 in [a,ca,cb]:
			st.add_vertex(p)

func _rock_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array = []
	for j in range(3):
		var ring: Array[Vector3] = []
		for i in range(9):
			var angle := float(i)/9*TAU
			var r: float = [0.88,1.0,0.55][j]*(1.0+sin(i*7.3+j)*0.18)
			ring.append(Vector3(cos(angle)*r,j*0.55,sin(angle)*r))
		rings.append(ring)
	for j in range(2):
		for i in range(9):
			var k := (i+1)%9
			st.set_color(Color("697675").lightened((i%3)*0.035+j*0.035))
			for p: Vector3 in [rings[j][i],rings[j][k],rings[j+1][i],rings[j][k],rings[j+1][k],rings[j+1][i]]:
				st.add_vertex(p)
	for i in range(9):
		st.set_color(Color("aab8b5") if i%3 != 0 else Color("7f8c89"))
		for p: Vector3 in [rings[2][i],rings[2][(i+1)%9],Vector3(0.1,1.25,0.1)]:
			st.add_vertex(p)
	st.generate_normals()
	st.set_material(_m["rock_surface"])
	return st.commit()

func _grass_mesh() -> ArrayMesh:
	return WoodlandArt.groundcover(_m["meadow_grass"])

func _make_distant_ridges() -> void:
	# Silhouette-only hills lie outside the playable terrain and never replace its collision.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center := Vector3(0,0,-900)
	for i in range(96):
		var angle := float(i)/96*TAU
		var next := float(i+1)/96*TAU
		var p := center+Vector3(cos(angle)*1640,15,sin(angle)*1640)
		var q := center+Vector3(cos(next)*1640,15,sin(next)*1640)
		var h1 := 215+sin(angle*7.0)*55+sin(angle*17.0)*24
		var h2 := 215+sin(next*7.0)*55+sin(next*17.0)*24
		var peak := center+Vector3(cos(angle)*2100,h1,sin(angle)*2100)
		var peak_next := center+Vector3(cos(next)*2100,h2,sin(next)*2100)
		st.set_color(Color("73868b"))
		for v: Vector3 in [p,peak,q,q,peak,peak_next]:
			st.add_vertex(v)
	st.generate_normals()
	# Distant silhouettes already represent atmospheric colour. Lighting them and
	# applying the full terrain fog a second time creates a near-white horizon strip.
	var ridge_shader := Shader.new()
	ridge_shader.code = "shader_type spatial; render_mode unshaded, fog_disabled; uniform vec4 ridge_color : source_color = vec4(0.259,0.302,0.329,1.0); void fragment(){ ALBEDO=ridge_color.rgb; }"
	_ridge_material=ShaderMaterial.new()
	_ridge_material.shader=ridge_shader
	st.set_material(_ridge_material)
	var node := MeshInstance3D.new()
	node.name="DistantRidges"
	node.mesh = st.commit()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
