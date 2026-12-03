extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Production HUD + real simulation data, headless GUI event routing, no world/save writes.
## Bounds checks are not a substitute for the parent's native art/readability review.
const HUD=preload("res://scripts/hud.gd")
const SIMULATION=preload("res://scripts/simulation.gd")
const WEATHER=preload("res://scripts/weather_model.gd")
const KEYS=["health","warmth","food","water","energy"]
const TITLES={"health":"生命","warmth":"体温","food":"食物","water":"饮水","energy":"体力"}
var hud
var sim
var pointer_sink
var release_button: Button
var action_events: Array=[]
var checks := 0
var failures: Array[String]=[]
var layout_samples: Array=[]

class WorldPointerSink extends Node:
	var motions: Array[Vector2]=[]
	var clicks := 0
	func _unhandled_input(event:InputEvent)->void:
		if event is InputEventMouseMotion: motions.append(event.position)
		elif event is InputEventMouseButton: clicks+=1

func _initialize()->void:
	call_deferred("_run")

func _run()->void:
	Engine.max_fps=0
	root.size=Vector2i(1280,720)
	sim=LegacyFixture.new_sim()
	hud=HUD.new()
	root.add_child(hud)
	hud.setup()
	hud.set_world_context(false,4.0,true,0.0)
	hud.set_process(false) # Advance explicit frames below, without wall-clock timing assumptions.
	hud.action.connect(func(command:String,payload:Variant):action_events.append([command,payload]))
	pointer_sink=WorldPointerSink.new()
	root.add_child(pointer_sink)
	await settle()
	check(hud.vitals.KEYS==KEYS,"production vitals include all five survival keys")
	for key in KEYS:
		check(hud.vitals.exact_labels.has(key),key+" has an actual exact-value label")
	for button in hud.root.find_children("*","Button",true,false):
		if button.text.contains("释放鼠标"):
			release_button=button
			break
	check(release_button!=null,"production pause/release button remains present")
	test_real_values()
	test_animation_and_pause()
	for dimensions in [Vector2i(1280,720),Vector2i(1280,800)]:
		await test_layout_states(dimensions)
		await test_modal_feedback(dimensions)
	await test_pointer_routing()
	await finish()

func settle()->void:
	for ignored in range(4): await process_frame

func check(condition:bool,message:String)->void:
	checks+=1
	if not condition:
		failures.append(message)
		push_error("SURVIVAL_HUD: "+message)

func near(actual:float,expected:float,message:String,tolerance:float=0.0001)->void:
	check(absf(actual-expected)<=tolerance,"%s (%.5f vs %.5f)"%[message,actual,expected])

func readout(key:String)->Dictionary:
	var actual_label:String=hud.vitals.exact_labels[key].text
	return {"key":key,"title":hud.vitals.TITLES[key],"value":hud.vitals.values[key],"display_value":hud.vitals.display_values[key],
		"number_text":actual_label.get_slice("     ",1).get_slice("/",0).strip_edges(),"label_text":actual_label,
		"status_text":hud.vitals.WARNINGS[key] if hud.vitals.values[key]<25 else ""}

func refresh(delta:float=0.016)->void:
	hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),delta)

func set_stats(values:Array)->void:
	for i in range(KEYS.size()): sim.state.stats[KEYS[i]]=float(values[i])

