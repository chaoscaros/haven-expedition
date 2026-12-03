extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Actual main/HUD callbacks and physics queries with teleported fixtures.
## Work advances in fixed 0.25 second steps; this is not driving or real-time survival acceptance.

const Simulation = preload("res://scripts/simulation.gd")
const EXPECTED := {
	"A":{"S":14,"M":3,"E":2,"P":12,"F":20},
	"B":{"S":14,"M":4,"E":2,"P":10,"F":20},
	"C":{"S":18,"M":5,"E":4,"P":8,"F":30}
}
const GROUP := {"S":"parts","M":"parts","E":"parts","P":"supply","F":"supply","unique":"unique"}
var game
var checks := 0
var failures: Array[String] = []
var skipped: Array[String] = []
var finished_sections: Array[String] = []
var test_save := ""

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	test_save = "user://tests/expedition_scene_%d_%d.json" % [OS.get_process_id(), Time.get_ticks_usec()]
	var scene = load("res://main.tscn")
	check(scene is PackedScene, "real main scene loads")
	if not scene is PackedScene:
		finish()
		return
	game = scene.instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 30000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world, "world and expedition nodes become ready")
	if not game.ready_world:
		game.queue_free()
		await process_frame
		finish()
		return
	game.set_process(false)
	game.set_physics_process(false)
	game.save_path = ProjectSettings.globalize_path(test_save)
	game.verification = false
	await physics_frame
	await physics_frame
	check(game.remote_look, "scene retains default remote look")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "headless test does not capture pointer")
	game._on_action("new", null)
	LegacyFixture.prepare_scene(game)
	await _test_node_access()
	await _test_preparation()
	await _test_capacity_and_truck()
	await _test_full_route()
	await _test_navigation()
	_test_existing_save_readonly()
	check(finished_sections == ["nodes","preparation","capacity","route","navigation","legacy"], "every test section reaches its final assertion without a script abort")
	game.started = false
	game.queue_free()
	await process_frame
	for suffix in ["", ".bak", ".tmp", ".swap"]:
		if FileAccess.file_exists(test_save + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(test_save + suffix))
	finish()

func finish() -> void:
	print("EXPEDITION_SCENE_TEST: %d checks, %d failures, %d skipped; real scene + teleport/0.25s work fixtures, no driving playtest" % [checks, failures.size(), skipped.size()])
	for description in failures:
		printerr("FAIL: ", description)
	for reason in skipped:
		print("SKIP: ", reason)
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)

func near(actual: float, expected: float, description: String) -> void:
	check(absf(actual - expected) < 0.0001, "%s (%.5f / %.5f)" % [description, actual, expected])

func state_snapshot() -> Dictionary:
	var value: Dictionary = game.sim.state.duplicate(true)
	value.erase("last_message")
	return value

func press(key: int) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = true
	root.push_input(event, true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event, true)

func panel_text() -> String:
	var text: String = game.hud.modal_title.text + "\n" + game.hud.modal_text.text
	for child in game.hud.modal_rows.get_children():
		if child is Label or child is Button:
			text += "\n" + child.text
	return text

func click_prefix(prefix: String) -> bool:
	for child in game.hud.modal_rows.find_children("*", "Button", true, false):
		if child is Button and child.text.begins_with(prefix) and not child.disabled:
			child.pressed.emit()
			return true
	return false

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
	game._on_action("close", null)
	await physics_frame
	await physics_frame
	game._update_interaction()

func visit(site: String, resource: String) -> String:
	var id: String = site + "_" + GROUP[resource]
	var point: Vector3 = game.salvage_points[id].position
	await teleport(point + Vector3(0,0.25,1.6), game.interact_points[site] + Vector3(3,0.4,0))
	check(game._node_accessible(id), "node has an unobstructed reachable fixture: " + id)
	check(game.nearest == id, "real proximity selects correct node: " + id)
	return id

