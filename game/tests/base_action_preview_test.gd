extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
const Sim = preload("res://scripts/simulation.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func preview(sim, command: String, payload: Variant = null) -> Dictionary:
	var before: Dictionary = sim.state.duplicate(true)
	var result: Dictionary = sim.preview_base_action(command, payload)
	check(sim.state == before, "preview is read-only: " + command + " / " + str(payload))
	check(result.ok or not str(result.message).is_empty(), "unavailable action supplies a reason: " + command)
	return result

func _initialize() -> void:
	var sim = LegacyFixture.new_sim()
	check(not preview(sim,"unload").ok, "empty cargo is unavailable")
	check(not preview(sim,"vehicle_repair").ok, "healthy vehicle needs no repair")
	check(not preview(sim,"eat").ok, "full food and water cannot consume bundle")
	check(not preview(sim,"heater").ok, "full heater cannot spend building material")
	check(not preview(sim,"unknown").ok, "unknown operation is rejected without mutating message")
	check(preview(sim,"rest").ok, "rest preview does not advance elapsed time or consume heating")
	sim.state.cargo.S=4
	sim.state.cargo_unique.append("winch_drum")
	check(preview(sim,"unload").ok, "loaded cargo is available")
	check(sim.state.cargo.S==4 and sim.state.cargo_unique.has("winch_drum"), "preview did not consume nested cargo")
	check(not preview(sim,"craft","G1").ok, "carried equipment must first be unloaded")
	sim.unload()
	check(not preview(sim,"craft","G1").ok, "missing recipe material remains unavailable after unload")
	sim.state.materials.M=2
	check(preview(sim,"craft","G1").ok, "unloaded unique and all materials enable upgrade")
	sim.craft("G1")
	check(not preview(sim,"craft","G1").ok, "installed upgrade cannot be charged twice")
	check(not preview(sim,"craft","G3").ok, "workshop prerequisite is enforced")
	sim.state.fuel=79.0
	sim.state.base_fuel=0.5
	check(preview(sim,"refuel").ok, "partial fuel supply enables actual partial refill")
	sim.refuel(20.0)
	check(is_equal_approx(sim.state.fuel,79.5) and is_zero_approx(sim.state.base_fuel), "actual partial refill agrees with preview")
	check(not preview(sim,"refuel").ok, "empty fuel source becomes unavailable")
	sim.state.vehicle.mobility=60.0
	sim.state.materials={"S":2,"M":1,"E":0,"P":1}
	check(not preview(sim,"vehicle_repair").ok, "repair requires every material")
	sim.state.materials.E=1
	check(preview(sim,"vehicle_repair").ok, "damaged vehicle with materials can repair")
	check(sim.repair_vehicle().ok and sim.state.vehicle.mobility==100.0, "actual repair matches availability")
	sim.state.stats.water=80.0
	check(preview(sim,"eat").ok, "thirst alone permits food-water bundle")
	sim.state.food_bundles=0
	check(not preview(sim,"eat").ok, "empty bundle inventory disables consumption")
	# Fresh valid save fixture: the upgrade cases above inject collected equipment.
	sim = LegacyFixture.new_sim()
	sim.state.heater_minutes=119.0
	check(preview(sim,"heater").ok, "partial heater refill remains possible")
	sim.state.at_base=false
	check(not preview(sim,"rest").ok and not preview(sim,"craft","repair_kit").ok, "base-only services reject away state")
	print("BASE_PREVIEW_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
