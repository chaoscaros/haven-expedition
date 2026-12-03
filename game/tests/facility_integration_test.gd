extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Production main callbacks + actual physics queries with positioned fixtures.
## Work completion is stepped explicitly; this is not driving/native-render acceptance.
## Only the uniquely named user:// save below may be written.
const RACK_CELL := Vector2i(15,8)
const BENCH_CELL := Vector2i(20,8)
var game
var checks := 0
var failures: Array[String]=[]
var sections: Array[String]=[]
var test_save := ""
var formal_save := ""
var formal_hash := ""

func _initialize()->void:
	call_deferred("_run")

func _run()->void:
	test_save="user://tests/facility-integration-%d-%d/slot.json"%[OS.get_process_id(),Time.get_ticks_usec()]
	formal_save=ProjectSettings.globalize_path("res://../saves/slot1.json")
	formal_hash=hash_file(formal_save)
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	game.save_path=ProjectSettings.globalize_path(test_save)
	var deadline := Time.get_ticks_msec()+30000
	while not game.ready_world and Time.get_ticks_msec()<deadline: await process_frame
	check(game.ready_world,"actual main reaches ready_world")
	if not game.ready_world:
		await finish()
		return
	game.set_process(false)
	game.set_physics_process(false)
	game.verification=true
	Engine.max_fps=0
	await settle()
	for method in ["_facility_accessible","_show_facility","_start_facility_work","_facility_placement_error"]:
		check(game.has_method(method),"main exposes "+method)
		if not game.has_method(method):
			await finish()
			return
	await test_preview_and_final_placement()
	await test_structures_and_geometry()
	await test_interaction_and_cancellation()
	await test_completion_and_rechecks()
	await test_portable_refuel()
	await test_demolition_and_persistence()
	check(sections==["preview","geometry","interaction","completion","portable","persistence"],"all facility sections completed without script abort")
	check(hash_file(formal_save)==formal_hash,"formal slot1 hash remains unchanged")
	await finish()

func check(condition:bool,message:String)->void:
	checks+=1
	if not condition:
		failures.append(message)
		push_error("FACILITY_INTEGRATION: "+message)

func near(actual:float,expected:float,message:String,tolerance:float=0.0001)->void:
	check(absf(actual-expected)<=tolerance,"%s (%.5f vs %.5f)"%[message,actual,expected])

func hash_file(path:String)->String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func same_saved_data(actual:Variant,expected:Variant)->bool:
	# Godot's JSON parser restores numeric integers as floats. Compare persisted
	# values, not Dictionary's strict Variant types, while preserving all fields.
	return JSON.parse_string(JSON.stringify(actual))==JSON.parse_string(JSON.stringify(expected))

func settle()->void:
	await physics_frame
	await physics_frame
	await process_frame

func fresh()->void:
	LegacyFixture.start_game(game)
	game.sim.state.materials={"S":100,"M":20,"E":20,"P":100}
	game.sim.state.base_fuel=50.0
	game.sim.state.fuel=30.0
	game.player.position=Vector3(-3,0.35,18)
	game.truck.position=Vector3(5,0.35,7)
	game.window_focused=true
	game.fallback_keys.clear()
	game.last_at_base=true
	await settle()

func resources()->Dictionary:
	return {"materials":game.sim.state.materials.duplicate(true),"base_fuel":game.sim.state.base_fuel,"fuel":game.sim.state.fuel,"cargo":game.sim.state.cargo.duplicate(true),"vehicle":game.sim.state.vehicle.duplicate(true)}

func has_facility(kind:String)->bool:
	return game.sim.state.get("facilities",{}).has(kind)

func center(cell:Vector2i)->Vector3:
	return Vector3(cell.x*2,0,cell.y*2)

func facility_center(kind:String)->Vector3:
	var record: Dictionary=game.sim.state.facilities[kind]
	return Vector3(record.cell[0]*2,0,record.cell[1]*2)

func interaction_point(kind:String)->Vector3:
	var record: Dictionary=game.sim.state.facilities[kind]
	return facility_center(kind)+Basis(Vector3.UP,int(record.rotation)*PI/2)*Vector3(0,0.8,1.15)

func visual_for(kind:String):
	for node in game.find_children("*","Node3D",true,false):
		if node.get_meta("facility_kind","")==kind and node.has_method("debug_snapshot"): return node
	return null

