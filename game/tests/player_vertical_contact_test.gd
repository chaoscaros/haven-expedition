extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Real production move_and_slide, jump and exit. Independent weighted boot soles.
const DT := 1.0 / 60.0
var game
var actor: Node3D
var skeleton: Skeleton3D
var probes: Dictionary
var checks := 0
var failures: Array[String] = []
var observations: Array = []
var output_path := "res://../evidence/player-vertical-contact.json"
var initial_save_hash := ""
var initial_runtime_hash := ""

func _initialize() -> void: run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); printerr(label)

func run() -> void:
	if DisplayServer.get_name() != "headless" or not OS.get_cmdline_user_args().has("--remote-preview"): quit(2); return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="): output_path = arg.trim_prefix("--output=")
	initial_save_hash = FileAccess.get_sha256("res://../saves/slot1.json")
	initial_runtime_hash = FileAccess.get_sha256("res://scripts/player_visual.gd")
	game = load("res://main.tscn").instantiate(); root.add_child(game)
	game.set_process_input(false); game.set_process_unhandled_input(false)
	while not game.ready_world: await process_frame
	game.verification = true; game.window_focused = true
	game.set_process(false); game.set_physics_process(false)
	LegacyFixture.start_game(game)
	check(game.remote_preview and game.save_path.is_empty(), "actual main isolates formal save")
	game._update_player_visual(0.0, true)
	actor = game.player_visual
	skeleton = actor.find_children("*", "Skeleton3D", true, false)[0]
	probes = make_probes()
	check(probes.size() == 2, "two independently weighted authored boot soles")
	if probes.size() != 2: finish(); return
	await record_phase("actual new-game spawn settling", false, 90)
	await record_phase("actual production Space jump and landing", true, 100)
	game.player.position = game.truck.position + Vector3(2.7, 0, 0)
	game.player.reset_physics_interpolation()
	game._update_interaction(); game._interact(); game._update_player_visual(0.0, true)
	check(game.driving, "actual interaction enters driver state")
	var exited: bool = game._exit_vehicle()
	check(exited and not game.driving, "actual exit chooses its original elevated safe spot")
	game._update_player_visual(0.0, true)
	if exited: await record_phase("actual vehicle-exit settling", false, 90)
	var before: Dictionary = actor.debug_snapshot().foot_contacts.duplicate(true)
	var before_soles := {"L": sole("L"), "R": sole("R")}
	game._show_pause()
	for tick in 10: game._update_player_visual(DT, true)
	check(actor.debug_snapshot().foot_contacts == before and sole("L").is_equal_approx(before_soles.L) and sole("R").is_equal_approx(before_soles.R), "paused production visual does not shift foot contacts")
	check(FileAccess.get_sha256("res://scripts/player_visual.gd") == initial_runtime_hash, "runtime source unchanged during physical measurement")
	check(FileAccess.get_sha256("res://../saves/slot1.json") == initial_save_hash, "formal save unchanged")
	finish()

