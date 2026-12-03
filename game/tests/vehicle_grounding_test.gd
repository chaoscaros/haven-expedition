extends "res://tests/vehicle_grounding_probe.gd"
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Independent acceptance: actual imported wheel vertices, physics rays, and
## rendered road triangles. Does not call world.road_surface_height for expectations.
var checks:=0
var failures:Array[String]=[]
var samples:Array=[]
var road_bins:Dictionary={}
var initial_shape:Vector3
var initial_shape_center:Vector3
var synthetic_floor:StaticBody3D

func check(ok:bool,message:String)->void:
	checks+=1
	if not ok:failures.append(message);printerr("GROUNDING_FAIL: ",message)

func _run()->void:
	formal_path=ProjectSettings.globalize_path("res://../saves/slot1.json")
	formal_hash=_hash(formal_path)
	report={"method":"Headless fixed 60 Hz; real main physics and synthetic key input after positioned road fixtures. Independent actual wheel vertices + collision rays + road mesh barycentric heights, no performance or native visual claim.","main_sha256":_hash("res://scripts/main.gd"),"world_sha256":_hash("res://scripts/world.gd"),"visual_sha256":_hash("res://scripts/vehicle_visual.gd"),"glb_sha256":_hash("res://assets/vehicle/expedition_truck.glb")}
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	game.save_path=""
	while not game.ready_world:await process_frame
	game.set_process(false)
	game.set_physics_process(false)
	game.verification=true
	game.save_path=""
	Engine.max_fps=0
	check(game.has_method("_update_vehicle_grounding") and game.world.has_method("road_surface_height"),"production grounding dependencies exist")
	if not failures.is_empty():_finish_test();return
	LegacyFixture.start_game(game)
	game.window_focused=true
	visual=game.car_visual
	var shape:CollisionShape3D=game.truck.get_child(0)
	initial_shape=shape.shape.size
	initial_shape_center=shape.position
	_cache_geometry()
	report["geometry"]=_geometry()
	for geometry:Dictionary in report.geometry:
		check(absf(geometry.rest_min_y)<0.002,geometry.wheel+" actual rest vertices meet model origin")
		check(geometry.one_degree_roll_scan_min_y>=-0.002 and geometry.one_degree_roll_scan_max_min_y<=0.002,geometry.wheel+" real rotated tire envelope stays within 2mm of origin")
	check(road_triangles.size()>100,"independent rendered road triangle set exists")
	var cases:Array=[
		{"name":"flat_base","position":Vector3(5,0,7),"direction":Vector3(0,0,-1)},
		{"name":"road0_base_transition","position":Vector3(-25,0,-108),"direction":Vector3(-80,0,-120)},
		{"name":"road0_A","position":Vector3(-350,0,-479),"direction":Vector3(-190,0,-125)},
		{"name":"road1_B","position":Vector3(560,0,-690),"direction":Vector3(170,0,-150)},
		{"name":"road2_C","position":Vector3(105,0,-1478),"direction":Vector3(70,0,-190)}]
	for item:Dictionary in cases:
		var p:Vector3=item.position
		p.y=game.world.ground_height(p.x,p.z)+0.8
		await _stage(p,atan2(-item.direction.x,-item.direction.z))
		_assert_contact(item.name+"/idle",0.018)
		var start:Vector3=game.truck.position
		var fuel:float=game.sim.state.fuel
		_key(KEY_W,true)
		for i in range(70):await physics_frame
		# Keep the flat-base control outside the road's 6cm alpha-blended edge.
		var steering_key:int=KEY_D if item.name=="flat_base" else KEY_A
		_key(steering_key,true)
		for i in range(20):await physics_frame
		check(absf(game.steer)>0.8,item.name+" real steering input reaches front wheels")
		_assert_contact(item.name+"/moving_steered_rolled",0.025)
		_key(steering_key,false)
		for i in range(30):await physics_frame
		_key(KEY_W,false)
		check(game.truck.position.distance_to(start)>6.0,item.name+" W drives real body more than 6m")
		check(game.sim.state.fuel<fuel,item.name+" real driving consumes fuel")
		_assert_contact(item.name+"/moving",0.025)
		game._update_interaction() # main._process is intentionally disabled by this headless fixture.
		_key(KEY_E,true);_key(KEY_E,false)
		await physics_frame
		check(not game.driving,item.name+" E exits vehicle")
		# Deliberately perturb only visual pose: parked updates must repair it.
		visual.position.y+=0.12
		visual.rotation.x+=0.08
		for i in range(120):await physics_frame
		_assert_contact(item.name+"/parked_after_visual_perturbation",0.018)
		game.set_physics_process(false)
	await _edge_transition()
	await _synthetic_slopes()
	await _partial_ledge()
	await _airborne()
	check(shape.shape.size==initial_shape and shape.position==initial_shape_center,"grounding leaves body collision shape and offset unchanged")
	check(game.save_path.is_empty(),"test save path remains empty")
	check(_hash(formal_path)==formal_hash,"formal save SHA256 remains unchanged")
	check(report.main_sha256==_hash("res://scripts/main.gd") and report.world_sha256==_hash("res://scripts/world.gd"),"production sources remained stable throughout test")
	_finish_test()

