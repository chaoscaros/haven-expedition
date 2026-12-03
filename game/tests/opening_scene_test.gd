extends SceneTree
## Production callbacks, fixed work steps and positioned scene fixtures.
## This is not a real-time walking, human input, art or performance acceptance.
var game
var checks := 0
var failures: Array[String] = []
var sections: Array[String] = []
var observations: Dictionary = {}
var formal_path := "res://../saves/slot1.json"
var formal_hash := ""
var test_save := ""

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, description: String) -> void:
	checks += 1
	if not ok:
		failures.append(description)
		printerr("OPENING_SCENE_FAIL: ",description)

func digest(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func settle(frames: int = 2) -> void:
	for i in range(frames): await physics_frame

func snapshot() -> Dictionary:
	var state: Dictionary = game.sim.state.duplicate(true)
	state.erase("last_message")
	state.erase("session")
	return JSON.parse_string(JSON.stringify(state))

func point(key: String) -> Vector3:
	var value: Variant = game.opening_sites.points[key]
	return value if value is Vector3 else value.position

func stand(position: Vector3, vehicle: bool = false) -> void:
	game.driving = false
	game.speed = 0.0
	game.player.collision_layer = 1
	game.player.collision_mask = 1
	game.player.position = position
	game.player.velocity = Vector3.ZERO
	game.player.reset_physics_interpolation()
	if vehicle:
		game.truck.position = position + Vector3(5,0,0)
		game.truck.position.y = game.world.ground_height(game.truck.position.x,game.truck.position.z)+0.35
		game.truck.velocity = Vector3.ZERO
		game.truck.rotation = Vector3.ZERO
		game._reset_vehicle_grounding()
		game.truck.reset_physics_interpolation()
	game.sim.state.at_base = game._at_base()
	game._close_panel()
	await settle()
	game._update_interaction()

func visit(key: String, vehicle: bool = false) -> void:
	var position: Vector3=point(key)
	if key=="truck":
		position=game.opening_sites.truck_service_position()
	await stand(position,vehicle and key!="trailer")
	if vehicle and key=="trailer":
		game.truck.transform=game.opening_sites.trailer_hitch_transform()
		game.truck.velocity=Vector3.ZERO
		game.truck.reset_physics_interpolation()
		game._reset_vehicle_grounding()
		await settle()

func finish_work() -> void:
	var steps := 0
	while not game.busy.is_empty() and steps < 400:
		game._update_work(0.25)
		steps += 1
	check(game.busy.is_empty(),"bounded fixed-step work finishes or cancels")
	await settle()

func opening(command: String, payload: Dictionary = {}) -> void:
	var args := payload.duplicate(true)
	args.command = command
	game._opening_action(args)
	await finish_work()

func key(code: int) -> void:
	game._close_panel()
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	game._unhandled_input(event)

func _run() -> void:
	if DisplayServer.get_name() != "headless" or not OS.get_cmdline_user_args().has("--remote-preview"):
		printerr("OPENING_SCENE_TEST requires --headless --remote-preview.")
		quit(2)
		return
	formal_hash = digest(formal_path)
	test_save = "user://tests/opening_scene_%d_%d.json" % [OS.get_process_id(),Time.get_ticks_usec()]
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec()+30000
	while not game.ready_world and Time.get_ticks_msec()<deadline: await process_frame
	check(game.ready_world,"production world reaches ready state")
	if not game.ready_world:
		finish()
		return
	check(game.remote_preview and game.save_path.is_empty(),"preview has no formal save target")
	game.set_process(false)
	game.set_physics_process(false)
	game.window_focused = true
	game.verification = false
	game.save_path = ProjectSettings.globalize_path(test_save)
	game._new_game()
	await settle()
	await _test_unowned()
	await _test_repair()
	if not game.sim.vehicle_owned():
		check(false,"repair prerequisite failed; later scene phases cannot run")
		finish()
		return
	await _test_transport_and_trailer()
	check(sections == ["unowned","repair","transport_trailer"],"all playable-flow sections reach final assertion")
	check(game.remote_look and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,"opening never captures remote pointer")
	finish()

func _test_unowned() -> void:
	check(not game.sim.vehicle_owned() and not game.driving,"new journey starts on foot")
	check(game.sim.state.caravan.cars.is_empty(),"new journey contains no owned carriage")
	check(game.truck.position.distance_to(Vector3.ZERO)>70,"disabled truck is at an external worksite, not at home")
	check(game.sim.state.fuel==0.0,"unrepaired truck has no free tank fuel")
	check(game.sim.backpack_weight()<=20.0,"walking pack obeys twenty-kilogram limit")
	var initial := snapshot()
	game._caravan_command({"command":"claim"})
	check(game.sim.state.caravan.cars.is_empty(),"base caravan command cannot gift first shell")
	for command in ["refuel","vehicle_repair","portable_refuel","repair"]:
		game._on_action(command,null)
	check(game.sim.state.fuel==0.0 and not game.sim.vehicle_owned(),"base and inventory service commands cannot restore ownership")
	var before_remote: Dictionary=snapshot()
	game._on_action("load_item",{"site":"A","resource":"S","amount":1})
	await opening("power")
	check(game.busy.is_empty() and snapshot()==before_remote,"remote material and repair-part callbacks cannot collect from home")
	await visit("truck")
	key(KEY_X)
	check(not game.deployed,"X cannot deploy unowned work platform")
	key(KEY_H)
	check(not game.sim.vehicle_owned(),"H cannot bypass first repair")
	game.nearest = "vehicle"
	game._interact()
	check(not game.driving and game.player.collision_layer==1,"E vehicle callback cannot enter disabled truck")
	var disabled_position: Vector3 = game.truck.position
	game._emergency_return()
	check(game.truck.position.is_equal_approx(disabled_position),"unowned retreat does not teleport a free truck home")
	check(not game.sim.vehicle_owned() and game.sim.state.caravan.cars.is_empty(),"unowned retreat preserves lack of vehicles")
	check(game.player.position.length()<70,"unowned retreat still returns survivor home")
	game._show_map()
	check(game.hud.get_map_selected_target()!="A","first objective does not send walking player to remote A")
	var map=game.hud.map_view
	check(not map.plot.vehicle_owned,"walking map hides owned-vehicle symbol")
	check(not map.locations.has("A") and not map.locations.has("B") and not map.locations.has("C") and not map.locations.has("opening_trailer"),"walking map excludes remote driving destinations")
	for destination in ["supply","tools","power","fuel_line","starter","truck","bulk"]:
		check(map.destination_buttons.has("opening_"+destination),"walking map exposes reachable opening destination: "+destination)
	map.select_destination("opening_power")
	check(map.detail.text.contains("步行") and not map.detail.text.contains("耗油"),"walking route description does not claim driving fuel budget")
	map._confirm_navigation()
	check(game._navigation_destination()=="opening_power","real map confirmation tracks selected nearby component")
	game._close_panel()
	game._show_inventory()
	await settle()
	var pack: Dictionary=game.hud.inventory_view.model
	check(pack.storage_label=="随身背包" and float(pack.capacity)==20.0,"initial inventory displays physical backpack, not absent truck cargo")
	check(is_equal_approx(float(pack.weight),game.sim.backpack_weight()),"displayed load equals physical backpack weight")
	check(not game.hud.inventory_view.vehicle_title.visible,"unowned inventory hides vehicle condition panel")
	check(game.hud.inventory_view.weight_label.text.contains(" / 20 kg"),"visible capacity label reports twenty kilograms")
	game._on_action("inventory_storage","cargo")
	check(game.hud.inventory_view.model.storage_label=="随身背包","unowned direct cargo-tab callback stays in backpack")
	game._close_panel()
	observations.unowned={"truck_position":disabled_position,"initial_backpack_kg":game.sim.backpack_weight(),"initial_progression":initial.progression}
	sections.append("unowned")

func _test_repair() -> void:
	for destination in ["supply","tools","power","fuel_line","starter"]:
		await visit(destination)
		check(point(destination).length()<600,"opening station stays near home: "+destination)
		await opening(destination)
	check(game.sim.state.progression.tools,"tools gathered through scene callback")
	check(game.sim.state.progression.parts.power and game.sim.state.progression.parts.fuel_line and game.sim.state.progression.parts.starter,"all critical parts fit one walking route")
	check(game.sim.backpack_weight()<=20.0,"collected critical route fits actual pack")
	game._show_inventory()
	await settle()
	var pack: Dictionary=game.hud.inventory_view.model
	var ids: Array=[]
	for item: Dictionary in pack.items:
		ids.append(str(item.id))
		if item.id=="food":check(is_equal_approx(float(item.total_weight),float(game.sim.state.food_bundles)*0.5),"food row weight matches physical half-kilogram units")
	for part in ["power","fuel_line","starter"]:check(ids.has(part),"repair inventory lists carried protected part: "+part)
	check(is_equal_approx(float(pack.weight),game.sim.backpack_weight()),"critical parts contribute to displayed loaded pack mass")
	await visit("truck")
	await opening("diagnose")
	check(game.sim.state.progression.discovered,"physical diagnostic discovers truck")
	await opening("install",{"part":"power"})
	check(game.sim.state.progression.installed.power and not game.sim.vehicle_owned(),"first repair is incremental, not ownership")
	check(game._save(false),"partial repair saves to isolated test slot")
	var saved := snapshot()
	game.sim.state.progression.installed.power = false
	await game._load()
	await settle(3)
	check(snapshot()==saved,"reload preserves partial repair, ordinary stock and quest parts")
	check(not game.driving and not game.sim.vehicle_owned(),"partial-repair load stays on foot")
	await visit("truck")
	await opening("install",{"part":"fuel_line"})
	await opening("install",{"part":"starter"})
	await opening("start")
	check(game.sim.vehicle_owned(),"all three repairs permit first startup")
	check(game.sim.state.fuel>0.0 and game.sim.state.fuel<60.0,"startup gives a bounded route allowance, not old free sixty fuel")
	game._close_panel()
	game.nearest="vehicle"
	game._interact()
	check(game.driving and game.player.collision_layer==0,"first owned truck accepts real driving callback")
	var first_fuel: float=game.sim.state.fuel
	game.driving=false
	await stand(Vector3(-3,0.35,18),true)
	game._physics_process(1.0/60.0)
	await settle()
	check(game.sim.state.progression.homecoming,"first drive home is recorded")
	check(game.sim.state.caravan.cars.is_empty(),"first homecoming grants no free carriage")
	observations.repair={"first_fuel":first_fuel,"progression":game.sim.state.progression.duplicate(true)}
	sections.append("repair")

func _test_transport_and_trailer() -> void:
	# Travel is positioned; all resource acquisition and upgrades use production actions.
	await visit("bulk",true)
	await opening("bulk")
	check(game.sim.state.progression.bulk_collected,"nearby bulk stock becomes available after obtaining truck")
	await _test_cargo_boundaries()
	await stand(Vector3(-3,0.35,18),true)
	game._on_action("unload",null)
	var site: Dictionary=game.sim.state.sites.A
	for resource in ["S","M","E","unique"]:
		var node: String=game._node_for_resource("A",resource)
		var work: Vector3=game.salvage_points[node].position
		await stand(work+Vector3(0,0.35,2.4))
		game.truck.position=game.world.locations.A+Vector3(3,0.35,0)
		game.truck.reset_physics_interpolation()
		await settle()
		if resource=="unique" and not game.sim.site_prepared("A"):
			game._on_action("prepare_site",node)
			await finish_work()
		var amount: int=int(site.remaining[resource]) if resource!="unique" else 1
		game._on_action("load_item",{"site":"A","resource":resource,"amount":amount})
		await finish_work()
	check(game.sim.state.cargo_unique.has("winch_drum"),"A winch acquired without granting debug equipment")
	await stand(Vector3(-3,0.35,18),true)
	game._on_action("unload",null)
	game._on_action("craft","G1")
	check(game.sim.state.upgrades.G1,"ordinary hauled stock installs basic towing capability")
	game._caravan_command({"command":"claim"})
	check(game.sim.state.caravan.cars.is_empty(),"even with G1 the base cannot claim first carriage")
	await visit("trailer",true)
	await opening("release_trailer")
	check(game.sim.state.progression.trailer_released,"site release persists independently of attachment")
	game.truck.position=Vector3(5,0.35,7)
	game.truck.reset_physics_interpolation()
	await settle()
	await opening("recover_trailer")
	check(game.sim.state.caravan.cars.is_empty(),"site recovery requires the actual truck nearby")
	await visit("trailer",true)
	await _test_hitch_obstacle()
	await opening("recover_trailer")
	check(game.sim.state.caravan.cars.size()==1 and game.sim.state.progression.trailer_recovered,"B site supplies exactly one physical first carriage")
	if game.sim.state.caravan.cars.is_empty():return
	var before: int=game.sim.state.caravan.cars.size()
	await opening("recover_trailer")
	check(game.sim.state.caravan.cars.size()==before,"repeat recovery cannot duplicate carriage")
	await stand(Vector3(-3,0.35,18),true)
	game._sync_caravan(true)
	game._physics_process(1.0/60.0)
	await settle()
	check(game.sim.state.progression.trailer_home,"towed first carriage is recorded on return home")
	game._caravan_command({"command":"place","id":1,"floor":0,"slot":0,"kind":"bed"})
	check(not game.sim.state.caravan.cars[0].furniture.is_empty(),"basic furniture works immediately after first recovery")
	check(game._save(false),"owned truck and furnished first carriage save")
	var saved := snapshot()
	await game._load()
	await settle(3)
	check(snapshot()==saved,"owned vehicle, carriage and furniture survive reload")
	observations.final_progression=game.sim.state.progression.duplicate(true)
	sections.append("transport_trailer")

func _test_cargo_boundaries() -> void:
	var initial_pack: Dictionary=game.sim.state.backpack.duplicate(true)
	var initial_cargo: Dictionary=game.sim.state.cargo.duplicate(true)
	game._on_action("inventory_storage","cargo")
	check(game.hud.inventory_view.model.storage_label=="主车货舱","nearby owned truck exposes actual cargo container")
	var transferred := 0
	for i in range(10):
		var before: Dictionary=snapshot()
		await opening("cargo_to_backpack",{"resource":"P","amount":1})
		if snapshot()==before:break
		transferred+=1
	check(transferred>0 and game.sim.backpack_weight()<=20.0,"nearby transfers fill pack while respecting physical capacity")
	check(game.sim.backpack_weight()+2.0>20.0,"rejected next construction pack would exceed capacity")
	game._on_action("inventory_storage","backpack")
	check(float(game.hud.inventory_view.model.capacity)==20.0 and is_equal_approx(float(game.hud.inventory_view.model.weight),game.sim.backpack_weight()),"full-pack UI retains correct physical mass and capacity")
	# Move away with existing cargo content; stale tab and button payloads must not grant remote access.
	var truck_point: Vector3=game.truck.position
	var distant: Vector3=truck_point+Vector3(100,0,0)
	distant.y=game.world.ground_height(distant.x,distant.z)+0.35
	await stand(distant)
	var remote_before: Dictionary=snapshot()
	game._on_action("inventory_storage","cargo")
	check(game.hud.inventory_view.model.storage_label=="随身背包","remote stale cargo-tab payload falls back to backpack")
	await opening("backpack_to_cargo",{"resource":"P","amount":1})
	await opening("cargo_to_backpack",{"resource":"S","amount":1})
	await opening("refuel_backpack")
	game._on_action("portable_refuel",null)
	check(snapshot()==remote_before,"remote transfers and both refuel callbacks leave all inventory and fuel unchanged")
	await stand(truck_point+Vector3(2.5,0.15,0))
	await opening("backpack_to_cargo",{"resource":"P","amount":transferred})
	check(game.sim.state.backpack==initial_pack and game.sim.state.cargo==initial_cargo,"return transfer conserves both physical container contents")
	game._close_panel()

func _test_hitch_obstacle() -> void:
	var preview=game.Simulation.new()
	preview.state=game.sim.state.duplicate(true)
	check(preview.opening_action("recover_trailer").ok,"physical attachment preview has fulfilled progression prerequisites")
	var source_rids: Array[RID]=game.opening_sites.trailer_collision_rids()
	check(not source_rids.is_empty(),"unrecovered source carriage has live physical colliders")
	check(not game.caravan_visual.can_configure(preview.state.caravan).is_empty(),"source shell occupies future owned-shell space before transfer")
	check(game.caravan_visual.can_configure(preview.state.caravan,source_rids).is_empty(),"only source-shell exclusion permits clean attachment preview")
	var obstacle:=StaticBody3D.new()
	obstacle.name="OpeningHitchBlockingFixture"
	var shape:=CollisionShape3D.new()
	var box:=BoxShape3D.new()
	box.size=Vector3(0.8,0.8,0.8)
	shape.shape=box
	obstacle.add_child(shape)
	game.world.add_child(obstacle)
	obstacle.global_position=game.opening_sites.trailer_transform().origin+Vector3(0,1.5,0)
	await settle(3)
	var before: Dictionary=snapshot()
	check(not game.caravan_visual.can_configure(preview.state.caravan,source_rids).is_empty(),"source exclusion does not hide an unrelated blocking body")
	await opening("recover_trailer")
	check(snapshot()==before and game.sim.state.caravan.cars.is_empty(),"blocked physical attachment preserves all progress and resources atomically")
	check(game.opening_sites._trailer_body.visible and game.opening_sites._trailer_present,"failed attachment leaves source carriage visible")
	var solid := false
	for body: CollisionObject3D in game.opening_sites._trailer_bodies:solid=solid or body.collision_layer!=0
	check(solid,"failed attachment leaves source carriage physically present")
	obstacle.free()
	await settle(3)
	check(game.caravan_visual.can_configure(preview.state.caravan,source_rids).is_empty(),"clearing obstacle restores valid attachment without resetting source")

func finish() -> void:
	check(digest(formal_path)==formal_hash,"formal save remains untouched")
	var report: Dictionary={"checks":checks,"failures":failures,"sections":sections,"observations":observations,"formal_save_unchanged":digest(formal_path)==formal_hash,"method":"Production callbacks with positioned fixtures and fixed 0.25 second work steps; not real-time human walking/driving, art, performance or balance acceptance."}
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-file="):
			var path: String=arg.trim_prefix("--output-file=")
			if path.is_absolute_path():
				var file:=FileAccess.open(path,FileAccess.WRITE)
				if file!=null:file.store_string(JSON.stringify(report,"\t"))
	print("OPENING_SCENE_TEST: %d checks, %d failures" % [checks,failures.size()])
	if is_instance_valid(game):game.started=false;game.queue_free()
	for suffix in ["",".bak",".tmp",".swap"]:
		if not test_save.is_empty() and FileAccess.file_exists(test_save+suffix):DirAccess.remove_absolute(ProjectSettings.globalize_path(test_save+suffix))
	quit(0 if failures.is_empty() else 1)
