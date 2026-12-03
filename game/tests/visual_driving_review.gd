extends "res://tests/driving_route_test.gd"
## Private non-input desktop only. Real process/physics, synthetic in-engine keys.
## Two independent runs use the same route; only the initial weather clock differs.
const Weather = preload("res://scripts/weather_model.gd")
const DRIVE_SECONDS := 16.0
const WARMUP_SECONDS := 2.0
var output_dir := ""
var phase := "clear"
var review_size := Vector2i(1280,720)
var run_report: Dictionary = {}
var lifetime_frames: Array[Dictionary] = []
var sampling_phase := "startup"
var lifecycle_start_us := 0
var lifecycle_previous_us := 0
var peak_static_bytes := 0.0
var peak_video_bytes := 0.0
var peak_texture_bytes := 0.0
var peak_buffer_bytes := 0.0
const DIAGNOSTICS := ["", "no-pendant-shadow", "no-terrain-detail", "no-foliage", "no-aa", "no-sun-shadow"]
const COST_COLUMNS := ["elapsed_seconds", "draw_calls", "primitives", "process_ms", "physics_ms"]
var diagnostic := ""
var diagnostic_effects: Dictionary = {}

func _sample_lifetime_frame() -> void:
	var now := Time.get_ticks_usec()
	lifetime_frames.append({"seconds":(now-lifecycle_start_us)/1000000.0,"frame_ms":(now-lifecycle_previous_us)/1000.0,"phase":sampling_phase})
	lifecycle_previous_us = now
	peak_static_bytes = maxf(peak_static_bytes,Performance.get_monitor(Performance.MEMORY_STATIC))
	peak_video_bytes = maxf(peak_video_bytes,Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))
	peak_texture_bytes = maxf(peak_texture_bytes,Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED))
	peak_buffer_bytes = maxf(peak_buffer_bytes,Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED))

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):output_dir=arg.trim_prefix("--output-dir=")
		if arg.begins_with("--weather-state="):phase=arg.trim_prefix("--weather-state=")
		if arg=="--review-resolution=1920x1080":review_size=Vector2i(1920,1080)
		elif arg.begins_with("--review-resolution=") and arg!="--review-resolution=1280x720":quit(2);return
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not phase in ["clear","storm"] or not OS.get_cmdline_user_args().has("--remote-preview"):
		quit(2)
		return
	diagnostic=OS.get_environment("HAVEN_RENDER_DIAGNOSTIC")
	if not diagnostic in DIAGNOSTICS:
		check(false,"unknown render diagnostic is rejected: "+diagnostic)
		_finish_review(false)
		return
	var process_report := FileAccess.open(output_dir.path_join("native-process.json"),FileAccess.WRITE)
	process_report.store_string(JSON.stringify({"process_id":OS.get_process_id(),"executable_path":OS.get_executable_path()}))
	process_report.close()
	check(DisplayServer.get_name()!="headless","native window renderer required")
	check(not OS.get_cmdline_args().has("--fixed-fps"),"no artificial fixed-fps timing")
	check(is_equal_approx(Engine.time_scale,1.0),"real-time scale")
	if not failures.is_empty():
		_finish_review(false)
		return
	# Preserve production GUI/unhandled dispatch so synthetic E/X traverse the same
	# input path. Isolation is provided by the launcher's non-input desktop.
	lifecycle_start_us = Time.get_ticks_usec()
	lifecycle_previous_us = lifecycle_start_us
	process_frame.connect(_sample_lifetime_frame)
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
	DisplayServer.window_set_size(review_size)
	root.size=review_size
	# Keep the production canvas scaling; only the physical window changes.
	# A disabled scale would make 1080p HUD measurements unlike actual play.
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size=Vector2i(ProjectSettings.get_setting("display/window/size/viewport_width"),ProjectSettings.get_setting("display/window/size/viewport_height"))
	check(DisplayServer.window_get_size()==review_size and root.size==review_size,"actual native window and viewport match requested resolution")
	game._new_game()
	# Explicit test-only A/B; never read by production scripts or launchers.
	_apply_render_diagnostic()
	if not failures.is_empty():
		_finish_review(false)
		return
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
	sampling_phase = "walk_to_vehicle"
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
	sampling_phase = "first_enter_vehicle"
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
	var cost_samples:Array=[]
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
		sampling_phase = "drive_warmup" if elapsed<WARMUP_SECONDS else "drive"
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
			sampling_phase = "first_deploy"
			tap(KEY_X)
		if elapsed>=5.8 and elapsed<8.0 and game.deployment>0.99 and game.speed>1.0:saw_deploy=true
		if elapsed>=8.0 and not started_stow:
			started_stow=true
			sampling_phase = "first_stow"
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
				cost_samples.append(_runtime_cost_sample(elapsed))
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
	var avatar:Dictionary=game.player_visual.debug_snapshot()
	check(bool(avatar.loaded) and bool(avatar.driving) and game.player_visual.is_visible_in_tree(),"production render loop keeps the visible driver seated throughout driving")
	check(int(avatar.model_instances)==1,"driving retains exactly one character model")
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
	run_report["runtime_costs"]=_summarize_runtime_costs(cost_samples)
	run_report["slow_frames"]=slow_frames
	run_report["weather_clock_advanced_seconds"]=game.weather_visual._clock-start_weather_clock
	run_report["frame_times_ms_sorted"]=frame_times
	await RenderingServer.frame_post_draw
	var screenshot:=root.get_texture().get_image()
	check(not screenshot.is_empty(),"native driving screenshot is nonempty")
	run_report["resolution"]=[root.size.x,root.size.y]
	run_report["requested_resolution"]=[review_size.x,review_size.y]
	run_report["screenshot_resolution"]=[screenshot.get_width(),screenshot.get_height()]
	run_report["content_scale_size"]=[root.content_scale_size.x,root.content_scale_size.y]
	run_report["production_canvas_scaling"]=root.content_scale_mode==Window.CONTENT_SCALE_MODE_CANVAS_ITEMS and root.content_scale_size==Vector2i(1440,810)
	check(screenshot.get_size()==review_size,"rendered screenshot has requested native pixels")
	check(bool(run_report.production_canvas_scaling),"shipping canvas scaling retained while 3D renders at native pixels")
	if not screenshot.is_empty():check(screenshot.save_png(output_dir.path_join("driving-"+phase+".png"))==OK,"native screenshot saved")
	_finish_review(true)

