extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Actual production player capsule and interaction callbacks; no OS input.
## Run headless with -- --remote-preview --preview-seconds=25.
var game
var house: Node3D
var checks := 0
var failures: Array[String] = []
var routes: Array[Dictionary] = []
var formal_hash := ""
var output_path := ""

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		printerr("CABIN_PLAYABLE_FAIL: ", label)

func digest(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func _run() -> void:
	if DisplayServer.get_name() != "headless" or not OS.get_cmdline_user_args().has("--remote-preview"):
		printerr("CABIN_PLAYABLE_REQUIRES_HEADLESS_REMOTE_PREVIEW")
		quit(2)
		return
	output_path = ProjectSettings.globalize_path("res://../evidence/cabin-playable-review.json")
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
	var deadline := Time.get_ticks_msec() + 10000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world, "production main scene loaded")
	check(game.remote_preview and game.save_path.is_empty(), "preview does not read or write player saves")
	if not game.ready_world or not game.save_path.is_empty():
		_finish(false)
		return
	game.verification = true
	game.set_process(false)
	game.set_physics_process(false)
	LegacyFixture.start_game(game)
	house = game.world.get_node("HearthHouse")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "cursor remains free")
	var player_shapes: Array[Node] = game.player.find_children("*", "CollisionShape3D", false, false)
	check(player_shapes.size() == 1 and player_shapes[0].shape is CapsuleShape3D, "production player uses capsule collision")
	await place_player(Vector3(0, 0.22, 5.3))
	await move_player("porch to interior", Vector3(0, 0, -2.5), 120)
	var inside: Vector3 = house.to_local(game.player.global_position)
	check(inside.z < 1.0 and inside.z > -1.0, "capsule crosses the front doorway into the room")
	check(game.player.is_on_floor(), "interior floor supports player")
	check(game._sheltered_at(game.player.position + Vector3(0, 1.2, 0)), "room shelters actual player position")
	check(game._at_base(), "room is in safe base")
	# The house interaction is at the porch. Walk back into its actual radius.
	await move_player("interior back to porch", Vector3(0, 0, 2.5), 120)
	var outside: Vector3 = house.to_local(game.player.global_position)
	check(outside.z > 4.5 and outside.z < 6.2, "capsule exits without a doorway snag")
	game._update_camera(0.0)
	game._update_interaction()
	check(game.nearest == "rest", "porch walking reaches the real house interaction")
	check(not game.hud.prompt.text.is_empty(), "house action has a visible prompt")
	# Headless logical focus fixture; dispatch real InputEventKey objects through
	# production main input without OS events or changing the mouse capture mode.
	game.window_focused = true
	var task_before: bool = game.hud.task_open
	tap_main_key(KEY_J)
	check(game.hud.task_open != task_before, "J toggles full task detail through main input")
	check(game.hud.objective.visible and game.hud.task_detail.visible == game.hud.task_open, "J preserves summary while showing full task detail")
	tap_main_key(KEY_J)
	check(game.hud.task_open == task_before, "second J restores task state")
	var resources_before: Dictionary = game.sim.state.duplicate(true)
	game._interact()
	check(game.hud.modal.visible and game.hud.modal_kind == "base", "production house interaction opens base services")
	check(game.sim.state == resources_before, "opening base services consumes no resources")
	tap_main_key(KEY_J)
	check(game.hud.task_open == task_before, "base-service modal blocks J task toggle")
	check(game.hud.modal.visible and game.hud.modal_kind == "base", "J preserves open base-service modal")
	game._close_panel()
	check(not game.hud.modal.visible, "base services close normally")
	await furniture_contact("bed", Vector3(-3.4, 0.22, 0.0), Vector3(0, 0, -2.5), 80,
		Vector3(-3.4, 0.35, 0), Vector3(-3.4, 0.35, -2.4), -1.37, 2)
	await bed_mattress_landing()
	await furniture_contact("desk", Vector3(2.4, 0.22, -0.3), Vector3(0, 0, -2.5), 80,
		Vector3(2.4, 0.94, -0.3), Vector3(2.4, 0.94, -2.5), -1.62, 2)
	await furniture_contact("rear cabinet", Vector3(-0.25, 0.22, -0.6), Vector3(0, 0, -2.5), 95,
		Vector3(-0.25, 1.12, -0.6), Vector3(-0.25, 1.12, -3.40), -2.71, 2)
	await furniture_contact("stove", Vector3(-3.5, 0.22, -0.5), Vector3(0, 0, 2.5), 85,
		Vector3(-3.5, 0.72, -0.5), Vector3(-3.5, 0.72, 2.0), 1.295, 2)
	check(game.save_path.is_empty(), "test never acquires a player save path")
	check(digest("res://../saves/slot1.json") == formal_hash, "formal save bytes remain unchanged")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "no mouse capture throughout test")
	_finish(true)

