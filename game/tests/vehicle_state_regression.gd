extends "res://tests/vehicle_state_review.gd"
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Actual main, headless only. The controlled wall tests camera obstruction;
## no native visual/performance claim, no formal save read or write.
var checks:=0
var failures:Array[String]=[]

func check(ok:bool,message:String)->void:
	checks+=1
	if not ok:failures.append(message);printerr("VEHICLE_STATE_FAIL: ",message)

func _run()->void:
	formal_path=ProjectSettings.globalize_path("res://../saves/slot1.json")
	original_save_hash=_hash(formal_path)
	observations={"main_sha256":_hash("res://scripts/main.gd"),"method":"Actual main physics/input callbacks with positioned fixtures; headless fixed 60 Hz, no native visual or performance claim"}
	game=load("res://main.tscn").instantiate()
	root.add_child(game);game.save_path=""
	while not game.ready_world:await process_frame
	game.set_process(false);game.set_physics_process(false)
	game.verification=true;game.save_path="";game.window_focused=true
	Engine.max_fps=0
	LegacyFixture.start_game(game)
	game.driving=true;game.player.collision_layer=0;game.player.collision_mask=0
	game.deployed=true;game.deployment=0.2
	game.car_visual.update_visual(0,0,0,0.2,game.sim.state.upgrades)
	var hinge:float=game.car_visual._table_hinge.rotation.z
	var elapsed:float=game.sim.state.elapsed
	game._show_pause()
	game.set_physics_process(true)
	for i in range(90):await physics_frame
	game.set_physics_process(false)
	check(is_equal_approx(game.deployment,0.2),"pause freezes deployment progress")
	check(is_equal_approx(game.car_visual._table_hinge.rotation.z,hinge),"pause freezes platform transform")
	check(game.sim.state.elapsed==elapsed,"pause freezes survival clock")
	game.sim.state.vehicle.mobility=50.0
	var kits:int=game.sim.state.repair_kits
	_tap(KEY_H)
	check(game.sim.state.repair_kits==kits and game.sim.state.vehicle.mobility==50.0,"pause ignores emergency repair shortcut")
	game.deployed=false;_tap(KEY_X)
	check(not game.deployed,"pause ignores deployment shortcut")
	game._close_panel();game.build_mode=true;game.driving=false
	game.player.position=game.truck.position+Vector3(2,0,0)
	game.deployed=true;game.deployment=0.2
	game.set_physics_process(true)
	for i in range(90):await physics_frame
	game.set_physics_process(false)
	check(is_equal_approx(game.deployment,0.2),"building freezes deployment progress")
	check(is_equal_approx(game.car_visual._table_hinge.rotation.z,hinge),"building freezes platform transform")
	check(game.sim.state.elapsed==elapsed,"building freezes survival clock")
	game.deployed=false;_tap(KEY_X)
	check(not game.deployed,"building ignores deployment shortcut")
	_tap(KEY_H)
	observations["build_repair"]={"kits_before":kits,"kits_after":game.sim.state.repair_kits,"mobility_before":50.0,"mobility_after":game.sim.state.vehicle.mobility}
	check(game.sim.state.repair_kits==kits and game.sim.state.vehicle.mobility==50.0,"building ignores emergency repair shortcut")
	game.build_mode=false
	_tap(KEY_X)
	check(game.deployed,"normal near-vehicle deployment shortcut still works")
	game.set_physics_process(true)
	for i in range(120):await physics_frame
	game.set_physics_process(false)
	check(game.deployment>0.99 and absf(game.car_visual._table_hinge.rotation.z)<0.001,"deployment resumes and reaches full extension")
	check(game.sim.state.elapsed>elapsed+1.5,"normal survival clock resumes")
	_tap(KEY_X)
	check(not game.deployed,"normal stow shortcut still works")
	game.set_physics_process(true)
	for i in range(120):await physics_frame
	game.set_physics_process(false)
	check(game.deployment<0.01 and absf(game.car_visual._table_hinge.rotation.z-PI*0.5)<0.001,"normal stow completes")
	await _test_cameras()
	check(original_save_hash==_hash(formal_path),"formal save SHA256 unchanged")
	check(observations.main_sha256==_hash("res://scripts/main.gd"),"main source remained stable during test")
	observations["checks"]=checks;observations["failures"]=failures
	observations["formal_save_before"]=original_save_hash;observations["formal_save_after"]=_hash(formal_path)
	var output:=FileAccess.open("res://../evidence/vehicle-state-regression-v019.json",FileAccess.WRITE)
	output.store_string(JSON.stringify(observations,"\t"));output.close()
	print("VEHICLE_STATE_REGRESSION ",JSON.stringify({"checks":checks,"failures":failures,"build_repair":observations.build_repair,"cameras":observations.cameras}))
	game.started=false;game.queue_free()
	quit(0 if failures.is_empty() else 1)

func _test_cameras()->void:
	LegacyFixture.start_game(game);game.driving=true
	game.player.collision_layer=0;game.player.collision_mask=0
	game.car_pitch=-0.24
	game.truck.position=Vector3(30,0,30);game.truck.rotation=Vector3.ZERO
	game.truck.reset_physics_interpolation()
	await physics_frame
	var results:Array=[]
	for angles:Vector2 in [Vector2(0,0),Vector2(0,PI),Vector2(PI/4,PI/4),Vector2(-PI/4,-PI/4)]:
		game.car_orbit=angles.x
		var direction:=Basis(Vector3.UP,angles.x)*Vector3.BACK
		var wall:=StaticBody3D.new();wall.name="CameraRegressionWall"
		game.add_child(wall)
		wall.position=game.truck.position+direction*3.0+Vector3.UP*3.0
		wall.rotation.y=angles.y
		var collision:=CollisionShape3D.new();var box:=BoxShape3D.new()
		box.size=Vector3(8,6,0.3);collision.shape=box;wall.add_child(collision)
		await physics_frame
		game.camera.position=game.truck.position+direction*7.6+Vector3.UP*4.36
		var blocked:=0
		for i in range(60):
			game._update_camera(1.0/60.0)
			var query:=PhysicsRayQueryParameters3D.create(game.truck.position+Vector3(0,1.5,0),game.camera.position)
			query.exclude=[game.truck.get_rid(),game.player.get_rid()]
			var hit:Dictionary=game.get_world_3d().direct_space_state.intersect_ray(query)
			if not hit.is_empty() and hit.collider==wall:blocked+=1
		check(blocked==0,"camera resolves inward occlusion every frame, orbit %.3f wall %.3f"%[angles.x,angles.y])
		results.append({"orbit":angles.x,"wall_yaw":angles.y,"checked_frames":60,"blocked_frames":blocked})
		wall.queue_free();await physics_frame
	game.car_orbit=0
	var desired:Vector3=game.truck.position+Vector3(0,4.36,7.6)
	game.camera.position=game.truck.position+Vector3(0,3.0,4.0)
	var start_distance:float=game.camera.position.distance_to(desired)
	game._update_camera(1.0/60.0)
	var after_distance:float=game.camera.position.distance_to(desired)
	check(after_distance>0.1 and after_distance<start_distance,"unobstructed outward camera motion retains smoothing")
	observations["cameras"]=results
	observations["unobstructed_camera"]={"distance_before":start_distance,"distance_after_one_frame":after_distance}
