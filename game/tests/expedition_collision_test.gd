extends SceneTree
## 0.1.11 physical station regression. Real world, physics rays and CharacterBody
## capsule movement; no main, menus, input capture, simulation clock or save files.

var world
var stations
var checks := 0
var failures: Array[String]=[]
var movements: Array[Dictionary]=[]
var routes: Array[Dictionary]=[]
var shape_counts: Dictionary={}
var state: Dictionary={"sites":{}}
var mesh_cache: Dictionary={}
var surface_samples: Array[Dictionary]=[]

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok:failures.append(label)

func sync_physics() -> void:
	await process_frame
	await physics_frame
	await physics_frame

func ray(a: Vector3,b: Vector3,excluded: Array[RID]=[]) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(a,b)
	query.exclude=excluded
	return world.get_world_3d().direct_space_state.intersect_ray(query)

func body_present(body: StaticBody3D,expected: bool,label: String) -> void:
	check(body.get_child_count()>0,label+" has independent shapes")
	for shape: CollisionShape3D in body.get_children():check(shape.disabled!=expected,label+" shape enabled state matches contents")

func make_actor(from: Vector3) -> CharacterBody3D:
	var actor := CharacterBody3D.new()
	actor.floor_snap_length=0.4
	actor.floor_max_angle=deg_to_rad(48.0)
	var collision := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius=0.33
	capsule.height=1.8
	collision.shape=capsule
	collision.position.y=0.9
	actor.add_child(collision)
	root.add_child(actor)
	actor.position=from
	actor.reset_physics_interpolation()
	return actor

func move_capsule(label: String,from: Vector3,to: Vector3,blocked: bool,owner_id: String="") -> Dictionary:
	var actor := make_actor(from)
	await physics_frame
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape=actor.get_child(0).shape
	query.transform=actor.get_child(0).global_transform
	query.exclude=[actor.get_rid()]
	query.margin=0.001
	check(world.get_world_3d().direct_space_state.intersect_shape(query).is_empty(),label+" starts without overlap")
	var frames := 0
	var contacts := 0
	var stopped := 0
	var reached := false
	var observed: Array[String]=[]
	for frame in range(600):
		await physics_frame
		var direction := Vector3(to.x-actor.position.x,0,to.z-actor.position.z)
		if direction.length()<0.10:
			reached=true
			break
		direction=direction.normalized()
		actor.velocity.x=direction.x*4.6
		actor.velocity.z=direction.z*4.6
		actor.velocity.y-=18.0/float(Engine.physics_ticks_per_second)
		var before := actor.position
		actor.move_and_slide()
		frames+=1
		var matching := false
		for n in range(actor.get_slide_collision_count()):
			var hit := actor.get_slide_collision(n)
			var body := hit.get_collider() as Node
			if absf(hit.get_normal().y)>=0.5 or body==null:continue
			var role := str(body.get_meta("collision_role",""))
			if not role.is_empty() and not observed.has(role):observed.append(role)
			if body.is_in_group("collision_test_wall") or (not role.is_empty() and (owner_id.is_empty() or body.get_meta("station_id","")==owner_id)):
				matching=true
		if matching:contacts+=1
		if matching and actor.position.distance_to(before)<0.004:stopped+=1
		else:stopped=0
		if stopped>=6:break
	check((not reached and stopped>=6 and contacts>=6) if blocked else reached,label+(" stops against actual object for six forward ticks" if blocked else " reaches destination with real move_and_slide"))
	check(actor.is_on_floor(),label+" remains on the original floor")
	var result := {"route":label,"frames":frames,"reached":reached,"contacts":contacts,"continued_stopped_ticks":stopped,"roles":observed,"start":array3(from),"end":array3(actor.position),"target":array3(to),"on_floor":actor.is_on_floor()}
	movements.append(result)
	actor.free()
	return result

func array3(v: Vector3) -> Array:
	return [v.x,v.y,v.z]

func access_ray(id: String,from: Vector3) -> bool:
	var point: Vector3=stations.nodes[id].position
	return from.distance_to(point)<=4.0 and ray(from+Vector3.UP*1.5,point+Vector3.UP*0.85,stations.interaction_collision_rids(id)).is_empty()

func probe_resource(id: String,resource: String) -> Dictionary:
	var segment := resource_segment(id,resource)
	return ray(segment[0],segment[1])

func resource_segment(id: String,resource: String) -> Array[Vector3]:
	var p: Vector3=stations.nodes[id].position
	if resource=="unique":p.y+={"A":0.65,"B":0.8,"C":0.68}[stations.nodes[id].site]
	elif resource=="P":p+=Vector3(-0.62,0.5,0)
	elif resource=="F":p+=Vector3(0.58,0.55,0)
	else:p+=Vector3({"S":-0.66,"M":0.0,"E":0.66}[resource],1.15,0)
	return [p+Vector3(0,0,0.6),p-Vector3(0,0,0.6)]