func finish_work() -> void:
	var steps := 0
	while not game.busy.is_empty() and steps < 1000:
		game._update_work(0.25)
		steps += 1
	check(game.busy.is_empty(), "fixed-step work reaches completion or valid cancellation")

func prepare(site: String) -> void:
	var id: String = await visit(site, "unique")
	press(KEY_E)
	check(game.hud.modal_kind == "loot", "E opens actual device panel: " + site)
	check(click_prefix(str(game.salvage_points[id].prepare_label)), "device panel starts preparation: " + site)
	check(game.busy.get("kind", "") == "prepare", "preparation is distinct scene work: " + site)
	finish_work()
	check(game.sim.site_prepared(site), "completed scene work commits preparation: " + site)

func load_resource(site: String, resource: String, amount: int) -> void:
	await visit(site, resource)
	press(KEY_E)
	check(game.hud.modal_kind == "loot", "E opens resource panel: %s/%s" % [site, resource])
	if resource == "unique":
		check(click_prefix("装载 "), "device load button dispatches action: " + site)
	else:
		check(click_prefix("装载 " + str(game.NAMES[resource])), "resource load button dispatches action: %s/%s" % [site, resource])
	check(game.busy.get("kind", "") == "load", "actual load starts: %s/%s" % [site, resource])
	if not game.busy.is_empty():
		check(int(game.busy.amount) == amount, "scene chooses expected quantity: %s/%s" % [site, resource])
	finish_work()
	# Production refresh schedules safe CollisionShape updates at the frame boundary.
	await process_frame
	await physics_frame
	var node_id: String = site + "_" + GROUP[resource]
	var visual: Dictionary = game.expedition_sites._visuals[node_id]
	if resource == "unique":
		check(not visual.payload.visible, "loaded unique equipment disappears from actual station: " + site)
		for shape: CollisionShape3D in visual.movable_bodies.unique.get_children():
			check(shape.disabled,"loaded unique equipment no longer has a blocking physical shape: "+site)
	elif int(game.sim.state.sites[site].remaining[resource]) == 0:
		check(not visual.contents[resource].visible, "depleted resource contents disappear from actual station: %s/%s" % [site, resource])
		for shape: CollisionShape3D in visual.movable_bodies[resource].get_children():
			check(shape.disabled,"exhausted resource has no stale physical shape: %s/%s" % [site,resource])
	for shape: CollisionShape3D in visual.fixed_body.get_children():
		check(not shape.disabled,"collecting contents preserves the fixed pallet/table/crate: "+node_id)

func return_and_unload() -> void:
	await teleport(game.interact_points.base + Vector3(0,0.4,2.5), Vector3(5,0.4,7))
	var cargo: Dictionary = game.sim.state.cargo.duplicate(true)
	var unique: Array = game.sim.state.cargo_unique.duplicate()
	var stored: Dictionary = game.sim.state.materials.duplicate(true)
	var base_fuel: float = game.sim.state.base_fuel
	press(KEY_E)
	check(game.hud.modal_kind == "base", "E opens real base services")
	check(click_prefix("卸下全部货物"), "base unload button dispatches actual unload")
	check(game.hud.modal_kind == "receipt", "nonempty shipment shows return-home receipt")
	for resource in ["S","M","E","P"]:
		near(game.last_receipt.materials[resource], cargo[resource], "UI receipt records shipped " + resource)
		near(game.sim.state.materials[resource], stored[resource] + cargo[resource], "receipt matches stored delta " + resource)
		if int(cargo[resource]) > 0:
			check(panel_text().contains(str(game.NAMES[resource]) + "  +%d" % int(cargo[resource])), "receipt visibly lists shipped " + resource)
	near(game.last_receipt.F, cargo.F, "UI receipt records shipped fuel")
	near(game.sim.state.base_fuel, base_fuel + cargo.F, "UI fuel receipt matches base fuel delta")
	check(game.last_receipt.unique == unique, "UI receipt lists exactly the delivered devices")
	for id in unique:
		check(panel_text().contains(Simulation.LABELS[id]), "receipt visibly names unique equipment " + id)
	near(game.sim.cargo_weight(), 3, "scene unload clears cargo with pack reservation intact")
	check(game.navigation_target.is_empty(), "return-home receipt restores automatic navigation")

