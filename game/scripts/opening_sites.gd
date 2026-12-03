extends Node3D
## Authored roadside opening route. Rewards and persistence belong to Simulation.
## setup() follows world.build_world(); refresh() never grants or removes inventory.
const CaravanVisual = preload("res://scripts/caravan_visual.gd")
const ANCHORS = {
	"supply":Vector2(-47,-125), "tools":Vector2(-68,-157),
	"power":Vector2(-97,-209), "fuel_line":Vector2(-64,-181),
	"starter":Vector2(-101,-257), "truck":Vector2(-156,-304),
	"bulk":Vector2(-111,-241), "trailer":Vector2(665,-899)
}
const TITLES = {
	"supply":"林场补给棚", "tools":"巡路工具箱", "power":"旧电源柜",
	"fuel_line":"泵站备件箱", "starter":"施工燃料柜", "truck":"废弃工地 / 故障工程车",
	"bulk":"待运建材", "trailer":"维修站 B / 待回收车厢"
}
var points: Dictionary = {}
var fixtures: Dictionary = {}
var payloads: Dictionary = {}
var status_labels: Dictionary = {}
var _world
var _font: SystemFont
var _shelters: Array[Node3D] = []
var _trailer_visual
var _trailer_body: Node3D
var _trailer_present := true
var _trailer_collision := true
var _trailer_bodies: Array[CollisionObject3D] = []
var _last_refresh := ""

func setup(world_node) -> void:
	if not points.is_empty(): return
	_world = world_node
	name = "OpeningRoadsideSites"
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC"])
	for key: String in ANCHORS:
		var anchor: Vector2 = ANCHORS[key]
		var point := Vector3(anchor.x, _ground(anchor.x,anchor.y), anchor.y)
		points[key] = {"key":key, "position":point, "title":TITLES[key], "prompt":"E 检查 " + TITLES[key]}
		if key == "trailer": continue
		_make_station(key,point)
	_make_trailer()

func get_points() -> Dictionary:
	return points

func _ground(x: float, z: float) -> float:
	return float(_world.road_surface_height(x,z,_world.ground_height(x,z)))

func truck_transform() -> Transform3D:
	var anchor: Vector2 = ANCHORS.truck
	return Transform3D(Basis(Vector3.UP,-PI*0.75),Vector3(anchor.x,_ground(anchor.x,anchor.y)+0.25,anchor.y))

func truck_service_position() -> Vector3:
	# Sample the service point itself: using the vehicle centre's height on the
	# outer shoulder put the standing capsule inside the real terrain collider.
	# The road-facing approach also remains inside the rock-free road corridor.
	var pose := truck_transform()
	var point := pose.origin+pose.basis*Vector3(-2.6,0,0)
	point.y = _ground(point.x,point.z)+0.35
	return point

func trailer_transform() -> Transform3D:
	return _trailer_visual._ground_pose(Vector3(ANCHORS.trailer.x,0,ANCHORS.trailer.y),0.0)

func trailer_hitch_transform() -> Transform3D:
	# Production chain formula: car centre = truck + basis.z * (2.5 + HITCH).
	# Point the truck north, with its rear hitch facing the stationary carriage.
	var point: Vector3 = trailer_transform().origin-Vector3.BACK*(2.5+CaravanVisual.HITCH)
	point.y = _ground(point.x,point.z)+0.25
	return Transform3D(Basis.IDENTITY,point)

func docking_error(pose: Transform3D) -> String:
	var dock := trailer_hitch_transform()
	var distance := Vector2(pose.origin.x-dock.origin.x,pose.origin.z-dock.origin.z).length()
	var heading := atan2(pose.basis.z.x,pose.basis.z.z)
	var angle := absf(wrapf(heading,-PI,PI))
	if distance > 1.25 or angle > 0.18:
		return "把主车停进车厢前方虚线位，车头朝北、车尾对准挂钩。距引导位 %.1f m / 朝向偏差 %.0f°（需 ≤1.25 m、≤10°）。" % [distance,rad_to_deg(angle)]
	return ""

