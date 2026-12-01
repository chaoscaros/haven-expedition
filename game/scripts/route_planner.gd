extends RefCounted
class_name ExpeditionRoutePlanner
## Geometry-only planning on the surveyed road polylines, with no scene/save access.
## Distances are horizontal XZ metres, not terrain-conforming travel guarantees.
## plan.points includes short access legs only when BOTH ends are <=40m from a road.
## road_points always contains only the graph path; unknown access is never fabricated.

const JOIN_EPSILON := 0.002
const HEIGHT_JOIN_TOLERANCE := 2.0
const ACCESS_LIMIT_M := 40.0
const ROAD_SPEED_MIN := 8.0
const ROAD_SPEED_MAX := 12.0
const ACCESS_SPEED := 4.0
const SPEED_RATIO_DENOMINATOR := 14.0
const ASSUMPTIONS := "按道路平面距离估算；道路 8–12 m/s，近路接近段 4 m/s；驾驶油耗每分钟 4+2×(速度/14)，G3×0.85。未计坡度、损伤、绕障、停车、装卸或供暖；不保证燃料足够返航。"

var _locations: Dictionary = {}
var _segments: Array[Dictionary] = []
var _splits: Array = []
var _gated_roads: Array[int] = []

func configure(roads:Array,locations:Dictionary)->void:
	_locations=locations.duplicate(true)
	_segments.clear()
	_splits.clear()
	_gated_roads.clear()
	for road_index in range(roads.size()):
		var road: Variant=roads[road_index]
		if not (road is Array or road is PackedVector3Array): continue
		var gated := _contains_gate_inside(road)
		if gated: _gated_roads.append(road_index)
		for j in range(road.size()-1):
			if not _valid_point(road[j]) or not _valid_point(road[j+1]): continue
			var a: Vector3=road[j]
			var b: Vector3=road[j+1]
			if _flat(a).distance_to(_flat(b))<=JOIN_EPSILON: continue
			_segments.append({"a":a,"b":b,"gated":gated,"road":road_index})
			_splits.append([0.0,1.0])
	# Pairwise intersections also split T-junctions and collinear overlaps.
	# This small surveyed network does not need a spatial index or engine NavigationServer.
	for i in range(_segments.size()):
		for j in range(i+1,_segments.size()):
			_split_intersections(i,j)

func plan(from:Vector3,to_key:String,winch_cleared:bool=false)->Dictionary:
	var result := _empty_plan()
	if not _valid_point(from):
		result.reason="起点坐标无效。"
		return result
	if not _valid_point(_locations.get(to_key)):
		result.reason="目的地不存在或坐标无效。"
		return result
	var destination: Vector3=_locations[to_key]
	if _flat(from).distance_to(_flat(destination))<=JOIN_EPSILON:
		result.reachable=true
		result.road_reachable=true
		result.uncertain=false
		result.start_access_known=true
		result.end_access_known=true
		result.entry_point=from
		result.exit_point=destination
		result.points.assign([from])
		result.road_points.assign([from])
		result.reason="已在目的地。"
		return result
	var start := _nearest_projection(from,winch_cleared)
	var finish := _nearest_projection(destination,winch_cleared)
	if start.is_empty() or finish.is_empty():
		result.reason="没有可用道路。"
		return result
	result.entry_point=start.point
	result.exit_point=finish.point
	result.start_access_m=start.distance
	result.end_access_m=finish.distance
	result.offroad_distance_m=start.distance+finish.distance
	result.start_access_known=float(start.distance)<=ACCESS_LIMIT_M+JOIN_EPSILON
	result.end_access_known=float(finish.distance)<=ACCESS_LIMIT_M+JOIN_EPSILON
	if not result.start_access_known: result.unknown_access_distance_m+=start.distance
	if not result.end_access_known: result.unknown_access_distance_m+=finish.distance
	var graph := _make_graph(start,finish,winch_cleared)
	var route := _shortest_path(graph.nodes,graph.edges,int(graph.start),int(graph.finish))
	if route.is_empty():
		result.reason="两端道路不连通；无法提供驾驶路线或燃料估算。"
		return result
	result.road_reachable=true
	result.road_distance_m=route.distance
	result.total_distance_m=route.distance+result.offroad_distance_m
	result.road_points.assign(route.points)
	result.points.assign(route.points)
	result.reachable=result.start_access_known and result.end_access_known
	result.uncertain=not result.reachable
	if result.reachable:
		if float(start.distance)>JOIN_EPSILON: result.points.push_front(from)
		if float(finish.distance)>JOIN_EPSILON: result.points.append(destination)
		result.reason="沿道路规划；短接近段按直线估算，实际通行仍需观察。"
	else:
		result.reason="离道路超过 40 m；仅提供道路入口与道路部分，接近段通行及总油耗未知。总距离含直线接近下界。"
	return result

