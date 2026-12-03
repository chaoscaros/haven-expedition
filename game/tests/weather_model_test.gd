extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Pure weather and RefCounted simulation checks; no scene, wall-clock weather, or real saves.

const Weather = preload("res://scripts/weather_model.gd")
const Simulation = preload("res://scripts/simulation.gd")
var checks := 0
var failures: Array[String] = []
var finished: Array[String] = []

func _initialize() -> void:
	_test_cycle()
	_test_exposure()
	_test_partitioning()
	_test_persistence_and_rest()
	check(finished == ["cycle","exposure","partitioning","persistence"], "every section reaches its final assertion")
	print("WEATHER_MODEL_TEST: %d checks, %d failures; deterministic elapsed-time weather and exposure, no scene/render/input test" % [checks, failures.size()])
	for failure in failures:
		printerr("FAIL: ", failure)
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)

func near(actual: float, expected: float, description: String) -> void:
	check(is_finite(actual) and absf(actual - expected) < 0.00001, "%s (%.7f / %.7f)" % [description, actual, expected])

func _test_cycle() -> void:
	for elapsed in [0.0, 60.0, 270.0, 300.0, 359.999]:
		var weather: Dictionary = Weather.sample(elapsed)
		check(weather.id == "clear" and not weather.severe, "opening stays clear for at least five minutes: %.3f" % elapsed)
		near(weather.intensity, 0.0, "clear weather intensity")
		near(weather.cold_rate, 4.0, "clear weather cold rate")
	check(not Weather.sample(269.999).warning and Weather.sample(270.0).warning, "forecast warning begins 90 seconds before cold-front transition")
	var front: Dictionary = Weather.sample(360.0)
	check(front.id == "front" and front.warning and not front.severe, "cold front begins with non-severe advance warning")
	check(front.next_label == "暴风雪", "front names the approaching severe weather")
	near(front.next_in, 120.0, "front provides another two minutes before severe weather")
	var middle: Dictionary = Weather.sample(420.0)
	near(middle.intensity, 0.5, "front strengthens gradually")
	near(middle.cold_rate, 7.0, "transition cold rate is intermediate")
	near(middle.temperature, -11.0, "temperature uses Celsius")
	near(middle.wind, 10.0, "wind uses metres per second")
	check(Weather.sample(479.999).id == "front" and Weather.sample(480.0).severe, "severe weather starts exactly at storm boundary")
	near(Weather.sample(480.0).next_in, 180.0, "storm has an explicit three-minute limit")
	check(Weather.sample(659.999).severe and not Weather.sample(660.0).severe, "storm ends exactly on schedule")
	check(Weather.sample(660.0).id == "clearing" and Weather.sample(660.0).next_label == "晴冷", "storm exit forecasts the return to clear cold")
	near(Weather.sample(720.0).intensity, 0.5, "weather eases gradually after storm")
	check(Weather.sample(780.0) == Weather.sample(0.0), "cycle wraps without persistent weather state")
	for boundary in [360.0, 480.0, 660.0, 780.0]:
		near(Weather.sample(boundary - 0.00001).cold_rate, Weather.sample(boundary).cold_rate, "cold rate stays continuous at phase boundary %.0f" % boundary)
	for elapsed in [0.0, 90.25, 270.0, 360.0, 420.25, 480.0, 570.5, 660.0, 750.0]:
		var a: Dictionary = Weather.sample(elapsed)
		var b: Dictionary = Weather.sample(elapsed + 780.0 * 1000.0)
		check(a == b, "same phase repeats independently of cycle count: %.2f" % elapsed)
	for elapsed in [NAN, INF, -INF, -5.0]:
		check(Weather.sample(elapsed) == Weather.sample(0.0), "invalid or negative elapsed safely uses opening weather")
	for elapsed in [0.0, 269.999, 360.0, 479.999, 480.0, 659.999, 660.0, 779.999, 780.0, 1000000000.0, 1.0e200]:
		var value: Dictionary = Weather.sample(elapsed)
		check(value.id is String and value.label is String and value.next_label is String and value.severe is bool and value.warning is bool, "sample exposes stable label/flag types")
		for key in ["intensity","temperature","wind","cold_rate","next_in"]:
			check((value[key] is float or value[key] is int) and is_finite(float(value[key])), "sample never emits non-finite " + key)
		check(value.intensity >= 0 and value.intensity <= 1 and value.cold_rate >= 4 and value.cold_rate <= 10, "weather intensity and exposure stay bounded")
		check(value.next_in > 0 and value.next_in <= 360, "forecast time is positive and bounded")
	finished.append("cycle")

