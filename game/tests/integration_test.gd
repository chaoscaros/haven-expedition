extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Real scene callbacks with teleported fixtures. This is not a driving-route playtest.
var game
var checks := 0
var failures: Array[String] = []
var test_save := "user://tests/integration_save.json"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var scene = load("res://main.tscn")
	check(scene is PackedScene, "main scene loads")
	if not scene is PackedScene:
		finish()
		return
	game = scene.instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 30000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world, "world reaches ready_world")
	if not game.ready_world:
		finish()
		return
	game.set_process(false)
	game.set_physics_process(false)
	await physics_frame
	await physics_frame
	game.save_path = ProjectSettings.globalize_path(test_save)
	game.verification = false
	_test_vehicle_and_pause()
	_test_loading_and_upgrades()
	_test_winch()
	_test_building_and_facility()
	_test_recovery_and_cache()
	_test_save_load()
	_test_base_heating()
	_test_merged_cache_capacity()
	_test_new_game()
	await _test_safe_exit_positions()
	_test_modal_and_quit_guards()
	_test_remote_input_fallback()
	game.started = false
	game.queue_free()
	await process_frame
	for suffix in ["", ".bak", ".swap", ".tmp"]:
		if FileAccess.file_exists(test_save + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(test_save + suffix))
	finish()

func finish() -> void:
	print("INTEGRATION_TEST: %d checks, %d failures; scene callbacks + teleport fixtures, no driving-route playtest" % [checks, failures.size()])
	for failure in failures:
		printerr("FAIL: ", failure)
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)

func near(actual: float, expected: float, description: String) -> void:
	check(absf(actual - expected) < 0.0001, "%s (%.4f vs %.4f)" % [description, actual, expected])

func press(key: int) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key
	event.pressed = true
	root.push_input(event, true)

func teleport_to(point: Vector3, include_truck: bool = true) -> void:
	game.driving = false
	game.player.position = point + Vector3(0, 0.4, 0)
	game.player.velocity = Vector3.ZERO
	if include_truck:
		game.truck.position = point + Vector3(3, 0.4, 0)
		game.truck.velocity = Vector3.ZERO
	game.speed = 0.0
	game.sim.state.at_base = game._at_base()
	game._on_action("close", null)
	game._update_interaction()

func base() -> void:
	teleport_to(game.interact_points.base)

func load_item(site: String, resource: String, amount: int = 1) -> void:
	visit_station(site,resource)
	if resource=="unique" and not game.sim.site_prepared(site):
		game._on_action("prepare_site",site+"_unique")
		check(not game.busy.is_empty(),site+" begins physical equipment preparation")
		if not game.busy.is_empty():game._update_work(float(game.busy.remaining)+0.001)
	game._on_action("load_item", {"site":site,"resource":resource,"amount":amount})
	check(not game.busy.is_empty(), "%s %s begins real loading" % [site, resource])
	if not game.busy.is_empty():
		game._update_work(float(game.busy.remaining) + 0.001)
	check(game.busy.is_empty(), "%s %s loading finishes" % [site, resource])

func visit_station(site:String,resource:String)->void:
	teleport_to(game.interact_points[site])
	var point:Vector3=game.salvage_points[game._node_for_resource(site,resource)].position
	game.player.position=point+Vector3(0,0.4,2.7)
	game._update_interaction()

func unload() -> void:
	base()
	game._on_action("unload", null)
	near(game.sim.cargo_weight(), 3.0, "real base action unloads cargo")

