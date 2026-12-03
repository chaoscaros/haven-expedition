extends "res://tests/visual_baseline_review.gd"
## Every raw RGBA frame is an actual native rendered frame. Extract PNGs losslessly
## after exit, then preserve timestamps in VFR video; never interpolate or retime.
## Readback/disk-write overhead makes this motion reference, NOT a performance test.
var segment := "walk"
var frames: Array[Dictionary] = []
var events: Array[Dictionary] = []
var held_keys: Dictionary = {}
var fired: Dictionary = {}
var initial_player := Vector3.ZERO
var initial_truck := Vector3.ZERO
var distance_m := 0.0
var last_subject := Vector3.ZERO
var max_walk_speed := 0.0
var steer_min := 0.0
var steer_max := 0.0
var max_deployment := 0.0
var had_driver := false
var had_exit := false
var pause_snapshot: Dictionary = {}
var pause_frozen := true
var max_pitch_down := 0.0
var yaw_span := 0.0
var initial_yaw := 0.0
var low_turn_positive := 0.0
var low_turn_negative := 0.0
var low_turn_frames := 0
var low_stop_settled_frames := 0
var recording_start_us := 0
var raw_capture: FileAccess
const MotionMain = preload("res://tests/visual_motion_main.gd")

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="): output_dir = arg.trim_prefix("--output-dir=")
		if arg.begins_with("--motion-segment="): segment = arg.trim_prefix("--motion-segment=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not segment in ["walk","look","drive"] or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name() == "headless":
		quit(2)
		return
	check(not OS.get_cmdline_args().has("--fixed-fps"), "no artificial fixed-fps simulation")
	game = load("res://main.tscn").instantiate()
	game.set_script(MotionMain)
	game.review_full_body = segment != "look"
	root.add_child(game)
	while not game.ready_world: await process_frame
	game.verification = true
	game.window_focused = true
	root.size = Vector2i(1280,720)
	root.content_scale_size = Vector2i(1440,810)
	game._new_game()
	# Production process/physics remain enabled; 30 FPS recording cap is explicit.
	Engine.max_fps = 30
	house = game.world.get_node("HearthHouse")
	check(game.remote_preview and game.save_path.is_empty(), "preview avoids formal save")
	check(game.get_script().get_base_script().resource_path=="res://scripts/main.gd", "inspection subtype inherits production main")
	var subtype_source:String=FileAccess.get_file_as_string("res://tests/visual_motion_main.gd")
	check(subtype_source.count("func ")==1 and subtype_source.contains("func _update_player_visual("), "subtype overrides only the presentation callback; production process/physics/input/simulation retained")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "cursor remains visible")
	inspection = Camera3D.new()
	inspection.fov = 43.0
	game.add_child(inspection)
	if segment == "drive":
		game.player.position = game.truck.position + Vector3(2.7,0.3,0)
	else:
		# Initial position is a disclosed fixture; the captured movement is physical.
		game.player.position = Vector3(0,game.world.ground_height(0,-30)+0.4,-30)
	game.player.velocity = Vector3.ZERO
	game.player.reset_physics_interpolation()
	game.yaw = 0.0
	game.pitch = 0.0
	for tick in 35: await physics_frame
	game.sim.state.elapsed = 0.0
	game.world.apply_weather(0.0)
	initial_player = game.player.position
	initial_truck = game.truck.position
	last_subject = game.truck.position if segment == "drive" else game.player.position
	initial_yaw = game.yaw
	var seconds := 15.5 if segment == "drive" else 10.0
	check(game.preview_deadline_msec-Time.get_ticks_msec() > int((seconds+1.0)*1000), "complete clip fits preview and external watchdog")
	if not failures.is_empty():
		_finish(false)
		return
	DirAccess.make_dir_recursive_absolute(output_dir.path_join("frames"))
	raw_capture = FileAccess.open(output_dir.path_join("frames.rgba"),FileAccess.WRITE)
	if raw_capture == null:
		check(false,"raw native frame stream opens")
		_finish(false)
		return
	recording_start_us = Time.get_ticks_usec()
	var previous_us := recording_start_us
	# End after a rendered frame reaches the full clip duration. Raw disk I/O
	# after the previous capture must not silently truncate the final frames.
	while frames.is_empty() or float(frames[-1].timestamp_seconds) < seconds:
		var elapsed := (Time.get_ticks_usec()-recording_start_us)/1000000.0
		controls(elapsed)
		await process_frame
		await RenderingServer.frame_pre_draw
		compose_motion(elapsed)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var bitmap: Image = root.get_texture().get_image()
		var filename := "frames/frame-%05d.png" % frames.size()
		if bitmap == null or bitmap.is_empty():
			check(false,"native frame output failed")
			break
		bitmap.convert(Image.FORMAT_RGBA8)
		raw_capture.store_buffer(bitmap.get_data())
		if raw_capture.get_error() != OK:
			check(false,"raw native frame write failed")
			break
		var actor: Dictionary = game.player_visual.debug_snapshot()
		var subject: Vector3 = game.truck.position if segment == "drive" else game.player.position
		distance_m += subject.distance_to(last_subject)
		last_subject = subject
		max_walk_speed = maxf(max_walk_speed,Vector2(game.player.velocity.x,game.player.velocity.z).length())
		steer_min = minf(steer_min,game.steer)
		steer_max = maxf(steer_max,game.steer)
		max_deployment = maxf(max_deployment,game.deployment)
		max_pitch_down = minf(max_pitch_down,game.pitch)
		yaw_span = maxf(yaw_span,absf(game.yaw-initial_yaw))
		if segment == "look" and game.pitch <= -1.34 and not game.hud.modal.visible:
			if not frames.is_empty() and float(frames[-1].pitch) <= -1.34 and not bool(frames[-1].paused):
				var yaw_delta := wrapf(game.yaw-float(frames[-1].yaw),-PI,PI)
				low_turn_positive += maxf(0.0,yaw_delta)
				low_turn_negative += maxf(0.0,-yaw_delta)
				if absf(yaw_delta)>0.001:low_turn_frames+=1
			var contacts:Dictionary=actor.get("foot_contacts",{})
			if (elapsed>=6.2 and elapsed<6.6 or elapsed>=7.6 and elapsed<8.4) and bool(contacts.get("L",{}).get("stance",false)) and bool(contacts.get("R",{}).get("stance",false)):low_stop_settled_frames+=1
		if game.hud.modal.visible:
			var paused := {"phase":actor.phase,"breath_phase":actor.breath_phase,"elapsed":game.sim.state.elapsed,"deployment":game.deployment}
			if pause_snapshot.is_empty(): pause_snapshot = paused
			else: pause_frozen = pause_frozen and pause_snapshot == paused
		var active: Camera3D = root.get_camera_3d()
		frames.append({"index":frames.size(),"file":filename,"timestamp_seconds":(now-recording_start_us)/1000000.0,
			"interval_ms":(now-previous_us)/1000.0,"phase":actor.phase,"speed":actor.speed,"walk_cycle_hz":actor.get("walk_cycle_hz",0),
			"player":str(game.player.position),"truck":str(game.truck.position),"yaw":game.yaw,"pitch":game.pitch,
			"driving":game.driving,"steer":game.steer,"deployment":game.deployment,"paused":game.hud.modal.visible,
			"camera_position":str(active.global_position),"camera_rotation":str(active.global_rotation),"fov":active.fov,
			"inspection_camera":active==inspection,"sim_elapsed":game.sim.state.elapsed,
			"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
			"godot_static_bytes":Performance.get_monitor(Performance.MEMORY_STATIC)})
		if segment == "look":
			var contacts:Dictionary=actor.get("foot_contacts",{})
			frames[-1]["foot_contacts"]={}
			for side in ["L","R"]:
				var contact:Dictionary=contacts.get(side,{})
				frames[-1].foot_contacts[side]={"stance":contact.get("stance",false),"anchor":str(contact.get("anchor",Vector3.INF)),"target":str(contact.get("target",Vector3.INF)),"step_phase":contact.get("step_phase","")}
		previous_us = now
		if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
			check(false,"cursor visibility contract")
			break
	release_keys()
	check(frames.size() > 100,"more than one hundred successive rendered frames recorded")
	check(game.is_processing() and game.is_physics_processing(),"production process and physics active")
	check(game.save_path.is_empty(),"no save path after recording")
	if segment == "walk":
		check(max_walk_speed > 7.0 and distance_m > 25.0,"walk-run sequence contains real acceleration and displacement")
		check(Vector2(game.player.velocity.x,game.player.velocity.z).length()<0.01,"player actually stopped before clip ends")
		var observed_phases:Dictionary={}
		for sample in frames:
			if float(sample.timestamp_seconds)>2.2 and float(sample.timestamp_seconds)<3.8 and float(sample.speed)>4.4:observed_phases[roundi(float(sample.phase)*100)]=true
		check(observed_phases.size()>8,"steady walking advances through gait phases instead of resetting each frame")
	elif segment == "look":
		check(yaw_span>2.5,"in-engine keyboard look turns actual player yaw")
		check(max_pitch_down <= -1.349,"actual production camera reaches look-down limit")
		check(low_turn_positive>1.2 and low_turn_negative>2.3 and low_turn_frames>40,"actual first-person look-down contains substantial turns in both directions")
		check(low_stop_settled_frames>=5,"look-down stop visibly samples both feet returned to stance")
		check(not pause_snapshot.is_empty() and pause_frozen,"animation and simulation frozen throughout pause")
		check(not game.hud.modal.visible,"pause actually resumed")
	else:
		check(had_driver and had_exit and not game.driving,"actual enter and exit observed in continuous clip")
		check(steer_max>0.95 and steer_min< -0.95,"both steering directions observed")
		check(max_deployment>0.99 and game.deployment<0.01,"full deployment and stow observed")
		check(not pause_snapshot.is_empty() and pause_frozen and not game.hud.modal.visible,"pause and resume preserve animation state")
	_finish(true)

