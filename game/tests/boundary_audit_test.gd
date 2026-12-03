extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Diagnostic reproductions, or fixed-behavior regressions with --expect-fixed.
## Production main is frozen between explicit UI callbacks; fixtures teleport actors.

const Simulation = preload("res://scripts/simulation.gd")
var game
var checks := 0
var setup_failures: Array[String] = []
var issues: Array[Dictionary] = []
var completed: Array[String] = []
var fixture_prefix := ""
var fixture_paths: Array[String] = []
var formal_hash := ""
var expect_fixed := false

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	expect_fixed = OS.get_cmdline_user_args().has("--expect-fixed")
	fixture_prefix = "user://tests/boundary_audit_%d_%d_" % [OS.get_process_id(),Time.get_ticks_usec()]
	formal_hash = file_hash("res://../saves/slot1.json")
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.save_path = ProjectSettings.globalize_path(fixture_prefix+"scene.json")
	var deadline := Time.get_ticks_msec()+30000
	while not game.ready_world and Time.get_ticks_msec()<deadline:
		await process_frame
	check(game.ready_world,"actual scene reaches ready_world")
	if not game.ready_world:
		await finish()
		return
	game.set_process(false)
	game.set_physics_process(false)
	game.verification = true # Main callbacks cannot write; core persistence fixtures use separate paths.
	await physics_frame
	await physics_frame
	await _inventory_repair_feedback()
	await _ordinary_build_preview()
	await _pending_facility_shortcut()
	_invalid_next_building_id()
	check(completed == ["inventory","preview","shortcut","counter"],"all diagnostic sections complete")
	check(file_hash("res://../saves/slot1.json")==formal_hash,"formal save remains byte-identical")
	await finish()