func _test_vehicle_and_pause() -> void:
	check(game.hud.modal_kind == "title" and game.hud.modal.visible, "title shown")
	game._on_action("close", null)
	check(game.hud.modal_kind == "title" and game.hud.modal.visible and not game.started, "close action cannot dismiss title before a journey starts")
	game._on_action("new", null)
	LegacyFixture.prepare_scene(game)
	check(game.started and not game.hud.modal.visible, "new action starts playable scene")
	teleport_to(game.interact_points.winch)
	game._interact()
	check(game.busy.is_empty() and not game.sim.state.get("winch_cleared", false), "unupgraded vehicle cannot start optional winch action")
	near(game.winch_gate.position.distance_to(game.winch_home), 0, "blocked winch leaves gate in original position")
	game._on_action("new", null)
	LegacyFixture.prepare_scene(game)
	game.player.position = game.truck.position + Vector3(2.5, 0, 0)
	game._update_interaction()
	check(game.nearest == "vehicle", "proximity selects vehicle")
	game._interact()
	check(game.driving and game.player.collision_layer == 0, "boarding switches collision and driving")
	var cargo: Dictionary = game.sim.state.cargo.duplicate()
	var fuel: float = game.sim.state.fuel
	press(KEY_X)
	game._physics_process(0.75)
	check(game.deployed and game.deployment > 0 and game.deployment < 1, "deploy has intermediate animation pose")
	game._physics_process(0.75)
	near(game.deployment, 1, "deployment completes in 1.5 seconds")
	check(game.sim.state.cargo == cargo, "deployment preserves cargo")
	near(game.sim.state.fuel, fuel, "deployment consumes no fuel")
	game.sim.state.fuel = 0.0
	press(KEY_X)
	game._physics_process(1.5)
	check(not game.deployed and game.deployment == 0, "empty tank allows manual folding")
	game.sim.state.fuel = fuel
	game._update_interaction()
	game._interact()
	check(not game.driving and game.player.collision_layer == 1, "exit restores walking collision")
	check(game.player.position.distance_to(game.truck.position) > 2, "exit places player beside vehicle")
	game._on_action("pause", null)
	var snapshot: Dictionary = game.sim.state.duplicate(true)
	game._physics_process(120.0)
	check(game.sim.state == snapshot, "pause freezes all simulation state")
	game._on_action("close", null)
	var elapsed: float = game.sim.state.elapsed
	game._physics_process(0.1)
	near(game.sim.state.elapsed, elapsed + 0.1, "closing pause resumes time")
	var before_damage: float = game.sim.state.elapsed
	check(game.sim.apply_damage(20).ok, "explicit collision API succeeds")
	near(game.sim.state.vehicle.mobility, 80, "collision immediately damages mobility")
	near(game.sim.state.elapsed, before_damage, "collision does not invent elapsed time")

