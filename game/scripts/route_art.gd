class_name HavenRouteArt
extends Node3D
## Static original route dressing. No gameplay state, inputs, lights or processing.
const ASSET := "res://assets/route_art/route_dressing.glb"
const MANIFEST := "res://assets/route_art/manifest.json"
const GROUND := preload("res://assets/route_art/ground_edge.gdshader")
const METAL := preload("res://assets/route_art/weathered_metal.gdshader")
const TEXTURES := "res://assets/textures/polyhaven/"
var _applied := false
var _geometry: Node3D
var _manifest: Dictionary = {}
var _anchors: Dictionary = {}
var _ground_samples: Array[Vector3] = []

func apply(world: Node3D) -> void:
	if _applied: return
	_manifest = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	if _manifest.is_empty():
		push_error("Route art manifest missing")
		return
	name = "HavenRouteArt"
	if not _geometry:
		var packed: PackedScene = load(ASSET) if ResourceLoader.exists(ASSET,"PackedScene") else null
		if packed:
			_geometry = packed.instantiate()
		else:
			var document := GLTFDocument.new()
			var state := GLTFState.new()
			if document.append_from_file(ASSET,state) != OK:
				push_error("Route art source GLB failed to load")
				return
			_geometry = document.generate_scene(state)
	add_child(_geometry)
	for key: String in _manifest.anchors:
		var values: Array = _manifest.anchors[key]
		var p := Vector3(float(values[0]),world.ground_height(float(values[0]),float(values[1])),float(values[1]))
		_anchors[key] = p
		var group := _geometry.find_child(key,true,false) as Node3D
		if group: group.position = p
	var palette := _materials(world)
	for node: MeshInstance3D in _geometry.find_children("*","MeshInstance3D",true,false):
		var parts := str(node.name).split("__")
		if parts.size() != 3: continue
		if palette.has(parts[1]): node.material_override = palette[parts[1]]
		var detail := parts[2] == "1"
		node.visibility_range_end = 65.0 if detail else 180.0
		node.visibility_range_end_margin = 0.0
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if detail else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_add_collisions()
	_add_ground_edges(world)
	_add_lettering()
	_applied = true

func _materials(world: Node3D) -> Dictionary:
	var result: Dictionary = {}
	for entry in [["wood","wood",Color("a9a08c"),0.0,.85],["steel","steel",Color("777e7a"),.65,.56],["rust","rust",Color("73513c"),.25,.86],["paint","steel",Color("526c63"),.30,.70],["iron","iron",Color("303b39"),.55,.69],["rope","canvas",Color("978b70"),0.0,.95],["reflector","white",Color("d1c393"),.15,.49]]:
		var source: Material = world.surface_material(entry[1])
		var material := source.duplicate() as StandardMaterial3D if source is StandardMaterial3D else StandardMaterial3D.new()
		material.albedo_color = entry[2]
		material.metallic = entry[3]
		material.roughness = entry[4]
		if entry[0] == "wood":
			material.uv1_triplanar = false
			material.uv1_world_triplanar = false
			material.uv1_scale = Vector3.ONE
			material.normal_scale = .35
		result[entry[0]] = material
		if entry[0] in ["paint","rust","steel"]:
			var worn := ShaderMaterial.new()
			worn.shader = METAL
			worn.set_shader_parameter("base_color",entry[2])
			worn.set_shader_parameter("metalness",entry[3])
			worn.set_shader_parameter("base_roughness",entry[4])
			worn.set_shader_parameter("wear_strength",.42 if entry[0] == "rust" else .20)
			worn.set_shader_parameter("wear_texture",load(TEXTURES+"rock_face/roughness.jpg"))
			result[entry[0]] = worn
	return result

func _add_collisions() -> void:
	for item: Dictionary in _manifest.collisions:
		var p: Array = item.center
		var s: Array = item.size
		var body := StaticBody3D.new()
		body.name = str(item.name)
		body.position = _anchors[item.group]+Vector3(float(p[0]),float(p[1]),float(p[2]))
		body.collision_layer = 1
		body.collision_mask = 0
		var collider := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(float(s[0]),float(s[1]),float(s[2]))
		collider.shape = shape
		body.add_child(collider)
		add_child(body)

