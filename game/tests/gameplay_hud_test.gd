extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Real HUD nodes and Viewport GUI routing; no game world or player saves.
const HUD=preload("res://scripts/hud.gd")
const SIM=preload("res://scripts/simulation.gd")
const WEATHER=preload("res://scripts/weather_model.gd")
var hud
var sim
var events:Array=[]
var checks:=0
var failures:Array[String]=[]
var layouts:Array=[]
class PointerSink extends Node:
	var motions:=0
	func _unhandled_input(event:InputEvent)->void:
		if event is InputEventMouseMotion:motions+=1
var sink:PointerSink

func _initialize()->void:_run.call_deferred()
func check(ok:bool,title:String)->void:
	checks+=1
	if not ok:failures.append(title);push_error(title)
func settle()->void:
	for frame in range(4):await process_frame
func inside(c:Control)->bool:return Rect2(Vector2.ZERO,hud.root.size).grow(1).encloses(c.get_global_rect())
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

func _run()->void:
	hud=HUD.new();root.add_child(hud);hud.setup();hud.set_process(false)
	sim=LegacyFixture.new_sim()
	sink=PointerSink.new();root.add_child(sink)
	hud.action.connect(func(command:String,payload:Variant):events.append([command,payload]))
	await settle()
	for plate in [hud.location_panel,hud.task_panel,hud.forecast_panel,hud.vehicle_panel]:
		check(plate.get_theme_stylebox("panel") is StyleBoxEmpty,"world readout has no opaque panel: "+str(plate.name))
		check(plate.mouse_filter==Control.MOUSE_FILTER_IGNORE,"world readout remains passive")
	check(hud.gameplay_backing.mouse_filter==Control.MOUSE_FILTER_IGNORE and not hud.gameplay_backing.is_processing(),"soft backing adds no input or per-frame work")
	var texture:Image=hud.gameplay_backing._soft.get_image()
	var smooth_fade:=texture.get_size()==Vector2i(2,64) and texture.get_pixel(0,0).a<=0.31
	for y in range(1,texture.get_height()):
		smooth_fade=smooth_fade and texture.get_pixel(0,y).a<=texture.get_pixel(0,y-1).a
	check(smooth_fade and texture.get_pixel(0,63).a==0,"screen-edge scrim fades monotonically to transparent without rectangular patches")
	check(hud.release_button.get_parent()==hud.root,"release hit target stays direct root child")
	check(hud.release_button.text.contains("释放鼠标"),"safety action retains explicit meaning")
	for dimensions in [Vector2i(1280,720),Vector2i(1440,900),Vector2i(1920,1080)]:
		root.size=dimensions
		hud.show_build(false);hud.close_panel()
		hud.compass.text="山坡维修站"
		hud.status.text="冷锋逼近  −11°C  ·  风 10m/s  ·  距家 1100m"
		hud.navigation.text="B 维修站 · 直线 472 m · 右前方"
		hud.set_objective("机床已运回，在基地选择位置建立精密工坊。")
		hud.set_preview_seconds(21)
		hud.set_world_context(true,0,false,31.4)
		sim.state.fuel=5.2
		sim.state.stats.warmth=8
		hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),0)
		hud.show_forecast(WEATHER.sample(420),"屋顶避风 · 仍会失温",true)
		await settle()
		for control in [hud.location_panel,hud.task_panel,hud.navigation,hud.preview_status,hud.vitals,hud.forecast_panel,hud.vehicle_panel,hud.release_button,hud.hint]:
			check(inside(control),"%s viewport encloses %s"%[dimensions,control.name])
		separate(hud.location_panel,hud.navigation,"location and navigation separate")
		separate(hud.task_panel,hud.navigation,"task and navigation separate")
		separate(hud.forecast_panel,hud.vitals,"forecast and survival row separate")
		separate(hud.release_button,hud.vehicle_panel,"release and vehicle data separate")
		separate(hud.release_button,hud.hint,"release and key hints separate")
		separate(hud.preview_status,hud.location_panel,"preview and location separate")
		separate(hud.heading_strip,hud.vitals,"heading does not collide with compact survival cluster")
		separate(hud.heading_strip,hud.task_panel,"heading does not collide with task")
		separate(hud.preview_status,hud.forecast_panel,"remote countdown does not collide with weather alert")
		check(hud.vitals.position.y>hud.root.size.y*.5 and hud.vitals.size.x<=400,"survival cluster occupies lower left with subordinate strips")
		check(hud.release_button.size.y>=44,"release target at least 44px high")
		check(hud.preview_status.is_visible_in_tree() and hud.preview_status.text.contains("21 秒后自动关闭") and hud.preview_status.text.contains("副本"),"preview keeps actual countdown/automatic close/copy notice")
		check(hud.preview_status.get_theme_font_size("font_size")>=16,"preview text at least 16 logical pixels")
		check(hud.vehicle_speed.text=="31 km/h" and hud.stat_labels.vehicle.text.contains("5.2") and hud.stat_labels.vehicle.text.contains("偏低"),"relevant vehicle readout uses supplied speed and actual low fuel")
		check(hud.vitals.values.warmth==8 and hud.vitals.exact_labels.warmth.text.contains("低温"),"low body temperature keeps numeric and textual warning")
		layouts.append({"viewport":str(dimensions),"location":str(hud.location_panel.get_global_rect()),"task":str(hud.task_panel.get_global_rect()),"weather":str(hud.forecast_panel.get_global_rect()),"vehicle":str(hud.vehicle_panel.get_global_rect()),"release":str(hud.release_button.get_global_rect())})
		var before:=events.size()
		click(hud.release_button.get_global_rect().get_center());await settle()
		check(events.size()==before+1 and events.back()==["mouse_release",null],"real release click emits exactly once")
		for control in [hud.location_panel,hud.task_panel,hud.forecast_panel,hud.vehicle_panel,hud.vitals]:
			var point:Vector2=control.get_global_rect().get_center()
			var old:=sink.motions;motion(point)
			check(not hud.blocks_world_pointer(point) and sink.motions==old+1,"passive overlay passes real motion to world phase")
		check(hud.blocks_world_pointer(hud.release_button.get_global_rect().get_center()),"release button still blocks world look")
	# Vehicle instruments belong to driving, with no walking proximity pop-in.
	hud.set_world_context(false,30,true,0)
	check(not hud.vehicle_panel.visible,"far vehicle is hidden even at base")
	hud.set_world_context(false,11,true,0)
	check(not hud.vehicle_panel.visible,"11m does not reopen hidden vehicle data")
	hud.set_world_context(false,10,true,0)
	check(not hud.vehicle_panel.visible and not hud.vehicle_speed.visible,"10m walking keeps vehicle data hidden")
	hud.set_world_context(false,11.9,false,0)
	check(not hud.vehicle_panel.visible,"walking near car never opens driving instruments")
	hud.set_world_context(false,12,false,0)
	check(not hud.vehicle_panel.visible,"12m hides vehicle data")
	hud.set_world_context(true,100,false,19)
	check(hud.vehicle_panel.visible,"driving overrides distance")
	# Camera yaw has opposite sign to compass bearing in Godot's -Z forward convention.
	for sample in [[0.0,0.0],[-PI*.5,90.0],[PI,180.0],[PI*.5,270.0]]:
		hud.set_bearing(sample[0],.2,true)
		var readout:Dictionary=hud.heading_strip.get_readout()
		check(is_equal_approx(readout.heading,sample[1]),"compass follows actual yaw %s"%sample[0])
		check(readout.target_relative<0,"positive relative waypoint is shown to camera left")
	var heading_before:Dictionary=hud.heading_strip.get_readout().duplicate()
	hud.set_bearing(NAN,0,false)
	check(hud.heading_strip.get_readout()==heading_before,"invalid heading never poisons drawing coordinates")
	hud.set_bearing(0,0,false)
	check(not hud.heading_strip.get_readout().target_visible,"arrived or absent destination removes target diamond")
	await settle()
	var task_point:Vector2=hud.task_toggle.get_global_rect().get_center()
	check(hud.blocks_world_pointer(task_point),"task disclosure blocks look on the button only")
	click(task_point);await settle()
	check(hud.task_open and hud.task_detail.visible and hud.objective.visible,"real pointer click opens full objective while preserving summary")
	click(task_point);await settle()
	check(not hud.task_open and not hud.task_detail.visible and hud.objective.visible,"second click closes full objective while preserving summary")
	hud.show_panel("pause","已暂停","",[{"label":"继续","command":"close"}])
	hud.set_world_context(true,0,false,0)
	await settle()
	check(not hud.vehicle_panel.is_visible_in_tree() and not hud.location_panel.is_visible_in_tree(),"context refresh cannot show world UI over modal")
	check(hud.preview_status.is_visible_in_tree(),"preview remains visible over modal")
	hud.close_panel();hud.show_build(true)
	await settle()
	check(not hud.vehicle_panel.visible and hud.release_button.is_visible_in_tree(),"build mode hides vehicle but preserves safety action")
	hud.show_build(false)
	check(hud.vehicle_panel.visible,"leaving build restores contextual vehicle data")
	hud.show_title({"title":"归途","continue_enabled":false,"continue_reason":"还没有旅程存档","new_command":"new","footer":"移动鼠标观察","version":"0.1.15"})
	await settle()
	check(hud.modal.visible and hud.modal_kind=="title" and hud.title_view.visible,"title modal contract retained")
	check(hud.preview_status.position.x>hud.root.size.x*.5 and hud.preview_status.z_index>hud.modal.z_index,"title preview keeps upper-right overlay contract")
	hud.close_panel();await settle()
	check(hud.preview_status.position==Vector2(hud.root.size.x*.5-270,hud.root.size.y-74),"closing title restores unobstructed lower gameplay preview")
	var report={"checks":checks,"passed":checks-failures.size(),"failures":failures,"layouts":layouts,"headless":true,"native_visual_review":false}
	var file:=FileAccess.open("res://../evidence/gameplay-hud-v0124-test.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	print("GAMEPLAY_HUD_TEST ",JSON.stringify(report))
	hud.queue_free();sink.queue_free();await process_frame
	quit(0 if failures.is_empty() else 1)
