extends "res://tests/visual_baseline_review.gd"
## Production HUD and production scaling. Reviewed private-desktop launcher only.
var dimensions:=Vector2i(1280,720)
var hud_shots:Array=[]
const HUD_SCENARIOS=["bright-normal","dark-interior","storm-danger","exact-values","task-detail-focus","driving","inventory","base-service","paused","settings","building","safety-countdown-focus"]

func _run()->void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):output_dir=arg.trim_prefix("--output-dir=")
		if arg=="--review-resolution=1920x1080":dimensions=Vector2i(1920,1080)
		elif arg.begins_with("--review-resolution=") and arg!="--review-resolution=1280x720":quit(2);return
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name()=="headless":
		quit(2)
		return
	root.gui_disable_input=true
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	game.set_process_input(false);game.set_process_unhandled_input(false);game.set_process_unhandled_key_input(false)
	while not game.ready_world:await process_frame
	check(game.remote_preview and game.save_path.is_empty(),"production preview isolates player saves")
	check(root.content_scale_mode==Window.CONTENT_SCALE_MODE_CANVAS_ITEMS and root.content_scale_size==Vector2i(1440,810),"production 16:9 canvas scaling stays enabled")
	if not failures.is_empty():_finish(false);return
	game.verification=true;game.window_focused=true
	game.set_process(false);game.set_physics_process(false)
	game._new_game()
	Engine.max_fps=60
	DisplayServer.window_set_size(dimensions)
	root.size=dimensions
	house=game.world.get_node("HearthHouse")
	var settled:Dictionary=await capture_grounding.settle(game)
	check(bool(settled.ok),"production vehicle settles before HUD capture")
	if not settled.ok:_finish(false);return
	for scenario in HUD_SCENARIOS:
		if game.build_mode:game._end_build()
		game._close_panel()
		game.driving=false
		game.hud.vitals.collapse_details()
		if game.hud.task_open:game.hud.toggle_task_details()
		if root.gui_get_focus_owner():root.gui_get_focus_owner().release_focus()
		game.sim.state.stats={"health":100.0,"warmth":100.0,"food":100.0,"water":100.0,"energy":100.0}
		game.sim.state.fuel=60.0
		if scenario=="dark-interior":
			compose(house.to_global(Vector3(-1.25,1.68,-0.9)),house.to_global(Vector3(-3.25,1.35,2.4)),550.0)
		else:
			compose(Vector3(-15,1.72,9),Vector3(-6,1.2,-5),550.0 if scenario=="storm-danger" else 0.0)
		if scenario in ["storm-danger","exact-values"]:
			game.sim.state.stats={"health":19.3,"warmth":8.6,"food":21.1,"water":7.8,"energy":3.2}
			game._refresh_hud(0.0)
		if scenario=="exact-values":
			game.hud.toggle_vitals_details()
			game.hud.vitals.details_button.grab_focus()
		if scenario=="task-detail-focus":
			game.hud.toggle_task_details()
			game.hud.task_toggle.grab_focus()
		if scenario=="driving":
			game.driving=true;game.car_orbit=0.0;game.car_pitch=-.24
			game.sim.state.fuel=8.2
			game._update_camera(1.0);game._update_player_visual(0.0,false);game._refresh_hud(0.0)
			game._update_interaction()
		if scenario=="inventory":game._show_inventory()
		if scenario=="base-service":
			game._show_base("service")
			check(game.hud.modal_kind=="base","base service uses actual game entry")
		if scenario=="paused":game._show_pause()
		if scenario=="settings":game._show_settings()
		if scenario=="building":
			game._begin_build("floor");game._update_camera(1.0);game._update_build_preview();game._refresh_hud(0.0)
		if scenario=="safety-countdown-focus":game.hud.release_button.grab_focus()
		if scenario=="driving":
			# Real production warning copy + real interaction update: simultaneous
			# notice and all three driving keys must be visible in the native shot.
			game.hud.toast("碰撞导致车辆受损。H 可现场修理，回家可以完整维修。")
		else:game.hud.clear_toast()
		if not await _capture_hud(scenario):_finish(false);return
	check(hud_shots.size()==HUD_SCENARIOS.size(),"all production HUD contexts captured")
	check(game.save_path.is_empty() and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"no save access or mouse capture")
	_finish(true)

