extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Production actor, enter/exit callbacks and visual sync. Headless only.
var game
var checks := 0
var failures: Array[String] = []
var observations: Dictionary = {}
var formal_hash := ""
var output_path := ""
var authored_body: Dictionary = {}
var rig_profile: Dictionary = {}

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		printerr("PLAYER_VISUAL_FAIL: ", label)

func digest(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func _run() -> void:
	if DisplayServer.get_name() != "headless" or not OS.get_cmdline_user_args().has("--remote-preview"):
		quit(2)
		return
	output_path = ProjectSettings.globalize_path("res://../evidence/player-visual-test.json")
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
	if not game.has_method("_update_player_visual"):
		check(false, "production main script provides player visual integration")
		finish(false)
		return
	root.add_child(game)
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)
	var deadline := Time.get_ticks_msec() + 15000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world, "production main loaded")
	check(game.remote_preview and game.save_path.is_empty(), "formal save isolated")
	if not game.ready_world or not game.save_path.is_empty():
		finish(false)
		return
	game.verification = true
	game.set_process(false)
	game.set_physics_process(false)
	game.window_focused = true
	LegacyFixture.start_game(game)
	game._update_player_visual(0.0, false)
	await process_frame
	check(is_instance_valid(game.player_visual), "main owns player visual")
	if not is_instance_valid(game.player_visual):
		finish(false)
		return
	var initial: Dictionary = game.player_visual.debug_snapshot()
	check(bool(initial.get("loaded", false)), "original character GLB loaded")
	if not bool(initial.get("loaded",false)):
		finish(false)
		return
	check(int(initial.get("model_instances", 0)) == 1, "exactly one character model instance")
	check(not bool(initial.get("head_visible", true)), "first-person head hidden from own camera")
	check(bool(initial.get("first_person_cutaway", false)), "walking enables first-person near-torso cutaway")
	check(visible_characters() == 1, "one visible on-foot body")
	check(game.player_visual.find_children("*", "CollisionObject3D", true, false).is_empty(), "visual model adds no physics body")
	check(game.player_visual.find_children("*", "CollisionShape3D", true, false).is_empty(), "visual model adds no collision shape")
	cache_authored_body()
	check_skin_contract()
	check_body_mesh_mode(true, "initial first person")
	var collision_before := collision_inventory()
	var state_before: Dictionary = game.sim.state.duplicate(true)
	game.player.position = game.truck.position + Vector3(2.7, 0, 0)
	game.player.reset_physics_interpolation()
	game._update_interaction()
	check(game.nearest == "vehicle", "positioned player reaches actual enter interaction")
	game._interact()
	game._update_player_visual(0.0, false)
	check(game.driving, "actual interaction enters vehicle")
	var seated: Dictionary = game.player_visual.debug_snapshot()
	check(bool(seated.get("driving", false)) and bool(seated.get("head_visible", false)), "driver pose and head visible after enter")
	check(not bool(seated.get("first_person_cutaway", true)), "driver restores original complete upper body")
	check_body_mesh_mode(false, "driving")
	check(visible_characters() == 1, "driving has one visible character, no on-foot duplicate")
	check(game.player.collision_layer == 0 and game.player.collision_mask == 0, "existing seated-player collision policy preserved")
	check_driver_geometry("straight")
	for steering in [-0.75,0.75]:
		game.steer=steering
		game._update_player_visual(1.0/60.0,true)
		check_driver_geometry("steering "+str(steering))
	game._show_pause()
	game._update_player_visual(0.0, true)
	var paused_pose := joint_transforms()
	var paused: Dictionary = game.player_visual.debug_snapshot()
	for frame in 40:
		game._update_player_visual(1.0 / 60.0, true)
	var after_pause: Dictionary = game.player_visual.debug_snapshot()
	check(joint_transforms() == paused_pose, "paused driver does not continue moving any joint")
	check(paused.get("phase") == after_pause.get("phase") and paused.get("breath_phase") == after_pause.get("breath_phase"), "paused walk and breathing clocks stay frozen")
	game._close_panel()
	await process_frame
	var exited: bool = game._exit_vehicle()
	game._update_player_visual(0.0, false)
	check(exited and not game.driving, "actual exit callback finds a safe standing position")
	check(game.player.collision_layer == 1 and game.player.collision_mask == 1, "existing player collision restored after exit")
	check(visible_characters() == 1, "exit retains exactly one visible body")
	var body_position: Vector3 = game.player_visual.debug_snapshot().body_global.origin
	observations["exit_body_position"]={"body":str(body_position),"player":str(game.player.global_position),"distance":body_position.distance_to(game.player.global_position),"render_actor":str(game.player_visual.global_position)}
	# Footprint is horizontal. The physics body can already be 0.15 m above
	# its interpolated render pose on the first exit tick; validate that render
	# contract separately instead of treating interpolation as visual drift.
	var offset:Vector3=body_position-game.player.global_position
	check(Vector2(offset.x,offset.z).length()<0.35,"exited body remains within player capsule footprint instead of cab")
	var interpolated:Transform3D=game.player.get_global_transform_interpolated()
	check(game.player_visual.global_position.distance_to(interpolated.origin)<0.0001,"visible actor follows supplied interpolated player pose")
	check(absf(body_position.y-interpolated.origin.y)<0.01,"first-person framing does not raise or sink the body")
	var lowest_boot:=INF
	for mesh:MeshInstance3D in game.player_visual.find_children("*","MeshInstance3D",true,false):
		if mesh_role(mesh)!="boots":continue
		for vertex:Vector3 in skinned_geometry(mesh).vertices:lowest_boot=minf(lowest_boot,vertex.y-interpolated.origin.y)
	check(lowest_boot>-.015 and lowest_boot<.025,"standing skinned soles retain the interpolated ground plane")
	observations["exit_body_position"]["lowest_boot_relative_to_interpolated_ground"]=lowest_boot
	check_look_down_visibility()
	check_walk_cadence()
	# Real walking uses production physics and polling, while OS input stays disabled.
	game.yaw = 0.0
	var start: Vector3 = game.player.position
	var before_walk := joint_transforms()
	key(KEY_W, true)
	for tick in 24:
		await physics_frame
		game._physics_process(1.0 / 60.0)
		game._update_player_visual(1.0 / 60.0, true)
	key(KEY_W, false)
	check(game.player.position.distance_to(start) > 0.4, "production walk actually moves character")
	check(joint_transforms() != before_walk, "actual walking changes authored limb pose")
	game._show_pause()
	game._update_player_visual(0.0, true)
	paused_pose = joint_transforms()
	for frame in 30:
		game._update_player_visual(1.0 / 60.0, true)
	check(joint_transforms() == paused_pose, "paused walking pose remains frozen")
	game._close_panel()
	await process_frame
	var visual_nodes: int = game.player_visual.find_children("*", "Node", true, false).size()
	for cycle in 12:
		game.player.position = game.truck.position + Vector3(2.7, 0, 0)
		game.player.velocity = Vector3.ZERO
		game.player.reset_physics_interpolation()
		game._update_interaction()
		game._interact()
		game._update_player_visual(0.0, false)
		check(game.driving and visible_characters() == 1, "repeat enter keeps one driver " + str(cycle))
		check(not bool(game.player_visual.debug_snapshot().get("first_person_cutaway", true)), "repeat enter restores complete mesh " + str(cycle))
		check(game._exit_vehicle(), "repeat exit succeeds " + str(cycle))
		game._update_player_visual(0.0, false)
		check(bool(game.player_visual.debug_snapshot().get("first_person_cutaway", false)), "repeat exit restores first-person cutaway " + str(cycle))
		check(game.player_visual.find_children("*", "Node", true, false).size() == visual_nodes, "repeat enter/exit adds no visual nodes " + str(cycle))
	check(collision_inventory() == collision_before, "player presentation preserves collision geometry and body count")
	# Actual walking advances survival, so compare non-survival resources only.
	for field in ["materials", "cargo", "cargo_unique", "vehicle", "upgrades", "base_fuel", "fuel"]:
		check(game.sim.state[field] == state_before[field], "visual lifecycle preserves " + field)
	check(game.save_path.is_empty() and digest("res://../saves/slot1.json") == formal_hash, "formal save remains unchanged")
	check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "no mouse capture during acceptance")
	observations["final"] = game.player_visual.debug_snapshot()
	finish(true)

