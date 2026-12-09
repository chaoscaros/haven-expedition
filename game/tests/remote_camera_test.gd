extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Real scene and Viewport routing, with no native window or capture mock.
var game
var checks := 0
var failures: Array[String] = []
var skipped: Array[Dictionary] = []
var subprocess_evidence: Dictionary = {}
var preview_window_evidence: Dictionary = {}
const SAVE := "user://tests/remote_camera_save.json"
const ANCHOR := Vector2(600, 330)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 30000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world, "main world reaches ready")
	if not game.ready_world:
		finish()
		return
	game.set_process(false)
	game.set_physics_process(false)
	game.save_path = ProjectSettings.globalize_path(SAVE)
	game.verification = false
	game.performance_mode = false
	await settle()
	await test_angles()
	await test_hud_filters()
	await test_focus_and_window()
	await test_lifecycle()
	await test_release_and_local()
	await test_preview()
	test_preview_exit()
	game.remote_preview = false
	game.started = false
	game.queue_free()
	await process_frame
	for suffix in ["", ".bak", ".tmp", ".swap"]:remove_file(SAVE + suffix)
	finish()

func settle() -> void:
	await process_frame
	await process_frame

func check(condition: bool, text: String) -> void:
	checks += 1
	if not condition:failures.append(text)

func near(actual: float, expected: float, text: String) -> void:
	check(is_finite(actual) and absf(actual-expected)<0.00001, "%s (%.6f vs %.6f)" % [text,actual,expected])

func angles() -> Array:
	return [game.yaw,game.pitch,game.car_orbit,game.car_pitch]

func unchanged(before: Array, text: String) -> void:
	check(before==angles(), text)

func motion(position: Vector2, mask: int = 0, relative: Vector2 = Vector2.ZERO, screen: Vector2 = Vector2.ZERO) -> void:
	var e := InputEventMouseMotion.new()
	e.position=position
	e.global_position=position
	e.button_mask=mask
	e.relative=relative
	e.screen_relative=screen
	root.push_input(e,true)

