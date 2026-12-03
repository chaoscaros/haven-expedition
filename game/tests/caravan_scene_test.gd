extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Production callbacks and collision queries. Headless positioned fixtures only;
## not a human driving, visual-quality, performance or economic-balance verdict.
const Model = preload("res://scripts/caravan_model.gd")
var game
var checks := 0
var failures: Array[String] = []
var sections: Array[String] = []
var observations: Dictionary = {}
var paths: Array[String] = []
var formal_path := "res://../saves/slot1.json"
var formal_hash := ""

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		printerr("CARAVAN_SCENE_FAIL: ",message)

func near(actual: float, expected: float, message: String, tolerance: float = 0.001) -> void:
	check(absf(actual-expected) <= tolerance,"%s (%.4f / %.4f)" % [message,actual,expected])

func digest(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func snapshot() -> Dictionary:
	var value: Dictionary = game.sim.state.duplicate(true)
	value.erase("last_message")
	return JSON.parse_string(JSON.stringify(value))

func car(id: int) -> Dictionary:
	return Model.get_car(game.sim.state.caravan,id)

func command(name: String, args: Dictionary = {}) -> void:
	var payload := args.duplicate(true)
	payload.command = name
	game._caravan_command(payload)

func settle(frames: int = 3) -> void:
	for i in range(frames): await physics_frame

func stand(point: Vector3) -> void:
	game.driving = false
	game.speed = 0.0
	game.player.collision_layer = 1
	game.player.collision_mask = 1
	game.player.global_position = point
	game.player.velocity = Vector3.ZERO
	game.player.reset_physics_interpolation()
	game.truck.velocity = Vector3.ZERO
	game._close_panel()
	await settle()

func home() -> void:
	game.truck.global_position = Vector3(5,0.35,7)
	game.truck.rotation = Vector3.ZERO
	game.truck.reset_physics_interpolation()
	game._sync_caravan(true)
	await stand(Vector3(-3,0.35,18))
	game.sim.state.at_base = true

func new_path(label: String) -> String:
	var path := "user://tests/caravan_scene_%d_%d_%s.json" % [OS.get_process_id(),Time.get_ticks_usec(),label]
	paths.append(path)
	return ProjectSettings.globalize_path(path)

func _run() -> void:
	if DisplayServer.get_name() != "headless" or not OS.get_cmdline_user_args().has("--remote-preview"):
		printerr("CARAVAN_SCENE_TEST requires --headless and --remote-preview.")
		quit(2)
		return
	formal_hash = digest(formal_path)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec()+30000
	while not game.ready_world and Time.get_ticks_msec()<deadline: await process_frame
	check(game.ready_world,"production world becomes ready")
	if not game.ready_world:
		finish()
		return
	check(game.remote_preview and game.save_path.is_empty(),"preview starts without a formal save target")
	game.set_process(false)
	game.set_physics_process(false)
	game.verification = false
	game.save_path = new_path("roundtrip")
	game.window_focused = true
	LegacyFixture.start_game(game)
	await home()
	await _test_workshop_callbacks()
	if game.sim.state.caravan.cars.size() != 2 or not game.caravan_visual.cars.has(1):
		check(false,"carriage construction prerequisite; dependent scene checks cannot run")
		finish()
		return
	await _test_floors_and_pause()
	await _test_persistence()
	await _test_chain_and_obstacles()
	await _test_retreat()
	check(sections == ["workshop","floors_pause","persistence","chain_obstacles","retreat"],"all scenario sections complete")
	check(game.remote_look and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE,"all actions retain free remote pointer")
	finish()

func finish() -> void:
	check(digest(formal_path)==formal_hash,"formal save SHA256 remains unchanged")
	if is_instance_valid(game):
		game.started = false
		game.queue_free()
	for path in paths:
		for suffix in ["", ".bak", ".tmp", ".swap"]:
			if FileAccess.file_exists(path+suffix): DirAccess.remove_absolute(path+suffix)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-file="):
			var destination := arg.trim_prefix("--output-file=")
			if destination.is_absolute_path():
				var file := FileAccess.open(destination,FileAccess.WRITE)
				if file != null:
					file.store_string(JSON.stringify({"checks":checks,"failures":failures,"sections":sections,"observations":observations,"formal_save_unchanged":digest(formal_path)==formal_hash,"fixture":"headless production callbacks, positioned actors and fixed 60 Hz collision steps"},"\t"))
	print("CARAVAN_SCENE_TEST: %d checks, %d failures" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)

func _test_workshop_callbacks() -> void:
	var stock: Dictionary = game.sim.state.materials.duplicate()
	command("claim")
	check(game.sim.state.caravan.cars.size()==1,"real callback claims one starter carriage")
	check(game.sim.state.materials==stock,"starter shell does not spend new-player materials")
	if game.sim.state.caravan.cars.is_empty(): return
	var before := snapshot()
	command("claim")
	check(snapshot()==before,"repeat starter claim cannot clone a carriage")
	# Explicit fixture funding, not an assertion about campaign resource availability.
	for resource in ["S","M","E","P"]: game.sim.state.materials[resource]=200
	game.player.position=Vector3(130,0,80)
	before=snapshot()
	command("floor",{"id":1})
	check(snapshot()==before,"player away from base cannot remodel by stale callback")
	await home()
	game.truck.position=Vector3(130,0,80)
	before=snapshot()
	command("floor",{"id":1})
	check(snapshot()==before,"main vehicle away from base cannot be remotely remodeled")
	await home()
	game.speed=1.0
	before=snapshot()
	command("floor",{"id":1})
	check(snapshot()==before,"moving vehicle rejects structural change")
	game.speed=0.0
	command("floor",{"id":1})
	check(int(car(1).floors)==2,"first carriage gains a usable second floor")
	command("place",{"id":1,"floor":0,"slot":3,"kind":"bed"})
	command("place",{"id":1,"floor":1,"slot":0,"kind":"locker"})
	check(Model.has_furniture(car(1),"bed") and Model.has_furniture(car(1),"locker"),"furniture installs on distinct floors")
	near(game.sim.cargo_capacity(),140.0,"attached locker adds actual cargo capacity")
	command("add")
	check(game.sim.state.caravan.cars.size()==2,"second carriage appends behind first")
	var layout: Array = car(1).furniture.duplicate(true)
	command("forward",{"id":2})
	check(int(Model.attached_cars(game.sim.state.caravan)[0].id)==2,"real callback changes front-back order")
	check(car(1).furniture==layout,"reordering preserves furniture ownership and slots")
	command("backward",{"id":2})
	game.sim.state.cargo.S=130
	before=snapshot()
	command("remove",{"id":1,"floor":1,"slot":0})
	check(snapshot()==before,"removing a loaded-capacity locker is atomic and rejected")
	command("detach",{"id":1})
	check(snapshot()==before,"detaching a loaded-capacity carriage is atomic and rejected")
	game.sim.state.cargo.S=0
	command("detach",{"id":1})
	check(not car(1).attached and car(1).furniture==layout,"detaching preserves furnished carriage at base")
	await settle()
	check(game.caravan_visual.cars[1].body.position.distance_to(game.truck.position)>5.0,"detached carriage occupies a separate parking position")
	command("attach",{"id":1})
	command("forward",{"id":1})
	check(car(1).attached and car(1).furniture==layout,"reattaching restores original arrangement")
	check(Model.valid(game.sim.state.caravan),"callback transactions leave a valid saveable caravan")
	game._show_base()
	var nav_count: int = game.hud.base_view.navigation_buttons.size()
	check(nav_count>=6,"base services expose the caravan route")
	game._show_caravan(1,1,0)
	check(game.hud.modal.visible,"real carriage editor opens")
	for i in range(3): await process_frame
	var focused: Control = root.gui_get_focus_owner()
	check(focused is Button and str(focused.get_meta("command",""))=="caravan_select","carriage slot selection restores keyboard focus")
	if focused != null:
		var selected: Variant = focused.get_meta("payload",{})
		check(selected is Dictionary and int(selected.get("floor",-1))==1 and int(selected.get("slot",-1))==0,"focus remains on the selected floor and furniture slot")
		check(game.hud.modal.get_global_rect().intersects(focused.get_global_rect()),"focused installation slot remains within the visible modal")
	await home()
	sections.append("workshop")

func _test_floors_and_pause() -> void:
	var exterior: Vector3 = game.caravan_visual.exit_position(1)
	check(exterior.is_finite(),"carriage has a clear exterior exit")
	if not exterior.is_finite(): return
	await stand(exterior)
	game._caravan_travel(1,0)
	await settle()
	var inside: Dictionary = game.caravan_visual.inside_car(game.player.position)
	check(inside.get("car_id",0)==1 and inside.get("floor",-1)==0,"real entry callback reaches first floor")
	game._caravan_travel(1,1)
	await settle()
	inside=game.caravan_visual.inside_car(game.player.position)
	check(inside.get("car_id",0)==1 and inside.get("floor",-1)==1,"real lift callback reaches second floor")
	var start_y: float = game.player.position.y
	for i in range(60):
		game._walk(1.0/60.0)
		await physics_frame
	check(game.player.is_on_floor(),"second-floor collision supports the real player capsule")
	near(game.player.position.y,start_y,"second floor settles within safe landing clearance",0.28)
	# Walk one metre down the centre aisle; furniture must leave actual passage.
	game.yaw=game.caravan_visual.cars[1].body.rotation.y+PI
	game.fallback_keys[KEY_W]=true
	var start: Vector3 = game.player.position
	for i in range(18):
		game._walk(1.0/60.0)
		await physics_frame
	game.fallback_keys.clear()
	check(game.player.position.distance_to(start)>0.65,"furnished upper-floor aisle can be walked through")
	check(game.caravan_visual.inside_car(game.player.position).get("floor",-1)==1,"walking remains on the upper floor")
	check(game._sheltered_at(game.player.position+Vector3.UP*1.2),"carriage interior is recognized as weather shelter")
	command("deploy",{"id":1,"value":true})
	check(bool(car(1).deployed),"occupied carriage can request deployment safely")
	game._close_panel()
	game._physics_process(0.1)
	var expansion: float = game.caravan_visual.cars[1].expansion
	var elapsed: float = game.sim.state.elapsed
	game._show_pause()
	for i in range(10): game._physics_process(0.1)
	near(game.caravan_visual.cars[1].expansion,expansion,"pause freezes carriage expansion")
	near(game.sim.state.elapsed,elapsed,"pause freezes survival clock")
	game._close_panel()
	for i in range(15):
		game._physics_process(0.1)
		await physics_frame
	near(game.caravan_visual.cars[1].expansion,1.0,"carriage expansion reaches deployed state")
	command("deploy",{"id":1,"value":false})
	game._close_panel()
	for i in range(15):
		game._physics_process(0.1)
		await physics_frame
	near(game.caravan_visual.cars[1].expansion,0.0,"carriage stows without removing furniture")
	check(car(1).furniture.size()==2,"deployment preserves installed pieces")
	game._caravan_exit(1)
	await settle()
	check(game.caravan_visual.inside_car(game.player.position).is_empty(),"exit returns player outside all carriage interiors")
	await _test_gangway()
	sections.append("floors_pause")

func _test_gangway() -> void:
	await home()
	var first: Node3D = game.caravan_visual.cars[1].body
	await stand(first.to_global(Vector3(0,1.12,2.10)))
	for i in range(30):
		game._walk(1.0/60.0)
		await physics_frame
	game.yaw=first.global_rotation.y+PI
	game.fallback_keys[KEY_W]=true
	var start: Vector3 = game.player.position
	var min_y: float = start.y
	for i in range(54):
		game._walk(1.0/60.0)
		min_y=minf(min_y,game.player.position.y)
		await physics_frame
	game.fallback_keys.clear()
	check(game.player.position.distance_to(start)>2.7,"real player walks through the inter-carriage passage")
	check(game.caravan_visual.inside_car(game.player.position).get("car_id",0)==2,"connected first-floor doors lead into the next carriage")
	check(min_y>start.y-0.20,"gangway collision prevents falling between carriages")
	check(game.player.is_on_floor(),"player remains supported after crossing the connector")
	observations["gangway"]={"distance":game.player.position.distance_to(start),"floor_drop":start.y-min_y}
	game._caravan_exit(2)
	await settle()

func _test_persistence() -> void:
	await home()
	await stand(game.caravan_visual.exit_position(1))
	game._caravan_travel(1,1)
	await settle()
	check(game._save(false),"real save callback writes a carriage occupant fixture")
	var envelope = JSON.parse_string(FileAccess.get_file_as_string(game.save_path))
	check(envelope is Dictionary,"carriage fixture save is valid JSON")
	if not envelope is Dictionary: return
	var occupant: Dictionary = envelope.state.session.get("caravan_occupant",{})
	check(int(occupant.get("id",0))==1 and int(occupant.get("floor",-1))==1,"save binds the player to stable carriage and floor")
	var saved_layout: Dictionary = JSON.parse_string(JSON.stringify(game.sim.state.caravan))
	game.player.position=Vector3(40,0,40)
	game.truck.position=Vector3(40,0,40)
	game._sync_caravan(true)
	game._load()
	await settle(5)
	var inside: Dictionary = game.caravan_visual.inside_car(game.player.position)
	check(inside.get("car_id",0)==1 and inside.get("floor",-1)==1,"loading restores a supported upper-floor occupant")
	check(JSON.parse_string(JSON.stringify(game.sim.state.caravan))==saved_layout,"load restores order, floors and all furniture")
	var roundtrip: String = game.save_path
	# Syntactically valid but physically detached poses must not overwrite a live journey.
	var invalid_pose:Dictionary=envelope.duplicate(true)
	invalid_pose.state.session.caravan_poses[0].position[0]+=50.0
	var current_state:Dictionary=JSON.parse_string(JSON.stringify(game.sim.state))
	var current_poses:Array=game.caravan_visual.snapshot_poses()
	game.save_path=new_path("conflicting_pose")
	var rejected_file=FileAccess.open(game.save_path,FileAccess.WRITE)
	rejected_file.store_string(JSON.stringify(invalid_pose));rejected_file.close()
	var rejected_hash=FileAccess.get_sha256(game.save_path)
	game._load()
	await settle(7)
	check(JSON.parse_string(JSON.stringify(game.sim.state))==current_state,"physically invalid pose load rolls back all resources and layout")
	check(game.started and not game.load_scene_blocked,"valid previous journey remains available after rejected pose restore")
	check(game.hud.modal.visible,"rejected physical load leaves a visible paused explanation")
	check(FileAccess.get_sha256(game.save_path)==rejected_hash,"rejected physical load does not rewrite its source save")
	check(game.caravan_visual.snapshot_poses()==current_poses,"rejected load restores previous carriage world positions")
	game.save_path=roundtrip
	var legacy: Dictionary = envelope.duplicate(true)
	legacy.state.erase("caravan")
	legacy.state.session.erase("caravan_occupant")
	legacy.state.session.erase("caravan_poses")
	legacy.state.session.player=[-3.0,0.35,18.0]
	game.save_path=new_path("legacy")
	var file := FileAccess.open(game.save_path,FileAccess.WRITE)
	file.store_string(JSON.stringify(legacy));file.close()
	game._load()
	await settle(5)
	check(game.sim.state.caravan.cars.is_empty() and game.caravan_visual.cars.is_empty(),"legacy save loads an empty caravan and removes stale scene bodies")
	check(game.caravan_visual.actor_rids().is_empty(),"legacy empty caravan has no stale collider RIDs")
	check(game.caravan_visual._bridges.is_empty(),"legacy empty caravan has no stale connecting bridge references")
	game.save_path=roundtrip
	game._load()
	await settle(5)
	check(game.caravan_visual.cars.size()==2,"reload rebuilds both saved carriages")
	sections.append("persistence")

func wall(point: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name="CaravanTestObstacle"
	game.add_child(body)
	body.position=point
	var collision := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size=size
	collision.shape=box
	body.add_child(collision)
	return body

func _test_chain_and_obstacles() -> void:
	await home()
	var start: Vector3 = game.caravan_visual.cars[2].body.global_position
	var travelled := 0.0
	var accepted := 0
	for i in range(40):
		var previous: Vector3 = game.caravan_visual.cars[2].body.global_position
		game.truck.rotation.y+=0.004
		game.truck.global_position-=game.truck.global_basis.z*0.035
		if game.caravan_visual.step(1.0/60.0,2.1): accepted+=1
		var current: Vector3 = game.caravan_visual.cars[2].body.global_position
		check(current.is_finite() and current.distance_to(previous)<0.6,"chained follow stays continuous, sample %d"%i)
		travelled+=current.distance_to(previous)
		await physics_frame
	check(accepted>=30 and travelled>0.2,"two attached carriages follow a bounded turning trajectory")
	check(game.caravan_visual.cars[2].body.global_position.distance_to(start)>0.15,"rear carriage actually moves with the train")
	observations["follow"]={"accepted_steps":accepted,"samples":40,"rear_distance":travelled}
	# Saving a bend must retain each independent pose, not straighten through trees.
	var bent_poses: Dictionary = {}
	for id in [1,2]: bent_poses[id]=game.caravan_visual.cars[id].body.global_transform
	var bent_truck: Transform3D = game.truck.global_transform
	check(game._save(false),"curved convoy can be saved through production callback")
	game.truck.position=Vector3(40,0.35,40)
	game._sync_caravan(true)
	game._load()
	await settle(5)
	near(game.truck.position.distance_to(bent_truck.origin),0.0,"curved-convoy load restores main vehicle pose")
	for id in [1,2]:
		var restored: Transform3D = game.caravan_visual.cars[id].body.global_transform
		var original: Transform3D = bent_poses[id]
		near(restored.origin.distance_to(original.origin),0.0,"curved-convoy load preserves carriage %d world position"%id,0.02)
		near(absf(wrapf(restored.basis.get_euler().y-original.basis.get_euler().y,-PI,PI)),0.0,"curved-convoy load preserves carriage %d yaw"%id,0.005)
	await home()
	var body: Node3D = game.caravan_visual.cars[1].body
	var obstacle := wall(body.to_global(Vector3(2.03,2,0)),Vector3(0.20,1.6,1))
	await settle()
	check(not game.caravan_visual.can_deploy(1).is_empty(),"side obstacle blocks expanded clearance")
	await stand(game.caravan_visual.exit_position(1))
	var before := snapshot()
	command("deploy",{"id":1,"value":true})
	check(snapshot()==before,"blocked deployment does not mutate persistent state")
	obstacle.queue_free()
	await settle()
	# A new obstruction inside the next swept envelope must reject the whole step.
	body=game.caravan_visual.cars[1].body
	obstacle=wall(body.to_global(Vector3(0,2,0)),Vector3(0.35,1.0,0.35))
	await settle()
	var previous_truck: Transform3D = game.truck.global_transform
	game.truck.position.z-=0.1
	check(not game.caravan_visual.step(1.0/60.0,2.0),"physical obstacle rejects carriage movement")
	near(game.truck.position.distance_to(previous_truck.origin),0.0,"blocked trailer restores main vehicle pose")
	obstacle.queue_free()
	await settle()
	var count: int = game.caravan_visual.actor_rids().size()
	for i in range(6):
		game._sync_caravan()
		await settle()
	check(game.caravan_visual.actor_rids().size()==count,"repeated synchronization does not accumulate colliders")
	sections.append("chain_obstacles")

func _test_retreat() -> void:
	await home()
	var layout: Dictionary = JSON.parse_string(JSON.stringify(game.sim.state.caravan))
	game.truck.position=Vector3(-450,0.35,-580)
	game._sync_caravan(true)
	await stand(game.truck.position+Vector3(4,0,0))
	game.sim.state.at_base=false
	game.sim.state.cargo.S=4
	game._emergency_return()
	await settle(4)
	check(game.truck.position.distance_to(Vector3(5,0.5,7))<0.5,"emergency return moves main vehicle home")
	for id in [1,2]:
		check(game.caravan_visual.cars[id].body.position.distance_to(game.truck.position)<25,"carriage %d returns without map-length interpolation"%id)
	check(JSON.parse_string(JSON.stringify(game.sim.state.caravan))==layout,"retreat preserves carriage ownership, floors and furniture")
	check(game.sim.state.cargo.S==0 and game.sim.state.recovery_cache.cargo.S==4,"retreat still leaves loose cargo at recoverable cache")
	sections.append("retreat")