func key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func visible_characters() -> int:
	var count := 0
	for node in game.player_visual.find_children("*", "Skeleton3D", true, false):
		if node.is_visible_in_tree():
			count += 1
	return count

func joint_transforms() -> Dictionary:
	var result := {}
	for node: Node3D in game.player_visual.find_children("*", "Node3D", true, false):
		if not node is MeshInstance3D:
			result[str(game.player_visual.get_path_to(node))] = node.transform
		if node is Skeleton3D:
			for bone in node.get_bone_count():
				result["bone/"+node.get_bone_name(bone)]=node.get_bone_pose(bone)
	return result

func collision_inventory() -> Array:
	var result: Array = []
	for shape: CollisionShape3D in game.find_children("*", "CollisionShape3D", true, false):
		result.append([shape.get_instance_id(), shape.shape.get_rid(), shape.transform])
	return result

func check_driver_geometry(label: String) -> void:
	var skeleton:=actor_skeleton()
	check(skeleton!=null and skeleton.find_bone("Head")>=0,label+" has articulated head")
	var minimum := Vector3.INF
	var maximum := -Vector3.INF
	for mesh:MeshInstance3D in game.player_visual.find_children("*","MeshInstance3D",true,false):
		if mesh_role(mesh)!="head":continue
		for vertex:Vector3 in skinned_geometry(mesh).vertices:
			var local:Vector3=game.car_visual.to_local(vertex)
			minimum=minimum.min(local)
			maximum=maximum.max(local)
	check(minimum.is_finite() and maximum.is_finite(), label + " measures actual head mesh vertices")
	check(maximum.y < 2.205 and minimum.y > 1.60, label + " head and cap fit below cab roof underside")
	var wheel_center := Vector3(-0.43, 1.64, -1.41)
	var wheel_normal:=Vector3(0,0.47942554,0.87758256).normalized()
	var wheel_rotation:=Basis(wheel_normal,float(game.steer)*0.65)
	var hands := {}
	var soles := {}
	for side in ["L", "R"]:
		var hand:int=skeleton.find_bone("Hand_"+side) if skeleton!=null else -1
		check(hand>=0,label+" has hand "+side)
		if hand>=0:
			var anchor:Dictionary=rig_profile.get("palm_grips",{}).get(side,{})
			check(anchor.get("bone")=="Hand_"+side,label+" independently authored palm anchor "+side)
			var point:Array=anchor.get("local_position",[INF,INF,INF])
			var palm_world:Vector3=skeleton.global_transform*skeleton.get_bone_global_pose(hand)*Vector3(point[0],point[1],point[2])
			var palm: Vector3 = game.car_visual.to_local(palm_world)
			var radius := palm.distance_to(wheel_center)
			var sign_side:=1.0 if side=="L" else -1.0
			var expected:=wheel_center+wheel_rotation*Vector3(sign_side*0.17,0,0)
			var plane_error:=absf((palm-wheel_center).dot(wheel_normal))
			var target_error:=palm.distance_to(expected)
			hands[side] = {"palm_vehicle_local":str(palm), "distance_to_wheel_center":radius,"wheel_plane_error":plane_error,"signed_grip_target_error":target_error}
			check(absf(radius - 0.17) < 0.075, label + " palm lies near actual steering-wheel rim " + side)
			check(plane_error<0.006,label+" palm stays on wheel plane "+side)
			check(target_error<0.012,label+" palm follows its own signed rim grip through steering "+side)
		var sole:=INF
		for mesh:MeshInstance3D in game.player_visual.find_children("*","MeshInstance3D",true,false):
			if mesh_role(mesh)!="boots":continue
			var geometry:=skinned_geometry(mesh)
			for vertex in geometry.vertices.size():
				if float(geometry.influences[vertex].get("Foot_"+side,0.0))<0.5:continue
				sole=minf(sole,game.car_visual.to_local(geometry.vertices[vertex]).y)
		soles[side]=sole
		check(sole>0.85 and sole<0.92,label+" boot rests above lowered footwell "+side)
	observations[label] = {"head_min_vehicle_local":str(minimum), "head_max_vehicle_local":str(maximum), "hands":hands, "soles_vehicle_local":soles, "snapshot":game.player_visual.debug_snapshot()}

