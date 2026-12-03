extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Pure route geometry plus simulation fuel reconciliation; no scenes, saves or GUI.
const PLANNER=preload("res://scripts/route_planner.gd")
const WORLD=preload("res://scripts/world.gd")
const SIMULATION=preload("res://scripts/simulation.gd")
var checks := 0
var failures: Array[String]=[]
var actual_routes: Array=[]

func _initialize()->void:
	call_deferred("_run")

func _run()->void:
	_test_segment_projection()
	_test_intersections_and_shortest_path()
	_test_disconnected_and_height()
	_test_gated_road()
	_test_access_uncertainty()
	_test_invalid_and_snapshots()
	_test_grid_known_distances()
	_test_actual_world()
	_test_fuel_against_simulation()
	print("ROUTE_PLANNER_TEST "+JSON.stringify({"checks":checks,"passed":checks-failures.size(),"failures":failures,"actual_routes":actual_routes,"headless":true,"driving_or_performance_test":false}))
	quit(0 if failures.is_empty() else 1)

func check(condition:bool,message:String)->void:
	checks+=1
	if not condition:
		failures.append(message)
		push_error("ROUTE_TEST: "+message)

func near(actual:float,expected:float,message:String,tolerance:float=0.01)->void:
	check(absf(actual-expected)<=tolerance,"%s (%.5f vs %.5f)"%[message,actual,expected])

func make_planner(roads:Array,locations:Dictionary):
	var planner=PLANNER.new()
	planner.configure(roads,locations)
	return planner

func has_flat_point(points:Array,point:Vector3)->bool:
	for candidate in points:
		if Vector2(candidate.x,candidate.z).distance_to(Vector2(point.x,point.z))<0.01: return true
	return false

func _test_segment_projection()->void:
	var planner=make_planner([[Vector3.ZERO,Vector3(100,0,0)]],{"cache":Vector3(75,0,0),"same":Vector3(25,0,0)})
	var route: Dictionary=planner.plan(Vector3(25,3,0),"cache")
	check(route.reachable,"two segment-interior anchors are reachable")
	near(route.road_distance_m,50,"segment-interior route avoids endpoint detours")
	near(route.offroad_distance_m,0,"actor height above road does not count as offroad")
	check(route.points.size()==2,"same-segment path contains just projected start and target")
	check(has_flat_point(route.points,Vector3(25,0,0)) and has_flat_point(route.points,Vector3(75,0,0)),"both projected anchors appear")
	route=planner.plan(Vector3(25,0,0),"same")
	check(route.reachable and route.road_reachable,"already at target is reachable")
	near(route.total_distance_m,0,"already at target needs no driving")
	check(planner.estimate(route).fuel_min==0.0,"already at target has zero fuel estimate")
	var packed := PackedVector3Array([Vector3.ZERO,Vector3(100,0,0)])
	planner.configure([packed],{"base":Vector3(20,0,0)})
	near(planner.plan(Vector3(80,0,0),"base").road_distance_m,60,"PackedVector3Array roads are accepted")

func _test_intersections_and_shortest_path()->void:
	var planner=make_planner([
		[Vector3(-100,0,0),Vector3(100,0,0)],
		[Vector3(0,0,-100),Vector3(0,0,100)]
	],{"target":Vector3(0,0,80)})
	var route: Dictionary=planner.plan(Vector3(-80,0,0),"target")
	check(route.reachable,"crossing at two segment interiors is connected")
	near(route.road_distance_m,160,"interior crossing shortest path")
	check(has_flat_point(route.road_points,Vector3.ZERO),"crossing becomes an explicit node")
	planner.configure([
		[Vector3.ZERO,Vector3(100,0,0)],
		[Vector3(20,0,0),Vector3(20,0,60)]
	],{"target":Vector3(20,0,60)})
	route=planner.plan(Vector3(80,0,0),"target")
	check(route.reachable,"T-junction endpoint connects inside another segment")
	near(route.road_distance_m,120,"T-junction does not force an endpoint detour")
	planner.configure([
		[Vector3.ZERO,Vector3(0,0,100),Vector3(100,0,100),Vector3(100,0,0)],
		[Vector3.ZERO,Vector3(50,0,0),Vector3(100,0,0)]
	],{"target":Vector3(100,0,0)})
	near(planner.plan(Vector3.ZERO,"target").road_distance_m,100,"shortest path beats first-listed 300m detour")
	planner.configure([
		[Vector3.ZERO,Vector3(80,0,0)],
		[Vector3(20,0,0),Vector3(100,0,0)]
	],{"target":Vector3(95,0,0)})
	route=planner.plan(Vector3(10,0,0),"target")
	check(route.reachable,"collinear overlapping roads connect")
	near(route.road_distance_m,85,"overlap has no doubled distance")

