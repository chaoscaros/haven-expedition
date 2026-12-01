extends SceneTree
## CPU geometry, physics and lifecycle checks. No window, save access or GPU readback.

const Visual = preload("res://scripts/facility_visual.gd")
class MaterialFixture:
	extends Node3D
	var materials: Dictionary = {}
	func surface_material(key: String) -> Material:
		if not materials.has(key):
			var material := StandardMaterial3D.new()
			material.resource_name = key
			materials[key] = material
		return materials[key]

var checks := 0
var failures: Array[String] = []
var reports: Array[Dictionary] = []
var inspected_vertices := 0

func _initialize() -> void:
	call_deferred("run_check")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)

func _all_nodes(node: Node) -> Array[Node]:
	var nodes: Array[Node] = [node]
	for child in node.get_children():
		nodes.append_array(_all_nodes(child))
	return nodes

func _mesh_resources(facility: Node3D) -> Array:
	var ids: Array = []
	for node in facility.find_children("*","MeshInstance3D",true,false):
		ids.append(node.mesh.get_instance_id())
	return ids

func _transforms(facility: Node3D) -> Array:
	var result: Array = []
	for node in _all_nodes(facility):
		if node is Node3D:
			result.append(node.transform)
	return result

func _verify_vertices(facility: Node3D) -> bool:
	for node: MeshInstance3D in facility.find_children("*","MeshInstance3D",true,false):
		var relative := facility.global_transform.affine_inverse()*node.global_transform
		for surface in range(node.mesh.get_surface_count()):
			var vertices: PackedVector3Array = node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			for v in vertices:
				inspected_vertices += 1
				var p := relative*v
				if not p.is_finite() or absf(p.x)>0.9001 or absf(p.z)>0.7001 or p.y < -0.0001 or p.y>2.4:
					failures.append("CPU vertex outside footprint/roof clearance: "+facility.kind+" "+str(p))
					return false
	return true

