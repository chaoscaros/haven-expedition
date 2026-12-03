extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Real production controls at both shipping scales. No world or save access.
const HUD=preload("res://scripts/hud.gd")
const SIM=preload("res://scripts/simulation.gd")
var hud
var checks:=0
var failures:Array[String]=[]
var layouts:Array=[]
var actions:Array=[]
func _initialize()->void:run.call_deferred()
func check(ok:bool,title:String)->void:
	checks+=1
	if not ok:failures.append(title);printerr("HUD_POLISH_FAIL: ",title)
func settle()->void:
	for frame in 8:await process_frame
func contrast(foreground:Color,background:Color)->float:
	var a:=foreground.srgb_to_linear();var b:=background.srgb_to_linear()
	var la:=a.r*.2126+a.g*.7152+a.b*.0722
	var lb:=b.r*.2126+b.g*.7152+b.b*.0722
	return (maxf(la,lb)+.05)/(minf(la,lb)+.05)
func click(point:Vector2)->void:
	for pressed in [true,false]:
		var event:=InputEventMouseButton.new()
		event.position=point;event.global_position=point;event.button_index=MOUSE_BUTTON_LEFT;event.pressed=pressed
		root.push_input(event,true)
func run()->void:
	hud=HUD.new();root.add_child(hud);hud.setup();hud.set_process(false)
	hud.action.connect(func(command:String,payload:Variant):actions.append([command,payload]))
	var sim=LegacyFixture.new_sim()
	check(root.content_scale_size==Vector2i(1440,810) and root.content_scale_mode==Window.CONTENT_SCALE_MODE_CANVAS_ITEMS,"shipping scaling retained")
	for dimensions in [Vector2i(1280,720),Vector2i(1920,1080)]:
		root.size=dimensions;hud.close_panel();await settle()
		var short_text:="前往近镇仓库 A，带回绞盘卷筒并安装 G1。"
		hud.set_objective(short_text);hud.toggle_task_details();await settle()
		var short_height:float=hud.task_detail.size.y
		check(short_height<120 and short_height>=hud.task_full.get_minimum_size().y,"short detail panel fits actual text rather than keeping maximum height")
		check(hud.task_detail.get_global_rect().encloses(hud.task_full.get_global_rect()),"all short task text fits inside panel")
		check(not hud.task_scroll.get_v_scroll_bar().visible,"short task needs no scrollbar")
		check(hud.blocks_world_pointer(hud.task_detail.get_global_rect().get_center()),"compact task panel still blocks world pointer")
		var long_text:=short_text.repeat(24)
		hud.set_objective(long_text);await settle()
		check(hud.task_detail.size.y<=246 and hud.task_detail.size.y>short_height,"long objective remains capped at previous maximum height")
		check(hud.task_full.text==long_text and hud.task_scroll.get_v_scroll_bar().visible,"long objective keeps full text and real scrollbar")
		var bar:VScrollBar=hud.task_scroll.get_v_scroll_bar()
		hud.task_scroll.scroll_vertical=int(bar.max_value);await settle()
		check(hud.task_scroll.scroll_vertical>0 and hud.task_full.get_global_rect().end.y<=hud.task_scroll.get_global_rect().end.y+1,"long objective can scroll through its final line")
		hud.set_objective(short_text);await settle()
		check(is_equal_approx(hud.task_detail.size.y,short_height) and not bar.visible,"live long-to-short transition shrinks again and removes scrolling")
		check(hud.task_scroll.scroll_vertical==0,"shortened objective resets obsolete scroll offset")
		hud.toggle_task_details();await settle()
		check(not hud.task_open and hud.objective.visible,"disclosure still closes without losing summary")
		hud.set_world_context(true,0,false,12.5)
		sim.state.fuel=8.2
		var before:Dictionary=sim.state.duplicate(true)
		hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),0);await settle()
		check(hud.stat_labels.vehicle.text.contains("8.2") and hud.stat_labels.vehicle.text.contains("偏低") and hud.stat_labels.cargo.text.contains("3.0 / 120"),"driving outline preserves real fuel and payload values")
		for label:Label in [hud.vehicle_heading,hud.vehicle_speed,hud.stat_labels.vehicle,hud.stat_labels.cargo]:
			var stroke:Color=label.get_theme_color("font_outline_color")
			var worst_background:=Color.WHITE.lerp(Color(stroke.r,stroke.g,stroke.b),stroke.a)
			check(label.get_theme_constant("outline_size")==2 and contrast(label.get_theme_color("font_color"),worst_background)>=4.5,"actual driving glyph color remains distinct from its outline over white")
			check(not hud.blocks_world_pointer(label.get_global_rect().get_center()),"outlined driving readout stays passive")
		check(hud.vehicle_panel.get_theme_stylebox("panel") is StyleBoxEmpty,"driving retains unboxed layout")
		check(sim.state==before,"cosmetic driving update never mutates simulation")
		sim.state.fuel=60;hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),0)
		check(hud.stat_labels.vehicle.get_theme_color("font_color")==hud.INK and not hud.stat_labels.vehicle.text.contains("偏低"),"normal fuel restores standard text color and warning state")
		var rows:Array=[{"heading":"本次返家"},{"label":"卸下全部货物与设备","command":"unload"},{"label":"添加 20 点燃料","command":"refuel"},{"label":"休整五分钟","command":"rest"},{"label":"使用食物与饮水套装","command":"eat"}]
		hud.show_panel("base","养护站 / 整备","废金属 6 · 基地燃料 40.0",rows);await settle()
		var card:Button=hud.base_view.cards[1]
		card.grab_focus();await settle()
		var focus:StyleBoxFlat=card.get_theme_stylebox("focus")
		var drawn:Rect2=card.get_global_rect().grow_individual(focus.expand_margin_left,focus.expand_margin_top,focus.expand_margin_right,focus.expand_margin_bottom)
		check(card.has_focus() and focus.border_width_right>=2,"right-column card retains visible keyboard focus stroke")
		check(card.get_global_rect().encloses(drawn) and hud.base_view.service_scroll.get_global_rect().grow(.1).encloses(drawn),"complete focus drawing fits inside card and scrolling viewport")
		var old:=actions.size();click(card.get_global_rect().get_center());await settle()
		check(actions.size()==old+1 and actions.back()==["refuel",null],"inset focus does not change real card action")
		layouts.append({"window_pixels":str(dimensions),"short_task_height":short_height,"long_task_cap":246,"focus_draw_rect":str(drawn),"scroll_viewport":str(hud.base_view.service_scroll.get_global_rect())})
	var report:={"checks":checks,"passed":checks-failures.size(),"failures":failures,"layouts":layouts,"headless":true,"native_visual_review":false}
	var file:=FileAccess.open("res://../evidence/hud-polish-v0124-test.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	print("HUD_POLISH_RESULT ",JSON.stringify(report))
	hud.queue_free();await process_frame
	quit(0 if failures.is_empty() else 1)