func nearest_visible_surface(container: Node3D,a: Vector3,b: Vector3) -> Vector3:
	var distance := INF
	var result := Vector3(INF,INF,INF)
	for node: MeshInstance3D in container.find_children("*","MeshInstance3D",true,false):
		if not node.is_visible_in_tree() or node.mesh==null:continue
		var id := node.mesh.get_instance_id()
		if not mesh_cache.has(id):mesh_cache[id]=node.mesh.get_faces()
		var faces: PackedVector3Array=mesh_cache[id]
		var local_a := node.to_local(a)
		var local_b := node.to_local(b)
		for i in range(0,faces.size(),3):
			var hit: Variant=Geometry3D.segment_intersects_triangle(local_a,local_b,faces[i],faces[i+1],faces[i+2])
			if hit==null:continue
			var global_hit: Vector3=node.to_global(hit)
			if a.distance_to(global_hit)<distance:
				distance=a.distance_to(global_hit)
				result=global_hit
	return result

func compare_surface(label: String,container: Node3D,a: Vector3,b: Vector3,tolerance: float) -> void:
	var visible := nearest_visible_surface(container,a,b)
	var physical := ray(a,b)
	check(visible.is_finite() and not physical.is_empty(),label+" independent CPU mesh and physics ray both find the object")
	var error := INF
	if visible.is_finite() and not physical.is_empty():error=visible.distance_to(physical.position)
	check(error<=tolerance,label+" primitive surface agrees with original visible mesh within "+str(tolerance)+"m")
	surface_samples.append({"sample":label,"mesh_hit":array3(visible),"physical_hit":[] if physical.is_empty() else array3(physical.position),"surface_distance_m":error,"tolerance_m":tolerance})

func test_visible_surface_correspondence() -> void:
	# Compare actual authored CPU mesh triangles, not collision helpers or AABBs.
	for id: String in stations.nodes:
		for resource: String in stations._visuals[id].movable_bodies:
			var segment := resource_segment(id,resource)
			compare_surface(id+"_"+resource,stations._visuals[id].station,segment[0],segment[1],0.10)
		if id.ends_with("parts"):
			var p: Vector3=stations.nodes[id].position+Vector3(0.98,0,0)
			compare_surface(id+"_tabletop",stations._visuals[id].station,p+Vector3.UP*1.6,p+Vector3.UP*0.7,0.015)
	for x in [-8.0,8.0]:
		for z in [-9.0,-3.0]:
			var p: Vector3=world.locations.A+Vector3(x,1.0,z)
			compare_surface("A_shelf_"+str(x)+"_"+str(z),world.get_node("NorthDepot"),p+Vector3(0,0,1.1),p-Vector3(0,0,1.1),0.025)
	var shelf: Vector3=world.locations.B+Vector3(-7,1,-7)
	compare_surface("B_shelf",world.get_node("HillsideRepair"),shelf+Vector3(0,0,0.9),shelf-Vector3(0,0,0.9),0.025)
	var imported := [
		["A_imported_drum","A","NorthDepot",Vector3(8.75,0.78,0)],
		["B_imported_compressor","B","HillsideRepair",Vector3(8,0.62,-8)],
		["C_imported_pump","C","OldIndustrialYard",Vector3(-9.55,0.7,-5)]
	]
	for row in imported:
		var p: Vector3=world.locations[row[1]]+row[3]
		compare_surface(row[0],world.get_node(row[2]),p+Vector3(0,0,1.0),p-Vector3(0,0,1.0),0.04)

