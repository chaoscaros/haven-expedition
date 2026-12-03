extends "res://tests/visual_cabin_review.gd"
## Six staged native views of production route art and real UI/work state.
## Private non-input desktop only; no gameplay, frame-rate or physical input claim.
var rendered_pines:Dictionary={}

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):
			output_dir = arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name() == "headless":
		quit(2)
		return
	root.gui_disable_input = true
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)
	var deadline := Time.get_ticks_msec() + 10000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world, "production main loaded")
	check(game.remote_preview and game.save_path.is_empty(), "preview isolates player save")
	if not game.ready_world or not game.save_path.is_empty():
		_finish(false)
		return
	game.verification = true
	game.set_process(false)
	game.set_physics_process(false)
	root.size = Vector2i(1280, 720)
	root.content_scale_size = Vector2i(1440, 810)
	game._new_game()
	Engine.max_fps = 60
	var grounding: Dictionary = await capture_grounding.settle(game)
	check(bool(grounding.ok), "truck supported before native screenshots")
	if not grounding.ok:
		_finish(false)
		return
	# The dummy headless backend returns identity instance transforms. Read the
	# actual native buffers only after the renderer has submitted this world.
	await RenderingServer.frame_post_draw
	if not _verify_rendered_pines():
		_finish(false)
		return
	game.navigation_target = "recovery"
	compose(Vector3(-15,1.72,9), Vector3(-6,1.2,-5), 0.0)
	if not await capture_view({"label":"route-yard","description":"Production house, porch and yard from the departure path, real HUD."}):
		_finish(false)
		return
	compose(Vector3(9.4,2.05,2.2), Vector3(5,1.35,7), 0.0)
	if not await capture_view({"label":"route-vehicle-close","description":"Vehicle front-side view after physical grounding; production vehicle materials."}):
		_finish(false)
		return
	compose(Vector3(-27,1.72,27.0), Vector3(-65,1.5,24.5), 0.0)
	if not await capture_view({"label":"route-recovery-approach","description":"Eye-height view along original recovery spur toward the salvage canopy."}):
		_finish(false)
		return
	var recovery: Vector3 = game.world.locations.recovery
	compose(recovery + Vector3(0,1.72,5), recovery + Vector3(0,1.0,-3), 0.0)
	game._update_interaction()
	check(game.nearest == "recovery", "staged recovery view reaches original interaction")
	game._interact()
	check(game.busy.get("kind", "") == "recovery", "actual recovery action starts")
	game._update_work(4.0)
	if not await capture_view({"label":"route-recovery-work","description":"Production recovery site and work progress; four seconds of work explicitly staged through actual callback."}):
		_finish(false)
		return
	game.busy.clear()
	game.hud.set_progress(-1, "")
	check(game.preview_deadline_msec-Time.get_ticks_msec()>12000,"time remains for nine-second route survey and UI views")
	await route_camera_survey()
	game._show_inventory()
	check(game.hud.modal_kind == "inventory", "actual inventory screen opens")
	if not await capture_view({"label":"route-inventory","description":"Actual starter inventory with production item assets and controls; no invented items."}):
		_finish(false)
		return
	game._close_panel()
	compose(Vector3(-11,1.72,-6.5), Vector3(-14,1.1,-12.5), 0.0)
	game._update_interaction()
	check(game.nearest == "rest", "staged return view reaches house services")
	game._interact()
	check(game.hud.modal_kind == "base", "production base-service screen opens")
	if not await capture_view({"label":"route-base-service","description":"Actual base service menu with starter supplies; staged return camera, not a completed-route claim."}):
		_finish(false)
		return
	check(game.save_path.is_empty(), "save isolation retained")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "cursor remains free")
	_finish(true)

func _finish(completed: bool) -> void:
	var report := {"completed":completed,"checks":checks,"failures":failures,"screenshots":screenshots,
		"survey":survey,"rendered_pines":rendered_pines,"renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),
		"resolution":[1280,720],"content_scale":[1440,810],"private_noninput_desktop":true,
		"input_disabled":true,"production_light_materials":true,
		"scope":"Six staged native compositions and nine-second continuous render camera survey of recovery site. Gameplay is frozen except explicit recovery callback. No locomotion, physical-input, RDP,16GB or long-session claim."}
	var file := FileAccess.open(output_dir.path_join("route-render-review.json"), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report,"\t"))
		file.close()
	else:
		quit(3)
		return
	if is_instance_valid(game):
		game.started = false
	print("ROUTE_NATIVE_RESULT ", JSON.stringify({"completed":completed,"checks":checks,"failures":failures}))
	quit(0 if completed and failures.is_empty() else 1)

