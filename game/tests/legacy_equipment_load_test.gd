extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Narrow migration probe: actual _load, new equipment colliders and production
## _walk only. Explicit old-save positions; no GUI, formal saves or driving test.
var game
var checks:=0
var failures:Array[String]=[]
var samples:Array[Dictionary]=[]
var formal_path:=""
var formal_hash:=""
var test_save:=""
var main_hash:=""
var equipment_hash:=""
var truck_samples:Array[Dictionary]=[]

func _initialize()->void:
	_run.call_deferred()

func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("LEGACY_EQUIPMENT_LOAD: ",label)

func digest(path:String)->String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func key(code:int,pressed:bool)->void:
	var event:=InputEventKey.new()
	event.keycode=code;event.physical_keycode=code;event.pressed=pressed
	Input.parse_input_event(event);Input.flush_buffered_events()

func equipment_hits(foot:Vector3)->Array[String]:
	var capsule:=CapsuleShape3D.new()
	capsule.radius=0.33;capsule.height=1.8
	var query:=PhysicsShapeQueryParameters3D.new()
	query.shape=capsule
	query.transform=Transform3D(Basis.IDENTITY,foot+Vector3(0,0.9,0))
	query.margin=0.0;query.exclude=[game.player.get_rid(),game.truck.get_rid()]
	var result:Array[String]=[]
	for hit:Dictionary in game.get_world_3d().direct_space_state.intersect_shape(query,64):
		var collider=hit.collider
		if collider is Node and collider.has_meta("collision_role"):
			result.append(str(collider.get_meta("station_id",""))+":"+str(collider.get_meta("collision_role")))
	return result

func candidate_is_clear(foot:Vector3)->bool:
	var capsule:=CapsuleShape3D.new()
	capsule.radius=0.35;capsule.height=1.8
	var query:=PhysicsShapeQueryParameters3D.new()
	query.shape=capsule;query.transform=Transform3D(Basis.IDENTITY,foot+Vector3(0,0.9,0))
	query.margin=0.005;query.exclude=[game.player.get_rid(),game.truck.get_rid()]
	return game.get_world_3d().direct_space_state.intersect_shape(query,1).is_empty()

func truck_hits()->Array[String]:
	return truck_hits_at(game.truck.global_position,game.truck.global_rotation.y)

func truck_hits_at(origin:Vector3,rotation_y:float=0.0)->Array[String]:
	var query:=PhysicsShapeQueryParameters3D.new()
	var box:=BoxShape3D.new();box.size=Vector3(1.95,1.65,4.0)
	query.shape=box
	query.transform=Transform3D(Basis(Vector3.UP,rotation_y),origin)*Transform3D(Basis.IDENTITY,Vector3(0,0.825,0))
	query.margin=0.0;query.exclude=[game.player.get_rid(),game.truck.get_rid()]
	var result:Array[String]=[]
	for hit:Dictionary in game.get_world_3d().direct_space_state.intersect_shape(query,64):
		if hit.collider is Node and hit.collider.has_meta("collision_role"):
			result.append(str(hit.collider.get_meta("station_id",""))+":"+str(hit.collider.get_meta("collision_role")))
	return result

func progress_snapshot()->Dictionary:
	var value:Dictionary=game.sim.state.duplicate(true)
	value.erase("last_message")
	value.erase("session")
	# JSON loads numbers as floats; compare the persisted representation.
	return JSON.parse_string(JSON.stringify(value))

func nearby_clear_candidate(origin:Vector3)->Dictionary:
	# Probe only. Never moves the actor or edits production code. Test a small
	# local capsule-clear search with downward support, rather than base teleport.
	for radius:float in [0.75,1.5,2.25,3.0]:
		for angle:int in range(8):
			var p:=origin+Vector3(sin(angle*TAU/8),0,cos(angle*TAU/8))*radius
			var ray:=PhysicsRayQueryParameters3D.create(p+Vector3(0,1.0,0),p-Vector3(0,1.0,0))
			ray.exclude=[game.player.get_rid(),game.truck.get_rid()]
			var support:Dictionary=game.get_world_3d().direct_space_state.intersect_ray(ray)
			if support.is_empty() or support.normal.y<0.72:continue
			if absf(support.position.y-origin.y)>0.45:continue
			p.y=support.position.y+0.05
			if candidate_is_clear(p):return {"position":p,"distance_m":p.distance_to(origin)}
	return {}

