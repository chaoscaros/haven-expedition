extends Node3D
## Each carriage owns its shell, floors and fixtures. Coupling changes world
## transforms only; furniture coordinates remain local to a stable car/floor.
const FLOOR_Y := 0.92
const FLOOR_RISE := 2.5
const LENGTH := 6.0
const WIDTH := 3.4
const HITCH := 3.5
const SLIDE := 0.65
const SURFACE = preload("res://assets/vehicle/vehicle_surface.gdshader")
const NOISE = preload("res://assets/vehicle/vehicle_surface_noise.png")

var _world
var _truck: CharacterBody3D
var _player: CharacterBody3D
var _state: Dictionary = {"cars":[]}
var cars: Dictionary = {}
var _materials: Dictionary = {}
var _last_truck := Transform3D.IDENTITY
var _order: Array = []
var _bridges: Array = []
var _rids: Array[RID] = []
var blocked_reason := ""

func setup(world_node, truck_node: CharacterBody3D, player_node: CharacterBody3D) -> void:
	_world = world_node
	_truck = truck_node
	_player = player_node
	_make_materials()
	_last_truck = _truck.global_transform

func _make_materials() -> void:
	for spec in [["body","6e7a70",0.15,0.55],["trim","bdc4b9",0.65,0.4],["steel","3b4344",0.8,0.5],["rubber","222724",0.0,0.92],["liner","b4b09d",0.0,0.88],["floor","6e6251",0.0,0.85],["fabric","657e7c",0.0,0.95],["cream","d5cfb5",0.0,0.85],["orange","ba8147",0.0,0.6],["light","f4d89c",0.0,0.5]]:
		var material := ShaderMaterial.new()
		material.shader = SURFACE
		material.set_shader_parameter("surface_noise", NOISE)
		material.set_shader_parameter("base_color", Color(str(spec[1])))
		material.set_shader_parameter("metalness", float(spec[2]))
		material.set_shader_parameter("base_roughness", float(spec[3]))
		material.set_shader_parameter("bump_amount", 0.0)
		material.set_shader_parameter("color_variation", 0.025)
		material.set_shader_parameter("cloth_surface", spec[0] == "fabric")
		if spec[0] == "light":
			material.set_shader_parameter("emission_color", Color("f4d89c"))
			material.set_shader_parameter("emission_strength", 0.45)
		_materials[spec[0]] = material
	var glass := StandardMaterial3D.new()
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color = Color(0.57, 0.70, 0.71, 0.12)
	glass.roughness = 0.18
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	_materials["glass"] = glass

func sync(caravan_state: Dictionary, snap: bool = false) -> void:
	# Discard connector references before any car can be removed/replaced.
	for bridge in _bridges: bridge.body.free()
	_bridges.clear()
	var new_order: Array = []
	var keep: Array = []
	for car: Dictionary in caravan_state.get("cars", []):
		var id := int(car.id)
		keep.append(id)
		if bool(car.attached): new_order.append(id)
		var signature := str([car.floors, car.furniture])
		if not cars.has(id) or str(cars[id].signature) != signature:
			var pose := Transform3D.IDENTITY
			var expansion := 1.0 if car.deployed else 0.0
			if cars.has(id):
				pose = cars[id].body.global_transform
				expansion = float(cars[id].expansion)
				cars[id].body.free()
			cars[id] = _build_car(car)
			cars[id].signature = signature
			cars[id].expansion = expansion
			cars[id].body.global_transform = pose
			_set_expansion(id, expansion)
			cars[id].body.reset_physics_interpolation()
	for id in cars.keys():
		if not keep.has(id):
			cars[id].body.free()
			cars.erase(id)
	var topology_changed := new_order != _order
	# Detached positions are deterministic parking bays, independent of order.
	for car: Dictionary in caravan_state.get("cars", []):
		if not car.attached:
			cars[int(car.id)].body.global_transform = _park_pose(int(car.id))
			cars[int(car.id)].body.reset_physics_interpolation()
	_state = caravan_state.duplicate(true)
	_order = new_order
	if topology_changed or snap: reset_follow()
	_rebuild_bridges()
	_rids.clear()
	for data in cars.values(): _collect_rids(data.body, _rids)
	for data in _bridges: _collect_rids(data.body, _rids)