func record_phase(label: String, jump: bool, ticks: int) -> void:
	var initial_y: float = game.player.position.y
	var peak_y := initial_y
	var airborne_frames := 0
	var grounded_frames := 0
	var max_sole_root_error := 0.0
	var max_ground_gap := 0.0
	var max_horizontal_contact_drift := 0.0
	var anchors := {}
	var samples: Array = []
	var reference := {"L": sole("L").y-actor.global_position.y, "R": sole("R").y-actor.global_position.y}
	for tick in ticks:
		if jump and tick == 0: game.fallback_keys[KEY_SPACE] = true
		await physics_frame
		game._physics_process(DT)
		game.fallback_keys.erase(KEY_SPACE)
		game._update_player_visual(DT, true)
		await process_frame
		peak_y = maxf(peak_y, game.player.position.y)
		if game.player.is_on_floor(): grounded_frames += 1
		else: airborne_frames += 1
		var row := {"tick": tick, "physical_root_y": game.player.position.y, "visual_root_y": actor.global_position.y, "on_floor": game.player.is_on_floor(), "feet": {}}
		var contacts: Dictionary = actor.debug_snapshot().foot_contacts
		for side in ["L", "R"]:
			var point := sole(side)
			var anchor: Vector3 = contacts[side].anchor
			if not anchors.has(side): anchors[side] = anchor
			var original: Vector3 = anchors[side]
			max_horizontal_contact_drift = maxf(max_horizontal_contact_drift, Vector2(anchor.x-original.x,anchor.z-original.z).length())
			max_sole_root_error = maxf(max_sole_root_error, absf((point.y-actor.global_position.y)-float(reference[side])))
			if tick > ticks-15:
				max_ground_gap = maxf(max_ground_gap, absf(point.y-float(game.world.ground_height(point.x,point.z))))
			row.feet[side] = {"sole": [point.x,point.y,point.z], "anchor": [anchor.x,anchor.y,anchor.z]}
		samples.append(row)
	check(airborne_frames > 4, label + " contains real physical airborne frames")
	check(grounded_frames > 20 and game.player.is_on_floor(), label + " actually lands on production world collision")
	check(peak_y-initial_y > 0.4 if jump else initial_y-game.player.position.y > 0.25, label + " contains substantial real vertical displacement")
	check(max_sole_root_error < 0.006, label + " skinned soles follow vertical body displacement within 6mm")
	check(max_ground_gap < 0.012, label + " landed authored soles stay within 12mm of real terrain")
	check(max_horizontal_contact_drift < 0.0001, label + " vertical motion does not drag horizontal stance anchors")
	observations.append({"label":label,"initial_y":initial_y,"final_y":game.player.position.y,"peak_y":peak_y,"airborne_frames":airborne_frames,"grounded_frames":grounded_frames,"max_sole_root_error_m":max_sole_root_error,"max_final_ground_gap_m":max_ground_gap,"max_horizontal_contact_drift_m":max_horizontal_contact_drift,"samples":samples})

func make_probes() -> Dictionary:
	var result := {}
	for mesh: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
		if str(mesh.name) != "Boots": continue
		for surface in mesh.mesh.get_surface_count():
			var arrays := mesh.mesh.surface_get_arrays(surface)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var slots := weights.size()/points.size()
			for index in points.size():
				for side in ["L", "R"]:
					var influence := 0.0
					var bindings: Array = []
					for slot in slots:
						var bind := bones[index*slots+slot]
						var name := str(mesh.skin.get_bind_name(bind))
						var id := skeleton.find_bone(name) if not name.is_empty() else mesh.skin.get_bind_bone(bind)
						var weight := weights[index*slots+slot]
						if skeleton.get_bone_name(id) == "Foot_"+side: influence += weight
						bindings.append({"bone":id,"weight":weight,"bind_pose":mesh.skin.get_bind_pose(bind)})
					if influence < 0.98: continue
					if result.has(side) and (result[side].vertex as Vector3).y <= points[index].y: continue
					result[side] = {"vertex":points[index],"bindings":bindings}
	return result

func sole(side: String) -> Vector3:
	var probe: Dictionary = probes[side]
	var result := Vector3.ZERO
	for binding: Dictionary in probe.bindings:
		if float(binding.weight) > 0.0: result += float(binding.weight)*(skeleton.global_transform*skeleton.get_bone_global_pose(int(binding.bone))*(binding.bind_pose as Transform3D)*(probe.vertex as Vector3))
	return result

func finish() -> void:
	var report := {"completed":true,"checks":checks,"failures":failures,"observations":observations,"runtime_sha256":initial_runtime_hash,"asset_sha256":FileAccess.get_sha256("res://assets/player/survivor.glb"),"scope":"Headless actual production physics steps, native move_and_slide floor state, normal new-game spawn/Space jump/vehicle exit. Independent Skin-weighted boot soles. Does not establish visual naturalness or native/RDP input."}
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if not file: quit(3); return
	file.store_string(JSON.stringify(report,"\t")); file.close()
	print("PLAYER_VERTICAL_RESULT ",JSON.stringify({"checks":checks,"failures":failures.size(),"output":output_path}))
	quit(0 if failures.is_empty() else 1)