func set_trailer_collision(enabled: bool) -> void:
	_trailer_collision = enabled
	for body: CollisionObject3D in _trailer_bodies:
		body.collision_layer = 1 if enabled and _trailer_present else 0
		body.collision_mask = 1 if enabled and _trailer_present else 0

func trailer_collision_rids() -> Array[RID]:
	var result: Array[RID] = []
	for body: CollisionObject3D in _trailer_bodies: result.append(body.get_rid())
	return result

func interaction_collision_rids(key: String) -> Array[RID]:
	if key == "trailer": return trailer_collision_rids()
	var result: Array[RID] = []
	if fixtures.has(key):
		for body in fixtures[key].find_children("*","CollisionObject3D",true,false): result.append(body.get_rid())
	return result

func shelter_at(point: Vector3) -> bool:
	for node: Node3D in _shelters:
		var local := node.to_local(point)
		if absf(local.x)<1.5 and local.z>-0.85 and local.z<1.4 and local.y>=-0.25 and local.y<2.45: return true
	return false

func refresh(state: Dictionary) -> void:
	var progress: Dictionary = state.get("progression",{})
	var signature := str(progress)
	if signature == _last_refresh: return
	_last_refresh = signature
	var installed: Dictionary = progress.get("installed",{})
	var parts: Dictionary = progress.get("parts",{})
	for key: String in payloads:
		var taken := false
		if key == "tools": taken = bool(progress.get("tools",false))
		elif key == "supply": taken = bool(progress.get("supply_collected",false))
		elif key == "bulk": taken = bool(progress.get("bulk_collected",false))
		elif parts.has(key): taken = bool(parts[key]) or bool(installed.get(key,false))
		payloads[key].visible = not taken
		for body in payloads[key].find_children("*","CollisionObject3D",true,false):
			body.collision_layer = 0 if taken else 1
		status_labels[key].text = TITLES[key] + ("\n已取走" if taken else "\n可检查")
	if status_labels.has("truck"):
		status_labels.truck.text = "工地维修记录\n车辆已启用" if progress.get("vehicle_owned",false) else "故障工程车\n供电 · 供油 · 启动油"
	_trailer_present = not bool(progress.get("trailer_recovered",false))
	_trailer_body.visible = _trailer_present
	set_trailer_collision(_trailer_collision)
	fixtures.trailer.visible = _trailer_present
	status_labels.trailer.text = "待挂接 / 停入前方虚线位" if progress.get("trailer_released",false) else "待回收车厢 / 轮组与固定器"

