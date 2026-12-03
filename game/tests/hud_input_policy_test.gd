extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Headless-only real main input and modal entry points. Never run on native desktop.
var game
var checks:=0
var failures:Array[String]=[]
var layouts:Array=[]
var save_digest:=""
var capture_supported:=false
var skipped:Array=[]
func _initialize()->void:run.call_deferred()
func check(ok:bool,title:String)->void:
	checks+=1
	if not ok:failures.append(title);printerr("HUD_INPUT_FAIL: ",title)
func settle()->void:
	for frame in 4:await process_frame
func key(code:Key)->void:
	for pressed in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=code;event.physical_keycode=code;event.pressed=pressed
		root.push_input(event,true)
func mouse(point:Vector2,relative:Vector2)->void:
	var event:=InputEventMouseMotion.new()
	event.position=point;event.global_position=point;event.relative=relative;event.screen_relative=relative
	root.push_input(event,true)
func click(point:Vector2)->void:
	for pressed in [true,false]:
		var event:=InputEventMouseButton.new()
		event.position=point;event.global_position=point;event.button_index=MOUSE_BUTTON_LEFT;event.pressed=pressed
		root.push_input(event,true)
func digest()->String:
	return FileAccess.get_sha256("res://../saves/slot1.json") if FileAccess.file_exists("res://../saves/slot1.json") else "absent"
func expect_pointer(mode:int,title:String)->void:
	if mode==Input.MOUSE_MODE_CAPTURED and not capture_supported:
		skipped.append({"name":title,"reason":"Headless DisplayServer stays VISIBLE after CAPTURED request; native capture is not mocked or claimed."})
	else:check(Input.mouse_mode==mode,title)