func install(kind:String,cell:Vector2i,rotation:int=0)->void:
	game._on_action("facility_build",kind)
	game.build_cell=cell
	game.build_rotation=rotation
	game.build_valid=true
	game._place_building()
	await settle()
	check(has_facility(kind),"real placement installs "+kind)
	check(not game.build_mode,"successful one-per-kind placement exits preview")

func park_for(kind:String)->void:
	game._close_panel()
	game.driving=false
	game.player.collision_layer=1
	game.player.collision_mask=1
	var record: Dictionary=game.sim.state.facilities[kind]
	var orientation := Basis(Vector3.UP,int(record.rotation)*PI/2)
	game.player.position=facility_center(kind)+orientation*Vector3(0,0.35,2.4)
	game.truck.position=facility_center(kind)+orientation*Vector3(0,0.35,7)
	game.truck.rotation.y=int(record.rotation)*PI/2
	game.player.velocity=Vector3.ZERO
	game.truck.velocity=Vector3.ZERO
	game.speed=0
	game.sim.state.at_base=true
	game.player.reset_physics_interpolation()
	game.truck.reset_physics_interpolation()
	await settle()

func press_escape()->void:
	for pressed in [true,false]:
		var event := InputEventKey.new()
		event.keycode=KEY_ESCAPE
		event.physical_keycode=KEY_ESCAPE
		event.pressed=pressed
		root.push_input(event,true)
	await settle()

func blocker(position:Vector3,size:Vector3)->StaticBody3D:
	var body := StaticBody3D.new()
	var shape := BoxShape3D.new()
	shape.size=size
	var collision := CollisionShape3D.new()
	collision.shape=shape
	body.add_child(collision)
	game.add_child(body)
	body.position=position
	return body

func test_preview_and_final_placement()->void:
	await fresh()
	var before := resources()
	game._on_action("facility_build","fuel_rack")
	check(game.build_mode and not has_facility("fuel_rack"),"facility action starts preview without installing")
	check(resources()==before,"opening placement preview spends nothing")
	await press_escape()
	check(not game.build_mode and not game.pending_facility,"Escape fully cancels facility preview")
	check(resources()==before and not has_facility("fuel_rack"),"cancelled placement preserves all inventory")
	game._close_panel()
	game._on_action("facility_build","fuel_rack")
	game.build_cell=RACK_CELL
	game.build_rotation=0
	game.build_valid=true
	game.player.position=center(RACK_CELL)+Vector3(0,0.35,0)
	await settle()
	check(not game._facility_placement_error("fuel_rack",RACK_CELL,0).is_empty(),"player occupancy is reported by placement validation")
	game._place_building()
	check(not has_facility("fuel_rack") and resources()==before,"final click rejects stale green preview after player enters")
	game.player.position=Vector3(-3,0.35,18)
	game.truck.position=center(RACK_CELL)+Vector3(0,0.35,0)
	await settle()
	game.build_valid=true
	game._place_building()
	check(not has_facility("fuel_rack") and resources()==before,"final click also rejects newly occupied vehicle footprint")
	game.truck.position=Vector3(5,0.35,7)
	var obstacle := blocker(center(RACK_CELL)+Vector3(0,0.85,0),Vector3.ONE)
	await settle()
	game.build_valid=true
	game._place_building()
	check(not has_facility("fuel_rack") and resources()==before,"real collider obstruction rejects placement without charging")
	obstacle.queue_free()
	await settle()
	game._end_build()
	await install("fuel_rack",RACK_CELL,1)
	check(game.sim.state.facilities.fuel_rack.cell==[RACK_CELL.x,RACK_CELL.y] and game.sim.state.facilities.fuel_rack.rotation==1,"placement persists chosen grid and rotation")
	near(game.sim.state.materials.S,float(before.materials.S)-4,"rack placement pays exactly S4")
	near(game.sim.state.materials.P,float(before.materials.P)-4,"rack placement pays exactly P4")
	before=resources()
	game._on_action("facility_build","fuel_rack")
	game.build_cell=Vector2i(16,8)
	game.build_valid=true
	game._place_building()
	check(game.sim.state.facilities.size()==1 and resources()==before,"duplicate facility action cannot pay or create another rack")
	if game.build_mode: game._end_build()
	sections.append("preview")