func _test_node_access() -> void:
	check(game.salvage_points.size() == 9, "three distinct material/equipment stations exist at each destination")
	check(game.expedition_sites.find_children("*","CollisionShape3D",true,false).size()==179,"station and indoor equipment budget is 179 simple shapes")
	check(game.expedition_sites.find_children("*","StaticBody3D",true,false).size()==37,"station and indoor equipment budget is 37 compound bodies")
	for id: String in game.salvage_points:
		var own_rids: Array[RID]=game.expedition_sites.interaction_collision_rids(id)
		check(not own_rids.is_empty(),id+" exposes only its own interaction exclusions")
		for body: StaticBody3D in game.expedition_sites._visuals[id].station.find_children("*","StaticBody3D",true,false):
			check(body.get_meta("station_id")==id and own_rids.has(body.get_rid()),id+" keeps exact collision ownership in actual main")
	for site in ["A", "B", "C"]:
		await teleport(game.interact_points[site] + Vector3(0,0.3,0), game.interact_points[site] + Vector3(3,0.4,0))
		game._show_loot(site)
		check(not panel_text().contains("装载 ") and panel_text().contains("标记 "), "entrance panel only directs exploration: " + site)
		var before: Dictionary = state_snapshot()
		game._on_action("load_item", {"site":site,"resource":"S","amount":1})
		check(game.busy.is_empty() and state_snapshot() == before, "entrance cannot remotely load shelf materials: " + site)
	await visit("A", "S")
	check(not game.hud.prompt.text.begins_with("E E "), "station prompt shows interaction key only once")
	var before: Dictionary = state_snapshot()
	game._on_action("load_item", {"site":"A","node":"A_parts","resource":"P","amount":1})
	check(game.busy.is_empty() and state_snapshot() == before, "parts shelf cannot supply construction packs")
	game._on_action("load_item", {"site":"A","resource":"P","amount":1})
	check(game.busy.is_empty() and state_snapshot() == before, "omitting node id cannot bypass correct resource location")
	var point: Vector3 = game.salvage_points.A_parts.position
	var blocker := StaticBody3D.new()
	blocker.collision_layer = 1
	var collision := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(6,4,0.2)
	collision.shape = box
	blocker.add_child(collision)
	blocker.position = (game.player.position + Vector3(0,1.5,0) + point + Vector3(0,0.85,0)) * 0.5
	game.add_child(blocker)
	await physics_frame
	await physics_frame
	check(not game._node_accessible("A_parts"), "real static collision occludes resource ray")
	game._update_interaction()
	check(game.nearest != "A_parts", "occluded shelf is not offered by proximity interaction")
	game._on_action("load_item", {"site":"A","resource":"S","amount":1})
	check(game.busy.is_empty() and state_snapshot() == before, "occluded resource cannot be collected even through direct action")
	blocker.queue_free()
	await physics_frame
	await physics_frame
	check(game._node_accessible("A_parts"), "removing obstruction restores genuine access")
	finished_sections.append("nodes")

