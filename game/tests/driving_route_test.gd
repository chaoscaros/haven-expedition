extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Real CharacterBody movement through physical keyboard input. No actor teleports.
## Run headless with --fixed-fps 60. Accelerated simulation is not a FPS benchmark.

var game
var checks := 0
var failures: Array[String] = []
var held: Dictionary = {}
var trace: Array = []
var legs: Array = []
var driven_m := 0.0
var max_off_road_m := 0.0
var min_ground_clearance_m := 1000.0
var max_ground_clearance_m := -1000.0
var max_step_m := 0.0
var wall_contacts := 0
var contact_events: Array = []
var physics_frames := 0
var initial_fuel := 0.0
var previous_pos := Vector3.ZERO
var full_route := false
var moving_deploy_checked := false
var report_path := "res://../evidence/driving-route.json"

func _initialize() -> void:
	_run.call_deferred()

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures.append(description)
		printerr("DRIVING_FAIL: ", description)

func key(code: int, pressed: bool) -> void:
	if held.get(code, false) == pressed:
		return
	held[code] = pressed
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func release_controls() -> void:
	for code in [KEY_W, KEY_S, KEY_A, KEY_D, KEY_SPACE, KEY_E, KEY_X]:
		key(code, false)

func tap(code: int) -> void:
	key(code, true)
	key(code, false)

func _run() -> void:
	full_route = OS.get_cmdline_user_args().has("--full-route")
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 20000
	while not game.ready_world and Time.get_ticks_msec() < deadline:
		await process_frame
	check(game.ready_world,"main scene reaches ready_world")
	if not game.ready_world:
		finish()
		return
	if not OS.get_cmdline_user_args().has("--native-short"):
		Engine.max_fps = 0 # Headless fixed-step acceptance only; native mode keeps production cap.
	# Disable saves only; movement and survival continue through the real game loop.
	game.verification = true
	game.save_path = ProjectSettings.globalize_path("user://tests/driving-route-unused.json")
	LegacyFixture.start_game(game)
	await physics_frame
	for code in [KEY_W, KEY_A, KEY_D, KEY_SPACE]:
		key(code, true)
		check(Input.is_physical_key_pressed(code), "parse_input_event reaches physical key %s polling" % OS.get_keycode_string(code))
		key(code, false)
		check(not Input.is_physical_key_pressed(code), "physical key %s release is observed" % OS.get_keycode_string(code))
	if not failures.is_empty():
		finish()
		return
	# Walk from the actual new-game spawn to the truck, using yaw and W only.
	var walk_start: Vector3 = game.player.position
	for frame in range(600):
		var delta: Vector3 = game.truck.position - game.player.position
		delta.y = 0.0
		if delta.length() < 2.8:
			break
		game.yaw = atan2(-delta.x, -delta.z)
		key(KEY_W, true)
		await physics_frame
	release_controls()
	check(game.player.position.distance_to(walk_start) > 4.0, "walking continuously moves from spawn to truck")
	game._update_interaction()
	check(game.nearest == "vehicle", "walking reaches actual vehicle interaction radius")
	tap(KEY_E)
	await physics_frame
	check(game.driving, "physical E enters vehicle")
	if not game.driving:
		finish()
		return
	initial_fuel = game.sim.state.fuel
	previous_pos = game.truck.position
	if OS.get_cmdline_user_args().has("--native-short"):
		await native_short()
		return
	var road: Array = game.world._roads[0]
	var outbound: Array[Vector3] = [Vector3(0,0,-30)]
	for i in range(1, road.size() - 1):
		outbound.append(road[i])
	outbound.append(Vector3(-450,22,-578))
	var ok := await drive_leg("base_to_A_forecourt", outbound)
	if ok:
		check(game.truck.position.distance_to(game.world.locations.A) < 28.0, "A forecourt reached through road 0")
		# A finite turn in the open forecourt; the car never changes position directly.
		var back: Array[Vector3] = [Vector3(-444,22,-582),Vector3(-437,22,-575),Vector3(-440,22,-563),Vector3(-450,22,-552)]
		for i in range(road.size() - 2, 0, -1):
			back.append(road[i])
		back.append(Vector3(0,0,-20))
		ok = await drive_leg("A_forecourt_to_base", back)
	if ok:
		check(game._at_base(), "A round trip returns inside base radius")
		if full_route:
			await _extended_routes()
	# Exercise the real exit callback and subsequent sustained foot motion.
	await brake_to_stop()
	game._update_interaction()
	tap(KEY_E)
	await physics_frame
	check(not game.driving and game.player.collision_mask != 0, "physical E exits and restores foot collision")
	var exit_pos: Vector3 = game.player.position
	var saved_yaw: float = game.yaw
	game.yaw = saved_yaw - PI * 0.5
	key(KEY_W, true)
	for i in range(90):
		await physics_frame
	release_controls()
	check(game.player.position.distance_to(exit_pos) > 3.0, "walking continues for 1.5 seconds after exiting")
	# Return on foot; fuel is explicitly a zero-fuel fixture only for this final check.
	for i in range(300):
		var delta: Vector3 = game.truck.position - game.player.position
		delta.y = 0
		if delta.length() < 2.8:
			break
		game.yaw = atan2(-delta.x, -delta.z)
		key(KEY_W, true)
		await physics_frame
	release_controls()
	var inventory_before := inventory_snapshot()
	var route_fuel: float = game.sim.state.fuel
	game.sim.state.fuel = 0.0
	tap(KEY_X)
	for i in range(100):
		await physics_frame
	check(game.deployment > 0.99, "zero fuel permits full deployment")
	tap(KEY_X)
	for i in range(100):
		await physics_frame
	check(game.deployment < 0.01, "zero fuel permits full stow")
	check(inventory_snapshot() == inventory_before, "zero-fuel stow/deploy leaves all inventories and cargo capacity unchanged")
	game.sim.state.fuel = route_fuel
	check(min_ground_clearance_m > -1.0, "truck never falls below terrain by 1 metre")
	check(max_step_m < 1.0, "route contains no teleport or emergency reposition step")
	check(route_fuel > 0.0, "starting fuel supports the completed route without refuelling")
	check(float(game.sim.state.vehicle.mobility) > 99.9, "normal-road driving and forecourt turns cause no vehicle damage")
	finish()

