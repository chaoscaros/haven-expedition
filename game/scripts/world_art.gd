extends RefCounted
## Bounded source-derived fir crowns and authored low groundcover.
## No physics, high-poly source trees, whole-tree billboards or frame-time rebuilds.

const ROOT := "res://assets/environment/foliage/"
const TWIG_UVS := [Rect2(0.63,0.02,0.36,0.37),Rect2(0.29,0.40,0.32,0.38),Rect2(0.64,0.42,0.35,0.40),Rect2(0.19,0.02,0.26,0.27)]
const GRASS_UVS := [Rect2(0.024,0.02,0.16,0.95),Rect2(0.14,0.16,0.18,0.66),Rect2(0.36,0.26,0.07,0.48),Rect2(0.44,0.06,0.20,0.73),Rect2(0.65,0.17,0.18,0.73),Rect2(0.88,0.02,0.11,0.97)]

static func plant_material(kind: String,dry := false) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code="""shader_type spatial;
render_mode cull_disabled;
uniform sampler2D color_map : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_roughness : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float normal_strength = 0.38;
uniform bool ground_plant = false;
void fragment() {
 vec4 leaf = texture(color_map, UV);
 // Thin photographed needles lose peak alpha in distant mip levels. Preserve
 // their coverage instead of turning the forest into bare branches.
 float distance_to_camera=length(VERTEX);
 float threshold=mix(0.26,0.055,smoothstep(8.0,75.0,distance_to_camera));
 if(leaf.a<threshold) discard;
 float luminance=dot(leaf.rgb,vec3(0.299,0.587,0.114));
 vec3 natural_color=mix(vec3(luminance),leaf.rgb,ground_plant?0.48:0.82);
 ALBEDO = natural_color * COLOR.rgb * (ground_plant?vec3(0.82,0.87,0.82):vec3(0.78,0.86,0.82));
 ALPHA = leaf.a;
 ALPHA_SCISSOR_THRESHOLD = threshold;
 ROUGHNESS=0.94;
 // A conditional NORMAL_MAP assignment otherwise leaves the distant branch
 // using the shader default rather than a neutral tangent-space normal.
 NORMAL_MAP=vec3(0.5,0.5,1.0);
 NORMAL_MAP_DEPTH=0.0;
 if(ground_plant) NORMAL=normalize((VIEW_MATRIX*vec4(0.0,1.0,0.0,0.0)).xyz);
 else if(!FRONT_FACING) NORMAL=-NORMAL;
 if(distance_to_camera<38.0) {
  vec4 detail = texture(normal_roughness, UV);
  ROUGHNESS = clamp(detail.a,0.62,1.0);
  NORMAL_MAP = detail.rgb;
  // Grass uses the shared upward soft normal. Card-space normal maps would
  // reintroduce dark vertical stripes on narrow blades under grazing light.
  NORMAL_MAP_DEPTH = ground_plant?0.0:normal_strength;
 }
 SPECULAR = 0.18;
}
"""
	if kind=="fir":shader.code=_fir_shader_code()
	var material := ShaderMaterial.new()
	material.shader=shader
	material.set_shader_parameter("color_map",load(ROOT+kind+("_dry_albedo.png" if dry else "_albedo.png")))
	material.set_shader_parameter("normal_roughness",load(ROOT+kind+"_normal_roughness.png"))
	if kind!="fir":material.set_shader_parameter("ground_plant",kind=="grass")
	return material

static func _fir_shader_code() -> String:
	return """shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;
uniform sampler2D color_map : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_roughness : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool crown_foliage = true;
uniform float normal_strength = 0.22;
void vertex() {
 // Crown normals describe a small needle volume. Preserve their outward
 // hemisphere independently of which side of an individual card is seen.
 if(crown_foliage && UV.x>0.16) {
  vec3 outward=normalize(vec3(VERTEX.x,0.42,VERTEX.z));
  vec3 authored=normalize(NORMAL);
  if(dot(authored,outward)<0.0) authored=-authored;
  vec3 n=normalize(mix(authored,outward,0.22));
  float handed=dot(cross(NORMAL,TANGENT),BINORMAL)<0.0?-1.0:1.0;
  vec3 tangent=TANGENT-n*dot(n,TANGENT);
  if(length(tangent)>0.0001) {
   TANGENT=normalize(tangent);
   BINORMAL=normalize(cross(n,TANGENT))*handed;
  }
  NORMAL=n;
 }
}
void fragment() {
 vec4 leaf=texture(color_map,UV);
 float distance_to_camera=length(VERTEX);
 // This is opaque cutout foliage, never alpha-blended glass. A bounded mip
 // threshold keeps distant needles while rejecting dilated atlas-border RGB.
 float threshold=mix(0.26,0.055,smoothstep(8.0,75.0,distance_to_camera));
 if(leaf.a<threshold) discard;
 float luminance=dot(leaf.rgb,vec3(0.299,0.587,0.114));
 vec3 needle_color=mix(vec3(luminance),leaf.rgb,0.70);
 bool needle=UV.x>0.16;
 ALBEDO=(needle?needle_color*vec3(0.69,0.77,0.72):leaf.rgb)*COLOR.rgb;
 ROUGHNESS=0.94;
 NORMAL_MAP=vec3(0.5,0.5,1.0);
 NORMAL_MAP_DEPTH=0.0;
 // GLES3 cull_disabled flips only NORMAL before this fragment. Undo that
 // for a volume crown so its outward TBN is identical from either card side.
 // Scrub and bark retain the engine surface-facing two-sided normal.
 if(crown_foliage && needle && !FRONT_FACING) NORMAL=-NORMAL;
 if(distance_to_camera<38.0) {
  vec4 detail=texture(normal_roughness,UV);
  ROUGHNESS=clamp(detail.a,0.78,1.0);
  NORMAL_MAP=detail.rgb;
  NORMAL_MAP_DEPTH=normal_strength*(1.0-smoothstep(24.0,38.0,distance_to_camera));
 }
 SPECULAR=0.12;
}
"""