func test_shapes_and_state() -> void:
	check(stations.get_points().size()==9,"all nine stations retained")
	check(stations.interaction_collision_rids("unknown").is_empty(),"unknown station never excludes any collider")
	var shapes: Array[Node]=stations.find_children("*","CollisionShape3D",true,false)
	var bodies: Array[Node]=stations.find_children("*","StaticBody3D",true,false)
	check(shapes.size()==179,"explicit low-cost budget: 179 added primitive shapes")
	check(bodies.size()==37,"explicit body budget: 27 station and 10 fixed equipment bodies")
	var seen_rids: Array[RID]=[]
	for id: String in stations.nodes:
		var expected_bodies: int=2 if id.ends_with("unique") else (4 if id.ends_with("parts") else 3)
		var rids: Array[RID]=stations.interaction_collision_rids(id)
		check(rids.size()==expected_bodies,id+" returns precisely its fixed and movable bodies")
		var count := 0
		for body: StaticBody3D in stations._visuals[id].station.find_children("*","StaticBody3D",true,false):
			check(body.get_meta("station_id")==id and rids.has(body.get_rid()),id+" body ownership is exact")
			check(not seen_rids.has(body.get_rid()),id+" never shares collision RID with another station")
			seen_rids.append(body.get_rid())
			count+=body.get_child_count()
		shape_counts[id]=count
	for shape: CollisionShape3D in shapes:
		check(shape.shape is BoxShape3D or shape.shape is CylinderShape3D,"only boxes and cylinders; no imported triangle collision")
		var extent: float=shape.shape.size.length() if shape.shape is BoxShape3D else maxf(shape.shape.height,shape.shape.radius*2.0)
		check(extent<5.3,"individual collision shape cannot become a room blocker")
	for body: StaticBody3D in stations.get_node("FixedEquipmentCollisions").get_children():
		check(not seen_rids.has(body.get_rid()),"shared indoor equipment is never excluded for a station")
	for id: String in stations.nodes:
		var visual: Dictionary=stations._visuals[id]
		body_present(visual.fixed_body,true,id+" fixed structure")
		for resource: String in visual.movable_bodies:
			body_present(visual.movable_bodies[resource],true,id+" "+resource)
			var hit := probe_resource(id,resource)
			check(not hit.is_empty() and hit.collider==visual.movable_bodies[resource],id+" independent ray hits the displayed "+resource)
	var saved: Dictionary=JSON.parse_string(JSON.stringify(state))
	for site: String in state.sites:
		state.sites[site].unique_taken=true
		state.sites[site].prepared=true
		for resource: String in state.sites[site].remaining:state.sites[site].remaining[resource]=0
	stations.refresh(state)
	await sync_physics()
	for id: String in stations.nodes:
		var visual: Dictionary=stations._visuals[id]
		body_present(visual.fixed_body,true,id+" empty fixed structure remains")
		for resource: String in visual.movable_bodies:
			body_present(visual.movable_bodies[resource],false,id+" depleted "+resource)
			var hit := probe_resource(id,resource)
			check(hit.is_empty() or hit.collider==visual.fixed_body,id+" taken content no longer blocks its former silhouette; empty crate back may remain")
			if resource=="P":check(not hit.is_empty() and hit.collider==visual.fixed_body,id+" empty shipping crate back remains a real fixed surface")
	# Physical walking is allowed on top of the remaining 0.22m pallet after removal.
	for site in ["A","B","C"]:
		var p: Vector3=stations.nodes[site+"_unique"].position
		await move_capsule(site+"_removed_unique_top_clear",p+Vector3(0,0.24,0.15),p+Vector3(0,0.24,-0.15),false)
	state=saved
	stations.refresh(state)
	await sync_physics()
	for id: String in stations.nodes:
		for resource: String in stations._visuals[id].movable_bodies:
			body_present(stations._visuals[id].movable_bodies[resource],true,id+" JSON-restored "+resource)
			check(not probe_resource(id,resource).is_empty(),id+" loaded state restores actual resource ray")
	# Independently consume one resource; all other contents, fixed table and peers survive.
	state.sites.A.remaining.S=0
	stations.refresh(state)
	await sync_physics()
	body_present(stations._visuals.A_parts.movable_bodies.S,false,"partial S depletion")
	body_present(stations._visuals.A_parts.movable_bodies.M,true,"partial depletion keeps M")
	body_present(stations._visuals.B_parts.movable_bodies.S,true,"partial depletion keeps neighbouring site")
	state.sites.A.remaining.S=14
	stations.refresh(state)
	await sync_physics()
	for id in ["A_unique","B_unique","C_unique"]:
		var body: StaticBody3D=stations._visuals[id].movable_bodies.unique
		var original := body.global_transform
		stations.set_work(id,0.7,Transform3D(Basis.IDENTITY,stations.nodes[id].position+Vector3(3,0,8)),"load")
		check(body.global_position.distance_to(original.origin)>0.2,id+" collision follows the animated payload")
		stations.set_work(id,-1.0,Transform3D.IDENTITY)
		check(body.global_transform.is_equal_approx(original),id+" cancellation returns collider with visual")
		stations.set_work(id,0.8,Transform3D.IDENTITY,"prepare")
		check(body.global_transform.is_equal_approx(original),id+" loosening does not displace physical equipment")
		stations.set_work(id,-1.0,Transform3D.IDENTITY)