func inventory_snapshot() -> String:
	var s: Dictionary = game.sim.state
	return JSON.stringify([s.materials,s.cargo,s.cargo_unique,s.stored_unique,s.upgrades,s.base_fuel,s.repair_kits,s.food_bundles,game.sim.cargo_capacity()])

func dense_path(points: Array[Vector3]) -> Array[Vector3]:
	var result: Array[Vector3] = [game.truck.position]
	for target in points:
		var start: Vector3 = result[-1]
		var count := maxi(1, ceili(Vector2(target.x-start.x,target.z-start.z).length()/4.0))
		for i in range(1,count+1):
			result.append(start.lerp(target,float(i)/count))
	return result

func drive_leg(label: String, points: Array[Vector3]) -> bool:
	var route := dense_path(points)
	var index := 1
	var start_fuel: float = game.sim.state.fuel
	var start_m := driven_m
	var start_time: float = game.sim.state.elapsed
	var progress_pos: Vector3 = game.truck.position
	var progress_frame := 0
	var deployment_frame := -1
	var before_inventory := inventory_snapshot()
	var local_offroad := 0.0
	var ended := false
	for frame in range(60 * 300):
		var p: Vector3 = game.truck.position
		while index < route.size() - 1 and flat_distance(p, route[index]) < 7.5:
			index += 1
		if index == route.size() - 1 and flat_distance(p, route[-1]) < 4.3:
			ended = true
			break
		var target: Vector3 = route[index]
		var heading := atan2(-(target.x-p.x), -(target.z-p.z))
		var error := wrapf(heading - game.truck.rotation.y, -PI, PI)
		var predicted_error := error - float(game.steer) * 0.13
		key(KEY_A, predicted_error > 0.025)
		key(KEY_D, predicted_error < -0.025)
		var target_speed := 11.5
		if absf(error) > 0.14: target_speed = 7.0
		if absf(error) > 0.40: target_speed = 4.2
		if absf(error) > 0.90: target_speed = 3.2
		key(KEY_W, game.speed < target_speed)
		key(KEY_SPACE, game.speed > target_speed + 0.5)
		if label == "base_to_A_forecourt" and not moving_deploy_checked and driven_m > 55.0 and game.speed > 4.0:
			moving_deploy_checked = true
			deployment_frame = frame
			tap(KEY_X)
		if deployment_frame >= 0 and frame == deployment_frame + 100:
			check(game.deployment > 0.99 and game.speed > 1.0, "full deployment finishes while vehicle continues moving")
			check(inventory_snapshot() == before_inventory, "moving deployment leaves inventories/capacity unchanged")
			tap(KEY_X)
		if deployment_frame >= 0 and frame == deployment_frame + 200:
			check(game.deployment < 0.01 and game.speed > 1.0, "stow finishes while vehicle continues moving")
		await physics_frame
		physics_frames += 1
		var now: Vector3 = game.truck.position
		var step := now.distance_to(previous_pos)
		driven_m += step
		max_step_m = maxf(max_step_m,step)
		previous_pos = now
		if frame % 6 == 0:
			var ground: float = game.world.ground_height(now.x,now.z)
			var offroad: float = game.world._road_sample(now.x,now.z).x
			local_offroad = maxf(local_offroad,offroad)
			max_off_road_m = maxf(max_off_road_m,offroad)
			min_ground_clearance_m = minf(min_ground_clearance_m,now.y-ground)
			max_ground_clearance_m = maxf(max_ground_clearance_m,now.y-ground)
			trace.append([snappedf(game.sim.state.elapsed,0.01),snappedf(now.x,0.01),snappedf(now.y,0.01),snappedf(now.z,0.01),snappedf(ground,0.01),snappedf(offroad,0.01),snappedf(game.speed,0.01)])
		for i in range(game.truck.get_slide_collision_count()):
			var collision: KinematicCollision3D = game.truck.get_slide_collision(i)
			if absf(collision.get_normal().y) < 0.5:
				wall_contacts += 1
				var body := collision.get_collider() as Node
				contact_events.append({"leg":label,"elapsed":game.sim.state.elapsed,"position":[now.x,now.y,now.z],"normal":[collision.get_normal().x,collision.get_normal().y,collision.get_normal().z],"collider":str(body.get_path()) if body else "unknown","speed":game.speed,"mobility":game.sim.state.vehicle.mobility})
		if frame - progress_frame >= 300:
			if flat_distance(now,progress_pos) < 1.5:
				check(false,"%s stuck >5 seconds near %s, target %s" % [label,now,target])
				break
			progress_frame = frame
			progress_pos = now
		if game.sim.state.fuel <= 0 or not game.driving or step > 1.0:
			check(false,"%s interrupted: fuel %.2f, driving %s, step %.2f" % [label,game.sim.state.fuel,game.driving,step])
			break
	release_controls()
	check(ended,label + " reached using continuous CharacterBody motion")
	var leg := {"name":label,"completed":ended,"distance_m":driven_m-start_m,"sim_seconds":game.sim.state.elapsed-start_time,"fuel_used":start_fuel-game.sim.state.fuel,"max_offroad_m":local_offroad,"end":[game.truck.position.x,game.truck.position.y,game.truck.position.z]}
	legs.append(leg)
	print("DRIVING_LEG: ", JSON.stringify(leg))
	return ended