func set_key(code: Key, pressed: bool) -> void:
	if bool(held_keys.get(code,false)) == pressed: return
	held_keys[code] = pressed
	key(code,pressed)

func release_keys() -> void:
	for code in [KEY_W,KEY_S,KEY_A,KEY_D,KEY_SHIFT,KEY_SPACE,KEY_LEFT,KEY_RIGHT,KEY_UP,KEY_DOWN,KEY_E,KEY_X]:
		set_key(code,false)

func action(at: float, elapsed: float, label: String, code: Key = KEY_NONE) -> bool:
	if elapsed < at or fired.has(label): return false
	fired[label] = true
	events.append({"timestamp_seconds":elapsed,"action":label})
	if code != KEY_NONE:
		key(code,true)
		key(code,false)
	return true

func controls(t: float) -> void:
	if segment == "walk":
		set_key(KEY_W,t>=1.0 and t<7.5)
		set_key(KEY_SHIFT,t>=4.0 and t<6.5)
		for step in [[0.0,"idle"],[1.0,"start_walk"],[4.0,"transition_run"],[6.5,"transition_walk"],[7.5,"stop"]]: action(step[0],t,step[1])
	elif segment == "look":
		set_key(KEY_DOWN,t>=0.2 and t<1.6)
		set_key(KEY_RIGHT,t>=1.8 and t<4.2)
		set_key(KEY_LEFT,t>=4.7 and t<6.2)
		set_key(KEY_UP,t>=8.4 and t<9.5)
		for step in [[0.0,"idle_production_first_person"],[0.2,"look_down"],[1.8,"look_down_turn_right"],[4.2,"look_down_stop_first_turn"],[4.7,"look_down_turn_left"],[6.2,"look_down_stop_and_settle_feet"],[8.4,"look_up"]]: action(step[0],t,step[1])
		if action(6.6,t,"pause"):
			release_keys()
			game._show_pause()
		if action(7.6,t,"resume"): game._close_panel()
	else:
		if action(1.0,t,"enter_vehicle"):
			game._update_interaction()
			key(KEY_E,true)
			key(KEY_E,false)
			had_driver = game.driving
		set_key(KEY_W,t>=2.0 and t<5.8)
		set_key(KEY_A,t>=2.8 and t<3.8)
		set_key(KEY_D,t>=4.0 and t<5.1)
		set_key(KEY_SPACE,t>=5.8 and t<6.5)
		for step in [[2.0,"accelerate"],[2.8,"steer_left"],[4.0,"steer_right"],[5.8,"brake"],[6.0,"switch_to_mechanism_inspection"]]: action(step[0],t,step[1])
		action(6.5,t,"deploy",KEY_X)
		action(8.5,t,"stow",KEY_X)
		if action(10.5,t,"pause"):
			release_keys()
			game._show_pause()
		if action(11.7,t,"resume"): game._close_panel()
		if action(13.0,t,"exit_vehicle"):
			game._update_interaction()
			key(KEY_E,true)
			key(KEY_E,false)
			had_exit = not game.driving

