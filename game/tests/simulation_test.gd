extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.

const Simulation = preload("res://scripts/simulation.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	_test_recommended_route()
	_test_alternative_and_capacity()
	_test_fuel_and_weather()
	_test_building_and_repair()
	_test_recovery_and_survival()
	_test_base_heater()
	_test_settings_validation()
	_test_persistence()
	print("SIMULATION_TEST: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures:
		printerr("FAIL: ", failure)
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)

func near(actual: float, expected: float, description: String) -> void:
	check(absf(actual - expected) < 0.0001, "%s (actual=%.5f expected=%.5f)" % [description, actual, expected])

func collect_all(sim, site: String) -> void:
	check(sim.prepare_site(site).ok, "%s prepare unique equipment" % site)
	for resource in ["S","M","E","P","F"]:
		var amount := int(sim.state.sites[site].remaining[resource])
		if amount > 0:
			check(sim.collect(site, resource, amount).ok, "%s collect %s" % [site, resource])
	check(sim.collect(site, "unique").ok, "%s unique" % site)

func return_to_base(sim) -> void:
	sim.state.at_base = true
	check(sim.unload().ok, "unload at base")

func _test_recommended_route() -> void:
	var sim = LegacyFixture.new_sim()
	check(sim.state.materials == {"S":6,"M":1,"E":1,"P":4}, "starting materials match design")
	near(sim.state.fuel + sim.state.base_fuel, 100, "starting fuel conservation")
	near(sim.cargo_weight(), 3, "expedition pack counts toward load")
	check(not sim.can_afford("G3"), "G3 requires workshop")
	check(not sim.craft("G1").ok, "G1 cannot bypass unique part")
	collect_all(sim, "A")
	near(sim.cargo_weight(), 59.5, "A full cargo mass")
	return_to_base(sim)
	check(sim.craft("G1").ok, "install G1")
	var after_g1: Dictionary = sim.state.materials.duplicate()
	check(not sim.craft("G1").ok, "cannot craft G1 twice")
	check(sim.state.materials == after_g1, "repeat upgrade costs nothing")
	for n in 4:
		check(sim.build_piece("floor", Vector2i(n % 2, n / 2)).ok, "shed floor")
	for n in 7:
		check(sim.build_piece("wall", Vector2i(n, 3)).ok, "shed wall")
	check(sim.build_piece("door", Vector2i(0, 3)).ok, "shed door")
	for n in 4:
		check(sim.build_piece("roof", Vector2i(n % 2, n / 2)).ok, "shed roof")
	check(sim.state.materials == {"S":7,"M":2,"E":2,"P":0}, "optional shed exact S5 P16 budget")
	collect_all(sim, "B")
	near(sim.cargo_weight(), 67, "B full cargo mass")
	return_to_base(sim)
	check(sim.craft("G2").ok, "install G2")
	near(sim.cargo_capacity(), 160, "G2 increases total capacity")
	collect_all(sim, "C")
	near(sim.cargo_weight(), 144, "C full cargo mass")
	return_to_base(sim)
	check(sim.craft("workshop").ok, "install workshop on existing base")
	check(sim.craft("G3").ok, "install G3")
	check(sim.state.complete, "first progression route completes")
	check(sim.state.materials == {"S":9,"M":2,"E":1,"P":18}, "complete design material ledger")
	near(sim.state.base_fuel, 110, "all recovered barrels transfer to base")
	for site in ["A","B","C"]:
		check(not sim.collect(site, "unique").ok, "unique cannot respawn at " + site)
		check(not sim.collect(site, "S").ok, "exhausted materials cannot respawn at " + site)
	var inventory: Dictionary = sim.state.materials.duplicate()
	sim.unload()
	check(sim.state.materials == inventory, "unloading twice cannot duplicate resources")
	check(sim.state.stored_unique.is_empty() and sim.state.cargo_unique.is_empty(), "installed unique parts consumed exactly once")

func _test_alternative_and_capacity() -> void:
	var sim = LegacyFixture.new_sim()
	check(sim.prepare_site("C").ok, "prepare manual machine loading")
	check(sim.collect("C", "unique").ok, "manual machine loading requires no G2")
	near(sim.state.elapsed, 0, "collection settlement does not double advance loading time")
	near(sim.state.fuel, 60, "collection settlement does not double charge loading heat")
	sim.state.at_base = false
	for item in [["S",18],["M",5],["E",3]]:
		check(sim.collect("C", item[0], item[1]).ok, "alternative cargo " + item[0])
	near(sim.cargo_weight(), 120, "alternate load exactly fits with expedition pack")
	var remaining: Dictionary = sim.state.sites.C.remaining.duplicate()
	check(not sim.collect("C", "E").ok, "full vehicle rejects extra electrical part")
	check(not sim.collect("C", "P", 8).ok, "full vehicle rejects construction packs")
	check(sim.state.sites.C.remaining == remaining, "rejected load keeps all uncollected resources")
	check(remaining.E == 1 and remaining.P == 8 and remaining.F == 30, "alternate leftovers match design")
	check(not sim.unload().ok, "cannot unload into base while away")
	return_to_base(sim)
	check(sim.craft("workshop").ok, "workshop does not require G1 or G2")
	check(not sim.craft("G3").ok, "alternate route still pays precise G3 cost")
	sim.state.recovery_pending = true
	check(sim.recovery_run().ok, "walking recovery supplies missing electrical part")
	check(sim.craft("G3").ok, "alternate route can finish G3 without G2")
	check(sim.state.complete and not sim.state.upgrades.G2, "completion does not force G2")
	check(sim.collect("C", "E").ok, "leftover part remains available later")
	check(not sim.collect("C", "S", -1).ok, "negative collection rejected")
	check(not sim.collect("Z", "S").ok, "unknown site rejected")
	check(not sim.collect("C", "bogus").ok, "unknown resource rejected")

func _test_fuel_and_weather() -> void:
	var sim = LegacyFixture.new_sim()
	var baseline_total := 100.0
	var outgoing := [60.0,60.0,65.0]
	var drive_minutes := [3.0,4.0,5.0]
	var work_minutes := [3.0,4.0,5.0]
	var rates := [4.0,5.0,6.0]
	for index in 3:
		sim.state.at_base = true
		if outgoing[index] > sim.state.fuel:
			check(sim.refuel(outgoing[index] - sim.state.fuel).ok, "refuel route %d" % index)
		sim.tick(drive_minutes[index] * 60.0, {"driving":true,"heated":true,"drive_rate":rates[index]})
		sim.tick(work_minutes[index] * 60.0, {"working":true,"heated":true})
		check(sim.collect(["A","B","C"][index], "F", [20,20,30][index]).ok, "fuel barrel collection")
		return_to_base(sim)
	near(sim.state.fuel, 25, "standard route final tank")
	near(sim.state.base_fuel, 59, "standard route final base fuel")
	near(sim.state.fuel + sim.state.base_fuel, baseline_total + 70 - 86, "standard fuel mass balance")
	var improved = LegacyFixture.new_sim()
	improved.state.upgrades.G3 = true
	improved.tick(300, {"driving":true,"drive_rate":6.0,"heated":true})
	near(improved.state.fuel, 34.5, "G3 driving multiplier is 0.85")
	improved.tick(300, {"working":true,"heated":true})
	near(improved.state.fuel, 24.5, "G3 does not discount work or double-charge heat")
	improved.tick(60, {"heated":true})
	near(improved.state.fuel, 23.5, "parked heater costs one fuel per minute")
	improved.tick(60, {})
	near(improved.state.fuel, 23.5, "unheated idling costs zero fuel")
	var stranded = LegacyFixture.new_sim()
	stranded.state.fuel = 0.0
	stranded.state.base_fuel = 0.0
	stranded.tick(60, {"driving":true,"heated":true,"severe":true})
	near(stranded.state.fuel, 0, "empty tank never becomes negative")
	near(stranded.state.stats.warmth, 90, "empty tank cannot provide phantom heat")
	check(not stranded.refuel().ok, "no refuel on credit")
	stranded.state.at_base = true
	stranded.state.recovery_pending = true
	check(stranded.recovery_run().ok, "zero fuel recovery route requires no vehicle")
	check(stranded.refuel(20).ok, "recovered fuel enables travel again")
	near(stranded.state.fuel, 12, "refuel only transfers available stock")
	near(stranded.state.base_fuel, 0, "base stock cannot become negative")
	stranded.state.at_base = false
	stranded.state.cargo.F = 20.0
	var weight_before: float = stranded.cargo_weight()
	check(stranded.refuel(5).ok, "barrels can refuel vehicle away from base")
	near(stranded.state.cargo.F, 15, "barrel refuel consumes cargo fuel")
	near(stranded.cargo_weight(), weight_before - 1.25, "barrel refuel removes matching cargo mass")
	stranded.state.at_base = true
	stranded.state.base_fuel = 100.0
	stranded.refuel(100)
	near(stranded.state.fuel, 80, "tank capacity strictly capped")
	var frozen = LegacyFixture.new_sim()
	frozen.tick(480, {"severe":true})
	near(frozen.state.stats.warmth, 20, "severe cold warning window matches design")
	near(frozen.state.stats.health, 100, "cold does not damage until warmth reaches zero")
	frozen.tick(180, {"severe":true})
	near(frozen.state.stats.health, 98, "only one minute at zero warmth causes two damage")
	var elapsed: float = frozen.state.elapsed
	frozen.tick(0, {})
	frozen.tick(-60, {})
	frozen.tick(NAN, {})
	near(frozen.state.elapsed, elapsed, "invalid/paused time cannot advance simulation")

func _test_building_and_repair() -> void:
	var sim = LegacyFixture.new_sim()
	var original: Dictionary = sim.state.materials.duplicate()
	var built: Dictionary = sim.build_piece("floor", Vector2i(2, -1), 4)
	check(built.ok, "free grid floor builds")
	var charged: Dictionary = sim.state.materials.duplicate()
	check(not sim.build_piece("floor", Vector2i(2, -1), 0).ok, "normalized duplicate orientation rejected")
	check(sim.state.materials == charged, "rejected placement consumes nothing")
	check(sim.remove_piece(built.id).ok, "built part can be removed")
	check(sim.state.materials == original, "demolition returns full material investment")
	check(not sim.remove_piece(built.id).ok, "double demolition cannot mint materials")
	check(not sim.build_piece("unknown", Vector2i.ZERO).ok, "unknown building piece rejected")
	check(sim.build_piece("floor", Vector2i.ZERO).ok, "damaged floor setup")
	check(sim.build_piece("wall", Vector2i.ZERO).ok, "wall can coexist with floor")
	sim.state.buildings[0].health = 0.0
	sim.state.buildings[1].health = 3.0
	check(sim.repair_cost() == {"S":1,"P":2}, "repair cost capped at original part cost")
	var before_repair: Dictionary = sim.state.materials.duplicate()
	check(sim.repair_all().ok, "batch repair succeeds")
	check(sim.state.materials.S == before_repair.S - 1 and sim.state.materials.P == before_repair.P - 2, "batch repair charges exact capped cost")
	for piece in sim.state.buildings:
		near(piece.health, 100, "batch repair restores each damaged part")
	var healthy_materials: Dictionary = sim.state.materials.duplicate()
	sim.repair_all()
	check(sim.state.materials == healthy_materials, "healthy construction incurs no repair fee")
	var vehicle = LegacyFixture.new_sim()
	vehicle.state.vehicle.mobility = 10.0
	check(vehicle.emergency_repair().ok, "emergency repair available without workshop")
	near(vehicle.state.vehicle.mobility, 40, "severe vehicle failure restored to 40")
	check(vehicle.emergency_repair().ok, "second emergency repair works below 60")
	near(vehicle.state.vehicle.mobility, 60, "moderate vehicle damage restored to 60")
	check(vehicle.state.repair_kits == 0, "repair kits consumed exactly once")
	check(not vehicle.emergency_repair().ok, "empty repair kits cannot repair")
	check(vehicle.repair_vehicle().ok, "base workbench restores all basic systems")
	check(vehicle.state.vehicle == {"power":100.0,"mobility":100.0,"electrical":100.0}, "complete vehicle restoration")
	var no_damage: Dictionary = vehicle.state.materials.duplicate()
	vehicle.repair_vehicle()
	check(vehicle.state.materials == no_damage, "healthy vehicle incurs no repair fee")
	vehicle.tick(60, {"at_base":true})
	check(vehicle.state.vehicle.mobility == 100.0, "ordinary time causes no arbitrary vehicle wear")
	vehicle.tick(1, {"damage":10.0})
	near(vehicle.state.vehicle.mobility, 90, "explicit collision damages vehicle")

func _test_recovery_and_survival() -> void:
	var sim = LegacyFixture.new_sim()
	check(not sim.recovery_run().ok, "base button alone cannot grant recovery rewards")
	var elapsed: float = sim.state.elapsed
	sim.state.recovery_pending = true
	check(sim.recovery_run().ok, "completed walking route deposits reward")
	near(sim.state.elapsed, elapsed, "recovery settlement does not double advance actual walking time")
	check(sim.state.materials == {"S":10,"M":2,"E":2,"P":6}, "recovery exact materials")
	check(not sim.recovery_run().ok, "one walking trip cannot be redeemed twice")
	check(sim.state.recovery_count == 1, "one recovery completion recorded")
	check(not sim.eat().ok, "full food/water does not waste supplies")
	sim.state.stats.food = 50.0
	sim.state.stats.water = 80.0
	check(sim.eat().ok, "food supplies restore both stats")
	near(sim.state.stats.food, 80, "food restored by thirty")
	near(sim.state.stats.water, 100, "water restoration capped")
	sim.state.stats.energy = 50.0
	check(sim.rest().ok, "base rest available")
	near(sim.state.stats.energy, 90, "rest restores energy")
	near(sim.state.elapsed, 300, "rest explicitly advances five minutes")
	check(sim.state.heater_minutes == 115.0, "base heat has independent finite reserve")

func _write_text(path: String, contents: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(contents)
	file.close()

func _test_base_heater() -> void:
	var sim = LegacyFixture.new_sim()
	sim.state.heater_minutes = 0.0
	sim.state.stats.warmth = 10.0
	sim.state.stats.health = 70.0
	var tank: float = sim.state.fuel
	var reserve: float = sim.state.base_fuel
	sim.tick(600, {"at_base":true,"severe":true})
	near(sim.state.stats.warmth, 10, "unheated base shelters player without granting free warmth")
	near(sim.state.stats.health, 70, "unheated base blocks cold damage during severe weather")
	sim.state.stats.warmth = 0.0
	sim.tick(600, {"at_base":true,"severe":true})
	near(sim.state.stats.health, 70, "zero warmth inside shelter still causes no cold damage")
	near(sim.state.fuel, tank, "base shelter never spends vehicle tank fuel")
	near(sim.state.base_fuel, reserve, "base shelter never spends vehicle reserve")
	var panels: int = sim.state.materials.P
	check(sim.refuel_heater().ok, "heater can refill from empty")
	near(sim.state.heater_minutes, 30, "P1 adds thirty heating minutes")
	check(sim.state.materials.P == panels - 1, "heater refill charges exactly one construction pack")
	sim.tick(60, {"at_base":true})
	near(sim.state.stats.warmth, 25, "refilled heater restores warmth at configured rate")
	near(sim.state.heater_minutes, 29, "heater consumes actual active base time")
	sim.state.heater_minutes = 0.5
	sim.state.stats.warmth = 10.0
	sim.tick(120, {"at_base":true,"severe":true})
	near(sim.state.stats.warmth, 22.5, "partial heating restores warmth before safe unheated remainder")
	near(sim.state.heater_minutes, 0, "heater depletion is capped at zero")
	sim.state.heater_minutes = 115.0
	check(sim.refuel_heater().ok, "partially full heater accepts one pack")
	near(sim.state.heater_minutes, 120, "heater reserve cannot exceed capacity")
	var at_capacity: Dictionary = sim.state.materials.duplicate()
	check(not sim.refuel_heater().ok, "full heater refuses unnecessary refill")
	check(sim.state.materials == at_capacity, "full heater does not consume materials")
	sim.state.heater_minutes = 0.0
	sim.state.materials.P = 0
	var missing: Dictionary = sim.state.duplicate(true)
	check(not sim.refuel_heater().ok, "heater refill fails when construction packs are missing")
	check(sim.state.materials == missing.materials and sim.state.heater_minutes == missing.heater_minutes, "missing heater materials fail atomically")
	sim.state.materials.P = 2
	sim.state.at_base = false
	check(not sim.refuel_heater().ok, "heater cannot be refilled remotely")
	check(sim.state.materials.P == 2 and sim.state.heater_minutes == 0, "remote refill changes no resources")
	var before_rest: float = sim.state.elapsed
	check(not sim.rest().ok, "rest cannot bypass outdoor exposure")
	near(sim.state.elapsed, before_rest, "rejected outdoor rest does not advance time")
	sim.state.stats.warmth = 0.0
	sim.state.stats.health = 70.0
	sim.tick(60, {"at_base":false,"severe":true})
	near(sim.state.stats.health, 68, "outdoor cold damage remains active after shelter fix")
	sim.state.at_base = true
	sim.state.stats.energy = 40.0
	check(sim.rest().ok, "safe unheated base permits ordinary rest")
	near(sim.state.stats.warmth, 0, "rest without heating does not manufacture warmth")
	near(sim.state.stats.health, 88, "safe rest applies documented health restoration only")
	near(sim.state.stats.energy, 80, "safe rest restores documented energy")
	sim.state.heater_minutes = NAN
	var prior_elapsed: float = sim.state.elapsed
	var prior_health: float = sim.state.stats.health
	check(not sim.rest().ok, "rest rejects invalid heater state instead of hiding it")
	check(not sim.refuel_heater().ok, "heater refill rejects invalid simulation state")
	near(sim.state.elapsed, prior_elapsed, "invalid rest does not consume time")
	near(sim.state.stats.health, prior_health, "invalid rest does not alter health")
	check(sim.state.materials.P == 2, "invalid heater refill does not consume materials")
	var configured = LegacyFixture.new_sim()
	configured.state.heater_minutes = 0.0
	configured.balance.base_heating.refill_minutes = 15
	check(configured.refuel_heater().ok, "heater reads refill configuration")
	near(configured.state.heater_minutes, 15, "heater amount comes from balance configuration")

func _test_settings_validation() -> void:
	var sim = LegacyFixture.new_sim()
	sim.state.session = {"player":[0,1,0],"truck":[5,1,7],"truck_yaw":0.0,"yaw":0.0,"pitch":0.0,"driving":false,"deployed":false}
	check(sim._valid_state(sim.state), "legacy session without settings remains valid")
	sim.state.session.settings = {"sensitivity":0.65,"vsync":false,"antialiasing":true}
	check(sim._valid_state(sim.state), "current scene settings pass validation")
	var path := "user://tests/settings_save.json"
	check(sim.save_game(path), "settings save succeeds")
	var restored = LegacyFixture.new_sim()
	check(restored.load_game(path), "settings save reloads")
	near(restored.state.session.settings.sensitivity, 0.65, "sensitivity roundtrips exactly")
	check(restored.state.session.settings.vsync == false and restored.state.session.settings.antialiasing == true, "boolean rendering preferences roundtrip")
	var good: Dictionary = sim.state.duplicate(true)
	var bad_options: Array = [
		{"sensitivity":"bad","vsync":false,"antialiasing":true},
		{"sensitivity":null,"vsync":false,"antialiasing":true},
		{"sensitivity":[],"vsync":false,"antialiasing":true},
		{"sensitivity":0.1,"vsync":false,"antialiasing":true},
		{"sensitivity":2.0,"vsync":false,"antialiasing":true},
		{"sensitivity":1.0,"vsync":"false","antialiasing":true},
		{"sensitivity":1.0,"vsync":false,"antialiasing":1},
		[]
	]
	for options in bad_options:
		var invalid: Dictionary = good.duplicate(true)
		invalid.session.settings = options
		_write_text(path + ".invalid", JSON.stringify({"schema_version":1,"state":invalid}))
		check(not restored.load_game(path + ".invalid"), "invalid settings rejected: " + JSON.stringify(options))
		near(restored.state.session.settings.sensitivity, 0.65, "invalid settings load preserves previous sensitivity")
	sim.state.session.settings.sensitivity = NAN
	check(not sim._valid_state(sim.state), "non-finite sensitivity rejected before save")
	sim.state.session.settings = {}
	check(sim._valid_state(sim.state), "empty optional settings use scene defaults")
	for suffix in ["", ".bak", ".invalid", ".swap", ".tmp"]:
		if FileAccess.file_exists(path + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))

func _test_persistence() -> void:
	var path := "user://tests/simulation_save.json"
	var sim = LegacyFixture.new_sim()
	check(sim.prepare_site("A").ok, "save prepared unique setup")
	check(sim.collect("A", "unique").ok, "save unique cargo setup")
	check(sim.collect("A", "S", 5).ok, "save partial resource collection setup")
	check(sim.collect("A", "M", 1).ok, "save upgrade material setup")
	check(sim.save_game(path), "initial verified save succeeds")
	var restored = LegacyFixture.new_sim()
	check(restored.load_game(path), "saved simulation loads")
	check(restored.state.sites.A.remaining.S == 9, "load preserves uncollected remaining material")
	check(restored.state.cargo.S == 5 and restored.state.cargo_unique.has("winch_drum"), "load preserves carried cargo")
	check(not restored.collect("A", "unique").ok, "loading cannot reset unique reward")
	return_to_base(restored)
	check(restored.craft("G1").ok, "loaded unique part can install upgrade")
	check(restored.save_game(path), "second save writes backup")
	var roundtrip = LegacyFixture.new_sim()
	check(roundtrip.load_game(path), "upgraded save reloads")
	check(roundtrip.state.upgrades.G1, "installed upgrade persists")
	check(not roundtrip.collect("A", "unique").ok and not roundtrip.craft("G1").ok, "installed upgrade cannot mint duplicate rewards after load")
	_write_text(path, "{broken")
	var backup = LegacyFixture.new_sim()
	check(backup.load_game(path), "corrupt primary falls back to valid backup")
	check(backup.state.cargo_unique.has("winch_drum"), "backup retains previous valid ownership")
	check(backup.state.last_message.contains("备份"), "backup recovery explicitly disclosed")
	_write_text(path + ".bak", "[]")
	var retained: Dictionary = backup.state.duplicate(true)
	check(not backup.load_game(path), "both corrupt saves fail safely")
	check(backup.state.cargo == retained.cargo and backup.state.sites == retained.sites, "failed load preserves live state")
	check(sim.save_game(path), "can replace corrupt file with verified current data")
	var saved_before := FileAccess.get_file_as_string(path)
	sim.state.cargo_unique.append("winch_drum")
	check(not sim.save_game(path), "invalid duplicate unique ownership refuses save")
	check(FileAccess.get_file_as_string(path) == saved_before, "invalid state cannot overwrite good save")
	var malformed: Dictionary = JSON.parse_string(saved_before)
	malformed.state.sites.A.unique_taken = false
	_write_text(path + ".invalid", JSON.stringify(malformed))
	check(not restored.load_game(path + ".invalid"), "inconsistent ownership rejected on load")
	malformed = JSON.parse_string(saved_before)
	malformed.state.fuel = -1
	_write_text(path + ".invalid", JSON.stringify(malformed))
	check(not restored.load_game(path + ".invalid"), "negative fuel rejected on load")
	malformed = JSON.parse_string(saved_before)
	malformed.schema_version = 999
	_write_text(path + ".invalid", JSON.stringify(malformed))
	check(not restored.load_game(path + ".invalid"), "unknown future save schema rejected")
	_write_text(path + ".interrupted.swap", saved_before)
	check(restored.load_game(path + ".interrupted"), "interrupted rename loads preserved rollback file")
	check(restored.save_game(path + ".interrupted"), "subsequent save safely restores interrupted transaction first")
	var resumed = LegacyFixture.new_sim()
	check(resumed.load_game(path + ".interrupted"), "recovered transaction yields valid primary save")
	for suffix in [".interrupted", ".interrupted.bak", ".interrupted.swap", ".interrupted.tmp"]:
		if FileAccess.file_exists(path + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	for suffix in ["", ".bak", ".tmp", ".swap", ".invalid"]:
		if FileAccess.file_exists(path + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