func brake_to_stop() -> void:
	release_controls()
	key(KEY_SPACE,true)
	for i in range(90):
		await physics_frame
	release_controls()

func flat_distance(a: Vector3,b: Vector3) -> float:
	return Vector2(a.x-b.x,a.z-b.z).length()

func native_short() -> void:
	# This mode must be launched by the caller WITHOUT headless/fixed-fps/time scale.
	# Includes real driving, steering and two moving deployment transitions.
	check(DisplayServer.get_name() != "headless", "native sampling requires a rendered window")
	check(is_equal_approx(Engine.time_scale,1.0), "native sampling uses real time")
	check(not OS.get_cmdline_args().has("--fixed-fps"), "native sampling has no fixed-fps override")
	if not failures.is_empty():
		finish()
		return
	var points: Array[Vector3] = [Vector3(0,0,-30)]
	for i in range(1,game.world._roads[0].size()-1):
		points.append(game.world._roads[0][i])
	var path := dense_path(points)
	var index := 1
	var times_ms: Array[float] = []
	var samples: Array = []
	var start_us := Time.get_ticks_usec()
	var previous_us := start_us
	var started_deploy := false
	var started_stow := false
	var saw_full_deploy := false
	var saw_full_stow := false
	var native_distance := 0.0
	var last_position: Vector3 = game.truck.position
	var max_steer := 0.0
	var inventory_before := inventory_snapshot()
	while Time.get_ticks_usec() - start_us < 26000000:
		var elapsed := (Time.get_ticks_usec()-start_us)/1000000.0
		var pos: Vector3 = game.truck.position
		while index < path.size()-1 and flat_distance(pos,path[index]) < 7.5:
			index += 1
		var target: Vector3 = path[index]
		var heading := atan2(-(target.x-pos.x),-(target.z-pos.z))
		var error := wrapf(heading-game.truck.rotation.y,-PI,PI)
		var prediction := error-float(game.steer)*0.13
		key(KEY_A,prediction>0.025)
		key(KEY_D,prediction< -0.025)
		var target_speed := 11.5 if absf(error)<0.14 else 7.0
		if absf(error)>0.4: target_speed=4.2
		key(KEY_W,game.speed<target_speed)
		key(KEY_SPACE,game.speed>target_speed+0.5)
		if elapsed>=6.0 and not started_deploy:
			started_deploy=true
			tap(KEY_X)
		if elapsed>=8.0 and elapsed<10.0 and game.deployment>0.99 and game.speed>1.0:
			saw_full_deploy=true
		if elapsed>=10.0 and not started_stow:
			started_stow=true
			tap(KEY_X)
		if elapsed>=12.0 and game.deployment<0.01 and game.speed>1.0:
			saw_full_stow=true
		await process_frame
		var now_us := Time.get_ticks_usec()
		var frame_ms := (now_us-previous_us)/1000.0
		previous_us=now_us
		native_distance+=game.truck.position.distance_to(last_position)
		last_position=game.truck.position
		max_steer=maxf(max_steer,absf(game.steer))
		if elapsed>=3.0:
			times_ms.append(frame_ms)
			if times_ms.size()%6==0:
				samples.append([elapsed,frame_ms,game.speed,game.steer,game.deployment])
	release_controls()
	check(native_distance>150.0,"native sample includes >150m actual driving")
	check(max_steer>0.5,"native sample includes active steering")
	check(saw_full_deploy and saw_full_stow,"native sample includes moving deployment and stow")
	check(inventory_snapshot()==inventory_before,"native driving transitions leave inventory unchanged")
	times_ms.sort()
	var total_ms := 0.0
	for value in times_ms: total_ms+=value
	var count := times_ms.size()
	var size := DisplayServer.window_get_size()
	var report := {"mode":"native_short_real_time","seconds_total":26,"warmup_seconds_excluded":3,"checks":checks,"failures":failures,"sample_count":count,"p50_ms":times_ms[int(count*0.50)] if count else 0,"p95_ms":times_ms[mini(count-1,int(count*0.95))] if count else 0,"p99_ms":times_ms[mini(count-1,int(count*0.99))] if count else 0,"mean_fps":1000.0*count/total_ms if total_ms>0 else 0,"distance_m":native_distance,"moving_deploy":saw_full_deploy,"moving_stow":saw_full_stow,"max_steer":max_steer,"window_px":[size.x,size.y],"vsync_mode":DisplayServer.window_get_vsync_mode(),"fps_cap":Engine.max_fps,"time_scale":Engine.time_scale,"adapter":RenderingServer.get_video_adapter_name(),"fuel_start":initial_fuel,"fuel_end":game.sim.state.fuel,"trace_columns":["elapsed_seconds","frame_ms","speed","steer","deployment"],"samples":samples}
	var output := FileAccess.open("res://../evidence/driving-native-short.json",FileAccess.WRITE)
	if output: output.store_string(JSON.stringify(report,"\t"))
	print("NATIVE_DRIVING_RESULT: ",JSON.stringify({"checks":checks,"failures":failures,"p50_ms":report.p50_ms,"p95_ms":report.p95_ms,"mean_fps":report.mean_fps,"distance_m":native_distance,"report":"evidence/driving-native-short.json"}))
	game.started=false
	game.queue_free()
	quit(0 if failures.is_empty() else 1)