func reset_follow() -> void:
	if not is_instance_valid(_truck): return
	var parent_pose := _truck.global_transform
	var lead := 2.5
	for id in _order:
		var centre: Vector3 = parent_pose.origin + parent_pose.basis.z * (lead + HITCH)
		var pose := _ground_pose(centre, parent_pose.basis.get_euler().y)
		cars[id].body.global_transform = pose
		cars[id].body.reset_physics_interpolation()
		parent_pose = pose
		lead = HITCH
	_last_truck = _truck.global_transform
	_update_bridges()

func actor_rids() -> Array[RID]:
	return _rids.duplicate()

func _collect_rids(node: Node, result: Array[RID]) -> void:
	if node is CollisionObject3D: result.append(node.get_rid())
	for child in node.get_children(): _collect_rids(child, result)

func _excluded(include_player: bool = true) -> Array[RID]:
	var result := actor_rids()
	result.append(_truck.get_rid())
	if include_player: result.append(_player.get_rid())
	return result

func step(delta: float, speed: float) -> bool:
	blocked_reason = ""
	var proposals: Dictionary = {}
	var parent_pose := _truck.global_transform
	var lead := 2.5
	var travel := _truck.global_position.distance_to(_last_truck.origin)
	# Teleports must explicitly reset the chain, never sweep across the map.
	if travel > 8.0:
		reset_follow()
		return true
	for id in _order:
		var old: Transform3D = cars[id].body.global_transform
		var hitch := parent_pose.origin + parent_pose.basis.z * lead
		var direction := old.origin - hitch
		direction.y = 0.0
		var angle := parent_pose.basis.get_euler().y
		if direction.length_squared() > 0.01:
			var desired := atan2(direction.x, direction.z)
			var difference := wrapf(desired - angle, -PI, PI)
			angle += clampf(difference, -0.55, 0.55)
		# Reverse assistance prevents a kinematic train from folding into itself.
		if speed < -0.1: angle = lerp_angle(angle, parent_pose.basis.get_euler().y, minf(delta * 3.0, 1.0))
		var centre := hitch + Basis(Vector3.UP, angle).z * HITCH
		var pose := _ground_pose(centre, angle)
		if travel > 0.0005 or absf(speed) > 0.1:
			var car := _car(id)
			var steps := maxi(1, ceili(old.origin.distance_to(pose.origin) / 0.25))
			for sample in range(1, steps + 1):
				var fraction := float(sample) / steps
				var test_pose := old.interpolate_with(pose, fraction)
				if _obstacle(car, test_pose, float(cars[id].expansion)):
					blocked_reason = "%d号车厢碰到障碍，请倒车或调整路线。" % id
					_truck.global_transform = _last_truck
					_truck.velocity = Vector3.ZERO
					_truck.reset_physics_interpolation()
					return false
		proposals[id] = pose
		parent_pose = pose
		lead = HITCH
	if travel > 0.0005 and _chain_overlap(_state, proposals):
		blocked_reason = "车组转角过大或靠近停放车厢，请倒车调整。"
		_truck.global_transform = _last_truck
		_truck.velocity = Vector3.ZERO
		_truck.reset_physics_interpolation()
		return false
	for id in proposals:
		cars[id].body.global_transform = proposals[id]
	for car: Dictionary in _state.cars:
		var id := int(car.id)
		var target := 1.0 if car.deployed else 0.0
		var expansion := move_toward(float(cars[id].expansion), target, delta / 1.2)
		_set_expansion(id, expansion)
		for wheel: Node3D in cars[id].wheels:
			if car.attached: wheel.rotate_x(-speed * delta / 0.43)
	_last_truck = _truck.global_transform
	_update_bridges()
	return true

func _car(id: int) -> Dictionary:
	for car: Dictionary in _state.cars:
		if int(car.id) == id: return car
	return {}

