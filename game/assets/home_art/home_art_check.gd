extends SceneTree
## Structural acceptance only; native lighting/composition is reviewed separately.
class FixtureWorld extends Node3D:
	var material:=StandardMaterial3D.new()
	var glass:=StandardMaterial3D.new()
	func ground_height(_x:float,_z:float)->float:return 2.75
	func surface_material(key:String)->Material:return glass if key=="glass" else material

var checks:=0
var failures:Array[String]=[]
func check(ok:bool,message:String)->void:
	checks+=1
	if not ok:failures.append(message);push_error(message)

func _initialize()->void:_run.call_deferred()

func _run()->void:
	var world:=FixtureWorld.new()
	root.add_child(world)
	world.material.albedo_color=Color("ab9876")
	world.glass.roughness=0.15
	var house:=Node3D.new();house.name="HearthHouse";world.add_child(house)
	var glass:=MeshInstance3D.new();glass.mesh=BoxMesh.new();glass.material_override=world.glass;house.add_child(glass)
	var outside_glass:=MeshInstance3D.new();outside_glass.mesh=BoxMesh.new();outside_glass.material_override=world.glass;world.add_child(outside_glass)
	var body:=StaticBody3D.new();house.add_child(body)
	var shape:=CollisionShape3D.new();shape.shape=BoxShape3D.new();body.add_child(shape)
	var shape_id:=shape.get_instance_id()
	var craft=load("res://scripts/home_art.gd").new()
	world.add_child(craft);craft.apply(world)
	await process_frame
	var first:Dictionary=craft.debug_snapshot()
	craft.apply(world)
	var snapshot:Dictionary=craft.debug_snapshot()
	var manifest:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://assets/home_art/manifest.json"))
	check(first==snapshot,"apply must be idempotent")
	check(snapshot.triangles==int(manifest.triangles),"imported triangle count matches authored asset")
	check(snapshot.triangles<=23000,"triangle budget <= 23000")
	check(snapshot.mesh_surfaces==int(manifest.mesh_draw_calls),"surface count matches material batches")
	check(snapshot.color_draw_call_upper_bound<=18,"color draw budget <= 18 including text")
	check(snapshot.sun_shadow_casters==2,"existing two caster limit")
	check(snapshot.collision_shapes==0 and snapshot.lights==0,"decoration introduces no physics or lights")
	check(is_instance_valid(shape) and shape.get_instance_id()==shape_id,"existing house collision survives")
	check(house.get_child_count()==2,"no scene additions to existing house")
	check(world.material.albedo_color==Color("ab9876"),"shared timber material is unchanged")
	check(is_equal_approx(world.glass.roughness,0.15),"shared glass material is unchanged")
	check(glass.material_override!=world.glass and is_equal_approx(glass.material_override.roughness,0.44),"house glazing instance is warm and rougher")
	check(outside_glass.material_override==world.glass,"other building glazing unaffected")
	for pair in [["SignCraft",Vector3(-11,2.75,7)],["PorchJoinery",Vector3(-12,2.75,-12)],["CabinCraft",Vector3(-12,2.75,-12)]]:
		var group=craft.find_child(pair[0],true,false)
		check(group!=null and group.global_position.is_equal_approx(pair[1]),pair[0]+" ground coordinate")
	var labels=craft.find_children("*","Label3D",true,false)
	check(labels.size()==2,"station lettering preserved")
	var cabin:Node3D=craft.find_child("CabinCraft",true,false)
	var bounds:=AABB()
	var bounded:=false
	var geometry_is_finite:=true
	var doorway_clear:=true
	var siding_normals:=true
	var uv_grain:=true
	var shader_count:=0
	for mesh:MeshInstance3D in craft.find_children("*","MeshInstance3D",true,false):
		check(mesh.material_override!=null,"material mapping: "+mesh.name)
		check(is_equal_approx(mesh.visibility_range_end,170.0),"bounded visibility: "+mesh.name)
		if mesh.get_parent()!=cabin:continue
		if mesh.material_override is ShaderMaterial:shader_count+=1
		for surface in range(mesh.mesh.get_surface_count()):
			var arrays:=mesh.mesh.surface_get_arrays(surface)
			var vertices:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
			var normals:PackedVector3Array=arrays[Mesh.ARRAY_NORMAL]
			var uv:PackedVector2Array=arrays[Mesh.ARRAY_TEX_UV]
			for i in range(vertices.size()):
				var p:Vector3=mesh.transform*vertices[i]
				geometry_is_finite=geometry_is_finite and p.is_finite()
				bounds=bounds.expand(p) if bounded else AABB(p,Vector3.ZERO);bounded=true
				if abs(p.x)<1.10 and p.y>.05 and p.y<2.40 and p.z>3.90 and p.z<6.6:doorway_clear=false
				if str(mesh.name).ends_with("__siding"):
					uv_grain=uv_grain and uv.size()==vertices.size() and uv[i].x>=.19 and uv[i].x<=.92
					var normal:Vector3=mesh.basis*normals[i]
					if p.z>4.17 and abs(p.x)<4.9 and normal.y>-.5 and abs(normal.z)>.5:
						siding_normals=siding_normals and normal.z>0
	check(geometry_is_finite,"all imported cabin vertices finite")
	check(doorway_clear,"2.2 metre entry remains free of new vertices")
	check(siding_normals,"front clapboards face outward")
	check(uv_grain,"clapboard UV samples only single-plank strips")
	check(shader_count==2,"two textured paint batches only")
	check(bounds.position.x>=-5.65 and bounds.end.x<=5.65 and bounds.position.z>=-4.7 and bounds.end.z<=4.7,"cabin attachments confined to original overhangs")
	check(bounds.position.y>=-.05,"foundation skirt meets base without new deep geometry")
	check(not craft.is_processing() and not craft.is_physics_processing(),"no per-frame scripts")
	snapshot["checks"]=checks;snapshot["failures"]=failures
	snapshot["scope"]="Imported geometry, material isolation, collision retention and authored budgets; not native GPU/rendering acceptance"
	var file:=FileAccess.open("res://assets/home_art/headless_check.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(snapshot,"\t"));file.close()
	print("HOME_ART_CHECK ",JSON.stringify(snapshot))
	world.queue_free()
	quit(0 if failures.is_empty() else 1)
