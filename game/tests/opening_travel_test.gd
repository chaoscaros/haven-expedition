extends SceneTree
## Continuous CharacterBody travel from the real new-game spawn. No teleport,
## OS key injection, resource grant, save write or renderer timing claim.
## Reuses the steering/look-ahead method of driving_route_test at fixed 60 Hz.
const DT := 1.0/60.0
const MAX_FRAMES := 18000
var game
var checks := 0
var failures: Array[String] = []
var frames := 0
var walked_m := 0.0
var driven_m := 0.0
var max_step_m := 0.0
var min_ground_clearance := 1000.0
var contacts: Array = []
var legs: Array = []
var trace: Array = []
var formal_hash := ""
var fuel_at_start := 0.0

func _initialize() -> void:
	_run.call_deferred()

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)
		printerr("OPENING_TRAVEL_FAIL: ",message)

func _run() -> void:
	if DisplayServer.get_name()!="headless" or not OS.get_cmdline_user_args().has("--remote-preview"):
		printerr("OPENING_TRAVEL_TEST requires --headless --fixed-fps 60 and --remote-preview.")
		quit(2)
		return
	formal_hash=_formal_hash()
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline: int=Time.get_ticks_msec()+30000
	while not game.ready_world and Time.get_ticks_msec()<deadline: await process_frame
	check(game.ready_world,"production scene becomes ready")
	if not game.ready_world:
		_finish()
		return
	game.set_process(false)
	game.set_physics_process(false)
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.save_path=""
	game.verification=true
	game._new_game()
	game.window_focused=true
	Engine.max_fps=0
	check(not game.sim.vehicle_owned() and game.sim.state.fuel==0,"real opening starts without owned car or free fuel")
	check(game.sim.state.caravan.cars.is_empty(),"real opening has no starter carriage")
	var truck_origin: Vector3=game.truck.position
	# Waypoints stay on the actual surveyed road; each short spur reaches the
	# real table frontage. They do not cut straight through the forest.
	var route := [
		{"name":"home_to_north_road","point":Vector3(0,0,-35)},
		{"name":"north_road","point":Vector3(0,0,-70)},
		{"name":"supply_road","point":Vector3(-36.7,0,-125)},
		{"name":"supply","site":"supply"},
		{"name":"supply_return_road","point":Vector3(-36.7,0,-125)},
		{"name":"tools_road","point":Vector3(-58,0,-157)},
		{"name":"tools","site":"tools"},
		{"name":"tools_return_road","point":Vector3(-58,0,-157)},
		{"name":"fuel_line_road","point":Vector3(-74,0,-181)},
		{"name":"fuel_line","site":"fuel_line"},
		{"name":"fuel_line_return_road","point":Vector3(-74,0,-181)},
		{"name":"power_road","point":Vector3(-88,0,-209)},
		{"name":"power","site":"power"},
		{"name":"power_return_road","point":Vector3(-88,0,-209)},
		{"name":"bulk_road","point":Vector3(-103,0,-241)},
		{"name":"bulk","site":"bulk"},
		{"name":"bulk_return_road","point":Vector3(-103,0,-241)},
		{"name":"starter_road","point":Vector3(-110,0,-257)},
		{"name":"starter","site":"starter"},
		{"name":"starter_return_road","point":Vector3(-110,0,-257)},
		{"name":"road_junction","point":Vector3(-120,0,-280)},
		{"name":"worksite_road","point":Vector3(-144,0,-304)},
		{"name":"truck","site":"truck"}
	]
	for leg: Dictionary in route:
		var site: String=str(leg.get("site",""))
		var point: Vector3=game.opening_sites.points[site].position if not site.is_empty() else leg.point
		if not await _walk_to(str(leg.name),point):
			_finish()
			return
		if site.is_empty(): continue
		game._update_interaction()
		check(game.nearest=="opening:"+site,"continuous walking reaches the actual E prompt at "+site)
		check(game.opening_flow.near(site),site+" production distance gate accepts the reached point")
		if site=="bulk":
			var result: Dictionary=game.sim.opening_action("bulk")
			check(not result.ok and not game.sim.state.progression.bulk_collected,"visible bulk remains for a later vehicle trip")
		elif site!="truck":
			var result: Dictionary=game.sim.opening_action(site)
			check(result.ok,"legally collects "+site+" after walking there: "+str(result.message))
			game._sync_opening()
		if not failures.is_empty():
			_finish()
			return
	check(game.truck.position.is_equal_approx(truck_origin),"unowned truck stays at its worksite throughout foot travel")
	check(game.sim.backpack_weight()<=20.0,"supply, tools and all repair items fit the actual walking pack")
	check(float(game.sim.state.stats.health)>0 and float(game.sim.state.stats.warmth)>0,"fixed-time foot route does not enter a forced death chain")
	check(game.sim.opening_action("diagnose").ok,"diagnose disabled truck at reached service point")
	for part in ["power","fuel_line","starter"]:
		check(game.sim.opening_action("install",{"part":part}).ok,"install carried "+part+" through production transaction")
	check(game.sim.opening_action("start").ok,"first ignition requires the three installed items")
	game._sync_opening()
	fuel_at_start=float(game.sim.state.fuel)
	check(fuel_at_start>0 and fuel_at_start<60,"ignition grants only configured starter fuel")
	game._update_interaction()
	check(game.nearest=="vehicle","repaired actor offers driving at the actual reached point")
	game._interact()
	check(game.driving and game.player.collision_mask==0,"production interaction enters the repaired vehicle")
	if not game.driving or not failures.is_empty():
		_finish()
		return
	# Merge gently from the road-facing worksite, then reverse road 0 to home.
	var drive_points: Array[Vector3]=[Vector3(-137,0,-297),Vector3(-120,0,-280),Vector3(-80,0,-190),Vector3(0,0,-70),Vector3(0,0,-25)]
	if await _drive_home(drive_points):
		game.fallback_keys={KEY_SPACE:true}
		for i in range(90): await _step(true)
		game.fallback_keys.clear()
		check(absf(game.speed)<0.15,"vehicle can stop in the home apron")
		check(game._at_base(),"first drive reaches the permanent safe base")
		check(float(game.sim.state.fuel)>0,"first return needs no extra fuel or rescue")
		check(float(game.sim.state.vehicle.mobility)>=95.0,"return route causes no serious collision damage")
		# Let the real main-loop milestone callback observe the reached home once.
		game._physics_process(DT)
		check(game.sim.state.progression.homecoming,"real homecoming callback unlocks transport after the actual drive")
		game._update_interaction()
		game._interact()
		check(not game.driving and game.player.collision_mask==1,"driver can exit after first return")
	check(max_step_m<0.8,"all measured travel uses continuous motion, without relocation")
	check(min_ground_clearance> -1.0,"actors never fall through terrain by one metre")
	_finish()

