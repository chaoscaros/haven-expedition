extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
const HUD=preload("res://scripts/hud.gd")
const UI=preload("res://scripts/field_ui.gd")
const SIM=preload("res://scripts/simulation.gd")
var checks:=0
var failures:Array[String]=[]
func _initialize()->void:_run.call_deferred()
func check(ok:bool,message:String)->void:
	checks+=1
	if not ok:failures.append(message);push_error(message)
func settle()->void:
	for frame in range(4):await process_frame
func contrast(foreground:Color,background:Color)->float:
	var a:=foreground.srgb_to_linear()
	var b:=background.srgb_to_linear()
	var la:=a.r*.2126+a.g*.7152+a.b*.0722
	var lb:=b.r*.2126+b.g*.7152+b.b*.0722
	return (maxf(la,lb)+.05)/(minf(la,lb)+.05)
func _run()->void:
	root.content_scale_size=Vector2i.ZERO
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_DISABLED
	root.size=Vector2i(1440,900)
	var hud=HUD.new();root.add_child(hud);hud.setup()
	var sim=LegacyFixture.new_sim()
	var before:Dictionary=sim.state.duplicate(true)
	hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),0)
	hud.set_world_context(true,0,false,42.1)
	hud.set_preview_seconds(29)
	hud.prompt.text="E 进入住所整备"
	await settle()
	check(UI.paper_texture()==UI.paper_texture(),"grain texture is reused, not generated each frame")
	check(UI.paper_texture().get_size()==Vector2(64,64),"cached grain stays bounded at 64px")
	check(UI.button_style("disabled").bg_color!=UI.button_style("normal").bg_color,"disabled buttons remain visually distinct")
	check(UI.button_style("focus").border_width_left>=2,"keyboard focus is explicit")
	check(UI.panel_style().bg_color.b>=UI.panel_style().bg_color.g and UI.panel_style().bg_color.g>=UI.panel_style().bg_color.r,"shared panel uses cool graphite rather than olive green")
	check(UI.panel_style().border_width_top<=1 and UI.panel_style().border_width_left==0,"panel uses restrained top highlight instead of brass framing")
	check(contrast(UI.IVORY,UI.panel_style().bg_color)>=4.5 and contrast(UI.MUTED,UI.panel_style().bg_color)>=4.5,"primary and secondary text have readable dark-panel contrast")
	check(contrast(UI.FOCUS,UI.panel_style().bg_color)>=3.0,"keyboard outline has independent visible contrast")
	check(contrast(UI.SLATE,UI.button_style("normal",false,true).bg_color)>=4.5,"pale primary button keeps dark readable text")
	check(UI.button_style("normal").bg_color!=UI.button_style("hover").bg_color and UI.button_style("hover").bg_color!=UI.button_style("pressed").bg_color,"hover and pressed states remain distinct without gold borders")
	check(UI.paper_texture().get_image().get_pixel(0,0).a==0,"legacy texture surface adds no parchment tint or grain")
	for label in [hud.status,hud.forecast_label,hud.hint,hud.preview_status,hud.stat_labels.cargo,hud.vehicle_heading]:
		check(label.get_theme_font_size("font_size")>=16,"secondary gameplay type is at least 16: "+str(label.name))
		if label in [hud.status,hud.forecast_label,hud.stat_labels.cargo,hud.vehicle_heading]:
			check(label.get_theme_constant("outline_size")==2,"world readout has a tight glyph outline over bright terrain")
		elif label==hud.hint:check(label.get_theme_color("font_color").a==0 and label.get_display_groups().size()>0,"keycap helper suppresses native label only while providing custom readable groups")
		else:check(label.get_theme_constant("outline_size")==0 and label.get_theme_constant("shadow_offset_y")==1,"other world type retains offset shadow")
	check(hud.compass.get_theme_font_size("font_size")==22 and hud.objective.get_theme_font_size("font_size")==18,"location title and objective body have distinct hierarchy")
	check(hud.compass.get_theme_font("font").font_weight==600 and hud.objective.get_theme_font("font").font_weight==400,"location is semibold while objective body stays regular")
	check(hud.vehicle_speed.get_theme_font_size("font_size")==28 and hud.vehicle_speed.text=="42 km/h","speed is a readable truthful primary instrument value")
	check(hud.vitals.get_readout().primary=="health" and hud.vitals.get_readout().secondary_style=="thin_bars","primary health ring and subordinate strips preserve hierarchy")
	for key in hud.vitals.KEYS:
		check(hud.vitals.values[key]==float(sim.state.stats[key]),key+" styling preserves actual value")
		hud.vitals.set_value(key,8,true)
		check(hud.vitals.get_readout().warnings.has(hud.vitals.WARNINGS[key]),key+" low state retains explicit warning")
		var exact:Label=hud.vitals.exact_labels[key]
		check(exact.text.contains("8.0 / 100") and exact.text.contains(hud.vitals.WARNINGS[key]),key+" exact label includes value and warning")
		check(exact.get_theme_font("font").get_string_size(exact.text,HORIZONTAL_ALIGNMENT_LEFT,-1,18).x<=hud.vitals.details_panel.size.x-28,key+" detailed warning fits the disclosure")
	check(sim.state==before,"all cosmetic readout operations preserve simulation")
	check(hud.prompt is Label and hud.prompt.text=="E 进入住所整备","main Label.text contract is unchanged")
	var presentation:Dictionary=hud.prompt.get_presentation()
	check(presentation.key=="E" and presentation.body=="进入住所整备","E keycap separates from real action text")
	check(hud.prompt.get_theme_color("font_color").a==0 and hud.prompt.get_theme_constant("outline_size")==0,"custom keycap treatment does not duplicate native floating text")
	hud.prompt.text="E 下车   ·   X 收展   ·   空格 手刹"
	await settle()
	presentation=hud.prompt.get_presentation()
	check(presentation.key=="E" and str(presentation.body).contains("X 收展") and str(presentation.body).contains("空格 手刹"),"additional driving commands are retained")
	hud.prompt.text="货物已装车，返回基地卸货"
	check(hud.prompt.get_presentation().key=="" and hud.prompt.get_presentation().body==hud.prompt.text,"non-key status never invents an E action")
	hud.prompt.text=""
	check(not hud.prompt.get_presentation().visible,"empty prompt creates no decorative blank keycap")
	hud.prompt.text="E 拆卸旧工业机床 · 完成后可装车，货物必须通过实际载重检查"
	await settle()
	check(hud.prompt.mouse_filter==Control.MOUSE_FILTER_IGNORE and not hud.blocks_world_pointer(hud.prompt.get_global_rect().get_center()),"keycap prompt remains passive for mouse look")
	hud.show_panel("base","养护站整备","操作只按实际库存执行",[{"label":"维修车辆","command":"repair"}])
	await settle()
	check(hud.modal_grain.visible and hud.modal_grain.mouse_filter==Control.MOUSE_FILTER_IGNORE,"generic modal has passive cached material texture")
	check(hud.modal.get_theme_stylebox("panel").bg_color==UI.panel_style().bg_color,"generic modal shares field material")
	hud.show_title({"title":"归途","continue_enabled":false,"continue_reason":"还没有旅程存档","new_command":"new"})
	await settle()
	check(not hud.modal_grain.visible and hud.modal.get_theme_stylebox("panel") is StyleBoxEmpty,"title retains original transparent background contract")
	var primary:Button=hud.title_view.buttons["new"]
	for state in ["normal","hover","pressed","focus"]:
		var fill:StyleBoxFlat=primary.get_theme_stylebox("normal" if state=="focus" else state)
		var font_key:String="font_color" if state=="normal" else "font_"+state+"_color"
		check(contrast(primary.get_theme_color(font_key),fill.bg_color)>=4.5,"actual title primary retains readable text when "+state)
	var focus_surface:StyleBoxFlat=primary.get_theme_stylebox("focus")
	check(focus_surface.expand_margin_left>=3 and focus_surface.border_width_left>=3,"primary keyboard focus is outside its pale fill")
	hud.close_panel()
	# Actual shipping content scale: 1440x810 content in a 1280x720 window.
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size=Vector2i(1440,810)
	root.size=Vector2i(1280,720)
	await settle()
	check(hud.status.get_theme_font_size("font_size")>=16 and hud.vitals.get_readout().primary=="health","shipping scale retains primary health type hierarchy")
	check(hud.release_button.get_global_rect().size.y>=44,"release button logical target remains 44px or larger")
	var report={"checks":checks,"passed":checks-failures.size(),"failures":failures,"scope":"Headless production widgets, state truthfulness, typography bounds and shared material contracts. Native appearance is reviewed separately."}
	var file:=FileAccess.open("res://../evidence/field-ui-v0124-test.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	print("FIELD_UI_TEST ",JSON.stringify(report))
	hud.queue_free();await process_frame
	quit(0 if failures.is_empty() else 1)
