extends Node3D
## Original, opaque facility props. Gameplay owns placement, payment and work time.
## setup once; call set_work from the existing work controller. No autonomous tick.

const FOOTPRINT := Vector2(1.8, 1.4)
const COLLIDER_SIZE := Vector3(1.68, 1.10, 1.22)
const FRONT := Vector3(0.0, 0.8, 1.15)
var kind := ""
var work_progress := -1.0
var collision_body: StaticBody3D
var _materials: Dictionary = {}
var _moving: Dictionary = {}
var _rests: Dictionary = {}
var _built := false

func setup(facility_kind: String, world: Node3D) -> void:
	if _built:
		return
	if facility_kind not in ["fuel_rack", "service_bench"]:
		push_warning("Unknown facility visual: " + facility_kind)
		return
	kind = facility_kind
	set_meta("facility_kind", kind)
	for material_key in ["wood", "wood_dark", "steel", "iron", "rust", "yellow", "white"]:
		_materials[material_key] = world.surface_material(material_key)
	var fixtures := Node3D.new()
	fixtures.name = "Fixtures"
	add_child(fixtures)
	if kind == "fuel_rack":
		_fuel_rack(fixtures)
	else:
		_service_bench(fixtures)
	_merge(fixtures)
	for pivot: Node3D in _moving.values():
		_merge(pivot)
		_rests[pivot] = pivot.transform
	collision_body = StaticBody3D.new()
	collision_body.name = "FacilityCollider"
	collision_body.set_meta("facility_kind", kind)
	add_child(collision_body)
	var collision := CollisionShape3D.new()
	collision.name = "RaisedBody"
	var shape := BoxShape3D.new()
	shape.size = COLLIDER_SIZE
	collision.shape = shape
	collision.position.y = 0.85
	collision_body.add_child(collision)
	_built = true
	set_work(-1.0)

func interaction_offset() -> Vector3:
	return FRONT

func set_work(progress: float) -> void:
	if not _built:
		return
	# Invalid samples reset safely, without ever putting NaNs into transforms.
	work_progress = clampf(progress, 0.0, 1.0) if is_finite(progress) and progress >= 0.0 else -1.0
	for pivot: Node3D in _rests:
		pivot.transform = _rests[pivot]
	if work_progress < 0.0:
		return
	var phase := work_progress * TAU * 3.0
	if _moving.has("pump"):
		_moving.pump.rotation.z += sin(phase) * 0.40
	if _moving.has("tool"):
		_moving.tool.rotation.y += sin(phase) * 0.38
		_moving.tool.position.y += (1.0 - cos(phase)) * 0.012
	if _moving.has("needle"):
		_moving.needle.rotation.z += lerpf(0.65, -0.85, work_progress)

