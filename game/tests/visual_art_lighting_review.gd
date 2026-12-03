extends "res://tests/visual_baseline_review.gd"
## Diagnostic-only A/B. Candidate settings never alter production resources.
var variant := ""

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="): output_dir = arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name() == "headless":
		quit(2)
		return
	root.gui_disable_input = true
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)
	while not game.ready_world: await process_frame
	check(game.remote_preview and game.save_path.is_empty(), "isolated production main without persistent save")
	game.verification = true
	game.set_process(false)
	game.set_physics_process(false)
	game.window_focused = true
	root.size = Vector2i(1280,720)
	root.content_scale_size = Vector2i(1440,810)
	game._new_game()
	Engine.max_fps = 60
	var grounding: Dictionary = await capture_grounding.settle(game)
	check(bool(grounding.ok), "truck grounded before light comparison")
	if not grounding.ok:
		_finish(false)
		return
	house = game.world.get_node("HearthHouse")
	inspection = Camera3D.new()
	inspection.fov = 43.0
	game.add_child(inspection)
	for current in ["color", "sky"]:
		variant = current
		for elapsed in [0.0,550.0]:
			game.camera.make_current()
			compose(house.to_global(Vector3(-1.25,1.68,-0.9)),house.to_global(Vector3(-3.25,1.35,2.4)),elapsed)
			candidate_light(current, float(Weather.sample(elapsed).intensity))
			for tick in 30: await frame()
			await capture_view({"label":current+"-room-"+str(int(elapsed)),"description":"Light diagnostic: identical production camera, exposure, materials and local lights."})
			game.player.position = game.truck.position+Vector3(2.7,0,0)
			game.player.reset_physics_interpolation()
			game._update_interaction()
			game._interact()
			game._update_player_visual(0.0,false)
			game._refresh_hud(0.0)
			game.hud.clear_toast()
			check(game.driving,"actual driver seated for "+current+str(elapsed))
			inspection.make_current()
			view_vehicle(Vector3(-0.53,1.93,-3.3),Vector3(-0.43,1.76,-1.0))
			await capture_view({"label":current+"-driver-"+str(int(elapsed)),"description":"Light diagnostic: real windshield and seated actor; no emissive character material."})
			if current=="sky" and elapsed==0.0:
				view_vehicle(Vector3(-0.43,2.08,-1.95),Vector3(-0.43,1.64,-1.41))
				await capture_view({"label":"sky-driver-grip-detail","description":"Additional inspection of hand/wheel geometry inside cab; does not replace fixed windshield views."})
			check(game._exit_vehicle(),"actual exit after "+current+str(elapsed))
	# Exit places the capsule above its safe spot. Resolve the real production
	# physics before judging boot contact; otherwise a frozen fixture floats.
	game.player.velocity=Vector3.ZERO
	for tick in 20:
		await physics_frame
		game._physics_process(1.0/60.0)
	game.sim.state.elapsed=0.0
	visual_time=0.0
	game.world.apply_weather(0.0)
	candidate_light("sky",0.0)
	game.yaw=0.0
	pose_full_body(0.0,false)
	game._refresh_hud(0.0)
	game.hud.clear_toast()
	for view in [
		{"label":"sky-gray-front","offset":Vector3(0,1.25,-3.3)},
		{"label":"sky-gray-side","offset":Vector3(3.3,1.25,0)},
		{"label":"sky-gray-threequarter","offset":Vector3(1.75,1.4,-3.0)}]:
		inspection.global_position=game.player.global_position+view.offset
		inspection.look_at(game.player.global_position+Vector3(0,0.91,0))
		view.description="Current production actor shape/material inspection under directional sky; fixed baseline camera offsets. File labels retain the earlier gray-stage camera identity."
		await capture_view(view)
	check(screenshots.size()==12,"twelve A/B and shape images saved")
	check(Input.mouse_mode==Input.MOUSE_MODE_VISIBLE and game.save_path.is_empty(),"cursor/save isolation preserved")
	_finish(true)

func candidate_light(kind: String, weather: float) -> void:
	var env: Environment = game.world._environment
	game.world._sky_material.set_shader_parameter("directional_ambient",kind=="sky")
	if kind=="sky":
		env.ambient_light_source=Environment.AMBIENT_SOURCE_SKY
		env.ambient_light_sky_contribution=0.82
		env.ambient_light_energy=lerpf(0.72,0.80,weather)
	else:
		env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_energy=lerpf(0.35,0.48,weather)

func capture_view(view: Dictionary) -> bool:
	var ok: bool = await super.capture_view(view)
	if ok:
		screenshots[-1].production_materials_and_lighting=false
		screenshots[-1].diagnostic_variant=variant
		screenshots[-1].ambient_source=game.world._environment.ambient_light_source
		screenshots[-1].ambient_sky_contribution=game.world._environment.ambient_light_sky_contribution
	return ok

func _finish(completed: bool) -> void:
	var report := {"completed":completed,"checks":checks,"failures":failures,"screenshots":screenshots,
		"resolution":[1280,720],"renderer":RenderingServer.get_current_rendering_method(),
		"scope":"Diagnostic candidate A/B, not production acceptance or performance benchmark. No local lights, exposure, geometry or save changed."}
	var file:=FileAccess.open(output_dir.path_join("art-lighting-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	game.started=false
	print("ART_LIGHTING_RESULT ",JSON.stringify({"completed":completed,"checks":checks,"failures":failures}))
	quit(0 if completed and failures.is_empty() else 1)