func _cache_geometry()->void:
	for child in game.world.get_children():
		if child is MeshInstance3D and child.material_override==game.world._m["road_soft"]:
			var faces:PackedVector3Array=child.mesh.get_faces()
			for i in range(0,faces.size(),3):
				var triangle:Array=[child.global_transform*faces[i],child.global_transform*faces[i+1],child.global_transform*faces[i+2]]
				road_triangles.append(triangle)
				var a:Vector3=triangle[0];var b:Vector3=triangle[1];var c:Vector3=triangle[2]
				for x in range(floori(minf(a.x,minf(b.x,c.x))/10.0),floori(maxf(a.x,maxf(b.x,c.x))/10.0)+1):
					for z in range(floori(minf(a.z,minf(b.z,c.z))/10.0),floori(maxf(a.z,maxf(b.z,c.z))/10.0)+1):
						var cell:=Vector2i(x,z)
						if not road_bins.has(cell):road_bins[cell]=[]
						road_bins[cell].append(triangle)
	for i in range(visual._wheels.size()):
		var wheel:Node3D=visual._wheels[i]
		var spin:Node3D=visual._spins[i]
		var points:Dictionary={}
		_collect(spin,spin.global_transform.affine_inverse(),points)
		var packed:=PackedVector3Array()
		for point:Vector3 in points:packed.append(point)
		wheels.append({"name":str(wheel.name),"node":wheel,"spin":spin,"points":packed})

func _stage(position:Vector3,yaw:float)->void:
	game.set_physics_process(false)
	game.truck.position=position
	game.truck.rotation=Vector3(0,yaw,0)
	game.truck.velocity=Vector3.ZERO
	game.truck.reset_physics_interpolation()
	visual.position=Vector3.ZERO
	visual.rotation=Vector3.ZERO
	game.player.collision_layer=0;game.player.collision_mask=0
	game.driving=true;game.speed=0;game.steer=0;game.deployed=false
	game._close_panel()
	game.set_physics_process(true)
	for i in range(120):await physics_frame

func _assert_contact(label:String,tolerance:float)->void:
	var snapshot:=_exact_contacts()
	snapshot["label"]=label
	snapshot["tolerance_m"]=tolerance
	samples.append(snapshot)
	check(game.truck.is_on_floor(),label+" body supported by physics")
	check(game.vehicle_support_valid,label+" four-wheel visual support accepted")
	for wheel:Dictionary in snapshot.wheels:
		check(wheel.rays>0 and absf(wheel.min_visible_gap_m)<=tolerance,"%s %s actual tire gap %.4fm <= %.3fm"%[label,wheel.name,wheel.min_visible_gap_m,tolerance])

