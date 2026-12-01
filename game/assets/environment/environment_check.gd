extends SceneTree

func _initialize() -> void:
	call_deferred("run_check")

func run_check() -> void:
	var world_script := load("res://scripts/world.gd")
	var world = world_script.new()
	root.add_child(world)
	var start := Time.get_ticks_msec()
	world.build_world()
	print("ENVIRONMENT_BUILD_MS=",Time.get_ticks_msec()-start)
	var expected := {"base":0.0,"A":22.0,"B":39.0,"C":54.0,"recovery":0.0}
	for key: String in expected:
		assert(absf(world.locations[key].y-expected[key]) < 0.01,"Site height mismatch: "+key)
	for x in range(10,51,5):
		for z in range(-25,26,5):
			assert(absf(world.ground_height(x,z)) < 0.01,"Construction pad is not level")
	var max_grade := 0.0
	for road: Array in world._roads:
		for i in range(road.size()-1):
			var a: Vector3 = road[i]
			var b: Vector3 = road[i+1]
			var count := int(a.distance_to(b))
			var last: float = world.ground_height(a.x,a.z)
			for j in range(1,count+1):
				var p: Vector3 = a.lerp(b,float(j)/count)
				var h: float = world.ground_height(p.x,p.z)
				max_grade = maxf(max_grade,absf(h-last))
				last = h
	assert(max_grade < 0.28,"Road has excessively steep grade")
	print("ENVIRONMENT_MAX_ROAD_GRADE=",max_grade)
	print("ENVIRONMENT_STATIC_NODES=",world.get_child_count())
	await physics_frame
	await physics_frame
	var space: PhysicsDirectSpaceState3D = world.get_world_3d().direct_space_state
	var terrain: MeshInstance3D = world.get_node("Terrain_3_5")
	print("TERRAIN_FIRST_NORMAL=",terrain.mesh.surface_get_arrays(0)[Mesh.ARRAY_NORMAL][0])
	print("TERRAIN_COLLISION_CHILDREN=",terrain.get_child_count())
	var ray_count := 0
	for x in range(10,51,10):
		for z in range(-25,26,10):
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x,5,z),Vector3(x,-5,z)))
			if hit.is_empty():
				print("NO_HIT=",Vector2(x,z)," reverse=",space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x,-5,z),Vector3(x,5,z))))
				quit(1)
				return
			assert(absf(hit.position.y) < 0.1,"Construction pad blocked")
			ray_count += 1
	var door := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(-12,1.2,-5),Vector3(-12,1.2,-14)))
	assert(door.is_empty(),"Cabin doorway or central interior is blocked")
	for key: String in ["A","B","C"]:
		var site: Vector3 = world.locations[key]
		var entrance := space.intersect_ray(PhysicsRayQueryParameters3D.create(site+Vector3(0,1.4,18),site+Vector3(0,1.4,-10)))
		assert(entrance.is_empty(),"Site central approach is blocked: "+key)
		for x in [-3.0,0.0,3.0]:
			var p := site+Vector3(x,0,12)
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p+Vector3(0,5,0),p-Vector3(0,5,0)))
			assert(not hit.is_empty(),"Site parking lacks ground")
			assert(absf(hit.position.y-site.y)<0.2,"Site parking blocked")
			ray_count += 1
	print("ENVIRONMENT_PHYSICS_RAYS=",ray_count+4)
	var road_ray_count := 0
	for road_index in range(5):
		var road: Array = world._roads[road_index]
		for i in range(road.size()-1):
			var a: Vector3 = road[i]
			var b: Vector3 = road[i+1]
			var delta := b-a
			var side := Vector3(-delta.z,0,delta.x).normalized()
			var steps := maxi(1,int(delta.length()/4.0))
			for j in range(steps):
				for offset in [-1.3,0.0,1.3]:
					var p: Vector3 = a.lerp(b,float(j)/steps)+side*offset
					var q: Vector3 = a.lerp(b,float(j+1)/steps)+side*offset
					p.y = world.ground_height(p.x,p.z)+1.15
					q.y = world.ground_height(q.x,q.z)+1.15
					var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p,q))
					if not hit.is_empty():
						print("ROAD_BLOCKED index=",road_index," point=",p," collider=",hit.collider)
						quit(1)
						return
					road_ray_count += 1
	print("ENVIRONMENT_UNGATED_ROAD_PHYSICS_RAYS=",road_ray_count)
	if "--preview" in OS.get_cmdline_user_args():
		var camera := Camera3D.new()
		camera.position = Vector3(-34,10,22)
		camera.fov = 62
		root.add_child(camera)
		camera.look_at(Vector3(-9,2,-11))
		camera.current = true
		await process_frame
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://assets/environment/environment_preview.png")
		print("ENVIRONMENT_RENDER_DRAWS=",RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		print("ENVIRONMENT_RENDER_PRIMITIVES=",RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	print("ENVIRONMENT_CHECK_PASS")
	quit(0)