func _fuel_rack(parent: Node3D) -> void:
	# Bolted rack, high enough that a player-built floor covers only its feet.
	for x in [-0.73, 0.73]:
		for z in [-0.51, 0.51]:
			_box(parent, Vector3(x, 0.035, z), Vector3(0.20, 0.07, 0.18), "steel")
			_box(parent, Vector3(x, 0.67, z), Vector3(0.065, 1.27, 0.065), "iron")
		_box(parent, Vector3(x, 0.35, 0), Vector3(0.085, 0.07, 1.10), "steel")
	_box(parent, Vector3(0, 0.33, 0), Vector3(1.60, 0.085, 1.12), "steel")
	_box(parent, Vector3(0, 0.42, 0.55), Vector3(1.60, 0.14, 0.045), "iron")
	_box(parent, Vector3(0, 1.28, -0.51), Vector3(1.60, 0.065, 0.065), "steel")
	for x in [-0.73, 0.73]:
		_box(parent, Vector3(x, 1.43, -0.51), Vector3(0.05, 0.35, 0.05), "iron")
	_box(parent, Vector3(0, 1.59, -0.51), Vector3(1.52, 0.05, 0.055), "steel")
	for x in [-0.35, 0.35]:
		_barrel(parent, Vector3(x, 0.38, -0.03))
	# One slim reserve can occupies the rear gap between the two drums.
	_box(parent, Vector3(0, 0.61, -0.36), Vector3(0.17, 0.44, 0.24), "yellow")
	_box(parent, Vector3(0, 0.84, -0.36), Vector3(0.12, 0.035, 0.12), "iron")
	_cylinder(parent, Vector3(0.043, 0.87, -0.36), 0.026, 0.035, "steel")
	# Pump barrel and fixed delivery tube. Hose is a coarse solid tube, not alpha.
	_cylinder(parent, Vector3(0, 1.13, 0.08), 0.065, 0.45, "steel")
	_cylinder(parent, Vector3(0, 0.91, 0.08), 0.11, 0.045, "iron")
	_rod(parent, Vector3(0, 1.30, 0.08), Vector3(-0.17, 1.30, 0.08), 0.032, "steel")
	_hose(parent, [Vector3(-0.17,1.30,0.08),Vector3(-0.30,1.21,0.27),Vector3(-0.60,0.99,0.39),Vector3(-0.65,0.63,0.42),Vector3(-0.44,0.47,0.48),Vector3(-0.12,0.47,0.48),Vector3(0.12,0.70,0.49),Vector3(0.28,1.02,0.44)], 0.022, "iron")
	_rod(parent, Vector3(0.28,1.02,0.44), Vector3(0.39,1.13,0.38), 0.033, "steel")
	_box(parent, Vector3(0.25, 1.03, 0.44), Vector3(0.10, 0.13, 0.07), "iron", Vector3(0,0,-0.35))
	var pump := _pivot("pump", Vector3(0, 1.38, 0.08))
	_box(pump, Vector3(0.23, 0, 0), Vector3(0.48, 0.045, 0.05), "steel")
	_cylinder(pump, Vector3(0.46, 0, 0), 0.036, 0.18, "iron", Vector3(PI*0.5,0,0))
	_gauge(parent, Vector3(0, 1.13, 0.22), 0.084)
	_sign(parent, "燃料补给", Vector3(0, 1.45, -0.463), Vector2(0.62,0.20))
	# Embedded warning chevrons, not a floating interaction marker.
	for x in [-0.57, 0.57]:
		_box(parent, Vector3(x,0.42,0.576), Vector3(0.065,0.095,0.008), "yellow", Vector3(0,0,-0.4))

func _barrel(parent: Node3D, bottom: Vector3) -> void:
	_cylinder(parent, bottom + Vector3(0,0.36,0), 0.255, 0.72, "rust", Vector3.ZERO, 16)
	for y in [0.035,0.22,0.52,0.695]:
		_cylinder(parent, bottom + Vector3(0,y,0), 0.263, 0.028, "iron", Vector3.ZERO, 16)
	_cylinder(parent, bottom + Vector3(0,0.723,0), 0.245, 0.018, "steel", Vector3.ZERO, 16)
	_cylinder(parent, bottom + Vector3(0.13,0.741,0.05), 0.036, 0.024, "iron")
	_box(parent, bottom + Vector3(0,0.38,0.252), Vector3(0.14,0.17,0.01), "yellow")
	_box(parent, bottom + Vector3(0,0.40,0.260), Vector3(0.014,0.065,0.008), "iron")
	_box(parent, bottom + Vector3(0,0.349,0.260), Vector3(0.018,0.017,0.008), "iron")