func _test_disconnected_and_height()->void:
	var planner=make_planner([
		[Vector3.ZERO,Vector3(100,0,0)],
		[Vector3(0,0,200),Vector3(100,0,200)]
	],{"target":Vector3(60,0,200)})
	var route: Dictionary=planner.plan(Vector3(40,0,0),"target")
	check(not route.reachable and not route.road_reachable,"disconnected roads do not become a straight-line route")
	check(route.points.is_empty(),"disconnected route has no misleading point path")
	check(not planner.estimate(route).fuel_estimate_available,"disconnected route supplies no fuel")
	planner.configure([
		[Vector3(-100,0,0),Vector3(100,0,0)],
		[Vector3(0,10,-100),Vector3(0,10,100)]
	],{"target":Vector3(0,10,80)})
	check(not planner.plan(Vector3(-80,0,0),"target").road_reachable,"10m overpass crossing stays disconnected")
	planner.configure([
		[Vector3(-100,0,0),Vector3(100,0,0)],
		[Vector3(0,1,-100),Vector3(0,1,100)]
	],{"target":Vector3(0,1,80)})
	check(planner.plan(Vector3(-80,0,0),"target").reachable,"small surveyed junction height mismatch is tolerated")

func _test_gated_road()->void:
	var ordinary := [Vector3.ZERO,Vector3(0,0,100),Vector3(100,0,100),Vector3(100,0,0)]
	var gated := [Vector3.ZERO,Vector3(50,0,0),Vector3(100,0,0)]
	var spur := [Vector3(0,0,20),Vector3(-50,0,20)]
	var destinations := {"target":Vector3(100,0,0),"winch":Vector3(50,0,0),"recovery":Vector3(-50,0,20)}
	var planner=make_planner([ordinary,spur,gated],destinations)
	var closed: Dictionary=planner.plan(Vector3.ZERO,"target",false)
	var opened: Dictionary=planner.plan(Vector3.ZERO,"target",true)
	near(closed.road_distance_m,300,"closed winch uses ordinary detour")
	near(opened.road_distance_m,100,"cleared winch opens shorter route")
	check(not has_flat_point(closed.road_points,destinations.winch),"closed route never crosses gate node")
	near(planner.plan(Vector3.ZERO,"recovery",false).road_distance_m,70,"preceding recovery road remains open")
	planner.configure([gated,ordinary,spur],destinations)
	near(planner.plan(Vector3.ZERO,"target",false).road_distance_m,300,"gate identification survives road reordering")
	var on_gate: Dictionary=planner.plan(Vector3(50,0,0),"target",false)
	check(not on_gate.reachable and on_gate.uncertain,"standing on locked shortcut does not silently use it")
	check(planner.plan(Vector3(50,0,0),"target",true).reachable,"standing on cleared shortcut can join it")

