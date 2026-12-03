extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Actual main input/actions with positioned fixtures and explicitly stepped work.
## No native-render/performance claim. Only this test's evidence save is written.
var game
var checks:=0
var failures:Array[String]=[]
var findings:Array[Dictionary]=[]
var observations:Dictionary={}
var formal_path:=""
var formal_hash:=""
var isolated_save:=""
var expect_fixed:=false

func _initialize()->void:
	_run.call_deferred()

func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("INTERACTION_BOUNDARY_FAIL: ",label)

func digest(path:String)->String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func tap(code:int)->void:
	for pressed:bool in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=code;event.physical_keycode=code;event.pressed=pressed
		Input.parse_input_event(event);Input.flush_buffered_events()

func settle()->void:
	await physics_frame
	await physics_frame
	await process_frame

func resources()->Dictionary:
	var s:Dictionary=game.sim.state
	return {"materials":s.materials.duplicate(true),"base_fuel":s.base_fuel,"fuel":s.fuel,"cargo":s.cargo.duplicate(true),"vehicle":s.vehicle.duplicate(true),"food_bundles":s.food_bundles,"repair_kits":s.repair_kits}

func fresh()->void:
	LegacyFixture.start_game(game)
	game.window_focused=true
	game.save_timer=0.0
	await settle()

func bench()->void:
	await fresh()
	game.sim.state.materials={"S":100,"M":20,"E":20,"P":100}
	game.sim.state.base_fuel=50.0
	game.sim.state.fuel=30.0
	check(game.sim.build_facility("service_bench",Vector2i(20,8)).ok,"fixture builds bench via simulation")
	game._sync_buildings()
	game.player.position=Vector3(40,0.35,18.4)
	game.truck.position=Vector3(40,0.35,23)
	game.player.reset_physics_interpolation();game.truck.reset_physics_interpolation()
	game.sim.state.vehicle.mobility=20.0
	await settle()
	check(game._facility_accessible("service_bench"),"positioned bench is actually accessible")
	check(game._facility_vehicle_near("service_bench"),"positioned vehicle meets actual work radius")

func start_work()->void:
	game._start_facility_work("service_bench","mobility")
	check(game.busy.get("kind","")=="facility","real facility action enters busy")
	game._update_work(2.0)

func _run()->void:
	expect_fixed=OS.get_cmdline_user_args().has("--expect-fixed")
	formal_path=ProjectSettings.globalize_path("res://../saves/slot1.json")
	formal_hash=digest(formal_path)
	isolated_save=ProjectSettings.globalize_path("res://../evidence/interaction-boundary-v0111-slot.json")
	observations={"method":"Actual main input/action callbacks; positioned fixtures, explicitly stepped work and paused physics. Headless only.","main_sha256_start":digest("res://scripts/main.gd"),"simulation_sha256_start":digest("res://scripts/simulation.gd")}
	game=load("res://main.tscn").instantiate()
	root.add_child(game);game.save_path=""
	var deadline:=Time.get_ticks_msec()+30000
	while not game.ready_world and Time.get_ticks_msec()<deadline:await process_frame
	check(game.ready_world,"actual main reaches ready_world")
	if not game.ready_world:finish();return
	game.set_process(false);game.set_physics_process(false)
	game.verification=true;game.save_path=isolated_save;game.window_focused=true
	Engine.max_fps=0
	check(game.hud.has_method("show_inventory"),"inventory HUD interface exists")
	if not game.hud.has_method("show_inventory"):finish();return
	await test_supplies()
	await test_inventory_tab_focus()
	await test_busy_menus()
	await test_cancel_and_enter_exit()
	await test_busy_build()
	await test_busy_workshop()
	await test_remove_active_station()
	await test_session_reset()
	check(digest(formal_path)==formal_hash,"formal slot1 SHA256 unchanged")
	finish()

func test_inventory_tab_focus()->void:
	await fresh()
	for item_id:String in ["food","repair_kit","F"]:
		tap(KEY_TAB)
		await settle()
		check(game.hud.modal.visible and game.hud.modal_kind=="inventory","Tab opens inventory for focused "+item_id)
		var card:Button=game.hud.inventory_view.card_buttons[item_id]
		card.grab_focus()
		check(root.gui_get_focus_owner()==card,"actual GUI focus belongs to inventory card "+item_id)
		tap(KEY_TAB)
		check(not game.hud.modal.visible,"Tab closes inventory before focused card consumes traversal: "+item_id)

