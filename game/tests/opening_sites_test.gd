extends SceneTree
## Real world geometry and production opening-site module, fixed coordinates.
## No main scene, input capture, formal-save writes, or GPU/native launches.
const World = preload("res://scripts/world.gd")
const Sites = preload("res://scripts/opening_sites.gd")
var checks := 0
var failures: Array[String] = []
var world
var sites

func _initialize() -> void:
	_run.call_deferred()

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)
		printerr("OPENING_SITES_FAIL: ",message)

func _run() -> void:
	if DisplayServer.get_name() != "headless" or not OS.get_cmdline_user_args().has("--remote-preview"):
		printerr("OPENING_SITES_TEST requires --headless and --remote-preview.")
		quit(2)
		return
	world = World.new()
	root.add_child(world)
	world.build_world()
	sites = Sites.new()
	root.add_child(sites)
	sites.setup(world)
	for frame in range(3): await physics_frame
	var blank := {"progression":{"vehicle_owned":false,"tools":false,"parts":{"power":false,"fuel_line":false,"starter":false},"installed":{"power":false,"fuel_line":false,"starter":false},"supply_collected":false,"bulk_collected":false,"trailer_released":false,"trailer_recovered":false}}
	var unchanged := JSON.stringify(blank)
	sites.refresh(blank)
	check(JSON.stringify(blank)==unchanged,"scene refresh never modifies progression or inventory")
	check(sites.points.size()==8,"eight distinct opening interactions")
	var count: int = sites.get_child_count()
	sites.setup(world)
	check(sites.get_child_count()==count,"setup is idempotent")
	for key: String in sites.points:
		var row: Dictionary = sites.points[key]
		var point: Vector3 = row.position
		check(point.is_finite(),key+" finite interaction anchor")
		check(not str(row.title).is_empty() and str(row.prompt).begins_with("E "),key+" Chinese interaction label")
		var distance := Vector2(point.x,point.z).length()
		check(distance>70.0,key+" outside the starter home radius")
		if key != "trailer": check(distance<370.0,key+" walking route stays near home")
		check(absf(point.y-world.ground_height(point.x,point.z))<0.85,key+" interaction follows terrain")
		if key != "truck":
			check(_standing_clear(point),key+" actual standing point clears world and station collision")
			check(not sites.interaction_collision_rids(key).is_empty(),key+" station collision available to line-of-sight queries")
	var truck_pose: Transform3D = sites.truck_transform()
	var former_approach := truck_pose.origin+truck_pose.basis*Vector3(2.4,0,0)
	print("OPENING_FORMER_TRUCK_APPROACH ",JSON.stringify(_standing_obstacles(former_approach)))
	check(_standing_clear(sites.truck_service_position()),"disabled truck has a reachable road-facing service position")
	check(sites.points.truck.position.is_equal_approx(sites.truck_service_position()),"truck map and interaction point use actual service position")
	check(absf(truck_pose.basis.get_euler().y+PI*0.75)<0.001,"disabled truck points back down the home route")
	check(truck_pose.origin.distance_to(Vector3.ZERO)>300.0,"disabled truck is not a starter parked at home")
	# The real carriage shell shares the production dimensions and physics shapes.
	var trailer_pose: Transform3D = sites.trailer_transform()
	var dock: Transform3D = sites.trailer_hitch_transform()
	check((dock.origin+dock.basis.z*6.0-trailer_pose.origin).length()<0.26,"dock reconstructs the original carriage centre with only suspension height difference")
	check(sites.docking_error(dock).is_empty(),"precise dock permits coupling")
	var invalid := dock
	invalid.origin.x+=1.26
	check(not sites.docking_error(invalid).is_empty(),"off-bay truck cannot magnetically recover carriage")
	invalid=dock
	invalid.basis=Basis(Vector3.UP,0.19)
	check(not sites.docking_error(invalid).is_empty(),"wrong heading cannot recover carriage")
	check(sites.trailer_collision_rids().size()>=3,"carriage body and wings retain physical collision")
	var recovered: Dictionary = blank.duplicate(true)
	recovered.progression.tools=true
	recovered.progression.parts.power=true
	recovered.progression.installed.fuel_line=true
	recovered.progression.supply_collected=true
	recovered.progression.bulk_collected=true
	recovered.progression.trailer_recovered=true
	sites.refresh(recovered)
	for key in ["tools","power","fuel_line","supply","bulk"]:
		check(not sites.payloads[key].visible,key+" collected contents disappear")
	check(not sites._trailer_body.visible,"recovered carriage is no longer duplicated at B")
	for body: CollisionObject3D in sites._trailer_bodies: check(body.collision_layer==0,"recovered carriage leaves no invisible wall")
	sites.refresh(blank)
	for key in sites.payloads: check(sites.payloads[key].visible,key+" fresh journey restores scene contents")
	check(sites._trailer_body.visible,"fresh journey restores recovery shell")
	sites.set_trailer_collision(false)
	for body: CollisionObject3D in sites._trailer_bodies: check(body.collision_layer==0,"preview can exclude complete stationary shell")
	sites.set_trailer_collision(true)
	for body: CollisionObject3D in sites._trailer_bodies: check(body.collision_layer==1,"failed preview restores shell collision")
	for key in ["supply","tools"]:
		check(sites.shelter_at(sites.fixtures[key].to_global(Vector3(0,0.2,0.8))),key+" real canopy shelters")
		check(not sites.shelter_at(sites.fixtures[key].to_global(Vector3(4,0.2,0.8))),key+" exterior is exposed")
	# Existing road remains free: fixed path samples, no authored collision exclusion.
	var road := [Vector3(0,0,-70),Vector3(-80,0,-190),Vector3(-120,0,-280),Vector3(-150,0,-310)]
	for index in range(road.size()-1):
		var a: Vector3=road[index]
		var b: Vector3=road[index+1]
		for sample in range(12):
			var point: Vector3=a.lerp(b,float(sample)/11.0)
			point.y=world.ground_height(point.x,point.z)+0.30
			check(_standing_clear(point),"road segment %d sample %d remains open" % [index,sample])
	print("OPENING_SITES_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"sites":sites.points.keys(),"scope":"headless geometry and deterministic docking; not human driving or pacing acceptance"}))
	world.queue_free()
	sites.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

func _standing_clear(feet: Vector3) -> bool:
	var obstacles := _standing_obstacles(feet)
	if not obstacles.is_empty(): print("OPENING_BLOCKED_POSITION ",feet," ",JSON.stringify(obstacles))
	return obstacles.is_empty()

func _standing_obstacles(feet: Vector3) -> Array:
	var query := PhysicsShapeQueryParameters3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius=0.33
	shape.height=1.8
	query.shape=shape
	query.transform=Transform3D(Basis.IDENTITY,feet+Vector3.UP*0.9)
	query.collision_mask=1
	var obstacles: Array=[]
	for hit: Dictionary in sites.get_world_3d().direct_space_state.intersect_shape(query,16):
		obstacles.append({"collider":str(hit.collider.get_path()),"position":str(hit.collider.global_position),"shape":hit.shape})
	return obstacles
