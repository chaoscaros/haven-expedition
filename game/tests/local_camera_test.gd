extends SceneTree
## Real main scene and Viewport input routing; never mock Input.mouse_mode.
## Native execution requires the existing private non-input-desktop launcher and
## its independent external watchdog. Never launch this on the input desktop.
## The parent harness may copy this into a temporary project's visual_review.gd
## and use the unchanged render_visual_review.ps1 World mode (no preview flag).
## Native desktop isolation is attested by that launcher's separate report.

var game
var checks := 0
var failures: Array[String] = []
var skipped: Array[Dictionary] = []
var observations: Dictionary = {}
var output_dir := ""
var save_path := ""
var formal_hash := ""
var capture_supported := false
const ANCHOR := Vector2(650, 380)
const FORMAL_SAVE := "res://../saves/slot1.json"

func _initialize() -> void:
	_run.call_deferred()

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)
		printerr("LOCAL_CAMERA_FAIL: ", description)

func near_angle(actual: float, expected: float, description: String) -> void:
	check(is_finite(actual) and absf(wrapf(actual-expected,-PI,PI)) < 0.00001, description)

func digest() -> String:
	return FileAccess.get_sha256(FORMAL_SAVE) if FileAccess.file_exists(FORMAL_SAVE) else "absent"

func settle(frames: int = 3) -> void:
	for frame in frames: await process_frame

func motion(screen_delta: Vector2, position: Vector2 = ANCHOR, relative_delta: Vector2 = Vector2(-90,70)) -> void:
	var event := InputEventMouseMotion.new()
	event.position = position
	event.global_position = position
	event.relative = relative_delta
	event.screen_relative = screen_delta
	root.push_input(event, true)

func key(code: Key) -> void:
	for pressed in [true,false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event,true)

func expect_capture(description: String) -> void:
	if not capture_supported and DisplayServer.get_name() == "headless":
		skipped.append({"name":description,"reason":"Headless backend does not implement mouse capture; no mocked success."})
	else:
		check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, description)