static func bark_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code="""shader_type spatial;
uniform sampler2D color_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_roughness : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
void fragment() {
 vec4 detail=texture(normal_roughness,UV);
 ALBEDO=texture(color_map,UV).rgb*COLOR.rgb;
 NORMAL_MAP=detail.rgb;
 NORMAL_MAP_DEPTH=0.65;
 ROUGHNESS=clamp(detail.a,0.65,1.0);
 SPECULAR=0.18;
}
"""
	var material := ShaderMaterial.new()
	material.shader=shader
	material.set_shader_parameter("color_map",load(ROOT+"bark_albedo.png"))
	material.set_shader_parameter("normal_roughness",load(ROOT+"bark_normal_roughness.png"))
	return material

static func _vertex(st: SurfaceTool,p: Vector3,n: Vector3,uv: Vector2,color: Color) -> void:
	st.set_normal(n)
	st.set_uv(uv)
	st.set_color(color)
	st.add_vertex(p)

static func _quad(st: SurfaceTool,a: Vector3,b: Vector3,c: Vector3,d: Vector3,uv_a: Vector2,uv_b: Vector2,uv_c: Vector2,uv_d: Vector2,color: Color,soft_normal := Vector3.ZERO) -> void:
	var n := (c-a).cross(b-a).normalized()
	if soft_normal.length_squared()>0.1:n=n.lerp(soft_normal,0.45).normalized()
	_vertex(st,a,n,uv_a,color)
	_vertex(st,b,n,uv_b,color)
	_vertex(st,c,n,uv_c,color)
	_vertex(st,c,n,uv_c,color)
	_vertex(st,b,n,uv_b,color)
	_vertex(st,d,n,uv_d,color)

static func _tube(st: SurfaceTool,a: Vector3,b: Vector3,r0: float,r1: float,sides: int,color: Color,atlas := false) -> void:
	var axis := (b-a).normalized()
	var x := axis.cross(Vector3.FORWARD).normalized()
	if x.length_squared()<0.1:x=axis.cross(Vector3.RIGHT).normalized()
	var z := axis.cross(x).normalized()
	for i in range(sides):
		var u := x*cos(i*TAU/sides)+z*sin(i*TAU/sides)
		var v := x*cos((i+1)*TAU/sides)+z*sin((i+1)*TAU/sides)
		var uv0 := Vector2(float(i)/sides,a.y*0.42)
		var uv1 := Vector2(float(i+1)/sides,b.y*0.42+a.distance_to(b)*0.15)
		if atlas:
			uv0=Vector2(0.035+float(i)/sides*0.075,1.0-a.y/15.0)
			uv1=Vector2(0.035+float(i+1)/sides*0.075,1.0-b.y/15.0)
		_quad(st,a+u*r0,b+u*r1,a+v*r0,b+v*r1,uv0,Vector2(uv0.x,uv1.y),Vector2(uv1.x,uv0.y),uv1,color,(u+v).normalized())