func _test_access_uncertainty()->void:
	var planner=make_planner([[Vector3.ZERO,Vector3(100,0,0)]],{"near":Vector3(80,0,40),"far":Vector3(80,0,100)})
	var route: Dictionary=planner.plan(Vector3(20,0,40),"near")
	check(route.reachable and not route.uncertain,"both 40m access legs are within conservative limit")
	near(route.road_distance_m,60,"known access leaves road distance separate")
	near(route.offroad_distance_m,80,"both known access legs are counted")
	near(route.total_distance_m,140,"total combines road and known access")
	check(route.points.size()==4 and route.road_points.size()==2,"known access points are separate from road points")
	check(planner.estimate(route).fuel_estimate_available,"known short access permits budget range")
	route=planner.plan(Vector3(20,0,40.1),"near")
	check(not route.reachable and route.road_reachable,"40m limit exceeded leaves only road reachability")
	check(not route.start_access_known and route.end_access_known,"unknown access endpoint is identified")
	check(route.uncertain and route.points==route.road_points,"unknown leg is excluded from drawn path")
	check(route.entry_point.is_equal_approx(Vector3(20,0,0)),"unknown approach still gives exact road entry")
	var estimate: Dictionary=planner.estimate(route)
	check(not estimate.fuel_estimate_available and estimate.fuel_min==null and estimate.fuel_max==null,"unknown approach suppresses total fuel numbers")
	check(estimate.road_minutes_min!=null and estimate.total_minutes_min==null,"unknown approach retains road time, not total time")
	route=planner.plan(Vector3(20,0,0),"far")
	check(route.uncertain and not route.end_access_known,"remote cache endpoint is marked unknown")
	near(route.unknown_access_distance_m,100,"unknown access exposes only straight-line lower bound")
	check(not planner.estimate(route).fuel_estimate_available,"over 80m offroad never gives precise fuel")

func _test_invalid_and_snapshots()->void:
	var planner=PLANNER.new()
	check(not planner.plan(Vector3.ZERO,"base").reachable,"unconfigured planner fails safely")
	planner.configure([],{"base":Vector3(10,0,0)})
	check(not planner.plan(Vector3.ZERO,"base").reachable,"empty roads fail safely")
	var roads: Array=[[Vector3.ZERO,Vector3(100,0,0)]]
	var places := {"base":Vector3(80,0,0)}
	planner.configure(roads,places)
	roads[0][1]=Vector3(1,0,0)
	places.base=Vector3(8000,0,0)
	near(planner.plan(Vector3(20,0,0),"base").road_distance_m,60,"configuration snapshots caller data")
	check(not planner.plan(Vector3(INF,0,0),"base").reachable,"non-finite input fails safely")
	check(not planner.plan(Vector3.ZERO,"missing").reachable,"unknown destination fails safely")
	planner.configure([[],[Vector3.ZERO],[Vector3.ZERO,Vector3.ZERO],["bad",Vector3.ONE],42],{"base":Vector3(10,0,0)})
	check(not planner.plan(Vector3.ZERO,"base").road_reachable,"invalid and degenerate roads do not crash or create links")
	check(not planner.estimate({"road_reachable":true,"road_distance_m":NAN,"offroad_distance_m":0.0}).fuel_estimate_available,"non-finite distance estimate fails safely")

func _test_grid_known_distances()->void:
	var roads: Array=[]
	for i in range(5):
		roads.append([Vector3(0,0,i*100),Vector3(400,0,i*100)])
		roads.append([Vector3(i*100,0,0),Vector3(i*100,0,400)])
	var rng := RandomNumberGenerator.new()
	rng.seed=847392
	var planner=PLANNER.new()
	for i in range(40):
		var from := Vector3(rng.randf_range(0,400),0,rng.randi_range(0,4)*100)
		var to := Vector3(rng.randi_range(0,4)*100,0,rng.randf_range(0,400))
		planner.configure(roads,{"target":to})
		var route: Dictionary=planner.plan(from,"target")
		check(route.reachable,"grid projection route %d is connected"%i)
		near(route.road_distance_m,absf(from.x-to.x)+absf(from.z-to.z),"grid route %d equals independent Manhattan distance"%i)

func point_segment_distance(point:Vector3,a:Vector3,b:Vector3)->float:
	var p := Vector2(point.x,point.z)
	var av := Vector2(a.x,a.z)
	var delta := Vector2(b.x-a.x,b.z-a.z)
	var t := clampf((p-av).dot(delta)/delta.length_squared(),0,1)
	return p.distance_to(av+delta*t)

func assert_on_source_roads(points:Array,roads:Array,message:String)->void:
	for j in range(points.size()-1):
		var supported := false
		for road in roads:
			for i in range(road.size()-1):
				if point_segment_distance(points[j],road[i],road[i+1])<0.01 and point_segment_distance(points[j+1],road[i],road[i+1])<0.01:
					supported=true
		check(supported,message+" edge %d lies on one original segment"%j)

