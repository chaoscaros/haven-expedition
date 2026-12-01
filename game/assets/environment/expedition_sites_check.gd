extends SceneTree
## No-window station inventory, capsule access and visual-state checks.
var checks := 0
var failures: Array[String]=[]

func _initialize() -> void:
	call_deferred("run_check")

func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok:failures.append(label)

func run_check() -> void:
	create_timer(25.0).timeout.connect(func():printerr("EXPEDITION_SITE_CHECK_TIMEOUT");quit(2))
	var world=load("res://scripts/world.gd").new()
	root.add_child(world)
	world.build_world()
	var stations=load("res://scripts/expedition_sites.gd").new()
	root.add_child(stations)
	stations.setup(world)
	var points: Dictionary=stations.get_points()
	check(points.size()==9,"nine physical stations exist")
	check(stations.find_children("*","CollisionShape3D",true,false).size()==179,"station and major indoor prop collisions stay within the explicit 179-primitive budget")
	check(stations.find_children("*","StaticBody3D",true,false).size()==37,"27 station and 10 fixed equipment bodies")
	var state := {"sites":{}}
	for site in ["A","B","C"]:state.sites[site]={"remaining":{"S":14,"M":3,"E":2,"P":12,"F":20},"prepared":false,"unique_taken":false}
	stations.refresh(state)
	await physics_frame
	await physics_frame
	var space: PhysicsDirectSpaceState3D=world.get_world_3d().direct_space_state
	var capsule := CapsuleShape3D.new()
	capsule.radius=0.36
	capsule.height=1.8
	var capsule_segments := 0
	var per_site: Dictionary={}
	for id: String in points:
		var point: Dictionary=points[id]
		check(point.resources==([] if point.unique else (["S","M","E"] if id.ends_with("parts") else ["P","F"])),id+" resource groups stay separate")
		var origin: Vector3=world.locations[point.site]
		# A physical station's centre is occupied. Walk to its proven front-side
		# operating position instead of demanding passage through the equipment.
		var route: Array[Vector3]=[origin+Vector3(0,1.0,18),origin+Vector3(0,1.0,0),point.position+Vector3(0,1.0,1.6)]
		# Approach C's left-side supply from the entrance aisle, rather than
		# diagonally cutting across the actual fuel drum beside the crate.
		if id=="C_supply":route[1].z=origin.z+6.0
		for i in range(route.size()-1):
			var query := PhysicsShapeQueryParameters3D.new()
			query.shape=capsule
			query.transform=Transform3D(Basis.IDENTITY,route[i])
			query.motion=route[i+1]-route[i]
			query.margin=0.015
			var cast := space.cast_motion(query)
			check(not cast.is_empty() and cast[0]>0.999,id+" capsule aisle segment "+str(i))
			capsule_segments+=1
		var inspect := PhysicsRayQueryParameters3D.create(point.position+Vector3(0,1.56,1.6),point.position+Vector3(0,0.85,0))
		inspect.exclude=stations.interaction_collision_rids(id)
		check(not inspect.exclude.is_empty() and space.intersect_ray(inspect).is_empty(),id+" front operation ray excludes only own physical payload")
		for other: String in points:
			if other==id:continue
			for rid: RID in stations.interaction_collision_rids(other):check(not inspect.exclude.has(rid),id+" never excludes another station")
		var station: Node3D=stations._visuals[id].station
		if not per_site.has(point.site):per_site[point.site]={"mesh_surfaces":0,"triangles":0,"labels":0}
		for mesh_node in station.find_children("*","MeshInstance3D",true,false):
			for surface in range(mesh_node.mesh.get_surface_count()):
				per_site[point.site].mesh_surfaces+=1
				var arrays: Array=mesh_node.mesh.surface_get_arrays(surface)
				var indices: PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
				per_site[point.site].triangles+=(indices.size() if not indices.is_empty() else arrays[Mesh.ARRAY_VERTEX].size())/3
		per_site[point.site].labels+=station.find_children("*","Label3D",true,false).size()
		stations.set_active(id)
		check(stations._ring.visible and stations._ring.global_position.is_equal_approx(point.position+Vector3(0,0.075,0)),id+" active ring follows station")
	for site in ["A","B","C"]:
		var dressing: Node3D=stations.get_node("InteriorDressing_"+site)
		for mesh_node in dressing.find_children("*","MeshInstance3D",true,false):
			for surface in range(mesh_node.mesh.get_surface_count()):
				per_site[site].mesh_surfaces+=1
				var arrays: Array=mesh_node.mesh.surface_get_arrays(surface)
				var indices: PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
				per_site[site].triangles+=(indices.size() if not indices.is_empty() else arrays[Mesh.ARRAY_VERTEX].size())/3
		per_site[site].labels+=dressing.find_children("*","Label3D",true,false).size()
		per_site[site].unshadowed_work_lights=1
		var id: String=site+"_unique"
		var before: Dictionary=state.duplicate(true)
		stations.set_work(id,0.7,Transform3D(Basis.IDENTITY,world.locations[site]+Vector3(0,0,18)),"prepare")
		check(stations._visuals[id].fasteners[0].node.position!=stations._visuals[id].fasteners[0].origin,id+" prepare animates real fasteners")
		stations.set_work(id,-1,Transform3D.IDENTITY,"prepare")
		check(stations._visuals[id].fasteners[0].node.position==stations._visuals[id].fasteners[0].origin,id+" cancelled prepare resets")
		check(state==before,id+" visual work never mutates simulation state")
		state.sites[site].prepared=true
		stations.refresh(state)
		stations.set_work(id,0.5,Transform3D(Basis.IDENTITY,world.locations[site]+Vector3(0,0,18)),"load")
		check(stations._visuals[id].payload.position.y>0,id+" loading has bounded lift")
		stations.set_work(id,-1,Transform3D.IDENTITY,"load")
		check(stations._visuals[id].payload.position==Vector3.ZERO and stations._visuals[id].fasteners[0].node.position!=stations._visuals[id].fasteners[0].origin,id+" cancelled load preserves prepared fasteners")
		state.sites[site].unique_taken=true
		state.sites[site].remaining.S=0
		state.sites[site].remaining.F=0
		stations.refresh(state)
		check(not stations._visuals[id].payload.visible,id+" collected device disappears")
		check(not stations._visuals[site+"_parts"].contents.S.visible and stations._visuals[site+"_parts"].contents.M.visible,site+" depleted scrap leaves other parts visible")
		check(not stations._visuals[site+"_supply"].contents.F.visible and stations._visuals[site+"_supply"].contents.P.visible,site+" empty fuel leaves construction supply visible")
		await process_frame
		await physics_frame
		for shape: CollisionShape3D in stations._visuals[id].movable_bodies.unique.get_children():check(shape.disabled,id+" removed equipment shapes disabled")
		for suffix in ["unique","parts","supply"]:
			for shape: CollisionShape3D in stations._visuals[site+"_"+suffix].fixed_body.get_children():check(not shape.disabled,site+" fixed tables and crates survive collection")
		for resource in ["S","F"]:
			var group := "parts" if resource=="S" else "supply"
			for shape: CollisionShape3D in stations._visuals[site+"_"+group].movable_bodies[resource].get_children():check(shape.disabled,site+" depleted "+resource+" shape disabled")
		state.sites[site]=before.sites[site].duplicate(true)
		stations.refresh(state)
		await process_frame
		await physics_frame
		for suffix in ["unique","parts","supply"]:
			for body: StaticBody3D in stations._visuals[site+"_"+suffix].movable_bodies.values():
				for shape: CollisionShape3D in body.get_children():check(not shape.disabled,site+" restored state restores movable collision")
	stations.set_active("")
	check(not stations._ring.visible,"active ring clears")
	var report := {"test":"expedition_sites_0.1.11","headless":true,"checks":checks,"failures":failures,"capsule_aisle_segments":capsule_segments,"collision_shapes":179,"collision_bodies":37,"per_site_geometry_inventory":per_site,"scope":"Static mesh inventory and no-window physics/visual-state checks; no GPU timing or native visual QA."}
	var file := FileAccess.open("res://../evidence/expedition-sites-check-0.1.11.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print(JSON.stringify(report))
	world.free()
	stations.free()
	quit(0 if failures.is_empty() else 1)