func _test_loading_and_upgrades() -> void:
	teleport_to(game.interact_points.A)
	game._interact()
	check(game.hud.modal_kind == "loot", "A interaction opens loot panel")
	visit_station("A","S")
	var untouched: Dictionary = game.sim.state.sites.A.duplicate(true)
	game._on_action("load_item", {"site":"A","resource":"S","amount":14})
	check(not game.busy.is_empty(), "load action starts timed work")
	game._update_work(1.0)
	check(game.sim.state.sites.A == untouched and game.sim.state.cargo.S == 0, "incomplete work leaves site inventory untouched")
	press(KEY_ESCAPE)
	check(game.busy.is_empty() and game.sim.state.sites.A == untouched, "Escape cancels without deductions")
	game._on_action("load_item", {"site":"A","resource":"M","amount":3})
	game.player.position += Vector3(12, 0, 0)
	game._update_work(1.0)
	check(game.busy.is_empty() and game.sim.state.sites.A == untouched, "walking away cancels without deductions")
	for pair in [["S",14],["M",3],["E",2],["P",12],["F",20],["unique",1]]:
		load_item("A", pair[0], pair[1])
	near(game.sim.cargo_weight(), 59.5, "actual loading produces exact A payload")
	var held: Dictionary = game.sim.state.cargo.duplicate(true)
	teleport_to(game.interact_points.base, false)
	game._on_action("unload", null)
	check(game.sim.state.cargo == held, "base player cannot remotely unload truck at A")
	unload()

	game._on_action("craft", "G1")
	check(game.sim.state.upgrades.G1, "base action installs G1")
	var inventory: Dictionary = game.sim.state.materials.duplicate()
	game._on_action("craft", "G1")
	check(game.sim.state.materials == inventory, "repeating G1 consumes nothing")
	visit_station("C","unique")
	game._on_action("prepare_site","C_unique")
	check(not game.busy.is_empty(),"C equipment preparation starts at machine")
	if not game.busy.is_empty():game._update_work(float(game.busy.remaining)+0.001)
	game._on_action("load_item", {"site":"C","resource":"unique","amount":1})
	check(not game.busy.is_empty() and game.busy.total == 180.0, "manual machine loading has real 180-second work timer")
	var manual_fuel: float = game.sim.state.fuel
	game._physics_process(1.0)
	near(game.sim.state.fuel, manual_fuel, "manual ramp loading inside workshop uses no power or out-of-range truck heat")
	game._update_work(178.0)
	check(not game.sim.state.sites.C.unique_taken, "machine remains unclaimed before timer ends")
	game._update_work(1.0)
	near(game.sim.cargo_weight(), 93, "manual machine loads without G2")
	for pair in [["S",18],["M",5],["E",4]]:
		load_item("C", pair[0], pair[1])
	near(game.sim.cargo_weight(), 120, "scene limits partial resource load to 120kg")
	check(game.sim.state.sites.C.remaining.E == 1, "partial loading leaves remaining E at C")
	var remaining: Dictionary = game.sim.state.sites.C.remaining.duplicate()
	visit_station("C","P")
	game._on_action("load_item", {"site":"C","resource":"P","amount":8})
	check(game.busy.is_empty() and game.sim.state.sites.C.remaining == remaining, "full cargo failure preserves resources")
	unload()
	check(game.sim.get_objective().contains("精密工坊") and not game.sim.get_objective().contains("维修站"), "returned machine prioritizes workshop even when G2 is absent")

func _test_winch() -> void:
	check(game.sim.state.upgrades.G1, "winch fixture uses G1 obtained through real collection and crafting")
	teleport_to(game.interact_points.winch, false)
	game._interact()
	check(game.busy.is_empty(), "winch refuses truck farther than 18 meters")
	teleport_to(game.interact_points.winch)
	var original: Vector3 = game.winch_gate.position
	var inventory: Dictionary = game.sim.state.materials.duplicate()
	game._interact()
	check(not game.busy.is_empty() and game.busy.kind == "winch" and game.busy.total == 7.0, "actual winch interaction starts seven-second pull")
	game._update_work(3.5)
	near(game.winch_gate.position.distance_to(original), 2.5, "winch moves gate halfway at intermediate time")
	check(game.winch_rope.visible and not game.sim.state.get("winch_cleared", false), "winch shows physical rope before completion")
	press(KEY_ESCAPE)
	check(game.busy.is_empty() and not game.winch_rope.visible, "Escape cancels winch and hides rope")
	near(game.winch_gate.position.distance_to(original), 0, "cancelled winch restores blocked gate")
	check(game.sim.state.materials == inventory, "cancelled winch consumes no inventory")
	game._update_interaction()
	game._interact()
	game._update_work(2.0)
	game.player.position += Vector3(11, 0, 0)
	game._update_work(0.1)
	check(game.busy.is_empty() and not game.sim.state.get("winch_cleared", false), "leaving winch work area cancels pull")
	near(game.winch_gate.position.distance_to(original), 0, "movement cancellation restores gate")
	teleport_to(game.interact_points.winch)
	game._interact()
	game._update_work(7.0)
	check(game.busy.is_empty() and game.sim.state.winch_cleared, "completed winch persists cleared route")
	near(game.winch_gate.position.distance_to(original), 5.0, "completed winch moves physical gate five meters")
	check(not game.winch_rope.visible, "completed winch hides finished rope")
	game._on_action("save", null)
	game.sim.state.winch_cleared = false
	game._restore_winch()
	game._on_action("load", null)
	check(game.sim.state.winch_cleared, "scene load restores winch completion")
	near(game.winch_gate.position.distance_to(original), 5.0, "scene load restores cleared gate geometry")
	game._update_interaction()
	game._interact()
	check(game.busy.is_empty(), "already-cleared gate does not restart work")

