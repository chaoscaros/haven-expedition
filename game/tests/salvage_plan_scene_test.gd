extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Production callbacks and real physics queries, with teleported fixtures.
## Fixed 0.25 s work steps do not establish driving, human input or balance acceptance.

const Simulation = preload("res://scripts/simulation.gd")
const EXPECTED := {"A":{"S":6,"P":12},"B":{"S":6,"M":6},"C":{"S":6,"M":2,"E":6}}
var game
var checks := 0
var failures: Array[String] = []
var sections: Array[String] = []
var observations: Dictionary = {}
var test_save := ""
var formal_hash := ""
var formal_path := "res://../saves/slot1.json"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() != "headless" or not OS.get_cmdline_user_args().has("--remote-preview"):
		printerr("SALVAGE_PLAN_SCENE_TEST requires --headless and --remote-preview; no interactive launch allowed.")
		quit(2)
		return
	formal_hash = FileAccess.get_sha256(formal_path) if FileAccess.file_exists(formal_path) else "absent"
	test_save = "user://tests/salvage_plan_scene_%d_%d.json" % [OS.get_process_id(),Time.get_ticks_usec()]
	var scene = load("res://main.tscn")
	check(scene is PackedScene,"production main scene loads")
	if not scene is PackedScene:
		finish()
		return
	game = scene.instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 30000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world,"production world becomes ready")
	if not game.ready_world:
		game.queue_free()
		await process_frame
		finish()
		return
	check(game.remote_preview and game.save_path.is_empty(),"preview starts without a formal save target")
	game.set_process(false)
	game.set_physics_process(false)
	game.save_path = ProjectSettings.globalize_path(test_save)
	game.verification = false
	await physics_frame
	await physics_frame
	await _test_selection()
	await _test_access_and_cancellation()
	await _test_shipments()
	await _test_cache_and_reload()
	await _test_unique_cache_navigation()
	check(sections == ["selection","access","shipments","cache","unique_navigation"],"every section reaches its final assertion")
	check(game.remote_look and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"scene actions retain free remote pointer")
	game.started = false
	game.queue_free()
	await process_frame
	for suffix in ["", ".bak", ".tmp", ".swap"]:
		if FileAccess.file_exists(test_save + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(test_save + suffix))
	finish()

func finish() -> void:
	var current_hash := FileAccess.get_sha256(formal_path) if FileAccess.file_exists(formal_path) else "absent"
	check(current_hash == formal_hash,"formal save was not written")
	print("SALVAGE_PLAN_SCENE_TEST: %d checks, %d failures; teleported production callbacks, fixed-step work, no human driving" % [checks,failures.size()])
	for description in failures:printerr("FAIL: ",description)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-file="):
			var path := arg.trim_prefix("--output-file=")
			if path.is_absolute_path():
				var file := FileAccess.open(path,FileAccess.WRITE)
				if file != null:
					file.store_string(JSON.stringify({"checks":checks,"failures":failures,"sections":sections,"observations":observations,"formal_save_unchanged":current_hash==formal_hash,"fixture":"production scene callbacks + teleport + 0.25 second work steps"},"\t"))
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:failures.append(description)

func near(actual: float, expected: float, description: String) -> void:
	check(absf(actual-expected)<0.0001,"%s (%.4f / %.4f)" % [description,actual,expected])

func snapshot() -> Dictionary:
	var value: Dictionary = game.sim.state.duplicate(true)
	value.erase("last_message")
	return value

func teleport(point: Vector3, truck_point: Vector3) -> void:
	game.driving = false
	game.player.collision_layer = 1
	game.player.collision_mask = 1
	game.player.position = point
	game.player.velocity = Vector3.ZERO
	game.truck.position = truck_point
	game.truck.velocity = Vector3.ZERO
	game.speed = 0.0
	game.sim.state.at_base = game._at_base()
	game._on_action("close",null)
	await physics_frame
	await physics_frame
	game._update_interaction()

func home() -> void:
	await teleport(game.interact_points.base+Vector3(0,0.4,2.5),Vector3(5,0.4,7))

func visit(site: String) -> void:
	var point: Vector3 = game.salvage_points[site+"_parts"].position
	await teleport(point+Vector3(0,0.25,1.6),game.interact_points[site]+Vector3(3,0.4,0))
	check(game._node_accessible(site+"_parts"),"real station is reachable: "+site)

