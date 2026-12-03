extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Pure preview queries and final atomic placement share one production guard.

const Simulation = preload("res://scripts/simulation.gd")
var checks := 0
var failures: Array[String] = []
var completed: Array[String] = []

func _initialize() -> void:
	_test_failures()
	_test_placement()
	_test_facilities()
	check(completed == ["failures", "placement", "facilities"], "all query regression sections complete")
	print("BUILD_PIECE_VALIDATION_TEST: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures:
		printerr("FAIL: ", failure)
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)

func snapshot(sim) -> Dictionary:
	var copy: Dictionary = sim.state.duplicate(true)
	copy.erase("last_message")
	return copy

func query(sim, kind: String, cell: Vector2i, rotation: int, expected: String) -> void:
	sim.state.last_message = "保留此前操作提示"
	var before := JSON.stringify(sim.state)
	check(sim.build_piece_error(kind, cell, rotation) == expected, "preview returns expected reason: %s / %d" % [kind, rotation])
	check(JSON.stringify(sim.state) == before, "preview leaves all state and last_message unchanged")
	if not expected.is_empty():
		var resources := snapshot(sim)
		var rejected: Dictionary = sim.build_piece(kind, cell, rotation)
		check(not rejected.ok and rejected.message == expected, "placement rejects with the same preview reason")
		check(snapshot(sim) == resources, "rejected placement spends nothing and creates no piece")

func _test_failures() -> void:
	var sim = LegacyFixture.new_sim()
	var cell := Vector2i(12, 0)
	sim.state.at_base = false
	query(sim, "floor", cell, 0, "请回基地进入建造模式。")
	query(sim, "missing", cell, 0, "请回基地进入建造模式。")
	sim.state.at_base = true
	query(sim, "missing", cell, 0, "未知构件。")
	sim.state.materials.S = 0
	query(sim, "floor", cell, 0, "建造需要：废金属1、建材包1。")
	sim.state.materials.S = 1
	sim.state.materials.P = 0
	var reason: String = sim.build_piece_error("floor", cell)
	check(not reason.is_empty() and reason.begins_with("建造需要："), "missing second resource is reported")
	query(sim, "floor", cell, 0, reason)
	sim.state.materials.P = 1
	query(sim, "floor", cell, 0, "")
	var before := JSON.stringify(sim.state)
	for index in 128:
		sim.build_piece_error("floor", cell, index)
	check(JSON.stringify(sim.state) == before, "repeated preview queries neither allocate IDs nor alter persistent state")
	completed.append("failures")

func _test_placement() -> void:
	var sim = LegacyFixture.new_sim()
	var initial_materials: Dictionary = sim.state.materials.duplicate()
	var cell := Vector2i(12, 0)
	query(sim, "floor", cell, -1, "")
	var built: Dictionary = sim.build_piece("floor", cell, -1)
	check(built.ok and built.id == 1, "first successful placement consumes initial positive ID")
	check(sim.state.buildings.size() == 1 and sim.state.buildings[0].rotation == 3, "placement preserves modulo-four rotation normalization")
	check(sim.state.materials.S == initial_materials.S - 1 and sim.state.materials.P == initial_materials.P - 1, "floor uses its existing one steel and one wood recipe")
	check(sim.state.next_building_id == 2 and sim._valid_state(sim.state), "placement leaves a valid saveable next ID")
	for rotation in [-1, 3, 7]:
		query(sim, "floor", cell, rotation, "这个位置已经有同方向的同类构件。")
	query(sim, "floor", cell, 0, "")
	query(sim, "wall", cell, 3, "")
	query(sim, "floor", Vector2i(13, 0), 3, "")
	check(sim.remove_piece(built.id).ok, "the existing demolition operation succeeds")
	check(sim.state.materials == initial_materials, "demolition still fully refunds the original cost")
	query(sim, "floor", cell, 3, "")
	completed.append("placement")

func _test_facilities() -> void:
	var sim = LegacyFixture.new_sim()
	var cell := Vector2i(12, 0)
	check(sim.collect("A", "P", 4).ok and sim.unload().ok, "fixture recovers additional construction material")
	check(sim.build_facility("fuel_rack", cell).ok, "fixture builds a real fuel rack")
	query(sim, "post", cell, 0, "这个位置已有基地设施，不能放置立柱。")
	query(sim, "floor", cell, 0, "")
	query(sim, "roof", cell, 0, "")
	query(sim, "post", Vector2i(13, 0), 0, "")
	check(sim.build_piece("floor", cell).ok and sim.build_piece("roof", cell).ok, "floor and roof remain allowed in a facility cell")
	check(sim._valid_state(sim.state), "allowed facility overlap remains saveable")
	check(sim.remove_facility("fuel_rack").ok, "facility removal succeeds")
	query(sim, "post", cell, 0, "")
	completed.append("facilities")