func file_hash(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		setup_failures.append(description)
		printerr("AUDIT_SETUP_FAILURE: ",description)

func key(code: int) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	root.push_input(event,true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event,true)

func all_controls(node: Node) -> Array[Node]:
	var found: Array[Node] = []
	for child in node.get_children():
		found.append(child)
		found.append_array(all_controls(child))
	return found

func find_button(prefix: String) -> Button:
	for node in all_controls(game.hud.modal_rows):
		if node is Button and node.text.begins_with(prefix):return node
	return null

func panel_text() -> String:
	var text := ""
	for node in all_controls(game.hud.modal_rows):
		if node is Label or node is Button:text += node.text+"\n"
	return text

func fresh() -> void:
	LegacyFixture.start_game(game)
	game.window_focused = true
	game.fallback_keys.clear()
	game.player.position = Vector3(-3,0.35,18)
	game.truck.position = Vector3(5,0.35,7)
	await physics_frame
	await physics_frame

func _inventory_repair_feedback() -> void:
	await fresh()
	game.player.position = game.truck.position+Vector3(2,0,0)
	game.sim.state.vehicle.mobility = 20.0
	game._show_inventory()
	game.hud.inventory_view.select_item("repair_kit")
	var button := find_button("修理最弱系统")
	check(button!=null,"real inventory has emergency repair button")
	if button==null:return
	var before := {"kits":game.sim.state.repair_kits,"mobility":game.sim.state.vehicle.mobility,"button":button.text,"panel":panel_text()}
	button.pressed.emit()
	game._refresh_hud(0.2)
	var current_button := find_button("修理最弱系统")
	check(game.sim.state.repair_kits==1 and game.sim.state.vehicle.mobility==40.0,"button actually spends kit and repairs correct system")
	check(current_button!=null,"inventory remains open after repair")
	var after := {"kits":game.sim.state.repair_kits,"mobility":game.sim.state.vehicle.mobility,"button":current_button.text if current_button else "missing","panel":panel_text()}
	if expect_fixed:
		var card_text:=""
		for node in all_controls(game.hud.inventory_view.card_buttons["repair_kit"]):
			if node is Label:card_text+=node.text
		check(current_button != null and card_text.contains("× 1"), "inventory repair count refreshes immediately")
		check(after.panel != before.panel and after.panel.contains("40"), "inventory repair condition refreshes immediately")
	issues.append({"id":"repair_inventory_stale","severity":"P2","reproduced":current_button!=null and current_button.text==before.button and after.panel==before.panel,"trigger":"Near truck, open inventory with mobility20/kits2, click emergency repair, refresh HUD.","expected":"Inventory count and vehicle condition update after successful action.","before":before,"after":after,"minimal_fix":"Refresh inventory after repair action, as eat and portable_refuel already do."})
	completed.append("inventory")

func aim_build_cursor() -> void:
	game.camera.position = Vector3(24,30,16)
	game.camera.look_at(Vector3(24,0,0))
	var mouse := InputEventMouseMotion.new()
	mouse.position = root.get_visible_rect().size*0.5
	mouse.global_position = mouse.position
	root.push_input(mouse,true)
	# Headless DisplayServer may keep the viewport cursor at its previous OS
	# coordinate. Position the camera so that the actual reported ray hits the
	# fixture cell; do not replace production projection or placement guards.
	var cursor: Vector2 = game.get_viewport().get_mouse_position()
	var origin: Vector3 = game.camera.project_ray_origin(cursor)
	var direction: Vector3 = game.camera.project_ray_normal(cursor)
	var hit: Vector3 = origin+direction*(-origin.y/direction.y)
	game.camera.position += Vector3(24-hit.x,0,-hit.z)
	game._update_build_preview()
	check(game.build_cell==Vector2i(12,0),"real preview ray hits intended free grid cell")

func click_build_cursor() -> void:
	var event := InputEventMouseButton.new()
	event.position = root.get_visible_rect().size*0.5
	event.global_position = event.position
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	root.push_input(event,true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event,true)

func _ordinary_build_preview() -> void:
	await fresh()
	game.sim.state.materials.P = 0
	key(KEY_B)
	check(game.build_mode and game.build_kind=="floor","B begins actual floor construction")
	aim_build_cursor()
	var green_without_materials: bool = game.build_valid
	var inventory: Dictionary = game.sim.state.materials.duplicate()
	click_build_cursor()
	check(game.sim.state.buildings.is_empty() and game.sim.state.materials==inventory,"core rejects unaffordable placement without spending")
	var rejected_message: String = game.hud.message.text
	game.sim.state.materials.P = 4
	game._update_build_preview()
	click_build_cursor()
	check(game.sim.state.buildings.size()==1,"same valid cell places one floor when affordable")
	game._update_build_preview()
	var green_duplicate: bool = game.build_valid
	if expect_fixed:
		check(not green_without_materials, "ordinary preview rejects insufficient materials")
		check(not green_duplicate, "ordinary preview rejects duplicate piece")
	click_build_cursor()
	check(game.sim.state.buildings.size()==1,"core rejects duplicate floor without adding a second record")
	issues.append({"id":"ordinary_preview_accepts_unbuildable","severity":"P2","reproduced":green_without_materials and green_duplicate,"trigger":"Open normal floor tool over free cell with P0; then place one affordable floor and hover the same cell.","expected":"Preview validity agrees with affordability and duplicate restrictions before clicking.","observed":{"green_without_materials":green_without_materials,"insufficient_message":rejected_message,"green_duplicate":green_duplicate,"duplicate_message":game.hud.message.text},"minimal_fix":"Use one side-effect-free ordinary-build validation for preview and final placement, covering cost and same-kind/cell/rotation duplication."})
	completed.append("preview")

func _pending_facility_shortcut() -> void:
	await fresh()
	game._show_base("facilities")
	var button := find_button("建造 备用燃料架")
	check(button!=null,"facility page exposes actual rack construction button")
	if button==null:return
	button.pressed.emit()
	check(game.build_kind=="fuel_rack" and game.pending_facility,"facility button starts its pending placement mode")
	key(KEY_B)
	var after_b := {"kind":game.build_kind,"pending":game.pending_facility}
	game._on_action("build_kind","wall")
	var after_selection: String = game.build_kind
	if expect_fixed:
		check(after_b.kind == "fuel_rack" and after_b.pending, "repeated B preserves pending facility placement")
		check(after_selection == "fuel_rack", "ordinary selection cannot corrupt pending facility mode")
	issues.append({"id":"build_shortcut_preserves_wrong_pending_mode","severity":"P2","reproduced":after_b.kind=="floor" and after_b.pending and after_selection=="floor","trigger":"Start fuel rack placement, press B again, then select the wall construction tool.","expected":"B should keep the facility preview or switch cleanly to ordinary building with usable tool selection.","observed":{"after_b":after_b,"after_wall_selection":after_selection},"minimal_fix":"Ignore B while already in build mode, or reset pending_facility when replacing the construction task."})
	key(KEY_ESCAPE)
	check(not game.build_mode and not game.pending_facility,"Escape still provides a safe recovery path")
	completed.append("shortcut")

func _invalid_next_building_id() -> void:
	var sim = LegacyFixture.new_sim()
	sim.state.next_building_id = 0
	var path := fixture_prefix+"bad_counter.json"
	fixture_paths.append(path)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var file := FileAccess.open(path,FileAccess.WRITE)
	check(file!=null,"isolated schema fixture opens")
	if file==null:return
	file.store_string(JSON.stringify({"schema_version":1,"state":sim.state}))
	file.close()
	var before_hash := file_hash(path)
	var restored = LegacyFixture.new_sim()
	var accepted: bool = restored.load_game(path)
	var built: Dictionary = restored.build_piece("floor",Vector2i(12,0)) if accepted else {}
	var saved: bool = restored.save_game(path) if built.get("ok",false) else false
	if expect_fixed:
		check(not accepted, "empty malformed zero building counter is rejected at load")
	issues.append({"id":"zero_build_counter_loads_then_breaks_save","severity":"P2","reproduced":accepted and built.get("ok",false) and built.get("id",-1)==0 and not saved,"trigger":"Load schema1 data with no buildings and next_building_id=0, then place a floor and save.","expected":"Malformed next_building_id is rejected before replacing live state.","observed":{"load_accepted":accepted,"build_result":built,"save_succeeded":saved,"new_id":built.get("id",-1)},"minimal_fix":"Validate next_building_id as integer >=1 rather than sharing the nonnegative inventory-counter bound."})
	check(file_hash(path)==before_hash,"failed subsequent save does not overwrite fixture source")
	var valid = LegacyFixture.new_sim()
	check(valid.build_piece("floor",Vector2i(12,0)).id==1 and valid._valid_state(valid.state),"normal initial counter produces a valid saveable building")
	completed.append("counter")

func finish() -> void:
	var reproduced := 0
	for issue in issues:
		if issue.reproduced:reproduced+=1
	var report := {"diagnostic_only":not expect_fixed,"headless":true,"checks":checks,"setup_failures":setup_failures,"reproduced_defects":reproduced,"issues":issues,"scope":"Real UI callbacks/key/mouse dispatch and fixed isolated fixtures; no driving or rendering acceptance.","formal_save_unchanged":file_hash("res://../saves/slot1.json")==formal_hash,"source_hashes":{"main":file_hash("res://scripts/main.gd"),"simulation":file_hash("res://scripts/simulation.gd"),"hud":file_hash("res://scripts/hud.gd")}}
	var report_path := "res://../evidence/boundary-audit-0.1.11.json"
	var file := FileAccess.open(report_path,FileAccess.WRITE)
	if file!=null:
		file.store_string(JSON.stringify(report,"\t"))
		file.close()
	else:
		setup_failures.append("cannot write audit report")
	print("BOUNDARY_AUDIT "+JSON.stringify({"checks":checks,"setup_failures":setup_failures,"reproduced_defects":reproduced,"report":ProjectSettings.globalize_path(report_path),"diagnostic_only":not expect_fixed}))
	if is_instance_valid(game):
		game.started=false
		game.queue_free()
		await process_frame
	for path in fixture_paths:
		for suffix in ["",".bak",".tmp",".swap"]:
			if FileAccess.file_exists(path+suffix):DirAccess.remove_absolute(ProjectSettings.globalize_path(path+suffix))
	quit(0 if setup_failures.is_empty() else 1)