func _ground_pose(centre: Vector3, angle: float) -> Transform3D:
	var yaw := Basis(Vector3.UP, angle)
	var a := centre + yaw * Vector3(-1.35, 0, -1.7)
	var b := centre + yaw * Vector3(1.35, 0, -1.7)
	var c := centre + yaw * Vector3(-1.35, 0, 1.7)
	var d := centre + yaw * Vector3(1.35, 0, 1.7)
	var ha := _ground(a)
	var hb := _ground(b)
	var hc := _ground(c)
	var hd := _ground(d)
	centre.y = (ha + hb + hc + hd) * 0.25
	var slope_x := clampf((hb + hd - ha - hc) / 5.4, -0.35, 0.35)
	var slope_z := clampf((hc + hd - ha - hb) / 6.8, -0.35, 0.35)
	var normal := Vector3(-slope_x, 1, -slope_z).normalized()
	# Preserve the horizontal heading exactly; deriving Z from a tilted X would
	# subtly change yaw on cross-slopes and accumulate drift across save/load.
	var backward := Vector3(0, slope_z, 1).normalized()
	var right := normal.cross(backward).normalized()
	return Transform3D(yaw * Basis(right, normal, backward), centre)

func _ground(point: Vector3) -> float:
	return float(_world.road_surface_height(point.x, point.z, _world.ground_height(point.x, point.z)))

func _park_pose(id: int) -> Transform3D:
	return _ground_pose(Vector3(16 + ((id - 1) % 4) * 6, 0, 24 + int((id - 1) / 4) * 9), 0.0)

func _terrain(node: Node) -> bool:
	var current := node
	while current != null and current != _world:
		if str(current.name).begins_with("Terrain_"): return true
		current = current.get_parent()
	return false

func _obstacle(car: Dictionary, pose: Transform3D, expansion: float, extra_exclusions: Array[RID] = []) -> bool:
	var height := float(car.floors) * FLOOR_RISE
	var shape := BoxShape3D.new()
	shape.size = Vector3(_car_width(car, expansion), height + FLOOR_Y - 0.15, LENGTH - 0.05)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = pose * Transform3D(Basis.IDENTITY, Vector3(0, 0.15 + shape.size.y * 0.5, 0))
	query.exclude = _excluded()
	query.exclude += extra_exclusions
	query.margin = 0.02
	for hit in get_world_3d().direct_space_state.intersect_shape(query, 64):
		if hit.collider is Node and not _terrain(hit.collider): return true
	return false

func _car_width(car: Dictionary, expansion: float) -> float:
	var extra := 0.0
	for fixture: Dictionary in car.furniture:
		if int(fixture.floor) == -1:
			extra = maxf(extra, 0.5 if fixture.kind == "rack" else 2.5 * expansion)
	return WIDTH + expansion * SLIDE * 2.0 + extra

func can_deploy(id: int) -> String:
	if not cars.has(id): return "找不到车厢。"
	if _obstacle(_car(id), cars[id].body.global_transform, 1.0): return "车厢两侧空间不足，请移动到开阔位置后展开。"
	var occupant := inside_car(_player.global_position)
	if _player.collision_layer != 0 and int(occupant.get("car_id", -1)) != id:
		var local: Vector3 = cars[id].body.to_local(_player.global_position)
		var width := _car_width(_car(id), 1.0)
		if absf(local.x) < width * 0.5 + 0.38 and absf(local.z) < LENGTH * 0.5 + 0.38 and local.y + 1.8 > FLOOR_Y and local.y < FLOOR_Y + int(_car(id).floors) * FLOOR_RISE:
			return "你正站在侧舱展开范围内，请退开一步或先进入车厢。"
	var candidate := _state.duplicate(true)
	for car: Dictionary in candidate.cars:
		if int(car.id) == id: car.deployed = true
	if _chain_overlap(candidate, {}): return "展开空间被另一节车厢占用，请调整位置。"
	return ""

func can_configure(candidate: Dictionary, extra_exclusions: Array[RID] = []) -> String:
	var parent_pose := _truck.global_transform
	var lead := 2.5
	var poses: Dictionary = {}
	var candidate_order: Array = []
	for car: Dictionary in candidate.get("cars", []):
		if car.attached: candidate_order.append(int(car.id))
	var preserve_poses := candidate_order == _order
	for car: Dictionary in candidate.get("cars", []):
		var pose := _park_pose(int(car.id))
		if car.attached:
			pose = _ground_pose(parent_pose.origin + parent_pose.basis.z * (lead + HITCH), parent_pose.basis.get_euler().y)
			if preserve_poses and cars.has(int(car.id)): pose = cars[int(car.id)].body.global_transform
			parent_pose = pose
			lead = HITCH
		if _obstacle(car, pose, 1.0 if car.deployed else 0.0, extra_exclusions): return "%d号车厢的安装位置被障碍占用，请把主车开到开阔位置。" % int(car.id)
		poses[int(car.id)] = pose
	if _chain_overlap(candidate, poses): return "车厢空间相互重叠，请先收起或调整车组位置。"
	return ""