func check_look_down_visibility() -> void:
	root.size = Vector2i(1280, 720)
	root.content_scale_size = Vector2i(1440, 810)
	game.pitch = -1.35
	game.yaw = 0.0
	game._update_camera(1.0)
	game._update_player_visual(0.0, false)
	game.camera.make_current()
	var camera: Camera3D = game.camera
	var viewport: Rect2 = camera.get_viewport().get_visible_rect()
	var visible_geometry: Array[Dictionary] = []
	for mesh: MeshInstance3D in game.player_visual.find_children("*", "MeshInstance3D", true, false):
		if not mesh.is_visible_in_tree() or mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY or mesh.mesh == null:
			continue
		var geometry:=skinned_geometry(mesh)
		var bounds:=AABB(geometry.faces[0],Vector3.ZERO)
		for vertex:Vector3 in geometry.faces:bounds=bounds.expand(vertex)
		visible_geometry.append({"mesh":mesh,"faces":geometry.faces,"bounds":bounds,"influences":geometry.face_influences})
	var results := {}
	for part in ["Foot_L", "Foot_R", "Shin_L", "Shin_R", "Hand_L", "Hand_R"]:
		var skeleton:=actor_skeleton()
		var candidates := 0
		var onscreen := 0
		var clear := 0
		var visible_pixels: Array[Vector2] = []
		var center_obstructions:=0
		var center_guard:=Rect2(viewport.get_center()-Vector2(90,65),Vector2(180,130))
		var blockers: Dictionary = {}
		check(skeleton!=null and skeleton.find_bone(part)>=0,"low-look projection has target "+part)
		if skeleton==null or skeleton.find_bone(part)<0:
			continue
		for geometry in visible_geometry:
			var mesh: MeshInstance3D = geometry.mesh
			if part.begins_with("Hand_") and mesh_role(mesh)!="gloves":continue
			var faces: PackedVector3Array = geometry.faces
			var triangle_count := faces.size() / 3
			var eligible:Array[int]=[]
			for triangle in triangle_count:
				var base := triangle * 3
				var weight:=0.0
				for corner in 3:
					var influence:Dictionary=geometry.influences[base+corner]
					if part.begins_with("Hand_"):
						# Glove fingers have their own bones. Target only the actual
						# glove mesh, then include all influences on that hand's side.
						for bone_name:String in influence:
							if bone_name.ends_with(part.substr(4)):weight+=float(influence[bone_name])/3.0
					else:weight+=float(influence.get(part,0.0))/3.0
				if weight>=0.55:eligible.append(triangle)
			# Unified trousers contain both legs: sample this bone's region, not
			# arbitrary strides across the entire shared mesh.
			var stride:=maxi(1,int(eligible.size()/48))
			for sample in range(0,eligible.size(),stride):
				var base:=eligible[sample]*3
				var target := (faces[base] + faces[base + 1] + faces[base + 2]) / 3.0
				candidates += 1
				if camera.is_position_behind(target):
					continue
				var pixel := camera.unproject_position(target)
				if not viewport.grow(-4).has_point(pixel):
					continue
				onscreen += 1
				var blocker := actor_occludes(camera.global_position, target, visible_geometry)
				if blocker.is_empty():
					clear += 1
					if center_guard.has_point(pixel):center_obstructions+=1
					if visible_pixels.size() < 6:
						visible_pixels.append(pixel)
				else:
					blockers[blocker] = int(blockers.get(blocker, 0)) + 1
		results[part] = {"sampled_triangles":candidates,"on_screen_samples":onscreen,"unoccluded_samples":clear,"sample_pixels":visible_pixels,"blocking_meshes":blockers,"center_obstructions":center_obstructions,"target_mesh_role":"gloves" if part.begins_with("Hand_") else "weighted_limb_region"}
		check(onscreen > 0, "actual downward camera projects " + part + " within screen")
		check(clear > 0, "visible body triangles do not completely occlude " + part)
		if part.begins_with("Hand_"):check(center_obstructions==0,"visible glove stays clear of central interaction region "+part)
	observations["look_down_visibility"] = {"camera_position":str(camera.global_position),"pitch":game.pitch,
		"viewport":str(viewport),"parts":results,"visible_meshes":visible_geometry.size(),
		"method":"Independently skin original vertices using Skin bind matrices, Skeleton3D poses and normalized weights. Project actual foot/shin triangle centers through the production camera and ray-test all visible skinned triangles, excluding SHADOWS_ONLY originals. Native image remains required."}