func _test_building_and_facility() -> void:
	base()
	var materials: Dictionary = game.sim.state.materials.duplicate()
	game._on_action("build", null)
	check(game.build_mode and game.sim.state.buildings.is_empty(), "build mode starts preview without placing")
	check(game.sim.state.materials == materials, "opening build tool costs nothing")
	var elapsed: float = game.sim.state.elapsed
	game._physics_process(120)
	near(game.sim.state.elapsed, elapsed, "building planning freezes survival")
	game.build_cell = Vector2i(12, 1)
	game.build_valid = true
	game._place_building()
	check(game.sim.state.buildings.size() == 1 and game.structure_root.get_child_count() == 1, "placement creates model and record")
	game._place_building()
	check(game.sim.state.buildings.size() == 1, "duplicate placement rejected")
	game.build_kind = "remove"
	game._place_building()
	check(game.sim.state.buildings.is_empty() and game.sim.state.materials == materials, "demolition returns exact investment")
	game._on_action("build_end", null)
	check(not game.build_mode, "finish build exits planning")
	game._on_action("craft", "workshop")
	check(game.pending_facility and game.build_mode, "workshop action asks for placement")
	check(not game.sim.state.upgrades.workshop, "workshop preview keeps unique machine")
	press(KEY_ESCAPE)
	check(not game.pending_facility and not game.sim.state.upgrades.workshop, "cancelled workshop remains uninstalled")
	check(game.sim.state.materials == materials and game.sim.state.stored_unique.has("machine"), "cancelled workshop keeps all materials")
	game._on_action("craft", "workshop")
	game.build_cell = Vector2i(14, 1)
	game.build_valid = true
	game._place_building()
	check(game.sim.state.upgrades.workshop and not game.build_mode, "placed workshop installs and exits planning")
	check(game.sim.state.workshop_position == [28, 0, 2], "workshop follows selected grid")
	check(game.sim.get_objective().contains("G3") and not game.sim.get_objective().contains("维修站"), "workshop owner is directed to G3 when G2 was skipped")
	game._on_action("craft", "G3")
	check(game.sim.state.upgrades.G3 and game.sim.state.complete, "G3 finishes via real base action without mandatory G2")

func _test_recovery_and_cache() -> void:
	teleport_to(game.interact_points.recovery, false)
	game._interact()
	check(not game.busy.is_empty() and game.busy.kind == "recovery", "recovery marker starts collection")
	var fuel_before: float = game.sim.state.fuel
	game._physics_process(1.0)
	near(game.sim.state.fuel, fuel_before, "walking recovery away from vehicle consumes no vehicle fuel")
	game._update_work(17.1)
	check(game.sim.state.recovery_pending, "recovery collection awaits return")
	var material_before: int = game.sim.state.materials.S
	game.last_at_base = false
	base()
	game._physics_process(0.1)
	check(not game.sim.state.recovery_pending and game.sim.state.recovery_count == 1, "base reentry settles walking recovery")
	check(game.sim.state.materials.S == material_before + 4, "recovery gives exact reward")
	game._physics_process(0.1)
	check(game.sim.state.materials.S == material_before + 4, "remaining in base cannot duplicate recovery")
	load_item("B", "unique")
	load_item("B", "F", 20)
	var carried_weight: float = game.sim.cargo_weight()
	game._on_action("retreat", null)
	check(game.sim.state.has("recovery_cache") and game.interact_points.has("cache"), "retreat creates reachable cache marker")
	near(game.sim.cargo_weight(), 3, "retreat does not teleport cargo into base")
	check(game.sim.state.recovery_cache.unique.has("electric_hoist"), "retreat preserves unique device")
	game._on_action("save", null)
	check(FileAccess.file_exists(test_save), "scene writes save containing cached unique")
	check(game.sim._read_save(test_save) != null, "cached unique passes schema and ownership validation")
	game._on_action("load", null)
	check(game.sim.state.has("recovery_cache") and game.interact_points.has("cache"), "cache survives scene load")
	if game.interact_points.has("cache"):
		teleport_to(game.interact_points.cache)
		game._interact()
		check(not game.sim.state.has("recovery_cache"), "cache interaction retrieves fitting load")
		near(game.sim.cargo_weight(), carried_weight, "cache retrieval conserves total cargo")
		check(game.sim.state.cargo_unique.has("electric_hoist"), "unique device recovered once")
		game._recover_cache()
		near(game.sim.cargo_weight(), carried_weight, "repeat cache call cannot duplicate")
	unload()

