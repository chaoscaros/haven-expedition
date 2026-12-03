extends SceneTree
## Preserve the established world except the explicitly tested 0.1.10 tank collider.
var checks=0
var failures:Array[String]=[]

func _initialize()->void:
	call_deferred("run_checks")

func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label)

func run_checks()->void:
	var baseline_path=ProjectSettings.globalize_path("res://../evidence/art-0.1.2-backup/game/scripts/world.gd")
	var baseline_code=FileAccess.get_file_as_string(baseline_path).replace("\r\n","\n").replace("class_name HavenWorld\n","")
	var old_script=GDScript.new()
	old_script.source_code=baseline_code
	check(old_script.reload()==OK,"baseline world compiles without duplicate global class")
	if not failures.is_empty():finish({});return
	var old_world=old_script.new()
	root.add_child(old_world)
	old_world.build_world()
	var new_world=load("res://scripts/world.gd").new()
	root.add_child(new_world)
	new_world.build_world()
	await process_frame
	var before=collision_inventory(old_world)
	var after=collision_inventory(new_world)
	var tank=new_world.get_node_or_null("OldIndustrialYard/StorageTankCollider/TankCylinder") as CollisionShape3D
	check(tank!=null,"0.1.10 adds the named industrial tank collider")
	if tank!=null:
		check(tank.shape is CylinderShape3D and is_equal_approx(tank.shape.radius,3.2) and is_equal_approx(tank.shape.height,10.0),"tank collider matches the visible cylinder dimensions")
		check(tank.get_parent().position.is_equal_approx(Vector3(22,5,-14)) and tank.transform.is_equal_approx(Transform3D.IDENTITY) and tank.get_parent().basis.is_equal_approx(Basis.IDENTITY),"tank collider uses the visible cylinder transform")
		check(not tank.disabled and tank.get_parent().collision_layer==1 and tank.get_parent().collision_mask==1,"tank collider uses normal world collision layers")
	var old_shapes_after=collision_inventory(new_world,tank)
	check(before==old_shapes_after and inventory_count(after)==inventory_count(before)+1,"all original static collisions match 0.1.2; exactly one verified tank cylinder added")
	check(old_world.locations==new_world.locations,"all gameplay interaction locations unchanged")
	check(old_world._roads==new_world._roads,"all road control points unchanged")
	for p in [Vector2.ZERO,Vector2(25,0),Vector2(-450,-600),Vector2(650,-900),Vector2(150,-1600),Vector2(-65,25),Vector2(-92,-220),Vector2(480,-620),Vector2(565,-737.5),Vector2(-1200,-2100)]:
		check(is_equal_approx(old_world.ground_height(p.x,p.y),new_world.ground_height(p.x,p.y)),"ground height unchanged at "+str(p))
	for asset in ["forest_ground_04","weathered_planks","rock_face","gravel_floor"]:
		for channel in ["albedo","normal","roughness"]:
			var path="res://assets/textures/polyhaven/%s/%s.jpg"%[asset,channel]
			var tex=load(path) as Texture2D
			check(tex!=null and tex.get_width()==1024 and tex.get_height()==1024,"packaged 1K texture: "+asset+"/"+channel)
			check(tex!=null and tex.get_image()!=null and tex.get_image().has_mipmaps(),"distance filtering mipmaps: "+asset+"/"+channel)
	for key in ["wood","wood_dark","steel","roof"]:
		check(new_world.surface_material(key)!=null,"shared construction material: "+key)
	for weather in [0.0,0.5,1.0]:
		new_world.apply_weather(weather)
		for child in new_world.get_children():
			if child is WorldEnvironment:
				check(is_finite(child.environment.fog_density) and child.environment.fog_density>=0,"finite weather fog: "+str(weather))
			elif child is DirectionalLight3D:
				check(is_finite(child.light_energy) and child.light_energy>0,"finite weather light: "+str(weather))
	var old_main=FileAccess.get_file_as_string("res://../evidence/art-0.1.2-backup/game/scripts/main.gd").replace("\r\n","\n")
	var new_main=FileAccess.get_file_as_string("res://scripts/main.gd").replace("\r\n","\n")
	for symbol in ["_input","_unhandled_input","_handle_mouse_motion","_sync_pointer_policy","_open_cursor","_notification","_configure_remote_preview","_handle_escape","_emergency_mouse_release"]:
		var before_code=function_source(old_main,symbol)
		var after_code=function_source(new_main,symbol)
		# Explicit M dispatch (0.1.4) and B/X/H construction gates (0.1.10).
		# Capture/release/focus remain byte-equivalent. Title-only Escape has one
		# exact allowance, exercised through real events below.
		if symbol=="_input":
			var inventory_tab="\t# Inventory owns Tab as a close shortcut, before GUI focus traversal consumes it.\n\tif event is InputEventKey and event.pressed and not event.echo and _event_key(event)==KEY_TAB and started and hud.modal_kind==\"inventory\":\n\t\t_close_panel()\n\t\tget_viewport().set_input_as_handled()\n\t\treturn\n"
			check(after_code.count(inventory_tab)==1,"exact inventory-only Tab handler is present")
			after_code=after_code.replace(inventory_tab,"")
		if symbol=="_unhandled_input":
			after_code=after_code.replace("_show_map()","hud.show_map(world.locations,_position(),truck.position)")
			before_code=before_code.replace("if started and not hud.modal.visible:_begin_build(\"floor\")","if started and not hud.modal.visible and not build_mode:_begin_build(\"floor\")")
			for radius in [6,7]:
				var condition="if started and not hud.modal.visible and (driving or player.position.distance_to(truck.position)<%d):"%radius
				before_code=before_code.replace(condition,condition.replace("and (driving","and not build_mode and (driving"))
		if symbol=="_handle_escape":
			var original_title_escape="\tif not started:\n\t\tif hud.modal_kind==\"confirm\":_show_title()\n\t\treturn"
			var revised_title_escape="\tif not started:\n\t\tif hud.modal_kind in [\"confirm\",\"settings\",\"help\"]:_close_panel()\n\t\treturn"
			check(before_code.count(original_title_escape)==1 and after_code.count(revised_title_escape)==1,"exact pre-game settings/help/confirm Escape allowance is present")
			after_code=after_code.replace(revised_title_escape,original_title_escape)
		check(before_code==after_code,"protected input unchanged except M, construction gates, inventory Tab and pre-game Escape: "+symbol)
	var summary={"collision_shapes_before":inventory_count(before),"collision_shapes_after":inventory_count(after),"unique_collision_signatures_before":before.size(),"unique_collision_signatures_after":after.size(),"collision_inventory_equal":before==after,"original_collision_inventory_equal":before==old_shapes_after,"allowed_addition":"OldIndustrialYard/StorageTankCollider/TankCylinder","source_sha256":{"world.gd":FileAccess.get_sha256("res://scripts/world.gd"),"main.gd":FileAccess.get_sha256("res://scripts/main.gd")},"scope":"Headless collision and contract comparison with one explicitly checked new cylinder; no player movement or native visual acceptance."}
	old_world.queue_free()
	new_world.queue_free()
	await process_frame
	summary["title_navigation"]=await title_navigation_checks()
	finish(summary)