func place_player(local_position: Vector3) -> void:
	game.player.global_position = house.to_global(local_position)
	game.player.velocity = Vector3.ZERO
	game.player.reset_physics_interpolation()
	for tick in 12:
		await physics_frame
		game.player.velocity = Vector3(0, game.player.velocity.y - 18.0 / 60.0, 0)
		game.player.move_and_slide()

func tap_main_key(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		game._unhandled_input(event)

func move_player(label: String, horizontal: Vector3, ticks: int, expected_body: Object = null) -> Dictionary:
	var start: Vector3 = game.player.global_position
	var contacts := 0
	var supported := 0
	var last_contact := Vector3.ZERO
	for tick in ticks:
		await physics_frame
		game.player.velocity = horizontal + Vector3(0, game.player.velocity.y - 18.0 / 60.0, 0)
		game.player.move_and_slide()
		if game.player.is_on_floor():
			supported += 1
		for index in game.player.get_slide_collision_count():
			var contact: KinematicCollision3D = game.player.get_slide_collision(index)
			if expected_body != null and contact.get_collider() == expected_body:
				contacts += 1
				last_contact = house.to_local(contact.get_position())
	var result := {"label": label, "physics_ticks": ticks, "start": str(house.to_local(start)),
		"end": str(house.to_local(game.player.global_position)), "supported_ticks": supported,
		"target_contact_count": contacts, "last_contact_local": str(last_contact),
		"method": "production player CharacterBody3D.move_and_slide, gravity and physical collision; synthetic velocity, no keyboard/mouse"}
	routes.append(result)
	return result

func furniture_contact(label: String, start: Vector3, velocity: Vector3, ticks: int,
		ray_start: Vector3, ray_end: Vector3, expected_stop: float, axis: int) -> void:
	await place_player(start)
	var query := PhysicsRayQueryParameters3D.create(house.to_global(ray_start), house.to_global(ray_end))
	query.exclude = [game.player.get_rid(), game.truck.get_rid()]
	var hit: Dictionary = game.player.get_world_3d().direct_space_state.intersect_ray(query)
	check(not hit.is_empty(), label + " has a collider at its visible body")
	if hit.is_empty():
		return
	check(house.is_ancestor_of(hit.collider), label + " ray hits the actual house fixture")
	var result: Dictionary = await move_player(label + " continuous approach", velocity, ticks, hit.collider)
	var end: Vector3 = house.to_local(game.player.global_position)
	check(int(result.target_contact_count) > 5, label + " repeatedly blocks actual capsule motion")
	check(absf(end[axis] - expected_stop) < 0.13, label + " stop matches visible body edge and capsule radius")
	check(game.player.is_on_floor(), label + " contact keeps player supported")
	check(Vector2(end.x - start.x, end.z - start.z).length() > 0.5, label + " route actually moves before contact")

func bed_mattress_landing() -> void:
	var bed := house.get_node_or_null("BedCollision") as StaticBody3D
	check(bed != null, "bed has a named physical proxy")
	if bed == null:
		return
	var shapes: Array[Node] = bed.find_children("*", "CollisionShape3D", false, false)
	check(shapes.size() == 1 and shapes[0].shape is BoxShape3D, "bed has one box collision shape")
	if shapes.size() != 1 or not shapes[0].shape is BoxShape3D:
		return
	var box: BoxShape3D = shapes[0].shape
	check(bed.position.is_equal_approx(Vector3(-3.4, 0.41, -2.4)), "bed collision center reaches mattress height")
	check(box.size.is_equal_approx(Vector3(2.4, 0.82, 1.4)), "bed collision covers full mattress dimensions")
	# Place the real player above the mattress, then let gravity resolve support.
	# This catches a proxy that blocks side movement but leaves feet inside bedding.
	await place_player(Vector3(-3.4, 1.65, -2.4))
	var landing: Dictionary = await move_player("drop onto mattress", Vector3.ZERO, 45, bed)
	var feet: Vector3 = house.to_local(game.player.global_position)
	check(game.player.is_on_floor(), "player lands supported on mattress")
	check(absf(feet.y - 0.82) < 0.015, "standing feet align with visual mattress top at 0.82m")
	check(int(landing.target_contact_count) > 20, "mattress repeatedly supports player after falling")
	check(absf(feet.x + 3.4) < 0.01 and absf(feet.z + 2.4) < 0.01, "mattress landing has no sideways ejection")

func _finish(completed: bool) -> void:
	var report := {"completed": completed, "checks": checks, "passed": checks - failures.size(),
		"failures": failures, "routes": routes, "headless": true,
		"formal_save_unchanged": digest("res://../saves/slot1.json") == formal_hash,
		"scope": "Actual production capsule against house floor, doorway and four fixtures, plus actual base-service callback. Manually applied velocity, no native rendering, physical input, RDP or long-session claim."}
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report, "\t"))
		file.close()
	else:
		printerr("CABIN_PLAYABLE_REPORT_WRITE_FAILED")
		quit(3)
		return
	if is_instance_valid(game):
		game.started = false
	print("CABIN_PLAYABLE_RESULT ", JSON.stringify(report))
	quit(0 if completed and failures.is_empty() else 1)
