extends "res://tests/legacy_equipment_load_test.gd"
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Focused acceptance for asynchronous migration; original failures remain separate.
var report:Dictionary={}

func settled()->void:
	await process_frame
	for i in range(4):await physics_frame
	await process_frame

func state_without_message()->Dictionary:
	var state:Dictionary=JSON.parse_string(JSON.stringify(game.sim.state))
	state.erase("last_message")
	return state

func truck_penetrates_at(point:Vector3)->bool:
	var query:=PhysicsShapeQueryParameters3D.new()
	var shape:CollisionShape3D=game.truck.get_child(0)
	query.shape=shape.shape
	query.transform=Transform3D(game.truck.global_basis,point)*shape.transform
	query.margin=0.0;query.exclude=[game.truck.get_rid(),game.player.get_rid()]
	for hit:Dictionary in game.get_world_3d().direct_space_state.intersect_shape(query,64):
		if hit.collider is Node and hit.collider.has_meta("collision_role"):return true
	return false

func stage(player_pos:Vector3,truck_pos:Vector3,in_vehicle:bool=false,taken:bool=false)->Dictionary:
	LegacyFixture.reset_sim(game.sim)
	game.sim.state.materials.S=17;game.sim.state.cargo.S=3;game.sim.state.cargo.F=5.0
	game.sim.state.food_bundles=2;game.sim.state.repair_kits=1;game.sim.state.elapsed=412.0
	if taken:
		game.sim.state.sites.C.prepared=true;game.sim.state.sites.C.unique_taken=true
		game.sim.state.stored_unique.append("machine")
	game.sim.state["session"]={"player":[player_pos.x,player_pos.y,player_pos.z],"truck":[truck_pos.x,truck_pos.y,truck_pos.z],"truck_yaw":0.0,"yaw":0.0,"pitch":-0.06,"driving":in_vehicle,"deployed":false}
	check(game.sim.save_game(test_save),"isolated migration fixture saves valid state")
	var expected:=state_without_message()
	game._load()
	return expected

func _run()->void:
	formal_path=ProjectSettings.globalize_path("res://../saves/slot1.json");formal_hash=digest(formal_path)
	main_hash=digest("res://scripts/main.gd");equipment_hash=digest("res://scripts/expedition_sites.gd")
	test_save=ProjectSettings.globalize_path("res://../evidence/legacy-equipment-load-v0111-fixed-slot.json")
	game=load("res://main.tscn").instantiate();root.add_child(game);game.save_path=""
	while not game.ready_world:await process_frame
	game.set_process(false);game.set_physics_process(false)
	game.verification=true;game.save_path=test_save;game.window_focused=true;Engine.max_fps=0
	LegacyFixture.start_game(game);await settled()
	report={"player_cases":[],"truck_cases":[],"clearance_controls":[]}
	var fixtures:Array[Dictionary]=[
		{"id":"C_machine","site":"C","offset":Vector3(1,0.26,-9)},
		{"id":"A_parts_table","site":"A","offset":Vector3(3.5,0.26,-5.5)},
		{"id":"A_shelf_center","site":"A","offset":Vector3(-8,0.26,-9)},
		{"id":"A_shelf_crate","site":"A","offset":Vector3(-9.44,0.26,-9)},
		{"id":"B_compressor","site":"B","offset":Vector3(8,0.26,-8)},
		{"id":"C_pump","site":"C","offset":Vector3(-9,0.26,-5)},
		{"id":"B_hoist","site":"B","offset":Vector3(1,0.26,-7)}]
	for fixture:Dictionary in fixtures:await player_case(fixture)
	for fixture:Dictionary in [fixtures[0],fixtures[2],fixtures[5]]:await truck_case(fixture)
	await normal_and_removed()
	await clearance_controls()
	await generation_controls()
	check(digest(formal_path)==formal_hash,"formal slot1 remains unchanged")
	report.merge({"checks":checks,"failures":failures,"method":"Actual isolated _load plus deferred physics boundary. Explicit legacy positions; short actual _walk/_drive after relocation, no broad route or performance claim.","formal_before":formal_hash,"formal_after":digest(formal_path),"main_sha256_start":main_hash,"main_sha256_end":digest("res://scripts/main.gd"),"equipment_sha256_start":equipment_hash,"equipment_sha256_end":digest("res://scripts/expedition_sites.gd")})
	var file:=FileAccess.open("res://../evidence/legacy-equipment-load-v0111-fixed.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"));file.close()
	print("LEGACY_LOAD_REGRESSION ",JSON.stringify({"checks":checks,"failures":failures}))
	game.started=false;game.queue_free();quit(0 if failures.is_empty() else 1)

func player_case(fixture:Dictionary)->void:
	var origin:Vector3=game.world.locations[fixture.site]+fixture.offset
	var expected:=stage(origin,Vector3(5,0.35,7))
	await settled()
	var relocated:Vector3=game.player.position
	var moved:=Vector2(relocated.x-origin.x,relocated.z-origin.z).length()
	check(moved>0.1 and moved<=3.001,"player migration is local and nonzero: "+str(fixture.id))
	check(equipment_hits(relocated).is_empty(),"player is clear of new equipment: "+str(fixture.id))
	check(candidate_is_clear(relocated),"player full capsule clear of all obstacles: "+str(fixture.id))
	check(state_without_message()==expected,"player migration preserves all persisted state: "+str(fixture.id))
	var away:Vector3=(relocated-origin).normalized()
	game.yaw=atan2(-away.x,-away.z)
	key(KEY_W,true)
	for i in range(24):
		await physics_frame
		game._walk(1.0/60.0)
	key(KEY_W,false)
	var movement:=Vector2(game.player.position.x-relocated.x,game.player.position.z-relocated.z).length()
	check(movement>0.3,"normal walking works after migration: "+str(fixture.id))
	check(equipment_hits(game.player.position).is_empty(),"short walking remains outside equipment: "+str(fixture.id))
	report.player_cases.append({"id":fixture.id,"saved":origin,"relocated":relocated,"relocation_m":moved,"walk_m":movement,"walk_end":game.player.position})

