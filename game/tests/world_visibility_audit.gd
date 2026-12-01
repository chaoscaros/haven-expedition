extends SceneTree
## 0.1.9 diagnostic audit: real CPU mesh intersections and physics body movement.
## Builds only world + expedition props; no main, GUI, input, simulation or saves.

var world
var stations
var checks := 0
var failures: Array[String] = []
var roof_samples: Array[Dictionary] = []
var passthrough_samples: Array[Dictionary] = []
var clear_routes: Array[Dictionary] = []
var face_cache: Dictionary = {}

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks+=1
	if not ok:failures.append(label)

func mesh_hit(container: Node3D,from: Vector3,to: Vector3) -> Dictionary:
	var nearest := INF
	var result: Dictionary = {}
	for node: MeshInstance3D in container.find_children("*","MeshInstance3D",true,false):
		if not node.is_visible_in_tree() or node.mesh==null:continue
		var id := node.mesh.get_instance_id()
		if not face_cache.has(id):face_cache[id]=node.mesh.get_faces()
		var faces: PackedVector3Array=face_cache[id]
		var a := node.to_local(from)
		var b := node.to_local(to)
		for i in range(0,faces.size(),3):
			var hit: Variant=Geometry3D.segment_intersects_triangle(a,b,faces[i],faces[i+1],faces[i+2])
			if hit==null:continue
			var point: Vector3=node.to_global(hit)
			var distance := from.distance_to(point)
			if distance<nearest:
				nearest=distance
				result={"distance":distance,"height":point.y,"mesh":str(node.get_path())}
	return result

func capsule_cast(from: Vector3,to: Vector3) -> float:
	var shape := CapsuleShape3D.new()
	shape.radius=0.33
	shape.height=1.8
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape=shape
	query.transform.origin=from
	query.motion=to-from
	query.margin=0.01
	var cast: PackedFloat32Array=world.get_world_3d().direct_space_state.cast_motion(query)
	return cast[0] if cast.size()==2 else -1.0

func roof_probe(label: String,container: Node3D,point: Vector3,expected_shelter: bool) -> void:
	var visible := mesh_hit(container,point,point+Vector3.UP*12.0)
	var sheltered: bool=world.shelter_at(point)
	check(not visible.is_empty(),label+" has an actual visible roof triangle overhead")
	check(sheltered==expected_shelter,label+" observed shelter classification is reproducible")
	roof_samples.append({"location":label,"point":[point.x,point.y,point.z],"visible_roof_hit":visible,"sheltered":sheltered})

func traverse_visual(label: String,container: Node3D,from: Vector3,to: Vector3) -> void:
	var visible := mesh_hit(container,from+Vector3.UP,to+Vector3.UP)
	var clear_fraction := capsule_cast(from+Vector3.UP,to+Vector3.UP)
	check(not visible.is_empty(),label+" walking route crosses actual visible triangles")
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
	var frames := 0
	var wall_contact_frames := 0
	var reached := false
	var dt := 1.0/float(Engine.physics_ticks_per_second)
	for frame in range(240):
		await physics_frame
		var direction := Vector3(to.x-actor.position.x,0,to.z-actor.position.z)
		if direction.length()<0.10:
			reached=true
			break
		direction=direction.normalized()
		actor.velocity.x=direction.x*4.6
		actor.velocity.z=direction.z*4.6
		actor.velocity.y-=18.0*dt
		actor.move_and_slide()
		frames+=1
		for i in range(actor.get_slide_collision_count()):
			if absf(actor.get_slide_collision(i).get_normal().y)<0.5:
				wall_contact_frames+=1
				break
	check(reached and clear_fraction>0.999,label+" actual player capsule passes through the visible object")
	passthrough_samples.append({"object":label,"from":[from.x,from.y,from.z],"to":[to.x,to.y,to.z],"route_length_m":from.distance_to(to),"visible_triangle_hit":visible,"capsule_clear_fraction":clear_fraction,"actual_move_and_slide_reached_end":reached,"physics_frames":frames,"wall_contact_frames":wall_contact_frames,"end_position":[actor.position.x,actor.position.y,actor.position.z],"on_floor":actor.is_on_floor()})
	actor.free()