func _finish_review(completed:bool) -> void:
	release_controls()
	if process_frame.is_connected(_sample_lifetime_frame):process_frame.disconnect(_sample_lifetime_frame)
	var all_max := 0.0
	var all_over_33 := 0
	var all_over_50 := 0
	var phase_max: Dictionary = {}
	for item in lifetime_frames:
		all_max = maxf(all_max,float(item.frame_ms))
		if float(item.frame_ms)>33.34: all_over_33 += 1
		if float(item.frame_ms)>50.0: all_over_50 += 1
		phase_max[item.phase] = maxf(float(phase_max.get(item.phase,0)),float(item.frame_ms))
	run_report["lifecycle_frames"] = lifetime_frames
	run_report["lifecycle_max_ms"] = all_max
	run_report["lifecycle_over_33ms"] = all_over_33
	run_report["lifecycle_over_50ms"] = all_over_50
	run_report["lifecycle_phase_max_ms"] = phase_max
	run_report["peak_godot_static_bytes"] = peak_static_bytes
	run_report["peak_render_video_bytes"] = peak_video_bytes
	run_report["peak_render_texture_bytes"] = peak_texture_bytes
	run_report["peak_render_buffer_bytes"] = peak_buffer_bytes
	run_report["memory_scope"] = "Godot monitor counters, not OS process RSS or guaranteed dedicated VRAM; zero means unavailable/zero counter, not zero allocation. Process peak memory sampled by launcher."
	run_report["diagnostic"]=diagnostic
	run_report["diagnostic_only"]=not diagnostic.is_empty()
	run_report["production_acceptance_eligible"]=diagnostic.is_empty()
	run_report["diagnostic_effects"]=diagnostic_effects
	if not diagnostic.is_empty():
		run_report["production_acceptance"]=false
		run_report["diagnostic_scope"]="Test-only render ablation. Gameplay checks may pass with missing visual features; this run is not production visual/performance acceptance. Compare against an empty-diagnostic run at the same source hashes, resolution and weather."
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