func compose_motion(t: float) -> void:
	if segment == "look":
		game.camera.make_current()
		return
	inspection.make_current()
	if game.driving:
		if t<6.0:
			view_vehicle(Vector3(-0.8,1.96,-3.45),Vector3(-0.43,1.7,-1.0))
		else:
			inspection.global_position = game.car_visual.to_global(Vector3(5.7,3.2,-5.7))
			inspection.look_at(game.car_visual.to_global(Vector3(0,1.3,0)))
	else:
		var pose: Transform3D = game.player.get_global_transform_interpolated()
		inspection.global_position = pose.origin+Vector3(2.2,1.4,-3.3)
		inspection.look_at(pose.origin+Vector3(0,0.9,0))

func _finish(completed: bool) -> void:
	release_keys()
	if raw_capture:
		raw_capture.close()
	var report := {"completed":completed,"checks":checks,"failures":failures,"segment":segment,
		"version":ProjectSettings.get_setting("application/config/version"),"renderer":RenderingServer.get_current_rendering_method(),
		"adapter":RenderingServer.get_video_adapter_name(),"resolution":[1280,720],"content_scale":[1440,810],"recording_fps_cap":30,
		"frame_count":frames.size(),"frames":frames,"events":events,"distance_m":distance_m,"max_walk_speed":max_walk_speed,
		"steer_min":steer_min,"steer_max":steer_max,"max_deployment":max_deployment,"max_pitch_down":max_pitch_down,"yaw_span":yaw_span,
		"pause_frozen":pause_frozen,"initial_player":str(initial_player),"initial_truck":str(initial_truck),
		"look_down_turn":{"positive_radians":low_turn_positive,"negative_radians":low_turn_negative,"turn_frames":low_turn_frames,"stopped_both_feet_grounded_frames":low_stop_settled_frames},
		"raw_capture":{"file":"frames.rgba","pixel_format":"rgba","width":1280,"height":720,"bytes_per_frame":3686400,"expected_bytes":frames.size()*3686400,"png_files_require_lossless_extraction":true},
		"inspection_fixture":{"main_subtype":"res://tests/visual_motion_main.gd","production_main":"res://scripts/main.gd","overridden_methods":["_update_player_visual"],"full_body_mode":game.review_full_body,"visual_update_calls":game.review_visual_updates,"scope":"Production process/physics/input/simulation inherited. Only persistent show_full_body argument differs for walk/drive inspection. Look uses production first person throughout; no second update_actor call per frame."},
		"lighting":lighting_snapshot(),"weather":Weather.sample(float(game.sim.state.elapsed)),
		"scope":"Successive real native frames, production process/physics, synthetic in-engine input, initial position/logical focus fixture, test inspection camera. No OS input. Native readback and raw disk-write overhead is included; PNG extraction/encoding is offline. Not a performance benchmark or RDP/human-control acceptance.",
		"assembly":"Use per-frame timestamp intervals in ffconcat/VFR, without interpolation or generated frames. Captured pixels are unchanged.",
		"source_hashes":"launcher.json source_sha256/art_source_sha256 before and after"}
	var file := FileAccess.open(output_dir.path_join("motion-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	game.started = false
	print("MOTION_NATIVE_RESULT ",JSON.stringify({"completed":completed,"checks":checks,"failures":failures,"frames":frames.size(),"distance_m":distance_m}))
	quit(0 if completed and failures.is_empty() else 1)