func actor_occludes(origin: Vector3, target: Vector3, geometry: Array[Dictionary]) -> String:
	var target_distance := origin.distance_to(target)
	for item in geometry:
		var bounds: AABB = item.bounds
		if bounds.intersects_segment(origin, target) == null:
			continue
		var faces: PackedVector3Array = item.faces
		for index in range(0, faces.size(), 3):
			var hit: Variant = Geometry3D.segment_intersects_triangle(origin, target, faces[index], faces[index + 1], faces[index + 2])
			if hit is Vector3 and origin.distance_to(hit) < target_distance - 0.004:
				return str(game.player_visual.get_path_to(item.mesh))
	return ""

func cache_authored_body() -> void:
	var manifest:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://assets/player/manifest.json"))
	rig_profile=manifest.get("rig",{})
	var packed := load("res://assets/player/survivor.glb") as PackedScene
	check(packed != null, "authored GLB reference is available independently of runtime mesh cache")
	if packed == null:
		return
	var reference := packed.instantiate()
	for mesh:MeshInstance3D in reference.find_children("*","MeshInstance3D",true,false):
		authored_body[str(mesh.name)]={"role":mesh_role(mesh),"mesh":mesh.mesh,"faces":mesh.mesh.get_faces(),"cast_shadow":mesh.cast_shadow,"skin":mesh.skin}
	reference.free()