func truck_case(fixture:Dictionary)->void:
	var origin:Vector3=game.world.locations[fixture.site]+fixture.offset
	var expected:=stage(Vector3(5,0.35,7),origin,true)
	await settled()
	var relocated:Vector3=game.truck.position
	var moved:=Vector2(relocated.x-origin.x,relocated.z-origin.z).length()
	check(moved>0.1 and moved<=6.001,"truck migration is local and nonzero: "+str(fixture.id))
	check(truck_hits().is_empty(),"truck actual box clear of new equipment: "+str(fixture.id))
	check(game.player.position.is_equal_approx(relocated+Vector3(0,0.4,0)),"driver position follows migrated truck: "+str(fixture.id))
	check(state_without_message()==expected,"truck migration preserves all persisted state: "+str(fixture.id))
	var direction:int=KEY_S if relocated.z>=origin.z else KEY_W
	key(direction,true)
	for i in range(18):
		await physics_frame
		game._drive(1.0/60.0)
	key(direction,false)
	var movement:=Vector2(game.truck.position.x-relocated.x,game.truck.position.z-relocated.z).length()
	check(movement>0.08,"normal driving works after migration: "+str(fixture.id))
	check(truck_hits().is_empty(),"short drive stays outside equipment: "+str(fixture.id))
	report.truck_cases.append({"id":fixture.id,"saved":origin,"relocated":relocated,"relocation_m":moved,"drive_m":movement,"drive_end":game.truck.position})

func normal_and_removed()->void:
	var player_pos:=Vector3(-3,0.35,18)
	var truck_pos:=Vector3(5,0.35,7)
	var expected:=stage(player_pos,truck_pos)
	await settled()
	check(game.player.position==player_pos and game.truck.position==truck_pos,"ordinary clear save positions remain exactly unchanged")
	check(state_without_message()==expected,"ordinary load preserves persisted values")
	var removed_pos:Vector3=game.world.locations.C+Vector3(1,0.26,-9)
	expected=stage(removed_pos,truck_pos,false,true)
	await settled()
	check(equipment_hits(removed_pos).is_empty(),"removed machine collision is actually disabled before resolution")
	check(game.player.position==removed_pos,"removed machine does not trigger false relocation")
	check(state_without_message()==expected,"taken equipment and stored unique remain unchanged")
	report["normal_and_removed"]={"ordinary_player":player_pos,"ordinary_truck":truck_pos,"taken_machine_foot":game.player.position}

func clearance_controls()->void:
	for gap:float in [0.005,0.025]:
		var foot:Vector3=game.world.locations.A+Vector3(-8,0.07,-9+0.81+0.33+gap)
		stage(foot,Vector3(5,0.35,7))
		# Query independent zero-margin capsule at the exact saved position, even
		# after the asynchronous migration has had time to move the live actor.
		await settled()
		check(equipment_hits(foot).is_empty(),"player clearance fixture has no actual penetration at gap "+str(gap))
		check(game.player.position.is_equal_approx(foot),"nonpenetrating player is not moved at gap "+str(gap))
		report.clearance_controls.append({"actor":"player","gap_m":gap,"saved":foot,"after":game.player.position,"displacement_m":foot.distance_to(game.player.position)})
		var parked:Vector3=game.world.locations.A+Vector3(-8,0.07,-9+0.81+2.0+gap)
		stage(Vector3(5,0.35,7),parked,true)
		await settled()
		check(not truck_penetrates_at(parked),"truck clearance fixture has no actual penetration at gap "+str(gap))
		check(game.truck.position.is_equal_approx(parked),"nonpenetrating truck is not moved at gap "+str(gap))
		report.clearance_controls.append({"actor":"truck","gap_m":gap,"saved":parked,"after":game.truck.position,"displacement_m":parked.distance_to(game.truck.position)})

func generation_controls()->void:
	var overlap:Vector3=game.world.locations.A+Vector3(-8,0.26,-9)
	stage(overlap,Vector3(5,0.35,7))
	stage(overlap+Vector3(-1.44,0,0),Vector3(5,0.35,7))
	LegacyFixture.start_game(game)
	var fresh_player:Vector3=game.player.position
	var fresh_truck:Vector3=game.truck.position
	var fresh_state:=state_without_message()
	await settled()
	check(game.player.position==fresh_player and game.truck.position==fresh_truck,"load-load-new cancels both old migration continuations")
	check(state_without_message()==fresh_state,"obsolete migration never mutates new-game state")
	stage(overlap,Vector3(5,0.35,7))
	var latest:=Vector3(-1,0.35,19)
	var expected:=stage(latest,Vector3(5,0.35,7))
	await settled()
	check(game.player.position==latest,"rapid load-load keeps latest clear player position")
	check(state_without_message()==expected,"rapid load-load keeps latest persistent state")