func test_structures_and_geometry()->void:
	await fresh()
	check(game.sim.build_piece("floor",RACK_CELL,0).ok,"floor fixture builds")
	check(game.sim.build_piece("roof",RACK_CELL,0).ok,"roof fixture builds")
	game._sync_buildings()
	await settle()
	check(game._facility_placement_error("fuel_rack",RACK_CELL,0).is_empty(),"same-cell floor and roof allow free-standing facility")
	await install("fuel_rack",RACK_CELL,0)
	var visual=visual_for("fuel_rack")
	check(visual!=null,"placement creates an owned physical facility model")
	if visual!=null:
		check(visual.collision_body is StaticBody3D,"facility has actual static collision")
		var query := PhysicsRayQueryParameters3D.create(center(RACK_CELL)+Vector3(0,0.85,2),center(RACK_CELL)+Vector3(0,0.85,0))
		var hit: Dictionary=game.get_world_3d().direct_space_state.intersect_ray(query)
		check(not hit.is_empty() and hit.collider==visual.collision_body,"real horizontal ray hits facility body above its supporting floor")
	check(not game._facility_placement_error("service_bench",RACK_CELL,0).is_empty(),"different facility cannot occupy same cell")
	check(not game.sim.build_piece("post",RACK_CELL,0).ok,"later post placement cannot overlap existing facility")
	var adjacent := RACK_CELL+Vector2i(1,0)
	check(game._facility_placement_error("service_bench",adjacent,1).is_empty(),"adjacent non-overlapping rotated facility remains placeable")
	await fresh()
	check(game.sim.build_piece("post",BENCH_CELL,0).ok,"post obstruction fixture builds")
	game._sync_buildings()
	await settle()
	check(not game._facility_placement_error("service_bench",BENCH_CELL,0).is_empty(),"existing center post prevents facility installation")
	# Valid installed workshop ownership, deliberately between two grid centers.
	game.sim.state.upgrades.workshop=true
	game.sim.state.sites.C.unique_taken=true
	game.sim.state.sites.C.prepared=true
	game.sim.state.workshop_position=[33,0,4]
	game._sync_buildings()
	await settle()
	check(not game._facility_placement_error("fuel_rack",Vector2i(16,2),0).is_empty(),"workshop 2m reserved area is protected even without workshop collider")
	check(not game._facility_placement_error("fuel_rack",Vector2i(4,8),0).is_empty(),"facility placement respects base build-zone boundary")
	sections.append("geometry")

func test_interaction_and_cancellation()->void:
	await fresh()
	await install("fuel_rack",RACK_CELL,1)
	await park_for("fuel_rack")
	check(game._facility_accessible("fuel_rack"),"rotated facility interaction point is reachable")
	game._update_interaction()
	game._interact()
	check(game.hud.modal.visible and game.hud.modal_title.text.contains("燃料"),"real E interaction opens fuel rack panel")
	game._close_panel()
	var point := interaction_point("fuel_rack")
	var eye: Vector3=game.player.position+Vector3(0,1.5,0)
	var wall := blocker((eye+point)*0.5,Vector3(0.25,2.4,2))
	await settle()
	check(not game._facility_accessible("fuel_rack"),"wall between player and facility blocks E access")
	var before := resources()
	game._start_facility_work("fuel_rack")
	check(game.busy.is_empty() and resources()==before,"cannot start work through a wall")
	wall.queue_free()
	await settle()
	game.player.position=point+Vector3(0,0.35,8)
	await settle()
	check(not game._facility_accessible("fuel_rack"),"outside 4m range is inaccessible")
	await park_for("fuel_rack")
	game.truck.position=facility_center("fuel_rack")+Vector3(0,0.35,30)
	await settle()
	game._start_facility_work("fuel_rack")
	check(game.busy.is_empty() and resources()==before,"work requires vehicle within 12m")
	await park_for("fuel_rack")
	game._start_facility_work("fuel_rack")
	check(not game.busy.is_empty(),"reachable rack starts timed work")
	check(resources()==before,"starting eight-second work reserves no resources")
	game._update_work(3)
	await press_escape()
	check(game.busy.is_empty() and resources()==before,"Escape cancels partly completed work without transfer")
	await park_for("fuel_rack")
	game._start_facility_work("fuel_rack")
	game._update_work(3)
	game.player.position+=Vector3(20,0,0)
	await settle()
	game._update_work(0.1)
	check(game.busy.is_empty() and resources()==before,"leaving work area cancels without transfer")
	await park_for("fuel_rack")
	game._start_facility_work("fuel_rack")
	game._update_work(3)
	game.truck.position+=Vector3(30,0,0)
	await settle()
	game._update_work(0.1)
	check(game.busy.is_empty() and resources()==before,"vehicle departing during work cancels without transfer")
	sections.append("interaction")

