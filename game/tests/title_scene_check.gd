extends SceneTree
## CPU-only presentation contract. Native lighting/composition is reviewed privately.
const TitleScene=preload("res://scripts/title_scene.gd")
var checks:=0
var failures:Array[String]=[]
var views:Array[Dictionary]=[]

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, description: String) -> void:
	checks+=1
	if not condition:
		failures.append(description)
		printerr("FAIL "+description)

func _run() -> void:
	var viewport:=SubViewport.new()
	viewport.size=Vector2i(1280,720)
	viewport.own_world_3d=true
	root.add_child(viewport)
	var world:=Node3D.new()
	viewport.add_child(world)
	var environment_node:=WorldEnvironment.new()
	var environment:=Environment.new()
	environment_node.environment=environment
	environment.background_energy_multiplier=1.37
	environment.ambient_light_energy=0.31
	environment.ambient_light_color=Color("b1c2d3")
	environment.fog_density=0.0021
	world.add_child(environment_node)
	var sun:=DirectionalLight3D.new()
	sun.rotation=Vector3(-0.63,-0.19,0.04)
	sun.light_energy=1.11
	sun.light_color=Color("aabbcc")
	world.add_child(sun)
	var house:=Node3D.new()
	house.name="HearthHouse"
	world.add_child(house)
	for n in 3:
		var lamp:=OmniLight3D.new()
		lamp.light_energy=1.2+float(n)*0.7
		lamp.light_color=Color(0.8,0.6+float(n)*0.02,0.3)
		house.add_child(lamp)
	var truck:=CharacterBody3D.new()
	world.add_child(truck)
	truck.position=Vector3(5,0.02,7)
	truck.velocity=Vector3(1,2,3)
	var camera:=Camera3D.new()
	world.add_child(camera)
	camera.position=Vector3(24,16,31)
	camera.look_at(Vector3(-8,1,-10))
	camera.fov=74
	camera.keep_aspect=Camera3D.KEEP_HEIGHT
	camera.h_offset=0.13
	camera.v_offset=0.07
	camera.near=0.11
	camera.far=2200
	camera.current=true
	var title:=TitleScene.new()
	world.add_child(title)
	var initial:=snapshot(camera,environment,sun,house,truck)
	title.configure(world,camera,truck)
	check(snapshot(camera,environment,sun,house,truck)==initial,"configure is observational")
	check(not title.active,"configure leaves presentation inactive")
	check(title.enter(),"enter succeeds")
	check(title.active,"enter activates")
	check(not title.is_processing() and not title.is_physics_processing(),"no per-frame or physics work")
	check(title.debug_snapshot().temporary_shadowless_lights==1,"one bounded temporary light")
	check(title.debug_snapshot().saved_home_lights==3,"all three real house lamps snapshotted")
	check(truck.global_transform==initial.truck_transform and truck.velocity==initial.truck_velocity,"entry leaves body transform and velocity untouched")
	check(camera.keep_aspect==Camera3D.KEEP_WIDTH,"horizontal composition remains stable on viewport resize")
	var entered:=snapshot(camera,environment,sun,house,truck)
	check(title.enter(),"reentrant enter succeeds")
	check(snapshot(camera,environment,sun,house,truck)==entered,"reentrant enter does not accumulate lighting changes")
	check(title.get_child_count()==1,"reentrant entry does not duplicate light")
	check(not title.apply_candidate("missing"),"unknown camera candidate rejected")
	for dimensions in [Vector2i(1280,720),Vector2i(1440,900),Vector2i(1024,768)]:
		viewport.size=dimensions
		await process_frame
		for id in title.candidates():
			check(title.apply_candidate(id),"camera candidate "+id)
			var h:=project_box(camera,AABB(Vector3(-17.5,0,-16.5),Vector3(11,5.0,11)),Vector2(dimensions))
			var v:=project_box(camera,AABB(Vector3(3.75,0,4.1),Vector3(2.5,3.4,5.8)),Vector2(dimensions))
			check(h.position.x>0.35,"house outside left menu reserve "+id+str(dimensions))
			check(v.position.x>0.35,"truck outside left menu reserve "+id+str(dimensions))
			check(Rect2(Vector2.ZERO,Vector2.ONE).encloses(h),"house fully inside frame "+id+str(dimensions))
			check(Rect2(Vector2.ZERO,Vector2.ONE).encloses(v),"truck fully inside frame "+id+str(dimensions))
			check(absf(camera.rotation.x)<deg_to_rad(8.0),"standing angle, not an overhead view "+id)
			views.append({"candidate":id,"resolution":[dimensions.x,dimensions.y],"house_bounds":[h.position.x,h.position.y,h.end.x,h.end.y],"truck_bounds":[v.position.x,v.position.y,v.end.x,v.end.y]})
	check(truck.global_transform==initial.truck_transform and truck.velocity==initial.truck_velocity,"candidate selection never repositions body")
	title.exit()
	check(not title.active,"exit deactivates")
	check(snapshot(camera,environment,sun,house,truck)==initial,"exit exactly restores camera, all environment properties, sun and house lamps")
	check(title.get_child_count()==0,"exit removes temporary light immediately")
	title.exit()
	check(snapshot(camera,environment,sun,house,truck)==initial,"double exit is harmless")
	# A load/new-game transform applied after exit cannot be overwritten by stale state.
	truck.position=Vector3(200,40,-700)
	var loaded:=truck.global_transform
	title.exit()
	check(truck.global_transform==loaded,"inactive exit preserves newly loaded vehicle transform")
	check(title.enter(),"presentation can be entered a second time")
	title.configure(world,camera,truck)
	check(not title.active and title.get_child_count()==0,"reconfigure tears down active lighting")
	check(camera.global_transform==initial.camera.global_transform,"reconfigure restores original camera")
	check(title.enter(),"enter before teardown")
	title.free()
	check(camera.global_transform==initial.camera.global_transform,"scene removal restores original camera")
	check(capture(environment,TitleScene.ENVIRONMENT_PROPERTIES)==initial.environment,"scene removal restores original environment")
	var report:={"checks":checks,"passed":checks-failures.size(),"failed":failures.size(),"failures":failures,"views":views,"scope":"Headless CPU projection/reversibility contract only; no rendered appearance or native GPU acceptance."}
	var output:=ProjectSettings.globalize_path("res://../evidence/title-scene-check-0.1.14.json")
	var file:=FileAccess.open(output,FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print("TITLE_SCENE_CHECK "+str(checks-failures.size())+"/"+str(checks)+" failures="+str(failures.size()))
	quit(0 if failures.is_empty() else 1)

func capture(object: Object, properties: Array) -> Dictionary:
	var result:={}
	for property in properties:result[property]=object.get(property)
	return result

func snapshot(camera: Camera3D, environment: Environment, sun: DirectionalLight3D, house: Node3D, truck: CharacterBody3D) -> Dictionary:
	var c:=capture(camera,TitleScene.CAMERA_PROPERTIES)
	c.global_transform=camera.global_transform
	var s:=capture(sun,TitleScene.SUN_PROPERTIES)
	s.rotation=sun.rotation
	var lamps:Array=[]
	for lamp in house.get_children():lamps.append([lamp.light_color,lamp.light_energy])
	return {"camera":c,"environment":capture(environment,TitleScene.ENVIRONMENT_PROPERTIES),"sun":s,"lamps":lamps,"truck_transform":truck.global_transform,"truck_velocity":truck.velocity}

func project_box(camera: Camera3D, bounds: AABB, resolution: Vector2) -> Rect2:
	var result:=Rect2(camera.unproject_position(bounds.position)/resolution,Vector2.ZERO)
	for x in [0,1]:
		for y in [0,1]:
			for z in [0,1]:
				var point:=bounds.position+bounds.size*Vector3(x,y,z)
				result=result.expand(camera.unproject_position(point)/resolution)
	return result
