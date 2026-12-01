extends "res://tests/visual_weather_review.gd"
## Reuses private-desktop image capture and native flag/pause assertions.
## Staged normal/critical/vehicle/menu/build fixtures, no input or player saves.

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
	if not await shot("hud-normal","Normal five survival gauges; production HUD with original healthy game state."):return
	game.sim.state.stats={"health":18.0,"warmth":8.0,"food":24.0,"water":12.0,"energy":39.0}
	game.sim.state.fuel=8.0
	compose(Vector3(-3,1.7,18),Vector3(-7,1.8,-10),550.0)
	if not await shot("hud-critical","Explicitly staged low values to verify readable textual warnings and actual numbers."):return
	game.sim.state.stats={"health":96.0,"warmth":65.0,"food":82.0,"water":73.0,"energy":90.0}
	game.sim.state.fuel=42.3
	game.driving=true
	game.car_orbit=0.0
	game.car_pitch=-0.24
	game._update_camera(1.0)
	game._refresh_hud(0.0)
	if not await shot("hud-driving","Third-person stationary truck fixture; same gauges and compact vehicle fuel/cargo readout."):return
	game._open_cursor()
	game._show_map()
	if not await shot("hud-map","Map hides decorative world HUD behind menu while release button remains available."):return
	game._close_panel()
	game.driving=false
	game._show_pause()
	if not await shot("hud-paused","Actual pause menu with shared field-equipment style; world simulation remains paused and input disabled."):return
	game._close_panel()
	game._begin_build("floor")
	game._update_camera(1.0)
	game._update_build_preview()
	game._refresh_hud(0.0)
	if not await shot("hud-building","Construction hides survival gauges and keeps construction controls readable."):return
	game._end_build()
	root.size=Vector2i(1280,800)
	root.content_scale_size=Vector2i(1280,800)
	compose(Vector3(-3,1.7,18),Vector3(-7,1.8,-10),0.0)
	if not await shot("hud-800","1280x800 logical layout, same production HUD with no player input."):return
	# Match the shipping window's actual 1440x900 content scaled into 1280x800,
	# instead of relying only on one-to-one logical screenshot fixtures.
	root.size=Vector2i(1280,800)
	root.content_scale_size=Vector2i(1440,900)
	game.sim.state.stats={"health":100.0,"warmth":100.0,"food":100.0,"water":100.0,"energy":100.0}
	game.sim.state.fuel=60.0
	compose(Vector3(-11,1.7,-8.9),Vector3(-14.3,1.25,-13.5),0.0)
	game.hud.clear_toast()
	if not await shot("hud-interior-shipping","Staged interior at the shipping 1280x800 window / 1440x900 content scale; production HUD, vehicle remote and hidden."):return
	game._open_cursor()
	game._show_base("service")
	if not await shot("hud-base-service","Actual base service actions and current resources within the shared modal skin, at shipping content scale."):return
	game._on_action("new_confirm",null)
	if not await shot("hud-restart-confirm","Actual restart confirmation, compact size with safe default cancel, without activating new journey or saving."):return
	var report={"scene":"res://main.tscn","renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),"private_desktop":true,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"physics_frozen":true,"capture_grounding":"Manual bounded truck settling; gameplay processing stays disabled","screenshots":screenshots,"scope":"Staged actual HUD states on private non-input desktop. No RDP/human acceptance or driving performance claim."}
	var file=FileAccess.open(output_dir.path_join("hud-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	game.started=false
	print("HUD_VISUAL_REVIEW_COMPLETE ",screenshots.size())
	quit(0)
