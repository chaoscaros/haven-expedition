extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Pure simulation contracts. Scene proximity, cancellable timers and placement input are separate tests.

const Simulation = preload("res://scripts/simulation.gd")
var checks := 0
var failures: Array[String] = []
var finished: Array[String] = []
var paths: Array[String] = []
var prefix := ""

func _initialize() -> void:
	prefix = "user://tests/facility_%d_%d_" % [OS.get_process_id(), Time.get_ticks_usec()]
	_test_placement()
	_test_fuel()
	_test_portable()
	_test_service()
	_test_persistence()
	_test_upgrade_route()
	check(finished == ["placement","fuel","portable","service","persistence","route"], "all sections reach their final assertion")
	for path in paths:
		for suffix in ["", ".bak", ".tmp", ".swap"]:
			if FileAccess.file_exists(path + suffix):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	print("FACILITY_SIMULATION_TEST: %d checks, %d failures; RefCounted settlement/placement/save contracts, no scene or real-save writes" % [checks, failures.size()])
	for failure in failures:
		printerr("FAIL: ", failure)
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)

func near(actual: float, expected: float, description: String) -> void:
	check(is_finite(actual) and absf(actual - expected) < 0.00001, "%s (%.7f / %.7f)" % [description, actual, expected])

func snapshot(sim) -> Dictionary:
	var value: Dictionary = sim.state.duplicate(true)
	value.erase("last_message")
	return value

func stocked():
	var sim = LegacyFixture.new_sim()
	for resource in ["S","M","E","P"]:
		check(sim.collect("A", resource, int(sim.state.sites.A.remaining[resource])).ok, "fixture uses actual recovered material: " + resource)
	check(sim.unload().ok, "fixture unloads recovered materials")
	return sim

func fuel_total(sim) -> float:
	return float(sim.state.fuel) + float(sim.state.base_fuel) + float(sim.state.cargo.F)

func new_path(label: String) -> String:
	var path := prefix + label + ".json"
	paths.append(path)
	return path

