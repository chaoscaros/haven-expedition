extends "res://tests/visual_weather_review.gd"
## Native corrected compositions. Truck support is resolved by the shared physical
## settling helper before any capture; cameras/site placements are explicit fixtures.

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
	compose(Vector3(-3,1.7,18),Vector3(-7,1.8,-10),0.0)
	if not await shot("base-corrected","Same camera as the reported image; actual collision settling before capture."):return
	compose(Vector3(11,1.15,12),Vector3(5,0.7,7),0.0)
	if not await shot("wheel-contact-close","Close camera verifies tyre contact after physical settling; no image editing."):return
	var point:=Vector3(-350,0,-479)
	point.y=game.world.ground_height(point.x,point.z)+0.8
	game.truck.position=point
	game.truck.rotation.y=atan2(190.0,125.0)
	game.truck.velocity=Vector3.ZERO
	game.truck.reset_physics_interpolation()
	game._reset_vehicle_grounding()
	var look:Vector3=point+Vector3.UP*0.5
	compose(point+game.truck.basis*Vector3(5.2,1.0,4.8),look,0.0)
	if not await shot("slope-contact","Positioned road A slope fixture; actual body settling and production four-wheel visual support."):return
	var report={"scene":"res://main.tscn","renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),"private_noninput_desktop":true,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"screenshots":screenshots,"scope":"Staged camera/location fixtures with real collision settling. Not an interactive driving test or image retouch."}
	var file:=FileAccess.open(output_dir.path_join("grounding-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	game.started=false
	print("GROUNDING_VISUAL_REVIEW_COMPLETE ",screenshots.size())
	quit(0)