func _extended_routes() -> void:
	# Explicit opt-in: approach B and C forecourts, not building interiors.
	# Return arrival faces south. Turn in the open east forecourt, away from home.
	var p: Array[Vector3] = [Vector3(8,0,-8),Vector3(17,0,-10),Vector3(20,0,-25),Vector3(12,0,-44),Vector3(0,0,-70),Vector3(-80,4,-190),Vector3(-120,8,-280)]
	var road: Array = game.world._roads[1]
	for i in range(1,road.size()-1): p.append(road[i])
	p.append(Vector3(650,39,-875))
	if not await drive_leg("base_to_B_forecourt",p): return
	check(game.truck.position.distance_to(game.world.locations.B) < 35.0, "B forecourt reached on normal road without upgrades")
	# Read the authored forecourt bypass road; never cut through the station.
	p = []
	road = game.world._roads[3]
	for i in range(road.size()): p.append(road[i])
	p.append(Vector3(142,54,-1575))
	if not await drive_leg("B_to_C_via_road_3",p): return
	check(game.truck.position.distance_to(game.world.locations.C) < 35.0, "C forecourt reached on normal road without upgrades")
	p = [Vector3(157,54,-1581),Vector3(165,54,-1568),Vector3(155,54,-1556),Vector3(140,54,-1549)]
	road = game.world._roads[2]
	for i in range(road.size()-2,-1,-1): p.append(road[i])
	p.append(Vector3(-450,22,-545))
	road = game.world._roads[0]
	for i in range(road.size()-3,0,-1): p.append(road[i])
	p.append(Vector3(0,0,-20))
	if await drive_leg("C_to_base_via_road_2_and_road_0",p):
		check(game._at_base(), "full primary road loop returns inside base radius")