func _walk_to(label: String,target: Vector3) -> bool:
	var start: Vector3=game.player.position
	var start_frame: int=frames
	var progress: Vector3=start
	var progress_frame: int=frames
	var reached := false
	for local_frame in range(3600):
		var delta: Vector3=target-game.player.position
		delta.y=0
		if delta.length()<0.45:
			reached=true
			break
		game.yaw=atan2(-delta.x,-delta.z)
		game.fallback_keys={KEY_W:true}
		if not await _step(false): break
		if frames-progress_frame>=300:
			if _flat(game.player.position,progress)<1.0:
				check(false,"foot travel stalled for 5 seconds at %s near %s" % [label,game.player.position])
				break
			progress=game.player.position
			progress_frame=frames
	game.fallback_keys.clear()
	# Finish acceleration response before sampling the interaction at this stop.
	for i in range(16):
		if not await _step(false): break
	check(reached,"walk leg reached: "+label)
	legs.append({"kind":"walk","name":label,"complete":reached,"frames":frames-start_frame,"from":str(start),"to":str(game.player.position)})
	return reached and failures.is_empty()

func _dense_path(points: Array[Vector3]) -> Array[Vector3]:
	var route: Array[Vector3]=[game.truck.position]
	for target: Vector3 in points:
		var start: Vector3=route[-1]
		var count: int=maxi(1,ceili(_flat(start,target)/4.0))
		for i in range(1,count+1): route.append(start.lerp(target,float(i)/count))
	return route

