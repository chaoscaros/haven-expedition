extends SceneTree
## Headless raw-source asset contract; no main scene, native window or saves.
var checks: Array[Dictionary] = []
class FixtureWorld:
	extends Node3D
	func ground_height(x: float,z: float) -> float: return x*.004+z*.003
	func surface_material(_key: String) -> Material: return StandardMaterial3D.new()

func _initialize() -> void: _run.call_deferred()
func check(title: String,passed: bool) -> void:
	checks.append({"name":title,"passed":passed})
	if not passed: push_error(title)

func _road_distance(p: Vector2) -> float:
	var points: Array[Vector2] = [Vector2(0,18),Vector2(-30,28),Vector2(-65,25)]
	var result := INF
	for i in range(points.size()-1):
		var a: Vector2 = points[i]
		var d: Vector2 = points[i+1]-a
		result = minf(result,p.distance_to(a+d*clampf((p-a).dot(d)/d.length_squared(),0,1)))
	return result

func _run() -> void:
	var world := FixtureWorld.new()
	root.add_child(world)
	var helper = load("res://scripts/route_art.gd").new()
	world.add_child(helper)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	check("raw source GLB imports",document.append_from_file(helper.ASSET,state) == OK)
	helper._geometry = document.generate_scene(state)
	helper.apply(world)
	var stats: Dictionary = helper.debug_snapshot()
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(helper.MANIFEST))
	check("four spatial prop groups",stats.groups == 4)
	check("geometry below 30000 triangles",stats.triangles < 30000)
	check("source merged to at most 20 surfaces",stats.glb_surfaces <= 20)
	check("source triangle manifest matches",stats.glb_triangles == manifest.triangles)
	check("source surface manifest matches",stats.glb_surfaces == manifest.surfaces)
	check("seven bounded large prop colliders",stats.collisions == 7 and stats.collisions == manifest.collisions.size())
	check("no lights or runtime processing",stats.lights == 0 and not stats.process_enabled and not helper.is_physics_processing())
	var before: Dictionary = stats.duplicate(true)
	helper.apply(world)
	check("repeated apply is idempotent",helper.debug_snapshot() == before)
	var invalid_normals := 0
	var invalid_vertices := 0
	var road_intrusions := 0
	var door_intrusions := 0
	var workshop_intrusions := 0
	var interaction_intrusions := 0
	var tested_vertices := 0
	var wood_uv := false
	for mesh: MeshInstance3D in helper._geometry.find_children("*","MeshInstance3D",true,false):
		check("material and visibility assigned: "+str(mesh.name),mesh.material_override != null and mesh.visibility_range_end > 0 and mesh.visibility_range_end <= 180)
		if "__wood__" in str(mesh.name):
			var material := mesh.material_override as StandardMaterial3D
			wood_uv = not material.uv1_triplanar and material.uv1_scale == Vector3.ONE
		for surface in range(mesh.mesh.get_surface_count()):
			var arrays := mesh.mesh.surface_get_arrays(surface)
			for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
				var p: Vector3 = mesh.global_transform*v
				tested_vertices += 1
				if not p.is_finite(): invalid_vertices += 1
				if _road_distance(Vector2(p.x,p.z)) < 3.3: road_intrusions += 1
				if p.x>-14.1 and p.x<-9.9 and p.z>-6 and p.z<8: door_intrusions += 1
				if p.x>-7.5 and p.x<.8 and p.z>-10 and p.z<1: workshop_intrusions += 1
				if Vector2(p.x+65,p.z-28).length()<2.6: interaction_intrusions += 1
			for n: Vector3 in arrays[Mesh.ARRAY_NORMAL]:
				if not n.is_finite() or n.length_squared() < .90: invalid_normals += 1
	check("all geometry positions finite",invalid_vertices == 0)
	check("all exported normals normalized",invalid_normals == 0)
	check("photographic timber uses authored UVs",wood_uv)
	check("original carriageway has no new prop intrusion",road_intrusions == 0)
	check("front door approach stays clear",door_intrusions == 0)
	check("workshop interaction and build spot stay clear",workshop_intrusions == 0)
	check("recovery interaction radius stays clear",interaction_intrusions == 0)
	var collision_intrusions := 0
	for node: CollisionShape3D in helper.find_children("*","CollisionShape3D",true,false):
		var size: Vector3 = node.shape.size
		var p := node.global_position
		for sx in [-1.0,1.0]:
			for sz in [-1.0,1.0]:
				var xz := Vector2(p.x+sx*size.x*.5,p.z+sz*size.z*.5)
				if _road_distance(xz)<3.3 or (xz.x>=10 and xz.x<=50 and absf(xz.y)<=24):collision_intrusions += 1
		var nearest := Vector2(clampf(-65,p.x-size.x*.5,p.x+size.x*.5),clampf(28,p.z-size.z*.5,p.z+size.z*.5))
		if nearest.distance_to(Vector2(-65,28))<2.6:collision_intrusions += 1
	check("large-prop hulls avoid roads, build land and interaction",collision_intrusions == 0)
	var ground_errors := 0
	for v: Vector3 in helper._ground_samples:
		if absf(v.y-world.ground_height(v.x,v.z)-.014) > .00001: ground_errors += 1
	check("ground ribbons follow original terrain plus 14 mm",ground_errors == 0 and helper._ground_samples.size() > 500)
	check("four ground strips add no physical surface",helper.find_children("*","CollisionShape3D",true,false).size() == 7)
	var failed := 0
	for c in checks:
		if not c.passed: failed += 1
	var report := {"passed":checks.size()-failed,"failed":failed,"checks":checks,"geometry":stats,"tested_prop_vertices":tested_vertices,"road_prop_intrusions":road_intrusions,"interaction_prop_intrusions":interaction_intrusions,"invalid_normals":invalid_normals,"ground_height_errors":ground_errors,"native_render_tested":false,"scope":"Headless source model, layout and static hull contract only; no gameplay or GPU performance claim."}
	var file := FileAccess.open("res://../evidence/route-art-v0120-check.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	print("ROUTE_ART_CHECK ",JSON.stringify(report))
	world.free()
	quit(0 if failed == 0 else 1)
