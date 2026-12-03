extends RefCounted
## Explicit pre-0.1.28 starting resources for legacy subsystem regression tests.
## New progression tests must not apply this fixture.
static func apply(sim) -> void:
	sim.state.progression = sim.OpeningModel.initial(true)
	sim.state.backpack = sim.OpeningModel.empty_pack()
	sim.state.materials = {"S":6,"M":1,"E":1,"P":4}
	sim.state.base_fuel = 40.0
	sim.state.fuel = 60.0
	sim.state.repair_kits = 2
	sim.state.food_bundles = 3