func _run()->void:
	formal_path=ProjectSettings.globalize_path("res://../saves/slot1.json")
	formal_hash=digest(formal_path)
	main_hash=digest("res://scripts/main.gd");equipment_hash=digest("res://scripts/expedition_sites.gd")
	test_save=ProjectSettings.globalize_path("res://../evidence/legacy-equipment-load-v0111-slot.json")
	game=load("res://main.tscn").instantiate()
	root.add_child(game);game.save_path=""
	while not game.ready_world:await process_frame
	game.set_process(false);game.set_physics_process(false)
	game.verification=true;game.save_path=test_save;game.window_focused=true
	Engine.max_fps=0
	LegacyFixture.start_game(game)
	var cases:Array[Dictionary]=[
		{"id":"C_machine","site":"C","offset":Vector3(1,0.26,-9)},
		{"id":"A_parts_table","site":"A","offset":Vector3(3.5,0.26,-5.5)},
		{"id":"A_shelf_center","site":"A","offset":Vector3(-8,0.26,-9)},
		{"id":"A_shelf_crate","site":"A","offset":Vector3(-9.44,0.26,-9)},
		{"id":"B_compressor","site":"B","offset":Vector3(8,0.26,-8)},
		{"id":"C_pump","site":"C","offset":Vector3(-9,0.26,-5)},
		{"id":"B_hoist","site":"B","offset":Vector3(1,0.26,-7)}]
	for fixture:Dictionary in cases:
		await probe(fixture)
	for fixture:Dictionary in [cases[0],cases[2],cases[5]]:
		await probe_truck(fixture)
	check(digest(formal_path)==formal_hash,"formal slot1 unchanged")
	var output:={"method":"Query the seven original saved player positions and three saved truck positions before _load to prove equipment overlap. After deferred production load recovery, require clear equipment collision, bounded local relocation and unchanged gameplay state. Then production _walk at 60 physics Hz in four cardinal directions for at most four seconds each; three truck fixtures use real _drive forward/reverse/steering for at most six seconds. Positioned fixtures only; no native/performance claim.","checks":checks,"failures":failures,"samples":samples,"truck_samples":truck_samples,"formal_before":formal_hash,"formal_after":digest(formal_path),"main_sha256_start":main_hash,"main_sha256_end":digest("res://scripts/main.gd"),"equipment_sha256_start":equipment_hash,"equipment_sha256_end":digest("res://scripts/expedition_sites.gd")}
	var file:=FileAccess.open("res://../evidence/legacy-equipment-load-v0111.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(output,"\t"));file.close()
	print("LEGACY_EQUIPMENT_LOAD ",JSON.stringify({"checks":checks,"failures":failures,"report":"evidence/legacy-equipment-load-v0111.json"}))
	game.started=false;game.queue_free();quit(0 if failures.is_empty() else 1)

func probe(fixture:Dictionary)->void:
	var origin:Vector3=game.world.locations[fixture.site]+fixture.offset
	var case_result:={"id":fixture.id,"saved_foot":origin,"attempts":[],"escaped_directions":0}
	# _load already resolves equipment penetration after one physics frame. The
	# original precondition belongs at the saved position, before that recovery.
	var saved_hits:=equipment_hits(origin)
	case_result["saved_equipment_hits"]=saved_hits
	check(not saved_hits.is_empty(),"fixture starts inside new equipment: "+str(fixture.id))
	for direction:int in [KEY_W,KEY_S,KEY_A,KEY_D]:
		LegacyFixture.reset_sim(game.sim)
		game.sim.state["session"]={"player":[origin.x,origin.y,origin.z],"truck":[5,0.35,7],"truck_yaw":0.0,"yaw":0.0,"pitch":-0.06,"driving":false,"deployed":false}
		var before_load:=progress_snapshot()
		check(game.sim.save_game(test_save),"isolated legacy fixture save "+str(fixture.id))
		game._load()
		await physics_frame
		await physics_frame
		var loaded:Vector3=game.player.position
		var initial_hits:=equipment_hits(loaded)
		var relocated:=Vector2(loaded.x-origin.x,loaded.z-origin.z).length()
		check(initial_hits.is_empty(),"load resolves equipment collision: "+str(fixture.id)+" / "+OS.get_keycode_string(direction))
		check(relocated>0.01 and relocated<=3.01,"player recovery stays within 3m of saved position: "+str(fixture.id))
		check(progress_snapshot()==before_load,"player recovery preserves inventory and gameplay progress: "+str(fixture.id))
		if direction==KEY_W:
			case_result["initial_equipment_hits"]=initial_hits
			case_result["loaded_foot"]=loaded
			case_result["nearby_clear_candidate"]=nearby_clear_candidate(loaded)
			case_result["recovery_distance_m"]=relocated
		key(direction,true)
		var escaped:=false
		var ticks:=0
		var minimum_y:=loaded.y
		for tick:int in range(240):
			await physics_frame
			game._walk(1.0/60.0)
			ticks=tick+1
			minimum_y=minf(minimum_y,game.player.position.y)
			if equipment_hits(game.player.position).is_empty() and Vector2(game.player.position.x-loaded.x,game.player.position.z-loaded.z).length()>1.0:
				escaped=true
				break
		key(direction,false)
		var end:Vector3=game.player.position
		case_result.attempts.append({"key":OS.get_keycode_string(direction),"escaped":escaped,"ticks":ticks,"end":end,"horizontal_distance_m":Vector2(end.x-loaded.x,end.z-loaded.z).length(),"rise_m":end.y-loaded.y,"min_y":minimum_y,"final_equipment_hits":equipment_hits(end)})
		if escaped:case_result.escaped_directions+=1
	# A direction blocked by an ordinary wall is not itself a legacy-load defect.
	# A fixture with no cardinal escape is the narrow compatibility failure.
	if case_result.escaped_directions==0:
		game._load()
		await physics_frame
		await physics_frame
		key(KEY_W,true);key(KEY_SPACE,true)
		for tick:int in range(240):
			await physics_frame
			game._walk(1.0/60.0)
		key(KEY_W,false);key(KEY_SPACE,false)
		case_result["jump_escape"]={"end":game.player.position,"remaining_hits":equipment_hits(game.player.position),"horizontal_distance_m":Vector2(game.player.position.x-origin.x,game.player.position.z-origin.z).length()}
	check(case_result.escaped_directions>0,"at least one actual walk direction escapes "+str(fixture.id))
	samples.append(case_result)

func probe_truck(fixture:Dictionary)->void:
	var origin:Vector3=game.world.locations[fixture.site]+fixture.offset
	var result:={"id":fixture.id,"saved_truck":origin,"attempts":[],"escaped_directions":0}
	var saved_hits:=truck_hits_at(origin)
	result["saved_equipment_hits"]=saved_hits
	check(not saved_hits.is_empty(),"truck fixture starts inside new equipment: "+str(fixture.id))
	for keys:Array in [[KEY_W],[KEY_S],[KEY_W,KEY_D],[KEY_S,KEY_A]]:
		LegacyFixture.reset_sim(game.sim)
		game.sim.state["session"]={"player":[5,0.35,7],"truck":[origin.x,origin.y,origin.z],"truck_yaw":0.0,"yaw":0.0,"pitch":-0.06,"driving":true,"deployed":false}
		var before_load:=progress_snapshot()
		check(game.sim.save_game(test_save),"isolated truck fixture save "+str(fixture.id))
		game._load()
		await physics_frame
		await physics_frame
		var loaded:Vector3=game.truck.position
		var initial_hits:=truck_hits()
		var relocated:=Vector2(loaded.x-origin.x,loaded.z-origin.z).length()
		check(initial_hits.is_empty(),"load resolves truck equipment collision: "+str(fixture.id))
		check(relocated>0.01 and relocated<=6.01,"truck recovery stays within 6m of saved position: "+str(fixture.id))
		check(progress_snapshot()==before_load,"truck recovery preserves cargo and gameplay progress: "+str(fixture.id))
		if result.attempts.is_empty():
			result["loaded_truck"]=loaded;result["initial_equipment_hits"]=initial_hits
			result["recovery_distance_m"]=relocated
		for code:int in keys:key(code,true)
		var ticks:=0
		var escaped:=false
		for tick:int in range(360):
			await physics_frame
			game._drive(1.0/60.0)
			ticks=tick+1
			if truck_hits().is_empty() and Vector2(game.truck.position.x-loaded.x,game.truck.position.z-loaded.z).length()>2.0:
				escaped=true
				break
		for code:int in keys:key(code,false)
		result.attempts.append({"keys":keys,"escaped":escaped,"ticks":ticks,"end":game.truck.position,"horizontal_distance_m":Vector2(game.truck.position.x-loaded.x,game.truck.position.z-loaded.z).length(),"rise_m":game.truck.position.y-loaded.y,"final_hits":truck_hits(),"vehicle":game.sim.state.vehicle.duplicate(true)})
		if escaped:result.escaped_directions+=1
	check(result.escaped_directions>0,"at least one actual drive direction escapes "+str(fixture.id))
	truck_samples.append(result)
