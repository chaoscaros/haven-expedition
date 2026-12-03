extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Fixed-step headless route acceptance, not a performance benchmark.
## Uses production walk/physics/work/reward callbacks and synthetic physical keys.
var game
var checks := 0
var failures: Array[String] = []
var legs: Array[Dictionary] = []
var lane_samples: Array[Dictionary] = []
var formal_hash := ""
var output_path := ""
var travelled := 0.0

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		printerr("ROUTE_ART_PLAYABLE_FAIL: ", label)

func digest(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _run() -> void:
	if DisplayServer.get_name() != "headless" or not OS.get_cmdline_user_args().has("--remote-preview"):
		printerr("ROUTE_ART_REQUIRES_HEADLESS_REMOTE_PREVIEW")
		quit(2)
		return
	output_path = ProjectSettings.globalize_path("res://../evidence/route-art-playable-review.json")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-file="):
			output_path = arg.trim_prefix("--output-file=")
	if not output_path.is_absolute_path():
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(output_path.get_base_dir())
	formal_hash = digest("res://../saves/slot1.json")
	root.gui_disable_input = true
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)
	var deadline := Time.get_ticks_msec() + 15000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world, "production world loaded")
	check(game.remote_preview and game.save_path.is_empty(), "preview isolates formal save")
	if not game.ready_world or not game.save_path.is_empty():
		finish(false)
		return
	game.verification = true
	game.set_process(false)
	game.set_physics_process(false)
	game.window_focused = true
	LegacyFixture.start_game(game)
	Engine.max_fps = 0
	key(KEY_W, true)
	check(Input.is_physical_key_pressed(KEY_W), "synthetic physical W reaches production polling")
	key(KEY_W, false)
	# One explicit start fixture at the porch; no teleport during the route.
	var house: Node3D = game.world.get_node("HearthHouse")
	game.player.global_position = house.to_global(Vector3(0, 0.25, 5.5))
	game.player.velocity = Vector3.ZERO
	game.player.reset_physics_interpolation()
	for tick in 20:
		await physics_frame
		game._physics_process(1.0 / 60.0)
	check(game.player.is_on_floor(), "porch starting position is supported")
	check(game._at_base(), "porch starts inside base")
	var road: Array = game.world._roads[4]
	check(road.size() == 3 and Vector3(road[-1]).distance_to(game.world.locations.recovery) < 0.1, "existing near-base road reaches recovery")
	check_lane(road)
	var destination: Vector3 = game.world.locations.recovery + Vector3(0, 0, 5)
	var outbound: Array[Vector3] = [Vector3(-12,0,8), Vector3(road[0]), Vector3(road[1]), destination]
	if not await walk_leg("porch to near-base recovery", outbound):
		finish(false)
		return
	game._update_interaction()
	check(game.nearest == "recovery", "route reaches the original recovery interaction")
	check(not game._at_base(), "collection position is outside base settlement radius")
	check(not game.hud.prompt.text.is_empty(), "recovery prompt is present")
	var before: Dictionary = {"materials":game.sim.state.materials.duplicate(true), "fuel":game.sim.state.base_fuel,
		"food":game.sim.state.food_bundles, "count":game.sim.state.recovery_count}
	game._interact()
	check(game.busy.get("kind", "") == "recovery", "original interaction starts actual recovery job")
	check(is_equal_approx(float(game.busy.get("remaining", 0)), 18.0), "recovery retains eighteen-second work duration")
	for tick in 1090:
		await physics_frame
		game._physics_process(1.0 / 60.0)
	check(game.busy.is_empty() and bool(game.sim.state.get("recovery_pending", false)), "production work completion waits for return")
	check(game.sim.state.materials == before.materials and game.sim.state.base_fuel == before.fuel, "collection does not deposit materials before return")
	game._update_interaction()
	game._interact()
	check(game.busy.is_empty(), "pending collection cannot start duplicate work")
	var returning: Array[Vector3] = [Vector3(road[1]), Vector3(road[0]), Vector3(-12,0,8), house.global_position + Vector3(0,0,5.5)]
	if not await walk_leg("recovery back to porch", returning):
		finish(false)
		return
	var reward: Dictionary = game.sim.balance.recovery_route.reward
	for resource in game.sim.MATERIALS:
		check(int(game.sim.state.materials[resource]) == int(before.materials[resource]) + int(reward[resource]), "return deposits exact " + str(resource))
	check(is_equal_approx(float(game.sim.state.base_fuel), float(before.fuel) + float(reward.F)), "return deposits exact fuel")
	check(game.sim.state.food_bundles == before.food + 1, "return deposits one supply bundle")
	check(game.sim.state.recovery_count == before.count + 1 and not game.sim.state.recovery_pending, "return settles one trip exactly once")
	for tick in 30:
		await physics_frame
		game._physics_process(1.0 / 60.0)
	check(game.sim.state.recovery_count == before.count + 1, "remaining in base cannot repeat settlement")
	game._update_interaction()
	check(game.nearest == "rest", "return reaches house services")
	var before_menu: Dictionary = game.sim.state.duplicate(true)
	game._interact()
	check(game.hud.modal.visible and game.hud.modal_kind == "base", "base services open after actual return")
	check(game.sim.state == before_menu, "opening production base menu leaves entire simulation state unchanged")
	await check_base_cards()
	# Regression for deferred focus callbacks whose view is detached in one frame.
	var rapid_before: Dictionary = game.sim.state.duplicate(true)
	game._show_base("service")
	game._show_base("service")
	game._close_panel()
	for frame in 3:
		await process_frame
	check(not game.hud.modal.visible, "same-frame double refresh then close leaves no modal")
	check(game.sim.state == rapid_before, "rapid service refresh and close preserve entire state")
	check(travelled > 120.0, "outbound and return include substantial continuous physical movement")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "mouse remains free")
	check(game.save_path.is_empty() and digest("res://../saves/slot1.json") == formal_hash, "formal save remains unchanged")
	finish(true)

