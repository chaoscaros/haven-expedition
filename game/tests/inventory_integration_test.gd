extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Real inventory model/actions with isolated state; no OS input or player save.
var game
var checks:=0
var failures:Array[String]=[]
var save_hash:=""

func _initialize()->void:_run.call_deferred()
func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);push_error(label)
func item(model:Dictionary,id:String)->Dictionary:
	for entry in model.items:
		if entry.id==id:return entry
	return {}
func _run()->void:
	save_hash=FileAccess.get_sha256("res://../saves/slot1.json")
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	game.verification=true
	game.save_path=""
	while not game.ready_world:await process_frame
	game.set_process(false)
	game.set_physics_process(false)
	LegacyFixture.start_game(game)
	game.player.position=game.truck.position+Vector3(2,0,0)
	var before:Dictionary=game.sim.state.duplicate(true)
	var model:Dictionary=game._inventory_model()
	check(game.sim.state==before,"building inventory model is side-effect free")
	check(model.weight==3 and model.capacity==120,"starting load includes exactly 3kg reserved pack")
	check(not item(model,"food").actions[0].enabled,"full nutrition cannot consume supplies")
	check(not item(model,"repair_kit").actions[0].enabled,"healthy vehicle cannot consume kit")
	check(not item(model,"F").actions[0].enabled,"empty fuel item explains inability to refuel")
	check(item(model,"food").unit_weight==null and item(model,"food").weight_note.contains("3 kg"),"pack reserve is described without invented per-item weight")
	game.sim.state.upgrades.G2=true
	game.sim.state.cargo={"S":12,"M":4,"E":2,"P":6,"F":12.0}
	game.sim.state.cargo_unique=["machine"]
	for key in ["B","C"]:
		game.sim.state.sites[key].unique_taken=true
		game.sim.state.sites[key].prepared=true
	check(game.sim._valid_state(game.sim.state),"loaded inventory fixture satisfies real save invariants")
	model=game._inventory_model()
	var total:=3.0
	for entry in model.items:
		if entry.total_weight!=null:total+=float(entry.total_weight)
	check(is_equal_approx(total,game.sim.cargo_weight()),"displayed item masses plus pack reserve equal actual cargo mass")
	check(model.capacity==160 and item(model,"machine").quantity==1,"upgrade capacity and actual recovered equipment appear")
	for key in ["S","M","E","P","F"]:
		check(item(model,key).quantity==game.sim.state.cargo[key],"live cargo amount "+key)
		check(item(model,key).unit_weight==game.sim.balance.resources[key].kg,"balance weight "+key)
	game.player.position=game.truck.position+Vector3(10,0,0)
	game.sim.state.vehicle.mobility=20
	model=game._inventory_model()
	for id in ["F","repair_kit"]:check(not item(model,id).actions[0].enabled and not item(model,id).actions[0].reason.is_empty(),"distance reason visible for "+id)
	var fuel:float=game.sim.state.cargo.F
	var kits:int=game.sim.state.repair_kits
	game._on_action("portable_refuel",null)
	game._on_action("repair",null)
	check(game.sim.state.cargo.F==fuel and game.sim.state.repair_kits==kits,"actual callbacks also reject distant use without consuming")
	game.player.position=game.truck.position+Vector3(2,0,0)
	game.sim.state.stats.food=55
	game.sim.state.stats.water=80
	game._show_inventory()
	game._on_action("eat",null)
	model=game._inventory_model()
	check(game.sim.state.stats.food==85 and game.sim.state.stats.water==100 and item(model,"food").quantity==2,"eat updates real food/water and displayed count")
	game._on_action("repair",null)
	model=game._inventory_model()
	check(game.sim.state.vehicle.mobility==40 and item(model,"repair_kit").quantity==kits-1,"repair updates count and weakest vehicle condition")
	game.sim.state.fuel=79
	game._on_action("portable_refuel",null)
	check(game.sim.state.fuel==80 and is_equal_approx(game.sim.state.cargo.F,fuel-1),"partial fuel transfer uses actual tank shortfall")
	game._on_action("portable_refuel",null)
	check(is_equal_approx(game.sim.state.cargo.F,fuel-1) and not item(game._inventory_model(),"F").actions[0].enabled,"full tank repeated activation does not consume")
	game.sim.state.food_bundles=0
	game.sim.state.repair_kits=0
	model=game._inventory_model()
	check(not item(model,"food").actions[0].enabled and not item(model,"repair_kit").actions[0].enabled,"empty consumables remain explained and disabled")
	LegacyFixture.start_game(game)
	game.sim.state.cargo.S=115
	game.player.position=game.salvage_points.A_parts.position+Vector3(0,0.15,2.1)
	game.truck.position=game.world.locations.A+Vector3(0,0.4,10)
	game._show_loot("A","A_parts")
	check(game.hud.modal_kind=="loot","actual equipment remains accessible with new colliders")
	var loads:=0
	for child in game.hud.modal_rows.get_children():
		if child is Button and child.text.begins_with("装载"):
			loads+=1
			check(not child.disabled,"partially full cargo still allows fitting load")
			if child.text.contains("废金属"):check(child.text.contains("× 2"),"metal label shows actual two-unit capacity")
	check(loads==3,"all three material actions are present")
	game.truck.position+=Vector3(0,0,100)
	game._show_loot("A","A_parts")
	for child in game.hud.modal_rows.get_children():
		if child is Button and child.text.begins_with("装载"):check(child.disabled,"distant truck disables load in advance")
	check(FileAccess.get_sha256("res://../saves/slot1.json")==save_hash,"formal player save unchanged")
	game.started=false
	game.queue_free()
	await process_frame
	var report={"checks":checks,"failures":failures,"headless":true,"formal_save_unchanged":FileAccess.get_sha256("res://../saves/slot1.json")==save_hash}
	var file=FileAccess.open("res://../evidence/inventory-integration-v0111.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"));file.close()
	print("INVENTORY_INTEGRATION "+JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