func _exact_contacts()->Dictionary:
	var result:Array=[]
	var excluded:Array[RID]=[game.truck.get_rid(),game.player.get_rid()]
	var space:PhysicsDirectSpaceState3D=game.get_world_3d().direct_space_state
	for wheel:Dictionary in wheels:
		var min_visible:=INF
		var min_collision:=INF
		var rays:=0
		var min_point:=Vector3.ZERO
		var roll:float=wheel.spin.rotation.x
		var steer:float=wheel.node.rotation.y
		for point:Vector3 in wheel.points:
			var p:Vector3=wheel.spin.global_transform*point
			# The lower cap contains all possible contacts for tested slopes <=20deg.
			if p.y>wheel.node.global_position.y-0.25:continue
			var query:=PhysicsRayQueryParameters3D.create(p+Vector3.UP*1.5,p-Vector3.UP*2.0)
			query.exclude=excluded
			var hit:Dictionary=space.intersect_ray(query)
			if hit.is_empty():continue
			rays+=1
			var collision_height:float=hit.position.y
			var visible_height:float=_independent_road_height(p,collision_height)
			var gap:=p.y-visible_height
			min_collision=minf(min_collision,p.y-collision_height)
			if gap<min_visible:min_visible=gap;min_point=p
		result.append({"name":wheel.name,"min_visible_gap_m":min_visible,"min_collision_gap_m":min_collision,"rays":rays,"contact_vertex":[min_point.x,min_point.y,min_point.z],"roll":roll,"steer":steer})
	return {"truck":[game.truck.position.x,game.truck.position.y,game.truck.position.z],"visual_y":visual.position.y,"visual_rotation":[visual.rotation.x,visual.rotation.y,visual.rotation.z],"wheels":result}

func _independent_road_height(p:Vector3,fallback:float)->float:
	var result:=fallback
	for triangle:Array in road_bins.get(Vector2i(floori(p.x/10.0),floori(p.z/10.0)),[]):
		var a:Vector3=triangle[0];var b:Vector3=triangle[1];var c:Vector3=triangle[2]
		var denominator:float=(b.z-c.z)*(a.x-c.x)+(c.x-b.x)*(a.z-c.z)
		if absf(denominator)<0.000001:continue
		var u:float=((b.z-c.z)*(p.x-c.x)+(c.x-b.x)*(p.z-c.z))/denominator
		var v:float=((c.z-a.z)*(p.x-c.x)+(a.x-c.x)*(p.z-c.z))/denominator
		if u>=-0.000001 and v>=-0.000001 and u+v<=1.000001:result=maxf(result,u*a.y+v*b.y+(1.0-u-v)*c.y)
	return result

func _synthetic_slopes()->void:
	for settings:Vector2 in [Vector2(15,0),Vector2(20,0),Vector2(0,15),Vector2(0,-20),Vector2(12,12)]:
		if is_instance_valid(synthetic_floor):synthetic_floor.queue_free();await physics_frame
		synthetic_floor=StaticBody3D.new()
		synthetic_floor.name="TestSlopedSupport"
		game.add_child(synthetic_floor)
		synthetic_floor.position=Vector3(950,150,100)
		synthetic_floor.rotation=Vector3(deg_to_rad(settings.x),0,deg_to_rad(settings.y))
		var collision:=CollisionShape3D.new()
		var box:=BoxShape3D.new()
		box.size=Vector3(30,0.5,30)
		collision.shape=box;collision.position.y=-0.25
		synthetic_floor.add_child(collision)
		await physics_frame
		await _stage(Vector3(950,152,100),0.0)
		var label:="synthetic_pitch_%s_roll_%s"%[settings.x,settings.y]
		_assert_contact(label,0.004)
		game.set_physics_process(false)
		var body_transform:Transform3D=game.truck.global_transform
		var state:String=JSON.stringify(game.sim.state)
		for roll_angle:float in [0.3,1.2,2.6,4.8]:
			visual._wheel_roll=roll_angle
			visual.update_visual(0.0,0.0,1.0,0.0,game.sim.state.upgrades)
			game._update_vehicle_grounding(0.0,true)
			_assert_contact(label+"/roll_"+str(roll_angle)+"_full_steer",0.004)
		check(game.truck.global_transform==body_transform,label+" grounding does not reposition body")
		check(JSON.stringify(game.sim.state)==state,label+" grounding does not change resources or simulation")