func check_body_mesh_mode(first_person: bool, label: String) -> void:
	for mesh_name in authored_body:
		var authored: Dictionary = authored_body[mesh_name]
		var actual := game.player_visual.find_child(mesh_name, true, false) as MeshInstance3D
		check(actual != null, label + " retains " + mesh_name)
		if actual == null:
			continue
		check(actual.mesh == authored.mesh and actual.mesh.get_faces() == authored.faces, label + " retains complete authored geometry " + mesh_name)
		check(actual.skin==authored.skin,label+" preserves authored skin bindings "+mesh_name)
		check(actual.find_children("FirstPersonFullShadow", "MeshInstance3D", true, false).is_empty(), label + " has no sliced-body shadow duplicate " + mesh_name)
		var expected:int=int(authored.cast_shadow)
		if authored.role=="fp_arms":expected=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		elif first_person and authored.role in ["head","jacket_full"]:expected=GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		check(actual.cast_shadow == expected, label + " restores correct torso/pelvis visibility " + mesh_name)
		if authored.role=="fp_arms":check(actual.visible==first_person,label+" first-person arms match view mode")
		if authored.role=="legs":
			check(actual.is_visible_in_tree() and actual.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, label + " keeps closed trousers visibly intact")

func actor_skeleton()->Skeleton3D:
	var skeletons:Array=game.player_visual.find_children("*","Skeleton3D",true,false)
	return skeletons[0] as Skeleton3D if skeletons.size()==1 else null

func mesh_role(mesh:MeshInstance3D)->String:
	return str(rig_profile.get("mesh_roles",{}).get(str(mesh.name),""))

func check_skin_contract()->void:
	var skeleton:=actor_skeleton()
	check(skeleton!=null,"one shared deforming skeleton")
	var blended:=0
	for mesh:MeshInstance3D in game.player_visual.find_children("*","MeshInstance3D",true,false):
		check(mesh.skin!=null and mesh.get_node_or_null(mesh.skeleton)==skeleton,"mesh bound to shared skeleton "+str(mesh.name))
		for surface in mesh.mesh.get_surface_count():
			var arrays:=mesh.mesh.surface_get_arrays(surface)
			var vertices:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
			var weights:PackedFloat32Array=arrays[Mesh.ARRAY_WEIGHTS]
			var bones:PackedInt32Array=arrays[Mesh.ARRAY_BONES]
			check(weights.size()==bones.size() and weights.size()>=vertices.size()*4,"skinned vertex attributes present "+str(mesh.name))
			if weights.size()<vertices.size()*4:continue
			var slots:=weights.size()/vertices.size()
			var valid:=true
			for vertex in vertices.size():
				var total:=0.0
				var active:=0
				for slot in slots:
					var weight:=weights[vertex*slots+slot]
					valid=valid and is_finite(weight) and weight>=0.0
					total+=weight
					if weight>0.02:active+=1
				valid=valid and absf(total-1.0)<0.002
				if active>1:blended+=1
			check(valid,"finite normalized skin weights "+str(mesh.name))
	check(blended>100,"skin includes genuine multi-bone deformation vertices")
	observations["skin_contract"]={"blended_vertices":blended,"mesh_count":authored_body.size(),"skeleton_count":game.player_visual.find_children("*","Skeleton3D",true,false).size()}

