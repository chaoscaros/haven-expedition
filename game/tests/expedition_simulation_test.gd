extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## RefCounted contract tests. Real work timers/cancellation belong to main's integration tests.

const Simulation = preload("res://scripts/simulation.gd")
var checks := 0
var failures: Array[String] = []
var fixture_dir := ""
var fixture_files: Array[String] = []

func _initialize() -> void:
	fixture_dir = "user://tests/expedition_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	_test_preparation()
	_test_capacity()
	_test_receipt()
	_test_persistence()
	_test_progression()
	_test_objectives()
	for path in fixture_files:
		for suffix in ["", ".bak", ".tmp", ".swap"]:
			if FileAccess.file_exists(path + suffix):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(fixture_dir))
	print("EXPEDITION_SIMULATION_TEST: %d checks, %d failures" % [checks, failures.size()])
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
	return copy

func fixture_path(label: String) -> String:
	var path := fixture_dir.path_join(label + ".json")
	fixture_files.append(path)
	return path

func write_state(path: String, value: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	check(file != null, "fixture file opens: " + path.get_file())
	if file != null:
		file.store_string(JSON.stringify({"schema_version":1, "state":value}))
		file.close()

func legacy_state(sim) -> Dictionary:
	var copy: Dictionary = sim.state.duplicate(true)
	for site in copy.sites.values():
		site.erase("prepared")
	return copy

func _test_preparation() -> void:
	var sim = LegacyFixture.new_sim()
	for id in ["A", "B", "C"]:
		check(sim.state.sites[id].prepared == false and not sim.site_prepared(id), "new site is not prepared: " + id)
		var before: Dictionary = snapshot(sim)
		check(not sim.collect(id, "unique").ok, "unique loading requires dismantling: " + id)
		check(snapshot(sim) == before, "unprepared rejection preserves all resources: " + id)
		check(sim.collect(id, "E", 1).ok, "ordinary material needs no dismantling: " + id)
	var before_unknown: Dictionary = snapshot(sim)
	check(not sim.site_prepared("unknown") and not sim.prepare_site("unknown").ok, "unknown preparation rejected")
	check(snapshot(sim) == before_unknown, "unknown site cannot mutate state")
	sim.tick(30.0, {"at_base":false, "working":true, "heated":false, "severe":false})
	check(not sim.site_prepared("A"), "time passing alone does not commit scene work")
	var before: Dictionary = snapshot(sim)
	check(sim.prepare_site("A").ok, "preparation commits explicitly")
	var expected: Dictionary = before.duplicate(true)
	expected.sites.A.prepared = true
	check(snapshot(sim) == expected, "prepare changes only the preparation flag, no resource/time/fuel cost")
	check(not sim.state.sites.A.unique_taken and sim.state.cargo_unique.is_empty(), "prepared device remains at site")
	check(sim.prepare_site("A").ok and snapshot(sim) == expected, "repeat preparation is idempotent")
	check(sim.collect("A", "unique").ok, "prepared device loads")
	var loaded: Dictionary = snapshot(sim)
	check(sim.prepare_site("A").ok and snapshot(sim) == loaded, "preparing taken device does not respawn it")
	check(not sim.collect("A", "unique").ok and snapshot(sim) == loaded, "taken device cannot load twice")

func _test_capacity() -> void:
	var sim = LegacyFixture.new_sim()
	check(sim.prepare_site("C").ok, "manual machine preparation needs no vehicle upgrade")
	for spec in [["S",18], ["M",5], ["E",4]]:
		check(sim.collect("C", spec[0], spec[1]).ok, "capacity setup material " + spec[0])
	var before: Dictionary = snapshot(sim)
	check(not sim.collect("C", "unique").ok, "machine exceeds capacity by half a kilogram")
	check(snapshot(sim) == before, "overweight machine preserves prepared state, remaining loot and ownership")
	check(sim.unload().ok and sim.collect("C", "unique").ok, "prepared machine remains loadable after unloading excess")
	near(sim.cargo_weight(), 93.0, "manual machine includes reserved expedition pack")
	near(sim.state.elapsed, 0.0, "settlement never advances scene loading timer")
	var exact = LegacyFixture.new_sim()
	check(exact.prepare_site("C").ok, "prepare exact-capacity machine")
	for spec in [["S",18], ["M",5], ["E",3]]:
		check(exact.collect("C", spec[0], spec[1]).ok, "exact-capacity material " + spec[0])
	check(exact.collect("C", "unique").ok, "manual machine plus selected materials fits")
	near(exact.cargo_weight(), 120.0, "manual route preserves exact 120 kilogram budget")
	var leftovers := {"S":0,"M":0,"E":1,"P":8,"F":30}
	for resource in leftovers:
		near(exact.state.sites.C.remaining[resource], leftovers[resource], "uncollected cargo remains at C: " + resource)

func _test_receipt() -> void:
	var sim = LegacyFixture.new_sim()
	check(sim.prepare_site("A").ok and sim.collect("A", "unique").ok, "receipt unique setup")
	for spec in [["S",3], ["M",2], ["E",1], ["P",2], ["F",9]]:
		check(sim.collect("A", spec[0], spec[1]).ok, "receipt resource setup " + spec[0])
	sim.state.at_base = false
	check(sim.refuel(2.5).ok, "cargo fuel may be fractional after field refuelling")
	var away: Dictionary = snapshot(sim)
	var failed: Dictionary = sim.unload()
	check(not failed.ok and not failed.has("receipt") and snapshot(sim) == away, "away unload fails atomically without a success receipt")
	sim.state.at_base = true
	var receipt: Dictionary = sim.unload().receipt
	check(receipt.materials == {"S":3,"M":2,"E":1,"P":2}, "receipt contains this shipment, not total stored stock")
	near(receipt.F, 6.5, "receipt preserves fractional fuel")
	check(receipt.unique == ["winch_drum"], "receipt snapshots the unloaded unique device")
	check(sim.state.materials == {"S":9,"M":3,"E":2,"P":6}, "unload adds exact material quantities")
	near(sim.state.base_fuel, 46.5, "unload adds exact remaining fuel")
	near(sim.cargo_weight(), 3.0, "unload empties cargo but retains pack reservation")
	check(sim.craft("G1").ok and receipt.unique == ["winch_drum"], "later crafting cannot change the receipt snapshot")
	var after: Dictionary = snapshot(sim)
	receipt.materials.S = 999
	receipt.unique.append("machine")
	check(snapshot(sim) == after, "UI changes to receipt cannot mutate simulation inventory")
	var empty: Dictionary = sim.unload().receipt
	check(empty == {"materials":{"S":0,"M":0,"E":0,"P":0},"F":0.0,"unique":[]}, "repeat unload returns a zero receipt")
	check(snapshot(sim) == after, "repeat unload does not duplicate rewards")

func _test_persistence() -> void:
	var sim = LegacyFixture.new_sim()
	var legacy_fresh := fixture_path("legacy_fresh")
	write_state(legacy_fresh, legacy_state(sim))
	var disk_before := FileAccess.get_file_as_string(legacy_fresh)
	check(sim.load_game(legacy_fresh), "schema 1 save without preparation loads")
	for id in ["A", "B", "C"]:
		check(sim.state.sites[id].prepared == false, "legacy untaken site migrates unprepared: " + id)
	check(FileAccess.get_file_as_string(legacy_fresh) == disk_before, "migration does not overwrite the source save")
	check(sim.prepare_site("A").ok, "prepare before roundtrip")
	var prepared_path := fixture_path("prepared")
	check(sim.save_game(prepared_path), "prepared state saves")
	var restored = LegacyFixture.new_sim()
	check(restored.load_game(prepared_path) and restored.site_prepared("A"), "prepared state survives reload before loading")
	check(not restored.state.sites.A.unique_taken, "prepared save does not manufacture loaded cargo")
	check(restored.collect("A", "unique").ok, "prepared save allows loading")
	var legacy_taken := fixture_path("legacy_taken")
	write_state(legacy_taken, legacy_state(restored))
	check(restored.load_game(legacy_taken) and restored.site_prepared("A"), "legacy taken device migrates prepared")
	var taken: Dictionary = snapshot(restored)
	check(not restored.collect("A", "unique").ok and snapshot(restored) == taken, "legacy migration cannot duplicate an already owned device")
	check(restored.collect("A", "S", 2).ok and restored.collect("A", "M", 1).ok, "legacy upgrade materials setup")
	check(restored.unload().ok and restored.craft("G1").ok, "legacy owned device still installs normally")
	var legacy_installed := fixture_path("legacy_installed")
	write_state(legacy_installed, legacy_state(restored))
	check(restored.load_game(legacy_installed) and restored.site_prepared("A") and restored.state.upgrades.G1, "installed legacy upgrade and preparation migrate together")
	check(not restored.collect("A", "unique").ok, "legacy installed device cannot respawn")
	var valid: Dictionary = restored.state.duplicate(true)
	for bad_value in [null, 0, 1, "true", [], {}]:
		var invalid: Dictionary = valid.duplicate(true)
		invalid.sites.B.prepared = bad_value
		var path := fixture_path("bad_type_%d" % checks)
		write_state(path, invalid)
		var before: Dictionary = snapshot(restored)
		check(not restored.load_game(path), "explicit non-boolean preparation is rejected: " + str(bad_value))
		check(snapshot(restored) == before, "malformed preparation keeps live progress")
	var inconsistent: Dictionary = valid.duplicate(true)
	inconsistent.sites.A.prepared = false
	var inconsistent_path := fixture_path("taken_unprepared")
	write_state(inconsistent_path, inconsistent)
	check(not restored.load_game(inconsistent_path), "taken device cannot explicitly claim unprepared state")
	var backup_path := fixture_path("backup_migration")
	write_state(backup_path, inconsistent)
	write_state(backup_path + ".bak", legacy_state(restored))
	check(restored.load_game(backup_path) and restored.site_prepared("A"), "invalid prepared primary falls back to compatible legacy backup")
	check(restored.state.last_message.contains("备份"), "fallback is disclosed")
	var valid_path := fixture_path("protect_save")
	check(restored.save_game(valid_path), "valid prepared data writes safe save")
	var valid_bytes := FileAccess.get_file_as_string(valid_path)
	restored.state.sites.B.prepared = "false"
	check(not restored.save_game(valid_path), "malformed live preparation cannot be saved")
	check(FileAccess.get_file_as_string(valid_path) == valid_bytes, "invalid preparation cannot overwrite old save")

func _test_progression() -> void:
	var sim = LegacyFixture.new_sim()
	for id in ["A", "B", "C"]:
		for resource in Simulation.RESOURCES:
			check(sim.collect(id, resource, int(sim.state.sites[id].remaining[resource])).ok, "site resource total unchanged: %s/%s" % [id, resource])
		check(not sim.collect(id, "unique").ok, "route requires on-site preparation: " + id)
		check(sim.prepare_site(id).ok and sim.collect(id, "unique").ok, "route device prepared and loaded: " + id)
		check(sim.unload().receipt.unique.size() == 1, "route unload receipts one new device: " + id)
		check(sim.craft({"A":"G1","B":"G2","C":"workshop"}[id]).ok, "route upgrade uses unchanged costs: " + id)
	check(sim.craft("G3").ok and sim.state.complete, "all vehicle upgrades and workshop complete")
	check(sim.state.materials == {"S":14,"M":2,"E":1,"P":34}, "complete route preserves original material ledger without optional building")
	near(sim.state.base_fuel, 110.0, "complete route preserves original fuel rewards")
	var path := fixture_path("complete")
	check(sim.save_game(path), "complete expedition saves")
	var restored = LegacyFixture.new_sim()
	check(restored.load_game(path) and restored.state.complete, "complete expedition reloads")
	var before: Dictionary = snapshot(restored)
	for id in ["A", "B", "C"]:
		check(restored.prepare_site(id).ok and not restored.collect(id, "unique").ok, "completed site is idempotent after reload: " + id)
	check(snapshot(restored) == before, "reload and repeat preparation cannot mint resources")

func _test_objectives() -> void:
	for spec in [["A","G1"],["B","G2"]]:
		var sim = LegacyFixture.new_sim()
		check(sim.prepare_site(spec[0]).ok and sim.collect(spec[0], "unique").ok, "objective uses genuinely collected device: " + spec[0])
		var carried: String = sim.get_objective()
		check(carried.contains("卸货") and carried.contains(spec[1]) and not carried.contains("前往"), "carried equipment guides home instead of repeating expedition: " + spec[0])
		check(sim.unload().ok, "objective shipment returns to storage: " + spec[0])
		var stored: String = sim.get_objective()
		check(stored.contains("工作台") and stored.contains(spec[1]) and not stored.contains("卸货") and not stored.contains("前往"), "stored equipment guides installation instead of recollection: " + spec[0])
	var mixed = LegacyFixture.new_sim()
	for site in ["A","B","C"]:
		check(mixed.prepare_site(site).ok and mixed.collect(site, "unique").ok, "mixed-device objective setup: " + site)
	check(mixed.get_objective().contains("机床") and mixed.get_objective().contains("卸货"), "carried machine keeps priority over other carried devices")
	check(mixed.unload().ok, "mixed-device shipment unloads")
	check(mixed.get_objective().contains("精密工坊") and mixed.get_objective().contains("G3"), "stored machine keeps workshop priority over earlier uninstalled upgrades")