func _chain_overlap(candidate: Dictionary, proposals: Dictionary) -> bool:
	var entries: Array = candidate.get("cars", [])
	for index in range(entries.size()):
		var a: Dictionary = entries[index]
		var id := int(a.id)
		var pose: Transform3D = proposals[id] if proposals.has(id) else cars[id].body.global_transform
		var width := _car_width(a, 1.0 if a.deployed else 0.0)
		if _footprints_overlap(pose, width, LENGTH, _truck.global_transform, 1.95, 4.0): return true
		for other_index in range(index + 1, entries.size()):
			var b: Dictionary = entries[other_index]
			var other_id := int(b.id)
			var other_pose: Transform3D = proposals[other_id] if proposals.has(other_id) else cars[other_id].body.global_transform
			var other_width := _car_width(b, 1.0 if b.deployed else 0.0)
			if _footprints_overlap(pose, width, LENGTH, other_pose, other_width, LENGTH): return true
	return false

func _footprints_overlap(a: Transform3D, width_a: float, length_a: float, b: Transform3D, width_b: float, length_b: float) -> bool:
	var ax := Vector2(a.basis.x.x, a.basis.x.z).normalized()
	var az := Vector2(a.basis.z.x, a.basis.z.z).normalized()
	var bx := Vector2(b.basis.x.x, b.basis.x.z).normalized()
	var bz := Vector2(b.basis.z.x, b.basis.z.z).normalized()
	var delta := Vector2(b.origin.x - a.origin.x, b.origin.z - a.origin.z)
	for axis: Vector2 in [ax, az, bx, bz]:
		var extent_a := absf(axis.dot(ax)) * width_a * 0.5 + absf(axis.dot(az)) * length_a * 0.5
		var extent_b := absf(axis.dot(bx)) * width_b * 0.5 + absf(axis.dot(bz)) * length_b * 0.5
		if absf(delta.dot(axis)) >= extent_a + extent_b - 0.02: return false
	return true

func entry_position(id: int, floor_index: int = 0) -> Vector3:
	if not cars.has(id): return Vector3.INF
	var index := clampi(floor_index, 0, int(_car(id).floors) - 1)
	return cars[id].body.to_global(Vector3(0, FLOOR_Y + index * FLOOR_RISE + 0.20, -1.8))

func exit_position(id: int) -> Vector3:
	if not cars.has(id): return Vector3.INF
	# Validate the real standing capsule including other carriages and walls.
	var clearance := maxf(3.1, _car_width(_car(id), 1.0) * 0.5 + 0.65)
	for side in [1.0, -1.0]:
		for offset in [-2.2, 0.0, 2.2]:
			var point: Vector3 = cars[id].body.to_global(Vector3(side * clearance, 0, offset))
			point.y = _ground(point) + 0.08
			if standing_clear(point): return point
	return Vector3.INF

func standing_clear(point: Vector3) -> bool:
	if not point.is_finite(): return false
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.34
	capsule.height = 1.8
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.transform = Transform3D(Basis.IDENTITY, point + Vector3.UP * 0.9)
	query.exclude = [_player.get_rid()]
	query.margin = 0.015
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()

func inside_car(point: Vector3) -> Dictionary:
	for id in cars:
		var local: Vector3 = cars[id].body.to_local(point)
		var floor_index := floori((local.y - FLOOR_Y + 0.15) / FLOOR_RISE)
		if floor_index < 0 or floor_index >= int(_car(id).floors): continue
		if absf(local.x) < WIDTH * 0.5 + SLIDE * float(cars[id].expansion) and absf(local.z) < LENGTH * 0.5:
			return {"car_id":id, "floor":floor_index}
	return {}