func _capture_hud(scenario:String)->bool:
	for tick in 12:
		game.hud.set_preview_seconds(maxi(0,ceili((game.preview_deadline_msec-Time.get_ticks_msec())/1000.0)))
		await frame()
	await RenderingServer.frame_post_draw
	var bitmap:Image=root.get_texture().get_image()
	if bitmap==null or bitmap.is_empty():check(false,"native bitmap exists "+scenario);return false
	var filename:="hud-%dx%d-%s.png"%[dimensions.x,dimensions.y,scenario]
	check(bitmap.get_size()==dimensions,"actual native image pixels equal requested resolution "+scenario)
	check(root.content_scale_size==Vector2i(1440,810) and root.content_scale_mode==Window.CONTENT_SCALE_MODE_CANVAS_ITEMS,"production scaling preserved "+scenario)
	check(bitmap.save_png(output_dir.path_join(filename))==OK,"native screenshot saved "+scenario)
	var boundary:=root.get_visible_rect()
	for control in [game.hud.vitals,game.hud.task_panel,game.hud.preview_status,game.hud.release_button,game.hud.modal,game.hud.building_bar,game.hud.forecast_panel,game.hud.vehicle_panel]:
		if control.is_visible_in_tree():check(boundary.grow(1).encloses(control.get_global_rect()),scenario+" visible control fits "+str(control.name))
	check(game.hud.preview_status.is_visible_in_tree() and game.hud.release_button.is_visible_in_tree(),scenario+" preserves countdown and emergency release")
	if scenario=="driving":
		check(game.hud.prompt.get_display_groups().size()==3 and game.hud.message.is_visible_in_tree(),"driving captures actual E/X/space interaction and collision warning together")
		check(not game.hud.message.get_global_rect().intersects(game.hud.prompt.get_global_rect()),"driving warning and operation keys occupy separate bands")
		check(boundary.encloses(game.hud.message.get_global_rect()) and game.hud.message.get_line_count()*game.hud.message.get_line_height()<=game.hud.message.size.y,"driving warning text fits its real native layout")
	var focus:=root.gui_get_focus_owner()
	hud_shots.append({"file":filename,"scenario":scenario,"image_pixels":[bitmap.get_width(),bitmap.get_height()],
		"window_pixels":[root.size.x,root.size.y],"content_scale":[root.content_scale_size.x,root.content_scale_size.y],
		"logical_scale_disabled":false,"stretch_transform":str(root.get_stretch_transform()),"source":"res://scripts/hud.gd",
		"camera_position":str(game.camera.global_position),"camera_rotation":str(game.camera.global_rotation),"camera_fov":game.camera.fov,
		"weather":Weather.sample(game.sim.state.elapsed),"lighting":lighting_snapshot(),"readouts":game.hud.vitals.get_readout(),
		"preview_text":game.hud.preview_status.text,"release_visible":game.hud.release_button.is_visible_in_tree(),
		"task_full_text":game.hud.task_full.text,"task_details_visible":game.hud.task_detail.visible,"modal_kind":game.hud.modal_kind,
		"interaction_raw":game.hud.prompt.text,"interaction_groups":game.hud.prompt.get_display_groups(),"interaction_rect":str(game.hud.prompt.get_global_rect()),
		"controls_raw":game.hud.hint.text,"controls_groups":game.hud.hint.get_display_groups(),
		"toast_text":game.hud.message.text,"toast_visible":game.hud.message.is_visible_in_tree(),"toast_rect":str(game.hud.message.get_global_rect()),
		"focus_owner":str(focus.name) if focus else "","build_mode":game.build_mode,"driving":game.driving})
	return true

func _finish(completed:bool)->void:
	var report:={"completed":completed,"checks":checks,"failures":failures,"resolution_pixels":[root.size.x,root.size.y],
		"content_scale":[root.content_scale_size.x,root.content_scale_size.y],"content_scale_mode":root.content_scale_mode,"screenshots":hud_shots,
		"scope":"Actual production HUD and game entry points; shipping 1440x810 canvas scaling. Staged states and cameras. No physical/RDP input or human art acceptance.",
		"production_hud":true,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),
		"source_hashes":{"hud":FileAccess.get_sha256("res://scripts/hud.gd"),"vitals":FileAccess.get_sha256("res://scripts/vitals_strip.gd"),"interaction":FileAccess.get_sha256("res://scripts/interaction_readout.gd"),"heading":FileAccess.get_sha256("res://scripts/heading_strip.gd"),"action_button":FileAccess.get_sha256("res://scripts/hud_action_button.gd"),"main":FileAccess.get_sha256("res://scripts/main.gd"),"project":FileAccess.get_sha256("res://project.godot")}}
	var file:=FileAccess.open(output_dir.path_join("hud-render-review.json"),FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	game.started=false
	print("HUD_NATIVE_RESULT ",JSON.stringify({"completed":completed,"checks":checks,"failures":failures,"screenshots":hud_shots.size()}))
	quit(0 if completed and failures.is_empty() else 1)
