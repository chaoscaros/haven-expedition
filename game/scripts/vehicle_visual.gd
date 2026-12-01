extends Node3D
class_name ExpeditionVehicleVisual
## Compact expedition workshop; Godot forward -Z, origin at ground centre.
## setup() is called after add_child(). deployment is always owned by gameplay.

const BODY_PATH := "res://assets/vehicle/expedition_truck.glb"
const WHEEL_RADIUS := 0.49
const SURFACE_SHADER := preload("res://assets/vehicle/vehicle_surface.gdshader")
const GLASS_SHADER := preload("res://assets/vehicle/vehicle_glass.gdshader")
const NOISE_PATH := "res://assets/vehicle/vehicle_surface_noise.png"
var _ready_once := false
var _body: Node3D
var _wheels: Array[Node3D] = []
var _spins: Array[Node3D] = []
var _table_hinge: Node3D
var _canopy_hinge: Node3D
var _table_supports: Array[Node3D] = []
var _canopy_supports: Array[Node3D] = []
var _winch: Node3D
var _crane: Node3D
var _crane_shoulder: Node3D
var _crane_elbow: Node3D
var _hook_line: Node3D
var _battery_upgrade: Node3D
var _work_light: OmniLight3D
var _headlights: Array[SpotLight3D] = []
var _lights_enabled := false
var _wheel_roll := 0.0
var _materials: Dictionary = {}
var _noise_texture: Texture2D
var _headlamp_lenses: Array[ShaderMaterial] = []
var visual_budget: Dictionary = {}

func setup() -> void:
	if _ready_once:
		return
	_ready_once = true
	_make_materials()
	if not is_instance_valid(_body) and ResourceLoader.exists(BODY_PATH):
		var packed := load(BODY_PATH) as PackedScene
		if packed:
			_body = packed.instantiate() as Node3D
			add_child(_body)
	if not is_instance_valid(_body):
		_build_fallback()
	_apply_body_materials(_body)
	for wheel_name in ["Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR"]:
		var wheel := _body.find_child(wheel_name, true, false) as Node3D
		var spin := _body.find_child(wheel_name + "_Spin", true, false) as Node3D
		if wheel and spin:
			_wheels.append(wheel)
			_spins.append(spin)
	_build_workshop()
	_build_winch()
	_build_crane()
	_build_electrical_upgrade()
	_build_lights()
	visual_budget["before_rigid_batching"] = _measure_geometry(self)
	_batch_dynamic_meshes(self)
	visual_budget["after_rigid_batching"] = _measure_geometry(self)
	update_visual(0.0, 0.0, 0.0, 0.0, {})

func _measure_geometry(node: Node3D) -> Dictionary:
	var result := {"meshes":0, "surfaces":0, "triangles":0}
	if node is MeshInstance3D and node.mesh:
		result.meshes = 1
		result.surfaces = node.mesh.get_surface_count()
		result.triangles = node.mesh.get_faces().size() / 3
	for child in node.get_children():
		if child is Node3D:
			var sub := _measure_geometry(child)
			for key in result:
				result[key] += sub[key]
	return result

func _material(key: String, color: Color, metallic: float, roughness: float, glow := 0.0) -> void:
	var m := ShaderMaterial.new()
	m.shader = GLASS_SHADER if key == "glass" else SURFACE_SHADER
	m.set_shader_parameter("surface_noise", _noise_texture)
	if key != "glass":
		m.set_shader_parameter("base_color", color)
		m.set_shader_parameter("metalness", metallic)
		m.set_shader_parameter("base_roughness", roughness)
		m.set_shader_parameter("emission_color", color)
		m.set_shader_parameter("emission_strength", glow)
		m.set_shader_parameter("wear_amount", 0.24 if key in ["olive", "paint_faded", "orange"] else 0.07)
		m.set_shader_parameter("bump_amount", 0.00022 if key in ["rubber", "canvas", "seat"] else 0.00010)
		m.set_shader_parameter("grain_scale", 5.2 if key in ["rubber", "canvas", "seat"] else 2.6)
		m.set_shader_parameter("color_variation", 0.055 if key == "rubber" else 0.075)
		m.set_shader_parameter("rubber_surface", key == "rubber")
	_materials[key] = m

