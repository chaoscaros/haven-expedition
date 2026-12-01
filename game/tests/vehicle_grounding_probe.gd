extends SceneTree
## Read-only model/actual-main diagnostic. Road start positions are posed fixtures;
## short runs after positioning use real W input and CharacterBody physics.
var game
var visual
var wheels: Array = []
var road_triangles: Array = []
var report := {}
var formal_path := ""
var formal_hash := ""

func _initialize() -> void:
	_run.call_deferred()

func _hash(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func _run() -> void:
	formal_path=ProjectSettings.globalize_path("res://../saves/slot1.json")
	formal_hash=_hash(formal_path)
	report={"method":"Headless actual vertex geometry and positioned road fixtures; fixed 60 Hz, no performance claim", "source_main_sha256":_hash("res://scripts/main.gd"), "source_visual_sha256":_hash("res://scripts/vehicle_visual.gd"), "source_glb_sha256":_hash("res://assets/vehicle/expedition_truck.glb")}
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	game.save_path=""
	while not game.ready_world:await process_frame
	game.set_process(false)
	game.set_physics_process(false)
	game.verification=true
	game.save_path=""
	game._new_game()
	Engine.max_fps=0
	visual=game.car_visual
	for child in game.world.get_children():
		if child is MeshInstance3D and child.material_override==game.world._m["road_soft"]:
			var faces:PackedVector3Array=child.mesh.get_faces()
			for i in range(0,faces.size(),3):
				road_triangles.append([child.global_transform*faces[i],child.global_transform*faces[i+1],child.global_transform*faces[i+2]])
	for wheel:Node3D in visual._wheels:
		var points:Dictionary={}
		_collect(wheel,wheel.global_transform.affine_inverse(),points)
		var packed:=PackedVector3Array()
		for point:Vector3 in points:packed.append(point)
		wheels.append({"name":str(wheel.name),"node":wheel,"points":packed})
	report["geometry"]=_geometry()
	report["frozen_new_game"]=_snapshot()
	var cases:Array=[
		{"name":"base_flat","position":Vector3(5,0,7),"direction":Vector3(0,0,-1)},
		{"name":"road0_base_rise","position":Vector3(-25,0,-108),"direction":Vector3(-80,0,-120)},
		{"name":"road0_A_slope","position":Vector3(-350,0,-479),"direction":Vector3(-190,0,-125)},
		{"name":"road1_B_slope","position":Vector3(560,0,-690),"direction":Vector3(170,0,-150)},
		{"name":"road2_C_slope","position":Vector3(105,0,-1478),"direction":Vector3(70,0,-190)}]
	var snapshots:Array=[]
	for item:Dictionary in cases:
		game.set_physics_process(false)
		game.truck.position=item.position+Vector3.UP*(game.world.ground_height(item.position.x,item.position.z)+0.8)
		game.truck.rotation=Vector3(0,atan2(-item.direction.x,-item.direction.z),0)
		game.truck.velocity=Vector3.ZERO
		game.truck.reset_physics_interpolation()
		visual.rotation=Vector3.ZERO
		visual.position=Vector3.ZERO
		game.driving=true
		game.player.collision_layer=0
		game.player.collision_mask=0
		game.speed=0
		game.steer=0
		game.deployed=false
		game.window_focused=true
		game._close_panel()
		game.set_physics_process(true)
		for i in range(120):await physics_frame
		var settled:=_snapshot()
		settled["fixture"]=item.name
		settled["mode"]="driving_idle_settle_120_ticks"
		snapshots.append(settled)
		if item.name=="road1_B_slope":
			visual.update_visual(0.0,0.0,1.0,0.0,game.sim.state.upgrades)
			var steered:=_snapshot()
			steered["fixture"]=item.name
			steered["mode"]="posed_visual_full_steer_with_actual_rolled_tires"
			snapshots.append(steered)
			visual.update_visual(0.0,0.0,0.0,0.0,game.sim.state.upgrades)
		_key(KEY_W,true)
		for i in range(120):await physics_frame
		_key(KEY_W,false)
		var moved:=_snapshot()
		moved["fixture"]=item.name
		moved["mode"]="actual_W_120_ticks"
		moved["distance_from_settled_m"]=game.truck.position.distance_to(Vector3(settled.truck[0],settled.truck[1],settled.truck[2]))
		snapshots.append(moved)
		_key(KEY_E,true)
		_key(KEY_E,false)
		for i in range(120):await physics_frame
		var parked:=_snapshot()
		parked["fixture"]=item.name
		parked["mode"]="actual_E_exit_parked_120_ticks"
		parked["driving_after_E"]=game.driving
		snapshots.append(parked)
		game.set_physics_process(false)
	report["road_samples"]=snapshots
	report["formal_save_unchanged"]=_hash(formal_path)==formal_hash
	report["formal_save_sha256"]=formal_hash
	report["production_main_unchanged_during_probe"]=_hash("res://scripts/main.gd")==report.source_main_sha256
	var suffix:="after" if OS.get_cmdline_user_args().has("--after") else "baseline"
	var file:=FileAccess.open("res://../evidence/vehicle-grounding-probe-"+suffix+".json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"));file.close()
	print("VEHICLE_GROUNDING_PROBE ",JSON.stringify({"geometry":report.geometry,"formal_save_unchanged":report.formal_save_unchanged,"road_samples":snapshots}))
	game.started=false
	game.queue_free()
	quit(0)