func _test_exposure() -> void:
	var clear = LegacyFixture.new_sim()
	clear.tick(60, {})
	near(clear.state.stats.warmth, 96, "legacy non-severe exposure remains four per minute")
	var severe = LegacyFixture.new_sim()
	severe.tick(60, {"severe":true})
	near(severe.state.stats.warmth, 90, "legacy severe exposure remains ten per minute")
	var explicit = LegacyFixture.new_sim()
	explicit.tick(60, {"severe":true,"cold_rate":7.0,"shelter_factor":0.5})
	near(explicit.state.stats.warmth, 96.5, "explicit weather rate and shelter reduction combine once")
	for spec in [[-2.0,100.0],[0.0,100.0],[5.0,95.0],[100.0,90.0]]:
		var sim = LegacyFixture.new_sim()
		sim.tick(60, {"cold_rate":spec[0]})
		near(sim.state.stats.warmth, spec[1], "finite cold override is clamped")
	for spec in [[-2.0,90.0],[0.0,90.0],[0.25,92.5],[0.65,96.5],[1.0,96.5],[100.0,96.5]]:
		var sim = LegacyFixture.new_sim()
		sim.tick(60, {"cold_rate":10.0,"shelter_factor":spec[0]})
		near(sim.state.stats.warmth, spec[1], "shelter reduction cannot exceed sixty-five percent")
	for invalid in [NAN, INF, -INF, "10", null, true, [], {}]:
		var sim = LegacyFixture.new_sim()
		sim.tick(60, {"severe":true,"cold_rate":invalid,"shelter_factor":invalid})
		near(sim.state.stats.warmth, 90.0, "invalid weather/shelter override falls back to legacy exposure")
		check(sim._valid_state(sim.state), "invalid override cannot poison a valid save state")
	var zero = LegacyFixture.new_sim()
	zero.state.stats.warmth = 0.0
	zero.tick(120, {"cold_rate":0.0})
	near(zero.state.stats.warmth, 0.0, "zero cold rate remains finite at zero warmth")
	near(zero.state.stats.health, 100.0, "zero cold rate creates no cold injury")
	var sheltered = LegacyFixture.new_sim()
	sheltered.state.stats.warmth = 1.0
	sheltered.tick(120, {"cold_rate":10.0,"shelter_factor":1.0})
	near(sheltered.state.stats.health, 100.0 - (2.0 - 1.0 / 3.5) * 2.0, "temporary shelter delays but cannot eliminate cold injury")
	var home = LegacyFixture.new_sim()
	home.state.heater_minutes = 0.0
	home.state.stats.warmth = 0.0
	home.tick(600, {"at_base":true,"cold_rate":10.0,"shelter_factor":0.0,"severe":true})
	near(home.state.stats.warmth, 0.0, "unheated fixed home does not lower warmth")
	near(home.state.stats.health, 100.0, "fixed home retains complete cold protection")
	home.state.stats.food = 0.0
	home.state.stats.water = 0.0
	home.tick(3600, {"at_base":true,"cold_rate":10.0})
	near(home.state.stats.health, 100.0, "weather change does not introduce starvation damage")
	var powered = LegacyFixture.new_sim()
	powered.state.stats.warmth = 20.0
	powered.state.fuel = 0.5
	powered.tick(60, {"heated":true,"cold_rate":10.0,"shelter_factor":0.65})
	near(powered.state.stats.warmth, 23.25, "weather only cools the portion after heater fuel expires")
	near(powered.state.fuel, 0.0, "weather does not create or overdraw heater fuel")
	finished.append("exposure")

