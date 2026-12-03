extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Pure deterministic transactions: no rendering, input capture or production saves.

const Simulation = preload("res://scripts/simulation.gd")
const Model = preload("res://scripts/caravan_model.gd")
var checks := 0
var failures: Array[String] = []
var fixture_dir := ""
var fixture_files: Array[String] = []

func _initialize() -> void:
	fixture_dir = "user://tests/caravan_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	_test_progression()
	_test_layout_identity()
	_test_capacity_and_atomicity()
	_test_rest_and_weather()
	_test_persistence()
	_test_invalid_saves()
	for path in fixture_files:
		for suffix in ["", ".bak", ".tmp", ".swap"]:
			if FileAccess.file_exists(path + suffix):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(fixture_dir))
	print("CARAVAN_MODEL_TEST: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures:
		printerr("FAIL: ", failure)
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)

func near(actual: float, expected: float, description: String) -> void:
	check(absf(actual - expected) < 0.0001, "%s (%.5f / %.5f)" % [description, actual, expected])

func snapshot(sim) -> Dictionary:
	var copy: Dictionary = sim.state.duplicate(true)
	copy.erase("last_message")
	return JSON.parse_string(JSON.stringify(copy))

func rich():
	var sim = LegacyFixture.new_sim()
	for resource in sim.MATERIALS:
		sim.state.materials[resource] = 10000
	return sim

func car(sim, id: int = 1) -> Dictionary:
	return Model.get_car(sim.state.caravan, id)

func fixture_path(label: String) -> String:
	var path := fixture_dir.path_join("%d_%s.json" % [fixture_files.size(), label])
	fixture_files.append(path)
	return path