func _add_ground_edges(world: Node3D) -> void:
	var material := ShaderMaterial.new()
	material.shader = GROUND
	material.set_shader_parameter("gravel_color",load(TEXTURES+"gravel_floor/albedo.jpg"))
	material.set_shader_parameter("gravel_normal",load(TEXTURES+"gravel_floor/normal.jpg"))
	material.set_shader_parameter("earth_color",load(TEXTURES+"forest_ground_04/albedo.jpg"))
	var spur: Array[Vector2] = [Vector2(0,18),Vector2(-30,28),Vector2(-65,25)]
	for side in [-1.0,1.0]:
		_strip(world,"RoadShoulder",spur,1.75,side*4.10,material)
	# The walking link meets the existing road, then its original surface takes
	# over. It only colours the terrain; it creates no raised collision platform.
	_strip(world,"PorchFootpath",[Vector2(-12,-5.6),Vector2(-12,6),Vector2(-16,15),Vector2(-21,24)],2.3,0.0,material)
	_strip(world,"RecoveryWorkApron",[Vector2(-73,20),Vector2(-65,20.5),Vector2(-58,19.6)],3.8,0.0,material)

func _strip(world: Node3D,label: String,path: Array[Vector2],width: float,offset: float,material: Material) -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(path.size()-1):
		var a: Vector2 = path[i]
		var b: Vector2 = path[i+1]
		var tangent := (b-a).normalized()
		var side := Vector2(-tangent.y,tangent.x)
		var steps := maxi(1,ceili(a.distance_to(b)/1.25))
		for step in range(steps):
			var p := a.lerp(b,float(step)/steps)+side*offset
			var q := a.lerp(b,float(step+1)/steps)+side*offset
			var corners: Array[Vector2] = [p-side*width*.5,p+side*width*.5,q-side*width*.5,q+side*width*.5]
			for index in [0,2,1,1,2,3]:
				var point := corners[index]
				var at := Vector3(point.x,world.ground_height(point.x,point.y)+.014,point.y)
				_ground_samples.append(at)
				surface.set_uv(Vector2(float(index%2),(float(i)+float(step+index/2)/steps)/float(path.size()-1)))
				surface.add_vertex(at)
	surface.generate_normals()
	var node := MeshInstance3D.new()
	node.name = label
	node.mesh = surface.commit()
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visibility_range_end = 130.0
	add_child(node)

func _add_lettering() -> void:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC"])
	var label := Label3D.new()
	label.name = "RecoveryDirection"
	label.text = "近郊回收"
	label.font = font
	label.font_size = 32
	label.pixel_size = .005
	label.position = _anchors.RouteEast+Vector3(-3.86,1.40,-7.574)
	label.outline_size = 0
	label.modulate = Color("e3d6b3")
	label.shaded = true
	label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	label.no_depth_test = false
	label.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	label.visibility_range_end = 40.0
	add_child(label)

func debug_snapshot() -> Dictionary:
	var result := {"triangles":0,"glb_triangles":0,"glb_surfaces":0,"meshes":0,"surfaces":0,"collisions":find_children("*","CollisionShape3D",true,false).size(),"lights":find_children("*","Light3D",true,false).size(),"groups":_anchors.size(),"ground_vertices":_ground_samples.size(),"process_enabled":is_processing()}
	for node: MeshInstance3D in find_children("*","MeshInstance3D",true,false):
		result.meshes += 1
		result.surfaces += node.mesh.get_surface_count()
		var triangles := node.mesh.get_faces().size()/3
		result.triangles += triangles
		if _geometry and _geometry.is_ancestor_of(node):
			result.glb_triangles += triangles
			result.glb_surfaces += node.mesh.get_surface_count()
	return result
