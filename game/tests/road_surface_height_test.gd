extends SceneTree
## Headless geometry evidence only: actual committed road meshes versus independent
## brute-force plane/edge intersection and native ray checks. No rendering or driving.

const World = preload("res://scripts/world.gd")
const FALLBACK := -1234.5
var checks := 0
var failures: Array[String] = []
var finished: Array[String] = []
var world
var meshes: Array[MeshInstance3D] = []
var faces: Array[Dictionary] = []
var reference_checks := 0
var maximum_bucket := 0

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	world = World.new()
	root.add_child(world)
	near(world.road_surface_height(0,0,FALLBACK),FALLBACK,"unbuilt world returns fallback")
	world.build_world()
	for child in world.get_children():
		if child is MeshInstance3D and child.material_override == world.surface_material("road_soft"):
			meshes.append(child)
	faces = extract_faces(meshes)
	_test_mesh_contract()
	_test_reference_samples()
	_test_edges_and_seams()
	_test_highest_surface()
	_test_readonly_queries()
	check(finished == ["contract","reference","edges","highest","readonly"],"every section completes without a script abort")
	var summary := {"checks":checks,"failures":failures,"reference_checks":reference_checks,"road_meshes":meshes.size(),"road_triangles":faces.size(),"index_cells":world._road_surface_cells.size(),"maximum_bucket_triangles":maximum_bucket,"headless":true,"render_or_driving_acceptance":false}
	print("ROAD_SURFACE_HEIGHT_TEST " + JSON.stringify(summary))
	world.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)
		printerr("FAIL: ",description)

func near(actual: float, expected: float, description: String, tolerance: float = 0.0005) -> void:
	check(is_finite(actual) and absf(actual-expected)<=tolerance,"%s (%.8f / %.8f)" % [description,actual,expected])

