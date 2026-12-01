extends "res://tests/visual_weather_review.gd"
## Staged construction from test inventory; production placement, menus and work.
var animate_work:=false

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
	game.sim.state.materials={"S":40,"M":12,"E":10,"P":40}
	for pair in [["fuel_rack",Vector2i(12,3)],["service_bench",Vector2i(14,3)]]:
		game.build_kind=pair[0]
		game.build_cell=pair[1]
		game.build_rotation=0
		game.build_valid=true
		game._place_building()
		if not game.sim.has_facility(pair[0]):
			printerr("FACILITY_VISUAL_PLACEMENT_FAILED "+pair[0])
			quit(4)
			return
		await physics_frame
		await physics_frame
	game.truck.position=Vector3(23,0.4,14)
	game.truck.reset_physics_interpolation()
	compose(Vector3(28.3,2.3,11.8),Vector3(25.9,1.0,6),0)
	if not await shot("facilities-built","Two original facilities placed through actual main callback, paid from staged inventory."):return
	compose(Vector3(24,1.8,9.5),Vector3(24,1.0,6),0)
	game._show_facility("fuel_rack")
	if not await shot("fuel-menu","Fuel rack actual interaction menu and portable-fuel tradeoff."):return
	game._start_facility_work("fuel_rack")
	if game.busy.is_empty():
		printerr("FACILITY_VISUAL_WORK_FAILED")
		quit(5)
		return
	game.hud.clear_toast()
	animate_work=true
	if not await shot("fuel-work","Real eight-second work callback advances with pump animation; no artificial reward granted."):return
	animate_work=false
	game._update_work(8.0)
	game._close_panel()
	game.sim.state.vehicle.mobility=45.0
	compose(Vector3(28,1.8,9.5),Vector3(28,1.0,6),0)
	game._show_facility("service_bench")
	if not await shot("service-menu","Actual subsystem service options, staged mobility45, other systems intact."):return
	game._on_action("base","facilities")
	if not await shot("facility-management","Base facility page with tabs, locate and dismantle actions."):return
	game._show_base("upgrades")
	game._on_action("craft","G3")
	if not await shot("upgrade-feedback","Actual unmet-upgrade callback; menu feedback remains readable below the scrolling action list."):return
	var report={"scene":"res://main.tscn","renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),"private_desktop":true,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"physics_frozen":true,"capture_grounding":"Manual bounded truck settling; gameplay processing stays disabled","screenshots":screenshots,"cargo_F_after_work":game.sim.state.cargo.F,"base_fuel_after_work":game.sim.state.base_fuel,"scope":"Actual callbacks with staged test stock, parked truck and actor locations. Not human play or driving performance acceptance."}
	var file=FileAccess.open(output_dir.path_join("facility-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	game.started=false
	print("FACILITY_VISUAL_REVIEW_COMPLETE ",screenshots.size())
	quit(0)

func frame()->void:
	if animate_work:game._update_work(1.0/60.0)
	await super.frame()