func test_supplies()->void:
	await fresh()
	game.player.position=game.truck.position+Vector3(2.7,0,0)
	var before:=resources()
	game._show_inventory()
	check(not game._inventory_action_error("eat").is_empty(),"full food and water have disabled reason")
	check(not game._inventory_action_error("repair").is_empty(),"healthy vehicle has disabled reason")
	game._on_action("eat",null);game._on_action("repair",null)
	check(resources()==before,"full stats and healthy vehicle do not consume packs")
	game.sim.state.food_bundles=0;game.sim.state.repair_kits=0
	game.sim.state.stats.food=10.0;game.sim.state.stats.water=10.0
	game.sim.state.vehicle.mobility=10.0
	before=resources()
	check(not game._inventory_action_error("eat").is_empty(),"depleted food has disabled reason")
	check(not game._inventory_action_error("repair").is_empty(),"depleted repair kits have disabled reason")
	game._on_action("eat",null);game._on_action("repair",null)
	check(resources()==before,"stale actions cannot consume depleted supplies or repair for free")
	game.sim.state.cargo.F=8.0;game.sim.state.fuel=79.0
	game._on_action("portable_refuel",null)
	check(game.sim.state.fuel==80.0 and game.sim.state.cargo.F==7.0,"portable refill transfers only tank deficit")
	before=resources();game._on_action("portable_refuel",null)
	check(resources()==before,"full tank cannot consume portable fuel")
	game.sim.state.fuel=30.0
	game.player.position=game.truck.position+Vector3(8,0,0)
	before=resources();game._on_action("portable_refuel",null)
	check(resources()==before,"out-of-range stale fuel action is rejected")

func test_busy_menus()->void:
	await bench();start_work()
	var remaining:float=game.busy.remaining
	var elapsed:float=game.sim.state.elapsed
	tap(KEY_TAB)
	check(game.hud.modal.visible and game.hud.modal_kind=="inventory","Tab opens inventory during work")
	for i in range(60):game._physics_process(1.0/60.0)
	check(game.busy.remaining==remaining and game.sim.state.elapsed==elapsed,"inventory freezes both work and survival")
	game.sim.state.stats.food=70.0
	var kits:int=game.sim.state.repair_kits
	game._on_action("repair",null)
	check(game.sim.state.repair_kits==kits-1 and game.sim.state.vehicle.mobility==40.0,"inventory repair applies exactly once while work is paused")
	var meals:int=game.sim.state.food_bundles
	game._on_action("eat",null)
	check(game.sim.state.food_bundles==meals-1 and game.sim.state.stats.food==100.0,"inventory meal applies exactly once while work is paused")
	tap(KEY_M)
	check(game.hud.modal_kind=="map","map can replace inventory during work")
	for i in range(60):game._physics_process(1.0/60.0)
	check(game.busy.remaining==remaining,"map does not advance paused work")
	tap(KEY_M)
	check(not game.hud.modal.visible,"M closes map and permits work to resume")
	var metal:int=game.sim.state.materials.S
	var fuel:float=game.sim.state.base_fuel
	game._update_work(remaining)
	check(game.busy.is_empty() and game.sim.state.vehicle.mobility==65.0,"work resumes against updated vehicle health")
	check(game.sim.state.materials.S==metal-1 and game.sim.state.base_fuel==fuel-1.0,"completed service charges once")
	var after:=resources();game._update_work(20.0)
	check(resources()==after,"completed work cannot settle twice")

func test_cancel_and_enter_exit()->void:
	await bench();start_work()
	var before:=resources()
	game._update_interaction();tap(KEY_E)
	check(not game.driving and not game.busy.is_empty(),"E cannot start competing interaction during work")
	tap(KEY_ESCAPE)
	check(game.busy.is_empty() and game.hud.modal_kind=="pause","Escape cancels busy and opens pause")
	check(resources()==before,"cancel before completion leaves resources unchanged")
	game._close_panel();game._update_work(100.0)
	check(resources()==before,"cancelled work never settles later")
	game.player.position=game.truck.position+Vector3(2.7,0,0)
	await settle()
	game._update_interaction();check(game.nearest=="vehicle","fixture exposes actual vehicle interaction")
	tap(KEY_E)
	check(game.driving and game.player.collision_layer==0,"E boards after cancellation")
	game._update_interaction();tap(KEY_E)
	check(not game.driving and game.player.collision_layer==1,"E exits and restores player collider")
	check(resources()==before,"enter and exit do not mutate resources")