func test_access_and_motion() -> void:
	for id: String in stations.nodes:
		var spec: Dictionary=stations.nodes[id]
		var p: Vector3=spec.position
		var origin: Vector3=world.locations[spec.site]
		var route: Array[Vector3]=[origin+Vector3(0,0.06,18),origin+Vector3(0,0.06,0),p+Vector3(0,0.06,1.6)]
		if id=="C_supply":route[1].z=origin.z+6.0
		for segment in range(2):
			var movement := await move_capsule(id+"_access_"+str(segment),route[segment],route[segment+1],false)
			check(movement.contacts==0,id+" approach has no equipment contact in segment "+str(segment))
		check(access_ray(id,route[2]),id+" reachable side permits 4m interaction excluding only itself")
		routes.append({"id":id,"approach":array3(route[2]),"distance":route[2].distance_to(p),"accessible":access_ray(id,route[2])})
		# Walk directly into every physical station. The fixed pallet/table is still
		# real even when a high payload is above the player's feet.
		await move_capsule(id+"_blocks_walkthrough",p+Vector3(0,0.06,1.6),p+Vector3(0,0.06,-1.6),true,id)
	# Independent furniture probes hit shelves, imported machines and the lift arms.
	var probes := [
		["A_west_shelf",world.locations.A+Vector3(-8,0.06,0),world.locations.A+Vector3(-8,0.06,-4.3)],
		["A_east_shelf",world.locations.A+Vector3(8,0.06,-6),world.locations.A+Vector3(8,0.06,-10.5)],
		["B_shelf",world.locations.B+Vector3(-7,0.06,-5.5),world.locations.B+Vector3(-7,0.06,-8)],
		["A_drum_cluster",world.locations.A+Vector3(9,0.06,2),world.locations.A+Vector3(9,0.06,-1)],
		["B_compressor",world.locations.B+Vector3(8,0.06,-6.0),world.locations.B+Vector3(8,0.06,-8.5)],
		["C_pump",world.locations.C+Vector3(-9,0.06,-2),world.locations.C+Vector3(-9,0.06,-5.5)]
	]
	for row in probes:await move_capsule(row[0],row[1],row[2],true)
	# Real shed rear wall remains in the ray despite the target station exclusions.
	var unique: Vector3=stations.nodes.A_unique.position
	var wall_hit := ray(world.locations.A+Vector3(0,1.5,-15),unique+Vector3(0,0.85,0),stations.interaction_collision_rids("A_unique"))
	check(not wall_hit.is_empty() and not stations.interaction_collision_rids("A_unique").has(wall_hit.rid),"actual depot rear wall still occludes unique equipment")
	var parts: Vector3=stations.nodes.A_parts.position
	var cross := ray(parts+Vector3(0,1.15,1),parts-Vector3(0,0,1)+Vector3.UP*1.15,stations.interaction_collision_rids("A_unique"))
	check(not cross.is_empty() and cross.collider.get_meta("station_id","")=="A_parts","excluding unique station does not erase another station from ray")
	# A wall within the normal 4m interaction span must prevent access, then removal restores it.
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size=Vector3(2,3,0.12)
	shape.shape=box
	wall.add_child(shape)
	root.add_child(wall)
	wall.position=parts+Vector3(0,1.5,0.8)
	await sync_physics()
	check(not access_ray("A_parts",parts+Vector3(0,0.06,1.6)),"a wall inside 4m prevents interaction through geometry")
	wall.free()
	await sync_physics()
	check(access_ray("A_parts",parts+Vector3(0,0.06,1.6)),"removing separate wall restores station interaction")

func run() -> void:
	create_timer(120.0).timeout.connect(func():printerr("EXPEDITION_COLLISION_TIMEOUT");quit(2))
	world=load("res://scripts/world.gd").new()
	root.add_child(world)
	world.build_world()
	stations=load("res://scripts/expedition_sites.gd").new()
	root.add_child(stations)
	stations.setup(world)
	for site in ["A","B","C"]:state.sites[site]={"unique_taken":false,"prepared":false,"remaining":{"S":14,"M":3,"E":2,"P":12,"F":20}}
	stations.refresh(state)
	await sync_physics()
	await test_shapes_and_state()
	test_visible_surface_correspondence()
	await test_access_and_motion()
	var report := {"test":"expedition_collision_0.1.11","headless":true,"checks":checks,"passed":checks-failures.size(),"failures":failures,"station_shapes":shape_counts,"total_shapes":stations.find_children("*","CollisionShape3D",true,false).size(),"total_bodies":stations.find_children("*","StaticBody3D",true,false).size(),"access":routes,"actual_capsule_movement":movements,"independent_visible_mesh_surface_samples":surface_samples,"source_sha256":FileAccess.get_sha256("res://scripts/expedition_sites.gd"),"scope":"Native physics CPU fixtures and primitive budget. No GUI, screenshots, input, formal saves or real-user playtest."}
	var file := FileAccess.open("res://../evidence/expedition-collision-test-0.1.11.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print("EXPEDITION_COLLISION_TEST: ",checks," checks, ",failures.size()," failures; ",movements.size()," actual capsule movements")
	for failure in failures:printerr("FAIL: ",failure)
	stations.free()
	world.free()
	quit(0 if failures.is_empty() else 1)