func estimate(route:Dictionary,has_g3:bool=false)->Dictionary:
	var result := {
		"road_minutes_min":null,"road_minutes_max":null,
		"access_minutes":null,"total_minutes_min":null,"total_minutes_max":null,
		"fuel_min":null,"fuel_max":null,"fuel_estimate_available":false,
		"uncertain":true,"guarantees_return":false,"assumptions":ASSUMPTIONS,
		"reason":str(route.get("reason","未提供有效路线。"))
	}
	if not bool(route.get("road_reachable",false)): return result
	var road_m: Variant=route.get("road_distance_m")
	var access_m: Variant=route.get("offroad_distance_m")
	if not _valid_distance(road_m) or not _valid_distance(access_m): return result
	result.road_minutes_min=float(road_m)/ROAD_SPEED_MAX/60.0
	result.road_minutes_max=float(road_m)/ROAD_SPEED_MIN/60.0
	if not bool(route.get("reachable",false)) or bool(route.get("uncertain",true)) or float(access_m)>ACCESS_LIMIT_M*2.0+JOIN_EPSILON:
		return result
	result.access_minutes=float(access_m)/ACCESS_SPEED/60.0
	result.total_minutes_min=result.road_minutes_min+result.access_minutes
	result.total_minutes_max=result.road_minutes_max+result.access_minutes
	var multiplier := 0.85 if has_g3 else 1.0
	var access_fuel: float=result.access_minutes*_fuel_rate(ACCESS_SPEED)
	result.fuel_min=(result.road_minutes_min*_fuel_rate(ROAD_SPEED_MAX)+access_fuel)*multiplier
	result.fuel_max=(result.road_minutes_max*_fuel_rate(ROAD_SPEED_MIN)+access_fuel)*multiplier
	result.fuel_estimate_available=true
	result.uncertain=false
	result.reason="驾驶预算区间，不是返航保证；额外作业和供暖另耗燃料。"
	return result

func _empty_plan()->Dictionary:
	var points: Array[Vector3]=[]
	var road_points: Array[Vector3]=[]
	return {
		"reachable":false,"road_reachable":false,"uncertain":true,
		"road_distance_m":0.0,"offroad_distance_m":0.0,"total_distance_m":0.0,
		"points":points,"road_points":road_points,"reason":"",
		"entry_point":null,"exit_point":null,"start_access_m":0.0,"end_access_m":0.0,
		"start_access_known":false,"end_access_known":false,"unknown_access_distance_m":0.0,
		"distance_basis":"horizontal_xz"
	}

func _flat(point:Vector3)->Vector2:
	return Vector2(point.x,point.z)

func _valid_point(point:Variant)->bool:
	return point is Vector3 and point.is_finite()

func _valid_distance(value:Variant)->bool:
	return (value is float or value is int) and is_finite(float(value)) and float(value)>=0.0

func _fuel_rate(speed:float)->float:
	return 4.0+2.0*clampf(speed/SPEED_RATIO_DENOMINATOR,0.0,1.0)

func _project(point:Vector3,a:Vector3,b:Vector3)->Dictionary:
	var av := _flat(a)
	var delta := _flat(b)-av
	var t := clampf((_flat(point)-av).dot(delta)/delta.length_squared(),0.0,1.0)
	var projected := a.lerp(b,t)
	return {"t":t,"point":projected,"distance":_flat(point).distance_to(_flat(projected))}

func _contains_gate_inside(road:Variant)->bool:
	# The current world places "winch" INSIDE the optional final polyline; the
	# preceding road is the always-open recovery spur. Detect geometry, not index.
	if not _valid_point(_locations.get("winch")) or road.size()<2: return false
	var lengths: Array[float]=[]
	var total := 0.0
	for i in range(road.size()-1):
		var length := 0.0
		if _valid_point(road[i]) and _valid_point(road[i+1]):
			length=_flat(road[i]).distance_to(_flat(road[i+1]))
		lengths.append(length)
		total+=length
	var travelled := 0.0
	for i in range(lengths.size()):
		if lengths[i]<=JOIN_EPSILON: continue
		var projection := _project(_locations.winch,road[i],road[i+1])
		var along: float=travelled+lengths[i]*float(projection.t)
		if float(projection.distance)<=0.25 and along>JOIN_EPSILON and along<total-JOIN_EPSILON:
			return true
		travelled+=lengths[i]
	return false

