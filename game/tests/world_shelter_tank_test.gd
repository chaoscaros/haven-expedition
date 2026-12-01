extends "res://tests/world_visibility_audit.gd"
## 0.1.11 regression retaining the recorded 0.1.9 roof/tank baseline unchanged.
## No main, GUI, input injection or player saves. CharacterBody fixtures match game shapes.

const BEFORE_JSON_SHA := "d706e535e730201d81ffdb5d003f305b5afed29dcc61f20f0b3daeaf7d17772d"
const BEFORE_LOG_SHA := "19fe91a0cf32d9e2b3073121cecf0a729b224c1bbe04f221aee0830a2445f46c"
var movement_results: Array[Dictionary] = []
var boundary_results: Array[Dictionary] = []

func signature(payload: Variant) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(var_to_bytes(payload))
	return context.finish().hex_encode()

func collision_signature(node: CollisionShape3D) -> String:
	var shape := node.shape
	var geometry: Variant
	if shape is BoxShape3D:geometry=shape.size
	elif shape is CylinderShape3D:geometry=[shape.radius,shape.height]
	elif shape is CapsuleShape3D:geometry=[shape.radius,shape.height]
	elif shape is ConcavePolygonShape3D:geometry=shape.get_faces()
	else:geometry=shape.get_class()
	var body := node.get_parent() as CollisionObject3D
	return signature([shape.get_class(),geometry,node.global_transform,node.disabled,body.collision_layer,body.collision_mask])

func collision_inventory(owner: Node) -> Dictionary:
	var result: Dictionary={}
	for node: CollisionShape3D in owner.find_children("*","CollisionShape3D",true,false):
		var key := collision_signature(node)
		result[key]=int(result.get(key,0))+1
	return result

func mesh_inventory(owner: Node) -> Dictionary:
	var result: Dictionary={}
	for node: MeshInstance3D in owner.find_children("*","MeshInstance3D",true,false):
		var key := signature([node.global_transform,node.mesh.get_faces(),node.cast_shadow])
		result[key]=int(result.get(key,0))+1
	return result

func boundary(label: String,point: Vector3,expected: bool) -> void:
	var actual: bool=world.shelter_at(point)
	check(actual==expected,label)
	boundary_results.append({"case":label,"point":[point.x,point.y,point.z],"expected":expected,"actual":actual})

func canopy_edges(base: Vector3,center: Vector3,dimensions: Vector3,angle: float,label: String) -> void:
	# Independent geometry oracle: transform the unchanged visible slab corners.
	# Projection is in world vertical, not along the tilted roof normal.
	var transform := Transform3D(Basis(Vector3.RIGHT,angle),base+center)
	var z_front := (transform*Vector3(0,-dimensions.y*0.5,dimensions.z*0.5)).z
	var z_back := (transform*Vector3(0,-dimensions.y*0.5,-dimensions.z*0.5)).z
	var sample_z := z_front-0.40
	for side in [-1.0,1.0]:
		boundary(label+" side inside "+str(side),Vector3(base.x+side*(dimensions.x*0.5-0.08),base.y+1.65,sample_z),true)
		boundary(label+" side outside "+str(side),Vector3(base.x+side*(dimensions.x*0.5+0.08),base.y+1.65,sample_z),false)
	boundary(label+" front eave inside",Vector3(base.x,base.y+1.65,z_front-0.08),true)
	boundary(label+" front eave outside",Vector3(base.x,base.y+1.65,z_front+0.08),false)
	if label=="recovery":
		boundary(label+" back eave inside",Vector3(base.x,base.y+1.65,z_back+0.08),true)
		boundary(label+" back eave outside",Vector3(base.x,base.y+1.65,z_back-0.08),false)
	else:
		boundary("porch back edge correctly overlaps main gable",Vector3(base.x,base.y+1.65,z_back-0.08),true)
	var underside := transform*Vector3(0,-dimensions.y*0.5,dimensions.z*0.5-0.40)
	boundary(label+" below actual underside",underside-Vector3.UP*0.20,true)
	boundary(label+" above roof",underside+Vector3.UP*0.40,false)
	boundary(label+" below ground is not shelter",Vector3(base.x,base.y-0.3,sample_z),false)
	boundary(label+" sky above shelter",Vector3(base.x,base.y+15.0,sample_z),false)