func _verify_rendered_pines() -> bool:
	var started_us:=Time.get_ticks_usec()
	var groups:Array[Dictionary]=[]
	var groups_at_center:Dictionary={}
	var errors:Dictionary={}
	var examples:Array[Dictionary]=[]
	var expected_unique:=0
	var world:Node3D=game.world
	for group:Dictionary in game.world.vegetation_inventory:
		if group.get("kind","")!="pine":continue
		var variant:int=int(group.get("variant",-1))
		if variant<0 or variant>=game.world._pine_lod_meshes.size() or not group.has("center") or not group.has("transforms") or not group.has("lod_ranges"):
			_pine_error(errors,examples,"metadata","inventory",{"variant":variant})
			continue
		if group.transforms.is_empty() or group.lod_ranges.size()!=3 or game.world._pine_lod_meshes[variant].size()!=3:
			_pine_error(errors,examples,"metadata","inventory",{"variant":variant})
			continue
		var center:Vector3=group.center
		var bucket:Array=groups_at_center.get(center,[])
		bucket.append(groups.size())
		groups_at_center[center]=bucket
		groups.append(group)
		expected_unique+=group.transforms.size()
	var seen:Dictionary={}
	var node_counts:Array[int]=[0,0,0]
	var instance_counts:Array[int]=[0,0,0]
	var compared:=0
	var nonidentity_readbacks:=0
	var max_origin_error:=0.0
	var max_basis_column_error:=0.0
	var nodes:=world.find_children("PineLOD_*","MultiMeshInstance3D",true,false)
	for node:MultiMeshInstance3D in nodes:
		var label:=str(node.name)
		var parts:=label.split("_")
		if parts.size()<5 or not parts[1].is_valid_int() or not parts[-1].is_valid_int():
			_pine_error(errors,examples,"group_match",label,{"reason":"invalid LOD/group name"})
			continue
		var lod:=int(parts[1])
		var variant:=int(parts[-1])
		if lod<0 or lod>2:
			_pine_error(errors,examples,"group_match",label,{"reason":"invalid LOD"})
			continue
		node_counts[lod]+=1
		var center:Vector3=world.to_local(node.global_position)
		var candidates:Array=groups_at_center.get(center,[])
		if candidates.is_empty():
			# Allow float roundoff in parent transforms, without matching on a
			# rounded node name or trusting the renderer's own instance buffer.
			for i in groups.size():
				if center.distance_to(groups[i].center)<=0.0005:candidates.append(i)
		var matching:Array[int]=[]
		for i:int in candidates:
			if int(groups[i].variant)==variant:matching.append(i)
		if matching.size()!=1:
			_pine_error(errors,examples,"group_match",label,{"matches":matching.size(),"center":str(center),"variant":variant})
			continue
		var group_index:int=matching[0]
		var group:Dictionary=groups[group_index]
		var group_lod:="%d/%d"%[group_index,lod]
		seen[group_lod]=int(seen.get(group_lod,0))+1
		var multi:MultiMesh=node.multimesh
		if multi==null or multi.transform_format!=MultiMesh.TRANSFORM_3D:
			_pine_error(errors,examples,"buffer",label,{"reason":"missing 3D MultiMesh"})
			continue
		var expected_mesh:Mesh=game.world._pine_lod_meshes[int(group.variant)][lod]
		if multi.mesh!=expected_mesh:
			_pine_error(errors,examples,"mesh_identity",label,{"expected_variant":group.variant,"expected_lod":lod})
		if not node.visible or not node.is_visible_in_tree():
			_pine_error(errors,examples,"visibility",label,{"reason":"render group disabled"})
		if multi.visible_instance_count!=-1 and multi.visible_instance_count!=multi.instance_count:
			_pine_error(errors,examples,"visibility",label,{"visible_instance_count":multi.visible_instance_count,"instance_count":multi.instance_count})
		var range:Vector2=group.lod_ranges[lod]
		if not is_equal_approx(node.visibility_range_begin,range.x) or not is_equal_approx(node.visibility_range_end,range.y) or not is_zero_approx(node.visibility_range_begin_margin) or not is_zero_approx(node.visibility_range_end_margin):
			_pine_error(errors,examples,"lod_range",label,{"expected":str(range),"actual":str(Vector2(node.visibility_range_begin,node.visibility_range_end)),"margins":str(Vector2(node.visibility_range_begin_margin,node.visibility_range_end_margin))})
		instance_counts[lod]+=multi.instance_count
		if multi.instance_count!=group.transforms.size():
			_pine_error(errors,examples,"instance_count",label,{"expected":group.transforms.size(),"actual":multi.instance_count})
		for i in mini(multi.instance_count,group.transforms.size()):
			var local_actual:Transform3D=multi.get_instance_transform(i)
			if not local_actual.is_equal_approx(Transform3D.IDENTITY):nonidentity_readbacks+=1
			var actual:Transform3D=node.global_transform*local_actual
			var expected:Transform3D=world.global_transform*group.transforms[i]
			var origin_error:=actual.origin.distance_to(expected.origin)
			var basis_error:=maxf(actual.basis.x.distance_to(expected.basis.x),maxf(actual.basis.y.distance_to(expected.basis.y),actual.basis.z.distance_to(expected.basis.z)))
			max_origin_error=maxf(max_origin_error,origin_error)
			max_basis_column_error=maxf(max_basis_column_error,basis_error)
			compared+=1
			if origin_error>0.0005 or not actual.basis.is_equal_approx(expected.basis):
				_pine_error(errors,examples,"world_transform",label,{"instance":i,"origin_error_m":origin_error,"basis_column_error":basis_error,"expected_origin":str(expected.origin),"actual_origin":str(actual.origin)})
	for i in groups.size():
		for lod in 3:
			var count:int=int(seen.get("%d/%d"%[i,lod],0))
			if count!=1:_pine_error(errors,examples,"group_coverage","inventory/%d/%d"%[i,lod],{"matching_nodes":count})
	check(DisplayServer.get_name()!="headless" and Engine.get_frames_drawn()>0,"pine readback uses an active native renderer")
	check(expected_unique==2791 and not groups.is_empty(),"production inventory retains 2791 intended pines")
	check(nodes.size()==groups.size()*3,"all three render groups exist exactly once per pine inventory group")
	check(instance_counts==[2791,2791,2791] and compared==2791*3,"all 8373 native pine LOD instance transforms checked")
	check(nonidentity_readbacks>0,"native instance buffer is not dummy identity readback")
	for contract:String in ["metadata","group_match","buffer","mesh_identity","visibility","lod_range","instance_count","world_transform","group_coverage"]:
		check(not errors.has(contract),"native pine contract: "+contract)
	rendered_pines={"completed":true,"native_backend":DisplayServer.get_name(),"renderer":RenderingServer.get_current_rendering_method(),"rendered_frames_before_readback":Engine.get_frames_drawn(),"inventory_groups":groups.size(),"expected_unique_pines":expected_unique,"actual_render_groups":nodes.size(),"nodes_by_lod":node_counts,"instances_by_lod":instance_counts,"compared_instance_transforms":compared,"nonidentity_readbacks":nonidentity_readbacks,"origin_tolerance_m":0.0005,"basis_comparison":"Basis.is_equal_approx; max column error also recorded","max_origin_error_m":max_origin_error,"max_basis_column_error":max_basis_column_error,"error_counts":errors,"error_examples":examples,"error_examples_limit":24,"elapsed_ms":(Time.get_ticks_usec()-started_us)/1000.0,"scope":"Native RenderingServer-backed MultiMesh readback against independent production vegetation_inventory center/variant/transforms. Resource identity must match _pine_lod_meshes[variant][lod]; every group enabled, all instance slots enabled, authored LOD ranges and zero margins retained. Proves buffers/configuration, not that all mutually exclusive LODs are simultaneously onscreen. No GPU performance or human visual acceptance."}
	return errors.is_empty() and expected_unique==2791 and nodes.size()==groups.size()*3 and instance_counts==[2791,2791,2791] and compared==2791*3 and nonidentity_readbacks>0