func write_state(path: String, state: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	check(file != null, "isolated fixture opens: " + path.get_file())
	if file != null:
		file.store_string(JSON.stringify({"schema_version":1,"state":state}))
		file.close()

func _test_placement() -> void:
	var sim = stocked()
	check(sim.state.facilities.is_empty() and not sim.has_facility("fuel_rack"), "new game has no facilities")
	var before: Dictionary = sim.state.duplicate(true)
	for cell in [Vector2i(5,-12),Vector2i(5,12),Vector2i(25,-12),Vector2i(25,12)]:
		check(sim.facility_placement_error("fuel_rack",cell,3).is_empty(), "facility zone includes corner " + str(cell))
	for cell in [Vector2i(4,0),Vector2i(26,0),Vector2i(5,-13),Vector2i(5,13)]:
		check(not sim.facility_placement_error("fuel_rack",cell,0).is_empty(), "facility zone rejects outside cell " + str(cell))
	for rotation in [-1,4]:
		check(not sim.facility_placement_error("fuel_rack",Vector2i(10,0),rotation).is_empty(), "facility rotation is bounded")
	check(not sim.facility_placement_error("unknown",Vector2i(10,0),0).is_empty(), "unknown facility rejected")
	check(sim.state == before, "all placement previews preserve full state including last message")
	check(sim.can_afford_facility("fuel_rack") and sim.can_afford_facility("service_bench"), "both known facility costs are affordable after A")
	check(not sim.can_afford_facility("unknown"), "unknown facility is not affordable")
	var materials: Dictionary = sim.state.materials.duplicate()
	check(sim.build_facility("fuel_rack",Vector2i(10,0),2).ok, "fuel rack builds")
	check(sim.has_facility("fuel_rack") and not sim.can_afford_facility("fuel_rack"), "installed facility cannot be purchased twice")
	check(sim.state.materials == {"S":materials.S-4,"M":materials.M,"E":materials.E,"P":materials.P-4}, "rack charges exactly S4 P4")
	check(sim.state.facilities.fuel_rack == {"cell":[10,0],"rotation":2}, "facility stores only its chosen grid pose")
	before = snapshot(sim)
	check(not sim.build_facility("fuel_rack",Vector2i(20,0)).ok and snapshot(sim) == before, "duplicate kind fails atomically")
	check(not sim.build_facility("service_bench",Vector2i(10,0)).ok and snapshot(sim) == before, "different facilities cannot share a cell")
	check(sim.build_facility("service_bench",Vector2i(11,0)).ok, "different adjacent facility is allowed")
	check(sim.state.materials == {"S":materials.S-8,"M":materials.M-1,"E":materials.E,"P":materials.P-8}, "combined facilities charge exact independent costs")
	check(sim.build_piece("floor",Vector2i(10,0)).ok and sim.build_piece("roof",Vector2i(10,0)).ok, "floor and roof can share a facility cell")
	before = snapshot(sim)
	check(not sim.build_piece("post",Vector2i(10,0)).ok and snapshot(sim) == before, "reverse post placement cannot overlap a facility")
	check(sim.remove_facility("service_bench").ok, "bench removes")
	var post: Dictionary = sim.build_piece("post",Vector2i(12,0))
	check(post.ok, "post fixture builds first")
	before = snapshot(sim)
	check(not sim.build_facility("service_bench",Vector2i(12,0)).ok and snapshot(sim) == before, "facility placement cannot overlap existing post")
	check(sim.remove_piece(int(post.id)).ok and sim.build_facility("service_bench",Vector2i(12,0)).ok, "removing post releases the cell")
	sim.state.at_base = false
	before = snapshot(sim)
	check(not sim.remove_facility("fuel_rack").ok and snapshot(sim) == before, "remote facility removal does not refund")
	check(not sim.build_facility("unknown",Vector2i(20,0)).ok and snapshot(sim) == before, "remote facility build changes no inventory")
	sim.state.at_base = true
	check(sim.remove_facility("fuel_rack").ok and sim.remove_facility("service_bench").ok, "both facility build costs are refundable")
	check(sim.state.materials == {"S":materials.S-1,"M":materials.M,"E":materials.E,"P":materials.P-2}, "removal refunds facilities without refunding unrelated floor and roof")
	before = snapshot(sim)
	check(not sim.remove_facility("fuel_rack").ok and snapshot(sim) == before, "repeated removal cannot mint materials")
	check(sim.build_facility("fuel_rack",Vector2i(13,1),1).ok, "removed facility can be placed elsewhere")
	var poor = LegacyFixture.new_sim()
	poor.state.materials = {"S":0,"M":0,"E":0,"P":0}
	before = poor.state.duplicate(true)
	check(poor.facility_placement_error("service_bench",Vector2i(10,0),0).is_empty(), "placement query ignores affordability")
	check(poor.state == before and not poor.can_afford_facility("service_bench"), "budget query and preview do not mutate state")
	check(not poor.build_facility("service_bench",Vector2i(10,0)).ok and snapshot(poor) == _without_message(before), "insufficient materials fail atomically")
	var workshop = stocked()
	check(workshop.prepare_site("C").ok and workshop.collect("C","unique").ok and workshop.unload().ok and workshop.craft("workshop").ok, "workshop fixture follows actual machine progression")
	workshop.state.workshop_position = [20.0,0.0,0.0]
	check(not workshop.facility_placement_error("fuel_rack",Vector2i(10,0),0).is_empty(), "facility cannot overlap actual workshop center")
	check(workshop.facility_placement_error("fuel_rack",Vector2i(11,0),0).is_empty(), "exact two metre workshop clearance is allowed")
	workshop.state.workshop_position = [20.0001,0.0,0.0]
	check(not workshop.facility_placement_error("fuel_rack",Vector2i(11,0),0).is_empty(), "less than two metre workshop clearance is rejected")
	finished.append("placement")

func _without_message(value: Dictionary) -> Dictionary:
	var copy := value.duplicate(true)
	copy.erase("last_message")
	return copy

func _test_fuel() -> void:
	var sim = LegacyFixture.new_sim()
	var before: Dictionary = snapshot(sim)
	check(not sim.pack_fuel().ok and snapshot(sim) == before, "fuel packing requires an installed rack")
	check(sim.build_facility("fuel_rack",Vector2i(10,0)).ok, "starting materials can construct rack without mandatory upgrades")
	var total := fuel_total(sim)
	var tank: float = sim.state.fuel
	var result: Dictionary = sim.pack_fuel()
	check(result.ok, "default fuel packing succeeds")
	near(result.transferred,20.0,"default transfer is twenty fuel")
	near(sim.state.cargo.F,20.0,"packed fuel enters cargo")
	near(sim.state.base_fuel,20.0,"packed fuel leaves base reserve")
	near(sim.state.fuel,tank,"packing does not silently refuel tank")
	near(sim.cargo_weight(),8.0,"twenty fuel weighs five kilograms plus reserved pack")
	near(fuel_total(sim),total,"packing strictly conserves fuel")
	near(sim.state.elapsed,0,"packing settlement has no hidden timer")
	for amount in [0.0,-1.0,NAN,INF,-INF]:
		before = snapshot(sim)
		check(not sim.pack_fuel(amount).ok and snapshot(sim) == before, "invalid packing amount is atomic")
	sim.state.at_base = false
	before = snapshot(sim)
	check(not sim.pack_fuel().ok and snapshot(sim) == before, "packing away from home cannot withdraw base fuel")
	sim.state.at_base = true
	check(sim.unload().ok, "packed fuel can be returned with ordinary unloading")
	near(fuel_total(sim),total,"pack and unload cannot duplicate fuel")
	sim.state.base_fuel = 2.5
	total = fuel_total(sim)
	result = sim.pack_fuel()
	near(result.transferred,2.5,"packing is limited by actual fractional base stock")
	near(fuel_total(sim),total,"partial stock transfer conserves fuel")
	before = snapshot(sim)
	check(not sim.pack_fuel().ok and snapshot(sim) == before, "empty base stock does not create cargo fuel")
	var heavy = LegacyFixture.new_sim()
	check(heavy.build_facility("fuel_rack",Vector2i(10,0)).ok, "capacity rack fixture")
	check(heavy.prepare_site("C").ok and heavy.collect("C","unique").ok, "capacity fixture carries actual machine")
	for spec in [["S",18],["M",5],["E",2]]:
		check(heavy.collect("C",spec[0],spec[1]).ok,"capacity fixture collects " + spec[0])
	near(heavy.cargo_weight(),119.5,"capacity fixture leaves half a kilogram")
	total = fuel_total(heavy)
	result = heavy.pack_fuel()
	near(result.transferred,2.0,"capacity limit permits only two fuel points")
	near(heavy.cargo_weight(),120.0,"packing fills capacity exactly without losing machine")
	near(fuel_total(heavy),total,"capacity-limited packing conserves fuel")
	before = snapshot(heavy)
	check(not heavy.pack_fuel().ok and snapshot(heavy) == before,"full cargo refuses additional fuel atomically")
	check(heavy.remove_facility("fuel_rack").ok,"loaded fuel rack can be dismantled")
	near(heavy.state.cargo.F,2.0,"dismantling does not erase already packed fuel")
	near(fuel_total(heavy),total,"dismantling cannot refund fuel again")
	var configured = LegacyFixture.new_sim()
	check(configured.build_facility("fuel_rack",Vector2i(10,0)).ok,"configured fuel mass fixture")
	configured.balance.resources.F.kg = 0.5
	check(configured.pack_fuel(0.125).ok,"fractional positive quantities are supported")
	near(configured.cargo_weight(),3.0625,"packing uses configured per-point fuel mass")
	finished.append("fuel")

func _test_portable() -> void:
	for at_base in [true,false]:
		var sim = LegacyFixture.new_sim()
		check(sim.collect("A","F",20).ok,"portable refuelling uses collected cargo")
		sim.state.at_base = at_base
		var reserve: float = sim.state.base_fuel
		var total := fuel_total(sim)
		var result: Dictionary = sim.refuel_portable()
		check(result.ok,"portable refuel works at base or away")
		near(result.transferred,20,"portable refuel transfers requested amount")
		near(sim.state.fuel,80,"portable refuel respects tank maximum")
		near(sim.state.cargo.F,0,"portable refuel consumes cargo source even at home")
		near(sim.state.base_fuel,reserve,"portable refuel never withdraws base stock")
		check(sim.state.at_base == at_base,"portable refuel preserves location context")
		near(fuel_total(sim),total,"portable refuel conserves all fuel")
		var before: Dictionary = snapshot(sim)
		check(not sim.refuel_portable().ok and snapshot(sim) == before,"full portable refuel does not consume more")
	var partial = LegacyFixture.new_sim()
	check(partial.collect("A","F",7).ok,"partial portable fixture")
	partial.state.fuel = 79.5
	var total := fuel_total(partial)
	near(partial.refuel_portable(20).transferred,0.5,"portable refuel caps fractional tank gap")
	near(partial.state.cargo.F,6.5,"unused portable fuel remains cargo")
	near(fuel_total(partial),total,"partial portable transfer conserves fuel")
	partial.state.fuel = 20.0
	total = fuel_total(partial)
	near(partial.refuel_portable(20).transferred,6.5,"portable refuel caps fractional cargo supply")
	near(fuel_total(partial),total,"stock-limited portable transfer conserves fuel")
	var before: Dictionary = snapshot(partial)
	check(not partial.refuel_portable().ok and snapshot(partial) == before,"empty cargo cannot borrow base fuel")
	for amount in [0.0,-1.0,NAN,INF,-INF]:
		check(not partial.refuel_portable(amount).ok and snapshot(partial) == before,"invalid portable amount is atomic")
	finished.append("portable")

func _test_service() -> void:
	var sim = stocked()
	sim.state.vehicle.power = 10.0
	var before: Dictionary = snapshot(sim)
	check(not sim.service_vehicle("power").ok and snapshot(sim) == before,"service requires installed bench")
	var material_before: Dictionary = sim.state.materials.duplicate()
	var fuel_before: float = sim.state.base_fuel
	check(sim.build_facility("service_bench",Vector2i(10,0),3).ok,"service bench builds")
	for target in [35.0,60.0,80.0]:
		check(sim.service_vehicle("power").ok,"damaged power system receives service")
		near(sim.state.vehicle.power,target,"service adds twenty-five but caps at eighty")
	near(sim.state.vehicle.mobility,100,"power service does not alter mobility")
	near(sim.state.vehicle.electrical,100,"power service does not alter electrical system")
	near(sim.state.materials.S,material_before.S-4-3,"three services charge three scrap beyond bench build")
	near(sim.state.base_fuel,fuel_before-3,"three services charge three base fuel")
	near(sim.state.fuel,60,"service does not draw vehicle tank fuel")
	near(sim.state.repair_kits,2,"service does not consume emergency repair kits")
	near(sim.state.elapsed,0,"service settlement has no hidden elapsed time")
	before = snapshot(sim)
	check(not sim.service_vehicle("power").ok and snapshot(sim) == before,"eighty-percent system is not charged again")
	check(not sim.service_vehicle("bogus").ok and snapshot(sim) == before,"unknown system fails atomically")
	check(sim.remove_facility("service_bench").ok,"used bench removes")
	check(sim.state.materials == {"S":material_before.S-3,"M":material_before.M,"E":material_before.E,"P":material_before.P},"bench removal refunds build only, never consumed service scrap")
	near(sim.state.base_fuel,fuel_before-3,"bench removal does not refund service fuel")
	check(sim.build_facility("service_bench",Vector2i(11,1)).ok,"used bench may be rebuilt")
	for system in ["mobility","electrical"]:
		sim.state.vehicle[system] = 79.5
		var result: Dictionary = sim.service_vehicle(system)
		check(result.ok,"service supports requested system " + system)
		near(result.restored,0.5,"service reports actual fractional restoration")
		near(sim.state.vehicle[system],80,"service cannot over-heal requested system")
	sim.state.vehicle.mobility = 40.0
	sim.state.at_base = false
	before = snapshot(sim)
	check(not sim.service_vehicle("mobility").ok and snapshot(sim) == before,"remote service fails atomically")
	sim.state.at_base = true
	sim.state.materials.S = 0
	before = snapshot(sim)
	check(not sim.service_vehicle("mobility").ok and snapshot(sim) == before,"missing scrap does not consume fuel")
	sim.state.materials.S = 2
	sim.state.base_fuel = 0.5
	before = snapshot(sim)
	check(not sim.service_vehicle("mobility").ok and snapshot(sim) == before,"missing fuel does not consume scrap")
	finished.append("service")

func _test_persistence() -> void:
	var sim = stocked()
	check(sim.build_facility("fuel_rack",Vector2i(5,-12),1).ok and sim.build_facility("service_bench",Vector2i(25,12),3).ok,"saved facilities use valid boundary poses")
	check(sim.pack_fuel(5.25).ok,"saved facility cargo can be fractional")
	var path := new_path("roundtrip")
	check(sim.save_game(path),"facility state saves with schema one")
	var restored = LegacyFixture.new_sim()
	check(restored.load_game(path),"facility state reloads")
	check(restored.has_facility("fuel_rack") and restored.has_facility("service_bench"),"both facility kinds persist")
	near(restored.state.facilities.fuel_rack.cell[0],5,"saved fuel rack x persists")
	near(restored.state.facilities.fuel_rack.cell[1],-12,"saved fuel rack z persists")
	near(restored.state.facilities.service_bench.rotation,3,"saved bench rotation persists")
	near(restored.state.cargo.F,5.25,"fractional reserved fuel persists")
	var before: Dictionary = snapshot(restored)
	check(not restored.build_facility("fuel_rack",Vector2i(10,0)).ok and snapshot(restored) == before,"reload cannot duplicate installed facility")
	var old = LegacyFixture.new_sim()
	check(old.build_piece("post",Vector2i(-100,20)).ok,"legacy construction bounds fixture remains accepted")
	old.state.erase("facilities")
	var old_path := new_path("legacy")
	write_state(old_path,old.state)
	var digest := FileAccess.get_sha256(old_path)
	check(restored.load_game(old_path) and restored.state.facilities.is_empty(),"missing legacy facilities migrate to empty dictionary")
	check(restored.state.buildings.size() == 1,"new facilities do not add restrictions to old construction records")
	check(FileAccess.get_sha256(old_path) == digest,"legacy migration does not rewrite source file")
	var fresh = LegacyFixture.new_sim()
	var invalid_values: Array = [
		null,[],false,1,"{}", {"unknown":{"cell":[10,0],"rotation":0}},
		{"fuel_rack":null},{"fuel_rack":[]},{"fuel_rack":{}},
		{"fuel_rack":{"cell":[10],"rotation":0}},
		{"fuel_rack":{"cell":[10,0,0],"rotation":0}},
		{"fuel_rack":{"cell":[4,0],"rotation":0}},
		{"fuel_rack":{"cell":[26,0],"rotation":0}},
		{"fuel_rack":{"cell":[10,-13],"rotation":0}},
		{"fuel_rack":{"cell":[10,13],"rotation":0}},
		{"fuel_rack":{"cell":[10.5,0],"rotation":0}},
		{"fuel_rack":{"cell":["10",0],"rotation":0}},
		{"fuel_rack":{"cell":[true,0],"rotation":0}},
		{"fuel_rack":{"cell":[10,0],"rotation":-1}},
		{"fuel_rack":{"cell":[10,0],"rotation":4}},
		{"fuel_rack":{"cell":[10,0],"rotation":0.5}},
		{"fuel_rack":{"cell":[10,0],"rotation":false}},
		{"fuel_rack":{"cell":[10,0],"rotation":0},"service_bench":{"cell":[10,0],"rotation":1}}
	]
	for invalid in invalid_values:
		var malformed: Dictionary = fresh.state.duplicate(true)
		malformed.facilities = invalid
		var invalid_path := new_path("invalid_%d" % checks)
		write_state(invalid_path,malformed)
		before = snapshot(restored)
		check(not restored.load_game(invalid_path),"malformed explicit facility state is rejected")
		check(snapshot(restored) == before,"failed facility load preserves live state")
	var overlap = LegacyFixture.new_sim()
	check(overlap.build_piece("post",Vector2i(10,0)).ok,"post-overlap save fixture")
	overlap.state.facilities = {"fuel_rack":{"cell":[10,0],"rotation":0}}
	check(not overlap._valid_state(overlap.state),"validator rejects facility/post overlap")
	var workshop = stocked()
	check(workshop.prepare_site("C").ok and workshop.collect("C","unique").ok and workshop.unload().ok and workshop.craft("workshop").ok,"workshop-overlap save fixture follows valid upgrade ownership")
	workshop.state.workshop_position = [20,0,0]
	workshop.state.facilities = {"fuel_rack":{"cell":[10,0],"rotation":0}}
	check(not workshop._valid_state(workshop.state),"validator rejects facility/workshop overlap")
	var valid_bytes := FileAccess.get_file_as_string(path)
	sim.state.facilities.fuel_rack.rotation = NAN
	check(not sim.save_game(path),"non-finite live facility rotation refuses save")
	check(FileAccess.get_file_as_string(path) == valid_bytes,"invalid facility state cannot overwrite valid save")
	var fallback_path := new_path("fallback")
	write_state(fallback_path,overlap.state)
	write_state(fallback_path + ".bak",old.state)
	check(restored.load_game(fallback_path) and restored.state.facilities.is_empty(),"invalid facility primary falls back to compatible old backup")
	check(restored.state.last_message.contains("备份"),"facility fallback is disclosed")
	finished.append("persistence")

func _test_upgrade_route() -> void:
	var sim = LegacyFixture.new_sim()
	for site in ["A","B","C"]:
		for resource in ["S","M","E","P","F"]:
			check(sim.collect(site,resource,int(sim.state.sites[site].remaining[resource])).ok,"facility route collects original reward: %s/%s" % [site,resource])
		check(sim.prepare_site(site).ok and sim.collect(site,"unique").ok,"facility route takes actual equipment: " + site)
		check(sim.unload().ok,"facility route returns home: " + site)
		check(sim.craft({"A":"G1","B":"G2","C":"workshop"}[site]).ok,"original upgrade remains affordable: " + site)
		if site == "A":
			check(sim.build_facility("fuel_rack",Vector2i(10,0)).ok,"first return can fund fuel rack after G1")
			check(sim.build_facility("service_bench",Vector2i(11,0)).ok,"first return can also fund service bench")
	check(sim.craft("G3").ok and sim.state.complete,"early facilities do not require recovery farming to finish original upgrade chain")
	check(sim.state.materials == {"S":6,"M":1,"E":1,"P":26},"early facilities subtract only S8 M1 P8 from original route ledger")
	near(sim.state.base_fuel,110,"building facilities does not change recovered fuel totals")
	check(sim.has_facility("fuel_rack") and sim.has_facility("service_bench"),"both facilities survive the full upgrade chain")
	finished.append("route")
