extends RefCounted
## Test-only prior-version setup. Never referenced by production game scripts.
const Simulation = preload("res://scripts/simulation.gd")
const Legacy = preload("res://tests/legacy_fixture.gd")

static func new_sim():
	var sim = Simulation.new()
	Legacy.apply(sim)
	return sim

static func reset_sim(sim) -> void:
	sim.new_game()
	Legacy.apply(sim)

static func prepare_scene(game) -> void:
	Legacy.apply(game.sim)
	game.truck.position = Vector3(5,0.35,7)
	game.truck.rotation = Vector3.ZERO
	game.truck.velocity = Vector3.ZERO
	game.truck.reset_physics_interpolation()
	game._reset_vehicle_grounding()
	game._sync_opening()
	game._sync_caravan(true)

static func start_game(game) -> void:
	game._new_game()
	prepare_scene(game)