func skinned_geometry(mesh:MeshInstance3D)->Dictionary:
	# Independent CPU implementation of the authored Skin contract; never use
	# the visual controller's reported positions to establish geometry passes.
	var skeleton:=mesh.get_node_or_null(mesh.skeleton) as Skeleton3D
	var matrices:Array[Transform3D]=[]
	var names:Array[String]=[]
	for bind in mesh.skin.get_bind_count():
		var name:=str(mesh.skin.get_bind_name(bind))
		var id:=skeleton.find_bone(name) if not name.is_empty() else mesh.skin.get_bind_bone(bind)
		names.append(skeleton.get_bone_name(id))
		matrices.append(skeleton.global_transform*skeleton.get_bone_global_pose(id)*mesh.skin.get_bind_pose(bind))
	var result:={"vertices":PackedVector3Array(),"influences":[],"faces":PackedVector3Array(),"face_influences":[]}
	for surface in mesh.mesh.get_surface_count():
		var arrays:=mesh.mesh.surface_get_arrays(surface)
		var vertices:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
		var indices:PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
		var bones:PackedInt32Array=arrays[Mesh.ARRAY_BONES]
		var weights:PackedFloat32Array=arrays[Mesh.ARRAY_WEIGHTS]
		var slots:=weights.size()/vertices.size()
		var posed:=PackedVector3Array()
		var influences:Array[Dictionary]=[]
		for vertex in vertices.size():
			var position:=Vector3.ZERO
			var influence:Dictionary={}
			for slot in slots:
				var weight:=weights[vertex*slots+slot]
				if weight<=0.0:continue
				var bind:=bones[vertex*slots+slot]
				position+=weight*(matrices[bind]*vertices[vertex])
				influence[names[bind]]=float(influence.get(names[bind],0.0))+weight
			posed.append(position)
			influences.append(influence)
		result.vertices.append_array(posed)
		result.influences.append_array(influences)
		var count:=indices.size() if not indices.is_empty() else vertices.size()
		for offset in count:
			var index:=indices[offset] if not indices.is_empty() else offset
			result.faces.append(posed[index])
			result.face_influences.append(influences[index])
	return result

