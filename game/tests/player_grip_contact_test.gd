extends SceneTree
## Independent geometry test. Does not use debug hand anchors as contact evidence.
const Actor = preload("res://scripts/player_visual.gd")
const CENTER := Vector3(-0.43,1.64,-1.41)
const NORMAL := Vector3(0.0,sin(0.5),cos(0.5))
const RADIUS := 0.17
const TUBE := 0.018
var output_path := "res://../evidence/player-grip-v0122.json"
var checks := 0
var failures: Array[String] = []
var observations: Array = []
var actor: Node3D
var skeleton: Skeleton3D
var vertices: Array[Dictionary] = []

func _initialize()->void: run.call_deferred()
func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr(label)

func run()->void:
	if DisplayServer.get_name()!="headless":quit(2);return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="):output_path=arg.trim_prefix("--output=")
	var source_hash:=FileAccess.get_sha256("res://scripts/player_visual.gd")
	var save_hash:=FileAccess.get_sha256("res://../saves/slot1.json")
	var generator:=FileAccess.get_file_as_string("res://../tools/generate_vehicle.py")
	check(generator.contains("major_radius=.17,minor_radius=.018,major_segments=24,minor_segments=8") and generator.contains("rotation=(math.pi/2-.5,0,0)"),"wheel analytic surface derives from actual generator dimensions")
	check_wheel_asset()
	actor=Actor.new();root.add_child(actor);actor.setup()
	check(bool(actor.debug_snapshot().loaded),"production authored skin loaded")
	skeleton=actor.find_children("*","Skeleton3D",true,false)[0]
	cache_glove_geometry()
	for steer in [0.0,-1.0,1.0,-0.5,0.5]:
		for tick in 12:actor.update_actor(1.0/60.0,Transform3D.IDENTITY,Transform3D.IDENTITY,true,Vector3.ZERO,float(steer),true,true)
		measure(float(steer))
	check(FileAccess.get_sha256("res://scripts/player_visual.gd")==source_hash,"runtime unchanged during measurement")
	check(FileAccess.get_sha256("res://../saves/slot1.json")==save_hash,"formal save untouched")
	var report:={"completed":true,"checks":checks,"passed":checks-failures.size(),"failures":failures,"observations":observations,
		"runtime_sha256":source_hash,"player_asset_sha256":FileAccess.get_sha256("res://assets/player/survivor.glb"),"vehicle_asset_sha256":FileAccess.get_sha256("res://assets/vehicle/expedition_truck.glb"),
		"wheel":{"center":[CENTER.x,CENTER.y,CENTER.z],"normal":[NORMAL.x,NORMAL.y,NORMAL.z],"major_radius_m":RADIUS,"tube_radius_m":TUBE,"minor_segments":8,"polygon_radial_error_max_m":TUBE*(1.0-cos(PI/8.0))},
		"scope":"Headless production skin geometry against authored steering-wheel torus. Gloves-only weights classify palm/four fingers/distal tips; no debug palm-position pass. Analytic torus is up to 1.37mm outside the eight-sided tube; no native appearance or human-input claim."}
	var file:=FileAccess.open(output_path,FileAccess.WRITE)
	if not file:quit(3);return
	file.store_string(JSON.stringify(report,"\t"));file.close()
	actor.free()
	print("PLAYER_GRIP_RESULT ",JSON.stringify({"completed":true,"checks":checks,"failed":failures.size(),"output":output_path}))
	quit(0 if failures.is_empty() else 1)

func wheel_coordinates(point:Vector3)->Vector3:
	var offset:=point-CENTER
	var axial:=offset.dot(NORMAL)
	var radial:=(offset-NORMAL*axial).length()-RADIUS
	return Vector3(radial,axial,sqrt(radial*radial+axial*axial)-TUBE)

func check_wheel_asset()->void:
	var vehicle:Node3D=load("res://assets/vehicle/expedition_truck.glb").instantiate();root.add_child(vehicle)
	var torus_points:=0
	var maximum_residual:=0.0
	for mesh:MeshInstance3D in vehicle.find_children("*","MeshInstance3D",true,false):
		for surface in mesh.mesh.get_surface_count():
			var arrays:=mesh.mesh.surface_get_arrays(surface)
			for point:Vector3 in arrays[Mesh.ARRAY_VERTEX]:
				var world:=mesh.to_global(point)
				if world.distance_to(CENTER)>0.195:continue
				var local:=wheel_coordinates(world)
				if absf(local.z)>0.0002:continue
				torus_points+=1;maximum_residual=maxf(maximum_residual,absf(local.z))
	check(torus_points>=150,"real vehicle GLB contains authored steering torus surface samples")
	observations.append({"kind":"wheel_asset","surface_samples":torus_points,"max_analytic_residual_m":maximum_residual})
	vehicle.free()