func _drive_home(points: Array[Vector3]) -> bool:
	var route := _dense_path(points)
	var index := 1
	var start_frame: int=frames
	var progress: Vector3=game.truck.position
	var progress_frame: int=frames
	var reached := false
	for local_frame in range(7200):
		var p: Vector3=game.truck.position
		while index<route.size()-1 and _flat(p,route[index])<7.5: index+=1
		if index==route.size()-1 and _flat(p,route[-1])<4.3:
			reached=true
			break
		var target: Vector3=route[index]
		var heading := atan2(-(target.x-p.x),-(target.z-p.z))
		var error := wrapf(heading-float(game.truck.rotation.y),-PI,PI)
		var predicted := error-float(game.steer)*0.13
		var target_speed := 10.0
		if absf(error)>0.14: target_speed=7.0
		if absf(error)>0.4: target_speed=4.2
		if absf(error)>0.9: target_speed=3.2
		game.fallback_keys={KEY_A:predicted>0.025,KEY_D:predicted< -0.025,KEY_W:game.speed<target_speed,KEY_SPACE:game.speed>target_speed+0.5}
		if not await _step(true): break
		if frames-progress_frame>=300:
			if _flat(game.truck.position,progress)<1.5:
				check(false,"first drive stalled for 5 seconds near %s toward %s" % [game.truck.position,target])
				break
			progress=game.truck.position
			progress_frame=frames
		if float(game.sim.state.fuel)<=0:
			check(false,"first drive ran out of starter fuel")
			break
	game.fallback_keys.clear()
	check(reached,"repair-site-to-home drive completes through real CharacterBody motion")
	legs.append({"kind":"drive","name":"first_homecoming","complete":reached,"frames":frames-start_frame,"to":str(game.truck.position),"fuel_remaining":game.sim.state.fuel})
	return reached

func _step(driving: bool) -> bool:
	if frames>=MAX_FRAMES:
		check(false,"bounded travel exceeded maximum fixed frames")
		return false
	await physics_frame
	var actor: CharacterBody3D=game.truck if driving else game.player
	var before: Vector3=actor.position
	game.bump_cooldown=maxf(0.0,float(game.bump_cooldown)-DT)
	if driving:
		game._drive(DT)
		game._update_vehicle_grounding(DT)
	else: game._walk(DT)
	frames+=1
	var step: float=actor.position.distance_to(before)
	max_step_m=maxf(max_step_m,step)
	if driving: driven_m+=step
	else: walked_m+=step
	var ground: float=game.world.ground_height(actor.position.x,actor.position.z)
	min_ground_clearance=minf(min_ground_clearance,actor.position.y-ground)
	var weather: Dictionary=game._weather_conditions()
	game.sim.tick(DT,{"at_base":game._at_base(),"driving":driving and absf(game.speed)>0.15,"speed_ratio":clampf(absf(game.speed)/14.0,0.0,1.0),"heated":game._vehicle_heating(),"cold_rate":weather.cold_rate,"shelter_factor":0.65 if game._sheltered_at(actor.position+Vector3.UP*1.2) else 0.0})
	if frames%60==0: trace.append({"frame":frames,"driving":driving,"position":str(actor.position),"fuel":game.sim.state.fuel,"warmth":game.sim.state.stats.warmth})
	for i in range(actor.get_slide_collision_count()):
		var collision: KinematicCollision3D=actor.get_slide_collision(i)
		if absf(collision.get_normal().y)<0.5 and contacts.size()<32:
			var body: Node=collision.get_collider() as Node
			contacts.append({"frame":frames,"driving":driving,"collider":str(body.get_path()) if body else "unknown","position":str(actor.position)})
	if step>=0.8 or not actor.position.is_finite() or float(game.sim.state.stats.health)<=0:
		check(false,"travel interrupted: displacement %.3f or invalid position/health at frame %d" % [step,frames])
		return false
	return true

func _flat(a: Vector3,b: Vector3) -> float:
	return Vector2(a.x-b.x,a.z-b.z).length()

func _formal_hash() -> String:
	var path := "res://../saves/slot1.json"
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func _finish() -> void:
	if is_instance_valid(game): game.fallback_keys.clear()
	check(_formal_hash()==formal_hash,"formal save remains untouched")
	var report := {"checks":checks,"failures":failures,"frames":frames,"simulated_travel_seconds":frames*DT,"walked_m":walked_m,"driven_m":driven_m,"starter_fuel":fuel_at_start,"remaining_fuel":float(game.sim.state.fuel) if is_instance_valid(game) else 0.0,"max_step_m":max_step_m,"min_ground_clearance":min_ground_clearance,"legs":legs,"contacts":contacts,"trace":trace,"scope":"fixed-step physical travel; collection/repair use legal model transactions at reached points; no human pacing, full UI-input, graphics or FPS acceptance"}
	var path := "res://../evidence/g28-opening-travel.json"
	var file := FileAccess.open(path,FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report,"\t"))
		file.close()
	print("OPENING_TRAVEL_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"frames":frames,"walked_m":walked_m,"driven_m":driven_m,"starter_fuel":fuel_at_start,"remaining_fuel":report.remaining_fuel,"evidence":path}))
	if is_instance_valid(game): game.queue_free()
	quit(0 if failures.is_empty() else 1)
