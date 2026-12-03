extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Actual-main callbacks with positioned fixtures, not a driving or native visual test.
## Automatic scene processing is disabled after ready; only an isolated user:// test save is written.
const WEATHER=preload("res://scripts/weather_model.gd")
var game
var checks := 0
var failures: Array[String]=[]
var test_save := ""
var formal_save := ""
var formal_hash := ""
var sections: Array[String]=[]

func _initialize()->void:
	call_deferred("_run")

func _run()->void:
	test_save="user://tests/weather-integration-%d/slot.json"%Time.get_ticks_usec()
	formal_save=ProjectSettings.globalize_path("res://../saves/slot1.json")
	formal_hash=_hash(formal_save)
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	# _ready has reached its first process_frame await; redirect before any gameplay.
	game.save_path=ProjectSettings.globalize_path(test_save)
	var deadline := Time.get_ticks_msec()+30000
	while not game.ready_world and Time.get_ticks_msec()<deadline: await process_frame
	check(game.ready_world,"actual main reaches ready_world")
	if not game.ready_world:
		game.queue_free()
		await process_frame
		_finish()
		return
	game.set_process(false)
	game.set_physics_process(false)
	game.verification=true
	Engine.max_fps=0
	await physics_frame
	await physics_frame
	_test_pause_and_focus()
	_test_weather_exposure()
	_test_vehicle_heat()
	_test_player_roof()
	_test_rest_and_notice()
	_test_save_load_new_game()
	check(sections==["pause","exposure","vehicle","roof","rest_notice","persistence"],"every test section reached final assertion")
	check(_hash(formal_save)==formal_hash,"formal save hash is unchanged")
	game.started=false
	game.queue_free()
	await process_frame
	_finish()

func _finish()->void:
	print("WEATHER_INTEGRATION_TEST "+JSON.stringify({"checks":checks,"passed":checks-failures.size(),"failures":failures,"sections":sections,"test_save":test_save,"formal_save_unchanged":_hash(formal_save)==formal_hash,"headless":true,"native_visual_review":false}))
	quit(0 if failures.is_empty() else 1)

func _hash(path:String)->String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "absent"

func check(condition:bool,message:String)->void:
	checks+=1
	if not condition:
		failures.append(message)
		push_error("WEATHER_INTEGRATION: "+message)

func near(actual:float,expected:float,message:String,tolerance:float=0.0001)->void:
	check(absf(actual-expected)<=tolerance,"%s (%.6f vs %.6f)"%[message,actual,expected])

func ground_point(x:float,z:float)->Vector3:
	return Vector3(x,game.world.ground_height(x,z)+0.35,z)

func fixture(point:Vector3,elapsed:float=500.0,fuel:float=0.0)->void:
	LegacyFixture.start_game(game)
	game.player.position=point
	game.truck.position=point+Vector3(20,0,0)
	game.player.velocity=Vector3.ZERO
	game.truck.velocity=Vector3.ZERO
	game.player.reset_physics_interpolation()
	game.truck.reset_physics_interpolation()
	game.sim.state.elapsed=elapsed
	game.sim.state.fuel=fuel
	game.sim.state.stats.warmth=80.0
	game.sim.state.at_base=game._at_base()
	game.last_at_base=game._at_base()
	game.window_focused=true
	game.fallback_keys.clear()
	game.weather_notice=""
	game.save_timer=0.0

func advance_main(seconds:float)->void:
	var remaining := seconds
	while remaining>0.00001:
		var dt := minf(remaining,1.0)
		game._physics_process(dt)
		remaining-=dt

func _test_pause_and_focus()->void:
	fixture(ground_point(80,0))
	game._process(0.02)
	var before: Dictionary=game.sim.state.duplicate(true)
	var visual_clock: float=game.weather_visual._clock
	var particle: Transform3D=game.weather_visual._snow.multimesh.get_instance_transform(0)
	game._show_pause()
	advance_main(30)
	game._process(1)
	check(game.sim.state==before,"pause menu freezes all simulation state")
	near(game.weather_visual._clock,visual_clock,"pause freezes weather visual clock")
	check(game.weather_visual._snow.multimesh.get_instance_transform(0)==particle,"pause freezes particle transform")
	check(not game.hud.forecast_panel.visible,"forecast hidden over modal")
	game._close_panel()
	advance_main(1)
	near(game.sim.state.elapsed,float(before.elapsed)+1,"closing pause resumes simulation clock")
	game._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not game.window_focused and game.hud.modal.visible,"focus loss opens pause")
	var elapsed: float=game.sim.state.elapsed
	advance_main(5)
	near(game.sim.state.elapsed,elapsed,"focus-loss pause freezes weather time")
	game._notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	check(game.window_focused and game.hud.modal.visible,"focus return does not silently resume")
	fixture(ground_point(40,0))
	game._begin_build("floor")
	elapsed=game.sim.state.elapsed
	advance_main(5)
	game._refresh_hud(0)
	near(game.sim.state.elapsed,elapsed,"building mode freezes weather time")
	check(not game.hud.forecast_panel.visible,"forecast hidden during building")
	game._end_build()
	sections.append("pause")

