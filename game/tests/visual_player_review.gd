extends "res://tests/visual_cabin_review.gd"
## Test-only inspection camera; no new production gameplay camera or OS input.
var inspection: Camera3D

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):
			output_dir = arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name() == "headless":
		quit(2)
		return
	root.gui_disable_input = true
	game = load("res://main.tscn").instantiate()
	if not game.has_method("_update_player_visual"):
		check(false, "production main script provides player visual integration")
		_finish(false)
		return
	root.add_child(game)
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)
	while not game.ready_world:
		await process_frame
	check(game.remote_preview and game.save_path.is_empty(), "isolated production main")
	game.verification = true
	game.set_process(false)
	game.set_physics_process(false)
	game.window_focused = true
	root.size = Vector2i(1280, 720)
	root.content_scale_size = Vector2i(1440, 810)
	game._new_game()
	Engine.max_fps = 60
	var grounding: Dictionary = await capture_grounding.settle(game)
	check(bool(grounding.ok), "truck physically grounded")
	if not grounding.ok:
		_finish(false)
		return
	inspection = Camera3D.new()
	inspection.fov = 43
	game.add_child(inspection)
	inspection.make_current()
	game.player.position = game.truck.position + Vector3(2.7, 0, 0)
	game._update_interaction()
	game._interact()
	game._update_player_visual(0.0, false)
	game._update_interaction()
	game._refresh_hud(0.0)
	game.hud.clear_toast()
	check(game.driving and bool(game.player_visual.debug_snapshot().driving), "actual enter shows driver")
	check(game.hud.prompt.text.contains("下车"), "driving capture displays actual exit interaction prompt")
	view_vehicle(Vector3(-0.53,1.93,-3.3), Vector3(-0.43,1.76,-1.0))
	if not await capture_view({"label":"player-driver-windshield","description":"Actual seated driver through production windshield; independent close inspection camera, not new gameplay camera."}):
		_finish(false)
		return
	view_vehicle(Vector3(-2.0,1.88,-1.0), Vector3(-0.43,1.72,-1.03))
	if not await capture_view({"label":"player-driver-side","description":"Seated character and hands viewed through production side glazing."}):
		_finish(false)
		return
	check(game._exit_vehicle(), "actual exit finds safe standing position")
	game.player.velocity = Vector3.ZERO
	for tick in 20:
		await physics_frame
		game._physics_process(1.0 / 60.0)
	game.pitch = -1.35 # Existing production look-down limit, no camera override.
	game._update_camera(1.0)
	game._update_player_visual(0.0, false)
	game.camera.make_current()
	game._update_interaction()
	game._refresh_hud(0.0)
	game.hud.clear_toast()
	if not await capture_view({"label":"player-first-person-body","description":"Production first-person camera looking down after actual exit: authored jacket/trousers/boots, no duplicate seated dummy."}):
		_finish(false)
		return
	inspection.make_current()
	game.yaw = 0.0
	pose_full_body(0.0, false)
	view_standing()
	if not await capture_view({"label":"player-standing-inspection","description":"Test-only third-person composition restores head visibility to inspect full authored standing character. No added gameplay camera."}):
		_finish(false)
		return
	var start: Vector3 = game.player.position
	key(KEY_W, true)
	for tick in 10:
		await physics_frame
		game._physics_process(1.0 / 60.0)
		pose_full_body(1.0 / 60.0, true)
	key(KEY_W, false)
	view_standing()
	if not await capture_view({"label":"player-walking-phase-a","description":"First pose during actual production walking, test inspection camera follows player; body animation uses production velocity."}):
		_finish(false)
		return
	key(KEY_W, true)
	for tick in 12:
		await physics_frame
		game._physics_process(1.0 / 60.0)
		pose_full_body(1.0 / 60.0, true)
	key(KEY_W, false)
	view_standing()
	if not await capture_view({"label":"player-walking-phase-b","description":"Second pose twelve physics steps later; actual displacement and limb motion, frozen only for capture."}):
		_finish(false)
		return
	check(game.player.position.distance_to(start) > 0.4, "motion captures include actual player displacement")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE and game.save_path.is_empty(), "free cursor and save isolation retained")
	_finish(true)

func key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func view_vehicle(eye: Vector3, target: Vector3) -> void:
	inspection.global_position = game.car_visual.to_global(eye)
	inspection.look_at(game.car_visual.to_global(target))

func capture_view(view: Dictionary) -> bool:
	var captured: bool = await super.capture_view(view)
	if captured:
		var active: Camera3D = root.get_camera_3d()
		screenshots[-1]["camera_position"] = str(active.global_position)
		screenshots[-1]["camera_rotation"] = str(active.global_rotation)
		screenshots[-1]["test_only_inspection_camera"] = active == inspection
	return captured

func pose_full_body(delta: float, animate: bool) -> void:
	var pose := Transform3D(Basis(Vector3.UP, game.yaw), game.player.global_position)
	game.player_visual.update_actor(delta, pose, game.car_visual.global_transform, false, game.player.velocity, game.steer, animate, true)

func view_standing() -> void:
	inspection.global_position = game.player.global_position + Vector3(1.75,1.40,-3.0)
	inspection.look_at(game.player.global_position + Vector3(0,0.91,0))

func _finish(completed: bool) -> void:
	key(KEY_W, false)
	var report := {"completed":completed,"checks":checks,"failures":failures,"screenshots":screenshots,
		"renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),
		"private_noninput_desktop":true,"input_disabled":true,"resolution":[1280,720],
		"scope":"Six staged native views: driver front/side, production first-person body, test-only full-body standing and two actual walking poses. No production camera change, physical-input, RDP or performance claim."}
	var file := FileAccess.open(output_dir.path_join("player-render-review.json"), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report,"\t"))
		file.close()
	else:
		quit(3)
		return
	if is_instance_valid(game) and game.has_method("_update_player_visual"):
		game.started = false
	print("PLAYER_NATIVE_RESULT ", JSON.stringify({"completed":completed,"checks":checks,"failures":failures}))
	quit(0 if completed and failures.is_empty() else 1)