func tap_key(code:int)->void:
	for pressed:bool in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=code;event.physical_keycode=code;event.pressed=pressed
		Input.parse_input_event(event);Input.flush_buffered_events()

func title_navigation_checks()->Dictionary:
	var formal:=ProjectSettings.globalize_path("res://../saves/slot1.json")
	var before_hash:=FileAccess.get_sha256(formal) if FileAccess.file_exists(formal) else "absent"
	var game=load("res://main.tscn").instantiate()
	root.add_child(game);game.save_path=""
	var deadline:=Time.get_ticks_msec()+15000
	while not game.ready_world and Time.get_ticks_msec()<deadline:await process_frame
	check(game.ready_world,"title integration reaches ready world")
	if not game.ready_world:
		game.queue_free()
		return {"ready":false}
	game.verification=true;game.save_path="";game.window_focused=true;game.remote_look=true
	game.set_process(false);game.set_physics_process(false)
	await process_frame
	var summary:={"scope":"Actual main control signals and in-engine Escape events, isolated save, no native input or GUI acceptance.","settle_frames":game.title_settle_frames}
	check(game.title_scene.active and game.hud.modal_kind=="title" and game.hud.modal.visible,"initial title owns the presentation and world-pointer gate")
	for ignored in range(60):await process_frame
	check(game.hud.modal_kind=="title" and not game.started,"idle cold startup never opens restart confirmation or begins a run")
	check(game.sim.state.elapsed==0.0 and game.sim.state.fuel==0.0,"title settling consumes no simulation time or fuel")
	check(game.title_settle_frames>0 and game.title_settle_frames<=120 and game.truck.is_on_floor() and game.vehicle_support_valid,"initial title vehicle has actual bounded ground support")
	var wheel_gaps:Array=[]
	for wheel:Node3D in game.car_visual._wheels:
		var lowest:=Vector3(0,INF,0)
		for mesh:MeshInstance3D in wheel.find_children("*","MeshInstance3D",true,false):
			for surface in range(mesh.mesh.get_surface_count()):
				var arrays:=mesh.mesh.surface_get_arrays(surface)
				for vertex:Vector3 in arrays[Mesh.ARRAY_VERTEX]:
					var point:Vector3=mesh.global_transform*vertex
					if point.y<lowest.y:lowest=point
		var ray:=PhysicsRayQueryParameters3D.create(lowest+Vector3(0,0.5,0),lowest-Vector3(0,0.5,0))
		ray.exclude=[game.truck.get_rid(),game.player.get_rid()]
		var hit:Dictionary=game.get_world_3d().direct_space_state.intersect_ray(ray)
		var gap:float=INF if hit.is_empty() else lowest.y-game.world.road_surface_height(lowest.x,lowest.z,hit.position.y)
		wheel_gaps.append({"wheel":wheel.name,"gap_m":gap})
		check(absf(gap)<0.018,"actual initial tire vertices meet visible support: "+wheel.name)
	summary["wheel_gaps"]=wheel_gaps
	check(game.hud.title_view.buttons["new"].has_focus(),"no-save title places keyboard focus on new journey")
	check(game.hud.title_view.buttons["continue"].disabled,"no-save continue is disabled")
	for destination:String in ["settings","help"]:
		game.hud.title_view.buttons[destination].pressed.emit()
		check(game.hud.modal_kind==destination and not game.hud.title_view.is_visible_in_tree(),"title button opens real "+destination+" modal")
		tap_key(KEY_ESCAPE)
		await process_frame
		check(game.hud.modal_kind=="title" and game.hud.title_view.is_visible_in_tree() and game.title_scene.active,"real Escape returns "+destination+" to title")
		check(game.hud.title_view.buttons["new"].has_focus(),"return from "+destination+" restores visible default focus")
	tap_key(KEY_ESCAPE)
	check(game.hud.modal_kind=="title" and not game.started,"Escape on root title keeps menu open")
	game._on_action("new_confirm",null);tap_key(KEY_ESCAPE)
	check(game.hud.modal_kind=="title" and not game.started,"Escape cancels new-journey confirmation")
	var original_camera:Dictionary=game.title_scene._original_camera.duplicate(true)
	var original_light:Dictionary=game.title_scene._original_sun.duplicate(true)
	game.hud.title_view.buttons["new"].pressed.emit()
	check(game.started and not game.title_scene.active and not game.hud.modal.visible,"new journey exits title presentation")
	check(game.player.position==Vector3(-3,0.35,18) and game.truck.position.is_equal_approx(game.opening_sites.truck_transform().origin) and not game.sim.vehicle_owned(),"title exit does not overwrite new-game actor positions")
	check(game.camera.global_transform.is_equal_approx(original_camera.global_transform) and is_equal_approx(game.camera.fov,original_camera.fov),"title exit restores gameplay camera before gameplay updates")
	check(game.daylight.rotation.is_equal_approx(original_light.rotation) and is_equal_approx(game.daylight.light_energy,original_light.light_energy),"title exit restores sun before gameplay weather updates")
	tap_key(KEY_ESCAPE)
	check(game.hud.modal_kind=="pause" and not game.title_scene.active,"started Escape opens pause without title presentation")
	tap_key(KEY_ESCAPE)
	check(not game.hud.modal.visible and not game.title_scene.active,"started pause Escape still resumes exploration")
	game._show_title()
	check(game.hud.modal_kind=="pause" and not game.title_scene.active,"title command during gameplay cannot re-enter title camera")
	# Stage a fresh-launch title with a valid isolated saved journey; no product
	# return-to-title feature is implied by this setup.
	game.started=false;game._show_title()
	var isolated:="user://tests/title-flow-%d-%d/slot.json"%[OS.get_process_id(),Time.get_ticks_usec()]
	preload("res://tests/legacy_fixture.gd").apply(game.sim)
	game.sim.state["session"]={"player":[20,0.35,20],"truck":[10,0.35,20],"truck_yaw":0.4,"yaw":0.2,"pitch":-0.1,"driving":false,"deployed":false}
	check(game.sim.save_game(isolated),"title load fixture saves only to isolated test path")
	game.save_path=isolated;game._show_title();await process_frame
	check(not game.hud.title_view.buttons["continue"].disabled and game.hud.title_view.buttons["continue"].has_focus(),"saved title focuses available continue")
	game.hud.title_view.buttons["continue"].pressed.emit()
	await process_frame
	await physics_frame
	await physics_frame
	check(game.started and not game.title_scene.active,"continue exits title presentation")
	check(game.player.position.is_equal_approx(Vector3(20,0.35,20)) and game.truck.position.is_equal_approx(Vector3(10,0.35,20)) and is_equal_approx(game.truck.rotation.y,0.4),"title exit does not overwrite saved player or truck transform")
	check(game.sim.state.elapsed==0.0 and game.sim.state.fuel==60.0,"title navigation and load do not tick simulation")
	var after_hash:=FileAccess.get_sha256(formal) if FileAccess.file_exists(formal) else "absent"
	check(before_hash==after_hash,"title navigation never changes formal slot")
	summary["formal_save_before"]=before_hash;summary["formal_save_after"]=after_hash
	game.started=false;game.queue_free()
	await process_frame
	return summary