func nearest_interaction(point: Vector3, max_distance: float = 3.0) -> Dictionary:
	var inside := inside_car(point)
	if not inside.is_empty():
		var id := int(inside.car_id)
		var local: Vector3 = cars[id].body.to_local(point)
		if local.z > 0.85 and int(_car(id).floors) > 1:
			return {"car_id":id, "floor":int(inside.floor), "kind":"lift", "position":point, "label":"车厢升降台 / 布置"}
		if local.z < -0.85:
			return {"car_id":id, "floor":int(inside.floor), "kind":"exit", "position":point, "label":"车厢出口 / 布置"}
		return {"car_id":id, "floor":int(inside.floor), "kind":"manage", "position":point, "label":"布置车厢"}
	var best := max_distance
	var result: Dictionary = {}
	for id in cars:
		for side in [1.0, -1.0]:
			var anchor: Vector3 = cars[id].body.to_global(Vector3(side * (1.85 + SLIDE * float(cars[id].expansion)), 0.7, -2.2))
			var distance := point.distance_to(anchor)
			if distance >= best: continue
			var ray := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 1.2, anchor + Vector3.UP * 0.25)
			ray.exclude = [_player.get_rid()]
			var hit := get_world_3d().direct_space_state.intersect_ray(ray)
			if not hit.is_empty() and not cars[id].body.is_ancestor_of(hit.collider) and hit.collider != cars[id].body: continue
			best = distance
			result = {"car_id":id, "floor":0, "kind":"entry", "position":anchor, "label":"进入%d号车厢" % id}
	return result

func transitioning() -> bool:
	for car: Dictionary in _state.cars:
		if absf(float(cars[int(car.id)].expansion) - (1.0 if car.deployed else 0.0)) > 0.001: return true
	return false

func is_transitioning() -> bool:
	return transitioning()

func snapshot_poses() -> Array:
	var result: Array = []
	for car: Dictionary in _state.cars:
		var pose: Transform3D = cars[int(car.id)].body.global_transform
		result.append({"id":int(car.id), "position":[pose.origin.x, pose.origin.y, pose.origin.z], "yaw":pose.basis.get_euler().y})
	return result

func restore_poses(rows: Array) -> bool:
	# Parse/validate the complete candidate before moving any body. The simulation
	# validates serialized shape; these checks also protect direct scene callers.
	if rows.size() != cars.size(): return false
	var poses: Dictionary = {}
	for row in rows:
		if not row is Dictionary or not row.has_all(["id", "position", "yaw"]): return false
		var id := int(row.id)
		if not cars.has(id) or poses.has(id): return false
		if not row.position is Array or row.position.size() != 3: return false
		var point := Vector3(float(row.position[0]), float(row.position[1]), float(row.position[2]))
		var angle := float(row.yaw)
		if not point.is_finite() or not is_finite(angle): return false
		poses[id] = _ground_pose(point, angle)
		if _obstacle(_car(id), poses[id], float(cars[id].expansion)): return false
	var parent_pose := _truck.global_transform
	var lead := 2.5
	for id in _order:
		var pose: Transform3D = poses[id]
		var previous_hitch := parent_pose.origin + parent_pose.basis.z * lead
		var front_hitch := pose.origin - pose.basis.z * HITCH
		if Vector2(previous_hitch.x - front_hitch.x, previous_hitch.z - front_hitch.z).length() > 0.6: return false
		parent_pose = pose
		lead = HITCH
	if _chain_overlap(_state, poses): return false
	for id in poses:
		cars[id].body.global_transform = poses[id]
		cars[id].body.reset_physics_interpolation()
	_last_truck = _truck.global_transform
	_update_bridges()
	return true

