class_name HavenHomeArt
extends Node3D
## Startup-only sign, porch and cabin joinery. No collision, input or frame loop.
## Add to world, then apply(world) after materials/home/yard are built.
const ASSET := "res://assets/home_art/home_joinery.glb"
var _applied:=false
var _geometry:Node3D

func apply(world:Node3D)->void:
	if _applied:return
	_applied=true
	name="HomeCraftDetails"
	var scene:PackedScene=load(ASSET) if ResourceLoader.exists(ASSET,"PackedScene") else null
	if scene:
		_geometry=scene.instantiate()
	else:
		# Standalone source runs before editor import can still read the authored GLB.
		var document:=GLTFDocument.new()
		var state:=GLTFState.new()
		if document.append_from_file(ASSET,state)!=OK:
			push_error("Home art GLB could not be loaded")
			return
		_geometry=document.generate_scene(state)
	add_child(_geometry)
	var sign:Node3D=_geometry.find_child("SignCraft",true,false)
	var porch:Node3D=_geometry.find_child("PorchJoinery",true,false)
	var cabin:Node3D=_geometry.find_child("CabinCraft",true,false)
	if sign:sign.position.y=world.ground_height(-11,7)
	if porch:porch.position.y=world.ground_height(-12,-12)
	if cabin:cabin.position.y=world.ground_height(-12,-12)
	var palette:Dictionary={}
	for key in ["wood_dark","wood_light","iron"]:
		palette[key]=world.surface_material(key)
	if palette.wood_light is StandardMaterial3D:
		palette.wood_light=palette.wood_light.duplicate()
		palette.wood_light.albedo_color=Color("a59a89")
	var zinc:=StandardMaterial3D.new()
	zinc.albedo_color=Color("6f7e7d");zinc.metallic=0.68;zinc.roughness=0.57
	palette.zinc=zinc
	var paint:=StandardMaterial3D.new()
	paint.albedo_color=Color("c9c4a9");paint.roughness=0.88
	palette.paint=paint
	palette.siding=_painted_timber(world,Color("3f4d42"))
	palette.joinery=_painted_timber(world,Color("776d58"))
	for mesh:MeshInstance3D in _geometry.find_children("*","MeshInstance3D",true,false):
		var key:=str(mesh.name).get_slice("__",1)
		if palette.has(key):mesh.material_override=palette[key]
		mesh.visibility_range_end=170.0
		# Only the large sign timbers cast new shadows. Fine fittings already sit
		# on existing shadow-casting architecture. New cabin details add no casters.
		mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_ON if str(mesh.name).begins_with("SignCraft__wood") else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Both labels remain real, depth-tested world lettering, not billboard UI.
	if sign:
		_letter(sign,"林间养护站",Vector3(0.50,2.19,0.158),82,0.006)
		_letter(sign,"H A V E N   /   0 1",Vector3(0.51,1.71,0.159),42,0.006)
	_warm_home_glass(world)

func _painted_timber(world:Node3D,tint:Color)->ShaderMaterial:
	var result:=ShaderMaterial.new()
	result.shader=load("res://assets/home_art/painted_timber.gdshader")
	result.set_shader_parameter("paint_color",tint)
	var source:Material=world.surface_material("wood")
	if source is StandardMaterial3D:
		result.set_shader_parameter("wood_color",source.albedo_texture)
		result.set_shader_parameter("wood_normal",source.normal_texture)
		result.set_shader_parameter("wood_roughness",source.roughness_texture)
	return result

func _warm_home_glass(world:Node3D)->void:
	# Keep the original glass geometry and draw count. Only the home's instance
	# material changes: the shared material and other buildings remain untouched.
	var house:Node3D=world.get_node_or_null("HearthHouse")
	var source:Material=world.surface_material("glass")
	if house==null or not source is StandardMaterial3D:return
	var warm:=source.duplicate() as StandardMaterial3D
	warm.albedo_color=Color(0.80,0.73,0.58,0.13)
	warm.roughness=0.44
	warm.metallic=0.0
	for mesh:MeshInstance3D in house.find_children("*","MeshInstance3D",true,false):
		if mesh.material_override==source:mesh.material_override=warm

func _letter(parent:Node3D,text:String,position:Vector3,font_size:int,pixel_size:float)->void:
	var label:=Label3D.new()
	label.name="StationLettering"
	label.text=text;label.position=position
	label.font_size=font_size;label.pixel_size=pixel_size
	label.outline_size=0;label.modulate=Color("d3cbb2")
	label.shaded=true;label.no_depth_test=false
	label.billboard=BaseMaterial3D.BILLBOARD_DISABLED
	label.alpha_cut=Label3D.ALPHA_CUT_DISCARD
	label.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var font:=SystemFont.new()
	font.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC"])
	label.font=font
	parent.add_child(label)

func debug_snapshot()->Dictionary:
	var triangles:=0
	var surfaces:=0
	var meshes:=0
	var casters:=0
	var labels:=find_children("*","Label3D",true,false).size()
	if _geometry:
		for instance:MeshInstance3D in _geometry.find_children("*","MeshInstance3D",true,false):
			meshes+=1
			if instance.cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_ON:casters+=1
			for surface in range(instance.mesh.get_surface_count()):
				surfaces+=1
				var arrays:=instance.mesh.surface_get_arrays(surface)
				var indices=arrays[Mesh.ARRAY_INDEX]
				triangles+=(indices.size() if indices!=null and indices.size()>0 else arrays[Mesh.ARRAY_VERTEX].size())/3
	return {"triangles":triangles,"mesh_surfaces":surfaces,"mesh_instances":meshes,"labels":labels,"color_draw_call_upper_bound":surfaces+labels,"sun_shadow_casters":casters,"two_split_sun_draw_call_upper_bound":surfaces+labels+casters*2,"collision_shapes":find_children("*","CollisionShape3D",true,false).size(),"lights":find_children("*","Light3D",true,false).size()}
