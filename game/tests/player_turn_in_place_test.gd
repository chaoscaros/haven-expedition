extends SceneTree
## Headless geometric review of production skin; no main/world/save/input initialization.
const Actor = preload("res://scripts/player_visual.gd")
const DT := 1.0 / 60.0
const ORIGIN := Vector3(5.0, 2.0, -3.0)
var output_path := "res://../evidence/player-turn-v0122.json"
var checks := 0
var failures: Array[String] = []
var observations: Array = []
var actor: Node3D
var skeleton: Skeleton3D
var probes: Dictionary
var full_body := true

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		printerr(label)

func update(yaw: float, animate: bool = true) -> void:
	actor.update_actor(DT, Transform3D(Basis(Vector3.UP, yaw), ORIGIN), Transform3D.IDENTITY, false, Vector3.ZERO, 0.0, animate, full_body)

func run() -> void:
	if DisplayServer.get_name() != "headless": quit(2); return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="): output_path = arg.trim_prefix("--output=")
	var source_hash := FileAccess.get_sha256("res://scripts/player_visual.gd")
	var save_hash := FileAccess.get_sha256("res://../saves/slot1.json")
	for view_mode in [true,false]:
		full_body=view_mode
		for rate in [0.6, 1.2]:
			for angle in [8.0, 45.0, 90.0, 180.0, -45.0, -90.0, -180.0]:
				run_case(float(angle), float(rate))
	check(FileAccess.get_sha256("res://scripts/player_visual.gd") == source_hash, "runtime source unchanged during measurement")
	check(FileAccess.get_sha256("res://../saves/slot1.json") == save_hash, "formal save untouched")
	var report := {"completed":true, "checks":checks, "passed":checks-failures.size(), "failures":failures,
		"runtime_sha256":source_hash, "asset_sha256":FileAccess.get_sha256("res://assets/player/survivor.glb"),
		"scope":"Headless production visual and authored GLB only. Continuous stationary yaw, independent Skin-weighted boot sole geometry. No physical player simulation, native appearance or remote-input acceptance.",
		"dt_seconds":DT, "observations":observations}
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if not file: quit(3); return
	file.store_string(JSON.stringify(report, "\t")); file.close()
	print("PLAYER_TURN_RESULT ", JSON.stringify({"completed":true,"checks":checks,"failed":failures.size(),"output":output_path}))
	quit(0 if failures.is_empty() else 1)