func _make_materials() -> void:
	if ResourceLoader.exists(NOISE_PATH):
		_noise_texture = load(NOISE_PATH) as Texture2D
	if not _noise_texture:
		var img := Image.load_from_file(NOISE_PATH)
		if img:
			img.generate_mipmaps()
			_noise_texture = ImageTexture.create_from_image(img)
	_material("olive", Color("#606b58"), 0.10, 0.43)
	_material("paint_faded", Color("#737c65"), 0.08, 0.46)
	_material("steel", Color("#353d3c"), 0.75, 0.42)
	_material("edge", Color("#87918f"), 0.82, 0.34)
	_material("rubber", Color("#202421"), 0.0, 0.86)
	_material("orange", Color("#a76532"), 0.10, 0.49)
	_material("canvas", Color("#63664e"), 0.0, 0.93)
	_material("seat", Color("#303832"), 0.0, 0.96)
	_material("glass", Color("#314b55"), 0.08, 0.14)
	_material("headlamp", Color("#c8bd92"), 0.05, 0.22)
	_material("tail", Color("#65251e"), 0.08, 0.29, 0.08)
	_material("markings", Color("#d0c9a9"), 0.02, 0.74)
	_material("light", Color(1.0, 0.79, 0.40), 0.0, 0.3, 1.15)
	_material("charge", Color(0.07, 0.68, 0.88), 0.0, 0.2, 1.8)

func _rest_transform(node: Node3D) -> Transform3D:
	var result := Transform3D.IDENTITY
	var cursor: Node = node
	while cursor != self and cursor is Node3D:
		result = (cursor as Node3D).transform * result
		cursor = cursor.get_parent()
	return result

func _apply_body_materials(node: Node3D) -> void:
	var names := {
		"Warm olive powdercoat":"olive", "Cab upper sun faded paint":"paint_faded",
		"Graphite steel":"steel", "Worn machined edges":"edge", "Rubber and seals":"rubber",
		"Blue smoke cab glazing":"glass", "Safety ochre":"orange", "Khaki canvas":"canvas",
		"Charcoal cloth seats":"seat", "Warm headlamp lens":"headlamp", "Red rear lens":"tail",
		"Fleet stencil paint":"markings"
	}
	var dirt := {"olive":0.36,"paint_faded":0.22,"steel":0.28,"edge":0.18,"rubber":0.24,"orange":0.15,"canvas":0.04,"seat":0.0,"headlamp":0.04,"tail":0.07,"markings":0.16}
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		for surface in range(mi.mesh.get_surface_count()):
			var source := mi.mesh.surface_get_material(surface)
			if not source or not names.has(source.resource_name):
				continue
			var key: String = names[source.resource_name]
			var improved := _materials[key].duplicate() as ShaderMaterial
			improved.resource_name = "Vehicle " + key
			improved.set_shader_parameter("rest_pose", _rest_transform(mi))
			if key != "glass":
				improved.set_shader_parameter("dirt_amount", dirt.get(key, 0.0))
				var arrays := mi.mesh.surface_get_arrays(surface)
				improved.set_shader_parameter("authored_edge_mask", arrays[Mesh.ARRAY_COLOR] != null and not arrays[Mesh.ARRAY_COLOR].is_empty())
			mi.set_surface_override_material(surface, improved)
			if key == "headlamp":
				improved.set_shader_parameter("emission_color", Color(1.0, 0.82, 0.53))
				_headlamp_lenses.append(improved)
	for child in node.get_children():
		if child is Node3D:
			_apply_body_materials(child)

func _batch_dynamic_meshes(parent: Node3D) -> void:
	# Merge only rigid meshes sharing an articulation parent and material. Keep all
	# wheel/hinge/shoulder/elbow pivots intact; no per-frame allocations or new passes.
	var groups: Dictionary = {}
	for child in parent.get_children():
		if child == _body:
			continue
		if child is MeshInstance3D:
			var item := child as MeshInstance3D
			var material := item.material_override
			if material and item.mesh.get_surface_count() == 1:
				if not groups.has(material): groups[material] = []
				groups[material].append(item)
		elif child is Node3D:
			_batch_dynamic_meshes(child)
	for material in groups:
		var meshes: Array = groups[material]
		if meshes.size() < 2:
			continue
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_material(material)
		for item: MeshInstance3D in meshes:
			surface.append_from(item.mesh, 0, item.transform)
		var merged := MeshInstance3D.new()
		merged.name = "VehicleRigidBatch"
		merged.mesh = surface.commit()
		parent.add_child(merged)
		for item: MeshInstance3D in meshes:
			parent.remove_child(item)
			item.free()

func _pivot(node_name: String, parent: Node3D, pos: Vector3) -> Node3D:
	var node := Node3D.new()
	node.name = node_name
	parent.add_child(node)
	node.position = pos
	return node

