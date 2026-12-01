extends SceneTree
## Native main + HUD compositions on a private desktop. No input or persistent saves.
const CaptureGrounding=preload("res://tests/visual_capture_grounding.gd")
var capture_grounding=CaptureGrounding.new()
var game
var output_dir := ""
var screenshots: Array[Dictionary] = []

func _initialize() -> void:
	call_deferred("_run")

func disable_player_input() -> void:
	root.gui_disable_input=true
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)

func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--output-dir="):output_dir=argument.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview"):
		printerr("GAME_VISUAL_REVIEW_REQUIRES_PRIVATE_PREVIEW_ARGUMENTS")
		quit(2)
		return
	if DisplayServer.get_name()=="headless":
		printerr("GAME_VISUAL_REVIEW_REQUIRES_NATIVE_RENDERER")
		quit(3)
		return
	root.gui_disable_input=true
	# Runtime load occurs only in the render run; --check-only never loads the world.
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	disable_player_input()
	while not game.ready_world:
		await process_frame
	if not game.remote_preview or not game.save_path.is_empty():
		printerr("GAME_VISUAL_REVIEW_SAVE_ISOLATION_FAILED")
		quit(4)
		return
	game.verification=true
	game.set_process(false)
	game.set_physics_process(false)
	disable_player_input()
	root.size=Vector2i(1280,720)
	root.content_scale_size=Vector2i(1280,720)
	Engine.max_fps=0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	game._new_game()
	disable_player_input()
	await physics_frame
	await physics_frame
	game._update_camera(1.0)
	game._update_interaction()
	game._refresh_hud(0.0)
	game._update_waypoint()
	if not await take_shot("game-initial","Production new-game player position, view direction, inventory and HUD.",false):return

	compose_view(Vector3(-14,1.7,2),Vector3(0,2.5,-28))
	game.hud.toast("画面构图检查：住所近景（固定机位，未执行玩家移动）。")
	if not await take_shot("game-home-close","Staged nearby house camera; production world, gameplay HUD and weather.",true):return
	compose_view(Vector3(-11,1.7,-8.9),Vector3(-14.3,1.25,-13.5))
	game.hud.clear_toast()
	if not await take_shot("game-home-interior","Staged eye-height interior; production shelter, lighting and furniture.",true):return

	compose_view(Vector3(9.4,2.15,2.2),Vector3(5,1.35,7))
	game.hud.clear_toast()
	if not await take_shot("game-vehicle-close","Staged eye-height vehicle inspection; production stowed vehicle and HUD, actual contact settling.",true):return

	var road_eye:=Vector3(-92,game.world.ground_height(-92,-220)+1.7,-220)
	compose_view(road_eye,Vector3(-200,game.world.ground_height(-200,-355)+2.0,-355))
	game.hud.clear_toast()
	if not await take_shot("game-forest-road","Staged eye-height forest route; production terrain, foliage, roads and gameplay weather.",true):return

	game.sim.state.at_base=true
	var cell:=Vector2i(12,0)
	var placements:Array[Dictionary]=[]
	for spec in [["floor",0],["wall",0],["door",1],["roof",0]]:
		var result:Dictionary=game.sim.build_piece(spec[0],cell,spec[1])
		placements.append({"kind":spec[0],"rotation":spec[1],"ok":result.ok})
		if not result.ok:
			printerr("GAME_VISUAL_REVIEW_BUILD_FIXTURE_FAILED "+str(result.message))
			quit(5)
			return
	game._sync_buildings()
	compose_view(Vector3(29,3.3,6),Vector3(24,1.3,0))
	game.hud.toast("摆拍材质样板：用起始资源放置地板、墙、门框、屋顶；不代表玩家建设记录。")
	if not await take_shot("game-building-sample","Staged four-piece material sample, paid from initial inventory via production build_piece and rendered via production _sync_buildings.",true):return

	var report={
		"scene":"res://main.tscn","hud":"production","private_desktop":true,
		"renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),
		"input_processing":false,"unhandled_input_processing":false,"physics_frozen":true,"capture_grounding":"Manual bounded truck settling; gameplay processing stays disabled","process_frozen":true,
		"remote_preview":game.remote_preview,"save_path_empty":game.save_path.is_empty(),"verification":game.verification,
		"resolution":[1280,720],"screenshots":screenshots,"material_fixture":placements,
		"scope":"Native main-scene compositions, with HUD and production world.apply_weather through _refresh_hud. Frozen gameplay; not a driving/playability/performance acceptance run. No player save reads or writes."
	}
	var file=FileAccess.open(output_dir.path_join("game-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print("GAME_VISUAL_REVIEW_COMPLETE "+str(screenshots.size())+" screenshots; no input or saves")
	game.started=false
	quit(0)

func compose_view(position_value:Vector3,target:Vector3) -> void:
	game.player.position=position_value-Vector3(0,1.65,0)
	game.player.reset_physics_interpolation()
	game.camera.position=position_value
	game.camera.look_at(target)
	game.yaw=game.camera.rotation.y
	game.pitch=game.camera.rotation.x
	game._update_interaction()
	game._refresh_hud(0.0)
	game._update_waypoint()

func take_shot(label:String,description:String,staged:bool) -> bool:
	var grounding:Dictionary=await capture_grounding.settle(game)
	if not grounding.ok:
		printerr("VISUAL_CAPTURE_GROUNDING_FAILED "+label+" "+JSON.stringify(grounding))
		quit(8)
		return false
	for n in 30:await process_frame
	var samples:Array[float]=[]
	var previous=Time.get_ticks_usec()
	for n in 45:
		await process_frame
		var now=Time.get_ticks_usec()
		samples.append((now-previous)/1000.0)
		previous=now
	await RenderingServer.frame_post_draw
	var bitmap=root.get_texture().get_image()
	if bitmap==null or bitmap.is_empty():
		printerr("GAME_VISUAL_REVIEW_EMPTY_IMAGE")
		quit(6)
		return false
	var path=output_dir.path_join(label+".png")
	if bitmap.save_png(path)!=OK:
		printerr("GAME_VISUAL_REVIEW_WRITE_FAILED")
		quit(7)
		return false
	samples.sort()
	var pos:Vector3=game.camera.position
	screenshots.append({
		"label":label,"path":path,"description":description,"staged":staged,"grounding":grounding,
		"camera_position":[pos.x,pos.y,pos.z],"camera_rotation":[game.camera.rotation.x,game.camera.rotation.y,game.camera.rotation.z],
		"warmup_frames":30,"frame_samples":45,"p50_ms":samples[22],"p95_ms":samples[42],
		"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	})
	return true