func write_state(path: String, value: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	check(file != null, "fixture opens: " + path.get_file())
	if file != null:
		file.store_string(JSON.stringify({"schema_version":1,"state":value}))
		file.close()

func reject_unchanged(sim, command: String, payload: Dictionary, description: String) -> void:
	var before := snapshot(sim)
	check(not sim.caravan_action(command, payload).ok, description + " rejects")
	check(snapshot(sim) == before, description + " leaves all gameplay state intact")

func _test_progression() -> void:
	var sim = LegacyFixture.new_sim()
	check(Model.valid(sim.state.caravan) and sim.state.caravan.cars.is_empty(), "new game starts without silently gifted carriage")
	var before: Dictionary = sim.state.materials.duplicate()
	reject_unchanged(sim, "add", {}, "first shell must be explicitly claimed")
	check(sim.caravan_action("claim").ok and car(sim).floors == 1 and car(sim).attached, "free shell attaches at rear")
	check(sim.state.materials == before and sim.state.caravan.next_id == 2, "starter shell charges nothing and allocates one ID")
	reject_unchanged(sim, "claim", {}, "free shell cannot be claimed twice")
	reject_unchanged(sim, "add", {}, "insufficient materials cannot partially construct")
	check(sim.caravan_action("place", {"id":1,"floor":0,"slot":0,"kind":"bed"}).ok, "starter stock allows usable bed")
	check(sim.caravan_action("place", {"id":1,"floor":0,"slot":1,"kind":"locker"}).ok, "starter stock allows usable locker")
	near(sim.cargo_capacity(), 140, "starter locker adds capacity")
	sim = rich()
	check(sim.caravan_action("claim").ok, "rich fixture claims shell")
	before = sim.state.materials.duplicate()
	check(sim.caravan_action("add").ok and car(sim, 2).id == 2, "second complete carriage is independently identified")
	for resource in Model.CAR_COST:
		check(sim.state.materials[resource] == before[resource] - Model.CAR_COST[resource], "second carriage actual price: " + resource)
	before = sim.state.materials.duplicate()
	check(sim.caravan_action("floor", {"id":2}).ok and car(sim, 2).floors == 2 and car(sim).floors == 1, "adding second floor affects only selected carriage")
	for resource in Model.FLOOR_COST:
		check(sim.state.materials[resource] == before[resource] - Model.FLOOR_COST[resource], "floor actual price: " + resource)
	check(sim.caravan_action("floor", {"id":2}).ok and car(sim,2).floors == 3, "third floor is supported")
	reject_unchanged(sim, "floor", {"id":2}, "prototype floor cap enforced without paying")
	for i in range(2, Model.MAX_CARS):
		check(sim.caravan_action("add").ok, "additional carriage %d builds" % [i+1])
	check(Model.attached_cars(sim.state.caravan).size() == 8, "not limited to one rear carriage")
	reject_unchanged(sim, "add", {}, "prototype carriage cap enforced")
	check(sim._valid_state(sim.state), "max-capacity train remains saveable")

func _test_layout_identity() -> void:
	var sim = rich()
	check(sim.caravan_action("claim").ok and sim.caravan_action("add").ok and sim.caravan_action("add").ok, "three-car fixture")
	check(sim.caravan_action("floor", {"id":1}).ok, "layout fixture second floor")
	for entry in [[0,0,"bed"],[1,2,"desk"],[1,4,"lamp"],[-1,0,"awning"],[-1,1,"rack"]]:
		check(sim.caravan_action("place", {"id":1,"floor":entry[0],"slot":entry[1],"kind":entry[2]}).ok, "distinct floor/mount placement: " + str(entry))
	var layout: Array = car(sim).furniture.duplicate(true)
	var before_stock: Dictionary = sim.state.materials.duplicate()
	check(sim.caravan_action("backward", {"id":1}).ok and Model.attached_cars(sim.state.caravan)[1].id == 1, "reorder by stable ID")
	check(car(sim).furniture == layout and sim.state.materials == before_stock, "reorder keeps every floor and mount without charging")
	check(sim.caravan_action("detach", {"id":1}).ok and not car(sim).attached, "selected car can park at base")
	check(car(sim).furniture == layout, "detachment retains full layout")
	check(sim.caravan_action("attach", {"id":1}).ok and Model.attached_cars(sim.state.caravan)[2].id == 1, "reattach uses same ID at rear")
	check(car(sim).furniture == layout, "reattach does not regenerate furniture")
	check(sim.caravan_action("floor", {"id":1}).ok and car(sim).furniture == layout, "third floor preserves lower floors and exterior")
	check(sim.caravan_action("deploy", {"id":1,"value":true}).ok and car(sim).deployed, "deployment toggles independently")
	check(sim.caravan_action("deploy", {"id":1,"value":false}).ok and car(sim).furniture == layout, "stow retains multi-floor furnishings")
	before_stock = sim.state.materials.duplicate()
	check(sim.caravan_action("move", {"id":1,"floor":1,"slot":2,"to_floor":2,"to_slot":5}).ok, "can relocate an existing desk between floors")
	check(Model.furniture_at(car(sim),2,5).kind == "desk" and Model.furniture_at(car(sim),1,2).is_empty() and sim.state.materials == before_stock, "move neither duplicates desk nor charges")
	check(sim.caravan_action("remove", {"id":1,"floor":2,"slot":5}).ok, "remove actual furniture")
	for resource in Model.FURNITURE.desk.cost:
		check(sim.state.materials[resource] == before_stock[resource] + Model.FURNITURE.desk.cost[resource], "remove returns material: " + resource)
	reject_unchanged(sim, "remove", {"id":1,"floor":2,"slot":5}, "cannot refund same object twice")
	for spec in [[0,0,"lamp"],[3,0,"bed"],[-1,0,"bed"],[0,0,"rack"],[0,6,"bed"],[0,1,"invented"]]:
		reject_unchanged(sim, "place", {"id":1,"floor":spec[0],"slot":spec[1],"kind":spec[2]}, "invalid placement " + str(spec))
	sim.state.at_base = false
	for command in ["add","claim","floor","attach","detach","forward","backward","place","remove","move"]:
		reject_unchanged(sim, command, {"id":1,"floor":0,"slot":0,"kind":"bed"}, "field modification " + command)
	check(sim.caravan_action("deploy", {"id":1,"value":true}).ok, "existing carriage can deploy outside base")
	check(car(sim,2).deployed == false and car(sim,3).deployed == false, "deployment does not alter other cars")
	reject_unchanged(sim,"deploy",{"id":1,"value":1},"deployment requires a boolean")

func _test_capacity_and_atomicity() -> void:
	var sim = rich()
	check(sim.caravan_action("claim").ok and sim.caravan_action("add").ok, "capacity fixture two cars")
	check(sim.caravan_action("place", {"id":1,"floor":0,"slot":0,"kind":"locker"}).ok, "install first locker")
	check(sim.caravan_action("place", {"id":2,"floor":-1,"slot":0,"kind":"rack"}).ok, "install rear exterior rack")
	near(sim.cargo_capacity(),155,"both attached storage bonuses apply")
	sim.state.cargo.S = 150
	check(sim._valid_state(sim.state), "cargo beyond base capacity validates with installed storage")
	var path := fixture_path("expanded_capacity")
	check(sim.save_game(path),"expanded capacity can actually save")
	var resumed = LegacyFixture.new_sim()
	check(resumed.load_game(path) and resumed.state.cargo.S == 150,"expanded cargo survives disk round-trip")
	reject_unchanged(sim,"detach",{"id":1},"cannot detach capacity used by cargo")
	reject_unchanged(sim,"remove",{"id":1,"floor":0,"slot":0},"cannot refund occupied capacity")
	reject_unchanged(sim,"detach",{"id":2},"cannot detach occupied rack capacity")
	check(sim.caravan_action("backward", {"id":1}).ok and sim.state.cargo.S == 150, "reordering loaded train retains all cargo")
	check(sim.unload().ok and sim.state.cargo.S == 0,"normal unload remains functional with expanded cargo")
	check(sim.caravan_action("detach",{"id":1}).ok, "detach succeeds after unload")
	near(sim.cargo_capacity(),135,"detached locker is no longer truck capacity")
	check(sim.caravan_action("attach",{"id":1}).ok,"reattach locker")
	near(sim.cargo_capacity(),155,"reattach restores capacity once")
	reject_unchanged(sim,"attach",{"id":1},"reattaching connected car cannot duplicate bonus")

func _test_rest_and_weather() -> void:
	var sim = rich()
	check(sim.caravan_action("claim").ok, "rest fixture shell")
	sim.state.stats.energy = 30.0
	reject_unchanged(sim,"rest",{"id":1},"rest requires real installed bed")
	check(sim.caravan_action("place",{"id":1,"floor":0,"slot":0,"kind":"bed"}).ok, "install bed")
	sim.state.at_base = false
	sim.state.stats.health = 70.0
	sim.state.stats.warmth = 70.0
	sim.state.elapsed = 460.0
	var before := snapshot(sim)
	check(sim.caravan_action("rest",{"id":1}).ok,"can use bed during remote expedition")
	near(sim.state.elapsed,580.0,"rest advances 120 seconds across weather boundary")
	near(sim.state.fuel,float(before.fuel)-2.0,"heated field rest consumes fuel")
	near(sim.state.stats.energy,float(before.stats.energy)-1.2+25.0,"field rest restores energy after ordinary exhaustion")
	near(sim.state.stats.health,70.0,"vehicle bed grants no home health bonus")
	check(sim.state.food_bundles == before.food_bundles-1 and sim.state.stats.food < before.stats.food and sim.state.stats.water < before.stats.water,"rest consumes ration and normal hunger/thirst")
	sim.state.fuel = 0.0
	sim.state.stats.warmth = 50.0
	sim.state.elapsed = 480.0
	check(sim.caravan_action("rest",{"id":1}).ok,"bed works without fuel but is not a safe base")
	near(sim.state.stats.warmth,43.0,"unpowered bed retains only shelter cold reduction during storm")
	sim.state.food_bundles = 0
	reject_unchanged(sim,"rest",{"id":1},"bed cannot generate infinite energy without supplies")
	sim.state.at_base = true
	check(sim.caravan_action("detach",{"id":1}).ok,"detach bed car at base")
	sim.state.at_base = false
	sim.state.food_bundles = 1
	reject_unchanged(sim,"rest",{"id":1},"cannot remotely use a parked bed")
	reject_unchanged(sim,"deploy",{"id":1,"value":true},"cannot remotely deploy a parked car")

func _test_persistence() -> void:
	var old = LegacyFixture.new_sim()
	old.state.erase("caravan")
	var path := fixture_path("legacy")
	write_state(path, old.state)
	var loaded = LegacyFixture.new_sim()
	check(loaded.load_game(path),"schema1 legacy save loads")
	check(loaded.state.caravan == Model.empty_state(),"only absent caravan defaults to empty and unclaimed")
	check(loaded.caravan_action("claim").ok,"legacy player can claim starter without resetting main quest")
	var sim = rich()
	check(sim.caravan_action("claim").ok and sim.caravan_action("add").ok,"persistent fixture")
	check(sim.caravan_action("floor",{"id":2}).ok,"persistent second floor")
	check(sim.caravan_action("place",{"id":2,"floor":1,"slot":4,"kind":"bed"}).ok,"persistent furniture")
	check(sim.caravan_action("detach",{"id":1}).ok,"persistent parking")
	check(sim.caravan_action("deploy",{"id":2,"value":true}).ok,"persistent deployment")
	sim.state.session = {"player":[0,1,0],"truck":[5,0,7],"truck_yaw":0,"yaw":0,"pitch":0,"driving":false,"deployed":false,"caravan_occupant":{"id":2,"floor":1}}
	sim.state.session.caravan_poses = [{"id":1,"position":[-12.5,0.2,31.0],"yaw":-0.2},{"id":2,"position":[5.6,0.15,15.0],"yaw":0.4}]
	path = fixture_path("occupied_layout")
	var before := snapshot(sim)
	check(sim.save_game(path) and loaded.load_game(path),"occupied multi-floor layout disk round-trip")
	check(snapshot(loaded) == before,"IDs order all furniture mounted state and occupancy survive JSON")
	check(loaded.state.session.caravan_poses == before.session.caravan_poses,"curved attached and detached world poses survive disk round-trip")
	var legacy_poses: Dictionary = sim.state.duplicate(true)
	legacy_poses.session.erase("caravan_poses")
	check(sim._valid_state(legacy_poses),"pre-pose occupied legacy save remains valid")
	check(loaded.caravan_action("attach",{"id":1}).ok and loaded.caravan_action("forward",{"id":1}).ok,"loaded parked car can reconnect/reorder")
	check(JSON.parse_string(JSON.stringify(car(loaded,2).furniture)) == JSON.parse_string(JSON.stringify(car(sim,2).furniture)),"postload rearranging does not erase other car interiors")
	check(loaded.caravan_action("add").ok,"adding to loaded roster succeeds")
	check(not loaded.state.session.has("caravan_poses") and loaded._valid_state(loaded.state),"roster growth invalidates only stale poses and leaves model saveable for scene refresh")

func _test_invalid_saves() -> void:
	var source = rich()
	check(source.caravan_action("claim").ok,"invalid fixture shell")
	check(source.caravan_action("place",{"id":1,"floor":0,"slot":0,"kind":"bed"}).ok,"invalid fixture furniture")
	var corruptions: Array = []
	for invalid in [null, [], {}, {"cars":[],"next_id":1,"starter_claimed":true}]:
		var bad: Dictionary = source.state.duplicate(true)
		bad.caravan = invalid
		corruptions.append(bad)
	for edit in [["id",0],["id",1.5],["floors",0],["floors",4],["attached",1],["deployed",null],["furniture",{}]]:
		var bad: Dictionary = source.state.duplicate(true)
		bad.caravan.cars[0][edit[0]] = edit[1]
		corruptions.append(bad)
	for edit in [["floor",-1],["floor",1],["slot",-1],["slot",6],["slot",0.5],["kind","invented"]]:
		var bad: Dictionary = source.state.duplicate(true)
		bad.caravan.cars[0].furniture[0][edit[0]] = edit[1]
		corruptions.append(bad)
	var duplicate: Dictionary = source.state.duplicate(true)
	duplicate.caravan.cars[0].furniture.append(duplicate.caravan.cars[0].furniture[0].duplicate())
	corruptions.append(duplicate)
	duplicate = source.state.duplicate(true)
	duplicate.caravan.cars.append(duplicate.caravan.cars[0].duplicate(true))
	duplicate.caravan.next_id = 3
	corruptions.append(duplicate)
	for counter in [0,1,3,2.5,null]:
		var bad: Dictionary = source.state.duplicate(true)
		bad.caravan.next_id = counter
		corruptions.append(bad)
	for occupant in [null,{}, {"id":2,"floor":0}, {"id":1,"floor":1}, {"id":1,"floor":-1}, {"id":1,"floor":0.5}]:
		var bad: Dictionary = source.state.duplicate(true)
		bad.session = {"player":[0,1,0],"truck":[5,0,7],"truck_yaw":0,"yaw":0,"pitch":0,"driving":false,"deployed":false,"caravan_occupant":occupant}
		corruptions.append(bad)
	var driving: Dictionary = source.state.duplicate(true)
	driving.session = {"player":[0,1,0],"truck":[5,0,7],"truck_yaw":0,"yaw":0,"pitch":0,"driving":true,"deployed":false,"caravan_occupant":{"id":1,"floor":0}}
	corruptions.append(driving)
	for poses in [null, {}, [], [{"id":2,"position":[0,0,0],"yaw":0}], [{"id":1,"position":[0,0],"yaw":0}], [{"id":1,"position":[0,100001,0],"yaw":0}], [{"id":1,"position":[0,0,0],"yaw":null}], [{"id":1,"position":[0,0,0],"yaw":100001}], [{"id":1,"position":[0,0,0],"yaw":0,"extra":1}], [{"id":1,"position":[0,0,0],"yaw":0},{"id":1,"position":[0,0,0],"yaw":0}]]:
		var bad: Dictionary = source.state.duplicate(true)
		bad.session = {"player":[0,1,0],"truck":[5,0,7],"truck_yaw":0,"yaw":0,"pitch":0,"driving":false,"deployed":false,"caravan_poses":poses}
		corruptions.append(bad)
	var loaded = LegacyFixture.new_sim()
	var before := snapshot(loaded)
	for i in range(corruptions.size()):
		check(not source._valid_state(corruptions[i]),"invalid state rejects " + str(i))
		var path := fixture_path("invalid")
		write_state(path,corruptions[i])
		check(not loaded.load_game(path),"invalid save rejects " + str(i))
		check(snapshot(loaded) == before,"invalid load keeps active game " + str(i))
	var nonfinite: Dictionary = source.state.caravan.duplicate(true)
	nonfinite.cars[0].id = NAN
	check(not Model.valid(nonfinite),"NaN ID rejected without serialization")
	nonfinite = source.state.caravan.duplicate(true)
	nonfinite.cars[0].floors = INF
	check(not Model.valid(nonfinite),"infinite floor count rejected")
