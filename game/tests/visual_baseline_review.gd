extends "res://tests/visual_player_review.gd"
## Reusable A22 baseline: authored production scene, fixed cameras and weather.
## Inspection views never become a gameplay feature. No OS input or source writes.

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
	check(game.remote_preview and game.save_path.is_empty(), "production preview has no save path")
	game.verification = true
	game.set_process(false)
	game.set_physics_process(false)
	game.window_focused = true
	root.size = Vector2i(1280, 720)
	root.content_scale_size = Vector2i(1440, 810)
	game._new_game()
	Engine.max_fps = 60
	var grounding: Dictionary = await capture_grounding.settle(game)
	check(bool(grounding.ok), "production truck physically grounded")
	if not grounding.ok:
		_finish(false)
		return
	house = game.world.get_node("HearthHouse")
	inspection = Camera3D.new()
	inspection.fov = 43.0
	game.add_child(inspection)
	game.camera.make_current()
	compose(house.to_global(Vector3(-1.25,1.68,-0.9)), house.to_global(Vector3(-3.25,1.35,2.4)), 0.0)
	await capture_view({"label":"baseline-cabin-window-stove","group":"interior","description":"Fixed interior stove/window camera; unchanged production lighting and HUD."})
	compose(Vector3(-15,1.72,9), Vector3(-6,1.2,-5), 0.0)
	await capture_view({"label":"baseline-yard","group":"yard","description":"Fixed departure-path view of porch, yard and parking area."})
	game.player.position = game.truck.position + Vector3(2.7,0,0)
	game.player.reset_physics_interpolation()
	game._update_interaction()
	game._interact()
	game._update_player_visual(0.0, false)
	game._update_interaction()
	game._refresh_hud(0.0)
	game.hud.clear_toast()
	check(game.driving, "actual interaction enters vehicle")
	inspection.make_current()
	view_vehicle(Vector3(-0.53,1.93,-3.3), Vector3(-0.43,1.76,-1.0))
	await capture_view({"label":"baseline-driver-front","group":"driver","description":"Fixed test inspection camera through real windshield."})
	view_vehicle(Vector3(-2.0,1.88,-1.0), Vector3(-0.43,1.72,-1.03))
	await capture_view({"label":"baseline-driver-side","group":"driver","description":"Fixed test inspection camera through real side glazing."})
	check(game._exit_vehicle(), "actual vehicle exit succeeds")
	game.player.velocity = Vector3.ZERO
	for tick in 20:
		await physics_frame
		game._physics_process(1.0/60.0)
	# Freeze the weather clock again after settling, not the material/light setup.
	game.sim.state.elapsed = 0.0
	game.world.apply_weather(0.0)
	game.yaw = 0.0
	game.pitch = -1.35
	game._update_camera(1.0)
	game._update_player_visual(0.0, false)
	game.camera.make_current()
	game._update_interaction()
	game._refresh_hud(0.0)
	game.hud.clear_toast()
	await capture_view({"label":"baseline-first-person-down","group":"first-person","description":"Unmodified production camera at its actual -1.35 rad look-down limit."})
	inspection.make_current()
	pose_full_body(0.0, false)
	for view in [
		{"label":"baseline-character-front","group":"character-front","offset":Vector3(0,1.25,-3.3)},
		{"label":"baseline-character-side","group":"character-profile","offset":Vector3(3.3,1.25,0)},
		{"label":"baseline-character-threequarter","group":"character-profile","offset":Vector3(1.75,1.4,-3.0)}]:
		inspection.global_position = game.player.global_position + view.offset
		inspection.look_at(game.player.global_position + Vector3(0,0.91,0))
		view.description = "Fixed full-body inspection camera; head restored only for inspection, no added gameplay camera."
		await capture_view(view)
	check(screenshots.size() == 8, "all eight images across six comparison groups saved")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE and game.save_path.is_empty(), "cursor and save isolation retained")
	_finish(true)

func capture_view(view: Dictionary) -> bool:
	var ok: bool = await super.capture_view(view)
	if ok:
		var active: Camera3D = root.get_camera_3d()
		var item: Dictionary = screenshots[-1]
		item.group = view.get("group", "")
		item.camera_fov_degrees = active.fov
		item.camera_near = active.near
		item.camera_far = active.far
		item.camera_basis = [str(active.global_basis.x),str(active.global_basis.y),str(active.global_basis.z)]
		item.simulation_seconds = game.sim.state.elapsed
		item.weather = Weather.sample(float(game.sim.state.elapsed))
		item.visual_weather_clock = visual_time
		item.lighting = lighting_snapshot()
		item.player_position = str(game.player.global_position)
		item.vehicle_transform = str(game.car_visual.global_transform)
		item.utc = Time.get_datetime_string_from_system(true)
	return ok

func lighting_snapshot() -> Dictionary:
	var env: Environment = game.world._environment
	var result := {"tonemap_mode":env.tonemap_mode,"tonemap_exposure":env.tonemap_exposure,"tonemap_white":env.tonemap_white,
		"ambient_energy":env.ambient_light_energy,"ambient_color":str(env.ambient_light_color),"fog_density":env.fog_density,
		"sun_energy":game.world._sun.light_energy,"sun_color":str(game.world._sun.light_color),"sun_rotation":str(game.world._sun.rotation),
		"camera_attributes":str(root.get_camera_3d().attributes),"local_lights":[]}
	for node in house.find_children("*", "Light3D", true, false):
		result.local_lights.append({"path":str(house.get_path_to(node)),"position":str(node.global_position),"energy":node.light_energy,"color":str(node.light_color),"shadow":node.shadow_enabled})
	return result

func _finish(completed: bool) -> void:
	var report := {"completed":completed,"checks":checks,"failures":failures,"screenshots":screenshots,
		"version":ProjectSettings.get_setting("application/config/version"),"renderer":RenderingServer.get_current_rendering_method(),
		"adapter":RenderingServer.get_video_adapter_name(),"resolution":[1280,720],"content_scale":[1440,810],
		"scope":"Six groups/eight fixed native views. Production materials/lights, inspection camera explicitly identified. No gameplay animation or physical/RDP input acceptance.",
		"source_hashes":"launcher.json source_sha256/art_source_sha256 before and after", "save_path_empty":game.save_path.is_empty()}
	var file := FileAccess.open(output_dir.path_join("baseline-render-review.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	game.started = false
	print("BASELINE_NATIVE_RESULT ",JSON.stringify({"completed":completed,"checks":checks,"failures":failures}))
	quit(0 if completed and failures.is_empty() else 1)