func _test_weather_exposure()->void:
	fixture(ground_point(80,0),50,0)
	check(not game._at_base() and not game._sheltered_at(game.player.position+Vector3(0,1.2,0)),"open-field fixture is truly exposed")
	advance_main(60)
	near(game.sim.state.stats.warmth,76,"clear field loses four warmth per minute")
	fixture(ground_point(80,0),500,0)
	advance_main(60)
	near(game.sim.state.stats.warmth,70,"storm field loses ten warmth per minute")
	fixture(game.world.locations.A+Vector3(0,0.35,0),500,0)
	check(game._sheltered_at(game.player.position+Vector3(0,1.2,0)),"authored warehouse roof shelters player")
	check(not game._at_base(),"warehouse does not inherit home safety")
	advance_main(60)
	near(game.sim.state.stats.warmth,76.5,"warehouse roof reduces storm exposure by 65%, without immunity")
	game._refresh_hud(0)
	check(game.hud.forecast_label.text.contains("屋顶避风") and game.hud.forecast_label.text.contains("仍会失温"),"roof forecast explains residual cold")
	fixture(ground_point(40,0),500,0)
	game.sim.state.heater_minutes=0.0
	advance_main(60)
	near(game.sim.state.stats.warmth,80,"fixed home remains safe after heater depletion")
	near(game.sim.state.fuel,0,"unheated base consumes no vehicle fuel")
	sections.append("exposure")

func _test_vehicle_heat()->void:
	fixture(ground_point(80,0),500,10)
	game.driving=true
	game.truck.position=game.player.position
	game.player.collision_layer=0
	game.player.collision_mask=0
	game.truck.reset_physics_interpolation()
	advance_main(60)
	near(game.sim.state.stats.warmth,90,"occupied stationary vehicle warms player")
	near(game.sim.state.fuel,9,"stationary vehicle heater costs one fuel per minute")
	game._refresh_hud(0)
	check(game.hud.forecast_label.text.contains("车内暖风"),"forecast labels active cabin heating")
	game.sim.state.fuel=0.0
	game.sim.state.stats.warmth=80.0
	advance_main(60)
	near(game.sim.state.stats.warmth,70,"empty vehicle cannot provide powered warmth")
	game._refresh_hud(0)
	check(game.hud.forecast_label.text.contains("无燃料供暖"),"forecast labels unpowered cabin")
	fixture(ground_point(80,0),500,10)
	game.deployed=true
	game.truck.position=game.player.position+Vector3(2.5,0,0)
	advance_main(60)
	near(game.sim.state.stats.warmth,90,"near deployed vehicle supplies powered work-area warmth")
	near(game.sim.state.fuel,9,"deployed work-area warmth costs fuel")
	game._refresh_hud(0)
	check(game.hud.forecast_label.text.contains("展开车旁暖区"),"forecast labels the same deployed work-area heating rule")
	fixture(ground_point(80,0),500,10)
	game.deployed=true
	game.truck.position=game.player.position+Vector3(6,0,0)
	advance_main(60)
	near(game.sim.state.stats.warmth,70,"distant deployed vehicle does not shelter player remotely")
	near(game.sim.state.fuel,10,"unoccupied distant deployed vehicle does not spend heater fuel")
	sections.append("vehicle")

