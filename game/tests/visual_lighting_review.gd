extends "res://tests/visual_weather_review.gd"
## Same-camera light isolation; no player input, gameplay ticks or persistent saves.
func _run()->void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):output_dir=arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name()=="headless":quit(2);return
	root.gui_disable_input=true
	game=load("res://main.tscn").instantiate();root.add_child(game)
	game.set_process_input(false);game.set_process_unhandled_input(false);game.set_process_unhandled_key_input(false)
	while not game.ready_world:await process_frame
	if not game.remote_preview or not game.save_path.is_empty():quit(3);return
	game.verification=true;game.set_process(false);game.set_physics_process(false)
	root.size=Vector2i(1280,800);root.content_scale_size=Vector2i(1440,900)
	Engine.max_fps=0;DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	game._new_game()
	await physics_frame;await physics_frame
	compose(Vector3(-11,1.7,-8.9),Vector3(-14.3,1.25,-13.5),0.0)
	game.world._environment.ssao_enabled=true
	if not await shot("lighting-all","Diagnostic only: fixed interior camera with SSAO enabled."):return
	game.world._environment.ssao_enabled=false
	if not await shot("lighting-no-ssao","Diagnostic only: same indoor scene with SSAO disabled."):return
	compose(Vector3(-3,1.7,18),Vector3(-7,1.8,-10),0.0)
	root.size=Vector2i(1280,720);root.content_scale_size=Vector2i(1280,720)
	if not await shot("outdoor-no-ssao","Diagnostic only: outdoor scene with SSAO disabled."):return
	game.world._environment.ssao_enabled=true
	if not await shot("outdoor-all","Production outdoor lighting."):return
	game.world.get_node("DistantRidges").visible=false
	if not await shot("outdoor-no-ridges","Diagnostic only: distant ridge removed to locate horizon strip."):return
	game.world.get_node("DistantRidges").visible=true
	game.world._ridge_material.set_shader_parameter("ridge_color",Color.MAGENTA)
	if not await shot("outdoor-magenta-ridges","Diagnostic only: distant ridge marked magenta."):return
	var file=FileAccess.open(output_dir.path_join("lighting-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify({"screenshots":screenshots,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"scope":"Frozen native diagnostic A/B; no gameplay or performance claim."},"\t"));file.close()
	game.started=false
	print("LIGHTING_VISUAL_REVIEW_COMPLETE ",screenshots.size());quit(0)