func _box(node_name: String, parent: Node3D, pos: Vector3, size: Vector3, material_key: String) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = mesh
	instance.material_override = _materials[material_key]
	parent.add_child(instance)
	instance.position = pos
	return instance

func _cylinder(node_name: String, parent: Node3D, pos: Vector3, radius: float, height: float, material_key: String, axis := Vector3.UP) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 16
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = mesh
	instance.material_override = _materials[material_key]
	parent.add_child(instance)
	instance.position = pos
	if absf(axis.dot(Vector3.UP)) < 0.999:
		instance.quaternion = Quaternion(Vector3.UP, axis.normalized())
	return instance

func _beam(node_name: String, parent: Node3D, a: Vector3, b: Vector3, radius: float, key: String) -> Node3D:
	return _cylinder(node_name, parent, (a + b) * 0.5, radius, a.distance_to(b), key, (b-a).normalized())

func _build_workshop() -> void:
	# A single hinged side panel becomes a work surface. Width is 0.80 m.
	_table_hinge = _pivot("SidePlatformHinge", self, Vector3(0.97, 1.13, 0.74))
	_box("WorkSurface", _table_hinge, Vector3(0.40, 0.0, 0.0), Vector3(0.80, 0.065, 2.15), "edge")
	_box("PlatformOuterLip", _table_hinge, Vector3(0.79, 0.035, 0.0), Vector3(0.035, 0.06, 2.15), "steel")
	for z in [-1.04, 1.04]:
		_box("PlatformEndCap", _table_hinge, Vector3(0.40, 0.035, z), Vector3(0.80, 0.06, 0.035), "steel")
	for z in [-0.67, 0.67]:
		var hinge := _pivot("PlatformStay", self, Vector3(0.98, 0.67, 0.74 + z))
		_cylinder("TelescopicStay", hinge, Vector3(0.0, 0.38, 0.0), 0.025, 0.76, "edge")
		_table_supports.append(hinge)
	for z in [-0.85, 0.85]:
		_cylinder("PlatformHingePin", self, Vector3(0.98, 1.13, 0.74 + z), 0.045, 0.15, "steel", Vector3.FORWARD)
	# Roof panel folds down over the tool wall; it does not create interior volume.
	_canopy_hinge = _pivot("WeatherCanopyHinge", self, Vector3(0.88, 2.28, 0.74))
	_box("FoldableWeatherShield", _canopy_hinge, Vector3(0.43, 0.0, 0.0), Vector3(0.86, 0.035, 2.18), "canvas")
	for z in [-1.07, 0.0, 1.07]:
		_box("CanopyRib", _canopy_hinge, Vector3(0.43, -0.028, z), Vector3(0.88, 0.045, 0.035), "steel")
	_box("CanopyDripEdge", _canopy_hinge, Vector3(0.855, -0.012, 0.0), Vector3(0.035, 0.075, 2.18), "steel")
	_box("WorkLightBar", _canopy_hinge, Vector3(0.49, -0.05, 0.0), Vector3(0.06, 0.018, 0.70), "light")
	for z in [-0.94, 0.94]:
		var stay := _pivot("CanopyStay", self, Vector3(0.90, 1.64, 0.74 + z))
		_cylinder("CanopyPiston", stay, Vector3(0.0, 0.45, 0.0), 0.016, 0.90, "edge")
		_canopy_supports.append(stay)
	_work_light = OmniLight3D.new()
	_work_light.name = "WorkshopLamp"
	_work_light.light_color = Color(1.0, 0.76, 0.43)
	_work_light.light_energy = 0.8
	_work_light.omni_range = 3.4
	_work_light.shadow_enabled = false
	add_child(_work_light)
	_work_light.position = Vector3(1.30, 2.12, 0.70)

