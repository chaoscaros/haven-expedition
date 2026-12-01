extends SceneTree
## Headless HUD interaction/layout checks. No main scene, save writes, or GPU capture.
const HUD = preload("res://scripts/hud.gd")
const WORLD = preload("res://scripts/world.gd")
const PLANNER = preload("res://scripts/route_planner.gd")
const WEATHER = preload("res://scripts/weather_model.gd")
var hud
var checks := 0
var failures: Array[String] = []
var navigation_events: Array = []
var locations := {
	"base":Vector3.ZERO,"A":Vector3(-450,22,-600),
	"B":Vector3(650,39,-900),"C":Vector3(150,54,-1600),
	"recovery":Vector3(-65,0,25),"cache":Vector3(-280,12,-340),
	"winch":Vector3(565,32.5,-737.5)
}
var site_states := {
	"A":{"prepared":false,"unique_taken":false,"remaining":{"S":120,"M":12,"E":8,"P":19,"F":14}},
	"B":{"prepared":true,"unique_taken":false,"remaining":{"S":20}},
	"C":{"prepared":true,"unique_taken":true,"remaining":{}},
	"recovery":{"remaining":{"S":6,"F":5}},
	"cache":{"remaining":{"M":2,"P":4}}
}
var roads: Array = []

func _initialize()->void:
	call_deferred("_run")

func _run()->void:
	Engine.max_fps=0
	var world = WORLD.new()
	world._make_roads()
	roads=world._roads.duplicate(true)
	world.free()
	hud=HUD.new()
	root.add_child(hud)
	hud.setup()
	hud.action.connect(func(command:String,payload:Variant):
		if command=="navigate": navigation_events.append(payload))
	# Deliberately use unscaled logical sizes as the stricter layout case.
	root.content_scale_size=Vector2i.ZERO
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_DISABLED
	root.size=Vector2i(1280,720)
	await settle()
	hud.show_map(locations,Vector3(3,80,4),Vector3(6,0,18),roads,site_states,"",false)
	await settle()
	_test_roads()
	_test_states()
	await _test_interaction()
	await _test_layout(Vector2i(1280,720))
	await _test_layout(Vector2i(1280,800))
	await _test_compatibility_and_reopen()
	await _test_trip_and_forecast()
	hud.queue_free()
	await settle()
	print("EXPEDITION_MAP_TEST "+JSON.stringify({"checks":checks,"passed":checks-failures.size(),"failures":failures,"headless":true,"native_visual_review":false}))
	quit(0 if failures.is_empty() else 1)

func settle()->void:
	for ignored in range(5): await process_frame

func _test_trip_and_forecast()->void:
	var planner=PLANNER.new()
	planner.configure(roads,locations)
	var info:Dictionary={"fuel":0.5,"forecast":"暴风雪 −16°C · 1:50 后风雪减弱。金线从工程车出发；选择地点后确认。"}
	for key in ["base","A","B","C","recovery","cache"]:
		var route:Dictionary=planner.plan(locations.A,key,false)
		info[key]={"route":route,"estimate":planner.estimate(route,false)}
	hud.show_map(locations,locations.A,locations.A,roads,site_states,"base",false,info)
	await settle()
	check(hud.map_view.detail.text.contains("从工程车出发"),"trip origin identifies truck, not player")
	check(hud.map_view.detail.text.contains("不保证续航"),"route visibly explains estimate limitations")
	check(hud.map_view.detail.text.contains("燃料偏低"),"low fuel warning compares available stock to estimate")
	check(hud.map_view.plot.route_points.size()>1,"actual planned route is drawn")
	check(hud.map_view.plot.planned_route,"route mode prevents fallback invented straight connector")
	for key in ["base","A","B","C","recovery","cache"]:
		hud.map_view.select_destination(key)
		await settle()
		var scroll:Control=hud.modal_rows.get_parent()
		check(hud.map_view.get_global_rect().end.y<=scroll.get_global_rect().end.y+1,"planned details and confirm fit viewport for "+key)
		if key=="cache":
			check(hud.map_view.detail.text.contains("无法估算"),"unknown cache does not invent total fuel")
	check(hud.modal_text.text==info.forecast,"map includes weather snapshot")
	hud.close_panel()
	hud.show_forecast(WEATHER.sample(300),"屋顶避风 · 仍会失温",true)
	await settle()
	check(hud.forecast_panel.visible,"forecast visible in gameplay")
	check(hud.forecast_label.text.contains("1:00"),"forecast countdown formatted as minutes and seconds")
	check(hud.forecast_label.text.contains("仍会失温"),"shelter never promises warmth immunity")
	check(hud.forecast_panel.size.y<=76,"forecast fits two-line card")
	hud.show_panel("pause","暂停","",[])
	check(not hud.forecast_panel.visible,"opening menu immediately hides weather card")

func check(value:bool,message:String)->void:
	checks+=1
	if not value:
		failures.append(message)
		push_error("MAP_TEST: "+message)