func _make_station(key: String, point: Vector3) -> void:
	var root := Node3D.new()
	root.name = "Opening_"+key
	add_child(root)
	root.position = point
	# Stations face the road. No fixture lies within the 6.6 m driving ribbon.
	root.rotation.y = 2.16 if key in ["supply","tools","power","bulk"] else -0.98
	if key == "truck": root.rotation.y = -PI*0.75
	fixtures[key] = root
	var static_meshes := Node3D.new()
	root.add_child(static_meshes)
	var payload := Node3D.new()
	root.add_child(payload)
	if key != "truck": payloads[key] = payload
	var panel_position := Vector3(0,1.65,-0.58)
	if key == "truck":
		# Truck is the real main actor, placed by main.gd. Only its work order is here.
		panel_position = Vector3(0,1.45,-4.5)
		_box(static_meshes,Vector3(0,0.7,-4.5),Vector3(0.08,1.4,0.08),"iron",true)
	elif key == "bulk":
		_pallet(static_meshes)
		for layer in range(7):
			_box(payload,Vector3(0,0.27+layer*0.11,0),Vector3(1.5,0.09,0.85),"wood_light")
		for x in [-0.55,0.55]: _box(payload,Vector3(x,0.64,0),Vector3(0.065,0.85,0.9),"canvas")
		_box(static_meshes,Vector3(-1.1,0.72,-0.45),Vector3(0.08,1.44,0.08),"iron",true)
		panel_position = Vector3(-1.1,1.45,-0.45)
		var body := StaticBody3D.new()
		body.name = "MaterialStackCollision"
		payload.add_child(body)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(1.5,1.08,0.85)
		shape.shape = box
		shape.position = Vector3(0,0.54,0)
		body.add_child(shape)
	else:
		_table(static_meshes)
		if key == "supply":
			_crate(payload,Vector3(-0.43,1.03,0))
			for x in [0.3,0.58]:
				_cylinder(payload,Vector3(x,1.17,0),0.10,0.32,"canvas")
			_cylinder(payload,Vector3(0.3,1.37,0),0.065,0.07,"steel")
		elif key == "tools":
			_box(payload,Vector3(0,1.13,0),Vector3(0.8,0.24,0.44),"canvas")
			_box(payload,Vector3(0,1.28,-0.2),Vector3(0.82,0.05,0.46),"steel",false,Vector3(-0.55,0,0))
			for x in [-0.22,0.0,0.22]:
				_box(payload,Vector3(x,1.29,0.02),Vector3(0.05,0.06,0.30),"steel",false,Vector3(0,0.15,0))
			_box(payload,Vector3(0.52,1.02,0.15),Vector3(0.29,0.02,0.38),"white")
		elif key == "power":
			_box(payload,Vector3(0,1.18,0),Vector3(0.60,0.39,0.42),"canvas")
			_box(payload,Vector3(0,1.4,0),Vector3(0.63,0.06,0.44),"black")
			for x in [-0.2,0.2]: _cylinder(payload,Vector3(x,1.48,0),0.045,0.09,"steel")
			_box(payload,Vector3(0,1.2,0.215),Vector3(0.29,0.16,0.01),"yellow")
		elif key == "fuel_line":
			_crate(payload,Vector3(-0.3,1.03,0))
			for index in range(3):
				_cylinder(payload,Vector3(0.35+index*0.10,1.13,0),0.035,0.56,"black",Vector3(PI*0.5,0,0))
			_cylinder(payload,Vector3(0.35,1.23,0.18),0.09,0.12,"steel",Vector3(PI*0.5,0,0))
		elif key == "starter":
			for x in [-0.25,0.25]:
				_box(payload,Vector3(x,1.25,0),Vector3(0.32,0.50,0.22),"yellow")
				_box(payload,Vector3(x,1.55,0),Vector3(0.24,0.06,0.08),"iron")
				_cylinder(payload,Vector3(x+0.10,1.53,0),0.035,0.07,"steel")
		if key in ["supply","tools"]: _canopy(static_meshes,root)
	_box(static_meshes,panel_position,Vector3(1.5,0.42,0.07),"iron")
	var label := _label(root,TITLES[key],panel_position+Vector3(0,0,0.045),0.0037)
	label.name = "SiteStatus"
	status_labels[key] = label
	_world._merge_visuals(static_meshes)
	_world._merge_visuals(payload)
	# A point in front of the work surface, rather than inside its collider.
	if key != "truck": points[key].position = root.to_global(Vector3(0,0.35,1.25))
	else: points[key].position = truck_service_position()