func no_turn(description: String) -> void:
	var yaw_before: float = game.yaw
	var pitch_before: float = game.pitch
	motion(Vector2(20,10))
	motion(Vector2(20,10),ANCHOR+Vector2(20,10))
	check(game.yaw == yaw_before and game.pitch == pitch_before, description)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	for arg in args:
		if arg.begins_with("--output-dir="): output_dir = arg.trim_prefix("--output-dir=").replace("\\","/").simplify_path().trim_suffix("/")
	if args.has("--remote-preview"):
		printerr("LOCAL_CAMERA_REQUIRES_ORDINARY_STARTUP_WITHOUT_PREVIEW_FLAG")
		quit(2)
		return
	if DisplayServer.get_name() != "headless":
		var evidence_dir := ProjectSettings.globalize_path("res://../evidence").replace("\\","/").simplify_path().trim_suffix("/")
		if output_dir.is_empty() or not output_dir.is_absolute_path() or not DirAccess.dir_exists_absolute(output_dir) or output_dir.get_base_dir().to_lower() != evidence_dir.to_lower() or not output_dir.get_file().begins_with("private-render-"):
			printerr("LOCAL_CAMERA_NATIVE_REQUIRES_EXISTING_PRIVATE_DESKTOP_WATCHDOG_OUTPUT")
			quit(2)
			return
	elif output_dir.is_empty():
		output_dir = ProjectSettings.globalize_path("res://../evidence")
	if not output_dir.is_absolute_path():
		printerr("LOCAL_CAMERA_REPORT_REQUIRES_ABSOLUTE_PATH")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(output_dir)
	formal_hash = digest()
	save_path = ProjectSettings.globalize_path("user://tests/local_camera_%d_%d/slot1.json" % [OS.get_process_id(),Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(save_path.get_base_dir())
	game = load("res://main.tscn").instantiate()
	check(not game.remote_look and not game.remote_preview,"ordinary scene defaults to local relative-look mode before ready")
	root.add_child(game)
	# _ready has yielded at the loading screen; redirect before any user action.
	game.save_path = save_path
	var deadline := Time.get_ticks_msec()+20000
	while not game.ready_world and Time.get_ticks_msec()<deadline: await process_frame
	check(game.ready_world,"production main reaches its title screen")
	if not game.ready_world:
		finish()
		return
	game.set_process(false)
	game.set_physics_process(false)
	game.verification = false
	game.performance_mode = false
	# The private desktop is intentionally never the user's focused desktop.
	# Focus transitions below are explicit production notifications, not OS input.
	game.window_focused = true
	await settle()
	check(not game.remote_look and not game.remote_preview,"ordinary ready does not select remote preview")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE and game.hud.modal.visible,"title keeps its clickable cursor")
	game._on_action("new",null)
	await settle()
	capture_supported = Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	observations["capture_supported"] = capture_supported
	check(game.started and not game.hud.modal.visible and not game.remote_look,"new journey enters ordinary local gameplay")
	expect_capture("new journey captures and hides mouse on the native backend")
	await test_relative_look()
	await test_menus_and_focus()
	await test_save_continue()
	await test_emergency_and_preview()
	check(digest() == formal_hash,"formal player save unchanged")
	finish()

func test_relative_look() -> void:
	# Re-arm through production policy immediately before injecting; the native
	# backend may already have delivered its automatic recenter event at startup.
	game._sync_pointer_policy()
	check(game.ignore_capture_motion,"entering local play arms first-motion guard")
	if not capture_supported:
		no_turn("unsupported capture cannot accidentally turn using absolute coordinates")
		for label in ["first captured event ignored","native screen_relative chain","continuous turn beyond one full revolution","captured pitch uses screen_relative"]:
			skipped.append({"name":label,"reason":"Backend did not capture; production guard retained."})
		return
	var start_yaw: float = game.yaw
	var start_pitch: float = game.pitch
	motion(Vector2(120,40))
	check(game.yaw == start_yaw and game.pitch == start_pitch,"first captured event is discarded to avoid recenter jump")
	check(not game.ignore_capture_motion,"first-event guard clears after actual captured motion")
	var accumulated := 0.0
	for i in 140:
		var before: float = game.yaw
		motion(Vector2(30,0)) # Same absolute pixel each time; only screen_relative advances.
		var step := -30.0*0.0023*float(game.mouse_sensitivity)
		near_angle(game.yaw,before+step,"constant-position native input advances step %d"%i)
		accumulated += wrapf(float(game.yaw)-before,-PI,PI)
	check(absf(accumulated) > TAU,"relative motion turns beyond a full circle without hitting an absolute edge")
	near_angle(game.yaw,start_yaw-140.0*30.0*0.0023*float(game.mouse_sensitivity),"relative look accumulates every event across yaw wrapping")
	var before_yaw: float = game.yaw
	motion(Vector2(0,10))
	check(absf(game.pitch-(start_pitch-10.0*0.0023*float(game.mouse_sensitivity)))<0.00001,"pitch uses screen_relative rather than conflicting relative values")
	near_angle(game.yaw,before_yaw,"vertical delta does not change yaw")
	observations["accumulated_turn_radians"] = accumulated
	observations["constant_absolute_position"] = str(ANCHOR)

func test_menus_and_focus() -> void:
	key(KEY_ESCAPE)
	await settle()
	check(game.hud.modal_kind == "pause" and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"Escape pauses and releases pointer")
	no_turn("pause blocks mouse look")
	game._on_action("close",null)
	await settle()
	expect_capture("continue after pause recaptures")
	key(KEY_TAB)
	await settle()
	check(game.hud.modal_kind == "inventory" and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"Tab opens clickable inventory")
	no_turn("inventory blocks mouse look")
	key(KEY_TAB)
	await settle()
	check(not game.hud.modal.visible,"second Tab closes inventory through production input")
	expect_capture("closing inventory recaptures")
	key(KEY_M)
	await settle()
	check(game.hud.modal_kind == "map" and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"M opens clickable map")
	no_turn("map blocks mouse look")
	game._on_action("close",null)
	await settle()
	expect_capture("closing map recaptures")
	key(KEY_J)
	await settle()
	check(game.hud.task_open and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"task details release pointer")
	no_turn("task details block look outside their panel too")
	key(KEY_J)
	await settle()
	check(not game.hud.task_open,"task detail closes")
	expect_capture("closing task details recaptures")
	game._begin_build("floor")
	await settle()
	check(game.build_mode and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"building releases pointer")
	no_turn("building blocks first-person look")
	game._end_build()
	await settle()
	check(not game.build_mode,"building ends")
	expect_capture("ending building recaptures")
	game.fallback_keys[KEY_W] = true
	game.speed = 8.0
	game.player.velocity = Vector3(1,0,0)
	game.truck.velocity = Vector3(0,0,8)
	game._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await settle()
	check(not game.window_focused and game.hud.modal_kind == "pause" and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"focus loss pauses and releases without changing local preference")
	check(not game.remote_look and game.fallback_keys.is_empty() and game.speed == 0.0 and game.player.velocity == Vector3.ZERO and game.truck.velocity == Vector3.ZERO,"focus loss clears held input and stops motion")
	no_turn("unfocused mouse input cannot turn")
	game._notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await settle()
	check(game.window_focused and game.hud.modal.visible and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"focus return remains paused and clickable")
	no_turn("focus return does not bypass pause")
	game._on_action("close",null)
	await settle()
	expect_capture("explicit resume after focus return recaptures")

func test_save_continue() -> void:
	var saved_yaw: float = game.yaw
	check(game._save(false) and FileAccess.file_exists(save_path),"production save writes only isolated slot")
	check(not game.sim.state.session.settings.has("remote_look"),"save does not persist preview mouse preference")
	game.started = false
	game._show_title()
	await settle()
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"return to title releases pointer")
	game.yaw = .9
	game._on_action("load",null)
	await settle(6)
	check(game.started and not game.load_scene_blocked and not game.hud.modal.visible,"continue loads isolated slot into gameplay")
	check(not game.remote_look and game.save_path == save_path,"continue retains ordinary local process mode and isolated path")
	near_angle(game.yaw,saved_yaw,"continue restores saved view")
	expect_capture("continue from title recaptures")