func _test_roads()->void:
	var plot = hud.map_view.plot
	var projected: Array = plot.projected_roads()
	check(roads.size()==6,"test reads all six current world road polylines")
	check(projected.size()==roads.size(),"map preserves road count, with no invented radial links")
	for i in range(roads.size()):
		check(projected[i].size()==roads[i].size(),"road %d preserves every bend"%i)
		for j in range(roads[i].size()):
			check(projected[i][j].is_equal_approx(plot.to_map(roads[i][j])),"road %d point %d projects actual world coordinates"%[i,j])
	var origin: Vector2=plot.to_map(Vector3.ZERO)
	check(is_equal_approx(origin.distance_to(plot.to_map(Vector3(100,0,0))),origin.distance_to(plot.to_map(Vector3(0,0,100)))),"map preserves equal X/Z distance scale")
	for key in locations:
		check(plot.plot_rect().has_point(plot.to_map(locations[key])),"map bounds include "+key)
	check(is_equal_approx(hud.map_view.distance_to_target("base"),5.0),"straight distance is horizontal, not terrain elevation or route length")
	var snapshot_point: Vector3=hud.map_view.roads[0][0]
	var original_point: Vector3=roads[0][0]
	roads[0][0]=Vector3(999,0,999)
	check(hud.map_view.roads[0][0]==snapshot_point,"map keeps a stable road snapshot")
	roads[0][0]=original_point

func _test_states()->void:
	check(hud.get_map_target_status("A").contains("核心设备：待拆卸"),"A intact core state uses explicit words")
	check(hud.get_map_target_status("B").contains("核心设备：待装车"),"prepared core awaits loading")
	check(hud.get_map_target_status("C").contains("核心设备：已搬走"),"unique_taken overrides prepared")
	check(hud.get_map_target_status("C").contains("剩余物资：已取空"),"empty stock is explicit")
	for expected in ["废金属 120","机械件 12","电气件 8","建材包 19","燃料 14"]:
		check(hud.get_map_target_status("A").contains(expected),"remaining quantities include "+expected)
	check(hud.get_map_target_status("recovery").contains("燃料 5"),"recovery stock appears")
	check(hud.get_map_target_status("cache").contains("机械件 2"),"cache stock appears")
	check(hud.map_view.destination_buttons.size()==6,"all six available destinations have buttons")
	check(not hud.map_view.destination_buttons.has("winch"),"winch is not a destination")
	check(hud.map_view.shortcut_status.text.contains("未清理"),"shortcut closed status is textual")
	check(hud.map_view.confirm.disabled,"navigation confirmation is disabled before selection")
	check(hud.map_view.plot.hit_destination(hud.map_view.plot.to_map(locations.winch))=="","shortcut marker cannot be selected")

func click_at(position:Vector2)->void:
	for pressed in [true,false]:
		var event := InputEventMouseButton.new()
		event.position=position
		event.global_position=position
		event.button_index=MOUSE_BUTTON_LEFT
		event.pressed=pressed
		root.push_input(event,true)
	await settle()

func press_key(key:Key)->void:
	for pressed in [true,false]:
		var event := InputEventKey.new()
		event.keycode=key
		event.physical_keycode=key
		event.pressed=pressed
		root.push_input(event,true)
	await settle()

func _test_interaction()->void:
	var view = hud.map_view
	check(root.gui_get_focus_owner()==view.destination_buttons.base,"opening map focuses first destination")
	var point: Vector2=view.plot.get_global_transform_with_canvas()*view.plot.to_map(locations.B)
	await click_at(point)
	check(hud.get_map_selected_target()=="B","real GUI marker click selects destination")
	check(navigation_events.is_empty(),"marker selection does not issue navigation")
	check(view.destination_buttons.B.button_pressed,"selected destination has active button state")
	check(view.destination_buttons.B.text.begins_with("选中 "),"selected state includes text, not color alone")
	check(view.detail.text.contains("直线距离") and view.detail.text.contains("非规划路线"),"distance clearly disclaims route planning")
	check(view.plot.selected_target=="B","plot selection follows list selection")
	view.destination_buttons.A.grab_focus()
	await press_key(KEY_ENTER)
	check(hud.get_map_selected_target()=="A","keyboard Enter selects focused destination")
	check(navigation_events.is_empty(),"keyboard selection also awaits confirmation")
	await press_key(KEY_TAB)
	check(root.gui_get_focus_owner()==view.destination_buttons.B,"Tab reaches next destination")
	await press_key(KEY_SPACE)
	check(hud.get_map_selected_target()=="B","keyboard Space selects next destination")
	await press_key(KEY_DOWN)
	check(root.gui_get_focus_owner()==view.destination_buttons.C,"Down arrow reaches next destination")
	view.confirm.grab_focus()
	await press_key(KEY_ENTER)
	check(navigation_events==["B"],"keyboard confirm emits one navigate with selected site key")
	check(view.is_visible_in_tree(),"HUD delegates closing to root after navigation")
	check(hud.blocks_world_pointer(point),"map modal still blocks world pointer")

