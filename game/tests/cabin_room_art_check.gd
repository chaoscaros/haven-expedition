extends "res://tests/art_contract_test.gd"
const TitleScene=preload("res://scripts/title_scene.gd")

func run_checks() -> void:
	var script:=GDScript.new()
	script.source_code=FileAccess.get_file_as_string("res://../evidence/art-0.1.15-backup/scripts/world.gd").replace("\r\n","\n").replace("class_name HavenWorld\n","")
	check(script.reload()==OK,"0.1.15 world baseline parses")
	var old=script.new()
	root.add_child(old)
	old.build_world()
	var collisions:=collision_inventory(old)
	var roads: Array=old._roads.duplicate(true)
	var locations: Dictionary=old.locations.duplicate(true)
	var light_count: int=old.find_children("*","Light3D",true,false).size()
	var heights: Array=[]
	for z in range(-2000,251,50):
		for x in range(-1200,1201,50):heights.append(old.ground_height(x,z))
	old.free()
	var world=load("res://scripts/world.gd").new()
	root.add_child(world)
	world.build_world()
	check(collision_inventory(world)==collisions,"all 4410 collisions exactly unchanged")
	check(world._roads==roads and world.locations==locations,"all roads and gameplay positions unchanged")
	var height_error:=0.0
	var index:=0
	for z in range(-2000,251,50):
		for x in range(-1200,1201,50):
			height_error=maxf(height_error,absf(world.ground_height(x,z)-float(heights[index])))
			index+=1
	check(height_error==0.0,"2254 sampled heights unchanged")
	check(world.find_children("*","Light3D",true,false).size()==light_count,"total world light count unchanged")
	var house: Node3D=world.get_node("HearthHouse")
	var room: Node3D=house.get_node("RoomSurfaces")
	var lamps:=house.find_children("*","OmniLight3D",true,false)
	check(lamps.size()==3,"exactly three home lights")
	var saved_lamps:Array=[]
	for light: OmniLight3D in lamps:
		check(not light.shadow_enabled,"room lights preserve the unshadowed Compatibility budget")
		saved_lamps.append([light.global_transform,light.light_energy,light.light_color,light.omni_range,light.omni_attenuation])
	var triangles:=0
	var mesh_count:=0
	var gable_triangles:=0
	var faces:=PackedVector3Array()
	for mesh: MeshInstance3D in room.get_children():
		mesh_count+=1
		check(mesh.cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,"interior overlays add no shadow passes")
		var local_faces:=mesh.mesh.get_faces()
		triangles+=local_faces.size()/3
		for p: Vector3 in local_faces:faces.append(mesh.transform*p)
		if mesh.material_override==world.surface_material("room_plaster"):
			# Inspect actual committed vertex normals, not the generating point order.
			for surface in mesh.mesh.get_surface_count():
				var arrays:=mesh.mesh.surface_get_arrays(surface)
				var vertices: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
				var normals: PackedVector3Array=arrays[Mesh.ARRAY_NORMAL]
				var indices: PackedInt32Array=arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
				var vertex_count:=indices.size() if not indices.is_empty() else vertices.size()
				for i in range(0,vertex_count,3):
					var ids: Array=[indices[i],indices[i+1],indices[i+2]] if not indices.is_empty() else [i,i+1,i+2]
					var a:=vertices[ids[0]]
					var b:=vertices[ids[1]]
					var c:=vertices[ids[2]]
					if maxf(a.y,maxf(b.y,c.y))<4.5:continue
					# Use a geometric identification tolerance, then a strict normal check.
					if absf(absf(a.z)-3.868)>0.001 or absf(a.z-b.z)>0.001 or absf(a.z-c.z)>0.001:continue
					gable_triangles+=1
					var inward:=Vector3(0,0,-signf(a.z))
					for id in ids:check(normals[id].dot(inward)>0.99,"gable committed normal faces room at z="+str(a.z))
	check(gable_triangles==2,"both committed gable lining triangles were inspected")
	check(mesh_count<=4 and triangles<1200,"interior panels/trim remain four batches and below 1200 triangles")
	for x in [-1.0,-0.5,0.0,0.5,1.0]:
		for y in [0.3,1.0,1.8,2.3]:
			check(not intersects(faces,Vector3(x,y,3.65),Vector3(x,y,4.18)),"door visual opening clear at "+str(Vector2(x,y)))
	for side in [-1.0,1.0]:
		for offset in [-0.85,0.0,0.85]:
			for y in [1.13,1.66,2.19]:
				check(not intersects(faces,Vector3(side*3.05+offset,y,3.65),Vector3(side*3.05+offset,y,4.18)),"front window remains visually open")
				check(not intersects(faces,Vector3(side*4.60,y,offset),Vector3(side*5.20,y,offset)),"side window remains visually open")
	check(room.find_children("*","CollisionObject3D",true,false).is_empty(),"room skin adds no collision objects")
	var camera:=Camera3D.new()
	root.add_child(camera)
	camera.position=Vector3(20,12,30)
	var truck:=Node3D.new()
	root.add_child(truck)
	var title:=TitleScene.new()
	root.add_child(title)
	title.configure(world,camera,truck)
	title.enter()
	title.exit()
	for i in lamps.size():
		var light: OmniLight3D=lamps[i]
		check(saved_lamps[i]==[light.global_transform,light.light_energy,light.light_color,light.omni_range,light.omni_attenuation],"title exit restores room lighting without losing positions/range/attenuation")
	title.free()
	camera.free()
	truck.free()
	# Use real collision movement through the unchanged opening, with no main/sim.
	var mover:=CharacterBody3D.new()
	var collider:=CollisionShape3D.new()
	var capsule:=CapsuleShape3D.new()
	capsule.radius=0.35
	capsule.height=1.8
	collider.shape=capsule
	collider.position.y=0.9
	mover.add_child(collider)
	root.add_child(mover)
	mover.global_position=house.global_position+Vector3(0,0.25,5.8)
	for tick in 120:
		await physics_frame
		mover.velocity=Vector3(0,mover.velocity.y-18.0/60.0,-2.2)
		mover.move_and_slide()
	check(mover.global_position.z<house.global_position.z+2.0,"actual capsule crosses the doorway into the room")
	check(mover.is_on_floor(),"capsule retains supported floor")
	mover.free()
	var report:={"checks":checks,"passed":checks-failures.size(),"failed":failures.size(),"failures":failures,"room_surface_batches":mesh_count,"room_surface_triangles":triangles,"gable_triangles_with_inward_normals":gable_triangles,"collision_shapes":inventory_count(collisions),"home_lights":lamps.size(),"world_light_count":light_count,"ground_height_max_error":height_error,"scope":"Headless geometry/opening rays, actual gable normals, real capsule motion, unchanged collision and title restore contract. Native appearance/shader compilation and frame cost require private renderer review."}
	var file:=FileAccess.open("res://../evidence/cabin-room-art-check-0.1.16.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print(JSON.stringify(report))
	world.free()
	quit(0 if failures.is_empty() else 1)

func intersects(faces: PackedVector3Array,a: Vector3,b: Vector3) -> bool:
	for i in range(0,faces.size(),3):
		if Geometry3D.segment_intersects_triangle(a,b,faces[i],faces[i+1],faces[i+2])!=null:return true
	return false
