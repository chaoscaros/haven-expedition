extends SceneTree
## Production 0.1.4 compositions on the isolated non-input desktop.
## Teleported fixtures; this records visual UI states, not a human playtest.
const CaptureGrounding=preload("res://tests/visual_capture_grounding.gd")
var capture_grounding=CaptureGrounding.new()
var game
var output_dir=""
var screenshots:Array=[]

func _initialize()->void:
	_run.call_deferred()

func disable_input()->void:
	root.gui_disable_input=true
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)

func _run()->void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):output_dir=arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name()=="headless":
		quit(2)
		return
	root.gui_disable_input=true
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	disable_input()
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
	disable_input()
	await physics_frame
	await physics_frame
	game._update_camera(1.0)
	game._refresh_hud(0.0)
	if not await shot("initial","Production initial spawn, no player save loaded."):return
	var a:Vector3=game.world.locations.A
	game.truck.position=a+Vector3(4,0.4,11)
	compose(a+Vector3(-2,2.4,4),a+Vector3(1,1.2,-8))
	if not await shot("depot-interior","Staged warehouse camera: three actual salvage stations and interior signs."):return
	var p:Vector3=game.salvage_points.A_unique.position
	compose(p+Vector3(0,1.65,2.7),p+Vector3(0,0.7,0))
	game._start_preparing("A_unique")
	if game.busy.is_empty():
		printerr("EXPEDITION_VISUAL_PREP_FIXTURE_FAILED")
		quit(4)
		return
	game._update_work(2.0)
	game._update_interaction()
	if not await shot("preparing-equipment","Frozen halfway through the real four-second preparation operation."):return
	game._update_work(3.0)
	game._close_panel()
	var c:Vector3=game.world.locations.C
	compose(c+Vector3(-4,2.1,5),c+Vector3(1,1.1,-9))
	if not await shot("industrial-interior","Staged industrial interior with actual recoverable machine and grouped supplies."):return
	game._open_cursor()
	game._show_map()
	if not await shot("region-map","Production region map: surveyed roads, destinations and remaining site states."):return
	game._close_panel()
	game.sim.state.at_base=false
	for key in ["S","M","E","P","F"]:game.sim.collect("A",key,int(game.sim.state.sites.A.remaining[key]))
	game.sim.collect("A","unique",1)
	game.sim.state.at_base=true
	game.truck.position=Vector3(5,0.4,7)
	compose(Vector3(-3,1.7,18),Vector3(-5,1.5,-12))
	game._open_cursor()
	game._on_action("unload",null)
	game._refresh_hud(0.0)
	game._update_waypoint()
	if not await shot("return-receipt","Staged A cargo collected through production simulation and unloaded through production UI; no player progress written."):return
	var report={"scene":"res://main.tscn","renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),"resolution":[1280,720],"private_desktop":true,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"physics_frozen":true,"capture_grounding":"Manual bounded truck settling; gameplay processing stays disabled","screenshots":screenshots,"scope":"Native production scene + UI, teleported/staged fixtures and short fixed-view frame samples. No player save reads or writes. Not actual driving, RDP or long-session acceptance."}
	var file=FileAccess.open(output_dir.path_join("expedition-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	game.started=false
	print("EXPEDITION_VISUAL_REVIEW_COMPLETE ",screenshots.size())
	quit(0)

func compose(pos:Vector3,target:Vector3)->void:
	game.player.position=pos-Vector3(0,1.65,0)
	game.player.reset_physics_interpolation()
	game.camera.position=pos
	game.camera.look_at(target)
	game.yaw=game.camera.rotation.y
	game.pitch=game.camera.rotation.x
	game._update_interaction()
	game._refresh_hud(0.0)
	game._update_waypoint()
	game.hud.clear_toast()

func shot(label:String,description:String)->bool:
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
	if bitmap==null or bitmap.is_empty() or bitmap.save_png(output_dir.path_join(label+".png"))!=OK:
		quit(5)
		return false
	samples.sort()
	screenshots.append({"label":label,"description":description,"staged":label!="initial","grounding":grounding,"p50_ms":samples[22],"p95_ms":samples[42],"warmup_frames":30,"sample_frames":45,"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)})
	return true