func run() -> void:
	create_timer(30.0).timeout.connect(func():printerr("WORLD_VISIBILITY_AUDIT_TIMEOUT");quit(2))
	world=load("res://scripts/world.gd").new()
	root.add_child(world)
	world.build_world()
	stations=load("res://scripts/expedition_sites.gd").new()
	root.add_child(stations)
	stations.setup(world)
	await physics_frame
	await physics_frame
	var home: Node3D=world.get_node("HearthHouse")
	var recovery: Node3D=world.get_node("FootpathSalvage")
	for x in [-3.0,0.0,3.0]:
		for z in [4.8,5.4]:
			roof_probe("home_porch",home,home.global_position+Vector3(x,1.65,z),false)
		for z in [-4.7,-3.3]:
			roof_probe("recovery_awning",recovery,recovery.global_position+Vector3(x,1.65,z),false)
	roof_probe("home_gable_control",home,home.global_position+Vector3(0,1.65,0),true)
	for site in ["A","B","C"]:
		var p: Vector3=world.locations[site]
		var shed: Node3D=world.get_node({"A":"NorthDepot","B":"HillsideRepair","C":"OldIndustrialYard"}[site])
		roof_probe(site+"_gable_control",shed,p+Vector3(0,1.65,0),true)
	var cabin_from := Vector3(-12,1,-5)
	var cabin_to := Vector3(-12,1,-14)
	var cabin_fraction := capsule_cast(cabin_from,cabin_to)
	clear_routes.append({"route":"home_door","clear_fraction":cabin_fraction})
	check(cabin_fraction>0.999,"home entry and central aisle remain capsule-clear")
	for id: String in stations.nodes:
		var point: Dictionary=stations.nodes[id]
		var origin: Vector3=world.locations[point.site]
		var route: Array[Vector3]=[origin+Vector3(0,1,18),origin+Vector3(0,1,0),point.position+Vector3(0,1,1.6)]
		for i in range(2):
			var fraction := capsule_cast(route[i],route[i+1])
			clear_routes.append({"route":id+"_approach_"+str(i),"clear_fraction":fraction})
			check(fraction>0.999,id+" approach remains capsule-clear "+str(i))
	var c: Vector3=world.locations.C
	await traverse_visual("C_6.4m_storage_tank",world.get_node("OldIndustrialYard"),c+Vector3(17,0.06,-14),c+Vector3(27,0.06,-14))
	var machine: Vector3=stations.nodes.C_unique.position
	await traverse_visual("C_unique_machine",stations._visuals.C_unique.station,machine+Vector3(0,0.06,2),machine+Vector3(0,0.06,-2))
	var parts: Vector3=stations.nodes.A_parts.position
	await traverse_visual("A_parts_table",stations._visuals.A_parts.station,parts+Vector3(0,0.06,2),parts+Vector3(0,0.06,-2))
	var result := {"audit":"0.1.9 world visibility and collision diagnostic","headless":true,"checks":checks,"harness_failures":failures,"unregistered_visible_roof_samples":12,"roof_samples":roof_samples,"pass_through_objects":passthrough_samples,"clear_entrance_and_station_segments":clear_routes,"station_collision_shapes":stations.find_children("*","CollisionShape3D",true,false).size(),"notes":"Audit intentionally demonstrates existing limitations; no production changes, no native visual claim, no main/simulation/player saves loaded."}
	var file := FileAccess.open("res://../evidence/world-visibility-audit-0.1.9.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(result,"\t"))
	file.close()
	print(JSON.stringify(result))
	stations.free()
	world.free()
	quit(0 if failures.is_empty() else 1)