func _build_winch() -> void:
	_winch = _pivot("G1_RecoveryWinch", self, Vector3(0.0, 0.97, -2.33))
	_box("WinchMount", _winch, Vector3.ZERO, Vector3(0.66, 0.16, 0.24), "steel")
	_cylinder("CableDrum", _winch, Vector3(0.0, 0.11, -0.02), 0.09, 0.35, "edge", Vector3.RIGHT)
	for x in [-0.24, 0.24]:
		_box("WinchCheek", _winch, Vector3(x, 0.10, 0.0), Vector3(0.11, 0.24, 0.24), "steel")
	for x in [-0.13, -0.10, -0.07, -0.04, -0.01, 0.02, 0.05, 0.08, 0.11]:
		_cylinder("CableWinding", _winch, Vector3(x, 0.11, -0.02), 0.098, 0.012, "rubber", Vector3.RIGHT)
	_cylinder("Fairlead", _winch, Vector3(0.0, 0.025, -0.15), 0.028, 0.30, "edge", Vector3.RIGHT)
	_beam("RecoveryStrap", _winch, Vector3(0.06, 0.02, -0.18), Vector3(0.06, -0.24, -0.18), 0.025, "orange")
	_cylinder("TowHook", _winch, Vector3(0.06, -0.23, -0.18), 0.06, 0.04, "orange", Vector3.FORWARD)

func _build_crane() -> void:
	_crane = _pivot("G2_FoldingCrane", self, Vector3(-0.26, 1.13, 1.62))
	_cylinder("Turntable", _crane, Vector3(0.0, 0.08, 0.0), 0.24, 0.16, "steel")
	_cylinder("CranePedestal", _crane, Vector3(0.0, 0.39, 0.0), 0.13, 0.55, "orange")
	_box("HydraulicHousing", _crane, Vector3(-0.20, 0.35, 0.0), Vector3(0.19, 0.44, 0.32), "steel")
	_crane_shoulder = _pivot("CraneShoulder", _crane, Vector3(0.0, 0.68, 0.0))
	_box("MainBoom", _crane_shoulder, Vector3(0.0, 0.55, 0.0), Vector3(0.16, 1.10, 0.21), "orange")
	_box("BoomWearStrip", _crane_shoulder, Vector3(0.085, 0.54, 0.0), Vector3(0.012, 0.81, 0.11), "steel")
	_cylinder("ShoulderPin", _crane_shoulder, Vector3.ZERO, 0.11, 0.30, "edge", Vector3.FORWARD)
	_beam("HydraulicRam", _crane_shoulder, Vector3(-0.17, 0.08, 0.0), Vector3(-0.17, 0.70, 0.0), 0.045, "steel")
	_beam("PistonRod", _crane_shoulder, Vector3(-0.17, 0.70, 0.0), Vector3(-0.11, 0.94, 0.0), 0.024, "edge")
	_crane_elbow = _pivot("CraneElbow", _crane_shoulder, Vector3(0.0, 1.07, 0.0))
	_box("OuterBoom", _crane_elbow, Vector3(0.0, 0.46, 0.0), Vector3(0.13, 0.92, 0.16), "orange")
	_cylinder("ElbowPin", _crane_elbow, Vector3.ZERO, 0.095, 0.24, "steel", Vector3.FORWARD)
	_box("TelescopicTip", _crane_elbow, Vector3(0.0, 0.96, 0.0), Vector3(0.085, 0.25, 0.10), "edge")
	_hook_line = _pivot("CraneHookCable", self, Vector3.ZERO)
	_beam("HookCable", _hook_line, Vector3.ZERO, Vector3(0.0, -0.45, 0.0), 0.009, "steel")
	_box("HookBlock", _hook_line, Vector3(0.0, -0.46, 0.0), Vector3(0.11, 0.13, 0.09), "orange")
	_cylinder("LiftingHook", _hook_line, Vector3(0.0, -0.57, 0.0), 0.055, 0.025, "steel", Vector3.FORWARD)

func _build_electrical_upgrade() -> void:
	_battery_upgrade = _pivot("G3_AuxiliaryPower", self, Vector3(-0.94, 0.81, 0.74))
	_box("PowerPack", _battery_upgrade, Vector3.ZERO, Vector3(0.16, 0.31, 0.69), "steel")
	for z in [-0.24, -0.16, -0.08, 0.0, 0.08, 0.16, 0.24]:
		_box("CoolingFin", _battery_upgrade, Vector3(-0.09, 0.0, z), Vector3(0.025, 0.23, 0.018), "edge")
	for z in [-0.12, -0.04, 0.04, 0.12]:
		_box("ChargeStatus", _battery_upgrade, Vector3(-0.11, 0.10, z), Vector3(0.015, 0.025, 0.045), "charge")

func _build_lights() -> void:
	for x in [-0.66, 0.66]:
		var lamp := SpotLight3D.new()
		lamp.name = "HeadlightLeft" if x < 0.0 else "HeadlightRight"
		lamp.light_color = Color(1.0, 0.88, 0.64)
		lamp.light_energy = 3.3
		lamp.spot_range = 22.0
		lamp.spot_angle = 32.0
		lamp.spot_angle_attenuation = 0.55
		lamp.shadow_enabled = x < 0.0
		add_child(lamp)
		lamp.position = Vector3(x, 1.37, -2.26)
		lamp.rotation.x = deg_to_rad(-6.0)
		_headlights.append(lamp)
	set_lights(_lights_enabled)