func test_busy_build()->void:
	await bench();start_work()
	var before:=resources()
	tap(KEY_B)
	var overlap:bool=game.build_mode and not game.busy.is_empty()
	if expect_fixed:check(not game.build_mode and not game.busy.is_empty(),"B refuses construction while retaining active work")
	game._on_action("build",null)
	if expect_fixed:check(not game.build_mode and not game.busy.is_empty(),"menu build action also refuses construction while work is active")
	observations.busy_then_build={"build_mode_after_B":game.build_mode,"busy_after_B":game.busy.duplicate(true)}
	tap(KEY_ESCAPE)
	observations.busy_then_build["build_mode_after_Escape"]=game.build_mode
	observations.busy_then_build["modal_after_Escape"]=game.hud.modal_kind
	game._on_action("close",null)
	observations.busy_then_build["build_mode_after_continue"]=game.build_mode
	observations.busy_then_build["busy_after_continue"]=game.busy.duplicate(true)
	if overlap and game.build_mode:
		findings.append({"id":"busy_build_overlap","severity":"P2","trigger":"Start facility work, press B, Escape, then Continue exploration","actual":"Work is cancelled but build_mode remains true; Continue returns to construction with survival still paused","minimum_fix":"Reject _begin_build while busy with a clear cancel-first message, or centrally cancel before entering construction"})
	check(resources()==before,"busy/build/escape overlap does not deduct work fee")
	if expect_fixed:check(not game.build_mode and game.busy.is_empty() and not game.hud.modal.visible,"cancel then Continue returns to exploration, not construction")

func test_busy_workshop()->void:
	await bench();start_work()
	# A consistent recovered-machine fixture makes the real workshop action available.
	game.sim.state.sites.C.prepared=true
	game.sim.state.sites.C.unique_taken=true
	game.sim.state.stored_unique.append("machine")
	check(game.sim._valid_state(game.sim.state),"workshop fixture preserves unique-item invariants")
	tap(KEY_TAB);game._on_action("base","upgrades")
	check(game.sim.can_afford("workshop"),"actual workshop recipe is available in fixture")
	var before:=resources()
	game._on_action("craft","workshop")
	observations.busy_workshop={"build_mode":game.build_mode,"pending_facility":game.pending_facility,"busy":game.busy.duplicate(true)}
	if expect_fixed:check(not game.build_mode and not game.pending_facility and not game.busy.is_empty(),"refused workshop does not leave pending facility flag")
	tap(KEY_ESCAPE);game._on_action("close",null);tap(KEY_B)
	game._on_action("build_kind","wall")
	observations.busy_workshop["next_build_kind"]=game.build_kind
	if expect_fixed:check(game.build_mode and game.build_kind=="wall","ordinary building selection still works after refused workshop")
	if game.pending_facility and game.build_kind!="wall":
		findings.append({"id":"busy_workshop_pending","severity":"P2","trigger":"Work in progress, Tab to base upgrades, request available workshop, cancel work, B, select Wall","actual":"Rejected workshop leaves pending_facility=true, so subsequent ordinary building cannot change its floor selection","minimum_fix":"Set pending_facility only after _begin_build successfully enters workshop construction"})
	check(resources()==before,"refused workshop and later selection consume no resources")

func test_remove_active_station()->void:
	await bench();start_work();tap(KEY_TAB)
	game._on_action("base","facilities")
	game._on_action("facility_remove_confirm","service_bench")
	game._on_action("facility_remove","service_bench")
	check(not game.sim.has_facility("service_bench"),"actual menu action removes active station")
	var before:=resources()
	game._close_panel();game._update_work(20.0)
	check(game.busy.is_empty() and resources()==before,"removed station cancels pending work without charging or crash")