func _test_save_load() -> void:
	base()
	game._on_action("toggle_sensitivity", null)
	var saved_sensitivity: float = game.mouse_sensitivity
	game._on_action("save", null)
	var saved_materials: Dictionary = game.sim.state.materials.duplicate()
	var saved_unique: Array = game.sim.state.stored_unique.duplicate()
	game.sim.state.materials.S += 91
	game.mouse_sensitivity = 1.25
	game.build_mode = true
	game.pending_facility = true
	game.busy = {"kind":"recovery","remaining":10,"total":18,"origin":Vector3.ZERO}
	game._on_action("load", null)
	check(game.sim.state.materials == saved_materials, "load restores actual saved inventory")
	check(game.sim.state.stored_unique == saved_unique, "load preserves unique ownership")
	near(game.mouse_sensitivity, saved_sensitivity, "scene settings restore saved numeric sensitivity")
	check(game.sim.state.session.settings.vsync is bool and game.sim.state.session.settings.antialiasing is bool, "scene saves rendering preferences as strict booleans")
	check(not game.build_mode and not game.pending_facility and game.busy.is_empty(), "load clears transient build/loading modes")
	check(game.sim.state.sites.A.unique_taken and game.sim.state.sites.B.unique_taken, "load retains exhausted unique rewards")
	var original := FileAccess.get_file_as_string(test_save)
	var invalid: Dictionary = JSON.parse_string(original)
	invalid.state.session.player = [0]
	var file := FileAccess.open(test_save, FileAccess.WRITE)
	file.store_string(JSON.stringify(invalid))
	file.close()
	if FileAccess.file_exists(test_save + ".bak"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(test_save + ".bak"))
	game._on_action("load", null)
	check(game.sim.state.materials == saved_materials, "malformed position rejected without crash or progress loss")
	invalid = JSON.parse_string(original)
	invalid.state.session.settings.sensitivity = {"bad":1}
	file = FileAccess.open(test_save, FileAccess.WRITE)
	file.store_string(JSON.stringify(invalid))
	file.close()
	game._on_action("load", null)
	near(game.mouse_sensitivity, saved_sensitivity, "scene rejects nonnumeric sensitivity without executing unsafe float conversion")
	file = FileAccess.open(test_save, FileAccess.WRITE)
	file.store_string(original)
	file.close()

func _test_base_heating() -> void:
	base()
	game.sim.state.heater_minutes = 0.0
	game.sim.state.stats.warmth = 0.0
	game.sim.state.stats.health = 70.0
	game._physics_process(1.0)
	near(game.sim.state.stats.health, 70, "real base physics protects zero-warmth player after heater depletion")
	var panels: int = game.sim.state.materials.P
	game._on_action("heater", null)
	near(game.sim.state.heater_minutes, 30, "real heater button refills configured thirty minutes")
	check(game.sim.state.materials.P == panels - 1, "real heater button consumes exactly P1")
	game._on_action("close", null)
	game._physics_process(1.0)
	near(game.sim.state.stats.warmth, 25.0 / 60.0, "real physics resumes warming with replenished heater")
	game.sim.state.heater_minutes = 120.0
	panels = game.sim.state.materials.P
	game._on_action("heater", null)
	check(game.sim.state.materials.P == panels, "full-heater scene action cannot waste construction packs")

