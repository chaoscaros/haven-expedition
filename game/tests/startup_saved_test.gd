extends SceneTree
## Actual main-scene cold startup with an isolated valid save and viewport events.
## No native desktop input and no access to the player's save for writes.
var checks:=0
var failures:Array[String]=[]
var completed:Array[String]=[]

func _initialize()->void:run.call_deferred()

func check(ok:bool,description:String)->void:
	checks+=1
	if not ok:failures.append(description);printerr("FAIL: ",description)

func settle()->void:
	for ignored in 6:await process_frame

func tap_key(code:int)->void:
	for pressed:bool in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=code;event.physical_keycode=code;event.pressed=pressed
		root.push_input(event,true)

func mouse_button(button:Button,pressed:bool)->void:
	var event:=InputEventMouseButton.new()
	event.position=button.get_global_rect().get_center();event.global_position=event.position
	event.button_index=MOUSE_BUTTON_LEFT;event.pressed=pressed
	root.push_input(event,true)

func run()->void:
	root.size=Vector2i(1280,800)
	var formal:=ProjectSettings.globalize_path("res://../saves/slot1.json")
	var formal_before:=FileAccess.get_sha256(formal) if FileAccess.file_exists(formal) else "absent"
	var isolated:="user://tests/startup-saved-%d-%d/slot.json"%[OS.get_process_id(),Time.get_ticks_usec()]
	var fixture=preload("res://tests/legacy_scene_fixture.gd").new_sim()
	fixture.state.elapsed=123.0;fixture.state.fuel=37.0
	fixture.state.session={"player":[20,0.35,20],"truck":[10,0.35,20],"truck_yaw":0.4,"yaw":0.2,"pitch":-0.1,"driving":false,"deployed":false}
	check(fixture.save_game(isolated),"valid saved journey created only in isolated test directory")
	var isolated_before:=FileAccess.get_sha256(isolated)
	var game=load("res://main.tscn").instantiate()
	root.add_child(game)
	# _ready yields before building the world or presenting the title.
	game.save_path=isolated
	var deadline:=Time.get_ticks_msec()+15000
	while not game.ready_world and Time.get_ticks_msec()<deadline:await process_frame
	check(game.ready_world,"actual cold startup completes")
	if game.ready_world:
		game.verification=true;game.window_focused=true
		game.set_process(false);game.set_physics_process(false)
		for ignored in 60:await process_frame
		check(game.hud.modal_kind=="title" and not game.started,"saved cold startup remains at title without a confirmation")
		var view=game.hud.title_view
		check(view.buttons["continue"].has_focus() and not view.buttons["continue"].disabled,"existing journey is default focused action")
		check(view.buttons["continue"].position.y<view.buttons["new"].position.y,"continue appears above restart")
		check(view.buttons["new"].text=="重新开始…","restart is explicitly named")
		mouse_button(view.buttons["new"],false)
		await settle()
		check(game.hud.modal_kind=="title" and not game.started,"unpaired mouse release cannot activate restart")
		mouse_button(view.buttons["new"],true);mouse_button(view.buttons["new"],false)
		await settle()
		check(game.hud.modal_kind=="confirm" and not game.started,"intentional restart click opens confirmation without starting")
		check(game.hud.modal.size.x<=600 and game.hud.modal.size.y<=260,"actual main restart uses compact dialog")
		var focused:=root.gui_get_focus_owner() as Button
		check(focused!=null and focused.text.begins_with("取消"),"actual restart defaults to cancel")
		tap_key(KEY_ENTER)
		await settle()
		check(game.hud.modal_kind=="title" and not game.started,"Enter on confirmation returns to title without restarting")
		check(FileAccess.get_sha256(isolated)==isolated_before,"opening and cancelling restart preserves isolated save bytes")
		check(view.buttons["continue"].has_focus(),"cancel returns focus to continue")
		tap_key(KEY_ENTER)
		await settle()
		check(game.started and not game.hud.modal.visible,"Enter on continue loads the existing journey")
		check(is_equal_approx(game.sim.state.elapsed,123.0) and is_equal_approx(game.sim.state.fuel,37.0),"continue preserves saved progression rather than creating a fresh run")
		check(game.player.position.is_equal_approx(Vector3(20,0.35,20)),"continue restores saved player position")
		check(FileAccess.get_sha256(isolated)==isolated_before,"startup and continue never rewrite isolated save")
		completed.append("saved-startup-cancel-continue")
	game.started=false;game.queue_free()
	await settle()
	var formal_after:=FileAccess.get_sha256(formal) if FileAccess.file_exists(formal) else "absent"
	check(formal_before==formal_after,"formal player save remains byte-identical")
	check(completed==["saved-startup-cancel-continue"],"saved startup scenario completes")
	var report={"checks":checks,"failures":failures,"scope":"Headless actual main cold startup with isolated saved journey; actual viewport mouse/keyboard events; not an RDP user playtest.","formal_save_before":formal_before,"formal_save_after":formal_after,"isolated_save":isolated,"isolated_save_unchanged":FileAccess.get_sha256(isolated)==isolated_before}
	var file=FileAccess.open("res://../evidence/startup-saved-test-v0117.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	else:check(false,"startup report opens")
	print("STARTUP_SAVED_TEST: %d checks, %d failures"%[checks,failures.size()])
	quit(0 if failures.is_empty() else 1)
