extends SceneTree
## Headless contract tests. No native window, player save, input injection or GPU timing.

class TerrainFixture:
	extends Node3D
	var ground_calls := 0
	var authored_roof := AABB(Vector3(8,0,-6),Vector3(5,7,9))
	func ground_height(x: float,z: float) -> float:
		ground_calls+=1
		return x*0.12+z*0.08+sin(x*0.16)*0.45
	func shelter_at(point: Vector3) -> bool:
		return authored_roof.has_point(point)

class SpawnProbeWorld:
	extends Node3D
	var ground_calls := 0
	var shelter_calls := 0
	var reject_first := 0
	var reject_all := false
	var last_ground_point := Vector2.ZERO
	func ground_height(x: float,z: float) -> float:
		ground_calls+=1
		last_ground_point=Vector2(x,z)
		return x*0.12+z*0.08+sin(x*0.16)*0.45
	func shelter_at(_point: Vector3) -> bool:
		shelter_calls+=1
		return reject_all or shelter_calls<=reject_first
	func reset_queries() -> void:
		ground_calls=0
		shelter_calls=0
		last_ground_point=Vector2.ZERO

class LegacySpawnVisual:
	extends "res://scripts/weather_visual.gd"
	# Frozen pre-fix spawn behavior, from source SHA256 9feea52b...eb3db3.
	# Compare outputs/RNG against it; the production implementation is not its oracle.
	func _spawn_snow(index: int,center: Vector3,fill: bool) -> void:
		var point := center
		var accepted := false
		for attempt in range(7):
			point=center+Vector3(_rng.randf_range(-17.0,17.0),_rng.randf_range(-5.0,9.0) if fill else _rng.randf_range(5.0,9.0),_rng.randf_range(-17.0,17.0))
			if point.y>_ground(point.x,point.z)+0.2 and not _excluded(point):
				accepted=true
				break
		if not accepted:point=center+Vector3(0,FIELD_HALF.y+4.0,0)
		_positions[index]=point
		_floors[index]=_ground(point.x,point.z)
		_floor_samples[index]=Vector3(point.x,_floors[index],point.z)
		_valid_particles[index]=1 if accepted else 0
	func _spawn_streak(index: int,center: Vector3,fill: bool) -> void:
		var point := center
		var accepted := false
		for attempt in range(6):
			point=center+Vector3(_rng.randf_range(-16.0,16.0),_rng.randf_range(-3.5,5.0),_rng.randf_range(-16.0,16.0))
			if point.y>_ground(point.x,point.z)+0.2 and not _excluded(point):
				accepted=true
				break
		if not accepted:point=center+Vector3(0,FIELD_HALF.y+4.0,0)
		_line_positions[index]=point
		_line_floors[index]=_ground(point.x,point.z)
		_line_floor_samples[index]=Vector3(point.x,_line_floors[index],point.z)
		_valid_lines[index]=1 if accepted else 0
		_line_lives[index]=_rng.randf_range(1.4,2.8)
		_line_ages[index]=_rng.randf()*_line_lives[index] if fill else 0.0

const Visual = preload("res://scripts/weather_visual.gd")
const CLEAR := {"intensity":0.0,"wind":3.0,"id":"clear","severe":false,"temperature":-6.0}
const STORM := {"intensity":1.0,"wind":17.0,"id":"storm","severe":true,"temperature":-16.0}
var terrain: TerrainFixture
var camera: Camera3D
var truck: Node3D
var visual
var extra_roof := AABB(Vector3(-5,-1,6),Vector3(7,8,7))
var checks := 0
var failures: Array[String]=[]
var skipped: Array[Dictionary]=[]
var inspected_snow := 0
var inspected_streaks := 0
var safety_violations: Array[String]=[]
var first_safety_issue: Dictionary={}
var peak_snow := 0
var peak_streaks := 0
var spawn_regression: Dictionary={}

func _initialize() -> void:
	call_deferred("run_check")

func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok:failures.append(label)

func _shelter(point: Vector3) -> bool:
	return terrain.shelter_at(point) or extra_roof.has_point(point)

func _never_shelter(_point: Vector3) -> bool:
	return false