func unlock(site: String) -> void:
	# Only the travel is a fixture: use the real unique preparation/collection rules.
	check(game.sim.prepare_site(site).ok and game.sim.collect(site,"unique").ok,"unlock from an actually collected device: "+site)
	game.sim.state.at_base = true
	check(game.sim.unload().ok,"fixture device is genuinely unloaded: "+site)
	game.expedition_sites.refresh(game.sim.state)

func finish_work() -> void:
	var steps := 0
	while not game.busy.is_empty() and steps < 1000:
		game._update_work(0.25)
		steps += 1
	check(game.busy.is_empty(),"bounded fixed-step operation completes or cancels")

func action_button(command: String, payload: Variant = null) -> Button:
	for child in game.hud.modal_rows.find_children("*","Button",true,false):
		if child is Button and str(child.get_meta("command","")) == command and child.get_meta("payload",null) == payload:
			return child
	return null

func click_action(command: String, payload: Variant = null) -> bool:
	var button := action_button(command,payload)
	if button == null or button.disabled:return false
	button.pressed.emit()
	return true

func panel_text() -> String:
	var text: String = game.hud.modal_title.text+"\n"+game.hud.modal_text.text
	for child in game.hud.modal_rows.find_children("*","",true,false):
		if child is Label or child is Button:text += "\n"+child.text
	return text

func _test_selection() -> void:
	game._on_action("new",null)
	LegacyFixture.prepare_scene(game)
	await home()
	game._show_base("expeditions")
	check(game.hud.modal_kind == "base","expedition selector uses actual base services")
	for site in ["A","B","C"]:
		var button := action_button("plan_select",site)
		check(button != null and button.disabled,"unvisited site's real plan card is locked: "+site)
	var locked := snapshot()
	game._on_action("plan_select","A")
	check(snapshot() == locked,"locked direct selection cannot create a plan")
	unlock("A")
	game._show_base("expeditions")
	check(click_action("plan_select","A"),"actual unlocked card dispatches selection")
	check(game.sim.state.salvage_plan.get("site","") == "A" and game.sim.state.salvage_plan.get("phase","") == "assigned","selected plan persists its assigned stage")
	check(game._navigation_destination() == "A","plan selects actual destination")
	var selected_button := action_button("plan_select","A")
	var board_text := panel_text()
	check(game.hud.modal_rows.find_child("BaseServiceView",true,false) != null,"plan board retains the production base-service presentation")
	check(selected_button != null and selected_button.disabled and selected_button.text.contains("已安排"),"selected plan card visibly discloses its current state")
	check(board_text.contains("当前计划 #") and board_text.contains("建材回收") and board_text.contains("整包 30 kg") and board_text.contains("现场作业 18 秒"),"plan board exposes current task, exact payload weight and work duration")
	observations.plan_board={"kind":game.hud.modal_kind,"title":game.hud.modal_title.text,"selected_site":"A","selected_disabled":selected_button != null and selected_button.disabled,"weight_kg":30,"work_seconds":18}
	var assigned := snapshot()
	game._on_action("plan_select","A")
	check(snapshot() == assigned,"reselecting the same plan does not issue another parcel")
	await visit("A")
	game._on_action("plan_cancel",null)
	check(snapshot() == assigned or game.sim.state.salvage_plan == assigned.salvage_plan,"plan cannot be cancelled away from base")
	await home()
	game._on_action("plan_cancel",null)
	check(game.sim.state.salvage_plan.is_empty(),"uncollected plan can be cancelled at home")
	near(game.sim.cargo_weight(),3,"selection and cancellation grant no cargo")
	sections.append("selection")