func test_real_values()->void:
	set_stats([91,63,45,82,36])
	var before: Dictionary=sim.state.duplicate(true)
	refresh(0)
	for key in KEYS:
		var current := readout(key)
		check(current.key==key and current.title==TITLES[key],key+" icon identifier and title map to the right simulation stat")
		near(current.value,float(sim.state.stats[key]),key+" actual value comes directly from simulation")
		check(is_equal_approx(float(current.number_text),snappedf(float(sim.state.stats[key]),.1)),key+" detailed number matches actual value")
	check(sim.state==before,"HUD refresh never mutates simulation")
	# Advance the production simulation, including fractional consumption, then redraw.
	sim.tick(30.0,{"at_base":false,"cold_rate":7.0})
	refresh()
	for key in KEYS:
		var current := readout(key)
		near(current.value,float(sim.state.stats[key]),key+" follows actual post-tick state")
		check(is_equal_approx(float(current.number_text),snappedf(float(sim.state.stats[key]),.1)),key+" precise fraction comes from actual state, not animated arc")
	set_stats([19,8,0,12,4])
	sim.state.fuel=5.0
	refresh()
	for key in KEYS:
		var current := readout(key)
		check(not str(current.status_text).is_empty() and str(current.label_text).contains(TITLES[key]),key+" low state has explicit text while retaining its title")
		check(str(current.label_text).contains(str(current.status_text)),key+" danger text is part of the visible label")
	check(hud.stat_labels.vehicle.text.contains("偏低") and hud.stat_labels.vehicle.text.contains("5.0"),"low vehicle fuel is textual and numeric")
	near(hud.fuel_meter.value,5.0,"vehicle fuel meter uses actual fuel")
	check(hud.stat_labels.cargo.text.contains("3.0 / 120"),"cargo still includes simulation tool reserve and capacity")

func test_animation_and_pause()->void:
	hud.show_build(false)
	hud.close_panel()
	sim.state.stats.health=90.0
	refresh(0)
	sim.state.stats.health=10.0
	refresh(0.016)
	var start := readout("health")
	check(float(start.number_text)==10.0 and float(start.value)==10.0,"numeric damage appears immediately")
	check(float(start.display_value)>10.0 and float(start.display_value)<=90.0,"only arc retains prior value for smoothing")
	var state_before: Dictionary=sim.state.duplicate(true)
	hud._process(0.04)
	var advanced := readout("health")
	check(float(advanced.display_value)<float(start.display_value) and float(advanced.display_value)>=10.0,"arc moves toward target without overshoot")
	hud.show_panel("pause","旅程已暂停","关闭菜单后继续探索。",[{"label":"继续探索","command":"close"}])
	var frozen := float(readout("health").display_value)
	hud._process(0.5)
	near(readout("health").display_value,frozen,"modal propagates paused animation policy")
	hud.close_panel()
	hud.show_build(true,"地板",0)
	hud._process(0.5)
	near(readout("health").display_value,frozen,"building mode also freezes gauge animation")
	hud.show_build(false)
	for ignored in range(30): hud._process(0.04)
	var settled := readout("health")
	check(float(settled.display_value)>=10.0 and float(settled.display_value)<frozen,"arc resumes and converges after pause")
	check(float(settled.number_text)==10.0 and float(settled.value)==10.0,"animation cannot invent a displayed gameplay value")
	check(sim.state==state_before,"HUD animation and modal/build transitions do not change simulation")
	# Healing must preserve the same immediate-number / bounded-arc contract.
	sim.state.stats.health=77.0
	refresh(0.016)
	var healed := readout("health")
	check(float(healed.number_text)==77.0 and float(healed.display_value)<77.0,"healing text updates before its cosmetic arc")
	hud._process(0.04)
	check(float(readout("health").display_value)<=77.0,"healing arc cannot overshoot")

func in_view(control:Control,dimensions:Vector2i)->bool:
	return Rect2(Vector2.ZERO,hud.root.size).grow(1).encloses(control.get_global_rect())

func essential_bounds(dimensions:Vector2i,label:String)->void:
	var outside: Array[String]=[]
	var controls: Array=[hud.vitals,hud.vehicle_panel,hud.objective,hud.compass,hud.status,hud.hint,hud.forecast_panel,hud.forecast_label,hud.modal,hud.modal_close,hud.building_bar,hud.building_label]
	if release_button!=null: controls.append(release_button)
	controls.append(hud.vitals.details_button)
	controls.append(hud.vitals.details_panel)
	for control in controls:
		if control.is_visible_in_tree() and not in_view(control,dimensions): outside.append(str(control.name))
	check(outside.is_empty(),"%s %s important HUD controls fit screen: %s"%[dimensions,label,str(outside)])
	layout_samples.append({"viewport":str(dimensions),"state":label,"outside":outside,"vitals":str(hud.vitals.get_global_rect())})