func move_into_tank(vehicle: bool) -> void:
	var actor := CharacterBody3D.new()
	var collision := CollisionShape3D.new()
	if vehicle:
		var box := BoxShape3D.new()
		box.size=Vector3(1.95,1.65,4.0)
		collision.shape=box
		collision.position.y=0.825
		actor.floor_snap_length=0.8
		actor.floor_max_angle=deg_to_rad(50.0)
		actor.rotation.y=PI*0.5
	else:
		var capsule := CapsuleShape3D.new()
		capsule.radius=0.33
		capsule.height=1.8
		collision.shape=capsule
		collision.position.y=0.9
		actor.floor_snap_length=0.4
		actor.floor_max_angle=deg_to_rad(48.0)
	actor.add_child(collision)
	root.add_child(actor)
	var site: Vector3=world.locations.C
	# The west passage is 4.69 m wide: a sideways 4 m truck cannot start with
	# a full approach run there. Approach from the open east apron instead.
	actor.position=site+Vector3(30 if vehicle else 15,0.06,-14)
	actor.reset_physics_interpolation()
	await physics_frame
	var overlap_query:=PhysicsShapeQueryParameters3D.new()
	overlap_query.shape=collision.shape
	overlap_query.transform=collision.global_transform
	overlap_query.exclude=[actor.get_rid()]
	overlap_query.margin=0.001
	check(actor.get_world_3d().direct_space_state.intersect_shape(overlap_query).is_empty(),("vehicle" if vehicle else "player")+" fixture starts outside all solid geometry")
	var initial := actor.position
	var stopped_frames := 0
	var tank_contacts := 0
	var frames := 0
	var contact_point := Vector3.ZERO
	var step := 1.0/float(Engine.physics_ticks_per_second)
	for i in range(180):
		await physics_frame
		var before := actor.position
		actor.velocity.x=-8.0 if vehicle else 4.6
		actor.velocity.z=0.0
		actor.velocity.y-=18.0*step
		actor.move_and_slide()
		frames+=1
		var tank_contact := false
		for n in range(actor.get_slide_collision_count()):
			var hit := actor.get_slide_collision(n)
			if hit.get_collider()==world.get_node("OldIndustrialYard/StorageTankCollider"):
				tank_contact=true
				contact_point=hit.get_position()
		if tank_contact:tank_contacts+=1
		if tank_contact and absf(actor.position.x-before.x)<0.003:
			stopped_frames+=1
		else:stopped_frames=0
		if stopped_frames>=5:break
	var label := "vehicle" if vehicle else "player"
	var expected_center_x := site.x+22.0+(3.2+2.0 if vehicle else -3.2-0.33)
	check(stopped_frames>=5,label+" stays blocked by tank despite five continued forward ticks")
	check(tank_contacts>=5,label+" physically contacts the new tank collider")
	check(absf(actor.position.x-expected_center_x)<0.08,label+" stops at visible cylinder plus real body extent")
	check(actor.is_on_floor(),label+" remains grounded at tank")
	check(absf(actor.position.x-initial.x)>1.0,label+" actually approached before stopping")
	movement_results.append({"actor":label,"headless_character_body_fixture":true,"shape":"1.95x1.65x4.0 Box rotated90deg" if vehicle else "radius0.33 height1.8 Capsule","physics_frames":frames,"tank_contact_frames":tank_contacts,"continued_input_stopped_frames":stopped_frames,"start":[initial.x,initial.y,initial.z],"end":[actor.position.x,actor.position.y,actor.position.z],"expected_stop_x":expected_center_x,"last_tank_contact":[contact_point.x,contact_point.y,contact_point.z],"on_floor":actor.is_on_floor()})
	actor.free()

