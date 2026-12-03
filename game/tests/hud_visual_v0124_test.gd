extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Production controls and shipping logical scale. Native appearance is a separate gate.
const HUD=preload("res://scripts/hud.gd")
const SIM=preload("res://scripts/simulation.gd")
var hud
var checks:=0
var failures:Array[String]=[]
var layouts:Array=[]
var events:Array=[]
func _initialize()->void:run.call_deferred()
func check(ok:bool,title:String)->void:
	checks+=1
	if not ok:failures.append(title);printerr("HUD_V0124_FAIL: ",title)
func settle()->void:
	for frame in 5:await process_frame
func inside(control:Control)->bool:
	return Rect2(Vector2.ZERO,hud.root.size).grow(1).encloses(control.get_global_rect())
func click(point:Vector2)->void:
	for pressed in [true,false]:
		var event:=InputEventMouseButton.new()
		event.button_index=MOUSE_BUTTON_LEFT;event.pressed=pressed;event.position=point;event.global_position=point
		root.push_input(event,true)
func run()->void:
	hud=HUD.new();root.add_child(hud);hud.setup();hud.set_process(false)
	hud.action.connect(func(command:String,payload:Variant):events.append([command,payload]))
	var sim=LegacyFixture.new_sim()
	var before:Dictionary=sim.state.duplicate(true)
	check(root.content_scale_mode==Window.CONTENT_SCALE_MODE_CANVAS_ITEMS and root.content_scale_size==Vector2i(1440,810),"production scaling untouched")
	check(not hud.has_method("_unhandled_input") and not hud.has_method("_unhandled_key_input"),"no second global input owner")
	var image:Image=hud.vitals._scrim.get_image()
	var soft_edges:=true
	var peak:=0.0
	for y in image.get_height():
		for x in image.get_width():
			var alpha:=image.get_pixel(x,y).a
			peak=maxf(peak,alpha)
			if x==0 or y==0 or x==image.get_width()-1 or y==image.get_height()-1:soft_edges=soft_edges and alpha==0
	check(soft_edges and peak<=0.43,"survival scrim fades on all four edges without dark rectangle")
	for dimensions in [Vector2i(1280,720),Vector2i(1920,1080)]:
		root.size=dimensions;hud.close_panel();hud.show_build(false)
		hud.set_world_context(false,8,true,0)
		hud.set_preview_seconds(21)
		hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),0)
		hud.hint.text="WASD 移动 · E 交互 · B 建造 · 移动鼠标观察"
		hud.prompt.text="E 进入住所整备"
		await settle()
		check(hud.compass.get_theme_font_size("font_size")==22 and hud.objective.get_theme_font_size("font_size")==18 and hud.vehicle_speed.get_theme_font_size("font_size")==28,"location/body/instrument hierarchy is explicit")
		check(hud.compass.get_theme_font("font").font_weight==600 and hud.objective.get_theme_font("font").font_weight==400,"only location/instrument emphasize weight, not whole objective")
		check(hud.hint.text.contains("E 交互") and not str(hud.hint.get_display_groups()).contains('"key": "E"'),"raw main hint preserved while duplicate E is not drawn")
		var walk_groups:Array=hud.hint.get_display_groups()
		check(walk_groups.size()==3 and walk_groups[0].key=="WASD" and walk_groups[1].key=="B" and walk_groups[2].body=="鼠标观察","walking keeps movement/build/look guidance")
		check(hud.prompt.get_display_groups().size()==1 and hud.prompt.get_display_groups()[0].body=="进入住所整备","context action retains exact meaning")
		for button:Button in [hud.vitals.details_button,hud.task_toggle,hud.release_button]:
			check(button.get_theme_stylebox("normal").bg_color.a==0 and button.get_theme_stylebox("hover").bg_color.a>0,"action uses quiet normal and visible hover")
			check(button.get_theme_stylebox("focus").border_width_left>=2 and inside(button),"keyboard focus and real hit rectangle stay visible")
			check(button.get_theme_color("font_color").a==0 and not str(button.get_caption()).is_empty(),"native text suppressed only where equivalent keycap caption is drawn")
			check(button.keycap.border_width_left==1 and button.keycap.bg_color.a<0.6,"shared keycap is restrained and outlined")
		for control in [hud.vitals,hud.task_panel,hud.heading_strip,hud.hint,hud.preview_status,hud.release_button]:check(inside(control),"shipping canvas encloses "+control.name)
		var short_text:="前往近镇仓库 A，带回绞盘卷筒并安装 G1。"
		hud.set_objective(short_text)
		click(hud.task_toggle.get_global_rect().get_center());await settle()
		check(hud.task_open and hud.task_full.text==short_text and hud.task_detail.size.y<120,"real J button opens compact complete task detail")
		check(hud.blocks_world_pointer(hud.task_detail.get_global_rect().get_center()),"task detail continues blocking world pointer")
		click(hud.task_toggle.get_global_rect().get_center());await settle()
		check(not hud.task_open,"second real J button click closes detail")
		hud.toggle_vitals_details();await settle()
		check(hud.vitals.details_open and inside(hud.vitals.details_panel),"I exact readings fit both shipping scales")
		hud.vitals.collapse_details()
		hud.set_world_context(true,0,false,31.4)
		hud.hint.text="WASD 驾驶 · E 下车 · X 收展 · 移动鼠标观察"
		hud.prompt.text="E 下车   ·   X 收展   ·   空格 手刹"
		await settle()
		var drive_groups:Array=hud.hint.get_display_groups()
		var action_groups:Array=hud.prompt.get_display_groups()
		check(drive_groups.size()==2 and drive_groups[0].body=="驾驶" and drive_groups[1].body=="鼠标观察","driving helper omits duplicate E/X without changing source text")
		check(action_groups.size()==3 and action_groups[0].key=="E" and action_groups[1].key=="X" and action_groups[2].key=="空格","all three driving actions have truthful consistent keycaps")
		check(hud.prompt.position.y>hud.root.size.y*.7 and inside(hud.prompt),"driving prompts move below central vehicle")
		check(not hud.prompt.get_global_rect().intersects(hud.preview_status.get_global_rect()) and not hud.prompt.get_global_rect().intersects(hud.vehicle_panel.get_global_rect()),"driving prompt avoids countdown and vehicle data")
		check(hud.vehicle_panel.visible and hud.vehicle_speed.text=="31 km/h","driving instrumentation still follows real supplied state")
		check(not hud.blocks_world_pointer(hud.prompt.get_global_rect().get_center()),"context prompt remains passive")
		hud.set_world_context(false,0,true,0);await settle()
		check(hud.prompt.anchor_top==.5 and not hud.vehicle_panel.visible,"walking restores centered interaction and hides driving instrument")
		hud.prompt.text="E 拆卸旧工业机床 · 完成后可装车，货物必须通过实际载重检查"
		var layout:Array=hud.prompt.get_draw_layout()
		check(layout.size()<=2 and layout.size()*34<=hud.prompt.size.y,"long existing interaction fits two visual rows")
		for row in layout:check(float(row.width)<=hud.prompt.size.x,"wrapped interaction stays within actual width")
		hud.show_panel("pause","已暂停","",[]);await settle()
		check(hud.release_button.is_visible_in_tree() and hud.preview_status.is_visible_in_tree() and not hud.vitals.visible,"pause preserves safety while hiding world HUD")
		var event_count:=events.size();click(hud.release_button.get_global_rect().get_center());await settle()
		check(events.size()==event_count+1 and events.back()==["mouse_release",null],"restyled F8 button emits the same owner action once")
		layouts.append({"pixels":str(dimensions),"logical":str(root.content_scale_size),"stretch":str(root.get_stretch_transform()),"hint_groups":drive_groups,"prompt_rows":layout.size()})
	check(sim.state==before,"display-only operations do not mutate simulation")
	var report:={"checks":checks,"passed":checks-failures.size(),"failures":failures,"layouts":layouts,"headless":true,"native_visual_acceptance":false,"scope":"Production HUD presentation/geometry/actions at shipping scale; no world, save, GPU, physical input or art acceptance."}
	var file:=FileAccess.open("res://../evidence/hud-visual-v0124-test.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	print("HUD_V0124_RESULT ",JSON.stringify(report))
	hud.queue_free();await process_frame
	quit(0 if failures.is_empty() else 1)
