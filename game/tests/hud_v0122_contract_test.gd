extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Production HUD with the shipping canvas scaling, no native rendering.
## Tests methods and Viewport GUI input; main.gd owns actual I/J key routing.
const HUD=preload("res://scripts/hud.gd")
const SIM=preload("res://scripts/simulation.gd")
const WEATHER=preload("res://scripts/weather_model.gd")
var hud
var sim
var checks:=0
var failures:Array[String]=[]
var events:Array=[]
var layouts:Array=[]
class PointerSink extends Node:
	var motions:=0
	func _unhandled_input(event:InputEvent)->void:
		if event is InputEventMouseMotion:motions+=1
var sink:PointerSink
func _initialize()->void:run.call_deferred()
func check(ok:bool,title:String)->void:
	checks+=1
	if not ok:failures.append(title);printerr("HUD_CONTRACT_FAIL: ",title)
func settle()->void:
	for frame in 4:await process_frame
func inside(c:Control)->bool:
	return Rect2(Vector2.ZERO,hud.root.size).grow(1).encloses(c.get_global_rect())
func separate(a:Control,b:Control,title:String)->void:
	check(not a.get_global_rect().intersects(b.get_global_rect()),title)
func click(point:Vector2)->void:
	for pressed in [true,false]:
		var event:=InputEventMouseButton.new()
		event.button_index=MOUSE_BUTTON_LEFT;event.pressed=pressed
		event.position=point;event.global_position=point
		root.push_input(event,true)
func motion(point:Vector2)->void:
	var event:=InputEventMouseMotion.new()
	event.position=point;event.global_position=point;event.relative=Vector2(1,0)
	root.push_input(event,true)