func _build_car(car: Dictionary) -> Dictionary:
	var body := AnimatableBody3D.new()
	body.name = "Carriage_%d" % int(car.id)
	body.sync_to_physics = false
	body.set_meta("carriage_id", int(car.id))
	add_child(body)
	var wings: Array = []
	var wheels: Array = []
	_box(body, Vector3(0, 0.63, 0), Vector3(2.75, 0.28, 5.9), "steel", true)
	for z in [-1.7, 1.7]:
		_cylinder(body, Vector3(0, 0.43, z), 0.10, 3.1, "steel", Vector3(0, 0, PI * 0.5))
		for side in [-1.0, 1.0]:
			var wheel := Node3D.new()
			body.add_child(wheel)
			wheel.position = Vector3(side * 1.45, 0.43, z)
			_cylinder(wheel, Vector3.ZERO, 0.43, 0.30, "rubber", Vector3(0, 0, PI * 0.5))
			_cylinder(wheel, Vector3(side * 0.16, 0, 0), 0.24, 0.025, "trim", Vector3(0, 0, PI * 0.5))
			_cylinder(wheel, Vector3(side * 0.19, 0, 0), 0.10, 0.06, "steel", Vector3(0, 0, PI * 0.5))
			wheels.append(wheel)
	for floor_index in range(int(car.floors)):
		var base := FLOOR_Y + floor_index * FLOOR_RISE
		_box(body, Vector3(0, base - 0.07, 0), Vector3(WIDTH, 0.14, LENGTH), "floor", true)
		if floor_index == int(car.floors) - 1:
			_box(body, Vector3(0, base + FLOOR_RISE - 0.07, 0), Vector3(WIDTH, 0.14, LENGTH), "liner", true)
		for z in [-3.0, 3.0]:
			for side in [-1.0, 1.0]:
				_box(body, Vector3(side * 1.15, base + 1.2, z), Vector3(1.1, 2.4, 0.12), "body", true)
			_box(body, Vector3(0, base + 2.25, z), Vector3(1.2, 0.3, 0.12), "body", true)
			if floor_index > 0:
				_box(body, Vector3(0, base + 1.05, z), Vector3(1.2, 2.1, 0.12), "liner", true)
		# The rear wall lift remains in the central aisle; landing never replaces furniture.
		_box(body, Vector3(0, base + 0.015, 2.20), Vector3(0.95, 0.03, 0.80), "orange")
		for x in [-0.53, 0.53]:
			_box(body, Vector3(x, base + 1.10, 2.62), Vector3(0.06, 2.1, 0.06), "steel")
		_box(body, Vector3(0.45, base + 1.13, 2.52), Vector3(0.15, 0.27, 0.04), "light")
		_label(body, "%dF  ⇅" % (floor_index + 1), Vector3(0, base + 1.70, 2.91), PI)
		for side in [-1.0, 1.0]:
			var wing := AnimatableBody3D.new()
			wing.name = "Floor%d_%s" % [floor_index, "Left" if side < 0 else "Right"]
			wing.sync_to_physics = false
			wing.set_meta("side", side)
			body.add_child(wing)
			wings.append(wing)
			# Wide overlapping floor/ceiling strips keep the aisle sealed during extension.
			_box(wing, Vector3(side * 1.22, base - 0.06, 0), Vector3(1.05, 0.13, LENGTH), "floor", true)
			if floor_index == int(car.floors) - 1:
				_box(wing, Vector3(side * 1.22, base + FLOOR_RISE - 0.065, 0), Vector3(1.05, 0.13, LENGTH), "liner", true)
			_box(wing, Vector3(side * 1.7, base + 0.48, 0), Vector3(0.14, 0.96, LENGTH), "body", true)
			_box(wing, Vector3(side * 1.7, base + 2.19, 0), Vector3(0.14, 0.48, LENGTH), "body", true)
			for z in [-2.92, -1.0, 1.0, 2.92]:
				_box(wing, Vector3(side * 1.7, base + 1.46, z), Vector3(0.16, 1.04, 0.12), "trim", true)
			for z in [-1.97, 0.0, 1.97]:
				# Clear windows retain physical glass, avoiding opaque fake painted panes.
				var pane := _box(wing, Vector3(side * 1.7, base + 1.46, z), Vector3(0.035, 1.04, 1.78), "glass", true)
				pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				_box(wing, Vector3(side * 1.61, base + 0.99, z), Vector3(0.24, 0.06, 1.75), "liner")
			_box(wing, Vector3(side * 1.78, base + 0.23, 0), Vector3(0.04, 0.14, 5.9), "orange")
			for z in [-3.0, 3.0]:
				_box(wing, Vector3(side * 1.25, base + 1.15, z), Vector3(1.05, 2.3, 0.10), "liner", true)
			for fixture: Dictionary in car.furniture:
				if int(fixture.floor) != floor_index: continue
				var fixture_side := -1.0 if int(fixture.slot) < 3 else 1.0
				if side != fixture_side: continue
				var location := Vector3(side * 1.10, base, (int(fixture.slot) % 3 - 1) * 1.73)
				_furniture(wing, location, str(fixture.kind), side)
			_batch(wing)
		_box(body, Vector3(0, base + 2.28, 0), Vector3(0.16, 0.05, 2.8), "light")
		var light := OmniLight3D.new()
		light.name = "CeilingLamp_%d" % floor_index
		light.position = Vector3(0, base + 2.15, 0)
		light.light_color = Color("f3e4ca")
		light.light_energy = 0.35
		light.omni_range = 3.8
		light.shadow_enabled = false
		body.add_child(light)
	_box(body, Vector3(0, FLOOR_Y + int(car.floors) * FLOOR_RISE + 0.04, 0), Vector3(WIDTH + 0.1, 0.08, LENGTH + 0.1), "steel")
	for side in [-1.0, 1.0]:
		_label(body, "%02d" % int(car.id), Vector3(side * 1.79, 1.65, -2.1), side * PI * 0.5)
		for z in [-3.06, 3.06]:
			_box(body, Vector3(side * 1.37, 1.12, z), Vector3(0.25, 0.12, 0.035), "orange")
		_box(body, Vector3(side * 1.92, 0.45, -2.2), Vector3(0.45, 0.08, 0.7), "steel")
	var mounts: Array = []
	for fixture: Dictionary in car.furniture:
		if int(fixture.floor) != -1: continue
		var mount := Node3D.new()
		var side := -1.0 if int(fixture.slot) == 0 else 1.0
		mount.set_meta("side", side)
		body.add_child(mount)
		mounts.append(mount)
		if fixture.kind == "rack":
			for z in [-1.1, 1.1]:
				_box(mount, Vector3(side * 1.88, 1.04, z), Vector3(0.24, 0.60, 0.10), "steel")
			_box(mount, Vector3(side * 1.93, 0.81, 0), Vector3(0.45, 0.1, 2.45), "steel")
			_box(mount, Vector3(side * 1.95, 1.14, 0), Vector3(0.32, 0.55, 1.6), "orange")
		else:
			_box(mount, Vector3(side * 1.81, 3.14, 0), Vector3(0.18, 0.16, 4.7), "cream")
			var awning := Node3D.new()
			awning.name = "Canopy"
			mount.add_child(awning)
			awning.position = Vector3(side * 1.81, 3.04, 0)
			_box(awning, Vector3(side * 0.62, 0, 0), Vector3(1.25, 0.045, 4.6), "fabric")
		_batch(mount)
	_batch(body)
	return {"body":body,"wings":wings,"wheels":wheels,"mounts":mounts,"signature":"","expansion":0.0}