func run_case(angle_degrees: float, rate: float) -> void:
	var label := ("fullbody " if full_body else "firstperson ")+"yaw %.0fdeg at %.1frad/s" % [angle_degrees, rate]
	actor = Actor.new(); root.add_child(actor); actor.setup()
	check(bool(actor.debug_snapshot().loaded), label + " production skin loaded")
	if not actor.debug_snapshot().loaded: actor.free(); return
	skeleton = actor.find_children("*", "Skeleton3D", true, false)[0]
	for tick in 60: update(0.0)
	probes = make_probes()
	check(probes.has("L") and probes.has("R"), label + " both authored boot sole probes found")
	if probes.size() != 2: actor.free(); return
	var initial := {"L":sole("L"), "R":sole("R")}
	var last: Dictionary = {}
	var stance_start: Dictionary = {}
	var contact_pairs := {"L":0, "R":0}
	var max_frame_slide := 0.0
	var max_contact_slide := 0.0
	var max_target_step := 0.0
	var max_bone_length_error := 0.0
	var max_contact_overreach := 0.0
	var max_air_lift := {"L":0.0, "R":0.0}
	var max_small_displacement := 0.0
	var double_air_frames := 0
	var step_order: Array[String] = []
	var samples: Array = []
	var angle := deg_to_rad(angle_degrees)
	var turn_frames := ceili(absf(angle) / rate / DT)
	var total_frames := turn_frames + 90
	for tick in total_frames:
		var yaw := signf(angle) * minf(absf(angle), float(tick+1)*rate*DT)
		update(yaw)
		var state: Dictionary = actor.debug_snapshot()
		var contacts: Dictionary = state.foot_contacts
		var row := {"tick":tick,"yaw":yaw,"feet":{}}
		var air_count := 0
		for side in ["L", "R"]:
			var contact: Dictionary = contacts.get(side,{})
			var stance := bool(contact.get("stance", false))
			var point := sole(side)
			var target: Vector3 = contact.get("target", Vector3.INF)
			check_target_finite(target, label, tick, side)
			var ids := [skeleton.find_bone("Thigh_"+side), skeleton.find_bone("Shin_"+side), skeleton.find_bone("Foot_"+side)]
			var hip: Vector3 = skeleton.to_global(skeleton.get_bone_global_pose(ids[0]).origin)
			var knee: Vector3 = skeleton.to_global(skeleton.get_bone_global_pose(ids[1]).origin)
			var ankle: Vector3 = skeleton.to_global(skeleton.get_bone_global_pose(ids[2]).origin)
			var upper := skeleton.get_bone_global_rest(ids[0]).origin.distance_to(skeleton.get_bone_global_rest(ids[1]).origin)
			var lower := skeleton.get_bone_global_rest(ids[1]).origin.distance_to(skeleton.get_bone_global_rest(ids[2]).origin)
			max_bone_length_error = maxf(max_bone_length_error, maxf(absf(hip.distance_to(knee)-upper), absf(knee.distance_to(ankle)-lower)))
			if stance: max_contact_overreach = maxf(max_contact_overreach, hip.distance_to(target)-upper-lower)
			else:
				air_count += 1
				max_air_lift[side] = maxf(max_air_lift[side], point.y-(initial[side] as Vector3).y)
			if last.has(side):
				max_target_step = maxf(max_target_step, target.distance_to(last[side].target))
				if stance and bool(last[side].stance):
					contact_pairs[side] += 1
					max_frame_slide = maxf(max_frame_slide, point.distance_to(last[side].point))
				elif stance: stance_start[side] = point
				if not stance and bool(last[side].stance): step_order.append(side)
			else: stance_start[side] = point
			if stance: max_contact_slide = maxf(max_contact_slide, point.distance_to(stance_start.get(side,point)))
			if absf(angle_degrees) <= 8.0: max_small_displacement = maxf(max_small_displacement, point.distance_to(initial[side]))
			row.feet[side] = {"stance":stance,"sole":vec(point),"target":vec(target),"anchor":vec(contact.get("anchor",target)),"turn_stage":contact.get("turn_stage",contact.get("step_phase",""))}
			last[side] = {"point":point,"target":target,"stance":stance}
		if air_count == 2: double_air_frames += 1
		samples.append(row)
		if tick == turn_frames / 2:
			var frozen_poses: Array[Transform3D] = []
			for id in skeleton.get_bone_count(): frozen_poses.append(skeleton.get_bone_pose(id))
			var frozen_contacts: Dictionary = state.foot_contacts.duplicate(true)
			var frozen_points := {"L":sole("L"),"R":sole("R")}
			for pause_tick in 60: update(yaw,false)
			var frozen: bool = actor.debug_snapshot().foot_contacts == frozen_contacts
			for id in skeleton.get_bone_count(): frozen = frozen and skeleton.get_bone_pose(id).is_equal_approx(frozen_poses[id])
			for side in ["L","R"]: frozen = frozen and sole(side).distance_to(frozen_points[side]) < 0.00001
			check(frozen, label + " paused bones contacts and real sole positions freeze")
	var alternate := true
	for i in range(1,step_order.size()): alternate = alternate and step_order[i] != step_order[i-1]
	check(int(contact_pairs.L)>20 and int(contact_pairs.R)>20, label + " both feet have measurable continuous stance")
	check(max_frame_slide < 0.006, label + " weighted sole per-frame stance slip below 6mm")
	check(max_contact_slide < 0.006, label + " weighted sole whole-stance drift below 6mm")
	check(max_target_step < 0.045, label + " ankle targets change less than 45mm per frame")
	check(max_bone_length_error < 0.0002, label + " authored leg lengths preserved within 0.2mm")
	check(max_contact_overreach < 0.002, label + " stance target reachable within 2mm")
	check(double_air_frames == 0, label + " stationary turn keeps one supporting foot")
	if absf(angle_degrees) <= 8.0:
		check(max_small_displacement < 0.006 and step_order.is_empty(), label + " small yaw keeps original planted feet")
	else:
		check(step_order.has("L") and step_order.has("R") and alternate, label + " large yaw repositions alternating feet")
		check(float(max_air_lift.L)>0.015 and float(max_air_lift.R)>0.015, label + " both repositioning feet visibly lift clear")
	var final_contacts: Dictionary = actor.debug_snapshot().foot_contacts
	check(bool(final_contacts.L.stance) and bool(final_contacts.R.stance), label + " turning then stopping settles both feet")
	observations.append({"label":label,"angle_degrees":angle_degrees,"rate_rad_per_s":rate,"turn_frames":turn_frames,"settle_frames":90,"contact_frame_pairs":contact_pairs,
		"max_stance_frame_slip_m":max_frame_slide,"max_whole_stance_drift_m":max_contact_slide,"max_ankle_target_frame_step_m":max_target_step,
		"max_bone_length_error_m":max_bone_length_error,"max_stance_overreach_m":max_contact_overreach,"max_air_sole_lift_m":max_air_lift,
		"small_yaw_displacement_m":max_small_displacement,"step_order":step_order,"double_air_frames":double_air_frames,"samples":samples})
	actor.free()

func check_target_finite(target: Vector3, label: String, tick: int, side: String) -> void:
	if not target.is_finite(): check(false,label+" finite target "+side+" tick "+str(tick))

func vec(point: Vector3) -> Array:
	return [point.x,point.y,point.z]

func make_probes() -> Dictionary:
	var profile: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/player/manifest.json"))
	var roles: Dictionary = profile.rig.mesh_roles
	var result: Dictionary = {}
	for mesh: MeshInstance3D in actor.find_children("*","MeshInstance3D",true,false):
		if str(roles.get(str(mesh.name),"")) != "boots": continue
		for surface in mesh.mesh.get_surface_count():
			var arrays := mesh.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var slots := weights.size()/vertices.size()
			for index in vertices.size():
				for side in ["L","R"]:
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
					if result.has(side) and (result[side].vertex as Vector3).y <= vertices[index].y: continue
					result[side] = {"vertex":vertices[index],"bindings":bindings}
	return result

func sole(side: String) -> Vector3:
	var probe: Dictionary = probes[side]
	var point := Vector3.ZERO
	for binding: Dictionary in probe.bindings:
		if float(binding.weight) <= 0.0: continue
		point += float(binding.weight) * (skeleton.global_transform * skeleton.get_bone_global_pose(int(binding.bone)) * (binding.bind_pose as Transform3D) * (probe.vertex as Vector3))
	return point