func finish() -> void:
	release_controls()
	var report := {"method":"Headless fixed 60 Hz physical-key input, real CharacterBody physics; no performance claim; no actor teleport","scope":"base-A-return" if not full_route else "base-A-return-base-B-C-base along normal roads 0/1/2/3; excludes optional shortcut and recovery footpath","checks":checks,"failures":failures,"legs":legs,"driven_m":driven_m,"max_offroad_m":max_off_road_m,"min_ground_clearance_m":min_ground_clearance_m,"max_ground_clearance_m":max_ground_clearance_m,"max_per_frame_step_m":max_step_m,"wall_contact_frames":wall_contacts,"physics_frames":physics_frames,"fuel_start":initial_fuel,"fuel_end":game.sim.state.fuel if game else 0,"trajectory_columns":["sim_seconds","x","y","z","terrain_y","road_distance","speed"],"trajectory":trace}
	var file := FileAccess.open(report_path,FileAccess.WRITE)
	report["contact_events"] = contact_events
	report["vehicle_final"] = game.sim.state.vehicle.duplicate()
	if file: file.store_string(JSON.stringify(report,"\t"))
	print("DRIVING_ROUTE_RESULT: %d checks, %d failures, %.1f m, offroad max %.2f m, fuel %.2f -> %.2f; report %s" % [checks,failures.size(),driven_m,max_off_road_m,initial_fuel,game.sim.state.fuel,report_path])
	game.started = false
	game.queue_free()
	quit(0 if failures.is_empty() else 1)