func extract_faces(sources: Array[MeshInstance3D]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for node in sources:
		for surface in range(node.mesh.get_surface_count()):
			var data: Array = node.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX] if data[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
			var count: int = indices.size() if not indices.is_empty() else vertices.size()
			for offset in range(0,count-2,3):
				var triangle: Array[Vector3] = []
				for corner in range(3):
					var index: int = indices[offset+corner] if not indices.is_empty() else offset+corner
					triangle.append(node.global_transform*vertices[index])
				var a: Vector3 = triangle[0]
				var b: Vector3 = triangle[1]
				var c: Vector3 = triangle[2]
				result.append({"a":a,"b":b,"c":c,"min_x":minf(a.x,minf(b.x,c.x)),"max_x":maxf(a.x,maxf(b.x,c.x)),"min_z":minf(a.z,minf(b.z,c.z)),"max_z":maxf(a.z,maxf(b.z,c.z)),"top":maxf(a.y,maxf(b.y,c.y))+10.0})
	return result

func brute_height(x: float, z: float, source: Array[Dictionary], fallback: float = FALLBACK) -> float:
	# Independent double-precision reference: scan every committed mesh face,
	# test three oriented edge half-spaces, then intersect a vertical ray with its
	# 3-D plane. It uses neither the production grid nor barycentric interpolation.
	# Native Geometry3D alone loses an exact shared edge at the (-120,-280) junction.
	var found := false
	var highest := 0.0
	for face in source:
		if x<float(face.min_x)-0.0001 or x>float(face.max_x)+0.0001 or z<float(face.min_z)-0.0001 or z>float(face.max_z)+0.0001:
			continue
		var a: Vector3 = face.a
		var b: Vector3 = face.b
		var c: Vector3 = face.c
		var abx := float(b.x)-float(a.x)
		var aby := float(b.y)-float(a.y)
		var abz := float(b.z)-float(a.z)
		var acx := float(c.x)-float(a.x)
		var acy := float(c.y)-float(a.y)
		var acz := float(c.z)-float(a.z)
		var edge_ab := abx*(z-float(a.z))-abz*(x-float(a.x))
		var edge_bc := (float(c.x)-float(b.x))*(z-float(b.z))-(float(c.z)-float(b.z))*(x-float(b.x))
		var edge_ca := (float(a.x)-float(c.x))*(z-float(c.z))-(float(a.z)-float(c.z))*(x-float(c.x))
		if not ((edge_ab>=-0.00000001 and edge_bc>=-0.00000001 and edge_ca>=-0.00000001) or (edge_ab<=0.00000001 and edge_bc<=0.00000001 and edge_ca<=0.00000001)):
			continue
		var nx := aby*acz-abz*acy
		var ny := abz*acx-abx*acz
		var nz := abx*acy-aby*acx
		if absf(ny)<0.000000000001:continue
		var height := float(a.y)-(nx*(x-float(a.x))+nz*(z-float(a.z)))/ny
		if not found or height>highest:
			highest=height
			found=true
	return highest if found else fallback

func native_brute_height(x: float, z: float, source: Array[Dictionary], fallback: float = FALLBACK) -> float:
	var found := false
	var highest := 0.0
	for face in source:
		if x<float(face.min_x)-0.0001 or x>float(face.max_x)+0.0001 or z<float(face.min_z)-0.0001 or z>float(face.max_z)+0.0001:
			continue
		var hit: Variant = Geometry3D.ray_intersects_triangle(Vector3(x,face.top,z),Vector3.DOWN,face.a,face.b,face.c)
		if hit is Vector3 and (not found or hit.y>highest):
			highest = hit.y
			found = true
	return highest if found else fallback

func compare_point(x: float, z: float, description: String) -> void:
	reference_checks += 1
	near(world.road_surface_height(x,z,FALLBACK),brute_height(x,z,faces),description+" at (%.5f,%.5f)" % [x,z])

func _test_mesh_contract() -> void:
	check(meshes.size()==world._roads.size() and meshes.size()==6,"all six authored road ribbons are indexed")
	check(faces.size()>1000 and world._road_surface_triangles.size()==faces.size(),"index contains every actual nondegenerate road mesh triangle")
	for node in meshes:
		check(node.get_child_count()==0,"road ribbon still has no added collision or helper node")
		check(node.cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,"road shadow contract remains unchanged")
		check(node.transform==Transform3D.IDENTITY,"road mesh remains in existing world-coordinate geometry")
		for surface in range(node.mesh.get_surface_count()):
			var data: Array = node.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
			check(data[Mesh.ARRAY_NORMAL].size()==vertices.size() and data[Mesh.ARRAY_TEX_UV].size()==vertices.size(),"road retains its normals and texture coordinates")
	var terrain_count := 0
	var terrain_triangles := 0
	for child in world.get_children():
		if child is MeshInstance3D and str(child.name).begins_with("Terrain_"):
			terrain_count += 1
			check(child.get_child_count()==1 and child.get_child(0) is StaticBody3D,"terrain chunk retains original static collision")
			var shape: CollisionShape3D = child.get_child(0).get_child(0)
			check(shape.shape is ConcavePolygonShape3D,"terrain collider remains triangle-based")
			terrain_triangles += shape.shape.get_faces().size()/3
	check(terrain_count==36 and terrain_triangles==115200,"terrain mesh/collision topology remains unchanged")
	for bucket: Array in world._road_surface_cells.values():
		maximum_bucket = maxi(maximum_bucket,bucket.size())
	check(maximum_bucket>0 and maximum_bucket<faces.size()/10,"each queried cell contains a small subset of total road faces")
	finished.append("contract")

func _test_reference_samples() -> void:
	for road: Array in world._roads:
		for segment in range(road.size()-1):
			var a: Vector3 = road[segment]
			var b: Vector3 = road[segment+1]
			for ratio in [0.0,0.13,0.5,0.87,1.0]:
				var p := a.lerp(b,ratio)
				compare_point(p.x,p.z,"authored centerline/junction agrees with mesh ray")
	for index in range(0,faces.size(),7):
		var face: Dictionary = faces[index]
		var p: Vector3 = (face.a+face.b+face.c)/3.0
		compare_point(p.x,p.z,"actual triangle interior agrees with brute mesh ray")
	var rng := RandomNumberGenerator.new()
	rng.seed = 730018
	for sample_index in range(240):
		var face: Dictionary = faces[rng.randi_range(0,faces.size()-1)]
		var u := rng.randf_range(0.1,0.8)
		var v := rng.randf_range(0.1,0.9-u)
		var p: Vector3 = face.a*(1.0-u-v)+face.b*u+face.c*v
		compare_point(p.x,p.z,"interior random mesh sample agrees with brute ray")
		near(world.road_surface_height(p.x,p.z,FALLBACK),native_brute_height(p.x,p.z,faces),"interior random mesh sample also agrees with native Geometry3D rays")
	for p in [Vector2(2000,2000),Vector2(-1100,-2000),Vector2(1100,-1900),Vector2(70,-100)]:
		near(brute_height(p.x,p.y,faces),FALLBACK,"off-road reference has no road hit")
		near(world.road_surface_height(p.x,p.y,FALLBACK),FALLBACK,"off-road query preserves fallback")
	finished.append("reference")

func _test_edges_and_seams() -> void:
	# The home approach is straight and flat, so exact edge/end positions can also
	# be checked analytically without relying on a floating-point native ray edge.
	var first_corner: Vector3 = faces[0].c
	var half_width := absf(first_corner.x)
	near(world.road_surface_height(0,-20,FALLBACK),0.06,"flat road returns visible ribbon lift above terrain")
	for x in [-half_width,half_width]:
		near(world.road_surface_height(x,-20,FALLBACK),0.06,"exact lateral road edge is included")
		near(world.road_surface_height(x*1.0005,-20,FALLBACK),FALLBACK,"point just outside lateral road edge falls back")
	for z in [-64.0,-32.0,-16.0,0.0,16.0]:
		for offset in [-0.0001,0.0,0.0001]:
			compare_point(0,z+offset,"negative and positive grid cell boundary has no seam")
	for z in [-65.0,-60.0,-55.0,-50.0,-45.0,-40.0]:
		compare_point(0,z,"adjacent ribbon section seam agrees with mesh")
		compare_point(half_width,z,"lateral vertex at section seam agrees with mesh")
	for index in range(0,faces.size(),43):
		var face: Dictionary = faces[index]
		var a: Vector3 = face.a
		compare_point(a.x,a.z,"exact authored triangle vertex agrees with brute ray")
	# At this authored junction the highest face ends exactly on its b/c edge.
	# Check the edge's own midpoint Y directly, independently of either ray test.
	var junction_edge_height := FALLBACK
	for face in faces:
		var b: Vector3 = face.b
		var c: Vector3 = face.c
		if (float(b.x)+float(c.x))*0.5 == -120.0 and (float(b.z)+float(c.z))*0.5 == -280.0:
			junction_edge_height=maxf(junction_edge_height,(float(b.y)+float(c.y))*0.5)
	check(junction_edge_height>8.09,"junction fixture contains the observed upper ribbon edge")
	near(world.road_surface_height(-120,-280,FALLBACK),junction_edge_height,"junction selects exact upper edge midpoint height instead of lower overlapping road",0.000001)
	finished.append("edges")

func _test_highest_surface() -> void:
	var layered = World.new()
	root.add_child(layered)
	layered._make_roads()
	var material := StandardMaterial3D.new()
	layered._ribbon([Vector3(-8,0,-20),Vector3(8,0,-20)],6.6,0.06,material,0.0)
	layered._ribbon([Vector3(0,0,-28),Vector3(0,0,-12)],6.6,0.70,material,0.0)
	layered._ribbon([Vector3(-8,0,-40),Vector3(8,0,-40)],6.6,-2.0,material,0.0)
	var layered_meshes: Array[MeshInstance3D] = []
	for child in layered.get_children():
		if child is MeshInstance3D:layered_meshes.append(child)
	var layered_faces := extract_faces(layered_meshes)
	for p in [Vector2(0,-20),Vector2(2,-22),Vector2(6,-20),Vector2(0,-40)]:
		near(layered.road_surface_height(p.x,p.y,999),brute_height(p.x,p.y,layered_faces,999),"overlapping/negative road plane matches independent highest mesh hit")
	near(layered.road_surface_height(0,-20,999),0.70,"intersection selects highest ribbon rather than first ribbon or fallback")
	near(layered.road_surface_height(6,-20,999),0.06,"outside upper ribbon retains lower ribbon")
	near(layered.road_surface_height(0,-40,999),-2.0,"negative road height is a valid hit independent of fallback")
	layered.queue_free()
	finished.append("highest")

func _test_readonly_queries() -> void:
	var index_before := var_to_bytes([world._road_surface_cells,world._road_surface_triangles])
	var mesh_before: Array[PackedByteArray] = []
	for node in meshes:
		mesh_before.append(var_to_bytes(node.mesh.surface_get_arrays(0)))
	for invalid in [NAN,INF,-INF]:
		near(world.road_surface_height(invalid,0,77),77,"invalid x leaves caller fallback unchanged")
		near(world.road_surface_height(0,invalid,77),77,"invalid z leaves caller fallback unchanged")
	var rng := RandomNumberGenerator.new()
	rng.seed = 184003
	for i in range(5000):
		world.road_surface_height(rng.randf_range(-1200,1200),rng.randf_range(-2100,300),FALLBACK)
	check(var_to_bytes([world._road_surface_cells,world._road_surface_triangles])==index_before,"five thousand mixed hit/miss queries never grow or mutate the index")
	for i in range(meshes.size()):
		check(var_to_bytes(meshes[i].mesh.surface_get_arrays(0))==mesh_before[i],"height queries never mutate visible mesh geometry/UV/normals")
	world.build_world()
	check(var_to_bytes([world._road_surface_cells,world._road_surface_triangles])==index_before,"idempotent world initialization never duplicates road triangles")
	finished.append("readonly")
