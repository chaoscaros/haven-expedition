extends SceneTree
## Read-only production review through actual main callbacks and in-engine keys.
## Positioned camera wall and damaged vehicle are explicit reproduction fixtures.
var game
var observations:Dictionary={}
var original_save_hash:=""
var formal_path:=""
var isolated_save:=""

func _initialize()->void:
	_run.call_deferred()

func _hash(path:String)->String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func _tap(code:int)->void:
	for pressed:bool in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=code;event.physical_keycode=code;event.pressed=pressed
		Input.parse_input_event(event);Input.flush_buffered_events()

func _run()->void:
	formal_path=ProjectSettings.globalize_path("res://../saves/slot1.json")
	original_save_hash=_hash(formal_path)
	isolated_save=ProjectSettings.globalize_path("res://../evidence/vehicle-state-review-v019-slot.json")
	observations["main_sha256"]=_hash("res://scripts/main.gd")
	observations["vehicle_sha256"]=_hash("res://scripts/vehicle_visual.gd")
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	game.save_path=""
	while not game.ready_world:await process_frame
	game.set_process(false);game.set_physics_process(false)
	game.verification=true;game.save_path=isolated_save;game.window_focused=true
	Engine.max_fps=0
	game._new_game()
	await physics_frame
	# Actual pause menu, no survival tick; deployment currently precedes this gate.
	game.driving=true;game.deployed=true;game.deployment=0.2
	game.car_visual.update_visual(0,0,0,game.deployment,game.sim.state.upgrades)
	game._show_pause()
	var elapsed_before:float=game.sim.state.elapsed
	var hinge_before:float=game.car_visual._table_hinge.rotation.z
	for i in range(90):game._physics_process(1.0/60.0)
	observations["paused_deployment"]={"modal":game.hud.modal_kind,"before":0.2,"after":game.deployment,"hinge_before":hinge_before,"hinge_after":game.car_visual._table_hinge.rotation.z,"elapsed_before":elapsed_before,"elapsed_after":game.sim.state.elapsed}
	# Normal event dispatch, while a paused driver has a legitimate damaged vehicle.
	game.sim.state.vehicle.mobility=50.0
	var kits_before:int=game.sim.state.repair_kits
	_tap(KEY_H)
	observations["paused_repair_key"]={"modal_visible":game.hud.modal.visible,"kits_before":kits_before,"kits_after":game.sim.state.repair_kits,"mobility_before":50.0,"mobility_after":game.sim.state.vehicle.mobility}
	# Construction also pauses survival and disallows E; X currently has a weaker gate.
	game._new_game();game.player.position=game.truck.position+Vector3(2,0,0)
	game.build_mode=true;game.deployed=false
	_tap(KEY_X)
	observations["build_deployment_key"]={"build_mode":game.build_mode,"deployed_after_X":game.deployed}
	# A saved driving session must not inherit an unrelated session's camera pose.
	game._new_game()
	game.sim.state["session"]={"player":[5,0.4,7],"truck":[5,0.4,7],"truck_yaw":0.0,"yaw":-0.08,"pitch":-0.06,"driving":true,"deployed":false}
	var save_ok:bool=game.sim.save_game(isolated_save)
	game.car_orbit=2.2;game.car_pitch=0.22
	game.car_visual.set_lights(true);game.car_visual.set_meta("lights_on",true)
	game._load()
	observations["load_transient_state"]={"isolated_save_ok":save_ok,"driving":game.driving,"orbit_after_load":game.car_orbit,"pitch_after_load":game.car_pitch,"lights_after_load":game.car_visual._lights_enabled,"save_has_orbit":game.sim.state.session.has("car_orbit")}
	game.compact_deployment=true
	game._new_game()
	observations["new_game_transient_state"]={"lights_on":game.car_visual._lights_enabled,"lights_metadata":game.car_visual.get_meta("lights_on",false),"orbit":game.car_orbit,"car_pitch":game.car_pitch,"compact_deployment":game.compact_deployment}
	await _camera_wall()
	observations["formal_save_before"] = original_save_hash
	observations["formal_save_after"] = _hash(formal_path)
	observations["formal_save_unchanged"] = original_save_hash==_hash(formal_path)
	observations["production_sources_unchanged"] = observations.main_sha256==_hash("res://scripts/main.gd") and observations.vehicle_sha256==_hash("res://scripts/vehicle_visual.gd")
	var output:=FileAccess.open("res://../evidence/vehicle-state-review-v019.json",FileAccess.WRITE)
	output.store_string(JSON.stringify(observations,"\t"));output.close()
	print("VEHICLE_STATE_REVIEW ",JSON.stringify(observations))
	game.started=false;game.queue_free()
	quit(0)

func _camera_wall()->void:
	game._new_game();game.driving=true
	game.car_orbit=0;game.car_pitch=-0.24
	game.player.collision_layer=0;game.player.collision_mask=0
	game.truck.position=Vector3(5,0,7);game.truck.rotation=Vector3.ZERO
	game.truck.reset_physics_interpolation()
	var wall:=StaticBody3D.new()
	wall.name="CameraOcclusionFixture"
	game.add_child(wall)
	wall.position=Vector3(5,3,10)
	var shape:=CollisionShape3D.new()
	var box:=BoxShape3D.new();box.size=Vector3(8,6,0.3)
	shape.shape=box;wall.add_child(shape)
	await physics_frame
	game.camera.position=Vector3(5,4.36,14.6)
	var history:Array=[]
	var blocked_frames:=0
	for i in range(60):
		game._update_camera(1.0/60.0)
		var query:=PhysicsRayQueryParameters3D.create(game.truck.position+Vector3(0,1.5,0),game.camera.position)
		query.exclude=[game.truck.get_rid(),game.player.get_rid()]
		var hit:Dictionary=game.get_world_3d().direct_space_state.intersect_ray(query)
		var blocked:bool=not hit.is_empty() and hit.collider==wall
		if blocked:blocked_frames+=1
		if i in [0,1,5,10,20,59]:history.append({"frame":i+1,"camera":[game.camera.position.x,game.camera.position.y,game.camera.position.z],"wall_between_camera_and_truck":blocked})
	observations["camera_obstruction"]={"fixture":"Existing wall between current orbit camera and truck, production target ray detects wall; tests inward occlusion resolution only","blocked_frames_after_resolution":blocked_frames,"blocked_seconds_at_60hz":float(blocked_frames)/60.0,"samples":history}
	wall.queue_free()
