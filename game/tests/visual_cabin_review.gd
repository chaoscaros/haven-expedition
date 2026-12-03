extends "res://tests/visual_weather_review.gd"
## Private non-input desktop only. Production art/light/HUD; no image retouching.
## Five fixed views and a nine-second real-time camera survey, not player locomotion.
const SURVEY_SECONDS := 9.0
const WARMUP_SECONDS := 1.0
var failures: Array[String] = []
var checks := 0
var house: Node3D
var survey: Dictionary = {}

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		printerr("CABIN_NATIVE_FAIL: ", label)

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):
			output_dir = arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name() == "headless":
		quit(2)
		return
	root.gui_disable_input = true
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)
	var deadline := Time.get_ticks_msec() + 10000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world, "production main loaded")
	check(game.remote_preview and game.save_path.is_empty(), "isolated preview without player save path")
	if not game.ready_world or not game.save_path.is_empty():
		_finish(false)
		return
	game.verification = true
	game.set_process(false)
	game.set_physics_process(false)
	root.size = Vector2i(1280, 720)
	root.content_scale_size = Vector2i(1440, 810)
	game._new_game()
	house = game.world.get_node("HearthHouse")
	Engine.max_fps = 60
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "mouse remains visible")
	check(not game.is_processing_input() and root.gui_disable_input, "native and GUI input disabled")
	var grounding: Dictionary = await capture_grounding.settle(game)
	check(bool(grounding.ok), "truck physically settled before any images")
	if not grounding.ok:
		_finish(false)
		return
	var views: Array[Dictionary] = [
		{"label":"cabin-entry", "eye":Vector3(0,1.72,3.2), "target":Vector3(-1.3,1.25,-2.6), "description":"Doorway-facing complete interior and real HUD."},
		{"label":"cabin-desk-cabinet", "eye":Vector3(3.55,1.68,0.65), "target":Vector3(0.5,1.35,-3.2), "description":"Desk and cabinet from opposite side of room."},
		{"label":"cabin-bed-close", "eye":Vector3(-1.25,1.45,-1.25), "target":Vector3(-3.5,0.72,-2.5), "description":"Eye-height close inspection of bed, fabric and adjacent wall."},
		{"label":"cabin-stove-window", "eye":Vector3(-1.25,1.68,-0.9), "target":Vector3(-3.25,1.35,2.4), "description":"Reverse view toward stove, front windows and trim."},
		{"label":"cabin-porch", "eye":Vector3(0.45,1.72,5.6), "target":Vector3(-0.2,1.4,-2.5), "description":"Porch through the usable doorway with production interaction hint."}
	]
	for view in views:
		compose(house.to_global(view.eye), house.to_global(view.target), 0.0)
		if not await capture_view(view):
			_finish(false)
			return
	check(game.preview_deadline_msec - Time.get_ticks_msec() > 10500, "enough preview time for complete nine-second survey")
	if not failures.is_empty():
		_finish(false)
		return
	await camera_survey()
	_finish(true)