func _edge_transition()->void:
	# This is explicitly not a coplanar/precise-contact claim: the opaque terrain
	# and alpha-faded road ribbon differ by 6cm at this outside edge.
	await _stage(Vector3(5,0.8,7),0.0)
	_key(KEY_W,true)
	for i in range(70):await physics_frame
	_key(KEY_A,true)
	for i in range(20):await physics_frame
	_key(KEY_A,false)
	for i in range(30):await physics_frame
	_key(KEY_W,false)
	var snapshot:=_exact_contacts()
	snapshot["label"]="edge_transition/left_turn_from_bare_base_into_road"
	snapshot["category"]="edge_transition"
	snapshot["limit_m"]=0.062
	snapshot["limitation"]="Rigid four-point visual support crossing the non-coplanar bare terrain and 6cm alpha-faded road layer. Full-triangle gaps are reported; this does not claim exact four-wheel contact or model independent suspension."
	samples.append(snapshot)
	check(game.truck.is_on_floor(),"edge_transition remains physically grounded")
	for wheel:Dictionary in snapshot.wheels:
		check(wheel.rays>0 and absf(wheel.min_visible_gap_m)<=0.062,"edge_transition %s full-triangle gap %.4fm bounded by 6cm layer + 2mm geometry"%[wheel.name,wheel.min_visible_gap_m])
	game.set_physics_process(false)

func _partial_ledge()->void:
	# A supported body may straddle the end of a platform. Four-wheel support
	# must reject the distant terrain underneath the unsupported outer wheel.
	synthetic_floor.rotation=Vector3.ZERO
	await physics_frame
	await _stage(Vector3(964.5,152,100),0.0)
	game.set_physics_process(false)
	check(game.truck.is_on_floor(),"ledge fixture still has physical body support")
	check(not game.vehicle_support_valid,"missing outer wheel support rejects visual grounding")
	check(absf(visual.position.y)<0.001,"ledge visual does not stretch down to distant terrain")
	samples.append({"label":"partial_ledge","body_on_floor":game.truck.is_on_floor(),"support_valid":game.vehicle_support_valid,"visual_offset_y":visual.position.y})

func _airborne()->void:
	game.set_physics_process(false)
	game.truck.position+=Vector3.UP*5.0
	game.truck.velocity=Vector3.UP
	await physics_frame
	game.truck.move_and_slide()
	check(not game.truck.is_on_floor(),"lifted fixture is truly airborne in physics")
	var body_transform:Transform3D=game.truck.global_transform
	for i in range(90):game._update_vehicle_grounding(1.0/60.0)
	check(not game.vehicle_support_valid,"airborne body rejects ground support")
	check(absf(visual.position.y)<0.001 and visual.quaternion.angle_to(Quaternion.IDENTITY)<0.001,"airborne visual returns to neutral without ground attraction")
	check(game.truck.global_transform==body_transform,"airborne grounding never moves body toward terrain")
	samples.append({"label":"airborne","body_unchanged":game.truck.global_transform==body_transform,"visual_offset_y":visual.position.y,"support_valid":game.vehicle_support_valid})

func _finish_test()->void:
	_key(KEY_W,false);_key(KEY_A,false);_key(KEY_D,false)
	report["checks"]=checks
	report["passed"]=checks-failures.size()
	report["failures"]=failures
	report["samples"]=samples
	report["formal_save_sha256_before"]=formal_hash
	report["formal_save_sha256_after"]=_hash(formal_path)
	var output:=FileAccess.open("res://../evidence/vehicle-grounding-test-v019.json",FileAccess.WRITE)
	if output:output.store_string(JSON.stringify(report,"\t"));output.close()
	print("VEHICLE_GROUNDING_TEST ",JSON.stringify({"checks":checks,"failures":failures,"samples":samples.size(),"formal_save_unchanged":formal_hash==_hash(formal_path)}))
	if is_instance_valid(game):game.started=false;game.queue_free()
	quit(0 if failures.is_empty() else 1)