func _test_partitioning() -> void:
	var whole = LegacyFixture.new_sim()
	var split = LegacyFixture.new_sim()
	whole.state.stats.warmth = 10.0
	split.state.stats.warmth = 10.0
	var context := {"cold_rate":10.0,"shelter_factor":0.65}
	whole.tick(240.0, context)
	for frame in 960:
		split.tick(0.25, context)
	for key in ["warmth","health","food","water","energy"]:
		near(split.state.stats[key], whole.state.stats[key], "fixed exposure is invariant to quarter-second frame subdivision: " + key)
	near(split.state.elapsed, whole.state.elapsed, "partitioned time conserves elapsed seconds")
	whole = LegacyFixture.new_sim()
	split = LegacyFixture.new_sim()
	whole.tick(1960.0, {"at_base":true})
	for duration in [359.75, 0.25, 120.0, 180.0, 120.0, 780.0, 400.0]:
		split.tick(duration, {"at_base":true})
	var a: Dictionary = Weather.sample(whole.state.elapsed)
	var b: Dictionary = Weather.sample(split.state.elapsed)
	check(a == b, "weather at equal elapsed time is independent of frame partition and crossed cycles")
	var paused: Dictionary = Weather.sample(split.state.elapsed)
	for invalid_dt in [0.0, -1.0, NAN, INF]:
		split.tick(invalid_dt, {"cold_rate":10.0})
	check(Weather.sample(split.state.elapsed) == paused, "paused and invalid frame durations do not advance forecast")
	finished.append("partitioning")

func _test_persistence_and_rest() -> void:
	var sim = LegacyFixture.new_sim()
	sim.state.elapsed = 270.0
	check(Weather.sample(sim.state.elapsed).warning, "rest begins during forecast warning")
	check(sim.rest().ok, "existing five-minute base rest remains available")
	near(sim.state.elapsed, 570.0, "rest advances existing simulation clock by five minutes")
	check(Weather.sample(sim.state.elapsed).id == "storm", "rest can move the world into a forecast storm")
	var path := "user://tests/weather_%d_%d.json" % [OS.get_process_id(), Time.get_ticks_usec()]
	var old_state: Dictionary = sim.state.duplicate(true)
	for site in old_state.sites.values():
		site.erase("prepared")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	check(file != null, "isolated old-schema fixture opens")
	if file == null:
		finished.append("persistence")
		return
	file.store_string(JSON.stringify({"schema_version":1,"state":old_state}))
	file.close()
	var before := FileAccess.get_sha256(path)
	var restored = LegacyFixture.new_sim()
	check(restored.load_game(path), "old schema 1 save loads without weather-specific fields")
	check(Weather.sample(restored.state.elapsed) == Weather.sample(sim.state.elapsed), "weather resumes exactly from saved elapsed time")
	check(FileAccess.get_sha256(path) == before, "weather derivation never rewrites loaded save")
	var state_before: Dictionary = restored.state.duplicate(true)
	Weather.sample(restored.state.elapsed)
	Weather.sample(restored.state.elapsed + 1000)
	check(restored.state == state_before, "forecast queries never mutate simulation clock or state")
	check(restored.rest().ok, "rest after load remains compatible")
	check(Weather.sample(restored.state.elapsed).id == "clear", "another rest advances through storm expiry into clear weather")
	check(restored.save_game(path), "weather-compatible state saves with existing schema")
	var envelope = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(envelope.schema_version == 1 and not envelope.state.has("weather") and not envelope.state.has("weather_time"), "weather adds no independent save clock or schema bump")
	for suffix in ["", ".bak", ".tmp", ".swap"]:
		if FileAccess.file_exists(path + suffix):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path + suffix))
	finished.append("persistence")