func inside(outer:Rect2,inner:Rect2)->bool:
	return outer.grow(1).encloses(inner)

func _test_layout(dimensions:Vector2i)->void:
	root.size=dimensions
	hud.show_map(locations,Vector3(3,80,4),Vector3(6,0,18),roads,site_states,"A",false)
	await settle()
	var view = hud.map_view
	var viewport_rect := Rect2(Vector2.ZERO,Vector2(dimensions))
	var modal_rect: Rect2=hud.modal.get_global_rect()
	var scroll: ScrollContainer=hud.modal_rows.get_parent()
	var scroll_rect: Rect2=scroll.get_global_rect()
	check(inside(viewport_rect,modal_rect),"%s modal fits viewport"%dimensions)
	check(inside(scroll_rect,view.get_global_rect()),"%s complete map fits modal scroll viewport"%dimensions)
	check(inside(scroll_rect,view.confirm.get_global_rect()),"%s confirmation visible without scrolling"%dimensions)
	check(inside(scroll_rect,view.detail.get_global_rect()),"%s full stock detail fits"%dimensions)
	check(view.plot.size.x>=420 and view.plot.size.y>=350,"%s plot retains legible area"%dimensions)
	check(view.confirm.size.y>=44,"%s confirm target is at least 44px"%dimensions)
	for key in view.destination_buttons:
		var button: Button=view.destination_buttons[key]
		check(button.size.y>=44 and button.size.x>=44,"%s %s button minimum hit area"%[dimensions,key])
		check(inside(scroll_rect,button.get_global_rect()),"%s %s button fits"%[dimensions,key])
		check(button.focus_mode==Control.FOCUS_ALL,"%s %s is keyboard reachable"%[dimensions,key])
		var focus: StyleBoxFlat=button.get_theme_stylebox("focus")
		check(focus.border_width_left>=2 and focus.border_color.a>0.9,"%s %s has visible focus ring"%[dimensions,key])
	print("MAP_LAYOUT "+JSON.stringify({"size":str(dimensions),"modal":str(modal_rect),"scroll":str(scroll_rect),"map":str(view.get_global_rect()),"plot":str(view.plot.size),"detail_lines":view.detail.get_line_count()}))

func _test_compatibility_and_reopen()->void:
	var original_view_id: int=hud.map_view.get_instance_id()
	hud.show_map({"base":Vector3.ZERO,"A":locations.A},Vector3.ZERO,Vector3.ONE)
	await settle()
	check(hud.map_view.plot.projected_roads().is_empty(),"legacy three-argument call draws no fabricated roads")
	check(hud.map_view.destination_buttons.size()==2,"legacy call lists only available destinations")
	check(hud.map_view.core_status("A")=="状态未提供","absent site data does not invent completion status")
	check(hud.map_view.confirm.disabled,"legacy call starts without selection")
	var old_states := {"A":{"unique_taken":false,"remaining":{}},"B":{"prepared":false,"unique_taken":true,"remaining":{}}}
	hud.show_map(locations,Vector3.ZERO,Vector3.ONE,roads,old_states,"B",true)
	await settle()
	check(hud.map_view.core_status("A")=="待拆卸","old saves missing prepared default to false")
	check(hud.map_view.core_status("B")=="已搬走","taken core wins even when prepared is false")
	check(hud.map_view.shortcut_status.text.contains("已清理"),"shortcut cleared text updates")
	check(root.gui_get_focus_owner()==hud.map_view.destination_buttons.B,"existing navigation target is focused on reopen")
	check(hud.get_map_selected_target()=="B","current target restored")
	for i in range(3):
		hud.show_panel("inventory","背包","测试",[{"text":"占位"}])
		await settle()
		check(not hud.map_view.is_visible_in_tree(),"map hidden in other modal %d"%i)
		hud.show_map(locations,Vector3.ZERO,Vector3.ONE,roads,site_states,"C",false)
		await settle()
		check(hud.map_view.get_instance_id()==original_view_id,"reopen reuses one map instance %d"%i)
		check(hud.map_view.destination_list.get_child_count()==6,"reopen has no duplicate destination buttons %d"%i)
	var before: int=navigation_events.size()
	hud.map_view.confirm.grab_focus()
	await press_key(KEY_ENTER)
	check(navigation_events.size()==before+1 and navigation_events.back()=="C","reopening does not duplicate action connections")
	hud.show_map(locations,Vector3.ZERO,Vector3.ONE,roads,site_states,"winch",false)
	await settle()
	check(hud.get_map_selected_target()=="" and hud.map_view.confirm.disabled,"invalid navigation target is rejected")
	hud.close_panel()
	await settle()
	check(not hud.map_view.is_visible_in_tree(),"closing modal hides map")
