extends SceneTree
## Isolated check: no editor import required. Loads the source GLB directly.

func _initialize() -> void:
	_run_checks.call_deferred()

func _run_checks() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var error := doc.append_from_file("res://assets/vehicle/expedition_truck.glb", state)
	if error != OK:
		push_error("Vehicle GLB read failed: " + str(error))
		quit(1)
		return
	var body := doc.generate_scene(state)
	var visual = load("res://scripts/vehicle_visual.gd").new()
	root.add_child(visual)
	visual._body = body
	visual.add_child(body)
	visual.setup()
	assert(visual._wheels.size() == 4, "Four exported wheel pivots must bind")
	assert(visual._spins.size() == 4, "Four wheel roll pivots must bind")
	visual.update_visual(0.25, 4.0, 0.5, 0.0, {})
	assert(is_equal_approx(visual._table_hinge.rotation.z, PI * 0.5))
	assert(is_equal_approx(visual._canopy_hinge.rotation.z, -PI * 0.5))
	assert(not visual._winch.visible and not visual._crane.visible and not visual._battery_upgrade.visible)
	assert(is_equal_approx(visual._wheels[0].rotation.y, 0.23))
	assert(is_zero_approx(visual._wheels[2].rotation.y))
	assert(absf(visual._spins[0].rotation.x) > 0.1)
	var node_count: int = visual.get_child_count()
	for i in range(101):
		visual.update_visual(0.016, 0.0, 0.0, i / 100.0, {"G1": true, "G2": true, "G3": true})
	assert(visual.get_child_count() == node_count, "Animation must not accumulate nodes")
	assert(is_zero_approx(visual._table_hinge.rotation.z))
	assert(visual._winch.visible and visual._crane.visible and visual._battery_upgrade.visible)
	assert(visual._hook_line.position.is_finite())
	assert(visual._hook_line.position.x > 1.0, "Deployed crane reaches workshop side")
	visual.set_lights(true)
	assert(visual._headlights.size() == 2 and visual._headlights[0].visible)
	assert(visual._headlights[0].shadow_enabled and not visual._headlights[1].shadow_enabled)
	visual.set_lights(false)
	assert(not visual._headlights[0].visible)
	print("VEHICLE_CONTRACT_OK: GLB read, four wheel pivots, front steering, rolling, stow/deploy, upgrades, crane reach, stable nodes, two lights.")
	visual.queue_free()
	quit(0)
