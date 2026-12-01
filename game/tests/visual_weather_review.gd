extends SceneTree
## Actual production weather + map on the existing isolated non-input desktop.
## Frozen actor fixtures; weather animation advances per rendered frame.
const Weather=preload("res://scripts/weather_model.gd")
const CaptureGrounding=preload("res://tests/visual_capture_grounding.gd")
var capture_grounding=CaptureGrounding.new()
var game
var output_dir=""
var screenshots:Array=[]
var visual_time:=0.0

func _initialize()->void:_run.call_deferred()

func _run()->void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):output_dir=arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name()=="headless":
		quit(2)
		return
	root.gui_disable_input=true
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)
	while not game.ready_world:await process_frame
	if not game.remote_preview or not game.save_path.is_empty():
		quit(3)
		return
	game.verification=true
	game.set_process(false)
	game.set_physics_process(false)
	root.size=Vector2i(1280,720)
	root.content_scale_size=Vector2i(1280,720)
	Engine.max_fps=0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	game._new_game()
	await physics_frame
	await physics_frame
	compose(Vector3(-3,1.7,18),Vector3(-7,1.8,-10),0.0)
	if not await shot("clear-base","Clear base; pennant and small wind-driven snow volume animate."):return
	compose(Vector3(-3,1.7,18),Vector3(-7,1.8,-10),550.0)
	if not await shot("storm-base","Same production camera during storm, actual weather tint and animated snow."):return
	compose(Vector3(-14.5,1.70,-6.6),Vector3(-14.5,3.2,-2.0),550.0)
	if not game._sheltered_at(game.camera.global_position):
		printerr("PORCH_SHELTER_REVIEW_FAILED")
		quit(7)
		return
	if not await shot("storm-porch","Existing porch canopy now shelters the real camera during snow; no visual geometry changed."):return
	compose(Vector3(-65,1.70,21.5),Vector3(-65,3.7,26.0),550.0)
	if not game._sheltered_at(game.camera.global_position):
		printerr("RECOVERY_SHELTER_REVIEW_FAILED")
		quit(7)
		return
	if not await shot("storm-recovery-canopy","Existing recovery canopy now excludes foreground snow under its actual sloping roof."):return
	var a:Vector3=game.world.locations.A
	game.truck.position=a+Vector3(4,0.4,11)
	compose(a+Vector3(0,1.7,3),a+Vector3(1,1.1,-8),550.0)
	if not await shot("storm-shelter","Warehouse roof shelter; indoor camera hides foreground snow, cold still applies outside safe base."):return
	game.navigation_target="base"
	game._open_cursor()
	game._show_map()
	if not await shot("return-route","Actual route from truck at A to base, fuel and next weather transition."):return
	game._close_panel()
	game.truck.position=Vector3(500,30,-400)
	game._show_map()
	if not await shot("offroad-unknown","Unknown offroad access refuses a complete fuel estimate; known road portion only."):return
	var report={"scene":"res://main.tscn","renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),"resolution":[1280,720],"private_desktop":true,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"physics_frozen":true,"capture_grounding":"Manual bounded truck settling; gameplay processing stays disabled","weather_animated":true,"screenshots":screenshots,"scope":"Staged cameras and weather phases, actual weather animation with frame samples. Not driving, RDP or 16GB hardware acceptance."}
	var file=FileAccess.open(output_dir.path_join("weather-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	game.started=false
	print("WEATHER_VISUAL_REVIEW_COMPLETE ",screenshots.size())
	quit(0)

func compose(pos:Vector3,target:Vector3,elapsed:float)->void:
	game.sim.state.elapsed=elapsed
	visual_time=elapsed
	game.player.position=pos-Vector3(0,1.65,0)
	game.player.reset_physics_interpolation()
	game.camera.position=pos
	game.camera.look_at(target)
	# Processing is frozen in this fixture; apply the owner's weather lighting
	# explicitly so captured storm backgrounds match the requested simulation time.
	game.world.apply_weather(float(Weather.sample(elapsed).intensity))
	game.yaw=game.camera.rotation.y
	game.pitch=game.camera.rotation.x
	game._update_interaction()
	game._refresh_hud(0.0)
	game._update_waypoint()
	game.hud.clear_toast()

func frame()->void:
	visual_time+=1.0/60.0
	game.weather_visual.update_weather(Weather.sample(game.sim.state.elapsed),visual_time,1.0/60.0,game._sheltered_at(game.camera.global_position),game.hud.modal.visible or game.build_mode)
	await process_frame

func shot(label:String,description:String)->bool:
	var grounding:Dictionary=await capture_grounding.settle(game)
	if not grounding.ok:
		printerr("VISUAL_CAPTURE_GROUNDING_FAILED "+label+" "+JSON.stringify(grounding))
		quit(8)
		return false
	for n in 30:await frame()
	var before_flag:Transform3D=game.weather_visual._flag.multimesh.get_instance_transform(5)
	var samples:Array[float]=[]
	var previous=Time.get_ticks_usec()
	for n in 60:
		await frame()
		var now=Time.get_ticks_usec()
		samples.append((now-previous)/1000.0)
		previous=now
	await RenderingServer.frame_post_draw
	var bitmap=root.get_texture().get_image()
	if bitmap==null or bitmap.is_empty() or bitmap.save_png(output_dir.path_join(label+".png"))!=OK:
		quit(5)
		return false
	samples.sort()
	var flag_moved=not before_flag.is_equal_approx(game.weather_visual._flag.multimesh.get_instance_transform(5))
	var paused=game.hud.modal.visible or game.build_mode
	if flag_moved==paused:
		printerr("WEATHER_NATIVE_FLAG_PAUSE_CONTRACT_FAILED "+label)
		quit(6)
		return false
	screenshots.append({"label":label,"description":description,"staged":true,"grounding":grounding,"flag_moved":flag_moved,"modal_paused":paused,"p50_ms":samples[30],"p95_ms":samples[56],"sample_frames":60,"warmup_frames":30,"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)})
	return true