func _test_access_and_cancellation() -> void:
	await home()
	game._on_action("plan_select","A")
	await visit("A")
	game.truck.position = game.interact_points.A+Vector3(40,0.4,0)
	var before := snapshot()
	game._on_action("plan_work","A_parts")
	check(game.busy.is_empty() and snapshot() == before,"truck outside 18 metres cannot start a plan load")
	await visit("A")
	game._on_action("plan_work","A_supply")
	check(game.busy.is_empty(),"wrong station cannot dispatch the plan work")
	var point: Vector3 = game.salvage_points.A_parts.position
	var blocker := StaticBody3D.new()
	blocker.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(6,4,0.2)
	shape.shape = box
	blocker.add_child(shape)
	blocker.position = (game.player.position+Vector3(0,1.5,0)+point+Vector3(0,0.85,0))*0.5
	game.add_child(blocker)
	await physics_frame
	await physics_frame
	check(not game._node_accessible("A_parts"),"physics wall actually occludes the work station")
	game._on_action("plan_work","A_parts")
	check(game.busy.is_empty(),"occluded work cannot start by action injection")
	blocker.queue_free()
	await physics_frame
	await physics_frame
	game._on_action("plan_work","A_parts")
	check(game.busy.get("kind","") == "salvage_plan","accessible plan starts a real timed operation")
	game._update_work(0.25)
	game._handle_escape()
	check(game.busy.is_empty() and game.sim.state.salvage_plan.get("phase","") == "assigned","Escape cancels without issuing a loaded parcel")
	near(game.sim.cargo_weight(),3,"cancelled work gives no cargo")
	await visit("A")
	game._on_action("plan_work","A_parts")
	game.player.position += Vector3(12,0,0)
	game._update_work(0.25)
	check(game.busy.is_empty() and game.sim.state.salvage_plan.get("phase","") == "assigned","leaving the station cancels without reward")
	await visit("A")
	game.sim.state.cargo.S = 100
	game._on_action("plan_work","A_parts")
	check(game.busy.is_empty() and game.sim.state.salvage_plan.get("phase","") == "assigned","insufficient capacity rejects the whole parcel before work")
	game.sim.state.cargo.S = 0
	sections.append("access")

func _test_shipments() -> void:
	for site in ["A","B","C"]:
		await home()
		if not game.sim.state.sites[site].unique_taken:unlock(site)
		# Explicit depletion fixture proves renewable work does not refill old stocks.
		for key in game.sim.state.sites[site].remaining:game.sim.state.sites[site].remaining[key] = 0
		var stock: Dictionary = game.sim.state.sites[site].duplicate(true)
		game.expedition_sites.refresh(game.sim.state)
		game._on_action("plan_select",site)
		var stored: Dictionary = game.sim.state.materials.duplicate(true)
		var completed: int = game.sim.state.salvage_completed
		var plan_id: int = game.sim.state.salvage_plan.get("id",-1)
		await visit(site)
		game._refresh_hud(0.0)
		check(game.expedition_sites._visuals[site+"_parts"].status.text.contains("回收计划作业点"),"world-space station label follows the active plan: "+site)
		check(game.hud.prompt.text.contains("回收计划待作业") and not game.hud.prompt.text.contains("已搬空"),"empty station prompt advertises available plan work: "+site)
		game._show_loot(site)
		check(panel_text().contains("本次回收计划作业点"),"loading-zone list identifies the renewable work station: "+site)
		game._show_loot(site,site+"_parts")
		check(panel_text().contains("整理并装车") and panel_text().contains("本次计划"),"empty work station exposes its actual loading action: "+site)
		game._on_action("plan_work",site+"_parts")
		check(game.busy.get("kind","") == "salvage_plan","depleted site still starts selected plan: "+site)
		finish_work()
		check(game.sim.state.salvage_plan.get("phase","") == "loaded","completed work loads a parcel: "+site)
		check(game.sim.state.materials == stored,"remote work does not teleport materials into base: "+site)
		check(game.sim.state.sites[site] == stock,"plan does not reset unique equipment or old stock: "+site)
		check(game._navigation_destination() == "base","loaded plan guides the vehicle home: "+site)
		var visible := false
		for item in game._inventory_model().items:
			if item.id == "salvage_plan":visible = item.category == "equipment" and float(item.total_weight)>0
		check(visible,"actual inventory exposes the loaded parcel and its weight: "+site)
		var loaded := snapshot()
		game._on_action("plan_work",site+"_parts")
		check(game.busy.is_empty() and snapshot() == loaded,"completed work cannot issue a second parcel: "+site)
		await home()
		game._on_action("unload",null)
		check(game.hud.modal_kind == "receipt","plan-only shipment shows real unload receipt: "+site)
		check(game.last_receipt.get("salvage",{}).get("id",-2) == plan_id,"receipt identifies exactly the completed plan: "+site)
		for key in Simulation.MATERIALS:
			near(game.sim.state.materials[key],stored[key]+int(EXPECTED[site].get(key,0)),"actual storage increase matches plan goods: %s/%s" % [site,key])
		check(game.sim.state.salvage_completed == completed+1 and game.sim.state.salvage_plan.is_empty(),"unload completes once and clears only active plan: "+site)
		near(game.sim.cargo_weight(),3,"delivered parcel releases its cargo space: "+site)
		var settled := snapshot()
		game._on_action("unload",null)
		check(snapshot() == settled,"duplicate unload cannot duplicate goods or completion: "+site)
	sections.append("shipments")