func _test_preparation() -> void:
	game._on_action("new", null)
	LegacyFixture.prepare_scene(game)
	await visit("A", "unique")
	var before: Dictionary = state_snapshot()
	game._on_action("load_item", {"site":"A","resource":"unique","amount":1})
	check(game.busy.is_empty() and state_snapshot() == before, "unprepared unique cannot start scene loading")
	game._on_action("prepare_site", "A_unique")
	check(game.busy.get("kind", "") == "prepare", "preparation begins")
	if not game.busy.is_empty():game._update_work(float(game.busy.total) * 0.5)
	check(not game.sim.site_prepared("A"), "partial preparation has no persistent completion")
	press(KEY_ESCAPE)
	check(game.busy.is_empty() and game.hud.modal_kind == "pause", "real Escape cancels preparation and pauses")
	check(state_snapshot() == before, "cancelled preparation commits no resources or progress")
	await prepare("A")
	check(not game.sim.state.sites.A.unique_taken and game.sim.state.cargo_unique.is_empty(), "prepared device remains physically uncollected")
	var prepared: Dictionary = state_snapshot()
	game._on_action("prepare_site", "A_unique")
	check(game.busy.is_empty() and state_snapshot() == prepared, "repeated preparation creates no work or reward")
	check(game._save(true), "prepared scene saves only to isolated fixture")
	game.sim.state.sites.A.prepared = false
	game._on_action("load", null)
	check(game.sim.site_prepared("A") and not game.sim.state.sites.A.unique_taken, "scene load retains prepared but not collected state")
	check(game.remote_look and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "loading preserves safe remote pointer mode")
	game._show_map()
	check(game.hud.get_map_target_status("A").contains("待装车"), "main passes restored preparation state to the map")
	await visit("A", "S")
	game._on_action("load_item", {"site":"A","resource":"S","amount":4})
	check(game.busy.get("kind", "") == "load", "ordinary shelf loading starts")
	var original: Dictionary = state_snapshot()
	game._update_work(0.25)
	press(KEY_ESCAPE)
	check(game.busy.is_empty() and state_snapshot() == original, "cancelled ordinary loading consumes no remaining material")
	finished_sections.append("preparation")

func _test_capacity_and_truck() -> void:
	game._on_action("new", null)
	LegacyFixture.prepare_scene(game)
	await visit("A", "S")
	game.truck.position = game.interact_points.A + Vector3(30,0.4,0)
	var before: Dictionary = state_snapshot()
	game._on_action("load_item", {"site":"A","resource":"S","amount":1})
	check(game.busy.is_empty() and state_snapshot() == before, "distant truck rejects loading atomically")
	await visit("A", "S")
	game._on_action("load_item", {"site":"A","resource":"S","amount":1})
	check(game.busy.get("kind", "") == "load", "nearby truck starts loading")
	game.truck.position = game.interact_points.A + Vector3(30,0.4,0)
	game._update_work(0.25)
	check(game.busy.is_empty() and state_snapshot() == before, "truck leaving during loading cancels without consuming loot")
	for resource in ["S","M","E"]:
		await load_resource("C", resource, EXPECTED.C[resource])
	await prepare("C")
	before = state_snapshot()
	game._on_action("load_item", {"site":"C","resource":"unique","amount":1})
	check(game.busy.is_empty() and state_snapshot() == before, "overweight device fails atomically while retaining preparation")
	await return_and_unload()
	await load_resource("C", "unique", 1)
	near(game.sim.cargo_weight(), 93, "manual transport works without G2 after freeing cargo")
	for resource in ["P","F"]:
		await load_resource("C", resource, EXPECTED.C[resource])
	await load_resource("A", "S", 3)
	near(game.sim.cargo_weight(), 119.5, "partial loading respects remaining total capacity")
	near(game.sim.state.sites.A.remaining.S, 11, "partial load leaves exact unused resource at shelf")
	await visit("A", "M")
	before = state_snapshot()
	game._on_action("load_item", {"site":"A","resource":"M","amount":3})
	check(game.busy.is_empty() and state_snapshot() == before, "insufficient remaining capacity cannot consume a mechanical part")
	finished_sections.append("capacity")