func check_walk_cadence() -> void:
	var pose := Transform3D(Basis(Vector3.UP, game.yaw), game.player.global_position)
	var cadence: Dictionary = {}
	var probes:=foot_probes()
	var skeleton:=actor_skeleton()
	for speed_value in [4.6, 7.2]:
		# Move the presentation root at actual gameplay speed. Static-root limb
		# sampling cannot reveal a foot sliding over the ground during stance.
		pose.origin=game.player.global_position
		var velocity:=Vector3(0,0,-speed_value)
		for tick in 45:
			pose.origin+=velocity/60.0
			game.player_visual.update_actor(1.0/60.0,pose,game.car_visual.global_transform,false,velocity,0.0,true,true)
		var previous: float = game.player_visual.debug_snapshot().phase
		var phase_advance := 0.0
		var contact_frames:={"L":0,"R":0}
		var last:Dictionary={}
		var maximum_slide:=0.0
		var maximum_length_error:=0.0
		var maximum_contact_overreach:=0.0
		var maximum_backward_forearm:=-INF
		for tick in 120:
			pose.origin+=velocity/60.0
			game.player_visual.update_actor(1.0 / 60.0, pose, game.car_visual.global_transform, false, velocity, 0.0, true, true)
			var current: float = game.player_visual.debug_snapshot().phase
			phase_advance += fposmod(current - previous, TAU)
			previous = current
			var contacts:Dictionary=game.player_visual.debug_snapshot().foot_contacts
			for side in ["L","R"]:
				var forearm:=skeleton.find_bone("Forearm_"+side)
				var hand:=skeleton.find_bone("Hand_"+side)
				var elbow_actor:Vector3=game.player_visual.to_local(skeleton.to_global(skeleton.get_bone_global_pose(forearm).origin))
				var hand_actor:Vector3=game.player_visual.to_local(skeleton.to_global(skeleton.get_bone_global_pose(hand).origin))
				maximum_backward_forearm=maxf(maximum_backward_forearm,hand_actor.z-elbow_actor.z)
				var hip:=skeleton.find_bone("Thigh_"+side)
				var shin:=skeleton.find_bone("Shin_"+side)
				var ankle:=skeleton.find_bone("Foot_"+side)
				var hip_pose:=skeleton.global_transform*skeleton.get_bone_global_pose(hip)
				var shin_pose:=skeleton.global_transform*skeleton.get_bone_global_pose(shin)
				var foot_pose:=skeleton.global_transform*skeleton.get_bone_global_pose(ankle)
				var first:=skeleton.get_bone_global_rest(hip).origin.distance_to(skeleton.get_bone_global_rest(shin).origin)
				var second:=skeleton.get_bone_global_rest(shin).origin.distance_to(skeleton.get_bone_global_rest(ankle).origin)
				maximum_length_error=maxf(maximum_length_error,absf(hip_pose.origin.distance_to(shin_pose.origin)-first))
				maximum_length_error=maxf(maximum_length_error,absf(shin_pose.origin.distance_to(foot_pose.origin)-second))
				var contact:Dictionary=contacts.get(side,{})
				if not probes.has(side):continue
				var point:=skinned_probe(probes[side])
				if bool(contact.get("stance",false)):
					maximum_contact_overreach=maxf(maximum_contact_overreach,hip_pose.origin.distance_to(contact.anchor)-first-second)
					if last.has(side) and bool(last[side].stance) and (last[side].anchor as Vector3).is_equal_approx(contact.anchor):
						contact_frames[side]+=1
						maximum_slide=maxf(maximum_slide,point.distance_to(last[side].point))
				last[side]={"stance":bool(contact.get("stance",false)),"anchor":contact.get("anchor",Vector3.INF),"point":point}
		var cycles := phase_advance / TAU / 2.0
		var report:Dictionary=game.player_visual.debug_snapshot()
		cadence[str(speed_value)] = {"cycles_in_one_second":cycles,"reported_hz":report.walk_cycle_hz,"stance_duty":report.stance_duty,"step_span":report.step_span,"continuous_contact_frame_pairs":contact_frames,"max_world_sole_slide_m":maximum_slide,"max_bone_length_error_m":maximum_length_error,"max_contact_overreach_m":maximum_contact_overreach,"max_hand_z_relative_to_elbow":maximum_backward_forearm}
		check(cycles>0.5 and cycles<3.5,"measured gait cadence stays within locomotion bounds "+str(speed_value))
		check(absf(float(game.player_visual.debug_snapshot().walk_cycle_hz) - cycles) < 0.001, "reported cadence matches measured phase " + str(speed_value))
		check(contact_frames.L>10 and contact_frames.R>10,"both feet have measurable grounded contact intervals "+str(speed_value))
		check(maximum_slide<0.006,"actual weighted boot vertex stays fixed during stance "+str(speed_value))
		check(maximum_length_error<0.0002,"IK preserves authored leg segment lengths "+str(speed_value))
		check(maximum_contact_overreach<0.002,"grounded targets fit actual leg reach "+str(speed_value))
		check(maximum_backward_forearm<-.01,"running forearms flex toward actor front rather than behind elbows "+str(speed_value))
		var finger_mix:=measured_finger_curl_mix()
		check(finger_mix>0.20 and finger_mix<0.60,"running fingers softly curl between relaxed and wheel-grip poses "+str(speed_value))
		cadence[str(speed_value)]["measured_finger_grip_mix"]=finger_mix
	check(cadence["7.2"].cycles_in_one_second>cadence["4.6"].cycles_in_one_second,"faster actual travel increases running cadence")
	check_body_mesh_mode(false, "full-body inspection")
	var stopped_phase: float = game.player_visual.debug_snapshot().phase
	for tick in 30:
		game.player_visual.update_actor(1.0 / 60.0, pose, game.car_visual.global_transform, false, Vector3.ZERO, 0.0, true, true)
	check(is_equal_approx(float(game.player_visual.debug_snapshot().phase), stopped_phase), "stationary actor does not keep cycling feet")
	check(absf(measured_finger_curl_mix())<0.05,"stopping relaxes fingers again")
	game._update_player_visual(0.0, false)
	check_body_mesh_mode(true, "return to first person")
	observations["walk_cadence"] = cadence