func walk_leg(label: String, points: Array[Vector3]) -> bool:
	var start: Vector3 = game.player.position
	var ticks := 0
	var supported := 0
	var maximum_step := 0.0
	var wall_contacts := 0
	var last: Vector3 = start
	for target in points:
		var reached := false
		for frame in 1400:
			var offset := target - Vector3(game.player.position)
			offset.y = 0
			if offset.length() < 0.45:
				reached = true
				break
			game.yaw = atan2(-offset.x, -offset.z)
			key(KEY_W, true)
			await physics_frame
			game._physics_process(1.0 / 60.0)
			ticks += 1
			var step: float = game.player.position.distance_to(last)
			travelled += step
			maximum_step = maxf(maximum_step, step)
			last = game.player.position
			if game.player.is_on_floor():
				supported += 1
			for index in game.player.get_slide_collision_count():
				var collision: KinematicCollision3D = game.player.get_slide_collision(index)
				if collision.get_normal().y < 0.5:
					wall_contacts += 1
		key(KEY_W, false)
		check(reached, label + " reaches " + str(target))
		if not reached:
			legs.append({"label":label,"failed_target":str(target),"end":str(game.player.position),"ticks":ticks})
			return false
	legs.append({"label":label,"start":str(start),"end":str(game.player.position),"ticks":ticks,
		"supported_ticks":supported,"max_step_m":maximum_step,"wall_contacts":wall_contacts})
	check(maximum_step < 0.4, label + " has no large position correction")
	check(supported > int(ticks * 0.90), label + " remains supported along route")
	return true

func service_card(command: String) -> Button:
	if not is_instance_valid(game.hud.base_view):
		return null
	for card: Button in game.hud.base_view.cards:
		if str(card.get_meta("command", "")) == command:
			return card
	return null

func disabled_reason(card: Button) -> String:
	if card == null:
		return ""
	var reason := card.find_child("DisabledReason", true, false) as Label
	return reason.text if reason != null else ""