func test_completion_and_rechecks()->void:
	await fresh()
	await install("fuel_rack",RACK_CELL)
	await install("service_bench",BENCH_CELL)
	await park_for("fuel_rack")
	var before := resources()
	game._start_facility_work("fuel_rack")
	game._update_work(7.9)
	check(not game.busy.is_empty() and resources()==before,"7.9 seconds cannot commit eight-second work")
	game._update_work(0.2)
	check(game.busy.is_empty(),"completed rack work clears busy state")
	near(game.sim.state.base_fuel,float(before.base_fuel)-20,"packing removes twenty fuel from base")
	near(game.sim.state.cargo.F,float(before.cargo.F)+20,"packing adds same fuel to cargo")
	near(game.sim.cargo_weight(),8,"packed twenty fuel consumes five kg plus tool reserve")
	before=resources()
	game._update_work(20)
	check(resources()==before,"repeated completion callback cannot transfer twice")
	await park_for("fuel_rack")
	game._start_facility_work("fuel_rack")
	game._update_work(7.9)
	game.sim.state.base_fuel=0.0
	before=resources()
	game._update_work(0.2)
	check(game.busy.is_empty() and resources()==before,"completion rechecks depleted base fuel atomically")
	game.sim.state.base_fuel=30.0
	game.sim.state.cargo.F=0.0
	await park_for("fuel_rack")
	game._start_facility_work("fuel_rack")
	game._update_work(7.9)
	game.sim.state.cargo.S=117
	before=resources()
	game._update_work(0.2)
	check(game.busy.is_empty() and resources()==before,"completion rechecks newly full cargo without overloading")
	game.sim.state.cargo.S=0
	game.sim.state.vehicle.power=70.0
	await park_for("service_bench")
	before=resources()
	game._start_facility_work("service_bench","power")
	check(not game.busy.is_empty() and resources()==before,"bench starts chosen-system work without charging early")
	game._update_work(8.1)
	near(game.sim.state.vehicle.power,80,"bench caps selected system at eighty")
	near(game.sim.state.vehicle.mobility,float(before.vehicle.mobility),"bench preserves other vehicle systems")
	near(game.sim.state.materials.S,float(before.materials.S)-1,"bench charges one scrap only on completion")
	near(game.sim.state.base_fuel,float(before.base_fuel)-1,"bench charges one base fuel only on completion")
	before=resources()
	game._update_work(20)
	game._start_facility_work("service_bench","power")
	game._update_work(8.1)
	check(resources()==before,"already-at-cap system cannot charge or heal again")
	game.sim.state.vehicle.mobility=35.0
	await park_for("service_bench")
	game._start_facility_work("service_bench","mobility")
	game._update_work(7.9)
	game.sim.state.materials.S=0
	before=resources()
	game._update_work(0.2)
	check(game.busy.is_empty() and resources()==before,"late material loss aborts bench atomically")
	sections.append("completion")

func test_portable_refuel()->void:
	await fresh()
	game.sim.state.fuel=60.0
	game.sim.state.cargo.F=10.0
	game.player.position=Vector3(30,0.35,16)
	game.truck.position=Vector3(30,0.35,23)
	await settle()
	var before := resources()
	game._on_action("portable_refuel",null)
	check(resources()==before,"portable refuel rejects player more than six metres from vehicle")
	game.truck.position=Vector3(30,0.35,21)
	await settle()
	game._on_action("portable_refuel",null)
	near(game.sim.state.fuel,70,"nearby portable refuel increases vehicle tank")
	near(game.sim.state.cargo.F,0,"portable refuel consumes carried fuel")
	near(game.sim.state.base_fuel,float(before.base_fuel),"portable action uses carried fuel even when player is at base")
	before=resources()
	game._on_action("portable_refuel",null)
	check(resources()==before,"empty carried fuel cannot silently switch to base stock")
	sections.append("portable")