func run_check() -> void:
	var scene := Node3D.new()
	root.add_child(scene)
	var world := MaterialFixture.new()
	scene.add_child(world)
	for kind in ["fuel_rack","service_bench"]:
		var facility := Visual.new()
		scene.add_child(facility)
		facility.setup(kind,world)
		var snapshot: Dictionary = facility.debug_snapshot()
		var meshes := _mesh_resources(facility)
		var nodes := _all_nodes(facility)
		check(snapshot.colliders==1,kind+" exactly one collider")
		check(facility.collision_body is StaticBody3D,kind+" static collider")
		var collision: CollisionShape3D = facility.collision_body.get_child(0)
		check(collision.shape is BoxShape3D,kind+" box collider")
		check(collision.shape.size.is_equal_approx(Vector3(1.68,1.10,1.22)),kind+" collider dimensions")
		check(is_equal_approx(collision.position.y-collision.shape.size.y*0.5,0.30),kind+" floor clearance")
		check(is_equal_approx(snapshot.bounds.position.y,0.0),kind+" feet at zero")
		check(snapshot.meshes<=12 and snapshot.surfaces<=12,kind+" draw surface budget")
		check(snapshot.triangles<=5000,kind+" triangle budget")
		check(nodes.size()<=24,kind+" node budget")
		check(snapshot.signs==1,kind+" one embedded sign")
		for label: Label3D in facility.find_children("*","Label3D",true,false):
			check(label.visibility_range_end<=12.0 and label.pixel_size<=0.003,kind+" close range small sign")
			check(label.billboard==BaseMaterial3D.BILLBOARD_DISABLED and not label.no_depth_test,kind+" sign respects physical depth")
		for mesh: MeshInstance3D in facility.find_children("*","MeshInstance3D",true,false):
			check(mesh.material_override in world.materials.values(),kind+" shared material")
			check(mesh.material_override.transparency==BaseMaterial3D.TRANSPARENCY_DISABLED,kind+" opaque geometry")
		check(not facility.is_processing() and not facility.is_physics_processing(),kind+" caller-owned animation")
		check(facility.interaction_offset()==Vector3(0,0.8,1.15),kind+" front interaction offset")
		check(facility.interaction_offset().z>collision.shape.size.z*0.5+0.28,kind+" interaction outside player radius")
		var idle := _transforms(facility)
		for i in range(41):
			var p := float(i)/40.0
			facility.set_work(p)
			check(facility.work_progress==p,kind+" work progress "+str(i))
			check(_verify_vertices(facility),kind+" animated footprint "+str(i))
			check(_all_nodes(facility).size()==nodes.size() and _mesh_resources(facility)==meshes,kind+" fixed resources "+str(i))
		facility.set_work(0.125)
		check(_transforms(facility)!=idle,kind+" working transforms change")
		var repeated := _transforms(facility)
		facility.set_work(0.125)
		check(_transforms(facility)==repeated,kind+" repeated sample deterministic")
		facility.set_work(-1.0)
		check(_transforms(facility)==idle and facility.work_progress<0.0,kind+" cancel restores every transform")
		for invalid in [NAN,INF,-INF]:
			facility.set_work(0.125)
			facility.set_work(invalid)
			check(_transforms(facility)==idle,kind+" invalid sample safely resets")
		facility.set_work(2.0)
		check(facility.work_progress==1.0,kind+" upper progress clamped")
		facility.set_work(-0.01)
		check(facility.work_progress<0.0,kind+" negative progress cancels")
		facility.setup(kind,world)
		check(_all_nodes(facility).size()==nodes.size() and _mesh_resources(facility)==meshes,kind+" setup idempotent")
		# A built floor is 0.24 m high. The real physics box must leave it clear.
		var floor_body := StaticBody3D.new()
		var floor_collision := CollisionShape3D.new()
		var floor_shape := BoxShape3D.new()
		floor_shape.size = Vector3(2.0,0.24,2.0)
		floor_collision.shape = floor_shape
		floor_collision.position.y = 0.12
		floor_body.add_child(floor_collision)
		scene.add_child(floor_body)
		await physics_frame
		await physics_frame
		var space := scene.get_world_3d().direct_space_state
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = floor_shape
		query.transform.origin = Vector3(0,0.12,0)
		query.exclude = [floor_body.get_rid()]
		check(space.intersect_shape(query).is_empty(),kind+" actual floor does not overlap facility")
		var ray := PhysicsRayQueryParameters3D.create(facility.interaction_offset(),Vector3(0,0.8,0))
		var hit := space.intersect_ray(ray)
		check(not hit.is_empty() and hit.collider==facility.collision_body,kind+" interaction ray hits facility")
		facility.position = Vector3(5,2,-3)
		facility.rotation.y = PI*0.5
		await physics_frame
		await physics_frame
		var anchor := facility.to_global(facility.interaction_offset())
		ray = PhysicsRayQueryParameters3D.create(anchor,facility.to_global(Vector3(0,0.8,0)))
		hit = space.intersect_ray(ray)
		check(anchor.is_equal_approx(Vector3(6.15,2.8,-3)),kind+" rotated front anchor")
		check(not hit.is_empty() and hit.collider==facility.collision_body,kind+" rotated collider follows instance")
		snapshot["nodes"] = nodes.size()
		snapshot["bounds"] = str(snapshot.bounds)
		reports.append(snapshot)
		facility.free()
		floor_body.free()
	var result := {"checks":checks,"failed":failures.size(),"failures":failures,"inspected_cpu_vertices":inspected_vertices,"facilities":reports,"native_visual_review":"not run; root-owned preview"}
	print(JSON.stringify(result))
	var report := FileAccess.open("res://../evidence/facility-visual-check.json",FileAccess.WRITE)
	if report: report.store_string(JSON.stringify(result,"\t"))
	scene.free()
	quit(0 if failures.is_empty() else 1)
