extends SceneTree
const Fixtures := preload("res://assets/cabin_interior/fixture_meshes.gd")
var checks: Array[Dictionary] = []

func _initialize() -> void:
	_run.call_deferred()

func check(description: String, passed: bool) -> void:
	checks.append({"name":description,"passed":passed})
	if not passed: push_error(description)

func _run() -> void:
	var results: Dictionary = {}
	for kind: String in Fixtures.SIZES:
		var expected: Vector3 = Fixtures.SIZES[kind]
		var mesh: ArrayMesh = Fixtures.mesh_for(kind)
		var arrays := mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var bounds := mesh.get_aabb()
		check(kind+" exact original visible bounds",bounds.position.is_equal_approx(-expected*.5) and bounds.size.is_equal_approx(expected))
		check(kind+" one color surface",mesh.get_surface_count()==1)
		check(kind+" startup mesh cached",Fixtures.mesh_for(kind)==mesh)
		check(kind+" rounded faces stay compact",indices.size()/3<=600)
		var bad_winding := 0
		var bad_normals := 0
		var bevel_normals := 0
		var closest_to_old_corner := INF
		for i in range(vertices.size()):
			if not normals[i].is_finite() or absf(normals[i].length()-1)>0.0001:bad_normals+=1
			var axis_count := int(absf(normals[i].x)>0.01)+int(absf(normals[i].y)>0.01)+int(absf(normals[i].z)>0.01)
			if axis_count>1:bevel_normals+=1
			closest_to_old_corner=minf(closest_to_old_corner,vertices[i].distance_to(expected*.5))
		for i in range(0,indices.size(),3):
			var a:=indices[i];var b:=indices[i+1];var c:=indices[i+2]
			var cross:Vector3=(vertices[b]-vertices[a]).cross(vertices[c]-vertices[a])
			if cross.dot(normals[a]+normals[b]+normals[c])>=-0.000000001:bad_winding+=1
		check(kind+" all faces nondegenerate with Godot front winding",bad_winding==0)
		check(kind+" real curved bevel normals",bad_normals==0 and bevel_normals>100)
		check(kind+" original sharp corners actually removed",closest_to_old_corner>Fixtures.RADII[kind]*0.60)
		check(kind+" stone normal map tangents present",arrays[Mesh.ARRAY_TANGENT].size()==vertices.size()*4)
		var parent := Node3D.new()
		root.add_child(parent)
		var body:=StaticBody3D.new();parent.add_child(body)
		var collision:=CollisionShape3D.new();body.add_child(collision)
		var box_shape:=BoxShape3D.new();box_shape.size=expected;collision.shape=box_shape
		body.position=Vector3(-3.5,.72 if kind=="stove" else .10,2.0)
		var shape_before:=var_to_bytes([collision.shape.size,body.transform,body.collision_layer,body.collision_mask])
		var visual:=MeshInstance3D.new();parent.add_child(visual)
		var old_box:=BoxMesh.new();old_box.size=expected;visual.mesh=old_box
		visual.position=body.position
		var pose:=visual.transform
		var nodes:=parent.get_child_count()
		var stone:=StandardMaterial3D.new();stone.albedo_color=Color.WHITE
		var texture:=GradientTexture2D.new();stone.albedo_texture=texture
		var normal_texture:=GradientTexture2D.new();stone.normal_texture=normal_texture;stone.normal_enabled=true
		var rough_texture:=GradientTexture2D.new();stone.roughness_texture=rough_texture
		stone.uv1_scale=Vector3.ONE*.52
		check(kind+" original BoxMesh accepted",Fixtures.finish_fixture(visual,kind,stone))
		check(kind+" actor position and scene structure unchanged",visual.transform==pose and parent.get_child_count()==nodes)
		check(kind+" original collider untouched",shape_before==var_to_bytes([collision.shape.size,body.transform,body.collision_layer,body.collision_mask]))
		check(kind+" no new light",parent.find_children("*","Light3D",true,false).is_empty())
		if visual.material_override is StandardMaterial3D:
			check(kind+" no fixture emission",not visual.material_override.emission_enabled)
		else:
			check(kind+" shader adds no emission output",not visual.material_override.shader.code.contains("EMISSION"))
		check(kind+" repeat application idempotent",Fixtures.finish_fixture(visual,kind,stone) and visual.mesh==mesh)
		if kind=="hearth":
			var slate:=visual.material_override as ShaderMaterial
			check("stone uses luminance-remapping shader",slate!=null)
			check("original stone color resource is reused",slate.get_shader_parameter("stone_color")==texture)
			check("original stone normal and roughness are reused",slate.get_shader_parameter("stone_normal")==normal_texture and slate.get_shader_parameter("stone_roughness")==rough_texture)
			check("stone surface detail remains enabled",slate.get_shader_parameter("has_normal") and slate.get_shader_parameter("has_roughness") and slate.get_shader_parameter("normal_strength")>0.0)
			check("stone metric texture scale preserved",slate.get_shader_parameter("texture_scale")==Vector2(.52,.52))
			check("world source material remains unchanged",stone.albedo_color==Color.WHITE and stone.normal_texture==normal_texture and stone.roughness_texture==rough_texture)
			var scan:=Image.load_from_file(ProjectSettings.globalize_path("res://assets/textures/polyhaven/rock_face/albedo.jpg"))
			var dark:Color=slate.get_shader_parameter("slate_dark")
			var light:Color=slate.get_shader_parameter("slate_light")
			var minimum:=INF
			var maximum:=-INF
			var warm_pixels:=0
			for y in range(0,scan.get_height(),32):
				for x in range(0,scan.get_width(),32):
					var source:=scan.get_pixel(x,y).srgb_to_linear()
					var luminance:=source.r*.2126+source.g*.7152+source.b*.0722
					var remap:=dark.srgb_to_linear().lerp(light.srgb_to_linear(),clampf(luminance*2.20+.10,0,1))
					minimum=minf(minimum,remap.r);maximum=maxf(maximum,remap.r)
					if remap.r>remap.b:warm_pixels+=1
			check("actual source image CPU reference retains stone tonal detail",maximum-minimum>.05)
			check("actual source image CPU reference removes brown chroma",warm_pixels==0)
			results["slate_cpu_reference"]={"linear_red_range":[minimum,maximum],"warm_output_pixels":warm_pixels,"gpu_tested":false}
		results[kind]={"triangles":indices.size()/3,"surfaces":mesh.get_surface_count(),"size":str(bounds.size),"bevel_radius_m":Fixtures.RADII[kind],"closest_to_old_corner_m":closest_to_old_corner}
		parent.free()
	var invalid:=MeshInstance3D.new();invalid.mesh=BoxMesh.new()
	check("wrong furniture dimensions fail safely",not Fixtures.finish_fixture(invalid,"stove") and invalid.mesh is BoxMesh)
	invalid.free()
	var failed:=0
	for item in checks:
		if not item.passed:failed+=1
	var report:={"checks":checks,"passed":checks.size()-failed,"failed":failed,"geometry":results,"new_lights":0,"new_physics":0,"native_render_tested":false,"scope":"Cached original geometry only; current world integration and native appearance belong to root acceptance."}
	var file:=FileAccess.open("res://../evidence/cabin-fixture-slate-v0118-check.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	print("CABIN_FIXTURE_CHECK ",JSON.stringify(report))
	quit(0 if failed==0 else 1)