func measured_finger_curl_mix()->float:
	var skeleton:=actor_skeleton()
	var total:=0.0
	var count:=0
	for finger:Dictionary in rig_profile.get("finger_curls",[]):
		var id:=skeleton.find_bone(str(finger.bone))
		if id<0 or absf(float(finger.grip_angle)-float(finger.relaxed_angle))<0.001:continue
		var rest:=skeleton.get_bone_rest(id).basis
		var relative:=rest.inverse()*skeleton.get_bone_pose(id).basis
		var angle:=relative.get_rotation_quaternion().get_angle()
		total+=(angle-float(finger.relaxed_angle))/(float(finger.grip_angle)-float(finger.relaxed_angle))
		count+=1
	return total/float(count) if count>0 else -INF

func foot_probes()->Dictionary:
	var probes:Dictionary={}
	for mesh:MeshInstance3D in game.player_visual.find_children("*","MeshInstance3D",true,false):
		if mesh_role(mesh)!="boots":continue
		var skeleton:=mesh.get_node_or_null(mesh.skeleton) as Skeleton3D
		for surface in mesh.mesh.get_surface_count():
			var arrays:=mesh.mesh.surface_get_arrays(surface)
			var vertices:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
			var bones:PackedInt32Array=arrays[Mesh.ARRAY_BONES]
			var weights:PackedFloat32Array=arrays[Mesh.ARRAY_WEIGHTS]
			var slots:=weights.size()/vertices.size()
			for index in vertices.size():
				for side in ["L","R"]:
					var influence:=0.0
					for slot in slots:
						var bind:=bones[index*slots+slot]
						var name:=str(mesh.skin.get_bind_name(bind))
						if name.is_empty():name=skeleton.get_bone_name(mesh.skin.get_bind_bone(bind))
						if name=="Foot_"+side:influence+=weights[index*slots+slot]
					if influence<0.98:continue
					if probes.has(side) and (probes[side].position as Vector3).y<=vertices[index].y:continue
					probes[side]={"mesh":mesh,"position":vertices[index],"bones":bones.slice(index*slots,(index+1)*slots),"weights":weights.slice(index*slots,(index+1)*slots)}
	for side in ["L","R"]:check(probes.has(side),"authored boot provides an independent sole probe "+side)
	return probes

func skinned_probe(probe:Dictionary)->Vector3:
	var mesh:MeshInstance3D=probe.mesh
	var skeleton:=mesh.get_node_or_null(mesh.skeleton) as Skeleton3D
	var point:=Vector3.ZERO
	for slot in probe.weights.size():
		var weight:float=probe.weights[slot]
		if weight<=0.0:continue
		var bind:int=probe.bones[slot]
		var name:=str(mesh.skin.get_bind_name(bind))
		var id:=skeleton.find_bone(name) if not name.is_empty() else mesh.skin.get_bind_bone(bind)
		point+=weight*(skeleton.global_transform*skeleton.get_bone_global_pose(id)*mesh.skin.get_bind_pose(bind)*(probe.position as Vector3))
	return point

func finish(completed: bool) -> void:
	key(KEY_W, false)
	var report := {"completed":completed,"checks":checks,"passed":checks-failures.size(),"failures":failures,
		"observations":observations,"formal_save_unchanged":digest("res://../saves/slot1.json")==formal_hash,
		"scope":"Headless production enter/exit, actual short walk, visual sync/pause, authored head/hand geometry and node/collision inventory. Positioned enter fixtures; no native appearance, physical-input or RDP claim."}
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report,"\t"))
		file.close()
	else:
		quit(3)
		return
	if is_instance_valid(game) and game.has_method("_update_player_visual"):
		game.started = false
	print("PLAYER_VISUAL_RESULT ", JSON.stringify({"completed":completed,"checks":checks,"failures":failures}))
	quit(0 if completed and failures.is_empty() else 1)