func test_session_reset()->void:
	await bench();start_work()
	game.sim.state["session"]={"player":[5,0.4,7],"truck":[5,0.4,7],"truck_yaw":0.0,"yaw":-0.08,"pitch":-0.06,"driving":true,"deployed":false}
	check(game.sim.save_game(isolated_save),"fixture saves only isolated evidence file")
	game.build_mode=true;game.pending_facility=true
	game.navigation_target="C";game.salvage_target="stale"
	seed_vehicle_transients()
	game._load()
	check(game.busy.is_empty() and not game.build_mode and not game.pending_facility,"successful load clears work and construction transients")
	check(game.navigation_target.is_empty() and game.salvage_target.is_empty(),"successful load clears old destination transients")
	check(game.driving and game.player.collision_layer==0 and game.player.velocity==Vector3.ZERO and game.truck.velocity==Vector3.ZERO,"loaded driver and collision/velocity state agree")
	observations.load_transients={"car_orbit":game.car_orbit,"car_pitch":game.car_pitch,"lights_on":game.car_visual.get_meta("lights_on",false),"session_has_car_orbit":game.sim.state.session.has("car_orbit")}
	if expect_fixed:check_vehicle_transients("successful load")
	if game.car_orbit==2.2 and game.car_pitch==0.22:
		findings.append({"id":"load_camera_transient","severity":"P3","trigger":"Load saved driving session after rotating previous session camera","actual":"Loaded driving camera inherits previous session orbit 2.2 rad / pitch 0.22 rad; these fields are absent from saved session","minimum_fix":"Reset car_orbit=0 and car_pitch=-0.24 on successful load, or explicitly save and restore validated camera values"})
	game.busy={"kind":"recovery","remaining":18.0,"total":18.0,"origin":game.player.position}
	game.build_mode=true;game.pending_facility=true;game.deployed=true;game.deployment=1.0
	seed_vehicle_transients()
	LegacyFixture.start_game(game)
	check(game.busy.is_empty() and not game.build_mode and not game.pending_facility,"new game clears work and construction transients")
	check(not game.driving and not game.deployed and game.deployment==0.0 and game.player.collision_layer==1,"new game restores driver/deployment/collider defaults")
	check(game.sim.state.cargo.F==0.0 and game.sim.state.facilities.is_empty() and game.sim.state.elapsed==0.0,"new game removes previous work payloads and clock")
	observations.new_game_transients={"car_orbit":game.car_orbit,"car_pitch":game.car_pitch,"lights_on":game.car_visual.get_meta("lights_on",false)}
	if expect_fixed:check_vehicle_transients("new game")

func seed_vehicle_transients()->void:
	game.car_orbit=2.2;game.car_pitch=0.22;game.steer=0.8
	game.compact_deployment=true;game.bump_cooldown=0.7;game.save_timer=34.0
	game.nearest="stale_interaction"
	game.car_visual.set_lights(true);game.car_visual.set_meta("lights_on",true)

func check_vehicle_transients(context:String)->void:
	check(game.car_orbit==0.0 and is_equal_approx(game.car_pitch,-0.24),context+" resets driving camera")
	check(game.steer==0.0 and not game.compact_deployment and game.bump_cooldown==0.0,context+" resets steering and mechanism feedback")
	check(game.save_timer==0.0 and game.nearest.is_empty(),context+" resets autosave countdown and interaction candidate")
	check(not game.car_visual._lights_enabled and not game.car_visual.get_meta("lights_on",true),context+" switches lights off and synchronizes toggle metadata")

func finish()->void:
	if expect_fixed:check(findings.is_empty(),"no reproduced workflow defects remain in fixed mode")
	observations["checks"]=checks;observations["failures"]=failures;observations["findings"]=findings
	observations["expect_fixed"]=expect_fixed
	observations["formal_save_before"]=formal_hash;observations["formal_save_after"]=digest(formal_path)
	observations["main_sha256_end"]=digest("res://scripts/main.gd")
	observations["simulation_sha256_end"]=digest("res://scripts/simulation.gd")
	var report_path:="res://../evidence/interaction-boundary-v0111-fixed.json" if expect_fixed else "res://../evidence/interaction-boundary-v0111.json"
	var output:=FileAccess.open(report_path,FileAccess.WRITE)
	output.store_string(JSON.stringify(observations,"\t"));output.close()
	print("INTERACTION_BOUNDARY ",JSON.stringify({"checks":checks,"failures":failures,"findings":findings}))
	if is_instance_valid(game):game.started=false;game.queue_free()
	quit(0 if failures.is_empty() else 1)