func _service_bench(parent: Node3D) -> void:
	for x in [-0.72,0.72]:
		for z in [-0.48,0.48]:
			_box(parent, Vector3(x,0.035,z), Vector3(0.15,0.07,0.15), "steel")
			_box(parent, Vector3(x,0.48,z), Vector3(0.075,0.89,0.075), "iron")
	_box(parent, Vector3(0,0.32,0), Vector3(1.45,0.07,1.03), "wood_dark")
	_box(parent, Vector3(0,0.88,0), Vector3(1.60,0.10,1.09), "steel")
	_box(parent, Vector3(0,0.97,0), Vector3(1.72,0.10,1.18), "wood")
	_box(parent, Vector3(0,1.02,0.575), Vector3(1.72,0.035,0.035), "steel")
	# Deep drawer cabinet on the left; open lower shelf on the right.
	_box(parent, Vector3(-0.39,0.62,-0.02), Vector3(0.64,0.46,0.92), "rust")
	for y in [0.52,0.73]:
		_box(parent, Vector3(-0.39,y,0.46), Vector3(0.60,0.18,0.04), "steel")
		_box(parent, Vector3(-0.39,y,0.492), Vector3(0.22,0.035,0.04), "iron")
	_box(parent, Vector3(0.38,0.40,-0.18), Vector3(0.47,0.10,0.46), "wood_dark")
	_box(parent, Vector3(0.38,0.475,-0.18), Vector3(0.36,0.05,0.36), "yellow")
	# Backboard with narrow metal edging and individually recognizable tools.
	_box(parent, Vector3(0,1.37,-0.54), Vector3(1.54,0.65,0.055), "wood_dark")
	for x in [-0.78,0.78]:
		_box(parent, Vector3(x,1.35,-0.54), Vector3(0.045,0.73,0.065), "iron")
	_box(parent, Vector3(0,1.71,-0.54), Vector3(1.60,0.045,0.065), "steel")
	for x in [-0.18,0.03,0.24]:
		_wrench(parent, Vector3(x,1.28,-0.494), 0.22, "steel")
	_box(parent, Vector3(0.52,1.28,-0.49), Vector3(0.045,0.27,0.03), "wood")
	_box(parent, Vector3(0.52,1.42,-0.47), Vector3(0.22,0.08,0.08), "steel")
	_gauge(parent, Vector3(-0.54,1.43,-0.45), 0.10)
	_sign(parent, "机械养护", Vector3(0.23,1.60,-0.497), Vector2(0.66,0.16))
	# Bench vise with separated jaws, screw and a resting ratchet at its fastener.
	_box(parent, Vector3(0.43,1.07,0.16), Vector3(0.39,0.10,0.31), "rust")
	_box(parent, Vector3(0.43,1.17,0.12), Vector3(0.20,0.15,0.26), "steel")
	for z in [-0.035,0.16]:
		_box(parent, Vector3(0.43,1.25,z), Vector3(0.33,0.08,0.065), "iron")
	_rod(parent, Vector3(0.43,1.16,0.12), Vector3(0.43,1.16,0.45), 0.025, "steel")
	_rod(parent, Vector3(0.43,1.06,0.45), Vector3(0.43,1.28,0.45), 0.017, "iron")
	var tool := _pivot("tool", Vector3(0.43,1.30,0.12))
	_cylinder(tool, Vector3.ZERO, 0.055, 0.028, "steel")
	_box(tool, Vector3(-0.16,0,0), Vector3(0.31,0.025,0.035), "steel")
	_box(tool, Vector3(-0.29,0,0), Vector3(0.13,0.035,0.055), "iron")
	# Small oil bottle and folded working cloth stay behind the interaction edge.
	_cylinder(parent, Vector3(-0.45,1.105,0.05), 0.055, 0.17, "yellow")
	_cylinder(parent, Vector3(-0.45,1.205,0.05), 0.027, 0.035, "iron")
	_box(parent, Vector3(-0.19,1.035,0.30), Vector3(0.25,0.025,0.21), "wood_dark", Vector3(0,0.18,0))

func _gauge(parent: Node3D, p: Vector3, radius: float) -> void:
	_cylinder(parent, p, radius, 0.052, "steel", Vector3(PI*0.5,0,0), 16)
	_cylinder(parent, p+Vector3(0,0,0.030), radius*0.83, 0.009, "white", Vector3(PI*0.5,0,0), 16)
	for i in range(7):
		var angle := lerpf(-PI*0.70,PI*0.70,float(i)/6.0)
		var offset := Vector3(sin(angle)*radius*0.61,cos(angle)*radius*0.61,0.037)
		_box(parent, p+offset, Vector3(0.006,radius*0.16,0.006), "iron", Vector3(0,0,-angle))
	var needle := _pivot("needle", p+Vector3(0,0,0.046))
	_box(needle, Vector3(0,radius*0.23,0), Vector3(0.009,radius*0.58,0.006), "iron")
	_cylinder(needle, Vector3.ZERO, 0.012, 0.011, "iron", Vector3(PI*0.5,0,0))