func _set_expansion(id: int, value: float) -> void:
	cars[id].expansion = value
	for wing: Node3D in cars[id].wings: wing.position.x = float(wing.get_meta("side")) * SLIDE * value
	for mount: Node3D in cars[id].mounts:
		mount.position.x = float(mount.get_meta("side")) * SLIDE * value
		if mount.has_node("Canopy"): mount.get_node("Canopy").scale.x = lerpf(0.06, 1.0, value)

func _furniture(body: Node3D, p: Vector3, kind: String, side: float) -> void:
	match kind:
		"bed":
			_box(body, p + Vector3(0, 0.28, 0), Vector3(0.82, 0.40, 1.5), "steel", true)
			_box(body, p + Vector3(0, 0.53, 0), Vector3(0.84, 0.18, 1.55), "fabric")
			_box(body, p + Vector3(0, 0.66, -0.48), Vector3(0.65, 0.13, 0.35), "cream")
			_box(body, p + Vector3(0, 0.64, 0.31), Vector3(0.85, 0.06, 0.80), "cream")
		"locker":
			_box(body, p + Vector3(side * 0.08, 0.73, 0), Vector3(0.72, 1.46, 1.20), "liner", true)
			for z in [-0.3, 0.3]:
				_box(body, p + Vector3(-side * 0.29, 0.74, z), Vector3(0.035, 1.32, 0.53), "body")
				_box(body, p + Vector3(-side * 0.33, 0.90, z + 0.15), Vector3(0.055, 0.18, 0.035), "steel")
		"desk":
			_box(body, p + Vector3(0, 0.84, 0), Vector3(0.84, 0.10, 1.30), "floor", true)
			for z in [-0.5, 0.5]:
				_box(body, p + Vector3(side * 0.20, 0.40, z), Vector3(0.12, 0.80, 0.12), "steel", true)
			_box(body, p + Vector3(0, 0.94, -0.3), Vector3(0.45, 0.08, 0.35), "orange")
			_box(body, p + Vector3(side * 0.12, 1.10, 0.38), Vector3(0.28, 0.39, 0.20), "steel")
		"lamp":
			_cylinder(body, p + Vector3(0, 0.72, 0), 0.035, 1.44, "steel")
			_box(body, p + Vector3(0, 1.50, 0), Vector3(0.32, 0.25, 0.32), "light")
			_cylinder(body, p + Vector3(0, 0.04, 0), 0.19, 0.08, "steel")