func run()->void:
	# Do not disable the project's canvas_items/1440x810 content scaling.
	hud=HUD.new();root.add_child(hud);hud.setup();hud.set_process(false)
	sim=LegacyFixture.new_sim()
	sink=PointerSink.new();root.add_child(sink)
	hud.action.connect(func(command:String,payload:Variant):events.append([command,payload]))
	await settle()
	check(root.content_scale_mode==Window.CONTENT_SCALE_MODE_CANVAS_ITEMS,"shipping canvas scaling remains enabled")
	check(root.content_scale_size==Vector2i(1440,810),"shipping logical canvas remains 1440x810")
	check(not hud.has_method("_unhandled_key_input"),"HUD never installs duplicate global keyboard owner")
	check(hud.vitals.get_readout().primary=="health" and hud.vitals.get_readout().secondary_style=="thin_bars","single primary ring with secondary thin bars")
	for item in [["health",91.4],["warmth",63.5],["food",45.6],["water",82.7],["energy",36.8]]:sim.state.stats[item[0]]=item[1]
	var untouched:Dictionary=sim.state.duplicate(true)
	hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),0)
	for key in hud.vitals.KEYS:
		check(is_equal_approx(hud.vitals.values[key],sim.state.stats[key]),key+" receives exact simulation sample")
		check(str(hud.vitals.exact_labels[key].text).contains("%.1f"%sim.state.stats[key]),key+" exposes one decimal")
	check(sim.state==untouched,"HUD does not mutate simulation state")
	sim.tick(30.0,{"at_base":false,"cold_rate":7.0})
	hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),.016)
	for key in hud.vitals.KEYS:check(is_equal_approx(hud.vitals.values[key],sim.state.stats[key]),key+" follows actual simulation tick")
	hud.vitals.set_value("health",100,true)
	hud.vitals.set_value("health",72.4,false)
	check(hud.vitals.values.health==72.4 and hud.vitals.display_values.health==100,"precise value immediate while cosmetic arc follows")
	hud.show_panel("pause","已暂停","",[])
	hud._process(.1)
	check(hud.vitals.display_values.health==100,"modal pauses cosmetic interpolation")
	hud.close_panel();hud.show_build(true);hud._process(.1)
	check(hud.vitals.display_values.health==100,"building pauses cosmetic interpolation")
	hud.show_build(false);hud._process(.1)
	check(hud.vitals.display_values.health>72.4 and hud.vitals.display_values.health<100,"active interpolation does not overshoot")
	var health:float=hud.vitals.values.health
	hud.vitals.set_value("health",NAN);hud.vitals.set_value("health",INF)
	check(hud.vitals.values.health==health,"invalid values rejected")
	hud.vitals.set_value("health",-5,true);check(hud.vitals.values.health==0,"negative value clamps")
	hud.vitals.set_value("health",105,true);check(hud.vitals.values.health==100,"large value clamps")
	var full_objective:="前往近镇仓库 A，带回绞盘卷筒并安装 G1。远行前检查燃料，回家后卸下设备。目标说明可以很长；两行摘要不得删除后面的操作条件。这段文字应完整保留在任务详情里，并允许滚动阅读全部内容。"
	for dimensions in [Vector2i(1280,720),Vector2i(1920,1080)]:
		root.size=dimensions
		hud.close_panel();hud.show_build(false)
		hud.compass.text="山坡维修站"
		hud.status.text="冷锋逼近  −11°C  ·  风 10m/s"
		hud.navigation.text="B 维修站 · 直线 472 m · 右前方"
		hud.set_objective(full_objective)
		hud.set_preview_seconds(21)
		hud.set_world_context(true,0,false,31.4)
		sim.state.fuel=5.2
		for item in [["health",19.3],["warmth",8.6],["food",21.1],["water",7.8],["energy",3.2]]:sim.state.stats[item[0]]=item[1]
		hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),0)
		hud.show_forecast(WEATHER.sample(420),"屋顶避风 · 仍会失温",true)
		await settle()
		for control in [hud.location_panel,hud.task_panel,hud.navigation,hud.preview_status,hud.vitals,hud.forecast_panel,hud.vehicle_panel,hud.release_button,hud.hint]:check(inside(control),"%s logical viewport contains %s"%[dimensions,control.name])
		separate(hud.location_panel,hud.forecast_panel,"location and forecast do not overlap")
		separate(hud.location_panel,hud.navigation,"location and navigation do not overlap")
		separate(hud.task_panel,hud.navigation,"task and navigation do not overlap")
		separate(hud.forecast_panel,hud.vitals,"forecast and survival remain separate")
		separate(hud.vitals,hud.hint,"survival and control hint do not overlap")
		separate(hud.release_button,hud.vehicle_panel,"release and driving data do not overlap")
		separate(hud.preview_status,hud.vitals,"countdown and survival do not overlap")
		separate(hud.preview_status,hud.release_button,"countdown and release do not overlap")
		check(hud.vitals.position.y>hud.root.size.y*.5,"survival anchored lower left")
		check(hud.objective.max_lines_visible==2 and hud.task_full.text==full_objective,"two-line summary preserves complete objective")
		check(hud.vitals.get_readout().warnings.size()==5,"all five danger values have explicit warning text")
		check(hud.vehicle_speed.text=="31 km/h" and hud.stat_labels.vehicle.text.contains("5.2") and hud.stat_labels.vehicle.text.contains("偏低"),"driving context preserves precise fuel and speed")
		check(hud.preview_status.text.contains("21 秒后自动关闭") and hud.preview_status.text.contains("副本"),"real countdown and save-copy wording remain")
		hud.toggle_vitals_details();await settle()
		check(hud.vitals.details_panel.is_visible_in_tree() and inside(hud.vitals.details_panel),"exact values open and fit the production canvas")
		var warning_top:float=hud.vitals.global_position.y-6-hud.vitals._font.get_ascent(18)-3
		check(hud.vitals.details_panel.get_global_rect().end.y<=warning_top-6,"exact panel leaves a clear gap above danger text including outline")
		var last_value:Label=hud.vitals.exact_labels.energy
		check(hud.vitals.details_panel.get_global_rect().end.y-last_value.get_global_rect().end.y<=20,"exact panel leaves only content padding below the fifth row")
		hud.toggle_vitals_details();await settle()
		check(not hud.vitals.details_panel.visible,"same details action closes exact values")
		hud.vitals.details_button.grab_focus();await settle()
		check(hud.vitals.details_panel.visible,"keyboard focus exposes exact values")
		var focus:StyleBoxFlat=hud.vitals.details_button.get_theme_stylebox("focus")
		check(focus.border_width_left>=2,"exact-values keyboard focus has visible border")
		hud.vitals.collapse_details();await settle()
		hud.toggle_task_details();await settle()
		check(hud.task_open and inside(hud.task_detail) and hud.objective.visible,"objective detail opens while summary remains visible")
		check(hud.blocks_world_pointer(hud.task_detail.get_global_rect().get_center()),"task detail blocks camera movement while reading")
		hud.set_objective(full_objective+" 新增目标即时同步。")
		check(hud.task_full.text==hud.objective.text,"open objective receives live changes")
		hud.toggle_task_details();await settle()
		check(not hud.task_open and hud.objective.visible,"same task action closes detail, preserves summary")
		click(hud.task_toggle.get_global_rect().get_center());await settle()
		check(hud.task_open,"real GUI click opens objective detail once")
		click(hud.task_toggle.get_global_rect().get_center());await settle()
		check(not hud.task_open,"second GUI click closes objective detail")
		var before:=events.size()
		click(hud.release_button.get_global_rect().get_center());await settle()
		check(events.size()==before+1 and events.back()==["mouse_release",null],"actual release button emits safety action exactly once")
		var passive:Vector2=hud.vitals.global_position+Vector2(44,56)
		var motions:=sink.motions;motion(passive)
		check(not hud.blocks_world_pointer(passive) and sink.motions==motions+1,"passive primary readout passes actual motion to world")
		check(hud.blocks_world_pointer(hud.vitals.details_button.get_global_rect().get_center()),"exact values button blocks world look")
		hud.toggle_vitals_details();hud.toggle_task_details()
		hud.show_panel("pause","已暂停","",[{"label":"继续","command":"close"}]);await settle()
		hud.toggle_vitals_details();hud.toggle_task_details()
		check(not hud.vitals.details_open and not hud.task_open and not hud.vitals.is_visible_in_tree(),"modal closes disclosures and rejects new HUD detail actions")
		check(hud.preview_status.is_visible_in_tree() and hud.release_button.is_visible_in_tree(),"modal preserves countdown and independent release entry")
		hud.close_panel();hud.show_build(true);hud.toggle_vitals_details();hud.toggle_task_details();await settle()
		check(not hud.vitals.details_open and not hud.task_open and hud.building_bar.is_visible_in_tree(),"build context rejects HUD detail actions while keeping build toolbar")
		hud.show_build(false);hud.set_world_context(false,4,true,0);await settle()
		check(hud.vitals.is_visible_in_tree() and not hud.vehicle_panel.is_visible_in_tree(),"walking restores survival without nearby-car pop-in")
		layouts.append({"window_pixels":str(root.size),"content_scale_size":str(root.content_scale_size),"content_scale_mode":root.content_scale_mode,"content_scale_aspect":root.content_scale_aspect,"viewport_logical":str(root.get_visible_rect()),"root_logical":str(hud.root.size),"stretch_transform":str(root.get_stretch_transform()),"vitals":str(hud.vitals.get_global_rect()),"forecast":str(hud.forecast_panel.get_global_rect()),"objective":str(hud.task_panel.get_global_rect()),"exact_panel":str(hud.vitals.details_panel.get_global_rect())})
	var report:={"checks":checks,"passed":checks-failures.size(),"failures":failures,"layouts":layouts,"headless":true,"production_applied":true,"native_visual_review":false,"actual_main_key_routing_tested":false}
	var file:=FileAccess.open("res://../evidence/hud-v0124-contract.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	print("HUD_PRODUCTION_CONTRACT ",JSON.stringify(report))
	hud.queue_free();sink.queue_free();await process_frame
	quit(0 if failures.is_empty() else 1)