func test_layout_states(dimensions:Vector2i)->void:
	root.size=dimensions
	hud.show_build(false)
	hud.close_panel()
	hud.compass.text="归途 / 山坡维修站"
	hud.status.text="冷锋逼近 −11°C · 风速 10m/s | 距家 1100m"
	hud.set_objective("机床已运回，在基地选择位置建立精密工坊。")
	set_stats([91,63,45,82,36])
	sim.state.fuel=42.0
	refresh(0)
	hud.show_forecast(WEATHER.sample(420),"开放地带",true)
	await settle()
	check(hud.vitals.is_visible_in_tree() and not hud.vehicle_panel.is_visible_in_tree(),"%s walking shows survival while vehicle instruments stay hidden"%dimensions)
	essential_bounds(dimensions,"normal")
	hud.toggle_vitals_details()
	await settle()
	var overlap := false
	for i in range(KEYS.size()-1):
		if hud.vitals.exact_labels[KEYS[i]].get_global_rect().intersects(hud.vitals.exact_labels[KEYS[i+1]].get_global_rect()): overlap=true
	check(not overlap,"%s five detailed labels have separate readable bounds"%dimensions)
	hud.vitals.collapse_details()
	set_stats([19,8,0,12,4])
	refresh(0)
	await settle()
	essential_bounds(dimensions,"low")
	hud.show_panel("inventory","背包与随车行装","测试菜单：真实 HUD 的暂停与关闭流程。",[{"text":"材料、燃料与设备详情"},{"label":"关闭","command":"close"}])
	await settle()
	check(not hud.vitals.is_visible_in_tree() and not hud.vehicle_panel.is_visible_in_tree(),"%s menu hides world readouts instead of crowding content"%dimensions)
	essential_bounds(dimensions,"menu")
	hud.close_panel()
	hud.show_build(true,"地板",0)
	await settle()
	check(not hud.vitals.is_visible_in_tree() and hud.building_bar.is_visible_in_tree(),"%s building tools replace survival overlay"%dimensions)
	essential_bounds(dimensions,"building")
	if release_button!=null: check(release_button.is_visible_in_tree() and in_view(release_button,dimensions),"%s emergency release remains available in building mode"%dimensions)
	hud.show_build(false)
	await settle()
	check(hud.vitals.is_visible_in_tree(),"%s survival HUD returns after leaving building mode"%dimensions)

func motion(point:Vector2)->void:
	var event := InputEventMouseMotion.new()
	event.position=point
	event.global_position=point
	event.relative=Vector2(3,0)
	root.push_input(event,true)

func click(point:Vector2)->void:
	for pressed in [true,false]:
		var event := InputEventMouseButton.new()
		event.position=point
		event.global_position=point
		event.button_index=MOUSE_BUTTON_LEFT
		event.pressed=pressed
		root.push_input(event,true)

