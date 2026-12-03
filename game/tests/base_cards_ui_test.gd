extends SceneTree
const HUD=preload("res://scripts/hud.gd")
var hud
var checks:=0
var failures:Array[String]=[]
var events:Array=[]
func _initialize()->void:_run.call_deferred()
func check(ok:bool,message:String)->void:
	checks+=1
	if not ok:failures.append(message);push_error(message)
func settle()->void:
	for frame in range(4):await process_frame
func click(point:Vector2)->void:
	for pressed in [true,false]:
		var event:=InputEventMouseButton.new()
		event.button_index=MOUSE_BUTTON_LEFT;event.pressed=pressed
		event.position=point;event.global_position=point
		root.push_input(event,true)
func _run()->void:
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_DISABLED
	root.content_scale_size=Vector2i.ZERO
	hud=HUD.new();root.add_child(hud);hud.setup()
	hud.action.connect(func(command:String,payload:Variant):events.append([command,payload]))
	var actions:Array=[{"label":"卸下全部货物与设备","command":"unload"},{"label":"添加 20 点燃料（上限80，按实际缺口）","command":"refuel"},{"label":"休整五分钟（恢复健康与精力）","command":"rest"},{"label":"使用食物与饮水套装","command":"eat"},{"label":"车辆完整维修  /  S2 · M1 · E1","command":"vehicle_repair"},{"label":"制作应急修理包  /  S2 · M1","command":"craft","payload":"repair_kit"},{"label":"补充暖炉燃料  /  建材包 P1 → 30分钟","command":"heater","disabled":true}]
	var rows:Array=[{"tabs":[{"label":"整备补给","command":"base","payload":"service"},{"label":"车辆升级","command":"base","payload":"upgrades"}],"selected":"service"},{"heading":"本次返家"}]
	rows.append_array(actions)
	rows.append({"text":"暖炉余量 120 / 120 分钟。住所始终可以避寒。"})
	for dimensions in [Vector2i(1280,720),Vector2i(1440,900)]:
		root.size=dimensions
		hud.set_preview_seconds(27)
		hud.show_panel("base","养护站 / 整备","废金属 6 · 机械件 1 · 电气件 1 · 建材 4 · 基地燃料 40.0",rows)
		await settle()
		var grids=hud.modal_rows.find_children("BaseActionGrid","GridContainer",true,false)
		check(grids.size()==1 and grids[0].columns==2,"consecutive base actions use one two-column grid")
		check(hud.base_view.navigation_buttons.size()==2 and hud.base_view.content.get_child(0) is Label and hud.base_view.content.get_child(2) is Label,"service navigation is separate from heading/actions/explanation")
		var cards:Array=grids[0].get_children()
		check(cards.size()==actions.size(),"no base operation lost or duplicated")
		for i in range(cards.size()):
			var card:Button=cards[i]
			var caption:Label=card.find_child("ActionCaption",true,false)
			check(card.text==actions[i].label and str(actions[i].label).begins_with(caption.text),"original label retained while title and costs have separate hierarchy")
			if str(actions[i].label).contains("/"):
				check(card.find_child("ActionConditions",true,false).text==str(actions[i].label).split("/",true,1)[1].strip_edges(),"full authoritative cost retained in condition line")
			var payload=card.get_meta("payload") if card.has_meta("payload") else null
			check(card.get_meta("command")==actions[i].command and payload==actions[i].get("payload",null),"original command and payload retained")
			check(card.size.y>=72 and card.get_global_rect().encloses(caption.get_global_rect()),"wrapped action label fits inside substantial card")
			check(caption.get_theme_font_size("font_size")>=16,"card labels are readable at logical size")
		check(cards[0].position.x<cards[1].position.x and is_equal_approx(cards[0].position.y,cards[1].position.y),"first two cards share a visual row")
		check(cards[-1].disabled,"disabled heater remains disabled")
		var old:=events.size();click(cards[0].get_global_rect().get_center());await settle()
		check(events.size()==old+1 and events.back()==["unload",null],"real card click invokes original unload exactly once")
		old=events.size();click(cards[5].get_global_rect().get_center());await settle()
		check(events.size()==old+1 and events.back()==["craft","repair_kit"],"real card click retains craft payload")
		var scroll:ScrollContainer=hud.base_view.service_scroll
		scroll.scroll_vertical=int(scroll.get_v_scroll_bar().max_value)
		await settle();old=events.size();click(cards[-1].get_global_rect().get_center());await settle()
		check(events.size()==old,"disabled card cannot trigger action")
		for kind in ["base","pause","inventory"]:
			if kind=="inventory":hud.show_inventory({"items":[],"actions":[],"weight":3.0,"capacity":120.0})
			else:hud.show_panel(kind,"弹窗标题","副标题保持可读",rows if kind=="base" else [{"label":"继续","command":"close"}])
			hud.set_preview_seconds(26)
			await settle()
			check(hud.preview_status.position.y==root.size.y-36 and not hud.preview_status.get_global_rect().intersects(hud.modal_title.get_global_rect()),"%s countdown remains below modal title at %s"%[kind,dimensions])
			if kind=="pause":check(hud.modal_rows.get_child(0) is Button,"generic pause keeps original single-column button layout")
			hud.close_panel();await settle()
			check(hud.preview_status.position==Vector2(root.size.x*.5-270,root.size.y-74),"closing non-title modal restores world preview position")
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size=Vector2i(1440,900)
	root.size=Vector2i(1280,800)
	await settle()
	for kind in ["base","pause","inventory"]:
		if kind=="inventory":hud.show_inventory({"items":[],"actions":[],"weight":3.0,"capacity":120.0})
		else:hud.show_panel(kind,"实际发布缩放","副标题仍完整可见",rows if kind=="base" else [{"label":"继续","command":"close"}])
		hud.set_preview_seconds(25);await settle()
		check(not hud.preview_status.get_global_rect().intersects(hud.modal_title.get_global_rect()) and not hud.preview_status.get_global_rect().intersects(hud.modal_text.get_global_rect()),"shipping 1440x900 in 1280x800 preview clears "+kind+" header/subtitle")
	# Upgrade cards preserve long names/costs and completed disabled state.
	var upgrades:Array=[{"label":"安装 绞盘 · 牵引与辅助装卸 / S8 · M2 · E1 + 卷筒","command":"craft","payload":"G1"},{"label":"已完成 折叠吊臂与货架 · 160 kg / S12 · M4 · E2 + 葫芦","command":"craft","payload":"G2","disabled":true},{"label":"安装 精密工坊 · 选择安装位置 / S8 · M2 · E2 + 机床","command":"craft","payload":"workshop"}]
	hud.show_panel("base","养护站 / 升级","",upgrades);await settle()
	var cards=hud.base_view.cards
	for i in range(cards.size()):
		check(cards[i].text==upgrades[i].label and cards[i].get_meta("payload")==upgrades[i].payload,"upgrade card preserves long costs and binding")
		var caption:Label=cards[i].find_child("ActionCaption",true,false)
		check(cards[i].get_global_rect().encloses(caption.get_global_rect()),"long upgrade cost is not clipped outside card")
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size=Vector2i(1440,810)
	root.size=Vector2i(1280,720)
	var shipping_rows:=rows.duplicate(true)
	for row:Dictionary in shipping_rows:
		match str(row.get("command","")):
			"unload":row.disabled=true;row.reason="货舱已空，回收物资后再来卸货。"
			"eat":row.disabled=true;row.reason="目前不需要补充食物和饮水。"
			"vehicle_repair":row.label="车辆完整维修 / 废金属 2 · 机械件 1 · 电气件 1";row.disabled=true;row.reason="动力、行走和电气系统均完好。"
			"heater":row.label="补充暖炉燃料 / 建材 1 · 最多增加 30 分钟";row.reason="暖炉储备已满，无需消耗材料。"
	hud.show_panel("base","养护站 / 整备","废金属 6 · 机械件 1 · 电气件 1 · 建材 4 · 基地燃料 40.0",shipping_rows)
	await settle()
	hud.base_view.service_scroll.scroll_vertical=0
	await settle()
	for card:Button in hud.base_view.cards:
		check(hud.base_view.service_scroll.get_global_rect().grow(1).encloses(card.get_global_rect()),"shipping 720p shows complete common service card: "+str(card.get_meta("command")))
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_DISABLED
	root.content_scale_size=Vector2i.ZERO
	root.size=Vector2i(800,720)
	var reason:="材料不足：机械件还差 2，电气件还差 1。请先卸下车内的回收物资，再进行整备。"
	hud.show_panel("base","养护站 / 升级","废金属 6 · 机械件 1 · 电气件 1 · 建材 4 · 基地燃料 40.0",[{"label":"安装 精密工坊 / S8 · M2 · E2 + 机床","command":"craft","payload":"workshop","disabled":true,"reason":reason},{"label":"卸货","command":"unload"}])
	await settle()
	var disabled:Button=hud.base_view.cards[0]
	var reason_label:Label=disabled.find_child("DisabledReason",true,false)
	check(reason_label.text==reason and disabled.get_global_rect().encloses(reason_label.get_global_rect()),"long disabled reason grows card at narrow width without clipping")
	check(not hud.base_view.service_scroll.get_h_scroll_bar().visible,"service content does not require horizontal scroll")
	var enabled:Button=hud.base_view.cards[1]
	enabled.grab_focus()
	hud.show_panel("base","养护站 / 升级","",[{"label":"安装 精密工坊 / S8 · M2 · E2 + 机床","command":"craft","payload":"workshop","disabled":true,"reason":reason},{"label":"卸货","command":"unload"}])
	await settle()
	check(root.gui_get_focus_owner()==hud.base_view.cards[1],"refresh restores service focus by real command and payload")
	var report={"checks":checks,"passed":checks-failures.size(),"failures":failures,"headless":true}
	var file:=FileAccess.open("res://../evidence/base-cards-v0116-test.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	print("BASE_CARDS_UI_TEST ",JSON.stringify(report))
	hud.queue_free();await process_frame
	quit(0 if failures.is_empty() else 1)