func cache_glove_geometry()->void:
	var profile:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://assets/player/manifest.json"))
	for mesh:MeshInstance3D in actor.find_children("*","MeshInstance3D",true,false):
		if str(profile.rig.mesh_roles.get(str(mesh.name),""))!="gloves":continue
		for surface in mesh.mesh.get_surface_count():
			var arrays:=mesh.mesh.surface_get_arrays(surface)
			var points:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
			var bones:PackedInt32Array=arrays[Mesh.ARRAY_BONES]
			var weights:PackedFloat32Array=arrays[Mesh.ARRAY_WEIGHTS]
			var slots:=weights.size()/points.size()
			for index in points.size():
				var bindings:Array=[]
				var influence:Dictionary={}
				for slot in slots:
					var weight:=weights[index*slots+slot]
					if weight<=0.0:continue
					var bind:=bones[index*slots+slot]
					var name:=str(mesh.skin.get_bind_name(bind))
					var id:=skeleton.find_bone(name) if not name.is_empty() else mesh.skin.get_bind_bone(bind)
					name=skeleton.get_bone_name(id)
					influence[name]=float(influence.get(name,0.0))+weight
					bindings.append({"bone":id,"weight":weight,"bind_pose":mesh.skin.get_bind_pose(bind)})
				vertices.append({"position":points[index],"bindings":bindings,"influence":influence})
	check(vertices.size()>100,"actual Gloves mesh weighted surface vertices cached without sleeve substitution")

func posed(vertex:Dictionary)->Vector3:
	var result:=Vector3.ZERO
	for binding:Dictionary in vertex.bindings:
		result+=float(binding.weight)*(skeleton.global_transform*skeleton.get_bone_global_pose(int(binding.bone))*(binding.bind_pose as Transform3D)*(vertex.position as Vector3))
	return result

func summarize(points:Array[Vector3],tips:Array[Vector3])->Dictionary:
	var min_abs:=INF
	var min_sdf:=INF
	var deep:=0
	var axial_min:=INF
	var axial_max:=-INF
	var angles:Array[float]=[]
	for point in points:
		var local:=wheel_coordinates(point)
		min_abs=minf(min_abs,absf(local.z));min_sdf=minf(min_sdf,local.z)
		if local.z < -0.006:deep+=1
		if absf(local.z)<=0.008:
			angles.append(fposmod(atan2(local.y,local.x),TAU))
			axial_min=minf(axial_min,local.y);axial_max=maxf(axial_max,local.y)
	angles.sort()
	var largest_gap:=TAU
	if angles.size()>1:
		largest_gap=TAU-angles[-1]+angles[0]
		for i in range(1,angles.size()):largest_gap=maxf(largest_gap,angles[i]-angles[i-1])
	var tip_gap:=INF
	for point in tips:tip_gap=minf(tip_gap,absf(wheel_coordinates(point).z))
	return {"vertices":points.size(),"nearest_surface_gap_m":min_abs,"minimum_signed_surface_distance_m":min_sdf,"deep_inside_vertices":deep,"near_surface_vertices":angles.size(),"contact_wrap_radians":TAU-largest_gap,"contact_axial_min_m":axial_min,"contact_axial_max_m":axial_max,"distal_tip_vertices":tips.size(),"distal_tip_nearest_gap_m":tip_gap}

func measure(steer:float)->void:
	var groups:Dictionary={}
	var tips:Dictionary={}
	for side in ["L","R"]:
		for finger in ["Palm","Thumb","Index","Middle","Ring","Little"]:groups[side+finger]=[];tips[side+finger]=[]
	for vertex in vertices:
		var point:=posed(vertex)
		for side in ["L","R"]:
			if float(vertex.influence.get("Hand_"+side,0))>0.65:groups[side+"Palm"].append(point)
			for finger in ["Thumb","Index","Middle","Ring","Little"]:
				var influence:=0.0
				for part in [1,2,3]:influence+=float(vertex.influence.get(finger+str(part)+"_"+side,0))
				if influence>0.35:groups[side+finger].append(point)
				if float(vertex.influence.get(finger+"3_"+side,0))>0.4:tips[side+finger].append(point)
	var sample:={"kind":"steering_grip","steer":steer,"hands":{}}
	for side in ["L","R"]:
		var hand:Dictionary={}
		for finger in ["Palm","Thumb","Index","Middle","Ring","Little"]:
			var points:Array[Vector3]=[];points.assign(groups[side+finger])
			var distal:Array[Vector3]=[];distal.assign(tips[side+finger])
			var metrics:=summarize(points,distal)
			hand[finger]=metrics
			var label:="steer %.1f %s %s "%[steer,side,finger]
			check(points.size()>5,label+"has independent weighted skin samples")
			check(int(metrics.deep_inside_vertices)<=maxi(1,int(points.size()*0.01)),label+"does not penetrate tube more than 6mm")
			if finger=="Palm":check(float(metrics.nearest_surface_gap_m)<0.008,label+"palm skin contacts tube exterior")
			elif finger!="Thumb":
				check(int(metrics.near_surface_vertices)>=5 and float(metrics.contact_wrap_radians)>1.2,label+"finger skin wraps at least 69deg around tube surface")
				check(float(metrics.distal_tip_nearest_gap_m)<0.012,label+"distal finger surface approaches tube within 12mm")
			sample.hands[side]=hand
	observations.append(sample)