func function_source(code:String,symbol:String)->String:
	var begin=code.find("func "+symbol+"(")
	if begin<0:return "MISSING:"+symbol
	var end=code.find("\nfunc ",begin+1)
	return code.substr(begin,end-begin if end>=0 else -1).strip_edges()

func collision_inventory(world:Node,excluded:CollisionShape3D=null)->Dictionary:
	var result={}
	for node in world.find_children("*","CollisionShape3D",true,false):
		if node==excluded:continue
		var shape:Shape3D=node.shape
		var geometry:Variant=null
		if shape is BoxShape3D:geometry=shape.size
		elif shape is CapsuleShape3D:geometry=[shape.radius,shape.height]
		elif shape is CylinderShape3D:geometry=[shape.radius,shape.height]
		elif shape is SphereShape3D:geometry=shape.radius
		elif shape is ConcavePolygonShape3D:geometry=shape.get_faces()
		elif shape is ConvexPolygonShape3D:geometry=shape.points
		else:check(false,"unsupported collision shape in snapshot: "+shape.get_class())
		var body=node.get_parent() as CollisionObject3D
		var payload=var_to_bytes([shape.get_class(),geometry,node.global_transform,node.disabled,body.collision_layer if body else 0,body.collision_mask if body else 0])
		var hash_context=HashingContext.new()
		hash_context.start(HashingContext.HASH_SHA256)
		hash_context.update(payload)
		var signature=hash_context.finish().hex_encode()
		result[signature]=int(result.get(signature,0))+1
	return result

func inventory_count(inventory:Dictionary)->int:
	var count=0
	for value in inventory.values():count+=int(value)
	return count

func finish(summary:Dictionary)->void:
	summary["checks"]=checks
	summary["passed"]=checks-failures.size()
	summary["failures"]=failures
	var file=FileAccess.open("res://../evidence/art-contract-test.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(summary,"\t"))
	file.close()
	print("ART_CONTRACT_TEST: %d checks, %d failures"%[checks,failures.size()])
	for failure in failures:printerr(failure)
	quit(0 if failures.is_empty() else 1)