func _make_trailer() -> void:
	_trailer_visual = CaravanVisual.new()
	_trailer_visual.name = "RecoverableCarriageShell"
	add_child(_trailer_visual)
	_trailer_visual._world = _world
	_trailer_visual._make_materials()
	var data: Dictionary = _trailer_visual._build_car({"id":1,"floors":1,"furniture":[],"attached":false,"deployed":false})
	_trailer_body = data.body
	_trailer_body.global_transform = trailer_transform()
	_trailer_body.reset_physics_interpolation()
	_trailer_bodies.append(_trailer_body as CollisionObject3D)
	for body in _trailer_body.find_children("*","CollisionObject3D",true,false): _trailer_bodies.append(body)
	var marker := Node3D.new()
	marker.name = "CarriageRecoveryGuide"
	add_child(marker)
	marker.global_position = trailer_transform().origin
	fixtures.trailer = marker
	var static_meshes := Node3D.new()
	marker.add_child(static_meshes)
	# Painted docking guide has no collision and does not replace the existing apron.
	for x in [-1.4,1.4]:
		for z in [-8.2,-7.2,-6.2,-5.2,-4.2]:
			_box(static_meshes,Vector3(x,0.10,z),Vector3(0.055,0.02,0.5),"yellow")
	_box(static_meshes,Vector3(0,0.10,-8.8),Vector3(2.8,0.02,0.065),"yellow")
	for x in [-0.4,0.4]:
		_box(static_meshes,Vector3(x,0.10,-8.1),Vector3(0.055,0.02,1.1),"yellow",false,Vector3(0,-signf(x)*0.6,0))
	_box(static_meshes,Vector3(2.3,0.8,-3.0),Vector3(0.08,1.6,0.08),"iron")
	_box(static_meshes,Vector3(2.3,1.65,-3.0),Vector3(2.2,0.6,0.08),"iron")
	status_labels.trailer = _label(marker,"待回收车厢 / 轮组与固定器",Vector3(2.3,1.65,-2.95),0.0036)
	_world._merge_visuals(static_meshes)
	points.trailer.position = marker.to_global(Vector3(2.6,0.35,-2.5))

func _canopy(meshes: Node3D, root: Node3D) -> void:
	for x in [-1.55,1.55]:
		for z in [-0.75,1.25]: _box(meshes,Vector3(x,1.25,z),Vector3(0.10,2.5,0.10),"wood_dark",true)
	_box(meshes,Vector3(0,2.57,0.25),Vector3(3.3,0.12,2.5),"roof",false,Vector3(0.035,0,0))
	for x in [-1.3,0.0,1.3]: _box(meshes,Vector3(x,2.46,0.25),Vector3(0.1,0.12,2.4),"wood_light")
	_shelters.append(root)

func _table(parent: Node3D) -> void:
	_box(parent,Vector3(0,0.95,0),Vector3(1.8,0.10,0.85),"wood_dark",true)
	for x in [-0.78,0.78]:
		for z in [-0.31,0.31]: _box(parent,Vector3(x,0.45,z),Vector3(0.08,0.9,0.08),"iron",true)
	_box(parent,Vector3(0,0.3,0),Vector3(1.65,0.08,0.67),"wood_dark")

func _pallet(parent: Node3D) -> void:
	for z in [-0.32,0.32]: _box(parent,Vector3(0,0.07,z),Vector3(1.6,0.14,0.13),"wood_dark")
	for x in [-0.65,-0.39,-0.13,0.13,0.39,0.65]: _box(parent,Vector3(x,0.17,0),Vector3(0.2,0.08,1.0),"wood")

func _crate(parent: Node3D, p: Vector3) -> void:
	_box(parent,p+Vector3(0,0.14,0),Vector3(0.65,0.28,0.42),"wood")
	for x in [-0.25,0.25]: _box(parent,p+Vector3(x,0.15,0.22),Vector3(0.06,0.32,0.035),"wood_light")
	_box(parent,p+Vector3(0,0.15,0.24),Vector3(0.22,0.12,0.012),"white")

func _box(parent: Node3D, p: Vector3, size: Vector3, material: String, solid := false, rotation := Vector3.ZERO) -> MeshInstance3D:
	return _world._box(parent,p,size,material,solid,rotation)

func _cylinder(parent: Node3D, p: Vector3, radius: float, height: float, material: String, rotation := Vector3.ZERO) -> void:
	_world._cylinder(parent,p,radius,height,material,rotation)

func _label(parent: Node3D, text: String, p: Vector3, pixel_size: float) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font = _font
	label.font_size = 32
	label.pixel_size = pixel_size
	label.outline_size = 3
	label.modulate = Color("e8d7ae")
	label.position = p
	label.visibility_range_end = 34.0
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(label)
	return label