func _key(code:int,pressed:bool)->void:
	var event:=InputEventKey.new()
	event.keycode=code;event.physical_keycode=code;event.pressed=pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _collect(node:Node3D,inverse:Transform3D,points:Dictionary)->void:
	if node is MeshInstance3D and node.mesh:
		var transform:=inverse*node.global_transform
		for surface in range(node.mesh.get_surface_count()):
			var arrays:Array=node.mesh.surface_get_arrays(surface)
			for point:Vector3 in arrays[Mesh.ARRAY_VERTEX]:points[transform*point]=true
	for child in node.get_children():
		if child is Node3D:_collect(child,inverse,points)

func _geometry()->Array:
	var result:Array=[]
	for wheel:Dictionary in wheels:
		var pivot:Vector3=visual.to_local(wheel.node.global_position)
		var bottom:=INF
		var radius:=0.0
		for point:Vector3 in wheel.points:
			bottom=minf(bottom,pivot.y+point.y)
			radius=maxf(radius,Vector2(point.y,point.z).length())
		var lowest:=INF
		var highest:=-INF
		var low_angle:=0
		var high_angle:=0
		for angle in range(360):
			var current:=INF
			var radians:=deg_to_rad(float(angle))
			for point:Vector3 in wheel.points:current=minf(current,pivot.y+point.y*cos(radians)-point.z*sin(radians))
			if current<lowest:lowest=current;low_angle=angle
			if current>highest:highest=current;high_angle=angle
		result.append({"wheel":wheel.name,"unique_vertices":wheel.points.size(),"pivot":[pivot.x,pivot.y,pivot.z],"rest_min_y":bottom,"max_actual_radial_extent":radius,"one_degree_roll_scan_min_y":lowest,"one_degree_roll_scan_max_min_y":highest,"min_angle_deg":low_angle,"max_angle_deg":high_angle,"flat_steering_note":"Rotation about vertical Y cannot change vertex Y; front steer -0.46..0.46 leaves these flat-ground bounds unchanged."})
	return result

func _snapshot()->Dictionary:
	var output:Array=[]
	var global_min:=INF
	var global_max:=-INF
	var visible_min:=INF
	var visible_max:=-INF
	for wheel:Dictionary in wheels:
		var min_gap:=INF
		var min_y:=INF
		var low_point:=Vector3.ZERO
		var closest:=Vector3.ZERO
		var spin:Node3D=wheel.node.get_child(0)
		# points were cached in wheel space with spin=0. Apply actual roll and steering.
		var matrix:Transform3D=wheel.node.global_transform*spin.transform
		for point:Vector3 in wheel.points:
			var world_point:=matrix*point
			var gap:float=world_point.y-game.world.ground_height(world_point.x,world_point.z)
			if gap<min_gap:min_gap=gap;closest=world_point
			if world_point.y<min_y:min_y=world_point.y;low_point=world_point
		var ray:=PhysicsRayQueryParameters3D.create(closest+Vector3.UP*2.0,closest-Vector3.UP*3.0)
		ray.exclude=[game.truck.get_rid(),game.player.get_rid()]
		var hit:Dictionary=game.get_world_3d().direct_space_state.intersect_ray(ray)
		var ray_gap:Variant=null
		if not hit.is_empty():ray_gap=closest.y-float(hit.position.y)
		var road_height:Variant=_road_height(closest)
		var visible_height:float=hit.position.y if not hit.is_empty() else game.world.ground_height(closest.x,closest.z)
		if road_height!=null:visible_height=maxf(visible_height,float(road_height))
		var visible_gap:=closest.y-visible_height
		visible_min=minf(visible_min,visible_gap);visible_max=maxf(visible_max,visible_gap)
		output.append({"wheel":wheel.name,"min_vertex_terrain_gap_m":min_gap,"lowest_world_y":min_y,"closest_point":[closest.x,closest.y,closest.z],"collision_ray_gap_m":ray_gap,"road_mesh_height_at_closest_vertex":road_height,"visible_gap_at_closest_vertex_m":visible_gap,"roll":spin.rotation.x,"steer":wheel.node.rotation.y})
		global_min=minf(global_min,min_gap);global_max=maxf(global_max,min_gap)
	var pos:Vector3=game.truck.position
	return {"truck":[pos.x,pos.y,pos.z],"origin_ground_gap_m":pos.y-game.world.ground_height(pos.x,pos.z),"is_on_floor":game.truck.is_on_floor(),"visual_position":[visual.position.x,visual.position.y,visual.position.z],"visual_rotation_deg":[rad_to_deg(visual.rotation.x),rad_to_deg(visual.rotation.y),rad_to_deg(visual.rotation.z)],"speed":game.speed,"min_wheel_gap_m":global_min,"max_wheel_gap_m":global_max,"min_visible_gap_at_closest_vertices_m":visible_min,"max_visible_gap_at_closest_vertices_m":visible_max,"wheels":output}

func _road_height(point:Vector3)->Variant:
	var highest:Variant=null
	for triangle:Array in road_triangles:
		var a:Vector3=triangle[0];var b:Vector3=triangle[1];var c:Vector3=triangle[2]
		if point.x<minf(a.x,minf(b.x,c.x)) or point.x>maxf(a.x,maxf(b.x,c.x)) or point.z<minf(a.z,minf(b.z,c.z)) or point.z>maxf(a.z,maxf(b.z,c.z)):continue
		var denominator:float=(b.z-c.z)*(a.x-c.x)+(c.x-b.x)*(a.z-c.z)
		if absf(denominator)<0.000001:continue
		var u:float=((b.z-c.z)*(point.x-c.x)+(c.x-b.x)*(point.z-c.z))/denominator
		var v:float=((c.z-a.z)*(point.x-c.x)+(a.x-c.x)*(point.z-c.z))/denominator
		if u>=-0.00001 and v>=-0.00001 and u+v<=1.00001:
			var height:float=u*a.y+v*b.y+(1.0-u-v)*c.y
			if highest==null or height>float(highest):highest=height
	return highest