func set_lights(enabled: bool) -> void:
	_lights_enabled = enabled
	for lamp in _headlights:
		lamp.visible = enabled
	for lens in _headlamp_lenses:
		lens.set_shader_parameter("emission_strength", 1.65 if enabled else 0.0)

func update_visual(delta: float, speed: float, steer: float, deployment: float, upgrades: Dictionary) -> void:
	if not _ready_once:
		return
	var d := smoothstep(0.0, 1.0, clampf(deployment, 0.0, 1.0))
	_wheel_roll = fmod(_wheel_roll - speed * maxf(delta, 0.0) / WHEEL_RADIUS, TAU)
	for i in range(_wheels.size()):
		_wheels[i].rotation.y = clampf(steer, -1.0, 1.0) * 0.46 if i < 2 else 0.0
		_spins[i].rotation.x = _wheel_roll
	# In stow position, lower panel folds up; upper weather panel folds down.
	_table_hinge.rotation.z = lerpf(PI * 0.5, 0.0, d)
	_canopy_hinge.rotation.z = lerpf(-PI * 0.5, 0.045, d)
	for stay in _table_supports:
		var target := _table_hinge.transform * Vector3(0.70, -0.04, stay.position.z - _table_hinge.position.z)
		var offset := target - stay.position
		stay.quaternion = Quaternion(Vector3.UP, offset.normalized())
		stay.scale.y = offset.length() / 0.76
		stay.visible = d > 0.04
	for stay in _canopy_supports:
		var target := _canopy_hinge.transform * Vector3(0.74, -0.03, stay.position.z - _canopy_hinge.position.z)
		var offset := target - stay.position
		stay.quaternion = Quaternion(Vector3.UP, offset.normalized())
		stay.scale.y = offset.length() / 0.90
		stay.visible = d > 0.04
	_winch.visible = bool(upgrades.get("G1", false))
	_crane.visible = bool(upgrades.get("G2", false))
	_hook_line.visible = _crane.visible
	_crane_shoulder.rotation.z = lerpf(0.90, -0.67, d)
	_crane_elbow.rotation.z = lerpf(2.23, -0.53, d)
	_hook_line.position = (_crane.transform * _crane_shoulder.transform * _crane_elbow.transform) * Vector3(0.0, 1.08, 0.0)
	_hook_line.scale.y = lerpf(0.30, 1.0, d)
	_battery_upgrade.visible = bool(upgrades.get("G3", false))
	_work_light.visible = d > 0.20
	_work_light.light_energy = d * (1.2 if _battery_upgrade.visible else 0.65)

func _build_fallback() -> void:
	# Temporary first-import fallback; production uses the authored GLB above.
	_body = _pivot("TemporaryImportFallback", self, Vector3.ZERO)
	_box("Chassis", _body, Vector3(0.0, 0.64, 0.0), Vector3(1.65, 0.25, 4.1), "steel")
	_box("Cab", _body, Vector3(0.0, 1.43, -1.28), Vector3(1.82, 1.10, 1.47), "olive")
	_box("Glass", _body, Vector3(0.0, 1.76, -2.02), Vector3(1.58, 0.48, 0.02), "glass")
	_box("Roof", _body, Vector3(0.0, 2.13, -1.28), Vector3(1.92, 0.12, 1.55), "olive")
	_box("CargoBed", _body, Vector3(0.0, 1.02, 0.79), Vector3(1.89, 0.20, 2.50), "olive")
	for entry in [["FL", -0.94, -1.40], ["FR", 0.94, -1.40], ["RL", -0.94, 1.30], ["RR", 0.94, 1.30]]:
		var wheel := _pivot("Wheel_" + str(entry[0]), _body, Vector3(float(entry[1]), 0.49, float(entry[2])))
		var spin := _pivot(wheel.name + "_Spin", wheel, Vector3.ZERO)
		_cylinder("Tire", spin, Vector3.ZERO, 0.48, 0.31, "rubber", Vector3.RIGHT)
		_cylinder("Hub", spin, Vector3(signf(float(entry[1])) * 0.17, 0.0, 0.0), 0.25, 0.045, "edge", Vector3.RIGHT)