func run() -> void:
	create_timer(35.0).timeout.connect(func():printerr("WORLD_SHELTER_TANK_TEST_TIMEOUT");quit(2))
	check(FileAccess.get_sha256("res://../evidence/world-visibility-audit-0.1.9.json")==BEFORE_JSON_SHA,"pre-fix JSON evidence preserved")
	check(FileAccess.get_sha256("res://../evidence/world-visibility-audit-0.1.9.log")==BEFORE_LOG_SHA,"pre-fix raw log preserved")
	var baseline_source := FileAccess.get_file_as_string("res://../evidence/development-0.1.9-backup/game/scripts/world.gd").replace("\r\n","\n").replace("class_name HavenWorld\n","")
	var baseline_script := GDScript.new()
	baseline_script.source_code=baseline_source
	check(baseline_script.reload()==OK,"pre-change world compiles in isolation")
	if not failures.is_empty():quit(1);return
	var before=baseline_script.new()
	root.add_child(before)
	before.build_world()
	var old_collisions := collision_inventory(before)
	var old_meshes := mesh_inventory(before)
	var old_count: int=before.find_children("*","CollisionShape3D",true,false).size()
	before.free()
	world=load("res://scripts/world.gd").new()
	root.add_child(world)
	world.build_world()
	stations=load("res://scripts/expedition_sites.gd").new()
	root.add_child(stations)
	stations.setup(world)
	await physics_frame
	await physics_frame
	var tank: CollisionShape3D=world.get_node("OldIndustrialYard/StorageTankCollider/TankCylinder")
	var expected: Dictionary=old_collisions.duplicate()
	var extra := collision_signature(tank)
	expected[extra]=int(expected.get(extra,0))+1
	check(collision_inventory(world)==expected,"exact old collision inventory plus only the authorized tank cylinder")
	check(mesh_inventory(world)==old_meshes,"every ordinary MeshInstance world transform/face/shadow flag unchanged")
	check(world.shelter_canopies.size()==2,"only two new canopy registrations")
	check(tank.shape is CylinderShape3D and is_equal_approx(tank.shape.radius,3.2) and is_equal_approx(tank.shape.height,10.0),"tank dimensions match existing 6.4m diameter 10m visible shell")
	check(tank.global_position.is_equal_approx(world.locations.C+Vector3(22,5,-14)),"tank collider aligns with the visible body")
	var home: Node3D=world.get_node("HearthHouse")
	var recovery: Node3D=world.get_node("FootpathSalvage")
	var weather=load("res://scripts/weather_visual.gd").new()
	weather.shelter_test=Callable(world,"shelter_at")
	for x in [-3.0,0.0,3.0]:
		for z in [4.8,5.4]:
			var p := home.global_position+Vector3(x,1.65,z)
			roof_probe("fixed_home_porch",home,p,true)
			check(weather._excluded(p),"weather excludes snow below repaired porch "+str(p))
		for z in [-4.7,-3.3]:
			var p := recovery.global_position+Vector3(x,1.65,z)
			roof_probe("fixed_recovery_awning",recovery,p,true)
			check(weather._excluded(p),"weather excludes snow below repaired recovery canopy "+str(p))
	canopy_edges(home.global_position,Vector3(0,3.02,5.05),Vector3(10.8,0.15,2.9),0.10,"porch")
	canopy_edges(recovery.global_position,Vector3(0,3.4,-4),Vector3(10.5,0.2,3.5),0.08,"recovery")
	check(not weather._excluded(Vector3(-65,1.65,24.0)),"outdoor snow remains allowed beyond recovery eave")
	weather.free()
	roof_probe("unchanged_home_gable",home,home.global_position+Vector3(0,1.65,0),true)
	for site in ["A","B","C"]:
		var parent: Node3D=world.get_node({"A":"NorthDepot","B":"HillsideRepair","C":"OldIndustrialYard"}[site])
		roof_probe(site+"_unchanged_gable",parent,world.locations[site]+Vector3(0,1.65,0),true)
	var cabin_fraction := capsule_cast(Vector3(-12,1,-5),Vector3(-12,1,-14))
	check(cabin_fraction>0.999,"home door remains open")
	clear_routes.append({"route":"home_door","clear_fraction":cabin_fraction})
	for id: String in stations.nodes:
		var point: Dictionary=stations.nodes[id]
		var origin: Vector3=world.locations[point.site]
		var route: Array[Vector3]=[origin+Vector3(0,1,18),origin+Vector3(0,1,0),point.position+Vector3(0,1,1.6)]
		if id=="C_supply":route[1].z=origin.z+6.0
		for i in range(2):
			var fraction := capsule_cast(route[i],route[i+1])
			check(fraction>0.999,id+" entrance-to-operation aisle open "+str(i))
			clear_routes.append({"route":id+"_"+str(i),"clear_fraction":fraction})
		var inspect := PhysicsRayQueryParameters3D.create(point.position+Vector3(0,1.56,1.6),point.position+Vector3(0,0.85,0))
		inspect.exclude=stations.interaction_collision_rids(id)
		check(not inspect.exclude.is_empty() and world.get_world_3d().direct_space_state.intersect_ray(inspect).is_empty(),id+" remains interactable from its clear front operation position")
		check(not inspect.exclude.has(tank.get_parent().get_rid()),id+" own-station exclusion never removes the world tank")
	var tank_xz := Vector2(world.locations.C.x+22,world.locations.C.z-14)
	var road_distance := INF
	for road: Array in world._roads:
		for i in range(road.size()-1):
			var a := Vector2(road[i].x,road[i].z)
			var b := Vector2(road[i+1].x,road[i+1].z)
			road_distance=minf(road_distance,tank_xz.distance_to(Geometry2D.get_closest_point_to_segment(tank_xz,a,b)))
	check(road_distance>3.2+3.3+2.0,"tank is clear of every road ribbon plus half vehicle length")
	var car_shape := BoxShape3D.new()
	car_shape.size=Vector3(1.95,1.65,4.0)
	for route in [[Vector3(0,1,30),Vector3(0,1,11)],[Vector3(16.5,1,20),Vector3(16.5,1,-22)]]:
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape=car_shape
		query.transform.origin=world.locations.C+route[0]
		query.motion=route[1]-route[0]
		var cast: PackedFloat32Array=world.get_world_3d().direct_space_state.cast_motion(query)
		check(cast.size()==2 and cast[0]>0.999,"full vehicle still clears C forecourt/side passage")
	await move_into_tank(false)
	await move_into_tank(true)
	check(stations.find_children("*","CollisionShape3D",true,false).size()==179,"new station/equipment module adds exactly 179 primitive shapes without altering world geometry")
	check(stations.find_children("*","StaticBody3D",true,false).size()==37,"new station/equipment module uses exactly 37 compound bodies")
	var report := {"test":"world_shelter_tank_0.1.11","headless":true,"checks":checks,"passed":checks-failures.size(),"failures":failures,"old_collision_shapes":old_count,"new_collision_shapes":world.find_children("*","CollisionShape3D",true,false).size(),"station_collision_shapes":179,"station_collision_bodies":37,"new_collider":"OldIndustrialYard/StorageTankCollider/TankCylinder","minimum_tank_to_road_centerline_m":road_distance,"roof_mesh_samples":roof_samples,"canopy_boundary_samples":boundary_results,"unchanged_access_routes":clear_routes,"tank_characterbody_movement":movement_results,"source_sha256":{"world.gd":FileAccess.get_sha256("res://scripts/world.gd"),"expedition_sites.gd":FileAccess.get_sha256("res://scripts/expedition_sites.gd"),"test":FileAccess.get_sha256("res://tests/world_shelter_tank_test.gd")},"before_evidence_sha256":{"json":FileAccess.get_sha256("res://../evidence/world-visibility-audit-0.1.9.json"),"log":FileAccess.get_sha256("res://../evidence/world-visibility-audit-0.1.9.log")},"scope":"Actual CPU meshes and physics fixtures, no native screenshots or human driving acceptance. Original 0.1.9 audit and passing reports are not overwritten."}
	var file := FileAccess.open("res://../evidence/world-shelter-tank-test-0.1.11.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print(JSON.stringify(report))
	stations.free()
	world.free()
	quit(0 if failures.is_empty() else 1)
