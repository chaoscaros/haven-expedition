extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Pure simulation contracts; the scene owns proximity, work timers and cache markers.

const Simulation = preload("res://scripts/simulation.gd")
var checks := 0
var failures: Array[String] = []
var fixture_dir := ""
var fixture_files: Array[String] = []

func _initialize() -> void:
	fixture_dir = "user://tests/salvage_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	_test_selection()
	_test_loading_and_receipt()
	_test_retreat()
	_test_persistence()
	_test_invalid_saves()
	_test_objectives_and_repeatability()
	for path in fixture_files:
		for suffix in ["", ".bak", ".tmp", ".swap"]:
			if FileAccess.file_exists(path + suffix):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(fixture_dir))
	print("SALVAGE_PLAN_TEST: %d checks, %d failures" % [checks, failures.size()])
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
	# JSON loads numeric values as floats, while transactions can write integral
	# zeros/counters again. Compare the persisted representation on both sides;
	# raw nested Dictionary equality also compares those Variant type details.
	return JSON.parse_string(JSON.stringify(copy))

func fixture_path(label: String) -> String:
	var path := fixture_dir.path_join("%d_%s.json" % [fixture_files.size(), label])
	fixture_files.append(path)
	return path

func write_state(path: String, value: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	check(file != null, "fixture opens: " + path.get_file())
	if file != null:
		file.store_string(JSON.stringify({"schema_version":1, "state":value}))
		file.close()

func unlocked():
	var sim = LegacyFixture.new_sim()
	for site in ["A", "B", "C"]:
		check(sim.prepare_site(site).ok and sim.collect(site, "unique").ok and sim.unload().ok, "unlock via actual unique collection: " + site)
	return sim

func empty_cache() -> Dictionary:
	return {"cargo":{"S":0,"M":0,"E":0,"P":0,"F":0.0}, "unique":[], "position":[10.0,0.0,10.0]}

func _test_selection() -> void:
	var locked = LegacyFixture.new_sim()
	var before: Dictionary = snapshot(locked)
	for site in ["A", "B", "C", "invalid"]:
		check(not locked.salvage_offer(site).ok and not locked.select_salvage_plan(site).ok, "unavailable plan rejects: " + site)
	check(snapshot(locked) == before, "unavailable selection changes no gameplay state")
	check(locked.prepare_site("A").ok and not locked.salvage_offer("A").ok, "preparation alone does not unlock repeat collection")
	check(locked.collect("A", "unique").ok and locked.salvage_offer("A").ok, "actually moving device unlocks without requiring installed G1")
	var sim = unlocked()
	for spec in [["A",30.0,18],["B",15.0,24],["C",12.0,30]]:
		var offer: Dictionary = sim.salvage_offer(spec[0])
		check(offer.ok and offer.seconds == spec[2], "offer unlocked with prescribed duration: " + spec[0])
		near(offer.weight, spec[1], "offer real resource weight: " + spec[0])
		offer.reward.S = 999
		check(sim.salvage_offer(spec[0]).reward.S == 6, "caller cannot mutate global plan reward: " + spec[0])
	check(sim.select_salvage_plan("A").ok, "assign first plan")
	before = snapshot(sim)
	check(sim.select_salvage_plan("A").ok and snapshot(sim) == before, "same assigned plan does not issue another ID")
	sim.state.at_base = false
	before = snapshot(sim)
	check(not sim.select_salvage_plan("B").ok and not sim.cancel_salvage_plan().ok and snapshot(sim) == before, "selection and cancellation require base")
	sim.state.at_base = true
	check(sim.select_salvage_plan("B").ok and sim.state.salvage_plan.id == 2 and sim.state.next_salvage_id == 3, "switching assigned destination issues next ID")
	var stock: Dictionary = sim.state.materials.duplicate()
	check(sim.cancel_salvage_plan().ok and sim.state.salvage_plan.is_empty() and sim.state.materials == stock, "cancel before loading consumes no resources")
	check(not sim.cancel_salvage_plan().ok, "no active plan cannot cancel")
	sim.state.next_salvage_id = Simulation.MAX_SALVAGE_COUNTER
	before = snapshot(sim)
	check(not sim.select_salvage_plan("A").ok and snapshot(sim) == before, "counter limit cannot overflow by issuing a new plan")

func _test_loading_and_receipt() -> void:
	var sim = unlocked()
	var sites: Dictionary = sim.state.sites.duplicate(true)
	check(sim.select_salvage_plan("A").ok, "assign building material run")
	var before: Dictionary = snapshot(sim)
	check(not sim.load_salvage_plan("A").ok and snapshot(sim) == before, "base cannot manufacture a field package")
	sim.state.at_base = false
	check(not sim.load_salvage_plan("B").ok, "wrong destination cannot commit active plan")
	sim.state.cargo.S = 88
	before = snapshot(sim)
	check(not sim.load_salvage_plan("A").ok and snapshot(sim) == before, "overweight package rejects atomically")
	sim.state.cargo.S = 87
	check(sim.load_salvage_plan("A").ok, "whole package fits exact capacity")
	near(sim.cargo_weight(), 120.0, "sealed package contributes to actual cargo weight")
	check(sim.state.cargo.S == 87 and sim.state.cargo.P == 0, "package contents are not duplicated in loose cargo")
	before = snapshot(sim)
	check(not sim.load_salvage_plan("A").ok and not sim.collect("A", "S", 1).ok and snapshot(sim) == before, "repeat loading and ordinary cargo both respect loaded package")
	check(not sim.unload().ok and snapshot(sim) == before, "cannot unload away from base")
	sim.state.at_base = true
	before = snapshot(sim)
	check(not sim.cancel_salvage_plan().ok and not sim.select_salvage_plan("B").ok and snapshot(sim) == before, "loaded package cannot be cancelled or replaced")
	check(sim.preview_base_action("unload").ok and snapshot(sim) == before, "unload preview recognizes plan and remains read-only")
	var stock: Dictionary = sim.state.materials.duplicate()
	var receipt: Dictionary = sim.unload().receipt
	check(receipt.materials == {"S":93,"M":0,"E":0,"P":12}, "receipt contains loose cargo plus package exactly once")
	check(receipt.salvage.id == 1 and receipt.salvage.site == "A" and receipt.salvage.completed == 1, "receipt identifies completed plan")
	check(sim.state.materials.S == stock.S + 93 and sim.state.materials.P == stock.P + 12, "reward is actual deposited materials")
	check(sim.state.salvage_plan.is_empty() and sim.state.salvage_completed == 1, "completion clears active package atomically")
	near(sim.cargo_weight(), 3.0, "unloading removes sealed package weight")
	before = snapshot(sim)
	receipt.salvage.reward.S = 500
	var repeated: Dictionary = sim.unload().receipt
	check(not repeated.has("salvage") and repeated.materials.S == 0 and snapshot(sim) == before, "repeat unload and mutated receipt cannot duplicate rewards")
	check(sim.state.sites == sites, "repeat collection never changes original sites or unique flags")
	check(sim.select_salvage_plan("B").ok, "next independent run can start")
	sim.state.at_base = false
	check(sim.load_salvage_plan("B").ok, "package-only shipment loads")
	sim.state.at_base = true
	check(sim.preview_base_action("unload").ok, "package-only shipment enables unload action")
	sim.state.materials.S = 100000000
	before = snapshot(sim)
	check(not sim.unload().ok and snapshot(sim) == before, "material counter ceiling preserves whole shipment")

func _test_retreat() -> void:
	var sim = unlocked()
	check(sim.select_salvage_plan("A").ok, "retreat plan assigned")
	sim.state.at_base = false
	check(sim.load_salvage_plan("A").ok, "retreat plan loaded")
	var before: Dictionary = snapshot(sim)
	check(not sim.cache_salvage_plan().ok and snapshot(sim) == before, "package cannot disappear without a cache marker")
	sim.state.recovery_cache = empty_cache()
	check(sim.cache_salvage_plan().ok and sim.state.salvage_plan.phase == "cached", "retreat moves sealed package to existing cache")
	near(sim.cargo_weight(), 3.0, "cached package is no longer in vehicle")
	check(not sim.cache_salvage_plan().ok, "retreat cannot cache same package twice")
	sim.state.at_base = true
	before = snapshot(sim)
	check(not sim.cancel_salvage_plan().ok and not sim.select_salvage_plan("B").ok, "cached package cannot be silently discarded")
	check(not sim.unload().receipt.has("salvage") and snapshot(sim) == before, "base cannot settle a package still left in field")
	sim.state.cargo.S = 88
	before = snapshot(sim)
	check(not sim.recover_salvage_plan().ok and snapshot(sim) == before, "failed cache retrieval preserves package and cargo")
	sim.state.cargo.S = 87
	check(sim.recover_salvage_plan().ok and sim.state.salvage_plan.phase == "loaded", "package recovered at exact remaining capacity")
	near(sim.cargo_weight(), 120.0, "recovered package has same mass")
	check(not sim.recover_salvage_plan().ok, "same cache cannot produce second package")
	check(sim.state.has("recovery_cache"), "scene owns removal of marker after all cargo recovered")
	sim.state.erase("recovery_cache")
	check(sim.unload().receipt.has("salvage") and sim.state.salvage_completed == 1, "recovered shipment settles once")

func roundtrip(sim, phase: String) -> void:
	var path := fixture_path(phase)
	check(sim.save_game(path), "save phase: " + phase)
	var restored = LegacyFixture.new_sim()
	check(restored.load_game(path), "load phase: " + phase)
	check(snapshot(restored) == snapshot(sim), "phase data survives roundtrip: " + phase)
	near(restored.cargo_weight(), sim.cargo_weight(), "phase cargo weight survives roundtrip: " + phase)
	check(restored.objective_target() == sim.objective_target(), "phase target survives roundtrip: " + phase)

func _test_persistence() -> void:
	var sim = unlocked()
	var legacy: Dictionary = sim.state.duplicate(true)
	for key in ["salvage_plan", "salvage_completed", "next_salvage_id"]:
		legacy.erase(key)
	var path := fixture_path("legacy")
	write_state(path, legacy)
	var disk_before := FileAccess.get_file_as_string(path)
	check(sim.load_game(path), "old schema 1 save without salvage fields loads")
	check(sim.state.salvage_plan == {} and sim.state.salvage_completed == 0 and sim.state.next_salvage_id == 1, "only missing old fields receive defaults")
	check(FileAccess.get_file_as_string(path) == disk_before, "migration never rewrites original file")
	check(sim.select_salvage_plan("C").ok, "legacy save can choose new gameplay")
	roundtrip(sim, "assigned")
	sim.state.at_base = false
	check(sim.load_salvage_plan("C").ok, "persistence run loads")
	roundtrip(sim, "loaded")
	sim.state.recovery_cache = empty_cache()
	check(sim.cache_salvage_plan().ok, "persistence run cached")
	roundtrip(sim, "cached")
	check(sim.recover_salvage_plan().ok, "persistence run recovered")
	sim.state.erase("recovery_cache")
	sim.state.at_base = true
	check(sim.unload().ok, "persistence run settles")
	roundtrip(sim, "completed")
	path = fixture_path("completed_replay")
	check(sim.save_game(path), "save completed state for replay")
	var restored = LegacyFixture.new_sim()
	check(restored.load_game(path), "reload completed state for replay")
	var before: Dictionary = snapshot(restored)
	check(not restored.unload().receipt.has("salvage") and snapshot(restored) == before, "completed save cannot replay deposit")

func reject_save(sim, value: Dictionary, label: String) -> void:
	var path := fixture_path("invalid")
	write_state(path, value)
	var before: Dictionary = snapshot(sim)
	var disk_before := FileAccess.get_file_as_string(path)
	check(not sim._valid_state(value), "validator rejects " + label)
	check(not sim.load_game(path) and snapshot(sim) == before, "loading invalid save preserves live state: " + label)
	check(FileAccess.get_file_as_string(path) == disk_before, "invalid save not silently rewritten: " + label)

func _test_invalid_saves() -> void:
	var sim = unlocked()
	check(sim.select_salvage_plan("A").ok, "invalid save baseline assigned")
	for spec in [["salvage_plan",null],["salvage_plan",[]],["salvage_completed",null],["salvage_completed",-1],["salvage_completed",0.5],["salvage_completed",100000000],["next_salvage_id",0],["next_salvage_id",2.5],["next_salvage_id",100000001],["next_salvage_id",true]]:
		var bad: Dictionary = sim.state.duplicate(true)
		bad[spec[0]] = spec[1]
		reject_save(sim, bad, str(spec))
	for spec in [["id",0],["id",0.5],["id",2],["site","D"],["site",null],["phase","completed"],["phase",null]]:
		var bad: Dictionary = sim.state.duplicate(true)
		bad.salvage_plan[spec[0]] = spec[1]
		reject_save(sim, bad, "plan " + str(spec))
	var bad: Dictionary = sim.state.duplicate(true)
	bad.salvage_plan.reward = {"S":999}
	reject_save(sim, bad, "invented saved package contents")
	bad = sim.state.duplicate(true)
	bad.salvage_completed = 1
	reject_save(sim, bad, "completion counter overlaps active ID")
	bad = sim.state.duplicate(true)
	bad.salvage_plan.phase = "cached"
	reject_save(sim, bad, "cached package with no recovery marker")
	bad = sim.state.duplicate(true)
	bad.salvage_plan.phase = "loaded"
	bad.cargo.S = 88
	reject_save(sim, bad, "loaded package exceeds capacity even when loose cargo fits")
	var fresh = LegacyFixture.new_sim()
	bad = fresh.state.duplicate(true)
	bad.salvage_plan = {"id":1,"site":"A","phase":"assigned"}
	bad.next_salvage_id = 2
	reject_save(sim, bad, "locked station with invented assigned plan")

func _test_objectives_and_repeatability() -> void:
	var sim = unlocked()
	sim.state.materials = {"S":100,"M":100,"E":100,"P":100}
	for recipe in ["G1", "G2", "workshop", "G3"]:
		check(sim.craft(recipe).ok, "progress normally before repeated runs: " + recipe)
	check(sim.state.complete and sim.get_objective().contains("回收计划"), "completed main progression offers ongoing gameplay")
	var sites: Dictionary = sim.state.sites.duplicate(true)
	var fuel := float(sim.state.fuel)
	var base_fuel := float(sim.state.base_fuel)
	var stock: Dictionary = sim.state.materials.duplicate()
	for site in ["A", "B", "C", "A"]:
		check(sim.select_salvage_plan(site).ok and sim.objective_target() == site, "assigned plan guides to destination: " + site)
		sim.state.at_base = false
		check(sim.load_salvage_plan(site).ok and sim.objective_target() == "base", "loaded plan guides home: " + site)
		sim.state.at_base = true
		check(sim.unload().receipt.has("salvage"), "completed main progression still deposits repeat shipment: " + site)
	check(sim.state.salvage_completed == 4 and sim.state.next_salvage_id == 5, "four independent trips complete with monotonic IDs")
	check(sim.state.materials == {"S":stock.S+24,"M":stock.M+8,"E":stock.E+6,"P":stock.P+24}, "four trips conserve exactly declared real materials")
	check(sim.state.sites == sites, "repeated trips leave original loot and unique equipment untouched")
	near(sim.state.fuel, fuel, "settlement does not duplicate scene work fuel costs")
	near(sim.state.base_fuel, base_fuel, "repeat tasks mint no undeclared fuel reward")
	var needed = LegacyFixture.new_sim()
	check(needed.prepare_site("A").ok and needed.collect("A", "unique").ok and needed.unload().ok, "material objective owns actual core device")
	check(needed.get_objective().contains("还缺废金属2、机械件1") and needed.objective_target() == "recovery", "missing upgrade materials state exact shortage and reachable fallback")
	needed.state.recovery_pending = true
	check(needed.objective_target() == "base" and needed.get_objective().contains("自动入库"), "walking supply pickup guides return")
	var cached = LegacyFixture.new_sim()
	check(cached.prepare_site("A").ok and cached.collect("A", "unique").ok and cached.select_salvage_plan("A").ok, "cache objective starts with actual moved equipment and plan")
	cached.state.recovery_cache = empty_cache()
	cached.state.recovery_cache.unique = cached.state.cargo_unique.duplicate()
	cached.state.cargo_unique.clear()
	check(cached._valid_state(cached.state), "core cache fixture conserves unique device")
	check(cached.objective_target() == "cache" and cached.get_objective().contains("独特设备"), "core cache takes priority over assigned plan instead of pointing to emptied original station")
	var mixed = unlocked()
	mixed.state.recovery_cache = empty_cache()
	mixed.state.stored_unique.erase("machine")
	mixed.state.recovery_cache.unique.append("machine")
	check(mixed.select_salvage_plan("A").ok, "mixed cache scenario assigns building material trip")
	mixed.state.at_base = false
	check(mixed.load_salvage_plan("A").ok and mixed._valid_state(mixed.state), "mixed cache fixture has valid loaded package and cached machine")
	check(mixed.objective_target() == "base" and mixed.get_objective().contains("卸货"), "loaded package guides home before cached machine that cannot fit in remaining space")
	mixed.state.at_base = true
	check(mixed.unload().ok and mixed.objective_target() == "cache", "after package deposit cached core device becomes next destination")