func _wrench(parent: Node3D, p: Vector3, length: float, material: String) -> void:
	_box(parent, p, Vector3(0.022,length,0.023), material)
	_box(parent, p+Vector3(0,length*0.5,0), Vector3(0.08,0.035,0.025), material)
	for x in [-0.032,0.032]:
		_box(parent, p+Vector3(x,length*0.5+0.03,0), Vector3(0.016,0.05,0.025), material)
	_box(parent, p+Vector3(0,-length*0.5,0), Vector3(0.055,0.045,0.025), material)

func _sign(parent: Node3D, text: String, p: Vector3, dimensions: Vector2) -> void:
	_box(parent,p-Vector3(0,0,0.012),Vector3(dimensions.x,dimensions.y,0.025),"yellow")
	var sign := Label3D.new()
	sign.name = "EmbeddedFacilitySign"
	sign.text = text
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC"])
	sign.font = font
	sign.font_size = 32
	sign.pixel_size = 0.0028
	sign.outline_size = 0
	sign.modulate = Color("202a2d")
	sign.position = p+Vector3(0,0,0.004)
	sign.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	sign.no_depth_test = false
	sign.visibility_range_end = 12.0
	sign.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(sign)

func _pivot(id: String, p: Vector3) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = "Moving_"+id
	pivot.position = p
	add_child(pivot)
	_moving[id] = pivot
	return pivot

func _box(parent: Node3D, p: Vector3, dimensions: Vector3, material: String, rotation := Vector3.ZERO) -> void:
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	_mesh(parent,mesh,p,material,rotation)

func _cylinder(parent: Node3D, p: Vector3, radius: float, height: float, material: String, rotation := Vector3.ZERO, segments := 12) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	_mesh(parent,mesh,p,material,rotation)

func _rod(parent: Node3D, a: Vector3, b: Vector3, radius: float, material: String) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = a.distance_to(b)
	mesh.radial_segments = 8
	mesh.rings = 1
	var node := _mesh(parent,mesh,(a+b)*0.5,material,Vector3.ZERO)
	var direction := (b-a).normalized()
	node.basis = Basis(Quaternion(Vector3.UP,direction))

func _hose(parent: Node3D, points: Array, radius: float, material: String) -> void:
	for i in range(points.size()-1):
		_rod(parent,points[i],points[i+1],radius,material)

func _mesh(parent: Node3D, mesh: Mesh, p: Vector3, material: String, rotation: Vector3) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _materials[material]
	node.position = p
	node.rotation = rotation
	parent.add_child(node)
	return node

func _merge(parent: Node3D) -> void:
	var batches: Dictionary = {}
	var old: Array[MeshInstance3D] = []
	for child in parent.get_children():
		if child is not MeshInstance3D:
			continue
		var material: Material = child.material_override
		if not batches.has(material):
			var builder := SurfaceTool.new()
			builder.begin(Mesh.PRIMITIVE_TRIANGLES)
			batches[material] = builder
		for surface in range(child.mesh.get_surface_count()):
			batches[material].append_from(child.mesh,surface,child.transform)
		old.append(child)
	var index := 0
	for material: Material in batches:
		var node := MeshInstance3D.new()
		node.name = "MaterialBatch_"+str(index)
		node.mesh = batches[material].commit()
		node.material_override = material
		node.visibility_range_end = 100.0
		parent.add_child(node)
		index += 1
	for child in old:
		child.free()

func debug_snapshot() -> Dictionary:
	var meshes := find_children("*","MeshInstance3D",true,false)
	var triangles := 0
	var surfaces := 0
	var bounds := AABB()
	var first := true
	for node: MeshInstance3D in meshes:
		var transform_to_root := global_transform.affine_inverse()*node.global_transform
		var box: AABB = transform_to_root*node.mesh.get_aabb()
		bounds = box if first else bounds.merge(box)
		first = false
		for surface in range(node.mesh.get_surface_count()):
			var arrays := node.mesh.surface_get_arrays(surface)
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			triangles += (indices.size() if not indices.is_empty() else arrays[Mesh.ARRAY_VERTEX].size())/3
			surfaces += 1
	return {"kind":kind,"work_progress":work_progress,"meshes":meshes.size(),"surfaces":surfaces,"triangles":triangles,"bounds":bounds,"signs":find_children("*","Label3D",true,false).size(),"colliders":find_children("*","CollisionShape3D",true,false).size()}