func _test_actual_world()->void:
	var world=WORLD.new()
	world._make_roads()
	var roads: Array=world._roads.duplicate(true)
	var locations: Dictionary=world.locations.duplicate(true)
	world.free()
	var planner=make_planner(roads,locations)
	check(roads.size()==6,"actual test reads current six-road world")
	check(planner._gated_roads==[5],"only actual winch shortcut is gated")
	for key in ["A","B","C","recovery"]:
		var outbound: Dictionary=planner.plan(locations.base,key,false)
		var inbound: Dictionary=planner.plan(locations[key],"base",false)
		check(outbound.reachable and inbound.reachable,"ordinary roads connect base and "+key)
		near(outbound.total_distance_m,inbound.total_distance_m,"actual return distance is symmetric for "+key)
		assert_on_source_roads(outbound.road_points,roads.slice(0,5),"base to "+key)
		actual_routes.append({"target":key,"road_m":snappedf(outbound.road_distance_m,0.1),"offroad_m":snappedf(outbound.offroad_distance_m,0.1),"fuel":planner.estimate(inbound)})
	var expected_a := 70.0+Vector2(80,120).length()+Vector2(40,90).length()+Vector2(140,140).length()+Vector2(190,125).length()+55.0
	near(planner.plan(locations.base,"A").road_distance_m,expected_a,"actual A route matches surveyed segment sum")
	near(planner.plan(locations.base,"recovery").road_distance_m,18+Vector2(30,10).length()+Vector2(35,3).length(),"recovery spur joins interior of home road")
	var approach: Vector3=roads[5][0]
	var closed: Dictionary=planner.plan(approach,"B",false)
	var opened: Dictionary=planner.plan(approach,"B",true)
	check(opened.reachable and opened.road_distance_m+1<closed.road_distance_m,"actual cleared shortcut saves distance")
	check(has_flat_point(opened.road_points,roads[5][1]),"open actual shortcut traverses gate")
	check(not has_flat_point(closed.road_points,roads[5][1]),"closed actual shortcut avoids gate")
	assert_on_source_roads(opened.road_points,roads,"open shortcut to B")
	locations.cache=Vector3(-280,0,-380)
	planner.configure(roads,locations)
	var cache: Dictionary=planner.plan(locations.base,"cache",false)
	check(cache.road_reachable,"arbitrary cache gets a projected road exit")
	check(cache.entry_point!=null and cache.exit_point!=null,"arbitrary cache includes access metadata")

func _test_fuel_against_simulation()->void:
	var planner=make_planner([[Vector3.ZERO,Vector3(600,0,0)]],{"target":Vector3(600,0,16)})
	var route: Dictionary=planner.plan(Vector3(0,0,24),"target")
	var budget: Dictionary=planner.estimate(route,false)
	check(budget.fuel_estimate_available and not budget.guarantees_return,"fuel range available without return guarantee")
	near(budget.road_minutes_min,600.0/12/60,"fast road driving minutes")
	near(budget.road_minutes_max,600.0/8/60,"slow road driving minutes")
	near(budget.access_minutes,40.0/4/60,"known access uses conservative 4m/s")
	for g3 in [false,true]:
		var estimate: Dictionary=planner.estimate(route,g3)
		for speed in [8.0,12.0]:
			var sim=LegacyFixture.new_sim()
			sim.state.upgrades.G3=g3
			sim.state.upgrades.workshop=g3
			var initial_fuel: float=sim.state.fuel
			sim.tick(600.0/speed,{"driving":true,"speed_ratio":speed/14.0})
			sim.tick(40.0/4.0,{"driving":true,"speed_ratio":4.0/14.0})
			var expected: float=estimate.fuel_min if speed==12.0 else estimate.fuel_max
			near(initial_fuel-float(sim.state.fuel),expected,"budget reconciles with simulation at %.0fm/s G3=%s"%[speed,g3],0.0001)
	near(planner.estimate(route,true).fuel_min,budget.fuel_min*0.85,"G3 reduces lower bound by 15%",0.0001)
	near(planner.estimate(route,true).fuel_max,budget.fuel_max*0.85,"G3 reduces upper bound by 15%",0.0001)
	check(str(budget.assumptions).contains("不保证") and str(budget.assumptions).contains("供暖"),"assumptions state uncertainty and excluded heating cost")