func _test_full_route() -> void:
	game._on_action("new", null)
	LegacyFixture.prepare_scene(game)
	for site in ["A", "B", "C"]:
		for resource in ["S","M","E","P","F"]:
			await load_resource(site, resource, EXPECTED[site][resource])
		await prepare(site)
		await load_resource(site, "unique", 1)
		check(game._navigation_destination() == "base", "loaded equipment guides player home: " + site)
		await return_and_unload()
		if site != "C":
			game._on_action("craft", "G1" if site == "A" else "G2")
			check(game.sim.state.upgrades.G1 if site == "A" else game.sim.state.upgrades.G2, "actual base action installs upgrade: " + site)
		else:
			game._on_action("craft", "workshop")
			check(game.build_mode and game.pending_facility, "workshop uses actual placement flow")
			game.build_cell = Vector2i(-2,-2)
			game.build_valid = true # Known allowed base pad; placement input geometry is tested elsewhere.
			game._place_building()
			check(game.sim.state.upgrades.workshop, "placing workshop consumes its delivered machine")
			game._on_action("craft", "G3")
			check(game.sim.state.upgrades.G3 and game.sim.state.complete, "actual final upgrade completes expedition loop")
	check(game.sim.state.materials == {"S":14,"M":2,"E":1,"P":34}, "scene route preserves original economy across all physical stations")
	near(game.sim.state.base_fuel, 110, "scene route preserves all fuel rewards")
	for site in ["A","B","C"]:
		for resource in ["S","M","E","P","F"]:
			near(game.sim.state.sites[site].remaining[resource], 0, "all collected resources are depleted: %s/%s" % [site, resource])
	check(game._save(true), "completed expedition saves in isolated fixture")
	game._on_action("load", null)
	check(game.sim.state.complete, "completed expedition persists after scene reload")
	game._show_map()
	check(game.hud.get_map_target_status("A").contains("已搬走") and game.hud.get_map_target_status("A").contains("已取空"), "main passes completed loot state to the map")
	await visit("A", "unique")
	var before: Dictionary = state_snapshot()
	game._on_action("load_item", {"site":"A","resource":"unique","amount":1})
	check(game.busy.is_empty() and state_snapshot() == before, "scene reload cannot duplicate installed equipment")
	finished_sections.append("route")

func _test_navigation() -> void:
	game._on_action("new", null)
	LegacyFixture.prepare_scene(game)
	check(game._navigation_destination() == "A", "new journey uses automatic first destination")
	game._show_map()
	check(game.hud.modal_kind == "map" and game.hud.map_view.visible, "actual map displays")
	game._on_action("navigate", "C")
	check(game._navigation_destination() == "C" and not game.hud.modal.visible, "manual industrial-site selection overrides early upgrade guidance")
	game._update_waypoint()
	check(game.waypoint.text.contains("C"), "selected destination drives actual world waypoint")
	game._on_action("mark_salvage", "A_parts")
	check(game._navigation_destination() == "A" and game.salvage_target == "A_parts", "local shelf marker selects its parent destination")
	await visit("A", "S")
	game._update_waypoint()
	check(game.waypoint.text.contains(str(game.salvage_points.A_parts.title)), "near-site waypoint identifies selected material station")
	game._on_action("navigate", "base")
	check(game.salvage_target.is_empty() and game._navigation_destination() == "base", "manual home selection clears stale local marker")
	game._on_action("navigate", "not_a_site")
	check(game._navigation_destination() == "base", "invalid navigation target is ignored")
	game._on_action("new", null)
	LegacyFixture.prepare_scene(game)
	check(game.salvage_target.is_empty() and game.navigation_target.is_empty(), "new journey clears manual navigation")
	finished_sections.append("navigation")

func _test_existing_save_readonly() -> void:
	var path := "res://../saves/slot1.json"
	if not FileAccess.file_exists(path):
		skipped.append("No project slot1 exists; synthetic schema 1 migration is covered by expedition_simulation_test.")
		finished_sections.append("legacy")
		return
	var before := FileAccess.get_sha256(path)
	var isolated = LegacyFixture.new_sim()
	check(isolated.load_game(path), "existing project slot1 loads read-only into a separate RefCounted simulation")
	check(FileAccess.get_sha256(path) == before, "compatibility read leaves real save bytes unchanged")
	for site in ["A","B","C"]:
		check(isolated.state.sites[site].get("prepared") is bool, "existing save receives safe preparation state: " + site)
	finished_sections.append("legacy")