func _everywhere_shelter(_point: Vector3) -> bool:
	return true

func motion_hash(fx) -> int:
	return hash([fx._snow.multimesh.buffer,fx._streaks.multimesh.buffer,fx._flag.multimesh.buffer,fx._positions,fx._line_positions,fx.debug_snapshot()])

func resources(fx) -> Array:
	return [fx._snow.multimesh.get_instance_id(),fx._snow.multimesh.mesh.get_instance_id(),fx._streaks.multimesh.get_instance_id(),fx._flag.multimesh.get_instance_id(),fx.get_child_count()]

func inspect_rendered(fx,snow_budget: int=192,streak_budget: int=16) -> void:
	peak_snow=maxi(peak_snow,fx._snow.multimesh.visible_instance_count)
	peak_streaks=maxi(peak_streaks,fx._streaks.multimesh.visible_instance_count)
	# Dummy RenderingServer returns an empty buffer and zero transforms. Inspect the
	# actual CPU positions sent by production, and independently reconcile visible counts.
	var snow_count := 0
	for i in range(snow_budget):
		var p: Vector3=fx._positions[i]
		if fx._valid_particles[i]==0 or p.distance_to(camera.global_position)<1.5:continue
		snow_count+=1
		inspected_snow+=1
		inspect_point(p,"snow",i)
	var line_count := 0
	for i in range(streak_budget):
		var p: Vector3=fx._line_positions[i]
		var visible_phase := sin(PI*clampf(fx._line_ages[i]/maxf(fx._line_lives[i],0.1),0.0,1.0))
		if fx._valid_lines[i]==0 or p.distance_to(camera.global_position)<2.5 or visible_phase<0.001:continue
		line_count+=1
		inspected_streaks+=1
		inspect_point(p,"wind",i)
	if snow_count!=fx._snow.multimesh.visible_instance_count or line_count!=fx._streaks.multimesh.visible_instance_count:
		if not safety_violations.has("visible count disagrees with CPU candidates"):safety_violations.append("visible count disagrees with CPU candidates")

func inspect_point(p: Vector3,layer: String,index: int) -> void:
	if not p.is_finite():
		if not safety_violations.has("nonfinite"):safety_violations.append("nonfinite")
	if _shelter(p) or Visual.VEHICLE_BOUNDS.has_point(truck.to_local(p)):
		if not safety_violations.has("inside shelter/vehicle"):safety_violations.append("inside shelter/vehicle")
	if p.y<terrain.ground_height(p.x,p.z)+0.09:
		if not safety_violations.has("below sloping ground"):safety_violations.append("below sloping ground")
		if first_safety_issue.is_empty():first_safety_issue={"layer":layer,"index":index,"cpu_position":str(p),"ground":terrain.ground_height(p.x,p.z)}

func _spawn_state(fx,layer: String) -> Array:
	if layer=="snow":return [fx._positions[0],fx._floors[0],fx._floor_samples[0],fx._valid_particles[0],fx._rng.state]
	return [fx._line_positions[0],fx._line_floors[0],fx._line_floor_samples[0],fx._valid_lines[0],fx._line_lives[0],fx._line_ages[0],fx._rng.state]

func _field_state(fx) -> Array:
	return [fx._positions,fx._floors,fx._floor_samples,fx._valid_particles,fx._sizes,fx._phases,fx._line_positions,fx._line_floors,fx._line_floor_samples,fx._valid_lines,fx._line_lives,fx._line_ages,fx._rng.state]

