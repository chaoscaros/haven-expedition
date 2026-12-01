extends SceneTree
## Headless material/geometry acceptance. Does not replace actual GL shader review.

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	assert(doc.append_from_file("res://assets/vehicle/expedition_truck.glb",state)==OK)
	var body := doc.generate_scene(state)
	var visual = load("res://scripts/vehicle_visual.gd").new()
	root.add_child(visual)
	visual._body=body
	visual.add_child(body)
	visual.setup()
	assert(visual._wheels.size()==4 and visual._spins.size()==4)
	assert(visual._headlamp_lenses.size()==1,"Both headlamp lenses share one authored material surface")
	assert(visual._noise_texture.get_width()==512 and visual._noise_texture.get_height()==512)
	visual.set_lights(false)
	assert(is_zero_approx(visual._headlamp_lenses[0].get_shader_parameter("emission_strength")))
	visual.set_lights(true)
	assert(visual._headlamp_lenses[0].get_shader_parameter("emission_strength")>1.0)
	var count_before: int = visual.get_child_count()
	for i in range(61):
		visual.update_visual(0.016,4.0,0.4,i/60.0,{"G1":true,"G2":true,"G3":true})
	assert(visual.get_child_count()==count_before)
	assert(is_zero_approx(visual._table_hinge.rotation.z))
	assert(visual._winch.visible and visual._crane.visible and visual._battery_upgrade.visible)
	var budget: Dictionary = visual.visual_budget
	assert(budget.after_rigid_batching.surfaces < budget.before_rigid_batching.surfaces)
	assert(budget.after_rigid_batching.triangles == budget.before_rigid_batching.triangles)
	var lights: Array[Node] = visual.find_children("*","Light3D",true,false)
	var headlights := 0
	var workshop_lights := 0
	var shadow_lights := 0
	var light_inventory: Array[Dictionary] = []
	for light: Light3D in lights:
		if light is SpotLight3D: headlights += 1
		if light == visual._work_light: workshop_lights += 1
		if light.shadow_enabled: shadow_lights += 1
		light_inventory.append({"name":str(light.name),"type":light.get_class(),"casts_shadow":light.shadow_enabled})
	assert(headlights == 2 and workshop_lights == 1 and lights.size() == 3)
	assert(shadow_lights == 1)
	var report := {"headless_checks":"passed","gpu_render_tested":false,"geometry":budget,"glass_extra_depth_prepass_surfaces":1,"texture_size":[512,512],"lights":lights.size(),"headlights":headlights,"workshop_lights":workshop_lights,"total_lights":lights.size(),"shadow_casting_lights":shadow_lights,"light_inventory":light_inventory,"notes":"Geometry totals include every upgrade and do not include shadow passes/culling. Lights are actual instantiated nodes: two spot headlights and one omni workshop lamp. Actual Compatibility shader compilation and screenshots remain the main-agent visual acceptance."}
	var output := FileAccess.open("res://assets/vehicle/vehicle_material_check.json",FileAccess.WRITE)
	output.store_string(JSON.stringify(report,"\t"))
	print("VEHICLE_MATERIAL_CHECK ",JSON.stringify(report))
	visual.queue_free()
	quit(0)