static func _frond(st: SurfaceTool,base: Vector3,axis: Vector3,side: Vector3,length: float,width: float,rect: Rect2,color: Color,segments: int,arch := 0.12,bend := Vector3.ZERO) -> void:
	# A bent ribbon follows an actual branch. The scan carries individual needles;
	# multiple differently oriented shoots give volume without a solid cone core.
	for j in range(segments):
		var t0 := float(j)/segments
		var t1 := float(j+1)/segments
		var p0 := base+axis*length*t0+Vector3.UP*sin(t0*PI)*arch+bend*t0*t0
		var p1 := base+axis*length*t1+Vector3.UP*sin(t1*PI)*arch+bend*t1*t1
		var w0 := width*(0.62+sin(t0*PI)*0.38)
		var w1 := width*(0.62+sin(t1*PI)*0.38)
		var y0 := rect.position.y+rect.size.y*(1.0-t0)
		var y1 := rect.position.y+rect.size.y*(1.0-t1)
		_quad(st,p0-side*w0*0.5,p1-side*w1*0.5,p0+side*w0*0.5,p1+side*w1*0.5,
			Vector2(rect.position.x,y0),Vector2(rect.position.x,y1),Vector2(rect.end.x,y0),Vector2(rect.end.x,y1),color,Vector3.UP)

static func _finish(st: SurfaceTool,mesh: ArrayMesh,material: Material) -> void:
	st.generate_tangents()
	st.index()
	st.set_material(material)
	st.commit(mesh)

static var _source_tree_meshes: Dictionary = {}

static func pine(material: Material,variant: int,needles: Material=null,lod: int=0) -> ArrayMesh:
	# One bounded local asset carries nine meshes derived from the original CC0
	# crowns. No source Blend, scene nodes, physics or runtime LOD rebuilding.
	if _source_tree_meshes.is_empty():
		var packed := load("res://assets/environment/forest/fir_forest.glb") as PackedScene
		assert(packed!=null,"Optimized fir asset must be imported before shipping")
		var source := packed.instantiate()
		for child in source.find_children("*","MeshInstance3D",true,false):
			_source_tree_meshes[str(child.name)]=child.mesh
		source.free()
	var key := "Fir_%s_L%s"%[["a","b","c"][variant],lod]
	assert(_source_tree_meshes.has(key),"Missing optimized fir LOD: "+key)
	var mesh := _source_tree_meshes[key].duplicate() as ArrayMesh
	for surface in mesh.get_surface_count():
		var imported := mesh.surface_get_material(surface)
		var is_bark := lod==0 and imported!=null and imported.resource_name.contains("Bark")
		mesh.surface_set_material(surface,material if is_bark else (needles if needles!=null else material))
	mesh.set_meta("variant",variant)
	mesh.set_meta("lod",lod)
	mesh.set_meta("source","Poly Haven fir_tree_01 / whole folded twig clusters")
	return mesh

static func groundcover(material: Material,variant := 0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed=8472+variant*331
	var count := 11 if variant==0 else 8
	for i in range(count):
		var angle := i*2.399+rng.randf_range(-0.3,0.3)
		var outward := Vector3(cos(angle),0,sin(angle))
		var base := outward*rng.randf_range(0.015,0.17)
		var height := rng.randf_range(0.27,0.62) if variant==0 else rng.randf_range(0.21,0.42)
		var axis := (Vector3.UP+outward*rng.randf_range(0.13,0.63)).normalized()
		var side := Vector3(-outward.z,0,outward.x)
		var rect: Rect2=GRASS_UVS[i%GRASS_UVS.size()]
		var width := height*rect.size.x/rect.size.y*1.30
		var tone := rng.randf_range(0.76,1.06)
		_frond(st,base,axis,side,height,width,rect,Color(tone,tone,tone*0.96),2,0.025,outward*height*0.33-Vector3.UP*height*0.10)
	var mesh := ArrayMesh.new()
	_finish(st,mesh,material)
	return mesh

static func scrub(material: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Six real woody forks with crossing low shoots, plus a fallen twig at the
	# root. Compact heather/juniper scale: visible volume without a walk blocker.
	for i in range(6):
		var angle := i*2.399
		var direction := Vector3(cos(angle),0,sin(angle))
		var base := direction*0.06+Vector3.UP*0.025
		var tip := direction*(0.32+(i%3)*0.10)+Vector3.UP*(0.25+(i%3)*0.11)
		_tube(st,base,tip,0.023,0.007,3,Color(0.84,0.82,0.75),true)
		for shoot in range(2):
			var axis := (direction.rotated(Vector3.UP,-0.42+float(shoot)*0.84)*0.75+Vector3.UP*0.45).normalized()
			var side := Vector3(-direction.z,0,direction.x).rotated(axis,0.5+float(shoot)*0.9)
			_frond(st,base.lerp(tip,0.38+float(shoot)*0.34),axis,side,0.45,0.44,TWIG_UVS[(i+shoot)%4],Color(0.83,0.90,0.82),1,0.04)
	_tube(st,Vector3(-0.40,0.045,-0.17),Vector3(0.36,0.065,0.25),0.028,0.016,4,Color(0.80,0.78,0.70),true)
	var mesh := ArrayMesh.new()
	var twig_material := material.duplicate() as ShaderMaterial
	twig_material.set_shader_parameter("crown_foliage",false)
	_finish(st,mesh,twig_material)
	return mesh