func _test_player_roof()->void:
	fixture(ground_point(40,0),500,0)
	game.sim.state.buildings=[
		{"id":1,"kind":"floor","cell":[20,0],"rotation":0,"health":100.0},
		{"id":2,"kind":"roof","cell":[20,0],"rotation":1,"health":100.0}
	]
	game.sim.state.next_building_id=3
	game._sync_buildings()
	var under := Vector3(40,1.5,0)
	check(not game.world.shelter_at(under),"player roof fixture is outside authored roof volumes")
	check(game._sheltered_at(under),"main shelter recognizes player-created roof")
	check(not game._sheltered_at(Vector3(41.1,1.5,0)),"player roof shelter has bounded footprint")
	check(not game._sheltered_at(Vector3(40,3.2,0)),"above-roof space is exposed")
	check(game.weather_visual._excluded(under),"snow exclusion also respects player roof when camera is outside")
	game.sim.state.buildings[1].health=0.0
	check(not game._sheltered_at(under),"destroyed player roof grants no shelter")
	game.sim.state.buildings[1].health=100.0
	game.camera.global_position=under
	game.weather_visual.update_weather(WEATHER.sample(500),500,0.02,game._sheltered_at(under),false)
	check(not game.weather_visual._snow.visible,"camera beneath player roof hides local snow field")
	sections.append("roof")

func _test_rest_and_notice()->void:
	fixture(ground_point(40,0),200,0)
	var heater: float=game.sim.state.heater_minutes
	game._on_action("rest",null)
	near(game.sim.state.elapsed,500,"main rest action advances existing clock by five minutes")
	near(game.sim.state.heater_minutes,heater-5,"rest spends independent home heater time")
	check(game._severe_weather(),"rest crossing into storm updates deterministic weather")
	game._refresh_hud(0)
	check(game.hud.status.text.contains("暴风雪"),"HUD samples weather after rest time jump")
	check(not game.hud.forecast_panel.visible,"rest menu keeps world forecast hidden")
	fixture(ground_point(80,0),500,0)
	game._on_action("rest",null)
	near(game.sim.state.elapsed,500,"rest outside base cannot skip weather time")
	game._close_panel()
	game.weather_notice=""
	game.sim.state.elapsed=269.0
	game._refresh_hud(0)
	game.sim.state.elapsed=270.0
	game._refresh_hud(0)
	var early_message: String=game.hud.message.text
	check(early_message.contains("冷锋将至"),"advance cold-front warning arrives at 270 seconds")
	game.hud.toast_time=1.25
	for ignored in range(4): game._refresh_hud(0)
	near(game.hud.toast_time,1.25,"same-phase warning is not reissued each HUD refresh")
	game.sim.state.elapsed=360.0
	game._refresh_hud(0)
	check(game.hud.message.text!=early_message and game.hud.message.text.contains("冷锋已到"),"front transition uses distinct, current-tense warning")
	game.hud.toast_time=1.25
	game._refresh_hud(0)
	near(game.hud.toast_time,1.25,"front warning is not repeated every refresh")
	game.sim.state.elapsed=480.0
	game._refresh_hud(0)
	check(game.hud.message.text.contains("暴风雪已到"),"storm arrival has one explicit notice")
	game.hud.toast_time=1.25
	game._refresh_hud(0)
	near(game.hud.toast_time,1.25,"storm notice does not repeat every refresh")
	sections.append("rest_notice")

func _test_save_load_new_game()->void:
	fixture(ground_point(80,0),420.25,10)
	game._refresh_hud(0)
	var expected: Dictionary=WEATHER.sample(game.sim.state.elapsed)
	game.verification=false
	var saved: bool=game._save(false)
	game.verification=true
	check(saved and FileAccess.file_exists(test_save),"actual main saves to unique isolated test path")
	game.sim.state.elapsed=600.0
	game._refresh_hud(0)
	game._process(0.02)
	game._load()
	near(game.sim.state.elapsed,420.25,"actual main load restores only persisted simulation clock")
	check(WEATHER.sample(game.sim.state.elapsed)==expected,"same saved elapsed reproduces same weather")
	game._refresh_hud(0)
	game._process(0.02)
	near(game.sky_weather,float(expected.intensity),"loaded environment intensity matches loaded weather")
	near(game.weather_visual._last_elapsed,420.25,"visual resets to earlier loaded clock")
	check(game.hud.status.text.contains(str(expected.label)),"loaded HUD uses matching forecast")
	check(not game.sim.state.has("weather_clock"),"no secondary weather clock enters save state")
	game._new_game()
	game._refresh_hud(0)
	game._process(0.02)
	near(game.sim.state.elapsed,0,"new game resets simulation clock")
	check(not game._severe_weather() and game.hud.status.text.contains("晴冷"),"new game resets cold severity and displayed weather")
	near(game.weather_visual._last_elapsed,0,"new game resets weather visual time")
	near(game.sky_weather,0,"new game resets environment weather intensity")
	sections.append("persistence")