func held(code: int, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode=code
	e.physical_keycode=KEY_PAUSE
	e.pressed=pressed
	root.push_input(e,true)

func key(code: int) -> void:
	held(code,true)
	held(code,false)

func resume() -> void:
	game.remote_preview=false
	game.remote_look=true
	game.driving=false
	game._on_action("close",null)
	game._sync_pointer_policy()

func first(text: String) -> void:
	var before:=angles()
	motion(ANCHOR)
	unchanged(before,text)
	check(game.look_sample_valid,"first safe sample establishes reference")

func test_angles() -> void:
	check(not game.remote_look,"normal startup defaults to local relative look")
	game.remote_look=true # Explicit free-cursor fixture, separate from normal startup.
	game._on_action("new",null)
	LegacyFixture.prepare_scene(game)
	await settle()
	check(Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"new game leaves pointer visible")
	check(not game.hud.blocks_world_pointer(ANCHOR),"fixed first sample lies in world area")
	first("first no-button sample does not turn")
	var before:=angles()
	motion(ANCHOR+Vector2(20,10),0,Vector2(-900,800),Vector2(1400,-1500))
	near(game.yaw,wrapf(before[0]-20*0.0023*game.mouse_sensitivity,-PI,PI),"no-button walking yaw uses absolute delta")
	near(game.pitch,before[1]-10*0.0023*game.mouse_sensitivity,"no-button walking pitch uses absolute delta")
	near(game.car_orbit,before[2],"walking leaves car orbit unchanged")
	near(game.car_pitch,before[3],"walking leaves car pitch unchanged")
	check(Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"remote turn never captures pointer")
	game.driving=true
	game.car_orbit=0
	game.car_pitch=-0.24
	game._reset_look_reference()
	first("vehicle first sample does not turn")
	before=angles()
	motion(ANCHOR+Vector2(25,-12),0,Vector2(-800,800),Vector2(-800,800))
	near(game.car_orbit,-25*0.003*game.mouse_sensitivity,"vehicle orbit follows no-button absolute delta")
	near(game.car_pitch,-0.24+12*0.002*game.mouse_sensitivity,"vehicle pitch follows absolute delta")
	near(game.yaw,before[0],"vehicle leaves walking yaw unchanged")
	near(game.pitch,before[1],"vehicle leaves walking pitch unchanged")
	game.driving=false

func test_hud_filters() -> void:
	resume()
	await settle()
	var control: Button=null
	for child in game.hud.root.find_children("*","Button",true,false):
		if child.text.contains("释放鼠标"):control=child;break
	check(control!=null,"production HUD release control exists")
	if control!=null:
		var p:Vector2=control.get_global_rect().get_center()
		check(game.hud.blocks_world_pointer(p),"HUD hit test uses event coordinates")
		first("HUD crossing starts with finite reference")
		var before:=angles()
		held(KEY_W,true)
		game.speed=7
		game.truck.velocity=Vector3(0,0,7)
		motion(p)
		unchanged(before,"HUD entry does not turn")
		check(not game.look_sample_valid,"HUD entry invalidates reference before GUI consumes motion")
		check(game._key_down(KEY_W),"HUD entry does not clear held W")
		near(game.speed,7,"HUD entry does not stop vehicle")
		check(game.truck.velocity==Vector3(0,0,7),"HUD entry preserves velocity")
		first("HUD exit first sample does not jump")
		motion(ANCHOR+Vector2(6,0))
		check(angles()!=before,"HUD exit second sample turns normally")
		held(KEY_W,false)
		game.speed=0
		game.truck.velocity=Vector3.ZERO
	game._reset_look_reference()
	first("button filter initializes")
	var stable:=angles()
	motion(ANCHOR+Vector2(10,5),MOUSE_BUTTON_MASK_RIGHT)
	unchanged(stable,"held mouse button prevents no-button remote look")
	check(not game.look_sample_valid,"button mask clears reference")
	first("button release first sample cannot jump")
	motion(ANCHOR+Vector2(161,0))
	unchanged(stable,"single jump over 160 pixels rejected")
	motion(ANCHOR+Vector2(165,0))
	check(angles()!=stable,"small movement after a jump uses finite updated reference")
	for p in [Vector2(NAN,330),Vector2(INF,330),Vector2(-1,330)]:
		stable=angles()
		motion(p)
		unchanged(stable,"NaN/Inf/outside event cannot poison camera")
		check(not game.look_sample_valid,"invalid position clears reference")
		first("return after invalid event initializes safely")

func test_focus_and_window() -> void:
	resume()
	await settle()
	for notice in [Node.NOTIFICATION_WM_MOUSE_EXIT,Node.NOTIFICATION_WM_MOUSE_ENTER,Node.NOTIFICATION_WM_SIZE_CHANGED]:
		motion(ANCHOR)
		motion(ANCHOR+Vector2(8,2))
		game._notification(notice)
		check(not game.look_sample_valid,"window transition clears reference")
		first("window transition return cannot jump")
	held(KEY_W,true)
	game.speed=9
	game.player.velocity=Vector3(2,0,0)
	game.truck.velocity=Vector3(0,0,9)
	game._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await settle()
	check(game.hud.modal.visible and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"focus loss pauses and releases")
	check(not game.look_sample_valid and game.fallback_keys.is_empty(),"focus loss clears input and reference")
	near(game.speed,0,"focus loss stops speed")
	check(game.player.velocity==Vector3.ZERO and game.truck.velocity==Vector3.ZERO,"focus loss stops actors")
	var before:=angles()
	motion(ANCHOR+Vector2(10,0))
	unchanged(before,"unfocused movement ignored")
	game._notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await settle()
	check(game.hud.modal.visible and not game.look_sample_valid,"focus return resets reference and remains paused")
	motion(ANCHOR)
	unchanged(before,"paused focus return cannot turn")
	game._on_action("close",null)
	await settle()
	first("explicit resume first sample cannot jump")

func test_lifecycle() -> void:
	game._on_action("pause",null)
	await settle()
	var before:=angles()
	motion(ANCHOR)
	motion(ANCHOR+Vector2(10,5))
	unchanged(before,"consecutive menu motions cannot turn")
	key(KEY_ESCAPE)
	await settle()
	first("pause close resets reference")
	game._on_action("build",null)
	await settle()
	before=angles()
	motion(ANCHOR)
	motion(ANCHOR+Vector2(10,0))
	unchanged(before,"building UI prevents world-camera motion")
	check(not game.look_sample_valid,"building clears reference")
	game._on_action("build_end",null)
	await settle()
	check(Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"ending construction does not capture")
	first("ending build first sample cannot jump")
	check(game._save(false),"isolated camera fixture saves")
	check(not game.sim.state.session.settings.has("remote_look"),"camera mode not saved in settings")
	var old:Dictionary=JSON.parse_string(FileAccess.get_file_as_string(SAVE))
	var resources:Dictionary=old.state.materials.duplicate()
	old.state.session.erase("settings")
	write_text(SAVE,JSON.stringify(old))
	game._on_action("load",null)
	await settle()
	check(game.remote_look and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"legacy load retains safe process mode")
	check(game.sim.state.materials==resources and game.sim.state.sites==old.state.sites,"legacy load preserves inventory and ownership")
	first("load resets first sample")
	game._on_action("new",null)
	LegacyFixture.prepare_scene(game)
	await settle()
	check(game.remote_look and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"new journey retains safe process mode")
	first("new journey cannot inherit old pointer reference")

func test_release_and_local() -> void:
	held(KEY_RIGHT,true)
	var before:=angles()
	var position:Vector3=game.player.position
	game._keyboard_look(0.1)
	check(angles()!=before,"arrow fallback supplements edge-limited camera")
	check(game.player.position==position and not game._key_down(KEY_W),"arrow camera does not inject walking")
	held(KEY_RIGHT,false)
	before=angles()
	game._keyboard_look(0.1)
	unchanged(before,"arrow release stops turning")
	key(KEY_ESCAPE)
	await settle()
	check(game.hud.modal.visible and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"priority Escape pauses")
	var buttons:Array=game.hud.modal_rows.find_children("*","Button",true,false)
	if not buttons.is_empty():buttons[0].grab_focus()
	key(KEY_ESCAPE)
	await settle()
	check(not game.hud.modal.visible,"Escape closes focused GUI exactly once")
	first("Escape resume resets sample")
	check(game._save(false),"save before local preference test succeeds")
	game.remote_look=false
	game._sync_pointer_policy()
	game._on_action("load",null)
	await settle()
	check(not game.remote_look,"load does not overwrite this-process local preference")
	if Input.mouse_mode!=Input.MOUSE_MODE_CAPTURED:
		for name in ["Local actual capture","Captured yaw screen_relative chain","Captured pitch screen_relative chain"]:
			skipped.append({"name":name,"reason":"Headless DisplayServer remains VISIBLE; production capture guard unchanged, no mock."})
		check(game.ignore_capture_motion,"local transition arms first-capture-event guard")
		before=angles()
		motion(ANCHOR,0,Vector2(100,100),Vector2(20,10))
		unchanged(before,"uncaptured headless local input safely ignored")
	else:
		check(true,"local capture supported")
		before=angles()
		motion(ANCHOR,0,Vector2(100,100),Vector2(20,10))
		unchanged(before,"first captured motion ignored")
		motion(ANCHOR,0,Vector2(100,100),Vector2(20,10))
		near(game.yaw,before[0]-20*0.0023*game.mouse_sensitivity,"local yaw uses screen_relative")
		near(game.pitch,before[1]-10*0.0023*game.mouse_sensitivity,"local pitch uses screen_relative")
	game.fallback_keys[KEY_W]=true
	game.speed=8
	game.truck.velocity=Vector3(0,0,8)
	key(KEY_F8)
	await settle()
	check(game.remote_look and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"F8 restores safe remote mode")
	check(game.hud.modal.visible and not game.look_sample_valid,"F8 pauses and invalidates reference")
	check(game.fallback_keys.is_empty() and game.truck.velocity==Vector3.ZERO,"F8 clears keys and stops actors")
	near(game.speed,0,"F8 stops commanded speed")
	game._on_action("close",null)
	await settle()
	first("F8 resume first sample cannot jump")

func test_preview() -> void:
	var normal:=ProjectSettings.globalize_path("user://tests/preview_fixture/saves/slot1.json")
	write_text(normal,"normal-save-sentinel")
	game.save_path=normal
	var start:=Time.get_ticks_msec()
	game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-seconds=999"]))
	check(game.remote_preview and game.remote_look and game.save_path.is_empty(),"preview without directory disables save path")
	check(game.preview_deadline_msec-start>=89900 and game.preview_deadline_msec-start<=90100,"preview max clamps to ninety monotonic seconds")
	var prior:Dictionary=game.sim.state.duplicate(true)
	check(game._save(false),"no-directory preview save safely skips")
	game._load()
	check(game.sim.state==prior,"empty-path preview load preserves state")
	check(FileAccess.get_file_as_string(normal)=="normal-save-sentinel","preview cannot alter normal-path sentinel")
	game._on_action("toggle_look_mode",null)
	check(game.remote_look,"preview forbids local-mode switch")
	game.remote_look=false
	game._sync_pointer_policy()
	check(game.remote_look and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"preview policy forces remote after unexpected flag change")
	var mode_before:int=DisplayServer.window_get_mode()
	key(KEY_F11)
	var mode_after:int=DisplayServer.window_get_mode()
	preview_window_evidence={"before_f11":mode_before,"after_f11":mode_after,"native_window_available":false}
	check(mode_after==mode_before,"preview F11 leaves platform-reported window state unchanged")
	check(game.hud.message.text.contains("限时远程预览保持窗口模式"),"F11 reaches production preview-rejection branch")
	for value in ["0","-2","invalid"]:
		game.save_path=normal
		start=Time.get_ticks_msec()
		game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-seconds="+value]))
		check(game.preview_deadline_msec-start>=900 and game.preview_deadline_msec-start<=1100,"preview minimum clamps to one second")
	game.save_path=normal
	game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-save-dir="+normal.get_base_dir()]))
	check(game.save_path.is_empty(),"preview rejects normal slot as isolated directory")
	game.save_path=normal
	game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-save-dir=relative/path"]))
	check(game.save_path.is_empty(),"preview rejects relative directory")
	game.save_path=normal
	game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-save-dir="+ProjectSettings.globalize_path("user://tests/arbitrary_copy")]))
	check(game.save_path.is_empty(),"preview rejects arbitrary absolute directory outside launcher layout")
	var isolated:=ProjectSettings.globalize_path("user://tests/preview_fixture/saves/remote-preview/session-test/saves").replace("\\","/")
	game.save_path=normal
	game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-save-dir="+isolated]))
	check(game.save_path==isolated.path_join("slot1.json"),"preview accepts launcher's isolated session saves layout")
	game.save_path=isolated.path_join("slot1.json")
	game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-save-dir="+isolated]))
	check(game.save_path==isolated.path_join("slot1.json"),"preview accepts copy even when executable default already equals isolated slot")
	game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-save-dir="+isolated+"/../../.."]))
	check(game.save_path.is_empty(),"normalized traversal back to formal saves is rejected")
	game._configure_remote_preview(PackedStringArray(["--remote-preview","--preview-save-dir="+isolated.replace("/","\\")+"\\"]))
	check(game.save_path==isolated.path_join("slot1.json"),"Windows separators and trailing slash normalize to same isolated slot")
	check(game._save(false) and FileAccess.file_exists(game.save_path),"preview writes isolated slot only")
	check(FileAccess.get_file_as_string(normal)=="normal-save-sentinel","isolated write preserves normal sentinel")
	var fixture_save:String=game.save_path
	game.remote_preview=false
	game.save_path=ProjectSettings.globalize_path(SAVE)
	for suffix in ["",".bak",".tmp",".swap"]:remove_file(fixture_save+suffix)
	remove_file(normal)

func test_preview_exit() -> void:
	var output:Array=[]
	var start:=Time.get_ticks_msec()
	# This fixture asserts both a loaded world and timed exit. The title now
	# performs real physics settling; a 1s preview can correctly expire while
	# loading, before the fixture is allowed to print its ready marker.
	var code:=OS.execute(OS.get_executable_path(),PackedStringArray(["--headless","--path",ProjectSettings.globalize_path("res://"),"--script","res://tests/remote_preview_exit_test.gd","--","--remote-preview","--preview-seconds=3"]),output,true)
	var elapsed:=Time.get_ticks_msec()-start
	var joined:="".join(output)
	subprocess_evidence={"exit_code":code,"elapsed_ms":elapsed,"ready":joined.contains("PREVIEW_EXIT_FIXTURE_READY"),"timeout":joined.contains("PREVIEW_EXIT_TIMEOUT")}
	check(code==0,"real headless preview subprocess exits at production deadline")
	check(joined.contains("PREVIEW_EXIT_FIXTURE_READY"),"preview subprocess reaches real world")
	check(not joined.contains("PREVIEW_EXIT_TIMEOUT") and elapsed>=2900 and elapsed<6500,"production secondary exit is bounded by monotonic time")

func write_text(path:String, value:String) -> void:
	var full:=ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(full.get_base_dir())
	var file:=FileAccess.open(full,FileAccess.WRITE)
	file.store_string(value)
	file.close()

func remove_file(path:String) -> void:
	if FileAccess.file_exists(path):DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func finish() -> void:
	var report:={
		"schema_version":2,"test":"remote_camera_test","input_model":"unheld_absolute_pointer_two_samples",
		"preflight_context_hash":"4df486c801528d1c319d5110e44316e436176ec74118048740d30927f3469fb5",
		"headless":true,"display_server":DisplayServer.get_name(),"timestamp_utc":Time.get_datetime_string_from_system(true),
		"counts":{"executed":checks,"passed":checks-failures.size(),"failed":failures.size(),"skipped":skipped.size()},
		"failures":failures,"skipped_checks":skipped,"preview_subprocess":subprocess_evidence,"preview_window":preview_window_evidence,
		"source_sha256":{"main.gd":FileAccess.get_sha256("res://scripts/main.gd"),"hud.gd":FileAccess.get_sha256("res://scripts/hud.gd"),"remote_camera_test.gd":FileAccess.get_sha256("res://tests/remote_camera_test.gd"),"remote_preview_exit_test.gd":FileAccess.get_sha256("res://tests/remote_preview_exit_test.gd")},
		"scope":["Real main.tscn; all motion/key events routed once by Viewport.push_input.",
			"No-button absolute samples verify walking and vehicle camera angles.",
			"Fixed initial sample and focus/input recovery apply the supplied local-research acceptance guidance.",
			"HUD layouts settle before coordinate assertions; hover must preserve held W and vehicle speed.",
			"Headless cannot prove native capture. Production guards were not replaced.",
			"F11 rejection is checked through production input and unchanged platform state; actual native window mode cannot be verified headless.",
			"Deliberately injecting NaN/Inf via real Viewport routing can produce a Godot finite-normalization warning; camera angle preservation is asserted.",
			"Preview uses synthetic sentinel and isolated save paths plus a real headless deadline subprocess.",
			"No graphical game launched and no player save read or modified."]
	}
	write_text("res://../evidence/remote-camera-test.json",JSON.stringify(report,"\t"))
	print("REMOTE_CAMERA_TEST: %d executed, %d failures, %d skipped; no-button production viewport input" % [checks,failures.size(),skipped.size()])
	for failure in failures:printerr("FAIL: ",failure)
	quit(0 if failures.is_empty() else 1)