func _pine_error(counts:Dictionary,examples:Array[Dictionary],kind:String,node_label:String,details:Dictionary) -> void:
	counts[kind]=int(counts.get(kind,0))+1
	if examples.size()<24:
		var entry:Dictionary={"kind":kind,"node":node_label}
		entry.merge(details)
		examples.append(entry)

func route_camera_survey() -> void:
	var frame_times: Array[float] = []
	var slow_frames: Array[Dictionary] = []
	var start_us := Time.get_ticks_usec()
	var previous_us := start_us
	var rendered_start := Engine.get_frames_drawn()
	var node_start := get_node_count()
	var peak_static_bytes := 0.0
	var previous_position := Vector3.ZERO
	var distance := 0.0
	var max_camera_step := 0.0
	var mouse_visible := true
	var state_before: Dictionary = game.sim.state.duplicate(true)
	var points: Array[Vector3] = [Vector3(-55,1.7,29), Vector3(-60,1.7,31), Vector3(-66,1.7,30), Vector3(-72,1.7,28), Vector3(-70,1.7,25)]
	while (Time.get_ticks_usec() - start_us) / 1000000.0 < SURVEY_SECONDS:
		var elapsed := (Time.get_ticks_usec() - start_us) / 1000000.0
		var t := clampf(elapsed / SURVEY_SECONDS, 0.0, 0.9999) * (points.size() - 1)
		var index := mini(int(t), points.size() - 2)
		var segment := smoothstep(0.0, 1.0, t - index)
		var eye := points[index].lerp(points[index + 1], segment)
		eye.y += game.world.ground_height(eye.x,eye.z)
		var target := Vector3(-65,1.1,20.5)
		target.y += game.world.ground_height(target.x,target.z)
		compose(eye, target, 0.0)
		game.weather_visual.update_weather(Weather.sample(0.0), elapsed, 1.0 / 60.0, true, false)
		await process_frame
		var now := Time.get_ticks_usec()
		var frame_ms := (now - previous_us) / 1000.0
		previous_us = now
		if previous_position != Vector3.ZERO:
			var step: float = game.camera.global_position.distance_to(previous_position)
			distance += step
			max_camera_step = maxf(max_camera_step, step)
		previous_position = game.camera.global_position
		if elapsed >= WARMUP_SECONDS:
			frame_times.append(frame_ms)
			if frame_ms > 33.34:
				slow_frames.append({"elapsed":elapsed,"frame_ms":frame_ms})
		peak_static_bytes = maxf(peak_static_bytes, Performance.get_monitor(Performance.MEMORY_STATIC))
		mouse_visible = mouse_visible and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE
	frame_times.sort()
	var count := frame_times.size()
	var total_ms := 0.0
	for value in frame_times:
		total_ms += value
	check(count > 120, "survey measured more than 120 native frames")
	check(distance > 15.0, "camera continuously traversed recovery approach and work area")
	check(max_camera_step < 0.6, "camera survey had no large spatial jump")
	check(get_node_count() == node_start, "camera survey adds no scene nodes")
	check(game.sim.state == state_before, "camera survey does not advance or mutate gameplay state")
	check(mouse_visible, "cursor free throughout camera survey")
	check(game.save_path.is_empty(), "survey retains save isolation")
	check(Engine.get_frames_drawn() > rendered_start + 120, "native renderer advances throughout survey")
	survey = {"seconds":SURVEY_SECONDS,"warmup_seconds":WARMUP_SECONDS,"sample_count":count,
		"p50_ms":percentile(frame_times,0.5),"p95_ms":percentile(frame_times,0.95),
		"p99_ms":percentile(frame_times,0.99),"max_ms":frame_times[-1] if count else 0,
		"mean_fps":1000.0 * count / total_ms if total_ms > 0 else 0,"slow_frames_over_33ms":slow_frames,
		"distance_m":distance,"max_camera_step_m":max_camera_step,"peak_godot_static_bytes":peak_static_bytes,
		"nodes_start":node_start,"nodes_end":get_node_count(),"frame_times_ms_sorted":frame_times,
		"method":"Nine-second real-time render camera survey; main process and physics frozen. No simulated player locomotion, physical-input, 16GB, process-RSS or long-session claim."}