func _rebuild_bridges() -> void:
	for bridge in _bridges: bridge.body.free()
	_bridges.clear()
	for index in range(1, _order.size()):
		var body := AnimatableBody3D.new()
		body.sync_to_physics = false
		body.name = "Gangway_%d_%d" % [_order[index - 1], _order[index]]
		add_child(body)
		var mesh := _box(body, Vector3.ZERO, Vector3(1.12, 0.10, 1), "steel", true)
		_bridges.append({"body":body,"mesh":mesh,"shape":body.get_child(1),"front":_order[index - 1],"rear":_order[index]})
	_update_bridges()

func _update_bridges() -> void:
	for bridge in _bridges:
		if not cars.has(bridge.front) or not cars.has(bridge.rear): continue
		var a: Vector3 = cars[bridge.front].body.to_global(Vector3(0, FLOOR_Y - 0.035, 2.94))
		var b: Vector3 = cars[bridge.rear].body.to_global(Vector3(0, FLOOR_Y - 0.035, -2.94))
		var body: Node3D = bridge.body
		body.global_position = (a + b) * 0.5
		if a.distance_squared_to(b) > 0.001: body.look_at(b, Vector3.UP)
		var length := maxf(0.2, a.distance_to(b) + 0.12)
		bridge.mesh.mesh.size.z = length
		bridge.shape.shape.size.z = length

func _box(parent: Node3D, p: Vector3, size: Vector3, material: String, solid: bool = false) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _materials[material]
	node.position = p
	parent.add_child(node)
	if solid: _shape(parent, p, size)
	return node

func _shape(parent: Node3D, p: Vector3, size: Vector3) -> void:
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	collision.position = p
	parent.add_child(collision)

func _cylinder(parent: Node3D, p: Vector3, radius: float, height: float, material: String, angles: Vector3 = Vector3.ZERO) -> void:
	var node := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 16
	node.mesh = mesh
	node.material_override = _materials[material]
	node.position = p
	node.rotation = angles
	parent.add_child(node)

func _label(parent: Node3D, text: String, p: Vector3, angle: float) -> void:
	var label := Label3D.new()
	label.text = text
	label.font_size = 48
	label.pixel_size = 0.008
	label.modulate = Color("e6ddc2")
	label.outline_size = 2
	label.no_depth_test = false
	label.position = p
	label.rotation.y = angle
	parent.add_child(label)

func _batch(parent: Node3D) -> void:
	var groups: Dictionary = {}
	for child in parent.get_children():
		if child is MeshInstance3D:
			if child.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_ON: continue
			if not groups.has(child.material_override): groups[child.material_override] = []
			groups[child.material_override].append(child)
	for material in groups:
		var nodes: Array = groups[material]
		if nodes.size() < 2: continue
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_material(material)
		for node: MeshInstance3D in nodes: surface.append_from(node.mesh, 0, node.transform)
		var merged := MeshInstance3D.new()
		merged.name = "RigidBatch"
		merged.mesh = surface.commit()
		parent.add_child(merged)
		for node: MeshInstance3D in nodes: node.free()