func _test_new_game() -> void:
	game.sim.state.winch_cleared = true
	game._restore_winch()
	near(game.winch_gate.position.distance_to(game.winch_home), 5, "new-game reset fixture starts from a genuinely cleared gate")
	game.build_mode = true
	game.pending_facility = true
	game.busy = {"kind":"recovery","remaining":10,"total":18,"origin":Vector3.ZERO}
	game.interact_points["cache"] = Vector3.ZERO
	game.world.locations["cache"] = Vector3.ZERO
	game._on_action("new", null)
	check(not game.build_mode and not game.pending_facility and game.busy.is_empty(), "new game clears build/loading transients")
	check(not game.interact_points.has("cache") and not game.world.locations.has("cache"), "new game clears old cache markers")
	check(not game.sim.vehicle_owned() and game.sim.state.caravan.cars.is_empty(), "new game restores walking opening without owned vehicles")
	check(not game.sim.state.upgrades.G1 and not game.sim.state.upgrades.G3, "new game resets upgrades")
	check(not game.sim.state.get("winch_cleared", false), "new game resets winch completion")
	near(game.winch_gate.position.distance_to(game.winch_home), 0, "new game restores gate to blocked position")

func _test_merged_cache_capacity() -> void:
	game._on_action("new", null)
	LegacyFixture.prepare_scene(game)
	for pair in [["S",14],["M",3],["E",2],["P",12],["F",20],["unique",1]]:
		load_item("A", pair[0], pair[1])
	game._on_action("retreat", null)
	for pair in [["S",14],["M",4],["E",2],["P",10],["F",20],["unique",1]]:
		load_item("B", pair[0], pair[1])
	check(game.sim.refuel(0.5).ok, "away refuelling creates valid fractional barrel remainder")
	game._on_action("retreat", null)
	check(game.sim.state.recovery_cache.unique.size() == 2, "second loaded retreat merges unique devices into safe cache")
	check(game.sim.state.recovery_cache.cargo.S == 28, "second loaded retreat merges ordinary materials")
	near(game.sim.state.recovery_cache.cargo.F, 39.5, "merged cache preserves fractional fuel")
	game._on_action("retreat", null)
	check(game.sim.state.recovery_cache.unique.size() == 2, "empty repeat retreat does not duplicate or destroy cache")
	teleport_to(game.interact_points.cache)
	game._interact()
	check(game.sim.cargo_weight() <= game.sim.cargo_capacity(), "first partial cache recovery respects total capacity")
	check(game.sim.state.has("recovery_cache"), "oversized cache retains untransported portion")
	near(game.sim.cargo_weight(), 120.0, "first partial cache recovery fills exact vehicle capacity")
	unload()
	if game.interact_points.has("cache"):
		teleport_to(game.interact_points.cache)
		game._interact()
	check(not game.sim.state.has("recovery_cache"), "second cache recovery also retrieves fractional fuel remainder")
	unload()
	check(game.sim.state.materials == {"S":34,"M":8,"E":5,"P":26}, "merged partial recovery conserves every normal resource")
	near(game.sim.state.base_fuel, 79.5, "merged partial recovery conserves fractional fuel exactly")
	check(game.sim.state.stored_unique.size() == 2, "merged partial recovery returns both unique devices exactly once")

func make_exit_blocker(offset: Vector3) -> StaticBody3D:
	var blocker := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.4, 2.4, 1.4)
	shape.shape = box
	blocker.add_child(shape)
	game.add_child(blocker)
	var p: Vector3 = game.truck.position + offset
	p.y = game.world.ground_height(p.x, p.z) + 1.4
	blocker.position = p
	return blocker

