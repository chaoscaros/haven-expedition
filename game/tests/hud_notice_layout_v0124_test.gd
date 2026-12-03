extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Regression for the actual long notices found overlapping driving keys in native motion.
const HUD=preload("res://scripts/hud.gd")
const WEATHER=preload("res://scripts/weather_model.gd")
const SIM=preload("res://scripts/simulation.gd")
const NOTICES=[
	"W/S 加减速，A/D 转向，移动鼠标环顾，X 收展，E 下车。",
	"碰撞导致车辆受损。H 可现场修理，回家可以完整维修。",
	"先靠近工程车按 E 上车。M 地图查看仓库方向，回来后到工作台卸货。",
	"暴风雪已到。库内能避风，暖车能回温；固定基地始终安全。"
]
var hud
var checks:=0
var failures:Array[String]=[]
var samples:Array=[]
func _initialize()->void:run.call_deferred()
func check(ok:bool,title:String)->void:
	checks+=1
	if not ok:failures.append(title);printerr("HUD_NOTICE_FAIL: ",title)
func settle()->void:
	for frame in 5:await process_frame
func run()->void:
	hud=HUD.new();root.add_child(hud);hud.setup();hud.set_process(false)
	# Match the real ready-world boundary: let containers acquire their canvas
	# width before assigning wrapped weather text or changing window size.
	await settle()
	var production_source:=FileAccess.get_file_as_string("res://scripts/main.gd")
	for text in NOTICES:check(production_source.contains(text),"fixture uses actual production notice copy")
	check(root.content_scale_size==Vector2i(1440,810) and root.content_scale_mode==Window.CONTENT_SCALE_MODE_CANVAS_ITEMS,"shipping canvas remains enabled")
	var sim=LegacyFixture.new_sim()
	for dimensions in [Vector2i(1280,720),Vector2i(1920,1080)]:
		root.size=dimensions;hud.close_panel()
		await settle()
		hud.set_world_context(true,0,false,12)
		hud.status.text="暴风雪  −16°C  ·  风 17m/s  ·  距家 1100m"
		hud.show_forecast(WEATHER.sample(550),"车内暖风 · 消耗燃料",true)
		hud.set_preview_seconds(19)
		hud.prompt.text="E 下车   ·   X 收展   ·   空格 手刹"
		var source_prompt:String=hud.prompt.text
		for text in NOTICES:
			hud.toast(text);await settle()
			check(hud.message.is_visible_in_tree() and hud.message.text==text and hud.prompt.text==source_prompt,"notice and all operation instructions remain visible and unchanged")
			check(hud.prompt.get_display_groups().size()==3,"all three actual driving keys survive notification")
			check(Rect2(Vector2.ZERO,hud.root.size).encloses(hud.message.get_global_rect()),"complete notification rectangle fits the real logical viewport")
			check(hud.message.get_line_count()*hud.message.get_line_height()<=hud.message.size.y,"full long notification text fits without clipping")
			for control in [hud.prompt,hud.progress,hud.progress_label,hud.preview_status,hud.vitals,hud.vehicle_panel,hud.task_panel,hud.forecast_panel,hud.navigation,hud.heading_strip]:
				check(not hud.message.get_global_rect().intersects(control.get_global_rect()),"notice does not overlap "+control.name+" "+str(control.get_global_rect()))
			check(hud.message.mouse_filter==Control.MOUSE_FILTER_IGNORE and not hud.blocks_world_pointer(hud.message.get_global_rect().get_center()),"notification remains passive for world mouse look")
			samples.append({"pixels":str(dimensions),"text":text,"lines":hud.message.get_line_count(),"line_height":hud.message.get_line_height(),"notice":str(hud.message.get_global_rect()),"prompt":str(hud.prompt.get_global_rect())})
		hud.show_panel("pause","已暂停","",[]);await settle()
		check(not hud.message.visible and hud.modal_notice.visible and hud.modal_notice.text==NOTICES.back(),"open menu routes actual notice inside modal instead of behind it")
		hud.close_panel();hud.set_world_context(false,8,true,0);await settle()
		check(hud.message.visible and not hud.message.get_global_rect().intersects(hud.prompt.get_global_rect()),"leaving driving keeps notice distinct from exploration interaction")
		hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),4.6);await settle()
		check(not hud.message.visible and hud.message.text.is_empty(),"notice still expires through existing simulation refresh lifecycle")
	var report:={"checks":checks,"passed":checks-failures.size(),"failures":failures,"samples":samples,"headless":true,"native_visual_review":false,"scope":"Actual production toast strings and simultaneous E/X/space prompt at both shipping scales; input/save policy unchanged."}
	var file:=FileAccess.open("res://../evidence/hud-notice-v0124-test.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	print("HUD_NOTICE_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"samples":samples.size()}))
	hud.queue_free();await process_frame
	quit(0 if failures.is_empty() else 1)