func check_spawn_queries() -> void:
	var current_world := SpawnProbeWorld.new()
	var legacy_world := SpawnProbeWorld.new()
	root.add_child(current_world)
	root.add_child(legacy_world)
	var current=Visual.new()
	var legacy=LegacySpawnVisual.new()
	root.add_child(current)
	root.add_child(legacy)
	current.setup(current_world,camera)
	legacy.setup(legacy_world,camera)
	# Isolate ground/shelter outcomes from the independent vehicle exclusion contract.
	current._vehicle=null
	legacy._vehicle=null
	var cases := 0
	var current_calls := 0
	var legacy_calls := 0
	for seed_value in [573912,19,2147483646]:
		for fill in [false,true]:
			for mode in ["first_try","three_shelter_retries","roof_rejects_all","ground_rejects_all"]:
				for layer in ["snow","streak"]:
					cases+=1
					var label := "%s/%s/fill=%s/seed=%d"%[layer,mode,fill,seed_value]
					var center := Vector3(12.5,-100.0 if mode=="ground_rejects_all" else 100.0,-8.2)
					for fixture in [current_world,legacy_world]:
						fixture.reset_queries()
						fixture.reject_first=3 if mode=="three_shelter_retries" else 0
						fixture.reject_all=mode=="roof_rejects_all"
					current._rng.seed=seed_value
					legacy._rng.seed=seed_value
					if layer=="snow":
						current._spawn_snow(0,center,fill)
						legacy._spawn_snow(0,center,fill)
					else:
						current._spawn_streak(0,center,fill)
						legacy._spawn_streak(0,center,fill)
					check(_spawn_state(current,layer)==_spawn_state(legacy,layer),label+" exact position/cache/validity/age/lifetime/RNG equivalence")
					check(current_world.shelter_calls==legacy_world.shelter_calls,label+" unchanged exclusion calls and short circuit")
					var accepted: bool=mode in ["first_try","three_shelter_retries"]
					var expected: int=(1 if mode=="first_try" else 4) if accepted else (8 if layer=="snow" else 7)
					check(current_world.ground_calls==expected,label+" expected ground-query count")
					check(legacy_world.ground_calls-current_world.ground_calls==(1 if accepted else 0),label+" only successful duplicate query removed")
					if not accepted:
						check(current_world.last_ground_point==Vector2(center.x,center.z),label+" fallback queries its own coordinate")
					current_calls+=current_world.ground_calls
					legacy_calls+=legacy_world.ground_calls
	# Full field seeding must preserve the sequence across all 208 pooled instances.
	for fixture in [current_world,legacy_world]:
		fixture.reset_queries()
		fixture.reject_first=0
		fixture.reject_all=false
	current._rng.seed=573912
	legacy._rng.seed=573912
	current._seed_field(Vector3(12.5,100.0,-8.2))
	legacy._seed_field(Vector3(12.5,100.0,-8.2))
	check(_field_state(current)==_field_state(legacy),"full 192+16 field byte-value/RNG equivalence against old spawn")
	check(current_world.ground_calls==208 and legacy_world.ground_calls==416,"successful full-field ground queries fall from 416 to 208")
	spawn_regression={"cases":cases,"case_ground_calls_before":legacy_calls,"case_ground_calls_after":current_calls,"full_field_ground_calls_before":legacy_world.ground_calls,"full_field_ground_calls_after":current_world.ground_calls,"reference":"frozen pre-fix spawn from 9feea52bacf6b611f1a9fe25f567691538f7abdd02f7c204fa4e98abf1eb3db3"}
	current.free()
	legacy.free()
	current_world.free()
	legacy_world.free()