func check_base_cards() -> void:
	# Let deferred focus restoration finish before replacing a whole view again.
	# User-visible menus normally span frames; this fixture follows that lifecycle.
	await process_frame
	await process_frame
	var unload := service_card("unload")
	var repair := service_card("vehicle_repair")
	var refuel := service_card("refuel")
	check(unload != null and repair != null and refuel != null, "production service view retains all three vehicle action cards")
	check(unload != null and unload.disabled and not disabled_reason(unload).is_empty(), "empty cargo disables unload with visible authoritative reason")
	check(repair != null and repair.disabled and not disabled_reason(repair).is_empty(), "healthy vehicle disables repair with visible authoritative reason")
	check(refuel != null and not refuel.disabled and disabled_reason(refuel).is_empty(), "existing fuel shortfall enables refuel without a disabled reason")
	var before: Dictionary = game.sim.state.duplicate(true)
	var truck_position: Vector3 = game.truck.position
	# This is a separate positioned UI fixture after the continuous walking trip.
	game.truck.position = Vector3(120, 1, 120)
	game.truck.reset_physics_interpolation()
	game._show_base("service")
	await process_frame
	await process_frame
	for command in ["unload", "vehicle_repair", "refuel"]:
		var card := service_card(command)
		check(card != null and card.disabled, "distant vehicle disables " + command + " in real service view")
		check(disabled_reason(card).contains("开回基地"), "distant " + command + " displays return-to-base reason")
	check(game.sim.state == before, "distant-vehicle service preview leaves entire state unchanged")
	game.truck.position = truck_position
	game.truck.reset_physics_interpolation()
	game._show_base("service")
	await process_frame
	await process_frame
	refuel = service_card("refuel")
	check(refuel != null and not refuel.disabled, "returning vehicle restores real refuel availability")
	check(game.sim.state == before, "restored service preview remains read-only")

func check_lane(road: Array) -> void:
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.95, 1.65, 4.0)
	var clear_samples := 0
	var samples := 0
	for segment in range(road.size() - 1):
		var a: Vector3 = road[segment]
		var b: Vector3 = road[segment + 1]
		var direction := (b - a).normalized()
		var basis := Basis(Vector3.UP, atan2(-direction.x, -direction.z))
		var steps := ceili(a.distance_to(b) / 2.0)
		for index in steps:
			var start := a.lerp(b, float(index) / steps)
			var end := a.lerp(b, float(index + 1) / steps)
			# Lift the proxy 0.15m above the drive surface to inspect obstacles,
			# independent of ground contact and suspension. Not driving acceptance.
			start.y = game.world.ground_height(start.x, start.z) + 0.975
			var query := PhysicsShapeQueryParameters3D.new()
			query.shape = shape
			query.transform = Transform3D(basis, start)
			query.motion = Vector3(end.x - start.x, 0, end.z - start.z)
			query.margin = 0.02
			query.exclude = [game.player.get_rid(), game.truck.get_rid()]
			var space: PhysicsDirectSpaceState3D = game.get_world_3d().direct_space_state
			var overlap: Array[Dictionary] = space.intersect_shape(query, 2)
			var fraction: PackedFloat32Array = space.cast_motion(query)
			var clear := overlap.is_empty() and fraction[0] > 0.999
			samples += 1
			if clear:
				clear_samples += 1
			else:
				lane_samples.append({"start":str(start),"safe_fraction":fraction[0],"overlap_count":overlap.size()})
	check(samples > 25, "vehicle-width lane sweep covers recovery spur")
	check(clear_samples == samples, "recovery spur remains clear of vehicle-sized physical obstacles")
	lane_samples.append({"samples":samples,"clear":clear_samples,"method":"Swept 1.95x1.65x4m box lifted 0.15m above road, excluding actors; obstacle clearance only, not vehicle dynamics."})

func finish(completed: bool) -> void:
	key(KEY_W, false)
	var report := {"completed":completed,"checks":checks,"passed":checks-failures.size(),"failures":failures,
		"legs":legs,"lane":lane_samples,"travelled_m":travelled,"formal_save_unchanged":digest("res://../saves/slot1.json")==formal_hash,
		"scope":"Headless fixed-step production walking, work and return settlement. Porch start is staged once; no route teleports. Lane shape sweep checks obstacles, not driving or rendering performance. No physical-input/RDP claim."}
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report, "\t"))
		file.close()
	else:
		quit(3)
		return
	if is_instance_valid(game):
		game.started = false
	print("ROUTE_ART_PLAYABLE_RESULT ", JSON.stringify(report))
	quit(0 if completed and failures.is_empty() else 1)