func test_demolition_and_persistence()->void:
	await fresh()
	var initial_materials: Dictionary=game.sim.state.materials.duplicate(true)
	await install("fuel_rack",RACK_CELL,3)
	await install("service_bench",BENCH_CELL,1)
	await park_for("fuel_rack")
	game._start_facility_work("fuel_rack")
	game._update_work(8.1)
	var saved_facilities: Dictionary=game.sim.state.facilities.duplicate(true)
	var saved_resources := resources()
	game.verification=false
	var saved: bool=game._save(false)
	game.verification=true
	check(saved and FileAccess.file_exists(test_save),"main writes isolated save with both facilities")
	LegacyFixture.start_game(game)
	await settle()
	check(game.sim.state.facilities.is_empty() and visual_for("fuel_rack")==null,"new game clears facility state and entity")
	game._load()
	await settle()
	if not same_saved_data(game.sim.state.facilities,saved_facilities) or not same_saved_data(resources(),saved_resources):
		print("FACILITY_LOAD_DIAGNOSTIC "+JSON.stringify({"expected_facilities":saved_facilities,"actual_facilities":game.sim.state.facilities,"expected_resources":saved_resources,"actual_resources":resources()}))
	check(same_saved_data(game.sim.state.facilities,saved_facilities) and same_saved_data(resources(),saved_resources),"actual scene load restores facility cells, rotations and exact resources")
	check(visual_for("fuel_rack")!=null and visual_for("service_bench")!=null,"load recreates both physical entities")
	game._load()
	await settle()
	var count := 0
	for node in game.find_children("*","Node3D",true,false):
		if node.has_method("debug_snapshot") and node.has_meta("facility_kind"): count+=1
	check(count==2,"repeated load does not duplicate facility models")
	await park_for("fuel_rack")
	check(game._facility_accessible("fuel_rack"),"loaded rotated facility still has usable E interaction")
	var before := resources()
	game._on_action("facility_remove_confirm","fuel_rack")
	check(game.hud.modal.visible and has_facility("fuel_rack") and resources()==before,"central demolition confirmation itself is non-mutating")
	game._on_action("close",null)
	check(has_facility("fuel_rack") and resources()==before,"cancelling demolition preserves resources and entity")
	game._on_action("facility_remove_confirm","fuel_rack")
	game._on_action("facility_remove","fuel_rack")
	await settle()
	check(not has_facility("fuel_rack") and visual_for("fuel_rack")==null,"confirmed demolition removes state and model")
	near(game.sim.state.materials.S,float(before.materials.S)+4,"rack demolition refunds S4")
	near(game.sim.state.materials.P,float(before.materials.P)+4,"rack demolition refunds P4")
	near(game.sim.state.base_fuel,float(before.base_fuel),"demolition cannot refund already packed fuel")
	near(game.sim.state.cargo.F,float(before.cargo.F),"demolition preserves carried fuel")
	check(not game._facility_accessible("fuel_rack"),"demolished facility has no stale interaction")
	before=resources()
	game._on_action("facility_remove","fuel_rack")
	check(resources()==before,"repeated demolition cannot duplicate refund")
	game._on_action("facility_remove_confirm","service_bench")
	game._on_action("facility_remove","service_bench")
	await settle()
	if not same_saved_data(game.sim.state.materials,initial_materials):
		print("FACILITY_REFUND_DIAGNOSTIC "+JSON.stringify({"expected":initial_materials,"actual":game.sim.state.materials}))
	check(game.sim.state.facilities.is_empty() and same_saved_data(game.sim.state.materials,initial_materials),"both build-demolish cycles conserve construction material exactly")
	sections.append("persistence")

func finish()->void:
	if is_instance_valid(game):
		game.started=false
		game.queue_free()
		await process_frame
	print("FACILITY_INTEGRATION_TEST "+JSON.stringify({"checks":checks,"passed":checks-failures.size(),"failures":failures,"sections":sections,"test_save":test_save,"formal_save_unchanged":hash_file(formal_save)==formal_hash,"headless":true,"native_visual_review":false,"driving_test":false}))
	quit(0 if failures.is_empty() else 1)