func capture_view(view: Dictionary) -> bool:
	for tick in 12:
		await frame()
	await RenderingServer.frame_post_draw
	var bitmap: Image = root.get_texture().get_image()
	var path := output_dir.path_join(str(view.label) + ".png")
	var valid := bitmap != null and not bitmap.is_empty()
	check(valid, str(view.label) + " native image exists")
	if not valid:
		return false
	var saved := bitmap.save_png(path) == OK
	check(saved, str(view.label) + " image saved")
	screenshots.append({"label":view.label,"path":path,"description":view.description,
		"camera_position":str(game.camera.global_position),"camera_rotation":str(game.camera.global_rotation),
		"production_materials_and_lighting":true,"staged_camera":true,
		"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)})
	return saved

func camera_survey() -> void:
	var frame_times: Array[float] = []
	var slow_frames: Array[Dictionary] = []
	var start_us := Time.get_ticks_usec()
	var previous_us := start_us
	var rendered_start := Engine.get_frames_drawn()
	var node_start := get_node_count()
	var peak_static_bytes := 0.0
	var previous_position := Vector3.ZERO
	var distance := 0.0
	var max_camera_step := 0.0
	var mouse_visible := true
	var state_before: Dictionary = game.sim.state.duplicate(true)
	var points: Array[Vector3] = [Vector3(0,1.7,3.0), Vector3(1.7,1.7,0.7), Vector3(0.8,1.7,-1.2), Vector3(-1.2,1.7,-0.7), Vector3(-0.8,1.7,1.9), Vector3(0,1.7,3.0)]
	while (Time.get_ticks_usec() - start_us) / 1000000.0 < SURVEY_SECONDS:
		var elapsed := (Time.get_ticks_usec() - start_us) / 1000000.0
		var t := clampf(elapsed / SURVEY_SECONDS, 0.0, 0.9999) * (points.size() - 1)
		var index := mini(int(t), points.size() - 2)
		var segment := smoothstep(0.0, 1.0, t - index)
		var eye := points[index].lerp(points[index + 1], segment)
		var angle := elapsed / SURVEY_SECONDS * TAU
		var target := eye + Vector3(sin(angle) * 3.0, -0.25, -cos(angle) * 3.0)
		compose(house.to_global(eye), house.to_global(target), 0.0)
		game.weather_visual.update_weather(Weather.sample(0.0), elapsed, 1.0 / 60.0, true, false)
		await process_frame
		var now := Time.get_ticks_usec()
		var frame_ms := (now - previous_us) / 1000.0
		previous_us = now
		if previous_position != Vector3.ZERO:
			var step: float = game.camera.global_position.distance_to(previous_position)
			distance += step
			max_camera_step = maxf(max_camera_step, step)
		previous_position = game.camera.global_position
		if elapsed >= WARMUP_SECONDS:
			frame_times.append(frame_ms)
			if frame_ms > 33.34:
				slow_frames.append({"elapsed":elapsed,"frame_ms":frame_ms})
		peak_static_bytes = maxf(peak_static_bytes, Performance.get_monitor(Performance.MEMORY_STATIC))
		mouse_visible = mouse_visible and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE
	frame_times.sort()
	var count := frame_times.size()
	var total_ms := 0.0
	for value in frame_times:
		total_ms += value
	check(count > 120, "survey measured more than 120 native frames")
	check(distance > 6.0, "camera continuously traversed multiple room positions")
	check(max_camera_step < 0.6, "camera survey had no large spatial jump")
	check(get_node_count() == node_start, "camera survey adds no scene nodes")
	check(game.sim.state == state_before, "camera survey does not advance or mutate gameplay state")
	check(mouse_visible, "cursor free throughout camera survey")
	check(game.save_path.is_empty(), "survey retains save isolation")
	check(Engine.get_frames_drawn() > rendered_start + 120, "native renderer advances throughout survey")
	survey = {"seconds":SURVEY_SECONDS,"warmup_seconds":WARMUP_SECONDS,"sample_count":count,
		"p50_ms":percentile(frame_times,0.5),"p95_ms":percentile(frame_times,0.95),
		"p99_ms":percentile(frame_times,0.99),"max_ms":frame_times[-1] if count else 0,
		"mean_fps":1000.0 * count / total_ms if total_ms > 0 else 0,"slow_frames_over_33ms":slow_frames,
		"distance_m":distance,"max_camera_step_m":max_camera_step,"peak_godot_static_bytes":peak_static_bytes,
		"nodes_start":node_start,"nodes_end":get_node_count(),"frame_times_ms_sorted":frame_times,
		"method":"Nine-second real-time render camera survey; main process and physics frozen. No simulated player locomotion, physical-input, 16GB, process-RSS or long-session claim."}

func percentile(values: Array[float], fraction: float) -> float:
	return values[mini(values.size() - 1, int(values.size() * fraction))] if not values.is_empty() else 0.0

func _finish(completed: bool) -> void:
	var report := {"completed":completed,"checks":checks,"failures":failures,"screenshots":screenshots,
		"survey":survey,"renderer":RenderingServer.get_current_rendering_method(),
		"adapter":RenderingServer.get_video_adapter_name(),"resolution":[1280,720],"content_scale":[1440,810],
		"private_noninput_desktop":true,"input_disabled":true,"production_light_materials":true,
		"scope":"Five staged views and continuous render-only indoor survey. Independent cabin_playable_test covers real player physics. No human, RDP, 16GB or long-session acceptance."}
	var file := FileAccess.open(output_dir.path_join("cabin-render-review.json"), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report,"\t"))
		file.close()
	else:
		quit(3)
		return
	if is_instance_valid(game):
		game.started = false
	print("CABIN_NATIVE_RESULT ", JSON.stringify({"completed":completed,"checks":checks,"failures":failures,"survey":survey}))
	quit(0 if completed and failures.is_empty() else 1)