func run_check() -> void:
	create_timer(25.0).timeout.connect(func():printerr("WEATHER_VISUAL_CHECK_TIMEOUT");quit(2))
	var mouse_before := Input.mouse_mode
	var global_interpolation_before: bool=ProjectSettings.get_setting("physics/common/physics_interpolation",false)
	var root_interpolation_before := root.physics_interpolation_mode
	terrain=TerrainFixture.new()
	root.add_child(terrain)
	camera=Camera3D.new()
	root.add_child(camera)
	camera.position=Vector3(0,1.65,0)
	truck=Node3D.new()
	truck.name="ExpeditionTruck"
	root.add_child(truck)
	truck.position=Vector3(-8,terrain.ground_height(-8,1),1)
	truck.rotation.y=0.6
	visual=Visual.new()
	visual.shelter_test=Callable(self,"_shelter")
	root.add_child(visual)
	visual.setup(terrain,camera)
	check(visual.get_child_count()==4,"four persistent mesh nodes only")
	check(visual.find_children("*","CollisionShape3D",true,false).is_empty(),"weather adds no collision")
	check(visual._snow.multimesh.instance_count==192 and visual._streaks.multimesh.instance_count==16 and visual._flag.multimesh.instance_count==6,"fixed particle and flag capacities")
	check(not visual._snow.visible and not visual._streaks.visible,"setup does not display an unseeded field")
	for node in visual.get_children():
		check(node.material_override.transparency==BaseMaterial3D.TRANSPARENCY_DISABLED,node.name+" is opaque")
		check(node.cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,node.name+" casts no weather shadows")
		if node is MultiMeshInstance3D:
			check(node.physics_interpolation_mode==Node.PHYSICS_INTERPOLATION_MODE_OFF,node.name+" render-frame MultiMesh explicitly opts out of physics interpolation")
	check_spawn_queries()
	var resource_ids := resources(visual)
	visual.setup(terrain,camera)
	check(resources(visual)==resource_ids,"repeated setup does not allocate another pool")
	check(visual._excluded(Vector3(10,2,0)),"owner callback includes authored shelter")
	check(visual._excluded(Vector3(-2,2,9)) and not terrain.shelter_at(Vector3(-2,2,9)),"owner callback adds player roof absent from world")
	check(visual._excluded(truck.to_global(Vector3(0,1.2,0))),"rotated vehicle interior is excluded")
	visual.shelter_test=Callable(self,"_never_shelter")
	check(not visual._excluded(Vector3(10,2,0)),"valid callback is authoritative")
	visual.shelter_test=Callable()
	check(visual._excluded(Vector3(10,2,0)),"missing callback falls back to world shelter")
	visual.shelter_test=Callable(self,"_shelter")
	var clear_copy := CLEAR.duplicate(true)
	visual.update_weather(CLEAR,0.0,0.0,false,false)
	check(visual._snow.visible and visual._snow.multimesh.visible_instance_count>20 and visual._snow.multimesh.visible_instance_count<=32,"clear weather has a light visible field")
	check(CLEAR==clear_copy,"weather sample is not mutated")
	inspect_rendered(visual,32,2)
	var other=Visual.new()
	other.shelter_test=Callable(self,"_shelter")
	root.add_child(other)
	other.setup(terrain,camera)
	other.update_weather(CLEAR,0.0,0.0,false,false)
	check(visual._positions==other._positions and visual._rng.state==other._rng.state,"same seed and inputs reproduce particle state")
	var old_positions: PackedVector3Array=visual._positions.duplicate()
	var old_flag := hash(visual._flag.multimesh.buffer)
	visual.update_weather(CLEAR,0.1,0.1,false,false)
	other.update_weather(CLEAR,0.1,0.1,false,false)
	check(visual._positions!=old_positions,"clear-weather particles actually move in 3D")
	if visual._flag.multimesh.buffer.is_empty():
		skipped.append({"check":"native pennant matrix readback/deformation","reason":"Headless Dummy RenderingServer returns an empty MultiMesh buffer and zero transforms; native capture is required. No renderer mock used."})
	else:check(hash(visual._flag.multimesh.buffer)!=old_flag,"clear-weather pennant continuously deforms")
	check(visual._positions==other._positions,"animation remains deterministic for identical calls")
	other.free()
	old_positions=visual._positions.duplicate()
	camera.rotation=Vector3(0.25,1.7,0)
	visual.update_weather(CLEAR,0.1,0.0,false,false)
	check(visual._positions==old_positions,"camera rotation does not drag/reseed particle positions")
	camera.position.x+=0.20
	visual.update_weather(CLEAR,0.1,0.0,false,false)
	check(visual._positions==old_positions,"small camera translation leaves world positions anchored")
	check(visual._snow.global_transform==Transform3D.IDENTITY and visual._streaks.global_transform==Transform3D.IDENTITY,"weather field uses world-space instance transforms")
	var paused_state := motion_hash(visual)
	for i in range(12):visual.update_weather(STORM,480.0+i,0.1,false,true)
	check(motion_hash(visual)==paused_state,"pause/focus loss freezes transforms, clock and RNG despite new sample/time")
	old_positions=visual._positions.duplicate()
	var rng_before: int=visual._rng.state
	visual.update_weather(CLEAR,1.0,0.1,true,false)
	check(not visual._snow.visible and not visual._streaks.visible,"entering shelter immediately hides all weather particles")
	for i in range(10):visual.update_weather(STORM,2.0+i,0.1,true,false)
	check(visual._positions==old_positions and visual._rng.state==rng_before,"sheltered particle field stays stopped without random advancement")
	visual.update_weather(STORM,20.0,0.1,false,false)
	check(visual._snow.visible and visual._streaks.visible,"leaving shelter resumes the existing pools")
	inspect_rendered(visual)
	# Follow a sloping surface for thirty simulated seconds, crossing two shelter volumes.
	for frame in range(300):
		camera.position.x+=0.018
		camera.position.z+=0.011
		camera.position.y=terrain.ground_height(camera.position.x,camera.position.z)+1.65
		visual.update_weather(STORM,20.1+frame*0.1,0.1,false,false)
		inspect_rendered(visual)
	check(safety_violations.is_empty(),"every inspected rendered instance remains finite, above ground and outside roofs/vehicle")
	check(peak_snow<=192 and peak_streaks<=16,"recycling never exceeds fixed pool capacity")
	check(resources(visual)==resource_ids,"hundreds of updates reuse nodes and mesh resources")
	camera.position=Vector3(1000,terrain.ground_height(1000,1000)+1.65,1000)
	visual.update_weather(STORM,60.0,0.0,false,false)
	var in_field := true
	for i in range(Visual.SNOW_LIMIT):
		if visual._valid_particles[i]==0:continue
		var p: Vector3=visual._positions[i]
		if visual._outside(p,camera.position+Vector3(0,2,0)):in_field=false
	check(in_field,"long travel recycles particles around the new camera position")
	inspect_rendered(visual)
	visual.shelter_test=Callable(self,"_everywhere_shelter")
	visual.update_weather(STORM,60.1,0.1,false,false)
	check(visual._snow.multimesh.visible_instance_count==0 and visual._streaks.multimesh.visible_instance_count==0,"failed spawn attempts cannot leave visible particles inside excluded space")
	visual.shelter_test=Callable(self,"_shelter")
	visual.update_weather(CLEAR,0.0,0.0,false,false)
	check(visual._clock==0.0 and visual._seeded,"new-game clock rewind safely reseeds the field")
	paused_state=motion_hash(visual)
	visual.update_weather(CLEAR,NAN,0.1,false,false)
	visual.update_weather(CLEAR,0.0,INF,false,false)
	check(motion_hash(visual)==paused_state,"invalid clock/delta does not poison transforms")
	check(Input.mouse_mode==mouse_before and not paused,"visual module never changes global mouse or tree pause state")
	check(ProjectSettings.get_setting("physics/common/physics_interpolation",false)==global_interpolation_before and root.physics_interpolation_mode==root_interpolation_before,"global/root physics interpolation remains unchanged")
	check(truck.physics_interpolation_mode==Node.PHYSICS_INTERPOLATION_MODE_INHERIT,"weather does not change vehicle interpolation policy")
	var report := {"test":"weather_visual_check","headless":true,"checks":checks,"passed":checks-failures.size(),"failures":failures,"skipped_checks":skipped,"spawn_query_regression":spawn_regression,"particle_observation":"Authoritative CPU state plus visible instance counts; Dummy renderer cannot read back native transforms.","inspected_snow_instances":inspected_snow,"inspected_streak_instances":inspected_streaks,"safety_violations":safety_violations,"first_safety_issue":first_safety_issue,"peak_snow":peak_snow,"peak_streaks":peak_streaks,"budget":visual.debug_snapshot(),"source_sha256":{"weather_visual.gd":FileAccess.get_sha256("res://scripts/weather_visual.gd"),"weather_visual_check.gd":FileAccess.get_sha256("res://tests/weather_visual_check.gd")},"limitations":"No-window state/geometry contract checks only. No native appearance, GPU performance or remote-client acceptance claim."}
	var file := FileAccess.open("res://../evidence/weather-visual-check.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print(JSON.stringify(report))
	visual.free()
	truck.free()
	camera.free()
	terrain.free()
	quit(0 if failures.is_empty() else 1)