func _test_cache_and_reload() -> void:
	await home()
	game._on_action("plan_select","A")
	await visit("A")
	game._on_action("plan_work","A_parts")
	finish_work()
	var weight: float = game.sim.cargo_weight()
	var stored: Dictionary = game.sim.state.materials.duplicate(true)
	var completed: int = game.sim.state.salvage_completed
	game.navigation_target = "C"
	game._on_action("retreat",null)
	check(game.sim.state.salvage_plan.get("phase","") == "cached" and game.sim.state.has("recovery_cache"),"retreat leaves a plan-only parcel at a real cache")
	check(game.interact_points.has("cache") and game._navigation_destination() == "cache","retreat replaces stale explicit navigation with cache destination")
	var cached_state := snapshot()
	game._show_map()
	var cache_text: String = game.hud.get_map_target_status("cache")
	check(cache_text.contains("废金属 6") and cache_text.contains("建材包 12") and not cache_text.contains("已取空"),"map reports the sealed parcel contents instead of an empty cache")
	check(snapshot() == cached_state,"displaying cached parcel contents does not mutate loose cargo or rewards")
	observations.cached_map_status=cache_text
	near(game.sim.cargo_weight(),3,"retreat does not carry the parcel home")
	check(game.sim.state.materials == stored and game.sim.state.salvage_completed == completed,"retreat has no plan settlement")
	await home()
	game._on_action("unload",null)
	check(game.sim.state.materials == stored and game.sim.state.salvage_completed == completed,"empty vehicle cannot settle a cached parcel")
	check(game._save(false),"scene saves cached plan to the isolated test slot")
	game._on_action("load",null)
	await physics_frame
	await physics_frame
	check(game.sim.state.salvage_plan.get("phase","") == "cached" and game.interact_points.has("cache"),"actual scene load restores parcel and marker")
	check(game._navigation_destination() == "cache","loaded save retains recover-first objective")
	if not game.interact_points.has("cache"):
		sections.append("cache")
		return
	var point: Vector3 = game.interact_points.cache
	await teleport(point+Vector3(0,0.2,1.6),point+Vector3(3,0.4,0))
	game.sim.state.cargo.S = 100
	game._recover_cache()
	check(game.sim.state.salvage_plan.get("phase","") == "cached" and game.sim.state.has("recovery_cache"),"parcel stays recoverable when cargo cannot fit it")
	near(game.sim.cargo_weight(),103,"failed cache pickup does not add partial or hidden parcel weight")
	game.sim.state.cargo.S = 0
	game._recover_cache()
	check(game.sim.state.salvage_plan.get("phase","") == "loaded" and not game.sim.state.has("recovery_cache"),"fitting parcel is recovered and its empty cache is removed")
	near(game.sim.cargo_weight(),weight,"cache recovery preserves complete parcel weight")
	check(game._navigation_destination() == "base","recovered parcel guides home")
	game._recover_cache()
	near(game.sim.cargo_weight(),weight,"repeat cache interaction cannot clone a parcel")
	await home()
	game._on_action("unload",null)
	check(game.sim.state.salvage_completed == completed+1,"recovered parcel settles exactly once")
	for key in Simulation.MATERIALS:
		near(game.sim.state.materials[key],stored[key]+int(EXPECTED.A.get(key,0)),"recovered shipment conserves materials: "+key)
	sections.append("cache")

func _test_unique_cache_navigation() -> void:
	game._on_action("new",null)
	LegacyFixture.prepare_scene(game)
	await visit("A")
	check(game.sim.prepare_site("A").ok and game.sim.collect("A","unique").ok,"legacy core-equipment cache uses a genuinely collected drum")
	game.navigation_target = "A"
	game._on_action("retreat",null)
	check(game.sim.state.recovery_cache.unique.has("winch_drum"),"unique drum remains at the cache")
	check(game._navigation_destination() == "cache" and game.sim.get_objective().contains("遗留"),"core-equipment objective no longer points at empty warehouse")
	var point: Vector3 = game.interact_points.cache
	await teleport(point+Vector3(0,0.2,1.6),point+Vector3(3,0.4,0))
	game._recover_cache()
	check(game.sim.state.cargo_unique.has("winch_drum") and game._navigation_destination() == "base","recovered core equipment changes objective back to unloading")
	sections.append("unique_navigation")