func _test_safe_exit_positions() -> void:
	LegacyFixture.prepare_scene(game)
	# Isolated obstacle fixtures are registered with the real physics server.
	var fixture := Vector3(2100, 0, 2100)
	fixture.y = game.world.ground_height(fixture.x, fixture.z)
	teleport_to(fixture)
	game.truck.rotation = Vector3.ZERO
	game.player.position = game.truck.position + Vector3(-2.5, 0, 0)
	game._update_interaction()
	game._interact()
	check(game.driving, "safe-exit fixture boards actual vehicle")
	var blockers: Array[StaticBody3D] = []
	blockers.append(make_exit_blocker(Vector3(2.7, 0, 0)))
	await physics_frame
	await physics_frame
	check(game._exit_vehicle(), "blocked right exit chooses an alternative position")
	check(not game.driving and game.player.position.x < game.truck.position.x, "right-side obstruction produces left-side exit")
	game._update_interaction()
	game._interact()
	for offset in [Vector3(-2.7,0,0),Vector3(0,0,3.4),Vector3(0,0,-3.4),Vector3(2.7,0,3.4),Vector3(-2.7,0,3.4)]:
		blockers.append(make_exit_blocker(offset))
	await physics_frame
	await physics_frame
	var prior_position: Vector3 = game.player.position
	check(not game._exit_vehicle(), "all six blocked exits reject unsafe disembark")
	check(game.driving and game.player.collision_layer == 0, "blocked exits preserve driving and player collision mode")
	check(game.player.position == prior_position, "blocked exit never teleports player into obstacle")
	for blocker in blockers:
		blocker.free()
	await physics_frame
	await physics_frame
	check(game._exit_vehicle(), "removing obstacles permits normal exit again")
	base()

func modal_button(prefix: String) -> Button:
	for candidate in game.hud.modal_rows.find_children("*", "Button", true, false):
		if candidate.text.begins_with(prefix):
			return candidate
	return null

func _test_modal_and_quit_guards() -> void:
	base()
	game._on_action("build", null)
	press(KEY_M)
	check(game.build_mode and game.hud.modal.visible and game.hud.modal_kind == "map", "map can open over active construction planning")
	press(KEY_ESCAPE)
	check(game.build_mode and not game.hud.modal.visible, "first Escape closes map and keeps building mode")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "closing map keeps build cursor visible")
	press(KEY_ESCAPE)
	check(not game.build_mode and not game.hud.modal.visible, "second Escape leaves construction planning")
	check(game._save(false), "guard fixture creates a real existing save")
	game.started = false
	game._show_title()
	# Since 0.1.14 the real title controls live in TitleView, not modal_rows.
	var start_button := game.hud.title_view.buttons.get("new") as Button
	check(start_button != null and start_button.is_visible_in_tree() and not start_button.disabled and start_button.text=="重新开始…", "existing-save title contains clearly named enabled restart button")
	if start_button != null:
		start_button.pressed.emit()
	check(game.hud.modal_kind == "confirm" and not game.started, "existing-save new button requires confirmation")
	var cancel_button := modal_button("取消")
	check(cancel_button != null, "new-game confirmation contains cancel button")
	if cancel_button != null:
		cancel_button.pressed.emit()
	check(game.hud.modal_kind == "title" and not game.started, "cancelling new-game confirmation restores title")
	game._on_action("new_confirm", null)
	press(KEY_ESCAPE)
	check(game.hud.modal_kind == "title" and not game.started, "Escape also returns from title confirmation safely")
	game._on_action("load", null)
	var real_path: String = game.save_path
	# A path whose parent is a regular file is reliably unwritable on every host.
	var blocker_path := ProjectSettings.globalize_path("user://tests/quit_save_blocker")
	var blocker_file := FileAccess.open(blocker_path, FileAccess.WRITE)
	blocker_file.store_string("integration fixture")
	blocker_file.close()
	game.save_path = blocker_path.path_join("slot.json")
	check(not game._save(false), "unwritable save path reports failure")
	game._on_action("quit", null)
	check(game.hud.modal.visible and game.hud.modal_kind == "save_error", "quit after failed save shows recovery choices")
	check(is_instance_valid(game) and game.is_inside_tree() and game.started, "failed save leaves active scene intact")
	game.save_path = real_path
	DirAccess.remove_absolute(blocker_path)
	game._on_action("close", null)