func run()->void:
	if DisplayServer.get_name()!="headless" or not OS.get_cmdline_user_args().has("--remote-preview"):
		printerr("HUD_INPUT_REQUIRES_HEADLESS_REMOTE_PREVIEW");quit(2);return
	save_digest=digest()
	Input.mouse_mode=Input.MOUSE_MODE_CAPTURED
	capture_supported=Input.mouse_mode==Input.MOUSE_MODE_CAPTURED
	Input.mouse_mode=Input.MOUSE_MODE_VISIBLE
	game=load("res://main.tscn").instantiate();root.add_child(game)
	var deadline:=Time.get_ticks_msec()+10000
	while not game.ready_world and Time.get_ticks_msec()<deadline:await process_frame
	check(game.ready_world and game.remote_preview and game.save_path.is_empty(),"real main loads without acquiring player save path")
	if not game.ready_world or not game.save_path.is_empty():finish();return
	game.verification=true;game.window_focused=true
	game.set_process(false);game.set_physics_process(false)
	LegacyFixture.start_game(game);await settle()
	check(root.content_scale_size==Vector2i(1440,810) and root.content_scale_mode==Window.CONTENT_SCALE_MODE_CANVAS_ITEMS,"real main keeps production canvas scaling")
	var original_state:Dictionary=game.sim.state.duplicate(true)
	for remote in [true,false]:
		# Local policy is safe to test only after the headless backend guard above.
		game.remote_preview=false;game.remote_look=remote;game._sync_pointer_policy()
		var expected_mode:=Input.MOUSE_MODE_VISIBLE if remote else Input.MOUSE_MODE_CAPTURED
		expect_pointer(expected_mode,"initial pointer policy follows remote/local context")
		game.speed=13.0;game.steer=.27;game.player.velocity=Vector3(1,0,2);game.truck.velocity=Vector3(3,0,4)
		key(KEY_J);await settle()
		check(game.hud.task_open and game.hud.task_detail.visible and game.hud.objective.visible,"actual J opens full detail and retains summary")
		check(Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"J opens a free cursor in remote and local mode")
		check(game.speed==13.0 and game.steer==.27 and game.player.velocity==Vector3(1,0,2) and game.truck.velocity==Vector3(3,0,4),"J disclosure does not silently brake gameplay motion")
		var old_yaw:float=game.yaw;var old_pitch:float=game.pitch
		mouse(Vector2(700,350),Vector2(20,10));mouse(Vector2(720,360),Vector2(20,10));await settle()
		check(game.yaw==old_yaw and game.pitch==old_pitch,"task reading blocks actual mouse look even outside its panel")
		key(KEY_RIGHT);game.fallback_keys[KEY_RIGHT]=true;game._keyboard_look(.2);game.fallback_keys.erase(KEY_RIGHT)
		check(game.yaw==old_yaw and game.pitch==old_pitch,"task reading blocks arrow-key camera movement")
		check(not game._world_pointer_position(game.hud.task_detail.get_global_rect().get_center()),"full detail panel blocks world hit routing")
		key(KEY_J);await settle()
		check(not game.hud.task_open,"second J closes full task detail")
		expect_pointer(expected_mode,"closing J restores selected pointer policy")
		check(game.speed==13.0 and game.steer==.27 and game.truck.velocity==Vector3(3,0,4),"closing disclosure preserves gameplay motion")
		key(KEY_I);await settle()
		check(game.hud.vitals.details_open,"actual I reveals exact values")
		expect_pointer(expected_mode,"I disclosure preserves selected pointer policy")
		key(KEY_I);await settle()
		check(not game.hud.vitals.details_open,"second I closes exact values")
		if remote:
			click(game.hud.task_toggle.get_global_rect().get_center());await settle()
			check(game.hud.task_open and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"actual task GUI click shares pointer owner")
			click(game.hud.task_toggle.get_global_rect().get_center());await settle()
			check(not game.hud.task_open,"second actual task click closes disclosure")
	game.remote_preview=true;game.remote_look=true;game._open_cursor()
	check(game.sim.state==original_state,"HUD input does not change simulation inventory or stats")
	for dimensions in [Vector2i(1280,720),Vector2i(1920,1080)]:
		root.size=dimensions;await settle()
		game.player.position=Vector3.ZERO;game.player.reset_physics_interpolation()
		for kind in ["inventory","base","pause"]:
			match kind:
				"inventory":game._show_inventory()
				"base":game._show_base("service")
				"pause":game._show_pause()
			await settle()
			check(game.hud.modal_kind==kind and game.hud.modal.is_visible_in_tree(),"actual %s opens at %s"%[kind,dimensions])
			check(root.get_visible_rect().encloses(game.hud.modal.get_global_rect()),"%s modal fits actual logical viewport at %s"%[kind,dimensions])
			key(KEY_I);key(KEY_J);await settle()
			check(not game.hud.task_open and not game.hud.vitals.details_open and game.hud.modal_kind==kind,"%s modal rejects I/J without closing"%kind)
			check(game.hud.release_button.is_visible_in_tree(),"%s modal preserves explicit release button"%kind)
			layouts.append({"window_pixels":str(dimensions),"modal":kind,"rect":str(game.hud.modal.get_global_rect()),"logical":str(root.get_visible_rect()),"scale":str(root.get_stretch_transform())})
			game._close_panel()
		game._begin_build("floor");await settle();key(KEY_I);key(KEY_J)
		check(game.build_mode and not game.hud.task_open and not game.hud.vitals.details_open,"actual build mode rejects I/J")
		game._end_build();game._close_panel()
	key(KEY_J);await settle();key(KEY_F8);await settle()
	check(not game.hud.task_open and game.hud.modal_kind=="pause" and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"real F8 overrides open disclosure and restores safe pause")
	game._close_panel();key(KEY_I);key(KEY_ESCAPE);await settle()
	check(not game.hud.vitals.details_open and game.hud.modal_kind=="pause" and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"real Esc closes readout into safe pause")
	check(digest()==save_digest and game.save_path.is_empty(),"formal save bytes unchanged throughout input and layout tests")
	finish()
func finish()->void:
	if is_instance_valid(game):game.remote_preview=true;game.remote_look=true;game._open_cursor();game.started=false
	var report:={"checks":checks,"passed":checks-failures.size(),"failures":failures,"skipped_checks":skipped,"headless":true,"native_physical_input":false,"actual_viewport_input":true,"actual_main_scene":true,"layouts":layouts,"save_unchanged":digest()==save_digest}
	var file:=FileAccess.open("res://../evidence/hud-input-v0124-test.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	print("HUD_INPUT_POLICY_RESULT ",JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
