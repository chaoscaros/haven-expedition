extends "res://tests/driving_route_test.gd"
## Private non-input desktop only. Real process/physics, synthetic in-engine keys.
## Two independent runs use the same route; only the initial weather clock differs.
const Weather = preload("res://scripts/weather_model.gd")
const DRIVE_SECONDS := 16.0
const WARMUP_SECONDS := 2.0
var output_dir := ""
var phase := "clear"
var run_report: Dictionary = {}

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):output_dir=arg.trim_prefix("--output-dir=")
		if arg.begins_with("--weather-state="):phase=arg.trim_prefix("--weather-state=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not phase in ["clear","storm"] or not OS.get_cmdline_user_args().has("--remote-preview"):
		quit(2)
		return
	check(DisplayServer.get_name()!="headless","native window renderer required")
	check(not OS.get_cmdline_args().has("--fixed-fps"),"no artificial fixed-fps timing")
	check(is_equal_approx(Engine.time_scale,1.0),"real-time scale")
	if not failures.is_empty():
		_finish_review(false)
		return
	# Preserve production GUI/unhandled dispatch so synthetic E/X traverse the same
	# input path. Isolation is provided by the launcher's non-input desktop.
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	var load_deadline := Time.get_ticks_msec()+10000
	while not game.ready_world and Time.get_ticks_msec()<load_deadline:await process_frame
	check(game.ready_world,"actual main scene finished loading")
	if not game.ready_world:
		_finish_review(false)
		return
	check(game.remote_preview and game.save_path.is_empty(),"preview has no player save path")
	game.verification=true # Suppress persistence; production process and physics remain enabled.
	game.window_focused=true # Logical focus fixture: the private desktop is never made active.
	root.size=Vector2i(1280,720)
	root.content_scale_size=Vector2i(1280,720)
	game._new_game()
	# Explicit test-only A/B; never read by production scripts or launchers.
	var diagnostic:=OS.get_environment("HAVEN_RENDER_DIAGNOSTIC")
	if diagnostic=="no-pendant-shadow":game.world.get_node("HearthHouse/RoomPendant").shadow_enabled=false
	run_report["diagnostic"]=diagnostic
	game.sim.state.elapsed=550.0 if phase=="storm" else 0.0
	check(Engine.max_fps==60,"production 60 FPS cap retained")
	check(Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"cursor remains free")
	for code in [KEY_W,KEY_A,KEY_D,KEY_SPACE]:
		key(code,true)
		check(Input.is_physical_key_pressed(code),"synthetic physical key press %d"%code)
		key(code,false)
		check(not Input.is_physical_key_pressed(code),"synthetic physical key release %d"%code)
	if not failures.is_empty():
		_finish_review(false)
		return
	var walk_start:Vector3=game.player.position
	var walk_deadline:=Time.get_ticks_msec()+4500
	while Time.get_ticks_msec()<walk_deadline:
		var offset:Vector3=game.truck.position-game.player.position
		offset.y=0
		if offset.length()<2.8:break
		game.yaw=atan2(-offset.x,-offset.z)
		key(KEY_W,true)
		await physics_frame
	release_controls()
	check(game.player.position.distance_to(walk_start)>4.0,"continuous walking from actual spawn")
	game._update_interaction()
	check(game.nearest=="vehicle","walk reached the actual truck interaction")
	tap(KEY_E)
	await physics_frame
	check(game.driving,"synthetic E entered vehicle")
	if not failures.is_empty():
		_finish_review(false)
		return
	check(game.preview_deadline_msec-Time.get_ticks_msec()>=18000,"enough preview time remains for a complete drive")
	if not failures.is_empty():
		_finish_review(false)
		return
	await _sample_drive()

func _sample_drive() -> void:
	var points:Array[Vector3]=[Vector3(0,0,-30)]
	for i in range(1,game.world._roads[0].size()-1):points.append(game.world._roads[0][i])
	var path:=dense_path(points)
	var index:=1
	var frame_times:Array[float]=[]
	var samples:Array=[]
	var slow_frames:Array=[]
	var start_us:=Time.get_ticks_usec()
	var previous_us:=start_us
	var start_physics_frame:=Engine.get_physics_frames()
	var start_render_frame:=Engine.get_frames_drawn()
	var start_weather_clock:float=game.weather_visual._clock
	var start_elapsed:float=game.sim.state.elapsed
	var start_fuel:float=game.sim.state.fuel
	var last_position:Vector3=game.truck.position
	var last_camera:Vector3=game.camera.position
	var distance:=0.0
	var max_step:=0.0
	var max_camera_step:=0.0
	var maximum_steer:=0.0
	var started_deploy:=false
	var started_stow:=false
	var saw_deploy:=false
	var saw_stow:=false
	var focus_valid:=true
	var cursor_free:=true
	var node_count_start:=root.get_tree().get_node_count()
	var inventory_before:=inventory_snapshot()
	while (Time.get_ticks_usec()-start_us)/1000000.0<DRIVE_SECONDS:
		var elapsed:float=(Time.get_ticks_usec()-start_us)/1000000.0
		var pos:Vector3=game.truck.position
		while index<path.size()-1 and flat_distance(pos,path[index])<7.5:index+=1
		var target:Vector3=path[index]
		var heading:=atan2(-(target.x-pos.x),-(target.z-pos.z))
		var error:=wrapf(heading-game.truck.rotation.y,-PI,PI)
		var prediction:float=error-float(game.steer)*0.13
		key(KEY_A,prediction>0.025)
		key(KEY_D,prediction< -0.025)
		var target_speed:=11.5 if absf(error)<0.14 else 7.0
		if absf(error)>0.4:target_speed=4.2
		key(KEY_W,game.speed<target_speed)
		key(KEY_SPACE,game.speed>target_speed+0.5)
		if elapsed>=4.0 and not started_deploy:
			started_deploy=true
			tap(KEY_X)
		if elapsed>=5.8 and elapsed<8.0 and game.deployment>0.99 and game.speed>1.0:saw_deploy=true
		if elapsed>=8.0 and not started_stow:
			started_stow=true
			tap(KEY_X)
		if elapsed>=10.0 and game.deployment<0.01 and game.speed>1.0:saw_stow=true
		await process_frame
		var now:=Time.get_ticks_usec()
		var frame_ms:float=(now-previous_us)/1000.0
		previous_us=now
		if frame_ms>33.34:
			slow_frames.append({"elapsed":elapsed,"frame_ms":frame_ms,"position":str(pos),"deployment":game.deployment,"camera_step":game.camera.position.distance_to(last_camera)})
		var step:float=game.truck.position.distance_to(last_position)
		distance+=step
		max_step=maxf(max_step,step)
		last_position=game.truck.position
		if elapsed>=WARMUP_SECONDS:
			frame_times.append(frame_ms)
			max_camera_step=maxf(max_camera_step,game.camera.position.distance_to(last_camera))
			if frame_times.size()%6==0:
				samples.append([elapsed,frame_ms,game.speed,game.steer,game.deployment,pos.x,pos.y,pos.z])
		last_camera=game.camera.position
		maximum_steer=maxf(maximum_steer,absf(game.steer))
		focus_valid=focus_valid and game.window_focused and not game.hud.modal.visible and not game.build_mode
		cursor_free=cursor_free and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE
	release_controls()
	var final_weather:Dictionary=Weather.sample(float(game.sim.state.elapsed))
	check(distance>80.0,"sample includes more than 80 metres actual driving")
	check(maximum_steer>0.5,"actual steering changes heading")
	check(saw_deploy and saw_stow,"full deployment and stow finish while moving")
	check(inventory_before==inventory_snapshot(),"driving and deployment preserve inventories")
	check(max_step<1.5,"no large vehicle reposition during sample")
	check(max_camera_step<1.5,"camera follows without a large post-warmup jump")
	check(focus_valid,"logical focus remained active with no pause menu")
	check(cursor_free,"no mouse capture during the entire drive")
	check(game.is_processing() and game.is_physics_processing(),"production frame and physics callbacks active")
	check(game.sim.state.elapsed-start_elapsed>DRIVE_SECONDS-1.0,"survival simulation advances in real time")
	check(game.weather_visual._clock-start_weather_clock>DRIVE_SECONDS-1.0,"weather animation clock advances with production simulation")
	check(Engine.get_frames_drawn()-start_render_frame>300,"native renderer drew more than 300 frames")
	check(game.sim.state.fuel<start_fuel,"real driving consumes fuel")
	check(final_weather.id==phase,"requested weather persists through sample")
	check(game.weather_visual._snow.multimesh.visible_instance_count>0,"world-space snow remains active during driving")
	check(root.get_tree().get_node_count()==node_count_start,"no scene node accumulation while driving")
	check(game.save_path.is_empty(),"save path remains empty")
	frame_times.sort()
	var count:=frame_times.size()
	var total_ms:=0.0
	var over_25:=0
	var over_33:=0
	for value in frame_times:
		total_ms+=value
		if value>25:over_25+=1
		if value>33.34:over_33+=1
	check(count>300,"at least 300 native frames were measured")
	run_report={"scene":"res://main.tscn","weather":phase,"renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),"resolution":[1280,720],"private_noninput_desktop":true,"synthetic_keys":true,"logical_focus_fixture":true,"physics_frozen":false,"save_path_empty":game.save_path.is_empty(),"scope":"One 16-second road segment with real CharacterBody motion; 2 seconds excluded warmup. Not a long session, physical input, RDP or 16GB hardware acceptance.","sample_count":count,"seconds_total":DRIVE_SECONDS,"warmup_seconds_excluded":WARMUP_SECONDS,"fps_cap":Engine.max_fps,"vsync_mode":DisplayServer.window_get_vsync_mode(),"time_scale":Engine.time_scale,"p50_ms":frame_times[int(count*0.50)] if count else 0,"p95_ms":frame_times[mini(count-1,int(count*0.95))] if count else 0,"p99_ms":frame_times[mini(count-1,int(count*0.99))] if count else 0,"max_ms":frame_times[-1] if count else 0,"mean_fps":1000.0*count/total_ms if total_ms>0 else 0,"frames_over_25_ms":over_25,"frames_over_33_ms":over_33,"distance_m":distance,"physics_frames":Engine.get_physics_frames()-start_physics_frame,"max_steer":maximum_steer,"max_vehicle_frame_step_m":max_step,"max_camera_frame_step_m":max_camera_step,"moving_deploy":saw_deploy,"moving_stow":saw_stow,"fuel_start":start_fuel,"fuel_end":game.sim.state.fuel,"snow_visible_count":game.weather_visual._snow.multimesh.visible_instance_count,"nodes_start":node_count_start,"nodes_end":root.get_tree().get_node_count(),"trace_columns":["elapsed_seconds","frame_ms","speed","steer","deployment","x","y","z"],"samples":samples}
	# The screenshot is after timing, so readback does not inflate sampled frames.
	run_report["rendered_frames"]=Engine.get_frames_drawn()-start_render_frame
	run_report["diagnostic"]=OS.get_environment("HAVEN_RENDER_DIAGNOSTIC")
	run_report["slow_frames"]=slow_frames
	run_report["weather_clock_advanced_seconds"]=game.weather_visual._clock-start_weather_clock
	run_report["frame_times_ms_sorted"]=frame_times
	await RenderingServer.frame_post_draw
	var screenshot:=root.get_texture().get_image()
	check(not screenshot.is_empty(),"native driving screenshot is nonempty")
	if not screenshot.is_empty():check(screenshot.save_png(output_dir.path_join("driving-"+phase+".png"))==OK,"native screenshot saved")
	_finish_review(true)

func _finish_review(completed:bool) -> void:
	release_controls()
	run_report["completed"]=completed
	run_report["checks"]=checks
	run_report["failures"]=failures
	var file:=FileAccess.open(output_dir.path_join("driving-render-review.json"),FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(run_report,"\t"))
		file.close()
	else:
		quit(4)
		return
	print("PRIVATE_DRIVING_RESULT ",JSON.stringify({"weather":phase,"completed":completed,"checks":checks,"failures":failures,"p95_ms":run_report.get("p95_ms",0),"distance_m":run_report.get("distance_m",0)}))
	if is_instance_valid(game):game.started=false
	quit(0 if completed and failures.is_empty() else 1)