func _apply_render_diagnostic() -> void:
	# The empty/default path must retain the original 44 acceptance checks.
	if diagnostic.is_empty():return
	if not diagnostic in DIAGNOSTICS:
		check(false,"unknown render diagnostic is rejected: "+diagnostic)
		return
	diagnostic_effects={"mode":diagnostic,"applied":false,"affected_count":0}
	match diagnostic:
		"no-terrain-detail":
			var original:=game.world._terrain_material as ShaderMaterial
			check(original!=null and original.shader!=null,"terrain diagnostic has the actual production shader")
			if original==null or original.shader==null:return
			var source:=original.shader.code
			var replacement:=_without_terrain_detail(source)
			check(not replacement.is_empty(),"terrain detail diagnostic matches exactly one known detail branch")
			if replacement.is_empty():return
			var material:=original.duplicate() as ShaderMaterial
			material.shader=Shader.new()
			material.shader.code=replacement
			var affected:=0
			for node:MeshInstance3D in game.world.find_children("*","MeshInstance3D",true,false):
				if node.material_override==original:
					node.material_override=material
					affected+=1
			diagnostic_effects.merge({"affected_count":affected,"applied":affected>0,"original_shader_sha256":source.sha256_text(),"diagnostic_shader_sha256":replacement.sha256_text(),"scope":"Only the near forest_detail normal/roughness branch is disabled. Base albedo, frost/moss/gravel calculations, lighting, terrain geometry and collision remain. Material and shader are copied in this test process."},true)
			check(affected>0,"terrain detail diagnostic changes actual terrain render instances")
		"no-foliage":
			var categories:Dictionary={}
			var examples:Array[String]=[]
			var affected:=0
			var instances:=0
			for node:MultiMeshInstance3D in game.world.find_children("*","MultiMeshInstance3D",true,false):
				var category:=_foliage_category(str(node.name))
				if category.is_empty() or not node.visible:continue
				node.visible=false
				affected+=1
				categories[category]=int(categories.get(category,0))+1
				if node.multimesh!=null:instances+=node.multimesh.instance_count
				if examples.size()<12:examples.append(str(node.name))
			diagnostic_effects.merge({"affected_count":affected,"applied":affected>0,"render_instance_slots_hidden":instances,"node_categories":categories,"node_examples":examples,"scope":"Hide complete tree and groundcover render groups, including trunks, crowns, grass, herbs and scrub. Physics bodies, rocks, roads, source meshes and scene nodes remain. Instance count includes all mutually exclusive pine LOD slots, not unique visible plants."},true)
			check(affected>0,"foliage diagnostic hides actual vegetation render groups")
		"no-aa":
			var before:Dictionary={"msaa_3d":root.msaa_3d,"screen_space_aa":root.screen_space_aa,"use_taa":root.use_taa}
			root.msaa_3d=Viewport.MSAA_DISABLED
			root.screen_space_aa=Viewport.SCREEN_SPACE_AA_DISABLED
			root.use_taa=false
			var after:Dictionary={"msaa_3d":root.msaa_3d,"screen_space_aa":root.screen_space_aa,"use_taa":root.use_taa}
			var affected:=0
			for setting:String in before:
				if before[setting]!=after[setting]:affected+=1
			diagnostic_effects.merge({"before":before,"after":after,"affected_count":affected,"applied":affected>0,"scope":"Current native viewport AA only. Native resolution, production canvas scaling, FPS cap and VSync remain unchanged."},true)
			check(affected>0,"AA diagnostic disables at least one enabled viewport AA mode")
		"no-sun-shadow", "no-pendant-shadow":
			var light:Light3D=game.world._sun if diagnostic=="no-sun-shadow" else game.world.get_node_or_null("HearthHouse/RoomPendant")
			check(light!=null,"shadow diagnostic resolves the actual production light")
			if light==null:return
			var before:bool=light.shadow_enabled
			light.shadow_enabled=false
			diagnostic_effects.merge({"light_path":str(light.get_path()),"shadow_before":before,"shadow_after":light.shadow_enabled,"affected_count":1 if before else 0,"applied":before,"scope":"Disable this light's shadows only; light energy, color, direction, ambient lighting and all geometry remain."},true)
			check(before,"shadow diagnostic changes an enabled shadow, not a silent no-op")

static func _without_terrain_detail(source:String) -> String:
	# Reject source drift rather than silently measuring an unrelated shader path.
	if not source.contains("texture(forest_detail,") or not source.contains("if(near_detail>0.01)"):return ""
	var declaration:=RegEx.new()
	if declaration.compile("float\\s+near_detail\\s*=\\s*[^;]+;")!=OK:return ""
	if declaration.search_all(source).size()!=1:return ""
	return declaration.sub(source,"float near_detail=0.0;",false)

static func _foliage_category(node_name:String) -> String:
	if node_name.begins_with("PineLOD_") or node_name.begins_with("home_pines_") or node_name.ends_with("_pine"):return "pine"
	if node_name.ends_with("_birch"):return "birch"
	if node_name=="home_grass" or node_name=="YardDryGrass":return "grass"
	if node_name.begins_with("WoodlandFloor_"):return "groundcover"
	return ""

func _runtime_cost_sample(elapsed:float) -> Array:
	return [elapsed,Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),Performance.get_monitor(Performance.TIME_PROCESS)*1000.0,Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)*1000.0]

static func _summarize_runtime_costs(samples:Array) -> Dictionary:
	var result:Dictionary={"sample_count":samples.size(),"sample_every_process_frames":6,"warmup_seconds_excluded":WARMUP_SECONDS,"columns":COST_COLUMNS,"samples":samples,"scope":"Snapshots of the last available engine Performance counters every sixth post-warmup process frame. Process/physics monitors are not GPU timings; do not add them together or equate sampled maxima with all-frame maxima. Native render counters include the engine's rendered work, not source asset triangle budgets. Zero counters can mean unavailable."}
	var metrics:Dictionary={}
	for column:int in range(1,COST_COLUMNS.size()):
		var values:Array[float]=[]
		var total:=0.0
		for row:Array in samples:
			var value:=float(row[column])
			values.append(value)
			total+=value
		values.sort()
		var count:=values.size()
		metrics[COST_COLUMNS[column]]={"count":count,"mean":total/count if count else 0.0,"min":values[0] if count else 0.0,"p50":values[count/2] if count else 0.0,"p95":values[mini(count-1,int(count*0.95))] if count else 0.0,"max":values[-1] if count else 0.0,"observed_nonzero":not values.is_empty() and values[-1]>0.0}
	result["metrics"]=metrics
	return result