func remote_key(logical: int, pressed: bool, physical: int = KEY_PAUSE, echo: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = logical
	event.physical_keycode = physical
	event.pressed = pressed
	event.echo = echo
	# Let the viewport run each stage once; priority Escape can mark it handled.
	root.push_input(event, true)
	return event

func _test_remote_input_fallback() -> void:
	base()
	game.fallback_keys.clear()
	var event := remote_key(KEY_B, true)
	check(event.keycode == 66 and event.physical_keycode == KEY_PAUSE, "fixture reproduces observed remote B/Pause event exactly")
	check(game.build_mode, "logical B with physical Pause opens construction")
	remote_key(KEY_B, false)
	check(not game.fallback_keys.has(KEY_B), "remote B release clears held fallback")
	remote_key(KEY_ESCAPE, true)
	remote_key(KEY_ESCAPE, false)
	check(not game.build_mode and not game.hud.modal.visible, "logical Escape with physical Pause exits construction")
	var debug_before: bool = game.hud.debug_text.visible
	remote_key(KEY_F3, true)
	check(game.hud.debug_text.visible != debug_before, "logical F3 with physical Pause toggles performance display")
	remote_key(KEY_F3, true, KEY_PAUSE, true)
	check(game.hud.debug_text.visible != debug_before, "repeated F3 echo does not toggle display again")
	remote_key(KEY_F3, false)
	remote_key(KEY_F3, true)
	remote_key(KEY_F3, false)
	check(game.hud.debug_text.visible == debug_before, "next distinct F3 press restores prior display")
	remote_key(KEY_W, true)
	check(game.fallback_keys.get(KEY_W, false) and game._key_down(KEY_W), "logical W with physical Pause is tracked as held movement")
	game._physics_process(0.1)
	check(Vector2(game.player.velocity.x, game.player.velocity.z).length() > 0, "remote W fallback reaches real walking movement")
	remote_key(KEY_W, false)
	check(not game.fallback_keys.has(KEY_W) and not game._key_down(KEY_W), "remote W release stops held movement state")
	remote_key(KEY_W, true, 0)
	check(game._key_down(KEY_W), "missing physical scan code also enables W fallback")
	remote_key(KEY_W, false, 0)
	check(not game._key_down(KEY_W), "zero-scan-code W release clears fallback")
	remote_key(KEY_W, true)
	remote_key(KEY_D, true)
	game._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(game.fallback_keys.is_empty() and not game._key_down(KEY_W) and not game._key_down(KEY_D), "focus loss clears all fallback keys to prevent stuck walking")
	game._notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	check(game.hud.modal.visible, "regaining focus does not auto-resume the paused journey")
	game._on_action("close", null)
	remote_key(KEY_W, true, KEY_W)
	check(not game.fallback_keys.has(KEY_W), "ordinary physical WASD does not enter fallback tracking")
	remote_key(KEY_W, false, KEY_W)
	remote_key(KEY_PAUSE, true, KEY_PAUSE)
	check(not game.fallback_keys.has(KEY_PAUSE), "genuine Pause key is not misclassified as movement fallback")
	remote_key(KEY_PAUSE, false, KEY_PAUSE)
	var physical_only := InputEventKey.new()
	physical_only.physical_keycode = KEY_B
	physical_only.pressed = true
	root.push_input(physical_only, true)
	check(game.build_mode, "physical-only shortcut remains supported when logical code is absent")
	press(KEY_ESCAPE)
	game.fallback_keys.clear()