func _split_intersections(i:int,j:int)->void:
	var first: Dictionary=_segments[i]
	var second: Dictionary=_segments[j]
	var a := _flat(first.a)
	var b := _flat(second.a)
	var r := _flat(first.b)-a
	var s := _flat(second.b)-b
	var cross := r.cross(s)
	if absf(cross)>0.000001:
		var t := (b-a).cross(s)/cross
		var u := (b-a).cross(r)/cross
		if t>=-0.000001 and t<=1.000001 and u>=-0.000001 and u<=1.000001:
			var p: Vector3=first.a.lerp(first.b,clampf(t,0,1))
			var q: Vector3=second.a.lerp(second.b,clampf(u,0,1))
			if absf(p.y-q.y)<=HEIGHT_JOIN_TOLERANCE:
				_splits[i].append(clampf(t,0,1))
				_splits[j].append(clampf(u,0,1))
		return
	# Collinear/near-collinear segments may overlap instead of sharing endpoints.
	for endpoint in [0.0,1.0]:
		var p: Vector3=first.a.lerp(first.b,endpoint)
		var projected := _project(p,second.a,second.b)
		if float(projected.distance)<=JOIN_EPSILON and absf(p.y-projected.point.y)<=HEIGHT_JOIN_TOLERANCE:
			_splits[i].append(endpoint)
			_splits[j].append(projected.t)
		var q: Vector3=second.a.lerp(second.b,endpoint)
		projected=_project(q,first.a,first.b)
		if float(projected.distance)<=JOIN_EPSILON and absf(q.y-projected.point.y)<=HEIGHT_JOIN_TOLERANCE:
			_splits[j].append(endpoint)
			_splits[i].append(projected.t)

func _nearest_projection(point:Vector3,winch_cleared:bool)->Dictionary:
	var best: Dictionary={}
	var best_distance := INF
	var best_height := INF
	for i in range(_segments.size()):
		var segment: Dictionary=_segments[i]
		if segment.gated and not winch_cleared: continue
		var projection := _project(point,segment.a,segment.b)
		var distance: float=projection.distance
		var height := absf(point.y-projection.point.y)
		if distance<best_distance-0.000001 or (is_equal_approx(distance,best_distance) and height<best_height):
			best=projection
			best.segment=i
			best_distance=distance
			best_height=height
	return best

func _make_graph(start:Dictionary,finish:Dictionary,winch_cleared:bool)->Dictionary:
	var nodes: Array[Vector3]=[]
	var edges: Array=[]
	var start_node := -1
	var finish_node := -1
	for i in range(_segments.size()):
		var segment: Dictionary=_segments[i]
		if segment.gated and not winch_cleared: continue
		var splits: Array=_splits[i].duplicate()
		if i==int(start.segment): splits.append(start.t)
		if i==int(finish.segment): splits.append(finish.t)
		splits.sort()
		var previous := -1
		for t in splits:
			var point: Vector3=segment.a.lerp(segment.b,float(t))
			var node := _node_index(nodes,edges,point)
			if i==int(start.segment) and absf(float(t)-float(start.t))<0.0000001: start_node=node
			if i==int(finish.segment) and absf(float(t)-float(finish.t))<0.0000001: finish_node=node
			if previous>=0 and previous!=node:
				var length := _flat(nodes[previous]).distance_to(_flat(nodes[node]))
				_connect(edges,previous,node,length)
			previous=node
	return {"nodes":nodes,"edges":edges,"start":start_node,"finish":finish_node}

func _node_index(nodes:Array[Vector3],edges:Array,point:Vector3)->int:
	for i in range(nodes.size()):
		if _flat(nodes[i]).distance_to(_flat(point))<=JOIN_EPSILON and absf(nodes[i].y-point.y)<=HEIGHT_JOIN_TOLERANCE:
			return i
	nodes.append(point)
	edges.append({})
	return nodes.size()-1

func _connect(edges:Array,a:int,b:int,length:float)->void:
	if not edges[a].has(b) or length<float(edges[a][b]):
		edges[a][b]=length
		edges[b][a]=length

func _shortest_path(nodes:Array[Vector3],edges:Array,start:int,finish:int)->Dictionary:
	if start<0 or finish<0: return {}
	var distances: Array[float]=[]
	var previous: Array[int]=[]
	var visited: Array[bool]=[]
	distances.resize(nodes.size())
	distances.fill(INF)
	previous.resize(nodes.size())
	previous.fill(-1)
	visited.resize(nodes.size())
	visited.fill(false)
	distances[start]=0.0
	for ignored in range(nodes.size()):
		var current := -1
		var nearest := INF
		for i in range(nodes.size()):
			if not visited[i] and distances[i]<nearest:
				current=i
				nearest=distances[i]
		if current<0: break
		if current==finish: break
		visited[current]=true
		for neighbor in edges[current]:
			var candidate: float=nearest+float(edges[current][neighbor])
			if candidate<distances[neighbor]:
				distances[neighbor]=candidate
				previous[neighbor]=current
	if not is_finite(distances[finish]): return {}
	var points: Array[Vector3]=[]
	var cursor := finish
	while cursor>=0:
		points.push_front(nodes[cursor])
		if cursor==start: break
		cursor=previous[cursor]
	return {"distance":distances[finish],"points":points}