func test_emergency_and_preview() -> void:
	key(KEY_F8)
	await settle()
	check(game.remote_look and game.hud.modal_kind == "pause" and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"F8 releases pointer into safe paused free-cursor mode")
	game._on_action("close",null)
	await settle()
	check(game.remote_look and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"F8 resume remains free cursor until an explicit setting change")
	game._on_action("settings",null)
	game._on_action("toggle_look_mode",null)
	check(not game.remote_look and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"selecting local in settings keeps menu clickable")
	game._on_action("close",null)
	await settle()
	expect_capture("explicit local selection recaptures on return to game")
	game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-seconds=90"]))
	check(game.remote_preview and game.remote_look and game.save_path.is_empty(),"explicit remote preview clears save path and selects free cursor")
	game._sync_pointer_policy()
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"preview never captures")
	game._on_action("toggle_look_mode",null)
	check(game.remote_look and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"preview rejects switching into capture")
	game.remote_look = false
	game._sync_pointer_policy()
	check(game.remote_look and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"preview policy corrects any unexpected local flag")
	check(game._save(false),"preview save is a safe no-op without an isolated path")

func finish() -> void:
	if is_instance_valid(game):
		game.started = false
		game.remote_preview = true
		game.remote_look = true
		game.save_path = ""
		game._open_cursor()
	var report := {
		"test":"local_camera_test","checks":checks,"passed":checks-failures.size(),"failures":failures,"skipped_checks":skipped,
		"headless":DisplayServer.get_name() == "headless","display_server":DisplayServer.get_name(),
		"native_physical_input":false,"actual_viewport_input":true,"capture_supported":capture_supported,
		"desktop_isolation":"Native run requires companion launcher.json: private non-input desktop and external watchdog; this report alone does not attest isolation.",
		"observations":observations,"formal_save_unchanged":digest() == formal_hash,
		"source_sha256":{"main.gd":FileAccess.get_sha256("res://scripts/main.gd")},
		"scope":"Synthetic Viewport input on real main scene; capture result is observed, never mocked. Does not certify physical mouse or remote-client behavior."
	}
	var file := FileAccess.open(output_dir.path_join("local-camera-review.json"),FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report,"\t"))
		file.close()
	else:
		printerr("LOCAL_CAMERA_REPORT_WRITE_FAILED")
		quit(3)
		return
	if not save_path.is_empty():
		for suffix in ["",".bak",".tmp",".swap"]:
			if FileAccess.file_exists(save_path+suffix): DirAccess.remove_absolute(save_path+suffix)
		DirAccess.remove_absolute(save_path.get_base_dir())
	print("LOCAL_CAMERA_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"skipped":skipped.size(),"capture_supported":capture_supported}))
	quit(0 if failures.is_empty() else 1)