func test_modal_feedback(dimensions:Vector2i)->void:
	root.size=dimensions
	hud.show_build(false)
	var rows:Array=[]
	for i in range(18):rows.append({"label":"整备操作 %d"%i,"command":"audit_action","payload":i})
	hud.show_panel("base","养护站 / 整备","操作结果应在菜单中可见，长列表仍能滚动。",rows)
	var notice="材料不足：机械件还差 2。\n请先把回收设备和货物卸入基地库存。"
	hud.toast(notice)
	await settle()
	check(hud.modal_notice.is_visible_in_tree() and hud.modal_notice.text==notice,"%s modal action feedback is visible with full text"%dimensions)
	check(hud.modal.is_ancestor_of(hud.modal_notice),"feedback draws inside the opaque modal")
	check(not hud.message.is_visible_in_tree(),"world toast is hidden instead of showing through the modal")
	check(hud.modal.get_global_rect().encloses(hud.modal_notice.get_global_rect()) and in_view(hud.modal_notice,dimensions),"%s multiline feedback fits inside modal and viewport"%dimensions)
	var scroll:ScrollContainer=hud.base_view.service_scroll
	check(scroll.get_global_rect().end.y<=hud.modal_notice.get_global_rect().position.y,"feedback reserves layout space below the list")
	check(scroll.get_v_scroll_bar().max_value>scroll.size.y,"long action list remains scrollable")
	var before:int=action_events.size()
	var first_action:Button
	for candidate in hud.modal_rows.find_children("*","Button",true,false):
		if candidate.text=="整备操作 0":first_action=candidate;break
	check(first_action!=null,"base action is reachable inside nested card layout")
	if first_action!=null:click(first_action.get_global_rect().get_center())
	await settle()
	check(action_events.size()==before+1 and action_events.back()==["audit_action",0],"feedback does not block real menu clicks")
	var remaining:float=hud.toast_time
	hud.close_panel()
	check(hud.message.is_visible_in_tree() and hud.message.text==notice and not hud.modal_notice.is_visible_in_tree(),"closing menu returns the active notice to world HUD")
	near(hud.toast_time,remaining,"changing notice location does not restart its lifetime")
	hud.show_panel("inventory","行装与车辆","",[])
	check(hud.modal_notice.is_visible_in_tree(),"opening another panel preserves current feedback")
	hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),5.0)
	check(not hud.message.is_visible_in_tree() and not hud.modal_notice.is_visible_in_tree() and hud.message.text.is_empty(),"expired feedback disappears in both contexts")
	hud.toast("待清除")
	hud.clear_toast()
	check(hud.toast_time==0 and not hud.modal_notice.visible and hud.modal_notice.text.is_empty(),"explicit clear removes both notice presentations")
	hud.close_panel()

func test_pointer_routing()->void:
	hud.close_panel()
	hud.show_build(false)
	await settle()
	for key in KEYS:
		var center: Vector2=hud.vitals.global_position+(Vector2(44,56) if key=="health" else Vector2(220,17+(KEYS.find(key)-1)*26.5))
		check(not hud.blocks_world_pointer(center),key+" readout does not block world-pointer policy")
		var before: int=pointer_sink.motions.size()
		motion(center)
		check(pointer_sink.motions.size()==before+1,key+" motion reaches actual unhandled world-input phase")
	var fuel_center: Vector2=hud.fuel_meter.get_global_rect().get_center()
	var count_before: int=pointer_sink.motions.size()
	motion(fuel_center)
	check(not hud.blocks_world_pointer(fuel_center) and pointer_sink.motions.size()==count_before+1,"passive vehicle fuel meter does not consume world pointer")
	if release_button!=null:
		var center: Vector2=release_button.get_global_rect().get_center()
		check(hud.blocks_world_pointer(center),"release button retains interactive pointer blocking")
		var before: int=action_events.size()
		click(center)
		await settle()
		check(action_events.size()==before+1 and action_events.back()[0]=="mouse_release","real GUI click invokes exactly one mouse_release action")

func finish()->void:
	if is_instance_valid(hud): hud.queue_free()
	if is_instance_valid(pointer_sink): pointer_sink.queue_free()
	await process_frame
	print("SURVIVAL_HUD_TEST "+JSON.stringify({"checks":checks,"passed":checks-failures.size(),"failures":failures,"layouts":layout_samples,"headless":true,"native_visual_review":false,"main_pointer_policy_covered_by":"remote_camera_test.gd"}))
	quit(0 if failures.is_empty() else 1)
